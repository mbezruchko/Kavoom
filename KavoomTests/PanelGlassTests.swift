import AppKit
import Testing
@testable import Kavoom

/// A panel's glass is its own backdrop, whatever page of the panel shows: Site Controls files the views it adds into
/// its first page, and the glass made later must not go there and hide with it.
@MainActor
struct PanelGlassTests {
    /// Files every view added after it's built into one page, as Site Controls does, and takes glass once asked.
    private final class PagedPanel: FloatingPanelView {
        let page = FlippedView()
        var built = false
        var glassy = false
        override var prefersGlass: Bool { glassy }
        override func addSubview(_ view: NSView) {
            if built { page.addSubview(view) } else { super.addSubview(view) }
        }
    }

    private func glass(in view: NSView) -> NSView? {
        guard #available(macOS 26.0, *) else { return nil }
        if view is NSGlassEffectView { return view }
        return view.subviews.lazy.compactMap { self.glass(in: $0) }.first
    }

    @Test func seeThroughThinsClearGlassEvenlyAlongTheWholeSlider() {
        let appearance = NSAppearance(named: .darkAqua)!
        let color = NSColor(srgbRed: 0.15, green: 0.2, blue: 0.3, alpha: 1)
        let ink = NSColor(white: 0.95, alpha: 1)
        // Over a dark page the words allow a thin cover; over a white one, a thick one. Either way the slider runs from
        // solid to that thinnest, evenly: the middle is halfway, and every step moves it.
        for page in [NSColor(white: 0.05, alpha: 1), NSColor(white: 1, alpha: 1)] {
            let thinnest = ClearGlass.cover(of: color, over: page, ink: ink, least: ClearGlass.least, in: appearance)
            let at = { (s: Double) in ClearGlass.cover(of: color, over: page, ink: ink, seeThrough: s, in: appearance) }
            #expect(at(0) == 1)
            #expect(abs(at(1) - thinnest) < 0.0001)
            #expect(abs(at(0.5) - (1 + thinnest) / 2) < 0.0001)
            let steps = stride(from: 0.0, through: 1.0, by: 0.1).map(at)
            let drops = zip(steps, steps.dropFirst()).map { $0 - $1 }
            #expect(drops.allSatisfy { $0 > 0 })
            // Even: no stretch of the slider does much more than another.
            #expect((drops.max() ?? 0) - (drops.min() ?? 0) < 0.0001)
        }
    }

    @Test func toastsWearTheirSpacesLookAsTheOtherPanelsDo() {
        // No glass of their own: their space's Glass, See-through and Tint, as a menu's, solid in a solid space.
        let plain = FloatingPanelView(frame: NSRect(x: 0, y: 0, width: 200, height: 36))
        for toast in [ToastView(frame: plain.frame), NewTabNoteView(frame: plain.frame)] {
            #expect(toast.prefersGlass == plain.prefersGlass)
            #expect(toast.prefersClearGlass == plain.prefersClearGlass)
            #expect(toast.ownGlassTint == nil)
            #expect(toast.glassTintAmount == plain.glassTintAmount && toast.glassWashAmount == plain.glassWashAmount)
        }
    }

    @Test func cornersGivenWhileLayingOutAreDrawnTheFirstTime() throws {
        // The command bar gives its panel rounder corners over a new tab as it lays out what's in it: drawn after,
        // the first opening kept the corners from before, and only the next one was right.
        let panel = FloatingPanelView(frame: NSRect(x: 0, y: 0, width: 600, height: 56))
        panel.onLayout = { [weak panel] in panel?.radius = Tokens.Radius.search }
        panel.needsLayout = true
        panel.layoutSubtreeIfNeeded()
        let surface = try #require(panel.subviews.first { $0.layer?.zPosition == 1 })
        #expect(surface.layer?.cornerRadius == Tokens.Radius.search)
        if #available(macOS 26.0, *), let glass = glass(in: panel) as? NSGlassEffectView, !glass.isHidden {
            #expect(glass.cornerRadius == Tokens.Radius.search)
        }
    }

    @Test func theSwipeArrowIsAPanelInItsSpacesLook() throws {
        let arrow = SwipeArrowView(back: true)
        arrow.layoutSubtreeIfNeeded()
        // A round panel the arrow's size: its space's look, whatever that is, as every other floating thing.
        let body = try #require(arrow.subviews.first as? FloatingPanelView)
        #expect(body.frame == arrow.bounds)
        #expect(body.radius == SwipeArrowView.size / 2)
        #expect(!body.prefersGlass && body.ownGlassTint == nil)
    }

    @Test func theGlassStaysWhenThePanelGoesToAnotherPage() throws {
        guard #available(macOS 26.0, *), !Tokens.Contrast.isOpaque else { return }
        let panel = PagedPanel(frame: NSRect(x: 0, y: 0, width: 300, height: 120))
        panel.addSubview(panel.page)
        panel.built = true
        panel.glassy = true
        panel.needsLayout = true
        panel.layoutSubtreeIfNeeded()
        let made = try #require(glass(in: panel))
        #expect(!made.isDescendant(of: panel.page))
        // Another page: the first one hides, the glass stays.
        panel.page.isHidden = true
        #expect(!made.isHiddenOrHasHiddenAncestor)
        #expect(made.frame == panel.bounds)
    }

    /// A panel's color over its glass never thins past `ClearGlass.panelLeast`, however see-through the space and
    /// however dark the page: what it says reads over a busy page.
    @Test func aPanelsColorNeverThinsPastItsLeast() {
        let appearance = NSAppearance(named: .darkAqua)!
        let color = NSColor(srgbRed: 0.15, green: 0.2, blue: 0.3, alpha: 1)
        let page = NSColor(srgbRed: 0.05, green: 0.05, blue: 0.05, alpha: 1)
        let panel = ClearGlass.cover(of: color, over: page, ink: .white, seeThrough: 1, least: ClearGlass.panelLeast, in: appearance)
        let sidebar = ClearGlass.cover(of: color, over: page, ink: .white, seeThrough: 1, in: appearance)
        #expect(panel >= ClearGlass.panelLeast - 0.0001)
        #expect(panel > sidebar)
    }
}
