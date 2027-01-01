import SwiftUI

struct ContentView: View {
    @Environment(SortSession.self) private var session
    @State private var windowHeight: CGFloat = 860

    var body: some View {
        @Bindable var session = session

        ZStack {
            BackdropView()

            Group {
                switch session.phase {
                case .home: HomeView()
                case .scanning: ScanningView()
                case .sorting: SortingView()
                case .summary: SummaryView()
                case .duplicates: DuplicatesView()
                }
            }
            .transition(.blurReplace)
            .animation(.smooth(duration: 0.35), value: session.phase)
        }
        .navigationTitle(session.phase == .home ? "SwipeSortTool" : session.sourceName)
        .navigationSubtitle(subtitle)
        .toolbar { toolbar }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { windowHeight = $0 }
        .sheet(isPresented: $session.showSettings) {
            SettingsView(availableHeight: windowHeight)
        }
        .sheet(isPresented: Binding(
            get: { session.emptyFolders != nil },
            set: { if !$0 { session.closeEmptyFolders() } }
        )) {
            if let search = session.emptyFolders { EmptyFoldersView(search: search) }
        }
        .sheet(isPresented: Binding(
            get: { session.similarFiles != nil },
            set: { if !$0 { session.closeSimilar() } }
        )) {
            if let groups = session.similarFiles { SimilarFilesView(groups: groups) }
        }
        .inspector(isPresented: $session.showTrashPanel) {
            TrashPanel()
                .inspectorColumnWidth(min: 270, ideal: 310, max: 420)
        }
        .alert(
            "Something went wrong",
            isPresented: Binding(
                get: { session.errorMessage != nil },
                set: { if !$0 { session.errorMessage = nil } }
            ),
            presenting: session.errorMessage
        ) { _ in
            Button("OK", role: .cancel) {}
        } message: { message in
            Text(message)
        }
        .alert(
            session.showAllOffer.map(showAllTitle) ?? "",
            isPresented: Binding(
                get: { session.showAllOffer != nil },
                set: { if !$0 { session.showAllOffer = nil } }
            ),
            presenting: session.showAllOffer
        ) { offer in
            // Showing all forgets what was sorted, so Return does it only when it was asked for.
            if offer.nothingLeft {
                Button("OK", role: .cancel) {}
                    .keyboardShortcut(.defaultAction)
                Button("Show All Again") { session.showAll(offer) }
            } else {
                Button("Show All") { session.showAll(offer) }
                    .keyboardShortcut(.defaultAction)
                Button("Cancel", role: .cancel) {}
            }
        } message: { offer in
            let files = offer.count == 1 ? "file" : "\(offer.count.formatted()) files"
            let filtered = ScanOptions.current.isFiltered ? " Settings is leaving out some files by type or age." : ""
            Text(offer.nothingLeft
                 ? "You’ve already sorted the \(files) here. Anything added later shows up when you open it again.\(filtered)"
                 : "The \(files) you sorted earlier will come up again too. The files themselves don’t change.")
        }
    }

    private func showAllTitle(_ offer: SortSession.ShowAllOffer) -> String {
        offer.nothingLeft ? "Nothing left to sort in “\(offer.name)”" : "Show every file in “\(offer.name)” again?"
    }

    private var subtitle: String {
        switch session.phase {
        case .home: ""
        case .scanning: session.scanKind == .duplicates ? "Looking for duplicates…" : "Scanning…"
        case .sorting:
            session.trashed.isEmpty
                ? "\(session.remaining) left"
                : "\(session.remaining) left · \(Formatting.bytes(session.trashedBytes)) freed"
        case .summary: "Finished"
        case .duplicates:
            session.duplicateSets.isEmpty
                ? "No duplicates"
                : "\(session.duplicateSets.count) sets · \(Formatting.bytes(session.duplicateWastedBytes)) in extra copies"
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if session.phase != .home {
            ToolbarItem(placement: .navigation) {
                Button {
                    session.goHome()
                } label: {
                    Label("Start Over", systemImage: "chevron.backward")
                }
                .disabled(session.isMovingFile)
                .help("Back to the start screen")
            }
        }

        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                session.requestUndo()
            } label: {
                Label("Undo", systemImage: "arrow.uturn.backward")
            }
            .disabled(!session.canUndo)
            .help("Undo the last decision (⌘Z)")

            Button {
                session.chooseFolder()
            } label: {
                Label("Open Folder", systemImage: "folder.badge.plus")
            }
            .disabled(session.isMovingFile)
            .help("Choose a folder to sort (⌘O)")

            Button {
                session.findDuplicates()
            } label: {
                Label("Find Duplicates", systemImage: "doc.on.doc")
            }
            .disabled(session.isMovingFile)
            .help("Find files with identical contents (⇧⌘D)")
        }

        ToolbarSpacer(.fixed, placement: .primaryAction)

        ToolbarItem(placement: .primaryAction) {
            Button {
                session.showTrashPanel.toggle()
            } label: {
                Label("Session Trash", systemImage: session.trashed.isEmpty ? "trash" : "trash.fill")
            }
            .help("Files moved to the Trash in this session (⌥⌘T)")
        }

        ToolbarSpacer(.fixed, placement: .primaryAction)

        ToolbarItem(placement: .primaryAction) {
            Button {
                session.showSettings.toggle()
            } label: {
                Label("Settings", systemImage: "gearshape")
            }
            .help("Settings (⌘,)")
        }
    }
}

/// Colorful, softly blurred background that gives the glass something to refract.
struct BackdropView: View {
    @Environment(SortSession.self) private var session
    @Environment(\.colorScheme) private var colorScheme
    @State private var artwork: NSImage?

    var body: some View {
        ZStack {
            MeshGradient(
                width: 3,
                height: 3,
                points: [
                    [0, 0], [0.5, 0], [1, 0],
                    [0, 0.5], [0.55, 0.45], [1, 0.5],
                    [0, 1], [0.5, 1], [1, 1],
                ],
                colors: colorScheme == .dark ? Self.darkColors : Self.lightColors
            )

            if let artwork, session.phase == .sorting {
                Color.clear
                    .overlay {
                        // Already blurred by PreviewCache, so nothing is blurred live.
                        Image(nsImage: artwork)
                            .resizable()
                            .interpolation(.medium)
                            .scaledToFill()
                            .saturation(1.4)
                    }
                    .clipped()
                    .opacity(colorScheme == .dark ? 0.55 : 0.4)
                    .transition(.opacity)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .animation(.easeInOut(duration: 0.3), value: artwork)
        .task(id: session.current?.id) {
            guard let item = session.current else {
                artwork = nil
                return
            }
            if let blurred = PreviewCache.shared.cachedBackdrop(item) {
                artwork = blurred
                return
            }
            guard let thumbnail = await PreviewCache.shared.image(for: item, size: .thumbnail) else {
                artwork = nil
                return
            }
            artwork = await PreviewCache.shared.backdrop(for: item, from: thumbnail)
        }
    }

    private static let darkColors: [Color] = [
        Color(red: 0.10, green: 0.08, blue: 0.26), Color(red: 0.16, green: 0.12, blue: 0.38), Color(red: 0.06, green: 0.18, blue: 0.32),
        Color(red: 0.22, green: 0.10, blue: 0.34), Color(red: 0.10, green: 0.20, blue: 0.42), Color(red: 0.04, green: 0.28, blue: 0.34),
        Color(red: 0.08, green: 0.06, blue: 0.18), Color(red: 0.12, green: 0.14, blue: 0.30), Color(red: 0.05, green: 0.12, blue: 0.20),
    ]

    private static let lightColors: [Color] = [
        Color(red: 0.86, green: 0.84, blue: 1.00), Color(red: 0.80, green: 0.88, blue: 1.00), Color(red: 0.78, green: 0.95, blue: 0.96),
        Color(red: 0.96, green: 0.84, blue: 0.95), Color(red: 0.88, green: 0.90, blue: 1.00), Color(red: 0.80, green: 0.96, blue: 0.90),
        Color(red: 1.00, green: 0.90, blue: 0.86), Color(red: 0.92, green: 0.88, blue: 1.00), Color(red: 0.84, green: 0.92, blue: 1.00),
    ]
}

extension Decision {
    var tint: Color {
        switch self {
        case .keep: .green
        case .delete: .red
        case .skip: .orange
        case .move: .blue
        }
    }
}
