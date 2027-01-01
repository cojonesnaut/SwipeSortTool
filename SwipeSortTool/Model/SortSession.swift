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

    /// A file moved into a pinned folder.
    struct MovedFile: Identifiable {
        let item: SortItem
        let folder: URL
        /// Where the file is now, used to put it back.
        let url: URL
        var id: UUID { item.id }
    }

    /// An empty folder moved to the Trash.
    struct TrashedFolder: Sendable {
        let url: URL
        let trashURL: URL?
    }

    /// What the empty folders sheet shows.
    struct EmptyFolderSearch {
        let roots: [URL]
        let name: String
        /// The empty folders, or nil while looking.
        var found: [URL]?
        var trashed: [TrashedFolder] = []
        /// What couldn't be done.
        var problem: String?
    }

    /// One decision about several files.
    struct Several {
        struct File: Sendable {
            let item: SortItem
            /// Where it is now, when it was moved or trashed.
            let url: URL?
        }

        let decision: Decision
        var files: [File]
        /// The queue as it was before.
        let queue: [SortItem]
        let position: Int
    }

    /// Why one of several files couldn't be moved.
    struct FileProblem: LocalizedError {
        let errorDescription: String?
    }

    enum HistoryEntry {
        case decision(SortItem, Decision, trashURL: URL?)
        case moved(MovedFile)
        case renamed(from: SortItem, to: SortItem)
        case cleanedFolders([TrashedFolder])
        case several(Several)
        case beganReview(queue: [SortItem], skipped: [SortItem])
    }

    /// Asks the card stack to animate a card away before the decision is recorded.
    struct SwipeRequest: Equatable {
        let decision: Decision
        /// For a move, the folder asked for; nil means wherever a swipe down goes.
        var folder: URL? = nil
        let token = UUID()
    }

    /// Offers to show every file of what was opened again, those sorted earlier included.
    struct ShowAllOffer {
        let urls: [URL]
        let name: String
        /// How many files were sorted earlier.
        let count: Int
        /// Whether there was nothing else to show.
        let nothingLeft: Bool
    }

    /// Asks before deleting the files listed in the Trash panel for good.
    struct EmptyTrashOffer {
        let files: [TrashedFile]
        let isDemo: Bool
        var bytes: Int64 { files.reduce(0) { $0 + $1.item.size } }
    }

    enum RestoreError: LocalizedError {
        case missing(String)
        case missingDisk(String)
        case missingFromFolder(String, folder: String)
        case missingRenamed(String)
        case occupied(String)
        case noTrashLocation(String)

        var errorDescription: String? {
            switch self {
            case .missing(let name): "“\(name)” is no longer in the Trash. It may have been emptied."
            case .missingDisk(let name): "“\(name)” is in the Trash of a disk that isn’t connected. Connect the disk to put it back."
            case let .missingFromFolder(name, folder): "“\(name)” is no longer in “\(folder)”, so it can’t be put back."
            case .missingRenamed(let name): "“\(name)” can’t be found, so it can’t get its old name back."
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
    /// Every file moved to the Trash that is still there, from earlier sessions too. Demo files
    /// aren't included.
    private(set) var inTrash: [TrashedFile] = []
    /// Files of this session deleted from the Trash for good.
    private var deleted: Set<UUID> = []
    private(set) var skipped: [SortItem] = []
    private(set) var moved: [MovedFile] = []
    private(set) var history: [HistoryEntry] = []
    private(set) var totalFiles = 0
    private(set) var pass = 1
    /// Files of this folder left out because they were sorted in an earlier session.
    private(set) var sortedEarlier = 0
    private(set) var recentFolders: [URL] = []

    /// The folders files can be moved to, in the order of the number keys.
    private(set) var pinnedFolders: [URL] = []
    private var lastMoveFolder: URL?
    /// The move under way. Going to another disk copies the file, which can take a while.
    @ObservationIgnored private(set) var fileMove: Task<Void, Error>?
    /// Whether that move has taken long enough to show. Most are over at once, and the buttons
    /// would only flicker.
    private(set) var isBusy = false
    /// What that move is doing, to show when it takes long.
    private(set) var fileMoveStatus = ""

    /// Set to rename the current file as soon as no card is moving.
    private(set) var wantsRename = false
    /// Whether the current file's name is being typed.
    private(set) var isRenaming = false
    /// The name being typed, in place of the item's `editableName`.
    var renameDraft = "" { didSet { renameError = nil } }
    /// Why macOS refused the name typed last.
    private var renameError: String?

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
    var showTrashPanel = false { didSet { if showTrashPanel, !oldValue { checkTrash() } } }
    var showSettings = false
    var errorMessage: String?
    var showAllOffer: ShowAllOffer?
    var emptyTrashOffer: EmptyTrashOffer?
    var emptyFolders: EmptyFolderSearch?
    private(set) var isTrashingFolders = false
    /// Set to list the files like the current one as soon as no card is moving.
    private(set) var wantsSimilar = false
    /// What the sheet for several files offers.
    private(set) var similarFiles: [FileGroup]?
    /// Space freed in this and every earlier session.
    private(set) var freedInAll = FreedSpace.load()

    @ObservationIgnored private var scanTask: Task<Void, Never>?
    @ObservationIgnored private var emptyFolderTask: Task<Void, Never>?
    @ObservationIgnored private var openedURLs: [URL] = []
    /// What was remembered about the files sorted in this session, to take back with Undo.
    @ObservationIgnored private var progressMarks: [UUID: SortProgress.Mark] = [:]
    @ObservationIgnored private var toldProgressFailed = false

    init() {
        recentFolders = Self.loadRecents()
        pinnedFolders = Self.loadPinned()
        loadTrash()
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
    /// What the Trash panel lists. Beside the demo files it's only those, so no real file is among them.
    var trashList: [TrashedFile] { isDemo ? trashed.filter { !deleted.contains($0.id) } : inTrash }
    /// Whether files of this session are still in the Trash.
    var canPutBack: Bool { trashed.contains { !deleted.contains($0.id) } }
    var movedBytes: Int64 { moved.reduce(0) { $0 + $1.item.size } }
    var skippedBytes: Int64 { skipped.reduce(0) { $0 + $1.size } }
    /// Files set aside plus any not reached when the session was finished early.
    var leftForLater: [SortItem] { skipped + Array(queue.dropFirst(position)) }
    var leftForLaterBytes: Int64 { leftForLater.reduce(0) { $0 + $1.size } }
    var isMovingFile: Bool { fileMove != nil }
    var canUndo: Bool { (phase == .sorting || phase == .summary) && !history.isEmpty && !isMovingFile && !isBusy && !isRenaming }
    var canReviewSkipped: Bool { phase == .sorting && current == nil && !skipped.isEmpty }
    var isCurrentLive: Bool { current.map { $0.id == liveItemID } ?? false }

    var lastUndoableDecision: Decision? {
        switch history.last {
        case let .decision(_, decision, _): decision
        case .moved: .move
        case .renamed, .cleanedFolders, .several, .beganReview, nil: nil
        }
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
        guard !urls.isEmpty, !isMovingFile else { return }
        cancelScan()
        resetSortState()
        resetDuplicates()
        isDemo = demo
        scanKind = kind
        openedURLs = urls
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
        var options = ScanOptions.current
        // The demo files are always new.
        if isDemo { options.olderThan = nil }
        let reportProgress: @Sendable (Int) -> Void = { [weak self] count in
            Task { @MainActor in self?.scannedCount = count }
        }
        let resumes = !isDemo
        let work = Task.detached(priority: .userInitiated) {
            let found = try FolderScanner.scan(urls, options: options, progress: reportProgress)
            let left = resumes ? SortProgress.unsorted(found) : found
            return (left: left, sortedEarlier: found.count - left.count)
        }
        scanTask = Task { [weak self] in
            let result = await withTaskCancellationHandler {
                await work.result
            } onCancel: {
                work.cancel()
            }
            guard let self, !Task.isCancelled, self.phase == .scanning else { return }
            switch result {
            case .success(let found) where found.left.isEmpty:
                if found.sortedEarlier > 0 {
                    self.showAllOffer = ShowAllOffer(urls: urls, name: self.sourceName, count: found.sortedEarlier, nothingLeft: true)
                } else {
                    self.errorMessage = "No files to sort were found. Hidden files, apps and system folders are skipped, and Settings may be leaving files out by type or age."
                }
                self.phase = .home
            case .success(let found):
                self.queue = found.left
                self.totalFiles = found.left.count
                self.sortedEarlier = found.sortedEarlier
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
        // A new copy of an old file is still a copy.
        options.olderThan = nil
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
        guard !isMovingFile else { return }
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
        guard !isMovingFile else { return }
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
        endRename()
        closeSimilar()
        queue = []
        position = 0
        kept = []
        trashed = []
        deleted = []
        skipped = []
        moved = []
        history = []
        totalFiles = 0
        pass = 1
        liveItemID = nil
        swipeRequest = nil
        undoRequest = nil
        sourceURL = nil
        isDemo = false
        openedURLs = []
        sortedEarlier = 0
        progressMarks = [:]
        toldProgressFailed = false
    }

    private func resetDuplicates() {
        scanKind = .sort
        duplicateProgress = nil
        duplicateGroups = []
        duplicateSelection = []
        isTrashingDuplicates = false
    }

    // MARK: Deciding

    /// Whether the keys and buttons act on the current card. They don't while something else is
    /// in front, where the same keys may be typing a name or moving through a list.
    private var takesRequests: Bool {
        phase == .sorting && current != nil && !showSettings && errorMessage == nil && showAllOffer == nil && emptyTrashOffer == nil
            && emptyFolders == nil && similarFiles == nil && NSApp.modalWindow == nil
    }

    /// Asks the card stack to animate the current card away, then record the decision.
    func requestSwipe(_ decision: Decision) {
        guard takesRequests else { return }
        swipeRequest = SwipeRequest(decision: decision)
    }

    /// Keeps the current file or sets it aside, and goes on to the next one. Files that move go
    /// through `trashCurrent()` and `moveCurrent(to:)` instead.
    @discardableResult
    func decide(_ decision: Decision) -> Bool {
        guard phase == .sorting, !isMovingFile, let item = current else { return false }
        switch decision {
        case .keep: kept.append(item)
        case .skip: skipped.append(item)
        case .delete, .move: return false
        }
        advance(recording: .decision(item, decision, trashURL: nil))
        return true
    }

    /// Moves the current file to the Trash and goes on to the next one.
    func trashCurrent() async -> Bool {
        guard phase == .sorting, !isMovingFile, let item = current else { return false }
        do {
            let trashURL = try await runFileMove("Moving “\(item.name)” to the Trash…") { try Self.trash(item) }
            addTrashed([(item, trashURL)])
            advance(recording: .decision(item, .delete, trashURL: trashURL))
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    /// Moves a file to the Trash and returns where it ended up.
    nonisolated private static func trash(_ item: SortItem) throws -> URL? {
        do {
            var resulting: NSURL?
            try FileManager.default.trashItem(at: item.url, resultingItemURL: &resulting)
            return resulting as URL?
        } catch {
            throw FileProblem(errorDescription: "“\(item.name)” couldn’t be moved to the Trash. \(error.localizedDescription)")
        }
    }

    private func advance(recording entry: HistoryEntry) {
        isRenaming = false
        history.append(entry)
        switch entry {
        case let .decision(item, .keep, _): rememberSorted([.init(item: item)])
        case let .moved(file): rememberSorted([.init(item: file.item, destination: file.url)])
        default: break
        }
        goOn(by: 1)
    }

    private func goOn(by count: Int) {
        position += count
        liveItemID = nil
        if current == nil && skipped.isEmpty {
            phase = .summary
        }
    }

    /// Undo with an animation when a card is on screen, otherwise right away.
    func requestUndo() {
        guard canUndo else { return }
        if phase == .sorting, current != nil {
            undoRequest = UUID()
        } else {
            Task { await undo() }
        }
    }

    /// Reverses the most recent decision. Files sent to the Trash or a folder are put back.
    @discardableResult
    func undo() async -> Bool {
        guard canUndo, let entry = history.last else { return false }

        switch entry {
        case let .decision(item, decision, trashURL):
            switch decision {
            case .keep:
                if let index = kept.lastIndex(where: { $0.id == item.id }) { kept.remove(at: index) }
                forgetSorted([item.id])
            case .skip:
                if let index = skipped.lastIndex(where: { $0.id == item.id }) { skipped.remove(at: index) }
            case .delete:
                do {
                    try await runFileMove("Putting “\(item.name)” back…") { try Self.putBack(item, from: trashURL) }
                } catch {
                    errorMessage = error.localizedDescription
                    return false
                }
                removeTrashed([item.id])
            case .move:
                break
            }
            goBack(to: item.id)

        case let .moved(file):
            do {
                try await runFileMove("Putting “\(file.item.name)” back…") {
                    try Self.putBack(file.item, from: file.url,
                                     ifMissing: .missingFromFolder(file.item.name, folder: file.folder.lastPathComponent))
                }
            } catch {
                errorMessage = error.localizedDescription
                return false
            }
            moved.removeAll { $0.id == file.id }
            forgetSorted([file.id])
            goBack(to: file.id)

        case let .renamed(old, new):
            do {
                try Self.putBack(old, from: new.url, ifMissing: .missingRenamed(new.name))
            } catch {
                errorMessage = error.localizedDescription
                return false
            }
            replaceItem(with: old)

        case let .cleanedFolders(folders):
            do {
                try Self.putBack(folders)
            } catch {
                errorMessage = "The empty folders couldn’t be put back. \(error.localizedDescription)"
                return false
            }
            history.removeLast()
            if let search = emptyFolders { findEmptyFolders(in: search.roots, name: search.name) }
            return true

        case let .several(several):
            return await undoSeveral(several)

        case let .beganReview(previousQueue, previousSkipped):
            queue = previousQueue
            skipped = previousSkipped
            position = previousQueue.count
            pass = max(pass - 1, 1)
        }

        history.removeLast()
        liveItemID = nil
        phase = .sorting
        leaveOutDeleted()
        return true
    }

    /// Goes back to a file decided about. It is the one before, unless that was deleted since.
    private func goBack(to id: UUID) {
        position = queue.lastIndex { $0.id == id } ?? max(position - 1, 0)
    }

    /// Takes files deleted for good out of what comes next, after Undo went back past them.
    private func leaveOutDeleted() {
        guard !deleted.isEmpty else { return }
        queue = queue[..<position] + queue[position...].filter { !deleted.contains($0.id) }
        skipped.removeAll { deleted.contains($0.id) }
        if current == nil && skipped.isEmpty { phase = .summary }
    }

    /// Starts another pass over the files that were set aside.
    func reviewSkipped() {
        guard canReviewSkipped, !isMovingFile else { return }
        history.append(.beganReview(queue: queue, skipped: skipped))
        queue = skipped
        skipped = []
        position = 0
        pass += 1
        liveItemID = nil
    }

    func finish() {
        guard phase == .sorting, !isMovingFile else { return }
        endRename()
        liveItemID = nil
        phase = .summary
    }

    // MARK: Resuming

    /// Whether the files left over come up again when the same folder is opened.
    var resumesLater: Bool { scanKind == .sort && !isDemo && leftForLater.contains { $0.root != nil } }

    /// Remembers files that were kept or moved, so they aren't shown when their folder is opened
    /// again.
    private func rememberSorted(_ files: [SortProgress.Sorted]) {
        guard scanKind == .sort, !isDemo else { return }
        updateProgress { progressMarks.merge(try SortProgress.add(files)) { $1 } }
    }

    private func forgetSorted(_ ids: [UUID]) {
        let marks = ids.compactMap { progressMarks.removeValue(forKey: $0) }
        guard !marks.isEmpty else { return }
        updateProgress { try SortProgress.remove(marks) }
    }

    /// Says so once when progress can't be saved. Sorting goes on regardless.
    private func updateProgress(_ change: () throws -> Void) {
        do {
            try change()
        } catch {
            guard !toldProgressFailed else { return }
            toldProgressFailed = true
            errorMessage = "Your progress couldn’t be saved, so files you’ve sorted may show again when you reopen “\(sourceName)”. \(error.localizedDescription)"
        }
    }

    /// Asks before showing the files sorted earlier again.
    func offerToShowAll() {
        guard phase == .sorting, sortedEarlier > 0, !isMovingFile else { return }
        showAllOffer = ShowAllOffer(urls: openedURLs, name: sourceName, count: sortedEarlier, nothingLeft: false)
    }

    /// Opens the same folder again from the start, with every file.
    func showAll(_ offer: ShowAllOffer) {
        guard !isMovingFile else { return }
        do {
            try SortProgress.forget(offer.urls)
            open(offer.urls)
        } catch {
            errorMessage = "The files sorted earlier can’t be shown again. \(error.localizedDescription)"
        }
    }

    // MARK: Several files at once

    var canActOnSeveral: Bool { phase == .sorting && remaining > 1 && !isMovingFile }

    /// Asks to list the files like the current one. The card stack does it once no card is moving.
    func requestSimilar() {
        guard takesRequests, canActOnSeveral, finishRename() else {
            NSSound.beep()
            return
        }
        wantsSimilar = true
    }

    func showSimilar() {
        wantsSimilar = false
        guard takesRequests, canActOnSeveral, let current else { return }
        liveItemID = nil
        similarFiles = FileGroup.like(current, in: Array(queue[position...]))
    }

    func closeSimilar() {
        wantsSimilar = false
        if !isMovingFile { similarFiles = nil }
    }

    /// Makes one decision about all of `chosen`. Files that can't be moved stay in the queue.
    func decideSeveral(_ chosen: [SortItem], as decision: Decision, to folder: URL? = nil) async {
        guard phase == .sorting, similarFiles != nil, !isMovingFile else { return }
        let ids = Set(chosen.map(\.id))
        let items = queue[position...].filter { ids.contains($0.id) }
        guard !items.isEmpty else { return }

        let outcomes: [Result<URL?, any Error>]
        switch decision {
        case .keep, .skip:
            outcomes = items.map { _ in .success(nil) }
        case .delete:
            outcomes = await runOnEach(items, "Moving \(Self.files(items.count)) to the Trash…") { try Self.trash($0) }
        case .move:
            guard let folder else { return }
            outcomes = await runOnEach(items, "Moving \(Self.files(items.count)) to “\(folder.lastPathComponent)”…") { item in
                try Self.move(item, to: folder)
            }
        }

        var done: [Several.File] = []
        var problems: [String] = []
        for (item, outcome) in zip(items, outcomes) {
            switch outcome {
            case .success(let url): done.append(Several.File(item: item, url: url))
            case .failure(let error): problems.append(error.localizedDescription)
            }
        }
        similarFiles = nil
        if !done.isEmpty { record(done, as: decision, to: folder) }
        report(problems, "left where they are")
    }

    /// Puts the files decided about at the front of what's left, and goes on past them.
    private func record(_ files: [Several.File], as decision: Decision, to folder: URL?) {
        history.append(.several(Several(decision: decision, files: files, queue: queue, position: position)))
        let items = files.map(\.item)
        queue = Self.queue(queue, movingToFront: items, at: position)
        switch decision {
        case .keep:
            kept += items
            rememberSorted(items.map { .init(item: $0) })
        case .skip:
            skipped += items
        case .delete:
            addTrashed(files.map { ($0.item, $0.url) })
        case .move:
            guard let folder else { return }
            moved += files.compactMap { file in file.url.map { MovedFile(item: file.item, folder: folder, url: $0) } }
            lastMoveFolder = folder
            rememberSorted(files.map { .init(item: $0.item, destination: $0.url) })
        }
        goOn(by: items.count)
    }

    /// Takes the whole decision back. Files that can't be put back stay decided, and stay in the
    /// history to try again.
    private func undoSeveral(_ several: Several) async -> Bool {
        // Files put back from the Trash list since are in place already.
        let inTrash = Set(trashed.map(\.id))
        let away = switch several.decision {
        case .keep, .skip: [Several.File]()
        case .delete: several.files.filter { inTrash.contains($0.item.id) }
        case .move: several.files
        }
        let wasTrashed = several.decision == .delete
        let outcomes = away.isEmpty ? [] : await runOnEach(away, "Putting \(Self.files(away.count)) back…") { file in
            let name = file.item.name
            guard let url = file.url else { throw RestoreError.noTrashLocation(name) }
            try Self.putBack(file.item, from: url, ifMissing: wasTrashed
                ? .missing(name) : .missingFromFolder(name, folder: url.deletingLastPathComponent().lastPathComponent))
            return nil
        }
        var stuck: [Several.File] = []
        var problems: [String] = []
        for (file, outcome) in zip(away, outcomes) {
            guard case .failure(let error) = outcome else { continue }
            stuck.append(file)
            problems.append(error.localizedDescription)
        }

        let stuckIDs = Set(stuck.map(\.item.id))
        let back = Set(several.files.map(\.item.id)).subtracting(stuckIDs)
        kept.removeAll { back.contains($0.id) }
        skipped.removeAll { back.contains($0.id) }
        moved.removeAll { back.contains($0.id) }
        removeTrashed(back)
        forgetSorted(Array(back))

        history.removeLast()
        if !stuck.isEmpty {
            history.append(.several(Several(decision: several.decision, files: stuck, queue: several.queue, position: several.position)))
        }
        queue = Self.queue(several.queue, movingToFront: stuck.map(\.item), at: several.position)
        position = several.position + stuck.count
        liveItemID = nil
        phase = .sorting
        leaveOutDeleted()
        report(problems, "not put back")
        return stuck.isEmpty
    }

    private static func queue(_ queue: [SortItem], movingToFront items: [SortItem], at position: Int) -> [SortItem] {
        let ids = Set(items.map(\.id))
        return queue[..<position] + items + queue[position...].filter { !ids.contains($0.id) }
    }

    /// Runs `work` on each value off the main thread. One that fails doesn't stop the rest.
    private func runOnEach<Value: Sendable>(
        _ values: [Value], _ status: String, _ work: @escaping @Sendable (Value) throws -> URL?
    ) async -> [Result<URL?, any Error>] {
        (try? await runFileMove(status) { values.map { value in Result { try work(value) } } }) ?? []
    }

    /// Says which files couldn't be dealt with, the first few by name.
    private func report(_ problems: [String], _ what: String) {
        guard !problems.isEmpty else { return }
        let more = problems.count > 6 ? "\nand \(problems.count - 6) more." : ""
        errorMessage = "\(Self.files(problems.count)) \(problems.count == 1 ? what.replacingOccurrences(of: "they are", with: "it is") : what).\n"
            + problems.prefix(6).joined(separator: "\n") + more
    }

    nonisolated private static func files(_ count: Int) -> String {
        count == 1 ? "1 file" : "\(count.formatted()) files"
    }

    // MARK: Moving to a folder

    /// Where a swipe down goes: the folder used last, or the first one pinned.
    var moveTarget: URL? {
        if let lastMoveFolder, pinnedFolders.contains(lastMoveFolder) { return lastMoveFolder }
        return pinnedFolders.first
    }

    /// Asks the card stack to send the current card to `folder`.
    func requestMove(to folder: URL) {
        guard takesRequests else { return }
        swipeRequest = SwipeRequest(decision: .move, folder: folder)
    }

    /// Whether the current file can go to `folder`. Says why when it can't.
    func checkMove(to folder: URL) -> Bool {
        guard phase == .sorting, !isMovingFile, let item = current else { return false }
        guard let problem = Self.problem(moving: item, to: folder) else { return true }
        errorMessage = problem
        return false
    }

    /// Why `item` can't go to `folder`, or nil when it can.
    nonisolated private static func problem(moving item: SortItem, to folder: URL) -> String? {
        let name = folder.lastPathComponent
        if !isFolder(folder) {
            return "The folder “\(name)” can’t be found. It may have been moved or renamed, or its disk isn’t connected."
        } else if item.url.deletingLastPathComponent().resolvingSymlinksInPath().path == folder.resolvingSymlinksInPath().path {
            return "“\(item.name)” is already in “\(name)”."
        } else if FileManager.default.fileExists(atPath: folder.appending(path: item.name).path) {
            return "“\(name)” already has a file named “\(item.name)”, so this one was left where it is. Rename it to move it there."
        }
        return nil
    }

    /// Moves a file into `folder`, never over another one, and returns where it is now.
    nonisolated private static func move(_ item: SortItem, to folder: URL) throws -> URL {
        if let problem = problem(moving: item, to: folder) { throw FileProblem(errorDescription: problem) }
        let destination = folder.appending(path: item.name, directoryHint: .notDirectory)
        do {
            try FileManager.default.moveItem(at: item.url, to: destination)
        } catch {
            throw FileProblem(errorDescription: "“\(item.name)” couldn’t be moved to “\(folder.lastPathComponent)”. \(error.localizedDescription)")
        }
        return destination
    }

    /// Moves the current file into `folder` and goes on to the next one. A file already there
    /// with the same name is never replaced.
    func moveCurrent(to folder: URL) async -> Bool {
        guard checkMove(to: folder), let item = current else { return false }
        let destination: URL
        do {
            destination = try await runFileMove("Moving “\(item.name)” to “\(folder.lastPathComponent)”…") {
                try Self.move(item, to: folder)
            }
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
        let file = MovedFile(item: item, folder: folder, url: destination)
        moved.append(file)
        lastMoveFolder = folder
        advance(recording: .moved(file))
        return true
    }

    /// Runs a move off the main thread. Until it ends the session stays where it is.
    private func runFileMove<Outcome: Sendable>(_ status: String, _ move: @escaping @Sendable () throws -> Outcome) async throws -> Outcome {
        let task = Task.detached(priority: .userInitiated) { try move() }
        fileMoveStatus = status
        fileMove = Task.detached { _ = try await task.value }
        let showing = Task {
            try await Task.sleep(for: .seconds(0.3))
            isBusy = true
        }
        defer {
            showing.cancel()
            fileMove = nil
            if isBusy { isBusy = false }
        }
        return try await task.value
    }

    // MARK: Renaming

    var canRename: Bool { phase == .sorting && current != nil && !isMovingFile }

    /// Asks to type a new name on the current card. The card stack begins it once no card is moving.
    func requestRename() {
        guard takesRequests, canRename, !isRenaming else { return }
        wantsRename = true
    }

    func beginRename() {
        wantsRename = false
        guard takesRequests, canRename, !isRenaming, let item = current else { return }
        renameDraft = item.editableName
        isRenaming = true
    }

    func cancelRename() {
        wantsRename = false
        isRenaming = false
    }

    /// Gives the current file the name typed, if one is being typed. Returns false when it can't
    /// have that name, and then the name stays open for changes.
    @discardableResult
    func finishRename() -> Bool {
        guard isRenaming, let item = current else { return true }
        let name = draftName(for: item)
        // As in Finder, clearing the name leaves the file as it was.
        guard name != item.name, name != item.fixedSuffix else {
            isRenaming = false
            return true
        }
        guard renameProblem == nil else { return false }
        let destination = item.url.deletingLastPathComponent().appending(path: name, directoryHint: .notDirectory)
        do {
            try FileManager.default.moveItem(at: item.url, to: destination)
        } catch {
            renameError = FileManager.default.fileExists(atPath: item.url.path)
                ? "The file couldn’t be renamed. \(error.localizedDescription)"
                : "“\(item.name)” can’t be found. It may have been moved or deleted."
            return false
        }
        let renamed = item.renamed(to: destination)
        history.append(.renamed(from: item, to: renamed))
        replaceItem(with: renamed)
        isRenaming = false
        return true
    }

    /// Why the current file can't have the name typed so far.
    var renameProblem: String? {
        guard isRenaming, let item = current else { return nil }
        if let renameError { return renameError }
        let name = draftName(for: item)
        if name == item.name { return nil }
        // Finder shows a colon in a name as a slash, and takes neither.
        if name.contains("/") || (name.contains(":") && !item.name.contains(":")) {
            return "A name can’t contain “/” or “:”."
        }
        if name.hasPrefix("."), name != item.fixedSuffix, !item.name.hasPrefix(".") {
            return "A name that starts with a period would hide the file."
        }
        if name.utf8.count > 255 { return "This name is too long." }
        if Self.isTaken(item.url.deletingLastPathComponent().appending(path: name), byOtherThan: item.url) {
            return "There’s already a file named “\(name)” in this folder."
        }
        return nil
    }

    /// The whole name typed so far. The fixed suffix isn't doubled when it was typed as well.
    private func draftName(for item: SortItem) -> String {
        guard renameDraft != item.editableName else { return item.name }
        let typed = renameDraft.components(separatedBy: .newlines).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        let suffix = item.fixedSuffix
        guard !suffix.isEmpty, typed.lowercased().hasSuffix(suffix.lowercased()) else { return typed + suffix }
        return typed.dropLast(suffix.count) + suffix
    }

    /// Saves the name typed before leaving the card, or drops it when the file can't have it.
    private func endRename() {
        finishRename()
        cancelRename()
    }

    /// Updates a file whose name changed wherever the session will show it next.
    private func replaceItem(with item: SortItem) {
        for index in queue.indices where queue[index].id == item.id {
            if queue[index].url.pathExtension != item.url.pathExtension { PreviewCache.shared.forget(item) }
            queue[index] = item
        }
        duplicateGroups = duplicateGroups.map { group in
            guard group.items.contains(where: { $0.id == item.id }) else { return group }
            var copy = item
            copy.duplicateOf = nil
            return DuplicateGroup(id: group.id, digest: group.digest, size: group.size,
                                  items: group.items.map { $0.id == item.id ? copy : $0 })
        }
    }

    /// Whether a file other than the one at `url` is at `destination`. On most disks a name that
    /// differs only in upper and lower case leads to the same file, which may take it.
    nonisolated private static func isTaken(_ destination: URL, byOtherThan url: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: destination.path) else { return false }
        guard destination.path.compare(url.path, options: .caseInsensitive) == .orderedSame else { return true }
        let ids = [destination, url].map {
            try? URL(filePath: $0.path).resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
        }
        guard let first = ids[0], let second = ids[1] else { return true }
        return !first.isEqual(second)
    }

    // MARK: Pinned folders

    /// One for each of the number keys 1 to 9.
    static let maximumPins = 9
    private static let pinnedKey = "pinnedFolders"

    var canPinMore: Bool { pinnedFolders.count < Self.maximumPins }

    /// Asks for folders to pin.
    func choosePinnedFolders() {
        for url in askForPins(multiple: true, prompt: "Pin", message: "Choose folders to move files to while sorting.") {
            pin(url)
        }
    }

    /// Asks for a first folder to pin, then moves the current file there.
    func choosePinnedFolderForCurrent() {
        guard phase == .sorting, let item = current else { return }
        let chosen = askForPins(multiple: false, prompt: "Pin and Move",
                                message: "Choose a folder for “\(item.name)”. It stays pinned under the card for the next files.")
        if let url = chosen.first, let folder = pin(url), current?.id == item.id {
            requestMove(to: folder)
        }
    }

    private func askForPins(multiple: Bool, prompt: String, message: String) -> [URL] {
        guard canPinMore else {
            errorMessage = "You can pin up to \(Self.maximumPins) folders. Unpin one first."
            return []
        }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = multiple
        panel.prompt = prompt
        panel.message = message
        return panel.runModal() == .OK ? panel.urls : []
    }

    /// Pins a folder and returns it as it is listed, or nil when it can't be pinned.
    @discardableResult
    func pin(_ url: URL) -> URL? {
        let folder = URL(filePath: url.standardizedFileURL.path, directoryHint: .isDirectory)
        if pinnedFolders.contains(folder) { return folder }
        guard canPinMore, Self.isFolder(folder) else { return nil }
        pinnedFolders.append(folder)
        savePinned()
        return folder
    }

    func unpin(_ folder: URL) {
        pinnedFolders.removeAll { $0 == folder }
        savePinned()
    }

    /// Moves a pin along the row, which also changes its number key.
    func shiftPin(_ folder: URL, by offset: Int) {
        guard let index = pinnedFolders.firstIndex(of: folder),
              pinnedFolders.indices.contains(index + offset) else { return }
        pinnedFolders.swapAt(index, index + offset)
        savePinned()
    }

    private func savePinned() {
        UserDefaults.standard.set(pinnedFolders.map(\.path), forKey: Self.pinnedKey)
    }

    /// Folders that can't be found stay pinned, since their disk may be connected again.
    private static func loadPinned() -> [URL] {
        (UserDefaults.standard.stringArray(forKey: pinnedKey) ?? [])
            .prefix(maximumPins)
            .map { URL(filePath: $0, directoryHint: .isDirectory) }
    }

    // MARK: Duplicates

    /// The sets still holding at least two copies: files moved to the Trash or a folder are
    /// left out, and come back when they are put back.
    var duplicateSets: [DuplicateGroup] {
        let gone = Set(trashed.map(\.item.id) + moved.map(\.id))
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
                addTrashed([(item, trashURL)])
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
        guard canReturnToDuplicates, !isMovingFile else { return }
        endRename()
        liveItemID = nil
        swipeRequest = nil
        undoRequest = nil
        phase = .duplicates
    }

    // MARK: Empty folders

    /// Asks which folders to look for empty ones in.
    func chooseFoldersToCleanUp() {
        guard !isMovingFile, emptyFolders == nil, !showSettings, errorMessage == nil, showAllOffer == nil,
              NSApp.modalWindow == nil else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Find Empty Folders"
        panel.message = "Choose one or more folders to look for empty folders in."
        guard panel.runModal() == .OK, let first = panel.urls.first else { return }
        let name = panel.urls.count == 1 ? FileManager.default.displayName(atPath: first.path) : "\(panel.urls.count) Folders"
        findEmptyFolders(in: panel.urls, name: name)
    }

    /// Opens the sheet and fills it with the empty folders in `roots`.
    func findEmptyFolders(in roots: [URL], name: String) {
        emptyFolders = EmptyFolderSearch(roots: roots, name: name)
        emptyFolderTask?.cancel()
        let kept = pinnedFolders
        let work = Task.detached(priority: .userInitiated) { try EmptyFolders.find(in: roots, keeping: kept) }
        emptyFolderTask = Task { [weak self] in
            let result = await withTaskCancellationHandler { await work.result } onCancel: { work.cancel() }
            guard let self, !Task.isCancelled, self.emptyFolders != nil else { return }
            switch result {
            case .success(let found):
                self.emptyFolders?.found = found
            case .failure(let error):
                self.emptyFolders?.found = []
                self.emptyFolders?.problem = error.localizedDescription
            }
        }
    }

    /// The same for what was just sorted.
    func cleanUpSortedFolders() {
        findEmptyFolders(in: sortedFolders, name: sourceName)
    }

    /// How many empty folders are in what was just sorted.
    func countLeftoverEmptyFolders() async -> Int {
        let roots = sortedFolders, kept = pinnedFolders
        guard !roots.isEmpty else { return 0 }
        return await Task.detached(priority: .utility) { (try? EmptyFolders.find(in: roots, keeping: kept).count) ?? 0 }.value
    }

    /// The opened folders, unless Settings leaves their subfolders out.
    private var sortedFolders: [URL] {
        ScanOptions.current.includeSubfolders ? openedURLs.filter(Self.isFolder) : []
    }

    func closeEmptyFolders() {
        guard !isTrashingFolders else { return }
        emptyFolderTask?.cancel()
        emptyFolders = nil
    }

    /// Moves `folders` to the Trash. Each is looked into again first, and stays if something has
    /// been put in it since.
    func trashEmptyFolders(_ folders: [URL]) async {
        guard emptyFolders != nil, !isTrashingFolders, !folders.isEmpty else { return }
        isTrashingFolders = true
        defer { isTrashingFolders = false }
        let kept = pinnedFolders
        let (moved, problems) = await Task.detached(priority: .userInitiated) {
            var moved: [TrashedFolder] = []
            var problems: [String] = []
            for folder in folders {
                guard EmptyFolders.isEmpty(folder, keeping: kept) else {
                    problems.append("“\(folder.lastPathComponent)” isn’t empty any more, so it was left where it is.")
                    continue
                }
                do {
                    var resulting: NSURL?
                    try FileManager.default.trashItem(at: folder, resultingItemURL: &resulting)
                    moved.append(TrashedFolder(url: folder, trashURL: resulting as URL?))
                } catch {
                    problems.append("“\(folder.lastPathComponent)” couldn’t be moved to the Trash. \(error.localizedDescription)")
                }
            }
            return (moved, problems)
        }.value
        emptyFolders?.trashed = moved
        emptyFolders?.problem = problems.isEmpty ? nil : problems.prefix(3).joined(separator: "\n")
            + (problems.count > 3 ? "\nand \(problems.count - 3) more." : "")
        if !moved.isEmpty, phase == .sorting || phase == .summary { history.append(.cleanedFolders(moved)) }
    }

    /// Puts back the folders the sheet just moved to the Trash.
    func putBackEmptyFolders() async {
        guard let search = emptyFolders, !search.trashed.isEmpty, !isTrashingFolders else { return }
        if case .cleanedFolders = history.last {
            await undo()
            return
        }
        do {
            try Self.putBack(search.trashed)
            findEmptyFolders(in: search.roots, name: search.name)
        } catch {
            emptyFolders?.problem = "The folders couldn’t be put back. \(error.localizedDescription)"
        }
    }

    /// An empty folder no longer in the Trash is made again.
    nonisolated private static func putBack(_ folders: [TrashedFolder]) throws {
        let fm = FileManager.default
        for folder in folders where !fm.fileExists(atPath: folder.url.path) {
            try fm.createDirectory(at: folder.url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let trashURL = folder.trashURL, fm.fileExists(atPath: trashURL.path) {
                try fm.moveItem(at: trashURL, to: folder.url)
            } else {
                try fm.createDirectory(at: folder.url, withIntermediateDirectories: false)
            }
        }
    }

    // MARK: Trash

    private func loadTrash() {
        Task {
            let found = await Task.detached(priority: .userInitiated) { TrashLog.load() }.value
            let known = Set(inTrash.map(\.id))
            inTrash = found.filter { !known.contains($0.id) } + inTrash
        }
    }

    /// Takes files off the list that were emptied from the Trash or put back in Finder.
    func checkTrash() {
        let files = inTrash
        guard !files.isEmpty else { return }
        Task {
            let gone = await Task.detached(priority: .userInitiated) { TrashLog.gone(in: files) }.value
            guard !gone.isEmpty else { return }
            // One put back and moved to the Trash again meanwhile has another date.
            let ids = Set(inTrash.filter { gone[$0.id] == $0.date }.map(\.id))
            guard !ids.isEmpty else { return }
            inTrash.removeAll { ids.contains($0.id) }
            TrashLog.remove(Array(ids))
        }
    }

    private func addTrashed(_ files: [(item: SortItem, trashURL: URL?)]) {
        let files = files.map { TrashedFile(item: $0.item, trashURL: $0.trashURL, whileSorting: scanKind == .sort) }
        trashed += files
        guard !isDemo else { return }
        inTrash += files
        TrashLog.add(files)
        freedInAll.add(files.map(\.item.size))
    }

    private func removeTrashed(_ ids: Set<UUID>) {
        var sizes: [UUID: Int64] = [:]
        // The list can be long, so it is gone through once.
        func isLeaving(_ file: TrashedFile) -> Bool {
            guard ids.contains(file.id) else { return false }
            sizes[file.id] = file.item.size
            return true
        }
        trashed.removeAll(where: isLeaving)
        guard !isDemo else { return }
        inTrash.removeAll(where: isLeaving)
        guard !sizes.isEmpty else { return }
        TrashLog.remove(Array(sizes.keys))
        freedInAll.takeBack(Array(sizes.values))
    }

    /// Asks before deleting the listed files for good. Anything else in the Trash isn't touched.
    func requestEmptyTrash() {
        let files = trashList
        guard !files.isEmpty, !isMovingFile, !showSettings, errorMessage == nil, showAllOffer == nil, emptyTrashOffer == nil,
              emptyFolders == nil, similarFiles == nil, NSApp.modalWindow == nil, finishRename() else {
            NSSound.beep()
            return
        }
        emptyTrashOffer = EmptyTrashOffer(files: files, isDemo: isDemo)
    }

    /// Deletes the files asked about. Those that can't be deleted stay listed.
    func emptyTrash(_ offer: EmptyTrashOffer) async {
        guard !isMovingFile, offer.isDemo == isDemo else { return }
        let files = offer.files
        let outcomes = (try? await runFileMove("Deleting \(Self.files(files.count))…") { files.map { $0.delete() } }) ?? []
        var ids = Set<UUID>()
        var problems: [String] = []
        for (file, outcome) in zip(files, outcomes) {
            switch outcome {
            case .deleted, .gone: ids.insert(file.id)
            case .left(let reason): problems.append(reason)
            }
        }
        deleted.formUnion(trashed.map(\.id).filter(ids.contains))
        forgetDeletedInHistory()
        if !offer.isDemo {
            inTrash.removeAll { ids.contains($0.id) }
            TrashLog.remove(Array(ids))
        }
        report(problems, "not deleted")
    }

    /// Nothing about a deleted file can be undone, so Undo goes on with the decision before.
    private func forgetDeletedInHistory() {
        history = history.compactMap { entry in
            switch entry {
            case let .decision(item, _, _), let .renamed(_, item):
                return deleted.contains(item.id) ? nil : entry
            case .several(var several):
                several.files.removeAll { deleted.contains($0.item.id) }
                return several.files.isEmpty ? nil : .several(several)
            case .moved, .cleanedFolders, .beganReview:
                return entry
            }
        }
    }

    /// Brings a file back from the Trash from the Trash panel. It then counts as kept.
    func restore(_ file: TrashedFile) {
        do {
            if file.isDiskMissing { throw RestoreError.missingDisk(file.item.name) }
            if file.isGone { throw RestoreError.missing(file.item.name) }
            try Self.putBack(file.item, from: file.trashURL)
        } catch {
            errorMessage = error.localizedDescription
            checkTrash()
            return
        }
        let isFromThisSession = trashed.contains { $0.id == file.id }
        removeTrashed([file.id])
        guard isFromThisSession else {
            if file.whileSorting { _ = try? SortProgress.add([.init(item: file.item)]) }
            return
        }
        kept.append(file.item)
        rememberSorted([.init(item: file.item)])
        if let index = history.lastIndex(where: {
            if case let .decision(item, .delete, _) = $0 { return item.id == file.item.id }
            return false
        }) {
            history[index] = .decision(file.item, .keep, trashURL: nil)
        }
    }

    nonisolated private static func putBack(_ item: SortItem, from trashURL: URL?) throws {
        guard let trashURL else { throw RestoreError.noTrashLocation(item.name) }
        try putBack(item, from: trashURL, ifMissing: .missing(item.name))
    }

    /// Returns a file to where it was found, unless something else has taken its place.
    nonisolated private static func putBack(_ item: SortItem, from url: URL, ifMissing missing: RestoreError) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { throw missing }
        guard !isTaken(item.url, byOtherThan: url) else { throw RestoreError.occupied(item.name) }
        try fm.createDirectory(at: item.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.moveItem(at: url, to: item.url)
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

    nonisolated static func isFolder(_ url: URL) -> Bool {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        return values?.isDirectory == true && values?.isPackage != true
    }
}
