import AppKit
import Testing
@testable import Kavoom

/// When the window has its bottom corners closed from below (`BrowserWindow.fills`).
@MainActor
struct WindowCornersTests {
    private let screen = NSRect(x: 0, y: 0, width: 2560, height: 1440)
    /// The menu bar at the top, the Dock hidden.
    private let visible = NSRect(x: 0, y: 0, width: 2560, height: 1410)

    @Test func aWindowFillingTheScreenUnderTheMenuBarDoes() {
        #expect(BrowserWindow.fills(NSRect(x: 0, y: 0, width: 2560, height: 1410), screen: screen, visible: visible))
        #expect(BrowserWindow.fills(NSRect(x: 0, y: 0, width: 2560, height: 1440), screen: screen, visible: visible))
    }

    @Test func oneWithTheDockOrAGapShowingDoesNot() {
        let overDock = NSRect(x: 0, y: 70, width: 2560, height: 1340)
        #expect(!BrowserWindow.fills(overDock, screen: screen, visible: NSRect(x: 0, y: 70, width: 2560, height: 1340)))
        #expect(!BrowserWindow.fills(NSRect(x: 0, y: 0, width: 2550, height: 1410), screen: screen, visible: visible))
        #expect(!BrowserWindow.fills(NSRect(x: 10, y: 0, width: 2550, height: 1410), screen: screen, visible: visible))
        #expect(!BrowserWindow.fills(NSRect(x: 0, y: 0, width: 2560, height: 1300), screen: screen, visible: visible))
    }

    @Test func aScreenBesideTheMainOneIsMeasuredWhereItStands() {
        let beside = NSRect(x: -1512, y: 200, width: 1512, height: 982), free = NSRect(x: -1512, y: 200, width: 1512, height: 944)
        #expect(BrowserWindow.fills(free, screen: beside, visible: free))
        #expect(!BrowserWindow.fills(free.offsetBy(dx: 0, dy: 20), screen: beside, visible: free))
    }
}
