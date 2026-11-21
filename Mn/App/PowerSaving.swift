import Foundation
import IOKit.ps
import os

/// Whether to go easy on energy: on battery, or in Low Power Mode. Clear glass gives way to frosted meanwhile, and
/// comes back when you plug in. `changed` fires when either changes.
@MainActor
enum PowerSaving {
    nonisolated static let changed = Notification.Name("PowerSavingChanged")

    static var isOn: Bool { ProcessInfo.processInfo.isLowPowerModeEnabled || onBattery }

    /// Whether the Mac is running on its battery right now. Asking is a round trip to the system's power service, and a
    /// space's colors ask several times a frame as a swipe goes (most of each of its steps): the answer is kept, and
    /// asked again as the power source changes (`start`), or after `recheck` without word.
    nonisolated static var onBattery: Bool {
        let now = ProcessInfo.processInfo.systemUptime
        if let known = battery.withLock({ $0 }), now - known.at < recheck { return known.value }
        let value = askOnBattery()
        battery.withLock { $0 = (value, now) }
        return value
    }

    private nonisolated static let battery = OSAllocatedUnfairLock<(value: Bool, at: TimeInterval)?>(initialState: nil)
    private nonisolated static let recheck: TimeInterval = 5

    /// (The source type is only borrowed from the info, which is ours: a "Get", not a "Copy".)
    private nonisolated static func askOnBattery() -> Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String? else { return false }
        return type == kIOPSBatteryPowerValue
    }

    private static var started = false

    /// Starts watching the power source and Low Power Mode.
    static func start() {
        guard !started else { return }
        started = true
        NotificationCenter.default.addObserver(forName: Notification.Name.NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { _ in
            NotificationCenter.default.post(name: changed, object: nil)
        }
        if let source = IOPSNotificationCreateRunLoopSource({ _ in
            PowerSaving.battery.withLock { $0 = nil }
            DispatchQueue.main.async { NotificationCenter.default.post(name: PowerSaving.changed, object: nil) }
        }, nil)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
        }
    }
}
