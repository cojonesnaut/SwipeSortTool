import AppKit
import Observation

/// The state of one sorting session: the queue of files, every decision made,
/// the undo history and the files sent to the Trash.
@MainActor
@Observable
final class SortSession {
    enum Phase: Equatable {
        case home
        case scanning
        case sorting
        case summary
        case duplicates
    }

    /// What a folder is scanned for.
    enum ScanKind: Equatable {
        case sort
        case duplicates
    }

    struct TrashedFile: Identifiable {
        let item: SortItem
        /// Where the file ended up inside the Trash, used to put it back.
        let trashURL: URL?
        let date: Date
        var id: UUID { item.id }
    }

    enum HistoryEntry {
        case decision(SortItem, Decision, trashURL: URL?)
        case beganReview(queue: [SortItem], skipped: [SortItem])
    }

    /// Asks the card stack to animate a card away before the decision is recorded.
    struct SwipeRequest: Equatable {
        let decision: Decision
        let token = UUID()
    }

    enum RestoreError: LocalizedError {
        case missing(String)
        case occupied(String)
        case noTrashLocation(String)

        var errorDescription: String? {
            switch self {
            case .missing(let name): "“\(name)” is no longer in the Trash. It may have been emptied."
            case .occupied(let name): "A file named “\(name)” already exists in its original folder."
            case .noTrashLocation(let name): "The Trash location of “\(name)” is unknown, so it can’t be put back automatically. Use Put Back in Finder’s Trash."
            }
        }
    }

    // MARK: State

    var phase: Phase = .home
    private(set) var sourceName = ""
    private(set) var sourceURL: URL?
    private(set) var isDemo = false
    private(set) var scannedCount = 0
    private(set) var queue: [SortItem] = []
    private(set) var position = 0
    private(set) var kept: [SortItem] = []
    private(set) var trashed: [TrashedFile] = []
    private(set) var skipped: [SortItem] = []
    private(set) var history: [HistoryEntry] = []
    private(set) var totalFiles = 0
    private(set) var pass = 1
    private(set) var recentFolders: [URL] = []

    private(set) var scanKind: ScanKind = .sort
    private(set) var duplicateProgress: DuplicateProgress?
    /// Every set of identical files the last duplicate scan found, as found.
    private(set) var duplicateGroups: [DuplicateGroup] = []
    /// The copies marked to go to the Trash. Never every copy of a set.
    private(set) var duplicateSelection: Set<UUID> = []
    private(set) var isTrashingDuplicates = false

    var swipeRequest: SwipeRequest?
    var undoRequest: UUID?
    var liveItemID: UUID?
    var showTrashPanel = false
    var showSettings = false
    var errorMessage: String?

    @ObservationIgnored private var scanTask: Task<Void, Never>?

    init() {
        recentFolders = Self.loadRecents()
    }

    // MARK: Derived values

    var current: SortItem? { queue.indices.contains(position) ? queue[position] : nil }
    var upcoming: SortItem? { queue.indices.contains(position + 1) ? queue[position + 1] : nil }
    func upcoming(_ count: Int) -> [SortItem] { Array(queue.dropFirst(position + 1).prefix(count)) }

    var isReviewing: Bool { pass > 1 }
    var progress: Double { queue.isEmpty ? 0 : Double(position) / Double(queue.count) }
    var remaining: Int { max(queue.count - position, 0) }
    var keptBytes: Int64 { kept.reduce(0) { $0 + $1.size } }
    var trashedBytes: Int64 { trashed.reduce(0) { $0 + $1.item.size } }
    var skippedBytes: Int64 { skipped.reduce(0) { $0 + $1.size } }
    /// Files set aside plus any not reached when the session was finished early.
    var leftForLater: [SortItem] { skipped + Array(queue.dropFirst(position)) }
    var leftForLaterBytes: Int64 { leftForLater.reduce(0) { $0 + $1.size } }
    var canUndo: Bool { (phase == .sorting || phase == .summary) && !history.isEmpty }
    var canReviewSkipped: Bool { phase == .sorting && current == nil && !skipped.isEmpty }
    var isCurrentLive: Bool { current.map { $0.id == liveItemID } ?? false }

    var lastUndoableDecision: Decision? {
        if case let .decision(_, decision, _)? = history.last { return decision }
        return nil
    }

    // MARK: Opening

    func chooseFolder(for kind: ScanKind = .sort) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = kind == .sort
        panel.allowsMultipleSelection = true
        switch kind {
        case .sort:
            panel.prompt = "Sort"
            panel.message = "Choose a folder to sort through, or pick individual files."
        case .duplicates:
            panel.prompt = "Find Duplicates"
            panel.message = "Choose one or more folders to search for files with identical contents."
        }
        if panel.runModal() == .OK, !panel.urls.isEmpty {
            open(panel.urls, for: kind)
        }
    }

    func findDuplicates() { chooseFolder(for: .duplicates) }

    func open(_ urls: [URL], demo: Bool = false, for kind: ScanKind = .sort) {
        guard !urls.isEmpty else { return }
        cancelScan()
        resetSortState()
        resetDuplicates()
        isDemo = demo
        scanKind = kind
        sourceURL = urls.count == 1 ? urls[0] : nil
        if demo {
            sourceName = "Demo Files"
        } else if urls.count == 1 {
            sourceName = FileManager.default.displayName(atPath: urls[0].path)
        } else {
            sourceName = "\(urls.count) Items"
        }
        scannedCount = 0
        phase = .scanning

        if !demo {
            for url in urls where Self.isFolder(url) { remember(url) }
        }

        switch kind {
        case .sort: scanForSorting(urls)
        case .duplicates: scanForDuplicates(urls, minimumSize: demo ? 1 : DuplicateMinimumSize.current.bytes)
        }
    }

    private func scanForSorting(_ urls: [URL]) {
        let options = ScanOptions.current
        let reportProgress: @Sendable (Int) -> Void = { [weak self] count in
            Task { @MainActor in self?.scannedCount = count }
        }
        let work = Task.detached(priority: .userInitiated) {
            try FolderScanner.scan(urls, options: options, progress: reportProgress)
        }
        scanTask = Task { [weak self] in
            let result = await withTaskCancellationHandler {
                await work.result
            } onCancel: {
                work.cancel()
            }
            guard let self, !Task.isCancelled, self.phase == .scanning else { return }
            switch result {
            case .success(let items) where items.isEmpty:
                self.errorMessage = "No files to sort were found. Hidden files, apps and system folders are skipped, and Settings may be filtering file types."
                self.phase = .home
            case .success(let items):
                self.queue = items
                self.totalFiles = items.count
                self.position = 0
                self.phase = .sorting
            case .failure(let error):
                if error is CancellationError { return }
                self.errorMessage = error.localizedDescription
                self.phase = .home
            }
        }
    }

    private func scanForDuplicates(_ urls: [URL], minimumSize: Int64) {
        var options = ScanOptions.current
        options.order = .name
        let reportProgress: @Sendable (DuplicateProgress) -> Void = { [weak self] update in
            Task { @MainActor in
                guard let self, self.phase == .scanning, self.scanKind == .duplicates else { return }
                self.duplicateProgress = update
                if case .listing(let count) = update { self.scannedCount = count }
            }
        }
        let work = Task.detached(priority: .userInitiated) {
            try DuplicateFinder.scan(urls, options: options, minimumSize: minimumSize, progress: reportProgress)
        }
        scanTask = Task { [weak self] in
            let result = await withTaskCancellationHandler {
                await work.result
            } onCancel: {
                work.cancel()
            }
            guard let self, !Task.isCancelled, self.phase == .scanning else { return }
            self.duplicateProgress = nil
            switch result {
            case .success(let groups):
                self.duplicateGroups = groups
                self.selectSuggestedDuplicates()
                self.phase = .duplicates
            case .failure(let error):
                if error is CancellationError { return }
                self.errorMessage = error.localizedDescription
                self.phase = .home
            }
        }
    }

    func startDemo(for kind: ScanKind = .sort) {
        cancelScan()
        resetSortState()
        resetDuplicates()
        isDemo = true
        scanKind = kind
        sourceName = "Demo Files"
        phase = .scanning
        Task {
            do {
                let folder = try await Task.detached(priority: .userInitiated) {
                    try DemoLibrary.create()
                }.value
                guard phase == .scanning else { return }
                open([folder], demo: true, for: kind)
            } catch {
                errorMessage = "The demo files couldn’t be created. \(error.localizedDescription)"
                phase = .home
            }
        }
    }

    func goHome() {
        cancelScan()
        resetSortState()
        resetDuplicates()
        showTrashPanel = false
        phase = .home
    }

    private func cancelScan() {
        scanTask?.cancel()
        scanTask = nil
    }

    private func resetSortState() {
        queue = []
        position = 0
        kept = []
        trashed = []
        skipped = []
        history = []
        totalFiles = 0
        pass = 1
        liveItemID = nil
        swipeRequest = nil
        undoRequest = nil
        sourceURL = nil
        isDemo = false
    }

    private func resetDuplicates() {
        scanKind = .sort
        duplicateProgress = nil
        duplicateGroups = []
        duplicateSelection = []
        isTrashingDuplicates = false
    }

    // MARK: Deciding

    /// Asks the card stack to animate the current card away, then record the decision.
    func requestSwipe(_ decision: Decision) {
        guard phase == .sorting, current != nil else { return }
        swipeRequest = SwipeRequest(decision: decision)
    }

    /// Records a decision for the current file and moves to the next one.
    @discardableResult
    func decide(_ decision: Decision) -> Bool {
        guard phase == .sorting, let item = current else { return false }
        var trashURL: URL?

        switch decision {
        case .keep:
            kept.append(item)
        case .skip:
            skipped.append(item)
        case .delete:
            do {
                var resulting: NSURL?
                try FileManager.default.trashItem(at: item.url, resultingItemURL: &resulting)
                trashURL = resulting as URL?
                trashed.append(TrashedFile(item: item, trashURL: trashURL, date: .now))
            } catch {
                errorMessage = "“\(item.name)” couldn’t be moved to the Trash. \(error.localizedDescription)"
                return false
            }
        }

        history.append(.decision(item, decision, trashURL: trashURL))
        position += 1
        liveItemID = nil
        if current == nil && skipped.isEmpty {
            phase = .summary
        }
        return true
    }

    /// Undo with an animation when a card is on screen, otherwise right away.
    func requestUndo() {
        guard canUndo else { return }
        if phase == .sorting, current != nil, lastUndoableDecision != nil {
            undoRequest = UUID()
        } else {
            undo()
        }
    }

    /// Reverses the most recent decision. Files sent to the Trash are put back.
    @discardableResult
    func undo() -> Bool {
        guard canUndo, let entry = history.last else { return false }

        switch entry {
        case let .decision(item, decision, trashURL):
            switch decision {
            case .keep:
                if let index = kept.lastIndex(where: { $0.id == item.id }) { kept.remove(at: index) }
            case .skip:
                if let index = skipped.lastIndex(where: { $0.id == item.id }) { skipped.remove(at: index) }
            case .delete:
                do {
                    try putBack(item, from: trashURL)
                } catch {
                    errorMessage = error.localizedDescription
                    return false
                }
                trashed.removeAll { $0.item.id == item.id }
            }
            position = max(position - 1, 0)

        case let .beganReview(previousQueue, previousSkipped):
            queue = previousQueue
            skipped = previousSkipped
            position = previousQueue.count
            pass = max(pass - 1, 1)
        }

        history.removeLast()
        liveItemID = nil
        phase = .sorting
        return true
    }

    /// Starts another pass over the files that were set aside.
    func reviewSkipped() {
        guard canReviewSkipped else { return }
        history.append(.beganReview(queue: queue, skipped: skipped))
        queue = skipped
        skipped = []
        position = 0
        pass += 1
        liveItemID = nil
    }

    func finish() {
        guard phase == .sorting else { return }
        liveItemID = nil
        phase = .summary
    }

    // MARK: Duplicates

    /// The sets still holding at least two copies: files moved to the Trash are left out,
    /// and come back when they are put back.
    var duplicateSets: [DuplicateGroup] {
        let gone = Set(trashed.map(\.item.id))
        guard !gone.isEmpty else { return duplicateGroups }
        return duplicateGroups.compactMap { group in
            let left = group.items.filter { !gone.contains($0.id) }
            guard left.count > 1 else { return nil }
            return DuplicateGroup(id: group.id, digest: group.digest, size: group.size, items: left)
        }
    }

    /// Space the copies beyond one per set take up.
    var duplicateWastedBytes: Int64 {
        duplicateSets.reduce(0) { $0 + $1.size * Int64($1.items.count - 1) }
    }

    var selectedDuplicates: [SortItem] {
        duplicateSets.flatMap { $0.items.filter { duplicateSelection.contains($0.id) } }
    }

    var selectedDuplicateBytes: Int64 { selectedDuplicates.reduce(0) { $0 + $1.size } }

    func isSelected(_ item: SortItem) -> Bool { duplicateSelection.contains(item.id) }

    /// Whether `item` can be marked or unmarked without leaving `group` with no copy.
    func canToggle(_ item: SortItem, in group: DuplicateGroup) -> Bool {
        guard !isTrashingDuplicates else { return false }
        if duplicateSelection.contains(item.id) { return true }
        return group.items.contains { $0.id != item.id && !duplicateSelection.contains($0.id) }
    }

    func toggle(_ item: SortItem, in group: DuplicateGroup) {
        guard canToggle(item, in: group) else { return }
        if duplicateSelection.contains(item.id) {
            duplicateSelection.remove(item.id)
        } else {
            duplicateSelection.insert(item.id)
        }
    }

    /// Keeps `item` and marks every other copy in its set.
    func keepOnly(_ item: SortItem, in group: DuplicateGroup) {
        guard !isTrashingDuplicates else { return }
        for other in group.items { duplicateSelection.insert(other.id) }
        duplicateSelection.remove(item.id)
    }

    /// Marks every copy except the one suggested for keeping in each set.
    func selectSuggestedDuplicates() {
        guard !isTrashingDuplicates else { return }
        duplicateSelection = Set(duplicateSets.flatMap { $0.copies.map(\.id) })
    }

    func deselectAllDuplicates() {
        guard !isTrashingDuplicates else { return }
        duplicateSelection = []
    }

    /// Moves the marked copies to the Trash. Each is read again first, together with a copy
    /// that stays, so nothing goes unless an identical copy is still in place.
    func trashSelectedDuplicates() async {
        guard phase == .duplicates, !isTrashingDuplicates else { return }
        let plan: [(item: SortItem, digest: String, size: Int64, keepers: [URL])] = duplicateSets.flatMap { group in
            let keepers = group.items.filter { !duplicateSelection.contains($0.id) }.map(\.url)
            return group.items
                .filter { duplicateSelection.contains($0.id) }
                .map { (item: $0, digest: group.digest, size: group.size, keepers: keepers) }
        }
        guard !plan.isEmpty else { return }
        isTrashingDuplicates = true
        defer { isTrashingDuplicates = false }

        let results = await Task.detached(priority: .userInitiated) {
            var verifiedKeepers = Set<URL>()
            return plan.map { entry -> (SortItem, Result<URL?, TrashDuplicateError>) in
                let hasKeeper = entry.keepers.contains { keeper in
                    if verifiedKeepers.contains(keeper) { return true }
                    guard DuplicateFinder.matches(keeper, digest: entry.digest, size: entry.size) else { return false }
                    verifiedKeepers.insert(keeper)
                    return true
                }
                guard hasKeeper else { return (entry.item, .failure(.noCopyLeft)) }
                guard DuplicateFinder.matches(entry.item.url, digest: entry.digest, size: entry.size) else {
                    return (entry.item, .failure(.changed))
                }
                do {
                    var resulting: NSURL?
                    try FileManager.default.trashItem(at: entry.item.url, resultingItemURL: &resulting)
                    return (entry.item, .success(resulting as URL?))
                } catch {
                    return (entry.item, .failure(.couldNotTrash(error.localizedDescription)))
                }
            }
        }.value

        guard phase == .duplicates else { return }
        var failures: [String] = []
        for (item, result) in results {
            duplicateSelection.remove(item.id)
            switch result {
            case .success(let trashURL):
                trashed.append(TrashedFile(item: item, trashURL: trashURL, date: .now))
            case .failure(let reason):
                failures.append("“\(item.name)”: \(reason.message)")
            }
        }
        if !failures.isEmpty {
            let shown = failures.prefix(6).joined(separator: "\n")
            let more = failures.count > 6 ? "\nand \(failures.count - 6) more." : ""
            errorMessage = "\(failures.count == 1 ? "1 copy was" : "\(failures.count) copies were") left in place.\n\(shown)\(more)"
        }
    }

    enum TrashDuplicateError: Error {
        case noCopyLeft
        case changed
        case couldNotTrash(String)

        var message: String {
            switch self {
            case .noCopyLeft: "no identical copy that stays could be found, so it was kept."
            case .changed: "it changed since the scan, so it was kept."
            case .couldNotTrash(let reason): reason
            }
        }
    }

    /// Goes through the marked copies one card at a time, or every copy beyond the
    /// suggested one when none are marked. The copy each was matched with stays.
    func swipeThroughDuplicates() {
        guard phase == .duplicates, !isTrashingDuplicates else { return }
        let marked = !duplicateSelection.isEmpty
        var cards: [SortItem] = []
        for group in duplicateSets {
            let keeper = group.items.first { !duplicateSelection.contains($0.id) } ?? group.suggestedKeep
            let original = SortItem.Original(url: keeper.url, folder: keeper.folder)
            for item in group.items where item.id != keeper.id && (!marked || duplicateSelection.contains(item.id)) {
                var card = item
                card.duplicateOf = original
                cards.append(card)
            }
        }
        guard !cards.isEmpty else { return }
        queue = cards
        totalFiles = cards.count
        position = 0
        kept = []
        skipped = []
        history = []
        pass = 1
        liveItemID = nil
        duplicateSelection = []
        phase = .sorting
    }

    var canReturnToDuplicates: Bool { scanKind == .duplicates && phase != .duplicates }

    func returnToDuplicates() {
        guard canReturnToDuplicates else { return }
        liveItemID = nil
        swipeRequest = nil
        undoRequest = nil
        phase = .duplicates
    }

    // MARK: Trash

    /// Brings a file back from the Trash from the session trash list. It then counts as kept.
    func restore(_ file: TrashedFile) {
        do {
            try putBack(file.item, from: file.trashURL)
        } catch {
            errorMessage = error.localizedDescription
            return
        }
        trashed.removeAll { $0.id == file.id }
        kept.append(file.item)
        if let index = history.lastIndex(where: {
            if case let .decision(item, .delete, _) = $0 { return item.id == file.item.id }
            return false
        }) {
            history[index] = .decision(file.item, .keep, trashURL: nil)
        }
    }

    private func putBack(_ item: SortItem, from trashURL: URL?) throws {
        let fm = FileManager.default
        guard let trashURL else { throw RestoreError.noTrashLocation(item.name) }
        guard fm.fileExists(atPath: trashURL.path) else { throw RestoreError.missing(item.name) }
        guard !fm.fileExists(atPath: item.url.path) else { throw RestoreError.occupied(item.name) }
        try fm.createDirectory(at: item.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.moveItem(at: trashURL, to: item.url)
    }

    func openTrash() {
        if let trash = try? FileManager.default.url(for: .trashDirectory, in: .userDomainMask, appropriateFor: nil, create: false) {
            NSWorkspace.shared.open(trash)
        }
    }

    func reveal(_ file: TrashedFile) {
        if let url = file.trashURL { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }

    // MARK: Current file actions

    func toggleLivePreview() {
        guard let current, current.kind.supportsLivePreview else { return }
        liveItemID = liveItemID == current.id ? nil : current.id
    }

    func openCurrent() {
        guard let current else { return }
        NSWorkspace.shared.open(current.url)
    }

    func revealCurrent() {
        guard let current else { return }
        NSWorkspace.shared.activateFileViewerSelecting([current.url])
    }

    // MARK: Recent folders

    private static let recentsKey = "recentFolders"

    private static func loadRecents() -> [URL] {
        (UserDefaults.standard.stringArray(forKey: recentsKey) ?? [])
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    private func remember(_ url: URL) {
        var list = recentFolders.filter { $0.standardizedFileURL.path != url.standardizedFileURL.path }
        list.insert(url, at: 0)
        recentFolders = Array(list.prefix(6))
        UserDefaults.standard.set(recentFolders.map(\.path), forKey: Self.recentsKey)
    }

    func clearRecents() {
        recentFolders = []
        UserDefaults.standard.removeObject(forKey: Self.recentsKey)
    }

    static func isFolder(_ url: URL) -> Bool {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        return values?.isDirectory == true && values?.isPackage != true
    }
}
