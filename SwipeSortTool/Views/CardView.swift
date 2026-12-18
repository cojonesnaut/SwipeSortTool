import SwiftUI

/// One file shown as a card: a large preview with a glass info bar along the bottom.
struct CardView: View {
    static let cornerRadius: CGFloat = 32

    let item: SortItem
    let isFront: Bool
    let isLive: Bool

    var body: some View {
        ZStack(alignment: .bottom) {
            FilePreview(item: item, isFront: isFront, isLive: isLive)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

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

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: item.kind.symbol)
                .font(.title2)
                .foregroundStyle(.secondary)
                .frame(width: 34)

            VStack(alignment: .leading, spacing: 3) {
                Text(item.name)
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.middle)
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

            Text(item.typeName)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(.primary.opacity(0.07), in: .capsule)
                .layoutPriority(-1)

            if isFront {
                HStack(spacing: 2) {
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
