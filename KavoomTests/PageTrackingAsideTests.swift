import AppKit
import Testing
@testable import Kavoom

/// A tracker named as WebKit's own pointer tracking is (`WKMouseTrackingObserver`).
@objc(WKFakeMouseTracker) private final class WKFakeMouseTracker: NSObject {}

private final class TipOwner: NSObject, NSViewToolTipOwner {
    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String { "tip" }
}

/// What a page's tracking set aside under a cover takes (`BrowserWebView.followsPointerForPage`): WebKit's own
/// pointer areas only, never AppKit's tooltip areas, whose putting back after WebKit replaced a tooltip crashed
/// Kavoom in `trackingRectOfToolTip`.
struct PageTrackingAsideTests {
    @Test @MainActor func onlyWebKitsPointerAreasGoAside() {
        // A tracking area doesn't keep its owner: they're kept here.
        let tracker = WKFakeMouseTracker(), cursorView = NSView()
        let webKits = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                     owner: tracker, userInfo: nil)
        #expect(BrowserWebView.followsPointerForPage(webKits))
        // A view's own area (the cursor's) stays.
        let views = NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow], owner: cursorView, userInfo: nil)
        #expect(!BrowserWebView.followsPointerForPage(views))
        // AppKit's for a tooltip stays: its owner is AppKit's tooltip manager, and it follows the pointer in and out.
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled], backing: .buffered, defer: true)
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        window.contentView = view
        let owner = TipOwner()
        _ = view.addToolTip(NSRect(x: 0, y: 0, width: 50, height: 50), owner: owner, userData: nil)
        view.updateTrackingAreas()
        let tips = view.trackingAreas.filter { !($0.owner is NSView) }
        #expect(!tips.isEmpty)
        #expect(tips.allSatisfy { !BrowserWebView.followsPointerForPage($0) })
        withExtendedLifetime((owner, tracker, cursorView)) {}
    }
}
