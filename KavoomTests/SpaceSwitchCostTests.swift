import AppKit
import Testing
@testable import Kavoom

/// What keeps a space switch costing the same however many pages a space holds: work kept rather than done again.
@MainActor
struct SpaceSwitchCostTests {
    /// A label measures its line once, and again once its font or text changes.
    @Test func aLabelsLineHeightFollowsItsFontAndText() {
        let label = Label("Example", font: .systemFont(ofSize: 13))
        let small = label.lineHeight
        #expect(label.lineHeight == small)
        label.font = .systemFont(ofSize: 24)
        let large = label.lineHeight
        #expect(large > small)
        label.stringValue = "Another"
        #expect(label.lineHeight == large)
        label.font = .systemFont(ofSize: 13)
        #expect(label.lineHeight == small)
    }

    /// A space's theme is worked out once and kept, and worked out again the moment its look changes; its pages and
    /// name aren't its look.
    @Test func aSpacesThemeIsKeptUntilItsLookChanges() {
        // Its colors are made afresh each time and never compare equal: what it's worked out from does.
        func same(_ a: Brand.Theme, _ b: Brand.Theme) -> Bool { a.hue == b.hue && a.seeThrough == b.seeThrough && a.clearGlass == b.clearGlass }
        var space = SpaceInfo(name: "Test", color: .sky)
        space.hue = 0.1
        #expect(same(Brand.Theme.kept(space), Brand.Theme.of(space)))
        space.hue = 0.6
        #expect(Brand.Theme.kept(space).hue == 0.6)
        #expect(same(Brand.Theme.kept(space), Brand.Theme.of(space)))
        space.translucency = 0.4
        #expect(Brand.Theme.kept(space).seeThrough == 0.4)
        space.bookmarks = [Bookmark(url: URL(string: "https://example.com")!, title: "Example")]
        space.name = "Renamed"
        #expect(same(Brand.Theme.kept(space), Brand.Theme.of(space)))
    }

    /// Favorites of another profile come and go as a sidebar pane goes between spaces: the tiles that went come back
    /// as the same tiles, not made again.
    @Test func favoritesThatComeBackKeepTheirTiles() throws {
        let grid = FavoritesView(frame: NSRect(x: 0, y: 0, width: 240, height: 120))
        let mine = (0..<4).map { Bookmark(url: URL(string: "https://example.com/\($0)")!, title: "Mine \($0)") }
        let theirs = (0..<3).map { Bookmark(url: URL(string: "https://example.org/\($0)")!, title: "Theirs \($0)") }
        grid.reload(favorites: mine.map { ($0, partners: []) }, selectedID: nil, animated: false)
        let tile = try #require(grid.tile(for: mine[2].id))
        grid.reload(favorites: theirs.map { ($0, partners: []) }, selectedID: nil, animated: false)
        #expect(grid.tile(for: mine[2].id) == nil)
        #expect(tile.isHidden)
        grid.reload(favorites: mine.map { ($0, partners: []) }, selectedID: nil, animated: false)
        #expect(grid.tile(for: mine[2].id) === tile)
        #expect(!tile.isHidden)
    }
}
