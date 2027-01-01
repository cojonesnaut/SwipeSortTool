import Foundation

/// Finds folders with nothing in them.
///
/// A folder counts as empty when it holds only other empty folders and the file Finder keeps its
/// view settings in. Anything else in it, hidden or not, means it isn't. Packages, hidden and
/// system folders, other disks and folders that can't be read are left alone.
enum EmptyFolders {
    private static let keys: Set<URLResourceKey> = [
        .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .isHiddenKey, .isVolumeKey,
    ]

    /// The empty folders inside `roots`, never the roots themselves or the folders to keep. One
    /// that holds others is listed once, for all of them.
    static func find(in roots: [URL], keeping kept: [URL]) throws -> [URL] {
        let kept = paths(roots + kept)
        var found: [URL] = []
        for root in roots {
            // Says why when the folder itself can't be read.
            _ = try FileManager.default.contentsOfDirectory(atPath: root.path)
            _ = try visit(root, keeping: kept, found: &found)
        }
        var seen = Set<String>()
        return found
            .filter { seen.insert($0.resolvingSymlinksInPath().path).inserted }
            .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    static func isEmpty(_ folder: URL, keeping kept: [URL]) -> Bool {
        guard isOrdinaryFolder(folder) else { return false }
        var inside: [URL] = []
        return (try? visit(folder, keeping: paths(kept), found: &inside)) ?? false
    }

    /// The folders macOS gives every user, which are often empty and should stay.
    static let standard: [URL] = {
        let places: [FileManager.SearchPathDirectory] = [
            .desktopDirectory, .documentDirectory, .downloadsDirectory, .moviesDirectory,
            .musicDirectory, .picturesDirectory, .sharedPublicDirectory,
        ]
        let folders = places.flatMap { FileManager.default.urls(for: $0, in: .userDomainMask) }
        return folders + FileManager.default.urls(for: .sharedPublicDirectory, in: .userDomainMask).map { $0.appending(path: "Drop Box") }
    }()

    private static func paths(_ folders: [URL]) -> Set<String> {
        Set((folders + standard).map { $0.resolvingSymlinksInPath().path })
    }

    /// Whether `folder` is empty and may go. When it isn't, the empty folders in it are added to
    /// `found`.
    private static func visit(_ folder: URL, keeping kept: Set<String>, found: inout [URL]) throws -> Bool {
        try Task.checkCancellation()
        guard let contents = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys)) else {
            return false
        }
        var isEmpty = true
        var emptyInside: [URL] = []
        for url in contents {
            if isOrdinaryFolder(url) {
                if try visit(url, keeping: kept, found: &found) { emptyInside.append(url) } else { isEmpty = false }
            } else if url.lastPathComponent != ".DS_Store" {
                isEmpty = false
            }
        }
        if isEmpty, !kept.contains(folder.resolvingSymlinksInPath().path) { return true }
        found += emptyInside
        return false
    }

    private static func isOrdinaryFolder(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: keys) else { return false }
        return values.isDirectory == true && values.isPackage != true && values.isSymbolicLink != true
            && values.isHidden != true && values.isVolume != true
            && !FolderScanner.skippedFolderNames.contains(url.lastPathComponent)
    }
}
