import SwiftUI

/// Lists every set of identical files a duplicate scan found. One copy of each set always
/// stays; the others can go to the Trash at once, or be sorted one card at a time.
struct DuplicatesView: View {
    @Environment(SortSession.self) private var session
    @State private var confirmingTrash = false

    var body: some View {
        let sets = session.duplicateSets

        VStack(spacing: 16) {
            if sets.isEmpty {
                Spacer(minLength: 0)
                NoDuplicatesView(foundAny: !session.duplicateGroups.isEmpty)
                Spacer(minLength: 0)
            } else {
                DuplicatesHeader(sets: sets)
                ScrollView {
                    LazyVStack(spacing: 14) {
                        ForEach(sets) { group in
                            DuplicateGroupCard(group: group)
                        }
                    }
                    .padding(.horizontal, 2)
                    .padding(.bottom, 8)
                    .frame(maxWidth: 820)
                    .frame(maxWidth: .infinity)
                }
                .scrollEdgeEffectStyle(.soft, for: .all)
                actionBar
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 6)
        .padding(.bottom, 20)
        .confirmationDialog(
            trashQuestion,
            isPresented: $confirmingTrash,
            titleVisibility: .visible
        ) {
            Button("Move to Trash", role: .destructive) {
                Task { await session.trashSelectedDuplicates() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Each copy is checked against one that stays before it moves. You can put them back from the session trash list or from Finder’s Trash.")
        }
    }

    private var trashQuestion: String {
        let count = session.selectedDuplicates.count
        return "Move \(count == 1 ? "1 copy" : "\(count.formatted()) copies") (\(Formatting.bytes(session.selectedDuplicateBytes))) to the Trash?"
    }

    private var actionBar: some View {
        let count = session.selectedDuplicates.count
        let busy = session.isTrashingDuplicates

        return HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(count == 0 ? "No copies marked" : "\(count.formatted()) \(count == 1 ? "copy" : "copies") marked")
                    .font(.headline)
                    .contentTransition(.numericText())
                Text(count == 0 ? "Mark the copies you don’t need." : "\(Formatting.bytes(session.selectedDuplicateBytes)) to free")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .animation(.snappy, value: count)

            Spacer(minLength: 12)

            GlassEffectContainer(spacing: 12) {
                HStack(spacing: 12) {
                    Button {
                        session.swipeThroughDuplicates()
                    } label: {
                        Label(count == 0 ? "Swipe Through Copies" : "Swipe Through Marked", systemImage: "rectangle.stack")
                    }
                    .buttonStyle(.glass)
                    .help("Decide on each copy one card at a time, next to the copy that stays")

                    Button {
                        confirmingTrash = true
                    } label: {
                        if busy {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text("Checking and Moving…")
                            }
                        } else {
                            Label("Move to Trash", systemImage: "trash")
                        }
                    }
                    .buttonStyle(.glassProminent)
                    .tint(.red)
                    .disabled(count == 0)
                    .keyboardShortcut(.delete, modifiers: .command)
                }
                .controlSize(.large)
            }
        }
        .disabled(busy)
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .frame(maxWidth: 820)
        .glassEffect(.regular, in: .rect(cornerRadius: 24))
    }
}

private struct DuplicatesHeader: View {
    @Environment(SortSession.self) private var session
    let sets: [DuplicateGroup]

    var body: some View {
        let copies = sets.reduce(0) { $0 + $1.items.count - 1 }

        HStack(alignment: .firstTextBaseline, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(sets.count.formatted()) \(sets.count == 1 ? "set" : "sets") of duplicates in \(session.sourceName)")
                    .font(.headline)
                    .lineLimit(1)
                Text("\(copies.formatted()) extra \(copies == 1 ? "copy takes" : "copies take") \(Formatting.bytes(session.duplicateWastedBytes))")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            Menu {
                Button("Mark Suggested Copies") { session.selectSuggestedDuplicates() }
                Button("Unmark All") { session.deselectAllDuplicates() }
            } label: {
                Label("Mark", systemImage: "checklist")
            }
            .menuStyle(.button)
            .buttonStyle(.glass)
            .fixedSize()
            .disabled(session.isTrashingDuplicates)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .frame(maxWidth: 820)
        .glassEffect(.regular, in: .rect(cornerRadius: 24))
    }
}

private struct DuplicateGroupCard: View {
    @Environment(SortSession.self) private var session
    let group: DuplicateGroup

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: group.suggestedKeep.kind.symbol)
                    .foregroundStyle(.secondary)
                Text("\(group.items.count) identical \(group.suggestedKeep.typeName) files")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer()
                Text("\(Formatting.bytes(group.size)) each")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 2)

            ForEach(group.items) { item in
                DuplicateRow(item: item, group: group, isSuggested: item.id == group.suggestedKeep.id)
            }
        }
        .padding(12)
        .glassEffect(.regular, in: .rect(cornerRadius: 22))
    }
}

private struct DuplicateRow: View {
    @Environment(SortSession.self) private var session
    let item: SortItem
    let group: DuplicateGroup
    let isSuggested: Bool
    @State private var thumbnail: NSImage?
    @State private var isHovered = false

    var body: some View {
        let marked = session.isSelected(item)
        let canToggle = session.canToggle(item, in: group)

        HStack(spacing: 12) {
            Toggle(isOn: Binding(get: { marked }, set: { _ in session.toggle(item, in: group) })) {
                EmptyView()
            }
            .toggleStyle(.checkbox)
            .labelsHidden()
            .disabled(!canToggle)
            .help(canToggle ? (marked ? "Keep this copy" : "Mark this copy for the Trash") : "One copy of each set always stays")

            Group {
                if let thumbnail {
                    Image(nsImage: thumbnail)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: item.kind.symbol)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 44, height: 44)
            .background(.primary.opacity(0.06))
            .clipShape(.rect(cornerRadius: 9))

            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .strikethrough(marked, color: .secondary)
                Text("\(Formatting.abbreviatedPath(item.url.deletingLastPathComponent())) · \(Formatting.date(item.displayDate))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }

            Spacer(minLength: 8)

            if isHovered {
                HStack(spacing: 2) {
                    iconButton("magnifyingglass", help: "Reveal in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([item.url])
                    }
                    iconButton("arrow.up.forward.app", help: "Open in default app") {
                        NSWorkspace.shared.open(item.url)
                    }
                }
                .transition(.opacity)
            }

            badge(marked: marked)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(marked ? Color.red.opacity(0.08) : .primary.opacity(isHovered ? 0.05 : 0))
        }
        .contentShape(.rect(cornerRadius: 14))
        .onTapGesture { session.toggle(item, in: group) }
        .onHover { hovering in withAnimation(.easeOut(duration: 0.12)) { isHovered = hovering } }
        .contextMenu {
            Button("Keep Only This Copy") { session.keepOnly(item, in: group) }
            Divider()
            Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
            Button("Open in Default App") { NSWorkspace.shared.open(item.url) }
        }
        .animation(.snappy(duration: 0.2), value: marked)
        .task(id: item.id) {
            thumbnail = await PreviewCache.shared.image(for: item.url, kind: item.kind, size: .thumbnail)
        }
    }

    @ViewBuilder
    private func badge(marked: Bool) -> some View {
        let (title, tint): (String, Color) = marked
            ? (Decision.delete.title, Decision.delete.tint)
            : (isSuggested ? "Keep · suggested" : Decision.keep.title, Decision.keep.tint)
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(tint.opacity(0.14), in: .capsule)
            .help(isSuggested && !marked ? "Suggested because it isn’t in Downloads, its name doesn’t look like a copy, and it’s the oldest" : "")
    }

    private func iconButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.body.weight(.medium))
                .frame(width: 28, height: 28)
                .contentShape(.circle)
        }
        .buttonStyle(.borderless)
        .help(help)
        .accessibilityLabel(help)
    }
}

private struct NoDuplicatesView: View {
    @Environment(SortSession.self) private var session
    /// Whether the scan found sets that have all been cleared since.
    let foundAny: Bool

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: foundAny ? "checkmark.seal.fill" : "doc.on.doc")
                .font(.system(size: 56))
                .foregroundStyle(foundAny ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary), foundAny ? .green : .secondary)
                .symbolRenderingMode(foundAny ? .palette : .hierarchical)
            Text(foundAny ? "No duplicates left" : "No duplicates found")
                .font(.system(size: 30, weight: .bold, design: .rounded))
            Text(message)
                .font(.title3)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 460)

            GlassEffectContainer(spacing: 12) {
                HStack(spacing: 12) {
                    if !session.trashed.isEmpty {
                        Button {
                            session.showTrashPanel = true
                        } label: {
                            Label("Review Session Trash", systemImage: "trash")
                        }
                        .buttonStyle(.glass)
                    }
                    Button {
                        session.findDuplicates()
                    } label: {
                        Label("Search Another Folder", systemImage: "folder")
                            .padding(.horizontal, 4)
                    }
                    .buttonStyle(.glassProminent)
                }
                .controlSize(.extraLarge)
            }
            .padding(.top, 6)

            Button("Back to Start") { session.goHome() }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
        }
        .padding(44)
        .glassEffect(.regular, in: .rect(cornerRadius: 36))
    }

    private var message: String {
        if foundAny {
            let count = session.trashed.count
            return "\(count == 1 ? "1 copy" : "\(count.formatted()) copies") moved to the Trash, freeing \(Formatting.bytes(session.trashedBytes)). One copy of every file is still in place."
        }
        let size = session.isDemo ? DuplicateMinimumSize.any : DuplicateMinimumSize.current
        let sizeNote = size == .any ? "" : " Files under \(size.title) are left out; you can change that in Settings."
        return "Every file in \(session.sourceName) is one of a kind.\(sizeNote)"
    }
}
