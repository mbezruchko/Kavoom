import AppKit
import WebKit

/// WebKit's Web Inspector, through its private `_WKInspector`: there's no public API to open it, read its state or
/// reach the web view its interface runs in. Every private name Mn uses for the inspector is in this file and nowhere
/// else, and each is checked before it's called, so a name a WebKit release drops does nothing rather than crash, and
/// the inspector keeps WebKit's own look.
enum WebInspector {
    /// The page's inspector, `-[WKWebView _inspector]`.
    static func of(_ webView: WKWebView?) -> NSObject? {
        let selector = NSSelectorFromString("_inspector")
        guard let webView, webView.responds(to: selector) else { return nil }
        return webView.perform(selector)?.takeUnretainedValue() as? NSObject
    }

    static func isVisible(_ webView: WKWebView?) -> Bool { of(webView)?.inspectorFlag("isVisible") ?? false }

    static func isPickingElement(_ webView: WKWebView?) -> Bool { of(webView)?.inspectorFlag("isElementSelectionActive") ?? false }

    /// Shows the inspector, or puts it away when it's on screen (⌥⌘I again, as in Safari and Chrome).
    static func toggle(_ webView: WKWebView?) {
        guard let webView, let inspector = of(webView) else { return }
        if isOnScreen(inspector) { inspector.inspectorCall("close") } else { showAfresh(inspector, on: webView) }
    }

    /// Whether the inspector's interface is really showing: WebKit's `isVisible` and a frontend in a visible window.
    /// Going by `isVisible` alone, a flag left true with nothing on screen would make ⌥⌘I close instead of open.
    private static func isOnScreen(_ inspector: NSObject) -> Bool {
        guard inspector.inspectorFlag("isVisible"), let frontend = frontend(of: inspector), let window = frontend.window else { return false }
        return window.isVisible && !frontend.isHiddenOrHasHiddenAncestor
    }

    /// Shows the inspector, closing it first when WebKit thinks it's already showing but it isn't.
    private static func showAfresh(_ inspector: NSObject, on webView: WKWebView) {
        if inspector.inspectorFlag("isVisible") { inspector.inspectorCall("close") }
        run("show", on: webView)
    }

    static func show(_ webView: WKWebView?) { run("show", on: webView) }

    static func showConsole(_ webView: WKWebView?) { run("showConsole", on: webView) }

    /// Pick an element on the page to see it in the inspector, shown first if need be. Again, and picking stops.
    static func toggleElementSelection(_ webView: WKWebView?) {
        guard let webView, let inspector = of(webView) else { return }
        if !isOnScreen(inspector) { showAfresh(inspector, on: webView) }
        inspector.inspectorCall("toggleElementSelection")
    }

    private static func run(_ name: String, on webView: WKWebView?) {
        guard let webView, let inspector = of(webView) else { return }
        InspectorTheming.watch(webView)
        inspector.inspectorCall(name)
        InspectorTheming.themeWhenLoaded(webView)
    }

    /// Connects the inspector without showing it, `-[_WKInspector connect]`.
    static func connect(_ webView: WKWebView?) { of(webView)?.inspectorCall("connect") }

    /// Closes the inspector and its connection, `-[_WKInspector close]`.
    static func close(_ webView: WKWebView?) { of(webView)?.inspectorCall("close") }

    /// Hides the inspector's interface without closing it, `-[_WKInspector hide]`.
    static func hide(_ webView: WKWebView?) { of(webView)?.inspectorCall("hide") }

    static func isConnected(_ webView: WKWebView?) -> Bool { of(webView)?.inspectorFlag("isConnected") ?? false }

    /// The web view of the page's inspector interface, if it has one. (A web view is an NSObject too, hence the label.)
    static func frontend(forPage webView: WKWebView?) -> WKWebView? {
        guard let inspector = of(webView) else { return nil }
        return frontend(of: inspector)
    }

    /// The web view the inspector's own interface runs in, `-[_WKInspector inspectorWebView]`, once it has one.
    static func frontend(of inspector: NSObject) -> WKWebView? {
        let selector = NSSelectorFromString("inspectorWebView")
        guard inspector.responds(to: selector) else { return nil }
        return inspector.perform(selector)?.takeUnretainedValue() as? WKWebView
    }

    /// The page an inspector belongs to, `-[_WKInspector webView]`.
    static func page(of inspector: NSObject) -> WKWebView? {
        let selector = NSSelectorFromString("webView")
        guard inspector.responds(to: selector) else { return nil }
        return inspector.perform(selector)?.takeUnretainedValue() as? WKWebView
    }

    /// Makes `delegate` the inspector's `_WKInspectorDelegate` (`-[_WKInspector setDelegate:]`), unless it already has
    /// another one.
    static func setDelegate(_ delegate: NSObject, of webView: WKWebView) {
        let getter = NSSelectorFromString("delegate"), setter = NSSelectorFromString("setDelegate:")
        guard let inspector = of(webView), inspector.responds(to: getter), inspector.responds(to: setter) else { return }
        let current = inspector.perform(getter)?.takeUnretainedValue()
        guard current == nil || current === delegate else { return }
        if current == nil { inspector.perform(setter, with: delegate) }
    }
}

/// Mn's look for the Web Inspector (Settings › Developer › Custom DevTools theme): Resources/inspector-theme.css, put
/// into the inspector's interface as one style element, light or dark as the system is. Without the private names
/// above, or with the setting off, the inspector looks as WebKit draws it.
enum InspectorTheming {
    private static var css: String? = Bundle.main.url(forResource: "inspector-theme", withExtension: "css")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    private static let styleID = "mn-inspector-theme"
    /// Every inspector interface seen, so switching the setting reaches the ones open now.
    private static let frontends = NSHashTable<WKWebView>.weakObjects()
    /// WebKit holds its inspector's delegate weakly.
    private static let watcher = FrontendWatcher()
    /// Frontends Chrome DevTools holds as its hidden connection: never seen, so never themed.
    private static let hidden = NSHashTable<WKWebView>.weakObjects()
    /// Posted when a page's inspector interface has loaded (or loaded again), with that page's web view as the object.
    static let frontendLoadedNotification = Notification.Name("MnInspectorFrontendLoaded")

    /// Leaves a frontend out of the theme from now on, and takes it off if it's there.
    static func leaveUnthemed(_ frontend: WKWebView) {
        hidden.add(frontend)
        frontend.callAsyncJavaScript("document.getElementById(id)?.remove()", arguments: ["id": styleID], in: nil,
                                     in: .defaultClient, completionHandler: nil)
    }

    /// Hears when the page's inspector interface loads, however it was opened: Mn's menus, WebKit's own Inspect
    /// Element, or docking it elsewhere, which loads it again. Called as each page commits, since a new web content
    /// process can bring a new inspector.
    static func watch(_ webView: WKWebView) {
        WebInspector.setDelegate(watcher, of: webView)
    }

    /// After Mn shows the inspector: themes its interface once it has loaded, in case WebKit never says so.
    static func themeWhenLoaded(_ webView: WKWebView, attempts: Int = 30) {
        guard let inspector = WebInspector.of(webView) else { return }
        if let frontend = WebInspector.frontend(of: inspector), frontend.url != nil, !frontend.isLoading {
            apply(to: frontend)
            return
        }
        guard attempts > 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak webView] in
            MainActor.assumeIsolated {
                if let webView { themeWhenLoaded(webView, attempts: attempts - 1) }
            }
        }
    }

    fileprivate static func frontendLoaded(_ inspector: NSObject) {
        debugLog("inspector frontend loaded")
        if let frontend = WebInspector.frontend(of: inspector) { apply(to: frontend) }
        NotificationCenter.default.post(name: frontendLoadedNotification, object: WebInspector.page(of: inspector))
    }

    /// The setting changed: every open inspector takes the theme or drops it.
    static func refresh() {
        for frontend in frontends.allObjects { apply(to: frontend) }
    }

    private static func apply(to frontend: WKWebView) {
        guard !hidden.contains(frontend) else { return }
        frontends.add(frontend)
        guard DeveloperTools.themesInspector, let css else {
            frontend.callAsyncJavaScript("document.getElementById(id)?.remove()", arguments: ["id": styleID], in: nil,
                                         in: .defaultClient, completionHandler: nil)
            return
        }
        frontend.callAsyncJavaScript("""
            let style = document.getElementById(id);
            if (!style) {
                style = document.createElement("style");
                style.id = id;
                document.head.append(style);
            }
            style.textContent = css;
            """, arguments: ["id": styleID, "css": css], in: nil, in: .defaultClient, completionHandler: nil)
    }

    #if DEBUG
    /// Puts the CSS at `path` in place of the app's copy in every open inspector, for working on the theme without a
    /// rebuild (`mnctl inspector css <path>`).
    static func reload(from path: String) {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { debugLog("inspector css: can't read \(path)"); return }
        css = text
        refresh()
    }

    /// Whether the page's inspector interface has the theme in it now, for the debug bridge.
    static func isThemed(_ webView: WKWebView?) async -> Bool? {
        guard let inspector = WebInspector.of(webView), let frontend = WebInspector.frontend(of: inspector) else { return nil }
        let found = try? await frontend.callAsyncJavaScript("return document.getElementById(id) !== null", arguments: ["id": styleID],
                                                            in: nil, contentWorld: .defaultClient)
        return found as? Bool
    }
    #endif
}

/// The inspector's delegate: WebKit calls `-[_WKInspectorDelegate inspectorFrontendLoaded:]` once its interface has
/// loaded. Its other calls are left unanswered, so WebKit does what it does without a delegate.
private final class FrontendWatcher: NSObject {
    @objc(inspectorFrontendLoaded:) func inspectorFrontendLoaded(_ inspector: NSObject) {
        InspectorTheming.frontendLoaded(inspector)
    }
}

private extension NSObject {
    func inspectorCall(_ name: String) {
        let selector = NSSelectorFromString(name)
        if responds(to: selector) { perform(selector) }
    }

    func inspectorFlag(_ name: String) -> Bool {
        let selector = NSSelectorFromString(name)
        guard responds(to: selector) else { return false }
        typealias Getter = @convention(c) (AnyObject, Selector) -> Bool
        return unsafeBitCast(method(for: selector), to: Getter.self)(self, selector)
    }
}
