import AppKit
import Testing
import WebKit
@testable import Kavoom

/// A tab's page coming back from sleep: it shows once it has drawn, where you were on it, not once it has loaded.
@MainActor @Suite(.serialized) struct WakingTests {
    private final class Loading: NSObject, WKNavigationDelegate {
        var done: CheckedContinuation<Void, Never>?
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { done?.resume(); done = nil }
    }

    private func page(height: Int) async -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.preferences.inactiveSchedulingPolicy = .none
        configuration.userContentController.addUserScript(PageState.script)
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
        let loading = Loading()
        webView.navigationDelegate = loading
        await withCheckedContinuation { done in
            loading.done = done
            webView.loadHTMLString("<!doctype html><style>html { scroll-behavior: smooth }</style><div style='height: \(height)px'>Page</div>",
                                   baseURL: URL(string: "https://example.com/"))
        }
        webView.navigationDelegate = nil
        return webView
    }

    private func state(y: Double) throws -> PageState {
        PageState(url: try #require(URL(string: "https://example.com/")), scroll: CGPoint(x: 0, y: y))
    }

    private func scroll(of webView: WKWebView) async throws -> Double? {
        try await webView.evaluateJavaScript("scrollY", in: nil, contentWorld: .defaultClient) as? Double
    }

    private func until(_ what: @MainActor () async throws -> Bool) async throws {
        for _ in 0..<500 {
            if try await what() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(try await what())
    }

    /// At once, even where the page's style scrolls smoothly.
    @Test func aPageThatHasDrawnIsPutWhereYouWere() async throws {
        let webView = await page(height: 5000)
        let placed = try await webView.callAsyncJavaScript(PageState.placer, arguments: state(y: 1200).placeArguments(within: 0.3), in: nil, contentWorld: .defaultClient)
        #expect(placed as? Bool == true)
        #expect(try await scroll(of: webView) == 1200)
    }

    @Test func aPageStillTooShortIsntWaitedFor() async throws {
        let webView = await page(height: 900)
        let began = Date()
        let placed = try await webView.callAsyncJavaScript(PageState.placer, arguments: state(y: 4000).placeArguments(within: 0.3), in: nil, contentWorld: .defaultClient)
        #expect(placed as? Bool == false)
        #expect(Date().timeIntervalSince(began) < 2)
    }

    /// It shows before it has loaded: scrolled elsewhere by then, it isn't pulled back.
    @Test func aPageYouUsedAsItLoadedStaysWhereYouHaveIt() async throws {
        let webView = await page(height: 5000)
        _ = try await webView.callAsyncJavaScript(PageState.restorer, arguments: state(y: 1200).restoreArguments(touched: true), in: nil, contentWorld: .defaultClient)
        #expect(try await scroll(of: webView) == 0)
        _ = try await webView.callAsyncJavaScript(PageState.restorer, arguments: state(y: 1200).restoreArguments(), in: nil, contentWorld: .defaultClient)
        #expect(try await scroll(of: webView) == 1200)
    }

    /// Twice: each time it wakes, not only the first. Its picture stays, for its preview.
    @Test func itShowsOnceItHasDrawnWhereYouWereNotOnceItHasLoaded() async throws {
        let server = try SlowPageServer(first: "<!doctype html><html><body><div style='height: 5000px'>Page</div>\(String(repeating: "<p>Text of the page</p>", count: 100))",
                                        rest: "<p id='rest'>More</p></body></html>", after: 2)
        let url = try await server.start()
        defer { server.stop() }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let tab = Tab(url: url, spaceID: UUID())
        defer { tab.close() }
        func show() throws {
            let holder = try #require(tab.pageHolder)
            holder.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
            window.contentView?.addSubview(holder)
        }
        tab.ensureWebView()
        #expect(!tab.awaitsDrawing)
        try show()
        for _ in 0..<2 {
            try await until { tab.hasLoadedOnce && tab.webView?.isLoading == false }
            let left = try #require(tab.webView)
            try await until {
                _ = try await left.evaluateJavaScript("scrollTo(0, 1200); 0", in: nil, contentWorld: .defaultClient)
                return try await scroll(of: left) == 1200
            }
            tab.suspend(because: "test")
            try await until { tab.webView == nil }
            #expect(tab.pageState?.scroll.y == 1200)

            let back = tab.ensureWebView()
            #expect(tab.isWaking && tab.awaitsDrawing)
            try show()
            try await until { !tab.awaitsDrawing }
            #expect(tab.isWaking && back.isLoading, "shown only once it had loaded")
            #expect(try await scroll(of: back) == 1200)
            try await until { !tab.isWaking }
        }
    }
}
