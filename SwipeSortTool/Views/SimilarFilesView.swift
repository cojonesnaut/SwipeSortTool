import SwiftUI

/// Lists files that have something in common with the current one, to decide about together.
struct SimilarFilesView: View {
    @Environment(SortSession.self) private var session
    let groups: [FileGroup]
    @State private var groupID: FileGroup.ID?
    /// The files taken off the list.
    @State private var spared: Set<UUID> = []

    private var group: FileGroup? { groups.first { $0.id == groupID } ?? groups.first }

    var body: some View {
        let items = group?.items ?? []
        let chosen = items.filter { !spared.contains($0.id) }

        VStack(alignment: .leading, spacing: 14) {
            Text("Several Files at Once")
                .font(.title3.weight(.semibold))

            Picker("Files", selection: Binding(get: { group?.id }, set: { groupID = $0 })) {
                ForEach(groups) { Text($0.title).tag(Optional($0.id)) }
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()

            list(items)

            HStack {
                Text("\(chosen.count.formatted()) of \(items.count.formatted()) chosen · \(Formatting.bytes(chosen.reduce(0) { $0 + $1.size }))")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Spacer()
                Button(spared.isEmpty ? "Choose None" : "Choose All") {
                    spared = spared.isEmpty ? Set(items.map(\.id)) : []
                }
                .buttonStyle(.link)
            }

            Divider()

            if session.isMovingFile {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(session.fileMoveStatus)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .frame(height: 24)
            } else {
                buttons(chosen)
                    .frame(height: 24)
            }
        }
        .padding(22)
        .frame(width: 580)
        .disabled(session.isMovingFile)
        .interactiveDismissDisabled(session.isMovingFile)
    }

    private func list(_ items: [SortItem]) -> some View {
        List(items) { item in
            Toggle(isOn: Binding(
                get: { !spared.contains(item.id) },
                set: { if $0 { spared.remove(item.id) } else { spared.insert(item.id) } }
            )) {
                HStack(spacing: 8) {
                    Image(systemName: item.kind.symbol)
                        .foregroundStyle(.secondary)
                        .frame(width: 18)
                    Text(item.name)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 12)
                    Text(item.folder)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.head)
                    Text(Formatting.bytes(item.size))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 70, alignment: .trailing)
                }
            }
            .help(Formatting.abbreviatedPath(item.url))
            .contextMenu {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
                Button("Open in Default App") { NSWorkspace.shared.open(item.url) }
            }
        }
        .listStyle(.bordered)
        .frame(height: 260)
    }

    /// The same choices as for one card. None of them is the default, so Return decides nothing.
    private func buttons(_ chosen: [SortItem]) -> some View {
        HStack(spacing: 10) {
            Button("Cancel", role: .cancel) { session.closeSimilar() }
                .keyboardShortcut(.cancelAction)
            Spacer()
            Group {
                Button("Later") { decide(.skip, chosen) }
                if !session.pinnedFolders.isEmpty {
                    Menu("Move to") {
                        ForEach(session.pinnedFolders, id: \.self) { folder in
                            Button(folder.lastPathComponent) { decide(.move, chosen, to: folder) }
                        }
                    }
                    .fixedSize()
                }
                Button("Keep \(chosen.count.formatted())") { decide(.keep, chosen) }
                Button("Move \(chosen.count.formatted()) to Trash") { decide(.delete, chosen) }
            }
            .disabled(chosen.isEmpty)
        }
    }

    private func decide(_ decision: Decision, _ chosen: [SortItem], to folder: URL? = nil) {
        Task { await session.decideSeveral(chosen, as: decision, to: folder) }
    }
}
