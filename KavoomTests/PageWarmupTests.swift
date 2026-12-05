import AppKit
import Testing
import WebKit
@testable import Kavoom

/// Pages drawn ahead of the click (`PageWarmer`): where they wait, what lets them go, and which tab closing the one
/// you're in brings forward.
@MainActor
struct PageWarmupTests {
    private var space: UUID { Library.shared.spaces[0].id }

    @Test func theTabSaidToComeForwardIsTheOneClosingBrings() {
        let manager = TabManager(spaceID: space)
        defer { manager.invalidate() }
        let tabs = (0..<5).map { Tab(url: URL(string: "https://example.com/\($0)"), title: "\($0)", spaceID: space) }
        manager.adopt(tabs, in: space)
        for i in [2, 4, 0, 3, 1] { manager.select(tabs[i]) }
        while let current = manager.selectedTab, manager.tabs(in: space).count > 1 {
            let said = manager.tabComingForward(ifClosing: current)
            #expect(said != nil)
            manager.close(current)
            #expect(manager.selectedTab === said)
        }
    }

    @Test func onlyTheTabYoureInBringsAnotherForward() {
        let manager = TabManager(spaceID: space)
        defer { manager.invalidate() }
        let tabs = (0..<3).map { Tab(url: URL(string: "https://example.com/\($0)"), title: "\($0)", spaceID: space) }
        manager.adopt(tabs, in: space)
        manager.select(tabs[1])
        #expect(manager.tabComingForward(ifClosing: tabs[0]) == nil)
    }

    @Test func aPageDrawnAheadWaitsHiddenAtTheCardsSizeUntilShownOrLetGo() throws {
        let card = PageCardView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700))
        let shown = Tab(url: nil, spaceID: UUID())
        card.show(shown.ensureWebView())
        card.layoutSubtreeIfNeeded()
        let next = Tab(url: nil, spaceID: UUID())
        _ = next.ensureWebView()
        let holder = try #require(next.pageHolder)
        #expect(card.warm(holder))
        #expect(holder.superview is PageCardView.WarmRoom)
        #expect(holder.isHiddenOrHasHiddenAncestor)
        #expect(holder.frame == NSRect(x: 0, y: 0, width: 1000, height: 700))
        // Shown, it leaves the room for the card, and letting it go then leaves it there.
        card.show(next.webView)
        #expect(!(holder.superview is PageCardView.WarmRoom))
        #expect(!holder.isHiddenOrHasHiddenAncestor)
        card.cool(holder)
        #expect(holder.superview != nil)
        // The page you're in isn't drawn ahead again, nor one shown somewhere else.
        #expect(!card.warm(holder))
        let elsewhere = Tab(url: nil, spaceID: UUID())
        _ = elsewhere.ensureWebView()
        let other = NSView()
        other.addSubview(try #require(elsewhere.pageHolder))
        #expect(!card.warm(try #require(elsewhere.pageHolder)))
        [shown, next, elsewhere].forEach { $0.close() }
    }

    /// A page drawn ahead, or loaded ahead for the command bar, never takes the keyboard on its own (a page focusing its
    /// own search as it loads had WebKit make it first responder, and typing left the bar); shown, it does.
    @Test func aPageOutOfSightNeverTakesTheKeyboard() throws {
        let card = PageCardView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700))
        let shown = Tab(url: nil, spaceID: UUID())
        card.show(shown.ensureWebView())
        let ahead = Tab(url: nil, spaceID: UUID())
        let page = ahead.ensureWebView()
        #expect(card.warm(try #require(ahead.pageHolder)))
        #expect(BrowserWindow.isOutOfSight(page))
        #expect(!BrowserWindow.isOutOfSight(try #require(shown.webView)))
        card.show(page)
        #expect(!BrowserWindow.isOutOfSight(page))
        // Loaded ahead for the command bar's first row: out of sight wherever it is, until it's opened.
        let preload = Tab(url: nil, spaceID: UUID())
        preload.isPreloading = true
        let preloaded = preload.ensureWebView()
        #expect(BrowserWindow.isOutOfSight(preloaded))
        preload.preloadOpened()
        #expect(!BrowserWindow.isOutOfSight(preloaded))
        [shown, ahead, preload].forEach { $0.close() }
    }

    @Test func thePageLeftGoesWhenOneDrawnAheadTakesItsPlace() throws {
        let card = PageCardView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700))
        let first = Tab(url: nil, spaceID: UUID())
        let second = Tab(url: nil, spaceID: UUID())
        card.show(first.ensureWebView())
        card.layoutSubtreeIfNeeded()
        _ = second.ensureWebView()
        let firstHolder = try #require(first.pageHolder)
        let secondHolder = try #require(second.pageHolder)
        // Drawn already, the page comes in at once, and nothing waits under it: left there, the page you were on
        // showed round a page with a size of its own and on a space left empty, and its tab, chosen again, stayed
        // under the page left.
        #expect(card.warm(secondHolder))
        card.show(second.webView)
        #expect(secondHolder.superview != nil && !(secondHolder.superview is PageCardView.WarmRoom))
        #expect(firstHolder.superview == nil)
        // Back the other way, the same.
        #expect(card.warm(firstHolder))
        card.show(first.webView)
        #expect(firstHolder.superview != nil && !(firstHolder.superview is PageCardView.WarmRoom))
        #expect(secondHolder.superview == nil)
        // No page: none left in the card.
        card.show(nil)
        #expect(firstHolder.superview == nil)
        [first, second].forEach { $0.close() }
    }

    @Test func theTabKeptStaysDrawnAheadUntilAnotherIsKept() async throws {
        let card = PageCardView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700))
        let warmer = PageWarmer(card: card)
        let tabs = (0..<5).map { _ in Tab(url: nil, spaceID: UUID()) }
        tabs.forEach { _ = $0.ensureWebView() }
        warmer.keep(tabs[0])
        try await Task.sleep(for: .milliseconds(50))
        #expect(tabs[0].pageHolder?.superview is PageCardView.WarmRoom)
        // Letting go of it as a row's pointer leaves does nothing, and three more drawn ahead never push it out.
        warmer.letGo(tabs[0])
        tabs.dropFirst().forEach { warmer.warm($0) }
        #expect(tabs[0].pageHolder?.superview is PageCardView.WarmRoom)
        #expect(tabs[1].pageHolder?.superview == nil)
        #expect(warmer.debugWarm.count == 4)
        // Another kept: the first is let go, after the usual moment.
        warmer.keep(tabs[4])
        #expect(warmer.kept === tabs[4])
        warmer.letGoAll()
        #expect(warmer.kept == nil)
        tabs.forEach { $0.close() }
    }

    /// A tab whose chat is open beside its page and not beside the page now (or the other way round) is drawn ahead
    /// at the width it'll show at, not the card's: drawn at the card's, it came in laid out for that and was laid out
    /// again as it showed (the page you'd just left, kept drawn ahead in a space without the chat).
    @Test func aTabIsDrawnAheadAtItsOwnSizeWhenItHasOne() {
        let card = PageCardView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700))
        let warmer = PageWarmer(card: card)
        let narrow = Tab(url: nil, spaceID: UUID()), plain = Tab(url: nil, spaceID: UUID())
        [narrow, plain].forEach { _ = $0.ensureWebView() }
        warmer.size = { $0 === narrow ? NSSize(width: 612, height: 700) : nil }
        warmer.warm(narrow)
        warmer.warm(plain)
        #expect(narrow.pageHolder?.frame.size == NSSize(width: 612, height: 700))
        #expect(plain.pageHolder?.frame.width == 1000)
        warmer.letGoAll()
        [narrow, plain].forEach { $0.close() }
    }

    @Test func atMostThreeAreDrawnAheadTheOldestLetGoFirst() {
        let card = PageCardView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700))
        let warmer = PageWarmer(card: card)
        let tabs = (0..<4).map { _ in Tab(url: nil, spaceID: UUID()) }
        tabs.forEach { _ = $0.ensureWebView() }
        tabs.forEach { warmer.warm($0) }
        #expect(warmer.debugWarm.map(\.id) == tabs.dropFirst().map(\.id))
        #expect(tabs[0].pageHolder?.superview == nil)
        warmer.letGoAll()
        #expect(warmer.debugWarm.isEmpty)
        #expect(tabs.allSatisfy { $0.pageHolder?.superview == nil })
        tabs.forEach { $0.close() }
    }
}
