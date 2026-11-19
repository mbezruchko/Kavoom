import AppKit
import WebKit

/// A tab's own inspector connection, held hidden for Chrome DevTools (spikes 0 and 0.5): `-[_WKInspector connect]`
/// without showing it, then a tap in WebKit's own frontend that carries every protocol message between the page's
/// backend and Mn, with WebKit's interface cut off in both directions from the start. That frontend's web view lives
/// 1×1 pt and transparent in `host`, a view in a window, since without a window WebKit holds its messages back.
@MainActor
final class InspectorBackendChannel: NSObject, WKScriptMessageHandler {
    private weak var page: WKWebView?
    private weak var host: NSView?
    private weak var frontend: WKWebView?
    /// Messages from the page's backend, in order.
    var onMessages: ([String]) -> Void = { _ in }
    /// The tap is in place, with WebKit's page target at that moment (nil if it has none yet), and whether this is a new
    /// connection (a newly loaded frontend) rather than the same one asked again.
    var onAttached: (String?, Bool) -> Void = { _, _ in }
    private var attempts = 0
    /// Reconnecting: only a frontend that has loaded since will do, not the old page still showing.
    private var awaitingReload = false
    private var reloadToken: NSObjectProtocol?
    private static let handlerName = "mnBackend"

    init(page: WKWebView, host: NSView) {
        self.page = page
        self.host = host
        super.init()
        reloadToken = NotificationCenter.default.addObserver(forName: InspectorTheming.frontendLoadedNotification, object: page, queue: .main) { [weak self] _ in
            // WebKit loaded its frontend again (a reload, or a connection of its own making): the tap went with the page.
            MainActor.assumeIsolated {
                self?.awaitingReload = false
                self?.tapWhenLoaded()
            }
        }
    }

    isolated deinit {
        if let reloadToken { NotificationCenter.default.removeObserver(reloadToken) }
    }

    func open() {
        guard let page else { return }
        if !WebInspector.isConnected(page) { WebInspector.connect(page) }
        attempts = 0
        tapWhenLoaded()
    }

    /// A new connection after the page's process ended. WebKit's frontend has to go first, or connecting again hands
    /// back the same page, whose silenced interface still names the old target; the new one learns the current target.
    func reconnect() {
        close()
        attempts = 0
        awaitingReload = true
        whenClosed(attempt: 0)
    }

    private func whenClosed(attempt: Int) {
        guard let page else { return }
        let gone = !WebInspector.isConnected(page) && WebInspector.frontend(forPage: page) == nil
        if gone || attempt >= 40 {
            return open()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            MainActor.assumeIsolated { self?.whenClosed(attempt: attempt + 1) }
        }
    }

    func close() {
        frontend?.configuration.userContentController.removeScriptMessageHandler(forName: Self.handlerName, contentWorld: .page)
        frontend?.removeFromSuperview()
        frontend = nil
        if let page { WebInspector.close(page) }
    }

    /// Sends messages to the page's backend, in order; `completion` once WebKit's frontend has passed them on.
    func send(_ messages: [String], completion: (() -> Void)? = nil) {
        guard let frontend, !messages.isEmpty else { completion?(); return }
        frontend.callAsyncJavaScript("window.__mnTap && window.__mnTap.send(batch)", arguments: ["batch": messages], in: nil,
                                     in: .page) { _ in completion?() }
    }

    private func tapWhenLoaded() {
        guard !awaitingReload, let page, let inspector = WebInspector.of(page) else { return }
        if let frontend = WebInspector.frontend(of: inspector), frontend.url != nil, !frontend.isLoading {
            install(in: frontend)
            return
        }
        attempts += 1
        guard attempts < 50 else { debugLog("chrome devtools: the inspector's frontend never loaded"); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            MainActor.assumeIsolated { self?.tapWhenLoaded() }
        }
    }

    private func install(in frontend: WKWebView) {
        self.frontend = frontend
        InspectorTheming.leaveUnthemed(frontend)
        if let host, frontend.superview !== host {
            frontend.removeFromSuperview()
            frontend.frame = NSRect(x: 0, y: 0, width: 1, height: 1)
            frontend.alphaValue = 0
            host.addSubview(frontend)
        }
        let controller = frontend.configuration.userContentController
        controller.removeScriptMessageHandler(forName: Self.handlerName, contentWorld: .page)
        controller.add(self, contentWorld: .page, name: Self.handlerName)
        frontend.evaluateJavaScript(Self.tap) { [weak self] result, error in
            MainActor.assumeIsolated {
                guard let self else { return }
                if let error { debugLog("chrome devtools: tap failed: \(error)") }
                let answer = (result as? String) ?? ""
                let fresh = answer.hasPrefix("new:")
                let target = String(answer.dropFirst(fresh ? 4 : 0)).nilIfEmpty
                self.onAttached(target, fresh)
                if target == nil { self.askForTarget(attempt: 0) }
            }
        }
    }

    /// WebKit's frontend may load before it knows the page's target (a new connection right after a crash). The
    /// translator also takes the target from the next targetCreated; asking again covers one the tap came too late for.
    private func askForTarget(attempt: Int) {
        guard attempt < 10, let frontend else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self, weak frontend] in
            MainActor.assumeIsolated {
                frontend?.evaluateJavaScript(Self.currentTarget) { result, _ in
                    MainActor.assumeIsolated {
                        if let target = result as? String, !target.isEmpty { self?.onAttached(target, false) } else { self?.askForTarget(attempt: attempt + 1) }
                    }
                }
            }
        }
    }

    private static let currentTarget = """
        (() => { if (window.__mnTap && window.__mnTap.target) return window.__mnTap.target;
          const target = (window.WI && WI.pageTarget) || (window.WI && WI.mainTarget);
          return target && target.identifier && target.type !== "multi" ? target.identifier : ""; })()
        """

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let batch = message.body as? [String] else { return }
        onMessages(batch)
    }

    /// Installed in WebKit's frontend: its two ends of the channel wrapped, everything from the backend passed to Mn in
    /// batches, and nothing to or from WebKit's own interface. Answers WebKit's page target as it is now.
    private static let tap = """
        (() => {
          const host = window.InspectorFrontendHost, api = window.InspectorFrontendAPI;
          if (!host || !api || typeof host.sendMessageToBackend !== "function") return "";
          const fresh = !window.__mnTap;
          if (fresh) {
            const original = host.sendMessageToBackend;
            const tap = window.__mnTap = { target: "", send(batch) { for (const text of batch) original.call(host, text); } };
            host.sendMessageToBackend = function () {};
            let outbox = [];
            const receive = function (message) {
              const text = typeof message === "string" ? message : JSON.stringify(message);
              // The page's target as the tap sees it: WebKit's own interface, cut off, stops following it.
              if (text.startsWith('{"method":"Target.')) {
                try {
                  const { method, params } = JSON.parse(text);
                  if (method === "Target.targetCreated" && params.targetInfo.type === "page" && !params.targetInfo.isProvisional) tap.target = params.targetInfo.targetId;
                  if (method === "Target.didCommitProvisionalTarget") tap.target = params.newTargetId;
                } catch (e) {}
              }
              outbox.push(text);
              if (outbox.length === 1) queueMicrotask(() => {
                const batch = outbox;
                outbox = [];
                window.webkit.messageHandlers.mnBackend.postMessage(batch);
              });
            };
            api.dispatchMessageAsync = receive;
            api.dispatchMessage = receive;
          }
          const prefix = fresh ? "new:" : "";
          if (window.__mnTap.target) return prefix + window.__mnTap.target;
          const target = (window.WI && WI.pageTarget) || (window.WI && WI.mainTarget);
          return prefix + (target && target.identifier && target.type !== "multi" ? target.identifier : "");
        })()
        """
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
