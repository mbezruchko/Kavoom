import AppKit
import WebKit

/// Our WKWebView. Only adds what the browser frame needs: context menu tweaks and Peek.
final class BrowserWebView: WKWebView {
    weak var owner: Tab?
    /// Made before a tab needed it, with an empty document in it (`SparePage`).
    var isMadeAhead = false
    /// None until something of the tab's own has loaded: the empty document a spare page starts with is nobody's address,
    /// and a first load that fails or is refused leaves the tab where a new web view's would.
    override var url: URL? {
        let url = super.url
        return isMadeAhead && url?.absoluteString == "about:blank" && backForwardList.currentItem == nil ? nil : url
    }
    private lazy var swipe = SwipeNavigator(webView: self)
    private var pullRefresh: PullToRefresh?
    var pullToRefresh: PullToRefresh {
        if let pullRefresh { return pullRefresh }
        let made = PullToRefresh(webView: self)
        pullRefresh = made
        return made
    }
    /// The reload a pull asked for has its page.
    func pageCommitted() { pullRefresh?.pageCommitted() }

    /// The Translate button beside text you select in another language, made on the page's first click.
    private var madeSelectionTranslator: SelectionTranslator?
    var selectionTranslator: SelectionTranslator {
        if let madeSelectionTranslator { return madeSelectionTranslator }
        let made = SelectionTranslator(webView: self)
        madeSelectionTranslator = made
        return made
    }

    /// A swipe over something covering the page (the PDF viewer) goes back or forward like one over the page,
    /// unless it can still scroll that way (`room`).
    func handleSwipe(_ event: NSEvent, room: (left: Bool, right: Bool)) -> Bool { swipe.handle(event, room: room) }

    /// The page, in some frame, kept a sideways scroll from `at` (wall-clock ms) for itself, or left it (SwipeAnswers).
    func pageAnsweredSwipe(kept: Bool, at: Double) { swipe.pageAnswered(kept: kept, at: at) }

    /// Covered by the PDF viewer: typing (arrows, space, ⌘F's text) goes to that instead.
    /// Gives the keyboard back to the window, if it's this page's, without WebKit hearing of it: told, it clears what's
    /// selected on the page, which a page taken out of the window keeps (`PageCardView.show`).
    func letGoOfKeyboard() {
        guard let window, (window.firstResponder as? NSView)?.isDescendant(of: self) == true else { return }
        letsGoQuietly = true
        window.makeFirstResponder(nil)
        letsGoQuietly = false
    }
    private var letsGoQuietly = false

    override func resignFirstResponder() -> Bool {
        letsGoQuietly ? true : super.resignFirstResponder()
    }

    override func becomeFirstResponder() -> Bool {
        let cover: NSView? = owner?.pdfViewer.flatMap { $0.superview != nil ? $0.pdfView : nil }
        if let cover {
            // Only if the page still has the keyboard by then: a click elsewhere in between keeps it there.
            DispatchQueue.main.async { [weak self, weak cover] in
                guard let self, let cover, cover.window != nil, let window = self.window, window.firstResponder === self else { return }
                window.makeFirstResponder(cover)
            }
        }
        // Typing comes back to the page: what's typed from here is a word of its own.
        layoutTyping.startOver()
        return super.becomeFirstResponder()
    }

    #if DEBUG
    /// Debug commands that click into a page from a test copy in the background, where the first click would
    /// otherwise only bring the window forward.
    nonisolated(unsafe) static var takesFirstMouse = false
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { Self.takesFirstMouse || super.acceptsFirstMouse(for: event) }
    /// Holds a swipe partway (`SwipeNavigator.debugHold`).
    func debugHoldSwipe(direction: Int, progress: CGFloat?) { swipe.debugHold(direction: direction, progress: progress) }
    func debugMoveSwipeHistory(_ steps: Int) { swipe.debugMoveHistory(steps) }
    #endif

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        #if DEBUG
        if Self.logsWindowMoves { debugLog("page \(owner?.url?.host() ?? "?") \(window == nil ? "left the window" : "in the window")") }
        #endif
        // WebKit hears the pointer again wherever it's shown next, until something covers it there.
        bringPageTrackingBack()
        pointerOnCover = false
        if window != nil { watchCovers() }
        if window == nil { pullRefresh?.cancel() }
        if window == nil { settleOutOfSight() }
        // Its tab went to the back mid-swipe: the swipe can't finish here any more.
        if window == nil { swipe.leftWindow() }
        if window == nil { madeSelectionTranslator?.leftWindow() }
    }

    override func setFrameSize(_ newSize: NSSize) {
        let resized = newSize != frame.size
        super.setFrameSize(newSize)
        // The text moved under the Translate button beside a selection.
        if resized { madeSelectionTranslator?.moved() }
    }

    /// Edit › Select All (⌘A) on the History page selects every row, as in Safari, rather than the page's text. The
    /// menu takes ⌘A before the page sees it, so it's handed on here; with something typed in the page's search
    /// field, that text is what's selected, as usual.
    override func selectAll(_ sender: Any?) {
        // After a click in the sidebar, ⌘A picks its tabs (#302).
        if (window as? BrowserWindow)?.selectAllInSidebar() == true { return }
        // A PDF from the web is in WebKit's own viewer, which takes Select All only once its plugin has the page's
        // focus, as a click in it gives: a PDF just opened has none, and ⌘A selected nothing (#219).
        if isPDF, owner?.pdfViewer == nil {
            Self.focusPDF(in: self) { [weak self] in self?.superSelectAll(sender) }
            return
        }
        guard HistoryPage.isHistory(url) else { super.selectAll(sender); return }
        evaluateJavaScript("window.mnSelectAll && window.mnSelectAll()") { [weak self] result, _ in
            MainActor.assumeIsolated {
                if result as? Bool != true { self?.superSelectAll(sender) }
            }
        }
    }

    private func superSelectAll(_ sender: Any?) { super.selectAll(sender) }

    /// The page is a PDF (`Tab.checkForPDF`), in WebKit's viewer unless Kavoom's covers it.
    var isPDF = false

    /// Gives WebKit's PDF viewer the page's focus, as a click in it would, then `then`. In Kavoom's own world, so
    /// the page's scripts can't stand in its way.
    static func focusPDF(in webView: WKWebView, then: @escaping @MainActor () -> Void) {
        let script = """
            (() => {
              const plugin = document.contentType === 'application/pdf' && document.querySelector('embed');
              if (plugin && document.activeElement !== plugin) plugin.focus();
              return !!plugin;
            })()
            """
        webView.evaluateJavaScript(script, in: nil, in: .defaultClient) { _ in
            MainActor.assumeIsolated { then() }
        }
    }

    override func scrollWheel(with event: NSEvent) {
        // A sideways swipe to go back or forward is taken here; everything else scrolls the page.
        if swipe.handle(event) { return }
        if PullToRefresh.isOn, pullToRefresh.handle(event) { return }
        owner?.touched()
        madeSelectionTranslator?.moved()
        super.scrollWheel(with: event)
    }

    /// A scroll straight to WebKit, past the swipe and the pull.
    func passOnScroll(_ event: NSEvent) { super.scrollWheel(with: event) }

    // MARK: The pointer over what covers the page

    /// AppKit hands the page the pointer's moves wherever it is over the page's bounds, under something else of the
    /// window too, so the page under Settings, Reader, a panel or a selection's translation card went on answering
    /// the pointer: its links lit up and the cursor turned to a hand under them, and the address of one showed at the
    /// window's foot. Over what covers it, the moves are that view's; the page hears once that the pointer left it.
    override func mouseMoved(with event: NSEvent) {
        if pageIsCovered(at: event.locationInWindow) { pointerLeftForCover(event); return }
        pointerOnCover = false
        super.mouseMoved(with: event)
    }

    override func mouseEntered(with event: NSEvent) {
        if pageIsCovered(at: event.locationInWindow) { pointerLeftForCover(event); return }
        pointerOnCover = false
        super.mouseEntered(with: event)
    }

    /// The pointer is over something lying on the page, and the page has heard it left.
    private var pointerOnCover = false

    /// WebKit follows the pointer through tracking areas of its own, owned by an object of its own and not this view,
    /// so the moves above never see them: under the floating chat, the slid-out sidebar or a panel, the page went on
    /// lighting up its links, turning the cursor to a hand and showing a link's address at the window's foot, as if
    /// what covered it weren't there. This view's own area follows the pointer over the page (`CoverWatch`): over
    /// something covering it, WebKit's areas are put aside, after it hears once that the pointer left; back over the
    /// page, they're back, and it follows the pointer again from its next move.
    private lazy var coverWatch = CoverWatch(page: self)
    private var coverWatchArea: NSTrackingArea?
    /// WebKit's areas, put aside while the pointer is over something covering the page.
    private var pageTrackingAside: [NSTrackingArea] = []

    private final class CoverWatch: NSResponder {
        weak var page: BrowserWebView?
        init(page: BrowserWebView) {
            self.page = page
            super.init()
        }
        required init?(coder: NSCoder) { fatalError() }
        override func mouseMoved(with event: NSEvent) { page?.followCover(event) }
        override func mouseEntered(with event: NSEvent) { page?.followCover(event) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        watchCovers()
        // WebKit may have set its own up again meanwhile: they stay aside while the pointer's on a cover.
        if pointerOnCover { putPageTrackingAside() }
    }

    /// This view's own area, following the pointer over the page for what covers it (`followCover`).
    private func watchCovers() {
        if let coverWatchArea, trackingAreas.contains(where: { $0 === coverWatchArea }) { return }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
                                  owner: coverWatch, userInfo: nil)
        addTrackingArea(area)
        coverWatchArea = area
    }

    /// The pointer moved over the page's place: is the page what's there?
    private func followCover(_ event: NSEvent) {
        if pageIsCovered(at: event.locationInWindow) {
            putPageTrackingAside()
            pointerLeftForCover(event)
        } else if pointerOnCover {
            bringPageTrackingBack()
            pointerOnCover = false
        }
    }

    /// WebKit's own areas, the ones that follow the pointer, out of the view: none but this view's own and those of
    /// views of its own (WebKit's, for the cursor) stay, and AppKit's for the page's tooltips (`followsPointerForPage`).
    private func putPageTrackingAside() {
        for area in trackingAreas where area !== coverWatchArea && Self.followsPointerForPage(area) {
            removeTrackingArea(area)
            if !pageTrackingAside.contains(where: { $0 === area }) { pageTrackingAside.append(area) }
        }
    }

    /// An area of WebKit's own that follows the pointer for the page (its `WKMouseTrackingObserver`'s). Not a view's,
    /// and not AppKit's for a tooltip (`NSToolTipManager`'s): one of those put aside and back after WebKit replaced the
    /// tooltip (another title under the pointer) pointed at a tooltip already freed, and AppKit crashed going through
    /// them (`trackingRectOfToolTip`, in 0.9.5 and 0.9.8).
    static func followsPointerForPage(_ area: NSTrackingArea) -> Bool {
        guard let owner = area.owner, !(owner is NSView), !area.options.isDisjoint(with: [.mouseMoved, .mouseEnteredAndExited]) else { return false }
        return NSStringFromClass(type(of: owner)).hasPrefix("WK")
    }

    private func bringPageTrackingBack() {
        guard !pageTrackingAside.isEmpty else { return }
        for area in pageTrackingAside where !trackingAreas.contains(where: { $0 === area }) { addTrackingArea(area) }
        pageTrackingAside = []
    }

    /// A move to far outside the page, once, and the pointer leaving it there, as WebKit hears it leave the page
    /// (a move far out alone goes unheard while the page has the keyboard): what it lit up under the pointer goes out.
    private func pointerLeftForCover(_ event: NSEvent) {
        guard !pointerOnCover else { return }
        pointerOnCover = true
        let far = NSPoint(x: -10_000, y: -10_000)
        if let away = NSEvent.mouseEvent(with: .mouseMoved, location: far, modifierFlags: event.modifierFlags, timestamp: event.timestamp,
                                         windowNumber: event.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0) {
            super.mouseMoved(with: away)
        }
        if let gone = NSEvent.enterExitEvent(with: .mouseExited, location: far, modifierFlags: event.modifierFlags, timestamp: event.timestamp,
                                             windowNumber: event.windowNumber, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil) {
            super.mouseExited(with: gone)
        }
    }

    /// Whether something else of the window lies over the page at this point (what a click there would reach), or
    /// Kavoom's own on the page itself, a selection's Translate button or card. WebKit's own views in the page are the
    /// page's. Wider than a control's `isCovered(at:)`, which minds only panels and the slid-out sidebar: Settings
    /// and Reader cover the page too.
    func pageIsCovered(at windowPoint: NSPoint) -> Bool {
        guard let frame = window?.contentView?.superview, let hit = frame.hitTest(frame.convert(windowPoint, from: nil)) else { return false }
        if hit === self { return false }
        if hit.isDescendant(of: self) { return madeSelectionTranslator?.holds(hit) == true }
        return true
    }

    // Keys (space, arrows, Page Down) and clicks (the scroll bar, a link to a heading) move the page too: the next
    // session save encodes where it is now (WindowManager).
    override func keyDown(with event: NSEvent) {
        // Escape closes the card of a selection's translation before the page hears it.
        if madeSelectionTranslator?.keyDown(event) == true { return }
        // Delete right after the layout was fixed as you typed takes the fix back instead.
        if layoutTyping.keyDown(event) { return }
        owner?.touched()
        // Read before the key goes in: a space that ends what an input method was composing isn't a typed space.
        let composing = (self as NSView as? NSTextInputClient)?.hasMarkedText() == true
        super.keyDown(with: event)
        layoutTyping.keyTyped(event, composing: composing)
    }

    /// The keyboard layout fixed as you type in the page's fields (`PageLayoutTyping`). A private window's keeps
    /// nothing once Kavoom quits.
    private(set) lazy var layoutTyping: PageLayoutTyping = {
        let typing = PageLayoutTyping(webView: self)
        typing.keepsWordsTakenBack = configuration.websiteDataStore.isPersistent
        return typing
    }()

    /// ⌘Z right after the layout was fixed as you typed takes the fix back, as Delete does, before the page's Undo.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if window?.firstResponder === self {
            if layoutTyping.undoKey(event) { return true }
            // A shortcut (Paste, Undo, Select All): what the keys typed isn't the word before the caret any more.
            if !event.modifierFlags.intersection([.command, .control]).isEmpty { layoutTyping.startOver() }
        }
        return super.performKeyEquivalent(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        owner?.touched()
        layoutTyping.startOver()
        if event.modifierFlags.contains(.control) { readSelectionForMenu() } else { selectionTranslator.pressed(event) }
        super.mouseDown(with: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        readSelectionForMenu()
        super.rightMouseDown(with: event)
    }

    /// Selected text at right-click, for the menu (#234). Read before the page gets the click, so it arrives before
    /// the menu the page sends after handling it.
    private var menuSelection: String?

    private func readSelectionForMenu() {
        menuSelection = nil
        runOwnScript(Self.selectionScript) { [weak self] result in
            MainActor.assumeIsolated {
                if case .success(let text) = result { self?.menuSelection = text as? String }
            }
        }
    }

    /// Read in Kavoom's world so the page can't fake it; falls back to the focused frame's selection when that frame
    /// is same-site.
    static let selectionScript = """
    (() => {
      let text = getSelection().toString();
      if (!text) {
        try {
          const frame = document.activeElement;
          if (frame && frame.contentWindow) text = frame.contentWindow.getSelection().toString();
        } catch (e) {}
      }
      return text;
    })()
    """

    /// When the last click in the page ended (system uptime). WebKit reports a click on the key icon in a sign-in
    /// field a moment after; a page can't make one of these.
    private(set) var lastClickUp: TimeInterval = -.infinity

    override func mouseUp(with event: NSEvent) {
        lastClickUp = ProcessInfo.processInfo.systemUptime
        super.mouseUp(with: event)
        madeSelectionTranslator?.released(event)
    }

    /// Three-finger swipes, for Macs set to swipe between pages that way: these come as swipe events, not scrolls.
    override func swipe(with event: NSEvent) {
        // In a split, the page swiped is the one that goes, and the one you're in from now on (#170).
        if event.deltaX > 0, let owner, owner.canGoBackOrReturn { owner.host?.tabWantsFocus(owner); owner.goBack(); return }
        if event.deltaX < 0, owner?.canGoForward ?? canGoForward {
            if let owner { owner.host?.tabWantsFocus(owner); owner.goForward() } else { goForward() }
            return
        }
        super.swipe(with: event)
    }
    /// Set by a context menu item right before WebKit asks this page for a new web view. WebKit asks the page first,
    /// so on a busy page (a forum's long topic list) the request can come well after the item was chosen: the choice
    /// waits for it, a few seconds at most, rather than going and leaving the request to look like a pop-up nobody
    /// clicked for. It belongs to the page it was chosen on: another tab's pop-up in that time is still a pop-up.
    private static var pending: (disposition: OpenDisposition, source: Source, until: Date)?
    private struct Source { weak var value: WKWebView? }

    /// The disposition chosen in this page's menu, while its request is still to come.
    static func pendingDisposition(for webView: WKWebView?) -> OpenDisposition? {
        guard let pending, let webView, pending.source.value === webView, Date() < pending.until else { return nil }
        return pending.disposition
    }

    /// The same, used up: the new web view it was for is being made.
    static func takePendingDisposition(for webView: WKWebView?) -> OpenDisposition? {
        guard let disposition = pendingDisposition(for: webView) else { return nil }
        pending = nil
        return disposition
    }

    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        // Extensions' own items ("Translate this page", "Save to Notion") go at the end.
        if #available(macOS 15.4, *), let owner { owner.extensionHost?.addMenuItems(for: owner, to: menu) }
        for item in menu.items {
            switch item.identifier?.rawValue {
            case "WKMenuItemIdentifierOpenLinkInNewWindow":
                item.title = String(localized: "Open Link in New Tab", comment: "Item in a page's right-click menu.")
                let peek = NSMenuItem(title: String(localized: "Open Link in Peek", comment: "Item in a page's right-click menu. Peek is Kavoom's preview of a link over the page."), action: #selector(openInPeek(_:)), keyEquivalent: "")
                peek.target = self
                peek.representedObject = item
                if let index = menu.items.firstIndex(of: item) { menu.insertItem(peek, at: index + 1) }
                let original = item
                let tabItem = NSMenuItem(title: original.title, action: #selector(openInNewTab(_:)), keyEquivalent: "")
                tabItem.target = self
                tabItem.representedObject = original
                if let index = menu.items.firstIndex(of: original) {
                    menu.removeItem(at: index)
                    menu.insertItem(tabItem, at: index)
                    // Below Peek: a new window, and a private one.
                    for (offset, (title, selector)) in [(String(localized: "Open Link in New Window", comment: "Item in a page's right-click menu."), #selector(openInNewWindow(_:))),
                                                        (String(localized: "Open Link in Private Window", comment: "Item in a page's right-click menu."), #selector(openInPrivateWindow(_:)))].enumerated() {
                        let windowItem = NSMenuItem(title: title, action: selector, keyEquivalent: "")
                        windowItem.target = self
                        windowItem.representedObject = original
                        menu.insertItem(windowItem, at: min(index + 2 + offset, menu.items.count))
                    }
                }
            case "WKMenuItemIdentifierOpenImageInNewWindow":
                item.title = String(localized: "Open Image in New Tab", comment: "Item in a page's right-click menu.")
            case "WKMenuItemIdentifierOpenMediaInNewWindow":
                item.title = String(localized: "Open Video in New Tab", comment: "Item in a page's right-click menu.")
            case "WKMenuItemIdentifierOpenFrameInNewWindow":
                item.isHidden = true
            case "WKMenuItemIdentifierSearchWeb":
                // Searches with the engine you chose in Settings, in a new tab, not always Google in Safari.
                item.title = String(localized: "Search with \(Library.shared.searchEngine.name)", comment: "Item in a page's right-click menu. The placeholder is the search engine's name, like “Google”.")
                item.action = #selector(searchSelection(_:))
                item.target = self
            default:
                break
            }
        }
        addOpenSelection(to: menu)
        addFixLayout(to: menu)
        // Only in a browser window's page, which does the translating; not Kavoom Mini's or a web app's.
        if let owner, WindowManager.shared.controller(for: window) != nil { Self.addTranslate(to: menu, for: owner, target: self, action: #selector(translatePage(_:))) }
        Self.addAutoFill(to: menu)
        Self.placeInspectElementLast(in: menu)
        #if DEBUG
        // What the page's menu holds, with submenus and actions (AutoFill › Passwords… in a field), for scripts.
        debugLog("webmenu " + Self.debugDescribe(menu))
        #endif
    }

    static let openSelectionIdentifier = "KavoomOpenSelection"
    static let fixLayoutIdentifier = "KavoomFixLayout"

    /// In a field (a menu with Paste), a selection or the misspelled word you clicked whose other keyboard layout's
    /// reading is real words where it isn't ("ghbdtn" for "привет") gets Fix Layout at the top (`PageLayoutFix`). The
    /// word is the one Look Up names, which WebKit selected for the click; no Look Up, as in a password field, no item.
    private func addFixLayout(to menu: NSMenu) {
        guard menu.items.contains(where: { $0.identifier?.rawValue == "WKMenuItemIdentifierPaste" }),
              let text = Self.lookUpText(in: menu), let fixed = PageLayoutFix.offer(for: text) else { return }
        let item = NSMenuItem(title: String(localized: "Fix Layout: \(fixed)", comment: "Item in a page's right-click menu over a word or selection typed with the wrong keyboard layout on: puts in the same keys typed in your other layout, like “привет” for “ghbdtn”."),
                              action: #selector(fixLayout(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = [text, fixed]
        item.identifier = NSUserInterfaceItemIdentifier(Self.fixLayoutIdentifier)
        menu.insertItem(item, at: 0)
        if menu.items.count > 1, !menu.items[1].isSeparatorItem { menu.insertItem(.separator(), at: 1) }
    }

    /// The text WebKit's Look Up item names (Look Up “ghbdtn”), unless it's cut short. In the quotes of the language
    /// Kavoom speaks, which WebKit's own menu follows: «ghbdtn», „ghbdtn“.
    static func lookUpText(in menu: NSMenu) -> String? {
        guard let title = menu.items.first(where: { $0.identifier?.rawValue == "WKMenuItemIdentifierLookUp" })?.title,
              let open = title.firstIndex(where: { "“«„「『‹\"".contains($0) }),
              let close = title.lastIndex(where: { "”»“」』›\"".contains($0) }), open < close else { return nil }
        let text = title[title.index(after: open)..<close].trimmingCharacters(in: .whitespaces)
        return text.isEmpty || text.hasSuffix("…") ? nil : text
    }

    @objc private func fixLayout(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? [String], pair.count == 2 else { return }
        Task { await PageLayoutFix.replace(pair[0], with: pair[1], in: self) }
    }

    /// Edit › Transformations › Fix Keyboard Layout: the selection in the field you're typing in, or the word before
    /// the caret, retyped with your other layout's keys (`PageLayoutFix`).
    @objc func fixKeyboardLayout(_ sender: Any?) {
        Task {
            // Nothing to fix (no field, a password field, nothing before the caret): the Mac's beep, as for any
            // command with nothing to act on.
            let fixed = await PageLayoutFix.fix(in: self)
            if !fixed { NSSound.beep() }
        }
    }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(fixKeyboardLayout(_:)) { return url != nil }
        return super.validateUserInterfaceItem(item)
    }

    /// A selected web address that isn't a link ("example.com" in a post) gets Open and Open in New Tab at the top,
    /// like Chrome's Go to (#234). Browser windows only.
    private func addOpenSelection(to menu: NSMenu) {
        guard menu.items.contains(where: { $0.identifier?.rawValue == "WKMenuItemIdentifierSearchWeb" }),
              !menu.items.contains(where: { $0.identifier?.rawValue == "WKMenuItemIdentifierOpenLink" }),
              WindowManager.shared.controller(for: window) != nil,
              let text = selectedText(in: menu), let destination = CommandRanker.destination(fromSelection: text) else { return }
        let items = [Self.openSelectionItem(String(localized: "Open", comment: "Item in a page's right-click menu over selected text that's a web address, not a link: opens it in this tab."), destination: destination, target: self, action: #selector(openSelection(_:))),
                     Self.openSelectionItem(String(localized: "Open in New Tab", comment: "Item in a page's right-click menu over selected text that's a web address, not a link: opens it in a new tab."), destination: destination, target: self, action: #selector(openSelectionInNewTab(_:)))]
        for (index, item) in items.enumerated() { menu.insertItem(item, at: index) }
        if menu.items.count > items.count, !menu.items[items.count].isSeparatorItem { menu.insertItem(.separator(), at: items.count) }
    }

    private static func openSelectionItem(_ title: String, destination: CommandRanker.Destination, target: AnyObject, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = target
        item.representedObject = destination
        item.identifier = NSUserInterfaceItemIdentifier(openSelectionIdentifier)
        item.toolTip = destination.url.absoluteString
        return item
    }

    /// The selection read at click start, if it still matches WebKit's Look Up item (which truncates with …). A click
    /// that selected a word instead gets no Open.
    private func selectedText(in menu: NSMenu) -> String? {
        defer { menuSelection = nil }
        guard let text = menuSelection?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        guard let lookUp = menu.items.first(where: { $0.identifier?.rawValue == "WKMenuItemIdentifierLookUp" }) else { return text }
        return Self.lookUpTitle(lookUp.title, names: text) ? text : nil
    }

    /// Matches Look Up “example.com” or a truncated “A long sel…”.
    nonisolated static func lookUpTitle(_ title: String, names text: String) -> Bool {
        guard let open = title.firstIndex(of: "“"), let close = title.lastIndex(of: "”"), open < close else { return false }
        let named = String(title[title.index(after: open)..<close]).trimmingCharacters(in: .whitespacesAndNewlines)
        let squeezed = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if named == squeezed || named == text { return true }
        guard named.hasSuffix("…") else { return false }
        let start = named.dropLast().trimmingCharacters(in: .whitespaces)
        return !start.isEmpty && (squeezed.hasPrefix(start) || text.hasPrefix(start))
    }

    @objc private func openSelection(_ sender: NSMenuItem) {
        guard let destination = sender.representedObject as? CommandRanker.Destination, let owner else { return }
        owner.load(destination.url, by: .page, httpFallback: destination.httpFallback)
    }

    @objc private func openSelectionInNewTab(_ sender: NSMenuItem) {
        guard let destination = sender.representedObject as? CommandRanker.Destination, let controller = WindowManager.shared.controller(for: window) else { return }
        controller.open(destination.url, disposition: .backgroundTab, opener: owner, allowSwitch: false, by: .page, httpFallback: destination.httpFallback)
    }

    #if DEBUG
    static func debugDescribe(_ menu: NSMenu) -> String {
        menu.items.map { item in
            if item.isSeparatorItem { return "-" }
            let action = item.action.map { NSStringFromSelector($0) } ?? ""
            let sub = item.submenu.map { " [" + debugDescribe($0) + "]" } ?? ""
            return "\(item.title){\(action)}\(item.isHidden ? "(hidden)" : "")\(sub)"
        }.joined(separator: " | ")
    }
    #endif

    /// A field's menu (one with Paste) gets the Mac's AutoFill submenu, Contact…, Passwords… and Credit Card…, as in
    /// Safari: the same items as Edit › AutoFill. Chosen with the cursor in the page's field, macOS opens its AutoFill
    /// panel there, knowing the page's site, and fills what you pick into it. WebKit's own menu doesn't have it.
    static func addAutoFill(to menu: NSMenu, from mainMenu: NSMenu? = NSApp.mainMenu) {
        guard let paste = menu.items.firstIndex(where: { $0.identifier?.rawValue == "WKMenuItemIdentifierPaste" }),
              !hasItem(SystemAutoFillPanel.command, in: menu),
              let source = mainMenu.flatMap({ autoFillItem(in: $0) }), let items = source.submenu?.items else { return }
        // Copies: an item belongs to one menu only.
        let autoFill = NSMenuItem(title: source.title, action: nil, keyEquivalent: "")
        autoFill.submenu = NSMenu(title: source.title)
        items.compactMap { $0.copy() as? NSMenuItem }.forEach { autoFill.submenu?.addItem($0) }
        menu.insertItem(.separator(), at: paste + 1)
        menu.insertItem(autoFill, at: paste + 2)
        if paste + 3 < menu.items.count, !menu.items[paste + 3].isSeparatorItem { menu.insertItem(.separator(), at: paste + 3) }
    }

    /// The menu bar's AutoFill submenu (AppKit puts it in the Edit menu, in the Mac's language).
    private static func autoFillItem(in menu: NSMenu) -> NSMenuItem? {
        for item in menu.items {
            guard let submenu = item.submenu else { continue }
            if submenu.items.contains(where: { $0.action == SystemAutoFillPanel.command }) { return item }
            if let found = autoFillItem(in: submenu) { return found }
        }
        return nil
    }

    private static func hasItem(_ action: Selector, in menu: NSMenu) -> Bool {
        menu.items.contains { $0.action == action || $0.submenu.map { hasItem(action, in: $0) } == true }
    }

    /// The page's own menu (Back, Forward, Reload) has Translate to English under Reload, as in Chrome, or Show
    /// Original once it's translated (#218). It's there whatever language the page seemed to be in.
    static func addTranslate(to menu: NSMenu, for tab: Tab, target: AnyObject?, action: Selector) {
        guard PageTranslator.offersTranslation(tab),
              let reload = menu.items.firstIndex(where: { $0.identifier?.rawValue == "WKMenuItemIdentifierReload" }) else { return }
        let item = NSMenuItem(title: PageTranslator.menuTitle(translated: tab.isTranslated), action: action, keyEquivalent: "")
        item.target = target
        item.identifier = NSUserInterfaceItemIdentifier(translateItemIdentifier)
        menu.insertItem(item, at: reload + 1)
    }

    static let translateItemIdentifier = "KavoomTranslatePage"

    @objc private func translatePage(_ sender: NSMenuItem) {
        guard let owner, let controller = WindowManager.shared.controller(for: window) else { return }
        controller.translatePage(tab: owner)
    }

    /// WebKit's Inspect Element stays the menu's last item, below extensions' own, where Chrome keeps it.
    static func placeInspectElementLast(in menu: NSMenu) {
        guard let inspect = menu.items.first(where: { $0.identifier?.rawValue == "WKMenuItemIdentifierInspectElement" }),
              inspect !== menu.items.last else { return }
        menu.removeItem(inspect)
        // The separator it had above it went with nothing; one goes above it at the end instead.
        while menu.items.last?.isSeparatorItem == true { menu.removeItem(at: menu.items.count - 1) }
        var index = 1
        while index < menu.items.count {
            if menu.items[index].isSeparatorItem, menu.items[index - 1].isSeparatorItem { menu.removeItem(at: index) } else { index += 1 }
        }
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        menu.addItem(inspect)
    }

    @objc private func openInPeek(_ sender: NSMenuItem) {
        trigger(sender.representedObject as? NSMenuItem, disposition: .peek)
    }

    @objc private func openInNewTab(_ sender: NSMenuItem) {
        trigger(sender.representedObject as? NSMenuItem, disposition: .backgroundTab)
    }

    @objc private func openInNewWindow(_ sender: NSMenuItem) {
        trigger(sender.representedObject as? NSMenuItem, disposition: .newWindow)
    }

    @objc private func openInPrivateWindow(_ sender: NSMenuItem) {
        trigger(sender.representedObject as? NSMenuItem, disposition: .privateWindow)
    }

    @objc private func searchSelection(_ sender: NSMenuItem) {
        runOwnScript("window.getSelection().toString()") { [weak self] answer in
            let result = try? answer.get()
            MainActor.assumeIsolated {
                guard let self, let text = (result as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty,
                      let controller = WindowManager.shared.controller(for: self.window) else { return }
                controller.open(Library.shared.searchEngine.searchURL(text), disposition: .foregroundTab, opener: self.owner, allowSwitch: false)
            }
        }
    }

    private func trigger(_ original: NSMenuItem?, disposition: OpenDisposition) {
        guard let original, let action = original.action else { return }
        BrowserWebView.pending = (disposition, Source(value: self), Date().addingTimeInterval(3))
        NSApp.sendAction(action, to: original.target, from: original)
    }

    // MARK: Held still

    /// Held still by its tab (`Tab.freeze`).
    private(set) var isFrozen = false

    private static let suspendPage = NSSelectorFromString("_suspendPage:")
    private static let resumePage = NSSelectorFromString("_resumePage:")
    private typealias WithResult = @convention(c) (AnyObject, Selector, @escaping @convention(block) (Bool) -> Void) -> Void

    /// WebKit can hold a page still (not public API): false where it can't.
    var canFreeze: Bool { responds(to: Self.suspendPage) && responds(to: Self.resumePage) }

    /// WebKit has been told to hold it, a moment after `freeze` (`settle`).
    private var isSuspended = false
    private var freezeCount = 0

    /// Holds the page still: its scripts, timers and animations stop where they are. `done` says whether WebKit did.
    func freeze(_ done: @escaping @MainActor (Bool) -> Void) {
        guard canFreeze, !isFrozen else { done(false); return }
        freezeCount += 1
        let count = freezeCount
        settle { [weak self] in
            // Let go meanwhile, it was never held.
            guard let self, self.isFrozen, self.freezeCount == count else { return }
            self.isSuspended = true
            unsafeBitCast(self.method(for: Self.suspendPage), to: WithResult.self)(self, Self.suspendPage) { ok in
                MainActor.assumeIsolated { done(ok) }
            }
        }
        isFrozen = true
    }

    // MARK: Standing still under a swipe

    /// Drawing nothing new where it's on screen, while a swipe takes it away (`Tab.standStill`).
    private(set) var standsStill = false

    /// Tells WebKit the page is out of sight, while its layers stay on screen as they were: it draws no more frames, and
    /// everything else goes on. Not `freeze`: WebKit puts a page it holds still away as if you had left it, which cuts off
    /// what it's receiving (a chat's answer, a WebSocket) and has many a site reload as it comes back (measured
    /// 2026-12-27). Here the site hears only that it's hidden, as it would a moment later, once the swipe lands.
    func standStill(_ still: Bool) {
        guard still != standsStill, !isFrozen else { return }
        standsStill = still
        // WebKit asks again whether its view can be seen (`isHiddenOrHasHiddenAncestor`).
        if still { viewDidHide() } else { viewDidUnhide() }
        holdPicture(still)
    }

    /// Standing still, the page is one picture to the window server, drawn once: put together anew from its layers under
    /// a fade, frame after frame, a page of hundreds of them (or with a header that blurs what's under it) cost a swipe a
    /// third of its frames on a 5K screen. Its own animations, which run in the window server whatever the page does, stop
    /// with it, or the picture would be out of date on every frame; going on, they are where they would have been.
    private func holdPicture(_ still: Bool) {
        guard let layer else { return }
        Tokens.Motion.withoutAnimation {
            layer.timeOffset = still ? layer.convertTime(CACurrentMediaTime(), from: nil) : 0
            layer.speed = still ? 0 : 1
            layer.rasterizationScale = pixelScale
            layer.shouldRasterize = still
        }
    }

    override var isHiddenOrHasHiddenAncestor: Bool { standsStill || super.isHiddenOrHasHiddenAncestor }

    /// Once the page owes WebKit no frame. WebKit tells a page the screen refreshed and waits for its frame or a word
    /// that there's none; one held still in between, by Kavoom or by WebKit itself as it's out of sight, says neither until
    /// it goes on, and the screen's clock wakes Kavoom on every frame meanwhile, 120 times a second for each such page
    /// (measured 2026-12-23). A script that only waits keeps the page's process going long enough to hand over what
    /// it owes. A page that doesn't answer in time is let be: a busy one costs more than the clock.
    func settle(_ done: @escaping @MainActor () -> Void = {}) {
        var isDone = false
        let finish: @MainActor () -> Void = {
            guard !isDone else { return }
            isDone = true
            done()
        }
        // With no user gesture: a page you only left mustn't take it for a click (sound that starts itself, pop-ups).
        runOwnScript("await new Promise((done) => setTimeout(done, 500))", asFunction: true, world: Self.settleWorld) { _ in finish() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { MainActor.assumeIsolated { finish() } }
    }

    private static let settleWorld = WKContentWorld.world(name: "mn-settle")
    private var settleWork: [DispatchWorkItem] = []

    /// The same a moment after the page went out of sight, for one that isn't held still soon (a favorite, a page in a
    /// window behind others); and again later, for one still loading then.
    func settleOutOfSight() {
        settleWork.forEach { $0.cancel() }
        settleWork = [2, 6, 15].map { delay in
            let work = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, !self.isFrozen, self.window?.occlusionState.contains(.visible) != true, self.url != nil else { return }
                    self.settle()
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
            return work
        }
    }

    /// Lets a page held still go on, as it was. WebKit takes calls on it again at once, before it says it has; `done`
    /// says whether it did (not for one whose process has ended, held still for good).
    func unfreeze(_ done: (@MainActor (Bool) -> Void)? = nil) {
        guard isFrozen else { return }
        isFrozen = false
        guard isSuspended else { done?(true); return }
        isSuspended = false
        unsafeBitCast(method(for: Self.resumePage), to: WithResult.self)(self, Self.resumePage) { ok in
            MainActor.assumeIsolated { done?(ok) }
        }
    }

    // A page sets its own cursor as the pointer moves over it. Whenever the window's views change under a still
    // pointer (a page loading ahead, a row updating), AppKit sends a cursor update to the view under it, and one passed
    // on reached the window, which sets the arrow: the hand over a link flickered to an arrow until the pointer moved.
    #if DEBUG
    static var debugCursorUpdates = 0
    /// Testing builds: each page leaving or coming into a window, logged (`pagemoves on`).
    static var logsWindowMoves = false
    #endif
    override func cursorUpdate(with event: NSEvent) {
        #if DEBUG
        Self.debugCursorUpdates += 1
        #endif
    }

    // WebKit raises an exception on nearly every call to a page it holds still, which ends the app. Kavoom keeps a frozen
    // page out of reach (its tab has no web view meanwhile), and each call here lets the page go on first, for
    // whatever still holds it (a page script's list of pages, an extension).
    func goesOn() {
        guard isFrozen else { return }
        #if DEBUG
        debugLog("goesOn \(owner?.url?.host() ?? "?") from \(Thread.callStackSymbols.dropFirst(2).prefix(4).map { $0.split(separator: " ", omittingEmptySubsequences: true).dropFirst(3).joined(separator: " ") })")
        #endif
        if owner?.thaw(self) != true { unfreeze() }
    }

    override func evaluateJavaScript(_ javaScriptString: String, completionHandler: (@MainActor (Any?, (any Error)?) -> Void)? = nil) {
        goesOn()
        super.evaluateJavaScript(javaScriptString, completionHandler: completionHandler)
    }
    override func __evaluateJavaScript(_ javaScriptString: String, inFrame frame: WKFrameInfo?, in contentWorld: WKContentWorld, completionHandler: (@MainActor (Any?, (any Error)?) -> Void)? = nil) {
        goesOn()
        super.__evaluateJavaScript(javaScriptString, inFrame: frame, in: contentWorld, completionHandler: completionHandler)
    }
    override func __callAsyncJavaScript(_ functionBody: String, arguments: [String: Any]? = nil, inFrame frame: WKFrameInfo?, in contentWorld: WKContentWorld, completionHandler: (@MainActor (Any?, (any Error)?) -> Void)? = nil) {
        goesOn()
        super.__callAsyncJavaScript(functionBody, arguments: arguments, inFrame: frame, in: contentWorld, completionHandler: completionHandler)
    }
    override func load(_ request: URLRequest) -> WKNavigation? { goesOn(); return super.load(request) }
    override func loadHTMLString(_ string: String, baseURL: URL?) -> WKNavigation? { goesOn(); return super.loadHTMLString(string, baseURL: baseURL) }
    override func loadFileURL(_ URL: URL, allowingReadAccessTo readAccessURL: URL) -> WKNavigation? {
        goesOn()
        return super.loadFileURL(URL, allowingReadAccessTo: readAccessURL)
    }
    override func loadFileRequest(_ request: URLRequest, allowingReadAccessTo readAccessURL: URL) -> WKNavigation {
        goesOn()
        return super.loadFileRequest(request, allowingReadAccessTo: readAccessURL)
    }
    override func loadSimulatedRequest(_ request: URLRequest, response: URLResponse, responseData data: Data) -> WKNavigation {
        goesOn()
        return super.loadSimulatedRequest(request, response: response, responseData: data)
    }
    override func loadSimulatedRequest(_ request: URLRequest, responseHTML string: String) -> WKNavigation {
        goesOn()
        return super.loadSimulatedRequest(request, responseHTML: string)
    }
    override func go(to item: WKBackForwardListItem) -> WKNavigation? { goesOn(); return super.go(to: item) }
    override func goBack() -> WKNavigation? { goesOn(); return super.goBack() }
    override func goForward() -> WKNavigation? { goesOn(); return super.goForward() }
    override func reload() -> WKNavigation? { goesOn(); return super.reload() }
    override func reloadFromOrigin() -> WKNavigation? { goesOn(); return super.reloadFromOrigin() }
    override func stopLoading() { goesOn(); super.stopLoading() }
    override func pauseAllMediaPlayback(completionHandler: (@MainActor () -> Void)? = nil) {
        goesOn()
        super.pauseAllMediaPlayback(completionHandler: completionHandler)
    }
    override func setAllMediaPlaybackSuspended(_ suspended: Bool, completionHandler: (@MainActor () -> Void)? = nil) {
        goesOn()
        super.setAllMediaPlaybackSuspended(suspended, completionHandler: completionHandler)
    }
    override func closeAllMediaPresentations(completionHandler: (@MainActor () -> Void)? = nil) {
        goesOn()
        super.closeAllMediaPresentations(completionHandler: completionHandler)
    }
    override func requestMediaPlaybackState(completionHandler: @escaping @MainActor (WKMediaPlaybackState) -> Void) {
        goesOn()
        super.requestMediaPlaybackState(completionHandler: completionHandler)
    }
    override func setCameraCaptureState(_ state: WKMediaCaptureState, completionHandler: (@MainActor () -> Void)? = nil) {
        goesOn()
        super.setCameraCaptureState(state, completionHandler: completionHandler)
    }
    override func setMicrophoneCaptureState(_ state: WKMediaCaptureState, completionHandler: (@MainActor () -> Void)? = nil) {
        goesOn()
        super.setMicrophoneCaptureState(state, completionHandler: completionHandler)
    }
    override func takeSnapshot(with snapshotConfiguration: WKSnapshotConfiguration?, completionHandler: @escaping @MainActor (NSImage?, (any Error)?) -> Void) {
        goesOn()
        super.takeSnapshot(with: snapshotConfiguration, completionHandler: completionHandler)
    }
    override func startDownload(using request: URLRequest, completionHandler: @escaping @MainActor (WKDownload) -> Void) {
        goesOn()
        super.startDownload(using: request, completionHandler: completionHandler)
    }
    override func resumeDownload(fromResumeData resumeData: Data, completionHandler: @escaping @MainActor (WKDownload) -> Void) {
        goesOn()
        super.resumeDownload(fromResumeData: resumeData, completionHandler: completionHandler)
    }
    override func setMagnification(_ magnification: CGFloat, centeredAt point: CGPoint) {
        goesOn()
        super.setMagnification(magnification, centeredAt: point)
    }
    override var magnification: CGFloat {
        get { super.magnification }
        set { goesOn(); super.magnification = newValue }
    }
    override var pageZoom: CGFloat {
        get { super.pageZoom }
        set { goesOn(); super.pageZoom = newValue }
    }
    override var customUserAgent: String? {
        get { super.customUserAgent }
        set { goesOn(); super.customUserAgent = newValue }
    }
    override var mediaType: String? {
        get { super.mediaType }
        set { goesOn(); super.mediaType = newValue }
    }
    override var isInspectable: Bool {
        get { super.isInspectable }
        set { goesOn(); super.isInspectable = newValue }
    }
    override var interactionState: Any? {
        get { super.interactionState }
        set { goesOn(); super.interactionState = newValue }
    }
    /// What Kavoom sets by key: the view scale (`PageCardView.apply`) among them.
    nonisolated override func setValue(_ value: Any?, forKey key: String) {
        if Thread.isMainThread { MainActor.assumeIsolated { goesOn() } }
        super.setValue(value, forKey: key)
    }
}

// MARK: - Pictures of the window

extension WKWebView {
    private static let windowPicture = NSSelectorFromString("_windowSnapshotInRect:withOptions:")

    /// What its window shows in `rect` (on screen, y running down from the top of the main screen), as the window
    /// server has it: the page's own pixels included, had at once (in about a frame), where `takeSnapshot` answers
    /// later. Not public API: nil where WebKit doesn't have it.
    func windowPicture(of rect: NSRect) -> NSImage? {
        guard window != nil, responds(to: Self.windowPicture) else { return nil }
        typealias Take = @convention(c) (AnyObject, Selector, CGRect, UInt32) -> NSImage?
        return unsafeBitCast(method(for: Self.windowPicture), to: Take.self)(self, Self.windowPicture, rect, 0)
    }

    private typealias CaptureWindow = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
    /// What `windowPicture` asks the window server for, asked directly (CGWindowListCreateImage, which the SDK hides):
    /// it only wants the window's number, so it can wait for the answer off the main thread.
    nonisolated private static let captureWindow: CaptureWindow? =
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage").map { unsafeBitCast($0, to: CaptureWindow.self) }

    #if DEBUG
    /// Debug: `rect` of a window as it's on screen, from any thread.
    nonisolated static func debugCapture(_ rect: CGRect, window: Int) -> CGImage? { captureWindow?(rect, 1 << 3, UInt32(window), 1 << 0 | 1 << 3)?.takeRetainedValue() }
    #endif

    /// `windowPicture`, had off the main thread, which it otherwise holds for one to three frames (the window server
    /// answers when it has drawn): `done` with it a moment later, nil where there's none.
    func windowPictureSoon(of rect: NSRect, _ done: @escaping @MainActor (NSImage?) -> Void) {
        guard let window, window.windowNumber > 0, let capture = Self.captureWindow else { done(windowPicture(of: rect)); return }
        let number = UInt32(window.windowNumber), size = rect.size
        DispatchQueue.global(qos: .userInteractive).async {
            // The one window (kCGWindowListOptionIncludingWindow), without its shadow, at the screen's own pixels.
            let image = capture(rect, 1 << 3, number, 1 << 0 | 1 << 3)?.takeRetainedValue()
            DispatchQueue.main.async { MainActor.assumeIsolated { done(image.map { NSImage(cgImage: $0, size: size) }) } }
        }
    }

    private static let afterPresentation = NSSelectorFromString("_doAfterNextPresentationUpdate:")

    /// `done` once what the page draws next is on screen (WebKit draws it, then shows it). False where WebKit doesn't
    /// have it (not public API), and `done` isn't called.
    @discardableResult
    func afterNextPresentation(_ done: @escaping @MainActor () -> Void) -> Bool {
        guard responds(to: Self.afterPresentation) else { return false }
        (self as? BrowserWebView)?.goesOn()
        typealias After = @convention(c) (AnyObject, Selector, @escaping @convention(block) () -> Void) -> Void
        unsafeBitCast(method(for: Self.afterPresentation), to: After.self)(self, Self.afterPresentation) {
            MainActor.assumeIsolated { done() }
        }
        return true
    }
}

// MARK: - Picture in picture

/// WebKit floats a page's main playing video through a method it doesn't publish; Safari's own button uses it.
/// Every use checks it's there first, so if it goes away the page's own button still works (WebKitSetup turns the
/// page-facing Picture in Picture on).
extension WKWebView {
    private static let canToggle = NSSelectorFromString("_canTogglePictureInPicture")
    private static let isActive = NSSelectorFromString("_isPictureInPictureActive")
    private static let toggle = NSSelectorFromString("_togglePictureInPicture")

    private func flag(_ selector: Selector) -> Bool {
        guard responds(to: selector) else { return false }
        typealias Getter = @convention(c) (AnyObject, Selector) -> Bool
        return unsafeBitCast(method(for: selector), to: Getter.self)(self, selector)
    }

    /// True when the page has a playing video that can float.
    var canTogglePictureInPicture: Bool { responds(to: Self.toggle) && flag(Self.canToggle) }
    var isPictureInPictureActive: Bool { flag(Self.isActive) }

    func togglePictureInPicture() {
        guard canTogglePictureInPicture || isPictureInPictureActive else { return }
        (self as? BrowserWebView)?.goesOn()
        perform(Self.toggle)
        PictureInPicture.floatSoon()
    }
}

enum PictureInPicture {
    private static let key = "PictureInPictureFollowsTabs"
    /// A playing video follows you in the window's mini player when you switch to another tab (`MiniPlayer`). On
    /// unless turned off in Settings. The key is from when it floated in Picture in Picture, kept so the choice stays.
    static var followsTabs: Bool {
        get { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    /// WebKit's Picture in Picture window (`PIPPanel`), in any app but Safari, comes up as an ordinary window: at the
    /// normal level, on the one desktop it opened on, so it went behind the next app you switched to and stayed
    /// behind when you changed desktops (#210). Each one is lifted to float as Safari's does, over every app, on
    /// every desktop and beside full screen windows, until it's closed.
    static func floatPanels() {
        for window in NSApp.windows where isPanel(window) { float(window) }
    }

    /// `floatPanels` now and again in a moment: WebKit makes the window a little after the video asks for it.
    static func floatSoon() {
        floatPanels()
        for delay in [0.3, 1.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated { floatPanels() } }
        }
    }

    nonisolated static func isPanel(_ window: NSWindow) -> Bool { isPanel(className: NSStringFromClass(type(of: window))) }
    nonisolated static func isPanel(className: String) -> Bool { className.hasSuffix("PIPPanel") }

    /// What the window may do as it floats: join every desktop and sit beside full screen windows; never move to
    /// one desktop alone, nor stay on one.
    nonisolated static func floatingBehavior(from current: NSWindow.CollectionBehavior) -> NSWindow.CollectionBehavior {
        var behavior = current
        behavior.subtract([.moveToActiveSpace, .stationary, .managed])
        behavior.formUnion([.canJoinAllSpaces, .fullScreenAuxiliary])
        return behavior
    }

    static func float(_ window: NSWindow) {
        let behavior = floatingBehavior(from: window.collectionBehavior)
        if window.collectionBehavior != behavior { window.collectionBehavior = behavior }
        if window.level < .floating { window.level = .floating }
        if window.hidesOnDeactivate { window.hidesOnDeactivate = false }
    }
}

/// Retires a web view (tab closed, slept or rebuilt): closes it on the next main-loop turn, then releases it. Never
/// freed inside a WebKit callback: on macOS 26.5 WebKit may be swapping the page into a new process and crashes if
/// the view is gone (#305, https://bugs.webkit.org/show_bug.cgi?id=316686). Closing first stops the page even if
/// something else still holds the view.
@MainActor
enum PageRetirement {
    private static var retiring: [WKWebView] = []

    static func retire(_ webView: WKWebView) {
        retiring.append(webView)
        guard retiring.count == 1 else { return }
        DispatchQueue.main.async { MainActor.assumeIsolated { closeRetired() } }
    }

    private static func closeRetired() {
        let going = retiring
        retiring = []
        going.forEach(close)
    }

    private static let closeSelector = NSSelectorFromString("_close")

    private static func close(_ webView: WKWebView) {
        guard webView.responds(to: closeSelector) else { return }
        typealias Close = @convention(c) (AnyObject, Selector) -> Void
        unsafeBitCast(webView.method(for: closeSelector), to: Close.self)(webView, closeSelector)
    }
}
