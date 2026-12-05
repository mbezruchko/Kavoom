import AppKit
import Testing
@testable import Kavoom

/// The sidebar's own menus, the + and a right-click on its empty space: Kavoom's drawn menu, the same items in the
/// same order, with the shortcuts the menu bar gives them, and the keys a menu takes.
@MainActor
struct SidebarMenuTests {
    @Test func plusOffersTabFolderThenSpace() {
        #expect(SidebarMenus.addEntries(isPrivate: false) == [.newTab, .newFolder, .newSpace])
    }

    @Test func emptySpaceMatchesThePlusWithEditSpace() {
        #expect(SidebarMenus.blankEntries(isPrivate: false) == [.newTab, .newFolder, .separator, .editSpace, .newSpace])
        // The same items as the +, in the same order.
        #expect(SidebarMenus.blankEntries(isPrivate: false).filter { $0 != .separator && $0 != .editSpace } == SidebarMenus.addEntries(isPrivate: false))
    }

    @Test func privateWindowOnlyMakesTabs() {
        #expect(SidebarMenus.blankEntries(isPrivate: true) == [.newTab])
        #expect(SidebarMenus.addEntries(isPrivate: true) == [.newTab])
    }

    @Test func everyItemHasASymbolAndTheMenuBarsShortcut() {
        for entry in SidebarMenus.blankEntries(isPrivate: false) where entry != .separator {
            #expect(SidebarMenus.symbol(of: entry) != nil)
            #expect(!SidebarMenus.title(of: entry).isEmpty)
        }
        #expect(SidebarMenus.action(of: .newTab) == #selector(BrowserWindowController.newTab(_:)))
        #expect(SidebarMenus.action(of: .newSpace) == #selector(BrowserWindowController.newSpace(_:)))
        #expect(SidebarMenus.action(of: .editSpace) == #selector(BrowserWindowController.renameSpace(_:)))
        // No menu bar item makes a folder, so it shows no shortcut rather than an invented one.
        #expect(SidebarMenus.action(of: .newFolder) == nil)
        // New Space makes the space at once, as New Folder does: no ellipsis, the same as in the menu bar.
        #expect(SidebarMenus.title(of: .newSpace) == String(localized: "New Space", comment: "View menu item."))
        #expect(SidebarMenus.title(of: .editSpace).hasSuffix("…"))
    }

    // MARK: The drawn menu

    /// A window with a 26pt button in it, `y` up from the window's bottom: near its top, as the sidebar's + stands at
    /// the end of the space's name, by default.
    private func host(y: CGFloat = 540) -> (NSWindow, NSView) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.titled], backing: .buffered, defer: true)
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        window.contentView = content
        let anchor = NSView(frame: NSRect(x: 200, y: y, width: 26, height: 26))
        content.addSubview(anchor)
        return (window, anchor)
    }

    private func key(_ code: UInt16, _ characters: String = "", in window: NSWindow) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                         characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
    }

    private func entries(_ chosen: @escaping (String) -> Void) -> [MenuPanel.Entry] {
        ["New Tab", "New Folder", "New Space"].map { title in
            .item(MenuPanel.Item(title: title, symbol: "plus", shortcut: title == "New Tab" ? "⌘T" : "") { chosen(title) })
        }
    }

    /// The +'s menu opens outside the sidebar (whose edge is at x 240 here), over the page, its top level with the
    /// button's, as Downloads opens beside the sidebar; with the sidebar on the right, on its left.
    @Test func opensOutsideTheSidebarLevelWithThePlus() throws {
        let (window, anchor) = host()
        let menu = try #require(MenuPanel.show(entries { _ in }, from: anchor, placement: .outside(edge: 240, toLeft: false)))
        let frame = menu.convert(menu.bounds, to: nil)
        let button = anchor.convert(anchor.bounds, to: nil)
        #expect(abs(frame.minX - 240) < 0.5)
        #expect(abs(frame.maxY - button.maxY) < 0.5)
        #expect(menu.itemTitles == ["New Tab", "New Folder", "New Space"])
        // All of it shows: a scroll over it moves nothing, not even a give at the ends.
        #expect(!menu.bouncesAtTheEnds)
        menu.close(animated: false)
        let left = try #require(MenuPanel.show(entries { _ in }, from: anchor, placement: .outside(edge: 190, toLeft: true)))
        defer { left.close(animated: false) }
        #expect(abs(left.convert(left.bounds, to: nil).maxX - 190) < 0.5)
        _ = window
    }

    /// Up in a window whose content runs under its title bar, as the browser window's does, the items aren't pushed
    /// down under it: the whole menu shows, with nothing to scroll.
    @Test func upUnderTheTitleBarTheMenuStillShowsWhole() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.titled, .fullSizeContentView],
                              backing: .buffered, defer: true)
        window.titlebarAppearsTransparent = true
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        window.contentView = content
        let anchor = NSView(frame: NSRect(x: 200, y: 570, width: 26, height: 26))
        content.addSubview(anchor)
        let menu = try #require(MenuPanel.show(entries { _ in }, from: anchor, placement: .outside(edge: 240, toLeft: false)))
        defer { menu.close(animated: false) }
        menu.layoutSubtreeIfNeeded()
        #expect(menu.contentInsetTop == 0)
        #expect(!menu.bouncesAtTheEnds)
    }

    /// With no room under its top, the menu moves up as far as the window needs, still beside the sidebar.
    @Test func withNoRoomBelowItMovesUpBesideTheSidebar() throws {
        let (window, anchor) = host(y: 20)
        let menu = try #require(MenuPanel.show(entries { _ in }, from: anchor, placement: .outside(edge: 240, toLeft: false)))
        defer { menu.close(animated: false) }
        let frame = menu.convert(menu.bounds, to: nil)
        #expect(abs(frame.minX - 240) < 0.5)
        #expect(frame.minY >= Tokens.Space.x2 - 0.5)
        _ = window
    }

    @Test func rightClickOpensUnderThePointer() throws {
        let (_, anchor) = host()
        let point = NSPoint(x: 120, y: 400)
        let menu = try #require(MenuPanel.show(entries { _ in }, from: anchor, placement: .at(point)))
        defer { menu.close(animated: false) }
        let frame = menu.convert(menu.bounds, to: nil)
        #expect(abs(frame.minX - point.x) < 0.5)
        #expect(abs(frame.maxY - point.y) < 0.5)
    }

    @Test func aShortcutWidensTheMenuToFitIt() throws {
        let (_, anchor) = host()
        let plain = try #require(MenuPanel.show([.item(MenuPanel.Item(title: "New Tab") {})], from: anchor))
        let plainWidth = plain.frame.width
        plain.close(animated: false)
        let keyed = try #require(MenuPanel.show([.item(MenuPanel.Item(title: "New Tab", shortcut: "⌥⌘N") {})], from: anchor))
        defer { keyed.close(animated: false) }
        #expect(keyed.frame.width > plainWidth)
    }

    @Test func arrowsMoveReturnPicksEscapeCloses() throws {
        let (window, anchor) = host()
        var picked: String?
        let menu = try #require(MenuPanel.show(entries { picked = $0 }, from: anchor, placement: .outside(edge: 240, toLeft: false)))
        #expect(menu.highlightedIndex == nil)
        #expect(menu.handleKey(key(125, in: window)))
        #expect(menu.highlightedIndex == 0)
        #expect(menu.handleKey(key(125, in: window)))
        #expect(menu.highlightedIndex == 1)
        #expect(menu.handleKey(key(126, in: window)))
        #expect(menu.highlightedIndex == 0)
        // Up from the first stays there; End goes to the last.
        #expect(menu.handleKey(key(126, in: window)))
        #expect(menu.highlightedIndex == 0)
        #expect(menu.handleKey(key(119, in: window)))
        #expect(menu.highlightedIndex == 2)
        #expect(menu.handleKey(key(36, "\r", in: window)))
        #expect(picked == "New Space")
        #expect(MenuPanel.current == nil)

        let again = try #require(MenuPanel.show(entries { picked = $0 }, from: anchor, placement: .outside(edge: 240, toLeft: false)))
        picked = nil
        #expect(again.handleKey(key(53, in: window)))
        #expect(picked == nil)
        #expect(MenuPanel.current == nil)
    }

    @Test func isAMenuOfMenuItemsForVoiceOver() throws {
        let (_, anchor) = host()
        let menu = try #require(MenuPanel.show(entries { _ in }, from: anchor, placement: .outside(edge: 240, toLeft: false)))
        defer { menu.close(animated: false) }
        #expect(menu.accessibilityRole() == .menu)
        let items = (menu.accessibilityChildren() ?? []).compactMap { $0 as? NSView }
        #expect(items.count == 3)
        #expect(items.allSatisfy { $0.accessibilityRole() == .menuItem })
        #expect(items.first?.accessibilityLabel() == "New Tab")
    }

    /// The history a held swipe opens may come up under the pointer: the rest of the swipe, its end too, still goes to
    /// the page under it, which follows it, and the pointer resting on a row doesn't take the fingers' pick away.
    @Test func aMenuWorkedByAGestureLeavesItsScrollsToThePageUnderIt() throws {
        let (window, anchor) = host()
        let page = NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        window.contentView?.addSubview(page, positioned: .below, relativeTo: anchor)
        let menu = try #require(MenuPanel.show(entries { _ in }, from: anchor, placement: .over(2, textInset: 0), workedByGesture: true))
        defer { menu.close(animated: false) }
        #expect(menu.highlightedIndex == 2)
        let middle = menu.convert(NSPoint(x: menu.bounds.midX, y: menu.bounds.midY), to: nil)
        // Clicks still reach its rows; only what's under it is the page.
        let content = try #require(window.contentView)
        let hit = content.hitTest(content.superview?.convert(middle, from: nil) ?? middle)
        #expect(hit?.isDescendant(of: menu) == true)
        #expect(menu.view(under: middle) === page)
        // The pointer at rest over a row picks nothing.
        let rows = (menu.accessibilityChildren() ?? []).compactMap { $0 as? InteractiveView }
        rows.first?.isHovered = true
        #expect(menu.highlightedIndex == 2)

        // A menu opened by a click follows the pointer as always.
        let clicked = try #require(MenuPanel.show(entries { _ in }, from: anchor, placement: .over(2, textInset: 0)))
        defer { clicked.close(animated: false) }
        let clickedRows = (clicked.accessibilityChildren() ?? []).compactMap { $0 as? InteractiveView }
        clickedRows.first?.isHovered = true
        #expect(clicked.highlightedIndex == 0)
    }
}
