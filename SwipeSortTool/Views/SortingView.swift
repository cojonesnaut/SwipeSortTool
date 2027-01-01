import SwiftUI

struct SortingView: View {
    @Environment(SortSession.self) private var session

    var body: some View {
        VStack(spacing: 18) {
            ProgressHeader()

            ZStack {
                if session.current != nil {
                    CardStackView()
                        .transition(.opacity)
                } else {
                    PassCompleteView()
                        .transition(.scale(scale: 0.92).combined(with: .opacity))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(.spring(duration: 0.4), value: session.current == nil)

            FolderBar()
            ActionBar()
        }
        .padding(.horizontal, 28)
        .padding(.top, 6)
        .padding(.bottom, 20)
    }
}

private struct ProgressHeader: View {
    @Environment(SortSession.self) private var session

    var body: some View {
        VStack(spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.isReviewing ? "Reviewing skipped files"
                         : session.scanKind == .duplicates ? "Sorting duplicates in \(session.sourceName)"
                         : "Sorting \(session.sourceName)")
                        .font(.headline)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        Text(positionText)
                            .contentTransition(.numericText())
                        if session.sortedEarlier > 0, !session.isReviewing {
                            Text("· \(session.sortedEarlier.formatted()) sorted earlier")
                            Button("Show All…") { session.offerToShowAll() }
                                .buttonStyle(.link)
                                .help("Show the files you already sorted again too")
                        }
                    }
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
                Spacer(minLength: 12)
                StatChip(decision: .keep, count: session.kept.count)
                StatChip(decision: .delete, count: session.trashed.count)
                StatChip(decision: .skip, count: session.skipped.count)
                StatChip(decision: .move, count: session.moved.count)
            }
            ProgressView(value: session.progress)
                .progressViewStyle(.linear)
                .tint(.accentColor)
                .animation(.smooth(duration: 0.3), value: session.progress)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .frame(maxWidth: 760)
        .glassEffect(.regular, in: .rect(cornerRadius: 24))
    }

    private var positionText: String {
        guard session.current != nil else { return "All \(session.queue.count) files seen" }
        return "File \(session.position + 1) of \(session.queue.count)"
    }
}

private struct StatChip: View {
    let decision: Decision
    let count: Int

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: decision.symbol)
                .foregroundStyle(decision.tint)
            Text(count, format: .number)
                .monospacedDigit()
                .contentTransition(.numericText())
                .animation(.snappy(duration: 0.3), value: count)
        }
        .font(.subheadline.weight(.semibold))
        .help("\(decision.title): \(count)")
    }
}

/// The row of big glass buttons under the card.
private struct ActionBar: View {
    @Environment(SortSession.self) private var session

    var body: some View {
        let hasCard = session.current != nil
        let canPreview = session.current?.kind.supportsLivePreview ?? false

        GlassEffectContainer(spacing: 22) {
            HStack(alignment: .bottom, spacing: 26) {
                CircleAction(symbol: "arrow.uturn.backward", title: "Undo", key: "⌘Z", tint: nil, diameter: 50) {
                    session.requestUndo()
                }
                .disabled(!session.canUndo)

                CircleAction(symbol: Decision.delete.symbol, title: Decision.delete.title, key: "←", tint: Decision.delete.tint, diameter: 74) {
                    session.requestSwipe(.delete)
                }
                .disabled(!hasCard)

                CircleAction(symbol: Decision.skip.symbol, title: Decision.skip.title, key: "↑", tint: Decision.skip.tint, diameter: 60) {
                    session.requestSwipe(.skip)
                }
                .disabled(!hasCard)

                CircleAction(symbol: Decision.keep.symbol, title: Decision.keep.title, key: "→", tint: Decision.keep.tint, diameter: 74) {
                    session.requestSwipe(.keep)
                }
                .disabled(!hasCard)

                CircleAction(symbol: session.isCurrentLive ? "eye.fill" : "eye", title: "Preview", key: "Space", tint: nil, diameter: 50) {
                    session.toggleLivePreview()
                }
                .disabled(!canPreview)
            }
        }
    }
}

private struct CircleAction: View {
    let symbol: String
    let title: String
    let key: String
    let tint: Color?
    let diameter: CGFloat
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        VStack(spacing: 7) {
            Button(action: action) {
                Image(systemName: symbol)
                    .font(.system(size: diameter * 0.36, weight: .semibold))
                    .foregroundStyle(tint == nil ? AnyShapeStyle(.primary) : AnyShapeStyle(.white))
                    .frame(width: diameter, height: diameter)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .glassEffect(glass, in: .circle)
            .help("\(title) (\(key))")
            .accessibilityLabel(title)

            VStack(spacing: 1) {
                Text(title)
                    .font(.caption.weight(.semibold))
                Text(key)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .opacity(isEnabled ? 1 : 0.4)
    }

    private var glass: Glass {
        if let tint {
            return .regular.tint(tint.opacity(isEnabled ? 0.75 : 0.25)).interactive(isEnabled)
        }
        return .regular.interactive(isEnabled)
    }
}

/// Shown when every file in the pass has been seen but some were set aside.
private struct PassCompleteView: View {
    @Environment(SortSession.self) private var session

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "tray.full")
                .font(.system(size: 52, weight: .regular))
                .foregroundStyle(.orange)
                .symbolRenderingMode(.hierarchical)
            Text("You’ve seen every file")
                .font(.system(size: 30, weight: .bold, design: .rounded))
            Text(message)
                .font(.title3)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 440)

            GlassEffectContainer(spacing: 12) {
                HStack(spacing: 12) {
                    Button {
                        session.finish()
                    } label: {
                        Text("Finish")
                            .padding(.horizontal, 10)
                    }
                    .buttonStyle(.glass)

                    Button {
                        session.reviewSkipped()
                    } label: {
                        Label("Review \(session.skipped.count) Skipped", systemImage: "arrow.clockwise")
                            .padding(.horizontal, 6)
                    }
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
                }
                .controlSize(.extraLarge)
            }
            .padding(.top, 6)
        }
        .padding(44)
        .glassEffect(.regular, in: .rect(cornerRadius: 36))
    }

    private var message: String {
        let count = session.skipped.count
        let noun = count == 1 ? "file was" : "files were"
        return "\(count) \(noun) set aside for later (\(Formatting.bytes(session.skippedBytes))). Go through them again now, or finish and leave them where they are."
    }
}
