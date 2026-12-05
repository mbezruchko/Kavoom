import AppKit
import Testing
@testable import Kavoom

@MainActor
struct TabSwitcherGridTests {
    private let wide = NSSize(width: 2000, height: 1200)

    @Test func fewCardsSitInOneRowAtFullSize() {
        let grid = TabSwitcher.grid(count: 4, room: wide, aspect: 0.6, chrome: 40, gap: 8)
        #expect(grid.columns == 4)
        #expect(grid.width == Tokens.Metric.switcherThumbWidth)
    }

    @Test func manyCardsGoIntoBalancedRowsInsteadOfShrinking() {
        let grid = TabSwitcher.grid(count: 9, room: NSSize(width: 1000, height: 1200), aspect: 0.6, chrome: 40, gap: 8)
        // Five fit across at the least width: nine make rows of five and four, never nine slivers.
        #expect(grid.columns == 5)
        #expect(grid.width >= Tokens.Metric.switcherThumbMinWidth)
    }

    @Test func rowsTooTallForTheWindowMakeCardsSmaller() {
        let grid = TabSwitcher.grid(count: 9, room: NSSize(width: 600, height: 300), aspect: 0.6, chrome: 40, gap: 8)
        let rows = (9 + grid.columns - 1) / grid.columns
        #expect(CGFloat(rows) * (grid.width * 0.6 + 40) + CGFloat(rows - 1) * 8 <= 300 + 1 || grid.width == Tokens.Metric.switcherThumbMinWidth * 0.6)
    }

    @Test func cardsMadeSmallerForHeightNeverGrowPastTheRoom() {
        let grid = TabSwitcher.grid(count: 9, room: NSSize(width: 100, height: 200), aspect: 0.6, chrome: 40, gap: 8)
        #expect(grid.width <= 100)
    }

    /// The panel the cards make, as `show` lays it out.
    private func panel(_ count: Int, on page: NSRect) -> NSSize {
        let pad: CGFloat = 4, gap: CGFloat = 8
        let grid = TabSwitcher.grid(count: count, room: TabSwitcher.room(on: page, pad: pad), aspect: 0.6, chrome: 40, gap: gap)
        let across = CGFloat(min(count, grid.columns)), rows = CGFloat((count + grid.columns - 1) / grid.columns)
        return NSSize(width: pad * 2 + across * grid.width + (across - 1) * gap, height: pad * 2 + rows * (grid.width * 0.6 + 40) + (rows - 1) * gap)
    }

    @Test func manyTabsStayOnThePageBesideTheSidebar() {
        let window = NSRect(x: 0, y: 0, width: 1100, height: 760)
        let page = NSRect(x: 240, y: 6, width: 854, height: 748)
        for count in 2...9 {
            let frame = TabSwitcher.panelFrame(size: panel(count, on: page), page: page, window: window)
            #expect(frame.minX >= page.minX, "\(count) tabs")
            #expect(frame.maxX <= page.maxX, "\(count) tabs")
            #expect(abs(frame.midX - page.midX) <= 1, "\(count) tabs")
            #expect(abs(frame.midY - page.midY) <= 1, "\(count) tabs")
        }
    }

    @Test func withTheSidebarHiddenItCentersOnTheWindow() {
        let window = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let page = window.insetBy(dx: 6, dy: 6)
        let frame = TabSwitcher.panelFrame(size: panel(9, on: page), page: page, window: window)
        #expect(abs(frame.midX - window.midX) <= 1)
    }

    @Test func aPanelTooBigForThePageStaysInsideTheWindow() {
        let window = NSRect(x: 0, y: 0, width: 560, height: 400)
        let page = NSRect(x: 240, y: 6, width: 314, height: 388)
        let frame = TabSwitcher.panelFrame(size: NSSize(width: 400, height: 300), page: page, window: window)
        #expect(frame.minX >= window.minX && frame.maxX <= window.maxX)
        #expect(frame.minY >= window.minY && frame.maxY <= window.maxY)
    }

    @Test func aCardHeldByTheSecondPageDrawsEachPageInItsPlace() {
        // A pinned page on the left of a split isn't a tab, so Show All Tabs gives the card to the tab on the right:
        // the card draws its own page first, so the shape's regions follow, the tab's on the right still.
        let pair = TileShape(regions: [.left, .right], column: 0.4)
        let held = DeskController.shape(pair, first: 1)
        #expect(held.regions == [.right, .left] && held.column == 0.4)
        #expect(DeskController.shape(pair, first: 0) == pair)
        let three = TileShape(regions: [.left, .topRight, .bottomRight])
        #expect(DeskController.shape(three, first: 2).regions == [.bottomRight, .left, .topRight])
        #expect(DeskController.shape(three, first: 5) == three)
    }

    @Test func escAndReturnBelongToTheSwitcherWhileItsUp() {
        // With or without Control held, Esc closes the switcher and Return switches; neither reaches Reader.
        for held in [true, false] {
            #expect(TabSwitcher.ending(keyCode: 53, controlHeld: held) == .cancel)
            #expect(TabSwitcher.ending(keyCode: 36, controlHeld: held) == .commit)
            #expect(TabSwitcher.ending(keyCode: 76, controlHeld: held) == .commit)
        }
        // Arrows and Tab step while Control is held; any other key after release ends it and passes to the page.
        #expect(TabSwitcher.ending(keyCode: 124, controlHeld: true) == nil)
        #expect(TabSwitcher.ending(keyCode: 48, controlHeld: true) == nil)
        #expect(TabSwitcher.ending(keyCode: 0, controlHeld: false) == .letGo)
    }

    /// Control+Tab and the tab overview list pages from every space: a card's colors are its page's space's, the
    /// window's own for a page in the window's space or in one that's gone.
    @Test func aCardTakesItsColorsFromItsPagesSpace() {
        let here = UUID(), there = SpaceInfo(name: "There", color: .rose)
        let lookup: (UUID) -> SpaceInfo? = { $0 == there.id ? there : nil }
        #expect(TabThumbnailView.otherSpace(there.id, window: here, lookup: lookup)?.id == there.id)
        #expect(TabThumbnailView.otherSpace(there.id, window: there.id, lookup: lookup) == nil)
        #expect(TabThumbnailView.otherSpace(UUID(), window: here, lookup: lookup) == nil)
        #expect(TabThumbnailView.otherSpace(nil, window: here, lookup: lookup) == nil)
    }

    /// A card from another space is ringed in that space's own accent, by day and at night; a split's card in the
    /// space of the page it stands for.
    @Test func aCardFromAnotherSpaceIsRingedInItsAccent() throws {
        let added = Library.shared.addSpace(name: "Ring test", color: .rose)
        defer { Library.shared.removeSpace(added.id) }
        let rose = try #require(Library.shared.space(added.id))
        // The card holds its pages weakly, as their window does strongly.
        let page = Tab(url: URL(string: "https://example.com"), spaceID: rose.id)
        let card = TabThumbnailView()
        card.configure(page)
        #expect(card.otherSpace?.id == rose.id)
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            let appearance = try #require(NSAppearance(named: name))
            #expect(rgb(card.accent, appearance) == rgb(Brand.Theme.of(rose).accent, appearance), "\(name.rawValue)")
            #expect(rgb(card.accent, appearance) != rgb(Brand.Theme.brand.accent, appearance), "\(name.rawValue)")
        }
        let first = try #require(Library.shared.spaces.first { $0.id != rose.id }).id
        let half = Tab(url: URL(string: "https://example.org"), spaceID: first)
        card.configure(half, partners: [], shape: nil, space: rose.id)
        #expect(card.otherSpace?.id == rose.id)
        card.configure(half)
        #expect(card.otherSpace?.id == first)
    }

    private func rgb(_ color: NSColor, _ appearance: NSAppearance) -> [Int] {
        var c = color
        appearance.performAsCurrentDrawingAppearance { c = color.usingColorSpace(.sRGB) ?? color }
        return [c.redComponent, c.greenComponent, c.blueComponent].map { Int(($0 * 255).rounded()) }
    }
}
