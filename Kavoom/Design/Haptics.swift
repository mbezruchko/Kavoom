import AppKit
import IOKit

/// The trackpad's small taps, used sparingly. Nothing taps for ordinary movement.
@MainActor
enum Haptics {
    /// Something being dragged snaps onto a place it can land, the way Finder and Keynote do.
    static func snap() {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    /// A switch's knob dragged across its middle (`Toggle`): it's going to flip as it's let go. A click flips it
    /// without one.
    static func toggled() {
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
    }

    /// A page's two-finger gesture reached the point where letting go acts: a pull reloads, a swipe goes back or
    /// forward. Only these and a swipe between spaces (`spaceSwipe`): nothing else in a scroll taps.
    static func pageGesture() { if pageGesturesTap { gesture() } }

    /// A swipe over the sidebar reached the point where letting go lands on another space.
    static func spaceSwipe() { if spaceSwipesTap { gesture() } }

    /// Played on the trackpad's own actuator (MultitouchSupport's `MTActuator`, as Force Click is): AppKit's performer
    /// stays silent during a two-finger scroll. AppKit's where no actuator can be reached. Off with the system's
    /// "Force Click and haptic feedback".
    private static func gesture() {
        guard !suppressed else { return }
        TrackpadActuators.shared.tap(actuation) {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
    }

    #if DEBUG
    /// Debug (`haptic <id>`): which of the actuator's waveforms plays.
    static var actuation: Int32 {
        get { UserDefaults.standard.object(forKey: "DebugHapticActuation") as? Int32 ?? defaultActuation }
        set { UserDefaults.standard.set(newValue, forKey: "DebugHapticActuation") }
    }
    #else
    private static let actuation = defaultActuation
    #endif
    private static let defaultActuation: Int32 = 3

    private static let pageGesturesKey = "PageGestureHaptics"
    /// Settings › Tabs: a pull or swipe taps as it acts. On unless turned off.
    static var pageGesturesTap: Bool {
        get { UserDefaults.standard.object(forKey: pageGesturesKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: pageGesturesKey) }
    }

    private static let spaceSwipesKey = "SpaceSwipeHaptics"
    /// Settings › Tabs: a swipe between spaces taps where letting go lands. On unless turned off.
    static var spaceSwipesTap: Bool {
        get { UserDefaults.standard.object(forKey: spaceSwipesKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: spaceSwipesKey) }
    }

    private static var suppressed: Bool {
        CFPreferencesCopyAppValue("ForceSuppressed" as CFString, "com.apple.AppleMultitouchTrackpad" as CFString) as? Bool == true
    }
}

/// Every Force Touch trackpad attached, opened for taps. All of it on a queue of its own: finding them takes 6 to 11 ms and
/// a tap 3, which on the main thread came out of the very swipe that taps.
nonisolated private final class TrackpadActuators: @unchecked Sendable {
    static let shared = TrackpadActuators()

    private typealias Create = @convention(c) (UInt64) -> Unmanaged<CFTypeRef>?
    private typealias Use = @convention(c) (CFTypeRef) -> Int32
    private typealias Actuate = @convention(c) (CFTypeRef, Int32, UInt32, Float, Float) -> Int32
    private let create: Create?
    private let open: Use?
    private let close: Use?
    private let actuate: Actuate?
    private let queue = DispatchQueue(label: "app.mn.haptics", qos: .userInteractive)
    /// Only on `queue`, as `lookedAt`.
    private var actuators: [CFTypeRef] = []
    /// Looked for again now and then: a trackpad connects or goes away without a word to the app.
    private var lookedAt: CFTimeInterval = -.infinity

    private init() {
        let framework = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_LAZY)
        func symbol<T>(_ name: String, as _: T.Type) -> T? {
            guard let framework, let found = dlsym(framework, name) else { return nil }
            return unsafeBitCast(found, to: T.self)
        }
        create = symbol("MTActuatorCreateFromDeviceID", as: Create.self)
        open = symbol("MTActuatorOpen", as: Use.self)
        close = symbol("MTActuatorClose", as: Use.self)
        actuate = symbol("MTActuatorActuate", as: Actuate.self)
    }

    /// Plays one tap on each; `otherwise`, on the main thread, if none could.
    func tap(_ actuation: Int32, otherwise: @escaping @MainActor () -> Void) {
        queue.async { [self] in
            if !play(actuation) { DispatchQueue.main.async { otherwise() } }
        }
    }

    private func play(_ actuation: Int32) -> Bool {
        guard let actuate else { return false }
        let now = CACurrentMediaTime()
        if now - lookedAt > 30 { look(); lookedAt = now }
        var played = false
        for actuator in actuators where actuate(actuator, actuation, 0, 0, 0) == 0 { played = true }
        return played
    }

    private func look() {
        guard let create, let open else { return }
        if let close { for actuator in actuators { _ = close(actuator) } }
        actuators = []
        var found: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleMultitouchDevice"), &found) == KERN_SUCCESS else { return }
        defer { IOObjectRelease(found) }
        while case let device = IOIteratorNext(found), device != 0 {
            defer { IOObjectRelease(device) }
            guard let id = IORegistryEntryCreateCFProperty(device, "Multitouch ID" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber,
                  let actuator = create(id.uint64Value)?.takeRetainedValue(), open(actuator) == 0 else { continue }
            actuators.append(actuator)
        }
    }
}
