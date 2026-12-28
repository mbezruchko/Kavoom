import AppKit
import Testing
@testable import Kavoom

/// Which of a window's drawn controls get the keyboard, with Full Keyboard Access on, and how.
@MainActor @Suite(.serialized) struct KeyboardFocusTests {
    final class Page: NSView { override var acceptsFirstResponder: Bool { true } }

    /// A window with two buttons and a page, the first button first in its key view loop.
    private func inWindow(_ check: (_ window: BrowserWindow, _ page: Page, _ first: InteractiveView, _ second: InteractiveView) throws -> Void) rethrows {
        InteractiveView.debugKeyboardAccess = true
        defer { InteractiveView.debugKeyboardAccess = false }
        let window = BrowserWindow(contentRect: NSRect(x: 100, y: 100, width: 600, height: 400))
        defer { window.close() }
        let page = Page(frame: NSRect(x: 200, y: 0, width: 400, height: 400))
        let first = InteractiveView(frame: NSRect(x: 10, y: 300, width: 30, height: 30)), second = InteractiveView(frame: NSRect(x: 10, y: 200, width: 30, height: 30))
        for button in [first, second] {
            button.onClick = { _ in }
            window.contentView?.addSubview(button)
        }
        window.contentView?.addSubview(page)
        try check(window, page, first, second)
    }

    /// Opened behind another app, the space's name had the ring round it.
    @Test func aWindowComingOnScreenFocusesNoButton() {
        inWindow { window, page, first, second in
            page.isHidden = true
            window.orderBack(nil)
            #expect(!first.hasKeyboardFocus && !second.hasKeyboardFocus)
        }
    }

    /// The page, or a button with the ring, put out of sight.
    @Test func whatIsHiddenHandsItsKeyboardToNoButton() {
        inWindow { window, page, first, second in
            window.orderBack(nil)
            #expect(window.makeFirstResponder(page))
            page.isHidden = true
            #expect(window.firstResponder !== page)
            #expect(!first.hasKeyboardFocus && !second.hasKeyboardFocus)

            InteractiveView.movingWithTab { _ = window.makeFirstResponder(first) }
            #expect(first.hasKeyboardFocus)
            first.isHidden = true
            #expect(!first.hasKeyboardFocus && !second.hasKeyboardFocus)
        }
    }

    @Test func tabReachesTheButtonsAndComesBackToThePage() {
        inWindow { window, page, first, second in
            window.orderBack(nil)
            window.recalculateKeyViewLoop()
            #expect(window.makeFirstResponder(page))
            // As a page does at its last link, and a field on Tab.
            window.selectKeyView(following: page)
            #expect(first.hasKeyboardFocus)
            window.selectNextKeyView(nil)
            #expect(second.hasKeyboardFocus && !first.hasKeyboardFocus)
            window.selectNextKeyView(nil)
            #expect(window.firstResponder === page)
            window.selectKeyView(preceding: page)
            #expect(second.hasKeyboardFocus)
            window.selectPreviousKeyView(nil)
            #expect(first.hasKeyboardFocus)
        }
    }

    /// VoiceOver and the app's own code put it where they like.
    @Test func aButtonTakesTheKeyboardWhenGivenIt() {
        inWindow { window, _, first, _ in
            #expect(window.makeFirstResponder(first))
            #expect(first.hasKeyboardFocus)
        }
    }
}
