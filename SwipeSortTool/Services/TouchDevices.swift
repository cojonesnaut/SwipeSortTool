import Foundation

/// Live finger contacts from the trackpad and the Magic Mouse.
///
/// macOS has no public way to see the fingers on a Magic Mouse, or to tell three fingers on a
/// trackpad from two, so this reads them through Apple's private MultitouchSupport framework,
/// as gesture tools such as BetterGlideTool do. It is loaded at runtime: if a future macOS
/// changes or removes it, `isAvailable` is false and only scroll-based swipes work.
final class TouchDevices: @unchecked Sendable {
    enum Kind: Sendable { case trackpad, magicMouse }

    /// One finger on a surface. Positions run from 0 to 1, with y going up.
    struct Contact: Sendable {
        let id: Int32
        let x: Double
        let y: Double
    }

    /// Every finger touching one device at one moment.
    struct Frame: Sendable {
        let kind: Kind
        let contacts: [Contact]
        let timestamp: TimeInterval
        /// The touch surface in millimetres.
        let surface: CGSize
    }

    static let shared = TouchDevices()

    /// Called on the main thread with each frame while running.
    @MainActor var onFrame: ((Frame) -> Void)?

    private(set) var isAvailable = false

    /// Starts and stops the devices, in order and off the main thread, as both can take a while.
    private let control = DispatchQueue(label: "TouchDevices", qos: .userInitiated)
    /// The devices being read, kept alive while they are. Used only on `control`.
    private var deviceList: CFArray?

    /// Guards what follows, which every frame needs. It must never be held while calling
    /// MultitouchSupport: stopping a device waits for the frame it is delivering, so a frame
    /// waiting for this lock would leave both waiting forever.
    private let lock = NSLock()
    private var devices: [UnsafeMutableRawPointer: (kind: Kind, surface: CGSize)] = [:]
    /// Fingers last seen on each kind of device, and when.
    private var latest: [Kind: (count: Int, time: TimeInterval)] = [:]
    /// Devices whose frames go to `onFrame`. Every other frame only updates `fingers(on:)`,
    /// so a device that needs no frames never wakes the main thread.
    private var delivered: Set<Kind> = []
    /// Whether the last frame sent to `onFrame` for each kind had fingers on it. Once the
    /// fingers lift, one empty frame is sent and the rest are not.
    private var deliveredFingers: [Kind: Bool] = [:]

    private typealias Callback = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, Int32, Double, Int32) -> Int32
    private typealias CreateList = @convention(c) () -> Unmanaged<CFArray>?
    private typealias Register = @convention(c) (UnsafeMutableRawPointer, Callback) -> Void
    private typealias Start = @convention(c) (UnsafeMutableRawPointer, Int32) -> Int32
    private typealias Stop = @convention(c) (UnsafeMutableRawPointer) -> Int32
    private typealias GetFamily = @convention(c) (UnsafeMutableRawPointer, UnsafeMutablePointer<Int32>) -> Int32
    private typealias GetDimensions = @convention(c) (UnsafeMutableRawPointer, UnsafeMutablePointer<Int32>, UnsafeMutablePointer<Int32>) -> Int32

    private var createList: CreateList?
    private var register: Register?
    private var unregister: Register?
    private var start: Start?
    private var stop: Stop?
    private var getFamily: GetFamily?
    private var getDimensions: GetDimensions?

    /// Magic Mouse families; every other multitouch device is treated as a trackpad.
    private static let magicMouseFamilies: Set<Int32> = [112, 113]
    /// Size of one contact record, and where its fields sit.
    private static let contactStride = 96
    private static let identifierOffset = 16
    private static let stateOffset = 20
    private static let positionOffset = 32
    /// States of a finger pressed on the surface ("make touch" and "touching"), not hovering or lifting.
    private static let touchingStates: Set<Int32> = [3, 4]

    private init() {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_LAZY) else { return }
        func load<T>(_ name: String, as type: T.Type) -> T? {
            dlsym(handle, name).map { unsafeBitCast($0, to: type) }
        }
        createList = load("MTDeviceCreateList", as: CreateList.self)
        register = load("MTRegisterContactFrameCallback", as: Register.self)
        unregister = load("MTUnregisterContactFrameCallback", as: Register.self)
        start = load("MTDeviceStart", as: Start.self)
        stop = load("MTDeviceStop", as: Stop.self)
        getFamily = load("MTDeviceGetFamilyID", as: GetFamily.self)
        getDimensions = load("MTDeviceGetSensorSurfaceDimensions", as: GetDimensions.self)
        isAvailable = createList != nil && register != nil && unregister != nil && start != nil && stop != nil && getFamily != nil
    }

    /// Starts listening to every trackpad and Magic Mouse connected now.
    func startListening() {
        control.async { self.startDevices() }
    }

    func stopListening() {
        control.async { self.stopDevices() }
    }

    private func startDevices() {
        guard isAvailable, deviceList == nil, let list = createList?()?.takeRetainedValue() else { return }
        var found: [UnsafeMutableRawPointer: (kind: Kind, surface: CGSize)] = [:]
        for index in 0..<CFArrayGetCount(list) {
            guard let raw = CFArrayGetValueAtIndex(list, index) else { continue }
            let device = UnsafeMutableRawPointer(mutating: raw)
            var family: Int32 = 0
            _ = getFamily?(device, &family)
            var width: Int32 = 0, height: Int32 = 0
            _ = getDimensions?(device, &width, &height)
            // Dimensions come in hundredths of a millimetre.
            let surface = CGSize(width: max(Double(width) / 100, 1), height: max(Double(height) / 100, 1))
            found[device] = (Self.magicMouseFamilies.contains(family) ? .magicMouse : .trackpad, surface)
        }
        deviceList = list
        lock.withLock {
            devices = found
            latest = [:]
            deliveredFingers = [:]
        }
        for device in found.keys {
            register?(device, contactFrameCallback)
            _ = start?(device, 0)
        }
    }

    private func stopDevices() {
        guard deviceList != nil else { return }
        // Frames that still come are dropped, as their device isn't known any more.
        let stopping = lock.withLock {
            defer {
                devices = [:]
                latest = [:]
                deliveredFingers = [:]
            }
            return Array(devices.keys)
        }
        for device in stopping {
            unregister?(device, contactFrameCallback)
            _ = stop?(device)
        }
        deviceList = nil
    }

    /// Chooses which devices' frames reach `onFrame`; pass none while the app is in the background.
    func deliverFrames(from kinds: Set<Kind>) {
        lock.lock()
        defer { lock.unlock() }
        delivered = kinds
        deliveredFingers = deliveredFingers.filter { kinds.contains($0.key) }
    }

    /// How many fingers are on a device of `kind` right now, as far as the last frame says.
    func fingers(on kind: Kind) -> Int {
        lock.lock()
        defer { lock.unlock() }
        guard let seen = latest[kind], ProcessInfo.processInfo.systemUptime - seen.time < 0.25 else { return 0 }
        return seen.count
    }

    /// Whether any device is being read at all, so callers know if `fingers(on:)` means anything.
    var isListening: Bool {
        lock.lock()
        defer { lock.unlock() }
        return !devices.isEmpty
    }

    fileprivate func receive(device: UnsafeMutableRawPointer?, touches: UnsafeMutableRawPointer?, count: Int32) {
        guard let device else { return }
        lock.lock()
        guard let info = devices[device] else {
            lock.unlock()
            return
        }
        var contacts: [Contact] = []
        if let touches, count > 0 {
            for index in 0..<Int(count) {
                let base = touches + index * Self.contactStride
                let state = base.load(fromByteOffset: Self.stateOffset, as: Int32.self)
                guard Self.touchingStates.contains(state) else { continue }
                let x = Double(base.load(fromByteOffset: Self.positionOffset, as: Float.self))
                let y = Double(base.load(fromByteOffset: Self.positionOffset + 4, as: Float.self))
                guard (-0.2...1.2).contains(x), (-0.2...1.2).contains(y) else { continue }
                contacts.append(Contact(id: base.load(fromByteOffset: Self.identifierOffset, as: Int32.self), x: x, y: y))
            }
        }
        let now = ProcessInfo.processInfo.systemUptime
        latest[info.kind] = (contacts.count, now)
        let hadFingers = deliveredFingers[info.kind] ?? false
        let deliver = delivered.contains(info.kind) && (!contacts.isEmpty || hadFingers)
        if deliver { deliveredFingers[info.kind] = !contacts.isEmpty }
        lock.unlock()
        guard deliver else { return }

        let frame = Frame(kind: info.kind, contacts: contacts, timestamp: now, surface: info.surface)
        DispatchQueue.main.async {
            MainActor.assumeIsolated { TouchDevices.shared.onFrame?(frame) }
        }
    }
}

private let contactFrameCallback: @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, Int32, Double, Int32) -> Int32 = { device, touches, count, _, _ in
    TouchDevices.shared.receive(device: device, touches: touches, count: count)
    return 0
}
