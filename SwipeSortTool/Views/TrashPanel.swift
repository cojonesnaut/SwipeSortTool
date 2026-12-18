import SwiftUI

/// Inspector listing every file moved to the Trash in this session, with Put Back.
struct TrashPanel: View {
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
                List {
                    Section {
                        ForEach(session.trashed.reversed()) { file in
                            TrashRow(file: file)
                        }
                    } header: {
                        Text("\(session.trashed.count) \(session.trashed.count == 1 ? "file" : "files") · \(Formatting.bytes(session.trashedBytes))")
                    }
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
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
        .navigationTitle("Session Trash")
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
            }
            .buttonStyle(.borderless)
            .help("Put back")
        }
        .padding(.vertical, 2)
        .contextMenu {
            Button("Put Back") { session.restore(file) }
            Button("Show in Trash") { session.reveal(file) }
        }
        .task(id: file.id) {
            if let url = file.trashURL {
                thumbnail = await PreviewCache.shared.image(for: url, kind: file.item.kind, size: .thumbnail)
            }
        }
    }
}
