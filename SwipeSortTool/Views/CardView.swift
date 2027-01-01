import SwiftUI

/// One file shown as a card: a large preview with a glass info bar along the bottom.
struct CardView: View {
    static let cornerRadius: CGFloat = 32

    @Environment(SortSession.self) private var session
    let item: SortItem
    let isFront: Bool
    let isLive: Bool

    var body: some View {
        ZStack(alignment: .bottom) {
            FilePreview(item: item, isFront: isFront, isLive: isLive)
                // A new extension can make the file another type, with another preview.
                .id(item.url.pathExtension)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay {
                    // As in Finder, a click elsewhere saves the name. A live preview still scrolls,
                    // so there the name is saved when the preview takes the keyboard.
                    if isFront, !isLive, session.isRenaming {
                        Color.clear
                            .contentShape(.rect)
                            .onTapGesture { if !session.finishRename() { NSSound.beep() } }
                            .accessibilityHidden(true)
                    }
                }

            CardInfoBar(item: item, isFront: isFront)
                .padding(14)
        }
        .clipShape(.rect(cornerRadius: Self.cornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
                .strokeBorder(.white.opacity(0.16), lineWidth: 1)
        }
        // The shadow is cast by a plain rounded rectangle behind the card. Casting it from the
        // card itself would make the window server trace the shape of all its contents again
        // on every frame the card moves.
        .background {
            RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
                // A shadow takes the fill's opacity, so this gives the same shadow as before
                // while barely darkening the card behind, which is drawn half transparent.
                .fill(.black.opacity(isFront ? 0.3 : 0.15))
                .shadow(color: .black, radius: isFront ? 30 : 16, y: isFront ? 18 : 8)
        }
    }
}

private struct CardInfoBar: View {
    @Environment(SortSession.self) private var session
    let item: SortItem
    let isFront: Bool

    private var isRenaming: Bool { isFront && session.isRenaming }

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: item.kind.symbol)
                .font(.title2)
                .foregroundStyle(.secondary)
                .frame(width: 34)

            VStack(alignment: .leading, spacing: 3) {
                if isRenaming {
                    NameField(suffix: item.fixedSuffix)
                } else {
                    Text(item.name)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .onTapGesture { session.requestRename() }
                        .help("Click to rename (Return)")
                }
                if isRenaming, let problem = session.renameProblem {
                    Text(problem)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.red)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(problem)
                } else {
                    HStack(spacing: 6) {
                        Text(Formatting.bytes(item.size))
                        Text("·")
                        Text(Formatting.date(item.displayDate))
                        Text("·")
                        Label(item.folder, systemImage: "folder")
                            .labelStyle(.titleAndIcon)
                            .truncationMode(.head)
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }

                if let original = item.duplicateOf {
                    Label("Same contents as “\(original.name)” in \(original.folder), which stays", systemImage: "doc.on.doc")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(Formatting.abbreviatedPath(original.url))
                }
            }

            Spacer(minLength: 8)

            if !isRenaming {
                Text(item.typeName)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(.primary.opacity(0.07), in: .capsule)
                    .layoutPriority(-1)
            }

            if isRenaming {
                HStack(spacing: 2) {
                    iconButton("xmark", help: "Cancel (Esc)") { session.cancelRename() }
                    iconButton("checkmark", help: "Save name (Return)") { session.finishRename() }
                        .disabled(session.renameProblem != nil)
                }
            } else if isFront {
                HStack(spacing: 2) {
                    iconButton("pencil", help: "Rename (Return)") { session.requestRename() }
                    iconButton("square.stack", help: "Several files like this one (⇧⌘A)") { session.requestSimilar() }
                        .disabled(!session.canActOnSeveral)
                    if item.kind.supportsLivePreview {
                        iconButton(session.isCurrentLive ? "eye.fill" : "eye", help: "Live preview (Space)") {
                            session.toggleLivePreview()
                        }
                    }
                    iconButton("magnifyingglass", help: "Reveal in Finder (⌘R)") { session.revealCurrent() }
                    iconButton("arrow.up.forward.app", help: "Open in default app (⌘↓)") { session.openCurrent() }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: 760)
        .glassEffect(.regular, in: .rect(cornerRadius: 22))
    }

    private func iconButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.body.weight(.medium))
                .frame(width: 30, height: 30)
                .contentShape(.circle)
        }
        .buttonStyle(.borderless)
        .help(help)
        .accessibilityLabel(help)
    }
}

/// Where the current file's new name is typed, with the extension that stays after it.
private struct NameField: View {
    @Environment(SortSession.self) private var session
    @FocusState private var isFocused: Bool
    @State private var arrowKeys: Any?
    let suffix: String

    var body: some View {
        @Bindable var session = session

        HStack(spacing: 1) {
            TextField("Name", text: $session.renameDraft)
                .textFieldStyle(.plain)
                .focused($isFocused)
                .onSubmit { save() }
                .onExitCommand { session.cancelRename() }
            Text(suffix)
                .foregroundStyle(.secondary)
        }
        .font(.headline)
        .lineLimit(1)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(.background.opacity(0.6), in: .rect(cornerRadius: 7))
        .overlay {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(Color.accentColor, lineWidth: 1.5)
        }
        // Lines the text up with where the name was.
        .padding(.leading, -7)
        .onAppear {
            isFocused = true
            takeArrowKeys()
        }
        .onDisappear {
            if let arrowKeys { NSEvent.removeMonitor(arrowKeys) }
            arrowKeys = nil
        }
        .onChange(of: isFocused) { _, focused in
            if !focused, session.isRenaming { save() }
        }
    }

    /// Hands the arrow keys to the text. The menu, where they decide about the file, would
    /// otherwise take them first, unlike letters and digits.
    private func takeArrowKeys() {
        guard arrowKeys == nil else { return }
        arrowKeys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let taken = MainActor.assumeIsolated {
                guard [.leftArrow, .rightArrow, .upArrow, .downArrow].contains(event.specialKey),
                      let text = event.window?.firstResponder as? NSTextView, text.isFieldEditor else { return false }
                text.keyDown(with: event)
                return true
            }
            return taken ? nil : event
        }
    }

    private func save() {
        guard !session.finishRename() else { return }
        NSSound.beep()
        isFocused = true
    }
}
