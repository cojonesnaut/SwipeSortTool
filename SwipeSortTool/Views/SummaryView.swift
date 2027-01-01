import SwiftUI

struct SummaryView: View {
    @Environment(SortSession.self) private var session
    @State private var appeared = false
    @State private var emptyFolderCount = 0

    var body: some View {
        ScrollView {
            VStack(spacing: 30) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 70))
                    .foregroundStyle(.white, .green)
                    .symbolEffect(.bounce, value: appeared)
                    .padding(.top, 20)

                VStack(spacing: 8) {
                    Text(session.leftForLater.isEmpty ? "All sorted" : "Session finished")
                        .font(.system(size: 42, weight: .bold, design: .rounded))
                    Text(headline)
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 560)
                }

                GlassEffectContainer(spacing: 16) {
                    HStack(spacing: 16) {
                        SummaryTile(title: "Kept", count: session.kept.count, detail: Formatting.bytes(session.keptBytes),
                                    symbol: Decision.keep.symbol, tint: Decision.keep.tint)
                        if !session.moved.isEmpty {
                            SummaryTile(title: "Moved to folders", count: session.moved.count, detail: Formatting.bytes(session.movedBytes),
                                        symbol: Decision.move.symbol, tint: Decision.move.tint)
                        }
                        SummaryTile(title: "Moved to Trash", count: session.trashed.count, detail: "\(Formatting.bytes(session.trashedBytes)) freed",
                                    symbol: Decision.delete.symbol, tint: Decision.delete.tint)
                        SummaryTile(title: "Left untouched", count: session.leftForLater.count, detail: Formatting.bytes(session.leftForLaterBytes),
                                    symbol: Decision.skip.symbol, tint: Decision.skip.tint)
                    }
                }
                .frame(maxWidth: 820)

                if !session.trashed.isEmpty {
                    Label("Files in the Trash can be put back until the Trash is emptied — from the session trash list here, or with Put Back in Finder.",
                          systemImage: "arrow.uturn.backward.circle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 560)
                }

                if emptyFolderCount > 0 {
                    Button {
                        session.cleanUpSortedFolders()
                    } label: {
                        Label("Clean Up \(EmptyFoldersView.count(emptyFolderCount).capitalized)…", systemImage: "folder.badge.minus")
                    }
                    .buttonStyle(.glass)
                    .controlSize(.large)
                }

                GlassEffectContainer(spacing: 12) {
                    HStack(spacing: 12) {
                        if !session.trashed.isEmpty {
                            Button {
                                session.showTrashPanel = true
                            } label: {
                                Label("Review Session Trash", systemImage: "trash")
                            }
                            .buttonStyle(.glass)

                            Button {
                                session.openTrash()
                            } label: {
                                Label("Open Trash in Finder", systemImage: "arrow.up.forward.app")
                            }
                            .buttonStyle(.glass)
                        }

                        Button {
                            session.chooseFolder()
                        } label: {
                            Label("Sort Another Folder", systemImage: "folder")
                                .padding(.horizontal, 4)
                        }
                        .buttonStyle(.glassProminent)
                    }
                    .controlSize(.extraLarge)
                }

                HStack(spacing: 18) {
                    if session.canReturnToDuplicates {
                        Button("Back to Duplicates") { session.returnToDuplicates() }
                    }
                    if session.canUndo {
                        Button("Undo Last Decision") { session.requestUndo() }
                    }
                    Button("Back to Start") { session.goHome() }
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
            }
            .padding(40)
            .frame(maxWidth: .infinity)
        }
        .onAppear { appeared = true }
        // Cleaning up and undoing it both change the history.
        .task(id: session.history.count) {
            let count = await session.countLeftoverEmptyFolders()
            if !Task.isCancelled { emptyFolderCount = count }
        }
    }

    private var headline: String {
        session.resumesLater ? "\(sorted) Open it again to go on with the rest." : sorted
    }

    private var sorted: String {
        let sorted = session.kept.count + session.trashed.count + session.moved.count
        let files = sorted == 1 ? "1 file" : "\(sorted.formatted()) files"
        if session.trashedBytes > 0 {
            let total = session.freedInAll.bytes
            let inAll = total > session.trashedBytes && !session.isDemo ? " That makes \(Formatting.bytes(total)) freed so far." : ""
            return "You sorted \(files) in \(session.sourceName) and cleared \(Formatting.bytes(session.trashedBytes)).\(inAll)"
        }
        return "You sorted \(files) in \(session.sourceName)."
    }
}

private struct SummaryTile: View {
    let title: String
    let count: Int
    let detail: String
    let symbol: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: symbol)
                .font(.title2.weight(.semibold))
                .foregroundStyle(tint)
            Text(count, format: .number)
                .font(.system(size: 44, weight: .bold, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText())
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular.tint(tint.opacity(0.12)), in: .rect(cornerRadius: 26))
    }
}
