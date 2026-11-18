#if DEBUG
import AppKit
import WebKit

/// Spike 0 of docs/devtools-adapter-plan.md: can Mn reach a page's inspector backend through the page's own inspector
/// connection, with WebKit's own inspector interface hidden and silenced? Debug builds only, driven by
/// `mnctl spike <command>`; everything it finds goes to debug.log.
///
///   state                 the inspector's state for the tab in front
///   connect               -[_WKInspector connect], then how the state settles
///   show, hide, showhide  -[_WKInspector show] / hide, or both at once
///   close                 -[_WKInspector close]
///   tap                   wraps the frontend's two ends of the channel and relays to Mn
///   silence on|off        keeps WebKit's interface from sending or receiving
///   targets               the targets WebKit's interface knows
///   eval <js>             Runtime.evaluate in the page target, through the tap
///   dom                   DOM.getDocument in the page target, through the tap
///   raw <json>            a top-level message as is
///   js <expression>       evaluates in WebKit's inspector interface
///   embed [clear]         puts it in the tab's own window, 1×1 pt (alpha 0 with clear)
///   poke <seconds>|0      evaluates nothing in it on a timer, to see whether that wakes delivery
///   burst <n>             n evaluations at once in the page target, then how many answers came
///   pids                  the page's and the inspector frontend's process IDs
///   cover on|off          an opaque window over the tab's window
///   minimize on|off       miniaturizes the tab's window, or brings it back
///   stress on|off         DOM churn and console.log in the page, 2,000 of each a second
///   host [hidden]         puts the inspector's web view in a window off screen (or one ordered out)
///   trace                 ⌥⌘I's toggle, with the state sampled every 100 ms for 3 s
@MainActor
enum DevToolsSpike {
    private static let firstID = 1_000_000_000
    private static var nextID = firstID
    private static let handler = TapHandler()
    private static var hostWindow: NSWindow?
    private static var pokeTimer: Timer?
    private static var coverWindow: NSWindow?

    static func run(_ arg: String, webView: WKWebView?) {
        let parts = arg.split(separator: " ", maxSplits: 1).map(String.init)
        let command = parts.first ?? "state", rest = parts.count > 1 ? parts[1] : ""
        guard let webView else { debugLog("spike \(command): no web view in front"); return }
        switch command {
        case "state": log("state", webView)
        case "connect":
            log("before connect", webView)
            WebInspector.connect(webView)
            sample("connect", webView)
        case "show":
            WebInspector.show(webView)
            sample("show", webView)
        case "hide":
            WebInspector.hide(webView)
            sample("hide", webView)
        case "close":
            WebInspector.close(webView)
            sample("close", webView)
        case "showhide":
            WebInspector.show(webView)
            WebInspector.hide(webView)
            sample("showhide", webView)
        case "probe":
            let inspector = WebInspector.of(webView)
            let direct = inspector.flatMap { WebInspector.frontend(of: $0) }
            debugLog("spike probe: inspector=\(inspector.map { "\(type(of: $0)) \(Unmanaged.passUnretained($0).toOpaque())" } ?? "nil") direct=\(direct.map { "\(type(of: $0))" } ?? "nil") helper=\(WebInspector.frontend(forPage: webView).map { "\(type(of: $0))" } ?? "nil")")
        case "tap": tap(webView)
        case "silence": evaluate("window.__mnTap ? (window.__mnTap.silenced = \(rest == "on"), 'silenced=' + window.__mnTap.silenced) : 'no tap'", in: webView, label: "silence")
        case "targets":
            evaluate("""
                JSON.stringify({main: WI.mainTarget && [WI.mainTarget.identifier, WI.mainTarget.type],
                    page: WI.pageTarget && WI.pageTarget.identifier,
                    all: WI.targets ? Array.from(WI.targets, t => [t.identifier, t.type, t.name]) : null})
                """, in: webView, label: "targets")
        case "eval": sendToPage("Runtime.evaluate", params: ["expression": rest, "returnByValue": true], webView)
        case "dom": sendToPage("DOM.getDocument", params: [:], webView)
        case "raw": send(rest, webView, label: "raw")
        case "js": evaluate(rest, in: webView, label: "js")
        case "embed":
            guard let frontend = WebInspector.frontend(forPage: webView), let content = webView.window?.contentView else { debugLog("spike embed: no frontend or window"); return }
            frontend.removeFromSuperview()
            frontend.frame = NSRect(x: 0, y: 0, width: 1, height: 1)
            frontend.alphaValue = rest == "clear" ? 0 : 1
            content.addSubview(frontend)
            log("embed \(rest.isEmpty ? "1x1" : rest)", webView)
        case "poke":
            pokeTimer?.invalidate()
            pokeTimer = nil
            if let interval = Double(rest), interval > 0 {
                pokeTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak webView] _ in
                    MainActor.assumeIsolated { WebInspector.frontend(forPage: webView)?.evaluateJavaScript("0") }
                }
            }
            debugLog("spike poke: \(rest)")
        case "burst":
            let count = Int(rest) ?? 100
            handler.burst = (from: nextID + 1, count: count, received: 0, started: Date())
            evaluate("""
                (() => { const target = WI.pageTarget ? WI.pageTarget.identifier : window.__mnTarget; if (!target) return "no target";
                  for (let i = 0; i < \(count); i++) { const id = \(nextID + 1) + i;
                    window.__mnTap.send(JSON.stringify({id: \(nextID + 1_000_000) + i, method: "Target.sendMessageToTarget", params: {targetId: target,
                      message: JSON.stringify({id, method: "Runtime.evaluate", params: {expression: String(i), returnByValue: true}})}})); }
                  return "sent " + \(count) + " to " + target; })()
                """, in: webView, label: "burst")
            nextID += count
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                MainActor.assumeIsolated {
                    if let b = handler.burst { debugLog("spike burst: \(b.received)/\(b.count) answers") }
                    handler.burst = nil
                }
            }
        case "pids":
            let front = WebInspector.frontend(forPage: webView).flatMap { EnergyWatch.processID(of: $0) }
            debugLog("spike pids: page=\(EnergyWatch.processID(of: webView).map(String.init) ?? "nil") frontend=\(front.map(String.init) ?? "nil")")
        case "cover":
            coverWindow?.orderOut(nil)
            coverWindow = nil
            if rest == "on", let window = webView.window {
                let cover = NSWindow(contentRect: window.frame.insetBy(dx: -40, dy: -40), styleMask: [.borderless], backing: .buffered, defer: false)
                cover.isReleasedWhenClosed = false
                cover.backgroundColor = .black
                cover.isOpaque = true
                cover.level = .floating
                cover.orderFrontRegardless()
                coverWindow = cover
            }
            log("cover \(rest)", webView)
        case "minimize":
            if rest == "on" { webView.window?.miniaturize(nil) } else { webView.window?.deminiaturize(nil) }
            log("minimize \(rest)", webView)
        case "stress":
            let script = rest == "off" ? "clearInterval(window.__mnStress), 'stopped'"
                : "window.__mnStress = setInterval(() => { for (let i = 0; i < 100; i++) { const d = document.createElement('div'); d.textContent = i; document.body.append(d); d.remove(); console.log('mn stress', i); } }, 50), 'started'"
            sendToPage("Runtime.evaluate", params: ["expression": script, "returnByValue": true], webView)
        case "host":
            guard let frontend = WebInspector.frontend(forPage: webView) else { debugLog("spike host: no frontend"); return }
            let window = hostWindow ?? NSWindow(contentRect: NSRect(x: -30_000, y: -30_000, width: 800, height: 600), styleMask: [.borderless],
                                                backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            frontend.removeFromSuperview()
            frontend.frame = window.contentLayoutRect
            window.contentView?.addSubview(frontend)
            if rest == "hidden" { window.orderOut(nil) } else { window.orderFrontRegardless() }
            hostWindow = window
            log("host \(rest.isEmpty ? "offscreen" : rest)", webView)
        case "trace":
            log("before toggle", webView)
            WebInspector.toggle(webView)
            sample("toggle", webView)
        default: debugLog("spike: unknown \(command)")
        }
    }

    private static func describe(_ webView: WKWebView) -> String {
        let frontend = WebInspector.frontend(forPage: webView)
        let frontendState = frontend.map { "url=\($0.url?.absoluteString ?? "nil") loading=\($0.isLoading) window=\($0.window.map { "\($0.windowNumber) visible=\($0.isVisible)" } ?? "nil")" } ?? "none"
        return "visible=\(WebInspector.isVisible(webView)) connected=\(WebInspector.isConnected(webView)) page=\(webView.url?.host() ?? "nil") pageLoading=\(webView.isLoading) pageWindow=\(webView.window?.windowNumber ?? -1) occluded=\(webView.window.map { !$0.occlusionState.contains(.visible) } ?? true) frontend[\(frontendState)]"
    }

    private static func log(_ label: String, _ webView: WKWebView) {
        debugLog("spike \(label): \(describe(webView))")
    }

    /// The state every 100 ms for 3 s, logged only when it changes.
    private static func sample(_ label: String, _ webView: WKWebView, step: Int = 0, last: String = "") {
        let now = describe(webView)
        if now != last { debugLog("spike \(label) +\(step * 100)ms: \(now)") }
        guard step < 30 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak webView] in
            MainActor.assumeIsolated { if let webView { sample(label, webView, step: step + 1, last: now) } }
        }
    }

    private static func tap(_ webView: WKWebView) {
        guard let frontend = WebInspector.frontend(forPage: webView) else { debugLog("spike tap: no frontend"); return }
        let controller = frontend.configuration.userContentController
        controller.removeScriptMessageHandler(forName: "mnTap", contentWorld: .page)
        controller.add(handler, contentWorld: .page, name: "mnTap")
        evaluate("""
            (() => {
              if (window.__mnTap) return "already";
              const host = window.InspectorFrontendHost, api = window.InspectorFrontendAPI;
              if (!host || !api || typeof host.sendMessageToBackend !== "function") return "missing host or api";
              const tap = window.__mnTap = { silenced: false, sent: 0, received: 0, minID: \(firstID),
                target: WI.pageTarget ? WI.pageTarget.identifier : (WI.mainTarget ? WI.mainTarget.identifier : null) };
              const post = (text) => { try { window.webkit.messageHandlers.mnTap.postMessage(text); } catch (e) { tap.postError = String(e); } };
              const originalSend = host.sendMessageToBackend;
              tap.send = (text) => originalSend.call(host, text);
              try {
                host.sendMessageToBackend = function (text) { tap.sent++; if (!tap.silenced) return originalSend.call(host, text); };
              } catch (e) { return "send not replaceable: " + e; }
              if (host.sendMessageToBackend === originalSend) return "send not replaced";
              const ours = (object) => {
                if (object.id >= tap.minID) return true;
                if (object.method === "Target.dispatchMessageFromTarget") {
                  try { return JSON.parse(object.params.message).id >= tap.minID; } catch (e) { return false; }
                }
                return false;
              };
              const watched = new Set(["Target.targetCreated", "Target.targetDestroyed", "Target.didCommitProvisionalTarget"]);
              for (const name of ["dispatchMessageAsync", "dispatchMessage"]) {
                const original = api[name];
                api[name] = function (message) {
                  tap.received++;
                  let object = message;
                  if (typeof message === "string") { try { object = JSON.parse(message); } catch (e) {} }
                  const text = typeof message === "string" ? message : JSON.stringify(message);
                  if (object && ours(object)) { post(text); return; }
                  if (object && watched.has(object.method)) {
                    post(text);
                    if (object.method === "Target.didCommitProvisionalTarget") tap.target = object.params.newTargetId;
                    if (object.method === "Target.targetCreated" && !object.params.targetInfo.isProvisional && object.params.targetInfo.type === "page") tap.target = object.params.targetInfo.targetId;
                  }
                  if (!tap.silenced) return original.call(this, message);
                };
              }
              return "ok";
            })()
            """, in: webView, label: "tap")
    }

    private static func send(_ message: String, _ webView: WKWebView, label: String) {
        evaluate("window.__mnTap ? (window.__mnTap.send(\(jsString(message))), 'sent') : 'no tap'", in: webView, label: label)
    }

    /// A command for the page target, wrapped in Target.sendMessageToTarget, as WebKit's own interface sends them.
    private static func sendToPage(_ method: String, params: [String: Any], _ webView: WKWebView) {
        guard let frontend = WebInspector.frontend(forPage: webView) else { debugLog("spike \(method): no frontend"); return }
        frontend.evaluateJavaScript("(window.__mnTap && window.__mnTap.target) || (WI.pageTarget ? WI.pageTarget.identifier : null)") { result, error in
            MainActor.assumeIsolated {
                guard let target = result as? String else { debugLog("spike \(method): no page target (\(String(describing: error)))"); return }
                nextID += 1
                let innerID = nextID
                nextID += 1
                let inner = (try? JSONSerialization.data(withJSONObject: ["id": innerID, "method": method, "params": params])).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
                let outer: [String: Any] = ["id": nextID, "method": "Target.sendMessageToTarget", "params": ["targetId": target, "message": inner]]
                let text = (try? JSONSerialization.data(withJSONObject: outer)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
                debugLog("spike \(method): target=\(target) inner id=\(innerID)")
                send(text, webView, label: method)
            }
        }
    }

    private static func evaluate(_ script: String, in webView: WKWebView, label: String) {
        guard let frontend = WebInspector.frontend(forPage: webView) else { debugLog("spike \(label): no frontend"); return }
        frontend.evaluateJavaScript(script) { result, error in
            debugLog("spike \(label) => \(result.map { String(describing: $0) } ?? "nil") \(error.map { "error: \($0.localizedDescription)" } ?? "")")
        }
    }

    private static func jsString(_ text: String) -> String {
        (try? JSONSerialization.data(withJSONObject: [text])).flatMap { String(data: $0, encoding: .utf8) }.map { String($0.dropFirst().dropLast()) } ?? "\"\""
    }
}

private final class TapHandler: NSObject, WKScriptMessageHandler {
    var burst: (from: Int, count: Int, received: Int, started: Date)?

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        let text = String(describing: message.body)
        if var b = burst, text.contains("dispatchMessageFromTarget") || text.contains("\"id\":\(b.from)") || text.range(of: "\"id\":1\\d{9}", options: .regularExpression) != nil {
            if text.contains("dispatchMessageFromTarget") {
                b.received += 1
                if b.received == b.count { debugLog("spike burst: all \(b.count) answers in \(Int(Date().timeIntervalSince(b.started) * 1000)) ms") }
            }
            burst = b
            return
        }
        debugLog("spike in: \(String(text.prefix(600)))")
    }
}
#endif
