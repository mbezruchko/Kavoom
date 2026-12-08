import AppKit
import Testing
@testable import Kavoom

/// Kavoom's ⋯ menu (`BrowserMenu`): it takes the menu bar's own items, and ⋯ has its place at the end of the bar above
/// the page and of the sidebar's top row.
@MainActor
struct BrowserMenuTests {
    /// The menu bar's item for an action: found in a submenu, never a hidden one or an alternate.
    @Test func itFindsTheMenuBarsItem() {
        let main = NSMenu()
        let file = NSMenuItem(title: "File", action: nil, keyEquivalent: "")
        let menu = NSMenu(title: "File")
        let hidden = NSMenuItem(title: "Hidden Print", action: #selector(BrowserWindowController.printPage(_:)), keyEquivalent: "")
        hidden.isHidden = true
        let shown = NSMenuItem(title: "Print…", action: #selector(BrowserWindowController.printPage(_:)), keyEquivalent: "p")
        menu.addItem(hidden)
        menu.addItem(shown)
        file.submenu = menu
        main.addItem(file)
        #expect(BrowserMenu.menuItem(#selector(BrowserWindowController.printPage(_:)), in: main) === shown)
        #expect(BrowserMenu.menuItem(#selector(BrowserWindowController.savePageAs(_:)), in: main) == nil)
    }

    /// With the address in the sidebar, ⋯ takes reload's place at the top row's end, the three a button further in.
    @Test func inTheSidebarItTakesReloadsPlace() {
        let plain = SidebarView.topRowFrames(width: 300, trafficLightsWidth: 52, onRight: false)
        let menu = SidebarView.topRowFrames(width: 300, trafficLightsWidth: 52, onRight: false, menu: true)
        #expect(plain.buttons.count == 3 && menu.buttons.count == 4)
        #expect(menu.buttons[3] == plain.buttons[2])
        let b = SidebarView.toolbarButton
        #expect(zip(menu.buttons.prefix(3), plain.buttons).allSatisfy { $0.minX == $1.minX - b })
        #expect(menu.toggle == plain.toggle)
    }

    /// In the bar above the page, ⋯ is last, the pinned extensions a gap before it.
    @Test func inTheBarItIsLast() {
        let frames = TopBarView.frames(width: 900, buttons: 3, trafficLightsWidth: 0, trailingInset: 12, addressWidth: 120, pins: 60, menu: true)
        let menu = try! #require(frames.menu)
        #expect(menu.maxX == 888)
        #expect(frames.pins.map { $0.maxX == menu.minX - TopBarView.menuGap } == true)
        let without = TopBarView.frames(width: 900, buttons: 3, trafficLightsWidth: 0, trailingInset: 12, addressWidth: 120, pins: 60)
        #expect(without.menu == nil && without.pins?.maxX == 888)
    }

    /// With the sidebar hidden, Downloads stands right after reload in the bar while it has something to say, and
    /// goes once it hasn't, or when the sidebar's back.
    @Test func theBarsDownloadsComesAfterReload() {
        let bar = TopBarView(frame: NSRect(x: 0, y: 0, width: 1200, height: TopBarView.height))
        let buttons = (0..<3).map { _ in NSView() }
        bar.hold(buttons: buttons, address: NSView())
        bar.layoutSubtreeIfNeeded()
        #expect(bar.downloadsButton.isHidden)
        bar.showsDownloads = true
        bar.layoutSubtreeIfNeeded()
        // Nothing coming, nothing just done: not there.
        #expect(bar.downloadsButton.isHidden)
        bar.downloadsWanted = true
        bar.layoutSubtreeIfNeeded()
        #expect(!bar.downloadsButton.isHidden)
        #expect(bar.downloadsButton.frame.minX == buttons[2].frame.maxX)
        #expect(bar.downloadsButton.frame.midY == buttons[2].frame.midY)
        bar.downloadsWanted = false
        bar.layoutSubtreeIfNeeded()
        #expect(bar.downloadsButton.isHidden)
        bar.downloadsWanted = true
        bar.showsDownloads = false
        bar.layoutSubtreeIfNeeded()
        #expect(bar.downloadsButton.isHidden)
    }

    /// The bar's glyphs stand an even way apart, ink to ink, however wide each is; on the screen's pixels.
    @Test func theBarsGlyphsAreEvenlyApart() {
        let inks: [CGFloat] = [16, 6.5, 6.5, 12, 16]
        let frames = TopBarView.frames(width: 1200, buttons: 4, sidebarButton: true, trafficLightsWidth: 0, trailingInset: 12,
                                       addressWidth: 120, inks: inks, pixel: 2)
        let rects = [try! #require(frames.sidebarButton)] + frames.buttons
        #expect(rects.count == inks.count)
        for i in 1..<rects.count {
            let gap = (rects[i].midX - inks[i] / 2) - (rects[i - 1].midX + inks[i - 1] / 2)
            #expect(abs(gap - TopBarView.inkGap) <= 0.5, "gap \(i): \(gap)")
            #expect(rects[i].minX * 2 == (rects[i].minX * 2).rounded())
        }
    }

    /// The command bar open over the capsule: what's under it (its link, site and buttons) is out of sight, so none of it
    /// shows through the panel; back when the bar goes.
    @Test func theCapsuleIsOutOfSightUnderTheCommandBar() {
        let bar = TopBarView(frame: NSRect(x: 0, y: 0, width: 1200, height: TopBarView.height))
        let buttons = (0..<3).map { _ in NSView() }
        let address = NSView()
        bar.hold(buttons: buttons, address: address)
        bar.layoutSubtreeIfNeeded()
        #expect(bar.pill.alphaValue == 1 && bar.pill.leadingMark.alphaValue == 1)
        bar.addressIsCovered = true
        #expect(bar.pill.alphaValue == 0 && bar.pill.leadingMark.alphaValue == 0 && address.alphaValue == 0)
        bar.addressIsCovered = false
        #expect(bar.pill.alphaValue == 1 && bar.pill.leadingMark.alphaValue == 1)
    }

    /// A download done: the button says so (`DownloadDone`), then says it has, so the bar's can go.
    @Test func theDownloadsButtonSaysWhenItsDone() async throws {
        let button = SidebarView.chromeButton("arrow.down.circle", toolTip: "")
        button.frame = NSRect(x: 0, y: 0, width: 28, height: 28)
        let ring = DownloadRing(button: button, glyph: Tokens.Sidebar.glyph)
        var settled = false
        ring.onSettled = { settled = true }
        ring.update(active: 1, progress: 0.5)
        #expect(!ring.isCelebrating)
        ring.update(active: 0, progress: 1, landed: true)
        #expect(ring.isCelebrating)
        for _ in 0..<60 where !settled { try await Task.sleep(for: .milliseconds(100)) }
        #expect(settled && !ring.isCelebrating)
    }

    /// Paused, cancelled or failed, a download isn't done: the button doesn't say it is.
    @Test func aStoppedDownloadIsntDone() {
        let button = SidebarView.chromeButton("arrow.down.circle", toolTip: "")
        button.frame = NSRect(x: 0, y: 0, width: 28, height: 28)
        let ring = DownloadRing(button: button, glyph: Tokens.Sidebar.glyph)
        ring.update(active: 1, progress: 0.5)
        ring.update(active: 0, progress: 1)
        #expect(!ring.isCelebrating)
    }

    /// Every button standing on its own is round; one inside something with corners keeps the radius it's given.
    @Test func loneButtonsAreRound() {
        let button = IconButton(symbol: "plus")
        button.frame = NSRect(x: 0, y: 0, width: 28, height: 28)
        button.layout()
        #expect(button.layer?.cornerRadius == 14)
        button.radius = 6
        #expect(button.layer?.cornerRadius == 6)
        button.isRound = true
        #expect(button.layer?.cornerRadius == 14)
    }
}
