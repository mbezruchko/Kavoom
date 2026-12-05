import Foundation
import WebKit

/// Pages fetched ahead of the click, as Chrome's Preload pages: once the pointer has rested on a link to the same site
/// for a moment, WebKit fetches the page it goes to (Speculation Rules prefetch: the document alone, none of its
/// scripts run, asked for with `Sec-Purpose: prefetch`), and the click lands on it with nothing to wait for from the
/// server (it comes with the site's cookies, and what it sets sticks, so nothing that acts on a GET is fetched). Links
/// to other sites are left alone: fetching them would tell those sites what you're about to read.
@MainActor
enum LinkPrefetch {
    /// Settings › Privacy › Load pages ahead: on unless turned off. New pages take a change; open ones, on reload.
    static var isOn: Bool {
        get { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
    private static let key = "LoadsPagesAhead"

    /// WebKit's switch for it, off in WebKit by default (a Preview feature).
    nonisolated static let flag = "SpeculationRulesPrefetchEnabled"
    /// How long the pointer rests on a link before its page is fetched: well under the time it takes to click it, long
    /// enough that sweeping across a page fetches nothing.
    static let rest: TimeInterval = 0.1
    /// Pages fetched ahead from one page, at most.
    static let perPage = 12

    /// Whether the page `url` goes to is fetched ahead from `page`: a web address on the same site, not this page
    /// again, with no query (where sites put what a link does: Hacker News votes with `vote?id=…&how=up`), and nothing
    /// in its path that sounds like it does something (signing out, unsubscribing, deleting).
    nonisolated static func fetches(_ url: URL, from page: URL?) -> Bool {
        guard let page, let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme), scheme == page.scheme?.lowercased(),
              url.query() == nil, let site = Tab.site(of: url), site == Tab.site(of: page) else { return false }
        if url.host()?.lowercased() == page.host()?.lowercased(), url.path() == page.path() { return false }
        let path = url.path().lowercased()
        return !doesSomething.contains { path.contains($0) }
    }
    nonisolated static let doesSomething = ["logout", "log-out", "log_out", "signout", "sign-out", "sign_out", "logoff",
                                                    "unsubscribe", "delete", "remove", "destroy", "cancel"]

    /// The link the pointer rests on now; one pointer, so one at a time.
    private static var pending: DispatchWorkItem?

    /// The pointer moved onto a link in `webView`'s page at `page`, or off any (nil).
    static func hovered(_ url: URL?, on page: URL?, in webView: WKWebView?) {
        pending?.cancel()
        pending = nil
        guard isOn, let url, let webView, fetches(url, from: page) else { return }
        let work = DispatchWorkItem { [weak webView] in
            guard let webView, webView.url == page else { return }
            // Without a user gesture: the rule lands in the page's own document, where its code sees it come.
            webView.runOwnScript(addRule, asFunction: true, arguments: ["url": url.absoluteString, "limit": perPage])
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + rest, execute: work)
    }

    /// Asks WebKit to fetch `url` ahead, once for each page, from Kavoom's own world.
    private static let addRule = """
    const done = (globalThis.__mnPrefetched ??= new Set());
    if (done.has(url) || done.size >= limit) return false;
    done.add(url);
    const rule = document.createElement('script');
    rule.type = 'speculationrules';
    rule.textContent = JSON.stringify({ prefetch: [{ source: 'list', urls: [url] }] });
    (document.head || document.documentElement).append(rule);
    return true;
    """
}
