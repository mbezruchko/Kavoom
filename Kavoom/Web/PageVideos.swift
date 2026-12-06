import Foundation
import WebKit

/// Every frame says which videos it has and how they're playing, in Kavoom's own script world (the page can't see
/// it): as a video starts, stops or changes size, and as the page scrolls while one plays. A page with no video never
/// says anything. While its tab is in the mini player, the frame with its video reports four times a second, so the
/// card follows the video and its time. The mini player plays, pauses, seeks, sets the volume and repeats through the
/// same script.
final class PageVideos: NSObject, WKScriptMessageHandler {
    static let shared = PageVideos()
    static let messageName = "mnVideo"

    static let script = WKUserScript(source: """
    (() => {
      if (window.__mnVideos) return;
      const id = Math.random().toString(36).slice(2);
      const main = window === window.top;
      const post = (m) => { try { window.webkit.messageHandlers.\(messageName).postMessage(m); } catch (e) {} };
      let list = [], last = '[]', timer = 0, ticking = 0, saved = null;
      // The videos you started or changed the sound of yourself: one that plays or changes volume within a second of
      // your own press or key on the page. A press on a link goes somewhere rather than plays, so it doesn't count:
      // a card's preview playing under the pointer as you click through to its page isn't one you started.
      const started = new WeakSet();
      let pressed = -Infinity;
      const press = (e) => {
        if (!e.isTrusted) return;
        const t = e.target;
        if (t && t.closest && t.closest('a[href]')) return;
        pressed = performance.now();
      };
      addEventListener('pointerdown', press, true);
      addEventListener('keydown', press, true);
      const engage = (e) => { if (e.target && e.target.tagName === 'VIDEO' && performance.now() - pressed < 1000) started.add(e.target); };
      const describe = () => {
        list = Array.from(document.querySelectorAll('video')).slice(0, 12);
        return list.map((v, i) => {
          const r = v.getBoundingClientRect();
          return { i, x: r.left, y: r.top, w: r.width, h: r.height, vw: v.videoWidth, vh: v.videoHeight,
                   playing: !v.paused && !v.ended && v.readyState >= 2, ended: v.ended, muted: v.muted || v.volume === 0, vol: v.volume,
                   loop: v.loop, autoplay: v.autoplay, controls: v.controls, user: started.has(v), link: !!v.closest('a[href]'), nopip: !!v.disablePictureInPicture, fit: getComputedStyle(v).objectFit || 'contain',
                   t: v.currentTime || 0, d: isFinite(v.duration) ? v.duration : -1 };
        });
      };
      const report = (always) => {
        const videos = describe();
        const pip = !!document.pictureInPictureElement || list.some((v) => v.webkitPresentationMode === 'picture-in-picture');
        const fs = !!(document.fullscreenElement || document.webkitFullscreenElement);
        // Nothing to say on a page with no video, however it resizes.
        const key = videos.length === 0 && !pip && !fs ? '[]'
          : JSON.stringify(videos.map((v) => [v.x | 0, v.y | 0, v.w | 0, v.h | 0, v.vw, v.vh, v.playing, v.ended, v.muted, v.user])) + pip + fs + innerWidth + 'x' + innerHeight;
        if (!always && key === last) return;
        last = key;
        post({ id, main, vw: innerWidth, vh: innerHeight, videos, pip, fs });
      };
      const soon = () => { if (!timer) timer = setTimeout(() => { timer = 0; report(false); }, 150); };
      document.addEventListener('play', engage, true);
      document.addEventListener('volumechange', engage, true);
      for (const kind of ['play', 'playing', 'pause', 'ended', 'emptied', 'loadedmetadata', 'resize', 'volumechange',
                          'enterpictureinpicture', 'leavepictureinpicture', 'webkitpresentationmodechanged']) {
        document.addEventListener(kind, soon, true);
      }
      addEventListener('scroll', () => { if (list.some((v) => !v.paused)) soon(); }, { capture: true, passive: true });
      addEventListener('resize', soon);
      document.addEventListener('fullscreenchange', soon);
      document.addEventListener('webkitfullscreenchange', soon);
      addEventListener('pagehide', () => { last = '[]'; post({ id, main, vw: innerWidth, vh: innerHeight, videos: [], gone: true }); });
      const finite = (v) => v && isFinite(v.duration);
      const atEnd = (v) => finite(v) && v.duration > 0 && v.currentTime >= v.duration - 0.1;
      const mark = 'data-mn-mini';
      const css = `[${mark}="player"] :not([${mark}]), [${mark}="over"], [${mark}="over"] * { visibility: hidden !important; }
        [${mark}]::before, [${mark}]::after { visibility: hidden !important; }
        [${mark}="path"], [${mark}="player"] { background: #000 !important; color: transparent !important; border-color: transparent !important;
          box-shadow: none !important; outline: none !important; text-shadow: none !important; scrollbar-width: none !important; }
        [${mark}="video"]::-webkit-media-controls { display: none !important; }`;
      let isolated = null;
      // The style, put in the page the first time a video goes into the mini player and left there, matching nothing
      // until something is marked: adding or taking away a style sheet has the whole page styled again (YouTube took
      // a fifth of a second coming back), where marks restyle only what they're on.
      let sheet = null;
      const styled = () => {
        if (!sheet) {
          sheet = document.createElement('style');
          sheet.setAttribute(mark, 'style');
          sheet.textContent = css;
        }
        if (!sheet.isConnected) document.documentElement.appendChild(sheet);
      };
      const unisolate = () => {
        if (!isolated) return false;
        for (const [e, before] of isolated.marked) { if (before === null) e.removeAttribute(mark); else e.setAttribute(mark, before); }
        // Restores the controls attribute in its original position, reinserting the attributes after it.
        const c = isolated.controls;
        if (c && !c.attr.ownerElement && !c.target.hasAttribute('controls')) {
          c.target.setAttributeNode(c.attr);
          for (const a of c.after) if (a.ownerElement === c.target) { c.target.removeAttributeNode(a); c.target.setAttributeNode(a); }
        }
        isolated = null;
        return true;
      };
      const alone = (target) => {
        if (!target) return false;
        // Still alone where it was: nothing to do. Moved (a player laid out again elsewhere), it's done afresh.
        let whole = isolated && isolated.target === target && target.getAttribute(mark) === 'video'
          && isolated.player.getAttribute(mark) === 'player' && isolated.player.isConnected;
        for (let e = target.parentElement; whole && e && e !== isolated.player; e = e.parentElement) whole = e.getAttribute(mark) === 'path';
        if (whole && target.isConnected) return true;
        unisolate();
        const marked = [];
        // Native controls would show over the card when paused, and no style reaches WebKit's newer ones, so they're
        // off while in the card (#230). Not when a src follows them, since restoring that would reload the video.
        let controls = null;
        const attr = target.localName === 'video' ? target.getAttributeNode('controls') : null;
        if (attr) {
          const all = Array.from(target.attributes);
          const after = all.slice(all.indexOf(attr) + 1);
          if (!after.some((a) => a.name === 'src')) { controls = { target, attr, after }; target.removeAttributeNode(attr); }
        }
        const put = (e, value) => { marked.push([e, e.getAttribute(mark)]); e.setAttribute(mark, value); };
        styled();
        // The player: the video's outermost box not much bigger than the video. Everything in it but the video's own
        // line is invisible, whatever comes into it later too (its controls, captions, end cards); outside it, only
        // what lies over the video. The page around is left as it is, so it needn't be drawn again coming back:
        // hiding all of it had a heavy page (YouTube) take a third of a second to come back.
        const box = target.getBoundingClientRect();
        const area = Math.max(1, box.width * box.height);
        let player = target.parentElement || target;
        for (let e = player.parentElement; e && e !== document.body && e !== document.documentElement; e = e.parentElement) {
          const r = e.getBoundingClientRect();
          if (r.width * r.height > area * 2) break;
          player = e;
        }
        put(target, 'video');
        for (let e = target.parentElement; e && e !== player; e = e.parentElement) put(e, 'path');
        if (player !== target) put(player, 'player');
        const over = (r) => r.width > 0 && r.height > 0 && r.left < box.right && r.right > box.left && r.top < box.bottom && r.bottom > box.top;
        const hidden = new Set();
        for (const e of document.body ? document.body.querySelectorAll('*') : []) {
          if (hidden.has(e.parentElement)) { hidden.add(e); continue; }
          if (e === player || player.contains(e) || e.contains(player)) continue;
          if (over(e.getBoundingClientRect())) { put(e, 'over'); hidden.add(e); }
        }
        isolated = { target, player, marked, controls };
        return true;
      };
      window.__mnVideos = {
        report: () => { report(true); return true; },
        watch: (on) => { clearInterval(ticking); ticking = on ? setInterval(() => report(true), 250) : 0; if (on) report(true); return true; },
        toggle: (i) => {
          const v = list[i];
          if (!v) return null;
          if (v.paused || v.ended) {
            // From its very end, it starts over. With loop on it never counts as ended, so play() alone would stay there.
            if (atEnd(v)) v.currentTime = 0;
            v.play().catch(() => {});
          } else {
            v.pause();
          }
          return true;
        },
        pause: (i) => { if (list[i]) list[i].pause(); return true; },
        seek: (i, by) => { const v = list[i]; if (finite(v)) v.currentTime = Math.max(0, Math.min(v.duration, v.currentTime + by)); return true; },
        seekTo: (i, f) => { const v = list[i]; if (finite(v)) v.currentTime = Math.max(0, Math.min(1, f)) * v.duration; return true; },
        // Its volume, 0 to 1; above none, heard again if it was muted.
        volume: (i, f) => {
          const v = list[i];
          if (!v) return null;
          v.volume = Math.max(0, Math.min(1, f));
          if (v.volume > 0) v.muted = false;
          return true;
        },
        // Heard again: unmuted, and turned all the way down, back up to `to`.
        unmute: (i, to) => {
          const v = list[i];
          if (!v) return null;
          v.muted = false;
          if (v.volume === 0) v.volume = Math.max(0.05, Math.min(1, to));
          return true;
        },
        // Repeat on or off. Turned on once it has ended, it plays again from the start.
        loop: (i, on) => {
          const v = list[i];
          if (!v) return null;
          const over = v.ended || (v.paused && atEnd(v));
          v.loop = !!on;
          if (on && over) { v.currentTime = 0; v.play().catch(() => {}); }
          return true;
        },
        // Into view if it's partly out of it (you scrolled on to the comments), where you were kept for coming back.
        reveal: (i) => {
          const v = list[i];
          if (!v) return false;
          const r = v.getBoundingClientRect();
          if (r.top >= 0 && r.left >= 0 && r.bottom <= innerHeight && r.right <= innerWidth) return false;
          const spots = [];
          for (let e = v.parentElement; e; e = e.parentElement) {
            if (e.scrollHeight > e.clientHeight || e.scrollWidth > e.clientWidth) spots.push([e, e.scrollLeft, e.scrollTop]);
          }
          saved = { x: scrollX, y: scrollY, spots };
          v.scrollIntoView({ block: 'center', inline: 'center', behavior: 'instant' });
          report(true);
          return true;
        },
        restore: () => {
          if (!saved) return false;
          for (const [e, x, y] of saved.spots) { e.scrollLeft = x; e.scrollTop = y; }
          scrollTo(saved.x, saved.y);
          saved = null;
          return true;
        },
        // Only the video shows while it's in the mini player: everything else in its player (the site's own
        // controls, its title and end cards) and anything over it is made invisible, without moving or resizing
        // anything, so the page never reflows. The video and the elements it sits in stay, the latter on black.
        // Called as often as the page reports; the same video again changes nothing.
        isolate: (i) => alone(list[i]),
        // A frame's video: the frame itself is what stays, found by where its content starts. A video's own controls
        // (its controls attribute) are hidden by the style too: the card has its own.
        isolateFrame: (x, y) => alone(Array.from(document.querySelectorAll('iframe')).find((f) => {
          const r = f.getBoundingClientRect();
          return Math.abs(r.left + f.clientLeft - x) <= 2 && Math.abs(r.top + f.clientTop - y) <= 2;
        })),
        // Everything exactly as it was: no marks (the style, matching nothing then, stays).
        unisolate: () => unisolate(),
        isolated: () => !!isolated,
        // The page's frames as it lays them out, so a frame's videos can be placed in it.
        frames: () => Array.from(document.querySelectorAll('iframe')).map((f) => {
          const r = f.getBoundingClientRect();
          let host = '';
          try { host = new URL(f.src, location.href).host; } catch (e) {}
          return [r.left + f.clientLeft, r.top + f.clientTop, f.clientWidth, f.clientHeight, host];
        }),
      };
    })();
    """, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .defaultClient)

    /// The event `PageState.restorer` sends a page back from sleep whose video was set to repeat.
    nonisolated static let repeatEvent = "kavoom-repeat"

    /// YouTube's Loop stays on for the video you set it on. YouTube's player turns it off whenever it loads the video
    /// again: an ad blocker's fix for a stalled stream reloads it in place (uBlock's quick fixes do), and a page back
    /// from sleep starts without it, so the video ended and the next one played. Loop is put back on for that same
    /// video, unless you turned it off yourself (a press in the page just before), and forgotten as you go to another.
    /// In the page's world, where YouTube's player can be asked; it adds nothing to the page but its listeners.
    static let youTubeRepeatScript = WKUserScript(source: """
    (() => {
      // YouTube itself; YouTube Music has repeat modes of its own.
      if (!/^((www|m)\\.)?youtube\\.com$/.test(location.hostname)) return;
      let wanted = null, pressed = -Infinity, checked = 0, restored = -Infinity;
      const check = () => {
        const p = document.getElementById('movie_player');
        if (!p || typeof p.getLoopVideo !== 'function' || typeof p.setLoopVideo !== 'function') return;
        let id = null;
        try { id = p.getVideoData()?.video_id || null; } catch (e) {}
        if (!id) return;
        if (p.getLoopVideo()) { wanted = id; return; }
        // Another video: Loop was that one's. Not in the minute after sleep, while something else may play first.
        if (wanted !== id) {
          if (performance.now() - restored > 60000) wanted = null;
          return;
        }
        if (performance.now() - pressed < 1500) { wanted = null; return; }
        p.setLoopVideo(true);
      };
      const media = (e) => {
        if (!e.target || e.target.tagName !== 'VIDEO') return;
        const now = performance.now();
        if (e.type === 'timeupdate' && now - checked < 500) return;
        checked = now;
        check();
      };
      for (const kind of ['loadeddata', 'playing', 'timeupdate']) document.addEventListener(kind, media, true);
      // Your own press: Loop turned off right after it was yours, and is seen at once even while paused.
      const press = (e) => {
        if (!e.isTrusted) return;
        pressed = performance.now();
        setTimeout(check, 300);
      };
      addEventListener('click', press, true);
      addEventListener('keyup', press, true);
      addEventListener('yt-navigate-start', () => { wanted = null; }, true);
      document.addEventListener('\(repeatEvent)', () => {
        wanted = new URLSearchParams(location.search).get('v') || wanted;
        restored = performance.now();
        check();
      });
    })();
    """, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page)

    /// What one frame last said.
    struct Frame {
        let id: String
        var info: WKFrameInfo
        var isMain: Bool
        /// Its viewport, in CSS pixels.
        var viewport: CGSize
        var videos: [PageVideo]
        var pictureInPicture: Bool
        var fullScreen: Bool
    }

    private struct Entry {
        weak var webView: WKWebView?
        var frames: [String: Frame] = [:]
    }
    private var entries: [ObjectIdentifier: Entry] = [:]
    /// A page said something new about its videos.
    let reported = Signal<WKWebView>()

    func frames(in webView: WKWebView) -> [Frame] {
        guard let entry = entries[ObjectIdentifier(webView)], entry.webView === webView else { return [] }
        return Array(entry.frames.values)
    }

    /// The video that would follow you out of this page, and the frame it's in: one you were watching. `any`: any
    /// video playing a picture, for a page the mini player already has.
    func playing(in webView: WKWebView, any: Bool = false) -> (frame: Frame, video: PageVideo)? {
        let all = frames(in: webView)
        return MiniPlayerLayout.best(in: all.map { ($0.viewport, $0.videos) }, by: any ? MiniPlayerLayout.plays : MiniPlayerLayout.follows)
            .map { (frame: all[$0.frame], video: $0.video) }
    }

    /// The video leaving this page takes along, by `MiniPlayerLayout.followed`.
    func followed(in webView: WKWebView, leavingPage: Bool) -> (frame: Frame, video: PageVideo)? {
        let all = frames(in: webView)
        return MiniPlayerLayout.followed(in: all.map { ($0.viewport, $0.videos) }, leavingPage: leavingPage, presentingItself: isPresentingItself(webView))
            .map { (frame: all[$0.frame], video: $0.video) }
    }

    /// The page floats a video in Picture in Picture, or shows one in full screen, itself.
    func isPresentingItself(_ webView: WKWebView) -> Bool {
        webView.isPictureInPictureActive || webView.fullscreenState != .notInFullscreen
            || frames(in: webView).contains { $0.pictureInPicture || $0.fullScreen }
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == Self.messageName, let webView = message.webView, let body = message.body as? [String: Any],
              let id = body["id"] as? String else { return }
        // Closed pages are let go of here.
        entries = entries.filter { $0.value.webView != nil }
        let key = ObjectIdentifier(webView)
        var entry = entries[key].flatMap { $0.webView === webView ? $0 : nil } ?? Entry(webView: webView)
        let isMain = message.frameInfo.isMainFrame
        if body["gone"] as? Bool == true {
            // A page going away takes its frames with it.
            if isMain { entry.frames = [:] } else { entry.frames[id] = nil }
        } else {
            let videos = (body["videos"] as? [Any] ?? []).compactMap(PageVideo.init)
            func number(_ key: String) -> CGFloat { CGFloat((body[key] as? NSNumber)?.doubleValue ?? 0) }
            entry.frames[id] = Frame(id: id, info: message.frameInfo, isMain: isMain, viewport: CGSize(width: number("vw"), height: number("vh")),
                                     videos: videos, pictureInPicture: body["pip"] as? Bool ?? false, fullScreen: body["fs"] as? Bool ?? false)
        }
        // Many ad frames come and go; the newest few dozen are plenty.
        if entry.frames.count > 32, let drop = entry.frames.values.first(where: { !$0.isMain && $0.videos.isEmpty }) { entry.frames[drop.id] = nil }
        entries[key] = entry
        // A video gone into Picture in Picture, by the page's own button or WebKit's: its window floats (#210).
        if body["pip"] as? Bool == true { PictureInPicture.floatSoon() }
        reported.send(webView)
    }

    // MARK: Commands

    /// Runs one of the script's commands in the frame (nil: the page itself, whether or not it has said anything),
    /// with its arguments in order.
    @discardableResult
    func run(_ command: String, _ arguments: [(String, Any)] = [], in frame: Frame?, of webView: WKWebView) async -> Any? {
        let (source, values) = Self.script(command, arguments)
        return try? await webView.callAsyncJavaScript(source, arguments: values, in: frame?.info, contentWorld: .defaultClient)
    }

    /// As `run`, but sent now, without waiting for the answer: sent before the page moves (back from the mini player
    /// into its card), it's done by the time the page first draws there.
    func send(_ command: String, _ arguments: [(String, Any)] = [], in frame: Frame?, of webView: WKWebView) {
        let (source, values) = Self.script(command, arguments)
        webView.callAsyncJavaScript(source, arguments: values, in: frame?.info, in: .defaultClient, completionHandler: nil)
    }

    private static func script(_ command: String, _ arguments: [(String, Any)]) -> (String, [String: Any]) {
        let names = arguments.map(\.0).joined(separator: ", ")
        return ("return window.__mnVideos ? window.__mnVideos.\(command)(\(names)) : null;",
                Dictionary(arguments, uniquingKeysWith: { a, _ in a }))
    }

    /// Where a frame's viewport starts in the page, in CSS pixels: none for the page itself.
    func origin(of frame: Frame, in webView: WKWebView) async -> CGPoint? {
        if frame.isMain { return .zero }
        // The page itself is asked, whether or not it has said anything (it may have no video of its own).
        guard let list = try? await webView.runOwnScript("return window.__mnVideos ? window.__mnVideos.frames() : [];", asFunction: true,
                                                               world: .defaultClient) as? [[Any]] else { return nil }
        return Self.origin(of: frame, among: list)
    }

    private static func origin(of frame: Frame, among list: [[Any]]) -> CGPoint? {
        let frames = list.compactMap { item -> (rect: CGRect, host: String)? in
            guard item.count == 5 else { return nil }
            let n = item.prefix(4).map { ($0 as? NSNumber)?.doubleValue ?? 0 }
            return (CGRect(x: n[0], y: n[1], width: n[2], height: n[3]), item[4] as? String ?? "")
        }
        return MiniPlayerLayout.frameOrigin(viewport: frame.viewport, host: frame.info.securityOrigin.host, among: frames)
    }
}
