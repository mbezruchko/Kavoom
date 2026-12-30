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

    /// A card in a window on screen, behind everything, with `count` tabs' pages at its size, the first one's
    /// shown and drawn: one that hasn't drawn yet has nothing for the next to come in over.
    private func cardWithPages(_ count: Int) async throws -> (window: NSWindow, card: PageCardView, tabs: [Tab], holders: [PageHolder]) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let card = PageCardView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        window.contentView = card
        window.orderBack(nil)
        let tabs = (0..<count).map { Tab(url: URL(string: "about:blank#\($0)"), spaceID: UUID()) }
        tabs.forEach { _ = $0.ensureWebView() }
        card.show(tabs[0].webView)
        card.layoutSubtreeIfNeeded()
        let holders = try tabs.map { try #require($0.pageHolder) }
        for _ in 0..<250 where holders[0].alphaValue < 1 { try await Task.sleep(for: .milliseconds(20)) }
        return (window, card, tabs, holders)
    }
    private func choose(_ tab: Tab, in card: PageCardView) {
        card.comesSoftly = true
        card.show(tab.webView)
        card.comesSoftly = false
    }
    /// Until no page is coming in any more, five seconds at most.
    private func settled(_ card: PageCardView) async throws {
        for _ in 0..<250 where card.isChangingTabs { try await Task.sleep(for: .milliseconds(20)) }
        #expect(!card.isChangingTabs)
    }

    /// Another tab's page comes in over the one you were on, which stays whole under it till then and goes after.
    @Test func anotherTabsPageComesInOverTheOneYouWereOn() async throws {
        let (window, card, tabs, holders) = try await cardWithPages(2)
        defer { tabs.forEach { $0.close() }; window.close() }
        #expect(card.warm(holders[1]))
        #expect(window.makeFirstResponder(tabs[0].webView))
        choose(tabs[1], in: card)
        let clip = try #require(holders[1].superview)
        #expect(holders[0].superview === clip)
        #expect(try #require(clip.subviews.firstIndex(of: holders[0])) < #require(clip.subviews.firstIndex(of: holders[1])))
        #expect(card.isChangingTabs)
        // Nothing typed from here on goes to the page you left, which has the keyboard no longer.
        #expect(!((window.firstResponder as? NSView)?.isDescendant(of: holders[0]) ?? false))
        // The page you came to takes it while it's still coming in, and has it after.
        #expect(window.makeFirstResponder(tabs[1].webView))
        // What would take the page you left out of the card waits until it's gone.
        var taken: Bool?
        card.afterSwitch { taken = holders[0].superview == nil }
        // Said again meanwhile (the split's partner changed, the sidebar was laid out), it goes on coming.
        card.show(tabs[1].webView)
        #expect(holders[0].superview === clip)
        try await settled(card)
        #expect(holders[0].superview == nil)
        #expect(holders[0].autoresizingMask == [.width, .height])
        #expect(holders[1].superview === clip && holders[1].alphaValue == 1)
        #expect((window.firstResponder as? NSView)?.isDescendant(of: holders[1]) == true)
        try await Task.sleep(for: .milliseconds(50))
        #expect(taken == true)
    }

    /// Chosen while the page you're on scrolls, it comes in as softly: WebKit's scrolling has Core Animation commit before
    /// AppKit has put the page's layer in the card, and a fade on a layer in no tree was thrown away there, a cut.
    @Test func anotherTabsPageComesInSoftlyWhateverCommitsMeanwhile() async throws {
        let (window, card, tabs, holders) = try await cardWithPages(3)
        defer { tabs.forEach { $0.close() }; window.close() }
        for i in [1, 2] {
            #expect(card.warm(holders[i]))
            try await Task.sleep(for: .milliseconds(200))
            choose(tabs[i], in: card)
            let layer = try #require(holders[i].layer), clip = try #require(holders[i].superview)
            #expect(layer.superlayer === clip.layer)
            CATransaction.flush()
            // Nor is it there whole for a frame before the fade starts.
            #expect(try #require(layer.presentation()).opacity < 0.9)
            #expect(layer.animationKeys()?.isEmpty == false)
            #expect(card.isChangingTabs)
            try await settled(card)
        }
    }

    /// Back to the tab you came from before the other's page has covered it: it's the one shown, and stays.
    @Test func backBeforeItHasComeInThePageYouWereOnStays() async throws {
        let (window, card, tabs, holders) = try await cardWithPages(2)
        defer { tabs.forEach { $0.close() }; window.close() }
        #expect(card.warm(holders[1]))
        choose(tabs[1], in: card)
        try await Task.sleep(for: .milliseconds(60))
        choose(tabs[0], in: card)
        let clip = try #require(holders[0].superview)
        #expect(try #require(clip.subviews.firstIndex(of: holders[0])) > clip.subviews.firstIndex(of: holders[1]) ?? -1)
        try await settled(card)
        // Past the end of the first one's coming too, whose leftovers it was.
        try await Task.sleep(for: .milliseconds(400))
        #expect(holders[0].superview === clip && holders[0].alphaValue == 1)
        #expect(holders[1].superview == nil)
    }

    /// Chosen again while it was still coming in under another: it comes in anew, softly, and the end of its first time
    /// doesn't cut it short.
    @Test func chosenAgainOnItsWayInItStillComesSoftly() async throws {
        let (window, card, tabs, holders) = try await cardWithPages(3)
        defer { tabs.forEach { $0.close() }; window.close() }
        #expect(card.warm(holders[1]) && card.warm(holders[2]))
        choose(tabs[1], in: card)
        try await Task.sleep(for: .milliseconds(16))
        choose(tabs[2], in: card)
        try await Task.sleep(for: .milliseconds(16))
        choose(tabs[1], in: card)
        let began = ContinuousClock.now
        try await Task.sleep(for: .milliseconds(40))
        // Not on a machine so busy that it has had the time to come in.
        if ContinuousClock.now - began < .milliseconds(100) { #expect(card.isChangingTabs) }
        try await settled(card)
        #expect(holders[1].superview?.subviews.filter { $0 is PageHolder } == [holders[1]])
    }

    /// Tab after tab, faster than any page comes in, drawn ahead or not: the last is the one page left on the card.
    @Test func tabAfterTabOnlyTheLastPageIsLeft() async throws {
        let (window, card, tabs, holders) = try await cardWithPages(6)
        defer { tabs.forEach { $0.close() }; window.close() }
        #expect(card.warm(holders[1]) && card.warm(holders[3]))
        for i in [1, 2, 3, 4, 5, 3, 0, 4] {
            choose(tabs[i], in: card)
            try await Task.sleep(for: .milliseconds(25))
        }
        try await settled(card)
        try await Task.sleep(for: .milliseconds(400))
        let clip = try #require(holders[4].superview)
        #expect(clip.subviews.filter { $0 is PageHolder } == [holders[4]])
        #expect(holders[4].alphaValue == 1)
        for (i, holder) in holders.enumerated() where i != 4 {
            #expect(holder.superview !== clip && holder.alphaValue == 1)
        }
        // A cut in the middle of one (a space's page, a split) leaves nothing behind either.
        choose(tabs[2], in: card)
        card.show(tabs[5].webView)
        try await settled(card)
        try await Task.sleep(for: .milliseconds(1200))
        #expect(clip.subviews.filter { $0 is PageHolder } == [holders[5]])
        #expect(holders[5].alphaValue == 1)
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
