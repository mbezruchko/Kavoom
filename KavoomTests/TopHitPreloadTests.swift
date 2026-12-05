import AppKit
import Testing
@testable import Kavoom

/// The command bar's first row loaded ahead (`TopHitPreload`), opened in the place of the empty tab it was typed in.
@MainActor
struct TopHitPreloadTests {
    private var space: UUID { Library.shared.spaces[0].id }

    @Test func aPageLoadedAheadTakesTheEmptyTabsPlace() {
        let manager = TabManager(spaceID: space)
        defer { manager.invalidate() }
        let before = Tab(url: URL(string: "https://example.com/a"), title: "A", spaceID: space)
        let blank = Tab(url: nil, spaceID: space)
        let after = Tab(url: URL(string: "https://example.com/b"), title: "B", spaceID: space)
        manager.adopt([before, blank, after], in: space)
        manager.select(blank)
        let page = Tab(url: nil, title: "Loaded", spaceID: space)
        manager.replaceBlank(blank, with: page)
        let list = manager.tabs(in: space)
        #expect(list.count == 3)
        #expect(list.firstIndex { $0 === page } == 1)
        #expect(!list.contains { $0 === blank } && blank.isClosed)
        #expect(manager.selectedTab === page)
    }

    /// A tab that isn't empty any more, or isn't in the list, keeps its place: the page opens as a new tab.
    @Test func aTabThatIsntEmptyKeepsItsPlace() {
        let manager = TabManager(spaceID: space)
        defer { manager.invalidate() }
        let shown = Tab(url: URL(string: "https://example.com/a"), title: "A", spaceID: space)
        manager.adopt([shown], in: space)
        manager.select(shown)
        let page = Tab(url: nil, title: "Loaded", spaceID: space)
        manager.replaceBlank(shown, with: page)
        #expect(manager.tabs(in: space).count == 2)
        #expect(!shown.isClosed && manager.selectedTab === page)
    }

    /// Loaded ahead, a page is nobody's tab yet: nothing missed until a file or an app's link stops it.
    @Test func aPageLoadedAheadStartsUntouched() {
        let page = Tab(url: URL(string: "https://example.com"), spaceID: space)
        page.isPreloading = true
        #expect(!page.preloadMissed)
        #expect(page.isPreloading)
    }
}
