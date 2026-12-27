import AppKit
import os

/// Two fingers' pinch read off the trackpad itself (MultitouchSupport, as `Haptics` reaches its actuator), for the mini
/// player while Kavoom is behind another app. macOS sends a pinch only to the app in front: not to Kavoom's floating card under
/// the pointer, not even to an event monitor, where two fingers moving (a scroll) still come to it. Watches only while
/// asked (`start`), and reads nothing but where the fingers are, frame by frame.
@MainActor
final class TrackpadTouches {
    static let shared = TrackpadTouches()

    /// One frame of fingers on one trackpad: how many are down, and for two, how far apart they are and where their
    /// middle is (millimetres when the trackpad says, its own 0 to 1 otherwise).
    struct Frame: Equatable, Sendable {
        var device: Int
        var fingers: Int
        var spread: CGFloat = 0
        var middle: CGPoint = .zero
    }

    private var handlers: [UUID: (Frame) -> Void] = [:]
    /// Who hears of the frames on the trackpad's own thread, as they come (`watchDirectly`), and whether anyone does on
    /// the main one.
    nonisolated private static let listeners = OSAllocatedUnfairLock(initialState: (direct: [UUID: @Sendable (Frame, TimeInterval) -> Void](), main: false))
    private var devices: CFArray?

    private typealias ContactFrame = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, Int32, Double, Int32) -> Int32
    private typealias CreateList = @convention(c) () -> Unmanaged<CFMutableArray>?
    private typealias Register = @convention(c) (UnsafeMutableRawPointer, ContactFrame) -> Void
    private typealias Start = @convention(c) (UnsafeMutableRawPointer, Int32) -> Int32
    private typealias Stop = @convention(c) (UnsafeMutableRawPointer) -> Int32
    private let createList: CreateList?
    private let register: Register?
    private let unregister: Register?
    private let startDevice: Start?
    private let stopDevice: Stop?

    private init() {
        let framework = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_LAZY)
        func symbol<T>(_ name: String, as _: T.Type) -> T? {
            guard let framework, let found = dlsym(framework, name) else { return nil }
            return unsafeBitCast(found, to: T.self)
        }
        createList = symbol("MTDeviceCreateList", as: CreateList.self)
        register = symbol("MTRegisterContactFrameCallback", as: Register.self)
        unregister = symbol("MTUnregisterContactFrameCallback", as: Register.self)
        startDevice = symbol("MTDeviceStart", as: Start.self)
        stopDevice = symbol("MTDeviceStop", as: Stop.self)
    }

    /// Frames go to `handler` on the main thread until the token is let go of. The trackpads are read only while
    /// someone watches.
    func watch(_ handler: @escaping (Frame) -> Void) -> Watch {
        let id = UUID()
        handlers[id] = handler
        Self.listeners.withLock { $0.main = true }
        if devices == nil { begin() }
        return Watch { [weak self] in self?.stopWatching(id) }
    }

    /// Frames go to `handler` as they come, on the trackpad's own thread, with the time they came at (seconds since the
    /// Mac started, as events have it): for what can't wait for the main thread. Until the token is let go of.
    func watchDirectly(_ handler: @escaping @Sendable (Frame, TimeInterval) -> Void) -> Watch {
        let id = UUID()
        Self.listeners.withLock { $0.direct[id] = handler }
        if devices == nil { begin() }
        return Watch { [weak self] in self?.stopWatching(id) }
    }

    /// Watching for as long as it's kept.
    final class Watch {
        private let end: @MainActor @Sendable () -> Void
        init(_ end: @escaping @MainActor @Sendable () -> Void) { self.end = end }
        deinit { Task { @MainActor [end] in end() } }
    }

    private func stopWatching(_ id: UUID) {
        handlers[id] = nil
        let isMain = !handlers.isEmpty
        let isDirect = Self.listeners.withLock { $0.direct[id] = nil; $0.main = isMain; return !$0.direct.isEmpty }
        if !isMain, !isDirect { end() }
    }

    private func begin() {
        guard let createList, let register, let startDevice, let list = createList()?.takeRetainedValue() else {
            debugLog("trackpad touches: MultitouchSupport isn't there")
            return
        }
        devices = list
        #if DEBUG
        let began = CACurrentMediaTime()
        defer { debugLog(String(format: "trackpad touches took %.1f ms to start", (CACurrentMediaTime() - began) * 1000)) }
        heard = false
        #endif
        for index in 0..<CFArrayGetCount(list) {
            guard let device = CFArrayGetValueAtIndex(list, index) else { continue }
            let pointer = UnsafeMutableRawPointer(mutating: device)
            register(pointer, Self.contactFrame)
            _ = startDevice(pointer, 0)
        }
        debugLog("trackpad touches watched on \(CFArrayGetCount(list)) trackpads")
    }

    private func end() {
        guard let list = devices else { return }
        devices = nil
        for index in 0..<CFArrayGetCount(list) {
            guard let device = CFArrayGetValueAtIndex(list, index) else { continue }
            let pointer = UnsafeMutableRawPointer(mutating: device)
            unregister?(pointer, Self.contactFrame)
            _ = stopDevice?(pointer)
        }
        debugLog("trackpad touches no longer watched")
    }

    fileprivate func received(_ frame: Frame) {
        #if DEBUG
        if !heard { heard = true; debugLog("trackpad touches: first frame, \(frame.fingers) fingers") }
        #endif
        for handler in handlers.values { handler(frame) }
    }
    #if DEBUG
    private var heard = false
    #endif

    /// On MultitouchSupport's own thread, for every frame of touches: the fingers down, read, and sent on to the main
    /// thread for those who watch there.
    nonisolated private static let contactFrame: ContactFrame = { device, touches, count, _, _ in
        let frame = read(device: Int(bitPattern: device), touches: touches.map { UnsafeRawPointer($0) }, count: Int(count))
        let (direct, main) = listeners.withLock { (Array($0.direct.values), $0.main) }
        if !direct.isEmpty {
            let now = ProcessInfo.processInfo.systemUptime
            for handler in direct { handler(frame, now) }
        }
        guard main else { return 0 }
        DispatchQueue.main.async { MainActor.assumeIsolated { TrackpadTouches.shared.received(frame) } }
        return 0
    }

    /// A touch as MultitouchSupport lays it out: 96 bytes, its state (4: touching) at 20, its position from 0 to 1 at
    /// 32 and 36, and in millimetres at 68 and 72.
    nonisolated private static let touchSize = 96
    nonisolated private static let touching: Int32 = 4

    nonisolated static func read(device: Int, touches: UnsafeRawPointer?, count: Int) -> Frame {
        guard let touches, count > 0 else { return Frame(device: device, fingers: 0) }
        var down: [(normal: CGPoint, mm: CGPoint)] = []
        for index in 0..<count {
            let touch = touches + index * touchSize
            guard touch.loadUnaligned(fromByteOffset: 20, as: Int32.self) == touching else { continue }
            func point(_ offset: Int) -> CGPoint {
                CGPoint(x: CGFloat(touch.loadUnaligned(fromByteOffset: offset, as: Float.self)),
                        y: CGFloat(touch.loadUnaligned(fromByteOffset: offset + 4, as: Float.self)))
            }
            down.append((point(32), point(68)))
        }
        var frame = Frame(device: device, fingers: down.count)
        guard down.count == 2 else { return frame }
        // Millimetres where the trackpad gives them; its own square otherwise.
        let useMM = down.allSatisfy { $0.mm != .zero }
        let a = useMM ? down[0].mm : down[0].normal, b = useMM ? down[1].mm : down[1].normal
        frame.spread = hypot(b.x - a.x, b.y - a.y)
        frame.middle = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        return frame
    }
}

/// Two fingers on the trackpad read as a pinch or not: a pinch once they've spread or closed by `start` of their
/// distance before their middle has moved as far, while the card may take one (`may`); a move (a scroll, which the
/// card gets anyway) once their middle has gone `drift` first. The scale is the fingers' spread over where it began,
/// so the card follows them.
nonisolated struct TrackpadPinch: Equatable {
    enum Step: Equatable {
        case began(CGFloat)
        case changed(CGFloat)
        case ended
    }

    static let start: CGFloat = 0.08
    static let drift: CGFloat = 0.6

    private var device: Int?
    private var spread: CGFloat = 0
    private var middle: CGPoint = .zero
    private enum Reading: Equatable { case undecided, pinch, other }
    private var reading: Reading = .undecided
    var isPinching: Bool { reading == .pinch }

    mutating func read(_ frame: TrackpadTouches.Frame, may: Bool) -> Step? {
        // Only the trackpad the two fingers are on.
        if let device, frame.device != device { return nil }
        guard frame.fingers == 2, frame.spread > 0 else {
            let was = reading
            self = TrackpadPinch()
            return was == .pinch ? .ended : nil
        }
        if device == nil {
            device = frame.device
            spread = frame.spread
            middle = frame.middle
            reading = .undecided
            return nil
        }
        let scale = frame.spread / spread
        switch reading {
        case .pinch:
            return .changed(scale)
        case .other:
            return nil
        case .undecided:
            let moved = hypot(frame.middle.x - middle.x, frame.middle.y - middle.y)
            let spreadChange = abs(frame.spread - spread)
            if abs(scale - 1) >= Self.start, spreadChange > moved {
                guard may else { reading = .other; return nil }
                reading = .pinch
                return .began(scale)
            }
            // Gone a fair way together: a move, not a pinch. Measured against how far apart they are, so the units
            // don't matter.
            if moved > spread * Self.drift { reading = .other }
            return nil
        }
    }
}
