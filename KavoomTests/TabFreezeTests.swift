import AppKit
import Testing
import WebKit
@testable import Kavoom

/// A tab held still out of sight (`Tab.freeze`): out of Kavoom's reach meanwhile, back as the same page, and never brought
/// down by something that still calls on it (WebKit raises an exception on a page it holds still).
@MainActor
struct TabFreezeTests {
    private func loadedTab() async throws -> (Tab, BrowserWebView) {
        let tab = Tab(url: nil, spaceID: UUID())
        let webView = tab.ensureWebView()
        webView.loadHTMLString("<p>held</p><script>window.n = 0; setInterval(() => n++, 50)</script>", baseURL: nil)
        for _ in 0..<100 where !tab.hasLoadedOnce || webView.isLoading { try await Task.sleep(for: .milliseconds(50)) }
        try #require(tab.hasLoadedOnce && !webView.isLoading)
        try #require(webView.canFreeze)
        return (tab, webView)
    }

    @Test func aTabHeldStillHasNoWebViewYetCountsAsLoaded() async throws {
        let (tab, webView) = try await loadedTab()
        tab.freeze()
        try #require(tab.isFrozen)
        #expect(tab.webView == nil)
        #expect(tab.isLoaded)
        #expect(tab.isSuspended)
        // Wanted again, it's the same page, not a new one.
        #expect(tab.ensureWebView() === webView)
        #expect(!tab.isFrozen)
        tab.close()
    }

    @Test func aPageHeldStillKeepsItsHistoryForTheSessionAndUndo() async throws {
        let (tab, webView) = try await loadedTab()
        let before = try #require(tab.interactionStateForSaving)
        tab.freeze()
        try #require(tab.isFrozen)
        // Read without letting it go on: the session and a closed tab's record keep its back and forward pages.
        #expect(tab.interactionStateForSaving == before)
        #expect(tab.isFrozen)
        #expect(tab.ensureWebView() === webView)
        tab.close()
    }

    @Test func aScriptStraightToAPageHeldStillLetsItGoOn() async throws {
        let (tab, webView) = try await loadedTab()
        tab.freeze()
        try #require(tab.isFrozen)
        try await Task.sleep(for: .milliseconds(300))
        let answer = try await webView.evaluateJavaScript("1 + 1")
        #expect(answer as? Int == 2)
        #expect(!tab.isFrozen)
        #expect(tab.webView === webView)
        tab.close()
    }

    @Test func closingOrSleepingAPageHeldStillLetsItGoFirst() async throws {
        let (tab, _) = try await loadedTab()
        tab.freeze()
        try #require(tab.isFrozen)
        try await Task.sleep(for: .milliseconds(200))
        tab.close()
        #expect(!tab.isFrozen)
        #expect(tab.webView == nil)
    }

    @Test func aPageWhoseProcessEndsWhileHeldStillIsLetGoAndComesBackAfresh() async throws {
        let (tab, webView) = try await loadedTab()
        let pid = try #require(EnergyWatch.processID(of: webView))
        tab.freeze()
        try #require(tab.isFrozen)
        try await Task.sleep(for: .milliseconds(200))
        kill(pid, SIGKILL)
        for _ in 0..<60 where tab.isFrozen { try await Task.sleep(for: .milliseconds(50)) }
        // WebKit holds that web view still for good: the tab lets it go, untouched, and comes back as from sleep.
        #expect(!tab.isFrozen)
        #expect(tab.webView == nil)
        #expect(webView.superview == nil)
        #expect(tab.interactionStateForSaving != nil)
        let again = tab.ensureWebView()
        #expect(again !== webView)
        tab.close()
    }

    @Test func aPageInAWindowIsntHeldStill() async throws {
        let (tab, webView) = try await loadedTab()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView?.addSubview(try #require(tab.pageHolder))
        tab.freeze()
        #expect(!tab.isFrozen)
        #expect(tab.webView === webView)
        tab.pageHolder?.removeFromSuperview()
        tab.close()
    }

    /// A page is held a moment after it's asked to be (`BrowserWebView.settle`): one wanted again before that is never held.
    @Test func aPageWantedBeforeItIsHeldGoesOnRunning() async throws {
        let (tab, webView) = try await loadedTab()
        tab.freeze()
        try #require(tab.isFrozen)
        #expect(tab.thaw())
        #expect(tab.webView === webView)
        // Past the moment it would have been held.
        try await Task.sleep(for: .seconds(1.5))
        let before = try #require(try await webView.evaluateJavaScript("window.n") as? Int)
        try await Task.sleep(for: .seconds(1.5))
        let after = try #require(try await webView.evaluateJavaScript("window.n") as? Int)
        #expect(after > before)
        #expect(!tab.isFrozen)
        tab.close()
    }

    // MARK: Standing still on screen, under a swipe

    private func shown(_ tab: Tab) throws -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(try #require(tab.pageHolder))
        return window
    }

    /// What the page has been told of leaving and coming back, and its timer's count.
    private func told(_ webView: BrowserWebView) async throws -> (events: String, count: Int) {
        let answer = try #require(try await webView.evaluateJavaScript("[window.seen, window.n]") as? [Any])
        return (answer[0] as? String ?? "", answer[1] as? Int ?? 0)
    }

    @Test func aPageUnderASwipeIsntPutAwayAndItsTabKeepsIt() async throws {
        let (tab, webView) = try await loadedTab()
        let window = try shown(tab)
        _ = try await webView.evaluateJavaScript("window.seen = ''; for (const e of ['pagehide', 'pageshow', 'freeze']) addEventListener(e, () => seen += e + ' '); 0")
        let still = try #require(tab.standStill())
        #expect(still === webView && webView.standsStill && webView.isHiddenOrHasHiddenAncestor)
        #expect(tab.webView === webView && !tab.isFrozen)
        // One picture to the window server, its own animations stopped with it.
        let layer = try #require(webView.layer)
        #expect(layer.shouldRasterize && layer.speed == 0)
        try await Task.sleep(for: .milliseconds(300))
        // Calls on it are fine, and leave it standing still.
        let before = try await told(webView)
        #expect(webView.standsStill)
        webView.standStill(false)
        #expect(!webView.standsStill && !webView.isHiddenOrHasHiddenAncestor)
        #expect(!layer.shouldRasterize && layer.speed == 1 && layer.timeOffset == 0)
        // Its timers run on (seldom, for a page of the tests' own, never in front).
        var after = try await told(webView)
        for _ in 0..<60 where after.count == before.count {
            try await Task.sleep(for: .milliseconds(50))
            after = try await told(webView)
        }
        #expect(after.count > before.count)
        #expect(after.events == "")
        window.close()
        tab.close()
    }

    @Test func aPageOutOfSightHasNothingToStandStillFor() async throws {
        let (tab, webView) = try await loadedTab()
        #expect(tab.standStill() == nil)
        #expect(!webView.standsStill)
        tab.close()
    }
}
