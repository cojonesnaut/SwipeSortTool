import Foundation

/// What was moved to the Trash since the app was first used, less what was put back.
struct FreedSpace: Equatable {
    private(set) var bytes: Int64
    private(set) var files: Int

    private static let bytesKey = "freedBytes"
    private static let filesKey = "freedFiles"

    static func load() -> FreedSpace {
        let defaults = UserDefaults.standard
        return FreedSpace(bytes: Int64(defaults.integer(forKey: bytesKey)), files: defaults.integer(forKey: filesKey))
    }

    mutating func add(_ sizes: [Int64]) { change(by: sizes.reduce(0, +), files: sizes.count) }
    mutating func takeBack(_ sizes: [Int64]) { change(by: -sizes.reduce(0, +), files: -sizes.count) }

    private mutating func change(by size: Int64, files count: Int) {
        bytes = max(bytes + size, 0)
        files = max(files + count, 0)
        UserDefaults.standard.set(Int(bytes), forKey: Self.bytesKey)
        UserDefaults.standard.set(files, forKey: Self.filesKey)
    }
}
