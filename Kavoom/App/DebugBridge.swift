import AppKit
import WebKit

#if DEBUG
/// Holds up the thread that lays it out or draws it (`swipestall`).
nonisolated private final class StallLayer: CALayer {
    nonisolated(unsafe) var stall: TimeInterval = 0
    nonisolated(unsafe) var laysOut = false

    private func hold() {
        let began = ProcessInfo.processInfo.systemUptime
        while ProcessInfo.processInfo.systemUptime - began < stall {}
        stall = 0
    }
    override func layoutSublayers() { if laysOut { hold() } }
    override func display() { hold() }
}
#endif

/// Debug builds only: lets scripts drive the UI (for screenshots and testing) via distributed notifications.
/// `xcrun swift -e` or the bundled `zz` script posts "app.mn.debug" with a command string.
enum DebugBridge {
    #if DEBUG
    static var hovered: [NSView] = []
    /// KAVOOM_MUTE_ALL=1: every tab's page is muted from the moment its web view is made, and nothing plays until
    /// asked, so a test copy can open video pages without a sound.
    static let mutesEverything = ProcessInfo.processInfo.environment["KAVOOM_MUTE_ALL"] == "1"
    private static var scrollLog: [String] = []
    private static var dragTimer: Timer?
    /// A pane carried by `panedrag`, and where it is now (on screen).
    private static var debugPaneDrag: PaneDrag?
    private static var debugPaneDragPoint: NSPoint?

    /// Events `rowdrag` has yet to post, each at its time (system uptime). A timer in the common modes posts them: the
    /// command runs in a block on the main queue, which takes no other block until the drag it starts is over.
    private static var pendingPosts: [(at: TimeInterval, post: () -> Void)] = []
    private static var postTimer: Timer?

    private static func postInTime(_ steps: [(at: TimeInterval, post: () -> Void)]) {
        pendingPosts = steps
        postTimer?.invalidate()
        let timer = Timer(timeInterval: 0.004, repeats: true) { timer in
            let done = MainActor.assumeIsolated { () -> Bool in
                let now = ProcessInfo.processInfo.systemUptime
                while let next = pendingPosts.first, next.at <= now {
                    pendingPosts.removeFirst()
                    next.post()
                }
                guard pendingPosts.isEmpty else { return false }
                postTimer = nil
                return true
            }
            if done { timer.invalidate() }
        }
        RunLoop.main.add(timer, forMode: .common)
        postTimer = timer
    }

    /// A gesture's events, each at its time after now, kept by a thread of their own as a trackpad's are. Not
    /// `asyncAfter`, whose leeway is a tenth of the wait: a second into a gesture its events came in clumps, and the
    /// frames with none in them looked like frames the app had dropped.
    private static func sendInTime(_ steps: [(after: TimeInterval, send: @MainActor () -> Void)]) {
        nonisolated(unsafe) let steps = steps
        let thread = Thread {
            var base = mach_timebase_info_data_t()
            mach_timebase_info(&base)
            let start = mach_absolute_time()
            for step in steps {
                mach_wait_until(start + UInt64(step.after * 1e9 * Double(base.denom) / Double(base.numer)))
                CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue) { MainActor.assumeIsolated { step.send() } }
                CFRunLoopWakeUp(CFRunLoopGetMain())
            }
        }
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    /// `rowdrag`'s pick-up, made from a timer once the command's main-queue block is over rather than inside it, so what
    /// the drag puts off on the main queue (a split offered after a moment's rest) runs during it, as for a real one.
    private static var pendingPick: (() -> Void)?

    private static func pickUpSoon(_ pick: @escaping () -> Void) {
        pendingPick = pick
        RunLoop.main.add(Timer(timeInterval: 0, repeats: false) { _ in
            MainActor.assumeIsolated {
                let pick = pendingPick
                pendingPick = nil
                pick?()
            }
        }, forMode: .common)
    }

    /// A mouse event at a point in a window, posted to this app alone (`rowdrag`).
    private static func postMouse(_ type: NSEvent.EventType, at point: NSPoint, option: Bool, window: Int) {
        guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: option ? [.option] : [], timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: window, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1) else { return }
        NSApp.postEvent(event, atStart: false)
    }

    /// The layers of the last `layertree`, by number, and those `layeroff` hid.
    private static var debugLayers: [CALayer] = []
    private static var debugLayersOff: [CALayer] = []

    static func recordScroll(_ event: NSEvent) {
        scrollLog.append(String(format: "%.3f phase=%lu mom=%lu dx=%.1f dy=%.1f precise=%d swipeEnabled=%d",
                                event.timestamp, event.phase.rawValue, event.momentumPhase.rawValue,
                                event.scrollingDeltaX, event.scrollingDeltaY, event.hasPreciseScrollingDeltas ? 1 : 0,
                                NSEvent.isSwipeTrackingFromScrollEventsEnabled ? 1 : 0))
        if scrollLog.count > 300 { scrollLog.removeFirst(scrollLog.count - 300) }
    }

    /// `gesturerec start`: every scroll over the sidebar from now on, as the trackpad sent it, with what the sidebar
    /// made of it (handled, and its swipe state after); `gesturerec stop <path>` writes them as JSON lines.
    private static var gestureLog: [String]?

    static func recordGesture(_ event: NSEvent, handled: Bool, state: String) {
        guard gestureLog != nil else { return }
        gestureLog?.append(String(format: #"{"t":%.4f,"phase":%lu,"mom":%lu,"dx":%.2f,"dy":%.2f,"precise":%d,"handled":%d,"state":"%@"}"#,
                                  event.timestamp, event.phase.rawValue, event.momentumPhase.rawValue, event.scrollingDeltaX,
                                  event.scrollingDeltaY, event.hasPreciseScrollingDeltas ? 1 : 0, handled ? 1 : 0, state))
    }
    #endif

    static func start() {
        #if DEBUG
        // A second debug copy listens on its own channel, so commands for one never reach the other.
        let channel = ProcessInfo.processInfo.environment["KAVOOM_DEBUG_CHANNEL"].flatMap { $0.isEmpty ? nil : $0 } ?? "app.mn.debug"
        // Delivered even while the copy isn't the active app: macOS holds back distributed notifications for an app
        // in the background, and a copy launched behind the app you're using never becomes active by itself.
        DistributedNotificationCenter.default().addObserver(Listener.shared, selector: #selector(Listener.received(_:)),
                                                            name: .init(channel), object: nil, suspensionBehavior: .deliverImmediately)
        // KAVOOM_DEBUG_COMMANDS: commands to run once launched, split by " ;; ", one every 1.5 s after a short wait,
        // for when the Mac doesn't pass notifications along.
        let script = ProcessInfo.processInfo.environment["KAVOOM_DEBUG_COMMANDS"] ?? ""
        for (i, command) in script.components(separatedBy: " ;; ").filter({ !$0.isEmpty }).enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 4 + Double(i) * 1.5) { MainActor.assumeIsolated { run(command) } }
        }
        #endif
    }

    #if DEBUG
    private final class Listener: NSObject {
        static let shared = Listener()
        @objc func received(_ note: Notification) {
            let command = (note.object as? String) ?? ""
            DispatchQueue.main.async { MainActor.assumeIsolated { DebugBridge.run(command) } }
        }
    }
    #endif

    #if DEBUG
    /// mini [url], miniquick [text], miniquickenter, miniquickesc, minibar [text], miniext <url>, minisetting on|off,
    /// minitype <text>, minimove, miniclose, minifind [text|close], miniopenin [name], minicopy, miniresize <w> <h>,
    /// minimenu <char> [cmd|shift|ctrl|opt...], ministate <path> (JSON), minishot <path> (PNG; web content may be
    /// blank), miniclosebrowsers, minijs <script>, miniesc, miniquit, miniask notifications, minianswer
    /// allow|always|alternate|deny|notnow, minisave save|notnow, minieval <path> <script>, miniswipe <dx> [slow]
    /// [noend], miniborderless on|off. Without a mini window, miniask and minianswer use the front browser window.
    /// pageprobe <path> [mark]: each tab's page state as JSON; `mark` tags live pages so a later probe shows which
    /// reloaded.
    private static func pageProbe(_ arg: String) {
        let f = arg.split(separator: " ").map(String.init)
        guard let path = f.first else { return }
        let mark = f.dropFirst().first == "mark"
        let script = (mark ? "window.__zzMark = window.__zzMark || Date.now();" : "") + """
        JSON.stringify({ mark: window.__zzMark || null, origin: performance.timeOrigin,
          nav: (performance.getEntriesByType('navigation')[0] || {}).type || null, y: scrollY,
          visibility: document.visibilityState, href: location.href })
        """
        var rows: [[String: Any]] = []
        let group = DispatchGroup()
        for controller in WindowManager.shared.controllers {
            for tab in controller.tabManager.allTabs {
                var row: [String: Any] = ["title": tab.displayTitle, "favorite": tab.isFavorite, "selected": tab === controller.tabManager.selectedTab,
                                          "space": Library.shared.space(tab.spaceID)?.name ?? "", "alive": tab.webView != nil,
                                          "frozen": tab.isFrozen, "frozenPid": tab.debugFrozenWebView.flatMap { EnergyWatch.processID(of: $0) } ?? -1]
                guard let webView = tab.webView else { rows.append(row); continue }
                row["webView"] = "\(ObjectIdentifier(webView).hashValue)"
                row["pid"] = EnergyWatch.processID(of: webView) ?? -1
                row["inWindow"] = webView.window != nil
                row["inSight"] = webView.isInSight
                group.enter()
                webView.evaluateJavaScript(script) { result, _ in
                    row["page"] = result as? String ?? "no answer"
                    rows.append(row)
                    group.leave()
                }
            }
        }
        group.notify(queue: .main) {
            if let data = try? JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted, .sortedKeys]) { try? data.write(to: URL(fileURLWithPath: path)) }
        }
    }

    /// webapp install (the Install as App sheet over the front tab), webapp confirm|cancel (its answer),
    /// webapp open|close <id> (as the app's small app asks), webapp remove <id>, webapp closeall, webapp removeall, webapp state <path> (JSON: the list,
    /// the open windows), webapp settings (Settings › General), webapp toolbar on|off (the first app's), webapp front |
    /// browserfront (the menu bar for that window in front), webapp menukey <char> (⌘<char>'s item, run), webapp menu
    /// <path> (the menu bar's items), webapp sidebutton <back|forward> x y (in the first app's window).
    private static func runWebApp(_ arg: String) {
        let f = arg.split(separator: " ", maxSplits: 1).map(String.init)
        let rest = f.count > 1 ? f[1] : ""
        switch f.first ?? "" {
        case "install":
            if let controller = WindowManager.shared.keyController ?? WindowManager.shared.controllers.first { controller.installAsApp(nil) }
        case "confirm": WebAppInstallSheet.current?.debugAnswer(true)
        case "cancel": WebAppInstallSheet.current?.debugAnswer(false)
        case "open": WebAppStore.handle(WebAppLink.make(.open, id: rest))
        case "close": WebAppStore.handle(WebAppLink.make(.close, id: rest))
        case "remove": WebAppStore.shared.remove(rest)
        case "closeall": WebAppWindowController.all.forEach { $0.window?.close() }
        case "sidebutton": if let window = WebAppWindowController.all.first?.window { sendSideButton(rest, to: window) }
        case "removeall": WebAppStore.shared.apps.forEach { WebAppStore.shared.remove($0.id) }
        case "toolbar":
            // toolbar on|off: the first app's toolbar, as Settings' switch sets it.
            if let app = WebAppStore.shared.apps.first { WebAppStore.shared.setShowsToolbar(rest == "on", for: app.id) }
        case "front":
            // front: the menu bar as it is with the first app's window in front (a copy behind other apps never
            // becomes key on its own).
            WebAppMenuBar.shared?.follow(WebAppWindowController.all.first?.window)
        case "browserfront":
            WebAppMenuBar.shared?.follow(WindowManager.shared.controllers.first?.window)
        case "menukey":
            // menukey <char>: what ⌘<char> does in the menu bar now: its item's action, sent as the menu would, to the
            // key window or, with none (behind other apps), the first app's window.
            func find(_ menu: NSMenu) -> NSMenuItem? {
                for item in menu.items {
                    if let sub = item.submenu, let found = find(sub) { return found }
                    if item.keyEquivalent == rest, item.keyEquivalentModifierMask.intersection(.deviceIndependentFlagsMask) == .command { return item }
                }
                return nil
            }
            guard let item = NSApp.mainMenu.flatMap(find), let action = item.action else { debugLog("webapp menukey \(rest): no item"); break }
            let target: Any? = item.target ?? (NSApp.keyWindow == nil && !NSApp.responds(to: action) ? WebAppWindowController.all.first : nil)
            debugLog("webapp menukey \(rest): \(item.title) \(action) -> \(NSApp.sendAction(action, to: target, from: item))")
        case "menu":
            // menu <path>: the menu bar's titles, each item with its action, indented under its menu.
            var lines: [String] = []
            func list(_ menu: NSMenu, _ depth: Int) {
                for item in menu.items where !item.isSeparatorItem {
                    let keys = item.keyEquivalent.isEmpty ? "" : " [\(item.keyEquivalentModifierMask.contains(.option) ? "⌥" : "")\(item.keyEquivalentModifierMask.contains(.shift) ? "⇧" : "")⌘\(item.keyEquivalent)]"
                    lines.append(String(repeating: "  ", count: depth) + item.title + keys + (item.action.map { " <\(NSStringFromSelector($0))>" } ?? "") + (item.isHidden ? " (hidden)" : ""))
                    if let sub = item.submenu { list(sub, depth + 1) }
                }
            }
            if let main = NSApp.mainMenu { list(main, 0) }
            try? lines.joined(separator: "\n").write(toFile: rest, atomically: true, encoding: .utf8)
        case "settings":
            if let controller = WindowManager.shared.keyController ?? WindowManager.shared.controllers.first { SettingsPage.open(.general, in: controller) }
        case "state":
            let apps: [[String: Any]] = WebAppStore.shared.apps.map {
                ["id": $0.id, "name": $0.name, "url": $0.url.absoluteString, "bundle": $0.bundlePath,
                 "running": !WebAppStore.runningLauncher(of: $0.id).isEmpty]
            }
            let state: [String: Any] = ["apps": apps, "windows": WebAppWindowController.all.map(\.debugState), "folder": WebApps.folder.path,
                                        "browserWindows": WindowManager.shared.controllers.count, "sessionWaiting": WindowManager.shared.sessionWaiting,
                                        "frontmost": NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "", "active": NSApp.isActive]
            if let data = try? JSONSerialization.data(withJSONObject: state, options: [.prettyPrinted, .sortedKeys]) { try? data.write(to: URL(fileURLWithPath: rest)) }
        default: break
        }
    }

    /// `<back|forward> x y`: a mouse's side button pressed and let go at a point (window points, top left origin),
    /// handed to the window as the press and release would arrive.
    private static func sendSideButton(_ arg: String, to window: NSWindow) {
        let f = arg.split(separator: " ").map(String.init)
        guard f.count >= 3, let x = Double(f[1]), let y = Double(f[2]) else { return }
        let screen = window.convertPoint(toScreen: NSPoint(x: x, y: window.frame.height - y))
        let location = CGPoint(x: screen.x, y: (NSScreen.screens.first?.frame.height ?? 0) - screen.y)
        let button = CGMouseButton(rawValue: f[0] == "forward" ? 4 : 3) ?? .center
        for type in [CGEventType.otherMouseDown, .otherMouseUp] {
            guard let cg = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: location, mouseButton: button),
                  let event = NSEvent(cgEvent: cg) else { continue }
            let start = CACurrentMediaTime()
            window.sendEvent(event)
            debugLog("sidebutton \(f[0]) \(type == .otherMouseDown ? "down" : "up") button \(event.buttonNumber) took \(Int((CACurrentMediaTime() - start) * 1000)) ms")
        }
    }

    private static func runMini(_ name: String, _ arg: String) {
        let mini = MiniWindowController.all.last
        switch name {
        case "mini":
            if let url = URL(string: arg), !arg.isEmpty { MiniWindowController.open(url: url) } else { MiniQuickOpen.toggle() }
        case "miniquick":
            if !MiniQuickOpen.isShown { MiniQuickOpen.toggle() }
            if !arg.isEmpty { MiniQuickOpen.current?.debugBar.debugType(arg) }
        case "miniquickenter": MiniQuickOpen.current?.debugBar.debugEnter()
        case "miniquickesc": MiniQuickOpen.current?.debugBar.debugEscape()
        case "minibar": mini?.debugBar(arg)
        case "miniesc2":
            // A real Esc through the event path: the page first, then Kavoom Mini if the page left it alone.
            if let window = mini?.window, let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                                    windowNumber: window.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                                                                    isARepeat: false, keyCode: 53) {
                window.makeKeyAndOrderFront(nil)
                NSApp.postEvent(e, atStart: false)
            }
        case "miniext": if let url = URL(string: arg) { WindowManager.shared.openExternal(url) }
        case "minisetting": MiniWindowController.opensExternalLinks = arg == "on"
        case "minitype": mini?.debugEnter(arg)
        case "minimove": mini?.openInKavoom()
        case "miniopenin": mini?.debugOpenIn(arg)
        case "mininote": mini?.debugLinksNote(arg)
        case "minicopy": mini?.copyPageURL(nil)
        case "minisite": mini?.showSiteControls()
        case "minifind": mini?.debugFind(arg)
        case "miniresize":
            let n = arg.split(separator: " ").compactMap { Double($0) }
            if n.count == 2, let window = mini?.window {
                var frame = window.frame
                frame.origin.y += frame.height - n[1]
                frame.size = NSSize(width: n[0], height: n[1])
                window.setFrame(frame, display: true)
            }
        case "miniswipe":
            // miniswipe <dx per step> [slow] [noend]: `swipe page`, over the mini page.
            guard let window = mini?.window else { break }
            sendSwipe(arg, to: window, at: NSPoint(x: window.frame.width / 2, y: window.frame.height / 2))
        case "miniborderless": BrowserRootView.isBorderless = arg == "on"
        case "miniclose": mini?.window?.performClose(nil)
        case "miniclosebrowsers": WindowManager.shared.controllers.forEach { $0.window?.performClose(nil) }
        case "minisidebutton": if let window = mini?.window { sendSideButton(arg, to: window) }
        case "minijs": mini?.tab.webView?.evaluateJavaScript(arg, completionHandler: nil)
        case "miniesc": mini?.debugEscape()
        case "miniquit": NSApp.terminate(nil)
        case "miniask":
            // miniask notifications: the question a page's Notification.requestPermission() asks, without the click
            // it needs first.
            let browser = WindowManager.shared.keyController ?? WindowManager.shared.controllers.first
            guard let tab = mini?.tab ?? browser?.tabManager.selectedTab, let origin = SiteOrigin.of(tab.url) else { break }
            let window = mini?.window ?? browser?.window
            Task {
                let answer = await SitePermissions.requestNotifications(origin: origin, window: window, isPrivate: tab.isPrivate, tab: tab)
                debugLog("miniask \(arg): \(answer.map { $0 ? "allowed" : "not allowed" } ?? "put off")")
            }
        case "minianswer":
            guard let host: PromptHost = mini ?? WindowManager.shared.keyController ?? WindowManager.shared.controllers.first else { break }
            let answer: PermissionAnswer?
            switch arg {
            case "allow": answer = PermissionAnswer(action: "allow", remember: false)
            case "always": answer = PermissionAnswer(action: "allow", remember: true)
            case "alternate": answer = PermissionAnswer(action: "screen", remember: false)
            case "deny": answer = PermissionAnswer(action: "deny", remember: false)
            default: answer = nil
            }
            PermissionPrompt.debugAnswer(answer, in: host)
        case "minisave": SavePasswordPrompt.debugAnswer(saved: arg == "save")
        case "minieval":
            // minieval <path> <script>: the script's result (it may await), written to the file.
            let f = arg.split(separator: " ", maxSplits: 1).map(String.init)
            guard f.count == 2, let webView = mini?.tab.webView else { break }
            Task {
                let result = try? await webView.callAsyncJavaScript(f[1], arguments: [:], in: nil, contentWorld: .page)
                try? String(describing: result ?? "nil").write(toFile: f[0], atomically: true, encoding: .utf8)
            }
        case "minimenu":
            let f = arg.split(separator: " ").map(String.init)
            guard let ch = f.first, let window = mini?.window else { break }
            var flags: NSEvent.ModifierFlags = []
            for m in f.dropFirst() {
                switch m { case "cmd": flags.insert(.command); case "shift": flags.insert(.shift); case "ctrl": flags.insert(.control); case "opt": flags.insert(.option); default: break }
            }
            func find(in menu: NSMenu) -> NSMenuItem? {
                for item in menu.items {
                    if let sub = item.submenu, let found = find(in: sub) { return found }
                    if item.keyEquivalent == ch, item.keyEquivalentModifierMask.intersection(.deviceIndependentFlagsMask) == flags, item.action != nil { return item }
                }
                return nil
            }
            guard let item = NSApp.mainMenu.flatMap(find(in:)), let action = item.action else { debugLog("minimenu \(arg): no item"); break }
            var responder: NSResponder? = window.firstResponder ?? window
            while let r = responder, !r.responds(to: action) { responder = r.nextResponder }
            let delegate = (NSApp.delegate as AnyObject?).flatMap { $0.responds(to: action) ? $0 : nil }
            let target: AnyObject? = responder ?? (NSApp.responds(to: action) ? NSApp : delegate)
            // No target: dimmed, as for a real key.
            let enabled = target != nil && ((target as? NSMenuItemValidation)?.validateMenuItem(item) ?? true)
            if enabled { NSApp.sendAction(action, to: target, from: item) }
            debugLog("minimenu \(arg): item=\(item.title) target=\(target.map { "\(type(of: $0))" } ?? "nil") enabled=\(enabled)")
        case "ministate":
            let minis: [[String: Any]] = MiniWindowController.all.map { m in
                let f = m.window?.frame ?? .zero
                return ["frame": [f.minX, f.minY, f.width, f.height], "url": m.tab.url?.absoluteString ?? "", "title": m.window?.title ?? "",
                        "windowNumber": m.window?.windowNumber ?? 0,
                        "key": m.window?.isKeyWindow == true, "visible": m.window?.isVisible == true, "debug": m.debugState,
                        "screen": m.window?.screen.map { [$0.visibleFrame.minX, $0.visibleFrame.minY, $0.visibleFrame.width, $0.visibleFrame.height] } ?? []]
            }
            let windows: [[String: Any]] = WindowManager.shared.controllers.map { c in
                ["tabs": c.tabManager.tabs(in: c.tabManager.currentSpaceID).map { $0.url?.absoluteString ?? "" },
                 "selected": c.tabManager.selectedTab?.url?.absoluteString ?? "",
                 "key": c.window?.isKeyWindow == true, "visible": c.window?.isVisible == true,
                 "pageShown": c.selectedWebView.map { $0.window === c.window } ?? false]
            }
            let saved = JSONStore.load(SessionState.self, from: Paths.session)?.windows.map { $0.spaces.flatMap { $0.tabs.compactMap { $0.url?.absoluteString } } } ?? []
            var json: [String: Any] = ["minis": minis, "windows": windows, "savedTabs": saved, "setting": MiniWindowController.opensExternalLinks]
            if let quick = MiniQuickOpen.current {
                let f = quick.debugPanelFrame
                json["quickOpen"] = ["windowNumber": quick.window?.windowNumber ?? 0, "visible": quick.window?.isVisible == true,
                                     "key": quick.window?.isKeyWindow == true, "bar": [f.minX, f.minY, f.width, f.height]]
            }
            json["browserWindowNumbers"] = WindowManager.shared.controllers.map { $0.window?.windowNumber ?? 0 }
            // The questions on screen, and which window each is in.
            if let mini { json["permissionInMini"] = PermissionPrompt.debugShowing(in: mini) ?? "" }
            json["permissionInBrowsers"] = WindowManager.shared.controllers.map { PermissionPrompt.debugShowing(in: $0) ?? "" }
            json["permissionButtons"] = WindowManager.shared.controllers.map { PermissionPrompt.debugButtons(in: $0) }
            if let save = SavePasswordPrompt.debugShowing {
                json["savePrompt"] = save.text
                json["savePromptInMini"] = save.window != nil && save.window === mini?.window
            }
            // Only a test vault is ever read here, never the person's passwords.
            let path = arg
            Task {
                if PasswordStore.isTestVault { json["testVault"] = ((try? await PasswordStore.shared.all()) ?? []).map { "\($0.origin.host) \($0.username)" } }
                if let data = try? JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted]) { try? data.write(to: URL(fileURLWithPath: path)) }
            }
        case "minishot":
            guard let view = mini?.window?.contentView?.superview, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { break }
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: arg))
        default: break
        }
    }

    /// A synthetic two-finger horizontal swipe, `arg` as `swipe` takes it, sent to `window` at `point` (window
    /// coordinates) the way the trackpad's events arrive. Only to this window: nothing goes to the system.
    private static func sendSwipe(_ arg: String, to window: NSWindow, at point: NSPoint) {
        let parts = arg.split(separator: " ")
        guard let first = parts.first, let dx = Int32(first) else { return }
        let phaseless = parts.contains("nophase")
        let screenPoint = window.convertPoint(toScreen: point)
        let flipped = CGPoint(x: screenPoint.x, y: (NSScreen.screens.first?.frame.height ?? 0) - screenPoint.y)
        var phases: [Int64] = [1]
        phases += Array(repeating: 2, count: parts.contains("slow") ? 48 : 12)
        if !parts.contains("noend") { phases.append(4) }
        for (i, phase) in phases.enumerated() {
            let d: Int32 = phase == 2 ? dx : 0
            guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: d, wheel3: 0) else { continue }
            cg.location = flipped
            cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: phaseless ? 0 : phase)
            cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            cg.setDoubleValueField(.scrollWheelEventPointDeltaAxis2, value: Double(d))
            cg.timestamp = CGEventTimestamp(DispatchTime.now().uptimeNanoseconds) + UInt64(i) * 16_000_000
            if let event = NSEvent(cgEvent: cg) {
                DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.016) { window.sendEvent(event) }
            }
        }
    }

    /// One event of a trackpad flick: when, its gesture and momentum phases (CGEvent's values), and how far it moves.
    struct FlickStep { var time: Double; var phase: Int64; var momentum: Int64; var dx: Double }

    /// A two-finger flick as a trackpad reports it, at 120 events a second: the fingers speed up over 60% of
    /// `seconds` and travel 42% of `width`, lift, and momentum dies away over the rest. Positive dx moves right.
    static func flick(width: Double, seconds: Double, rate: Double = 120) -> [FlickStep] {
        let dt = 1 / rate, fingers = seconds * 0.6, coast = seconds - fingers, distance = width * 0.42
        let n = max(3, Int((fingers / dt).rounded()))
        // Ease-in: still at the start, fastest as the fingers lift.
        let travel = { (u: Double) in distance * (1 - cos(u * .pi / 2)) }
        var steps = [FlickStep(time: 0, phase: 1, momentum: 0, dx: 0)]
        for k in 1...n { steps.append(FlickStep(time: Double(k) * dt, phase: 2, momentum: 0, dx: travel(Double(k) / Double(n)) - travel(Double(k - 1) / Double(n)))) }
        let lift = Double(n + 1) * dt
        steps.append(FlickStep(time: lift, phase: 4, momentum: 0, dx: 0))
        // The fingers' speed as they lift, points a second, which momentum carries on from.
        let speed = distance * .pi / 2 / fingers
        let m = max(2, Int((coast / dt).rounded()))
        for j in 1...m {
            let last = j == m
            steps.append(FlickStep(time: lift + Double(j) * dt, phase: 0, momentum: j == 1 ? 1 : last ? 3 : 2,
                                   dx: last ? 0 : speed * dt * exp(-Double(j) * dt / (coast / 3))))
        }
        return steps
    }

    /// The fingers a flick's events come of, as the trackpad's own thread gives them to `SwipeFollower`: 5.2 points a
    /// millimetre.
    /// `speedsUp`: more the faster they go, from 2 points to 8, as the Mac's tracking speed has it.
    private static func pretendFingers(_ steps: [FlickStep], sign: Double, speedsUp: Bool = false, for follower: SwipeFollower) {
        let start = ProcessInfo.processInfo.systemUptime
        Thread.detachNewThread {
            var x = 60.0
            for (index, step) in steps.enumerated() {
                let wait = start + step.time - ProcessInfo.processInfo.systemUptime
                if wait > 0 { Thread.sleep(forTimeInterval: wait) }
                x += step.dx * sign / (speedsUp ? 2 + 6 * min(1, step.dx * 120 / 1500) : 5.2)
                follower.touched(device: 7, fingers: index == steps.count - 1 ? 0 : 2, x: CGFloat(x), at: ProcessInfo.processInfo.systemUptime)
            }
        }
    }

    /// Sends `flick` to the window's own event handling, each event made as it's due, so the sidebar sees the times
    /// and speeds a trackpad gives. Nothing goes to the system.
    private static func sendFlick(toNext: Bool, seconds: Double, width: CGFloat, to window: NSWindow, at point: NSPoint,
                                  inWindow: Bool = false, vertical: Bool = false, rest: Double = 0, deliver: ((NSEvent) -> Void)? = nil) {
        let screenPoint = window.convertPoint(toScreen: point)
        let flipped = CGPoint(x: screenPoint.x, y: (NSScreen.screens.first?.frame.height ?? 0) - screenPoint.y)
        // Fingers moving left bring in the next space.
        let sign: Double = toNext ? -1 : 1
        let start = DispatchTime.now()
        // The event carries whole points: what's rounded off goes into the next one, so a slow flick still gets there.
        var carried = 0.0
        // How late each event was handled, against when the trackpad would have sent it: what the fingers feel as
        // the app not following them (logged as `flick late`).
        var late: [Double] = []
        var steps = flick(width: Double(max(width, 1)), seconds: max(seconds, 0.1))
        // The fingers rest first (`mayBegin`), as they do on a trackpad.
        if rest > 0 { steps = [FlickStep(time: 0, phase: 128, momentum: 0, dx: 0)] + steps.map { var step = $0; step.time += rest; return step } }
        var sends: [(after: TimeInterval, send: @MainActor () -> Void)] = []
        for (index, step) in steps.enumerated() {
            let dx = (step.dx * sign + carried).rounded()
            carried += step.dx * sign - dx
            sends.append((step.time, {
                // Only while the fingers are on: momentum after the lift is swallowed whatever its pace.
                let due = Double(start.uptimeNanoseconds) / 1e9 + step.time
                if step.momentum == 0 { late.append(max(0, (Double(DispatchTime.now().uptimeNanoseconds) / 1e9 - due) * 1000)) }
                if index == steps.count - 1 {
                    let sorted = late.sorted()
                    debugLog(String(format: "flick late: max %.0f ms, p90 %.0f ms, %d of %d over 8 ms", sorted.last ?? 0,
                                    sorted[min(sorted.count - 1, sorted.count * 9 / 10)], sorted.filter { $0 > 8 }.count, sorted.count))
                }
                guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: vertical ? Int32(dx.rounded()) : 0, wheel2: vertical ? 0 : Int32(dx.rounded()), wheel3: 0) else { return }
                cg.location = flipped
                // inWindow: the event names the window, so it lands at `point` in it, wherever the window is on screen.
                if inWindow {
                    cg.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(window.windowNumber))
                    cg.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(window.windowNumber))
                }
                cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: step.phase)
                cg.setIntegerValueField(.scrollWheelEventMomentumPhase, value: step.momentum)
                cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
                cg.setDoubleValueField(vertical ? .scrollWheelEventPointDeltaAxis1 : .scrollWheelEventPointDeltaAxis2, value: dx)
                // When the fingers did it, however late it's handled: as the trackpad's own say.
                cg.timestamp = CGEventTimestamp(due * 1e9)
                // An NSEvent made from a CGEvent has no window, so its place in the window is its place on screen: put
                // it on screen where `point` is in the window, so it lands there.
                if inWindow, NSEvent(cgEvent: cg)?.window == nil {
                    cg.location = CGPoint(x: point.x, y: (NSScreen.screens.first?.frame.height ?? 0) - point.y)
                }
                if let event = NSEvent(cgEvent: cg) { if let deliver { deliver(event) } else { window.sendEvent(event) } }
            }))
        }
        sendInTime(sends)
    }

    /// windowsdump <path>: every window's views, without bringing any forward (that would exit page full screen). Popup
    /// commands, which never bring the browser forward (that closes the popup): popupwinstate <path> (JSON),
    /// popupwinclick <x> <y> (points from top left), popupwintype <text> (to the key window), popupwinjs <path>
    /// <script>, popupwinesc.
    private static func popupWindow(_ name: String, _ arg: String) {
        guard #available(macOS 15.4, *) else { return }
        let popovers = Profiles.shared.all.compactMap { $0.isDefault ? $0.extensions : $0.startedExtensions }.flatMap(\.debugShownPopovers)
        let popover = popovers.last
        let window = popover?.contentViewController?.view.window
        func findWeb(_ v: NSView?) -> WKWebView? { (v as? WKWebView) ?? v?.subviews.lazy.compactMap(findWeb).first }
        let popupPage = findWeb(popover?.contentViewController?.view)
        switch name {
        case "popupwinstate":
            var webView: NSView? = window?.firstResponder as? NSView
            while let v = webView, !(v is WKWebView) { webView = v.superview }
            let state: [String: Any] = ["popovers": popovers.count, "window": window.map { "\(type(of: $0))" } ?? "none",
                                        "key": window?.isKeyWindow ?? false, "canBecomeKey": window?.canBecomeKey ?? false,
                                        "appKey": NSApp.keyWindow.map { "\(type(of: $0))" } ?? "none",
                                        "firstResponder": window?.firstResponder.map { "\(type(of: $0))" } ?? "none",
                                        "responderInWebView": webView != nil,
                                        "page": popupPage?.url?.absoluteString ?? "-",
                                        "windows": NSApp.windows.filter(\.isVisible).map { "\(type(of: $0)) key=\($0.isKeyWindow) firstResponder=\($0.firstResponder.map { "\(type(of: $0))" } ?? "none")" }]
            if let data = try? JSONSerialization.data(withJSONObject: state, options: [.prettyPrinted, .sortedKeys]) { try? data.write(to: URL(fileURLWithPath: arg)) }
        case "popupwinclick":
            let n = arg.split(separator: " ").compactMap { Double($0) }
            guard n.count == 2, let window, let content = window.contentView else { break }
            let point = NSPoint(x: n[0], y: content.frame.height - n[1])
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                    NSApp.postEvent(event, atStart: false)
                }
            }
        case "popupwintype":
            let codes: [Character: UInt16] = ["0": 29, "1": 18, "2": 19, "3": 20, "4": 21, "5": 23, "6": 22, "7": 26, "8": 28, "9": 25, "a": 0, "b": 11, "c": 8]
            let target = NSApp.keyWindow ?? window
            for ch in arg {
                for type in [NSEvent.EventType.keyDown, .keyUp] {
                    if let target, let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                                windowNumber: target.windowNumber, context: nil, characters: String(ch), charactersIgnoringModifiers: String(ch),
                                                                isARepeat: false, keyCode: codes[ch] ?? 0) {
                        NSApp.postEvent(event, atStart: false)
                    }
                }
            }
        case "popupwinesc":
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                if let window, let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                            windowNumber: window.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                                                            isARepeat: false, keyCode: 53) {
                    window.sendEvent(event)
                }
            }
        case "popupwinjs":
            let f = arg.split(separator: " ", maxSplits: 1).map(String.init)
            guard f.count == 2, let webView = popupPage else {
                debugLog("popupwinjs: no popup"); break
            }
            webView.evaluateJavaScript(f[1]) { result, error in
                try? "\(result.map { "\($0)" } ?? "nil") \(error.map { "\($0)" } ?? "")".write(toFile: f[0], atomically: true, encoding: .utf8)
            }
        default: break
        }
    }

    private static func dumpWindows(to path: String) {
        var out = ""
        func walk(_ v: NSView, _ depth: Int) {
            out += String(repeating: "  ", count: depth) + "\(type(of: v)) \(v.frame) hidden=\(v.isHidden) alpha=\(v.alphaValue)"
                + " autoresizing=\(v.translatesAutoresizingMaskIntoConstraints) constraints=\(v.constraints.count)\n"
            if depth < 8 { v.subviews.forEach { walk($0, depth + 1) } }
        }
        for window in NSApp.windows {
            out += "== \(type(of: window)) #\(window.windowNumber) \(window.frame) visible=\(window.isVisible) key=\(window.isKeyWindow) "
                + "fullScreen=\(window.styleMask.contains(.fullScreen)) level=\(window.level.rawValue) title=\(window.title)\n"
            if let frameView = window.contentView?.superview { walk(frameView, 1) }
        }
        try? out.write(toFile: path, atomically: true, encoding: .utf8)
    }

    /// The mini player, without bringing the window forward: mpstate <path> (JSON), mphover on|off (its controls, as
    /// the pointer brings them), mppress back|site|double|minimize|close|play|rewind|forward|mute|repeat|volup|voldown, mpdrag <dx> <dy> (dragged that far and
    /// let go), mpselect <index> (as `select`), mpwindow <path> (window number and process), mpeval <index> <path> <script>
    /// (the script's result in that tab's page, which it may await, written to the file).
    private static func runMiniPlayer(_ name: String, _ arg: String, in controller: BrowserWindowController) {
        let player = controller.miniPlayer
        switch name {
        case "mpstate":
            if let data = try? JSONSerialization.data(withJSONObject: player.debugState, options: [.prettyPrinted]) { try? data.write(to: URL(fileURLWithPath: arg)) }
        case "mphover": player.card?.debugHover(arg != "off")
        // mpoff: Turn Off Mini Player, from its menu.
        case "mpoff": player.turnOff()
        // mpbutton <site|minimize|close|rewind|play|forward|repeat|speaker> <hover|press|off>: one of the card's controls as the pointer has it.
        case "mpbutton":
            let f = arg.split(separator: " ").map(String.init)
            if f.count == 2 { player.card?.debugButton(f[0], f[1]) }
        // mppointer on|off: the pointer counts as on the card (for the sidebar's hover previews).
        case "mppointer": player.debugPointerOnCard = arg != "off"
        case "mppress": player.card?.debugPress(arg)
        // mpvolume on|off|<0…1>: the volume opened or closed as the pointer does it, or its line dragged to that level.
        case "mpvolume": player.card?.debugVolume(arg)
        case "mpdrag":
            let n = arg.split(separator: " ").compactMap { Double($0) }
            if n.count >= 2 { player.card?.debugDrag(dx: n[0], dy: n[1]) }
        // mpresize <edges> <dx> <dy>: those edges (l, r, t, b, or a corner as "tl") dragged that far and let go.
        case "mpresize":
            let f = arg.split(separator: " ").map(String.init)
            if f.count == 3, let dx = Double(f[1]), let dy = Double(f[2]) { player.card?.debugResize(f[0], dx: dx, dy: dy) }
        // mppan <dx> <dy> [steps]: two fingers moving it that far and lifted.
        case "mppan":
            let n = arg.split(separator: " ").compactMap { Double($0) }
            if n.count >= 2 { player.card?.debugPan(dx: n[0], dy: n[1], steps: n.count > 2 ? Int(n[2]) : 20) }
        // mpfling <vx> <vy> [dx dy] [seconds]: two fingers moving it that far (none by default), lifted going that fast (points a
        // second), having had it that long (not known by default).
        case "mpfling":
            let n = arg.split(separator: " ").compactMap { Double($0) }
            if n.count >= 2 {
                player.card?.debugPan(dx: n.count >= 4 ? n[2] : 0, dy: n.count >= 4 ? n[3] : 0, steps: 5, velocity: CGVector(dx: n[0], dy: n[1]),
                                      duration: n.count >= 5 ? n[4] : nil)
            }
        // mppinch <scale> [x y] [steps]: a pinch to that scale about that point on the card (0 to 1, the middle by default).
        case "mppinch":
            let n = arg.split(separator: " ").compactMap { Double($0) }
            if let scale = n.first {
                let point = n.count >= 3 ? CGPoint(x: n[1], y: n[2]) : CGPoint(x: 0.5, y: 0.5)
                player.card?.debugPinch(scale: scale, at: point, steps: n.count >= 4 ? Int(n[3]) : 20)
            }
        case "mpselect": controller.tabManager.select(at: Int(arg) ?? 0)
        case "mpwindow":
            if let window = controller.window {
                try? "\(window.windowNumber) \(ProcessInfo.processInfo.processIdentifier)".write(toFile: arg, atomically: true, encoding: .utf8)
            }
        case "mpeval":
            let f = arg.split(separator: " ", maxSplits: 2).map(String.init)
            let list = controller.tabManager.navigableTabs
            guard f.count == 3, let i = Int(f[0]), list.indices.contains(i), let webView = list[i].webView else { break }
            Task {
                let result = try? await webView.callAsyncJavaScript(f[2], arguments: [:], in: nil, contentWorld: .page)
                try? String(describing: result ?? "nil").write(toFile: f[1], atomically: true, encoding: .utf8)
            }
        default: break
        }
    }

    /// keepontop [mini|popup] (Window › Keep on Top for the newest Kavoom Mini or pop-up, else the front window),
    /// windowmenu [mini|popup] (Kavoom and that window in front, the Window menu shown over it for four seconds).
    /// The next menu to open closes by itself after these seconds, so a script can capture it and go on.
    private static func closeNextMenu(after seconds: Double) {
        // Kavoom's own drawn menus (the sidebar's + and its empty space) aren't tracked by AppKit: close what's open then.
        let drawn = Timer(timeInterval: seconds, repeats: false) { _ in MainActor.assumeIsolated { MenuPanel.current?.close(animated: false) } }
        RunLoop.main.add(drawn, forMode: .common)
        menuToClose = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { note in
            nonisolated(unsafe) let menu = note.object as? NSMenu
            MainActor.assumeIsolated {
                trackedMenu = menu
                if let token = menuToClose { NotificationCenter.default.removeObserver(token) }
                menuToClose = nil
            }
            let close = Timer(timeInterval: seconds, repeats: false) { _ in MainActor.assumeIsolated { trackedMenu?.cancelTracking(); trackedMenu = nil } }
            RunLoop.main.add(close, forMode: .common)
        }
    }
    private static var menuToClose: NSObjectProtocol?

    /// `drawnlog`: one line of where the list's areas and rows are drawn, then the next a frame later, till `until`.
    private static func sampleDrawn(_ list: SidebarListView, until: CFTimeInterval, lines: [String], path: String) {
        let now = CACurrentMediaTime()
        let lines = lines + [String(format: "%.3f ", now) + list.debugDrawn().sorted { $0.1.minY < $1.1.minY }
            .map { "\($0.0)=\(Int($0.1.minY))+\(Int($0.1.height))" }.joined(separator: " ")]
        guard now < until else {
            try? lines.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 60) {
            MainActor.assumeIsolated { sampleDrawn(list, until: until, lines: lines, path: path) }
        }
    }
    private static var trackedMenu: NSMenu?

    private static func runKeepOnTop(_ name: String, _ arg: String) {
        let window = arg == "mini" ? MiniWindowController.all.last?.window
            : arg == "popup" ? PopupWindowController.all.last?.window : KeepOnTop.frontWindow
        guard let window else { return }
        if name == "keepontop" { KeepOnTop.toggle(window); return }
        guard let menu = NSApp.windowsMenu, let view = window.contentView else { return }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        let close = Timer(timeInterval: 4, repeats: false) { _ in MainActor.assumeIsolated { NSApp.windowsMenu?.cancelTracking() } }
        RunLoop.main.add(close, forMode: .common)
        DispatchQueue.main.async { menu.popUp(positioning: nil, at: NSPoint(x: 80, y: view.isFlipped ? 60 : view.bounds.height - 60), in: view) }
    }

    /// Logs what the developer tools changed on a tab's page, for `devjs` and `devpage`.
    static func logDeveloperPage(of tab: Tab) {
        let script = "[navigator.userAgent.includes('iPhone') ? 'iPhone' : navigator.userAgent.includes('iPad') ? 'iPad' : navigator.userAgent.includes('Chrome') ? 'Chrome' : navigator.userAgent.includes('Firefox') ? 'Firefox' : 'Kavoom', document.title, !!document.getElementById('\(PageOutlines.styleID)'), 'img=' + (document.images[0] ? document.images[0].naturalWidth : '-'), 'sheets=' + document.styleSheets.length].join(' | ')"
        let preferences = tab.webView.map { webView in
            "styles=\(webView.configuration.preferences.value(forKey: PageStyles.key) as? Bool ?? true) imagesWanted=\(PageImages.isOff(in: webView)) imageRule=\(PageImages.isOn(in: webView))"
        } ?? "-"
        let state = tab.developer
        tab.webView?.evaluateJavaScript(script, in: nil, in: PageOutlines.world) { result in
            let page = (try? result.get()) as? String ?? "-"
            debugLog("devpage => tab=\(tab.url?.host() ?? "-") js=\(state.javaScriptOff ? "off" : "on") images=\(state.imagesOff ? "off" : "on") styles=\(state.stylesOff ? "off" : "on") ua=\(state.userAgent) outline=\(state.outlines) prefs: \(preferences) page: \(page)")
        }
    }

    static func run(_ command: String) {
        let parts = command.split(separator: " ", maxSplits: 1).map(String.init)
        guard let name = parts.first else { return }
        let arg = parts.count > 1 ? parts[1] : ""
        // Kavoom Mini windows come first: they work with no browser window open, and must not bring one forward.
        if name.hasPrefix("mini") { runMini(name, arg); return }
        if name == "windowsdump" { dumpWindows(to: arg); return }
        if name == "webapp" { runWebApp(arg); return }
        if name == "keepontop" || name == "windowmenu" { runKeepOnTop(name, arg); return }
        // mcp on|off|reset|state <path>: Settings › Automation › Let AI apps use Kavoom, Reset Key, and the server's state (JSON).
        if name == "mcp" {
            let f = arg.split(separator: " ", maxSplits: 1).map(String.init)
            switch f.first ?? "" {
            case "on": MCPService.setOn(true)
            case "off": MCPService.setOn(false)
            case "reset": MCPService.resetKey()
            case "state":
                if f.count == 2, let data = try? JSONSerialization.data(withJSONObject: MCPService.debugState, options: [.prettyPrinted, .sortedKeys]) {
                    try? data.write(to: URL(fileURLWithPath: f[1]))
                }
            default: break
            }
            return
        }
        if name == "focusstate" {
            // focusstate <path>: whether Kavoom is active, the key window, and each window's responder chain.
            var lines = ["active=\(NSApp.isActive) key=\(NSApp.keyWindow.map { "\(type(of: $0)) \($0.title)" } ?? "none")"]
            for window in NSApp.windows where window.isVisible {
                var chain: [String] = []
                var next: NSResponder? = window.firstResponder
                while let r = next, chain.count < 8 { chain.append("\(type(of: r))"); next = r.nextResponder }
                lines.append("\(type(of: window)) '\(window.title)' key=\(window.isKeyWindow) main=\(window.isMainWindow): \(chain.joined(separator: " > "))")
            }
            try? lines.joined(separator: "\n").write(toFile: arg, atomically: true, encoding: .utf8)
            return
        }
        if name == "relayout" {
            // relayout: every browser window lays its pages out again, as a resize would, without coming forward.
            WindowManager.shared.controllers.forEach { $0.root.needsLayout = true; $0.root.paneCards.forEach { $0.needsLayout = true } }
            return
        }
        guard let controller = WindowManager.shared.keyController ?? WindowManager.shared.controllers.first else { return }
        // pindrag and pindump work on the address as it is, without bringing the window forward.
        if name == "pindrag" { controller.sidebar.address.debugPinDrag(arg); return }
        if name == "pindump" { controller.sidebar.address.debugDump(to: arg); return }
        // fakepins <n>: n stand-in pinned buttons on the address, to see the layout without extensions installed.
        if name == "fakepins" {
            let symbols = ["lock.shield.fill", "c.square.fill", "bookmark.fill", "eye.slash.fill"]
            let pins = (0..<(Int(arg) ?? 2)).map { index in
                AddressView.Pin(id: "fake\(index)", image: NSImage(systemSymbolName: symbols[index % symbols.count], accessibilityDescription: nil),
                                label: "Fake \(index)", action: { _ in }, menu: { nil })
            }
            controller.sidebar.address.setPins(pins, animated: true)
            return
        }
        // pintoggle <extension id>: pins or unpins it, as the pin on its tile in Site Controls does.
        if name == "pintoggle" { controller.tabManager.profile.installs.togglePin(arg); return }
        if name == "pinhover" { SitePanel.shown?.debugHover(arg); return }
        if name.hasPrefix("mp") { runMiniPlayer(name, arg, in: controller); return }
        if name == "pageprobe" { pageProbe(arg); return }
        if name == "scrollbench" { ScrollBench.run(arg, in: controller); return }
        if name == "scrollprobe" {
            // scrollprobe <path> [seconds]: the page's scroll layer each display frame, while something else scrolls it.
            let f = arg.split(separator: " ").map(String.init)
            guard let path = f.first, let webView = controller.selectedWebView, let root = webView.layer else { return }
            let probe = ScrollProbe(root: root, path: path, seconds: f.count > 1 ? Double(f[1]) ?? 4 : 4)
            ScrollProbe.running = probe
            probe.start(in: webView)
            return
        }
        if name == "slidebench" { SlideBench.run(arg, in: controller); return }
        if name == "motionlog" { MotionLog.run(arg, in: controller); return }
        if name == "slidewait" { BrowserRootView.slideWaitsForPage = arg != "off"; return }
        // updateready <version>|off: a pretend staged update (Restart only logs); updatedismiss: the card's close
        // button; updatestate <path>: menu title and staged update (JSON).
        if name == "updateready" { Updater.shared.debugStage(arg == "off" || arg.isEmpty ? nil : arg); return }
        if name == "updatedismiss" { Updater.shared.dismissCard(); return }
        // updatesim <version> [share|preparing]: Check for Updates… with a pretend download, held at that step if
        // given.
        if name == "updatesim" {
            let f = arg.split(separator: " ").map(String.init)
            Updater.shared.debugSimulate(f.first ?? "0.9.2-beta.1", holdAt: f.count > 1 ? f[1] : nil)
            return
        }
        if name == "updatestate" {
            let readiness = Updater.shared.readiness
            let state: [String: Any] = ["menu": Updater.shared.menuTitle, "staged": readiness.staged?.version ?? "", "card": readiness.showsCard, "state": Updater.shared.cardState.map { "\($0)" } ?? "", "floats": Updater.shared.cardFloats,
                                        "shown": !controller.sidebar.updateCard.isHidden, "frame": NSStringFromRect(controller.sidebar.updateCard.frame)]
            if let data = try? JSONSerialization.data(withJSONObject: state, options: [.prettyPrinted, .sortedKeys]) { try? data.write(to: URL(fileURLWithPath: arg)) }
            return
        }
        if name == "speval" {
            // speval <path> <script>: the script's result in the side panel's page, which it may await, written to
            // the file with the panel's address; without bringing the window forward.
            let f = arg.split(separator: " ", maxSplits: 1).map(String.init)
            guard f.count == 2, let webView = controller.root.sidePanel.webView else {
                if let path = f.first { try? "no side panel".write(toFile: path, atomically: true, encoding: .utf8) }
                return
            }
            Task {
                let text: String
                do {
                    let result = try await webView.callAsyncJavaScript(f[1], arguments: [:], in: nil, contentWorld: .page)
                    text = String(describing: result ?? "nil")
                } catch { text = "error: \(error)" }
                try? "\(webView.url?.absoluteString ?? "-")\n\(text)".write(toFile: f[0], atomically: true, encoding: .utf8)
            }
            return
        }
        if name.hasPrefix("popupwin") { popupWindow(name, arg); return }
        // Each command is a step of its own for ⌘Z, as a click or a key is: AppKit closes the undo manager's group
        // once an event has been handled, and with no event between them one command's group would take in the
        // next's, so ⌘Z would take back both. An event of our own after it closes it.
        if let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                          context: nil, subtype: 0, data1: 0, data2: 0) { NSApp.postEvent(event, atStart: false) }
        // KAVOOM_DEBUG_QUIET: a copy being timed is driven where it is, never brought forward first: activating it
        // cost its main thread work and waits on the window server before every command, in the middle of what was
        // timed.
        if ProcessInfo.processInfo.environment["KAVOOM_DEBUG_QUIET"] == nil {
            NSApp.activate()
            controller.window?.makeKeyAndOrderFront(nil)
        }
        switch name {
        case "open": if let url = URL(string: arg) { controller.open(url, disposition: .foregroundTab, allowSwitch: false) }
        case "bg": if let url = URL(string: arg) { controller.open(url, disposition: .backgroundTab, allowSwitch: false) }
        // pdf in|out|actual|dark|twoup|sidebar|page <n>|find <text>: the PDF viewer's own controls, on the tab in front.
        case "pdf": controller.selectedTab?.pdfViewer?.debug(arg)
        // child <url>: a link opened in a background tab from the tab you're on, as ⌘-click does.
        case "child": if let url = URL(string: arg), let tab = controller.tabManager.selectedTab { controller.tab(tab, openURL: url, disposition: .backgroundTab) }
        // nest on|off: Settings › Tabs › Open ⌘-clicked links under their tab.
        case "nest": TabManager.nestsOpenedLinks = arg == "on"
        // openedlinks <grouped|nested|beside>: Settings › Tabs › ⌘-clicked links open.
        case "openedlinks": if let choice = TabManager.OpenedLinks(rawValue: arg) { TabManager.openedLinks = choice }
        // sharetabs on|off: Windows share a space's tabs (#162).
        case "sharetabs": TabStore.windowsShareTabs = arg == "on"
        // showhere: Show Here for a tab another window shows (#162).
        case "showhere": if let tab = controller.tabManager.selectedTab { controller.showHere(tab) }
        // foldtab <index>: folds or shows the tabs nested under the tab at that place in the space's list.
        case "foldtab":
            let tabs = controller.tabManager.currentTabs
            if let i = Int(arg), tabs.indices.contains(i) { controller.tabManager.setNestedTabsCollapsed(tabs[i], !tabs[i].isCollapsed) }
        // grouptabs <i,j,…>: groups the tabs at those indexes (#209).
        case "grouptabs":
            let tabs = controller.tabManager.currentTabs
            controller.groupWithUndo(arg.split(separator: ",").compactMap { Int($0) }.filter(tabs.indices.contains).map { tabs[$0] })
        // groupfold <n>: toggles the nth group.
        case "groupfold":
            let groups = controller.tabManager.groups(in: controller.tabManager.currentSpaceID)
            if let i = Int(arg), groups.indices.contains(i) { controller.listSetGroupOpen(groups[i].id, !groups[i].isOpen) }
        // groupmenu <n> <title>: runs that item of the nth group's menu.
        case "groupmenu":
            let f = arg.split(separator: " ", maxSplits: 1).map(String.init)
            let groups = controller.tabManager.groups(in: controller.tabManager.currentSpaceID)
            guard f.count == 2, let i = Int(f[0]), groups.indices.contains(i) else { break }
            let menu = SidebarMenus.groupMenu(for: groups[i], controller: controller)
            if case let index = menu.indexOfItem(withTitle: f[1]), index >= 0 { menu.performActionForItem(at: index) }
        // groups <path>: the space's groups with name, open state and tabs.
        case "groups":
            let m = controller.tabManager
            let json: [[String: Any]] = m.groups(in: m.currentSpaceID).map { group in
                ["name": group.name, "open": group.isOpen, "tabs": m.tabs(inGroup: group.id).map(\.displayTitle)]
            }
            if let data = try? JSONSerialization.data(withJSONObject: json) { try? data.write(to: URL(fileURLWithPath: arg)) }
        // tree <path>: the current space's tabs, each with how deep it's nested and whether it's folded.
        case "tree":
            let m = controller.tabManager
            let levels = TabTree.levels(m.treeNodes(in: m.currentSpaceID))
            let out = m.currentTabs.map { "\(String(repeating: "  ", count: levels[$0.id] ?? 0))\($0.displayTitle)\($0.isCollapsed ? " (folded)" : "")" }
            try? out.joined(separator: "\n").write(toFile: arg, atomically: true, encoding: .utf8)
        case "load": if let url = URL(string: arg) { controller.open(url, disposition: .currentTab) }
        // preloadlink <url>: as if the pointer came to rest on a link to it in the tab in front (`LinkPreload`).
        case "preloadlink":
            if let url = URL(string: arg), let tab = controller.tabManager.selectedTab { LinkPreload.intended(url, target: "", from: tab) }
        case "sidebar": controller.toggleBrowserSidebar(nil)
        case "raise":
            // raise on|off: the window floats over every app without taking focus, so a copy behind them draws its
            // motion for a screen recording (a window covered by others isn't drawn), and goes back down after.
            guard let window = controller.window else { break }
            // raise top: over everything there is, overlays that cover the screen too, to measure this window by itself.
            window.level = arg == "off" ? .normal : arg == "top" ? NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.maximumWindow)) - 1) : .floating
            if arg == "off" { window.orderBack(nil) } else { window.orderFrontRegardless() }
        // newtabnote <path>: the new tab note's frame (window points, top left) and the selected tab.
        case "newtabnote":
            let frame = controller.newTabNote.debugFrame.map(NSStringFromRect) ?? "none"
            try? "\(frame)\n\(controller.tabManager.selectedTab?.displayTitle ?? "-")".write(toFile: arg, atomically: true, encoding: .utf8)
        // topbar on|off: Settings › Appearance › Address bar above the page.
        case "topbar": BrowserRootView.addressAbovePage = arg == "on"
        // sidebarside right|left: Settings › Appearance › Sidebar on the right.
        case "sidebarside": BrowserRootView.sidebarOnRight = arg == "right"
        // sideframes: where the sidebar, the page and the traffic lights are, in the debug log.
        case "sideframes":
            let r = controller.root, close = controller.window?.standardWindowButton(.closeButton)
            debugLog("sideframes right=\(r.sidebarOnRight) sidebar=\(r.sidebarContainer.frame) card=\(r.cardFrame) bar=\(r.showsTopBar ? r.topBarFrame : .zero) "
                     + "lights=\(close.map { $0.convert($0.bounds, to: nil) } ?? .zero) hidden=\(close?.isHidden ?? true) "
                     + "chat=\(r.madeChatPanel?.frame ?? .zero) chatShown=\(r.showsChatPanel) chatHidden=\(r.madeChatPanel?.isHidden ?? true) pageCard=\(r.card.frame)")
        // aichat on|off|open|close|server <url>|model <id>|chatmodel <id>|provider anthropic|openai|send <text>|glowat <ms>|infront on|off|focus|log <path>: the chat beside
        // the page (Settings › AI Features › Chat about pages). Keys are never set from here: only in Settings.
        case "aichat":
            let words = arg.split(separator: " ", maxSplits: 1).map(String.init)
            let rest = words.count > 1 ? words[1] : ""
            switch words.first ?? "" {
            case "on": AIChat.isOn = true
            case "off": AIChat.isOn = false
            case "open": controller.setAIChatOpen(true)
            case "close": controller.setAIChatOpen(false)
            case "server": AIChat.serverAddress = rest
            case "model": AIChat.setModel(rest, for: AIChat.provider)
            // chatmodel <id>: the tab in front's chat alone talks to it (its header's menu).
            case "chatmodel":
                if let tab = controller.tabManager.selectedTab { AIChatStore.conversation(for: tab.id).choose(model: rest) }
            case "provider": AIChat.provider = rest == "openai" ? .openAICompatible : .anthropic
            case "send":
                // send <text>: asked as the field sends it, with every pane of a split going along.
                if let tab = controller.tabManager.selectedTab {
                    let beside = controller.tabManager.panes(of: tab).filter { $0 !== tab && AIPageContext.canRead($0) }
                    AIChatStore.conversation(for: tab.id).send(rest, tab: tab, beside: beside)
                }
            case "sendmeter":
                // sendmeter <text>: send, and measure the frames and the main thread's busy stretches for 3 s.
                DebugBridge.chatMeter = DeskMeter("chat", length: 3)
                DebugBridge.chatMeter?.begin("reply", in: controller.root.chatPanel)
                if let tab = controller.tabManager.selectedTab {
                    let beside = controller.tabManager.panes(of: tab).filter { $0 !== tab && AIPageContext.canRead($0) }
                    AIChatStore.conversation(for: tab.id).send(rest, tab: tab, beside: beside)
                }
            case "sent":
                // sent: the last question as it went to the model (the pages' fences, labels and lengths), logged.
                let last = controller.tabManager.selectedTab.flatMap { AIChatStore.existing(for: $0.id) }?.entries.last { $0.role == .user }
                debugLog("aichat sent: \(last?.sent ?? "none")")
            case "picture", "pixels":
                // picture <path>: the file dropped on the chat, as from Finder; pixels <path>: its pixels with a link
                // beside them, as a picture dragged off a page comes. Both through the drop's own reading.
                let board = NSPasteboard(name: NSPasteboard.Name("mn.debug.chat-picture"))
                board.clearContents()
                let url = URL(fileURLWithPath: rest)
                if words.first == "picture" {
                    board.writeObjects([url as NSURL])
                } else if let image = NSImage(contentsOf: url), let tiff = image.tiffRepresentation {
                    board.setData(tiff, forType: .tiff)
                    board.setString("https://example.com/wiki/File:picture.jpg", forType: .string)
                }
                let panel = controller.root.chatPanel
                debugLog("aichat picture takes=\(panel.takes(board))")
                if panel.takes(board) { panel.take(board) }
            case "infront":
                // infront on|off: the chat's field lit as if its window were in front, with Dev behind other apps.
                MultilineField.debugInFront = rest == "on"
                controller.root.chatPanel.debugRefreshField()
            case "key":
                // key up|down: the arrow pressed in the chat's field (your questions called back).
                controller.root.chatPanel.debugArrow(up: rest == "up")
            case "insert":
                // insert <text>: put into the chat's field as typing puts it.
                controller.root.chatPanel.debugInsert(rest)
            case "clear":
                // clear: the chat's field emptied.
                controller.root.chatPanel.debugClear()
            case "check":
                // check: the chat's field checked for spelling, corrections made (they light up).
                controller.root.chatPanel.debugCheck()
            case "glowoff":
                // glowoff on|off: a reply's text doesn't light, to measure what's left.
                GlowingTextLayout.debugOff = rest == "on"
            case "glowperf":
                // glowperf: how long drawing a reply's lit characters took since last asked, logged.
                let p = GlowingTextLayout.perf
                debugLog(String(format: "aichat glowperf draws=%d avg=%.2fms worst=%.2fms mostLit=%d ticks=%d tickAvg=%.2fms", p.draws,
                                p.draws > 0 ? p.total / Double(p.draws) * 1000 : 0, p.worst * 1000, p.mostLit, p.ticks,
                                p.ticks > 0 ? p.tickTotal / Double(p.ticks) * 1000 : 0))
                GlowingTextLayout.perf = (0, 0, 0, 0, 0, 0)
            case "glowstate":
                // glowstate: the chat field's light round its edge, logged.
                debugLog("aichat glowstate \(controller.root.chatPanel.debugFieldState)")
            case "focus":
                // focus: typing goes to the chat's field.
                controller.root.chatPanel.focus(quoting: nil)
            case "glowat":
                // glowat <ms>|off: every character of a reply still lit held at that age, for pictures of it.
                GlowingTextLayout.heldAge = Double(rest).map { $0 / 1000 }
            case "unfocus":
                // unfocus: typing goes back to the page, as Esc in the chat's field does.
                if let webView = controller.selectedWebView { controller.window?.makeFirstResponder(webView) }
            case "float":
                // float on|off: the chat docked beside the page or floating at the far edge.
                AIChat.floats = rest == "on"
            case "fill":
                // fill <pairs> [length]: the tab in front's chat with that many questions and long replies.
                let f = rest.split(separator: " ").compactMap { Int($0) }
                if let tab = controller.tabManager.selectedTab {
                    AIChatStore.conversation(for: tab.id).debugFill(pairs: f.first ?? 50, length: f.count > 1 ? f[1] : 3000)
                }
            case "scroll":
                // scroll <0…1>: the chat scrolled that far down.
                controller.root.chatPanel.debugScroll(to: CGFloat(Double(rest) ?? 0))
            case "bench":
                // bench: how long the chat beside the page takes to lay out, and one step of a reply, and the memory
                // Kavoom holds, in the debug log.
                var info = task_vm_info_data_t()
                var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
                let kr = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
                let footprint = kr == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : -1
                debugLog("aichat bench \(controller.root.chatPanel.debugBench()) footprint=\(Int(footprint))MB")
            case "framelog":
                // framelog <path> [ms]: the chat's and the page card's frames on every frame for a while (1500 ms), to
                // check that the chat keeps to the page's edge as it comes and goes.
                let f = rest.split(separator: " ").map(String.init)
                guard let path = f.first else { break }
                let root = controller.root, start = CACurrentMediaTime(), length = (f.count > 1 ? Double(f[1]) : nil) ?? 1500
                var lines: [String] = []
                DebugBridge.chatFrameTimer?.invalidate()
                let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { _ in
                    MainActor.assumeIsolated {
                        let ms = (CACurrentMediaTime() - start) * 1000
                        let chat = root.chatPanel.frame, page = root.card.frame
                        let gap = root.sidebarOnRight ? page.minX - chat.maxX : chat.minX - page.maxX
                        // The page itself, as WebKit has it: in a switch, the one coming.
                        let web = root.card.webView.map { $0.convert($0.bounds, to: root) } ?? .zero
                        // The bar above the page, and the last of its controls (the address's pinned extensions, or what ends it).
                        let bar = root.topBar.frame
                        let last = root.topBar.subviews.filter { !$0.isHidden && $0.frame.width > 0 && !($0 is NSImageView) }.max { $0.frame.maxX < $1.frame.maxX }
                        let end = last?.frame.maxX ?? 0
                        let endShown = last?.layer?.presentation()?.opacity ?? last?.layer?.opacity ?? 1
                        let ghosts = root.topBar.subviews.filter { $0 is NSImageView }.map { $0.layer?.presentation()?.opacity ?? $0.layer?.opacity ?? 0 }
                        lines.append(String(format: "%7.1f page=%.0f..%.0f web=%.0f..%.0f chat=%.0f..%.0f gap=%.0f hidden=%d alpha=%.2f bar=%.0f..%.0f end=%.0f@%.2f ghosts=%@", ms, page.minX, page.maxX,
                                            web.minX, web.maxX, chat.minX, chat.maxX, gap, root.chatPanel.isHidden ? 1 : 0,
                                            root.chatPanel.layer?.presentation()?.opacity ?? Float(root.chatPanel.alphaValue), bar.minX, bar.maxX, end, endShown,
                                            ghosts.map { String(format: "%.2f", $0) }.joined(separator: ",")))
                        if ms >= length {
                            DebugBridge.chatFrameTimer?.invalidate()
                            DebugBridge.chatFrameTimer = nil
                            try? lines.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
                        }
                    }
                }
                DebugBridge.chatFrameTimer = timer
                RunLoop.main.add(timer, forMode: .common)
            case "log":
                // Each turn: who, how it ended, and its words (questions as sent, with the page they carried).
                let entries = controller.tabManager.selectedTab.flatMap { AIChatStore.existing(for: $0.id) }?.entries ?? []
                let out = entries.map { entry in
                    let end = entry.error.map { "error=\($0.kind)" } ?? entry.stop.map { "stop=\($0)" } ?? (entry.stopped ? "stopped" : "open")
                    return "[\(entry.role.rawValue) \(end)] \(entry.sent ?? entry.text)"
                }
                try? out.joined(separator: "\n---\n").write(toFile: rest, atomically: true, encoding: .utf8)
            default: break
            }
        // listfx nomask|raster|both|off: an experiment on the sidebar's lists, kept up 20 times a second (switches put
        // masks back): their bottom-fade masks taken off, or each list drawn as one rasterized layer. frost off|on:
        // the floating sidebar's frosted glass hidden.
        case "listfx":
            listFXTimer?.invalidate()
            listFXTimer = nil
            let sidebar = controller.sidebar
            func scrolls(_ view: NSView) -> [NSScrollView] { view.subviews.flatMap { ($0 as? NSScrollView).map { [$0] } ?? scrolls($0) } }
            let apply = { @MainActor (mask: Bool, raster: Bool) in
                for scroll in scrolls(sidebar) {
                    if !mask { scroll.layer?.mask = nil }
                    scroll.layer?.shouldRasterize = raster
                    if raster { scroll.layer?.rasterizationScale = sidebar.window?.backingScaleFactor ?? 2 }
                }
            }
            if arg == "off" { apply(true, false); break }
            let mask = !(arg == "nomask" || arg == "both"), raster = arg == "raster" || arg == "both"
            let timer = Timer(timeInterval: 0.05, repeats: true) { [weak sidebar] _ in
                MainActor.assumeIsolated {
                    guard let sidebar else { return }
                    for scroll in scrolls(sidebar) {
                        if !mask { scroll.layer?.mask = nil }
                        scroll.layer?.shouldRasterize = raster
                        if raster { scroll.layer?.rasterizationScale = sidebar.window?.backingScaleFactor ?? 2 }
                    }
                }
            }
            listFXTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        case "layertree":
            // layertree <path>: every layer of the window that shows, with what costs the window server something.
            // layertree <path> mini: the mini player's card instead.
            let isMini = arg.hasSuffix(" mini"), path = isMini ? String(arg.dropLast(5)) : arg
            let window = isMini ? NSApp.windows.first { $0 is MiniPlayerPanel && $0.isVisible } : controller.window
            guard let root = window?.contentView?.superview?.layer else { break }
            debugLayers = []
            var lines = ["window opaque=\(controller.window?.isOpaque ?? false) shadow=\(controller.window?.hasShadow ?? false)"]
            func walk(_ layer: CALayer, _ depth: Int) {
                guard !layer.isHidden, layer.opacity > 0 else { return }
                debugLayers.append(layer)
                var notes: [String] = []
                if layer.opacity < 1 { notes.append(String(format: "opacity %.2f%@", layer.opacity, layer.allowsGroupOpacity ? " group" : "")) }
                if layer.masksToBounds { notes.append("clips") }
                if layer.cornerRadius > 0 { notes.append("radius \(layer.cornerRadius)") }
                if layer.mask != nil { notes.append("MASK") }
                if layer.shadowOpacity > 0 { notes.append("SHADOW \(layer.shadowRadius)\(layer.shadowPath == nil ? " no path" : "")") }
                if layer.shouldRasterize { notes.append("RASTER") }
                if let f = layer.filters, !f.isEmpty { notes.append("FILTERS \(f)") }
                if let f = layer.backgroundFilters, !f.isEmpty { notes.append("BGFILTERS \(f)") }
                if let f = layer.compositingFilter { notes.append("COMPOSITING \(f)") }
                if layer.contents != nil { notes.append("contents") }
                if let c = layer.backgroundColor, c.alpha > 0 { notes.append(String(format: "bg %.2f", c.alpha)) }
                if let k = layer.animationKeys(), !k.isEmpty { notes.append("anim \(k)") }
                let f = layer.convert(layer.bounds, to: root)
                let view = (layer.delegate as? NSView).map { "\(type(of: $0))" } ?? "-"
                lines.append("\(debugLayers.count - 1)\t" + String(repeating: "  ", count: depth) + "\(view) [\(type(of: layer))] \(Int(f.minX)),\(Int(f.minY)) \(Int(f.width))x\(Int(f.height)) \(notes.joined(separator: "; "))")
                (layer.sublayers ?? []).forEach { walk($0, depth + 1) }
            }
            walk(root, 0)
            try? lines.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
        case "standstill": BrowserWindowController.debugStandsStill = arg != "off"
        case "layeroff":
            // layeroff <n>: that layer of the last `layertree` hidden, to price it; layeroff back: all back.
            if arg == "back" { debugLayersOff.forEach { $0.isHidden = false }; debugLayersOff = []; break }
            for n in arg.split(separator: " ").compactMap({ Int($0) }) where debugLayers.indices.contains(n) {
                debugLayers[n].isHidden = true
                debugLayersOff.append(debugLayers[n])
            }
        case "windowfx":
            // windowfx <opaque|clear|shadow|noshadow ...>: the window's own costs, one by one.
            if arg.contains("opaque") { controller.window?.isOpaque = true; controller.window?.backgroundColor = .windowBackgroundColor }
            if arg.contains("clear") { controller.window?.isOpaque = false; controller.window?.backgroundColor = .clear }
            if arg.contains("noshadow") { controller.window?.hasShadow = false } else if arg.contains("shadow") { controller.window?.hasShadow = true }
        case "frost": controller.root.sidebarContainer.debugFrostHidden = arg == "off"
        // slideraster on|off: the lists a switch moves drawn as pictures of themselves while they move.
        case "slideraster": SidebarView.rasterizesSlides = arg != "off"
        // probe start <path> | probe stop | probe mark <name>: frame timing over a whole scenario (`PerfProbe`).
        case "probe":
            let f = arg.split(separator: " ", maxSplits: 1).map(String.init)
            switch f.first {
            case "start": if f.count == 2 { PerfProbe.start(f[1], in: controller.root) }
            case "mark": perfMark(f.count == 2 ? f[1] : "mark")
            case "pulse": PerfProbe.current?.pulse()
            default: PerfProbe.current?.stop()
            }
        case "reveal": controller.root.holdReveal = arg == "hold"; controller.root.reveal(true)
        case "unreveal": controller.root.holdReveal = false; controller.root.reveal(false)
        // edgepointer <x> <y>|off: the pointer counts as there for the sidebar's edge (top-down, left of the window
        // is negative), wherever the real one is. edgestate: whether the sidebar is out, in the debug log.
        case "edgepointer":
            let f = arg.split(separator: " ").compactMap { Double($0) }
            controller.root.debugEdgePointer(f.count == 2 ? NSPoint(x: f[0], y: f[1]) : nil)
        case "edgestate": debugLog("edgestate \(controller.root.isSidebarFloatingVisible ? "out" : controller.root.sidebarVisible ? "docked" : "hidden")")
        // numbers [control|off]: the ⌘ number hints, as holding ⌘ shows them (with control, the spaces' ⌃ ones, as
        // holding ⌃ shows them), even with the window not in front. off hides both.
        case "numbers":
            switch arg {
            case "off": controller.numberHints?.hide(); controller.numberHints?.hideSpaces()
            case "control": controller.numberHints?.debugShowSpaces()
            default: controller.numberHints?.debugShow()
            }
        case "toprow":
            // toprow: the sidebar's top row as laid out: its line, the lights, the toggle, and where the address is.
            let side = controller.sidebar
            let close = controller.window?.standardWindowButton(.closeButton)
            let lights = close.map { $0.convert($0.bounds, to: side) } ?? .zero
            let header = side.list.headerView.map { "\(String(describing: $0.superview.map { type(of: $0) })) hidden=\($0.isHiddenOrHasHiddenAncestor) frame=\($0.frame)" } ?? "none"
            debugLog("toprow sidebarInWindow=\(side.convert(side.bounds, to: nil)) lightsInWindow=\(close.map { $0.convert($0.bounds, to: nil) } ?? .zero) shift=\(side.lightsShift) line=\(side.trafficLightCenterY) drop=\(side.topRowDrop) lightsMidY=\(lights.midY) toggleMidY=\(side.debugToggleFrame.midY) holds=\(side.holdsAddress) address=\(side.address.frame) hidden=\(side.address.isHiddenOrHasHiddenAncestor) alpha=\(side.address.alphaValue) in=\(side.address.superview.map { String(describing: type(of: $0)) } ?? "-") header=\(header)")
        case "lights":
            let w = controller.window as? BrowserWindow
            let b = w?.standardWindowButton(.closeButton)
            debugLog("lights hidden=\(b?.isHidden ?? true) frame=\(b?.frame ?? .zero) revealed=\(controller.root.isSidebarFloatingVisible) container=\(controller.root.sidebarContainer.frame.minX)")
            // lights tree: the title bar's view tree and what draws its background.
            if arg == "tree", let top = b?.superview?.superview {
                func dump(_ view: NSView, _ depth: Int) {
                    debugLog(String(repeating: "  ", count: depth) + "\(type(of: view)) frame=\(view.frame) hidden=\(view.isHidden) alpha=\(view.alphaValue) window=\(view.window.map { "\(type(of: $0))" } ?? "-")")
                    view.subviews.forEach { dump($0, depth + 1) }
                }
                dump(top, 0)
                debugLog("lights transparent=\(w?.titlebarAppearsTransparent ?? false) fullScreen=\(w?.styleMask.contains(.fullScreen) ?? false)")
            }
        case "commandbar":
            // Typing into an open bar only types, as the keyboard would.
            if !controller.commandBar.isVisible { controller.commandBar.show(mode: .newTab) }
            if !arg.isEmpty { controller.commandBar.debugType(arg) }
        case "enter": controller.commandBar.debugEnter()
        case "preloadstate": debugLog(controller.commandBar.debugPreloadState)
        case "trackers":
            // trackers x y: every tracking area that hears the pointer's moves or cursor updates at that window point
            // (top-left origin), as AppKit picks them: its view, owner, and whether the view is hidden.
            let f = arg.split(separator: " ").compactMap { Double($0) }
            guard f.count == 2, let window = controller.window, let content = window.contentView else { break }
            let point = NSPoint(x: f[0], y: window.frame.height - f[1])
            var rows: [String] = []
            func walk(_ view: NSView) {
                for area in view.trackingAreas where area.options.contains(.mouseMoved) || area.options.contains(.cursorUpdate) {
                    let rect = area.options.contains(.inVisibleRect) ? view.visibleRect : area.rect
                    let local = view.convert(point, from: nil)
                    guard rect.contains(local) else { continue }
                    let page = (view as? BrowserWebView)?.owner
                    rows.append("\(type(of: view)) owner=\(area.owner.map { String(describing: type(of: $0)) } ?? "nil") hidden=\(view.isHiddenOrHasHiddenAncestor) rect=\(NSStringFromRect(view.convert(rect, to: nil))) moved=\(area.options.contains(.mouseMoved)) cursor=\(area.options.contains(.cursorUpdate)) tab=\(page?.displayTitle ?? "-") preload=\(page?.isPreloading ?? false)")
                }
                view.subviews.forEach(walk)
            }
            walk(content.superview ?? content)
            debugLog("trackers \(f[0]),\(f[1]) => \(rows.count)\n  " + rows.joined(separator: "\n  "))
        case "cursorevent":
            // cursorevent: the hand, then a cursor update as AppKit routes one when the window's views change under the
            // pointer (to the view a hit test finds at the page's middle): whether the hand is left.
            guard let window = controller.window, let web = controller.selectedWebView,
                  let target = window.contentView?.hitTest(web.convert(NSPoint(x: web.bounds.midX, y: web.bounds.midY), to: nil)),
                  let event = NSEvent.enterExitEvent(with: .cursorUpdate, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                     windowNumber: window.windowNumber, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil) else { break }
            NSCursor.pointingHand.set()
            BrowserWebView.debugCursorUpdates = 0
            target.cursorUpdate(with: event)
            debugLog("cursorevent target=\(type(of: target)) pageHeard=\(BrowserWebView.debugCursorUpdates) hand=\(NSCursor.current == NSCursor.pointingHand) arrow=\(NSCursor.current == NSCursor.arrow)")
        case "edit":
            controller.tuckSidebar(offAddress: nil)
            controller.commandBar.show(mode: .editCurrent)
            if !arg.isEmpty { controller.commandBar.debugType(arg) }
        case "dismissbar": controller.commandBar.dismiss()
        // do <selector>: a menu action on the window, as its keys would send it (`do newTab:`).
        case "do":
            let action = NSSelectorFromString(arg)
            if controller.responds(to: action) { controller.perform(action, with: nil) } else { debugLog("do \(arg): no such action") }
        // bardrag <dx> <dy> [hold]: drags the open bar by its edge (hold: keeps the guides); barreset: double-clicks
        // its edge; barframe: logs its frame.
        case "bardrag":
            let f = arg.split(separator: " ")
            let n = f.prefix(2).compactMap { Double($0) }
            if n.count == 2 { controller.commandBar.debugDrag(n[0], n[1], ending: f.dropFirst(2).first != "hold") }
        case "barreset": controller.commandBar.debugResetPosition()
        case "ntp":
            let card = controller.root.card, page = card.webView as? BrowserWebView
            debugLog("ntp shows=\(card.showsNewTabPage) web=\(card.webView != nil) owner=\(page?.owner?.displayTitle ?? "nil") url=\(page?.owner?.url?.absoluteString ?? "nil") selected=\(controller.selectedTab?.displayTitle ?? "nil") same=\(page?.owner === controller.selectedTab) \(card.debugNewTabState)")
        case "barframe": debugLog("barframe \(NSStringFromRect(controller.commandBar.debugPanelFrame)) overlay=\(NSStringFromRect(controller.root.overlay.bounds)) page=\(NSStringFromRect(controller.root.cardFrame))")
        case "barmotion":
            // barmotion [text]: types into the bar (opening it, as `commandbar` does), then logs its height as it's drawn
            // every 120th of a second for 0.6s: the list growing or shrinking on its spring, step by step (ms:height).
            if !controller.commandBar.isVisible { controller.commandBar.show(mode: .newTab) }
            if !arg.isEmpty { controller.commandBar.debugType(arg) }
            let bar = controller.commandBar, start = CACurrentMediaTime()
            var heights: [String] = []
            Timer.scheduledTimer(withTimeInterval: 1.0 / 120, repeats: true) { timer in
                let done = MainActor.assumeIsolated {
                    let t = CACurrentMediaTime() - start
                    heights.append(String(format: "%.0f:%.1f", t * 1000, bar.debugDrawnSize.height))
                    guard t > 0.6 else { return false }
                    debugLog("barmotion frame=\(NSStringFromRect(bar.debugPanelFrame)) drawn \(heights.joined(separator: " "))")
                    return true
                }
                if done { timer.invalidate() }
            }
        case "permprompt":
            if arg == "app" {
                Task { _ = await PermissionPrompt.ask(host: "meeting.tencent.com", what: "Calendar", symbol: "arrow.up.forward.app",
                                                      icon: NSWorkspace.shared.icon(forFile: "/System/Applications/Calendar.app"),
                                                      in: controller, title: "Open Calendar", actions: [.deny, .allow]) }
            } else {
                Task { _ = await PermissionPrompt.ask(host: "meet.google.com", what: "your camera", symbol: "video.fill", in: controller) }
            }
        case "renamepanel": RenamePanel.show(title: "Google", in: controller) { _ in }
        case "importanim": IntoKavoom.shown?.set(arg == "done" ? .done : .importing)
        case "bartab": controller.commandBar.debugTab()
        case "tour": Tutorial.restart(); GuidedTour.start(in: controller)
        case "tourresume": GuidedTour.start(in: controller)
        case "markrow": controller.sidebar.list.debugMark(Int(arg.prefix { $0.isNumber }) ?? 0, shift: arg.hasSuffix("s"))
        case "marked":
            // marked <path>: the picked rows, whether the keys act on them, and what their menu and File › Close say.
            let list = controller.sidebar.list
            let titles = list.marked.isEmpty ? [] : SidebarMenus.markedMenu(for: list.marked, controller: controller).items.map(\.title)
            let close = NSApp.mainMenu.flatMap { $0.items.lazy.compactMap { $0.submenu?.items.first { $0.action == #selector(BrowserWindowController.closeTab(_:)) } }.first }
            if let close { _ = controller.validateMenuItem(close) }
            let json: [String: Any] = ["marked": list.marked.map { String(describing: $0) }, "count": list.marked.count,
                                       "focus": list.marksHaveFocus, "menu": titles, "close": close?.title ?? ""]
            if let data = try? JSONSerialization.data(withJSONObject: json) { try? data.write(to: URL(fileURLWithPath: arg)) }
        case "markedmenu":
            // markedmenu <title>: runs that item of the picked rows' menu, as choosing it would (a submenu's by "Parent>Item").
            let list = controller.sidebar.list
            guard !list.marked.isEmpty else { break }
            let path = arg.split(separator: ">").map(String.init)
            var menu: NSMenu? = SidebarMenus.markedMenu(for: list.marked, controller: controller)
            for name in path.dropLast() { menu = menu?.items.first { $0.title == name }?.submenu }
            if let menu, let last = path.last, case let index = menu.indexOfItem(withTitle: last), index >= 0 { menu.performActionForItem(at: index) }
        case "menuat":
            // menuat <x> <y> <path>: the menu a right-click there would open (window points, top left), as AppKit finds
            // it, from the view under the point up through the views holding it: who answered and its items (JSON).
            let f = arg.split(separator: " ", maxSplits: 2).map(String.init)
            guard f.count == 3, let x = Double(f[0]), let y = Double(f[1]), let window = controller.window, let content = window.contentView else { break }
            let point = NSPoint(x: x, y: window.frame.height - y)
            guard let event = NSEvent.mouseEvent(with: .rightMouseDown, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { break }
            var view = content.superview?.hitTest(point) ?? content.hitTest(point)
            let hit = view.map { "\(type(of: $0))" } ?? ""
            var answered = "", items: [String] = []
            while let v = view {
                if let menu = v.menu(for: event) { answered = "\(type(of: v))"; items = menu.items.map { $0.isSeparatorItem ? "-" : $0.title }; break }
                // The sidebar draws its own menu for its empty space (`showBlankMenu`).
                if v === controller.sidebar {
                    answered = "SidebarView"
                    items = SidebarMenus.blankPanel(controller: controller).map { if case .item(let item) = $0 { item.title } else { "-" } }
                    break
                }
                view = v.superview
            }
            let json: [String: Any] = ["hit": hit, "answered": answered, "items": items]
            if let data = try? JSONSerialization.data(withJSONObject: json) { try? data.write(to: URL(fileURLWithPath: f[2])) }
        case "rclick":
            // rclick <x> <y> [seconds]: a right-click inside Kavoom at that window point (top left), as `mouse rclick`;
            // the menu it opens closes by itself after the seconds (3), so a script can capture it and go on.
            let f = arg.split(separator: " ").map(String.init)
            guard f.count >= 2, let x = Double(f[0]), let y = Double(f[1]), let window = controller.window else { break }
            closeNextMenu(after: f.count > 2 ? Double(f[2]) ?? 3 : 3)
            let point = NSPoint(x: x, y: window.frame.height - y)
            for type in [NSEvent.EventType.rightMouseDown, .rightMouseUp] {
                if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                    NSApp.postEvent(event, atStart: false)
                }
            }
        case "plus":
            // plus [seconds]: a click on the + at the end of the space's name; its menu closes by itself after the seconds (3).
            closeNextMenu(after: Double(arg) ?? 3)
            DispatchQueue.main.async { controller.sidebar.showAddMenu() }
        case "addmenu", "blankmenu":
            // addmenu <title>, blankmenu <title>: runs that item of the + menu or the sidebar's empty-space menu, as choosing it would.
            let entries = name == "addmenu" ? SidebarMenus.addPanel(controller: controller) : SidebarMenus.blankPanel(controller: controller)
            for case .item(let item) in entries where item.title == arg { item.action() }
        case "markedfolder":controller.newFolder(with: controller.pinnedIDs(for: controller.sidebar.list.marked)); controller.sidebar.list.clearMarks()
        case "newspaceui": controller.newSpace(nil)
        // ownprofile on|off: Give new spaces their own profile (#291).
        case "ownprofile": Library.newSpacesGetOwnProfile = arg == "on"
        case "editspace": SpaceEditorPanel.toggle(spaceID: controller.tabManager.currentSpaceID, in: controller)
        case "closeeditor": SpaceEditorPanel.current?.close()
        case "canceleditor": SpaceEditorPanel.current?.cancel()
        // editornewprofile: the space editor's New Profile, as its menu item does. editorname <name>: types that name.
        case "editornewprofile": SpaceEditorPanel.current?.debugNewProfile()
        case "editorname": SpaceEditorPanel.current?.debugType(arg)
        case "editoricons": SpaceEditorPanel.current?.debugToggleIcons()
        // editorbackground <path>: picks that background file; with no path, removes it.
        case "editorbackground":
            if arg.isEmpty { SpaceEditorPanel.current?.debugRemoveBackground() } else { SpaceEditorPanel.current?.debugSetBackground(URL(fileURLWithPath: arg)) }
        // editorcustom: toggles the Custom swatch's wheel and Shade.
        case "editorcustom": SpaceEditorPanel.current?.debugToggleCustom()
        case "tourskip": Tutorial.skip()
        case "tourend": Tutorial.isHidden = true; controller.root.overlay.subviews.compactMap { $0 as? GuidedTour }.forEach { $0.removeFromSuperview() }
        case "fullscreen": controller.window?.toggleFullScreen(nil)
        case "settingsspaceedit":
            func rows(_ v: NSView) -> [SpaceSettingsRow] { (v as? SpaceSettingsRow).map { [$0] } ?? v.subviews.flatMap(rows) }
            if let root = controller.settingsView { rows(root).first?.openEditor() }
        case "saveprompt": if arg == "close" { SavePasswordPrompt.debugClose() } else { SavePasswordPrompt.debugPreview(in: controller) }
        case "select": controller.tabManager.select(at: Int(arg) ?? 0)
        // freeze <i>: holds the current space's tab <i> still now; frozenjs <i>: a script straight to its held web view.
        case "freeze":
            let tabs = controller.tabManager.currentTabs
            if let i = Int(arg), tabs.indices.contains(i) { tabs[i].freeze() }
        case "frozenjs":
            let tabs = controller.tabManager.currentTabs
            if let i = Int(arg), tabs.indices.contains(i) {
                tabs[i].debugFrozenWebView?.evaluateJavaScript("document.visibilityState") { result, _ in debugLog("frozenjs => \(String(describing: result))") }
            }
        // lightswatch <seconds> <path>: logs traffic light positions per frame and every AppKit move
        // (`TrafficLightWatch`).
        case "lightswatch":
            let f = arg.split(separator: " ", maxSplits: 1).map(String.init)
            if f.count == 2, let seconds = Double(f[0]), let window = controller.window {
                TrafficLightWatch.start(seconds: seconds, path: f[1], window: window)
            }
        // retile <count> <interval>: forces title bar relayouts by changing the subtitle.
        case "retile":
            let f = arg.split(separator: " ").compactMap { Double($0) }
            guard f.count == 2, let window = controller.window else { break }
            for i in 0..<Int(f[0]) {
                DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * f[1]) {
                    MainActor.assumeIsolated { window.subtitle = i % 2 == 0 ? " " : "" }
                }
            }
        // selectloop <count> <interval>: cycles through the first four tabs.
        case "selectloop":
            let f = arg.split(separator: " ").compactMap { Double($0) }
            guard f.count == 2 else { break }
            for i in 0..<Int(f[0]) {
                DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * f[1]) {
                    MainActor.assumeIsolated { controller.tabManager.select(at: i % max(1, min(controller.tabManager.currentTabs.count, 4))) }
                }
            }
        // groundprobe select <index> | load <url> | open <url>: does that, then for 1.5 s writes to the debug log what's
        // behind the page in front every 50 ms (#134): the web view's own ground, its under-page color, the card's, and
        // what the page script has put in (Dark Reader's mode, the prepaint ground, darkened).
        case "groundprobe":
            let f = arg.split(separator: " ", maxSplits: 1).map(String.init)
            guard f.count == 2 else { break }
            switch f[0] {
            case "select": controller.tabManager.select(at: Int(f[1]) ?? 0)
            case "load": if let url = URL(string: f[1]) { controller.open(url, disposition: .currentTab) }
            case "open": if let url = URL(string: f[1]) { controller.open(url, disposition: .foregroundTab, allowSwitch: false) }
            default: break
            }
            let start = Date()
            func hex(_ c: NSColor?) -> String {
                guard let c = c?.usingColorSpace(.sRGB) else { return "nil" }
                return String(format: "#%02x%02x%02x/%.2f", Int(c.redComponent * 255), Int(c.greenComponent * 255), Int(c.blueComponent * 255), c.alphaComponent)
            }
            for i in 0...30 {
                DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.05) {
                    MainActor.assumeIsolated {
                        let tab = controller.tabManager.selectedTab
                        guard let webView = tab?.webView else { debugLog("groundprobe \(i) no web view"); return }
                        let own = webView.responds(to: NSSelectorFromString("_backgroundColor")) ? webView.value(forKey: "_backgroundColor") as? NSColor : nil
                        let layer = webView.layer?.backgroundColor.flatMap { NSColor(cgColor: $0) }
                        let native = String(format: "t=%.3f own=%@ layer=%@ under=%@ page=%@ url=%@ loading=%d", Date().timeIntervalSince(start),
                                            hex(own), hex(layer), hex(webView.underPageBackgroundColor), hex(tab?.pageColor),
                                            webView.url?.absoluteString ?? "nil", webView.isLoading ? 1 : 0)
                        webView.callAsyncJavaScript("""
                            const p = document.querySelector('style[data-mn-dark=prepaint]');
                            return JSON.stringify({ ready: document.readyState, darkreader: document.documentElement && document.documentElement.getAttribute('data-darkreader-mode'),
                              fallback: !!document.querySelector('.darkreader--fallback'), prepaint: !!p,
                              prefersDark: matchMedia('(prefers-color-scheme: dark)').matches, mode: document.documentElement && document.documentElement.getAttribute('data-color-mode'),
                              darkened: window.__mnDark ? window.__mnDark.state().darkened : null });
                            """, arguments: [:], in: nil, in: DarkPages.world) { result in
                            debugLog("groundprobe \(i) \(native) js=\((try? result.get()).map { "\($0)" } ?? "none")")
                        }
                    }
                }
            }
        // suspendtab [energy] <url prefix>: puts that tab to sleep, with "energy" as EnergyWatch does.
        case "suspendtab":
            let energy = arg.hasPrefix("energy ")
            let prefix = energy ? String(arg.dropFirst(7)) : arg
            controller.tabManager.allTabs.first { $0.url?.absoluteString.hasPrefix(prefix) == true }?.suspend(because: energy ? EnergyWatch.sleepReason : "debug")
        // iconpicker <index>: the Change Icon… grid beside the tab at that sidebar position, as its menu item opens it.
        case "iconpicker":
            let list = controller.tabManager.navigableTabs
            if let n = Int(arg), list.indices.contains(n) { controller.chooseIcon(for: list[n]) }
        // iconsearch [text]: puts text in the open icon grid's field, as if typed (#163). iconreturn, iconesc: those keys.
        case "iconsearch": IconPickerPanel.current?.grid.type(arg)
        case "iconreturn": IconPickerPanel.current?.grid.pickFirstResult()
        case "iconesc": IconPickerPanel.current?.grid.endSearch()
        // iconscroll <y>: the open grid's results scrolled that far down. iconresults: what its result cells show.
        case "iconscroll": IconPickerPanel.current?.grid.debugScrollResults(to: CGFloat(Double(arg) ?? 0))
        case "iconresults": debugLog("iconresults \(IconPickerPanel.current?.grid.debugResults ?? "no grid")")
        // iconclose: closes the icon grid.
        case "iconclose": IconPickerPanel.current?.close()
        // iconkind icons|emoji: the switch at the grid's top turned.
        case "iconkind": IconPickerPanel.current?.choose(emoji: arg == "emoji")
        // pageicon <index> <icon|none>: gives the tab at that sidebar position an icon of its own, as Change Icon… does.
        case "pageicon":
            let f = arg.split(separator: " ", maxSplits: 1).map(String.init)
            let list = controller.tabManager.navigableTabs
            if let n = f.first.flatMap({ Int($0) }), list.indices.contains(n) {
                let icon = f.count > 1 && f[1] != "none" ? f[1] : nil
                if let id = list[n].bookmarkID { Library.shared.setIcon(icon, forBookmark: id) } else { list[n].customIcon = icon }
            }
        // pageiconfile <index> <path>: Choose Image… for the tab at that sidebar index.
        case "pageiconfile":
            let f = arg.split(separator: " ", maxSplits: 1).map(String.init)
            let list = controller.tabManager.navigableTabs
            if f.count == 2, let n = Int(f[0]), list.indices.contains(n) {
                let tab = list[n]
                controller.usePageImage(URL(fileURLWithPath: f[1])) { icon in
                    if let id = tab.bookmarkID { controller.setIconWithUndo(icon, forBookmark: id) } else { controller.setIconWithUndo(icon, for: tab) }
                }
            }
        // foldericonlink <folder name>|<address>: From Link… for that folder, the address as typed in its sheet.
        case "foldericonlink":
            let f = arg.split(separator: "|", maxSplits: 1).map(String.init)
            if f.count == 2, let url = BrowserWindowController.linkIconURL(f[1]),
               let folder = Library.shared.folders(in: controller.tabManager.currentSpaceID).first(where: { $0.name == f[0] }) {
                controller.useLinkIcon(url) { icon in
                    Library.shared.setIcon(icon, forFolder: folder.id)
                    debugLog("foldericonlink \(folder.name) => \(icon)")
                }
            }
        // foldericonfile <folder name>|<path>: Choose Image… for that folder.
        case "foldericonfile":
            let f = arg.split(separator: "|", maxSplits: 1).map(String.init)
            if f.count == 2, let folder = Library.shared.folders(in: controller.tabManager.currentSpaceID).first(where: { $0.name == f[0] }) {
                controller.usePageImage(URL(fileURLWithPath: f[1])) { Library.shared.setIcon($0, forFolder: folder.id) }
            }
        // siteicon <icon|none>: sets the front tab's site icon (#310; private windows only for themselves).
        // siteiconfile <path>: its Choose Image….
        case "siteicon", "siteiconfile":
            guard let tab = controller.tabManager.selectedTab, let site = SiteIcons.site(of: tab.url) else { break }
            let store = controller.tabManager.privateStore
            if name == "siteiconfile" {
                controller.usePageImage(URL(fileURLWithPath: arg)) { SiteIcons.set($0, forSite: site, privateStore: store) }
            } else {
                SiteIcons.set(arg == "none" ? nil : arg, forSite: site, privateStore: store)
            }
            debugLog("siteicon \(site) => \(SiteIcons.icon(forSite: site, privateStore: store) ?? "-") kept=\(SiteIcons.all)")
        case "killpage":
            // killpage <url prefix>: ends that tab's page process, as macOS does when it takes memory back.
            if let webView = controller.tabManager.allTabs.first(where: { $0.url?.absoluteString.hasPrefix(arg) == true })?.webView,
               let pid = EnergyWatch.processID(of: webView), pid > 0 { kill(pid, SIGKILL) }
        case "lowmemory": MemoryPressure.shared.warned(critical: arg == "critical")
        case "sleepidle": controller.tabManager.sleepIdleTabs()
        case "space": controller.tabManager.switchSpace(by: Int(arg) ?? 1)
        case "newprofile":
            // newprofile <name>
            Library.shared.addProfile(name: arg)
        case "spaceprofile":
            // spaceprofile [name]: puts the space you're in on that profile; with no name, on the first.
            let id = Library.shared.profiles.first { $0.name == arg }?.id ?? Profile.defaultID
            Library.shared.setProfile(id, forSpace: controller.tabManager.currentSpaceID)
        case "profilesheet":
            // profilesheet new | edit <name>: Settings › Profiles' New Profile, or a profile's Edit…, as a click on it:
            // its editor drops from the row's Edit… (Settings must be on Profiles: settingspane profiles). profilesheet
            // delete <name>: the sheet that deletes it, over this window. In the editor that's up: profilesheet custom
            // (the Custom swatch, as a click), name <text> (typed), picture <path> (that file, as if chosen),
            // nopicture, start <n> (a new profile's Extensions choice, 0 for Start Empty), close (as Return or a click
            // outside), cancel (as Esc).
            guard let host = controller.window?.contentView else { break }
            let f = arg.split(separator: " ", maxSplits: 1).map(String.init)
            let rest = f.count > 1 ? f[1] : ""
            let named = Library.shared.profiles.first { $0.displayName == rest }
            let editor = ProfileEditorPanel.current
            switch f.first {
            case "new", "edit":
                guard let settings = controller.settingsView else { debugLog("profilesheet: open Settings › Profiles first"); break }
                if f.first == "new" { settings.debugEditProfile(nil) } else if let named { settings.debugEditProfile(named.id) }
            case "delete": if let named { ProfileSheets.confirmDelete(named.id, in: host) }
            case "custom": editor?.debugToggleCustom()
            case "name": editor?.debugType(rest)
            case "picture": if !rest.isEmpty { editor?.debugUsePicture(URL(fileURLWithPath: rest)) }
            case "nopicture": editor?.debugRemovePicture()
            case "start": editor?.debugStart(Int(rest) ?? 0)
            case "close": editor?.close()
            case "cancel": editor?.cancel()
            default: break
            }
        case "formsheet":
            // formsheet type <text> | confirm | cancel: the form that's up, in any window.
            func find(_ view: NSView?) -> FormSheet? { view?.subviews.lazy.compactMap { ($0 as? FormSheet) ?? find($0) }.first }
            guard let sheet = NSApp.windows.lazy.compactMap({ find($0.contentView) }).first else { debugLog("formsheet: none up"); break }
            if arg.hasPrefix("type ") {
                (sheet.window?.firstResponder as? NSTextView)?.insertText(String(arg.dropFirst(5)), replacementRange: NSRange(location: 0, length: (sheet.window?.firstResponder as? NSTextView)?.string.count ?? 0))
            } else {
                // Confirming for you (a profile's removal, say) only in a test copy; cancelling anywhere.
                guard arg != "confirm" || isTestCopy else { debugLog("formsheet confirm refused: not a test copy"); break }
                sheet.debugAnswer(arg == "confirm")
            }
        case "orphans", "restoreorphan", "eraseorphan":
            // orphans <path>: the IDs of data on disk that's no profile's. restoreorphan / eraseorphan <n>: makes the
            // nth a profile again, or erases it (only in a test copy).
            Task { @MainActor in
                let found = await Profiles.shared.orphans()
                let index = Int(arg) ?? 0
                let chosen = found.indices.contains(index) ? found[index] : nil
                switch name {
                case "orphans": try? JSONSerialization.data(withJSONObject: found.map(\.uuidString)).write(to: URL(fileURLWithPath: arg))
                case "restoreorphan": if let chosen { Library.shared.restoreProfile(chosen, name: "Restored Profile") }
                default:
                    guard isTestCopy, let chosen else { debugLog("eraseorphan refused"); return }
                    await Profiles.shared.eraseOrphan(chosen)
                    debugLog("eraseorphan => deleting \(Library.shared.directory.deleting.count)")
                }
            }
        case "delprofile":
            // delprofile <name>: removes the profile and its data, without asking. Only in a test copy.
            guard isTestCopy else { debugLog("delprofile refused: not a test copy"); break }
            if let id = Library.shared.profiles.first(where: { $0.name == arg && !$0.isDefault })?.id {
                Task {
                    let removed = await Profiles.shared.remove(id)
                    debugLog("delprofile \(arg) => \(removed ? "removed" : "refused") deleting \(Library.shared.directory.deleting.count)")
                }
            }
        case "holdprofile", "releaseprofile":
            // holdprofile <name> / releaseprofile <name>: as an import does while it writes into the profile, so a
            // removal meanwhile can be checked. Only in a test copy.
            guard isTestCopy, let id = Library.shared.profiles.first(where: { $0.name == arg })?.id else { debugLog("\(name) refused"); break }
            if name == "holdprofile" { debugLog("holdprofile \(arg) => \(Profiles.shared.hold(id))") } else { Profiles.shared.done(id); debugLog("releaseprofile \(arg) => in use \(Profiles.shared.inUse.count)") }
        case "profiles":
            // profiles <path>: each profile with its spaces and extensions, and for each tab in this window the
            // profile its page is in and the store that page uses (JSON).
            let library = Library.shared
            let profiles = library.profiles.map { info -> [String: Any] in
                let profile = Profiles.shared.profile(info.id)
                return ["id": info.id.uuidString, "name": info.name ?? "", "first": info.isDefault,
                        "spaces": library.spaces(in: info.id).map(\.name),
                        "extensionsUp": profile.isDefault || profile.startedExtensions != nil,
                        "storeMade": profile.isDefault || profile.storeIfMade != nil,
                        "loaded": (profile.isDefault ? profile.extensions : profile.startedExtensions)?.contexts.map(\.uniqueIdentifier).sorted() ?? [],
                        "favorites": library.favorites(in: info.id).map(\.title),
                        "history": profile.history.recent(limit: 6).map(\.url.absoluteString),
                        "installed": profile.installs.installedIDs]
            }
            let tabs = controller.tabManager.allTabs.map { tab -> [String: Any] in
                let store = tab.webView?.configuration.websiteDataStore
                return ["title": tab.displayTitle, "space": library.space(tab.spaceID)?.name ?? "", "profile": library.directory.profile(tab.profile.id)?.name ?? "",
                        "store": store == nil ? "no page" : store?.identifier?.uuidString ?? (store?.isPersistent == true ? "default" : "private"),
                        "told": tab.toldTo.map { library.directory.profile($0.profile.id)?.name ?? "" } ?? "no one"]
            }
            let json: [String: Any] = ["profiles": profiles, "tabs": tabs, "many": library.hasManyProfiles,
                                       "current": controller.tabManager.currentSpace.name, "selected": controller.tabManager.selectedTab?.displayTitle ?? ""]
            if let data = try? JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys]) { try? data.write(to: URL(fileURLWithPath: arg)) }
        case "newspace":
            let space = Library.shared.addSpace(name: arg.isEmpty ? nil : arg)
            controller.tabManager.switchToSpace(space.id)
        // route <site> <space name|any>: routes the site to a space (#286). routes: logs routes and every window's
        // spaces and tabs.
        case "route":
            let f = arg.split(separator: " ", maxSplits: 1).map(String.init)
            guard let site = f.first.flatMap(SiteRoutes.entry(from:)) else { break }
            let name = f.count > 1 ? f[1] : "any"
            Library.shared.setSiteRoute(site, to: Library.shared.spaces.first { $0.name == name }?.id)
        // sendclick x y [cmd]: a click sent straight to the window (top-left points); posted events don't reach a
        // background copy.
        case "sendclick":
            let f = arg.split(separator: " ").map(String.init)
            guard f.count >= 2, let x = Double(f[0]), let y = Double(f[1]), let window = controller.window else { break }
            let point = NSPoint(x: x, y: window.frame.height - y)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: f.contains("cmd") ? [.command] : [],
                                                  timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                  context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { window.sendEvent(event) }
            }
        // linkroute <url> [new|bg] [signin]: routes a link click as Tab does (plain, ⌘⇧ or ⌘), else loads it.
        case "linkroute":
            let f = arg.split(separator: " ").map(String.init)
            guard let url = f.first.flatMap(URL.init(string:)), let tab = controller.tabManager.selectedTab else { break }
            let newTab = f.contains("new") || f.contains("bg")
            if !controller.tab(tab, routesLink: url, arrival: newTab ? .linkNewTab : .linkClick, inBackground: f.contains("bg")) {
                if newTab { controller.tab(tab, openURL: url, disposition: f.contains("bg") ? .backgroundTab : .foregroundTab) } else { tab.load(url, by: .page) }
            }
        case "routes":
            let list = Library.shared.siteRoutes.map { "\($0.site)→\(Library.shared.space($0.spaceID)?.name ?? "?")" }
            let tabs = controller.tabManager.allTabs.map { "\(Library.shared.space($0.spaceID)?.name ?? "?"):\($0.url?.absoluteString ?? "-")" }
            debugLog("routes [\(list.joined(separator: ", "))] shown=\(controller.tabManager.currentSpace.name) tabs=\(tabs)")
        case "spacehue": if let degrees = Double(arg) { Library.shared.setHue(degrees / 360, for: controller.tabManager.currentSpaceID) }
        case "spacedefaults":
            if let panel = SpaceEditorPanel.current { panel.useDefaultColors() } else { Library.shared.useDefaultColors(forSpace: controller.tabManager.currentSpaceID) }
        case "bookmark": if let tab = controller.tabManager.selectedTab { controller.tabManager.bookmarkTab(tab) }
        case "hover": controller.debugHover(index: Int(arg) ?? 0)
        case "desk": controller.toggleDeskView(nil)
        case "deskkey": controller.desk.debugKey(arg)
        case "deskmotion":
            // deskmotion [text|-]: searches the open Desk for text ("-" clears it), then logs the first card's frame as it's
            // drawn every 120th of a second for 0.6s: the cards reflowing on their spring, step by step (ms:x,y,w×h).
            controller.desk.debugKey(arg.isEmpty ? "-" : arg)
            let desk = controller.desk, start = CACurrentMediaTime()
            var frames: [String] = []
            Timer.scheduledTimer(withTimeInterval: 1.0 / 120, repeats: true) { timer in
                let done = MainActor.assumeIsolated {
                    let t = CACurrentMediaTime() - start
                    if let card = desk.debugFirstCard {
                        let f = card.drawn
                        frames.append(String(format: "%.0f:%.1f,%.1f,%.1f×%.1f", t * 1000, f.minX, f.minY, f.width, f.height))
                    }
                    guard t > 0.6 else { return false }
                    debugLog("deskmotion laid=\(desk.debugFirstCard.map { NSStringFromRect($0.laid) } ?? "none") drawn \(frames.joined(separator: " "))")
                    return true
                }
                if done { timer.invalidate() }
            }
        case "private": WindowManager.shared.newWindow(url: URL(string: arg), showCommandBar: false, isPrivate: true)
        case "pageshot": if let webView = controller.selectedWebView { PageScreenshot.debugCapture(webView, to: URL(fileURLWithPath: arg)) }
        case "reader": controller.toggleReader()
        case "translate": controller.translatePage()
        // translatebutton: a click on the address's Translate button.
        case "translatebutton":
            controller.sidebar.address.translateButton.onClick?(NSEvent.mouseEvent(with: .leftMouseUp, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 0)!)
        // panefocus: in a split, makes the other pane the one you're in, as the pointer coming to rest in it does, and
        // logs how long that took and when the next frame was committed after it.
        case "panefocus":
            let m = controller.tabManager
            guard let tab = m.selectedTab, let pair = m.split(for: tab), let other = pair.ids.first(where: { $0 != tab.id }).flatMap(m.tab(with:)) else {
                debugLog("panefocus no split"); break
            }
            let start = CACurrentMediaTime()
            m.select(other)
            let selected = CACurrentMediaTime()
            CATransaction.setCompletionBlock {
                debugLog("panefocus select=\(Int((selected - start) * 1000))ms committed=\(Int((CACurrentMediaTime() - start) * 1000))ms")
            }
        case "warmstate":
            // warmstate: the pages drawn ahead, each with the size it's drawn at and where its holder is.
            let lines = (controller.tabManager.allTabs).compactMap { tab -> String? in
                guard let holder = tab.pageHolder, holder.superview != nil || tab.webView != nil else { return nil }
                let place = holder.superview.map { String(describing: type(of: $0)) } ?? "nil"
                return "\(tab.displayTitle.prefix(12)) in=\(place) size=\(Int(holder.frame.width))x\(Int(holder.frame.height)) web=\(Int(tab.webView?.frame.width ?? 0))x\(Int(tab.webView?.frame.height ?? 0))"
            }
            debugLog("warmstate warm=\(controller.warmer.debugWarm.map { $0.displayTitle.prefix(12) })\n" + lines.joined(separator: "\n"))
        case "panepages":
            // panepages: each pane's card, the page's view in it, and how the page sees its width (and any sideways
            // scroll), in the debug log.
            debugLog("panepages ahead=\(controller.root.pageSizes(for: controller.root.tiles).map { "\(Int($0.width))x\(Int($0.height))" }) tabs=\(controller.tabManager.selectedTab.map { controller.tabManager.panes(of: $0).map { $0.displayTitle.prefix(10) } } ?? [])")
            for (index, card) in controller.root.paneCards.enumerated() where !card.isHidden && card.superview != nil {
                guard let webView = card.webView else { debugLog("pane\(index) card=\(NSStringFromRect(card.frame)) no page"); continue }
                let page = webView.convert(webView.bounds, to: card)
                let holder = webView.superview.map { NSStringFromRect($0.convert($0.bounds, to: card)) } ?? "-"
                let probe = "[innerWidth, document.documentElement.clientWidth, document.documentElement.scrollWidth, scrollX, visualViewport ? visualViewport.width : -1, devicePixelRatio].join(' ')"
                webView.evaluateJavaScript(probe) { result, _ in
                    debugLog("pane\(index) card=\(NSStringFromRect(card.frame)) holder=\(holder) web=\(NSStringFromRect(page)) held=\(card.heldWidth.map { "\($0)" } ?? "nil") size=\(card.pageSize.map { "\($0)" } ?? "nil") scale=\(webView.value(forKey: "viewScale") ?? "?") magnification=\(webView.magnification) js=[inner clientW scrollW scrollX vvW dpr] \(result ?? "nil")")
                }
            }
        // barlayout: the bar above the page's controls, each with its frame in the window and how see-through it is,
        // a split's strips' too, in the debug log.
        case "barlayout":
            let bar = controller.root.topBar
            func line(_ view: NSView, _ name: String) -> String {
                var alpha = view.alphaValue, up = view.superview
                while let next = up { alpha *= next.alphaValue; up = next.superview }
                return "\(name) \(NSStringFromRect(view.convert(view.bounds, to: nil))) alpha=\(String(format: "%.2f", alpha))\(view.isHiddenOrHasHiddenAncestor ? " hidden" : "")"
            }
            var lines = [line(bar, "bar"), line(bar.sidebarButton, "toggle"), line(bar.pill, "pill")]
            for (i, strip) in bar.strips.enumerated() {
                lines += [line(strip, "strip\(i)"), line(strip.back, "  back"), line(strip.address, "  address"), line(strip.closeTab, "  close")]
            }
            debugLog("barlayout\n" + lines.joined(separator: "\n"))
        // translatestate: the address's Translate button and what the tab knows of its page's language, in the debug log.
        case "translatestate":
            let button = controller.sidebar.address.translateButton
            let tab = controller.tabManager.selectedTab
            debugLog("translatestate button=\(button.isHidden ? "hidden" : "shown") selected=\(button.isSelected) tip=\(button.toolTip ?? "") "
                     + "page=\(tab?.isTranslated == true ? "translated" : "original") foreign=\(tab?.foreignLanguage.map(PageTranslator.code(of:)) ?? "none") "
                     + "shown=\(tab.map(controller.showsTranslated) == true ? "translated" : "original") reader=\(controller.isReaderOpen)")
        case "togglepress":
            // togglepress down|up [n]: the n-th switch in the window (0 the first) held, or let go and flipped as a click
            // flips it, to see its look without a pointer. Only its look: what it switches isn't told.
            let parts = arg.split(separator: " ").map(String.init)
            func switches(in view: NSView) -> [Toggle] { (view as? Toggle).map { [$0] } ?? view.subviews.flatMap(switches) }
            let all = controller.window?.contentView.map(switches) ?? []
            let n = parts.count > 1 ? Int(parts[1]) ?? 0 : 0
            guard all.indices.contains(n) else { debugLog("togglepress: \(all.count) switches"); break }
            if parts.first == "down" { all[n].isPressed = true } else { all[n].isPressed = false; all[n].isOn.toggle() }
            debugLog("togglepress \(arg) of \(all.count) at \(all[n].convert(all[n].bounds, to: nil))")
        case "seltranslate":
            // seltranslate read|toggle|menu|menufrom|into <id>|from <id>|moved|magnify <x> [left|middle|right]|room|state: the Translate button beside the shown page's selection,
            // read as letting go of the mouse reads it; its card opened or closed as a click on it does; stepping aside
            // as for a scroll; the page pinched to a magnification; or where they are, logged.
            guard let webView = controller.selectedWebView as? BrowserWebView else { break }
            switch arg {
            case "read": webView.selectionTranslator.read(after: 0)
            case "toggle": webView.selectionTranslator.debugToggle()
            case "menu": webView.selectionTranslator.debugOpenMenu(source: false)
            case "menufrom": webView.selectionTranslator.debugOpenMenu(source: true)
            case _ where arg.hasPrefix("from "):
                // from <id>: chooses that language ("de") as the selection's own, as a click on it in the card's menu does.
                let id = String(arg.dropFirst(5))
                if !webView.selectionTranslator.debugChooseSource(id) { debugLog("seltranslate: the card's menu has no \(id) to translate from") }
            case _ where arg.hasPrefix("into "):
                // into <id>: chooses that language ("en", "en-GB") in the card's menu, as a click on it there does.
                let id = String(arg.dropFirst(5))
                if !webView.selectionTranslator.debugChooseTarget(id) { debugLog("seltranslate: the card's menu has no \(id)") }
            case "moved": webView.selectionTranslator.moved()
            case _ where arg.hasPrefix("magnify "):
                // magnify <x> [left|middle|right]: pinched to x, centred on the page's left edge, middle or right edge.
                let parts = arg.split(separator: " ").map(String.init)
                if parts.count > 1, let x = Double(parts[1]) {
                    let w = webView.bounds.width, at = parts.count > 2 ? parts[2] : ""
                    let px: CGFloat = at == "left" ? 0 : at == "right" ? w : w / 2
                    if at.isEmpty { webView.magnification = x } else { webView.setMagnification(x, centeredAt: NSPoint(x: px, y: webView.bounds.midY)) }
                }
            case "room":
                // room: which ways the page pinched in still pans sideways, as a swipe asks.
                let pinned = webView.value(forKey: "_pinnedState") as? UInt ?? 0
                debugLog("seltranslate room magnification=\(webView.magnification) pinned=\(pinned) room=\(SwipeNavigator.zoomedRoom(webView).map { "\($0.left),\($0.right)" } ?? "nil")")
            default: debugLog("seltranslate: \(webView.selectionTranslator.debugState)")
            }
        case "split":
            // Splits the shown tab with the one at this sidebar position.
            let list = controller.tabManager.navigableTabs
            if let tab = controller.tabManager.selectedTab, let n = Int(arg), list.indices.contains(n), list[n] !== tab {
                controller.tabManager.makeSplit(tab, with: list[n])
            }
        case "tile":
            // tile <n> <region>: the tab at this sidebar position into the shown page's split or tile group, where a
            // drop on that region of the page puts it (#160): left, right, top, bottom, topLeft, topRight, bottomLeft, bottomRight.
            let parts = arg.split(separator: " ").map(String.init)
            let list = controller.tabManager.navigableTabs
            if parts.count == 2, let n = Int(parts[0]), list.indices.contains(n), let region = TileRegion(rawValue: parts[1]),
               let current = controller.tabManager.selectedTab, list[n] !== current,
               let placed = TileShape.placing(region, beside: controller.tabManager.split(for: current)?.shape.regions ?? []) {
                controller.tabManager.tile(list[n], beside: current, .place(region: region, regions: placed))
            }
        case "tilehint":
            // tilehint <x> <y>: the hint a tab dragged to that point of the page (shares of its width and height) shows;
            // tilehint alone puts it away.
            let parts = arg.split(separator: " ").compactMap { Double($0) }
            if parts.count == 2, let current = controller.tabManager.selectedTab {
                let area = controller.root.cardFrame
                let point = NSPoint(x: area.minX + area.width * parts[0], y: area.minY + area.height * parts[1])
                controller.showDropHint(at: controller.root.convert(point, to: nil), beside: current)
            } else {
                controller.root.splitDropHint.show(nil)
            }
        case "rowdrag":
            // rowdrag <opt|cmd|plain>|<drop|esc>|<tab:|pin:|fav:|grp:><title>|<dx,dy>[:opt|:plain]|...: the tab's, pinned
            // page's or favorite's row picked up by a press in its middle (a tab's in a row of several: on its own part)
            // and carried by those offsets from there (points, right and down), a step every 16 ms and a pause at each,
            // then let go (or Esc). ⌥ (or ⌘, for the press) is held as the first part says, and ⌥ from a waypoint on as
            // its suffix says. Every event goes to this app alone: the pointer and other apps are left be. The log marks
            // a tab in a split or tile group with ⧉.
            let parts = arg.components(separatedBy: "|")
            guard parts.count >= 4, let window = controller.window else { debugLog("rowdrag \(arg): bad arguments"); break }
            let number = window.windowNumber, startOption = parts[0] == "opt", startCommand = parts[0] == "cmd", ends = parts[1]
            var option = startOption
            var waypoints: [(offset: NSPoint, option: Bool)] = []
            for part in parts.dropFirst(3) {
                let bits = part.components(separatedBy: ":")
                if bits.count > 1 { option = bits[1] == "opt" }
                let n = bits[0].split(separator: ",").compactMap { Double($0) }
                if n.count == 2 { waypoints.append((NSPoint(x: n[0], y: n[1]), option)) }
            }
            let press: (NSPoint) -> NSEvent = { start in
                var t = ProcessInfo.processInfo.systemUptime + 0.15, at = start
                var steps: [(at: TimeInterval, post: () -> Void)] = []
                for waypoint in waypoints {
                    let to = NSPoint(x: start.x + waypoint.offset.x, y: start.y - waypoint.offset.y), from = at
                    for i in 1...20 {
                        let k = CGFloat(i) / 20, point = NSPoint(x: from.x + (to.x - from.x) * k, y: from.y + (to.y - from.y) * k)
                        let held = waypoint.option
                        steps.append((t, { postMouse(.leftMouseDragged, at: point, option: held, window: number) }))
                        t += 0.016
                    }
                    at = to
                    t += 0.35
                }
                let last = at, held = waypoints.last?.option ?? startOption
                steps.append((t, {
                    if ends == "esc", let esc = NSEvent.keyEvent(with: .keyDown, location: last, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                                   windowNumber: number, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                                                                   isARepeat: false, keyCode: 53) {
                        NSApp.postEvent(esc, atStart: false)
                    } else {
                        postMouse(.leftMouseUp, at: last, option: held, window: number)
                    }
                }))
                postInTime(steps)
                return NSEvent.mouseEvent(with: .leftMouseDown, location: start, modifierFlags: startOption ? [.option] : startCommand ? [.command] : [],
                                          timestamp: ProcessInfo.processInfo.systemUptime,
                                          windowNumber: number, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            }
            let kind = parts[2].prefix(4), title = String(parts[2].dropFirst(4))
            pickUpSoon {
                let picked = kind == "fav:" ? controller.sidebar.favorites.debugDrag(title: title, event: press)
                    : kind == "grp:" ? controller.sidebar.list.debugDragGroup(name: title, event: press)
                    : controller.sidebar.list.debugDrag(title: title, pinned: kind == "pin:", event: press)
                let space = controller.tabManager.currentSpaceID
                let tabs = controller.tabManager.tabs(in: space).map { $0.title + (controller.tabManager.split(for: $0) != nil ? " ⧉" : "") }
                debugLog("rowdrag \(arg) => picked=\(picked) tabs=[\(tabs.joined(separator: " / "))] "
                         + "pinned=[\(Library.shared.bookmarks(in: space).map(\.title).joined(separator: " / "))] "
                         + "favorites=[\(Library.shared.favorites(in: controller.tabManager.profile.id).map(\.title).joined(separator: " / "))]")
            }
        case "panedrag":
            // panedrag <pane> <x> <y>: the group's pane at that index picked up by its strip and carried to that point
            // (shares of the page area's width and height; below 0 is the sidebar), as a drag would (#160). Again moves
            // it on; panedrag alone calls it off (Esc), panedrop [opt] lets go (opt: with ⌥ held).
            let parts = arg.split(separator: " ").compactMap { Double($0) }
            guard parts.count == 3, let window = controller.window, let current = controller.tabManager.selectedTab,
                  let pair = controller.tabManager.split(for: current), pair.ids.indices.contains(Int(parts[0])),
                  let tab = controller.tabManager.tab(with: pair.ids[Int(parts[0])]) else {
                debugLog("panedrag \(arg): no pane (selected \(controller.tabManager.selectedTab?.title ?? "none"))")
                debugPaneDrag?.cancel()
                debugPaneDrag = nil
                debugPaneDragPoint = nil
                break
            }
            let area = controller.root.cardFrame
            let point = window.convertPoint(toScreen: controller.root.convert(NSPoint(x: area.minX + area.width * parts[1], y: area.minY + area.height * parts[2]), to: nil))
            if debugPaneDrag?.tab !== tab {
                debugPaneDrag?.cancel()
                let card = controller.root.paneCards[Int(parts[0])]
                debugPaneDrag = PaneDrag(controller: controller, tab: tab, card: card, at: window.convertPoint(toScreen: card.header.convert(NSPoint(x: card.header.bounds.midX, y: card.header.bounds.midY), to: nil)))
                debugPaneDrag?.lift()
            }
            debugPaneDrag?.moved(to: point)
            debugPaneDragPoint = point
            debugLog("panedrag \(arg) => \(String(describing: debugPaneDrag?.target)) at \(point)")
        case "rowhover":
            // rowhover <n>: the row of the tab at this place in the list as if the pointer were over it; off: none.
            let tabs = controller.tabManager.currentTabs
            for tab in tabs { (controller.sidebar.list.row(for: tab) as? SidebarRowView)?.isHovered = false }
            if let n = Int(arg), tabs.indices.contains(n) { (controller.sidebar.list.row(for: tabs[n]) as? SidebarRowView)?.isHovered = true }
        case "groupnamed":
            // groupnamed <word>|<word>|...: the tabs whose titles have these words, side by side as a split (two), a
            // half and two quarters (three) or a grid (four).
            let words = arg.components(separatedBy: "|")
            let tabs = words.compactMap { word in controller.tabManager.currentTabs.first { $0.title.contains(word) } }
            let regions: [[TileRegion]] = [[.left, .right], [.left, .topRight, .bottomRight], [.topLeft, .topRight, .bottomLeft, .bottomRight]]
            if tabs.count == words.count, (2...4).contains(tabs.count) {
                controller.tabManager.makeGroup(tabs, shape: TileShape(regions: regions[tabs.count - 2]))
            }
        case "selectnamed":
            if let tab = controller.tabManager.currentTabs.first(where: { $0.title.contains(arg) }) { controller.tabManager.select(tab) }
        case "rowhovernamed":
            for tab in controller.tabManager.currentTabs { (controller.sidebar.list.row(for: tab) as? SidebarRowView)?.isHovered = false }
            if let tab = controller.tabManager.currentTabs.first(where: { $0.title.contains(arg) }) {
                (controller.sidebar.list.row(for: tab) as? SidebarRowView)?.isHovered = true
            }
        case "pinhovernamed":
            // pinhovernamed <title>: hovers the pinned row or favorite whose title starts with this; otherwise clears
            // hover.
            for case let row as SidebarRowView in controller.sidebar.list.subviews { row.isHovered = false }
            for mark in Library.shared.favorites { (controller.sidebar.favorites.tile(for: mark.id) as? InteractiveView)?.isHovered = false }
            if let mark = (Library.shared.spaces.flatMap(\.bookmarks) + Library.shared.favorites).first(where: { $0.title.hasPrefix(arg) }) {
                let view = Library.shared.isFavorite(mark.id) ? controller.sidebar.favorites.tile(for: mark.id) : controller.sidebar.list.bookmarkRow(mark.id)
                (view as? InteractiveView)?.isHovered = true
                debugLog("pinhovernamed \(arg) => \(view.map { String(describing: type(of: $0)) } ?? "none")")
            }
        case "zoompane":
            // zoompane <n>: the shown group's pane n zoomed over the rest, or put back, as ⇧-clicking its part of the
            // row does; zoompane alone puts any zoomed pane back.
            if let n = Int(arg), let current = controller.tabManager.selectedTab, let pair = controller.tabManager.split(for: current),
               pair.ids.indices.contains(n), let tab = controller.tabManager.tab(with: pair.ids[n]) {
                controller.listZoomPane(tab)
            } else {
                controller.unzoomPane()
            }
        case "moveregion":
            // moveregion: whether a press would move the window, at points across each pane's strip and elsewhere in
            // the title bar's band, from the drag region AppKit last gave the window server (which starts the move
            // before the app sees the press), in the debug log.
            guard let window = controller.window, let content = window.contentView else { break }
            let band = window.standardWindowButton(.closeButton)?.superview?.superview?.frame ?? .zero
            func probe(_ name: String, _ point: NSPoint) -> String {
                let moves = windowServerMoves(window, at: point).map { $0 ? "MOVES" : "stays" } ?? "?"
                return "\(name)(\(Int(point.x)),\(Int(point.y))\(band.contains(point) ? " band" : ""))=\(moves)"
            }
            var probes: [String] = []
            for (i, card) in controller.root.paneCards.enumerated() where card.window != nil && !card.isHiddenOrHasHiddenAncestor {
                let header = card.header
                guard !header.isHiddenOrHasHiddenAncestor, !header.isInBar else { continue }
                let r = header.convert(header.bounds, to: nil)
                probes += [probe("strip\(i).lead", NSPoint(x: r.minX + 2, y: r.midY)),
                           probe("strip\(i).mid", NSPoint(x: r.midX, y: r.maxY - 2)),
                           probe("strip\(i).trail", NSPoint(x: r.maxX - 2, y: r.midY)),
                           probe("strip\(i).line", NSPoint(x: r.midX + 7, y: r.minY + 0.5))]
                if !header.address.isHidden { let a = header.address.convert(header.address.bounds, to: nil); probes.append(probe("strip\(i).address", NSPoint(x: a.midX, y: a.midY))) }
                let b = header.back.convert(header.back.bounds, to: nil)
                probes.append(probe("strip\(i).back", NSPoint(x: b.midX, y: b.midY)))
            }
            let top = content.bounds.maxY - 3
            let side = controller.root.sidebarContainer
            if !side.isHiddenOrHasHiddenAncestor, side.frame.width > 0 {
                let s = side.convert(side.bounds, to: nil)
                probes.append(probe("sidebar.top", NSPoint(x: s.midX, y: min(s.maxY, top + 3) - 6)))
            }
            probes.append(probe("frame.topEdge", NSPoint(x: content.bounds.maxX - 40, y: content.bounds.maxY - 1)))
            debugLog("moveregion band=\(band) " + probes.joined(separator: " "))
        case "rowdump":
            // rowdump: the shown tab's row's parts, where each is and whether it shows, in the debug log.
            if let tab = controller.tabManager.selectedTab, let row = controller.sidebar.list.row(for: tab) {
                debugLog("rowdump \(row.frame) " + row.subviews.map { "\(type(of: $0)) \($0.frame) hidden=\($0.isHidden) alpha=\($0.alphaValue)" }.joined(separator: " | "))
            }
        case "rowrename":
            // rowrename <n>: the shown tab's row starts renaming the page in its part n, as a double-click there does.
            if let tab = controller.tabManager.selectedTab, let row = controller.sidebar.list.row(for: tab) as? TabRowView,
               let n = Int(arg), row.pages.indices.contains(n) {
                row.beginRename(page: row.pages[n])
            }
        case "panedrop":
            guard let drag = debugPaneDrag, let point = debugPaneDragPoint else { break }
            drag.drop(at: point, option: arg == "opt")
            debugPaneDrag = nil
        case "unsplit": controller.closeSplitView(nil)
        // splitorient: side by side to stacked or back, as the split's own button does.
        case "splitorient": controller.toggleSplitOrientation(nil)
        case "closetab": controller.closeTab(nil)
        // closeat <i>,<j>,...: the current space's tabs at those places in its list closed, as their × would (to tidy up
        // after a test).
        case "closeat":
            let tabs = controller.tabManager.tabs(in: controller.tabManager.currentSpaceID)
            let picked = arg.split(separator: ",").compactMap { Int($0) }.filter(tabs.indices.contains).map { tabs[$0] }
            controller.tabManager.close(picked)
        // forgetnamed <title>: the current space's pinned pages and its profile's favorites whose title has <title>
        // removed (to tidy up after a test).
        case "forgetnamed":
            let space = controller.tabManager.currentSpaceID
            let marks = (Library.shared.bookmarks(in: space) + Library.shared.favorites(in: controller.tabManager.profile.id)).filter { $0.title.contains(arg) }
            for mark in marks { if let live = controller.tabManager.bookmarkTab(for: mark.id) { controller.tabManager.close(live) } }
            Library.shared.removeBookmarks(marks.map(\.id))
        case "flydownload": controller.debugFlyDownload(arg.isEmpty ? "Shanghai Guide.pdf" : arg)
        case "readerjs":
            controller.debugReaderWebView?.evaluateJavaScript(arg) { result, error in
                debugLog("readerjs => \(String(describing: result).prefix(1500)) \(error.map { String(describing: $0) } ?? "")")
            }
        case "find": controller.findBar.show(query: arg)
        case "findclose": controller.findBar.hide()
        // findnext, findprev: Return and Shift-Return. findstate <path>: bar, ticks and marks (JSON). findtick <n>:
        // clicks the nth tick.
        case "findnext": controller.findBar.next(backwards: false)
        case "findprev": controller.findBar.next(backwards: true)
        case "findstate": controller.findBar.debugState(to: arg)
        case "findtick": controller.findBar.debugPickTick(Int(arg) ?? 0)
        // findtype <text>: typed into the find bar a character at a time, each its own search. finddelete: Delete there.
        case "findtype": controller.findBar.debugType(arg)
        case "finddelete": controller.findBar.debugDelete()
        // motionsheet, motionmenu [close]: a confirmation and a menu to watch show up and go (cancelsheet closes the sheet).
        case "motionsheet":
            if let host = controller.window?.contentView {
                ConfirmSheet.show(in: host, title: "Close 3 Tabs?", message: "They stay in History.", confirmTitle: "Close") { _ in }
            }
        case "motionmenu":
            if arg == "close" { MenuPanel.current?.close() } else {
                MenuPanel.show([.item(.init(title: "Copy Link") {}), .item(.init(title: "Share…") {}), .separator,
                                .item(.init(title: "Close Tab") {})], from: controller.sidebar.address)
            }
        case "peek": if let url = URL(string: arg) { controller.open(url, disposition: .peek) }
        case "peekclose": controller.peek.close()
        case "switcher": controller.debugSwitcher(arg)
        case "switchermouse":
            // switchermouse state | moved|down|up x y (window points, bottom-left origin) [still]: the pointer while
            // ⌃Tab's cards are up, Control held; `still` keeps the pointer as unmoved since they came up.
            let f = arg.split(separator: " ").map(String.init)
            let switcher = controller.debugTabSwitcher
            if f.first == "state" { debugLog("switchermouse \(switcher.debugState)"); break }
            guard f.count >= 3, let x = Double(f[1]), let y = Double(f[2]), let window = controller.window else { break }
            switcher.debugPointerMoved = !f.contains("still")
            let type: NSEvent.EventType = f[0] == "down" ? .leftMouseDown : f[0] == "up" ? .leftMouseUp : .mouseMoved
            guard let event = NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: y), modifierFlags: [.control], timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: type == .mouseMoved ? 0 : 1, pressure: 1) else { break }
            let taken = switcher.handleMouse(event)
            debugLog("switchermouse \(f[0]) taken=\(taken) selectedTab=\(controller.selectedTab?.url?.host() ?? "-") \(switcher.debugState)")
        // spaceswitcher [down|up|tab|return|esc|again|back|1-9|state <path>]: opens the space switcher (or moves it on, as its
        // shortcut does), presses a key in it, or writes its rows, ">" on the choice and "*" on the space you're in.
        case "spaceswitcher": controller.debugSpaceSwitcher(arg)
        case "appearance":
            NSApp.appearance = arg == "dark" ? NSAppearance(named: .darkAqua) : arg == "light" ? NSAppearance(named: .aqua) : nil
        // darkpages off|system|scheduled|always: Settings › Appearance › Dark pages. darkschedule HH:MM HH:MM: its
        // schedule's hours, to the minute (Settings lists half hours). darksite on|off|follow: the site panel's
        // Dark page row for the page in front. darkstate: what the page script found there, in the debug log.
        // darkblack on|off: Settings › Appearance › Pure black backgrounds.
        case "darkpages": if let mode = DarkPages.Mode(rawValue: arg) { DarkPages.mode = mode }
        case "darkschedule":
            let minutes = arg.split(separator: " ").compactMap { time -> Int? in
                let parts = time.split(separator: ":").compactMap { Int($0) }
                guard parts.count == 2, (0..<24).contains(parts[0]), (0..<60).contains(parts[1]) else { return nil }
                return parts[0] * 60 + parts[1]
            }
            if minutes.count == 2 { DarkPages.schedule = DarkSchedule(start: minutes[0], end: minutes[1]) }
        case "darkblack": DarkPages.pureBlack = arg == "on"
        case "darksite": DarkPages.setChoice(arg == "follow" ? nil : arg == "on", for: controller.tabManager.selectedTab?.url)
        // darkforce on|off: the site panel's Force dark row for the page in front.
        case "darkforce": DarkPages.setForced(arg == "on", for: controller.tabManager.selectedTab?.url)
        // cookiebanners reject|leave: Settings › Privacy › Cookie banners. cookiesite on|off|follow: the site panel's
        // Cookie banners row for the page in front (without its reload). cookiestate: what was found on that page, in
        // the debug log.
        case "cookiebanners": if let mode = CookieBanners.Mode(rawValue: arg) { CookieBanners.mode = mode }
        case "cookiesite": CookieBanners.setChoice(arg == "follow" ? nil : arg == "on", for: controller.tabManager.selectedTab?.url)
        case "cookiestate":
            let url = controller.tabManager.selectedTab?.url
            let found = CookieBanners.outcome(in: controller.selectedWebView, site: CookieBanners.site(of: url) ?? "")
            debugLog("cookiestate \(url?.absoluteString ?? "") handles=\(CookieBanners.handles(url)) found=\(found.map { "\($0)" } ?? "nothing")")
        // keepawake on|off: the site panel's Keep tabs awake row for the page in front.
        case "keepawake": KeepAwake.set(arg == "on", for: controller.tabManager.selectedTab?.url)
        // fsfill screen|page: Settings › Tabs › Full screen videos fill. fssite page|screen|follow: the site panel's
        // Full screen fills the page row for the page in front. fsesc: Esc in the window, as the key would be.
        // fsstate <path>: whether each tab of the window fills its page (JSON).
        case "fsfill": if let fill = PageFullScreen.Fill(rawValue: arg) { PageFullScreen.fill = fill }
        case "fssite": PageFullScreen.setChoice(arg == "follow" ? nil : PageFullScreen.Fill(rawValue: arg), for: controller.tabManager.selectedTab?.url)
        case "fsesc": if let tab = controller.tabManager.selectedTab { PageFullScreen.exit(tab) }
        case "fsstate":
            let rows = controller.tabManager.navigableTabs.map { ["title": $0.displayTitle, "fills": $0.isInPageFullScreen, "selected": $0 === controller.tabManager.selectedTab] as [String: Any] }
            if let data = try? JSONSerialization.data(withJSONObject: ["tabs": rows, "fill": PageFullScreen.fill.rawValue, "windowFullScreen": controller.window?.styleMask.contains(.fullScreen) == true], options: [.prettyPrinted]) {
                try? data.write(to: URL(fileURLWithPath: arg))
            }
        case "fsgeom":
            // fsgeom <path>: each card with a page: the card's page area, the page's holder and the page itself (window
            // points), what WebKit keeps clear at the page's edges, its full screen state and the size the page sees (JSON).
            var rows: [[String: Any]] = []
            let group = DispatchGroup()
            func rect(_ r: NSRect) -> [CGFloat] { [r.minX, r.minY, r.width, r.height] }
            for card in controller.root.paneCards where !card.isHidden {
                guard let webView = card.webView else { continue }
                var row: [String: Any] = ["card": rect(card.convert(card.bounds, to: nil)), "page": rect(webView.convert(webView.bounds, to: nil)),
                                          "pageFrame": rect(webView.frame), "parent": webView.superview.map { "\(type(of: $0))" } ?? "none",
                                          "holderInCard": (webView as? BrowserWebView)?.owner?.pageHolder.map { $0.isDescendant(of: card) } ?? false,
                                          "fullscreen": webView.fullscreenState.rawValue, "inWindow": webView.window === controller.window,
                                          "magnification": webView.magnification,
                                          "safeArea": [webView.safeAreaInsets.top, webView.safeAreaInsets.left, webView.safeAreaInsets.bottom, webView.safeAreaInsets.right]]
                for key in ["_topContentInset", "_automaticallyAdjustsContentInsets", "_pageScale", "_viewScale"] where webView.responds(to: NSSelectorFromString(key)) {
                    row[key] = "\(webView.value(forKey: key) ?? "nil")"
                }
                if let holder = webView.superview {
                    row["holder"] = rect(holder.convert(holder.bounds, to: nil))
                    row["holderViews"] = holder.subviews.map { "\(type(of: $0)) \(rect($0.frame))" }
                }
                if #available(macOS 26.0, *) {
                    let i = webView.obscuredContentInsets
                    row["insets"] = [i.top, i.left, i.bottom, i.right]
                }
                group.enter()
                webView.evaluateJavaScript("[innerWidth, innerHeight, document.documentElement.clientWidth, document.documentElement.clientHeight, devicePixelRatio, !!document.fullscreenElement].join(' ')") { result, _ in
                    row["inner"] = result as? String ?? "?"
                    rows.append(row)
                    group.leave()
                }
            }
            group.notify(queue: .main) {
                if let data = try? JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted, .sortedKeys]) { try? data.write(to: URL(fileURLWithPath: arg)) }
            }
        // developer on|off: Settings › Developer › Developer tools. devsite add|remove <site>: its list.
        // devstate: the switch, the list and which open tabs are development tabs, in the debug log.
        case "developer": DeveloperTools.isOn = arg == "on"
        // visitanyway: the certificate warning's "Visit anyway", on the tab you're in.
        case "visitanyway": controller.tabManager.selectedTab?.debugVisitAnyway()
        // devtrust on|off: Settings › Developer › Trust certificates of servers on this Mac.
        case "devtrust": DeveloperTools.trustsLocalServers = arg == "on"
        case "devsite":
            let parts = arg.split(separator: " ").map(String.init)
            if parts.count == 2, let site = DevelopmentSites.entry(from: parts[1]) {
                if parts[0] == "add" { DevelopmentSites.add(site) } else if parts[0] == "remove" { DevelopmentSites.remove(site) }
            }
        // devlook follow|light|dark and devprint on|off: the developer tools' Page Appearance and Show Print Styles for
        // the tab in front. devlook alone: what the tab chose, what's in effect and what the page itself sees.
        case "devlook", "devprint":
            guard let tab = controller.tabManager.selectedTab else { break }
            if name == "devprint", arg == "on" || arg == "off" { tab.developer.printStyles = arg == "on" }
            if name == "devlook" {
                switch arg {
                case "follow": tab.developer.appearance = .followsMac
                case "light": tab.developer.appearance = .light
                case "dark": tab.developer.appearance = .dark
                default: break
                }
            }
            let chosen = tab.developer, effect = tab.developerInEffect
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                let script = "[matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'light', matchMedia('print').matches ? 'print' : 'screen', getComputedStyle(document.documentElement).filter].join(' ')"
                tab.webView?.evaluateJavaScript(script) { result, _ in
                    debugLog("devlook => chose=\(chosen.appearance) print=\(chosen.printStyles) effect=\(effect.appearance) print=\(effect.printStyles) view=\(tab.webView?.appearance?.name.rawValue ?? "-") media=\(tab.webView?.mediaType ?? "-") page: \(result as? String ?? "-") darkened=\(tab.darkPage?.darkened ?? false)")
                }
            }
        // devjs, devimages, devstyles, devoutline on|off, devua mn|iphone|ipad|chrome|firefox: the developer tools'
        // toggles for the front tab; after reload, logs the page's state.
        case "devjs", "devimages", "devstyles", "devua", "devoutline":
            guard let tab = controller.tabManager.selectedTab else { break }
            if name == "devjs", arg == "on" || arg == "off" { tab.developer.javaScriptOff = arg == "off" }
            if name == "devimages", arg == "on" || arg == "off" { tab.developer.imagesOff = arg == "off" }
            if name == "devstyles", arg == "on" || arg == "off" { tab.developer.stylesOff = arg == "off" }
            if name == "devoutline", arg == "on" || arg == "off" { tab.developer.outlines = arg == "on" }
            if name == "devua", let agent = ["mn": DeveloperState.UserAgent.mn, "iphone": .iPhone, "ipad": .iPad, "chrome": .chrome, "firefox": .firefox][arg] {
                tab.developer.userAgent = agent
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { DebugBridge.logDeveloperPage(of: tab) }
        // devpage [n]: logs the same line for the front tab or the tab at n, changing nothing.
        case "devpage":
            let tabs = controller.tabManager.currentTabs
            guard let tab = Int(arg).flatMap({ tabs.indices.contains($0) ? tabs[$0] : nil }) ?? controller.tabManager.selectedTab else { break }
            DebugBridge.logDeveloperPage(of: tab)
        // devsize <width> <height> | fill | rotate: the developer tools' Page Size for the tab in front; then the
        // page's size and its holder's, and what's docked in it, in the debug log.
        case "devsize":
            guard let tab = controller.tabManager.selectedTab else { break }
            let n = arg.split(separator: " ").compactMap { Double($0) }
            if n.count == 2 { tab.developer.size = CGSize(width: n[0], height: n[1]) }
            if arg == "fill" { tab.developer.size = nil }
            if arg == "rotate" { tab.developer.size = tab.developer.rotatedSize }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                controller.root.layoutSubtreeIfNeeded()
                let holder = tab.pageHolder
                let subs = (holder?.subviews ?? []).map { "\(type(of: $0)) \(Int($0.frame.width))x\(Int($0.frame.height))" }.joined(separator: " | ")
                debugLog("devsize => chose=\(tab.developer.size.map { "\(Int($0.width))x\(Int($0.height))" } ?? "fill") card=\(controller.root.card.pageSize.map { "\(Int($0.width))x\(Int($0.height))" } ?? "fill") holder=\(holder.map { NSStringFromRect($0.frame) } ?? "-") docked=\(holder.map { NSStringFromSize($0.dockedRoom) } ?? "-") subs: \(subs) color=\(tab.pageColor != nil) scale=\(controller.root.card.pageScale) grips=\(controller.root.card.debugGrips)")
            }
        // devbar on|off: Settings › Developer › Tools above the page. devbar: where the tools are, in the debug log.
        case "devbar":
            if arg == "on" || arg == "off" { DeveloperTools.showsInBar = arg == "on" }
            let card = controller.root.card
            let tools = controller.root.topBar.accessory as? DeveloperBarTools
            let on = controller.tabManager.selectedTab
            debugLog("devbar => tab=\(on?.url?.host() ?? "-") development=\(on?.isDevelopment ?? false) errors=\(on?.pageErrorCount ?? 0) shows=\(tools != nil) frame=\(tools.map { NSStringFromRect($0.frame) } ?? "-") buttons=\(tools?.shown ?? 0) page=\(card.webView?.superview.map { NSStringFromRect($0.frame) } ?? "-")")
        // devphone: View › Developer › Open on Your Phone… for the tab in front, and the address it gives, in the debug log.
        case "devphone":
            controller.openOnPhone(nil)
            debugLog("devphone => lan=\(PhoneLink.lanAddress() ?? "-") url=\(controller.tabManager.selectedTab?.url.flatMap { PhoneLink.url(for: $0, lanAddress: PhoneLink.lanAddress()) }?.absoluteString ?? "-")")
        // devmode: View › Developer › Turn On (or Off) Developer Mode for This Site, toast and all.
        case "devmode": controller.toggleDevelopmentSite(nil)
        case "devstate":
            let tabs = controller.tabManager.allTabs.map { "\($0.url?.host() ?? "-"):\($0.url?.port ?? 0)=\($0.isDevelopment)" }.sorted()
            let front = controller.tabManager.selectedTab
            debugLog("devstate => on=\(DeveloperTools.isOn) sites=\(DevelopmentSites.sites) tabs=\(tabs) front=\(front?.displayTitle ?? "-") failed=\(front?.showsErrorPage ?? false)")
        // addressdrop <sidebar|pane1..4|mini> <hold|release|text>: the drop ring on that address field, or text (a link,
        // an address, words) let go on it, through the same steps a drop takes (#182).
        case "addressdrop":
            let f = arg.split(separator: " ", maxSplits: 1).map(String.init)
            guard f.count == 2 else { break }
            let drop: AddressDrop?
            if f[0] == "sidebar" { drop = controller.sidebar.address.drop }
            else if f[0] == "mini" { drop = MiniWindowController.all.last?.debugAddressDrop }
            else if f[0].hasPrefix("pane"), let n = Int(f[0].dropFirst(4)), controller.root.paneCards.indices.contains(n - 1) { drop = controller.root.paneCards[n - 1].header.address.drop }
            else { drop = nil }
            switch f[1] {
            case "hold": drop?.debugHold(true)
            case "release": drop?.debugHold(false)
            default: debugLog("addressdrop \(f[0]) handled=\(drop?.debugDrop(f[1]) ?? false)")
            }
        case "darkstate":
            controller.selectedWebView?.callAsyncJavaScript("return window.__mnDark ? JSON.stringify(window.__mnDark.state()) : 'none'",
                                                            arguments: [:], in: nil, in: DarkPages.world) { result in
                let tab = controller.tabManager.selectedTab?.darkPage
                let color = controller.tabManager.selectedTab?.pageColor.map(DarkPages.hex) ?? "none"
                let look = controller.selectedWebView?.appearance?.name.rawValue ?? "none"
                let under = controller.selectedWebView?.underPageBackgroundColor.map(DarkPages.hex) ?? "none"
                let theme = controller.selectedWebView?.themeColor.map(DarkPages.hex) ?? "none"
                debugLog("darkstate => \(result) tab=\(String(describing: tab)) pageColor=\(color) under=\(under) theme=\(theme) look=\(look)")
            }
        // darkseen forget: drops the profile's sites seen dark, as clearing History does.
        case "darkseen": if arg == "forget" { DarkSeen.forget(in: controller.tabManager.profile.store) }
        case "resize":
            let n = arg.split(separator: " ").compactMap { Double($0) }
            // resize <w> <h> [x y]: the window's size, and its place on screen (bottom left) when given.
            if n.count == 2 || n.count == 4, let window = controller.window {
                var frame = window.frame
                frame.size = NSSize(width: n[0], height: n[1])
                if n.count == 4 { frame.origin = NSPoint(x: n[2], y: n[3]) }
                window.setFrame(frame, display: true)
            }
        case "age":
            // Pretend the tab at index was last looked at N hours ago, to see fading.
            let n = arg.split(separator: " ").compactMap { Double($0) }
            if n.count == 2, controller.tabManager.currentTabs.indices.contains(Int(n[0])) {
                controller.tabManager.currentTabs[Int(n[0])].lastActivated = Date().addingTimeInterval(-n[1] * 3600)
                controller.sidebar.list.refreshRows()
            }
        case "agefav":
            // agefav <minutes>: pretend every favorite but the one shown was last looked at that long ago.
            let minutes = Double(arg) ?? 30
            for tab in controller.tabManager.allTabs where tab.isFavorite && tab !== controller.tabManager.selectedTab {
                tab.lastActivated = Date().addingTimeInterval(-minutes * 60)
            }
        case "edgedrag": controller.root.debugEdgeDrag(arg)
        case "spacedrag": controller.sidebar.debugSpaceDrag(arg)
        case "sidebarwidth":
            // sidebarwidth <points>: as a drag of the sidebar's edge would leave it, within its narrowest and widest.
            if let n = Double(arg) {
                controller.root.sidebarWidth = min(max(n, Tokens.Metric.sidebarMinWidth), Tokens.Metric.sidebarMaxWidth)
                controller.root.needsLayout = true
            }
        case "windowid":
            if let window = controller.window {
                let screenHeight = NSScreen.screens.first?.frame.height ?? 0
                let topLeftY = screenHeight - window.frame.maxY
                let info = "\(window.windowNumber) \(ProcessInfo.processInfo.processIdentifier) \(Int(window.frame.minX)) \(Int(topLeftY))"
                try? info.write(toFile: arg, atomically: true, encoding: .utf8)
            }
        case "layout":
            // layout <path>: every sidebar row, favorite and space dot, with its frame (window points, top left).
            let items = controller.sidebar.favorites.debugTiles() + controller.sidebar.list.debugRows() + controller.sidebar.debugDots()
            let json = items.map { ["name": $0.0, "x": $0.1.minX, "y": $0.1.minY, "w": $0.1.width, "h": $0.1.height] as [String: Any] }
            if let data = try? JSONSerialization.data(withJSONObject: json) { try? data.write(to: URL(fileURLWithPath: arg)) }
        case "state":
            // state <path>: each space's tabs and pinned tabs, the favorites, splits shown as "A|B".
            let m = controller.tabManager
            func pair(_ tab: Tab) -> String { m.panes(of: tab).map(\.displayTitle).joined(separator: "|") }
            func pinned(_ ids: [UUID]) -> [String] {
                var out: [String] = [], seen = Set<UUID>()
                for id in ids where !seen.contains(id) {
                    let both = Library.shared.pinnedSplit(containing: id).map(\.ids) ?? [id]
                    both.forEach { seen.insert($0) }
                    out.append(both.compactMap { Library.shared.bookmark($0)?.title }.joined(separator: "|"))
                }
                return out
            }
            let spaces: [[String: Any]] = Library.shared.spaces.map { space in
                var seen = Set<UUID>()
                let tabs = m.tabs(in: space.id).compactMap { tab -> String? in
                    if seen.contains(tab.id) { return nil }
                    seen.insert(tab.id); m.partners(of: tab).forEach { seen.insert($0.id) }
                    return pair(tab)
                }
                return ["name": space.name, "tabs": tabs, "pinned": pinned(space.bookmarks.map(\.id)),
                        "folders": (space.folders ?? []).map { f in ["name": f.name, "pages": f.bookmarkIDs.compactMap { Library.shared.bookmark($0)?.title }] }]
            }
            // Every pinned page and favorite as undo must bring it back, and any tab listed twice.
            func detail(_ bookmark: Bookmark) -> [String: Any] {
                ["id": bookmark.id.uuidString, "title": bookmark.title, "url": bookmark.url.absoluteString,
                 "loaded": m.bookmarkTab(for: bookmark.id) != nil, "folder": Library.shared.folderID(containing: bookmark.id)?.uuidString ?? ""]
            }
            let duplicates = m.tabsBySpace.values.reduce(0) { $0 + $1.count - Set($1.map(ObjectIdentifier.init)).count }
            let json: [String: Any] = ["spaces": spaces, "favorites": pinned(Library.shared.favorites.map(\.id)),
                                       "current": Library.shared.space(m.currentSpaceID)?.name ?? "",
                                       "pins": Library.shared.spaces.flatMap(\.bookmarks).map(detail), "favs": Library.shared.favorites.map(detail),
                                       "duplicates": duplicates, "windows": WindowManager.shared.controllers.count,
                                       // Carried copies still on screen: none once every drag is over.
                                       "carried": NSApp.windows.filter { $0 is NSPanel && $0.isVisible && $0.ignoresMouseEvents && $0.level == .floating }.count,
                                       "spaceOrder": Library.shared.spaces.map(\.name)]
            if let data = try? JSONSerialization.data(withJSONObject: json) { try? data.write(to: URL(fileURLWithPath: arg)) }
        case "dump":
            var out = ""
            func walk(_ v: NSView, _ depth: Int) {
                out += String(repeating: "  ", count: depth) + "\(type(of: v)) \(v.frame) hidden=\(v.isHidden) alpha=\(v.alphaValue)\n"
                if depth < 6 { v.subviews.forEach { walk($0, depth + 1) } }
            }
            if let frameView = controller.window?.contentView?.superview { walk(frameView, 0) }
            try? out.write(toFile: arg, atomically: true, encoding: .utf8)
        case "tl":
            let n = arg.split(separator: " ").compactMap { Double($0) }
            if n.count == 2 { (controller.window as? BrowserWindow)?.trafficLightOrigin = NSPoint(x: n[0], y: n[1]) }
        case "wheel":
            // wheel x y dy: a scroll-wheel turn at a point (window points, top-left origin), handed to the window as one
            // would arrive, inside the app only; dy in lines, negative scrolls down.
            let f = arg.split(separator: " ").compactMap { Double($0) }
            guard f.count >= 3, let window = controller.window,
                  let cg = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: Int32(f[2]), wheel2: 0, wheel3: 0) else { break }
            let screen = window.convertPoint(toScreen: NSPoint(x: f[0], y: window.frame.height - f[1]))
            cg.location = CGPoint(x: screen.x, y: (NSScreen.screens.first?.frame.height ?? 0) - screen.y)
            if let event = NSEvent(cgEvent: cg) { window.sendEvent(event) }
        case "gearclicks":
            // gearclicks <ms> [n] [single]: n presses (2) on the gear's spot, <ms> apart, handed to the window as the Mac
            // sends them with the pointer still: each a double-click's next (clickCount 1, 2, …) unless `single`. Logs
            // what each press landed on and whether Settings show after it.
            let f = arg.split(separator: " ").map(String.init)
            let gap = (Double(f.first ?? "") ?? 150) / 1000, count = f.count > 1 ? Int(f[1]) ?? 2 : 2
            let single = f.contains("single")
            guard let window = controller.window else { break }
            let gear = controller.sidebar.settingsButton
            let point = gear.convert(NSPoint(x: gear.bounds.midX, y: gear.bounds.midY), to: nil)
            for i in 0..<count {
                DispatchQueue.main.asyncAfter(deadline: .now() + gap * Double(i)) {
                    let clicks = single ? 1 : i + 1
                    let hit = window.contentView?.hitTest(window.contentView?.superview?.convert(point, from: nil) ?? point)
                    let name = hit === controller.sidebar.settingsButton ? "gear" : hit === controller.sidebar.settingsBackButton ? "arrow" : hit.map { "\(type(of: $0))" } ?? "nil"
                    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                        if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                          windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1) {
                            window.sendEvent(event)
                        }
                    }
                    debugLog("gearclicks press \(i + 1) clicks=\(clicks) on=\(name) settings=\(controller.showsSettings)")
                }
            }
        case "mouse":
            // mouse <down|drag|up|move|moved|click|rclick> x y [shift|cmd|opt|keep]  (window points, top-left origin)
            let f = arg.split(separator: " ").map(String.init)
            guard f.count >= 3, let x = Double(f[1]), let y = Double(f[2]), let window = controller.window else { break }
            var flags: NSEvent.ModifierFlags = []
            if f.contains("shift") { flags.insert(.shift) }
            if f.contains("cmd") { flags.insert(.command) }
            if f.contains("opt") { flags.insert(.option) }
            let point = NSPoint(x: x, y: window.frame.height - y)
            func post(_ type: NSEvent.EventType, clicks: Int = 1) {
                if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1) {
                    NSApp.postEvent(event, atStart: false)
                }
            }
            switch f[0] {
            case "down": post(.leftMouseDown)
            case "drag": post(.leftMouseDragged)
            case "up": post(.leftMouseUp)
            case "click": post(.leftMouseDown); post(.leftMouseUp)
            case "dclick": post(.leftMouseDown, clicks: 2); post(.leftMouseUp, clicks: 2)
            case "rclick": post(.rightMouseDown); post(.rightMouseUp)
            case "moved":
                // A real mouse-moved event, handed to the page under the point (its hover, Live Text): the window routes
                // them by the real pointer, which stays where it is.
                guard var view = window.contentView?.hitTest(point),
                      let event = NSEvent.mouseEvent(with: .mouseMoved, location: point, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                                     windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0) else { break }
                while !(view is WKWebView), let up = view.superview { view = up }
                view.mouseMoved(with: event)
            case "move", "hover":
                // Tracking areas follow the real cursor, so hover is simulated by telling the view directly.
                // `keep`: what's hovered stays so (the field under a button the pointer is on).
                var view = window.contentView?.hitTest(point)
                while let v = view, !(v is InteractiveView) { view = v.superview }
                let keep = f.contains("keep")
                if !keep { for case let other as InteractiveView in DebugBridge.hovered where other !== view { other.isHovered = false } }
                if let v = view as? InteractiveView { v.isHovered = true; DebugBridge.hovered = keep ? DebugBridge.hovered + [v] : [v] } else if !keep { DebugBridge.hovered = [] }
            default: break
            }
        case "sidebutton":
            // sidebutton <back|forward> x y (`sendSideButton`): inside the app only, never posted to the system. How
            // long each took goes to the debug log (#170). minisidebutton and webapp sidebutton do the same there.
            if let window = controller.window { sendSideButton(arg, to: window) }
        case "downloads": controller.showDownloads(nil)
        case "downloadsfold":
            // downloadsfold [on|off]: folds the compact downloads panel to its corner button or opens it, as the pointer
            // and its timer do; logs whether it's folded.
            if arg == "on" || arg == "off" { DownloadsPanel.debugFold(arg == "on") }
            debugLog("downloadsfold folded=\(DownloadsPanel.debugIsFolded)")
        case "dlremove":
            // dlremove <part of a name>: takes the downloads whose file name has it off the list; the files stay.
            guard !arg.isEmpty else { break }
            let gone = DownloadManager.shared.items.filter { $0.filename.contains(arg) }
            gone.forEach { DownloadManager.shared.remove($0) }
            debugLog("dlremove => \(gone.count)")
        case "dl":
            // dl pause|resume|state: acts on the newest download.
            guard let item = DownloadManager.shared.items.first else { debugLog("dl => none"); break }
            if arg == "pause" { DownloadManager.shared.pause(item) }
            if arg == "resume" { DownloadManager.shared.resume(item) }
            if arg == "cancel" { DownloadManager.shared.cancel(item) }
            debugLog("dl => \(item.state) \(item.completedBytes)/\(item.totalBytes) \(item.destination?.lastPathComponent ?? "-") connections=\(item.connections) speed=\(Int(item.speed * 8 / 1_000_000)) Mbit/s")
        case "action": controller.sidebar.address.siteControlsButton.onClick?(NSEvent.mouseEvent(with: .leftMouseUp, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 0)!)
        case "importsuggest":
            // Which browsers and profiles the import would start with checked; reads no passwords.
            let sources = ImportCoordinator.detectedSources()
            let picked = ImportCoordinator.suggested(sources)
            debugLog("importsuggest => " + sources.map { (picked.contains($0.id) ? "[x] " : "[ ] ") + $0.id + " " + (ImportCoordinator.lastUsed($0).map { "\($0)" } ?? "?") }.joined(separator: " | "))
        case "cleartabs": controller.listClearTabs()
        case "clearhover": debugLog("clearhover => \(controller.sidebar.list.debugClearHover(arg != "off"))")
        case "newfolder":
            // newfolder <n>: a folder holding the space's first n pinned pages.
            let ids = Library.shared.bookmarks(in: controller.tabManager.currentSpaceID).prefix(Int(arg) ?? 0).map(\.id)
            controller.newFolder(with: Array(ids))
        case "spacegrain":
            // spacegrain <0-1>: the current space's grain.
            if let grain = Double(arg) { Library.shared.setGrain(grain, for: controller.tabManager.currentSpaceID) }
        case "namespace":
            // namespace <name>: the current space's name.
            Library.shared.renameSpace(controller.tabManager.currentSpaceID, to: arg)
        case "namefolder":
            // namefolder <name>: the current space's first folder's name, without the inline field.
            if let folder = Library.shared.folders(in: controller.tabManager.currentSpaceID).first {
                controller.window?.makeFirstResponder(nil)
                Library.shared.renameFolder(folder.id, to: arg)
            }
        case "spaceicon":
            // spaceicon <none|symbol or emoji>: the current space's icon.
            Library.shared.setIcon(arg == "none" ? nil : arg, forSpace: controller.tabManager.currentSpaceID)
        case "foldericon":
            // foldericon <picker|none|symbol or emoji>: the first folder's icon, or its picker.
            if let folder = Library.shared.folders(in: controller.tabManager.currentSpaceID).first {
                if arg == "picker" { controller.chooseFolderIcon(folder.id) } else { Library.shared.setIcon(arg == "none" ? nil : arg, forFolder: folder.id) }
            }
        case "makefolder":
            // makefolder <name>|<pinned titles, comma-separated>[|<folder it goes in>]: a folder of those pinned pages.
            let f = arg.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            let space = controller.tabManager.currentSpaceID
            guard f.count >= 2 else { break }
            let titles = Set(f[1].split(separator: ",").map(String.init))
            let ids = Library.shared.bookmarks(in: space).filter { titles.contains($0.title) }.map(\.id)
            let parent = f.count > 2 ? Library.shared.folders(in: space).first { $0.name == f[2] }?.id : nil
            _ = Library.shared.addFolder(named: f[0], with: ids, in: space, parent: parent.map { .some($0) } ?? .none)
        case "drawnlog":
            // drawnlog <path> [ms]: every 1/60 s for that long (1000), where each folder area and pinned row is drawn,
            // mid-glide included, one line per moment: name=minY+height, …
            let f = arg.split(separator: " ").map(String.init)
            guard let path = f.first else { break }
            let until = CACurrentMediaTime() + (f.count > 1 ? Double(f[1]) ?? 1000 : 1000) / 1000
            sampleDrawn(controller.sidebar.list, until: until, lines: [], path: path)
        case "colorrow":
            // colorrow [color id]: a folder menu's color dots, that one ringed, on a panel's ground over the window's top
            // left for three seconds, to capture with the window (a menu can't be).
            guard let content = controller.window?.contentView else { break }
            let row = FolderColorRow(selected: FolderColor(id: arg.isEmpty ? nil : arg), chooseIcon: {}, pick: { _ in }, custom: {})
            let ground = NSView(frame: NSRect(x: 300, y: content.bounds.height - 140, width: row.frame.width, height: row.frame.height + 16))
            ground.wantsLayer = true
            ground.layer?.backgroundColor = ground.cgColor(Tokens.Color.panelBackground)
            row.frame.origin.y = 8
            ground.addSubview(row)
            content.addSubview(ground)
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { ground.removeFromSuperview() }
        case "foldercolor":
            // foldercolor <folder name, or group:name> <color|custom:hue,amount|none|wheel>: its color, as the dots in its
            // menu set it (undoable); wheel opens the wheel for a color of its own, as the last dot does.
            guard let cut = arg.lastIndex(of: " ") else { break }
            let name = String(arg[..<cut]), word = String(arg[arg.index(after: cut)...]), color = FolderColor(id: word)
            if name.hasPrefix("group:") {
                let groups = controller.tabManager.groups(in: controller.tabManager.currentSpaceID)
                if let group = groups.first(where: { $0.name == name.dropFirst(6) }) {
                    if word == "wheel" { controller.chooseCustomColor(forGroup: group.id) } else { controller.setColor(color, forGroup: group.id) }
                }
            } else if let folder = Library.shared.folders(in: controller.tabManager.currentSpaceID).first(where: { $0.name == name }) {
                if word == "wheel" { controller.chooseCustomColor(forFolder: folder.id) } else { controller.setColor(color, forFolder: folder.id) }
            }
        case "togglefolder":
            // togglefolder [name]: opens or shuts the current space's folder of that name (or its first), and logs how
            // long the main thread took to show it.
            let folders = Library.shared.folders(in: controller.tabManager.currentSpaceID)
            if let folder = folders.first(where: { $0.name == arg }) ?? (arg.isEmpty ? folders.first : nil) {
                let start = CACurrentMediaTime()
                controller.listSetFolderOpen(folder.id, !folder.isOpen)
                controller.window?.contentView?.layoutSubtreeIfNeeded()
                controller.window?.displayIfNeeded()
                CATransaction.flush()
                let shown = (CACurrentMediaTime() - start) * 1000
                DispatchQueue.main.async {
                    debugLog(String(format: "togglefolder %@ %@ => %.1f ms, next turn %.1f ms, rows %d", folder.name, folder.isOpen ? "shut" : "open",
                                    shown, (CACurrentMediaTime() - start) * 1000, controller.sidebar.list.debugRows().count))
                }
            }
        case "seedfolders": seedFolders(Int(arg) ?? 2000, in: controller)
        case "seedtabs":
            // seedtabs <n>: that many tabs, none loaded, in the space on show; only in a test copy.
            guard isTestCopy else { debugLog("seedtabs refused: not a test copy"); break }
            let space = controller.tabManager.currentSpaceID
            controller.tabManager.adopt((0..<(Int(arg) ?? 40)).map { i in
                Tab(url: URL(string: "https://site\(i * 2 % 300).com/tab/\(i)"), title: "Seeded tab number \(i)", spaceID: space)
            }, in: space)
            controller.tabManager.structureChanged()
        case "sidebarload":
            // sidebarload <changes a second> [structure changes a second] [address changes a second] [tabs a second] | off:
            // the pages of the space on show busy at once, for timing the sidebar under load: titles, icons, loads and
            // sound changing on its tabs in turn, the list rebuilt, the shown page rewriting its address, tabs coming
            // and going at the top of the list.
            let f = arg.split(separator: " ").compactMap { Double($0) }
            SidebarLoad.current?.stop()
            if !f.isEmpty { SidebarLoad.start(controller, tabs: f[0], structure: f.count > 1 ? f[1] : 0, address: f.count > 2 ? f[2] : 0, churn: f.count > 3 ? f[3] : 0) }
        case "scrollrun":
            // scrollrun <points a second>: the sidebar's list scrolled down and back up at that steady speed, a step a
            // display frame, then logged: frames that came late (over 1.5 frames apart) and the longest gap.
            if let clip = controller.sidebar.list.enclosingScrollView?.contentView, let speed = Double(arg) {
                ListScrollRun.start(clip: clip, list: controller.sidebar.list, speed: speed)
            }
        case "scrolllist":
            // scrolllist <y>: scrolls the sidebar's list to that many points from its top, or as far as it goes.
            if let clip = controller.sidebar.list.enclosingScrollView?.contentView, let y = Double(arg) {
                clip.scroll(to: NSPoint(x: 0, y: max(0, min(y, controller.sidebar.list.frame.height - clip.bounds.height))))
                clip.enclosingScrollView?.reflectScrolledClipView(clip)
            }
        case "openfolders":
            // openfolders [shut]: opens (or shuts) every folder in the current space at once.
            let start = CACurrentMediaTime()
            Library.shared.together {
                for folder in Library.shared.folders(in: controller.tabManager.currentSpaceID) { Library.shared.setFolderOpen(folder.id, arg != "shut") }
            }
            controller.window?.displayIfNeeded()
            CATransaction.flush()
            debugLog(String(format: "openfolders %@ => %.1f ms", arg, (CACurrentMediaTime() - start) * 1000))
        case "listhover": controller.sidebar.list.debugHover(arg != "off")
        // nowplaying hover|off|hide|state: hovers, unhovers or closes the top Now Playing card, or logs which tabs the
        // cards show.
        case "nowplaying":
            let cards = controller.sidebar.nowPlayingCards.filter { !$0.isLeaving }
            switch arg {
            case "hover", "off": cards.first?.isHovered = arg == "hover"
            case "fake":
                // nowplaying fake: three of the space's tabs as if playing, for the deck's look (till the next real change).
                let tabs = controller.tabManager.currentTabs.filter { $0 !== controller.tabManager.selectedTab }.prefix(3)
                controller.sidebar.setNowPlaying(tabs.map { (tab: $0, paused: false) })
            case "hide": if let tab = cards.first?.tab { controller.hideNowPlaying(tab) }
            default: debugLog("nowplaying \(cards.isEmpty ? "hidden" : cards.map { $0.tab?.displayTitle ?? "-" }.joined(separator: " | "))")
            }
        case "autofillhint":
            if let webView = controller.selectedWebView as? BrowserWebView { Autofill.shared.debugShow(arg, in: webView) }
        case "autofillmenu":
            debugLog("autofillmenu => \(Autofill.shared.isShowing) \(Autofill.shared.debugRows)")
        case "autofillclick":
            // autofillclick <css selector>: a click on that element of the page, sent to the window in-process.
            // autofillclick peek <css selector>: the same, in the page peeked at.
            // autofillclick right <css selector>: a right-click there, opening the page's context menu (closed after 3 s).
            if arg.hasPrefix("peek "), let webView = controller.peek.tab?.webView { Autofill.debugClick(String(arg.dropFirst(5)), in: webView) }
            else if arg.hasPrefix("right "), let webView = controller.selectedWebView { closeNextMenu(after: 3); Autofill.debugClick(String(arg.dropFirst(6)), in: webView, right: true) }
            else if let webView = controller.selectedWebView { Autofill.debugClick(arg, in: webView) }
        case "autofillpick":
            // autofillpick <row>: a click on that row of the password menu, sent to the window in-process.
            Autofill.shared.debugPick(Int(arg) ?? 0)
        case "autofillpickactive":
            // autofillpickactive <row>: the same, once this copy is the app in front (for Passwords…).
            Autofill.shared.debugPickWhenActive(Int(arg) ?? 0)
        case "activate":
            // activate: this copy in front, its window key (nothing else happens).
            NSApp.activate(ignoringOtherApps: true)
            controller.window?.makeKeyAndOrderFront(nil)
        case "menudump":
            // menudump <title>: that menu of the menu bar, with its submenus and their actions (Edit › AutoFill).
            if let menu = NSApp.mainMenu?.items.first(where: { $0.title == arg })?.submenu {
                menu.update()
                debugLog("menudump \(arg): " + BrowserWebView.debugDescribe(menu))
            }
        case "sysautofill":
            // sysautofill <css selector>: once this copy is in front, that field of the page focused and the Mac's
            // AutoFill panel asked for on it, as Passwords… does. Logs whether it was sent; never reads the panel.
            guard let webView = controller.selectedWebView, let origin = Origin(webView.url) else { break }
            let selector = arg
            Task {
                NSApp.activate(ignoringOtherApps: true)
                controller.window?.makeKeyAndOrderFront(nil)
                for _ in 0..<50 where !NSApp.isActive { try? await Task.sleep(for: .milliseconds(100)) }
                _ = try? await webView.callAsyncJavaScript("const el = document.querySelector(sel); window.__mnField = el ? new WeakRef(el) : null; return !!el",
                                                           arguments: ["sel": selector], in: nil, contentWorld: .defaultClient)
                let opened = await SystemAutoFillPanel.open(in: webView, frame: nil, origin: origin, inFront: Autofill.isInFront)
                debugLog("sysautofill => available=\(SystemAutoFillPanel.isAvailable) active=\(NSApp.isActive) opened=\(opened)")
            }
        case "diaprobe":
            // diaprobe <path>: what Dia's export at that path would bring, counted per space; imports nothing.
            let url = URL(fileURLWithPath: arg)
            Task {
                guard let export = await Task.detached(operation: { DiaExport.read(url) }).value else { debugLog("diaprobe: no pages"); return }
                let spaces = export.spaces.map { "\($0.name): \($0.pages.count) pages, \($0.pages.filter { $0.folder != nil }.count) in \($0.folders.count) folders" }
                debugLog("diaprobe \(export.spaces.count) spaces, \(export.favorites.count) favorites (\(Set(export.favorites.map(\.url)).count) different); \(spaces.joined(separator: "; "))")
            }
        case "importprobe":
            // Lists the browsers found and how many bookmarks and history pages each has; imports nothing.
            Task {
                for source in ImportCoordinator.detectedSources() {
                    let kind = source.kind
                    let batch: ImportBatch = await Task.detached {
                        switch kind {
                        case .chromium(let b): return ChromiumImporter.read(b, [.bookmarks, .history])
                        case .firefox(let b): return FirefoxImporter.read(b, [.bookmarks, .history])
                        case .safari: return SafariImporter.read([.bookmarks, .history])
                        case .orion(let b): return OrionImporter.read(b, [.bookmarks, .history])
                        case .file: return ImportBatch()
                        }
                    }.value
                    debugLog("importprobe \(source.name): \(batch.bookmarks.count) bookmarks, \(batch.history.count) history, problems=\(batch.problems.map(\.message))")
                }
            }
        case "keychainprobe":
            // Adds, reads and deletes a dummy item in Kavoom's data protection keychain group; logs only status codes.
            let group = (Bundle.main.object(forInfoDictionaryKey: "AppIdentifierPrefix") as? String ?? "7F46K3XVUD.") + "com.mbezruchko.mn.passwords"
            let base: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "app.mn.probe", kSecAttrAccount: "probe",
                                         kSecUseDataProtectionKeychain: true, kSecAttrAccessGroup: group, kSecAttrSynchronizable: true]
            SecItemDelete(base as CFDictionary)
            var add = base; add[kSecValueData] = Data("not a password".utf8)
            let added = SecItemAdd(add as CFDictionary, nil)
            var query = base; query[kSecReturnData] = true
            var out: CFTypeRef?
            let read = SecItemCopyMatching(query as CFDictionary, &out)
            let deleted = SecItemDelete(base as CFDictionary)
            debugLog("keychainprobe group=\(group) add=\(added) read=\(read) matches=\((out as? Data) == Data("not a password".utf8)) delete=\(deleted)")
        case "popupcatch":
            // Records the popup's errors from its first line on, then reloads it; read them with popupjs "__errors".
            if #available(macOS 15.4, *), let webView = extensions(in: controller).lastAction?.popupWebView {
                let source = "window.__errors = []; addEventListener('error', e => __errors.push(e.message + ' @' + (e.filename||'').split('/').pop() + ':' + e.lineno)); addEventListener('unhandledrejection', e => __errors.push('rejection: ' + (e.reason && (e.reason.message || e.reason))));"
                webView.configuration.userContentController.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true))
                webView.reload()
            }
        case "glow":
            // glow on|off|state: the loading glow on the address field of the page in front, held on as if it loaded,
            // or let go; state logs it (`LoadingGlow.debugState`).
            guard let field = controller.root.card.loadingField?() else { debugLog("glow no field"); break }
            let glow = LoadingGlow.on(field)
            glow.style = .beam
            if arg == "on" { glow.start() } else if arg == "off" { glow.stop(animated: true) }
            debugLog("glow field=\(type(of: field)) shows=\(LoadingGlow.shows(on: field)) \(glow.debugState)")
        case "webstate":
            // webstate: where the tab in front's page is, as WebKit sees it (for a page that never answers scripts).
            if let view = controller.selectedWebView {
                debugLog("webstate url=\(view.url?.absoluteString ?? "-") loading=\(view.isLoading) progress=\(view.estimatedProgress) title=\(view.title ?? "-")")
            }
        case "allowpopups":
            // allowpopups <url>: that page's site may open pop-ups without a click, as Site Controls allows them.
            if let origin = SiteOrigin.of(URL(string: arg)) { SitePermissions.setPopups(true, origin: origin) }
        case "tabinfo":
            // tabinfo <path>: each tab in this window as the chrome names it, the page WebKit is on, and whether
            // Settings shows over it (JSON).
            let json = controller.tabManager.allTabs.map { tab -> [String: Any] in
                ["title": tab.displayTitle, "url": tab.url?.absoluteString ?? "", "page": tab.webView?.url?.absoluteString ?? "",
                 "settings": tab === controller.tabManager.selectedTab && controller.settingsView != nil, "loading": tab.isLoading, "selected": tab === controller.tabManager.selectedTab,
                 "picture": tab.snapshot != nil, "pictureDark": tab.snapshotIsDark.map { $0 ? "dark" : "light" } ?? "unknown",
                 "pictureStale": tab.snapshotIsStale(windowDark: controller.root.effectiveAppearance.isDark)]
            }
            if let data = try? JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted]) { try? data.write(to: URL(fileURLWithPath: arg)) }
        case "back": controller.tabManager.selectedTab?.goBack()
        case "forward": controller.tabManager.selectedTab?.goForward()
        case "popupjs":
            if #available(macOS 15.4, *), let webView = extensions(in: controller).lastAction?.popupWebView {
                webView.evaluateJavaScript(arg) { result, error in
                    debugLog("popupjs => \(String(describing: result).prefix(2000)) \(String(describing: error))")
                }
            } else { debugLog("popupjs: no popup") }
        case "tabjs":
            // tabjs <address prefix> <script>: like js, in the first tab of any window (private ones included) whose
            // page starts with that address, selected or not.
            let f = arg.split(separator: " ", maxSplits: 1).map(String.init)
            guard f.count == 2 else { break }
            let tab = WindowManager.shared.controllers.lazy.flatMap(\.tabManager.allTabs).first { $0.webView?.url?.absoluteString.hasPrefix(f[0]) == true }
            guard let webView = tab?.webView else { debugLog("tabjs: no tab at \(f[0])"); break }
            webView.evaluateJavaScript(f[1]) { result, error in
                debugLog("tabjs => \(String(describing: result).prefix(1500)) \(error.map { String(describing: $0) } ?? "")")
            }
        case "jsclient":
            // Like js, in Kavoom's own script world rather than the page's.
            controller.selectedWebView?.evaluateJavaScript(arg, in: nil, in: .defaultClient) { result in
                switch result {
                case .success(let value): debugLog("jsclient => \(String(describing: value).prefix(1500))")
                case .failure(let error): debugLog("jsclient error \(error)")
                }
            }
        case "jump": controller.jumpToSelection(nil)
        case "menukey":
            // menukey <char> [cmd shift opt ctrl]: the main menu's own handling of that shortcut, logged.
            let f = arg.split(separator: " ").map(String.init)
            var flags: NSEvent.ModifierFlags = []
            for m in f.dropFirst() { switch m { case "cmd": flags.insert(.command); case "shift": flags.insert(.shift); case "opt": flags.insert(.option); case "ctrl": flags.insert(.control); default: break } }
            if let ch = f.first, let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                                                windowNumber: controller.window?.windowNumber ?? 0, context: nil,
                                                                characters: ch, charactersIgnoringModifiers: ch, isARepeat: false, keyCode: 0) {
                debugLog("menukey \(arg): \(NSApp.mainMenu?.performKeyEquivalent(with: event) ?? false)")
            }
        case "peekjs":
            // peekjs <script>: runs in the peeked page, as js does in the tab's.
            controller.peek.tab?.webView?.evaluateJavaScript(arg) { result, error in
                debugLog("peekjs => \(String(describing: result).prefix(500)) \(error.map { String(describing: $0) } ?? "")")
            }
        case "textcheck":
            // textcheck [<selector>]: sends a spelling or substitution toggle to the selected page, then logs the saved
            // choices.
            if !arg.isEmpty { controller.selectedWebView?.perform(NSSelectorFromString(arg), with: nil) }
            let values = PageTextChecking.shared.current().sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
            debugLog("textcheck \(values.joined(separator: " ")) system=\(NSSpellChecker.isAutomaticSpellingCorrectionEnabled) sent=\(PageTextChecking.shared.sent)")
        case "js":
            controller.selectedWebView?.evaluateJavaScript(arg) { result, error in
                debugLog("js => \(String(describing: result).prefix(1500)) \(error.map { String(describing: $0) } ?? "")")
            }
        case "scripts":
            // scripts <path>: the selected page's user scripts, in the order they run: index, when, frames, size, first words.
            guard let webView = controller.selectedWebView else { break }
            let rows = webView.configuration.userContentController.userScripts.enumerated().map { i, script in
                "\(i)\t\(script.injectionTime == .atDocumentStart ? "start" : "end")\t\(script.isForMainFrameOnly ? "main" : "all")\t\(script.source.count)\t"
                    + String(script.source.replacingOccurrences(of: "\n", with: " ").prefix(100))
            }
            try? rows.joined(separator: "\n").write(toFile: arg, atomically: true, encoding: .utf8)
        case "scriptsoff":
            // scriptsoff <i,j,…|none>: takes those of the selected page's user scripts (by `scripts`' index) off its web view, then
            // reloads, to see which one a page's jank comes from. They come back with a new tab.
            guard let webView = controller.selectedWebView else { break }
            let skip = Set(arg.split(separator: ",").compactMap { Int($0) })
            let ucc = webView.configuration.userContentController
            let all = ucc.userScripts
            // One by one, as `OwnScripts` does, leaving the rest of the set (and what Kavoom adds on a new page) alone.
            let removeOne = NSSelectorFromString("_removeUserScript:")
            for (i, script) in all.enumerated() where skip.contains(i) { ucc.perform(removeOne, with: script) }
            debugLog("scriptsoff removed \(skip.sorted()) of \(all.count)")
            webView.evaluateJavaScript("location.reload()")
        case "topcolor":
            // topcolor: WebKit's sampled colors at the selected page's edges, and the colors the bar takes now, in the debug log.
            guard let webView = controller.selectedWebView else { break }
            func hex(_ key: String) -> String { (webView.value(forKey: key) as? NSColor).map(DarkPages.hex) ?? "nil" }
            debugLog("topcolor pageTop=\(hex("_sampledPageTopColor")) topFixed=\(hex("_sampledTopFixedPositionContentColor")) under=\(webView.underPageBackgroundColor.map(DarkPages.hex) ?? "nil") bar=\(controller.tabManager.selectedTab?.pageColor.map(DarkPages.hex) ?? "nil")")
        case "topcolorwatch":
            // topcolorwatch <seconds>: logs every change of WebKit's sampled page-top and top-fixed colors for that long.
            guard let webView = controller.selectedWebView else { break }
            let log = ColorWatch(webView: webView)
            DispatchQueue.main.asyncAfter(deadline: .now() + (Double(arg) ?? 5)) { log.stop() }
        case "pagescroll":
            // pagescroll <seconds> <pixels>: a trackpad flick down the selected page, about <pixels> of it, handed to the window's own
            // event handling as it would arrive (inside the app only; nothing goes to the system), so the page scrolls on its
            // scrolling thread as it does for a hand. For measuring what a real scroll does.
            let f = arg.split(separator: " ").compactMap { Double($0) }
            guard f.count >= 2, let window = controller.window, let webView = controller.selectedWebView else { break }
            let point = webView.convert(NSPoint(x: webView.bounds.midX, y: webView.bounds.midY), to: nil)
            Self.sendFlick(toNext: true, seconds: f[0], width: CGFloat(f[1] / 0.42), to: window, at: point, inWindow: true, vertical: true)
        case "earlyjs":
            // earlyjs <path>: puts the script in that file on the selected page's web view, in the page's own world, at document
            // start in every frame, then reloads: for seeing what a page does from its first line.
            guard let webView = controller.selectedWebView, let source = try? String(contentsOfFile: arg, encoding: .utf8) else { break }
            webView.configuration.userContentController.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page))
            webView.evaluateJavaScript("location.reload()")
        case "jsworld":
            // jsworld <path> <world> <body>: runs <body> (a function body; `return` its answer, awaited) in the selected page's
            // main frame, in the content world of that name ("page" is the page's own, "client" Kavoom's default), and writes
            // the answer to <path>.
            let f = arg.split(separator: " ", maxSplits: 2).map(String.init)
            guard f.count == 3, let webView = controller.selectedWebView else { break }
            let world: WKContentWorld = f[1] == "page" ? .page : f[1] == "client" ? .defaultClient : .world(name: f[1])
            webView.callAsyncJavaScript(f[2], arguments: [:], in: nil, in: world) { result in
                let text: String
                switch result {
                case .success(let value): text = String(describing: value ?? "nil")
                case .failure(let error): text = "error \(error)"
                }
                try? text.write(toFile: f[0], atomically: true, encoding: .utf8)
            }
        case "framejs":
            // framejs <path> <body>: runs <body> (a function body; `return` its answer, awaited) in the page and in every
            // frame that has said hello, as the page's own script, and writes each frame's address and answer (JSON).
            guard let webView = controller.selectedWebView, let space = arg.firstIndex(of: " ") else { break }
            let path = String(arg[..<space]), body = String(arg[arg.index(after: space)...])
            let frames: [WKFrameInfo?] = [nil] + PageFrames.shared.frames(in: webView)
            var rows: [[String: Any]] = []
            let group = DispatchGroup()
            for frame in frames {
                group.enter()
                webView.callAsyncJavaScript(body, arguments: [:], in: frame, in: .page) { result in
                    var row: [String: Any] = ["frame": frame?.request.url?.absoluteString ?? "main", "origin": frame?.securityOrigin.host ?? ""]
                    switch result {
                    case .success(let value): row["result"] = String(describing: value)
                    case .failure(let error): row["error"] = String(describing: error)
                    }
                    rows.append(row)
                    group.leave()
                }
            }
            let write = {
                if let data = try? JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted]) { try? data.write(to: URL(fileURLWithPath: path)) }
            }
            group.notify(queue: .main, execute: write)
            // A frame that never answers doesn't hold back the others'.
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                if !FileManager.default.fileExists(atPath: path) { rows.append(["frame": "unanswered", "count": frames.count]); write() }
            }
        case "mutestate":
            // mutestate: each tab's mute, as Kavoom has it and as WebKit has the page.
            for tab in WindowManager.shared.controllers.flatMap(\.tabManager.allTabs) {
                let page = tab.webView?.pageMutedState.map { WKWebView.isAudioMuted($0) ? "muted" : "sounding" } ?? "no page"
                debugLog("mutestate \(tab.url?.absoluteString ?? "") tab=\(tab.isMuted ? "muted" : "sounding") page=\(page)")
            }
        // mutetab [off]: the front tab muted (or not), as its sound button does: the page plays as it would, unheard.
        case "mutetab":
            WindowManager.shared.controllers.first?.tabManager.selectedTab?.setMuted(arg != "off")
        case "slowmo":
            // slowmo <factor>: every animation in the window runs that many times slower, to film and judge it.
            let factor = max(1, Float(arg) ?? 1)
            controller.window?.contentView?.layer?.speed = 1 / factor
        case "switchlog":
            // switchlog <path> [ms]: per frame (default 3000 ms), what lies on the page's card, bottom to top, and how
            // strongly each shows (`PageCardView.debugFace`), with the card's own strength and the panes a switch left, and
            // the bar's address: its capsule, its link and its buttons, each with its strength and its edges ("-": hidden),
            // its text, and the ink it's in on what color.
            let f = arg.split(separator: " ").map(String.init)
            guard let path = f.first else { break }
            let root = controller.root, start = CACurrentMediaTime(), length = (f.count > 1 ? Double(f[1]) : nil) ?? 3000
            var lines: [String] = []
            switchLogTimer?.invalidate()
            let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { _ in
                MainActor.assumeIsolated {
                    let ms = (CACurrentMediaTime() - start) * 1000
                    let card = (root.card.layer?.presentation() ?? root.card.layer)?.opacity ?? 1
                    let left = root.subviews.compactMap { $0 as? BrowserRootView.LeavingPanes }
                        .map { String(format: "%.2f", ($0.layer?.presentation() ?? $0.layer)?.opacity ?? 1) + "[\($0.subviews.count)]" }
                    let bar = root.topBar
                    let address = [bar.pill, bar.pill.leadingMark, controller.sidebar.address].map { view -> String in
                        guard !view.isHidden, let layer = view.layer else { return "-" }
                        let shown = layer.presentation() ?? layer
                        return String(format: "%.2f(%.0f..%.0f)", shown.opacity, shown.frame.minX, shown.frame.maxX)
                    }
                    lines.append(String(format: "%7.1f card@%.2f ", ms, card) + root.card.debugFace + (left.isEmpty ? "" : " leftpanes=" + left.joined(separator: ","))
                                 + " address=" + address.joined(separator: " ") + " \"\(bar.pill.text)\""
                                 + " ink=\(bar.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? "light" : "dark") on "
                                 + (bar.pageColor?.usingColorSpace(.sRGB).map { String(format: "%.2f,%.2f,%.2f", $0.redComponent, $0.greenComponent, $0.blueComponent) } ?? "frame"))
                    guard ms >= length else { return }
                    switchLogTimer?.invalidate()
                    switchLogTimer = nil
                    try? lines.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
                }
            }
            switchLogTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        case "coverlog":
            // coverlog <path> [ms]: per frame (default 3000 ms), Settings' or History's card over the pages as it shows:
            // its frame and strength, the room it leaves the slid-out sidebar, where what's on it starts and how strongly
            // it shows, and where the sidebar's edge shows. As the sidebar comes or goes, and as they open and close,
            // nothing on the card should move by more than a step of a slide between frames. To slow it down, launch with
            // KAVOOM_SLOW_ANIMATIONS rather than slowmo: the card's frames and the room follow the clock (`FrameTween`), as
            // does its fade's end, and slowmo slows only what the render server animates, the sidebar and the fades.
            let f = arg.split(separator: " ").map(String.init)
            guard let path = f.first else { break }
            let root = controller.root, start = CACurrentMediaTime(), length = (f.count > 1 ? Double(f[1]) : nil) ?? 3000
            var lines: [String] = []
            coverLogTimer?.invalidate()
            let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { _ in
                MainActor.assumeIsolated {
                    let ms = (CACurrentMediaTime() - start) * 1000
                    let card = root.settingsCard, cover: NSView? = card.cover
                    let shown: CALayer? = card.layer?.presentation() ?? card.layer
                    let frame: NSRect = shown?.frame ?? card.frame
                    let room: BrowserRootView.CoverRoom = (cover as? CoverContent)?.sideInsets ?? (0, 0)
                    let strength = Double(shown?.opacity ?? 1)
                    let content = Double((cover?.layer?.presentation() ?? cover?.layer)?.opacity ?? 0)
                    let sidebarLayer: CALayer? = root.sidebarContainer.layer?.presentation() ?? root.sidebarContainer.layer
                    let side: NSRect = sidebarLayer?.frame ?? root.sidebarContainer.frame
                    let what = card.isHidden ? "none" : cover is HistoryView ? "history" : cover is SettingsView ? "settings" : "other"
                    let line = String(format: "%7.1f %@ card x=%.1f y=%.1f w=%.1f a=%.2f room=%.0f/%.0f content x=%.1f-%.1f a=%.2f sidebar x=%.1f-%.1f",
                                      ms, what, frame.minX, frame.minY, frame.width, strength, room.leading, room.trailing,
                                      frame.minX + room.leading, frame.maxX - room.trailing, content, side.minX, side.maxX)
                    lines.append(line)
                    guard ms >= length else { return }
                    coverLogTimer?.invalidate()
                    coverLogTimer = nil
                    try? lines.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
                }
            }
            coverLogTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        case "titlelog":
            // titlelog <path> [ms]: per frame (default 3000 ms), each name the sidebar's top row draws and how strongly:
            // through switches cut short never more than two space names, and once they're home the space's own alone.
            let f = arg.split(separator: " ").map(String.init)
            guard let path = f.first else { break }
            let side = controller.sidebar, start = CACurrentMediaTime(), length = (f.count > 1 ? Double(f[1]) : nil) ?? 3000
            var lines: [String] = []
            titleLogTimer?.invalidate()
            let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { _ in
                MainActor.assumeIsolated {
                    let ms = (CACurrentMediaTime() - start) * 1000
                    lines.append(String(format: "%7.1f ", ms) + side.debugTitlesShown)
                    guard ms >= length else { return }
                    titleLogTimer?.invalidate()
                    titleLogTimer = nil
                    try? lines.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
                }
            }
            titleLogTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        case "spaceburst":
            // spaceburst <ms> <step>...: switches by each step in turn (1 to the next space, -1 to the one before), ms
            // apart, as ⌘⌥→ and ⌘⌥← pressed quickly or held do.
            let f = arg.split(separator: " ").compactMap { Int($0) }
            guard let gap = f.first, f.count > 1 else { break }
            for (i, step) in f.dropFirst().enumerated() {
                DispatchQueue.main.asyncAfter(deadline: .now() + Double(i * gap) / 1000) {
                    MainActor.assumeIsolated { controller.tabManager.switchSpace(by: step) }
                }
            }
        case "motionlog":
            // motionlog <path> [ms]: logs each panel, sheet and scrim's on-screen opacity, scale and offset per frame
            // (default 3000 ms).
            let f = arg.split(separator: " ").map(String.init)
            guard let path = f.first, let root = controller.window?.contentView else { break }
            DebugBridge.logMotion(in: root, for: (f.count > 1 ? Double(f[1]) : nil) ?? 3000, to: path)
        case "quit": NSApp.terminate(nil)
        case "updaterelaunch":
            // updaterelaunch: quits as Sparkle does to restart for an update (its willRelaunch first); launching the
            // copy again is the restart.
            UpdateRelaunch.prepare()
            NSApp.terminate(nil)
        case "materials": MaterialsShowcase.debug(arg)
        case "history": HistoryPage.open(in: controller)
        case "historyjs":
            // historyjs <expr>: runs in History shown over the pages, its result in the debug log.
            controller.historyView?.webView.evaluateJavaScript(arg) { result, error in
                debugLog("historyjs => \(result.map { "\($0)" } ?? "nil") \(error.map { "error \($0)" } ?? "")")
            }
        case "historyday":
            // historyday <n>: the nth of History's days in the sidebar chosen, as a click does.
            if let view = controller.historyView, let n = Int(arg), view.column.days.indices.contains(n) { view.jump(to: view.column.days[n]) }
        case "goback":
            // goback: ⌘[ as the menu sends it (out of Settings or History first).
            controller.goBack(nil)
        case "historystate":
            let view = controller.historyView
            debugLog("historystate shown=\(view != nil) days=\(view?.column.days.count ?? 0) selected=\(view?.column.selected.map { "\($0)" } ?? "none") sidebarRows=\(controller.sidebar.showsSettings) floating=\(controller.root.isSidebarFloatingVisible) docked=\(controller.root.sidebarVisible) tab=\(controller.tabManager.selectedTab?.url?.absoluteString ?? "nil") tabs=\(controller.tabManager.currentTabs.count)")
        case "archive": ArchivePage.open(in: controller)
        case "seedarchive":
            // seedarchive [n]: adds n archived tabs (default 6) across spaces and recent days, without opening them.
            let spaces = Library.shared.spaces.filter { Library.shared.profileID(ofSpace: $0.id) == controller.tabManager.profile.id }
            let sites = [("https://www.apple.com/", "Apple"), ("https://github.com/", "GitHub"), ("https://en.wikipedia.org/wiki/Mn", "Mn - Wikipedia"),
                         ("https://news.ycombinator.com/", "Hacker News"), ("https://developer.apple.com/documentation/webkit", "WebKit | Apple Developer Documentation"),
                         ("https://www.example.com/", "Example Domain")]
            let n = Int(arg) ?? 6
            TabArchive.shared.add(contentsOf: (0..<n).reversed().compactMap { i in
                let site = sites[i % sites.count]
                guard let url = URL(string: site.0 + (i < sites.count ? "" : "?\(i)")), let space = spaces.isEmpty ? nil : spaces[i % spaces.count] else { return nil }
                return ArchivedTab(url: url, title: site.1, spaceID: space.id, archivedAt: Date().addingTimeInterval(-Double(i) * 16 * 3600 - 600))
            })
        case "clearhistory":
            // Clears the history of the profile you're in, undoably, as the menu's Clear History does once confirmed.
            controller.historyChange(HistoryPage.clearHistory) { [tabManager = controller.tabManager] in tabManager.profile.history.remove() }
        case "seedhistory": seedHistory(Int(arg) ?? 50_000)
        case "newwindow": WindowManager.shared.newWindow(url: URL(string: arg), showCommandBar: false)
        // newwindowkey: a new window as ⌘N opens it (the command bar up), and the next commands go to it.
        case "newwindowkey": WindowManager.shared.debugTarget = WindowManager.shared.newWindow()
        // usewindow <n>: the next commands go to the nth browser window (in the order they opened), which comes forward.
        case "usewindow":
            let all = WindowManager.shared.controllers
            if let n = Int(arg), all.indices.contains(n - 1) {
                WindowManager.shared.debugTarget = all[n - 1]
                all[n - 1].window?.makeKeyAndOrderFront(nil)
            }
        case "movetonewwindow":
            if let tab = controller.tabManager.selectedTab { controller.moveToNewWindow(tab) }
            WindowManager.shared.debugTarget = WindowManager.shared.controllers.last
        // dragout <n> <x> <y>: the nth tab of this space (0: the tab you're on) let go at that point on screen, as a
        // drag out of the sidebar ends there: into a new window, or onto another window's page (#167).
        case "dragout":
            let f = arg.split(separator: " ").compactMap { Double($0) }
            let list = controller.tabManager.currentTabs
            guard f.count == 3, let tab = list.indices.contains(Int(f[0]) - 1) ? list[Int(f[0]) - 1] : controller.tabManager.selectedTab else { break }
            debugLog("dragout \(tab.displayTitle) handled=\(controller.listDropOutside([tab], at: NSPoint(x: f[1], y: f[2])))")
            WindowManager.shared.debugTarget = WindowManager.shared.keyController
        // droplist <n> <window> <index>: the nth tab of this space (0: the tab you're on) dropped in another window's
        // sidebar, at that place among its tabs, as where its line showed (#167).
        case "droplist":
            let f = arg.split(separator: " ").compactMap { Int($0) }
            let list = controller.tabManager.currentTabs, all = WindowManager.shared.controllers
            guard f.count == 3, all.indices.contains(f[1] - 1),
                  let tab = list.indices.contains(f[0] - 1) ? list[f[0] - 1] : controller.tabManager.selectedTab else { break }
            debugLog("droplist \(tab.displayTitle) handled=\(controller.listMoveToWindow([tab], controller: all[f[1] - 1], index: f[2]))")
            WindowManager.shared.debugTarget = all[f[1] - 1]
        // droppage <window>: the tab you're on let go over the middle of another window's page.
        case "droppage":
            let all = WindowManager.shared.controllers
            guard let n = Int(arg), all.indices.contains(n - 1), let tab = controller.tabManager.selectedTab, let target = all[n - 1].window else { break }
            let frame = target.frame
            debugLog("droppage \(tab.displayTitle) handled=\(controller.listDropOutside([tab], at: NSPoint(x: frame.maxX - 200, y: frame.midY)))")
            WindowManager.shared.debugTarget = all[n - 1]
        // hoverline <window> <x> <y>: that window's sidebar shows its line for a tab from another window carried to
        // that point on screen (none: hidden), as during a drag.
        case "hoverline":
            let f = arg.split(separator: " ").compactMap { Double($0) }, all = WindowManager.shared.controllers
            guard let n = f.first.map(Int.init), all.indices.contains(n - 1) else { break }
            all[n - 1].sidebar.list.externalHover(at: f.count == 3 ? NSPoint(x: f[1], y: f[2]) : nil)
        // tabtomini [n] [x y]: the tab menu's Open in Kavoom Mini for the nth tab of this space (1 = the first; none:
        // the tab you're on), or, with a point on screen, the tab let go there with ⌥ held. Logs whether it's offered.
        case "tabtomini":
            let parts = arg.split(separator: " ").compactMap { Double($0) }
            let list = controller.tabManager.tabs(in: controller.tabManager.currentSpaceID)
            let tab = parts.first.flatMap { n in list.indices.contains(Int(n) - 1) ? list[Int(n) - 1] : nil } ?? controller.tabManager.selectedTab
            guard let tab else { debugLog("tabtomini: no tab"); break }
            debugLog("tabtomini offered=\(controller.canOpenInMini(tab)) title=\(tab.displayTitle)")
            controller.openInMini(tab, at: parts.count == 3 ? NSPoint(x: parts[1], y: parts[2]) : nil)
        // selecttitle <text>: the tab here whose title starts so, chosen as a click on its row chooses it.
        case "selecttitle":
            if let tab = controller.tabManager.allTabs.first(where: { $0.displayTitle.hasPrefix(arg) }) { controller.listSelect(tab) }
        case "windows":
            // windows <path>: each browser window's space, chosen tab and its list.
            let rows: [[String: Any]] = WindowManager.shared.controllers.enumerated().map { i, c in
                let m = c.tabManager
                return ["window": i + 1, "private": m.isPrivate, "space": m.currentSpace.name,
                        "selected": m.selectedTab?.displayTitle ?? "", "tabs": m.currentTabs.map(\.displayTitle),
                        "elsewhere": m.selectedTab.map(m.isShownElsewhere) ?? false, "shared": m.store.isShared,
                        "host": m.currentTabs.map { tab in (WindowManager.shared.controllers.firstIndex { $0 === tab.host } ?? -1) + 1 },
                        "frame": c.window.map { NSStringFromRect($0.frame) } ?? "", "number": c.window?.windowNumber ?? 0]
            }
            if let data = try? JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted]) { try? data.write(to: URL(fileURLWithPath: arg)) }
        case "closekey": WindowManager.shared.keyController?.window?.performClose(nil)
        case "reopenwindow": WindowManager.shared.reopenClosedWindow()
        case "whatsnew": WhatsNew.show(in: controller)
        // whatsnewoffer [open|notnow|state]: the note after an update, shown as an update shows it, or answered;
        // state logs whether it's up and whether the notes are still owed.
        case "whatsnewoffer":
            switch arg {
            case "open", "notnow": WhatsNewOffer.debugAnswer(open: arg == "open", in: controller)
            case "state": debugLog("whatsnewoffer showing=\(WhatsNewOffer.debugShowing(in: controller)) pending=\(WhatsNew.isPending()) sheet=\(WhatsNewSheet.isShowing(in: controller.window))")
            default: WhatsNewOffer.show(in: controller)
            }
        case "hang": Thread.sleep(forTimeInterval: Double(arg) ?? 2)
        case "problemreport": if arg == "sheet" { ProblemReport.show(in: controller) } else { Task { _ = await ProblemReport.write() } }
        case "endsheet": if let sheet = controller.window?.attachedSheet { controller.window?.endSheet(sheet, returnCode: .cancel) }
        case "zoomin": controller.zoomIn(nil)
        case "zoomreset": controller.actualSize(nil)
        case "themes":
            for tab in controller.tabManager.currentTabs {
                let t = tab.themeColor?.usingColorSpace(.sRGB)
                debugLog("theme \(tab.displayTitle.prefix(20)): \(t.map { "h\($0.hueComponent) s\($0.saturationComponent) b\($0.brightnessComponent)" } ?? "nil") tint=\(SiteTint.color(for: tab).map { String(describing: $0) } ?? "nil")")
            }
        case "peekexpand": controller.peek.openAsTab()
        case "linkfrom":
            // Simulates a Cmd-click on a link in the current page.
            if let tab = controller.tabManager.selectedTab, let url = URL(string: arg) { controller.tab(tab, openURL: url, disposition: .foregroundTab) }
        case "arcimport":
            let r = ArcImporter.importAll()
            debugLog("arc import: spaces=\(r.result.spaces) bookmarks=\(r.result.bookmarks) history=\(r.result.historyEntries)")
            if let first = r.firstSpace { controller.tabManager.switchToSpace(first) }
        case "welcome": WelcomeWindowController.show {}
        case "onboardmerge":
            // onboardmerge <path.md>|<path.md>…: the welcome's merge step with these Arc, Dia or Kavoom exports as the
            // browsers, nothing imported until Import. Only in a test copy.
            guard isTestCopy else { debugLog("onboardmerge refused"); break }
            let sources = arg.split(separator: "|").map(String.init).enumerated().compactMap { i, path -> ImportMerge.Source? in
                let url = URL(fileURLWithPath: path)
                guard let export = DiaExport.read(url) else { return nil }
                let name = url.deletingPathExtension().lastPathComponent.components(separatedBy: " ").first ?? "Browser"
                let icon = ChromiumImporter.browsers.first { $0.name == name }
                    .flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.bundleID) }
                    .map { NSWorkspace.shared.icon(forFile: $0.path) }
                return ImportMerge.source(arc: DiaExport.sidebar(export), id: "\(name)-\(i)", name: name, icon: icon)
            }
            WelcomeWindowController.show {}
            (WelcomeWindowController.shared?.window?.contentView as? OnboardingView)?.debugMerge(sources)
            debugLog("onboardmerge \(sources.map { "\($0.name): \($0.spaces.count) spaces, \($0.pageCount) pages" })")
        case "onboardmergego":
            // onboardmergego <n>: your sidebar in the merge step to its nth space, the browsers' following.
            guard isTestCopy, let index = Int(arg) else { break }
            (WelcomeWindowController.shared?.window?.contentView as? OnboardingView)?.debugMergeGo(index)
            debugLog("onboardmergego \(index)")
        case "onboardstep":
            // onboardstep <0-11>[a]: hello, bring, merge, sites, ads, tailor, address, side, frame, newTabs, archive,
            // ready; with an a, moving there as Continue does.
            WelcomeWindowController.show {}
            if let view = WelcomeWindowController.shared?.window?.contentView as? OnboardingView,
               let step = Int(arg.prefix { $0.isNumber }).flatMap(OnboardingView.Step.init(rawValue:)) { view.debugShow(step, animated: arg.hasSuffix("a")) }
        case "onboardpick":
            // onboardpick <n>: the nth answer, from 0, on the welcome's offer to set Kavoom up your way or its questions.
            if let index = Int(arg) { (WelcomeWindowController.shared?.window?.contentView as? OnboardingView)?.debugPick(index) }
        case "importwindow": ImportWindowController.show()
        case "importfile":
            // importfile <profile name> <path>: brings a chosen file (a Safari export, a passwords CSV) into that
            // profile, as the Import window does. Only in a test copy, with made-up data.
            let f = arg.split(separator: " ", maxSplits: 1).map(String.init)
            guard isTestCopy, f.count == 2, let info = Library.shared.profiles.first(where: { $0.displayName == f[0] }) else { debugLog("importfile refused"); break }
            let source = ImportCoordinator.Source(kind: .file(URL(fileURLWithPath: f[1])), name: "Test Browser", bundleID: nil)
            Task {
                let summary = await ImportCoordinator.run(source, [.passwords, .bookmarks, .history], into: Profiles.shared.profile(info.id))
                debugLog("importfile => passwords \(summary.passwords) bookmarks \(summary.bookmarks) history \(summary.history) problems \(summary.problems.count)")
            }
        case "importbookmarks":
            // importbookmarks <browser row>: that detected browser's bookmarks only (no passwords, sign-ins or history),
            // into the first profile, as the import does. Only in a test copy.
            guard isTestCopy, let source = ImportCoordinator.detectedSources().first(where: { $0.name == arg }) else {
                debugLog("importbookmarks refused: \(ImportCoordinator.detectedSources().map(\.name))"); break
            }
            Task {
                let summary = await ImportCoordinator.run(source, [.bookmarks])
                debugLog("importbookmarks => bookmarks \(summary.bookmarks) spaces \(summary.spaces) now \(Library.shared.spaces.map(\.name)) shown \(controller.tabManager.currentSpace.name)")
            }
        case "importchoice", "onboardchoice":
            // importchoice <name> <on|off>: a choice in the Import window ("Sign-ins"), as a click would set it;
            // onboardchoice the same on the welcome's import step.
            let words = arg.split(separator: " ").map(String.init)
            if let state = words.last, words.count >= 2 {
                let choice = words.dropLast().joined(separator: " ")
                if name == "importchoice" {
                    (ImportWindowController.shared?.window?.contentView as? ImportView)?.debugChoose(choice, on: state == "on")
                } else {
                    (WelcomeWindowController.shared?.window?.contentView as? OnboardingView)?.debugChoose(choice, on: state == "on")
                }
            }
        case "importgo": (ImportWindowController.shared?.window?.contentView as? ImportView)?.debugImport()
        // The Import window looks for browsers again, as it does when it comes forward with none found.
        case "importrescan": (ImportWindowController.shared?.window?.contentView as? ImportView)?.reloadSources()
        // The Import window's Not Now, or Don't Add while it asks about extensions.
        case "importnotnow": (ImportWindowController.shared?.window?.contentView as? ImportView)?.debugNotNow()
        case "importlayout": debugLog("importlayout \((ImportWindowController.shared?.window?.contentView as? ImportView)?.debugListLayout ?? "no import window")")
        case "onboardgo": (WelcomeWindowController.shared?.window?.contentView as? OnboardingView)?.debugNext()
        // onboardskip, onboardback: the step's Skip and Back; onboardstate: the step, the steps left and the dots.
        case "onboardskip": (WelcomeWindowController.shared?.window?.contentView as? OnboardingView)?.debugSkip()
        case "onboardback": (WelcomeWindowController.shared?.window?.contentView as? OnboardingView)?.debugBack()
        case "onboardstate": debugLog("onboardstate \((WelcomeWindowController.shared?.window?.contentView as? OnboardingView)?.debugState ?? "none")")
        case "windowof":
            // windowof <title> <path>: as windowid, for Kavoom's window with that title (Import, Welcome to Kavoom).
            if let space = arg.lastIndex(of: " "), let window = NSApp.windows.first(where: { $0.title == String(arg[..<space]) && $0.isVisible }) {
                let screenHeight = NSScreen.screens.first?.frame.height ?? 0
                let info = "\(window.windowNumber) \(ProcessInfo.processInfo.processIdentifier) \(Int(window.frame.minX)) \(Int(screenHeight - window.frame.maxY))"
                try? info.write(toFile: String(arg[arg.index(after: space)...]), atomically: true, encoding: .utf8)
            }
        case "inspector":
            // inspector [toggle|console|pick|themeon|themeoff|css <path>]: does it, then logs whether the inspector shows,
            // is picking an element and has Kavoom's theme in it. css puts that file's CSS in place of the app's copy.
            // js <code> runs the code in the inspector's own page and logs what it gives back. tweaks <path> runs that JS
            // file in place of the app's inspector-tweaks.js.
            if arg.hasPrefix("js ") {
                let code = String(arg.dropFirst(3))
                Task { @MainActor in
                    guard let inspector = WebInspector.of(controller.selectedWebView), let frontend = WebInspector.frontend(of: inspector) else {
                        debugLog("inspector js => no inspector")
                        return
                    }
                    do {
                        let result = try await frontend.callAsyncJavaScript("""
                            const value = await (\(code));
                            return typeof value === "string" ? value : JSON.stringify(value);
                            """, arguments: [:], in: nil, contentWorld: .page)
                        debugLog("inspector js => \(result.map { "\($0)" } ?? "nil")")
                    } catch {
                        debugLog("inspector js => error: \(error)")
                    }
                }
                break
            }
            if arg.hasPrefix("css ") { InspectorTheming.reload(from: String(arg.dropFirst(4))) }
            if arg.hasPrefix("tweaks ") { InspectorTheming.reloadTweaks(from: String(arg.dropFirst(7))) }
            switch arg {
            case "toggle": controller.showWebInspector(nil)
            case "themeon": DeveloperTools.themesInspector = true
            case "themeoff": DeveloperTools.themesInspector = false
            case "console": controller.showJavaScriptConsole(nil)
            case "pick": controller.inspectElement(nil)
            default: break
            }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1))
                let webView = controller.selectedWebView
                let themed = await InspectorTheming.isThemed(webView).map(String.init) ?? "unknown"
                debugLog("inspector \(arg) => visible=\(WebInspector.isVisible(webView)) picking=\(WebInspector.isPickingElement(webView)) themed=\(themed)")
            }
        case "altsvc":
            // altsvc [forget]: the sites WebKit keeps HTTP/3 for, and the other data they have, before and after forgetting.
            Task { @MainActor in
                let store = WKWebsiteDataStore.default()
                let kept = await store.dataRecords(ofTypes: [NetworkChanges.alternativeServices])
                let sites = Set(kept.map(\.displayName))
                @MainActor func describe() async -> String {
                    let records = await store.dataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes().union([NetworkChanges.alternativeServices]))
                    return records.filter { sites.contains($0.displayName) }.map { "\($0.displayName) \($0.dataTypes.sorted())" }.sorted().joined(separator: " | ")
                }
                let before = await describe()
                debugLog("altsvc => \(before)")
                guard arg == "forget" else { return }
                await NetworkChanges.forget()
                let after = await describe()
                debugLog("altsvc after forget => \(after)")
            }
        case "cookies":
            // cookies <path>: the cookies in the default store, in each other profile's in use and in every private
            // window's, by name and domain. Never their values.
            Task { @MainActor in
                func describe(_ cookies: [HTTPCookie]) -> [[String: Any]] {
                    cookies.map { ["name": $0.name, "domain": $0.domain, "path": $0.path, "secure": $0.isSecure, "httpOnly": $0.isHTTPOnly,
                                   "sameSite": $0.sameSitePolicy?.rawValue ?? "", "session": $0.isSessionOnly,
                                   "expires": $0.expiresDate.map { ISO8601DateFormatter().string(from: $0) } ?? ""] }
                }
                var privateCookies: [[String: Any]] = []
                for store in WindowManager.shared.controllers.compactMap(\.tabManager.privateStore) {
                    privateCookies += describe(await store.httpCookieStore.allCookies())
                }
                var profileCookies: [String: Any] = [:]
                for profile in Profiles.shared.opened where !profile.isDefault {
                    profileCookies[profile.id.uuidString] = describe(await profile.store.httpCookieStore.allCookies())
                }
                let json: [String: Any] = ["default": describe(await WKWebsiteDataStore.default().httpCookieStore.allCookies()), "private": privateCookies,
                                           "profiles": profileCookies]
                if let data = try? JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys]) { try? data.write(to: URL(fileURLWithPath: arg)) }
            }
        case "closewindow":
            // closewindow <title>: closes Kavoom's window with that title (Import, Passwords, Settings).
            NSApp.windows.first { $0.title == arg }?.close()
        case "importsuccess":
            ImportWindowController.show()
            (ImportWindowController.shared?.window?.contentView as? ImportView)?.debugShowSuccess()
        case "keyshot":
            // keyshot <path>: the key window's own drawing, or the Import window's when no window is key, as a PNG. Never
            // the Passwords window.
            guard let window = NSApp.keyWindow ?? NSApp.windows.first(where: { $0.windowController is ImportWindowController }), !(window.windowController is PasswordsWindowController),
                  let view = window.contentView?.superview, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { break }
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: arg))
        case "passwordsshow":
            PasswordsWindowController.shared?.passwordsView?.debugShow(arg)
        case "passwordswindow":
            // Unlocks without Touch ID and lets the window be captured, for checking it by script. Only on a test
            // vault (KAVOOM_TEST_VAULT): never the person's own passwords.
            guard PasswordStore.isTestVault else { debugLog("passwordswindow refused: not a test vault"); break }
            PasswordAuthentication.unlockForTesting()
            PasswordsWindowController.show()
            PasswordsWindowController.shared?.passwordsView?.debugShow("open")
        // pbsave / pblen / pbrestore: keeps what's on the clipboard, logs how long its text is now, puts it back.
        case "pbsave": DebugKeyWindow.savedClipboard = NSPasteboard.general.pasteboardItems?.map { item in
                item.types.reduce(into: [NSPasteboard.PasteboardType: Data]()) { $0[$1] = item.data(forType: $1) }
            } ?? []
        case "pblen": debugLog("pblen \(NSPasteboard.general.string(forType: .string)?.count ?? -1)")
        case "pbrestore":
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects(DebugKeyWindow.savedClipboard.map { saved in
                let item = NSPasteboardItem()
                for (type, data) in saved { item.setData(data, forType: type) }
                return item
            })
        case "keyprobe":
            // keyprobe <char> [cmd|shift|ctrl|opt...] [focus] [mini] [dry|send|post]: the shortcut as the window gets it
            // (its key equivalents, then the first responder), with the copy left behind other apps. Logs the first
            // responder, the menu item it matches, whether it's enabled and what takes it, then the page's selection
            // and any sheet (cancelled). Copy, Cut and Paste reach the real clipboard: check them dry, or pbsave first.
            let f = arg.split(separator: " ").map(String.init)
            // keyprobe … mini: in the last Kavoom Mini window instead.
            let mini = f.contains("mini") ? MiniWindowController.all.last : nil
            guard let ch = f.first, let window = f.contains("mini") ? mini?.window : controller.window else { break }
            var flags: NSEvent.ModifierFlags = []
            for m in f.dropFirst() {
                switch m { case "cmd": flags.insert(.command); case "shift": flags.insert(.shift); case "ctrl": flags.insert(.control); case "opt": flags.insert(.option); default: break }
            }
            // As if key, without bringing Kavoom forward: menu validation looks for its targets in the key window.
            let pretended = DebugKeyWindow.window
            DebugKeyWindow.pretend(window)
            // keyprobe … focus: the page has the keyboard first.
            if f.contains("focus"), let page = mini?.tab.webView ?? controller.selectedWebView { window.makeFirstResponder(page) }
            let codes: [String: UInt16] = ["a": 0, "s": 1, "c": 8, "v": 9, "x": 7, "z": 6, "f": 3, "p": 35, "l": 37, "t": 17]
            func find(_ menu: NSMenu) -> NSMenuItem? {
                for item in menu.items {
                    if let sub = item.submenu, let found = find(sub) { return found }
                    if item.keyEquivalent == ch, item.keyEquivalentModifierMask.intersection(.deviceIndependentFlagsMask) == flags { return item }
                }
                return nil
            }
            let item = NSApp.mainMenu.flatMap(find)
            let responder = window.firstResponder.map { "\(type(of: $0))" } ?? "nil"
            // The window isn't key behind other apps, so NSApp finds no target: walk its chain as AppKit would.
            var chain: [AnyObject] = []
            var next: NSResponder? = window.firstResponder
            while let r = next { chain.append(r); next = r.nextResponder }
            if let delegate = window.delegate, !chain.contains(where: { $0 === delegate }) { chain.append(delegate) }
            chain.append(NSApp)
            if let delegate = NSApp.delegate { chain.append(delegate) }
            let found = item?.action.flatMap { action in chain.first { $0.responds(to: action) } }
            let valid: Bool = {
                guard let item, let found else { return false }
                if let v = found as? NSMenuItemValidation { return v.validateMenuItem(item) }
                if let v = found as? NSUserInterfaceValidations { return v.validateUserInterfaceItem(item) }
                return true
            }()
            let target = found.map { "\(type(of: $0))" } ?? "nil"
            item?.menu?.update()
            guard let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: window.windowNumber, context: nil, characters: ch, charactersIgnoringModifiers: ch,
                                           isARepeat: false, keyCode: codes[ch] ?? 0) else { break }
            // keyprobe … send: the item's action straight to the target found, as the menu sends it once enabled.
            let handled: Bool
            if f.contains("dry") {
                // keyprobe … dry: only what the menu would do, nothing sent (Copy, Cut and Paste reach the clipboard).
                handled = false
            } else if f.contains("send"), let item, let action = item.action, let found, valid {
                handled = NSApp.sendAction(action, to: found, from: item)
            } else if f.contains("post") {
                // keyprobe … post: into the app's event queue, so it meets the event monitors and NSApp as a typed key does.
                NSApp.postEvent(e, atStart: false)
                handled = true
            } else {
                handled = window.performKeyEquivalent(with: e)
                if !handled { window.sendEvent(e) }
            }
            debugLog("keyprobe \(arg): responder=\(responder) item=\(item?.title ?? "none") enabled=\(item?.isEnabled ?? false) target=\(target) validates=\(valid) handled=\(handled)")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                MainActor.assumeIsolated {
                    DebugKeyWindow.pretend(pretended)
                    let sheet = window.attachedSheet
                    debugLog("keyprobe \(arg) after: responder=\(window.firstResponder.map { "\(type(of: $0))" } ?? "nil") sheet=\(sheet.map { "\(type(of: $0))" } ?? "none") editorSelection=\((window.firstResponder as? NSTextView)?.selectedRange().length ?? -1)")
                    if let sheet { window.endSheet(sheet, returnCode: .cancel) }
                    (mini?.tab.webView ?? controller.selectedWebView)?.evaluateJavaScript("(() => { const a = document.activeElement; const s = String(getSelection()).length; const f = a && 'selectionStart' in a && a.selectionStart != null ? a.selectionEnd - a.selectionStart : -1; return s + ' field=' + f + ' active=' + (a ? a.tagName : '') })()") { result, _ in
                        debugLog("keyprobe \(arg) page selection: \(String(describing: result))")
                    }
                }
            }
        case "key":
            // key <char> [cmd|shift|ctrl|opt...] [repeat] — goes through the real event path, menus included. repeat: as
            // the key's own repeats come while it's held down after the first press.
            let f = arg.split(separator: " ").map(String.init)
            guard let ch = f.first, let window = controller.window else { break }
            var flags: NSEvent.ModifierFlags = []
            for m in f.dropFirst() {
                switch m { case "cmd": flags.insert(.command); case "shift": flags.insert(.shift); case "ctrl": flags.insert(.control); case "opt": flags.insert(.option); default: break }
            }
            let named: [String: String] = ["esc": "\u{1b}", "tab": "\t", "return": "\r", "space": " ", "delete": "\u{7f}",
                                           "down": String(UnicodeScalar(NSDownArrowFunctionKey)!), "up": String(UnicodeScalar(NSUpArrowFunctionKey)!),
                                           "left": String(UnicodeScalar(NSLeftArrowFunctionKey)!), "right": String(UnicodeScalar(NSRightArrowFunctionKey)!)]
            let chars = named[ch] ?? ch
            let codes: [String: UInt16] = ["s": 1, "j": 38, "t": 17, "l": 37, "w": 13, "esc": 53, "tab": 48, "f": 3, "r": 15, "p": 35, ",": 43, "y": 16,
                                          "down": 125, "up": 126, "left": 123, "right": 124, "return": 36, "space": 49, "delete": 51, "a": 0]
            if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                        windowNumber: window.windowNumber, context: nil, characters: chars, charactersIgnoringModifiers: chars,
                                        isARepeat: f.contains("repeat"), keyCode: codes[ch] ?? 0) {
                NSApp.postEvent(e, atStart: false)
            }
        case "listscroll": controller.sidebar.debugListScroll(Double(arg).map { CGFloat($0) })
        case "sidebaranims": controller.sidebar.debugSettingsAnimations(to: arg)
        case "tlshot":
            if let image = (controller.window as? BrowserWindow)?.trafficLightsImage(), let tiff = image.tiffRepresentation,
               let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: arg))
            }
        case "swipestep":
            // swipestep back|forward <0...1> | off: holds the front page mid-swipe; held ready, its history opens.
            // swipestep history <n>: moves n items down that history; then swipestep back (no number) lets go there.
            let f = arg.split(separator: " ")
            if f.first == "history", f.count > 1, let steps = Int(f[1]) {
                (controller.selectedTab?.webView as? BrowserWebView)?.debugMoveSwipeHistory(steps)
                break
            }
            let direction = f.first == "forward" ? 1 : -1
            let value = f.count > 1 ? Double(f[1]).map { CGFloat($0) } : nil
            (controller.selectedTab?.webView as? BrowserWebView)?.debugHoldSwipe(direction: direction, progress: value)
        case "swipe":
            // swipe <dx per step>: a synthetic two-finger horizontal swipe over the sidebar.
            guard let window = controller.window else { break }
            // "page": over the middle of the page instead.
            sendSwipe(arg, to: window, at: arg.split(separator: " ").contains("page") ? NSPoint(x: window.frame.width * 0.6, y: window.frame.height / 2) : NSPoint(x: 100, y: window.frame.height - 300))
        case "swipespace":
            // swipespace next|prev [seconds] [direct] [short] [x<times>] [window] [fingers [speedsup]] [rest<ms>]: x, that many times as far (x2:
            // the lists taken all the way and past it); rest, the fingers lie still that
            // long first (80 ms); fingers, the trackpad's own frames with it, for the
            // lists to follow while the main thread is busy. The rest: a trackpad flick between spaces over the sidebar,
            // 0.4 s by default. direct: handed to the sidebar itself, for a window behind others the window server won't
            // route to. short: a quarter of the way, to be called off. window: the events name the window, so they land
            // over the sidebar wherever the window is on screen.
            guard let window = controller.window else { break }
            let f = arg.split(separator: " ")
            let seconds = f.dropFirst().first.flatMap { Double($0) } ?? 0.4
            let sidebar = controller.sidebar
            let rest = f.first { $0.hasPrefix("rest") }.map { (Double($0.dropFirst(4)) ?? 80) / 1000 } ?? 0
            let times = f.first { $0.hasPrefix("x") }.flatMap { Double($0.dropFirst()) } ?? (f.contains("short") ? 0.25 : 1)
            if f.contains("fingers") {
                let steps = flick(width: Double(sidebar.bounds.width) * times, seconds: max(seconds, 0.1)).filter { $0.momentum == 0 }
                pretendFingers((rest > 0 ? [FlickStep(time: 0, phase: 0, momentum: 0, dx: 0)] : [])
                               + steps.map { var step = $0; step.time += rest; return step }, sign: f.first == "prev" ? 1 : -1,
                               speedsUp: f.contains("speedsup"), for: sidebar.follower)
            }
            sendFlick(toNext: f.first != "prev", seconds: seconds, width: sidebar.bounds.width * times, to: window,
                      at: sidebar.convert(NSPoint(x: sidebar.bounds.midX, y: sidebar.bounds.midY), to: nil), inWindow: f.contains("window"), rest: rest,
                      deliver: f.contains("direct") ? { [weak sidebar] in _ = sidebar?.handleSwipe($0) } : nil)
        case "swipesteps":
            // swipesteps on | <path>: from on, every event of a swipe over the sidebar and every place its lists are given, with
            // when that went to the window server; <path>: what there is so far, as JSON, and afresh from here.
            if arg == "on" { SwipeFollower.logsSteps = true; break }
            let placed = SwipeFollower.placed.withLock { all in defer { all = [] }; return all }
            let handled = SwipeFollower.handled.withLock { all in defer { all = [] }; return all }
            let steps: [String: Any] = ["placed": placed.map { [$0.time, Double($0.offset), $0.here ? 1 : 0] },
                                        "events": handled.map { [$0.made, $0.at, Double($0.dx)] }]
            try? JSONSerialization.data(withJSONObject: steps).write(to: URL(fileURLWithPath: arg))
        case "swipestall":
            // swipestall next|prev <seconds> <stall ms> <at s> <folder> [nofingers|speedsup] [layout|display|lock]: a flick with the main thread held for
            // that long that far into it, the fingers read off a pretend trackpad on a thread of its own (`SwipeFollower`),
            // and the window pictured every 12 ms from another through the stall: do the lists go on with the fingers?
            guard let window = controller.window else { break }
            let f = arg.split(separator: " ").map(String.init)
            guard f.count >= 5, let seconds = Double(f[1]), let stall = Double(f[2]), let at = Double(f[3]) else { break }
            let sidebar = controller.sidebar
            let follower = sidebar.follower, folder = f[4]
            _ = follower.takeLog()
            let sign = f[0] == "prev" ? 1.0 : -1.0
            let steps = flick(width: Double(sidebar.bounds.width), seconds: max(seconds, 0.1)).filter { $0.momentum == 0 }
            let start = ProcessInfo.processInfo.systemUptime
            sendFlick(toNext: f[0] != "prev", seconds: seconds, width: sidebar.bounds.width, to: window,
                      at: sidebar.convert(NSPoint(x: sidebar.bounds.midX, y: sidebar.bounds.midY), to: nil), deliver: { [weak sidebar] in _ = sidebar?.handleSwipe($0) })
            if !f.contains("nofingers") { pretendFingers(steps, sign: sign, speedsUp: f.contains("speedsup"), for: follower) }
            let number = window.windowNumber
            let rect = sidebar.convert(sidebar.bounds, to: nil)
            let place = MiniPlayer.global(window.convertToScreen(rect))
            DispatchQueue.main.asyncAfter(deadline: .now() + at) {
                let began = ProcessInfo.processInfo.systemUptime
                Thread.detachNewThread {
                    var n = 0
                    while ProcessInfo.processInfo.systemUptime - began < stall / 1000 {
                        let time = ProcessInfo.processInfo.systemUptime
                        if let image = WKWebView.debugCapture(place, window: number) {
                            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
                                .write(to: URL(fileURLWithPath: "\(folder)/stall-\(n)-\(Int((time - began) * 1000)).png"))
                        }
                        n += 1
                        Thread.sleep(forTimeInterval: 0.012)
                    }
                }
                // In the open, or where a page's own work holds it: while layers are laid out or drawn for a commit, or with
                // Core Animation's lock taken.
                if let place = ["layout", "display"].first(where: f.contains) {
                    let layer = StallLayer()
                    layer.stall = stall / 1000
                    layer.laysOut = place == "layout"
                    layer.frame = CGRect(x: 0, y: 0, width: 4, height: 4)
                    window.contentView?.layer?.addSublayer(layer)
                    if layer.laysOut { layer.setNeedsLayout() } else { layer.setNeedsDisplay() }
                    CATransaction.flush()
                    layer.removeFromSuperlayer()
                } else {
                    if f.contains("lock") { CATransaction.lock() }
                    while ProcessInfo.processInfo.systemUptime - began < stall / 1000 {}
                    if f.contains("lock") { CATransaction.unlock() }
                }
                debugLog("swipestall held from \(Int((began - start) * 1000)) for \(Int(stall)) ms")
                // And where the lists are drawn from there on: the main thread takes over with no step back.
                let until = ProcessInfo.processInfo.systemUptime + 0.45
                var drawn: [String] = []
                @MainActor func look() {
                    let now = ProcessInfo.processInfo.systemUptime
                    let x = sidebar.scrollView.layer?.presentation()?.value(forKeyPath: SwipeFollower.path) as? CGFloat ?? .nan
                    drawn.append(String(format: "%.0f:%.1f", (now - start) * 1000, x))
                    guard now < until else { debugLog("swipestall drawn " + drawn.joined(separator: " ")); return }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.004) { MainActor.assumeIsolated { look() } }
                }
                look()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds + max(stall / 1000, 0) + 0.6) {
                debugLog("swipestall moves " + follower.takeLog().map { String(format: "%.0f:%.1f(+%.1f)", ($0.touched - start) * 1000, $0.offset, ($0.sent - $0.touched) * 1000) }.joined(separator: " "))
                debugLog("swipestall fingers " + steps.reduce(into: (0.0, [String]())) { $0.0 += $1.dx * sign; $0.1.append(String(format: "%.0f:%.1f", $1.time * 1000, $0.0)) }.1.joined(separator: " "))
            }
        case "pagepictures":
            // pagepictures <folder>: the page in front pictured both ways, WebKit's (`windowPicture`) and off the main
            // thread (`windowPictureSoon`), each with how long it took.
            guard let page = controller.selectedTab?.webView, let window = page.window else { break }
            let rect = MiniPlayer.global(window.convertToScreen(page.convert(page.bounds, to: nil)))
            let write: (NSImage?, String) -> Void = { image, name in
                guard let image, let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff) else { debugLog("pagepictures \(name): none"); return }
                try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(arg)/\(name).png"))
            }
            let began = CACurrentMediaTime()
            let direct = page.windowPicture(of: rect)
            let took = CACurrentMediaTime() - began
            write(direct, "webkit")
            let asked = CACurrentMediaTime()
            page.windowPictureSoon(of: rect) { image in
                debugLog(String(format: "pagepictures webkit %.1f ms, soon %.1f ms", took * 1000, (CACurrentMediaTime() - asked) * 1000))
                write(image, "soon")
            }
        case "film":
            // film <folder> <seconds> [every ms]: the window as it's on screen, picture after picture (half size), each named
            // for when it was taken, from a thread of its own.
            let f = arg.split(separator: " ").map(String.init)
            guard let number = controller.window?.windowNumber, f.count >= 2, let seconds = Double(f[1]) else { break }
            let folder = f[0], every = (f.count > 2 ? Double(f[2]) ?? 16 : 16) / 1000
            Thread.detachNewThread {
                let began = ProcessInfo.processInfo.systemUptime
                while case let time = ProcessInfo.processInfo.systemUptime - began, time < seconds {
                    if let image = WKWebView.debugCapture(.null, window: number) {
                        DispatchQueue.global().async {
                            guard let small = CGContext(data: nil, width: image.width / 4, height: image.height / 4, bitsPerComponent: 8, bytesPerRow: 0,
                                                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
                            small.interpolationQuality = .medium
                            small.draw(image, in: CGRect(x: 0, y: 0, width: small.width, height: small.height))
                            guard let picture = small.makeImage() else { return }
                            try? NSBitmapImageRep(cgImage: picture).representation(using: .png, properties: [:])?
                                .write(to: URL(fileURLWithPath: String(format: "%@/f-%04.0f.png", folder, time * 1000)))
                        }
                    }
                    let left = every - (ProcessInfo.processInfo.systemUptime - began - time)
                    if left > 0 { Thread.sleep(forTimeInterval: left) }
                }
            }
        case "corners":
            // corners on|off|auto: as if the window filled its screen, the desktop's picture under its corners and no line round
            // it, or not; auto: as it decides itself. asmain: nothing asked of what covers it, as while it's the main one.
            let window = controller.window as? BrowserWindow
            if arg == "asmain" { window?.debugAsMain() } else { window?.debugFills = arg == "on" ? true : arg == "off" ? false : nil }
        case "swipesway":
            // swipesway prev|next <seconds>: fingers going to and fro between a tenth and seven tenths of the way toward
            // that neighbor, two points on every one of the trackpad's 120 steps a second, then back where they began
            // and let go: every frame has something to move, for pricing one (`gfreq`).
            guard let window = controller.window else { break }
            let f = arg.split(separator: " ").map(String.init)
            let sign: Double = f.first == "prev" ? 1 : -1
            let seconds = f.count > 1 ? Double(f[1]) ?? 1.5 : 1.5
            let sidebar = controller.sidebar
            let width = Double(sidebar.bounds.width)
            let point = sidebar.convert(NSPoint(x: sidebar.bounds.midX, y: sidebar.bounds.midY), to: nil)
            var steps: [(phase: Int64, dx: Double)] = [(1, 0)]
            var at = 0.0, way = 2.0
            for _ in 0..<Int(seconds * 120) {
                if at >= width * 0.7 { way = -2 } else if at <= width * 0.1 { way = 2 }
                at += way
                steps.append((2, way * sign))
            }
            while at > 0 { let back = min(at, 8); at -= back; steps.append((2, -back * sign)) }
            steps.append((4, 0))
            var sends: [(after: TimeInterval, send: @MainActor () -> Void)] = []
            for (index, step) in steps.enumerated() {
                sends.append((Double(index) / 120, {
                    guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: Int32(step.dx), wheel3: 0) else { return }
                    cg.location = CGPoint(x: point.x, y: (NSScreen.screens.first?.frame.height ?? 0) - point.y)
                    cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: step.phase)
                    cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
                    cg.setDoubleValueField(.scrollWheelEventPointDeltaAxis2, value: step.dx)
                    cg.timestamp = CGEventTimestamp(DispatchTime.now().uptimeNanoseconds)
                    if let event = NSEvent(cgEvent: cg) { window.sendEvent(event) }
                }))
            }
            sendInTime(sends)
        case "swipeback":
            // swipeback prev|next <share> [seconds]: one gesture over the sidebar that goes `share` of the way toward
            // that neighbor and straight back a little past where it began, the fingers never lifting (0.3 s by
            // default), then lets go with a little momentum: a look at the next space called off in the same stroke.
            guard let window = controller.window else { break }
            let f = arg.split(separator: " ").map(String.init)
            let sign: Double = f.first == "prev" ? 1 : -1
            let share = f.count > 1 ? Double(f[1]) ?? 0.8 : 0.8
            let seconds = f.count > 2 ? Double(f[2]) ?? 0.3 : 0.3
            let sidebar = controller.sidebar
            let width = Double(sidebar.bounds.width)
            let point = sidebar.convert(NSPoint(x: sidebar.bounds.midX, y: sidebar.bounds.midY), to: nil)
            let n = max(6, Int(seconds * 120))
            // Out and back along a sine, ending 5% past the start; each step what the fingers moved since the last.
            let path = (0...n).map { k -> Double in
                let t = Double(k) / Double(n)
                return width * (share * sin(t * .pi) - 0.05 * t)
            }
            var steps: [(phase: Int64, momentum: Int64, dx: Double)] = [(1, 0, 0)]
            for k in 1...n { steps.append((2, 0, (path[k] - path[k - 1]) * sign)) }
            steps.append((4, 0, 0))
            for k in 1...6 { steps.append((0, k == 1 ? 1 : k == 6 ? 3 : 2, k == 6 ? 0 : -4 * sign / Double(k))) }
            var sends: [(after: TimeInterval, send: @MainActor () -> Void)] = []
            var carried = 0.0
            for (index, step) in steps.enumerated() {
                let dx = (step.dx + carried).rounded()
                carried += step.dx - dx
                sends.append((Double(index) / 120, {
                    guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: Int32(dx), wheel3: 0) else { return }
                    cg.location = CGPoint(x: point.x, y: (NSScreen.screens.first?.frame.height ?? 0) - point.y)
                    cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: step.phase)
                    cg.setIntegerValueField(.scrollWheelEventMomentumPhase, value: step.momentum)
                    cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
                    cg.setDoubleValueField(.scrollWheelEventPointDeltaAxis2, value: dx)
                    cg.timestamp = CGEventTimestamp(DispatchTime.now().uptimeNanoseconds)
                    if let event = NSEvent(cgEvent: cg) { window.sendEvent(event) }
                }))
            }
            sendInTime(sends)
        case "gonedownload":
            // gonedownload <name>: a finished download whose file is gone, at the top of the list.
            let name = arg.isEmpty ? "photo.jpg" : arg
            DownloadManager.shared.debugAdd(DownloadItem.debugFinished(name, at: URL(fileURLWithPath: "/nonexistent/\(UUID().uuidString)/\(name)"),
                                                                       from: URL(string: "https://example.com/\(name)")))
        case "spacehold": controller.sidebar.debugHoldSwipe(arg)
        // pillhover on|off: the address above the page as under the pointer, its field showing.
        case "pillhover": controller.root.topBar.pill.isHovered = arg != "off"
        // barhover <x> <y>|off: the bar above the page as if the pointer were at this point of the window (top left).
        case "barhover":
            let at = arg.split(separator: " ").compactMap { Double($0) }, bar = controller.root.topBar
            bar.debugHover(at: at.count == 2 ? bar.convert(NSPoint(x: at[0], y: (bar.window?.contentView?.bounds.height ?? 0) - at[1]), from: nil) : nil)
        case "closesettings": controller.closeSettings(animated: false)
        // spacename <index>|off: a space key's name over it, as under the pointer.
        case "spacename": controller.sidebar.debugShowSpaceName(Int(arg))
        case "spacebench":
            // spacebench <a> <b> <rounds> <path> [rest s]: to space a, then b, and again: for each, the switch's own work
            // on the main thread (ms), the window laid out after it, and the longest the main thread was held over the
            // next 0.7s; then a rest (default none) before the next, as a person pauses.
            let f = arg.split(separator: " ").map(String.init)
            guard f.count >= 4, let a = Int(f[0]), let b = Int(f[1]), let rounds = Int(f[2]) else { break }
            let rest = f.count > 4 ? Double(f[4]) ?? 0 : 0
            let spaces = Library.shared.spaces
            guard spaces.indices.contains(a), spaces.indices.contains(b) else { break }
            let path = f[3]
            Task { @MainActor in
                var rows: [[String: Any]] = []
                for _ in 0..<rounds {
                    for index in [a, b] {
                        let start = CACurrentMediaTime()
                        controller.tabManager.switchToSpace(spaces[index].id)
                        let switched = CACurrentMediaTime()
                        controller.window?.contentView?.layoutSubtreeIfNeeded()
                        let laidOut = CACurrentMediaTime()
                        var last = laidOut, longest = 0.0
                        while CACurrentMediaTime() - laidOut < 0.7 {
                            try? await Task.sleep(for: .milliseconds(2))
                            let now = CACurrentMediaTime()
                            longest = max(longest, now - last)
                            last = now
                        }
                        rows.append(["space": spaces[index].name, "switch": (switched - start) * 1000, "layout": (laidOut - switched) * 1000,
                                     "held": longest * 1000])
                        if rest > 0 { try? await Task.sleep(for: .seconds(rest)) }
                    }
                }
                if let data = try? JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted]) { try? data.write(to: URL(fileURLWithPath: path)) }
            }
        case "gospace":
            // gospace <index>: to that space as a click on its dot goes, no swipe.
            if let i = Int(arg), Library.shared.spaces.indices.contains(i) { controller.tabManager.switchToSpace(Library.shared.spaces[i].id) }
        case "swipedownload":
            // swipedownload <points> [seconds]: two fingers to the left across the open panel's first download, through
            // the window as a trackpad's would come.
            // direct: handed to the row itself, past the window's routing.
            guard let window = controller.window, let row = DownloadsPanel.debugFirstRow else { break }
            let point = row.convert(NSPoint(x: row.bounds.midX, y: row.bounds.midY), to: nil)
            let f = arg.split(separator: " ").compactMap { Double($0) }
            sendFlick(toNext: true, seconds: f.count > 1 ? f[1] : 0.3, width: CGFloat(f.first ?? 120), to: window, at: point, inWindow: true,
                      deliver: arg.contains("direct") ? { [weak row] in row?.scrollWheel(with: $0) } : nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak row] in
                let hit = window.contentView?.superview?.hitTest(window.contentView?.superview?.convert(point, from: nil) ?? point)
                debugLog("swipedownload open=\(row?.isSwipedOpen ?? false) hit=\(hit.map { String(describing: type(of: $0)) } ?? "nil")")
            }
        case "copylink": controller.copyPageURL(nil)
        case "zoomout": controller.zoomOut(nil)
        case "scrolllog": try? scrollLog.joined(separator: "\n").write(toFile: arg, atomically: true, encoding: .utf8)
        case "gesturerec":
            let f = arg.split(separator: " ", maxSplits: 1).map(String.init)
            if f.first == "start" { gestureLog = [] }
            if f.first == "stop" {
                if f.count == 2 { try? (gestureLog ?? []).joined(separator: "\n").write(toFile: f[1], atomically: true, encoding: .utf8) }
                gestureLog = nil
            }
        case "settings": SettingsPage.open(in: controller)
        // settingsprivacy: Settings › Privacy. flipblocking: its Block ads and trackers switch, as a click does.
        case "settingsprivacy": SettingsPage.open(.privacy, in: controller)
        // settingspane <name>: that pane of Settings (tabs, appearance…).
        case "settingspane": if let pane = SettingsPane(rawValue: arg) { SettingsPage.open(pane, in: controller) }
        case "flipblocking": controller.settingsView?.debugFlipBlocking()
        case "shortcutrecord":
            // shortcutrecord <command name>: starts recording keys on that row of Settings › Shortcuts.
            func rows(in view: NSView) -> [ShortcutRow] { view.subviews.flatMap { ($0 as? ShortcutRow).map { [$0] } ?? rows(in: $0) } }
            if let content = controller.window?.contentView { rows(in: content).first { $0.debugTitle == arg }?.debugRecord() }
        case "engine": if let engine = SearchEngine(rawValue: arg) { Library.shared.searchEngine = engine }
        case "engineinfo":
            // The engine searched with, its address for "mn test", and the engines extensions give.
            let engine = Library.shared.searchEngine
            debugLog("engine \(engine.rawValue) \(engine.name) \(engine.searchURL("mn test").absoluteString) home=\(engine.homeURL.absoluteString) offered=\(ExtensionSearchProvider.available.map(\.name)) before=\(ExtensionSearchProvider.previousEngine.rawValue)")
        case "largenames": SpaceHeaderView.isLarge = arg != "off"
        // interfacesize <percent>: Settings › Appearance › Interface size, as chosen there (80, 90, 100, 110, 125, 150).
        case "interfacesize": if let percent = Double(arg) { InterfaceScale.current = CGFloat(percent) / 100 }
        case "interfacesizeinfo":
            // The size, the window's content at it, the traffic lights, and each view holding web content at the
            // screen's own points: its scale, its bounds, whether its (0, 0) is on a whole pixel, and its pages' zoom.
            guard let window = controller.window, let content = window.contentView else { break }
            let backing = window.backingScaleFactor
            let close = window.standardWindowButton(.closeButton).map { NSStringFromRect($0.convert($0.bounds, to: nil)) } ?? "-"
            var lines = ["interface \(InterfaceScale.current) content frame=\(NSStringFromRect(content.frame)) bounds=\(NSStringFromRect(content.bounds)) minSize=\(NSStringFromSize(window.minSize)) close=\(close) lightsWidth=\((window as? BrowserWindow)?.trafficLightsWidth ?? 0)"]
            for case let host as ActualSizeView in content.descendants where !host.isHiddenOrHasHiddenAncestor {
                let zero = host.convert(NSPoint.zero, to: nil)
                let onPixel = abs(zero.x * backing - (zero.x * backing).rounded()) < 0.01 && abs(zero.y * backing - (zero.y * backing).rounded()) < 0.01
                let pages = host.subviews.compactMap { $0 as? WKWebView }.map { "web=\(NSStringFromRect($0.frame)) zoom=\($0.pageZoom)" }
                lines.append("  \(type(of: host)) undone=\(host.undoneScale) frame=\(NSStringFromRect(host.frame)) bounds=\(NSStringFromRect(host.bounds)) zeroOnPixel=\(onPixel) \(pages.joined(separator: " "))")
            }
            debugLog(lines.joined(separator: "\n"))
        case "newtabplace": if let place = TabManager.NewTabPlace(rawValue: arg) { TabManager.newTabPlace = place }
        case "sitepanel": SitePanel.toggle(in: controller, from: controller.sidebar.address)
        // sitepanelrow <index> <row title>: picks that choice in the open panel's This Site row.
        case "sitepanelrow": SitePanel.shown?.debugChooseRow(arg)
        case "panesite", "panemore":
            // panesite <pane>: that split pane's Site Controls button, as a click on it (#160). panemore <pane>: its ⋯.
            let cards = controller.root.paneCards
            guard let n = Int(arg), cards.indices.contains(n), let click = NSEvent.mouseEvent(with: .leftMouseUp, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 0) else { break }
            let header = cards[n].header
            (name == "panemore" ? header.more : header.address.siteControls).onClick?(click)
            debugLog("\(name) \(n): site controls \(header.address.showsSiteControls ? "in the address" : "in ⋯"), panel for \(SitePanel.shown.map { $0.describes(header.tab) } == true ? "this pane" : "another page")")
        // sitepage <main|connection|permissions>: the open site panel's page, as its rows and back button go.
        // sitezoom in|out|reset: its Zoom row. sitepermrow <row> <ask|allow|block> | reset: a permission row's
        // dropdown, or Reset Permissions. sitepanelstate <path>: what it shows (JSON). sitext open|fold: its
        // Extensions header. sitextcount <n>: panels opened from now on show n extensions (0: as they are).
        case "sitepage": SitePanel.shown?.debugPage(arg)
        // zap <css selector>: Zap Element on the first match. zapmode on|off: the picker. zaphover <css selector>: its
        // outline. zapstate: logs the site's boosts.
        case "zap": if let tab = controller.tabManager.selectedTab { ZapPicker.debugZap(arg, in: tab) }
        case "zapmode":
            if arg == "off" { ZapPicker.current?.stop() } else if let tab = controller.tabManager.selectedTab { ZapPicker.start(in: tab, controller: controller) }
        case "zaphover": ZapPicker.debugHover(arg)
        // boostsheet: Edit Style… for the front page. boostcss <css> | save | cancel: types into it ("\n" is a newline)
        // or closes it.
        case "boostsheet": if let tab = controller.tabManager.selectedTab { SiteStyleSheet.show(for: tab, in: controller) }
        case "boostcss": SiteStyleSheet.debug(arg)
        case "zapstate":
            let tab = controller.tabManager.selectedTab
            let boost = SiteBoosts.boost(for: tab?.webView?.url, privateStore: tab?.privateStore)
            debugLog("zapstate \(SiteBoosts.site(of: tab?.webView?.url) ?? "-") picking=\(ZapPicker.current != nil) zaps=\(boost.zaps) style=\(boost.style.count)")
        case "sitecert": SitePanel.shown?.debugCertificate(Int(arg) ?? 0)
        case "sitext": SitePanel.shown?.extensionsSection?.debugCommand(arg)
        case "sitextcount": SitePanel.debugExtensionCount = Int(arg) ?? 0
        case "sitextforget": SiteExtensionsSection.chosenOpen = nil
        case "sitezoom": SitePanel.shown?.debugZoom(arg)
        case "sitepermrow": SitePanel.shown?.debugPermissionRow(arg)
        // webrtcoffer: the no-WebRTC call prompt for the front tab.
        case "webrtcoffer": if let tab = controller.tabManager.selectedTab { Task { let allowed = await WebRTCProtection.offer(in: tab); debugLog("webrtcoffer => \(allowed)") } }
        // sitedark <automatic|on|off|force>: the Dark page row's dropdown.
        case "sitedark": SitePanel.shown?.debugDark(arg)
        // sitejs <allowed|blocked>: the JavaScript row. javascript <on|off>: Settings › Privacy › JavaScript.
        case "sitejs": SitePanel.shown?.debugJavaScript(arg)
        case "javascript": if arg == "on" || arg == "off" { SiteJavaScript.isAllowed = arg == "on" }
        case "sitepanelstate":
            guard let state = SitePanel.shown?.debugState,
                  let data = try? JSONSerialization.data(withJSONObject: state, options: [.prettyPrinted, .sortedKeys]) else { debugLog("sitepanelstate: no panel"); break }
            try? data.write(to: URL(fileURLWithPath: arg))
        case "siteperm":
            // siteperm <camera|microphone|location|notifications|popups|downloads|apps|webrtc> <ask|allow|block|asked>:
            // sets the front site's permission, or simulates a request.
            let f = arg.split(separator: " ").map(String.init)
            let kinds: [String: SitePermission] = ["camera": .camera, "microphone": .microphone, "location": .location, "notifications": .notifications, "popups": .popups, "downloads": .downloads, "apps": .apps, "webrtc": .webRTC]
            guard f.count == 2, let permission = kinds[f[0]], let origin = SiteOrigin.of(controller.tabManager.selectedTab?.url) else { debugLog("siteperm refused"); break }
            if f[1] == "asked" {
                SitePermissions.noteAsked(permission, origin: origin, isPrivate: false)
            } else if let choice = ["ask": PermissionChoice.ask, "allow": .allow, "block": .block][f[1]] {
                SitePermissions.setChoice(choice, for: permission, origin: origin)
            }
        case "confirmsheet":
            // Confirms any open confirmation, in every window. Only in a test copy: what's asked first is asked
            // because it can't be taken back.
            guard isTestCopy else { debugLog("confirmsheet refused: not a test copy"); break }
            for window in NSApp.windows {
                func walk(_ view: NSView?) { for sub in view?.subviews ?? [] { (sub as? ConfirmSheet)?.debugConfirm(); walk(sub) } }
                walk(window.contentView)
            }
        case "movetab":
            // movetab <space name>: sends the selected tab to that space, as its menu's Move to Space would. Of two
            // spaces with the name, the one on another profile.
            if let tab = controller.tabManager.selectedTab {
                let named = Library.shared.spaces.filter { $0.name == arg && $0.id != tab.spaceID }
                if let space = named.first(where: { Library.shared.profileID(ofSpace: $0.id) != tab.profile.id }) ?? named.first {
                    controller.moveToSpaceWithToast(tab, spaceID: space.id)
                }
            }
        case "sheetdest": ExtensionSheet.debugChoose(destination: Int(arg) ?? 0)
        case "cancelsheet":
            // Cancels any open confirmation, in every window, without confirming it.
            for window in NSApp.windows {
                func walk(_ view: NSView?) { for sub in view?.subviews ?? [] { (sub as? ConfirmSheet)?.debugCancel(); walk(sub) } }
                walk(window.contentView)
            }
        case "pwseed":
            // Five obviously fake logins for checking the Passwords window; remove them with pwclear. Only on a test
            // vault, so they never mix with the person's own.
            guard PasswordStore.isTestVault else { debugLog("pwseed refused: not a test vault"); break }
            Task {
                let samples: [(String, String, String)] = [("https://github.com", "sam@example.com", "correct-horse-battery-staple"),
                                                           ("https://figma.com", "sam@example.com", "Password1!"),
                                                           ("https://linear.app", "sam@example.com", "correct-horse-battery-staple"),
                                                           ("https://notion.so", "design@example.com", "Vq7-mBe2-Kp9xZ4"),
                                                           ("https://vercel.com", "sam@example.com", "hunter22")]
                for (site, user, password) in samples {
                    if let origin = Origin(URL(string: site)) { _ = try? await PasswordStore.shared.save(origin: origin, username: user, password: SecretString(password)) }
                }
                debugLog("pwseed done")
            }
        case "pwclear":
            Task {
                let all = (try? await PasswordStore.shared.all()) ?? []
                // Test logins: fake @example.com accounts, and anything saved for the local test site.
                let samples = all.filter { $0.username.hasSuffix("@example.com") || $0.origin.host == "127.0.0.1" }
                for credential in samples { try? await PasswordStore.shared.delete(credential.id) }
                debugLog("pwclear removed \(samples.count)")
            }
        case "pwadd":
            // pwadd <site> <username> <password>: one fake login, as for a local test site. Only on a test vault.
            let f = arg.split(separator: " ").map(String.init)
            guard PasswordStore.isTestVault, f.count == 3, let origin = Origin(URL(string: f[0])) else { debugLog("pwadd refused"); break }
            Task {
                _ = try? await PasswordStore.shared.save(origin: origin, username: f[1], password: SecretString(f[2]))
                debugLog("pwadd done")
            }
        case "dialogstate":
            // dialogstate <path>: the page dialogs showing, with what's in their fields (a password only as its length).
            if let data = try? JSONSerialization.data(withJSONObject: PageDialogSheet.debugState(), options: [.prettyPrinted]) { try? data.write(to: URL(fileURLWithPath: arg)) }
        case "dialogsaved": PageDialogSheet.debugShowSaved()
        case "dialogcancel": PageDialogSheet.debugCancel()
        case "dialogchoose":
            // dialogchoose <index> [on|off]: picks a choice in the open sheet, sets "always", and continues.
            let f = arg.split(separator: " ")
            PageDialogSheet.debugChoose(Int(f.first ?? "") ?? 0, remember: f.count > 1 ? f[1] == "on" : nil)
        case "clientcerts":
            // clientcerts: logs the saved site certificates.
            debugLog("clientcerts \(ClientCertificates.sites.sorted().map { "\($0)=\(ClientCertificates.kept(host: $0)?.name ?? "")" })")
        case "windowpic":
            // windowpic <path>: the window as the window server shows it now, web content and anything mid-animation
            // included (`WKWebView.windowPicture`), as a PNG.
            guard let window = controller.window, let webView = controller.selectedWebView,
                  let image = webView.windowPicture(of: MiniPlayer.global(window.frame)),
                  let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { debugLog("windowpic failed"); break }
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: arg))
        case "windowshot":
            // windowshot <path>: the window's own drawing, as a PNG; web content may be blank.
            guard let view = controller.window?.contentView?.superview, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { break }
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: arg))
        case "about": AboutWindowController.show()
        case "acknowledgements": AcknowledgementsWindowController.show()
        case "exttest":
            // exttest <id> <url>: a fresh install, a page where it should work, then what happened, as one line.
            let f = arg.split(separator: " ", maxSplits: 1).map(String.init)
            guard f.count == 2, let page = URL(string: f[1]), #available(macOS 15.4, *) else { break }
            Task { @MainActor in await DebugBridge.extensionTest(f[0], page: page, in: controller) }
        case "ua": controller.selectedWebView?.customUserAgent = arg.isEmpty ? nil : arg; controller.selectedWebView?.reload()
        case "readerstyle":
            func find(_ v: NSView) -> ReaderControls? { (v as? ReaderControls) ?? v.subviews.lazy.compactMap(find).first }
            if let content = controller.window?.contentView { find(content)?.toggleOptions() }
        case "hidetoasts": Toast.hide(in: controller)
        // showtoast <text>: a plain toast for six seconds.
        case "showtoast": Toast.show(arg, symbol: "checkmark", duration: 6, in: controller)
        case "toast":
            // toast [press]: logs the toast showing and its button; press clicks the button.
            if let toast = controller.root.overlay.subviews.compactMap({ $0 as? ToastView }).last {
                debugLog("toast \(toast.label.stringValue) [\(toast.actionButton.isHidden ? "" : toast.actionButton.title)]")
                if arg == "press", !toast.actionButton.isHidden, let event = NSEvent.mouseEvent(with: .leftMouseUp, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 0) {
                    toast.actionButton.onClick?(event)
                }
            } else { debugLog("toast none") }
        case "clearsite":
            // clearsite <cache|cookies> <site>
            let f = arg.split(separator: " ").map(String.init)
            if f.count == 2 { Task { await WebsiteData.clear(f[0] == "cache" ? .cache : .cookies, site: f[1], in: controller.tabManager.profile.store); debugLog("cleared \(f[0]) for \(f[1])") } }
        case "cmd": controller.commandBar.runAction(arg)
        case "settingsfind": controller.settingsView?.debugFind(arg)
        // typebench settings|icons <path> <text>: types the text a letter at a time in Find a setting or the open
        // icon grid's field, and writes how long each letter took, the window drawn, in ms.
        case "typebench":
            let f = arg.split(separator: " ", maxSplits: 2).map(String.init)
            guard f.count == 3 else { break }
            let window = controller.window
            var lines: [String] = []
            for end in f[2].indices.map({ f[2].index(after: $0) }) {
                let typed = String(f[2][..<end])
                let start = CACurrentMediaTime()
                if f[0] == "icons" { IconPickerPanel.current?.grid.type(typed) } else { controller.settingsView?.debugFind(typed) }
                window?.layoutIfNeeded()
                window?.displayIfNeeded()
                CATransaction.flush()
                lines.append(String(format: "%@ %.1f", typed, (CACurrentMediaTime() - start) * 1000))
            }
            try? lines.joined(separator: "\n").write(toFile: f[1], atomically: true, encoding: .utf8)
        // passwordfiller mn|iCloud: Settings › Passwords › Password manager (#248).
        case "passwordfiller": controller.settingsView?.debugChoosePasswordFiller(arg)
        // sitedata seed <count> | bench <path>: made-up sites in the profile of the space in front, or Settings'
        // list of what websites keep timed (#207).
        case "sitedata":
            let f = arg.split(separator: " ", maxSplits: 1).map(String.init)
            let store = controller.tabManager.profile.store
            if f.first == "seed", let count = f.count > 1 ? Int(f[1]) : nil { Task { await SiteDataBench.seed(count, in: store) } }
            if f.first == "storage", let count = f.count > 1 ? Int(f[1]) : nil { Task { await SiteDataBench.seedStorage(count, in: store) } }
            if f.first == "bench", f.count > 1, let settings = controller.settingsView {
                Task { await SiteDataBench.run(settings, to: f[1]) }
            } else if f.first == "pagebench", f.count > 1, let settings = controller.settingsView {
                Task { await SiteDataBench.runPage(settings, to: f[1]) }
            } else if f.first == "nearrows" {
                // sitedata nearrows on|off: Settings' long groups keep only the rows near the view in the window, or all.
                FormGroup.debugKeepsAll = f.count > 1 && f[1] == "off"
                controller.settingsView?.needsLayout = true
            } else if f.first != "seed", f.first != "storage" {
                controller.settingsView?.debugSiteData(arg)
            }
        // flags find <text> | all | top: Settings › Developer › Feature Flags in the tab in front. flagset <key> on|off|default,
        // flagsreset: a WebKit feature flag changed, or all of them back to WebKit's (#173).
        case "flags": controller.settingsView?.debugFlags(arg)
        case "flagset":
            let f = arg.split(separator: " ").map(String.init)
            if f.count == 2, let flag = FeatureFlags.flags?.first(where: { $0.key == f[0] }) {
                FeatureFlags.set(f[1] == "default" ? flag.defaultValue : f[1] == "on", for: flag)
            }
        case "flagsreset": FeatureFlags.reset()
        case "settingsstate":
            // settingsstate <path>: what the Settings this window shows (JSON).
            guard let state = controller.settingsView?.debugState,
                  let data = try? JSONSerialization.data(withJSONObject: state, options: [.prettyPrinted, .sortedKeys]) else { debugLog("settingsstate: no Settings in front"); break }
            try? data.write(to: URL(fileURLWithPath: arg))
        case "settingsprofile":
            // settingsprofile <name>: chooses a profile in the Settings this window shows, as its menu does.
            if let id = Library.shared.profiles.first(where: { $0.displayName == arg })?.id { controller.settingsView?.choose(profile: id) }
        case "savepasswords":
            // savepasswords on|off: the choice for the profile of the space in front, as Settings › Passwords makes it.
            PasswordCapture.setOffersToSave(arg == "on", in: controller.tabManager.profile)
        case "settingsbottom":
            if let root = controller.settingsView,
               // settingsbottom [column]: the page, or the column of sections (the narrower of the two).
               let scroll = root.subviews.compactMap({ $0 as? NSScrollView }).sorted(by: { $0.frame.width < $1.frame.width })[arg == "column" ? 0 : 1] as NSScrollView?,
               let document = scroll.documentView {
                document.scroll(NSPoint(x: 0, y: document.bounds.height - scroll.contentSize.height))
            }
        case "allowads": ContentBlocker.setAllowed(arg != "off", on: controller.tabManager.selectedTab?.url); controller.tabManager.selectedTab?.reload()
        case "adfilters":
            // adfilters update (downloads the lists now, whether or not they've expired), adfilters <path> (JSON: the
            // engine, its lists, and the site filters in the front tab's web view).
            let engine = AdEngine.shared
            if arg == "update" { engine.refresh(force: true); break }
            let status = engine.status
            let scripts = controller.selectedWebView?.configuration.userContentController.userScripts.filter(PageFilters.isOurs) ?? []
            let state: [String: Any] = [
                "generation": status.generation, "ready": status.ready, "filters": status.filters, "scriptlets": status.scriptlets,
                "builtInMs": Int(status.builtIn * 1000), "loadedInMs": Int(status.loadedIn * 1000),
                "checked": engine.listsChecked.map { ISO8601DateFormatter().string(from: $0) } ?? "", "error": status.lastError ?? "",
                "hosts": controller.selectedWebView.map { PageFilters.hosts(in: $0.configuration.userContentController).sorted() } ?? [],
                "tabScripts": scripts.count, "tabScriptBytes": scripts.reduce(0) { $0 + $1.source.utf8.count },
            ]
            if let data = try? JSONSerialization.data(withJSONObject: state, options: [.prettyPrinted, .sortedKeys]) { try? data.write(to: URL(fileURLWithPath: arg)) }
        case "userscripts":
            // userscripts <path>: each live tab's page scripts, how many and how big, the largest by their first
            // line (JSON). What a new page's process is sent as it starts, so it should stay the same as you browse.
            var rows: [[String: Any]] = []
            for window in WindowManager.shared.controllers {
                for tab in window.tabManager.allTabs {
                    guard let webView = tab.webView else { continue }
                    let userContent = webView.configuration.userContentController
                    let scripts = Array(userContent.userScripts)
                    let largest = scripts.sorted { $0.source.utf8.count > $1.source.utf8.count }.prefix(8).map {
                        "\($0.source.utf8.count) \($0.source.prefix(60).replacingOccurrences(of: "\n", with: " "))"
                    }
                    rows.append(["url": tab.url?.absoluteString ?? "", "controller": "\(ObjectIdentifier(userContent).hashValue)",
                                 "count": scripts.count, "bytes": scripts.reduce(0) { $0 + $1.source.utf8.count }, "largest": largest])
                }
            }
            if let data = try? JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted, .sortedKeys]) { try? data.write(to: URL(fileURLWithPath: arg)) }
        case "addext": controller.installExtension(arg)
        case "storeadd": WebStoreOffer.debugAdd()
        case "sheetcancel": ExtensionSheet.debugCancel()
        case "sheetconfirm": ExtensionSheet.debugConfirm()
        case "addextnow": Task { _ = await ExtensionStore.install(arg, in: controller.tabManager.profile) }
        case "rmext": ExtensionStore.uninstall(arg, from: controller.tabManager.profile)
        case "extupdate": Task { await ExtensionStore.updateIfNewer(arg) }
        case "extreinstall":
            // Removes and freshly installs an extension, as a new user would get it.
            if #available(macOS 15.4, *) {
                ExtensionStore.uninstall(arg, from: controller.tabManager.profile)
                Task { let r = await ExtensionStore.install(arg, in: controller.tabManager.profile); debugLog("extreinstall \(arg) \(r)") }
            }
        case "extclickpanel":
            // As if clicked in the site panel.
            if #available(macOS 15.4, *), SitePanel.shown != nil,
               let item = extensions(in: controller).actions(for: controller.tabManager.selectedTab).first(where: { $0.id == arg }) {
                extensions(in: controller).performAction(item, tab: controller.tabManager.selectedTab, in: controller)
            }
        case "extclick":
            // extclick <extension id>: clicks its button, as from the site panel.
            if #available(macOS 15.4, *), let item = extensions(in: controller).actions(for: controller.tabManager.selectedTab).first(where: { $0.id == arg }) {
                debugLog("extclick \(item.label) attention=\(item.attention != nil)")
                extensions(in: controller).performAction(item, tab: controller.tabManager.selectedTab, in: controller)
            } else { debugLog("extclick: no action for \(arg)") }
        case "loadunpacked": Task { _ = await ExtensionStore.loadUnpacked(URL(fileURLWithPath: arg, isDirectory: true), in: controller.tabManager.profile) }
        case "extaccess":
            // extaccess <id> <all|click|sites> [site,site]
            let f = arg.split(separator: " ").map(String.init)
            if f.count >= 2, let access = ExtensionInstalls.SiteAccess(rawValue: f[1]) {
                controller.tabManager.profile.installs.setSiteAccess(f[0], access, sites: f.count > 2 ? f[2].split(separator: ",").map(String.init) : nil)
            }
        case "extoffsite":
            // extoffsite <site> on|off
            let f = arg.split(separator: " ").map(String.init)
            if f.count == 2 { var sites = ExtensionStore.extensionsOffSites(in: controller.tabManager.profile); if f[1] == "on" { sites.insert(f[0]) } else { sites.remove(f[0]) }; ExtensionStore.setExtensionsOffSites(sites, in: controller.tabManager.profile) }
        case "extpopupstate":
            // extpopupstate <id> [script]: where its popup page is, even before WebKit asks to show it.
            if #available(macOS 15.4, *), let item = extensions(in: controller).actions(for: controller.tabManager.selectedTab).first(where: { $0.id == String(arg.prefix { $0 != " " }) }),
               let view = item.context.action(for: controller.tabManager.selectedTab)?.popupWebView {
                let script = arg.contains(" ") ? String(arg.drop { $0 != " " }.dropFirst()) : "document.readyState"
                debugLog("extpopupstate url=\(view.url?.absoluteString ?? "-") loading=\(view.isLoading) progress=\(view.estimatedProgress) size=\(view.frame.size)")
                view.evaluateJavaScript(script) { result, error in debugLog("extpopupstate => \(String(describing: result).prefix(1500)) \(error.map { String(describing: $0) } ?? "")") }
            } else { debugLog("extpopupstate: no popup page") }
        case "extpopup":
            if let item = extensions(in: controller).actions(for: controller.tabManager.selectedTab).first(where: { $0.id == arg }) {
                extensions(in: controller).performAction(item, tab: controller.tabManager.selectedTab, in: controller)
            }
        case "extapprove": Task { await ExtensionStore.approvePendingUpdate(arg) }
        case "extoff": controller.tabManager.profile.installs.setEnabled(arg, false)
        case "exton": controller.tabManager.profile.installs.setEnabled(arg, true)
        case "settingsid":
            // Settings is a tab now: its window is the browser window it's in.
            if let w = controller.window { try? "\(w.windowNumber)".write(toFile: arg, atomically: true, encoding: .utf8) }
        case "pagemove":
            let n = arg.split(separator: " ").compactMap { Double($0) }
            if n.count == 2, let window = controller.window, let webView = controller.selectedWebView,
               let e = NSEvent.mouseEvent(with: .mouseMoved, location: NSPoint(x: n[0], y: window.frame.height - n[1]), modifierFlags: [],
                                          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                                          eventNumber: 0, clickCount: 0, pressure: 0) {
                webView.mouseMoved(with: e)
            }
        case "closematching":
            // closematching <text>: closes this space's tabs whose title or address contains the text.
            let doomed = controller.tabManager.currentTabs.filter { $0.displayTitle.contains(arg) || ($0.url?.absoluteString.contains(arg) ?? false) }
            controller.tabManager.close(doomed)
        case "floaters":
            // floaters <path>: every window of Kavoom's that's up, and what keeps it on screen as you go to another
            // app or desktop: its level, collection behavior, whether it hides when Kavoom isn't in front (JSON).
            let behaviors: [(String, NSWindow.CollectionBehavior)] = [("canJoinAllSpaces", .canJoinAllSpaces), ("moveToActiveSpace", .moveToActiveSpace),
                                                                      ("stationary", .stationary), ("fullScreenAuxiliary", .fullScreenAuxiliary),
                                                                      ("ignoresCycle", .ignoresCycle), ("transient", .transient), ("managed", .managed)]
            let rows = NSApp.windows.filter(\.isVisible).map { window -> [String: Any] in
                ["class": "\(type(of: window))", "number": window.windowNumber, "level": window.level.rawValue, "frame": NSStringFromRect(window.frame),
                 "hidesOnDeactivate": window.hidesOnDeactivate, "canHide": window.canHide, "onActiveSpace": window.isOnActiveSpace,
                 "behavior": behaviors.filter { window.collectionBehavior.contains($0.1) }.map(\.0)]
            }
            let state: [String: Any] = ["active": NSApp.isActive, "windows": rows]
            if let data = try? JSONSerialization.data(withJSONObject: state, options: [.prettyPrinted, .sortedKeys]) { try? data.write(to: URL(fileURLWithPath: arg)) }
        case "pip":
            controller.selectedWebView?.callAsyncJavaScript("const v = [...document.querySelectorAll('video')].find(v => !v.paused); if (!v) return 'no video'; v.webkitSetPresentationMode('picture-in-picture'); await new Promise(r => setTimeout(r, 800)); return v.webkitPresentationMode;", arguments: [:], in: nil, in: .page) { result in
                debugLog("pip => \(result)")
            }
        case "undo":
            debugLog("undo \(controller.sidebarUndo.undoActionName) groups=\(controller.sidebarUndo.groupingLevel)")
            controller.sidebarUndo.undo()
            debugLog("after undo selected=\(controller.tabManager.selectedTab?.url?.absoluteString ?? "nil")")
        case "menutitles":
            // menutitles <path>: every item of the menu bar, indented under its menu, as the person reads them.
            var lines: [String] = []
            func list(_ menu: NSMenu, _ depth: Int) {
                for item in menu.items where !item.isSeparatorItem {
                    lines.append(String(repeating: "  ", count: depth) + item.title + (item.isHidden ? " (hidden)" : "") + (item.isAlternate ? " (alternate)" : ""))
                    if let sub = item.submenu { list(sub, depth + 1) }
                }
            }
            if let main = NSApp.mainMenu { list(main, 0) }
            try? lines.joined(separator: "\n").write(toFile: arg, atomically: true, encoding: .utf8)
        case "menuaudit":
            var lines: [String] = []
            func walk(_ menu: NSMenu, _ path: String) {
                for item in menu.items where !item.isSeparatorItem && !item.isHidden && !item.isAlternate {
                    let name = path + " > " + item.title
                    if let sub = item.submenu { walk(sub, name); continue }
                    guard let action = item.action else { lines.append("NO ACTION: \(name)"); continue }
                    var chain: [NSObject] = []
                    if let t = item.target as? NSObject { chain.append(t) }
                    if let w = controller.selectedWebView { chain.append(w) }
                    if let w = controller.window { chain.append(w) }
                    chain += [controller, NSApp, NSApp.delegate as! NSObject]
                    let target: Any? = chain.first { $0.responds(to: action) }
                    if target == nil { lines.append("NO TARGET: \(name) [\(action)]") }
                    else if let v = target as? NSMenuItemValidation, !v.validateMenuItem(item) { lines.append("disabled: \(name)") }
                }
            }
            if let main = NSApp.mainMenu { walk(main, "") }
            try? lines.joined(separator: "\n").write(toFile: arg, atomically: true, encoding: .utf8)
        case "audio":
            for tab in controller.tabManager.allTabs where !tab.isSuspended {
                let state: String
                if let w = tab.webView, w.responds(to: NSSelectorFromString("_isPlayingAudio")) { state = "\(w.value(forKey: "_isPlayingAudio") ?? "?")" } else { state = "n/a" }
                let muted = tab.webView.flatMap { $0.responds(to: NSSelectorFromString("_mediaMutedState")) ? $0.value(forKey: "_mediaMutedState") : nil }
                debugLog("audio \(tab.displayTitle.prefix(30)) playing=\(tab.isPlayingAudio) kvo=\(state) muted=\(tab.isMuted) webkitMuted=\(muted.map { "\($0)" } ?? "n/a")")
            }
        case "closeurl":
            for tab in controller.tabManager.allTabs where tab.url?.absoluteString.contains(arg) == true { controller.tabManager.close(tab) }
        case "controls":
            // Every clickable control in the window, with its center in window coordinates (top-left origin).
            var out = ""
            func walk(_ v: NSView) {
                if let iv = v as? InteractiveView, !iv.isHiddenOrHasHiddenAncestor, let window = controller.window {
                    let r = iv.convert(iv.bounds, to: nil)
                    let label = iv.accessibilityLabel() ?? iv.toolTip ?? ""
                    out += String(format: "%@\t%.0f\t%.0f\t%@\n", "\(type(of: iv))", r.midX, window.frame.height - r.midY, label)
                }
                v.subviews.forEach(walk)
            }
            if let root = controller.window?.contentView { walk(root) }
            try? out.write(toFile: arg, atomically: true, encoding: .utf8)
        case "seldrag", "seldragdirect":
            // seldrag x y toY seconds: presses at x,y (window points, top left) and drags straight down to toY,
            // then holds there, as selecting text past the page's bottom does: 60 drags a second, sent through the
            // window in this process (seldragdirect: straight to the web view, past everything of Kavoom's). Logs
            // each frame the web view and its card had along the way, then lets go.
            let n = arg.split(separator: " ").compactMap { Double($0) }
            guard n.count == 4, let window = controller.window else { break }
            let height = window.frame.height
            let direct = name == "seldragdirect"
            let send: @MainActor (NSEvent.EventType, Double) -> Void = { type, y in
                if let event = NSEvent.mouseEvent(with: type, location: NSPoint(x: n[0], y: height - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1) {
                    if direct, let webView = controller.selectedWebView {
                        switch type {
                        case .leftMouseDown: webView.mouseDown(with: event)
                        case .leftMouseUp: webView.mouseUp(with: event)
                        default: webView.mouseDragged(with: event)
                        }
                    } else {
                        window.sendEvent(event)
                    }
                }
            }
            BrowserWebView.takesFirstMouse = true
            send(.leftMouseDown, n[1])
            let start = Date()
            var frames: [String] = []
            dragTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { _ in
                MainActor.assumeIsolated {
                    let t = Date().timeIntervalSince(start)
                    let y = t < 0.4 ? n[1] + (n[2] - n[1]) * t / 0.4 : n[2]
                    if t > n[3] {
                        dragTimer?.invalidate()
                        send(.leftMouseUp, y)
                        BrowserWebView.takesFirstMouse = false
                        debugLog("seldrag frames " + Set(frames).sorted().joined(separator: " | "))
                        return
                    }
                    send(.leftMouseDragged, y)
                    if let webView = controller.selectedWebView {
                        frames.append("\(webView.frame) in \(webView.superview?.frame ?? .zero)")
                    }
                }
            }
        case "pagemoves": BrowserWebView.logsWindowMoves = arg == "on"
        case "tabpics":
            // tabpics <dir>: each tab's picture (what stands in for its page in a switch or a swipe) as a PNG there,
            // named after the tab, with its size in the debug log.
            for tab in controller.tabManager.allTabs {
                guard let image = tab.snapshot, let tiff = image.tiffRepresentation,
                      let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { continue }
                let name = tab.displayTitle.prefix(20).replacingOccurrences(of: "/", with: "-")
                try? png.write(to: URL(fileURLWithPath: arg).appendingPathComponent("\(name)-\(tab.id.uuidString.prefix(4)).png"))
                debugLog("tabpic \(name) \(Int(image.size.width))x\(Int(image.size.height))")
            }
        case "coverprobe":
            // coverprobe <x> <y> [first]: a pointer move at that window point (top left) handed to the page's tracking
            // areas as AppKit hands them (WebKit's own, and the page's watch for what covers it), then, a moment later,
            // what the page heard: its address (a test page writes the moves there) and how many of its elements are
            // hovered. first: the page is made first responder before.
            let f = arg.split(separator: " ").map(String.init)
            guard f.count >= 2, let x = Double(f[0]), let y = Double(f[1]), let window = controller.window,
                  let webView = controller.selectedWebView else { break }
            if f.contains("first") { window.makeFirstResponder(webView) }
            let point = NSPoint(x: x, y: window.frame.height - y)
            guard let event = NSEvent.mouseEvent(with: .mouseMoved, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0) else { break }
            let areas = webView.trackingAreas
            for area in areas where area.options.contains(.mouseMoved) { (area.owner as? NSResponder)?.mouseMoved(with: event) }
            let aside = webView.trackingAreas.count
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                webView.evaluateJavaScript("location.hash + ' hovered=' + document.querySelectorAll(':hover').length") { result, _ in
                    let owners = webView.trackingAreas.map { "\($0.owner.map { String(describing: type(of: $0)) } ?? "nil")[\($0.options.rawValue)]" }
                    debugLog("coverprobe \(x),\(y): areas \(areas.count)->\(aside) \(owners.joined(separator: " ")) first=\(window.firstResponder === webView) page \(result ?? "nil")")
                }
            }
        case "hit":
            let n = arg.split(separator: " ").compactMap { Double($0) }
            if n.count == 2, let window = controller.window, let frameView = window.contentView?.superview {
                let p = NSPoint(x: n[0], y: window.frame.height - n[1])
                let hit = frameView.hitTest(frameView.convert(p, from: nil))
                // The view and the ones holding it, up to the window's root.
                let chain = sequence(first: hit, next: { $0?.superview }).prefix(8).compactMap { $0.map { String(describing: type(of: $0)) } }
                debugLog("hit at \(n): \(chain.isEmpty ? "nil" : chain.joined(separator: " < ")) sidebar=\(controller.sidebar.debugListRole(of: hit))")
                // Who hears the page's pointer moves: its tracking areas' owners and options.
                if let webView = controller.selectedWebView {
                    let areas = webView.trackingAreas.map { "\($0.owner.map { String(describing: type(of: $0)) } ?? "nil")[\($0.options.rawValue)]" }
                    debugLog("page tracking areas: \(areas.joined(separator: ", "))")
                }
            }
        case "flash":
            func walk(_ v: NSView) { if let s = v as? NSScrollView { s.flashScrollers() }; v.subviews.forEach(walk) }
            if let root = controller.window?.contentView { walk(root) }
        case "shortcutsaudit":
            debugLog("custom shortcuts: " + Shortcuts.allItems.filter(Shortcuts.isCustom).map { "\($0.title)=\($0.keyEquivalent)" }.joined(separator: ", "))
        case "removespaceundo":
            if let space = Library.shared.spaces.first(where: { $0.name == arg }) { controller.removeSpaceWithUndo(space.id) }
        case "spacenames": debugLog("spaces " + Library.shared.spaces.map(\.name).joined(separator: ","))
        case "removespace":
            if let space = Library.shared.spaces.first(where: { $0.name == arg }) { Library.shared.removeSpace(space.id) }
        case "menutest":
            if let bookmark = Library.shared.allBookmarks.first?.0 {
                let menu = SidebarMenus.bookmarkMenu(for: bookmark, controller: controller)
                let index = menu.indexOfItem(withTitle: arg)
                debugLog("menutest \(arg) index=\(index) target=\(String(describing: menu.item(at: max(index,0))?.target))")
                if index >= 0 { menu.performActionForItem(at: index) }
                debugLog("pasteboard=\(NSPasteboard.general.string(forType: .string) ?? "nil")")
            } else { debugLog("menutest: no bookmarks") }
        case "sundo": _ = controller.handleUndoKey(redo: arg == "redo")
        case "movewindow":
            // movewindow x y: the key window's top-left corner, in screen points from the top-left of the main screen.
            let n = arg.split(separator: " ").compactMap { Double($0) }
            if n.count == 2, let window = controller.window, let screen = NSScreen.screens.first {
                window.setFrameTopLeftPoint(NSPoint(x: n[0], y: screen.frame.height - n[1]))
            }
        case "focus":
            // focus <n>: the nth window comes to the front, for commands that follow.
            let all = WindowManager.shared.controllers
            if let n = Int(arg), all.indices.contains(n) {
                all[n].window?.makeKeyAndOrderFront(nil)
                // With another app in front, the window can't take key: commands follow it all the same.
                WindowManager.shared.windowBecameKey(all[n])
            }
        case "responder":
            // responder: what has the keyboard in the debug log; for text being typed, the field it's typed into.
            let focus = controller.window?.firstResponder
            let field = (focus as? NSTextView).flatMap { $0.delegate as? NSView }
            let panel = field.flatMap { view in sequence(first: view, next: \.superview).first { $0 is SidebarPickerPanel } }
            debugLog("responder \(focus.map { "\(type(of: $0))" } ?? "nil") field=\(field.map { "\(type(of: $0))" } ?? "-") inIconGrid=\(field.flatMap { view in sequence(first: view, next: \.superview).first { $0 is IconGrid } } != nil) inPanel=\(panel != nil)")
        case "reducemotion": Tokens.Motion.debugReduceMotion = arg != "off"
        // contrast on|off|system: Increase Contrast's colors for this app alone, or the Mac's setting again.
        case "contrast":
            Tokens.Contrast.debugOverride = arg == "system" ? nil : arg != "off"
            Tokens.Contrast.redraw()
        case "dropdown":
            // dropdown <n>: opens the nth dropdown on the page (0 first), as a click would; "close" closes the open menu.
            if arg == "close" { MenuPanel.current?.close(); break }
            func all(_ v: NSView) -> [DropdownButton] { (v as? DropdownButton).map { [$0] } ?? v.subviews.flatMap(all) }
            if let root = controller.window?.contentView {
                let found = all(root).filter { !$0.isHiddenOrHasHiddenAncestor }
                if found.indices.contains(Int(arg) ?? 0) { found[Int(arg) ?? 0].openMenu() }
            }
        case "focusview":
            // focusview <Class>: keyboard focus on the first visible view of that class in any window (the wheel).
            InteractiveView.debugKeyboardAccess = true
            func views(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(views) }
            for window in NSApp.windows {
                if let root = window.contentView?.superview,
                   let found = views(root).first(where: { "\(type(of: $0))" == arg && !$0.isHiddenOrHasHiddenAncestor }) {
                    debugLog("focusview \(arg): \(window.makeFirstResponder(found))")
                    break
                }
            }
        case "keyfocus":
            // keyfocus <n>: keyboard focus on the nth drawn control in the window, as Tab with Full Keyboard Access gives it.
            InteractiveView.debugKeyboardAccess = true
            func all(_ v: NSView) -> [InteractiveView] { ((v as? InteractiveView).map { [$0] } ?? []) + v.subviews.flatMap(all) }
            if let root = controller.window?.contentView {
                // keyfocus <n> [Class]: the nth of that kind of control, or of any kind.
                let f = arg.split(separator: " ").map(String.init)
                let found = all(root).filter { !$0.isHiddenOrHasHiddenAncestor && $0.onClick != nil && (f.count < 2 || "\(type(of: $0))" == f[1]) }
                let n = Int(f.first ?? "") ?? 0
                if found.indices.contains(n) {
                    let ok = controller.window?.makeFirstResponder(found[n]) ?? false
                    debugLog("keyfocus \(type(of: found[n])): \(ok) '\(found[n].accessibilityLabel() ?? "")' \(found[n].convert(found[n].bounds, to: nil))")
                }
            }
        case "keyloop":
            // keyloop: logs the key view loop from the first responder (Full Keyboard Access).
            InteractiveView.debugKeyboardAccess = true
            guard let window = controller.window else { break }
            window.recalculateKeyViewLoop()
            var stop = (window.firstResponder as? NSView) ?? window.contentView
            var seen: [ObjectIdentifier] = []
            for i in 0..<60 {
                guard let next = InteractiveView.movingWithTab({ stop?.nextValidKeyView }), !seen.contains(ObjectIdentifier(next)) else { break }
                seen.append(ObjectIdentifier(next))
                debugLog("keyloop \(i) \(type(of: next)) '\(next.accessibilityLabel() ?? "")' \(next.convert(next.bounds, to: nil)) hidden=\(next.isHiddenOrHasHiddenAncestor) alpha=\(next.alphaValue)")
                stop = next
            }
        case "unload":
            // unload <title or host>: unloads a pinned page or favorite.
            if let id = (Library.shared.spaces.flatMap(\.bookmarks) + Library.shared.favorites).first(where: { $0.title == arg || $0.url.host() == arg })?.id,
               let tab = controller.tabManager.bookmarkTab(for: id) { controller.tabManager.close(tab) }
        case "renamepin":
            // renamepin <old>|<new>
            let names = arg.components(separatedBy: "|")
            if names.count == 2, let id = Library.shared.spaces.flatMap(\.bookmarks).first(where: { $0.title == names[0] })?.id {
                controller.listRenameBookmark(id, to: names[1])
            }
        case "settingsrows":
            // settingsrows <path>: Settings' space rows, as layout writes the sidebar's.
            func rows(_ v: NSView) -> [SpaceSettingsRow] { (v as? SpaceSettingsRow).map { [$0] } ?? v.subviews.flatMap(rows) }
            if let root = controller.settingsView, let window = controller.window {
                let json = rows(root).map { row -> [String: Any] in
                    let r = row.convert(row.bounds, to: nil).flippedIn(window)
                    return ["name": "space:" + (Library.shared.space(row.spaceID)?.name ?? ""), "x": r.minX, "y": r.minY, "w": r.width, "h": r.height]
                }
                if let data = try? JSONSerialization.data(withJSONObject: json) { try? data.write(to: URL(fileURLWithPath: arg)) }
            }
        case "openfav":
            // openfav <title>: opens that favorite, whichever profile's, as choosing it in the command bar would.
            if let favorite = Library.shared.favorites.first(where: { $0.title == arg }) { controller.tabManager.openBookmark(favorite) }
        case "favorite":
            if let tab = controller.tabManager.selectedTab { controller.tabManager.favoriteTab(tab) }
        case "pinsel":
            // pinsel [n]: the tab you're on dropped among the pinned tabs at place n (none: the end), as a drag there
            // does, undoably; a split's or tile group's row pins all its pages (#203).
            if let tab = controller.tabManager.selectedTab { controller.listBookmark(tab, at: Int(arg) ?? Int.max, in: controller.tabManager.currentSpaceID) }
        case "favsel":
            // favsel [n]: the tab you're on dropped on the favorites at tile n (none: the end), undoably.
            if let tab = controller.tabManager.selectedTab { controller.favoriteWithUndo(tab, at: Int(arg)) }
        case "unpinnamed":
            // unpinnamed <title>: that pinned page (or favorite) dropped among the tabs at the top, undoably.
            if let id = (Library.shared.spaces.flatMap(\.bookmarks) + Library.shared.favorites).first(where: { $0.title.contains(arg) })?.id {
                if Library.shared.isFavorite(id) { controller.unfavoriteWithUndo(id, to: 0) } else { controller.listUnbookmark(id, to: 0) }
            }
        case "openpinnamed":
            // openpinnamed <title>: that pinned page or favorite opened, as a click on it does.
            if let mark = (Library.shared.spaces.flatMap(\.bookmarks) + Library.shared.favorites).first(where: { $0.title.contains(arg) }) {
                controller.tabManager.openBookmark(mark)
            }
        case "folderpinnamed":
            // folderpinnamed <title>: that pinned page (with its split or group) into the space's first folder, undoably.
            if let id = Library.shared.bookmarks(in: controller.tabManager.currentSpaceID).first(where: { $0.title.contains(arg) })?.id,
               let folder = Library.shared.folders(in: controller.tabManager.currentSpaceID).first {
                controller.listSetFolder(of: id, to: folder.id)
            }
            let space = controller.tabManager.currentSpaceID
            debugLog("pinstate folders=\(Library.shared.folders(in: space).map { "\($0.name) \($0.bookmarkIDs.compactMap { Library.shared.bookmark($0)?.title })" }) list=\(Library.shared.bookmarks(in: space).map(\.title))")
        case "dropdowns":
            // dropdowns [choose <n> <option>]: each pop-up menu in the window (Settings' among them), its choices with
            // the chosen one marked, in the log; with choose, the n-th's option is picked as a click on it would.
            var found: [DropdownButton] = []
            func collect(_ view: NSView) {
                if let dropdown = view as? DropdownButton { found.append(dropdown) }
                view.subviews.forEach(collect)
            }
            if let content = controller.window?.contentView { collect(content) }
            let words = arg.split(separator: " ").compactMap { Int($0) }
            if arg.hasPrefix("choose"), words.count == 2, found.indices.contains(words[0]),
               found[words[0]].options.indices.contains(words[1]) {
                let dropdown = found[words[0]]
                dropdown.selectedIndex = words[1]
                dropdown.onSelect?(words[1])
            }
            for (index, dropdown) in found.enumerated() {
                let choices = dropdown.options.enumerated().map { $0.offset == dropdown.selectedIndex ? "[\($0.element.title)]" : $0.element.title }
                debugLog("dropdown \(index): \(choices.joined(separator: " | "))")
            }
        case "capture":
            // capture <path>: this window as it shows on screen, web pages and all, by its own window number (so never
            // another app's or another copy's window), as a PNG.
            guard let number = controller.window?.windowNumber else { break }
            let shot = Process()
            shot.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            shot.arguments = ["-x", "-o", "-l", "\(number)", arg]
            try? shot.run()
        case "capturewelcome":
            // capturewelcome <path>: the welcome window as it shows on screen, as `capture` does a browser window.
            guard let number = WelcomeWindowController.shared?.window?.windowNumber else { debugLog("capturewelcome: no welcome"); break }
            let shot = Process()
            shot.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            shot.arguments = ["-x", "-o", "-l", "\(number)", arg]
            try? shot.run()
        case "pinstate":
            // pinstate: the pinned splits and favorite splits, with their pages' names and places, in the debug log.
            func names(_ split: PinnedSplit) -> String {
                split.ids.map { Library.shared.bookmark($0)?.title.prefix(12).description ?? "?" }.joined(separator: "|") + " regions=\(split.regions?.map(\.rawValue) ?? [])"
            }
            let pinned = Library.shared.pinnedSplits(in: controller.tabManager.currentSpaceID).map(names)
            let favorites = Library.shared.favoriteSplits.map(names)
            let splits = controller.tabManager.splits.map { pair in pair.ids.compactMap { controller.tabManager.tab(with: $0)?.displayTitle.prefix(12).description }.joined(separator: "|") + " \(pair.shape.regions.map(\.rawValue))" }
            debugLog("pinstate pinned=\(pinned) favorites=\(favorites) onscreen=\(splits) tabs=\(controller.tabManager.currentTabs.map { $0.displayTitle.prefix(12) })")
        case "themefx":
            // themefx on|off: AppKit's own effect view under the content, at the window's root.
            for case let view as NSVisualEffectView in controller.window?.contentView?.superview?.subviews ?? [] { view.isHidden = arg == "off" }
        case "upscale":
            // upscale on|off|stats|js <body>: Settings › Tabs › Upscale videos, what the page's upscaler is drawing, or a
            // function body run in its world (logged).
            if arg == "on" || arg == "off" { VideoUpscale.isOn = arg == "on"; break }
            let body = arg.hasPrefix("js ") ? String(arg.dropFirst(3)) : "return JSON.stringify(window.__mnUpscale?.stats() ?? null)"
            controller.selectedWebView?.runOwnScript(body, asFunction: true, world: VideoUpscale.world) { result in
                debugLog("upscale stats => \((try? result.get()).map { "\($0 ?? "nil")" } ?? "failed")")
            }
        case "meaning":
            // meaning status | scores <query> | search <query>: the model's state and pages read; every page's best score
            // for a query, the closest first (no gates); or what the command bar would find.
            let profile = controller.tabManager.profile.id
            let f = arg.split(separator: " ", maxSplits: 1).map(String.init)
            switch f.first {
            case "status":
                debugLog("meaning status => model \(MeaningSearch.model) pages \(MeaningSearch.index(of: profile).pageCount()) pace \(MeaningWorker.pace())")
            case "on", "off":
                // meaning on|off: the setting, as its switch sets it.
                MeaningSearch.isOn = f[0] == "on"
            case "scores" where f.count == 2:
                let index = MeaningSearch.index(of: profile)
                Task {
                    guard let vector = await MeaningWorker.shared.embed(query: f[1]) else { debugLog("meaning scores => no model"); return }
                    var open = MeaningIndex.Gates()
                    open.minimum = -1
                    open.spread = 2
                    open.aboveTypical = -2
                    open.smallMinimum = -1
                    let found = await Task.detached { index.search(vector, limit: 15, gates: open) }.value
                    debugLog("meaning scores \(f[1]) => " + found.map { "\(String(format: "%.3f", $0.score)) \($0.url)" }.joined(separator: " | "))
                }
            case "search" where f.count == 2:
                Task {
                    let started = Date()
                    let found = await MeaningSearch.search(f[1], profile: profile)
                    let ms = Int(Date().timeIntervalSince(started) * 1000)
                    debugLog("meaning search \(f[1]) (\(ms) ms) => " + found.map(\.absoluteString).joined(separator: " | "))
                }
            case "forget" where f.count == 2:
                // meaning forget <url>: takes one page out of History, as its menu does.
                if let url = URL(string: f[1]) { _ = controller.tabManager.profile.history.remove([url]) }
            default: break
            }
        case "holdhistory":
            // holdhistory back|forward: what holding Back or Forward down opens.
            let back = arg != "forward"
            _ = (back ? controller.sidebar.backButton : controller.sidebar.forwardButton).onHold?()
        case "rightmenu":
            // rightmenu <index>: chooses that item of Back's right-click menu.
            if let menu = BrowserWindowController.historyMenu(of: controller.selectedWebView, back: true), let index = Int(arg) {
                menu.performActionForItem(at: index)
            }
        case "menupick":
            // menupick <index>: highlights that item of the open Kavoom menu and chooses it, as Return does.
            guard let menu = MenuPanel.current, let index = Int(arg) else { break }
            menu.highlightItem(index)
            if let enter = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                            characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36) {
                _ = menu.handleKey(enter)
            }
        case "pullshow": (controller.selectedWebView as? BrowserWebView)?.pullToRefresh.debugShow(CGFloat(Double(arg) ?? 0))
        case "pullstep":
            // pullstep <points> | off: the fingers held that far past the front page's top, as a pull shows it (armed,
            // with its last tick and a tap, from PullMark.reach); off lets go there, reloading if armed.
            (controller.selectedWebView as? BrowserWebView)?.pullToRefresh.debugPull(Double(arg).map { CGFloat($0) })
        case "haptic":
            // haptic <id>: keeps that waveform for the app's taps from now on, and plays it in 2 s (a finger on the pad).
            if let id = Int32(arg) { Haptics.actuation = id }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { MainActor.assumeIsolated { Haptics.pageGesture() } }
        case "drawsbg":
            // drawsbg <path> [on]: whether the page draws its own background (an opaque web view), set on when asked.
            let f = arg.split(separator: " ").map(String.init)
            guard let path = f.first, let webView = controller.selectedWebView else { break }
            if f.count > 1 { webView.setValue(f[1] == "on", forKey: "drawsBackground") }
            var opaque: [String] = []
            var stack = [webView.layer].compactMap { $0 }
            while let l = stack.popLast(), opaque.count < 40 {
                if l.isOpaque || l.contentsAreFlipped() == false && l.backgroundColor?.alpha == 1 { opaque.append("\(l.name ?? String(describing: type(of: l))) opaque=\(l.isOpaque) bg=\(l.backgroundColor?.alpha ?? -1) \(Int(l.bounds.width))x\(Int(l.bounds.height))") }
                stack.append(contentsOf: l.sublayers ?? [])
            }
            let info = "drawsBackground=\(webView.value(forKey: "drawsBackground") ?? "?") windowOpaque=\(webView.window?.isOpaque ?? false)\n" + opaque.joined(separator: "\n")
            try? info.write(toFile: path, atomically: true, encoding: .utf8)
        case "viewcount":
            // viewcount: how many views and layers the window holds now (hidden ones too), the classes with the most,
            // and the process's memory footprint: run between batches of switches to see whether anything piles up.
            guard let frame = controller.window?.contentView?.superview else { break }
            var views = 0, classes: [String: Int] = [:]
            var stack: [NSView] = [frame]
            while let view = stack.popLast() {
                views += 1
                classes[String(describing: type(of: view)), default: 0] += 1
                stack += view.subviews
            }
            var layers = 0
            var layerStack: [CALayer] = frame.layer.map { [$0] } ?? []
            while let layer = layerStack.popLast() { layers += 1; layerStack += layer.sublayers ?? [] }
            var info = task_vm_info_data_t()
            var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
            _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
            let top = classes.sorted { $0.value > $1.value }.prefix(12).map { "\($0.key)=\($0.value)" }.joined(separator: " ")
            debugLog(String(format: "viewcount views=%d layers=%d footprint=%.0fMB ", views, layers, Double(info.phys_footprint) / 1_048_576) + top)
        case "inkflip":
            // inkflip bar|window: the top bar's ink (or the whole window's appearance) turned to the other mode and
            // committed at once, logged with how long the main thread took; run twice to turn it back.
            guard let window = controller.window else { break }
            let view: NSView = arg == "window" ? (window.contentView?.superview ?? window.contentView!) : controller.root.topBar
            let dark = (arg == "window" ? window.effectiveAppearance : view.effectiveAppearance).isDark
            let start = CACurrentMediaTime()
            if arg == "same" {
                // The window's own look set or cleared, the look on screen staying the same (the Mac's).
                let name = NSApp.effectiveAppearance.isDark ? NSAppearance.Name.darkAqua : .aqua
                window.appearance = window.appearance == nil ? NSAppearance(named: name) : nil
            } else if arg == "window" { window.appearance = NSAppearance(named: dark ? .aqua : .darkAqua) } else { view.appearance = NSAppearance(named: dark ? .aqua : .darkAqua) }
            window.displayIfNeeded()
            CATransaction.flush()
            debugLog(String(format: "inkflip %@ to %@: %.1f ms", arg, dark ? "light" : "dark", (CACurrentMediaTime() - start) * 1000))
        case "warmahead": BrowserWindowController.debugNoWarm = arg == "off"
        case "cardfx": controller.root.paneCards.forEach { $0.debugEffects(arg) }
        case "pagecorner":
            PageCardView.attachedRadiusOverride = Double(arg).map { CGFloat($0) }; controller.root.paneCards.forEach { $0.needsLayout = true }
        case "spacedepth":
            // spacedepth <0-1>: the current space's shade, the window's mode following it.
            if let depth = Double(arg) { Library.shared.setBrightness(depth, for: controller.tabManager.currentSpaceID) }
        case "spacecolor":
            // spacecolor <sky|sage|sand|...>: the current space takes that curated color, following light and dark.
            if let color = SpaceColor(rawValue: arg), var look = Library.shared.space(controller.tabManager.currentSpaceID) {
                SpaceLook.curated(color).apply(to: &look)
                Library.shared.setLook(look)
            }
        case "spacepreset":
            // spacepreset <index>: the current space takes that preset from the editor's row.
            if let i = Int(arg), SpaceLook.presets.indices.contains(i), var look = Library.shared.space(controller.tabManager.currentSpaceID) {
                SpaceLook.presets[i].apply(to: &look)
                Library.shared.setLook(look)
            }
        case "panelglass":
            // panelglass <wash 0-1> [tint 0-1]: how thick the space's panel color lies over a panel's glass, and tints it.
            let f = arg.split(separator: " ").compactMap { Double($0) }
            if let wash = f.first { FloatingPanelView.glassWash = CGFloat(wash) }
            if f.count > 1 { FloatingPanelView.glassTint = CGFloat(f[1]) }
            Brand.themeChanged.send()
        case "windowmaterial":
            // windowmaterial <glass|sidebar|underWindow|window|hud|fullScreen|menu|popover|headerView|sheet>: what blurs the desktop behind the frame.
            let materials: [String: NSVisualEffectView.Material] = ["sidebar": .sidebar, "underWindow": .underWindowBackground, "window": .windowBackground,
                                                                     "hud": .hudWindow, "fullScreen": .fullScreenUI, "menu": .menu, "popover": .popover,
                                                                     "headerView": .headerView, "sheet": .sheet, "underPage": .underPageBackground]
            SpaceFrameView.frost = materials[arg]
            NotificationCenter.default.post(name: PowerSaving.changed, object: nil)
        case "pageglass":
            // pageglass <0-1>: how much of Kavoom's own page covers the window's glass behind it.
            if let alpha = Double(arg) { EmptyPage.glassAlpha = CGFloat(alpha) }
            NotificationCenter.default.post(name: PowerSaving.changed, object: nil)
        case "windowglass":
            // windowglass <see-through 0-1> [dulling 0-1]: the window's own glass for spaces that haven't chosen.
            let f = arg.split(separator: " ").compactMap { Double($0) }
            if let amount = f.first { SpaceInfo.windowGlass = amount }
            if f.count > 1 { SpaceInfo.windowGlassDulling = f[1] }
            NotificationCenter.default.post(name: PowerSaving.changed, object: nil)
        case "spacelook":
            // spacelook <hue 0-360> <second hue or -> <see-through 0-1> [clear]: the current space's color, gradient and glass.
            let f = arg.split(separator: " ").map(String.init)
            guard f.count >= 3, var look = Library.shared.space(controller.tabManager.currentSpaceID) else { break }
            look.clearGlass = f.count > 3 && f[3] == "frosted" ? false : nil
            look.hue = Double(f[0]).map { $0 / 360 }
            look.intensity = look.hue == nil ? nil : 0.6
            look.hue2 = Double(f[1]).map { $0 / 360 }
            look.intensity2 = look.hue2 == nil ? nil : 0.6
            look.translucency = Double(f[2])
            Library.shared.setLook(look)
        case "spacetint":
            // spacetint <0-1> | default: the current space's Tint.
            guard var look = Library.shared.space(controller.tabManager.currentSpaceID) else { break }
            look.glassTint = Double(arg)
            Library.shared.setLook(look)
        case "spaceclear":
            // spaceclear <0-1> [frosted]: the current space's See-through and its Glass.
            guard var look = Library.shared.space(controller.tabManager.currentSpaceID) else { break }
            let f = arg.split(separator: " ").map(String.init)
            look.translucency = f.first.flatMap(Double.init)
            look.clearGlass = f.count > 1 && f[1] == "frosted" ? false : nil
            Library.shared.setLook(look)
        case "addfav", "addpin":
            // addfav <url> <title>, addpin <url> <title>: a favorite or a pinned page, without loading its page.
            let f = arg.split(separator: " ", maxSplits: 1).map(String.init)
            guard let url = f.first.flatMap(URL.init(string:)) else { break }
            let title = f.count > 1 ? f[1] : url.host() ?? ""
            if name == "addfav" { _ = Library.shared.addFavorite(url: url, title: title, in: controller.tabManager.profile.id) }
            else { _ = Library.shared.addBookmark(url: url, title: title, to: controller.tabManager.currentSpaceID) }
        case "unfavorite":
            // unfavorite <title>: back to a tab, in whichever window holds its page.
            if let favorite = Library.shared.favorites.first(where: { $0.title == arg }) {
                let owner = WindowManager.shared.controllers.first { $0.tabManager.bookmarkTab(for: favorite.id) != nil } ?? controller
                owner.tabManager.unbookmark(favorite.id, toIndex: 0)
            }
        case "save": WindowManager.shared.saveNow(synchronously: true)
        default: break
        }
    }

    /// The extensions a command means: those of the profile of the tab you're on.
    @available(macOS 15.4, *)
    private static func extensions(in controller: BrowserWindowController) -> ExtensionHost {
        controller.tabManager.selectedTab?.extensionHost ?? controller.tabManager.profile.extensions
    }

    /// Whether this is a copy set up for scripted checks: its own data folder and a test vault. The verbs that
    /// confirm for you, or delete, work only there: never on the data and passwords you use.
    private static var isTestCopy: Bool {
        ProcessInfo.processInfo.environment["KAVOOM_DATA_DIR"] != nil && PasswordStore.isTestVault
    }

    /// `motionlog`: samples the panels, sheets and scrims each frame; one line per view: ms, view, opacity, transform
    /// scale and offset, hit-testable.
    static func logMotion(in root: NSView, for milliseconds: Double, to path: String) {
        let start = CACurrentMediaTime()
        var lines: [String] = []
        func watched(_ view: NSView) -> [NSView] {
            let mine = view is FloatingPanelView || view is ScrimView || view is ConfirmSheet || view is FormSheet
                || view is PageDialogSheet || view is WhatsNewSheet || view is TabPreviewView || view is EmptySpaceMark
            return (mine ? [view] : []) + view.subviews.flatMap(watched)
        }
        func shownOpacity(_ view: NSView) -> Float {
            var opacity: Float = 1
            var current: NSView? = view
            while let v = current, v !== root {
                let layer = v.layer?.presentation() ?? v.layer
                opacity *= (layer?.opacity ?? 1) * (v.isHidden ? 0 : 1)
                current = v.superview
            }
            return opacity
        }
        motionTimer?.invalidate()
        let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { _ in
            MainActor.assumeIsolated {
                let ms = (CACurrentMediaTime() - start) * 1000
                // Not committed to the render server yet.
                for view in watched(root) where view.layer?.presentation() != nil {
                    let t = (view.layer?.presentation() ?? view.layer)?.transform ?? CATransform3DIdentity
                    let window = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
                    let hit = root.window?.contentView?.superview?.hitTest(root.window?.contentView?.superview?.convert(window, from: nil) ?? .zero)
                    let reaches = hit.map { $0 === view || $0.isDescendant(of: view) } ?? false
                    lines.append(String(format: "%7.1f %@ opacity=%.3f scale=%.4f dx=%.1f dy=%.1f clicks=%d", ms, String(describing: type(of: view)),
                                        shownOpacity(view), t.m11, t.m41, t.m42, reaches ? 1 : 0))
                }
                guard ms >= milliseconds else { return }
                motionTimer?.invalidate()
                motionTimer = nil
                try? lines.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
            }
        }
        motionTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }
    private static var motionTimer: Timer?
    /// `aichat framelog`'s.
    private static var chatFrameTimer: Timer?
    private static var chatMeter: DeskMeter?
    private static var switchLogTimer: Timer?
    private static var listFXTimer: Timer?
    private static var coverLogTimer: Timer?
    private static var titleLogTimer: Timer?

    @available(macOS 15.4, *)
    static func extensionTest(_ id: String, page: URL, in controller: BrowserWindowController) async {
        var report: [String: Any] = ["id": id]
        let had = controller.tabManager.profile.installs.state(id) != nil
        let started = Date()
        if !had { report["install"] = String(describing: await ExtensionStore.install(id, in: controller.tabManager.profile)).prefix(160) }
        report["installSeconds"] = Int(Date().timeIntervalSince(started))
        for _ in 0..<60 {
            if extensions(in: controller).contexts.contains(where: { $0.uniqueIdentifier == id }) { break }
            try? await Task.sleep(for: .milliseconds(250))
        }
        let context = extensions(in: controller).contexts.first { $0.uniqueIdentifier == id }
        report["loaded"] = context != nil
        report["name"] = context?.webExtension.displayName ?? ""
        let tabsBefore = controller.tabManager.currentTabs.count
        controller.tabManager.newTab(url: page)
        try? await Task.sleep(for: .seconds(9))
        let tab = controller.tabManager.selectedTab
        if let pid = tab?.webView?.value(forKey: "_webProcessIdentifier") as? Int32 {
            let a = cpuTime(pid)
            try? await Task.sleep(for: .seconds(4))
            report["pageCPU"] = Int((cpuTime(pid) - a) / 4 * 100)
        }
        let item = extensions(in: controller).actions(for: tab).first { $0.id == id }
        report["button"] = item != nil
        report["badge"] = item?.badge ?? ""
        report["needsAttention"] = item?.attention != nil
        if let item {
            extensions(in: controller).lastAction = nil
            let tabs = controller.tabManager.currentTabs.count
            extensions(in: controller).performAction(item, tab: tab, in: controller)
            try? await Task.sleep(for: .seconds(3))
            let popup = extensions(in: controller).lastAction?.popupWebView
            report["popup"] = popup != nil
            if let popup {
                let text = try? await popup.evaluateJavaScript("(document.body && document.body.innerText || '').trim().length")
                report["popupTextLength"] = (text as? Int) ?? 0
            }
            report["openedTab"] = controller.tabManager.currentTabs.count > tabs
            extensions(in: controller).lastAction?.popupPopover?.close()
        }
        debugLog("exttest " + ((try? String(data: JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]), encoding: .utf8)) ?? "?"))
        while controller.tabManager.currentTabs.count > tabsBefore, let last = controller.tabManager.selectedTab { controller.tabManager.close(last) }
        if !had { ExtensionStore.uninstall(id, from: controller.tabManager.profile) }
    }

    static func cpuTime(_ pid: Int32) -> Double { ProcessCPU.seconds(pid) }

    /// A made-up year of browsing, for timing History with a big one: sittings of pages on a few thousand sites, titles
    /// in English and Chinese, and an icon for every other site. Only into a test copy's own data.
    static func seedHistory(_ count: Int) {
        guard ProcessInfo.processInfo.environment["KAVOOM_DATA_DIR"] != nil else { debugLog("seedhistory refused: not a test copy"); return }
        var rng = SystemRandomNumberGenerator()
        let words = ["swift", "release", "notes", "guide", "design", "kitchen", "travel", "shanghai", "weather", "github", "issue",
                     "pull", "request", "video", "music", "review", "price", "laptop", "garden", "recipe", "news", "market",
                     "python", "docs", "api", "school", "map", "train", "flight", "hotel", "photo", "camera", "game", "chess",
                     "上海", "天气", "新闻", "视频", "音乐", "美食", "旅行", "地图", "学习", "编程", "文档", "电影", "游戏", "购物"]
        let tlds = ["com", "org", "net", "io", "cn", "dev", "co.uk"]
        let hosts = (0..<2500).map { i in
            (i % 3 == 0 ? "www." : "") + words[i % words.count].unicodeScalars.filter(\.isASCII).map(String.init).joined()
                + "\(i)" + "." + tlds[i % tlds.count]
        }
        let icon = NSImage(size: NSSize(width: 32, height: 32), flipped: false) { rect in
            NSColor.systemOrange.setFill(); NSBezierPath(ovalIn: rect).fill(); return true
        }
        if let tiff = icon.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            for host in hosts.enumerated() where host.offset % 2 == 0 {
                let site = host.element.hasPrefix("www.") ? String(host.element.dropFirst(4)) : host.element
                try? png.write(to: Paths.favicons.appendingPathComponent(site + ".png"))
            }
        }
        var entries: [(URL, String, Int, Date)] = []
        var time = Date().addingTimeInterval(-60)
        while entries.count < count {
            // A sitting of a few dozen pages, a handful of sites in turn, then a break.
            let sitting = Int.random(in: 10...80, using: &rng)
            var host = hosts[Int.random(in: 0..<hosts.count, using: &rng)]
            for _ in 0..<sitting {
                if Int.random(in: 0..<4, using: &rng) == 0 { host = hosts[Int.random(in: 0..<hosts.count, using: &rng)] }
                let title = (0..<Int.random(in: 2...6, using: &rng)).map { _ in words.randomElement(using: &rng)! }.joined(separator: " ")
                let path = title.unicodeScalars.filter(\.isASCII).map(String.init).joined().replacingOccurrences(of: " ", with: "-")
                guard let url = URL(string: "https://\(host)/\(path)/\(entries.count)") else { continue }
                entries.append((url, title.capitalized, Int.random(in: 1...20, using: &rng), time))
                time.addTimeInterval(-Double.random(in: 10...300, using: &rng))
            }
            time.addTimeInterval(-Double.random(in: 3600...30000, using: &rng))
        }
        Profiles.shared.default.history.importVisits(entries)
        debugLog("seedhistory => \(entries.count) visits back to \(time)")
    }

    /// A made-up bookmarks tree as a big Chrome import brings it, for timing the sidebar's folders: `count` pages in
    /// about 150 folders, up to eight deep, one of them holding 400 pages of its own, all shut but the outermost. Only into a test copy's own data.
    static func seedFolders(_ count: Int, in controller: BrowserWindowController) {
        guard ProcessInfo.processInfo.environment["KAVOOM_DATA_DIR"] != nil else { debugLog("seedfolders refused: not a test copy"); return }
        let names = ["Spring", "Boot", "Config", "Profiles", "Notes", "Guides", "Docs", "Tools", "Archive", "Old", "设计", "学习"]
        var paths: [[String]] = []
        func grow(_ path: [String], branches: Int) {
            paths.append(path)
            guard path.count < 8 else { return }
            for b in 0..<branches { grow(path + [names[(path.count + b) % names.count] + (b == 0 ? "" : " \(b + 1)")], branches: path.count < 2 ? 2 : 1) }
        }
        let root = "资料文档"
        for top in ["Java", "Web", "正则表达式"] { grow([root, top], branches: 2) }
        paths += [[root, "Linux"], [root, "Linux", "Docker"], [root, "Linux", "vpn"], [root, "镜像"]]
        for i in 1...10 { grow(["收藏 \(i)"], branches: 2) }
        // The big one: a folder of 400 pages, opened and shut while timing.
        let big = [root, "镜像"]
        let hosts = (0..<300).map { "site\($0)." + ($0 % 2 == 0 ? "com" : "test") }
        let icon = NSImage(size: NSSize(width: 32, height: 32), flipped: false) { rect in
            NSColor.systemTeal.setFill(); NSBezierPath(ovalIn: rect).fill(); return true
        }
        if let tiff = icon.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            for host in hosts where host.hasSuffix(".com") { try? png.write(to: Paths.favicons.appendingPathComponent(host + ".png")) }
        }
        var pages: [(url: URL, title: String)] = [], folders: [[String]] = []
        for i in 0..<count {
            let path = i < 400 ? big : paths[i % paths.count]
            guard let url = URL(string: "https://\(hosts[i % hosts.count])/page/\(i)") else { continue }
            pages.append((url, "\(path.last ?? "") page \(i)"))
            folders.append(path)
        }
        let space = Library.shared.addSpace(name: "Seeded")
        _ = Library.shared.appendBookmarks(pages, to: space.id, folders: folders)
        // Shut but the outermost, as you'd keep a big tree, so each one can be opened while timing.
        Library.shared.together {
            for folder in Library.shared.folders(in: space.id) where folder.name != root { Library.shared.setFolderOpen(folder.id, false) }
        }
        controller.tabManager.switchToSpace(space.id)
        debugLog("seedfolders => \(pages.count) pages in \(Library.shared.folders(in: space.id).count) folders, deepest \(Library.shared.folders(in: space.id).map { Library.shared.depth(ofFolder: $0.id) }.max() ?? 0)")
    }

    /// Whether the window server would start moving the window on a press at this point (window coordinates), read
    /// from the drag region AppKit last gave it; nil where that can't be read (it's AppKit's own, unpublished). The
    /// region comes as rows from the bottom up, each 32-bit: its y, its length in words, then the x where each run
    /// the window moves from starts and ends; a row holds until the next one.
    static func windowServerMoves(_ window: NSWindow, at point: NSPoint) -> Bool? {
        let selector = NSSelectorFromString("_lastDragRegionData")
        guard window.responds(to: selector), let data = window.perform(selector)?.takeUnretainedValue() as? Data,
              data.count >= 8, data.count % 4 == 0 else { return nil }
        let words = data.withUnsafeBytes { Array($0.bindMemory(to: Int32.self)) }
        var runs: [Int32] = []
        var i = 2
        while i + 1 < words.count {
            let y = words[i], length = Int(words[i + 1])
            guard length >= 2, i + length <= words.count else { return nil }
            if CGFloat(y) > point.y { break }
            runs = Array(words[(i + 2)..<(i + length)])
            i += length
        }
        return stride(from: 0, to: runs.count - 1, by: 2).contains { CGFloat(runs[$0]) <= point.x && point.x < CGFloat(runs[$0 + 1]) }
    }
    #endif
}

#if DEBUG
extension NSRect {
    /// From window coordinates (bottom left) to the top-left ones the debug commands use.
    func flippedIn(_ window: NSWindow) -> NSRect {
        NSRect(x: minX, y: window.frame.height - maxY, width: width, height: height)
    }
}
#endif

#if DEBUG
/// For `keyprobe`: NSApp answers as if `window` were key and main, so the menu bar validates and sends its shortcuts
/// as it does in front, while the test copy stays behind the app you're using.
@MainActor
enum DebugKeyWindow {
    nonisolated(unsafe) static var window: NSWindow?
    private static var swapped = false
    static var savedClipboard: [[NSPasteboard.PasteboardType: Data]] = []

    static func pretend(_ window: NSWindow?) {
        if !swapped {
            swapped = true
            for (original, stand) in [("keyWindow", "zz_keyWindow"), ("mainWindow", "zz_mainWindow")] {
                if let a = class_getInstanceMethod(NSApplication.self, NSSelectorFromString(original)),
                   let b = class_getInstanceMethod(NSApplication.self, NSSelectorFromString(stand)) {
                    method_exchangeImplementations(a, b)
                }
            }
        }
        self.window = window
    }
}

extension NSApplication {
    // After the exchange, these names call AppKit's own.
    @objc func zz_keyWindow() -> NSWindow? { DebugKeyWindow.window ?? zz_keyWindow() }
    @objc func zz_mainWindow() -> NSWindow? { DebugKeyWindow.window ?? zz_mainWindow() }
}
#endif

#if DEBUG
/// Debug only: `lightswatch` logs traffic light positions at each Core Animation commit and every AppKit move with its
/// caller, so a one-frame jump shows.
@MainActor
enum TrafficLightWatch {
    private static var observer: CFRunLoopObserver?
    private static var lines: [String] = []
    private static var last = ""
    private static var commits = 0
    private static var start = Date()

    static var isWatching: Bool { observer != nil }

    /// AppKit moved a button, before it's put back.
    static func moved(_ view: NSView, in window: NSWindow) {
        guard isWatching else { return }
        let stack = Thread.callStackReturnAddresses.dropFirst(5).prefix(32).map { address -> String in
            var info = Dl_info()
            guard dladdr(UnsafeRawPointer(bitPattern: address.uintValue), &info) != 0, let name = info.dli_sname else { return "?" }
            return String(cString: name)
        }.joined(separator: " < ")
        lines.append(String(format: "%.4f moved %@ to %@ by %@", Date().timeIntervalSince(start),
                            String(describing: type(of: view)), NSStringFromRect(view.convert(view.bounds, to: nil)), stack))
    }

    static func start(seconds: Double, path: String, window: NSWindow) {
        stop(path: nil)
        lines = []; last = ""; commits = 0; start = Date()
        watched = window
        // Reads the lights as each Core Animation commit goes out, via a commit handler set on every run loop pass.
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.allActivities.rawValue, true, 0) { _, _ in
            MainActor.assumeIsolated { askForCommit() }
        }
        self.observer = observer
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { MainActor.assumeIsolated { stop(path: path) } }
    }

    private static weak var watched: NSWindow?
    private static var asked = false

    /// `+[CATransaction addCommitHandler:forPhase:]` (private; phase 1 is just before the commit).
    private static func askForCommit() {
        guard observer != nil, !asked else { return }
        let selector = NSSelectorFromString("addCommitHandler:forPhase:")
        guard let method = class_getClassMethod(CATransaction.self, selector) else { return }
        typealias Add = @convention(c) (AnyClass, Selector, AnyObject, Int32) -> Void
        let add = unsafeBitCast(method_getImplementation(method), to: Add.self)
        let handler: @convention(block) () -> Void = {
            guard Thread.isMainThread else { return }
            MainActor.assumeIsolated {
                asked = false
                guard let window = watched else { return }
                commits += 1
                let state = describe(window)
                if state != last {
                    lines.append(String(format: "%.4f commit %d %@", Date().timeIntervalSince(start), commits, state))
                    last = state
                }
            }
        }
        asked = true
        add(CATransaction.self, selector, unsafeBitCast(handler, to: AnyObject.self), 1)
    }

    private static func stop(path: String?) {
        if let observer { CFRunLoopObserverInvalidate(observer) }
        observer = nil
        guard let path else { return }
        lines.append("commits \(commits)")
        try? lines.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
    }

    private static func describe(_ window: NSWindow) -> String {
        let buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap { window.standardWindowButton($0) }
        let frames = buttons.map { b -> String in
            let r = b.convert(b.bounds, to: nil)
            return "\(Int(r.minX)),\(Int(r.minY))\(b.isHidden ? "h" : "")"
        }
        let container = buttons.first?.superview?.superview?.frame ?? .zero
        let titlebar = buttons.first?.superview?.frame ?? .zero
        return "lights=\(frames.joined(separator: " ")) container=\(NSStringFromRect(container)) titlebar=\(NSStringFromRect(titlebar))"
    }
}
#endif

#if DEBUG
/// slidebench <path> [toggles]: hides and shows the sidebar that many times (6 by default), sampling the page card's
/// frame on every display frame; writes per-slide stats (JSON): how long it moved, how often its frame changed, the
/// longest wait between changes and the biggest jump.
@MainActor
enum SlideBench {
    private final class Sampler: NSObject {
        var samples: [(t: CFTimeInterval, x: CGFloat, w: CGFloat)] = []
        weak var card: NSView?
        @objc func fire(_ link: CADisplayLink) {
            guard let card else { return }
            samples.append((link.timestamp, card.frame.minX, card.frame.width))
        }
    }

    static func run(_ arg: String, in controller: BrowserWindowController) {
        let f = arg.split(separator: " ").map(String.init)
        guard let path = f.first else { return }
        let toggles = f.count > 1 ? Int(f[1]) ?? 6 : 6
        let root = controller.root
        let sampler = Sampler()
        sampler.card = root.card
        let link = root.displayLink(target: sampler, selector: #selector(Sampler.fire(_:)))
        link.add(to: .main, forMode: .common)
        var slides: [[String: Any]] = []
        func slide(_ n: Int) {
            guard n < toggles else {
                link.invalidate()
                let all = slides
                let data = try? JSONSerialization.data(withJSONObject: ["slides": all, "page": controller.selectedTab?.url?.absoluteString ?? "-",
                                                                       "screenFPS": root.window?.screen?.maximumFramesPerSecond ?? 0],
                                                       options: [.prettyPrinted, .sortedKeys])
                try? data?.write(to: URL(fileURLWithPath: path))
                return
            }
            sampler.samples = []
            let start = CACurrentMediaTime()
            let hiding = root.sidebarVisible
            controller.toggleBrowserSidebar(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                let s = sampler.samples.filter { $0.t >= start }
                var changes: [(t: CFTimeInterval, x: CGFloat, w: CGFloat)] = []
                for (i, sample) in s.enumerated() where i == 0 || sample.x != s[i - 1].x || sample.w != s[i - 1].w { changes.append(sample) }
                let moving = changes.dropFirst()
                let first = moving.first?.t ?? start, last = moving.last?.t ?? start
                var gaps: [Double] = [], jumps: [Double] = []
                for (a, b) in zip(changes.dropFirst(), changes.dropFirst(2)) {
                    gaps.append((b.t - a.t) * 1000)
                    jumps.append(Double(max(abs(b.x - a.x), abs(b.w - a.w))))
                }
                let frames = zip(s, s.dropFirst()).map { ($1.t - $0.t) * 1000 }
                slides.append(["direction": hiding ? "hide" : "show", "startDelayMs": (first - start) * 1000,
                               "movingMs": (last - first) * 1000, "frameChanges": moving.count,
                               "maxGapMs": gaps.max() ?? 0, "meanGapMs": gaps.isEmpty ? 0 : gaps.reduce(0, +) / Double(gaps.count),
                               "maxJumpPt": jumps.max() ?? 0, "displayTicks": s.count,
                               "droppedTicks": frames.filter { $0 > 1000 / 120 * 1.5 }.count])
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { slide(n + 1) }
            }
        }
        slide(0)
    }
}

/// motionlog <path> [seconds]: every 1/240 s, where each layer with a glide or slide running is drawn (its presentation),
/// a turning chevron's angle and an opening or folding row's height, one JSON line per sample, so a move's curve and
/// any jump as it's turned can be read off.
@MainActor
enum MotionLog {
    private final class Sampler: NSObject {
        var lines: [String] = []
        weak var root: CALayer?
        let start = CACurrentMediaTime()
        @objc func tick() {
            guard let root else { return }
            visit(root)
        }
        private func visit(_ layer: CALayer) {
            if let keys = layer.animationKeys(), let key = keys.first(where: { $0 == "glide" || $0 == "slide" }), let shown = layer.presentation() {
                let x = shown.position.x + shown.transform.m41, y = shown.position.y + shown.transform.m42
                record(layer, key, x, y)
            }
            // A chevron turning (its angle, in degrees, as x) and a row's height opening or folding (as y).
            if layer.animation(forKey: "turn") != nil, let shown = layer.presentation()?.transform {
                record(layer, "turn", atan2(shown.m12, shown.m11) * 180 / .pi, 0)
            }
            if let mask = layer.mask, mask.animation(forKey: "reveal") != nil, let shown = mask.presentation() {
                record(layer, "reveal", 0, shown.bounds.height)
            }
            layer.sublayers?.forEach(visit)
        }
        private func record(_ layer: CALayer, _ key: String, _ x: CGFloat, _ y: CGFloat) {
            lines.append(String(format: "{\"t\":%.5f,\"id\":%lu,\"k\":\"%@\",\"x\":%.2f,\"y\":%.2f}",
                                CACurrentMediaTime() - start, UInt(bitPattern: ObjectIdentifier(layer).hashValue), key, x, y))
        }
    }

    static func run(_ arg: String, in controller: BrowserWindowController) {
        let f = arg.split(separator: " ").map(String.init)
        guard let path = f.first, let root = controller.window?.contentView?.superview?.layer ?? controller.window?.contentView?.layer else { return }
        let seconds = f.count > 1 ? Double(f[1]) ?? 2 : 2
        let sampler = Sampler()
        sampler.root = root
        let timer = Timer(timeInterval: 1.0 / 240, target: sampler, selector: #selector(Sampler.tick), userInfo: nil, repeats: true)
        RunLoop.main.add(timer, forMode: .common)
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            timer.invalidate()
            try? sampler.lines.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
        }
    }
}

/// scrollbench <path> [seconds] [js|wheel] [points per frame]: scrolls the front page and writes frame gaps (JSON), in
/// the page (animation frames) and on the main thread (display link). `js` uses `scrollBy`; `wheel` sends synthetic
/// trackpad events to the web view only.
@MainActor
enum ScrollBench {
    private final class Ticker: NSObject {
        var last: CFTimeInterval = 0
        var gaps: [Double] = []
        var tick: ((CADisplayLink) -> Void)?
        /// WebKit's page layers; counts display frames where any moved.
        weak var root: CALayer?
        var previous: [ObjectIdentifier: CGFloat] = [:]
        var movedTicks = 0
        var ticks = 0
        @objc func fire(_ link: CADisplayLink) {
            if last > 0 { gaps.append((link.timestamp - last) * 1000) }
            last = link.timestamp
            if let root {
                var now: [ObjectIdentifier: CGFloat] = [:]
                var stack = [root]
                while let layer = stack.popLast(), now.count < 4000 {
                    let shown = layer.presentation() ?? layer
                    now[ObjectIdentifier(layer)] = shown.bounds.origin.y + shown.position.y * 3
                    stack.append(contentsOf: layer.sublayers ?? [])
                }
                if !previous.isEmpty {
                    ticks += 1
                    if now.contains(where: { key, value in previous[key].map { abs($0 - value) > 0.01 } ?? false }) { movedTicks += 1 }
                }
                previous = now
            }
            tick?(link)
        }
    }

    static func stats(_ gaps: [Double], frame: Double) -> [String: Any] {
        guard !gaps.isEmpty else { return ["count": 0] }
        let sorted = gaps.sorted()
        func pct(_ p: Double) -> Double { sorted[min(sorted.count - 1, Int(Double(sorted.count) * p))] }
        let dropped = gaps.reduce(0) { $0 + max(0, Int(($1 / frame).rounded()) - 1) }
        return ["count": gaps.count, "p50": pct(0.5), "p95": pct(0.95), "p99": pct(0.99), "max": sorted.last!,
                "mean": gaps.reduce(0, +) / Double(gaps.count), "dropped": dropped, "over1.5frames": gaps.filter { $0 > frame * 1.5 }.count]
    }

    static func run(_ arg: String, in controller: BrowserWindowController) {
        let f = arg.split(separator: " ").map(String.init)
        guard let path = f.first else { return }
        let seconds = f.count > 1 ? Double(f[1]) ?? 5 : 5
        let mode = f.count > 2 ? f[2] : "js"
        let step = f.count > 3 ? Double(f[3]) ?? 12 : 12
        guard let webView = controller.selectedWebView, let window = webView.window else {
            try? "no page".write(toFile: path, atomically: true, encoding: .utf8); return
        }
        let screenFPS = window.screen?.maximumFramesPerSecond ?? 0
        let ticker = Ticker()
        var direction = 1.0
        var sent = 0
        if mode == "wheel" {
            let center = NSPoint(x: webView.bounds.midX, y: webView.bounds.midY)
            let inWindow = webView.convert(center, to: nil)
            let onScreen = window.convertPoint(toScreen: inWindow)
            let flippedY = (NSScreen.screens.first?.frame.height ?? 0) - onScreen.y
            var phaseStart = CACurrentMediaTime()
            var began = false
            ticker.tick = { link in
                let now = link.timestamp
                // Alternates direction every 1.5 s.
                if now - phaseStart > 1.5 { phaseStart = now; direction = -direction; began = false
                    if let end = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: 0, wheel3: 0) {
                        end.setIntegerValueField(.scrollWheelEventScrollPhase, value: 4)
                        end.location = CGPoint(x: onScreen.x, y: flippedY)
                        if let e = NSEvent(cgEvent: end) { webView.scrollWheel(with: e) }
                    }
                }
                let dy = Int32(-direction * step)
                guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: dy, wheel2: 0, wheel3: 0) else { return }
                cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
                cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: began ? 2 : 1)
                cg.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: Int64(dy))
                cg.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: Double(dy))
                cg.location = CGPoint(x: onScreen.x, y: flippedY)
                cg.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(window.windowNumber))
                cg.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(window.windowNumber))
                began = true
                if let event = NSEvent(cgEvent: cg) { webView.scrollWheel(with: event); sent += 1 }
            }
        }
        ticker.root = webView.layer
        let link = webView.displayLink(target: ticker, selector: #selector(Ticker.fire(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        let pageScript = """
        const scrolls = mode === 'js';
        const gaps = []; let last = 0, dir = 1, y0 = scrollY, moved = 0;
        const end = performance.now() + seconds * 1000;
        await new Promise((done) => {
          const frame = (t) => {
            if (last) gaps.push(t - last);
            last = t;
            if (scrolls) {
              const max = document.scrollingElement.scrollHeight - innerHeight;
              if (scrollY >= max - 1) dir = -1; else if (scrollY <= 0) dir = 1;
              window.scrollBy(0, dir * step);
            }
            moved += Math.abs(scrollY - y0); y0 = scrollY;
            if (t < end) requestAnimationFrame(frame); else done();
          };
          requestAnimationFrame(frame);
        });
        return JSON.stringify({ gaps, moved, height: document.scrollingElement.scrollHeight, visibility: document.visibilityState });
        """
        Task {
            var result: [String: Any] = ["mode": mode, "seconds": seconds, "screenFPS": screenFPS, "step": step,
                                         "occluded": !window.occlusionState.contains(.visible), "key": window.isKeyWindow]
            do {
                let value = try await webView.callAsyncJavaScript(pageScript, arguments: ["mode": mode, "seconds": seconds, "step": step],
                                                                  in: nil, contentWorld: .defaultClient)
                if let text = value as? String, let data = text.data(using: .utf8),
                   let page = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    let gaps = page["gaps"] as? [Double] ?? []
                    result["page"] = stats(gaps, frame: 1000 / Double(max(screenFPS, 60)))
                    result["pageMoved"] = page["moved"]
                    result["pageHeight"] = page["height"]
                    result["visibility"] = page["visibility"]
                }
            } catch { result["error"] = "\(error)" }
            link.invalidate()
            result["mainThread"] = stats(ticker.gaps, frame: 1000 / Double(max(screenFPS, 60)))
            result["wheelEvents"] = sent
            result["layerMovedTicks"] = ticker.movedTicks
            result["layerTicks"] = ticker.ticks
            if let data = try? JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: URL(fileURLWithPath: path))
            }
        }
    }
}
/// Each display frame, how far WebKit's scrolled layer has moved (the page's scroll position as the UI process shows
/// it), for `seconds`; then JSON to `path`. The layer is the one whose bounds origin moves most in the first ticks
/// of motion; after that only it is read, so the probe itself costs next to nothing.
final class ScrollProbe: NSObject {
    private let root: CALayer
    private let path: String
    private let seconds: Double
    private var link: CADisplayLink?
    private var start: CFTimeInterval = 0
    private var candidates: [(CALayer, CGFloat)] = []
    private var travel: [ObjectIdentifier: CGFloat] = [:]
    private var tracked: CALayer?
    private var lastY: CGFloat?
    private var samples: [[Double]] = []
    private var scanTicks = 0
    private var lastTimestamp: CFTimeInterval = 0
    private var tickGaps: [Double] = []
    private var movers: [String] = []

    init(root: CALayer, path: String, seconds: Double) {
        self.root = root; self.path = path; self.seconds = seconds
    }

    func start(in view: NSView) {
        let link = view.displayLink(target: self, selector: #selector(tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 120, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
        start = CACurrentMediaTime()
        snapshot()
    }

    private func allLayers() -> [CALayer] {
        var out: [CALayer] = [], stack = [root]
        while let l = stack.popLast(), out.count < 6000 { out.append(l); stack.append(contentsOf: l.sublayers ?? []) }
        return out
    }

    private static func offset(_ l: CALayer) -> CGFloat { l.bounds.origin.y - l.position.y }
    private func snapshot() { candidates = allLayers().map { ($0, Self.offset($0)) } }

    @objc private func tick(_ link: CADisplayLink) {
        if lastTimestamp > 0 { tickGaps.append((link.timestamp - lastTimestamp) * 1000) }
        lastTimestamp = link.timestamp
        let now = CACurrentMediaTime()
        if tracked == nil {
            // Until something scrolls, find what moves.
            for (layer, y) in candidates {
                let d = abs(Self.offset(layer) - y)
                if d > 0 { travel[ObjectIdentifier(layer), default: 0] += d }
            }
            if !travel.isEmpty { scanTicks += 1 }
            // The frame's own scrolled contents when it moved; else whatever moved most.
            let named = travel.first { key, _ in candidates.first(where: { ObjectIdentifier($0.0) == key })?.0.name?.contains("frame scrolled contents") == true }
            if scanTicks >= 6, let best = named ?? travel.max(by: { $0.value < $1.value }),
               let layer = candidates.first(where: { ObjectIdentifier($0.0) == best.key })?.0 {
                tracked = layer
                movers = travel.sorted { $0.value > $1.value }.prefix(10).compactMap { key, value in
                    candidates.first(where: { ObjectIdentifier($0.0) == key }).map { "\(value) \($0.0.name ?? String(describing: type(of: $0.0)))" }
                }
            }
            snapshot()
        }
        if let tracked {
            let y = Self.offset(tracked)
            samples.append([((link.timestamp - start) * 1000 * 10).rounded() / 10, Double(y - (lastY ?? y))])
            lastY = y
        }
        if now - start > seconds { finish() }
    }

    private func finish() {
        link?.invalidate(); link = nil
        let result: [String: Any] = ["samples": samples, "tickGaps": tickGaps.map { ($0 * 10).rounded() / 10 },
                                     "movers": movers, "tracked": tracked.map { String(describing: type(of: $0)) + " " + ($0.name ?? "") } ?? "none"]
        if let data = try? JSONSerialization.data(withJSONObject: result) { FileManager.default.createFile(atPath: path, contents: data) }
        ScrollProbe.running = nil
    }

    static var running: ScrollProbe?
}

#endif

#if DEBUG
/// KVO on WebKit's sampled colors, to see when and how they change while a page scrolls (`topcolorwatch`).
final class ColorWatch: NSObject {
    private weak var webView: WKWebView?
    private let keys = ["_sampledPageTopColor", "_sampledTopFixedPositionContentColor"]
    private let start = CACurrentMediaTime()
    init(webView: WKWebView) {
        self.webView = webView
        super.init()
        for key in keys { webView.addObserver(self, forKeyPath: key, options: [.initial, .new], context: nil) }
    }
    func stop() {
        guard let webView else { return }
        for key in keys { webView.removeObserver(self, forKeyPath: key) }
        self.webView = nil
    }
    nonisolated override func observeValue(forKeyPath keyPath: String?, of object: Any?, change: [NSKeyValueChangeKey: Any]?, context: UnsafeMutableRawPointer?) {
        let new = change?[.newKey] as? NSColor
        MainActor.assumeIsolated {
            let color = new.map(DarkPages.hex) ?? "nil"
            debugLog(String(format: "topcolorwatch +%.3f %@ = %@", CACurrentMediaTime() - start, keyPath ?? "?", color))
        }
    }
}
#endif

#if DEBUG
/// `scrollrun`: a list scrolled at a steady speed by a display link, to count the frames row making costs.
@MainActor
final class ListScrollRun: NSObject {
    private static var current: ListScrollRun?
    private weak var clip: NSClipView?
    private weak var list: NSView?
    private let speed: Double
    private var link: CADisplayLink?
    private var last: CFTimeInterval?
    private var direction = 1.0
    private var gaps: [Double] = []
    /// Steps that came to rows with no view (what the pointer would see as blank), and how little was ever made ahead of
    /// the screen's edge: a real scroll goes on without the main thread, over what's made.
    private var blank = 0
    private var least = CGFloat.infinity

    private init(clip: NSClipView, list: NSView, speed: Double) {
        self.clip = clip
        self.list = list
        self.speed = speed
    }

    static func start(clip: NSClipView, list: NSView, speed: Double) {
        current?.link?.invalidate()
        let run = ListScrollRun(clip: clip, list: list, speed: speed)
        current = run
        clip.scroll(to: .zero)
        clip.enclosingScrollView?.reflectScrolledClipView(clip)
        SidebarListView.debugRowsMade = 0
        SidebarListView.debugFillTime = 0
        let link = clip.displayLink(target: run, selector: #selector(tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 120, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        run.link = link
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard let clip, let list else { link.invalidate(); return }
        let now = link.timestamp
        defer { last = now }
        guard let last else { return }
        let dt = now - last
        gaps.append(dt)
        let bottom = max(0, list.frame.height - clip.bounds.height)
        var y = clip.bounds.origin.y + direction * speed * dt
        if y >= bottom { y = bottom; direction = -1 }
        if y <= 0, direction < 0 { y = 0; finish(link) }
        if let list = list as? SidebarListView {
            let ahead = list.debugMadeAhead(from: y, height: clip.bounds.height, down: direction > 0)
            if ahead < 0 { blank += 1 }
            least = min(least, ahead)
        }
        clip.scroll(to: NSPoint(x: 0, y: y))
        clip.enclosingScrollView?.reflectScrolledClipView(clip)
    }

    private func finish(_ link: CADisplayLink) {
        link.invalidate()
        let frame = 1.0 / 120
        let late = gaps.filter { $0 > frame * 1.5 }
        let missed = late.reduce(0) { $0 + Int(($1 / frame).rounded()) - 1 }
        debugLog(String(format: "scrollrun %.0f pt/s: %d frames, %d late, %d missed, worst %.1f ms; %d rows made, fillNear %.1f ms, blank %d, least ahead %.0f pt",
                        speed, gaps.count, late.count, missed, (gaps.max() ?? 0) * 1000, SidebarListView.debugRowsMade,
                        SidebarListView.debugFillTime * 1000, blank, Double(least)))
        Self.current = nil
    }
}
#endif

#if DEBUG
/// `sidebarload`: a busy browser made up, a steady stream of changes to the tabs of the space on show.
@MainActor
final class SidebarLoad {
    static var current: SidebarLoad?
    private var timers: [Timer] = []
    private var turn = 0
    private var made: Tab?

    static func start(_ controller: BrowserWindowController, tabs: Double, structure: Double, address: Double, churn: Double) {
        let load = SidebarLoad()
        current = load
        let manager = controller.tabManager
        load.every(tabs) { [weak manager, weak load] in
            guard let manager, let load else { return }
            let all = manager.tabs(in: manager.currentSpaceID)
            guard !all.isEmpty else { return }
            load.turn += 1
            let tab = all[load.turn % all.count]
            switch load.turn / all.count % 4 {
            case 0: tab.customTitle = "Busy page \(load.turn)"
            case 1: tab.changed.send(.loading)
            case 2: tab.changed.send(.favicon)
            default: tab.changed.send(.audio)
            }
        }
        load.every(structure) { [weak manager] in manager?.structureChanged() }
        load.every(churn) { [weak manager, weak load] in
            guard let manager, let load else { return }
            if let tab = load.made { load.made = nil; manager.close(tab); return }
            let tab = Tab(url: URL(string: "https://site2.com/new"), title: "New arrival", spaceID: manager.currentSpaceID)
            load.made = tab
            // Never picked, so never loaded.
            manager.together {
                manager.adopt([tab], in: manager.currentSpaceID)
                manager.move(tab, to: 0, in: manager.currentSpaceID)
            }
        }
        load.every(address) { [weak manager] in manager?.selectedTab?.changed.send(.url) }
    }

    private func every(_ rate: Double, _ work: @escaping @MainActor () -> Void) {
        guard rate > 0 else { return }
        let timer = Timer(timeInterval: 1 / rate, repeats: true) { _ in MainActor.assumeIsolated { work() } }
        RunLoop.main.add(timer, forMode: .common)
        timers.append(timer)
    }

    func stop() { timers.forEach { $0.invalidate() }; Self.current = nil }
}
#endif
