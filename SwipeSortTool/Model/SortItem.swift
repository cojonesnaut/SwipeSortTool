import Foundation
import UniformTypeIdentifiers

/// What the user decided to do with a file.
enum Decision: String, Sendable, Hashable {
    case keep
    case delete
    case skip
    /// Moved into one of the pinned folders.
    case move

    var title: String {
        switch self {
        case .keep: "Keep"
        case .delete: "Trash"
        case .skip: "Later"
        case .move: "Move"
        }
    }

    var stamp: String {
        switch self {
        case .keep: "KEEP"
        case .delete: "TRASH"
        case .skip: "LATER"
        case .move: "MOVE"
        }
    }

    var symbol: String {
        switch self {
        case .keep: "checkmark"
        case .delete: "trash"
        case .skip: "clock"
        case .move: "folder"
        }
    }
}

/// Broad category of a file, used to choose how it is previewed.
enum FileKind: String, Sendable, Hashable, Codable {
    case image
    case animatedImage
    case video
    case audio
    case pdf
    case text
    case other

    private static let textExtensions: Set<String> = [
        "md", "markdown", "txt", "text", "log", "csv", "tsv", "yml", "yaml", "toml",
        "ini", "cfg", "conf", "env", "sh", "zsh", "bash", "fish", "gitignore",
    ]

    init(type: UTType?, pathExtension ext: String) {
        if let type {
            if type.conforms(to: .gif) { self = .animatedImage; return }
            if type.conforms(to: .image) { self = .image; return }
            if type.conforms(to: .audio) { self = .audio; return }
            if type.conforms(to: .audiovisualContent) { self = .video; return }
            if type.conforms(to: .pdf) { self = .pdf; return }
            if type.conforms(to: .rtf) || type.conforms(to: .rtfd) || type.conforms(to: .flatRTFD)
                || type.conforms(to: .html) {
                self = .other; return
            }
            if type.conforms(to: .text) || type.conforms(to: .sourceCode) || type.conforms(to: .json)
                || type.conforms(to: .xml) || type.conforms(to: .yaml) {
                self = .text; return
            }
        }
        self = Self.textExtensions.contains(ext) ? .text : .other
    }

    var symbol: String {
        switch self {
        case .image: "photo"
        case .animatedImage: "photo.stack"
        case .video: "film"
        case .audio: "waveform"
        case .pdf: "doc.richtext"
        case .text: "doc.plaintext"
        case .other: "doc"
        }
    }

    /// Kinds that can switch to a fully interactive preview (scrolling, playback).
    var supportsLivePreview: Bool {
        switch self {
        case .video, .pdf, .text, .other: true
        case .image, .animatedImage, .audio: false
        }
    }

    /// Kinds whose card preview benefits from prefetching a rendered image.
    var usesRenderedPreview: Bool {
        switch self {
        case .image, .animatedImage, .video, .pdf, .other: true
        case .audio, .text: false
        }
    }
}

/// One file waiting to be sorted.
struct SortItem: Identifiable, Hashable, Sendable, Codable {
    let id: UUID
    private(set) var url: URL
    /// Folder path shown on the card, relative to the folder being sorted.
    let folder: String
    /// The opened folder it was found in, or nil when the file was picked on its own.
    let root: URL?
    /// The file's number on its disk.
    let fileID: UInt64?
    let size: Int64
    let created: Date?
    let modified: Date?
    private(set) var kind: FileKind
    private(set) var typeName: String
    /// When sorting the copies found by a duplicate scan: the copy being kept.
    var duplicateOf: SortItem.Original? = nil

    var name: String { url.lastPathComponent }

    struct Original: Hashable, Sendable, Codable {
        let url: URL
        let folder: String
        var name: String { url.lastPathComponent }
    }

    /// The earliest known date for the file, which is usually when it was made.
    var displayDate: Date? { [created, modified].compactMap { $0 }.min() }

    /// Whether the file was both created and last changed before `date`.
    func isOlder(than date: Date) -> Bool {
        guard let latest = [created, modified].compactMap({ $0 }).max() else { return false }
        return latest < date
    }

    /// The end of the name that renaming leaves alone, such as ".pdf", so a file can't lose its
    /// type by accident. Empty when macOS doesn't know the extension, as in "Report 1.2".
    var fixedSuffix: String {
        let ext = url.pathExtension
        guard !ext.isEmpty, let type = UTType(tag: ext, tagClass: .filenameExtension, conformingTo: nil),
              !type.isDynamic else { return "" }
        return ".\(ext)"
    }

    /// The part of the name that renaming changes.
    var editableName: String { String(name.dropLast(fixedSuffix.count)) }

    /// The same file under a new name. A new extension may make it another type of file.
    func renamed(to newURL: URL) -> SortItem {
        var item = self
        item.url = newURL
        if newURL.pathExtension.lowercased() != url.pathExtension.lowercased() {
            (item.kind, item.typeName) = FolderScanner.type(of: newURL)
        }
        return item
    }
}

// MARK: - Preferences

enum SettingsKey {
    static let sortOrder = "sortOrder"
    static let includeSubfolders = "includeSubfolders"
    static let fileFilter = "fileFilter"
    static let minimumAge = "minimumAge"
    static let trashPanelWidth = "trashPanelWidth"
    static let duplicateMinimumSize = "duplicateMinimumSize"
    static let trackpadSwipeFingers = "trackpadSwipeFingers"
    static let mouseSwipeFingers = "mouseSwipeFingers"
}

/// How many fingers swipe a card on the trackpad.
enum TrackpadSwipeFingers: Int, CaseIterable, Identifiable, Sendable {
    case two = 2
    case three = 3

    var id: Int { rawValue }
    var title: String { self == .two ? "Two fingers" : "Three fingers" }
}

/// macOS gestures that use the same fingers as a card swipe, read from System Settings.
enum SystemGestures {
    private static let trackpadDomains = ["com.apple.AppleMultitouchTrackpad", "com.apple.driver.AppleBluetoothMultitouch.trackpad"]
    private static let mouseDomains = ["com.apple.AppleMultitouchMouse", "com.apple.driver.AppleBluetoothMultitouch.mouse"]

    private static func value(_ key: String, in domains: [String]) -> Int {
        domains.compactMap { CFPreferencesCopyAppValue(key as CFString, $0 as CFString) as? Int }.max() ?? 0
    }

    /// Whether macOS swipes between full-screen apps, opens Mission Control, or drags with three fingers.
    static var trackpadUsesThreeFingers: Bool {
        value("TrackpadThreeFingerHorizSwipeGesture", in: trackpadDomains) == 2
            || value("TrackpadThreeFingerVertSwipeGesture", in: trackpadDomains) == 2
            || value("TrackpadThreeFingerDrag", in: trackpadDomains) == 1
    }

    /// Whether macOS swipes between full-screen apps with two fingers on the Magic Mouse.
    static var mouseUsesTwoFingers: Bool {
        value("MouseTwoFingerHorizSwipeGesture", in: mouseDomains) == 2
    }

    static let trackpadSettingsURL = URL(string: "x-apple.systempreferences:com.apple.Trackpad-Settings.extension")!
    static let mouseSettingsURL = URL(string: "x-apple.systempreferences:com.apple.Mouse-Settings.extension")!
}

/// How many fingers swipe a card on the Magic Mouse.
enum MouseSwipeFingers: Int, CaseIterable, Identifiable, Sendable {
    case one = 1
    case two = 2

    var id: Int { rawValue }
    var title: String { self == .one ? "One finger" : "Two fingers" }
}

/// Files smaller than this are left out of a duplicate scan.
enum DuplicateMinimumSize: Int, CaseIterable, Identifiable, Sendable {
    case any = 1
    case tenKB = 10_240
    case hundredKB = 102_400
    case oneMB = 1_048_576
    case tenMB = 10_485_760

    var id: Int { rawValue }

    /// Sizes counted as Finder counts them, so the labels are exact. The raw values only
    /// identify the saved choice.
    var bytes: Int64 {
        switch self {
        case .any: 1
        case .tenKB: 10_000
        case .hundredKB: 100_000
        case .oneMB: 1_000_000
        case .tenMB: 10_000_000
        }
    }

    var title: String {
        switch self {
        case .any: "Any size"
        default: Formatting.bytes(bytes)
        }
    }

    static var current: DuplicateMinimumSize {
        DuplicateMinimumSize(rawValue: UserDefaults.standard.integer(forKey: SettingsKey.duplicateMinimumSize)) ?? .hundredKB
    }
}

enum SortOrder: String, CaseIterable, Identifiable, Sendable {
    case newestFirst
    case oldestFirst
    case largestFirst
    case smallestFirst
    case name
    case shuffled

    var id: String { rawValue }

    var title: String {
        switch self {
        case .newestFirst: "Newest first"
        case .oldestFirst: "Oldest first"
        case .largestFirst: "Largest first"
        case .smallestFirst: "Smallest first"
        case .name: "Name"
        case .shuffled: "Shuffled"
        }
    }
}

enum FileFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case images
    case videos
    case audio
    case documents
    case other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "All files"
        case .images: "Photos & images"
        case .videos: "Videos"
        case .audio: "Audio"
        case .documents: "PDFs & text"
        case .other: "Everything else"
        }
    }

    func includes(_ kind: FileKind) -> Bool {
        switch self {
        case .all: true
        case .images: kind == .image || kind == .animatedImage
        case .videos: kind == .video
        case .audio: kind == .audio
        case .documents: kind == .pdf || kind == .text
        case .other: kind == .other
        }
    }
}

/// How old files must be to be shown, in months.
enum MinimumAge: Int, CaseIterable, Identifiable, Sendable {
    case any = 0
    case oneMonth = 1
    case threeMonths = 3
    case sixMonths = 6
    case oneYear = 12
    case twoYears = 24

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .any: "Any age"
        case .oneMonth: "Older than 1 month"
        case .threeMonths: "Older than 3 months"
        case .sixMonths: "Older than 6 months"
        case .oneYear: "Older than 1 year"
        case .twoYears: "Older than 2 years"
        }
    }

    /// Files must be from before this date, or nil for any age.
    var cutoff: Date? {
        self == .any ? nil : Calendar.current.date(byAdding: .month, value: -rawValue, to: .now)
    }
}

struct ScanOptions: Sendable {
    var includeSubfolders = true
    var filter: FileFilter = .all
    var olderThan: Date?
    var order: SortOrder = .newestFirst

    /// Whether files are left out by type or age.
    var isFiltered: Bool { filter != .all || olderThan != nil }

    static var current: ScanOptions {
        let defaults = UserDefaults.standard
        return ScanOptions(
            includeSubfolders: defaults.object(forKey: SettingsKey.includeSubfolders) as? Bool ?? true,
            filter: FileFilter(rawValue: defaults.string(forKey: SettingsKey.fileFilter) ?? "") ?? .all,
            olderThan: MinimumAge(rawValue: defaults.integer(forKey: SettingsKey.minimumAge))?.cutoff,
            order: SortOrder(rawValue: defaults.string(forKey: SettingsKey.sortOrder) ?? "") ?? .newestFirst
        )
    }
}
