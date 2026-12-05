import AppKit
import Testing
@testable import Kavoom

/// Settings turned mid-way (`SidebarView.showSettings`, `BrowserRootView.showSettings`): the back arrow takes a click
/// from the moment it starts to show and the gear takes one again as they go, and closed before they're in (or opened
/// again as they go) everything carries on from where it's drawn, rather than first jumping to where it would have come
/// to rest, Settings shown in full.
@MainActor
struct SettingsTurnTests {
    /// Stands in for Settings' sections in the sidebar.
    private final class Sections: SidebarModeColumn {}

    /// Stands in for Settings on their card, with a layer of its own from the start, as theirs is.
    private final class Cover: NSView, CoverContent {
        var sideInsets: (leading: CGFloat, trailing: CGFloat) = (0, 0)

        init() {
            super.init(frame: .zero)
            wantsLayer = true
        }

        required init?(coder: NSCoder) { fatalError() }
    }

    private func scene() -> (window: BrowserWindow, root: BrowserRootView, sidebar: SidebarView) {
        let window = BrowserWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 800))
        let sidebar = SidebarView()
        let root = BrowserRootView(sidebar: sidebar)
        window.contentView = root
        // Out of sight: unseen, and off every screen, but shown, so things move as they do in a window.
        window.alphaValue = 0
        window.orderFrontRegardless()
        window.setFrameOrigin(NSPoint(x: -6000, y: 200))
        root.setSidebarVisible(true, animated: false)
        root.layoutSubtreeIfNeeded()
        return (window, root, sidebar)
    }

    /// What a press in the middle of `view` lands on, as the window asks the sidebar.
    private func press(_ sidebar: SidebarView, on view: NSView) -> NSView? {
        sidebar.hitTest(view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: sidebar.superview))
    }

    /// Holds `view` halfway through a change from `from` to `to`, as one still under way has it, whatever the test's
    /// pace: ten seconds long, five of them gone.
    private func hold(_ view: NSView, _ keyPath: String, from: CGFloat, to: CGFloat, key: String) {
        let change = CABasicAnimation(keyPath: keyPath)
        change.fromValue = from
        change.toValue = to
        change.beginTime = CACurrentMediaTime() - 5
        change.duration = 10
        change.fillMode = .both
        change.isRemovedOnCompletion = false
        view.layer?.add(change, forKey: key)
    }

    /// How far across `view` is drawn now.
    private func drawnX(_ view: NSView) -> CGFloat? {
        view.layer?.presentation()?.value(forKeyPath: "transform.translation.x") as? CGFloat
    }

    /// Where the change under `key` on `view` starts from.
    private func start(_ view: NSView, _ key: String) -> CGFloat? {
        ((view.layer?.animation(forKey: key) as? CABasicAnimation)?.fromValue as? NSNumber).map { CGFloat($0.doubleValue) }
    }

    /// Pressed the moment the gear has brought Settings, the back arrow takes the press, with nothing to wait for; and
    /// pressed again as they go, where the arrow still fades over the gear, the gear takes it, for Settings again, once
    /// it shows as much as the arrow. Before that the arrow keeps it, a press on it doing nothing more.
    @Test func theBackArrowTakesAPressAtOnceAndTheGearAgainAsTheyGo() throws {
        let (window, _, sidebar) = scene()
        defer { window.orderOut(nil); window.close() }
        sidebar.showSettings(Sections(), animated: true)
        #expect(press(sidebar, on: sidebar.settingsBackButton) === sidebar.settingsBackButton)
        sidebar.showSettings(nil, animated: true)
        try #require(!sidebar.settingsBackButton.isHidden)
        // Only begun to go, the arrow still showing more than the gear: the press is the gear's already.
        hold(sidebar.settingsBackButton, "opacity", from: 1, to: 0.6, key: "settings.opacity")
        hold(sidebar.settingsButton, "opacity", from: 0, to: 0.4, key: "settings.opacity")
        CATransaction.flush()
        #expect(press(sidebar, on: sidebar.settingsButton) === sidebar.settingsButton)
        // Further on, the gear shows more.
        hold(sidebar.settingsBackButton, "opacity", from: 0.4, to: 0, key: "settings.opacity")
        hold(sidebar.settingsButton, "opacity", from: 0.6, to: 1, key: "settings.opacity")
        CATransaction.flush()
        #expect(press(sidebar, on: sidebar.settingsButton) === sidebar.settingsButton)
    }

    /// The Mac hands a quick second press with the pointer still (a double-click's second) to whatever took the first,
    /// not to what lies there now: the gear's press as the arrow comes in over it closes Settings, and the arrow's as
    /// they go opens them again. Each does what the one showing offers.
    @Test func eitherButtonDoesWhatTheOneShowingOffers() throws {
        let (window, _, sidebar) = scene()
        defer { window.orderOut(nil); window.close() }
        var asked: [String] = []
        sidebar.onOpenSettings = { asked.append("open") }
        sidebar.onCloseSettings = { asked.append("close") }
        let press = try #require(NSEvent.mouseEvent(with: .leftMouseUp, location: .zero, modifierFlags: [], timestamp: 0,
                                                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 2, pressure: 1))
        sidebar.settingsButton.onClick?(press)
        #expect(asked == ["open"])
        sidebar.showSettings(Sections(), animated: true)
        sidebar.settingsButton.onClick?(press)
        sidebar.settingsBackButton.onClick?(press)
        #expect(asked == ["open", "close", "close"])
        sidebar.showSettings(nil, animated: true)
        sidebar.settingsBackButton.onClick?(press)
        #expect(asked == ["open", "close", "close", "open"])
    }

    /// A double-click's second press goes where the first did; when what took the first has gone from sight, it's
    /// a first press again, for what lies there now. A double-click on what's still there stays one.
    @Test func aRunsNextPressAfterItsViewWentIsAFirstOne() throws {
        let (window, _, sidebar) = scene()
        defer { window.orderOut(nil); window.close() }
        let arrow = sidebar.settingsBackButton
        let second = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: 20, y: 20), modifierFlags: [], timestamp: 1,
                                                     windowNumber: window.windowNumber, context: nil, eventNumber: 7, clickCount: 2, pressure: 1))
        arrow.isHidden = true
        let fresh = try #require(BrowserWindow.freshPress(second, after: arrow, in: window))
        #expect(fresh.clickCount == 1)
        #expect(fresh.locationInWindow == second.locationInWindow)
        arrow.isHidden = false
        #expect(BrowserWindow.freshPress(second, after: arrow, in: window) == nil)
        #expect(BrowserWindow.freshPress(second, after: NSView(), in: window)?.clickCount == 1)
        let first = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 1,
                                                    windowNumber: window.windowNumber, context: nil, eventNumber: 7, clickCount: 1, pressure: 1))
        #expect(BrowserWindow.freshPress(first, after: NSView(), in: window) == nil)
    }

    /// Closed halfway in, the sections go back from where they are, the space's rows coming back a width to their left,
    /// and the back arrow fades from as far as it had come: none of it jumps to where it would have rested first.
    @Test func closedAsTheyComeInTheyGoBackFromWhereTheyAre() throws {
        guard !Tokens.Motion.reduceMotion else { return }
        let (window, _, sidebar) = scene()
        defer { window.orderOut(nil); window.close() }
        let sections = Sections()
        sidebar.showSettings(sections, animated: true)
        let width = sidebar.bounds.width
        hold(sections, "transform.translation.x", from: width, to: 0, key: "slide")
        hold(sidebar.settingsBackButton, "opacity", from: 0, to: 1, key: "settings.opacity")
        CATransaction.flush()
        let x = try #require(drawnX(sections))
        let shown = CGFloat(try #require(sidebar.settingsBackButton.layer?.presentation()?.opacity))
        try #require(x > width * 0.3 && x < width * 0.7 && shown > 0.3 && shown < 0.7)
        sidebar.showSettings(nil, animated: true)
        #expect(abs((start(sections, "settings.slide") ?? .nan) - x) < 4)
        #expect(sections.layer?.animation(forKey: "slide") == nil)
        #expect(abs((start(sidebar.scrollView, "slide") ?? .nan) - (x - width)) < 4)
        #expect(abs((start(sidebar.settingsBackButton, "settings.opacity") ?? .nan) - shown) < 0.05)
    }

    /// Opened again halfway out, the same sections come back from where they are, and stay: the end of their going,
    /// coming later, leaves them be.
    @Test func openedAgainAsTheyGoTheyComeBackFromWhereTheyAre() async throws {
        guard !Tokens.Motion.reduceMotion else { return }
        let (window, _, sidebar) = scene()
        defer { window.orderOut(nil); window.close() }
        let sections = Sections()
        sidebar.showSettings(sections, animated: false)
        sidebar.showSettings(nil, animated: true)
        let width = sidebar.bounds.width
        hold(sections, "transform.translation.x", from: 0, to: width, key: "settings.slide")
        CATransaction.flush()
        let x = try #require(drawnX(sections))
        try #require(x > width * 0.3 && x < width * 0.7)
        sidebar.showSettings(sections, animated: true)
        #expect(abs((start(sections, "slide") ?? .nan) - x) < 4)
        #expect(abs((start(sidebar.scrollView, "settings.slide") ?? .nan) - (x - width)) < 4)
        try await Task.sleep(for: .seconds(Tokens.Motion.spaceSwitch.duration * Tokens.Motion.debugSlowdown + 0.3))
        #expect(sections.superview === sidebar && sidebar.showsSettings && !sidebar.settingsBackButton.isHidden)
    }

    /// Closed while their card's ground is coming and before they've come onto it, the ground goes from as far as it
    /// had come, at once, and Settings never show: they go from not shown at all.
    @Test func closedBeforeTheyShowTheyNeverShowInFull() throws {
        guard !Tokens.Motion.reduceMotion else { return }
        let (window, root, _) = scene()
        defer { window.orderOut(nil); window.close() }
        let cover = Cover()
        root.showSettings(cover, animated: true)
        hold(root.settingsCard, "opacity", from: 0, to: 1, key: "settings.opacity")
        hold(cover, "opacity", from: 0, to: 0, key: "settings.opacity")
        CATransaction.flush()
        let ground = CGFloat(try #require(root.settingsCard.layer?.presentation()?.opacity))
        try #require(ground > 0.3 && ground < 0.7)
        root.showSettings(nil, animated: true)
        #expect(abs((start(cover, "settings.opacity") ?? .nan) - 0) < 0.01)
        #expect(abs((start(root.settingsCard, "settings.opacity") ?? .nan) - ground) < 0.05)
        let going = try #require(root.settingsCard.layer?.animation(forKey: "settings.opacity"))
        #expect(going.beginTime <= CACurrentMediaTime() + 0.01)
        #expect(!root.settingsCard.isHidden)
    }

    /// Opened again halfway gone, Settings come back onto their card from as far as they still showed, at once.
    @Test func openedAgainAsTheyGoTheyComeBackOntoTheCardFromWhereTheyAre() throws {
        guard !Tokens.Motion.reduceMotion else { return }
        let (window, root, _) = scene()
        defer { window.orderOut(nil); window.close() }
        let cover = Cover()
        root.showSettings(cover, animated: false)
        root.showSettings(nil, animated: true)
        hold(cover, "opacity", from: 1, to: 0, key: "settings.opacity")
        CATransaction.flush()
        let shown = CGFloat(try #require(cover.layer?.presentation()?.opacity))
        try #require(shown > 0.3 && shown < 0.7)
        root.showSettings(cover, animated: true)
        #expect(abs((start(cover, "settings.opacity") ?? .nan) - shown) < 0.05)
        let coming = try #require(cover.layer?.animation(forKey: "settings.opacity"))
        #expect(coming.beginTime <= CACurrentMediaTime() + 0.01)
        #expect(root.settingsCard.cover === cover && !root.settingsCard.isHidden)
    }
}
