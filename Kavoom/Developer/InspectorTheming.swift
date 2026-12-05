import AppKit
import WebKit

/// WebKit's Web Inspector, through its private `_WKInspector`: there's no public API to open it, read its state or
/// reach the web view its interface runs in. Every private name Kavoom uses for the inspector is in this file and nowhere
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
        if isOnScreen(inspector) {
            inspector.inspectorCall("close")
            DispatchQueue.main.async { MainActor.assumeIsolated { InspectorTheming.noteClosed() } }
        } else {
            showAfresh(inspector, on: webView)
        }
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

    /// The web view the inspector's own interface runs in, `-[_WKInspector inspectorWebView]`, once it has one.
    static func frontend(of inspector: NSObject) -> WKWebView? {
        let selector = NSSelectorFromString("inspectorWebView")
        guard inspector.responds(to: selector) else { return nil }
        return inspector.perform(selector)?.takeUnretainedValue() as? WKWebView
    }

    /// The page the inspector inspects, `-[_WKInspector webView]`.
    static func inspectedPage(of inspector: NSObject) -> WKWebView? {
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

/// Kavoom's look for the Web Inspector (Settings › Developer › Custom DevTools theme): Resources/inspector-theme.css, put
/// into the inspector's interface as one style element, light or dark as the system is, and Resources/inspector-tweaks.js,
/// Chrome DevTools' defaults and shortcuts, run in the inspector's own page. Without the private names above, or with
/// the setting off, the inspector looks and behaves as WebKit makes it.
enum InspectorTheming {
    private static var css: String? = Bundle.main.url(forResource: "inspector-theme", withExtension: "css")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    private static var tweaks: String? = Bundle.main.url(forResource: "inspector-tweaks", withExtension: "js")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    private static let styleID = "mn-inspector-theme"
    /// Every inspector interface seen, so switching the setting reaches the ones open now.
    private static let frontends = NSHashTable<WKWebView>.weakObjects()
    /// WebKit holds its inspector's delegate weakly.
    private static let watcher = FrontendWatcher()
    /// The page each inspector interface inspects, for what the interface asks of Kavoom.
    private static let pages = NSMapTable<WKWebView, WKWebView>.weakToWeakObjects()
    /// The inspected tab's changes, heard for each interface, so its device button shows whether the page has a size.
    private static var tabTokens: [ObjectIdentifier: SignalToken] = [:]
    /// Pages whose inspector is open with Kavoom's device button, each until its closing is heard (`noteClosed`).
    private static let inspected = NSHashTable<WKWebView>.weakObjects()
    private static var windowCloseWatch: NSObjectProtocol?
    private static let messages = InspectorMessages()
    private static let listening = NSHashTable<WKUserContentController>.weakObjects()
    fileprivate static let messageName = "mnInspector"

    /// Hears when the page's inspector interface loads, however it was opened: Kavoom's menus, WebKit's own Inspect
    /// Element, or docking it elsewhere, which loads it again. Called as each page commits, since a new web content
    /// process can bring a new inspector.
    static func watch(_ webView: WKWebView) {
        WebInspector.setDelegate(watcher, of: webView)
    }

    /// After Kavoom shows the inspector: themes its interface once it has loaded, in case WebKit never says so.
    static func themeWhenLoaded(_ webView: WKWebView, attempts: Int = 30) {
        guard let inspector = WebInspector.of(webView) else { return }
        if let frontend = WebInspector.frontend(of: inspector), frontend.url != nil, !frontend.isLoading {
            pages.setObject(webView, forKey: frontend)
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
        guard let frontend = WebInspector.frontend(of: inspector) else { return }
        if let page = WebInspector.inspectedPage(of: inspector) { pages.setObject(page, forKey: frontend) }
        apply(to: frontend)
    }

    /// The setting changed: every open inspector takes the theme or drops it.
    static func refresh() {
        for frontend in frontends.allObjects { apply(to: frontend) }
    }

    private static func apply(to frontend: WKWebView) {
        frontends.add(frontend)
        guard DeveloperTools.themesInspector, let css else {
            frontend.callAsyncJavaScript("document.getElementById(id)?.remove()", arguments: ["id": styleID], in: nil,
                                         in: .defaultClient, completionHandler: nil)
            frontend.callAsyncJavaScript("window.__mnInspectorTweaks?.setEnabled(false)", arguments: [:], in: nil,
                                         in: .page, completionHandler: nil)
            return
        }
        listen(to: frontend)
        if let tweaks {
            // The inspector's objects (WI) live in its page's own world, so the tweaks run there.
            frontend.callAsyncJavaScript(tweaks + "\nreturn window.__mnInspectorTweaks?.summary ?? null", arguments: [:], in: nil,
                                         in: .page) { result in
                debugLog("inspector tweaks => \((try? result.get()).map { "\($0)" } ?? "failed")")
                showDeviceMode(in: frontend)
                frontend.callAsyncJavaScript("window.__mnInspectorTweaks?.setIcons?.(icons)", arguments: ["icons": icons], in: nil,
                                             in: .page, completionHandler: nil)
            }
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

    /// Lets the interface's own page ask Kavoom for things (`window.webkit.messageHandlers.mnInspector`), and hears the
    /// inspected tab change so the interface can show it.
    private static func listen(to frontend: WKWebView) {
        let controller = frontend.configuration.userContentController
        if !listening.contains(controller) {
            listening.add(controller)
            controller.add(messages, contentWorld: .page, name: messageName)
        }
        let tab = (pages.object(forKey: frontend) as? BrowserWebView)?.owner
        tabTokens[ObjectIdentifier(frontend)] = tab?.changed.observe { [weak frontend, weak tab] change in
            guard case .developer = change, let frontend else { return }
            showDeviceMode(in: frontend)
            // Remembered while the inspector is open, as Chrome remembers its device mode for the next DevTools.
            if let tab, tab.isDevelopment, let page = tab.webView, WebInspector.isVisible(page) { opensInDeviceMode = tab.developerInEffect.size != nil }
        }
        if let page = pages.object(forKey: frontend) { inspected.add(page) }
        // A detached inspector's own window closing closes it.
        if windowCloseWatch == nil {
            windowCloseWatch = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { _ in
                DispatchQueue.main.async { MainActor.assumeIsolated { noteClosed() } }
            }
        }
        openInDeviceMode(frontend)
    }

    /// An inspector may have closed: ⌥⌘I, its close button, its window. The page of each that did leaves device mode
    /// with it, and whether it was in it is remembered for the next inspector, as Chrome's DevTools do.
    static func noteClosed() {
        for page in inspected.allObjects where !WebInspector.isVisible(page) {
            inspected.remove(page)
            guard let tab = (page as? BrowserWebView)?.owner, tab.isDevelopment else { continue }
            opensInDeviceMode = tab.developer.size != nil
            tab.developer.size = nil
        }
    }

    private static let deviceModeKey = "InspectorOpensInDeviceMode"
    /// Whether the inspector opens with the page in device mode (a size of its own, `DeviceToolbar`): as the page last
    /// was while an inspector was open, or as it closed, as Chrome's DevTools do. Off until device mode is first used.
    static var opensInDeviceMode: Bool {
        get { DeveloperTools.defaults.bool(forKey: deviceModeKey) }
        set { DeveloperTools.defaults.set(newValue, forKey: deviceModeKey) }
    }

    /// The inspector came up: the page in device mode, if that's how the last one was left. Only on a development site,
    /// where a page can have a size; elsewhere the device button turns Developer Mode on first, which is yours to ask.
    private static func openInDeviceMode(_ frontend: WKWebView) {
        guard opensInDeviceMode, let page = pages.object(forKey: frontend) as? BrowserWebView, let tab = page.owner,
              tab.isDevelopment, tab.developer.size == nil,
              let controller = page.window?.windowController as? BrowserWindowController, tab === controller.selectedTab else { return }
        controller.togglePageSize(nil)
    }

    /// Kavoom's own symbols for the inspector's buttons that have one in Kavoom, as image URLs it masks in its glyphs' color:
    /// the device button with Page Size's, Inspect Element with Kavoom's.
    private static let icons: [String: String] = [
        "device": DeveloperTool.sizeFill.symbol, "inspect": DeveloperTool.inspect.symbol,
    ].compactMapValues { symbolURL($0) }

    /// A symbol drawn into a 16-point square at twice the size, as a PNG data URL: only its shape counts, as a mask.
    private static func symbolURL(_ name: String) -> String? {
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .regular)),
              let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 32, pixelsHigh: 32, bitsPerSample: 8, samplesPerPixel: 4,
                                            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        bitmap.size = NSSize(width: 16, height: 16)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let size = image.size, scale = min(16 / size.width, 16 / size.height, 1)
        let drawn = NSSize(width: size.width * scale, height: size.height * scale)
        image.draw(in: NSRect(x: (16 - drawn.width) / 2, y: (16 - drawn.height) / 2, width: drawn.width, height: drawn.height))
        NSGraphicsContext.restoreGraphicsState()
        return bitmap.representation(using: .png, properties: [:]).map { "data:image/png;base64," + $0.base64EncodedString() }
    }

    /// Tells the interface whether its page has a size of its own, for the device button's state.
    private static func showDeviceMode(in frontend: WKWebView) {
        let tab = (pages.object(forKey: frontend) as? BrowserWebView)?.owner
        let on = tab?.developerInEffect.size != nil
        frontend.callAsyncJavaScript("window.__mnInspectorTweaks?.setDeviceMode?.(on)", arguments: ["on": on], in: nil,
                                     in: .page, completionHandler: nil)
    }

    /// What the interface asked: its device button was pressed, as Chrome's device toolbar button.
    fileprivate static func received(_ body: Any, from frontend: WKWebView?) {
        guard let frontend, let action = (body as? [String: Any])?["action"] as? String,
              let page = pages.object(forKey: frontend) as? BrowserWebView, let tab = page.owner,
              let controller = page.window?.windowController as? BrowserWindowController else { return }
        if action == "toggleDeviceMode" { controller.toggleDeviceMode(for: tab) }
    }

    #if DEBUG
    /// Puts the CSS at `path` in place of the app's copy in every open inspector, for working on the theme without a
    /// rebuild (`kavoomctl inspector css <path>`).
    static func reload(from path: String) {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { debugLog("inspector css: can't read \(path)"); return }
        css = text
        refresh()
    }

    /// Runs the JS at `path` in every open inspector in place of the app's copy (`kavoomctl inspector tweaks <path>`).
    static func reloadTweaks(from path: String) {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { debugLog("inspector tweaks: can't read \(path)"); return }
        tweaks = text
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

/// Messages from the inspector's interface (`InspectorTheming.listen`).
private final class InspectorMessages: NSObject, WKScriptMessageHandler {
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        MainActor.assumeIsolated { InspectorTheming.received(message.body, from: message.webView) }
    }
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
