#if DEBUG
import AppKit
import UniformTypeIdentifiers
import WebKit

/// Spike 1 of docs/devtools-adapter-plan.md: Chrome's DevTools frontend (built from a pinned devtools-frontend) in a
/// WKWebView of Mn's own, served from disk through `mn-devtools://`, with a minimal `InspectorFrontendHost`. There is
/// no backend yet: every protocol command is answered "method not found", and everything is recorded. Debug builds
/// only, driven by `mnctl devtools <command>`:
///
///   open <folder> [query]   opens the built frontend's devtools_app.html from <folder>, with an optional query string
///   record <path>           writes every message both ways, and every host call, as JSON lines to <path>
///   js <expression>         evaluates in the frontend window
///   close                   closes the window
@MainActor
enum DevToolsFrontendSpike {
    private static var window: NSWindow?
    private static var webView: WKWebView?
    private static let bridge = Bridge()
    private static var recording: FileHandle?
    private static let started = Date()

    static func run(_ arg: String) {
        let parts = arg.split(separator: " ", maxSplits: 1).map(String.init)
        let command = parts.first ?? "", rest = parts.count > 1 ? parts[1] : ""
        switch command {
        case "open":
            let fields = rest.split(separator: " ", maxSplits: 1).map(String.init)
            open(folder: URL(fileURLWithPath: fields.first ?? ""), query: fields.count > 1 ? fields[1] : "")
        case "record":
            try? recording?.close()
            FileManager.default.createFile(atPath: rest, contents: nil)
            recording = FileHandle(forWritingAtPath: rest)
            debugLog("devtools record: \(rest) \(recording == nil ? "failed" : "on")")
        case "js":
            webView?.evaluateJavaScript(rest) { result, error in
                debugLog("devtools js => \(result.map { String(describing: $0) } ?? "nil") \(error.map { "error: \($0)" } ?? "")")
            }
        case "close":
            window?.close()
            window = nil
            webView = nil
        default: debugLog("devtools: unknown \(command)")
        }
    }

    private static func open(folder: URL, query: String) {
        window?.close()
        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(FrontendFiles(root: folder), forURLScheme: "mn-devtools")
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.add(bridge, contentWorld: .page, name: "mnDevTools")
        configuration.userContentController.addUserScript(WKUserScript(source: shim, injectionTime: .atDocumentStart,
                                                                       forMainFrameOnly: true, in: .page))
        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 1100, height: 760), configuration: configuration)
        view.isInspectable = true
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled, .closable, .resizable, .miniaturizable],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "Chrome DevTools (spike)"
        window.contentView = view
        window.center()
        window.orderFrontRegardless()
        self.window = window
        self.webView = view
        let url = URL(string: "mn-devtools://frontend/devtools_app.html" + (query.isEmpty ? "" : "?" + query))!
        record(["kind": "open", "url": url.absoluteString])
        view.load(URLRequest(url: url))
        debugLog("devtools open: \(url.absoluteString) from \(folder.path)")
    }

    fileprivate static func record(_ entry: [String: Any]) {
        var line = entry
        line["t"] = Int(Date().timeIntervalSince(started) * 1000)
        guard let recording, let data = try? JSONSerialization.data(withJSONObject: line, options: [.sortedKeys]) else { return }
        recording.write(data + Data("\n".utf8))
    }

    /// Every command gets "method not found", as Chrome words it, with the command's session if it had one.
    fileprivate static func answer(_ message: String) {
        guard let object = (try? JSONSerialization.jsonObject(with: Data(message.utf8))) as? [String: Any],
              let id = object["id"] else { return }
        let method = object["method"] as? String ?? "?"
        var reply: [String: Any] = ["id": id, "error": ["code": -32601, "message": "'\(method)' wasn't found"]]
        if let session = object["sessionId"] { reply["sessionId"] = session }
        guard let data = try? JSONSerialization.data(withJSONObject: reply), let text = String(data: data, encoding: .utf8) else { return }
        record(["kind": "in", "message": reply])
        let literal = (try? JSONSerialization.data(withJSONObject: [text])).flatMap { String(data: $0, encoding: .utf8) }.map { String($0.dropFirst().dropLast()) } ?? "\"\""
        webView?.evaluateJavaScript("InspectorFrontendAPI.dispatchMessage(\(literal))")
    }

    /// The host Chrome's frontend talks to, before any of its modules run. A Proxy, so every property the frontend
    /// asks for and every method it calls is recorded; what Mn doesn't provide reads as missing, and the frontend then
    /// copies in its own stub for it (and says so in its console).
    private static let shim = """
        (() => {
          const post = (entry) => { try { window.webkit.messageHandlers.mnDevTools.postMessage(entry); } catch (e) {} };
          const text = (value) => { try { return typeof value === "string" ? value : JSON.stringify(value); } catch (e) { return String(value); } };
          for (const level of ["error", "warn"]) {
            const original = console[level];
            console[level] = function (...args) { post({kind: "console", level, text: args.map(text).join(" ").slice(0, 2000)}); return original.apply(this, args); };
          }
          window.addEventListener("error", (event) => post({kind: "console", level: "uncaught", text: String(event.message) + " @ " + event.filename + ":" + event.lineno}));
          window.addEventListener("unhandledrejection", (event) => post({kind: "console", level: "unhandledrejection", text: text(event.reason && (event.reason.stack || event.reason.message) || event.reason)}));
          const noop = () => {};
          const later = (callback, value) => { if (typeof callback === "function") setTimeout(() => callback(value), 0); };
          const own = {
            // Messaging: the one channel to Mn.
            sendMessageToBackend(message) { post({kind: "out", message}); },
            connectionReady: noop,
            isHostedMode() { return false; },
            initialTargetId() { return Promise.resolve(null); },
            platform() { return "mac"; },
            // Settings the frontend keeps, as Chrome keeps them per profile.
            getPreferences(callback) { const prefs = {}; for (const name of Object.keys(localStorage)) prefs[name] = localStorage[name]; callback(prefs); },
            getPreference(name, callback) { callback(localStorage[name]); },
            setPreference(name, value) { localStorage[name] = value; },
            removePreference(name) { delete localStorage[name]; },
            clearPreferences() { localStorage.clear(); },
            registerPreference: noop,
            getSyncInformation(callback) { callback({isSyncActive: false, arePreferencesSynced: false}); },
            getHostConfig(callback) { callback({}); },
            // The window and the page it inspects.
            loadCompleted: noop, bringToFront: noop, closeWindow: noop, readyForTest: noop,
            setIsDocked(_docked, callback) { later(callback); },
            reattach(callback) { later(callback); },
            setInspectedPageBounds: noop, inspectElementCompleted: noop, setInjectedScriptForOrigin: noop,
            inspectedURLChanged(url) { document.title = "DevTools - " + String(url).replace(/^https?:[/][/]/, ""); },
            zoomFactor() { return 1; }, zoomIn: noop, zoomOut: noop, resetZoom: noop,
            setWhitelistedShortcuts: noop, setEyeDropperActive: noop, showCertificateViewer: noop,
            setOpenNewWindowForPopups: noop, setDevicesDiscoveryConfig: noop, setDevicesUpdatesEnabled: noop,
            openRemotePage: noop, openNodeFrontend: noop, setAddExtensionCallback: noop, setChromeFlag: noop, requestRestart: noop,
            // The frontend's own menus, drawn in the page, as in hosted mode.
            showContextMenuAtPoint() { throw new Error("Soft context menu should be used"); },
            // What it hands to the Mac.
            copyText(text) { if (text !== undefined && text !== null) navigator.clipboard.writeText(text).catch(noop); },
            openInNewTab(url) { post({kind: "openInNewTab", url: String(url)}); },
            openSearchResultsInNewTab: noop, showItemInFolder: noop,
            save: noop, append: noop, close: noop,
            loadNetworkResource(_url, _headers, _streamId, callback) { later(callback, {statusCode: 404, messageOverride: "Not available in Mn yet"}); },
            // Workspaces, surveys, AI, metrics: off.
            requestFileSystems() { this.events.dispatchEventToListeners("fileSystemsLoaded", []); },
            addFileSystem: noop, removeFileSystem: noop, isolatedFileSystem() { return null; }, upgradeDraggedFileSystemPermissions: noop,
            connectAutomaticFileSystem(_path, _uuid, _add, callback) { queueMicrotask(() => callback({success: false})); },
            disconnectAutomaticFileSystem: noop, indexPath: noop, stopIndexing: noop, searchInPath: noop,
            canShowSurvey(_trigger, callback) { later(callback, {canShowSurvey: false}); },
            showSurvey(_trigger, callback) { later(callback, {surveyShown: false}); },
            doAidaConversation(_request, _stream, callback) { callback({error: "Not available"}); },
            registerAidaClientEvent(_request, callback) { callback({error: "Not available"}); },
            aidaCodeComplete(_request, callback) { callback({error: "Not available"}); },
            dispatchHttpRequest(_request, callback) { callback({error: "Not available"}); },
            recordCountHistogram: noop, recordEnumeratedHistogram: noop, recordPerformanceHistogram: noop,
            recordPerformanceHistogramMedium: noop, recordUserMetricsAction: noop, recordNewBadgeUsage: noop,
            recordImpression: noop, recordResize: noop, recordClick: noop, recordHover: noop, recordDrag: noop,
            recordChange: noop, recordKeyDown: noop, recordSettingAccess: noop, recordFunctionCall: noop,
          };
          const seen = new Set();
          window.InspectorFrontendHost = new Proxy(own, {
            get(target, name, receiver) {
              const value = Reflect.get(target, name, receiver);
              if (typeof name !== "string" || name === "then") return value;
              if (typeof value !== "function") {
                if (!(name in target) && !seen.has("?" + name)) { seen.add("?" + name); post({kind: "host", name, missing: true}); }
                return value;
              }
              return function (...args) {
                post({kind: "host", name, args: args.map((a) => typeof a === "function" ? "[function]" : text(a).slice(0, 300))});
                return value.apply(target, args);
              };
            },
            set(target, name, value) { target[name] = value; return true; },
          });
        })();
        """
}

private final class Bridge: NSObject, WKScriptMessageHandler {
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let entry = message.body as? [String: Any], let kind = entry["kind"] as? String else { return }
        MainActor.assumeIsolated {
            switch kind {
            case "out":
                let text = entry["message"] as? String ?? ""
                let object = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) ?? text
                DevToolsFrontendSpike.record(["kind": "out", "message": object])
                DevToolsFrontendSpike.answer(text)
            default:
                DevToolsFrontendSpike.record(entry)
                if kind == "console" { debugLog("devtools console \(entry["level"] ?? ""): \(String(String(describing: entry["text"] ?? "").prefix(400)))") }
            }
        }
    }
}

/// Serves the built frontend's files from `root`, and nothing outside it.
private final class FrontendFiles: NSObject, WKURLSchemeHandler {
    private let root: URL

    init(root: URL) { self.root = root.standardizedFileURL }

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url else { return }
        let file = root.appendingPathComponent(url.path).standardizedFileURL
        guard file.path.hasPrefix(root.path + "/"), let data = try? Data(contentsOf: file) else {
            task.didReceive(HTTPURLResponse(url: url, statusCode: 404, httpVersion: "HTTP/1.1", headerFields: [:])!)
            task.didFinish()
            MainActor.assumeIsolated { DevToolsFrontendSpike.record(["kind": "file", "path": url.path, "status": 404]) }
            return
        }
        let type = UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        let mime = file.pathExtension == "js" || file.pathExtension == "mjs" ? "text/javascript" : type
        task.didReceive(HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                        headerFields: ["Content-Type": mime, "Content-Length": String(data.count)])!)
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
}
#endif
