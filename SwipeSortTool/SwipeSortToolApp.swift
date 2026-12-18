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
        }
        .defaultSize(width: 1120, height: 860)
        .windowToolbarStyle(.unified)
        .commands { SortCommands(session: session) }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        Updater.shared.start()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

struct SortCommands: Commands {
    let session: SortSession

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
            Button("Try Demo Files") { session.startDemo() }
            Button("Find Duplicates in Demo Files") { session.startDemo(for: .duplicates) }
            Divider()
            Button("Back to Start") { session.goHome() }
                .keyboardShortcut("w", modifiers: [.command, .shift])
        }

        CommandGroup(replacing: .undoRedo) {
            Button("Undo Last Decision") { session.requestUndo() }
                .keyboardShortcut("z")
        }

        CommandMenu("Sort") {
            Button("Keep") { session.requestSwipe(.keep) }
                .keyboardShortcut(.rightArrow, modifiers: [])
            Button("Move to Trash") { session.requestSwipe(.delete) }
                .keyboardShortcut(.leftArrow, modifiers: [])
            Button("Decide Later") { session.requestSwipe(.skip) }
                .keyboardShortcut(.upArrow, modifiers: [])
            Divider()
            Button("Toggle Live Preview") { session.toggleLivePreview() }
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
            Button("Show Session Trash") { session.showTrashPanel.toggle() }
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
