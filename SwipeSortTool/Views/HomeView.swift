import SwiftUI

/// The start screen. It doesn't scroll: it takes the roomiest layout the window has height for.
struct HomeView: View {
    @Environment(SortSession.self) private var session
    @State private var isDropTargeted = false
    /// How wide the row of Quick start buttons is. The boxes and keys take the same width.
    @State private var columnWidth: CGFloat = 584

    var body: some View {
        GeometryReader { window in
            let isNarrow = window.size.width < HomeLayout.fullWidth
            // Picked by adding up heights. Building each layout to see which fits would hold up
            // every frame while the window or the Trash panel moves.
            let layout = HomeLayout.roomiest(in: window.size.height, isNarrow: isNarrow,
                                             recents: session.recentFolders.count, showsTotal: session.freedInAll.bytes > 0)
            page(layout, isNarrow: isNarrow)
                .frame(width: window.size.width, height: window.size.height)
        }
        .contentShape(.rect)
        // The backdrop shows through the toolbar, as nothing scrolls under it.
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .dropDestination(for: URL.self) { urls, _ in
            let fileURLs = urls.filter(\.isFileURL)
            guard !fileURLs.isEmpty else { return false }
            session.open(fileURLs)
            return true
        } isTargeted: { isDropTargeted = $0 }
    }

    private func page(_ layout: HomeLayout, isNarrow: Bool) -> some View {
        // The parts keep their height, so only the gaps stretch.
        VStack(spacing: 0) {
            header(layout).fixedSize(horizontal: false, vertical: true)
            gap(layout)
            buttons.fixedSize(horizontal: false, vertical: true)
            gap(layout)
            dropZone(layout).fixedSize(horizontal: false, vertical: true)
            gap(layout)
            quickPlaces(isNarrow: isNarrow).fixedSize(horizontal: false, vertical: true)
            gap(layout)
            if !session.recentFolders.isEmpty {
                recents(layout).fixedSize(horizontal: false, vertical: true)
                gap(layout)
            }
            HowItWorks(layout: layout)
                .frame(maxWidth: columnWidth)
                .fixedSize(horizontal: false, vertical: true)
            gap(layout)
            privacyNote.fixedSize(horizontal: false, vertical: true)
        }
        // A set width, so nothing in it is laid out again when only the place around it changes.
        .frame(width: isNarrow ? nil : columnWidth)
        .padding(.horizontal, isNarrow ? 40 : 0)
        .padding(.vertical, layout.margin)
        .frame(maxWidth: .infinity)
    }

    /// The space between two parts. It grows a little when there is height to spare.
    private func gap(_ layout: HomeLayout) -> some View {
        Color.clear.frame(minHeight: layout.gap, idealHeight: layout.gap, maxHeight: layout.gap * 1.6)
    }

    @ViewBuilder
    private func header(_ layout: HomeLayout) -> some View {
        if layout.isHeaderBeside {
            HStack(spacing: 22) {
                HeroGlyph(scale: layout.glyphScale)
                VStack(alignment: .leading, spacing: 5) { headerText(layout) }
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: columnWidth)
        } else {
            VStack(spacing: layout.gap * 0.7) {
                HeroGlyph(scale: layout.glyphScale)
                VStack(spacing: layout.gap * 0.35) { headerText(layout) }
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: columnWidth)
            }
        }
    }

    @ViewBuilder
    private func headerText(_ layout: HomeLayout) -> some View {
        Text("Sort your files with a swipe")
            .font(.system(size: layout.titleSize, weight: .bold, design: .rounded))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        Text("Go through any folder one file at a time. Keep what matters, send the rest to the Trash, and set aside anything you’re not sure about.")
            .font(layout.introFont)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        if session.freedInAll.bytes > 0 {
            let files = session.freedInAll.files
            Label("\(Formatting.bytes(session.freedInAll.bytes)) freed so far · \(files == 1 ? "1 file" : "\(files.formatted()) files")",
                  systemImage: "internaldrive")
                .font(layout.isHeaderBeside ? .subheadline.weight(.semibold) : .headline)
                .foregroundStyle(.green)
                .help("Everything you’ve moved to the Trash with SwipeSortTool, less what you put back")
        }
    }

    private var buttons: some View {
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
    }

    private func dropZone(_ layout: HomeLayout) -> some View {
        let arrangement = layout.isDropZoneOneLine ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 8))
        return arrangement {
            Image(systemName: isDropTargeted ? "arrow.down.circle.fill" : "arrow.down.doc")
                .font(.system(size: layout.isDropZoneOneLine ? 20 : 28, weight: .medium))
                .symbolEffect(.bounce, value: isDropTargeted)
                .foregroundStyle(isDropTargeted ? Color.accentColor : .secondary)
            Text(isDropTargeted ? "Drop to start sorting" : "Or drop a folder or some files here")
                .font(.headline)
                .foregroundStyle(isDropTargeted ? .primary : .secondary)
        }
        .frame(maxWidth: columnWidth)
        .padding(.vertical, layout.dropZonePadding)
        .background {
            RoundedRectangle(cornerRadius: layout.cornerRadius, style: .continuous)
                .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [7, 6]))
                .foregroundStyle(isDropTargeted ? Color.accentColor : .secondary.opacity(0.5))
        }
        .glassEffect(
            isDropTargeted ? .regular.tint(.accentColor.opacity(0.25)) : .regular,
            in: .rect(cornerRadius: layout.cornerRadius)
        )
        .scaleEffect(isDropTargeted ? 1.02 : 1)
        .animation(.spring(duration: 0.3), value: isDropTargeted)
    }

    private func quickPlaces(isNarrow: Bool) -> some View {
        VStack(spacing: 10) {
            Text("Quick start · Control-click to find duplicates instead")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            // Beside the Trash panel in a small window there is room for the names only.
            if isNarrow {
                placeButtons.labelStyle(.titleOnly)
            } else {
                placeButtons.labelStyle(.titleAndIcon)
            }
        }
    }

    private var placeButtons: some View {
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
            // At its own width, never squeezed into the column that takes its width from it.
            .fixedSize()
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { columnWidth = $0 }
        }
    }

    private func recents(_ layout: HomeLayout) -> some View {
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

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: layout.recentColumns), spacing: 0) {
                ForEach(session.recentFolders, id: \.self) { url in
                    recentRow(url, layout)
                }
            }
        }
        .padding(layout.recentsPadding)
        .frame(maxWidth: columnWidth)
        .glassEffect(.regular, in: .rect(cornerRadius: layout.cornerRadius))
    }

    private func recentRow(_ url: URL, _ layout: HomeLayout) -> some View {
        Button {
            session.open([url])
        } label: {
            HStack(spacing: 12) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                    .resizable()
                    .frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(url.lastPathComponent)
                        .font(.body.weight(.medium))
                        .lineLimit(1)
                    Text(Formatting.abbreviatedPath(url))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, layout.recentRowPadding)
            .contentShape(.rect(cornerRadius: 12))
        }
        .buttonStyle(RowButtonStyle())
        .help(Formatting.abbreviatedPath(url))
        .contextMenu {
            Button("Sort Folder") { session.open([url]) }
            Button("Find Duplicates") { session.open([url], for: .duplicates) }
        }
    }

    private var privacyNote: some View {
        Label("Everything stays on this Mac. Nothing is uploaded, and deleted files go to the Trash so you can get them back.", systemImage: "lock.shield")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: columnWidth)
    }
}

/// How much room the start screen's parts take, from a tall window to the smallest.
private struct HomeLayout {
    let margin: CGFloat
    let gap: CGFloat
    let glyphScale: CGFloat
    let titleSize: CGFloat
    let introFont: Font
    /// Whether the illustration is beside the title instead of above it.
    var isHeaderBeside = false
    var isDropZoneOneLine = false
    let dropZonePadding: CGFloat
    let cornerRadius: CGFloat
    var recentColumns = 2
    let recentsPadding: CGFloat
    let recentRowPadding: CGFloat
    /// Whether a key has its arrow and action on one line.
    var areKeysLow = false
    let keyPadding: CGFloat

    /// The height of everything but the recent folders and the total, in a wide window.
    let baseHeight: CGFloat
    /// What a narrow window adds, where the texts take another line.
    let narrowHeight: CGFloat
    /// The recent folders' box and its gap, without the rows.
    let recentsHeight: CGFloat
    let recentRowHeight: CGFloat
    let totalHeight: CGFloat

    /// Narrower than this, the Quick start buttons have no room for their icons.
    static let fullWidth: CGFloat = 666

    static func roomiest(in height: CGFloat, isNarrow: Bool, recents: Int, showsTotal: Bool) -> HomeLayout {
        [roomy, medium, small].first { $0.height(isNarrow: isNarrow, recents: recents, showsTotal: showsTotal) <= height } ?? compact
    }

    func height(isNarrow: Bool, recents: Int, showsTotal: Bool) -> CGFloat {
        let rows = (recents + recentColumns - 1) / recentColumns
        return baseHeight + (isNarrow ? narrowHeight : 0) + (showsTotal ? totalHeight : 0)
            + (rows > 0 ? recentsHeight + CGFloat(rows) * recentRowHeight : 0)
    }

    static let roomy = HomeLayout(margin: 30, gap: 34, glyphScale: 1, titleSize: 40, introFont: .title3, dropZonePadding: 26,
                                  cornerRadius: 26, recentColumns: 1, recentsPadding: 14, recentRowPadding: 7, keyPadding: 16,
                                  baseHeight: 985, narrowHeight: 14, recentsHeight: 82, recentRowHeight: 44, totalHeight: 28)
    static let medium = HomeLayout(margin: 20, gap: 22, glyphScale: 0.72, titleSize: 36, introFont: .title3, dropZonePadding: 18,
                                   cornerRadius: 24, recentsPadding: 12, recentRowPadding: 6, keyPadding: 12,
                                   baseHeight: 806, narrowHeight: 18, recentsHeight: 66, recentRowHeight: 42, totalHeight: 24)
    static let small = HomeLayout(margin: 14, gap: 16, glyphScale: 0.5, titleSize: 30, introFont: .body, isDropZoneOneLine: true, dropZonePadding: 16,
                                  cornerRadius: 22, recentsPadding: 10, recentRowPadding: 5, areKeysLow: true, keyPadding: 11,
                                  baseHeight: 600, narrowHeight: 22, recentsHeight: 56, recentRowHeight: 40, totalHeight: 22)
    static let compact = HomeLayout(margin: 8, gap: 10, glyphScale: 0.46, titleSize: 25, introFont: .callout, isHeaderBeside: true, isDropZoneOneLine: true,
                                    dropZonePadding: 10, cornerRadius: 20, recentsPadding: 8, recentRowPadding: 3, areKeysLow: true, keyPadding: 8,
                                    baseHeight: 443, narrowHeight: 24, recentsHeight: 46, recentRowHeight: 36, totalHeight: 1)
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
    let scale: CGFloat
    @State private var fanned = false

    var body: some View {
        // Glass doesn't follow rotation, so the fanned side cards are tinted shapes
        // and only the upright front card is real glass.
        ZStack {
            sideCard(symbol: "trash", tint: .red)
                .rotationEffect(.degrees(fanned ? -14 : -3))
                .offset(x: (fanned ? -92 : -14) * scale, y: (fanned ? 14 : 4) * scale)
            sideCard(symbol: "checkmark", tint: .green)
                .rotationEffect(.degrees(fanned ? 14 : 3))
                .offset(x: (fanned ? 92 : 14) * scale, y: (fanned ? 14 : 4) * scale)
            Image(systemName: "clock")
                .font(.system(size: 36 * scale, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 108 * scale, height: 144 * scale)
                .glassEffect(.regular.tint(Color.orange.opacity(0.55)), in: .rect(cornerRadius: 24 * scale))
                .offset(y: fanned ? -10 * scale : 0)
        }
        .frame(width: 330 * scale, height: 180 * scale)
        .accessibilityHidden(true)
        .onAppear {
            withAnimation(.spring(duration: 0.9, bounce: 0.35).delay(0.1)) { fanned = true }
        }
    }

    private func sideCard(symbol: String, tint: Color) -> some View {
        let shape = RoundedRectangle(cornerRadius: 24 * scale, style: .continuous)
        return Image(systemName: symbol)
            .font(.system(size: 36 * scale, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 108 * scale, height: 144 * scale)
            .background(tint.gradient.opacity(0.85), in: shape)
            .overlay(shape.strokeBorder(.white.opacity(0.35), lineWidth: 1))
            .shadow(color: .black.opacity(0.25), radius: 14 * scale, y: 8 * scale)
    }
}

/// What each swipe does, laid out like the arrow keys that do the same.
private struct HowItWorks: View {
    let layout: HomeLayout

    private var spacing: CGFloat { layout.areKeysLow ? 9 : 12 }

    var body: some View {
        VStack(spacing: 10) {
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
        let arrangement = layout.areKeysLow ? AnyLayout(HStackLayout(spacing: 9)) : AnyLayout(VStackLayout(spacing: 7))
        return VStack(spacing: layout.areKeysLow ? 4 : 7) {
            arrangement {
                // Set heights keep the keys alike, as the symbols differ in theirs.
                Image(systemName: arrow)
                    .font(.title2.weight(.bold))
                    .frame(height: 22)
                Label(decision.title, systemImage: decision.symbol)
                    .font(.headline)
                    .foregroundStyle(decision.tint)
                    .frame(height: 20)
            }
            Text(detail)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, layout.keyPadding)
        .frame(maxWidth: .infinity)
        .glassEffect(.regular, in: .rect(cornerRadius: layout.areKeysLow ? 18 : 22))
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
