import SwiftUI

/// Lists the empty folders found, to move to the Trash together.
struct EmptyFoldersView: View {
    @Environment(SortSession.self) private var session
    let search: SortSession.EmptyFolderSearch
    /// The folders taken off the list.
    @State private var spared: Set<URL> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(.title3.weight(.semibold))

            if !search.trashed.isEmpty {
                Text("You can put them back here, or later from Finder’s Trash.")
                    .foregroundStyle(.secondary)
            } else if let found = search.found {
                if found.isEmpty {
                    Text("Folders you pinned, hidden folders and system folders aren’t looked at.")
                        .foregroundStyle(.secondary)
                } else {
                    Text("Each holds nothing, or only other empty folders. Folders you pinned aren’t listed.")
                        .foregroundStyle(.secondary)
                    list(found)
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
            }

            if let problem = search.problem {
                Label(problem, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            buttons
        }
        .padding(22)
        .frame(width: 480)
        .interactiveDismissDisabled(session.isTrashingFolders)
    }

    private var title: String {
        if !search.trashed.isEmpty { return "\(Self.count(search.trashed.count)) moved to the Trash" }
        guard let found = search.found else { return "Looking for empty folders in “\(search.name)”…" }
        return found.isEmpty ? "No empty folders in “\(search.name)”" : "\(Self.count(found.count)) in “\(search.name)”"
    }

    static func count(_ number: Int) -> String {
        number == 1 ? "1 empty folder" : "\(number.formatted()) empty folders"
    }

    private func list(_ found: [URL]) -> some View {
        List(found, id: \.self) { folder in
            Toggle(isOn: Binding(
                get: { !spared.contains(folder) },
                set: { if $0 { spared.remove(folder) } else { spared.insert(folder) } }
            )) {
                Label(path(of: folder), systemImage: "folder")
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .help(Formatting.abbreviatedPath(folder))
            .contextMenu {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
            }
        }
        .listStyle(.bordered)
        .frame(height: min(CGFloat(found.count) * 28 + 20, 280))
        .disabled(session.isTrashingFolders)
    }

    /// The path within the folder looked in, or the whole path when there are several of those.
    private func path(of folder: URL) -> String {
        if search.roots.count == 1, let root = search.roots.first {
            let prefix = root.standardizedFileURL.path + "/", path = folder.standardizedFileURL.path
            if path.hasPrefix(prefix) { return String(path.dropFirst(prefix.count)) }
        }
        return Formatting.abbreviatedPath(folder)
    }

    private var buttons: some View {
        let chosen = (search.found ?? []).filter { !spared.contains($0) }
        return HStack {
            Spacer()
            if !search.trashed.isEmpty {
                Button("Put Back") { Task { await session.putBackEmptyFolders() } }
                Button("Done") { session.closeEmptyFolders() }
                    .keyboardShortcut(.defaultAction)
            } else if search.found?.isEmpty == true {
                Button("Done") { session.closeEmptyFolders() }
                    .keyboardShortcut(.defaultAction)
            } else {
                Button("Cancel", role: .cancel) { session.closeEmptyFolders() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(session.isTrashingFolders)
                Button(chosen.count == 1 ? "Move 1 Folder to Trash" : "Move \(chosen.count.formatted()) Folders to Trash") {
                    Task { await session.trashEmptyFolders(chosen) }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(chosen.isEmpty || session.isTrashingFolders)
            }
        }
    }
}
