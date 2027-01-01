import SwiftUI

/// The panel on the right listing every file moved to the Trash in this session, with Put Back.
struct TrashPanel: View {
    static let usualWidth: CGFloat = 310
    static let widths: ClosedRange<CGFloat> = 270...420

    @Environment(SortSession.self) private var session

    var body: some View {
        VStack(spacing: 0) {
            if session.trashed.isEmpty {
                ContentUnavailableView(
                    "Nothing in the Trash yet",
                    systemImage: "trash",
                    description: Text("Files you swipe left are listed here, so you can put them back.")
                )
                .frame(maxHeight: .infinity)
            } else {
                Text("\(session.trashed.count) \(session.trashed.count == 1 ? "file" : "files") · \(Formatting.bytes(session.trashedBytes))")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(session.trashed.reversed()) { file in
                            TrashRow(file: file)
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }

            Button {
                session.openTrash()
            } label: {
                Label("Open Trash in Finder", systemImage: "arrow.up.forward.app")
                    .frame(maxWidth: .infinity)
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
        .accessibilityLabel("Session Trash")
    }
}

private struct TrashRow: View {
    @Environment(SortSession.self) private var session
    let file: SortSession.TrashedFile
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

            Button {
                withAnimation { session.restore(file) }
            } label: {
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
            Button("Put Back") { session.restore(file) }
            Button("Show in Trash") { session.reveal(file) }
        }
        .task(id: file.id) {
            if let url = file.trashURL {
                thumbnail = await PreviewCache.shared.image(for: file.item, at: url, size: .thumbnail)
            }
        }
    }
}
