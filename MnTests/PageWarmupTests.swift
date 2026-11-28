import AppKit
import Testing
import WebKit
@testable import Mn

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

    @Test func atMostThreeAreDrawnAheadTheOldestLetGoFirst() {
        let card = PageCardView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700))
        let warmer = PageWarmer(card: card)
        let tabs = (0..<4).map { _ in Tab(url: nil, spaceID: UUID()) }
        tabs.forEach { _ = $0.ensureWebView() }
        tabs.forEach(warmer.warm)
        #expect(warmer.debugWarm.map(\.id) == tabs.dropFirst().map(\.id))
        #expect(tabs[0].pageHolder?.superview == nil)
        warmer.letGoAll()
        #expect(warmer.debugWarm.isEmpty)
        #expect(tabs.allSatisfy { $0.pageHolder?.superview == nil })
        tabs.forEach { $0.close() }
    }
}
