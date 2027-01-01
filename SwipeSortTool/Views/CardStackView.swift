import SwiftUI

/// The draggable card for the current file, with the next file peeking out behind it.
struct CardStackView: View {
    @Environment(SortSession.self) private var session
    @State private var offset: CGSize = .zero
    @State private var isAnimating = false
    @State private var queued: [Swipe] = []
    /// The folder a card is flying to.
    @State private var flightFolder: URL?
    @State private var scroll = ScrollSwipeTracker()
    @AppStorage(SettingsKey.trackpadSwipeFingers) private var trackpadFingers: TrackpadSwipeFingers = .two
    @AppStorage(SettingsKey.mouseSwipeFingers) private var mouseFingers: MouseSwipeFingers = .one

    private let threshold: CGFloat = 120

    private struct Swipe {
        let decision: Decision
        let folder: URL?
    }

    var body: some View {
        ZStack {
            if let next = session.upcoming {
                CardView(item: next, isFront: false, isLive: false)
                    .id(next.id)
                    .scaleEffect(0.93 + 0.07 * dragProgress)
                    .offset(y: 24 * (1 - dragProgress))
                    .opacity(0.5 + 0.5 * dragProgress)
                    .allowsHitTesting(false)
            }

            if let current = session.current {
                CardView(item: current, isFront: true, isLive: session.liveItemID == current.id)
                    .overlay { SwipeIndicator(decision: pendingDecision, folder: flightFolder ?? session.moveTarget, progress: dragProgress) }
                    .offset(offset)
                    .rotationEffect(.degrees(Double(offset.width) / 26), anchor: .bottom)
                    // A drag in the name selects text there.
                    .gesture(dragGesture, isEnabled: !session.isRenaming)
                    .id(current.id)
            }
        }
        .frame(maxWidth: 980, maxHeight: .infinity)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
            scroll.stackFrame = $0
        }
        .background(WindowReader { scroll.window = $0 })
        .onAppear {
            installScrollMonitor()
            installKeyMonitor()
            startTouchTracking()
        }
        .onDisappear {
            removeScrollMonitor()
            removeKeyMonitor()
            stopTouchTracking()
        }
        .onChange(of: session.swipeRequest) { _, request in
            if let request { fly(request.decision, to: request.folder) }
        }
        .onChange(of: session.undoRequest) { _, token in
            if token != nil { animateUndo() }
        }
        .onChange(of: session.wantsRename) { _, wanted in
            if wanted, !isAnimating { session.beginRename() }
        }
        .onChange(of: session.wantsSimilar) { _, wanted in
            if wanted, !isAnimating { session.showSimilar() }
        }
        .onChange(of: trackpadFingers) { updateTouchDelivery() }
        .onChange(of: mouseFingers) { updateTouchDelivery() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            updateTouchDelivery()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            updateTouchDelivery()
        }
        .task(id: session.current?.id) {
            for item in session.upcoming(3) where item.kind.usesRenderedPreview {
                _ = await PreviewCache.shared.image(for: item, size: .card)
            }
        }
    }

    // MARK: Gesture

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { value in
                guard !isAnimating else { return }
                offset = value.translation
            }
            .onEnded { value in
                guard !isAnimating else { return }
                if let decision = decision(moved: value.translation, predicted: value.predictedEndTranslation) {
                    fly(decision)
                } else {
                    withAnimation(.spring(duration: 0.4, bounce: 0.35)) { offset = .zero }
                }
            }
    }

    private func decision(moved: CGSize, predicted: CGSize) -> Decision? {
        if (moved.height < -threshold || predicted.height < -threshold * 2.4), abs(moved.height) > abs(moved.width) {
            return .skip
        }
        if (moved.height > threshold || predicted.height > threshold * 2.4), abs(moved.height) > abs(moved.width) {
            return .move
        }
        if moved.width > threshold || predicted.width > threshold * 2.6 { return .keep }
        if moved.width < -threshold || predicted.width < -threshold * 2.6 { return .delete }
        return nil
    }

    // MARK: Keys

    /// Takes the arrow and number keys and Space before the menu, which has them too. When menu keys
    /// come quickly, macOS makes the app sleep a moment at each of them, and the cards stand still.
    private func installKeyMonitor() {
        guard scroll.keyMonitor == nil else { return }
        scroll.keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let taken = MainActor.assumeIsolated { takesKey(event) }
            return taken ? nil : event
        }
    }

    private func removeKeyMonitor() {
        if let monitor = scroll.keyMonitor { NSEvent.removeMonitor(monitor) }
        scroll.keyMonitor = nil
    }

    /// Whether the event decided about the card. Anything else is left to the menu and to whatever
    /// is being typed.
    private func takesKey(_ event: NSEvent) -> Bool {
        guard let window = scroll.window, event.window === window, window.attachedSheet == nil else { return false }
        if event.specialKey == .tab || event.specialKey == .backTab { scroll.choseFocus = true }
        guard event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift]),
              session.takesRequests, !session.isRenaming, !session.wantsRename, !session.wantsSimilar else { return false }
        if event.characters == " " {
            // With keyboard navigation on, macOS gives a button the focus by itself: the one that goes
            // back, or a video's Pause. Space presses it only if Tab was used to get there.
            if scroll.choseFocus, window.firstResponder !== window { return false }
            if !event.isARepeat { session.toggleLivePreview() }
            return true
        }
        guard let swipe = swipe(for: event) else { return false }
        // A key held down goes on from card to card, and stops when it is let go.
        if event.isARepeat, isAnimating { return true }
        fly(swipe.decision, to: swipe.folder)
        return true
    }

    private func swipe(for event: NSEvent) -> Swipe? {
        switch event.specialKey {
        case .leftArrow: return Swipe(decision: .delete, folder: nil)
        case .rightArrow: return Swipe(decision: .keep, folder: nil)
        case .upArrow: return Swipe(decision: .skip, folder: nil)
        case .downArrow: return Swipe(decision: .move, folder: nil)
        default:
            guard let number = event.characters.flatMap(Int.init), session.pinnedFolders.indices.contains(number - 1) else { return nil }
            return Swipe(decision: .move, folder: session.pinnedFolders[number - 1])
        }
    }

    // MARK: Trackpad and Magic Mouse swipes
    //
    // Two fingers on the trackpad and one on the Magic Mouse arrive as scroll events, which
    // macOS has already recognised as a swipe. Three fingers on the trackpad and two on the
    // Magic Mouse don't scroll, so those are followed from the fingers' contacts directly.
    // Settings chooses which of each device moves the card.

    /// Moves the card with a scrolling swipe, as a drag does. A mouse wheel, a swipe outside
    /// the card, a swipe from a device set to another finger count, and any swipe while a live
    /// preview is open scroll as usual.
    private func installScrollMonitor() {
        guard scroll.monitor == nil else { return }
        scroll.monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            let taken = MainActor.assumeIsolated { takesScroll(event) }
            return taken ? nil : event
        }
    }

    private func removeScrollMonitor() {
        if let monitor = scroll.monitor { NSEvent.removeMonitor(monitor) }
        scroll.monitor = nil
        scroll.state = .idle
    }

    /// Whether the event was taken for a swipe, so nothing else scrolls with it.
    private func takesScroll(_ event: NSEvent) -> Bool {
        // Scrolling caused by fingers that are already moving the card is part of that swipe.
        if scroll.touchState == .tracking {
            return true
        }
        // The glide after a swipe this view took belongs to that swipe.
        if !event.momentumPhase.isEmpty {
            return scroll.ownsMomentum
        }
        // A mouse wheel has no phase, and fingers merely resting on the trackpad report mayBegin.
        guard event.hasPreciseScrollingDeltas, !event.phase.isEmpty, !event.phase.contains(.mayBegin) else {
            return false
        }

        // Synthesized events can carry no time; fall back to the clock.
        let now = event.timestamp > 0 ? event.timestamp : ProcessInfo.processInfo.systemUptime

        if event.phase.contains(.began) {
            scroll.ownsMomentum = false
            guard scrollSwipesAllowed(), startsOverCard(event) else {
                scroll.state = .passThrough
                return false
            }
            scroll.ownsMomentum = true
            scroll.state = isAnimating ? .ignoring : .tracking
            scroll.velocity = .zero
            scroll.lastChange = now
        }

        let ends = event.phase.contains(.ended) || event.phase.contains(.cancelled)
        switch scroll.state {
        case .idle, .passThrough:
            if ends { scroll.state = .idle }
            return false
        case .ignoring:
            if ends { scroll.state = .idle }
            return true
        case .tracking:
            break
        }

        if event.phase.contains(.began) || event.phase.contains(.changed) {
            // Follow the fingers whichever way the scroll direction is set.
            let sign: CGFloat = event.isDirectionInvertedFromDevice ? 1 : -1
            let delta = CGSize(width: event.scrollingDeltaX * sign, height: event.scrollingDeltaY * sign)
            let elapsed = max(now - scroll.lastChange, 1.0 / 240)
            scroll.lastChange = now
            scroll.velocity = CGSize(
                width: scroll.velocity.width * 0.6 + delta.width / elapsed * 0.4,
                height: scroll.velocity.height * 0.6 + delta.height / elapsed * 0.4
            )
            if !isAnimating {
                offset = CGSize(width: offset.width + delta.width, height: offset.height + delta.height)
            }
        }

        if ends {
            scroll.state = .idle
            // Fingers held still before lifting carry no speed.
            if now - scroll.lastChange > 0.08 { scroll.velocity = .zero }
            finishScrollSwipe(cancelled: event.phase.contains(.cancelled))
        }
        return true
    }

    /// Whether the device scrolling now is set to swipe with the fingers that scroll: two on
    /// the trackpad, one on the Magic Mouse. The device is told by which one has fingers on it.
    private func scrollSwipesAllowed() -> Bool {
        let touches = TouchDevices.shared
        let either = trackpadFingers == .two || mouseFingers == .one
        guard touches.isListening else { return either }
        if touches.fingers(on: .trackpad) > 0 { return trackpadFingers == .two }
        if touches.fingers(on: .magicMouse) > 0 { return mouseFingers == .one }
        return either
    }

    private func startsOverCard(_ event: NSEvent) -> Bool {
        guard let window = scroll.window, event.window === window else { return false }
        return isOverCard(event.locationInWindow, in: window)
    }

    /// Whether `point`, in `window`'s coordinates, is over the card while it can be swiped.
    private func isOverCard(_ point: NSPoint, in window: NSWindow) -> Bool {
        guard session.phase == .sorting, session.current != nil, !session.isCurrentLive, !session.isRenaming,
              window.attachedSheet == nil, let content = window.contentView else { return false }
        let local = content.convert(point, from: nil)
        let topLeft = CGPoint(x: local.x, y: content.isFlipped ? local.y : content.bounds.height - local.y)
        return scroll.stackFrame.contains(topLeft)
    }

    // MARK: Swipes followed from finger contacts

    private func startTouchTracking() {
        TouchDevices.shared.onFrame = { frame in handleTouchFrame(frame) }
        TouchDevices.shared.startListening()
        updateTouchDelivery()
    }

    /// Sends finger frames to this view only from devices that move the card by their
    /// contacts, and only while the app is in front, since a swipe can only start then.
    /// Swipes by scrolling need just the finger count, which is kept up to date regardless.
    private func updateTouchDelivery() {
        var kinds: Set<TouchDevices.Kind> = []
        if NSApp.isActive {
            if contactFingers(on: .trackpad) != nil { kinds.insert(.trackpad) }
            if contactFingers(on: .magicMouse) != nil { kinds.insert(.magicMouse) }
        }
        TouchDevices.shared.deliverFrames(from: kinds)
        // A swipe cut off here never sees its fingers lift, so it is called off.
        if scroll.touchState != .idle, !kinds.contains(scroll.touchKind) {
            if scroll.touchState == .tracking { endTouchSwipe(decide: false) }
            scroll.touchState = .idle
        }
    }

    private func stopTouchTracking() {
        TouchDevices.shared.onFrame = nil
        TouchDevices.shared.stopListening()
        scroll.touchState = .idle
    }

    /// The fingers that move the card on `kind` when they are followed from contacts, or nil
    /// when that device swipes by scrolling instead.
    private func contactFingers(on kind: TouchDevices.Kind) -> Int? {
        switch kind {
        case .trackpad: trackpadFingers == .three ? 3 : nil
        case .magicMouse: mouseFingers == .two ? 2 : nil
        }
    }

    /// Points the card moves for each millimetre the fingers move.
    private func pointsPerMillimetre(on kind: TouchDevices.Kind) -> CGFloat {
        kind == .trackpad ? 5 : 6
    }

    /// Whether fingers on a device may start moving the card: this window is in front, no
    /// button is held, and the pointer is over the card.
    private func touchSwipeCanStart() -> Bool {
        guard NSApp.isActive, NSEvent.pressedMouseButtons == 0,
              let window = scroll.window, window.isKeyWindow else { return false }
        return isOverCard(window.mouseLocationOutsideOfEventStream, in: window)
    }

    private func handleTouchFrame(_ frame: TouchDevices.Frame) {
        // Another device is already moving the card.
        if scroll.touchState != .idle, scroll.touchKind != frame.kind { return }
        guard let required = contactFingers(on: frame.kind) else {
            if scroll.touchState == .tracking { endTouchSwipe(decide: false) }
            scroll.touchState = .idle
            return
        }
        let contacts = frame.contacts
        let ids = Set(contacts.map(\.id))

        switch scroll.touchState {
        case .idle:
            guard contacts.count == required, touchSwipeCanStart() else { return }
            scroll.touchKind = frame.kind
            scroll.touchStart = Dictionary(contacts.map { ($0.id, CGPoint(x: $0.x, y: $0.y)) }) { first, _ in first }
            scroll.touchState = isAnimating ? .ignoring : .candidate

        case .ignoring:
            if contacts.count < required { scroll.touchState = .idle }

        case .candidate:
            guard contacts.count == required, ids == Set(scroll.touchStart.keys), NSEvent.pressedMouseButtons == 0 else {
                scroll.touchState = contacts.count < required ? .idle : .ignoring
                return
            }
            switch movement(of: contacts, on: frame) {
            case .resting:
                break
            case .apart:
                // A pinch, or fingers moving their own ways: not a swipe.
                scroll.touchState = .ignoring
            case .together(let moved):
                guard !isAnimating, touchSwipeCanStart() else {
                    scroll.touchState = .ignoring
                    return
                }
                let scale = pointsPerMillimetre(on: frame.kind)
                offset = CGSize(width: moved.width * scale, height: -moved.height * scale)
                scroll.touchLast = centroid(of: contacts)
                scroll.lastChange = frame.timestamp
                scroll.velocity = .zero
                scroll.touchState = .tracking
            }

        case .tracking:
            guard contacts.count == required, ids == Set(scroll.touchStart.keys) else {
                // Lifting the fingers ends the swipe; adding one calls it off.
                endTouchSwipe(decide: contacts.count < required)
                scroll.touchState = contacts.count < required ? .idle : .ignoring
                return
            }
            let center = centroid(of: contacts)
            let scale = pointsPerMillimetre(on: frame.kind)
            let delta = CGSize(
                width: (center.x - scroll.touchLast.x) * frame.surface.width * scale,
                height: -(center.y - scroll.touchLast.y) * frame.surface.height * scale
            )
            scroll.touchLast = center
            let elapsed = max(frame.timestamp - scroll.lastChange, 1.0 / 240)
            scroll.lastChange = frame.timestamp
            scroll.velocity = CGSize(
                width: scroll.velocity.width * 0.6 + delta.width / elapsed * 0.4,
                height: scroll.velocity.height * 0.6 + delta.height / elapsed * 0.4
            )
            if !isAnimating {
                offset = CGSize(width: offset.width + delta.width, height: offset.height + delta.height)
            }
        }
    }

    private enum Movement {
        /// Too little to tell a swipe from fingers resting on the surface.
        case resting
        /// Every finger moved the same way, by this many millimetres on average (y going up).
        case together(CGSize)
        case apart
    }

    /// How the fingers moved since they landed. Fingers that merely rest on a Magic Mouse while
    /// it is held stay `resting`, so holding the mouse never moves the card.
    private func movement(of contacts: [TouchDevices.Contact], on frame: TouchDevices.Frame) -> Movement {
        let moves = contacts.compactMap { contact -> CGSize? in
            guard let start = scroll.touchStart[contact.id] else { return nil }
            return CGSize(width: (contact.x - start.x) * frame.surface.width,
                          height: (contact.y - start.y) * frame.surface.height)
        }
        guard !moves.isEmpty else { return .resting }
        let mean = CGSize(width: moves.map(\.width).reduce(0, +) / CGFloat(moves.count),
                          height: moves.map(\.height).reduce(0, +) / CGFloat(moves.count))
        let meanLength = hypot(mean.width, mean.height)
        let longest = moves.map { hypot($0.width, $0.height) }.max() ?? 0
        guard longest >= 2.5 else { return .resting }
        let agree = moves.allSatisfy { move in
            let length = hypot(move.width, move.height)
            guard length >= 1, meanLength > 0 else { return false }
            return (move.width * mean.width + move.height * mean.height) / (length * meanLength) > 0.7
        }
        return agree ? .together(mean) : .apart
    }

    private func centroid(of contacts: [TouchDevices.Contact]) -> CGPoint {
        let count = CGFloat(max(contacts.count, 1))
        return CGPoint(x: contacts.reduce(0) { $0 + $1.x } / count, y: contacts.reduce(0) { $0 + $1.y } / count)
    }

    private func endTouchSwipe(decide: Bool) {
        // Fingers held still before lifting carry no speed.
        if ProcessInfo.processInfo.systemUptime - scroll.lastChange > 0.08 { scroll.velocity = .zero }
        finishScrollSwipe(cancelled: !decide)
    }

    private func finishScrollSwipe(cancelled: Bool) {
        guard !isAnimating else { return }
        let predicted = CGSize(
            width: offset.width + scroll.velocity.width * 0.25,
            height: offset.height + scroll.velocity.height * 0.25
        )
        if !cancelled, let decision = decision(moved: offset, predicted: predicted) {
            fly(decision)
        } else {
            withAnimation(.spring(duration: 0.4, bounce: 0.35)) { offset = .zero }
        }
    }

    private var pendingDecision: Decision? {
        if offset.height < -20, -offset.height > abs(offset.width) { return .skip }
        if offset.height > 20, offset.height > abs(offset.width) { return .move }
        if offset.width > 20 { return .keep }
        if offset.width < -20 { return .delete }
        return nil
    }

    private var dragProgress: CGFloat {
        let distance = max(abs(offset.width), abs(offset.height))
        return min(max(distance / threshold, 0), 1)
    }

    // MARK: Animations

    private func flyTarget(for decision: Decision) -> CGSize {
        let width = max(scroll.stackFrame.width, 700) * 1.35
        let height = max(scroll.stackFrame.height, 600) * 1.35
        switch decision {
        case .keep: return CGSize(width: width, height: offset.height + 60)
        case .delete: return CGSize(width: -width, height: offset.height + 60)
        case .skip: return CGSize(width: offset.width, height: -height)
        case .move: return CGSize(width: offset.width, height: height)
        }
    }

    /// Sends the card away and records the decision. A move with no `folder` goes where a
    /// swipe down goes.
    private func fly(_ decision: Decision, to folder: URL? = nil) {
        guard session.current != nil else { return }
        // Decisions made while a card is still flying are queued, so fast key presses aren't lost.
        guard !isAnimating else {
            queued.append(Swipe(decision: decision, folder: folder))
            return
        }
        // The buttons work while a name is being typed, and take the file with its new name.
        guard session.finishRename() else {
            NSSound.beep()
            returnCard()
            return
        }
        if decision == .move {
            guard let target = folder ?? session.moveTarget else {
                returnCard()
                // The panel waits for an answer, so the event being handled ends first. It opens
                // from the run loop, as the main queue would stand still until it closes.
                RunLoop.main.perform {
                    MainActor.assumeIsolated { session.choosePinnedFolderForCurrent() }
                }
                return
            }
            guard session.checkMove(to: target) else {
                returnCard()
                return
            }
            flightFolder = target
        }
        isAnimating = true
        withAnimation(.easeIn(duration: queued.isEmpty ? 0.24 : 0.14)) {
            offset = flyTarget(for: decision)
        } completion: {
            if let flightFolder {
                Task { land(succeeded: await session.moveCurrent(to: flightFolder)) }
            } else if decision == .delete {
                Task { land(succeeded: await session.trashCurrent()) }
            } else {
                land(succeeded: session.decide(decision))
            }
        }
    }

    /// Shows the next card, or brings this one back when the decision couldn't be carried out.
    private func land(succeeded: Bool) {
        if succeeded {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { offset = .zero }
        } else {
            returnCard()
        }
        flightFolder = nil
        settle()
    }

    /// Ends an animation, then carries out what was asked for while it ran.
    private func settle() {
        isAnimating = false
        if session.current == nil { queued.removeAll() }
        if !queued.isEmpty {
            let next = queued.removeFirst()
            fly(next.decision, to: next.folder)
        } else if session.wantsRename {
            session.beginRename()
        } else if session.wantsSimilar {
            session.showSimilar()
        }
    }

    /// Puts the card back in place and drops anything waiting behind it.
    private func returnCard() {
        queued.removeAll()
        if !session.isRenaming { session.cancelRename() }
        if session.wantsSimilar { session.closeSimilar() }
        withAnimation(.spring(duration: 0.45, bounce: 0.3)) { offset = .zero }
    }

    /// Brings the previous card back in from the side it left.
    private func animateUndo() {
        guard !isAnimating else { return }
        guard let decision = session.lastUndoableDecision else {
            Task { await session.undo() }
            return
        }
        isAnimating = true
        let start = flyTarget(for: decision)
        Task {
            guard await session.undo() else {
                returnCard()
                isAnimating = false
                return
            }
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { offset = start }
            DispatchQueue.main.async {
                withAnimation(.spring(duration: 0.45, bounce: 0.22)) {
                    offset = .zero
                } completion: {
                    settle()
                }
            }
        }
    }
}

/// The colored stamp that appears while dragging a card.
private struct SwipeIndicator: View {
    let decision: Decision?
    /// Where a move goes, or nil when no folder is pinned yet.
    let folder: URL?
    let progress: CGFloat

    var body: some View {
        ZStack {
            if let decision {
                RoundedRectangle(cornerRadius: CardView.cornerRadius, style: .continuous)
                    .fill(decision.tint.opacity(0.3 * progress))

                Label(stamp(for: decision), systemImage: decision.symbol)
                    .font(.system(size: 30, weight: .heavy, design: .rounded))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 26)
                    .padding(.vertical, 14)
                    .glassEffect(.regular.tint(decision.tint.opacity(0.8)), in: .capsule)
                    .scaleEffect(0.75 + 0.25 * progress)
                    .rotationEffect(.degrees(rotation(for: decision)))
                    .opacity(progress)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment(for: decision))
                    .padding(44)
            }
        }
        .allowsHitTesting(false)
    }

    private func stamp(for decision: Decision) -> String {
        guard decision == .move else { return decision.stamp }
        return folder.map { "\(decision.stamp) TO \($0.lastPathComponent)" } ?? "PIN A FOLDER"
    }

    private func alignment(for decision: Decision) -> Alignment {
        switch decision {
        case .keep: .topLeading
        case .delete: .topTrailing
        case .skip, .move: .center
        }
    }

    private func rotation(for decision: Decision) -> Double {
        switch decision {
        case .keep: -12
        case .delete: 12
        case .skip, .move: 0
        }
    }
}

/// What the card stack remembers of a two-finger swipe in progress, and what it listens with.
private final class ScrollSwipeTracker {
    enum State {
        case idle
        /// Moving the card.
        case tracking
        /// Begun while a card was flying away; taken, but ignored.
        case ignoring
        /// Begun elsewhere; left to whatever is under the pointer.
        case passThrough
    }

    /// A swipe followed from finger contacts rather than scrolling.
    enum TouchState {
        case idle
        /// The right number of fingers are down; waiting to see whether they move together.
        case candidate
        /// Moving the card.
        case tracking
        /// Fingers that aren't a swipe; ignored until enough lift.
        case ignoring
    }

    var monitor: Any?
    var keyMonitor: Any?
    /// Whether Tab was pressed since the cards came up, to move the keyboard focus.
    var choseFocus = false
    weak var window: NSWindow?
    /// The stack's frame in its window, to tell whether a trackpad swipe happens over the card.
    /// Kept here rather than as state, so the cards aren't redrawn whenever it changes.
    var stackFrame = CGRect.zero
    var state = State.idle
    var touchState = TouchState.idle
    var touchKind = TouchDevices.Kind.trackpad
    /// Where each finger landed, by contact.
    var touchStart: [Int32: CGPoint] = [:]
    var touchLast = CGPoint.zero
    var ownsMomentum = false
    var velocity = CGSize.zero
    var lastChange: TimeInterval = 0
}

/// Reports the window a view is in.
private struct WindowReader: NSViewRepresentable {
    let onChange: (NSWindow?) -> Void

    func makeNSView(context: Context) -> NSView { Reader(onChange: onChange) }
    func updateNSView(_ view: NSView, context: Context) {}

    private final class Reader: NSView {
        let onChange: (NSWindow?) -> Void
        init(onChange: @escaping (NSWindow?) -> Void) {
            self.onChange = onChange
            super.init(frame: .zero)
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onChange(window)
        }
    }
}
