import WebKit

/// A site that changes page in place, without WebKit loading one, shows its load the way Kavoom shows every other:
/// light round the address field (`LoadingGlow`), not the site's own line along the top of the page. YouTube draws a
/// red line there as a search or a video comes in, while WebKit sees no load at all.
///
/// Its own events say when such a change starts and ends (`yt-navigate-start`, `yt-navigate-finish`); they reach
/// Kavoom's world as they bubble up to the window. Its line (`yt-page-navigation-progress`) is hidden. A change never
/// counts longer than 15 s, and leaving the page ends it.
final class InPageLoading: NSObject, WKScriptMessageHandler {
    static let shared = InPageLoading()
    static let messageName = "mnInPageLoad"

    static let script = WKUserScript(source: """
    (() => {
      if (!/(^|\\.)youtube\\.com$/.test(location.hostname)) return;
      const send = (busy) => { try { window.webkit.messageHandlers.\(messageName).postMessage(busy); } catch (e) {} };
      let busy = false, giveUp = 0;
      const set = (on) => {
        clearTimeout(giveUp);
        if (on) giveUp = setTimeout(() => set(false), 15000);
        if (on === busy) return;
        busy = on;
        send(on);
      };
      addEventListener('yt-navigate-start', () => set(true), true);
      addEventListener('yt-navigate-finish', () => set(false), true);
      addEventListener('yt-navigate-error', () => set(false), true);
      addEventListener('pagehide', () => set(false));
      const style = document.createElement('style');
      style.textContent = 'yt-page-navigation-progress { display: none !important; }';
      const put = () => {
        const parent = document.head || document.documentElement;
        if (parent) parent.appendChild(style);
        return !!parent;
      };
      if (!put()) document.addEventListener('DOMContentLoaded', put, { once: true });
    })();
    """, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .defaultClient)

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == Self.messageName, message.frameInfo.isMainFrame, let busy = message.body as? Bool,
              let webView = message.webView as? BrowserWebView, let tab = webView.owner else { return }
        tab.setLoadingInPage(busy)
    }
}
