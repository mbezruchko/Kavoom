import AppKit
import Testing
@testable import Kavoom

/// A page Kavoom opens for the one you're on (the extension store from its Site Controls, its source) goes back to it
/// as a page's link does: Back, or a swipe back, closes it and returns there.
@MainActor
struct ReturnToOpenerTests {
    private var space: UUID { Library.shared.spaces[0].id }

    @Test func aPageKavoomOpensForAnotherGoesBackToIt() {
        let manager = TabManager(spaceID: space)
        defer { manager.invalidate() }
        let page = Tab(url: URL(string: "https://example.com"), title: "Example", spaceID: space)
        manager.adopt([page], in: space)
        manager.select(page)
        let store = manager.newTab(url: nil, title: "Store", returningTo: page)
        #expect(manager.selectedTab === store)
        #expect(store.opener === page)
        #expect(store.returnsToOpener && store.canGoBackOrReturn)
        // Opened from no page: nowhere to go back to.
        let alone = manager.newTab(url: nil, title: "Store", returningTo: nil)
        #expect(!alone.returnsToOpener && !alone.canGoBackOrReturn)
        // The page it came from closed: nowhere either.
        manager.close(page)
        #expect(!store.returnsToOpener)
    }

    /// A page that pushed its own address again as it loaded (the Chrome Web Store does) has only itself behind it:
    /// Back still returns to the page it came from. Gone on to another address, Back goes there first.
    @Test func aPageThatPushedItselfAgainHasNothingBehindIt() throws {
        let store = try #require(URL(string: "https://chromewebstore.google.com/category/extensions"))
        let home = try #require(URL(string: "https://chromewebstore.google.com/"))
        #expect(Tab.backIsOnly([store], current: store))
        #expect(Tab.backIsOnly([store, store], current: store))
        #expect(!Tab.backIsOnly([home], current: store))
        #expect(!Tab.backIsOnly([store, home], current: store))
        #expect(!Tab.backIsOnly([], current: store))
        #expect(!Tab.backIsOnly([store], current: nil))
    }
}
