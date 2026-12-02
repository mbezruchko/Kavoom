import Foundation

/// Whether to go easy on energy: Low Power Mode. Clear glass gives way to frosted meanwhile, and comes back when it's
/// off. On battery alone it stays: the window itself is solid, and glass is only on what floats over the page (the
/// panels, the slid-out sidebar) while it's shown, so the choice in the space editor holds unplugged too. `changed`
/// fires when Low Power Mode changes.
@MainActor
enum PowerSaving {
    nonisolated static let changed = Notification.Name("PowerSavingChanged")

    static var isOn: Bool { ProcessInfo.processInfo.isLowPowerModeEnabled }

    private static var started = false

    /// Starts watching Low Power Mode.
    static func start() {
        guard !started else { return }
        started = true
        NotificationCenter.default.addObserver(forName: Notification.Name.NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { _ in
            NotificationCenter.default.post(name: changed, object: nil)
        }
    }
}
