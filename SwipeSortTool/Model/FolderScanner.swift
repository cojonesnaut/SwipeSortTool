import Foundation
import UniformTypeIdentifiers

/// Walks folders and collects the files to sort.
///
/// Hidden files, app bundles and other packages, symbolic links and well-known
/// system or developer folders are skipped.
enum FolderScanner {
    static let skippedFolderNames: Set<String> = [
        "Library", "System", "Applications", "Volumes", "private", "cores",
        "node_modules", "DerivedData", "Pods", "__pycache__", "bower_components",
        "$RECYCLE.BIN", "System Volume Information",
    ]

    private static let keys: [URLResourceKey] = [
        .isRegularFileKey, .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey,
        .fileSizeKey, .creationDateKey, .contentModificationDateKey,
        .contentTypeKey, .localizedTypeDescriptionKey, .fileIdentifierKey,
    ]

    enum ScanError: LocalizedError {
        case unreadable(String)

        var errorDescription: String? {
            switch self {
            case .unreadable(let name): "“\(name)” couldn’t be read. Check that the app has permission to open it."
            }
        }
    }

    static func scan(
        _ roots: [URL],
        options: ScanOptions,
        progress: @Sendable (Int) -> Void
    ) throws -> [SortItem] {
        let fm = FileManager.default
        let keySet = Set(keys)
        var items: [SortItem] = []
        var seen = Set<String>()
        var counted = 0

        func consider(_ url: URL, values: URLResourceValues, base: URL, root: URL?) {
            guard values.isRegularFile == true, values.isSymbolicLink != true else { return }
            guard seen.insert(url.standardizedFileURL.path).inserted else { return }
            counted += 1
            if counted % 50 == 0 { progress(counted) }
            items.append(makeItem(url, values: values, base: base, root: root))
        }

        for root in roots {
            try Task.checkCancellation()
            let rootValues = try? root.resourceValues(forKeys: keySet)
            let isFolder = rootValues?.isDirectory == true && rootValues?.isPackage != true

            guard isFolder else {
                if let rootValues {
                    consider(root, values: rootValues, base: root.deletingLastPathComponent(), root: nil)
                }
                continue
            }

            var enumeratorOptions: FileManager.DirectoryEnumerationOptions = [.skipsHiddenFiles, .skipsPackageDescendants]
            if !options.includeSubfolders { enumeratorOptions.insert(.skipsSubdirectoryDescendants) }

            guard let enumerator = fm.enumerator(
                at: root,
                includingPropertiesForKeys: keys,
                options: enumeratorOptions,
                errorHandler: { _, _ in true }
            ) else {
                throw ScanError.unreadable(root.lastPathComponent)
            }

            for case let url as URL in enumerator {
                try Task.checkCancellation()
                guard let values = try? url.resourceValues(forKeys: keySet) else { continue }
                if values.isDirectory == true {
                    if values.isPackage == true || skippedFolderNames.contains(url.lastPathComponent) {
                        enumerator.skipDescendants()
                    }
                    continue
                }
                consider(url, values: values, base: root, root: root)
            }
        }

        progress(counted)
        items = items.filter { options.filter.includes($0.kind) }
        if let date = options.olderThan { items = items.filter { $0.isOlder(than: date) } }
        sort(&items, by: options.order)
        return items
    }

    private static func makeItem(_ url: URL, values: URLResourceValues, base: URL, root: URL?) -> SortItem {
        let (kind, typeName) = type(of: url, values: values)
        return SortItem(
            id: UUID(),
            url: url,
            folder: relativeFolder(of: url, base: base),
            root: root,
            fileID: values.fileIdentifier,
            size: Int64(values.fileSize ?? 0),
            created: values.creationDate,
            modified: values.contentModificationDate,
            kind: kind,
            typeName: typeName
        )
    }

    /// How a file is previewed, and what its type is called.
    static func type(of url: URL, values: URLResourceValues? = nil) -> (FileKind, String) {
        let values = values ?? (try? url.resourceValues(forKeys: [.contentTypeKey, .localizedTypeDescriptionKey]))
        let ext = url.pathExtension.lowercased()
        let type = values?.contentType ?? UTType(filenameExtension: ext)
        return (FileKind(type: type, pathExtension: ext),
                values?.localizedTypeDescription ?? type?.localizedDescription ?? ext.uppercased())
    }

    private static func relativeFolder(of url: URL, base: URL) -> String {
        let parent = url.deletingLastPathComponent().standardizedFileURL.path
        let candidates = [base.standardizedFileURL.path, base.resolvingSymlinksInPath().path]
        let baseName = base.lastPathComponent
        for prefix in candidates where parent.hasPrefix(prefix) {
            let rest = parent.dropFirst(prefix.count).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            return rest.isEmpty ? baseName : "\(baseName)/\(rest)"
        }
        return url.deletingLastPathComponent().lastPathComponent
    }

    private static func sort(_ items: inout [SortItem], by order: SortOrder) {
        switch order {
        case .newestFirst:
            items.sort { ($0.displayDate ?? .distantPast) > ($1.displayDate ?? .distantPast) }
        case .oldestFirst:
            items.sort { ($0.displayDate ?? .distantFuture) < ($1.displayDate ?? .distantFuture) }
        case .largestFirst:
            items.sort { $0.size > $1.size }
        case .smallestFirst:
            items.sort { $0.size < $1.size }
        case .name:
            items.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .shuffled:
            items.shuffle()
        }
    }
}
