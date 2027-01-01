import Foundation

/// Files still to be sorted that have something in common, to decide about together.
struct FileGroup: Identifiable {
    let title: String
    let items: [SortItem]
    var id: String { title }

    private static let installers: Set<String> = ["dmg", "pkg", "mpkg", "xip"]
    private static let archives: Set<String> = ["zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "tbz", "xz"]

    /// The groups `item` is in, from files of its type to everything left. Each has at least two
    /// files, and no two hold the same ones.
    static func like(_ item: SortItem, in left: [SortItem]) -> [FileGroup] {
        let ext = item.url.pathExtension.lowercased()
        let folder = item.url.deletingLastPathComponent().path
        let name = item.url.deletingLastPathComponent().lastPathComponent

        var groups: [FileGroup] = []
        func add(_ noun: String, _ belongs: (SortItem) -> Bool) {
            let items = left.filter(belongs)
            guard items.count > 1, !groups.contains(where: { $0.items.count == items.count && $0.items.map(\.id) == items.map(\.id) }) else { return }
            groups.append(FileGroup(title: "\(items.count.formatted()) \(noun)", items: items))
        }

        if installers.contains(ext) {
            add("installers") { installers.contains($0.url.pathExtension.lowercased()) }
        } else if archives.contains(ext) {
            add("archives") { archives.contains($0.url.pathExtension.lowercased()) }
        } else {
            switch item.kind {
            case .image, .animatedImage: add("images") { $0.kind == .image || $0.kind == .animatedImage }
            case .video: add("videos") { $0.kind == .video }
            case .audio: add("audio files") { $0.kind == .audio }
            case .pdf, .text, .other: break
            }
        }
        add(ext.isEmpty ? "files without an extension" : ".\(ext) files") { $0.url.pathExtension.lowercased() == ext }
        add("files in “\(name)”") { $0.url.deletingLastPathComponent().path == folder }
        add("files in “\(name)” and its subfolders") { $0.url.path.hasPrefix(folder + "/") }
        add("files left, all of them") { _ in true }
        return groups
    }
}
