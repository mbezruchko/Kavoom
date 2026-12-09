import WebKit

/// The bar above the page takes the color at the page's top edge as the page scrolls, as Chrome's and Safari's
/// toolbars do: a dark site header (Amazon's) tints it dark while it's there, and the page's own white once it has gone.
/// WebKit's own sample of that edge (`_sampledPageTopColor`) stays empty for a page laid out as Kavoom lays it out, so
/// the page's script reads it: what's at a few points along the top edge, its background (colors under it blended
/// in), and a color only where most of the points agree and no picture or gradient is in the way. A thin strip along
/// the edge (a progress bar, a hairline) is looked through, to what lies under it. Looked at when the page loads and a
/// few times after, and as it scrolls, at most about twenty times a second.
///
/// Scrolling down from the top, the bar goes straight to the page's own (body) color and stays there while the page
/// goes down; scrolling back up, it follows the top edge, which is where a header coming back shows. At the very top
/// it's what the edge says.
final class TopColor: NSObject, WKScriptMessageHandler {
    static let shared = TopColor()
    static let messageName = "mnTopColor"

    static let script = WKUserScript(source: """
    (() => {
      if (!/^https?:$/.test(location.protocol)) return;
      const send = (color) => { try { window.webkit.messageHandlers.\(messageName).postMessage(color); } catch (e) {} };
      const rgba = (text) => {
        const m = /^rgba?\\(([^)]+)\\)$/.exec(text);
        if (!m) return null;
        const p = m[1].split(/[,\\s/]+/).filter(Boolean).map(Number);
        return p.length >= 3 && p.every((v) => !Number.isNaN(v)) ? { r: p[0], g: p[1], b: p[2], a: p.length > 3 ? p[3] : 1 } : null;
      };
      const over = (top, under) => ({ r: top.r * top.a + under.r * (1 - top.a), g: top.g * top.a + under.g * (1 - top.a), b: top.b * top.a + under.b * (1 - top.a), a: 1 });
      const hex = (c) => '#' + [c.r, c.g, c.b].map((v) => Math.max(0, Math.min(255, Math.round(v))).toString(16).padStart(2, '0')).join('');
      const media = /^(IMG|VIDEO|CANVAS|IFRAME|SVG|PICTURE|OBJECT|EMBED)$/i;
      // A thin strip along the edge, a page's own progress bar or a hairline: not what the bar takes its color from.
      const thin = (el) => {
        if (el.getAttribute && el.getAttribute('role') === 'progressbar') return true;
        const r = el.getBoundingClientRect();
        return r.height <= 8 && r.width > 0;
      };
      const topElement = (x) => {
        for (const el of document.elementsFromPoint(x, 2)) if (!thin(el)) return el;
        return null;
      };
      // What lies at one point of the top edge: its background with whatever is translucent over it, or null where there
      // is a picture, a gradient or no solid color at all.
      const colorAt = (x) => {
        let el = topElement(x);
        if (!el || media.test(el.tagName)) return null;
        const layers = [];
        for (; el && el.nodeType === 1; el = el.parentElement) {
          const style = getComputedStyle(el);
          if (style.backgroundImage && style.backgroundImage !== 'none') return null;
          const c = rgba(style.backgroundColor);
          if (!c || c.a === 0) continue;
          if (c.a >= 0.99) {
            let result = { r: c.r, g: c.g, b: c.b, a: 1 };
            for (let i = layers.length - 1; i >= 0; i--) result = over(layers[i], result);
            return hex(result);
          }
          layers.push(c);
        }
        return null;
      };
      const fractions = [0.1, 0.3, 0.5, 0.7, 0.9];
      const sample = () => {
        const votes = new Map();
        for (const f of fractions) {
          const c = colorAt(Math.max(1, Math.min(innerWidth - 1, Math.floor(innerWidth * f))));
          if (c) votes.set(c, (votes.get(c) || 0) + 1);
        }
        let best = null, count = 0;
        for (const [c, n] of votes) if (n > count) { best = c; count = n; }
        return count >= 3 ? best : null;
      };
      // The page's own color: the body's background, else the root's.
      const bodyColor = () => {
        for (const el of [document.body, document.documentElement]) {
          if (!el) continue;
          const style = getComputedStyle(el);
          if (style.backgroundImage && style.backgroundImage !== 'none') return null;
          const c = rgba(style.backgroundColor);
          if (c && c.a >= 0.99) return hex(c);
        }
        return null;
      };
      // Which way the page went last: 'top' at the very top, 'down', 'up'; 'edge' before it has moved.
      let way = scrollY <= 1 ? 'top' : 'edge', lastY = scrollY;
      let sent, misses = 0, last = 0, timer = 0, queued = false;
      const look = () => {
        queued = false;
        last = performance.now();
        if (document.visibilityState === 'hidden' || !document.documentElement) return;
        const c = way === 'down' ? bodyColor() : sample();
        // No color is said only after it has been missing twice, so a picture passing under the edge doesn't flicker it.
        if (c === null && ++misses < 2) { soon(250); return; }
        if (c !== null) misses = 0;
        if (c !== sent) { sent = c; send(c); }
      };
      const soon = (ms) => { clearTimeout(timer); timer = setTimeout(look, ms); };
      const onScroll = () => {
        const y = scrollY, dy = y - lastY;
        lastY = y;
        if (y <= 1) way = 'top'; else if (dy > 0) way = 'down'; else if (dy < 0) way = 'up';
        if (queued) return;
        queued = true;
        const wait = Math.max(0, 50 - (performance.now() - last));
        wait > 0 ? setTimeout(() => requestAnimationFrame(look), wait) : requestAnimationFrame(look);
        // And once it has come to rest, for what moved in with its last step.
        soon(160);
      };
      addEventListener('scroll', onScroll, { passive: true, capture: true });
      addEventListener('resize', () => soon(100), { passive: true });
      document.addEventListener('visibilitychange', () => soon(50));
      document.addEventListener('DOMContentLoaded', () => { soon(0); soon(400); });
      addEventListener('load', () => { soon(100); setTimeout(look, 1200); });
      document.addEventListener('transitionend', () => soon(60), true);
      document.addEventListener('animationend', () => soon(60), true);
    })();
    """, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .defaultClient)

    /// The color the page's script found at its top edge as "#rrggbb", or nothing where there is none.
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == Self.messageName, message.frameInfo.isMainFrame,
              let webView = message.webView as? BrowserWebView, let tab = webView.owner else { return }
        tab.topColorChanged((message.body as? String).flatMap(Self.color(hex:)))
    }

    static func color(hex text: String) -> NSColor? {
        guard text.count == 7, text.hasPrefix("#"), let value = UInt32(text.dropFirst(), radix: 16) else { return nil }
        return NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255, blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }
}
