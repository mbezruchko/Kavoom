import AppKit
import Foundation
import Testing
@testable import Kavoom

/// The empty-window bar closes when a page arrives another way (Open in from Mini); a bar opened over a page stays.
/// The sidebar slid out beside it takes its own clicks.
@MainActor struct CommandBarArrivalTests {
    private final class Host: CommandBarHost {
        let window: NSWindow? = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: [.titled], backing: .buffered, defer: true)
        let overlay = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
        var tab: Tab?
        /// Where clicks go past the bar (the sidebar slid out), in the window's terms.
        var clickThrough = NSRect.zero
        init() { window?.isReleasedWhenClosed = false; window?.contentView = overlay }
        var commandBarOverlay: NSView { overlay }
        var commandBarPageFrame: NSRect { overlay.bounds }
        func commandBarAnchor(asked: NSView?) -> NSView? { nil }
        var commandBarTabs: TabManager? { nil }
        var commandBarProfile: Profile { Profiles.shared.default }
        var commandBarTab: Tab? { tab }
        var commandBarSpace: SpaceInfo? { nil }
        var commandBarIsPrivate: Bool { false }
        func commandBarWillShow() {}
        func commandBarRestoreFocus() {}
        func commandBarOpen(_ kind: CommandResult.Kind, modifiers: NSEvent.ModifierFlags, editing: Bool) -> Bool { true }
        func commandBarDidHide() {}
        func commandBarLetsClickThrough(at windowPoint: NSPoint) -> Bool { clickThrough.contains(windowPoint) }
    }

    @Test func theEmptyWindowsBarGoesWhenAPageArrives() {
        let host = Host()
        let bar = CommandBarController(host: host)
        bar.show(mode: .newTab)
        #expect(bar.isForEmptyWindow)
        bar.pageArrived()
        #expect(!bar.isVisible)
    }

    @Test func aBarOpenedOverAPageStays() {
        let host = Host()
        let tab = Tab(url: URL(string: "https://example.com")!, spaceID: Library.shared.spaces[0].id)
        defer { tab.close() }
        host.tab = tab
        let bar = CommandBarController(host: host)
        // ⌘T and ⌘L over a page aren't the empty-window bar.
        bar.show(mode: .newTab)
        #expect(!bar.isForEmptyWindow)
        bar.pageArrived()
        #expect(bar.isVisible)
        bar.dismiss(restoringFocus: false)
        bar.show(mode: .editCurrent)
        bar.pageArrived()
        #expect(bar.isVisible)
        bar.dismiss(restoringFocus: false)
    }

    @Test func theSidebarSlidOutBesideTheBarTakesItsOwnClicks() {
        let host = Host()
        let bar = CommandBarController(host: host)
        bar.show(mode: .newTab)
        defer { bar.dismiss(restoringFocus: false) }
        // Beside the bar, away from it: its scrim catches the click, which closes it.
        let beside = NSPoint(x: 860, y: 300), sidebar = NSPoint(x: 100, y: 300)
        #expect(host.overlay.hitTest(beside) is ScrimView)
        // Over the sidebar slid out there, the click goes past the scrim to what's under it.
        host.clickThrough = NSRect(x: 4, y: 4, width: 272, height: 592)
        #expect(!(host.overlay.hitTest(sidebar) is ScrimView))
        #expect(host.overlay.hitTest(beside) is ScrimView)
    }

}
