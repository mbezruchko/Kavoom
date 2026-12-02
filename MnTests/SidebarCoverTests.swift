import AppKit
import Testing
@testable import Mn

/// The sidebar slid out over the page covers what's under it: the bar above the page's toggle, buttons and address
/// don't light up through it, though their tracking areas fire there, and light up again once the pointer comes out
/// from under it or it goes back.
@MainActor
struct SidebarCoverTests {
    /// A window whose content has a bar along its top, a control across the bar's leading end, and the sidebar slid out
    /// over that end, as the bar above the page has them.
    private func scene() -> (window: BrowserWindow, control: InteractiveView, sidebar: SidebarContainer) {
        let window = BrowserWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 500))
        let content = FlippedView(frame: NSRect(x: 0, y: 0, width: 800, height: 500))
        window.contentView = content
        let bar = FlippedView(frame: NSRect(x: 0, y: 0, width: 800, height: TopBarView.height))
        content.addSubview(bar)
        let control = InteractiveView(frame: NSRect(x: 0, y: 4, width: 400, height: TopBarView.height - 8))
        bar.addSubview(control)
        let sidebar = SidebarContainer(sidebar: SidebarView())
        sidebar.isFloating = true
        sidebar.frame = BrowserRootView.sidebarFrame(in: content.bounds, width: 240, visible: false, revealed: true, onRight: false)
        content.addSubview(sidebar)
        content.layoutSubtreeIfNeeded()
        return (window, control, sidebar)
    }

    /// A point in the content's terms (top-down), in the window's.
    private func point(_ x: CGFloat, _ y: CGFloat, in window: NSWindow) -> NSPoint {
        window.contentView!.convert(NSPoint(x: x, y: y), to: nil)
    }

    private func entered(at point: NSPoint, in window: NSWindow) -> NSEvent {
        NSEvent.enterExitEvent(with: .mouseEntered, location: point, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                               context: nil, eventNumber: 0, trackingNumber: 0, userData: nil)!
    }

    @Test func underTheSlidOutSidebarAControlIsCovered() {
        let (window, control, sidebar) = scene()
        defer { window.close() }
        #expect(control.isCovered(at: point(100, 20, in: window)))
        // Past the sidebar's edge, the same control is the pointer's.
        #expect(!control.isCovered(at: point(300, 20, in: window)))
        // Tucked away out of sight, it covers nothing.
        sidebar.frame = BrowserRootView.sidebarFrame(in: window.contentView!.bounds, width: 240, visible: false, revealed: false, onRight: false)
        #expect(!control.isCovered(at: point(100, 20, in: window)))
    }

    @Test func enteredUnderTheSidebarItStaysDarkAndLightsUpOutFromUnderIt() {
        let (window, control, _) = scene()
        defer { window.close() }
        control.mouseEntered(with: entered(at: point(100, 20, in: window), in: window))
        #expect(!control.isHovered)
        // The pointer comes out from under the sidebar, still on the control: no tracking event says so, the refresh does.
        control.refreshHover(at: point(300, 20, in: window))
        #expect(control.isHovered)
        // And back under it.
        control.refreshHover(at: point(100, 20, in: window))
        #expect(!control.isHovered)
        control.mouseEntered(with: entered(at: point(300, 20, in: window), in: window))
        #expect(control.isHovered)
    }

    /// The traffic lights ride on the sidebar's top row but are the title bar's: what's under them is covered too.
    @Test func underTheTrafficLightsOnTheSidebarItIsCoveredToo() throws {
        let (window, control, sidebar) = scene()
        defer { window.close() }
        // On the sidebar's top row, as the window puts them while it's out (top-down, in the window's terms).
        window.trafficLightOrigin = NSPoint(x: sidebar.frame.minX + SidebarView.trafficLightsX, y: sidebar.frame.minY + 8)
        let close = try #require(window.standardWindowButton(.closeButton))
        let lights = close.convert(NSPoint(x: close.bounds.midX, y: close.bounds.midY), to: nil)
        let content = try #require(window.contentView)
        // Only meaningful where the lights lie over both the sidebar and the control, as they do on the slid-out sidebar.
        let inContent = content.convert(lights, from: nil)
        try #require(sidebar.frame.contains(inContent) && control.convert(control.bounds, to: content).contains(inContent))
        #expect(control.isCovered(at: lights))
    }

    /// A menu or preview that comes out over the sidebar lies over it: its rows are the pointer's, not covered.
    @Test func aPanelOverTheSidebarIsNotCoveredByIt() {
        let (window, _, _) = scene()
        defer { window.close() }
        let content = window.contentView!
        let overlay = PassthroughView(frame: content.bounds)
        content.addSubview(overlay)
        let panel = FloatingPanelView(frame: NSRect(x: 60, y: 100, width: 220, height: 160))
        overlay.addSubview(panel)
        let row = InteractiveView(frame: NSRect(x: 8, y: 8, width: 200, height: 30))
        panel.addSubview(row)
        let onRow = point(120, 120, in: window)
        #expect(!row.isCovered(at: onRow))
        row.mouseEntered(with: entered(at: onRow, in: window))
        #expect(row.isHovered)
    }

    // MARK: The bar above the page

    /// A window with the bar above the page holding the address, and the sidebar hidden, ready to slide out over it.
    private func barScene() -> (window: BrowserWindow, root: BrowserRootView) {
        let window = BrowserWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 800))
        let sidebar = SidebarView()
        let root = BrowserRootView(sidebar: sidebar)
        window.contentView = root
        sidebar.holdsAddress = false
        root.topBar.hold(buttons: sidebar.addressButtons, address: sidebar.address)
        root.showsTopBar = true
        root.topBar.showsSidebarButton = true
        root.topBar.showPage(url: URL(string: "https://fontsinuse.com"), notSecure: false)
        root.setSidebarVisible(false, animated: false)
        root.layoutSubtreeIfNeeded()
        return (window, root)
    }

    /// On the bar's address under where the slid-out sidebar lies, and on it clear of the sidebar, in the window's terms.
    private func addressPoints(in root: BrowserRootView) throws -> (under: NSPoint, clear: NSPoint) {
        let pill = root.topBar.pill.convert(root.topBar.pill.bounds, to: root)
        let out = BrowserRootView.sidebarFrame(in: root.bounds, width: root.sidebarWidth, visible: false, revealed: true, onRight: root.sidebarOnRight)
        try #require(!root.topBar.pill.isHidden && pill.minX < out.maxX - 20 && pill.maxX > out.maxX + 60)
        return (root.convert(NSPoint(x: out.maxX - 10, y: pill.midY), to: nil), root.convert(NSPoint(x: out.maxX + 40, y: pill.midY), to: nil))
    }

    @Test func theBarsControlsUnderTheSlidOutSidebarDontLightUp() throws {
        let (window, root) = barScene()
        defer { window.close() }
        let points = try addressPoints(in: root)
        root.reveal(true)
        root.layoutSubtreeIfNeeded()
        #expect(root.isSidebarFloatingVisible && root.sidebarContainer.isFloating)
        let pill = root.topBar.pill
        pill.mouseEntered(with: entered(at: points.under, in: window))
        #expect(!pill.isHovered)
        pill.mouseEntered(with: entered(at: points.clear, in: window))
        #expect(pill.isHovered)
        // The toggle and back, forward and reload at the bar's leading end are all under it.
        for button in [root.topBar.sidebarButton] + root.sidebarContainer.sidebar.addressButtons {
            let middle = button.convert(NSPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil)
            #expect(button.isCovered(at: middle))
            button.mouseEntered(with: entered(at: middle, in: window))
            #expect(!button.isHovered)
        }
    }

    /// The pointer stays on the address as it goes under the sidebar's edge and comes back out: the sidebar's own edge
    /// says so, and the address goes dark and lights up again.
    @Test func crossingTheSidebarsEdgeOnTheAddressTurnsItsHoverOffAndOn() throws {
        let (window, root) = barScene()
        defer { window.close() }
        let points = try addressPoints(in: root)
        root.reveal(true)
        root.layoutSubtreeIfNeeded()
        let pill = root.topBar.pill
        pill.mouseEntered(with: entered(at: points.clear, in: window))
        #expect(pill.isHovered)
        root.sidebarContainer.onPointerCrossed?(points.under)
        #expect(!pill.isHovered)
        root.sidebarContainer.onPointerCrossed?(points.clear)
        #expect(pill.isHovered)
        // No glass under the pointer through the sidebar either.
        let moved = NSEvent.mouseEvent(with: .mouseMoved, location: points.under, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                                       context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!
        root.topBar.mouseMoved(with: moved)
        if #available(macOS 26.0, *) {
            #expect(!root.topBar.subviews.contains { $0 is NSGlassEffectView && !$0.isHidden })
        }
    }

    #if DEBUG
    /// The sidebar slides out over the pointer resting on the address, and back: the address goes dark under it and
    /// lights up again once it's gone, the pointer never moving.
    @Test func slidingOutOverTheAddressTurnsItsHoverOffAndBackOn() throws {
        let (window, root) = barScene()
        defer { window.close(); root.debugEdgePointer(nil) }
        let points = try addressPoints(in: root)
        let pill = root.topBar.pill
        pill.mouseEntered(with: entered(at: points.under, in: window))
        #expect(pill.isHovered)
        root.debugEdgePointer(root.convert(points.under, from: nil))
        root.reveal(true)
        #expect(!pill.isHovered)
        root.reveal(false)
        #expect(pill.isHovered)
    }
    #endif
}
