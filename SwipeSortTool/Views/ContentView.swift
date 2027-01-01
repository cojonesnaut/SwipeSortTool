import SwiftUI

struct ContentView: View {
    @Environment(SortSession.self) private var session
    @State private var window = WindowSize()

    var body: some View {
        @Bindable var session = session

        WindowContent()
        .background { BackdropView() }
        .navigationTitle(session.phase == .home ? "SwipeSortTool" : session.sourceName)
        .navigationSubtitle(subtitle)
        .toolbar { toolbar }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { window.height = $0 }
        .sheet(isPresented: $session.showSettings) {
            SettingsView(availableHeight: window.height)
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
        .alert(
            session.emptyTrashOffer.map(emptyTrashTitle) ?? "",
            isPresented: Binding(
                get: { session.emptyTrashOffer != nil },
                set: { if !$0 { session.emptyTrashOffer = nil } }
            ),
            presenting: session.emptyTrashOffer
        ) { offer in
            Button("Delete", role: .destructive) { Task { await session.emptyTrash(offer) } }
            Button("Cancel", role: .cancel) {}
        } message: { offer in
            Text((offer.files.count == 1 ? "This is the file listed in the Trash panel" : "These are the files listed in the Trash panel")
                 + ", \(Formatting.bytes(offer.bytes)). You can’t undo this. Anything else in your Mac’s Trash stays there.")
        }
    }

    private func emptyTrashTitle(_ offer: SortSession.EmptyTrashOffer) -> String {
        offer.files.count == 1 ? "Delete “\(offer.files[0].item.name)” for good?" : "Delete \(offer.files.count.formatted()) files for good?"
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
                .disabled(session.isBusy)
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
            .disabled(session.isBusy)
            .help("Choose a folder to sort (⌘O)")

            Button {
                session.findDuplicates()
            } label: {
                Label("Find Duplicates", systemImage: "doc.on.doc")
            }
            .disabled(session.isBusy)
            .help("Find files with identical contents (⇧⌘D)")
        }

        ToolbarSpacer(.fixed, placement: .primaryAction)

        ToolbarItem(placement: .primaryAction) {
            Button {
                session.showTrashPanel.toggle()
            } label: {
                Label("Trash Panel", systemImage: session.trashList.isEmpty ? "trash" : "trash.fill")
            }
            .help("Files you moved to the Trash (⌥⌘T)")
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

/// The page for the current phase, with the Trash panel beside it when that is open.
private struct WindowContent: View {
    @Environment(SortSession.self) private var session
    @AppStorage(SettingsKey.trashPanelWidth) private var savedWidth = Double(TrashPanel.usualWidth)
    /// The panel's width while its edge is dragged. It is saved when the drag ends.
    @State private var draggedWidth: CGFloat?
    @State private var widthBeforeDrag: CGFloat?

    /// What the pages need to show everything beside the panel.
    private static let pageWidth: CGFloat = 550

    var body: some View {
        // The reader takes whatever size it is given, so the window doesn't ask the whole page for
        // its smallest size on every frame it moves.
        GeometryReader { window in
            let panelWidth = width(draggedWidth ?? savedWidth, in: window.size.width)

            ZStack(alignment: .trailing) {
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
                .frame(width: max(window.size.width - (session.showTrashPanel ? panelWidth : 0), 0), height: window.size.height)
                .frame(width: window.size.width, alignment: .leading)

                // Slid in by hand: an inspector lays out the whole window again on every frame.
                if session.showTrashPanel {
                    TrashPanel()
                        .frame(width: panelWidth)
                        .overlay(alignment: .leading) { edge(panelWidth, in: window.size.width) }
                        .transition(.move(edge: .trailing))
                }
            }
            .animation(.smooth(duration: 0.3), value: session.showTrashPanel)
        }
    }

    /// The panel's left edge, which resizes it.
    private func edge(_ panelWidth: CGFloat, in window: CGFloat) -> some View {
        Color.clear
            .frame(width: 10)
            .contentShape(.rect)
            .ignoresSafeArea()
            .pointerStyle(.columnResize)
            .gesture(
                // Measured in the window, as the edge moves along with the pointer.
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { drag in
                        let start = widthBeforeDrag ?? panelWidth
                        widthBeforeDrag = start
                        draggedWidth = width(start - drag.translation.width, in: window)
                    }
                    .onEnded { _ in
                        if let draggedWidth { savedWidth = draggedWidth }
                        draggedWidth = nil
                        widthBeforeDrag = nil
                    }
            )
            .offset(x: -5)
            .accessibilityElement()
            .accessibilityLabel("Trash panel width")
            .accessibilityValue("\(Int(panelWidth)) points")
            .accessibilityAdjustableAction { direction in
                savedWidth = width(panelWidth + (direction == .increment ? 20 : -20), in: window)
            }
    }

    private func width(_ wanted: CGFloat, in window: CGFloat) -> CGFloat {
        let limits = TrashPanel.widths
        return min(max(wanted, limits.lowerBound), max(min(limits.upperBound, window - Self.pageWidth), limits.lowerBound))
    }
}

/// The window's height, for when Settings opens. Nothing is redrawn when it changes.
private final class WindowSize {
    var height: CGFloat = 860
}

/// Colorful, softly blurred background that gives the glass something to refract.
struct BackdropView: View {
    @Environment(SortSession.self) private var session
    @Environment(\.colorScheme) private var colorScheme
    @State private var artwork: CGImage?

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

            ArtworkLayer(image: session.phase == .sorting ? artwork : nil)
                .opacity(colorScheme == .dark ? 0.55 : 0.4)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .task(id: session.current?.id) {
            guard let item = session.current else {
                artwork = nil
                return
            }
            var blurred = PreviewCache.shared.cachedBackdrop(item)
            if blurred == nil, let thumbnail = await PreviewCache.shared.image(for: item, size: .thumbnail) {
                blurred = await PreviewCache.shared.backdrop(for: item, from: thumbnail)
            }
            var vivid: CGImage?
            if let image = blurred?.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                vivid = await PreviewCache.vivid(image)
            }
            if !Task.isCancelled { artwork = vivid }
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

/// The blurred picture over the window's colors. It fades from one file to the next in the window
/// server. As a SwiftUI image, every step of the fade would be drawn by the main thread.
private struct ArtworkLayer: NSViewRepresentable {
    let image: CGImage?

    final class Coordinator { var shown: CGImage? }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.wantsLayer = true
        view.layer?.contentsGravity = .resizeAspectFill
        view.layer?.masksToBounds = true
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        guard let layer = view.layer, context.coordinator.shown !== image else { return }
        context.coordinator.shown = image
        let fade = CATransition()
        fade.type = .fade
        fade.duration = 0.3
        layer.add(fade, forKey: "fade")
        layer.contents = image
    }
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
