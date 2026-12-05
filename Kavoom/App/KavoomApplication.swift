import AppKit

/// Kavoom's application object. In Debug builds, a test copy started with `KAVOOM_STAY_BEHIND=1` never brings itself
/// forward, so checking a change in it doesn't take the screen or the keyboard from whatever you're doing.
final class KavoomApplication: NSApplication {
    /// A key an AI app pressed in a page (press_key) that the page didn't take comes back here from WebKit on its
    /// way to the menus, as keys do. It stops here: it never runs a Kavoom shortcut or reaches anything but the page.
    override func sendEvent(_ event: NSEvent) {
        if MCPKeyDelivery.stopsOnTheWayBack(event) { return }
        super.sendEvent(event)
    }

    #if DEBUG
    static let staysBehind = ProcessInfo.processInfo.environment["KAVOOM_STAY_BEHIND"] == "1"
    /// Out of sight behind other apps, on another desktop, macOS would let a test copy nap, and the commands sent to
    /// check it would wait until it woke.
    static let stayingAwake: NSObjectProtocol? = staysBehind
        ? ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "Test copy checked from outside")
        : nil

    override func activate() {
        guard !Self.staysBehind else { return }
        super.activate()
    }

    override func activate(ignoringOtherApps flag: Bool) {
        guard !Self.staysBehind else { return }
        super.activate(ignoringOtherApps: flag)
    }
    #endif
}
