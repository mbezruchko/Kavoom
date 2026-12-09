import AppKit
import Testing
@testable import Kavoom

/// The hidden sidebar sliding out at the window's edge and back: its curve, Reduce Motion's fade, and the glass and
/// color it floats in, which match the docked sidebar's.
@MainActor
struct SidebarSlideTests {
    private func points(_ timing: CAMediaTimingFunction) -> (CGPoint, CGPoint) {
        var c1: [Float] = [0, 0], c2: [Float] = [0, 0]
        timing.getControlPoint(at: 1, values: &c1)
        timing.getControlPoint(at: 2, values: &c2)
        return (CGPoint(x: CGFloat(c1[0]), y: CGFloat(c1[1])), CGPoint(x: CGFloat(c2[0]), y: CGFloat(c2[1])))
    }

    @Test func itSlidesOnTheDrawerCurve() {
        let (c1, c2) = points(Tokens.Motion.edgeSlide.timing)
        #expect(abs(c1.x - 0.32) < 0.001 && abs(c1.y - 0.72) < 0.001)
        #expect(abs(c2.x) < 0.001 && abs(c2.y - 1) < 0.001)
        #expect(Tokens.Motion.edgeTuck.timing === Tokens.Motion.edgeSlide.timing)
        #expect(Tokens.Motion.edgeSlide.bounce == nil)
    }

    @Test func itStartsGentlerThanTheHouseEaseOut() {
        // How many times its average speed each starts at: the house ease-out covered half the sidebar's width in
        // the first frame or two.
        let (drawer, _) = points(Tokens.Motion.drawer)
        let (house, _) = points(Tokens.Motion.easeOut)
        #expect(drawer.y / drawer.x < 2.5)
        #expect(house.y / house.x > 4)
    }

    @Test func goingBackIsQuickerThanComingOutAndBothStayUnderTheCeiling() {
        #expect(Tokens.Motion.edgeTuck.duration < Tokens.Motion.edgeSlide.duration)
        #expect(Tokens.Motion.edgeSlide.duration <= Tokens.Motion.large)
        #expect(Tokens.Motion.edgeSlide.duration == Tokens.Motion.drawerIn)
    }

    @Test func whatTravelsRidesTheDrawerCurveAndTheRestTheHouseEaseOut() {
        #expect(Tokens.Motion.snappy.timing === Tokens.Motion.drawer)
        #expect(Tokens.Motion.gentle.timing === Tokens.Motion.drawer)
        #expect(Tokens.Motion.spaceSwitch.timing === Tokens.Motion.drawer)
        #expect(Tokens.Motion.feedback.timing === Tokens.Motion.easeOut)
        #expect(Tokens.Motion.change.timing === Tokens.Motion.easeOut)
        #expect(Tokens.Motion.entering.timing === Tokens.Motion.easeOut)
    }

    @Test func reduceMotionFadesInWhereItLands() throws {
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 240, height: 600))
        view.wantsLayer = true
        BrowserRootView.crossfadeReveal(view, show: true, from: -300)
        let group = try #require(view.layer?.animation(forKey: BrowserRootView.revealFadeKey) as? CAAnimationGroup)
        let parts = group.animations as? [CABasicAnimation] ?? []
        #expect(parts.map(\.keyPath) == ["opacity"])
        #expect(parts.first?.fromValue as? Float == 0)
        #expect(parts.first?.toValue as? Float == 1)
        #expect(group.duration == Tokens.Motion.crossfade * Tokens.Motion.debugSlowdown)
        #expect(view.layer?.opacity == 1)
    }

    @Test func reduceMotionFadesOutWhereItWasWithoutTraveling() throws {
        let view = NSView(frame: NSRect(x: -300, y: 0, width: 240, height: 600))
        view.wantsLayer = true
        BrowserRootView.crossfadeReveal(view, show: false, from: 308)
        let group = try #require(view.layer?.animation(forKey: BrowserRootView.revealFadeKey) as? CAAnimationGroup)
        let parts = group.animations as? [CABasicAnimation] ?? []
        let fade = try #require(parts.first { $0.keyPath == "opacity" })
        let stay = try #require(parts.first { $0.keyPath == "transform.translation.x" })
        #expect(fade.fromValue as? Float == 1 && fade.toValue as? Float == 0)
        #expect(stay.fromValue as? CGFloat == 308 && stay.toValue as? CGFloat == 308)
        // Its own opacity stays whole, for the next time it comes out.
        #expect(view.layer?.opacity == 1)
    }

    @Test func overGlassTheColorLiesAtTheCoverHoweverThinTheSpace() {
        let cover: CGFloat = 0.35
        #expect(SidebarContainer.floatingAlpha(of: 1, cover: cover) == cover)
        // A see-through space's wash, thin over the desktop, is as thick as a solid one's over the page.
        #expect(SidebarContainer.floatingAlpha(of: 0.55, cover: cover) == cover)
        #expect(SidebarContainer.floatingAlpha(of: 0, cover: cover) == 0)
    }

    /// Slid out over the page, it's always the frosting, never Liquid Glass (its clear kind cost the sidebar frames),
    /// whatever the window's glass; the space's color over it as thin as See-through leaves it.
    @Test func slidOutItIsAlwaysFrostedNeverLiquidGlass() throws {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency, !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
        let container = SidebarContainer(sidebar: SidebarView(frame: NSRect(x: 0, y: 0, width: 260, height: 700)))
        container.frame = NSRect(x: 0, y: 0, width: 260, height: 700)
        container.tint = NSColor(srgbRed: 0.2, green: 0.3, blue: 0.4, alpha: 1)
        container.seeThrough = 0.6
        container.isFloating = true
        container.layoutSubtreeIfNeeded()
        func frosted() -> Bool { container.subviews.contains { $0 is NSVisualEffectView && !$0.isHidden } }
        func liquid() -> Bool {
            guard #available(macOS 26.0, *) else { return false }
            return container.subviews.contains { $0 is NSGlassEffectView && !$0.isHidden }
        }
        #expect(frosted() && !liquid())
        let backdrop = try #require(container.sidebar.layer?.sublayers?.first)
        #expect((backdrop.backgroundColor?.alpha ?? 1) < 1)
        // The window's own glass doesn't make it Liquid Glass either.
        container.windowGlass = WindowGlass(isClear: true, tint: .systemBlue)
        #expect(frosted() && !liquid())
        // Docked, none of it.
        container.isFloating = false
        #expect(!frosted() && !liquid())
    }

    /// The floating sidebar keeps the space's color whatever page is under it (⇧⌘D, a dark or a light site, a swipe to
    /// another space): its color lies as thick as the rows need on any page, never thinner over a dark one.
    @Test func itsColorDoesNotFollowThePageUnderIt() throws {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency, !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
        let container = SidebarContainer(sidebar: SidebarView(frame: NSRect(x: 0, y: 0, width: 260, height: 700)))
        container.frame = NSRect(x: 0, y: 0, width: 260, height: 700)
        container.appearance = NSAppearance(named: .darkAqua)
        let tint = NSColor(srgbRed: 0.15, green: 0.2, blue: 0.35, alpha: 1)
        container.tint = tint
        container.seeThrough = 1
        container.isFloating = true
        let backdrop = try #require(container.sidebar.layer?.sublayers?.first)
        let shown = backdrop.backgroundColor?.alpha ?? 0
        let appearance = try #require(NSAppearance(named: .darkAqua))
        let overDark = ClearGlass.cover(of: tint, over: NSColor(srgbRed: 0.06, green: 0.06, blue: 0.06, alpha: 1), ink: Tokens.Color.textPrimary,
                                        seeThrough: 1, in: appearance)
        #expect(shown > overDark)
    }

    /// What floats over the page is clear Liquid Glass wherever the Mac has it, whatever the space once chose; it gives
    /// way to the frosting only in Low Power Mode.
    @Test func clearGlassHoldsOnBatteryAndGivesWayOnlyToLowPowerMode() {
        var space = SpaceInfo(name: "Glass", color: .sky)
        space.translucency = 0.5
        let clear = SpaceInfo.hasClearGlass && !ProcessInfo.processInfo.isLowPowerModeEnabled
        #expect(space.usesClearGlass == clear)
        // A space saved as Frosted: no longer a choice.
        space.clearGlass = false
        #expect(space.usesClearGlass == clear)
        #expect(PowerSaving.isOn == ProcessInfo.processInfo.isLowPowerModeEnabled)
    }

    @Test func theWindowKeepsTheGlassItShows() {
        let frame = SpaceFrameView()
        frame.setGlass(true, clear: true, tint: .systemPink)
        #expect(frame.windowGlass == WindowGlass(isClear: SpaceInfo.hasClearGlass, tint: SpaceInfo.hasClearGlass ? .systemPink : nil))
        frame.setGlass(true, clear: false, tint: .systemPink)
        #expect(frame.windowGlass == WindowGlass(isClear: false, tint: nil))
        frame.setGlass(false)
        #expect(frame.windowGlass == nil)
    }
}
