import SwiftUI

struct HomeView: View {
    @Environment(SortSession.self) private var session
    @State private var isDropTargeted = false
    /// How wide the row of Quick start buttons is. The boxes and keys take the same width.
    @State private var columnWidth: CGFloat = 584

    var body: some View {
        ScrollView {
            VStack(spacing: 34) {
                HeroGlyph()
                    .padding(.top, 12)

                VStack(spacing: 12) {
                    Text("Sort your files with a swipe")
                        .font(.system(size: 40, weight: .bold, design: .rounded))
                        .multilineTextAlignment(.center)
                    Text("Go through any folder one file at a time. Keep what matters, send the rest to the Trash, and set aside anything you’re not sure about.")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 580)
                    if session.freedInAll.bytes > 0 {
                        let files = session.freedInAll.files
                        Label("\(Formatting.bytes(session.freedInAll.bytes)) freed so far · \(files == 1 ? "1 file" : "\(files.formatted()) files")",
                              systemImage: "internaldrive")
                            .font(.headline)
                            .foregroundStyle(.green)
                            .help("Everything you’ve moved to the Trash with SwipeSortTool, less what you put back")
                    }
                }

                GlassEffectContainer(spacing: 16) {
                    HStack(spacing: 14) {
                        Button {
                            session.chooseFolder()
                        } label: {
                            Label("Choose Folder…", systemImage: "folder")
                                .padding(.horizontal, 6)
                        }
                        .buttonStyle(.glassProminent)

                        Button {
                            session.findDuplicates()
                        } label: {
                            Label("Find Duplicates…", systemImage: "doc.on.doc")
                                .padding(.horizontal, 6)
                        }
                        .buttonStyle(.glass)
                        .help("Find files with identical contents in a folder")
                    }
                    .controlSize(.extraLarge)
                }

                dropZone
                quickPlaces
                if !session.recentFolders.isEmpty { recents }
                HowItWorks()
                    .frame(width: columnWidth)
                privacyNote
            }
            .padding(.horizontal, 40)
            .padding(.vertical, 30)
            .frame(maxWidth: .infinity)
        }
        .scrollEdgeEffectStyle(.soft, for: .top)
        .dropDestination(for: URL.self) { urls, _ in
            let fileURLs = urls.filter(\.isFileURL)
            guard !fileURLs.isEmpty else { return false }
            session.open(fileURLs)
            return true
        } isTargeted: { isDropTargeted = $0 }
    }

    private var dropZone: some View {
        VStack(spacing: 8) {
            Image(systemName: isDropTargeted ? "arrow.down.circle.fill" : "arrow.down.doc")
                .font(.system(size: 28, weight: .medium))
                .symbolEffect(.bounce, value: isDropTargeted)
                .foregroundStyle(isDropTargeted ? Color.accentColor : .secondary)
            Text(isDropTargeted ? "Drop to start sorting" : "Or drop a folder or some files here")
                .font(.headline)
                .foregroundStyle(isDropTargeted ? .primary : .secondary)
        }
        .frame(width: columnWidth)
        .padding(.vertical, 26)
        .background {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [7, 6]))
                .foregroundStyle(isDropTargeted ? Color.accentColor : .secondary.opacity(0.5))
        }
        .glassEffect(
            isDropTargeted ? .regular.tint(.accentColor.opacity(0.25)) : .regular,
            in: .rect(cornerRadius: 26)
        )
        .scaleEffect(isDropTargeted ? 1.02 : 1)
        .animation(.spring(duration: 0.3), value: isDropTargeted)
    }

    private var quickPlaces: some View {
        VStack(spacing: 12) {
            Text("Quick start · Control-click to find duplicates instead")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            GlassEffectContainer(spacing: 10) {
                HStack(spacing: 10) {
                    ForEach(Place.standard) { place in
                        Button {
                            session.open([place.url])
                        } label: {
                            Label(place.name, systemImage: place.symbol)
                        }
                        .buttonStyle(.glass)
                        .controlSize(.large)
                        .help(Formatting.abbreviatedPath(place.url))
                        .contextMenu {
                            Button("Sort \(place.name)") { session.open([place.url]) }
                            Button("Find Duplicates in \(place.name)") { session.open([place.url], for: .duplicates) }
                        }
                    }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { columnWidth = $0 }
            }
        }
    }

    private var recents: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Recent folders")
                    .font(.headline)
                Spacer()
                Button("Clear") { session.clearRecents() }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 4)

            ForEach(session.recentFolders, id: \.self) { url in
                Button {
                    session.open([url])
                } label: {
                    HStack(spacing: 12) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                            .resizable()
                            .frame(width: 28, height: 28)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(url.lastPathComponent).font(.body.weight(.medium))
                            Text(Formatting.abbreviatedPath(url))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .contentShape(.rect(cornerRadius: 12))
                }
                .buttonStyle(RowButtonStyle())
                .contextMenu {
                    Button("Sort Folder") { session.open([url]) }
                    Button("Find Duplicates") { session.open([url], for: .duplicates) }
                }
            }
        }
        .padding(14)
        .frame(width: columnWidth)
        .glassEffect(.regular, in: .rect(cornerRadius: 24))
    }

    private var privacyNote: some View {
        Label("Everything stays on this Mac. Nothing is uploaded, and deleted files go to the Trash so you can get them back.", systemImage: "lock.shield")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 520)
    }
}

private struct Place: Identifiable {
    let name: String
    let symbol: String
    let url: URL
    var id: String { url.path }

    static var standard: [Place] {
        let fm = FileManager.default
        let entries: [(String, String, FileManager.SearchPathDirectory)] = [
            ("Downloads", "arrow.down.circle", .downloadsDirectory),
            ("Desktop", "menubar.dock.rectangle", .desktopDirectory),
            ("Documents", "doc", .documentDirectory),
            ("Pictures", "photo.on.rectangle", .picturesDirectory),
            ("Movies", "film", .moviesDirectory),
        ]
        return entries.compactMap { name, symbol, directory in
            fm.urls(for: directory, in: .userDomainMask).first.map { Place(name: name, symbol: symbol, url: $0) }
        }
    }
}

private struct RowButtonStyle: ButtonStyle {
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(.primary.opacity(configuration.isPressed ? 0.12 : isHovered ? 0.06 : 0))
            }
            .onHover { isHovered = $0 }
    }
}

/// A fanned stack of glass cards used as the start screen illustration.
private struct HeroGlyph: View {
    @State private var fanned = false

    var body: some View {
        // Glass doesn't follow rotation, so the fanned side cards are tinted shapes
        // and only the upright front card is real glass.
        ZStack {
            sideCard(symbol: "trash", tint: .red)
                .rotationEffect(.degrees(fanned ? -14 : -3))
                .offset(x: fanned ? -92 : -14, y: fanned ? 14 : 4)
            sideCard(symbol: "checkmark", tint: .green)
                .rotationEffect(.degrees(fanned ? 14 : 3))
                .offset(x: fanned ? 92 : 14, y: fanned ? 14 : 4)
            Image(systemName: "clock")
                .font(.system(size: 36, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 108, height: 144)
                .glassEffect(.regular.tint(Color.orange.opacity(0.55)), in: .rect(cornerRadius: 24))
                .offset(y: fanned ? -10 : 0)
        }
        .frame(height: 180)
        .accessibilityHidden(true)
        .onAppear {
            withAnimation(.spring(duration: 0.9, bounce: 0.35).delay(0.1)) { fanned = true }
        }
    }

    private func sideCard(symbol: String, tint: Color) -> some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        return Image(systemName: symbol)
            .font(.system(size: 36, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 108, height: 144)
            .background(tint.gradient.opacity(0.85), in: shape)
            .overlay(shape.strokeBorder(.white.opacity(0.35), lineWidth: 1))
            .shadow(color: .black.opacity(0.25), radius: 14, y: 8)
    }
}

/// What each swipe does, laid out like the arrow keys that do the same.
private struct HowItWorks: View {
    private let spacing: CGFloat = 12

    var body: some View {
        VStack(spacing: 12) {
            Text("Swipe a file, or press an arrow key")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            GlassEffectContainer(spacing: spacing) {
                Grid(horizontalSpacing: spacing, verticalSpacing: spacing) {
                    GridRow {
                        gap
                        key("arrow.up", "Up", decision: .skip, detail: "Sets it aside for the end")
                        gap
                    }
                    GridRow {
                        key("arrow.left", "Left", decision: .delete, detail: "Moves the file to the Trash")
                        key("arrow.down", "Down", decision: .move, detail: "Files it in a folder you pin")
                        key("arrow.right", "Right", decision: .keep, detail: "Leaves the file where it is")
                    }
                }
            }
        }
    }

    /// The empty place beside the up key.
    private var gap: some View {
        Color.clear.gridCellUnsizedAxes(.vertical)
    }

    private func key(_ arrow: String, _ direction: String, decision: Decision, detail: String) -> some View {
        VStack(spacing: 7) {
            // Set heights keep the keys alike, as the symbols differ in theirs.
            Image(systemName: arrow)
                .font(.title2.weight(.bold))
                .frame(height: 22)
            Label(decision.title, systemImage: decision.symbol)
                .font(.headline)
                .foregroundStyle(decision.tint)
                .frame(height: 20)
            Text(detail)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity)
        .glassEffect(.regular, in: .rect(cornerRadius: 22))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(direction): \(decision.title). \(detail)")
    }
}

struct ScanningView: View {
    @Environment(SortSession.self) private var session

    var body: some View {
        VStack(spacing: 18) {
            ProgressView()
                .controlSize(.large)
            Text(title)
                .font(.title2.weight(.semibold))
            if case let .comparing(done, total)? = session.duplicateProgress, total > 0 {
                ProgressView(value: Double(done), total: Double(total))
                    .progressViewStyle(.linear)
                    .frame(width: 260)
            }
            Text(detail)
                .font(.body.monospacedDigit())
                .foregroundStyle(.secondary)
                .contentTransition(.numericText())
                .animation(.default, value: detail)
            Button("Cancel") { session.goHome() }
                .buttonStyle(.glass)
                .controlSize(.large)
        }
        .padding(.horizontal, 56)
        .padding(.vertical, 40)
        .glassEffect(.regular, in: .rect(cornerRadius: 34))
    }

    private var title: String {
        session.scanKind == .duplicates
            ? "Looking for duplicates in \(session.sourceName)…"
            : "Looking through \(session.sourceName)…"
    }

    private var detail: String {
        switch session.duplicateProgress {
        case let .comparing(done, total)?:
            total == 0 ? "No files share a size" : "Comparing \(done.formatted()) of \(total.formatted()) possible copies"
        case .listing?, nil:
            session.scannedCount == 1 ? "1 file found" : "\(session.scannedCount.formatted()) files found"
        }
    }
}
