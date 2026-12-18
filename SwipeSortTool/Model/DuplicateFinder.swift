import CryptoKit
import Foundation

/// A set of files whose contents are byte-for-byte identical.
struct DuplicateGroup: Identifiable, Hashable, Sendable {
    let id: UUID
    /// SHA-256 of the contents, as hex.
    let digest: String
    let size: Int64
    /// Every copy, the one suggested for keeping first.
    let items: [SortItem]

    var suggestedKeep: SortItem { items[0] }
    var copies: ArraySlice<SortItem> { items.dropFirst() }
}

/// How far a duplicate scan has got.
enum DuplicateProgress: Sendable, Equatable {
    /// Walking the folders; the number of files found so far.
    case listing(Int)
    /// Reading files that might be copies of each other.
    case comparing(done: Int, total: Int)
}

/// Finds files with identical contents.
///
/// Files are compared by size first, then by a sample of their first and last bytes,
/// and only then by a SHA-256 of the whole file, so most files are never read in full.
/// Empty files and hard links to the same file are never reported as copies.
enum DuplicateFinder {
    /// Bytes read from each end of a file for the quick comparison.
    private static let sampleLength = 16 * 1024
    private static let chunkLength = 1024 * 1024

    static func scan(
        _ roots: [URL],
        options: ScanOptions,
        minimumSize: Int64,
        progress: @escaping @Sendable (DuplicateProgress) -> Void
    ) throws -> [DuplicateGroup] {
        let items = try FolderScanner.scan(roots, options: options) { progress(.listing($0)) }
        return try groups(in: items, minimumSize: minimumSize, progress: progress)
    }

    static func groups(
        in items: [SortItem],
        minimumSize: Int64,
        progress: @escaping @Sendable (DuplicateProgress) -> Void
    ) throws -> [DuplicateGroup] {
        // 1. Same size. Hard links share their bytes on disk, so only one of each counts.
        var bySize: [Int64: [SortItem]] = [:]
        var seenFiles = Set<FileIdentity>()
        for item in items where item.size > 0 && item.size >= minimumSize {
            if let identity = FileIdentity(item.url), !seenFiles.insert(identity).inserted { continue }
            bySize[item.size, default: []].append(item)
        }
        let candidates = bySize.values.filter { $0.count > 1 }
        let total = candidates.reduce(0) { $0 + $1.count }
        var done = 0
        var lastReport = Date.distantPast

        func advance(_ count: Int = 1) {
            done += count
            let now = Date()
            if done == total || now.timeIntervalSince(lastReport) > 0.05 {
                lastReport = now
                progress(.comparing(done: done, total: total))
            }
        }
        progress(.comparing(done: 0, total: total))

        var groups: [DuplicateGroup] = []
        for sameSize in candidates {
            try Task.checkCancellation()

            // 2. Same first and last bytes. Small files are read whole here, so the sample is the digest.
            var bySample: [Data: [SortItem]] = [:]
            for item in sameSize {
                try Task.checkCancellation()
                if let sample = try? sample(of: item.url, size: item.size) {
                    bySample[sample, default: []].append(item)
                }
            }

            for sameSample in bySample.values {
                guard sameSample.count > 1 else {
                    advance(sameSample.count)
                    continue
                }
                // 3. Same SHA-256 of the whole file.
                var byDigest: [String: [SortItem]] = [:]
                for item in sameSample {
                    try Task.checkCancellation()
                    if let digest = try? digest(of: item.url) {
                        byDigest[digest, default: []].append(item)
                    }
                    advance()
                }
                for (digest, members) in byDigest where members.count > 1 {
                    groups.append(DuplicateGroup(
                        id: UUID(),
                        digest: digest,
                        size: members[0].size,
                        items: rankedForKeeping(members)
                    ))
                }
            }
            // Files dropped at the sample step still count as compared.
            let sampled = bySample.values.reduce(0) { $0 + $1.count }
            if sampled < sameSize.count { advance(sameSize.count - sampled) }
        }

        // Biggest savings first.
        groups.sort {
            let a = $0.size * Int64($0.items.count - 1), b = $1.size * Int64($1.items.count - 1)
            return a != b ? a > b : $0.suggestedKeep.name.localizedStandardCompare($1.suggestedKeep.name) == .orderedAscending
        }
        return groups
    }

    /// Whether `url` still holds the bytes it was grouped by. Checked right before a copy is trashed.
    static func matches(_ url: URL, digest: String, size: Int64) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
              Int64(values.fileSize ?? -1) == size else { return false }
        return (try? self.digest(of: url)) == digest
    }

    // MARK: Reading

    private static func sample(of url: URL, size: Int64) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        if size <= Int64(sampleLength * 2) {
            return try handle.readToEnd() ?? Data()
        }
        var data = try handle.read(upToCount: sampleLength) ?? Data()
        try handle.seek(toOffset: UInt64(size) - UInt64(sampleLength))
        data.append(try handle.read(upToCount: sampleLength) ?? Data())
        return data
    }

    static func digest(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            try Task.checkCancellation()
            let chunk = try autoreleasepool { try handle.read(upToCount: chunkLength) }
            guard let chunk, !chunk.isEmpty else { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Choosing the copy to keep

    /// Orders copies so the one most likely to be the original comes first: one outside
    /// Downloads and the Trash, whose name doesn't look like a copy, made earliest, in the
    /// shallowest folder, with the shortest name. The path breaks any tie left.
    static func rankedForKeeping(_ items: [SortItem]) -> [SortItem] {
        items.sorted { lhs, rhs in
            let a = rank(lhs), b = rank(rhs)
            if a.inDownloads != b.inDownloads { return !a.inDownloads }
            if a.looksLikeCopy != b.looksLikeCopy { return !a.looksLikeCopy }
            if a.date != b.date { return a.date < b.date }
            if a.depth != b.depth { return a.depth < b.depth }
            if a.nameLength != b.nameLength { return a.nameLength < b.nameLength }
            return lhs.url.path.localizedStandardCompare(rhs.url.path) == .orderedAscending
        }
    }

    private struct Rank {
        let inDownloads: Bool
        let looksLikeCopy: Bool
        let date: Date
        let depth: Int
        let nameLength: Int
    }

    private static let downloadsPath = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)
        .first.map { $0.standardizedFileURL.path + "/" }

    private static func rank(_ item: SortItem) -> Rank {
        let path = item.url.standardizedFileURL.path
        return Rank(
            inDownloads: downloadsPath.map { path.hasPrefix($0) } ?? false,
            looksLikeCopy: looksLikeCopy(item.url.deletingPathExtension().lastPathComponent),
            date: item.displayDate ?? .distantFuture,
            depth: item.url.pathComponents.count,
            nameLength: item.name.count
        )
    }

    /// Whether `name` (without its extension) ends the way Finder, browsers and other apps
    /// name a second copy: "Report copy", "Report copy 2", "Report (1)", "Report-1", "Report 2",
    /// "Copy of Report".
    static func looksLikeCopy(_ name: String) -> Bool {
        let lower = name.lowercased()
        if lower.hasPrefix("copy of ") { return true }
        if lower.hasSuffix(" copy") || lower.hasSuffix("_copy") || lower.hasSuffix("-copy") || lower.hasSuffix("(copy)") {
            return true
        }

        let words = lower.split(separator: " ")
        guard words.count > 1, let last = words.last else {
            return endsInDashNumber(lower)
        }
        // "(2)"
        if last.hasPrefix("("), last.hasSuffix(")"), last.count > 2, last.dropFirst().dropLast().allSatisfy(\.isNumber) {
            return true
        }
        // "copy 2", or a single trailing digit, " 2", which Finder adds with Keep Both.
        if last.allSatisfy(\.isNumber) {
            return words[words.count - 2] == "copy" || last.count == 1
        }
        return endsInDashNumber(lower)
    }

    /// "report-1", the form some browsers use.
    private static func endsInDashNumber(_ name: String) -> Bool {
        guard let dash = name.lastIndex(of: "-") else { return false }
        let tail = name[name.index(after: dash)...]
        return !tail.isEmpty && tail.count <= 2 && tail.allSatisfy(\.isNumber) && dash != name.startIndex
    }
}

/// Device and inode of a file, so hard links to one file are recognised.
private struct FileIdentity: Hashable {
    let device: UInt64
    let inode: UInt64

    init?(_ url: URL) {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        device = UInt64(bitPattern: Int64(info.st_dev))
        inode = UInt64(info.st_ino)
    }
}
