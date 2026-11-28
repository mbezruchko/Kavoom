import AppKit
import Testing
@testable import Mn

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
}
