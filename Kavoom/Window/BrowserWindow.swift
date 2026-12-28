import AppKit
import WebKit

/// A window with no title bar and no toolbar. The traffic lights live in the sidebar's top row.
final class BrowserWindow: NSWindow {
    /// Where the traffic lights should sit, in the content's points from the window's top left (top-left of the close
    /// button), or nil to hide them. As everything that measures for them, the content's points: with the content
    /// drawn at another interface size (`InterfaceScale`), the window has more or fewer of its own.
    var trafficLightOrigin: NSPoint? { didSet { layoutTrafficLights() } }
    /// The smallest the window gets, in its content's points: its `minSize` grows and shrinks with the interface size,
    /// so there's always room for the same sidebar and page.
    var contentPointsMinSize = Tokens.Metric.windowMinSize { didSet { interfaceScaleChanged() } }
    /// Intercepts events before the web view sees them (Control+Tab, the back and forward mouse buttons).
    var eventInterceptor: ((NSEvent) -> Bool)?
    /// For Select All after a sidebar click (#302).
    weak var sidebar: SidebarView?
    /// The last click was in the sidebar with no typing since: Select All selects its tabs, as in Arc and Finder
    /// (#302).
    private(set) var sidebarHasTheClick = false

    init(contentRect: NSRect) {
        super.init(contentRect: contentRect,
                   styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                   backing: .buffered, defer: false)
        if let space = NSWindow.pagesColorSpace { colorSpace = space }
        titlebarAppearsTransparent = true
        titleVisibility = .hidden
        isMovableByWindowBackground = true
        tabbingMode = .disallowed
        isReleasedWhenClosed = false
        collectionBehavior.insert(.fullScreenPrimary)
        minSize = contentPointsMinSize
        animationBehavior = .documentWindow
        titlebarSeparatorStyle = .none
        // Rows and buttons come and go; Tab (with Full Keyboard Access) follows whatever is on screen now.
        autorecalculatesKeyViewLoop = true
        // AppKit resets the buttons on every title bar layout; move them back.
        TrafficLightKeeper.install(in: self) { [weak self] in self?.layoutTrafficLights() }
        // The accent color (Graphite greys the buttons) isn't in the picture's key: a change draws it again.
        NotificationCenter.default.addObserver(self, selector: #selector(systemColorsChanged), name: NSColor.systemColorsDidChangeNotification, object: nil)
        // Opened behind another app, it never was the main window to stop being it (`watchCoverSoon`).
        NotificationCenter.default.addObserver(self, selector: #selector(occlusionChanged), name: NSWindow.didChangeOcclusionStateNotification, object: self)
        for name in [NSWindow.didResizeNotification, NSWindow.didMoveNotification, NSWindow.didChangeScreenNotification,
                     NSWindow.didExitFullScreenNotification, NSWindow.didDeminiaturizeNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(cornersChanged), name: name, object: self)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(cornersChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        for name in [NSWindow.willEnterFullScreenNotification, NSWindow.willMiniaturizeNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(leaveCornersOpen), name: name, object: self)
        }
        // Another desktop can have another picture.
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(backCornersSoon), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        // Opened where it was left, filling the screen, it neither moves nor changes size.
        cornersChanged()
    }

    @objc private func systemColorsChanged() { lightsPicture = nil }

    // MARK: Covered by another window

    /// Whether another window hides all of this one but its corners. macOS counts the window as seen then: under a
    /// window of the same size (two zoomed windows, one over the other) it shows through the round corners of the one
    /// above, and everything in it, a page's animations first, went on being drawn for no one, on every frame of the
    /// screen. Asked of `CoverProbe`, only while the window isn't the main one.
    private var isCovered = false {
        didSet {
            guard isCovered != oldValue else { return }
            // WebKit and Kavoom's own glass and motion hear it as any change of what's seen, and read `occlusionState`.
            NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: self)
        }
    }
    private var coverProbe: CoverProbe?
    private var coverWork: DispatchWorkItem?

    override var occlusionState: NSWindow.OcclusionState {
        isCovered ? super.occlusionState.subtracting(.visible) : super.occlusionState
    }

    override func becomeMain() {
        super.becomeMain()
        stopWatchingCover()
        backCornersSoon()
    }

    override func resignMain() {
        super.resignMain()
        watchCoverSoon()
    }

    override func close() {
        stopWatchingCover()
        leaveCornersOpen()
        super.close()
    }

    @objc private func occlusionChanged() {
        if coverProbe == nil { watchCoverSoon() }
        // Opened behind another app, it's on screen only now.
        if cornerBacking == nil, cornerWork == nil { backCornersSoon() }
    }

    /// A moment after another window came forward, so going back and forth between apps sets nothing up.
    private func watchCoverSoon() {
        coverWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.coverProbe == nil, !self.isMainWindow, self.isVisible, self.occlusionState.contains(.visible),
                      !self.styleMask.contains(.fullScreen) else { return }
                self.coverProbe = CoverProbe(over: self) { [weak self] in self?.isCovered = $0 }
            }
        }
        coverWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }

    private func stopWatchingCover() {
        coverWork?.cancel()
        coverProbe?.remove()
        coverProbe = nil
        isCovered = false
    }

    // MARK: Filling the screen

    /// The desktop picture under the round corners while the window fills its screen: each has the piece of it that lies
    /// there, whatever windows are in between.
    ///
    /// They showed through otherwise, each with the thin black line macOS draws round a dark window: that of one whose corners
    /// are less round (a terminal) ran beside this one's own, a second outline. And for the sake of those corners macOS drew the windows
    /// underneath anew on every frame of anything moving in this one: not the corners, all that lies between what's seen of a
    /// window, the whole screen. Under a see-through window that blurs what's behind it that was most of what a 5K screen's
    /// GPU can do in a frame, spent on a blur no one sees, and a swipe between spaces, a page scrolling or a video missed
    /// frames for want of the rest.
    ///
    /// Where the picture can't be told (`DesktopPicture`), the bottom two are closed with black, and only the strip at the top
    /// is left to draw. On a dark desktop there's nothing to see of it; on a light one the screen ends in round corners.
    private var cornerBacking: CornerBacking?
    private var cornerWork: DispatchWorkItem?

    /// Whether a window at `frame` leaves nothing of its screen open but the menu bar's strip and its own corners. With
    /// anything more showing (the Dock, a gap round the window) what's underneath is drawn whole either way.
    static func fills(_ frame: NSRect, screen: NSRect, visible: NSRect) -> Bool {
        frame.minX <= screen.minX + 1 && frame.maxX >= screen.maxX - 1 && frame.minY <= screen.minY + 1 && frame.maxY >= visible.maxY - 1
    }

    #if DEBUG
    /// Debug (`corners on|off|auto`), and tests: as if it filled its screen, or not.
    var debugFills: Bool? { didSet { cornersChanged() } }
    var debugBacking: [NSWindow] { cornerBacking?.shown ?? [] }
    /// Debug: as the main window, with nothing asked of what covers it (`CoverProbe`).
    func debugAsMain() { stopWatchingCover() }
    #endif

    private var fillsScreen: Bool {
        #if DEBUG
        if let debugFills { return debugFills }
        #endif
        guard let screen else { return false }
        return Self.fills(frame, screen: screen.frame, visible: screen.visibleFrame)
    }

    /// A moment after coming forward, once what else that brings is done.
    @objc private func backCornersSoon() {
        cornerWork?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.cornersChanged() } }
        cornerWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    /// The window has moved, changed size or gone to another screen.
    @objc private func cornersChanged() {
        cornerWork?.cancel()
        cornerWork = nil
        guard !styleMask.contains(.fullScreen) else { return }
        // Not under a see-through window: what's underneath is seen all over there, and so would these be.
        guard fillsScreen, isVisible, !isMiniaturized, isOpaque, let screen else { leaveCornersOpen(); return }
        // Of a window on another desktop macOS says nothing: it tells the picture of the one in front.
        guard isOnActiveSpace else { return }
        if cornerBacking == nil { cornerBacking = CornerBacking(under: self) }
        cornerBacking?.place(on: screen)
    }

    @objc private func leaveCornersOpen() {
        cornerBacking?.remove()
        cornerBacking = nil
    }

    override var isOpaque: Bool {
        didSet {
            guard isOpaque != oldValue else { return }
            if isOpaque { backCornersSoon() } else { leaveCornersOpen() }
        }
    }

    private var buttonSpacing: CGFloat?

    override var title: String {
        didSet { if title != oldValue { layoutTrafficLights() } }
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    /// Browser shortcuts win over the page: the menu bar sees key equivalents before the web view does.
    /// The last ⌘← or ⌘→ answered, to know it when WebKit hands it back.
    private var lastArrow: (timestamp: TimeInterval, keyCode: UInt16)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // ⌘Z / ⇧⌘Z: the sidebar's undo, unless you were just typing on the page or in a field.
        // Only the four modifier keys count: arrow keys always carry .function and .numericPad, and Caps Lock may be
        // on, so comparing all of the flags would never match and the guards below would never run.
        let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
        // ⌃Tab often comes this way instead of through sendEvent: once a page has the focus, AppKit offers it as a key
        // equivalent first, and the page would take it.
        if event.keyCode == 48, mods.contains(.control), let controller = windowController as? BrowserWindowController,
           controller.switcher.handle(event) {
            return true
        }
        if event.charactersIgnoringModifiers?.lowercased() == "z", mods == .command || mods == [.command, .shift] {
            // On a page, the page hears it first, as in Safari and Chrome: web apps (Sheets, Docs, Figma) undo their own
            // document on ⌘Z. One that lets it pass gets it back from WebKit, and then it's Kavoom's: the sidebar's
            // undo if that was the last thing done, else the menu's Undo for what you typed.
            if let view = firstResponder as? NSView, Self.isInPage(view), super.performKeyEquivalent(with: event) { return true }
            if let controller = windowController as? BrowserWindowController, controller.handleUndoKey(redo: mods.contains(.shift)) {
                return true
            }
        }
        // ⌘← / ⌘→ move the cursor while you're typing; only away from a text field do they mean Back and Forward.
        // The key goes to the field or page here and is taken: let through, the menu bar would get it next, and its
        // Back on the same keys would go back from inside a text box.
        if mods == .command, event.keyCode == 123 || event.keyCode == 124 {
            // A key the page left alone comes back here a second time: it was answered the first time.
            if event.timestamp == lastArrow?.timestamp, event.keyCode == lastArrow?.keyCode { return true }
            lastArrow = (event.timestamp, event.keyCode)
            if let text = firstResponder as? NSText {
                text.keyDown(with: event)
                return true
            }
            if let webView = firstResponder as? WKWebView, let controller = windowController as? BrowserWindowController {
                webView.keyDown(with: event)
                let back = event.keyCode == 123
                // Typing anywhere in the page counts: inside a web component (its shadow root), and inside a frame,
                // where many editors live and the page sees only the frame. A focused button or checkbox doesn't.
                let editing = """
                    (() => {
                      let e = document.activeElement;
                      while (e && e.shadowRoot && e.shadowRoot.activeElement) e = e.shadowRoot.activeElement;
                      if (!e) return false;
                      if (e.isContentEditable || /^(textarea|select|iframe|frame)$/i.test(e.tagName)) return true;
                      return e.tagName === 'INPUT' && !/^(button|submit|reset|checkbox|radio|range|color|file|image|hidden)$/i.test(e.type);
                    })()
                    """
                webView.runOwnScript(editing) { [weak controller] answer in
                    let result = try? answer.get()
                    MainActor.assumeIsolated {
                        guard (result as? Bool) != true, let controller else { return }
                        back ? controller.goBack(nil) : controller.goForward(nil)
                    }
                }
                return true
            }
        }
        // A page's own shortcuts come first, as in Safari and Chrome: ⌘A and ⌘B in Google Docs, ⌘K in Slack, Linear
        // and Notion, ⌘S in GitHub's editor, ⌘D in a design tool. Only the browser's own keys (tabs, windows, the
        // address, reload, quitting) stay Kavoom's whatever the page wants, by what they do, so a shortcut you
        // changed in Settings › Shortcuts stays the browser's on its new keys. When the page lets a key pass, WebKit
        // sends it again and the menu takes it.
        if mods.contains(.command), let view = firstResponder as? NSView, Self.isInPage(view), !Self.isInBlankPage(view),
           !Self.browserKeeps(event, in: NSApp.mainMenu) {
            return super.performKeyEquivalent(with: event)
        }

        if let menu = NSApp.mainMenu, menu.performKeyEquivalent(with: event) { return true }
        return super.performKeyEquivalent(with: event)
    }

    /// What the browser keeps for itself whatever a page wants: tabs, windows, spaces, the address, reload and stop,
    /// quitting and hiding, the tab overview, and Kavoom's own windows. Everything else a page may use for its document
    /// first, as in Safari and Chrome: the sidebar's ⌘S too, which an editor on the page saves with, and which hides
    /// or shows the sidebar wherever the page lets it pass.
    static let browserActions: Set<String> = [
        "showSettings:", "showPasswords:", "hide:", "hideOtherApplications:", "terminate:",
        "newTab:", "newWindow:", "newPrivateWindow:", "openLocation:", "closeTab:", "closeOtherTabs:", "performClose:",
        "reopenClosedTab:", "selectNextTab:", "selectPreviousTab:", "selectTabByNumber:", "selectLastTab:",
        "selectSpaceByNumber:", "showSpaceSwitcher:", "newSpace:", "reloadPage:", "reloadPageFromOrigin:", "stopLoading:",
        "performMiniaturize:", "toggleFullScreen:", "toggleDeskView:", "showWebInspector:",
        "showDownloads:", "showHistory:", "hideWebApp:", "quitWebApp:",
    ]

    /// Whether the menu item these keys belong to is one the browser keeps (`browserActions`). Keys no item has are
    /// the page's.
    static func browserKeeps(_ event: NSEvent, in menu: NSMenu?) -> Bool {
        guard let menu, let pressed = Shortcuts.combo(from: event) else { return false }
        func combo(of item: NSMenuItem) -> Shortcuts.Combo? {
            guard !item.keyEquivalent.isEmpty else { return nil }
            var key = item.keyEquivalent
            var flags = item.keyEquivalentModifierMask.intersection([.command, .option, .control, .shift])
            // An uppercase letter means ⇧, as a menu reads it.
            if key.count == 1, key.lowercased() != key { key = key.lowercased(); flags.insert(.shift) }
            return Shortcuts.Combo(key: key, modifiers: flags.rawValue)
        }
        func walk(_ menu: NSMenu) -> NSMenuItem? {
            for item in menu.items {
                if let sub = item.submenu, let found = walk(sub) { return found }
                if combo(of: item) == pressed { return item }
            }
            return nil
        }
        guard let item = walk(menu), let action = item.action else { return false }
        return browserActions.contains(NSStringFromSelector(action))
    }

    // Tab, and a page or a field handing the keyboard on at its last or first stop: the only ways to a drawn control
    // (`InteractiveView.canBecomeKeyView`).
    override func selectNextKeyView(_ sender: Any?) { InteractiveView.movingWithTab { super.selectNextKeyView(sender) } }
    override func selectPreviousKeyView(_ sender: Any?) { InteractiveView.movingWithTab { super.selectPreviousKeyView(sender) } }
    override func selectKeyView(following view: NSView) { InteractiveView.movingWithTab { super.selectKeyView(following: view) } }
    override func selectKeyView(preceding view: NSView) { InteractiveView.movingWithTab { super.selectKeyView(preceding: view) } }

    /// A text field or editor becoming first responder takes ⌘A back from the sidebar.
    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        // A page out of sight never takes the keyboard, nor any page while the command bar is open: one that focuses its
        // own field as it loads (Wikipedia's search) has WebKit ask for it, and typing left the bar for the page loaded
        // ahead behind it. Shown, and with the bar gone, it takes the keyboard as any page does.
        if let view = responder as? NSView, Self.isOutOfSight(view)
            || (Self.isInPage(view) && (windowController as? BrowserWindowController)?.commandBar.isVisible == true) { return false }
        let typing = responder is NSText || responder is NSTextField
        if typing { sidebarHasTheClick = false }
        let made = super.makeFirstResponder(responder)
        // On a new tab's page typing belongs to its bar: a click anywhere that doesn't take typing itself sends it back.
        if made, !typing, let controller = windowController as? BrowserWindowController, controller.selectedTab?.isBlank == true {
            controller.keepNewTabBarOpen()
        }
        return made
    }

    /// Select All with no page or field to take it after a sidebar click selects the sidebar's tabs. False otherwise.
    func selectAllInSidebar() -> Bool {
        guard sidebarHasTheClick, let sidebar, !sidebar.isHiddenOrHasHiddenAncestor else { return false }
        sidebar.list.selectAll(nil)
        return true
    }

    /// A new tab's web view, behind its page: nothing loaded in it to take a key, or to send it back.
    private static func isInBlankPage(_ view: NSView) -> Bool {
        var view: NSView? = view
        while let current = view {
            if let page = current as? WKWebView { return page.url == nil || (page as? BrowserWebView)?.owner?.isBlank == true }
            view = current.superview
        }
        return false
    }

    /// In a page loaded ahead (`Tab.isPreloading`: the command bar's first row, a link) or drawn ahead out of sight
    /// (`PageCardView.warm`: a tab about to be shown).
    static func isOutOfSight(_ view: NSView) -> Bool {
        var view: NSView? = view
        while let current = view {
            if current is PageCardView.WarmRoom { return true }
            if let page = current as? BrowserWebView, page.owner?.isPreloading == true { return true }
            view = current.superview
        }
        return false
    }

    private static func isInPage(_ view: NSView) -> Bool {
        var view: NSView? = view
        while let current = view {
            if current is WKWebView || current is KavoomPDFView { return true }
            view = current.superview
        }
        return false
    }

    /// A key nothing took (an arrow at a page's end, Return on picked sidebar rows) goes by quietly, as in Safari and
    /// Chrome: AppKit's beep there says nothing useful. A ⌘ shortcut that matches nothing still beeps, as on any Mac.
    /// The window's controller is the last to be asked, after the window, so it asks this too (`QuietKeys`).
    override func noResponder(for eventSelector: Selector) {
        if QuietKeys.passQuietly(eventSelector, currentEvent) { return }
        super.noResponder(for: eventSelector)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, !event.modifierFlags.contains(.command), firstResponder is WKWebView {
            UndoClock.lastPageEdit = Date()
            UndoClock.lastPageInput = Date()
            sidebarHasTheClick = false
        }
        // Meant for the page: one a switch between spaces has just brought, still its picture, comes in for it, and one
        // standing still under a swipe goes on.
        if [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type)
            || (event.type == .scrollWheel && sidebar.map { !$0.bounds.contains($0.convert(event.locationInWindow, from: nil)) } == true) {
            let controller = windowController as? BrowserWindowController
            controller?.root.card.bringPageIn()
            controller?.resumePages()
        }
        if event.type == .leftMouseDown, let fresh = Self.freshPress(event, after: runPressView, in: self) {
            sendEvent(fresh)
            return
        }
        if event.type == .leftMouseDown {
            let hit = contentView?.hitTest(event.locationInWindow)
            sidebarHasTheClick = sidebar.map { hit?.isDescendant(of: $0) == true } ?? false
            if event.clickCount <= 1 { runPressView = hit }
        }
        // A click in a page counts too: a web app (Figma, Docs) keeps its own undo, which a click can change.
        if event.type == .leftMouseDown, contentView?.hitTest(event.locationInWindow).map(Self.isInPage) == true {
            UndoClock.lastPageEdit = Date()
            UndoClock.lastPageInput = Date()
        }
        if let eventInterceptor, eventInterceptor(event) { return }
        if let side = SideButton(event.type, button: event.buttonNumber) {
            if let action = side.action { windowController?.tryToPerform(action, with: nil) }
            return
        }
        if movesWindow(for: event) { return }
        if event.type == .scrollWheel, pdfView(at: event.locationInWindow)?.takesSwipe(event) == true { return }
        if routeTitlebarEvent(event) { return }
        if swallowsPanelPress(event) { return }
        super.sendEvent(event)
    }

    /// What took the press that began the run of clicks under way. The Mac hands the rest of a run (a double-click's
    /// second press, the pointer kept still) to it, not to what lies there now; one that has gone from sight by then
    /// (the back arrow over the gear, once Settings have closed) never hears it, and the press is lost.
    private weak var runPressView: NSView?

    /// A press counted as the next of a run whose first press went to a view now gone from sight (`runPressView`): the
    /// same press as a first one, for what lies there now to take. Nil otherwise, a double-click on what's still there
    /// staying one.
    static func freshPress(_ event: NSEvent, after first: NSView?, in window: NSWindow) -> NSEvent? {
        guard event.type == .leftMouseDown, event.clickCount > 1, let first,
              first.window !== window || first.isHiddenOrHasHiddenAncestor else { return nil }
        return NSEvent.mouseEvent(with: .leftMouseDown, location: event.locationInWindow, modifierFlags: event.modifierFlags,
                                  timestamp: event.timestamp, windowNumber: event.windowNumber, context: nil,
                                  eventNumber: event.eventNumber, clickCount: 1, pressure: event.pressure)
    }

    /// Side buttons go back and forward in every page window, as in Chrome; on release, with the press taken too (#345).
    enum SideButton: Equatable {
        case press, back, forward

        init?(_ type: NSEvent.EventType, button: Int) {
            guard type == .otherMouseDown || type == .otherMouseUp, button == 3 || button == 4 else { return nil }
            self = type == .otherMouseDown ? .press : button == 3 ? .back : .forward
        }

        /// The window controller's action: each window's own Back and Forward.
        var action: Selector? {
            switch self {
            case .press: nil
            case .back: #selector(MiniWindowController.goBack(_:))
            case .forward: #selector(MiniWindowController.goForward(_:))
            }
        }
    }

    /// A press on a floating panel's own surface (a gap between its rows, a label, its corner) stays the panel's: the
    /// window is movable by its background, so AppKit would otherwise take it as a drag of the window or a double-click
    /// on the title bar, and nothing behind the panel ever hears it (#216).
    private func swallowsPanelPress(_ event: NSEvent) -> Bool {
        guard [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type), let content = contentView,
              let frame = content.superview else { return false }
        guard let panel = FloatingPanelView.bareSurfacePanel(frame.hitTest(frame.convert(event.locationInWindow, from: nil))) else { return false }
        if event.type == .leftMouseDown, panel.takesPress {
            pressTarget = panel
            panel.mouseDown(with: event)
            return true
        }
        if event.type == .leftMouseDown { panel.onBarePress?(event) }
        return true
    }

    // MARK: Moving the window from the page

    /// ⌥⌘ held anywhere in the window (a page, Settings, the sidebar, an empty space): a drag moves the window, as a
    /// title bar would, since a borderless page leaves nothing else to hold. Both keys sit side by side, and no page,
    /// control or macOS gesture uses them for dragging.
    static func isMoveChord(_ flags: NSEvent.ModifierFlags) -> Bool {
        flags.intersection([.command, .option, .control, .shift]) == [.command, .option]
    }

    private var showsMoveHand = false

    private func movesWindow(for event: NSEvent) -> Bool {
        switch event.type {
        case .flagsChanged, .mouseMoved:
            updateMoveHand(flags: event.modifierFlags, at: event.locationInWindow)
            return false
        case .leftMouseDown:
            guard Self.isMoveChord(event.modifierFlags), isInContent(event.locationInWindow) else { return false }
            // Twice, as on a title bar: the window zooms.
            if event.clickCount == 2 { performZoom(nil) } else { trackMove(from: event) }
            return true
        default:
            return false
        }
    }

    /// Moves the window with the pointer until the button comes up. Not `performDrag`: the system's drag sees ⌥
    /// held and turns the move into window tiling, which only goes left or right.
    private func trackMove(from down: NSEvent) {
        let start = NSEvent.mouseLocation, origin = frame.origin
        NSCursor.closedHand.push()
        defer { NSCursor.pop() }
        while let event = nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if event.type == .leftMouseUp { break }
            let now = NSEvent.mouseLocation
            setFrameOrigin(NSPoint(x: origin.x + now.x - start.x, y: origin.y + now.y - start.y))
        }
    }

    /// Anywhere in the window's content, whatever is under the pointer.
    private func isInContent(_ point: NSPoint) -> Bool {
        guard let content = contentView else { return false }
        return content.bounds.contains(content.convert(point, from: nil))
    }

    /// The open hand while ⌥⌘ is held over the window, so it's clear a drag will move the window.
    private func updateMoveHand(flags: NSEvent.ModifierFlags, at point: NSPoint) {
        let wanted = isKeyWindow && Self.isMoveChord(flags) && isInContent(point)
        guard wanted != showsMoveHand else { if wanted { NSCursor.openHand.set() }; return }
        showsMoveHand = wanted
        if wanted { NSCursor.openHand.push() } else { NSCursor.pop() }
    }

    /// The PDF under the pointer, when one is: its scrolls go to its swipe before the pages' scroll view.
    private func pdfView(at point: NSPoint) -> KavoomPDFView? {
        // A hit test takes the point in the content view's superview's terms: the window's, whatever the content's own
        // points (`InterfaceScale`).
        var view = contentView?.hitTest(point)
        while let current = view, !(current is KavoomPDFView) { view = current.superview }
        return view as? KavoomPDFView
    }

    /// Our controls sit in the title bar area, where AppKit sends presses to the title bar first, so presses on them
    /// are delivered directly. Panels that act as buttons (`FloatingPanelView.takesPress`) get press and release the
    /// same way.
    private weak var pressTarget: NSView?

    private func routeTitlebarEvent(_ event: NSEvent) -> Bool {
        switch event.type {
        case .leftMouseDown, .rightMouseDown:
            // A new press starts afresh: the last one may have had no release, a window drag it started having gone to
            // the window server (`performDrag`), and its control would otherwise take this press's drags and release.
            if event.type == .leftMouseDown { pressTarget = nil }
            guard let target = control(at: event.locationInWindow) else { return false }
            pressTarget = target
            if event.type == .leftMouseDown {
                makeKeyAndOrderFront(nil)
                target.mouseDown(with: event)
            } else if let menu = target.menu(for: event) {
                NSMenu.popUpContextMenu(menu, with: event, for: target)
            }
            return true
        case .leftMouseDragged:
            guard let target = pressTarget else { return false }
            target.mouseDragged(with: event)
            return true
        case .leftMouseUp:
            guard let target = pressTarget else { return false }
            pressTarget = nil
            target.mouseUp(with: event)
            return true
        default:
            return false
        }
    }

    /// The control under a point in the title bar strip, if it's one of ours. A resize handle's strip too, the
    /// sidebar's edge running up through the title bar's height: its cursor says a drag there resizes, so the press
    /// and the drag are the strip's, the window kept still under it (`ResizeHandle.windowGuard`).
    func control(at point: NSPoint) -> NSView? {
        guard let container = standardWindowButton(.closeButton)?.superview?.superview,
              container.frame.contains(point),
              let content = contentView else { return nil }
        // The system buttons keep their own behavior.
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            if let b = standardWindowButton(button), !b.isHidden, b.convert(b.bounds, to: nil).contains(point) { return nil }
        }
        let hit = content.hitTest(content.superview?.convert(point, from: nil) ?? point)
        var view = hit
        while let current = view, current !== content {
            if current is InteractiveView || current is ResizeHandle { return current }
            view = current.superview
        }
        return nil
    }

    /// The three buttons, found once: `standardWindowButton` searches the frame's views every time it's asked, and
    /// the lights are placed on every layout and at both ends of every slide of the sidebar.
    private var foundButtons: [NSButton] = []
    private var buttons: [NSButton] {
        if foundButtons.count == 3, foundButtons.allSatisfy({ $0.window === self }) { return foundButtons }
        foundButtons = [.closeButton, .miniaturizeButton, .zoomButton].compactMap { standardWindowButton($0) }
        return foundButtons
    }

    /// Hidden while the sidebar is collapsed or sliding; shown in full screen only when AppKit wants them.
    /// Only a button whose state changes is touched: AppKit lays the whole title bar out again and redraws it for
    /// every one shown or hidden, the same state or not, and this is set on every layout of the lights (at both ends
    /// of a slide of the sidebar it cost 5-12 ms).
    var trafficLightsHidden = false {
        didSet {
            let hide = trafficLightsHidden && !styleMask.contains(.fullScreen)
            for button in buttons where button.isHidden != hide { button.isHidden = hide }
        }
    }


    /// Moves the system buttons into our top row. AppKit re-lays them out on resize, so this runs often.
    func layoutTrafficLights() {
        guard let origin = trafficLightOrigin else { return }
        // In full screen AppKit shows them in the title bar that slides down with the menu bar, flashing them in
        // the wrong place; they stay hidden there, and the sidebar's buttons move into their space.
        // In full screen they belong to the title bar that slides down with the menu bar, where AppKit puts them,
        // so you can always leave full screen; the sidebar keeps no space for them.
        guard !styleMask.contains(.fullScreen) else {
            buttons.forEach { if $0.isHidden { $0.isHidden = false } }
            return
        }
        buttonSpacing = placeTrafficLights(at: trafficLightWindowOrigin(origin), spacing: buttonSpacing, buttons: buttons)
    }

    /// `origin` in the content's points as the window's, on a whole pixel: at an interface size that isn't a whole
    /// number of pixels to a point (110%: 2.2 on Retina) the buttons would land between pixels, and Core Animation
    /// would draw them resampled, soft. The title bar's height follows from it (`titlebarHeight`), so it's whole too.
    func trafficLightWindowOrigin(_ origin: NSPoint) -> NSPoint {
        let scale = contentScale, pixels = backingScaleFactor
        func onPixel(_ value: CGFloat) -> CGFloat { (value * scale * pixels).rounded() / pixels }
        return NSPoint(x: onPixel(origin.x), y: onPixel(origin.y))
    }

    /// Window points to one of its content's: the interface size, once the content is drawn at it.
    var contentScale: CGFloat { contentView?.pointScale ?? 1 }

    /// The interface size changed: the smallest size and the traffic lights, which are the window's own, follow.
    func interfaceScaleChanged() {
        let scale = contentScale
        minSize = NSSize(width: ceil(contentPointsMinSize.width * scale), height: ceil(contentPointsMinSize.height * scale))
        layoutTrafficLights()
    }

    /// A picture of the three buttons, so they can travel with the sidebar while it slides: as large in the content's
    /// points as the buttons are on screen.
    /// Kept as long as the buttons would look the same: drawn again only once the window's activity, appearance,
    /// scale, the buttons' size or what's enabled changes. Drawing it took 1-3 ms, and it's asked for on every layout
    /// of the lights and at every slide of the sidebar.
    func trafficLightsImage() -> NSImage? {
        let buttons = buttons
        guard buttons.count == 3, let close = buttons.first, let zoom = buttons.last,
              let titlebar = close.superview, !close.isHidden else { return nil }
        let rect = NSRect(x: close.frame.minX, y: close.frame.minY, width: zoom.frame.maxX - close.frame.minX, height: close.frame.height)
        let look = LightsLook(fullScreen: styleMask.contains(.fullScreen), active: isKeyWindow || isMainWindow, appActive: NSApp.isActive, appearance: effectiveAppearance.name,
                              contrast: NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast, pixels: backingScaleFactor,
                              scale: contentScale, size: rect.size, enabled: buttons.map(\.isEnabled))
        // Under the pointer they show their symbols: such a picture is drawn for this slide and not kept.
        let hovered = titlebar.convert(rect, to: nil).insetBy(dx: -4, dy: -4).contains(mouseLocationOutsideOfEventStream)
        // Full screen, its opaque title bar, or the buttons still in AppKit's full-screen title bar window (mid-way in
        // or out, where the hover test above can't see the pointer): drawn for this call, never kept nor reused.
        let passing = hovered || styleMask.contains(.fullScreen) || !titlebarAppearsTransparent || close.window !== self
        if !passing, let lightsPicture, lightsPicture.look == look { return lightsPicture.image }
        guard let rep = titlebar.bitmapImageRepForCachingDisplay(in: rect) else { return nil }
        titlebar.cacheDisplay(in: rect, to: rep)
        let scale = contentScale
        let image = NSImage(size: NSSize(width: rect.width / scale, height: rect.height / scale))
        rep.size = image.size
        image.addRepresentation(rep)
        lightsPicture = passing ? nil : (look, image)
        return image
    }

    /// What the buttons' picture depends on.
    private struct LightsLook: Equatable {
        let fullScreen: Bool
        let active: Bool, appActive: Bool
        let appearance: NSAppearance.Name
        let contrast: Bool
        let pixels: CGFloat, scale: CGFloat
        let size: NSSize
        let enabled: [Bool]
    }

    private var lightsPicture: (look: LightsLook, image: NSImage)?

    /// Width the traffic lights take up, including their trailing gap, in the content's points. From their spacing
    /// once it's measured: read mid-move (AppKit putting them back at the window's left while they sit by a sidebar on
    /// the right), the buttons' own frames can come out bunched up or reversed.
    var trafficLightsWidth: CGFloat {
        let buttons = buttons
        guard buttons.count == 3, let close = buttons.first, let zoom = buttons.last else { return 60 }
        if let buttonSpacing { return (buttonSpacing * 2 + close.frame.width) / contentScale }
        let measured = zoom.frame.maxX - close.frame.minX
        return (measured > close.frame.width ? measured : 60) / contentScale
    }

    /// The buttons' height, in the content's points.
    var trafficLightHeight: CGFloat { (buttons.first?.frame.height ?? 14) / contentScale }
}

/// Keeps traffic lights where Kavoom places them. AppKit resets them on every title bar layout (title, key window,
/// resize). Moving them back immediately misses the zoom button: AppKit moves it last, and a move from inside its own
/// move notification doesn't stick. Deferring to the next run loop showed it misplaced for a frame. So this view,
/// inside the title bar, moves them again in the layout pass before drawing.
final class TrafficLightKeeper: NSView {
    private let place: () -> Void
    private var isPlacing = false

    /// `place` moves the buttons; called after each AppKit move.
    @discardableResult
    static func install(in window: NSWindow, place: @escaping () -> Void) -> TrafficLightKeeper? {
        guard let close = window.standardWindowButton(.closeButton), let titlebar = close.superview else { return nil }
        let keeper = TrafficLightKeeper(place: place)
        titlebar.addSubview(keeper)
        let buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap { window.standardWindowButton($0) }
        for view in buttons + [titlebar.superview].compactMap({ $0 }) {
            view.postsFrameChangedNotifications = true
            NotificationCenter.default.addObserver(keeper, selector: #selector(moved(_:)), name: NSView.frameDidChangeNotification, object: view)
        }
        return keeper
    }

    private init(place: @escaping () -> Void) {
        self.place = place
        super.init(frame: .zero)
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    @objc private func moved(_ note: Notification) {
        guard !isPlacing else { return }
        #if DEBUG
        if let view = note.object as? NSView, let window { TrafficLightWatch.moved(view, in: window) }
        #endif
        placeNow()
        needsLayout = true
    }

    override func layout() {
        super.layout()
        placeNow()
    }

    private func placeNow() {
        guard !isPlacing else { return }
        isPlacing = true
        place()
        isPlacing = false
    }
}

extension NSWindow {
    /// What every window that shows web pages draws in: Display P3, by name. Left to the screen, a window's color space
    /// is the display's own profile, and WebKit tags each tile of a page with it; Core Animation then parsed that ICC
    /// profile again for every tile it was handed, a quarter or so of the main thread's part of a page coming into
    /// sight (back from the mini player, drawn ahead, laid out at a new width). A named space is read by its name.
    /// Pages' own colors come out as before, the window server matching P3 to the display, and wide-gamut colors
    /// (`color(display-p3 …)`, P3 images and video) show as fully as the display can. The same for every window a
    /// page can be in, so one moving between them (a video into the mini player) is neither drawn again nor shifted.
    static let pagesColorSpace: NSColorSpace? = {
        #if DEBUG
        // KAVOOM_SCREEN_COLORSPACE: the screen's own, as before, to compare.
        if ProcessInfo.processInfo.environment["KAVOOM_SCREEN_COLORSPACE"] != nil { return nil }
        #endif
        return .displayP3
    }()

    /// Places the system buttons with the close button's top left at `origin` (window coordinates from the top left).
    /// `spacing` is measured once from AppKit's layout and kept by the caller: read mid-move it can be wrong. Moving
    /// can re-enter, so it's not inout.
    @discardableResult
    func placeTrafficLights(at origin: NSPoint, spacing known: CGFloat?, buttons given: [NSButton]? = nil) -> CGFloat? {
        // `given`: close, minimize and zoom, as the window found them once.
        let given = given?.count == 3 ? given : nil
        guard let close = given?[0] ?? standardWindowButton(.closeButton), let titlebar = close.superview else { return known }
        let buttons = given ?? [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap { standardWindowButton($0) }
        let height = close.frame.height
        var spacing = known
        if spacing == nil, let mini = given?[1] ?? standardWindowButton(.miniaturizeButton), mini.frame.minX > close.frame.minX {
            spacing = mini.frame.minX - close.frame.minX
        }
        // Grow the title bar so the buttons sit lower than AppKit's default. Pin its top every time: a programmatic
        // resize moves the top without changing the height.
        if let container = titlebar.superview {
            let wanted = NSWindow.titlebarHeight(forTrafficLightsAt: origin, buttonHeight: height)
            var frame = container.frame
            frame.size.height = wanted
            frame.origin.y = (contentView?.frame.height ?? frame.maxY) - wanted
            if container.frame != frame { container.frame = frame }
        }
        let origins = NSWindow.trafficLightOrigins(at: origin, step: spacing ?? 20, buttonHeight: height, titlebarHeight: titlebar.frame.height)
        for (button, point) in zip(buttons, origins) where button.frame.origin != point {
            button.setFrameOrigin(point)
        }
        return spacing
    }

    /// Title bar height for buttons with their top left at `origin`, plus a little room below.
    static func titlebarHeight(forTrafficLightsAt origin: NSPoint, buttonHeight: CGFloat) -> CGFloat {
        origin.y + buttonHeight + Tokens.Space.x1
    }

    /// Close, minimize and zoom origins in a `titlebarHeight` title bar (bottom-up coordinates), close button's top
    /// left at `origin` from the window's top left, `step` apart.
    static func trafficLightOrigins(at origin: NSPoint, step: CGFloat, buttonHeight: CGFloat, titlebarHeight: CGFloat) -> [NSPoint] {
        (0..<3).map { NSPoint(x: origin.x + CGFloat($0) * step, y: titlebarHeight - origin.y - buttonHeight) }
    }

    /// A press on chrome that stands in for the title bar (the sidebar, the bar above the page): a drag moves the
    /// window, and a double-click zooms it, or does whatever the Mac's title bar double-click is set to do.
    func titleBarMouseDown(_ event: NSEvent) {
        guard event.clickCount == 2 else { performDrag(with: event); return }
        switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
        case "Minimize": miniaturize(nil)
        case "None": break
        default: zoom(nil)
        }
    }
}

/// Keys no one took go by without AppKit's beep, except a ⌘ shortcut that matches nothing. Pages pass back keys they
/// use too (YouTube seeks on ← and →), so without this every arrow on a video would beep.
enum QuietKeys {
    static func passQuietly(_ selector: Selector, _ event: NSEvent?) -> Bool {
        guard selector == #selector(NSResponder.keyDown(with:)), let event, event.type == .keyDown else { return false }
        return !event.modifierFlags.contains(.command)
    }
}

/// Says whether a window is covered whole, its corners aside: two clear panels right above it, one short of its sides
/// and one short of its top and bottom, so together they lie over all of it but the corners. macOS says of each whether
/// any of it can be seen, knowing which windows above are see-through.
private final class CoverProbe {
    /// Past the roundest corner a window has.
    static let corner: CGFloat = 40

    private let panels: [NSPanel]
    private weak var window: NSWindow?
    private var tokens: [NSObjectProtocol] = []
    private let report: (Bool) -> Void

    init(over window: NSWindow, report: @escaping (Bool) -> Void) {
        self.window = window
        self.report = report
        panels = Self.frames(for: window.frame).map { NSPanel.unseen(at: $0) }
        // Its children, they move with it and keep right above it, under what covers it.
        panels.forEach { window.addChildWindow($0, ordered: .above) }
        let center = NotificationCenter.default
        tokens = panels.map { panel in
            center.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: panel, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.look() }
            }
        }
        tokens.append(center.addObserver(forName: NSWindow.didResizeNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.place() }
        })
        // macOS takes a moment to say of a new window whether it's seen.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in MainActor.assumeIsolated { self?.look() } }
    }

    private static func frames(for frame: NSRect) -> [NSRect] {
        let x = min(corner, frame.width / 3), y = min(corner, frame.height / 3)
        return [frame.insetBy(dx: x, dy: 0), frame.insetBy(dx: 0, dy: y)]
    }

    private func place() {
        guard let window else { return }
        for (panel, frame) in zip(panels, Self.frames(for: window.frame)) { panel.setFrame(frame, display: false) }
    }

    private func look() {
        guard !tokens.isEmpty else { return }
        report(panels.allSatisfy { !$0.occlusionState.contains(.visible) })
    }

    func remove() {
        tokens.forEach(NotificationCenter.default.removeObserver)
        tokens = []
        for panel in panels {
            window?.removeChildWindow(panel)
            panel.orderOut(nil)
        }
    }
}

/// Small panels right under a window that fills its screen, one behind each of its round corners, with the desktop picture's
/// own piece on each (`BrowserWindow.cornerBacking`).
final class CornerBacking {
    private var panels: [NSPanel] = []
    private weak var window: NSWindow?
    private var asked: DesktopPicture.Pieces?
    var shown: [NSWindow] { panels }

    init(under window: NSWindow) { self.window = window }

    /// The bottom two first.
    static func corners(of frame: NSRect) -> [NSRect] {
        let side = min(CoverProbe.corner, frame.width / 3, frame.height / 3)
        return [frame.minY, frame.maxY - side].flatMap { y in
            [frame.minX, frame.maxX - side].map { NSRect(x: $0, y: y, width: side, height: side) }
        }
    }

    /// Two more under the menu bar, right over the top corners: the line round a window underneath lies just outside its frame,
    /// and would run on past where this one's corner curves away from it.
    static func strips(over frame: NSRect) -> [NSRect] {
        let width = min(26, frame.width / 3)
        return [frame.minX, frame.maxX - width].map { NSRect(x: $0, y: frame.maxY, width: width, height: 6) }
    }

    /// Reads the picture away from the main thread: a photo from a camera takes a tenth of a second.
    func place(on screen: NSScreen) {
        guard let window else { return }
        let corners = Self.corners(of: window.frame), strips = screen.frame.maxY - window.frame.maxY >= 6 ? Self.strips(over: window.frame) : []
        guard let wanted = DesktopPicture.Pieces(corners: corners, strips: strips, on: screen) else { asked = nil; show(nil, at: corners); return }
        guard wanted != asked else { return }
        asked = wanted
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let pieces = wanted.draw()
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    // Moved, or taken away, in the meantime.
                    guard let self, self.asked == wanted else { return }
                    self.show(pieces, at: corners + strips)
                }
            }
        }
    }

    /// The pieces at the corners, or with none, black at the bottom two.
    private func show(_ pieces: [CGImage]?, at frames: [NSRect]) {
        guard let window, window.isVisible else { return }
        let frames = pieces == nil ? Array(frames.prefix(2)) : frames
        if panels.count != frames.count {
            takeAway()
            panels = frames.enumerated().map { index, frame in
                let panel = NSPanel.unseen(at: frame), view = NSView()
                // The strips fade out at their ends.
                panel.isOpaque = index < 4
                panel.backgroundColor = index < 4 ? .black : .clear
                view.wantsLayer = true
                panel.contentView = view
                return panel
            }
        }
        for (index, panel) in panels.enumerated() {
            panel.contentView?.layer?.contents = pieces?[index]
            if panel.frame != frames[index] { panel.setFrame(frames[index], display: true) }
            // A child of the window, it goes with it to another desktop and keeps right under it.
            if panel.parent == nil { window.addChildWindow(panel, ordered: .below) }
        }
    }

    private func takeAway() {
        for panel in panels {
            window?.removeChildWindow(panel)
            panel.orderOut(nil)
        }
        panels = []
    }

    func remove() {
        asked = nil
        takeAway()
    }
}

/// The picture on the desktop, as macOS lays it on a screen.
nonisolated enum DesktopPicture {
    /// Where a picture of this size lies on a screen of that one, both from the bottom left, or nil where it can't be told
    /// (centered or tiled, by the picture's own size).
    static func place(_ picture: CGSize, on screen: CGSize, scaling: NSImageScaling, clips: Bool) -> CGRect? {
        guard picture.width > 0, picture.height > 0 else { return nil }
        switch scaling {
        case .scaleAxesIndependently: return CGRect(origin: .zero, size: screen)
        case .scaleProportionallyUpOrDown:
            let across = screen.width / picture.width, down = screen.height / picture.height, scale = clips ? max(across, down) : min(across, down)
            let size = CGSize(width: picture.width * scale, height: picture.height * scale)
            return CGRect(x: (screen.width - size.width) / 2, y: (screen.height - size.height) / 2, width: size.width, height: size.height)
        default: return nil
        }
    }

    /// Whether the file can be read without macOS asking the user about it, and is the picture that's shown. One of macOS's own
    /// isn't: they change with the hour or move, and stand in for what isn't a file at all.
    static func canRead(_ url: URL, home: String = NSHomeDirectory(), allowed: (String) -> Bool = allows) -> Bool {
        #if DEBUG
        if debugUnreadable { return false }
        #endif
        let path = url.resolvingSymlinksInPath().path
        guard url.isFileURL, !["/System/", "/Volumes/", "/Network/", home + "/Library/"].contains(where: path.hasPrefix) else { return false }
        for folder in ["Downloads", "Desktop", "Documents"] where path.hasPrefix("\(home)/\(folder)/") { return allowed(folder) }
        return true
    }

    #if DEBUG
    /// Tests: a picture that can't be read.
    nonisolated(unsafe) static var debugUnreadable = false
    #endif

    /// Whether the user has let Kavoom into this folder already. Asked quietly; opening a file there would ask the user.
    private static func allows(_ folder: String) -> Bool {
        typealias Preflight = @convention(c) (CFString, CFDictionary?) -> Int32
        guard let library = dlopen("/System/Library/PrivateFrameworks/TCC.framework/TCC", RTLD_LAZY), let ask = dlsym(library, "TCCAccessPreflight") else { return false }
        // Full Disk Access is every folder's.
        return ["\(folder)Folder", "AllFiles"].contains { unsafeBitCast(ask, to: Preflight.self)("kTCCServiceSystemPolicy\($0)" as CFString, nil) == 0 }
    }

    /// The pieces of it that lie at `corners`, and at `strips`, which fade out upward and toward the middle of the screen.
    nonisolated struct Pieces: Equatable, @unchecked Sendable {
        let corners: [NSRect], strips: [NSRect]
        private let url: URL, changed: Date?, screen: NSRect, scale: CGFloat, scaling: NSImageScaling, clips: Bool, around: NSColor
        /// Where the menu bar ends. macOS darkens the desktop at it, and less and less for some way below.
        private let bar: CGFloat?
        private let colors: CGColorSpace

        @MainActor init?(corners: [NSRect], strips: [NSRect], on screen: NSScreen) {
            guard let url = NSWorkspace.shared.desktopImageURL(for: screen), DesktopPicture.canRead(url) else { return nil }
            let options = NSWorkspace.shared.desktopImageOptions(for: screen) ?? [:], free = screen.visibleFrame.maxY
            self.init(corners: corners, strips: strips, url: url, screen: screen.frame, scale: screen.backingScaleFactor,
                      scaling: (options[.imageScaling] as? NSNumber).flatMap { NSImageScaling(rawValue: $0.uintValue) } ?? .scaleProportionallyUpOrDown,
                      clips: (options[.allowClipping] as? NSNumber)?.boolValue ?? true, around: options[.fillColor] as? NSColor ?? .black,
                      colors: screen.colorSpace?.cgColorSpace,
                      bar: free < screen.frame.maxY && !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency ? free : nil)
        }

        init(corners: [NSRect], strips: [NSRect] = [], url: URL, screen: NSRect, scale: CGFloat, scaling: NSImageScaling, clips: Bool, around: NSColor, colors: CGColorSpace?, bar: CGFloat? = nil) {
            self.bar = bar
            (self.corners, self.strips, self.url, self.screen, self.scale, self.scaling, self.clips, self.around) = (corners, strips, url, screen, scale, scaling, clips, around)
            self.colors = colors.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.displayP3)!
            // Another picture saved under the same name.
            changed = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        }

        func draw() -> [CGImage]? {
            // More than one picture in the file: macOS shows one or another by the hour or the light.
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(source) == 1 else { return nil }
            // No larger than the screen needs, and turned the way its camera was held.
            guard let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let across = info[kCGImagePropertyPixelWidth] as? CGFloat, let down = info[kCGImagePropertyPixelHeight] as? CGFloat, min(across, down) > 0 else { return nil }
            let needed = max(screen.width, screen.height) * scale * max(across, down) / min(across, down)
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                            kCGImageSourceThumbnailMaxPixelSize: min(needed, max(across, down)), kCGImageSourceShouldCacheImmediately: true]
            guard let picture = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
                  let place = DesktopPicture.place(CGSize(width: picture.width, height: picture.height), on: screen.size, scaling: scaling, clips: clips) else { return nil }
            // As measured on macOS 27: a fifth at the menu bar, less than half that 40 points down.
            let shade = CGGradient(colorsSpace: colors, colors: [NSColor.black.withAlphaComponent(0.19).cgColor, NSColor.black.withAlphaComponent(0.08).cgColor] as CFArray, locations: nil)
            let fade = CGGradient(colorsSpace: colors, colors: [NSColor.black.cgColor, NSColor.black.withAlphaComponent(0).cgColor] as CFArray, locations: nil)
            let frames = corners + strips
            let pieces = frames.enumerated().compactMap { index, frame -> CGImage? in
                guard let context = CGContext(data: nil, width: Int(frame.width * scale), height: Int(frame.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                              space: colors, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
                context.interpolationQuality = .high
                context.setFillColor(around.cgColor)
                context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))
                context.scaleBy(x: scale, y: scale)
                context.draw(picture, in: place.offsetBy(dx: screen.minX - frame.minX, dy: screen.minY - frame.minY))
                if let bar, let shade, frame.maxY > bar - 1 {
                    context.drawLinearGradient(shade, start: CGPoint(x: 0, y: bar - frame.minY), end: CGPoint(x: 0, y: bar - 40 - frame.minY),
                                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
                }
                if index >= corners.count, let fade {
                    context.setBlendMode(.destinationIn)
                    let left = frame.midX < screen.midX, inward = left ? CGPoint(x: 16, y: 0) : CGPoint(x: frame.width - 16, y: 0)
                    context.drawLinearGradient(fade, start: CGPoint(x: 0, y: 1), end: CGPoint(x: 0, y: frame.height), options: .drawsBeforeStartLocation)
                    context.drawLinearGradient(fade, start: inward, end: CGPoint(x: left ? frame.width : 0, y: 0), options: .drawsBeforeStartLocation)
                }
                return context.makeImage()
            }
            return pieces.count == frames.count ? pieces : nil
        }
    }
}

/// Stays where it's put: macOS moves a window out from under the menu bar.
private final class StayingPanel: NSPanel {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

private extension NSPanel {
    /// A panel nobody sees or meets: clear, no shadow, the pointer and the keyboard go past it, and neither Mission
    /// Control, the Window menu nor VoiceOver has it.
    static func unseen(at frame: NSRect) -> NSPanel {
        let panel = StayingPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isExcludedFromWindowsMenu = true
        panel.animationBehavior = .none
        panel.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
        panel.setAccessibilityElement(false)
        return panel
    }
}
