import SwiftUI

@main
struct SwipeSortToolApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var session = SortSession()

    var body: some Scene {
        Window("SwipeSortTool", id: "main") {
            ContentView()
                .environment(session)
                .frame(minWidth: 860, minHeight: 680)
                .onAppear { appDelegate.session = session }
        }
        .defaultSize(width: 1120, height: 860)
        .windowToolbarStyle(.unified)
        .commands { SortCommands(session: session) }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var session: SortSession?

    func applicationDidFinishLaunching(_ notification: Notification) {
        Updater.shared.start()
    }

    /// The Trash may have been emptied in Finder.
    func applicationDidBecomeActive(_ notification: Notification) { session?.checkTrash() }

    func applicationWillTerminate(_ notification: Notification) { TrashLog.finish() }

    /// Waits for a file still on its way to another disk, so no half-copied file is left there.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let move = session?.fileMove else { return .terminateNow }
        // AppKit now waits in a run loop of its own, perhaps with the main queue held up, so the
        // answer goes through the run loop.
        Task.detached {
            _ = await move.result
            RunLoop.main.perform(inModes: [.common, .modalPanel]) {
                MainActor.assumeIsolated { NSApp.reply(toApplicationShouldTerminate: true) }
            }
            CFRunLoopWakeUp(CFRunLoopGetMain())
        }
        return .terminateLater
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

struct SortCommands: Commands {
    let session: SortSession

    /// Runs what a key does that also edits text, unless it was meant for a name. The name takes such
    /// keys once it is open, but one pressed just before that must not decide about the file.
    private func act(_ action: () -> Void) {
        let isKey = NSApp.currentEvent?.type == .keyDown
        if session.wantsRename || session.wantsSimilar || session.isRenaming && isKey { return }
        action()
    }

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            CheckForUpdatesButton()
        }

        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { session.showSettings.toggle() }
                .keyboardShortcut(",")
        }

        CommandGroup(replacing: .newItem) {
            Button("Open Folder…") { session.chooseFolder() }
                .keyboardShortcut("o")
            Button("Find Duplicates…") { session.findDuplicates() }
                .keyboardShortcut("d", modifiers: [.command, .shift])
            Button("Clean Up Empty Folders…") { session.chooseFoldersToCleanUp() }
            // Only the files listed in the Trash panel, unlike in Finder.
            Button("Empty Trash…") { act { session.requestEmptyTrash() } }
                .keyboardShortcut(.delete, modifiers: [.command, .shift])
            Divider()
            Button("Try Demo Files") { session.startDemo() }
            Button("Find Duplicates in Demo Files") { session.startDemo(for: .duplicates) }
            Divider()
            Button("Back to Start") { session.goHome() }
                .keyboardShortcut("w", modifiers: [.command, .shift])
        }

        CommandGroup(replacing: .undoRedo) {
            Button(session.isRenaming ? "Undo Typing" : "Undo Last Decision") {
                if session.isRenaming {
                    NSApp.sendAction(Selector(("undo:")), to: nil, from: nil)
                } else {
                    session.requestUndo()
                }
            }
            .keyboardShortcut("z")
        }

        CommandMenu("Sort") {
            Button("Keep") { act { session.requestSwipe(.keep) } }
                .keyboardShortcut(.rightArrow, modifiers: [])
            Button("Move to Trash") { act { session.requestSwipe(.delete) } }
                .keyboardShortcut(.leftArrow, modifiers: [])
            Button("Decide Later") { act { session.requestSwipe(.skip) } }
                .keyboardShortcut(.upArrow, modifiers: [])
            Button("Move to Last Folder Used") { act { session.requestSwipe(.move) } }
                .keyboardShortcut(.downArrow, modifiers: [])
            Menu("Move to Folder") {
                ForEach(Array(session.pinnedFolders.enumerated()), id: \.element) { index, folder in
                    Button(folder.lastPathComponent) { act { session.requestMove(to: folder) } }
                        .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: [])
                }
                Divider()
                Button("Pin Folder…") { session.choosePinnedFolders() }
                    .disabled(!session.canPinMore)
            }
            Divider()
            Button("Rename") { session.requestRename() }
                .keyboardShortcut(.return, modifiers: [])
            Button("Several Files at Once…") { session.requestSimilar() }
                .keyboardShortcut("a", modifiers: [.command, .shift])
            Button("Toggle Live Preview") { act { session.toggleLivePreview() } }
                .keyboardShortcut(.space, modifiers: [])
            Button("Open in Default App") { session.openCurrent() }
                .keyboardShortcut(.downArrow, modifiers: .command)
            Button("Reveal in Finder") { session.revealCurrent() }
                .keyboardShortcut("r")
            Divider()
            Button("Review Skipped Files") { session.reviewSkipped() }
                .keyboardShortcut("l", modifiers: [.command, .shift])
            Button("Finish Session") { session.finish() }
                .keyboardShortcut(.return, modifiers: .command)
            Button("Back to Duplicates") { session.returnToDuplicates() }
                .disabled(!session.canReturnToDuplicates)
        }

        CommandGroup(before: .toolbar) {
            Button("Show Trash Panel") { session.showTrashPanel.toggle() }
                .keyboardShortcut("t", modifiers: [.command, .option])
            Divider()
        }
    }
}

/// "Check for Updates…", disabled while a check is already running.
struct CheckForUpdatesButton: View {
    private var updater = Updater.shared

    var body: some View {
        Button("Check for Updates…") { updater.checkForUpdates() }
            .disabled(!updater.canCheckForUpdates)
    }
}
