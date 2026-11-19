import AppKit

/// A Chrome DevTools session in a window of its own (`ChromeDevTools.Mode.window`). It only places the session's view:
/// closing it ends the session; `release` takes the window away and leaves the session running (it's moving to be
/// docked, or ended some other way).
@MainActor
final class ChromeDevToolsWindow: NSWindowController, NSWindowDelegate {
    private(set) weak var session: ChromeDevToolsSession?
    private var releasing = false

    init(session: ChromeDevToolsSession) {
        self.session = session
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 1100, height: 760))
        let window = NSWindow(contentRect: content.frame, styleMask: [.titled, .closable, .resizable, .miniaturizable],
                              backing: .buffered, defer: false)
        window.contentView = content
        window.isReleasedWhenClosed = false
        window.setFrameAutosaveName("ChromeDevTools")
        window.minSize = NSSize(width: 480, height: 300)
        super.init(window: window)
        window.delegate = self
        session.view.frame = content.bounds
        session.view.autoresizingMask = [.width, .height]
        content.addSubview(session.view)
        session.onTitleChange = { [weak self] in self?.updateTitle() }
        updateTitle()
        if window.frame.origin == .zero { window.center() }
    }

    required init?(coder: NSCoder) { fatalError() }

    private func updateTitle() {
        let host = session?.pageHost ?? ""
        window?.title = host.isEmpty ? "Chrome DevTools" : "Chrome DevTools – \(host)"
    }

    func windowWillClose(_ notification: Notification) {
        guard !releasing, let session else { return }
        ChromeDevTools.close(session)
    }

    /// The window goes and the session stays, parked until another host places it.
    func release() {
        releasing = true
        if let session, session.view.window === window { ChromeDevToolsParking.park(session.view) }
        session?.onTitleChange = nil
        close()
    }
}

/// Where Chrome DevTools keeps what no host shows: every session's hidden WebKit frontend, and the view of a session
/// whose tab isn't in front. A WebKit web view out of any window holds its messages back (spike 0), so they wait here,
/// in a window of Mn's that's never seen: one point, transparent, on every Space, not in the window list.
@MainActor
enum ChromeDevToolsParking {
    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    static let view: NSView = {
        let panel = Panel(contentRect: NSRect(x: 0, y: 0, width: 1, height: 1), styleMask: [.borderless, .nonactivatingPanel],
                          backing: .buffered, defer: false)
        panel.alphaValue = 0
        panel.ignoresMouseEvents = true
        panel.hasShadow = false
        panel.isReleasedWhenClosed = false
        panel.isExcludedFromWindowsMenu = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .transient, .fullScreenAuxiliary]
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 1, height: 1))
        panel.contentView = content
        panel.orderBack(nil)
        return content
    }()

    /// Keeps `child` here, at the size it had, until a host places it.
    static func park(_ child: NSView) {
        guard child.superview !== view else { return }
        child.removeFromSuperview()
        child.autoresizingMask = []
        view.addSubview(child)
    }
}
