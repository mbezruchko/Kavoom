import Foundation
import QuartzCore

/// A link's page loaded ahead once you mean to open it, drawn out of sight, and shown at once on the click, as the
/// command bar's first row is (`TopHitPreload`): as the new tab a link that opens one asks for, or in this tab's place
/// for one that goes there (`Tab.adoptPreloaded`). Meaning to is the pointer coming to rest on the link, or a press on
/// it beginning (`WebKitSetup.linkHover`): passing over links, or a page scrolling under the pointer, loads nothing.
/// One at a time, kept while the pointer passes over others, and a moment after it has left the link, for a click
/// that may still come.
///
/// Its scripts run as it loads, with the site's cookies, so only a link to the same site, to a page that can't act: no
/// query beyond a page's language and campaign tags (`vote?id=…&how=up&auth=…` votes), nothing in its path that sounds
/// like an action. Until it's shown, nothing it does reaches you (`Tab.isPreloading`). Settings › Privacy › Load pages
/// ahead turns it off with the rest.
@MainActor
enum LinkPreload {
    /// How long a page loaded ahead waits once the pointer has left its link.
    static let linger: TimeInterval = 10

    private final class Slot {
        let requested: URL
        weak var from: Tab?
        let newTab: Bool
        var tab: Tab?
        var expiry: DispatchWorkItem?
        init(requested: URL, from: Tab, newTab: Bool) {
            self.requested = requested
            self.from = from
            self.newTab = newTab
        }
    }
    private static var slot: Slot?
    /// The link a page loads ahead for once the spaces rest (`intended`).
    private static var waiting: (url: URL, from: Tab?, work: DispatchWorkItem)?
    #if DEBUG
    /// When the last page loaded ahead was taken for a click, to time how soon it shows.
    static var debugTakenAt: CFTimeInterval = 0
    #endif

    /// The pointer is on a link to `url` in `source`'s page (nil: on none). Back on the link of the page loaded
    /// ahead, it stays; anywhere else, it waits a moment for the click.
    static func hovered(_ url: URL?, from source: Tab) {
        // Off the link a page waiting for the spaces to rest was for: it isn't loaded after all.
        if let waiting, waiting.from === source, url.map({ !Tab.sameAddress(waiting.url, $0) }) ?? true {
            waiting.work.cancel()
            self.waiting = nil
        }
        guard let slot, slot.from === source else { return }
        if let url, Tab.sameAddress(slot.requested, url) {
            slot.expiry?.cancel()
            slot.expiry = nil
        } else if slot.expiry == nil {
            expire(after: linger)
        }
    }

    /// You mean to open the link to `url` in `source`'s page (the pointer came to rest on it, or `pressed` it): its
    /// page loads ahead, in place of any other. The link's `target` says where it opens, its `rel` what the page says
    /// of it. In Low Power Mode, or with the Mac running hot, only a press does (`waitsForAPress`).
    static func intended(_ url: URL, target: String, rel: String = "", pressed: Bool = false, from source: Tab) {
        let info = ProcessInfo.processInfo
        guard pressed || !waitsForAPress(lowPower: info.isLowPowerModeEnabled, thermal: info.thermalState) else { return }
        waiting?.work.cancel()
        waiting = nil
        // A page a switch has just brought, under a pointer that hasn't moved, finds it resting on a link: the page
        // loaded ahead (a web view made and loading, some 50 ms of the main thread) waits for the switch to land and
        // the spaces to rest, the pointer still on that link.
        if !pressed, let controller = source.host as? BrowserWindowController, !controller.spacesRest {
            let work = DispatchWorkItem { [weak source] in
                waiting = nil
                guard let source else { return }
                intended(url, target: target, rel: rel, from: source)
            }
            waiting = (url, source, work)
            controller.whenSpacesRest { [weak work] in if let work, !work.isCancelled { work.perform() } }
            return
        }
        if let slot, slot.from === source, Tab.sameAddress(slot.requested, url) {
            slot.expiry?.cancel()
            slot.expiry = nil
            return
        }
        let rels = Set(rel.lowercased().split(separator: " ").map(String.init))
        // A link the page says not to follow (Hacker News marks its votes so), or one that keeps its opener.
        guard LinkPrefetch.isOn, !source.isPrivate, !rels.contains("nofollow"), let newTab = opensNewTab(target),
              !(newTab && rels.contains("opener")), let controller = source.host as? BrowserWindowController,
              newTab || source.takesPagesLoadedAhead, loadsAhead(url, from: source.url) else { return }
        discard()
        let fresh = Slot(requested: url, from: source, newTab: newTab)
        slot = fresh
        fresh.tab = start(url, from: source, in: controller)
    }

    /// The page loaded ahead for a click on a link to `url` in `source`, as a new tab or in its place, handed over to
    /// be shown; nil when there's none for it (or it turned out to be a file, or asked for something).
    static func take(_ url: URL, from source: Tab, newTab: Bool) -> Tab? {
        guard let slot, slot.from === source, slot.newTab == newTab, Tab.sameAddress(slot.requested, url),
              let tab = slot.tab, tab.preloadUsable else { return nil }
        slot.tab = nil
        discard()
        #if DEBUG
        debugTakenAt = CACurrentMediaTime()
        #endif
        debugLog("link preload taken \(url.absoluteString) newTab=\(newTab)")
        return tab
    }

    /// Lets go of the page loaded ahead from `source` (any, when nil), and of one about to be.
    static func discard(from source: Tab? = nil) {
        if let waiting, source == nil || waiting.from === source || waiting.from == nil {
            waiting.work.cancel()
            self.waiting = nil
        }
        guard let current = slot, source == nil || current.from === source || current.from == nil else { return }
        slot = nil
        current.expiry?.cancel()
        if let tab = current.tab {
            current.tab = nil
            tab.close()
            debugLog("link preload discarded")
        }
    }

    private static func expire(after delay: TimeInterval) {
        guard let current = slot else { return }
        let work = DispatchWorkItem { if slot === current { discard() } }
        current.expiry = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private static func start(_ url: URL, from source: Tab, in controller: BrowserWindowController) -> Tab {
        let tab = Tab(url: url, spaceID: source.spaceID)
        tab.privateStore = source.privateStore
        tab.firstLoad = Tab.FirstLoad(sender: .page)
        tab.isPreloading = true
        _ = tab.ensureWebView()
        tab.watchFirstDrawing()
        tab.setIgnoresEvents(true)
        tab.setMuted(true)
        if let holder = tab.pageHolder { _ = controller.root.card.warm(holder) }
        debugLog("link preload start \(url.absoluteString) ignoresEvents=\((tab.webView?.value(forKey: "_ignoresAllEvents") as? Bool).map(String.init) ?? "?")")
        return tab
    }

    /// Whether only a press loads a page ahead, not the pointer resting: in Low Power Mode, or with the Mac running hot,
    /// a page loaded and drawn on a guess costs more than the moment it saves.
    nonisolated static func waitsForAPress(lowPower: Bool, thermal: ProcessInfo.ThermalState) -> Bool {
        lowPower || thermal == .serious || thermal == .critical
    }

    /// Where a link with this `target` opens: a new tab (true), the page's own tab (false), or a named window or
    /// frame (nil), which isn't loaded ahead.
    nonisolated static func opensNewTab(_ target: String) -> Bool? {
        switch target.lowercased() {
        case "", "_self", "_top", "_parent": false
        case "_blank": true
        default: nil
        }
    }

    /// Whether the page a link to `url` on `page` goes to is loaded ahead: a web address on the same site, not this
    /// page again, with no query but a page's language and campaign tags, and nothing in its path that sounds like an
    /// action.
    nonisolated static func loadsAhead(_ url: URL, from page: URL?) -> Bool {
        guard let page, let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme), scheme == page.scheme?.lowercased(),
              let site = Tab.site(of: url), site == Tab.site(of: page) else { return false }
        if url.host()?.lowercased() == page.host()?.lowercased(), url.path() == page.path(), url.query() == page.query() { return false }
        let path = url.path().lowercased()
        guard !LinkPrefetch.doesSomething.contains(where: { path.contains($0) }) else { return false }
        // Words of the path, as a shop puts them (`/cart/123:1`, `/products/add-to-cart`, `/like`).
        let words = path.split(whereSeparator: { !$0.isLetter }).map(String.init)
        guard !words.contains(where: actions.contains) else { return false }
        let names = (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { $0.name.lowercased() }
        return names.allSatisfy { harmless.contains($0) || $0.hasPrefix("utm_") }
    }

    /// Path words of links that act on a visit.
    private nonisolated static let actions: Set<String> = ["cart", "checkout", "basket", "buy", "add", "order", "pay", "purchase",
                                                           "like", "follow", "vote", "subscribe", "join", "claim", "redeem"]

    /// Query names that only say how to show a page or where its link came from.
    private nonisolated static let harmless: Set<String> = ["hl", "gl", "ceid", "lang", "locale", "ref", "ref_src", "fbclid", "gclid",
                                                            "mc_cid", "mc_eid", "igshid", "si"]
}
