import Foundation

/// A file moved to the Trash from the app.
struct TrashedFile: Identifiable, Codable, Sendable {
    let item: SortItem
    /// Where the file ended up inside the Trash, used to put it back.
    let trashURL: URL?
    let date: Date
    /// Whether it came from sorting a folder, which shows only what wasn't decided about before.
    let whileSorting: Bool
    private let stamp: Stamp?

    var id: UUID { item.id }

    init(item: SortItem, trashURL: URL?, whileSorting: Bool) {
        self.item = item
        self.trashURL = trashURL
        self.whileSorting = whileSorting
        date = .now
        if let trashURL, case .file(let stamp, _) = Self.look(at: trashURL) { self.stamp = stamp } else { stamp = nil }
    }

    /// Whether the file has left the Trash: it was emptied, or put back in Finder. A file that
    /// can't be looked at, or whose disk isn't connected, may still be there.
    var isGone: Bool {
        guard let trashURL else { return false }
        switch Self.look(at: trashURL) {
        case .file(let found, _): return stamp.map { !$0.matches(found) } ?? false
        case .missing: return !isDiskMissing
        case .unknown: return false
        }
    }

    /// Whether the file is on a disk that isn't connected.
    var isDiskMissing: Bool {
        guard let parts = trashURL?.pathComponents, parts.count > 2, parts[1] == "Volumes" else { return false }
        return !FileManager.default.fileExists(atPath: "/Volumes/\(parts[2])")
    }

    /// Tells the file from another one that got its name in the Trash later.
    private struct Stamp: Codable {
        let number: UInt64
        let modified: Int

        /// Some disks number a file anew, and editing it changes its date, but not both at once.
        func matches(_ other: Stamp) -> Bool { number == other.number || modified == other.modified }
    }

    private enum Look { case file(Stamp, size: Int64), missing, unknown }

    private static func look(at url: URL) -> Look {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return errno == ENOENT || errno == ENOTDIR ? .missing : .unknown }
        return .file(Stamp(number: UInt64(info.st_ino), modified: info.st_mtimespec.tv_sec * 1_000_000_000 + info.st_mtimespec.tv_nsec),
                     size: Int64(info.st_size))
    }

    enum Deletion: Sendable {
        case deleted
        /// It had left the Trash already.
        case gone
        /// It's still in the Trash, for this reason.
        case left(String)
    }

    /// Deletes the file for good. As it can't be brought back, this is stricter than `isGone`: only
    /// a file in the Trash goes, and only when it is the one moved there, unchanged since.
    func delete() -> Deletion {
        guard let trashURL, trashURL.pathComponents.dropLast().contains(where: { $0 == ".Trash" || $0 == ".Trashes" }) else {
            return .left("“\(item.name)” couldn’t be found in the Trash.")
        }
        if isDiskMissing { return .left("“\(item.name)” is in the Trash of a disk that isn’t connected.") }
        switch Self.look(at: trashURL) {
        case .missing:
            return .gone
        case let .file(found, size):
            guard let stamp, stamp.modified == found.modified, stamp.number == found.number || item.size == size else {
                return isGone ? .gone : .left("“\(item.name)” has changed since it was moved to the Trash.")
            }
            // Unlike FileManager, this never deletes a folder with everything in it.
            if unlink(trashURL.path) == 0 { return .deleted }
            return errno == ENOENT ? .gone : .left("“\(item.name)”: \(String(cString: strerror(errno))).")
        case .unknown:
            return .left("“\(item.name)” couldn’t be read.")
        }
    }
}

/// Remembers the files moved to the Trash, so they can be put back in a later session.
///
/// The list is a file in Application Support with a line for every file, and another with just
/// its id once it is no longer in the Trash.
enum TrashLog {
    private static let file = URL.applicationSupportDirectory
        .appending(path: Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName)
        .appending(path: "Trash.jsonl")

    /// Keeps the lines in order, off the main thread.
    private static let queue = DispatchQueue(label: "TrashLog", qos: .userInitiated)

    static func add(_ files: [TrashedFile]) {
        append {
            let encoder = JSONEncoder()
            // One whose place in the Trash isn't known can't be put back, or be seen to be gone.
            return files.filter { $0.trashURL != nil }.compactMap { try? encoder.encode($0) }
        }
    }

    static func remove(_ ids: [UUID]) {
        append { ids.map { Data($0.uuidString.utf8) } }
    }

    /// Waits until everything is written.
    static func finish() { queue.sync {} }

    /// The files still in the Trash, oldest first.
    static func load() -> [TrashedFile] {
        queue.sync {
            guard let data = try? Data(contentsOf: file) else { return [] }
            let lines = data.split(separator: UInt8(ascii: "\n"))
            let decoder = JSONDecoder()
            var files: [UUID: TrashedFile] = [:]
            for line in lines {
                if let id = UUID(uuidString: String(decoding: line, as: UTF8.self)) {
                    files[id] = nil
                } else if let file = try? decoder.decode(TrashedFile.self, from: line) {
                    files[file.id] = file
                }
            }
            let all = files.values.sorted { $0.date < $1.date }
            let gone = gone(in: all)
            let left = all.filter { gone[$0.id] == nil }
            if left.count < lines.count {
                let encoder = JSONEncoder()
                let kept = left.compactMap { try? encoder.encode($0) }
                try? text(kept).write(to: file, options: .atomic)
            }
            return left
        }
    }

    /// The files no longer in the Trash, by id, with the date each was moved there.
    static func gone(in files: [TrashedFile]) -> [UUID: Date] {
        var gone: [UUID: Date] = [:]
        var places = Set<String>()
        for file in files.reversed() {
            // A file put back in Finder and moved to the Trash again is listed once.
            let isListed = file.trashURL.map { !places.insert($0.path).inserted } ?? false
            if isListed || file.isGone { gone[file.id] = file.date }
        }
        return gone
    }

    /// When the list can't be saved, the files can still be put back from Finder's Trash.
    private static func append(_ lines: @escaping @Sendable () -> [Data]) {
        queue.async {
            let lines = lines()
            guard !lines.isEmpty else { return }
            let fm = FileManager.default
            try? fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !fm.fileExists(atPath: file.path) { try? Data().write(to: file) }
            guard let handle = try? FileHandle(forWritingTo: file) else { return }
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: text(lines))
        }
    }

    private static func text(_ lines: [Data]) -> Data {
        lines.reduce(into: Data()) { $0 += $1 + [UInt8(ascii: "\n")] }
    }
}
