import Foundation
import Testing
@testable import Kavoom

/// The tab overview shows every page open right now: open favorites and pinned pages as well as tabs, each in the
/// group of its space, a split on one card, and only tabs closed as duplicates.
struct DeskPagesTests {
    private let ids = (0..<6).map { _ in UUID() }

    // MARK: Which page has the card

    /// A page alone has its own card; a split's pages share the card of its first, in the split's order.
    @Test func aSplitOfTabsSharesItsFirstPagesCard() {
        let (a, b, c) = (ids[0], ids[1], ids[2])
        #expect(DeskController.cardLeads(of: [a, b, c], groups: [], pinned: []) == [a: a, b: b, c: c])
        let leads = DeskController.cardLeads(of: [a, b, c], groups: [[c, a]], pinned: [])
        #expect(leads == [a: c, b: b, c: c])
        // A tile group of three, likewise.
        #expect(DeskController.cardLeads(of: [a, b, c], groups: [[b, a, c]], pinned: []).values.allSatisfy { $0 == b })
    }

    /// A pinned page split beside a tab carries the tab on its card, as its sidebar row does, whichever side it's on.
    @Test func aPinnedPageCarriesTheTabSplitBesideIt() {
        let (pin, tab, other) = (ids[0], ids[1], ids[2])
        for group in [[pin, tab], [tab, pin]] {
            let leads = DeskController.cardLeads(of: [pin, tab, other], groups: [group], pinned: [pin])
            #expect(leads == [pin: pin, tab: pin, other: other])
        }
    }

    /// A pinned split's, or a split favorite's, pages share the card of its first page.
    @Test func aPinnedSplitSharesItsFirstPagesCard() {
        let (left, right) = (ids[0], ids[1])
        #expect(DeskController.cardLeads(of: [left, right], groups: [[left, right]], pinned: [left, right]) == [left: left, right: left])
    }

    /// A page whose split partner isn't in this space's group keeps a card of its own there, so it never goes missing.
    @Test func aPageWhoseLeadIsElsewhereKeepsItsOwnCard() {
        let (away, here) = (ids[0], ids[1])
        #expect(DeskController.cardLeads(of: [here], groups: [[away, here]], pinned: [away]) == [here: here])
    }

    // MARK: Favorites' group

    /// A favorite of the profile you're in shows in the space you're in, where selecting it opens it; another profile's
    /// shows where it was last open while that's one of its spaces, else in one of its profile's.
    @Test func aFavoriteShowsWhereSelectingItOpensIt() {
        let (current, last, fallback) = (ids[0], ids[1], ids[2])
        #expect(DeskController.favoriteSpace(current: current, ofCurrentProfile: true, lastOpen: last, lastOpenOfItsProfile: true, fallback: fallback) == current)
        #expect(DeskController.favoriteSpace(current: current, ofCurrentProfile: false, lastOpen: last, lastOpenOfItsProfile: true, fallback: fallback) == last)
        #expect(DeskController.favoriteSpace(current: current, ofCurrentProfile: false, lastOpen: last, lastOpenOfItsProfile: false, fallback: fallback) == fallback)
        #expect(DeskController.favoriteSpace(current: current, ofCurrentProfile: false, lastOpen: last, lastOpenOfItsProfile: false, fallback: nil) == last)
    }

    // MARK: Duplicates

    private func page(_ id: UUID, _ address: String?, pinned: Bool = false, used: TimeInterval = 0) -> DeskController.OpenPage {
        (id: id, page: address, isPinned: pinned, lastUsed: Date(timeIntervalSinceReferenceDate: used))
    }

    /// Of tabs showing the same page, the one looked at last stays, or the one you're on.
    @Test func theTabLookedAtLastOrTheOneYoureOnStays() {
        let pages = [page(ids[0], "a", used: 1), page(ids[1], "a", used: 3), page(ids[2], "b"), page(ids[3], "a", used: 2)]
        #expect(DeskController.duplicates(pages, current: nil) == [ids[0], ids[3]])
        #expect(DeskController.duplicates(pages, current: ids[0]) == [ids[1], ids[3]])
    }

    /// A pinned page or favorite is never closed as a duplicate: the tabs showing its page go, even the one looked at last.
    @Test func aPinnedPageIsNeverClosedAsADuplicate() {
        let pages = [page(ids[0], "a", pinned: true), page(ids[1], "a", used: 5), page(ids[2], "a", pinned: true), page(ids[3], "a", used: 1)]
        #expect(DeskController.duplicates(pages, current: nil) == [ids[1], ids[3]])
        // Being on the pinned page changes nothing.
        #expect(DeskController.duplicates(pages, current: ids[0]) == [ids[1], ids[3]])
        // Two pinned pages showing one page are both kept.
        #expect(DeskController.duplicates([pages[0], pages[2]], current: nil).isEmpty)
    }

    /// The tab you're on is never closed as a duplicate, even beside a pinned page or favorite showing its page: the
    /// window would go to whatever comes forward, not to the page kept. Only the other tabs go.
    @Test func theTabYoureOnStaysBesideAPinnedPage() {
        let pages = [page(ids[0], "a", pinned: true), page(ids[1], "a", used: 5), page(ids[2], "a", used: 9)]
        #expect(DeskController.duplicates(pages, current: ids[1]) == [ids[2]])
        // Beside a favorite alone, nothing goes.
        #expect(DeskController.duplicates([pages[0], pages[1]], current: ids[1]).isEmpty)
    }

    /// Pages with no address yet are never duplicates of each other.
    @Test func pagesWithNoAddressAreNotDuplicates() {
        #expect(DeskController.duplicates([page(ids[0], nil), page(ids[1], nil)], current: nil).isEmpty)
    }

    // MARK: Dragging a tab's card

    /// A tab's card dropped among the pinned pages' and favorites' cards goes to the top of the tabs; after them, before
    /// the tab whose card is in that place (past a split's second page in the list), or at the end.
    @Test func aDroppedTabLandsAmongTheTabs() {
        let (t1, half, t2) = (ids[0], ids[1], ids[2])
        let list = [t1, half, t2]
        func index(_ card: Int) -> Int { DeskController.listIndex(ofCard: card, tabCards: [t1, t2], pinnedCards: 2, list: list) }
        #expect(index(0) == 0)
        #expect(index(1) == 0)
        #expect(index(2) == 0)
        #expect(index(3) == 2)
        #expect(index(4) == 3)
        // With no pinned cards, as before.
        #expect(DeskController.listIndex(ofCard: 1, tabCards: [t1, t2], pinnedCards: 0, list: list) == 2)
    }

    // MARK: A window's open pages

    /// A window with `count` tabs in the first space; the library is restored after.
    @MainActor private func withTabs(_ count: Int, _ body: (TabManager, [Tab], UUID) throws -> Void) rethrows {
        let space = Library.shared.spaces[0].id
        let before = Library.shared.snapshot
        let manager = TabManager(spaceID: space)
        defer { manager.invalidate(); Library.shared.restore(before) }
        let tabs = (0..<count).map { Tab(url: URL(string: "https://example.com/desk/\($0)")!, title: "\($0)", spaceID: space) }
        manager.adopt(tabs, in: space)
        try body(manager, tabs, space)
    }

    /// Open favorites, then open pinned pages, then tabs, as the sidebar lists them. A pinned page closed from the
    /// overview stays pinned, and its card goes with its page.
    @MainActor @Test func everyOpenPageShowsInSidebarOrder() throws {
        try withTabs(3) { manager, tabs, space in
            manager.bookmarkTab(tabs[0], in: space)
            manager.favoriteTab(tabs[1])
            #expect(tabs[1].isFavorite)
            #expect(DeskController.pages(in: space, of: manager).map(\.id) == [tabs[1], tabs[0], tabs[2]].map(\.id))
            let pin = try #require(tabs[0].bookmarkID)
            manager.close(tabs[0])
            #expect(Library.shared.bookmarks(in: space).contains { $0.id == pin })
            #expect(DeskController.pages(in: space, of: manager).map(\.id) == [tabs[1], tabs[2]].map(\.id))
        }
    }

    /// An open favorite shows once, in the group of the space you're in, and moves with you to another space of its
    /// profile.
    @MainActor @Test func anOpenFavoriteShowsInTheSpaceYoureIn() throws {
        try withTabs(1) { manager, tabs, space in
            manager.favoriteTab(tabs[0])
            let other = Library.shared.addSpace(name: "Desk pages", profile: Library.shared.profileID(ofSpace: space)).id
            #expect(DeskController.deskSpace(of: tabs[0], in: manager) == space)
            manager.showSpaceKeepingPage(other)
            #expect(DeskController.deskSpace(of: tabs[0], in: manager) == other)
            #expect(DeskController.pages(in: other, of: manager).map(\.id) == [tabs[0].id])
            #expect(DeskController.pages(in: space, of: manager).isEmpty)
        }
    }
}
