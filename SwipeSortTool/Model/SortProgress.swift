import CryptoKit
import Foundation

/// Remembers which files of a folder were already sorted, so opening the folder again shows
/// only what's left.
///
/// Each folder has its own file in Application Support with a line for every file kept or moved
/// within the folder, and another when that is undone. Lines are added as decisions are made, so
/// quitting loses nothing. File names aren't stored, only hashes of them.
enum SortProgress {
    /// What a sorted file is recognised by: its number on the disk, which stays the same when it
    /// is renamed or moved, and its path, which stays the same when an app saves it as a new file.
    /// Both go with its creation date, so another file in its place isn't taken for it.
    struct Mark: Sendable {
        fileprivate let folder: URL
        fileprivate let keys: [String]
    }

    /// The files not sorted yet. Files picked on their own, without their folder, always count.
    static func unsorted(_ items: [SortItem]) -> [SortItem] {
        let folders = Set(items.compactMap(\.root)).map { ($0, Folder($0)) }
        let done = Dictionary(uniqueKeysWithValues: folders.map { ($0.0, (folder: $0.1, keys: load($0.1))) })
        return items.filter { item in
            guard let root = item.root, let (folder, keys) = done[root], !keys.isEmpty else { return true }
            return folder.keys(for: item.url, id: item.fileID, created: item.created).allSatisfy { !keys.contains($0) }
        }
    }

    /// A file that was kept, or moved to `destination`.
    struct Sorted {
        let item: SortItem
        var destination: URL?
    }

    /// Remembers these files and returns what was noted, by item. Nothing is for a file picked on
    /// its own or one that has left its folder.
    static func add(_ files: [Sorted]) throws -> [UUID: Mark] {
        var folders: [URL: Folder] = [:]
        var marks: [UUID: Mark] = [:]
        for file in files {
            guard let root = file.item.root else { continue }
            let folder = folders[root] ?? Folder(root)
            folders[root] = folder
            if let destination = file.destination {
                guard folder.path(of: destination) != nil else { continue }
                let values = try? destination.resourceValues(forKeys: [.fileIdentifierKey, .creationDateKey])
                marks[file.item.id] = Mark(folder: root, keys: folder.keys(for: destination, id: values?.fileIdentifier, created: values?.creationDate))
            } else {
                marks[file.item.id] = Mark(folder: root, keys: folder.keys(for: file.item.url, id: file.item.fileID, created: file.item.created))
            }
        }
        try write("+", Array(marks.values))
        return marks
    }

    static func remove(_ marks: [Mark]) throws { try write("-", marks) }

    /// Forgets everything about these folders, so all their files show again.
    static func forget(_ folders: [URL]) throws {
        for folder in folders {
            let file = Folder(folder).file
            if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
        }
    }

    // MARK: Storage

    private static let directory = URL.applicationSupportDirectory
        .appending(path: Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName)
        .appending(path: "Progress")

    private static func load(_ folder: Folder) -> Set<String> {
        guard let text = try? String(contentsOf: folder.file, encoding: .utf8) else { return [] }
        var done = Set<String>()
        for line in text.split(separator: "\n") {
            let keys = line.split(separator: " ").map(String.init)
            switch keys.first {
            case "+": done.formUnion(keys.dropFirst())
            case "-": done.subtract(keys.dropFirst())
            default: break
            }
        }
        return done
    }

    private static func write(_ sign: String, _ marks: [Mark]) throws {
        let fm = FileManager.default
        for (folder, marks) in Dictionary(grouping: marks, by: \.folder) {
            let file = Folder(folder).file
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            if !fm.fileExists(atPath: file.path) { try Data().write(to: file) }
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.seekToEnd()
            let lines = marks.map { "\(sign) \($0.keys.joined(separator: " "))\n" }.joined()
            try handle.write(contentsOf: Data(lines.utf8))
        }
    }

    /// An opened folder, by the paths its files may be listed under.
    private struct Folder {
        private let paths: [String]
        let file: URL

        init(_ url: URL) {
            let real = url.resolvingSymlinksInPath().path
            paths = Array(Set([url.standardizedFileURL.path, real]))
            file = SortProgress.directory.appending(path: SortProgress.hash(real))
        }

        /// The path within the folder, or nil for a file outside it.
        func path(of url: URL) -> String? {
            within(url.standardizedFileURL.path) ?? within(url.resolvingSymlinksInPath().path)
        }

        private func within(_ file: String) -> String? {
            for path in paths {
                let prefix = path.hasSuffix("/") ? path : path + "/"
                if file.hasPrefix(prefix) { return String(file.dropFirst(prefix.count)) }
            }
            return nil
        }

        func keys(for url: URL, id: UInt64?, created: Date?) -> [String] {
            let date = created.map { String(Int64(($0.timeIntervalSince1970 * 1000).rounded())) } ?? "0"
            let path = SortProgress.hash(path(of: url) ?? url.path)
            return ["\(path)@\(date)"] + (id.map { ["\($0)@\(date)"] } ?? [])
        }
    }

    private static func hash(_ path: String) -> String {
        SHA256.hash(data: Data(path.precomposedStringWithCanonicalMapping.utf8)).prefix(12)
            .map { String(format: "%02x", $0) }.joined()
    }
}
