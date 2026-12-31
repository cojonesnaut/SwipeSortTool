import SwiftUI

/// The pinned folders under the card. Each takes the current file with a click or its number
/// key, and the highlighted one also takes it with a swipe down.
struct FolderBar: View {
    @Environment(SortSession.self) private var session
    @State private var showsStatus = false

    var body: some View {
        Group {
            if showsStatus {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(session.fileMoveStatus)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 16)
                .frame(height: 36)
                .glassEffect(.regular, in: .capsule)
            } else {
                ViewThatFits(in: .horizontal) {
                    row
                    ScrollView(.horizontal) { row }
                        .scrollIndicators(.hidden)
                }
            }
        }
        .frame(height: 36)
        // Most moves are over at once; only one that copies to another disk is worth showing.
        .task(id: session.isMovingFile) {
            showsStatus = false
            guard session.isMovingFile else { return }
            try? await Task.sleep(for: .seconds(0.4))
            if !Task.isCancelled { showsStatus = true }
        }
    }

    private var row: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                ForEach(Array(session.pinnedFolders.enumerated()), id: \.element) { index, folder in
                    FolderChip(folder: folder, number: index + 1, isTarget: folder == session.moveTarget)
                }
                if session.canPinMore {
                    Button {
                        session.choosePinnedFolders()
                    } label: {
                        Label(session.pinnedFolders.isEmpty ? "Pin a Folder to Move Files To…" : "Pin Folder…", systemImage: "plus")
                            .labelStyle(PinLabelStyle(iconOnly: !session.pinnedFolders.isEmpty))
                            .frame(height: 36)
                            .contentShape(.capsule)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: .capsule)
                    .help("Pin a folder to move files to")
                    .accessibilityLabel("Pin Folder")
                }
            }
        }
    }
}

private struct FolderChip: View {
    @Environment(SortSession.self) private var session
    let folder: URL
    let number: Int
    /// Whether a swipe down goes here.
    let isTarget: Bool

    var body: some View {
        Button {
            session.requestMove(to: folder)
        } label: {
            HStack(spacing: 7) {
                Text(number, format: .number)
                    .font(.system(.caption, design: .rounded).weight(.bold))
                    .frame(width: 20, height: 20)
                    .background(.primary.opacity(0.1), in: .rect(cornerRadius: 6))
                Text(folder.lastPathComponent)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 150)
                    .fixedSize()
                if isTarget {
                    Image(systemName: "arrow.down")
                        .font(.caption.weight(.bold))
                }
            }
            .padding(.leading, 8)
            .padding(.trailing, 13)
            .frame(height: 36)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .glassEffect(isTarget ? .regular.tint(Decision.move.tint.opacity(0.45)).interactive() : .regular.interactive(), in: .capsule)
        .disabled(session.current == nil)
        .help("Move to \(Formatting.abbreviatedPath(folder)) (\(number)\(isTarget ? " or ↓" : ""))")
        .accessibilityLabel("Move to \(folder.lastPathComponent)")
        .contextMenu {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
            Divider()
            Button("Move Left") { session.shiftPin(folder, by: -1) }
                .disabled(number == 1)
            Button("Move Right") { session.shiftPin(folder, by: 1) }
                .disabled(number == session.pinnedFolders.count)
            Divider()
            Button("Unpin") { session.unpin(folder) }
        }
    }
}

/// A plus sign alone once there are pins, with its title before that.
private struct PinLabelStyle: LabelStyle {
    let iconOnly: Bool

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 7) {
            configuration.icon
            if !iconOnly { configuration.title }
        }
        .font(.subheadline.weight(.semibold))
        .padding(.horizontal, iconOnly ? 11 : 15)
    }
}
