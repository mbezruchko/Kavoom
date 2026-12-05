import AppKit

/// The command bar's first row loaded ahead, as Safari's Preload Top Hit: once what you've typed has settled on an
/// address for a moment, its page loads out of sight, drawn in the page card's warm room, and Return shows it as it is.
/// Only for a page that would open in a new tab or the empty tab you typed in (a tab's own history would be lost to a
/// page put in its place), and one at a time, while the bar is open. Until it's opened, nothing it does reaches you
/// (`Tab.isPreloading`). Settings › Privacy › Load pages ahead turns it off with link prefetch (`LinkPrefetch`).
@MainActor
final class TopHitPreload {
    /// How long the first row stays the same, and typing stops, before its page loads.
    static let settle: TimeInterval = 0.3

    /// The address asked for, and the page loading or loaded for it.
    private(set) var requested: URL?
    private(set) var tab: Tab?
    private var pending: DispatchWorkItem?
    /// What `pending` starts, so typing can put it off (`typed`).
    private var due: (url: URL, httpFallback: Bool)?
    private weak var controller: BrowserWindowController?

    /// The first row is now `url` (nil: none worth loading): loads it once it stays a moment, and lets go of a page
    /// for anything else.
    func consider(_ url: URL?, httpFallback: Bool, in controller: BrowserWindowController?) {
        if let url, let requested, Tab.sameAddress(url, requested) { return }
        discard()
        guard let url, let controller else { return }
        requested = url
        due = (url, httpFallback)
        self.controller = controller
        schedule()
    }

    /// A key typed in the bar: a page not started yet waits until typing pauses. The first row often stays the same
    /// as you type on (the completion fills in "youtube.com" from "yo"), and starting its page in between keys held
    /// them up: a new web view's first load hands its process the page scripts and blocking lists on the main thread
    /// (37–140 ms in Debug).
    func typed() {
        guard pending != nil else { return }
        schedule()
    }

    private func schedule() {
        pending?.cancel()
        guard let due else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, let controller = self.controller else { return }
            self.pending = nil
            self.due = nil
            self.start(due.url, httpFallback: due.httpFallback, in: controller)
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.settle, execute: work)
    }

    private func start(_ url: URL, httpFallback: Bool, in controller: BrowserWindowController) {
        let manager = controller.tabManager
        let tab = Tab(url: url, spaceID: manager.currentSpaceID)
        tab.privateStore = manager.privateStore
        tab.firstLoad = Tab.FirstLoad(sender: .you, httpFallback: httpFallback)
        tab.isPreloading = true
        _ = tab.ensureWebView()
        // Muted rather than paused: a page that starts its video as it loads (YouTube) would stay paused once shown.
        tab.setMuted(true)
        tab.setIgnoresEvents(true)
        // Drawn while it waits, so Return shows it at once; where the card can't take it now, it still loads.
        if let holder = tab.pageHolder { _ = controller.root.card.warm(holder) }
        self.tab = tab
        debugLog("preload start \(url.absoluteString)")
    }

    /// The page loaded ahead and the address it was asked for, handed over as the bar opens something (nil: none, or
    /// a file): whoever takes it opens it or closes it. One about to load is let go.
    func handOver() -> (requested: URL, tab: Tab)? {
        defer { discard() }
        guard let requested, let tab, !tab.preloadMissed else { return nil }
        self.tab = nil
        return (requested, tab)
    }

    /// Lets go of the page loaded ahead, and of one about to be.
    func discard() {
        pending?.cancel()
        pending = nil
        due = nil
        requested = nil
        guard let tab else { return }
        self.tab = nil
        tab.close()
        debugLog("preload discarded")
    }
}
