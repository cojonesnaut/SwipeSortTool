import SwiftUI

/// The panel on the right listing the files moved to the Trash that are still there, with Put Back.
struct TrashPanel: View {
    static let usualWidth: CGFloat = 310
    static let widths: ClosedRange<CGFloat> = 270...420

    @Environment(SortSession.self) private var session
    /// How many rows there are so far. Making a screenful takes several frames, which would hold up
    /// the panel as it slides in, so they come once it has, a few with every frame.
    @State private var rowCount = 0
    /// More rows than fit in the tallest window.
    private static let screenful = 48
    /// Changes when a file is put back, to close the gap it leaves.
    @State private var putBack: UUID?

    var body: some View {
        let files = session.trashList

        VStack(spacing: 0) {
            if files.isEmpty {
                ContentUnavailableView(
                    "Nothing in the Trash yet",
                    systemImage: "trash",
                    description: Text("Files you swipe left are listed here until you empty the Trash, so you can put them back.")
                )
                .frame(maxHeight: .infinity)
            } else {
                Text("\(files.count.formatted()) \(files.count == 1 ? "file" : "files") · \(Formatting.bytes(files.reduce(0) { $0 + $1.item.size }))")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(files.suffix(rowCount).reversed()) { file in
                            TrashRow(file: file) { restore(file) }
                        }
                    }
                    .padding(.horizontal, 16)
                    .animation(.smooth(duration: 0.25), value: putBack)
                }
            }

            VStack(spacing: 8) {
                if !files.isEmpty {
                    Button(role: .destructive) {
                        session.requestEmptyTrash()
                    } label: {
                        Label("Empty Trash", systemImage: "xmark.bin")
                            .frame(maxWidth: .infinity)
                    }
                    .help("Delete the files listed here for good (⇧⌘⌫)")
                }
                Button {
                    session.openTrash()
                } label: {
                    Label("Open Trash in Finder", systemImage: "arrow.up.forward.app")
                        .frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.glass)
            .controlSize(.large)
            .padding(14)
        }
        .background {
            Rectangle()
                .fill(.regularMaterial)
                .overlay(alignment: .leading) { Rectangle().fill(.separator).frame(width: 1) }
                .ignoresSafeArea()
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Trash panel")
        .task {
            try? await Task.sleep(for: .seconds(0.3))
            while rowCount < min(session.trashList.count, Self.screenful), !Task.isCancelled {
                rowCount += 2
                try? await Task.sleep(for: .milliseconds(10))
            }
            rowCount = .max
        }
    }

    /// Only the list is animated. In an animation around the change, the whole window would be drawn
    /// again for every step of it.
    private func restore(_ file: TrashedFile) {
        putBack = file.id
        session.restore(file)
    }
}

private struct TrashRow: View {
    @Environment(SortSession.self) private var session
    let file: TrashedFile
    let putBack: () -> Void
    @State private var thumbnail: NSImage?

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if let thumbnail {
                    Image(nsImage: thumbnail)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: file.item.kind.symbol)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 40, height: 40)
            .background(.primary.opacity(0.06))
            .clipShape(.rect(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 2) {
                Text(file.item.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("\(Formatting.bytes(file.item.size)) · \(file.item.folder)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }

            Spacer(minLength: 4)

            Button(action: putBack) {
                Image(systemName: "arrow.uturn.backward.circle.fill")
                    .font(.title2)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.secondary)
                    .contentShape(.circle)
            }
            // A borderless button is a system control, and making one for each file
            // holds up the panel.
            .buttonStyle(.plain)
            .help("Put back")
            .accessibilityLabel("Put back \(file.item.name)")
        }
        .padding(.vertical, 6)
        .overlay(alignment: .bottom) { Divider().opacity(0.6) }
        .contentShape(.rect)
        .contextMenu {
            Button("Put Back", action: putBack)
            Button("Show in Trash") { session.reveal(file) }
        }
        .task(id: file.id) {
            if let url = file.trashURL, let image = await PreviewCache.shared.rowImage(for: file.item, at: url) {
                thumbnail = image
            }
        }
    }
}
