import AppKit

/// One result row: an icon, the title, quiet detail after it, and on the chosen row what Return does, with its key.
/// The chosen row is a soft wash of the space's accent, so you always see where Return goes.
final class CommandRowView: InteractiveView {
    private let icon = FaviconView()
    private let symbolView = NSImageView()
    private let title = Label("", font: Tokens.Font.row(), color: Tokens.Color.textPrimary)
    private let detail = Label("", font: Tokens.Font.body(), color: Tokens.Color.textTertiary)
    /// The sidebar's row size, for suggestions under the sidebar's address.
    var isCompact = false {
        didSet {
            guard oldValue != isCompact else { return }
            title.font = isCompact ? Tokens.Font.sidebarRow() : Tokens.Font.row()
            detail.font = isCompact ? Tokens.Font.small() : Tokens.Font.body()
            needsLayout = true
        }
    }
    private let action = Label("", font: Tokens.Font.small(), color: Tokens.Color.textSecondary)
    private let returnKey = KeyCap(symbol: "return")

    private var themeToken: SignalToken?

    override init(frame: NSRect) {
        super.init(frame: frame)
        // Its colors are the space's: worked out again once it's in a window, and when the space's look changes.
        themeToken = Brand.themeChanged.observe { [weak self] in self?.stateDidChange(animated: false) }
        layer?.cornerRadius = Tokens.Radius.row
        layer?.cornerCurve = .continuous
        symbolView.imageScaling = .scaleNone
        symbolView.contentTintColor = Tokens.Color.icon
        [icon, symbolView, title, detail, action, returnKey].forEach { addSubview($0) }
        setAccessibilityRole(.button)
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(_ result: CommandResult) {
        title.stringValue = result.title
        detail.stringValue = result.detail
        action.stringValue = result.actionLabel
        if let image = result.icon {
            icon.image = image
            icon.isHidden = false
            symbolView.isHidden = true
        } else {
            icon.isHidden = true
            symbolView.isHidden = false
            symbolView.image = Tokens.Symbol.image(result.symbol ?? "globe", size: Tokens.Symbol.row)
        }
        setAccessibilityRole(result.isActionable ? .button : .staticText)
        setAccessibilityLabel(result.detail.isEmpty ? result.title
                              : String(localized: "\(result.title), \(result.detail)", comment: "VoiceOver name of a command bar result: its title, then what's under it."))
        needsLayout = true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stateDidChange(animated: false)
    }

    /// Where a row's title starts, from the row's edge: the field's text lines up with it.
    static let titleX = CardRow.inset * 2 + Tokens.Metric.favicon

    override func layout() {
        super.layout()
        let inset = CardRow.inset
        let side = Tokens.Metric.favicon
        icon.frame = NSRect(x: inset, y: (bounds.height - side) / 2, width: side, height: side)
        symbolView.frame = icon.frame
        let hasAction = !action.stringValue.isEmpty
        action.isHidden = !(isSelected && hasAction)
        returnKey.isHidden = action.isHidden
        var right = bounds.width - inset
        // Every row with an action reserves its width, so titles don't shrink as the selection moves.
        if hasAction {
            let kw = returnKey.width, kh = Tokens.Metric.keyCapHeight
            returnKey.frame = NSRect(x: right - kw, y: round((bounds.height - kh) / 2), width: kw, height: kh)
            let w = action.textWidth
            action.frame = NSRect(x: returnKey.frame.minX - Tokens.Space.x2 - w, y: action.centeredY(in: bounds.height), width: w, height: action.lineHeight)
            right = action.frame.minX - Tokens.Space.x4
        }
        let x = Self.titleX - Label.inset
        let available = right - x
        let titleWidth = min(title.textWidth, detail.stringValue.isEmpty ? available : available * 0.62)
        title.frame = NSRect(x: x, y: title.centeredY(in: bounds.height), width: max(0, titleWidth), height: title.lineHeight)
        // On the title's baseline, though a size smaller.
        let lift = (title.font?.ascender ?? 0) - (detail.font?.ascender ?? 0)
        let detailX = title.frame.maxX + Tokens.Space.x2
        detail.frame = NSRect(x: detailX, y: title.frame.minY + round(lift), width: max(0, right - detailX), height: detail.lineHeight)
    }

    override func stateDidChange(animated: Bool) {
        // The chosen row in the neutral highlight, as a menu's; hover moves the choice, so it has no fill of its own.
        // The chosen row on a soft wash of the space's accent, its title in the space's ink; the rest stay plain.
        let theme = Brand.Theme.for(self)
        let fill: NSColor? = isSelected ? theme.accent.withAlphaComponent(isPressed ? 0.26 : 0.18) : nil
        layer?.set(backgroundColor: fill.map { cgColor($0) }, animated: false)
        title.textColor = isSelected ? theme.rowInk : Tokens.Color.textPrimary
        needsLayout = true
    }
}

/// Where the command bar opens: a browser window, Kavoom Mini, or Kavoom Mini's quick open. The bar looks and types
/// the same in each; the host says where it sits, what it ranks and what Return opens.
protocol CommandBarHost: AnyObject {
    var window: NSWindow? { get }
    /// Holds the bar and the layer that catches clicks around it, over the whole host.
    var commandBarOverlay: NSView { get }
    /// The page the bar centers over, in the overlay's coordinates.
    var commandBarPageFrame: NSRect { get }
    /// The address the bar opens over while editing it, or nil to center it over the page. `asked` is the one the
    /// caller named (a split pane's).
    func commandBarAnchor(asked: NSView?) -> NSView?
    /// Over a small field in a slim strip (Kavoom Mini's), the bar opens at that field's own size, inside the strip,
    /// rather than at the sidebar address's height, which would hang below the strip and cover what sits beside it.
    var commandBarFitsAnchor: Bool { get }
    /// The address the bar opens over is the field of the bar above the page (`TopBarView.pill`), Safari's way: the bar
    /// opens in it at its size, for ⌘T as for ⌘L or a click, its suggestions hanging below in the larger rows.
    var commandBarAnchorsInBar: Bool { get }
    /// The browser window's tabs, for open tabs among the results and for completing what you type; nil if there's none.
    var commandBarTabs: TabManager? { get }
    /// Browser windows: the bar can be dragged and keeps its place.
    var commandBarIsMovable: Bool { get }
    /// The profile whose history, favorites and open pages the bar suggests: the one of the space it's used in.
    var commandBarProfile: Profile { get }
    /// The page ⌘L edits.
    var commandBarTab: Tab? { get }
    /// The space whose accent the bar takes; nil in a private window.
    var commandBarSpace: SpaceInfo? { get }
    var commandBarIsPrivate: Bool { get }
    /// Puts away whatever else floats here before the bar opens.
    func commandBarWillShow()
    /// Typing goes back to the page.
    func commandBarRestoreFocus()
    /// Opens a chosen result itself; false leaves it to the bar, which opens it in the browser window's tabs.
    func commandBarOpen(_ kind: CommandResult.Kind, modifiers: NSEvent.ModifierFlags, editing: Bool) -> Bool
    /// The bar is gone from the screen, its exit finished.
    func commandBarDidHide()
    /// The bar opened over the address in the bar's capsule (⌘L), or somewhere else: what's under it stays out of sight
    /// only in the first case.
    func commandBarCoversAddress(_ covers: Bool)
    /// A new tab's page on screen, which the bar opens in: it's part of that page and moves with it.
    var commandBarNewTabPage: NewTabPageView? { get }
    /// Whether a click at this point (in the window's terms) goes past the bar to what's there: the sidebar slid out
    /// beside it. The bar goes all the same, as for any click away from it.
    func commandBarLetsClickThrough(at windowPoint: NSPoint) -> Bool
}

extension CommandBarHost {
    var commandBarFitsAnchor: Bool { false }
    var commandBarAnchorsInBar: Bool { false }
    var commandBarIsMovable: Bool { false }
    func commandBarOpen(_ kind: CommandResult.Kind, modifiers: NSEvent.ModifierFlags, editing: Bool) -> Bool { false }
    func commandBarDidHide() {}
    func commandBarCoversAddress(_ covers: Bool) {}
    var commandBarNewTabPage: NewTabPageView? { nil }
    func commandBarLetsClickThrough(at windowPoint: NSPoint) -> Bool { false }
}

/// The floating command bar: one field for addresses, searches, tabs, bookmarks and history.
final class CommandBarController: NSObject, NSTextFieldDelegate {
    enum Mode { case newTab, editCurrent, history }

    private weak var host: CommandBarHost?
    /// The browser window it's in, for what only a browser window does (its commands, its other panels).
    private var controller: BrowserWindowController? { host as? BrowserWindowController }
    /// The first row's page, loaded ahead while it stays first (`TopHitPreload`).
    private let preload = TopHitPreload()
    /// Catches clicks outside the bar; it doesn't dim the page.
    private let scrim = ScrimView(dims: false)
    private let panel = FloatingPanelView()
    /// The bar itself, for pointing at it (the Getting started guide).
    var panelView: NSView { panel }
    /// On a window of its own over the desktop (Kavoom Mini's quick open).
    var showsDesktop: Bool {
        get { panel.showsDesktop }
        set { panel.showsDesktop = newValue }
    }
    /// The field's caret, fading smoothly as it blinks.
    private lazy var caret = SmoothCaret(field: field)
    private let field = PlainTextField(font: Tokens.Font.title(.regular), placeholder: String(localized: "Search or enter address", comment: "Placeholder of the command bar's field."))
    /// A press on it drags the bar.
    private let fieldIcon = PassiveImageView()
    private let divider = ColorView(color: Tokens.Color.separator)
    private var rows: [CommandRowView] = []
    private var results: [CommandResult] = []
    private var selectedIndex = 0
    private(set) var mode: Mode = .newTab
    private var suggestions: [String] = []
    private let fetcher = SuggestionFetcher()
    /// Off, nothing typed here goes to the search engine for suggestions, whatever Settings says: for tests.
    var asksForSuggestions = true
    /// History's pages and sites for what's typed, read off the main thread; they join the list as they arrive.
    private let history = HistoryLookup(store: Profiles.shared.default.history)
    /// The same for what's typed read in another keyboard layout (`LayoutFix`), apart, so the two never stop each other.
    private let otherLayoutHistory = HistoryLookup(store: Profiles.shared.default.history)
    /// What's typed read in another layout, worked out once for each text: the list is put together again as each of
    /// History's answers arrives.
    private var layoutGuess: (typed: String, guess: LayoutFix.Guess?)?
    /// What was typed when the inline completion was last asked of History, while the answer is still coming.
    private var completionAsked: String?
    /// Text the user actually typed; the field may also hold an inline completion after it.
    private var typed = ""
    /// The site what you typed completes to. The rest of its address sits selected after what you typed, unless
    /// you've typed it all; either way it's the first row and where Return goes.
    private var completion: InlineCompletion.Match?
    private var completionURL: URL? { completion?.url }
    /// Takes the completion back before a letter replaces it, so the completion never enters Undo.
    private var typingMonitor: Any?
    /// Closes the bar for a click that goes past it to the sidebar slid out beside it (`commandBarLetsClickThrough`).
    private var clickMonitor: Any?
    /// The key event of the last delete command, so the change it makes is known to take away, not type.
    private weak var deleteEvent: NSEvent?
    private(set) var isVisible = false
    /// Opened for an empty window's first page.
    private(set) var isForEmptyWindow = false
    private var mouseAtOpen = NSPoint.zero
    /// Searching one site: its chip sits in front of the field, and Return searches there.
    private var scope: SiteSearch?
    private var shrinkWork: DispatchWorkItem?
    /// What you'd typed before Tab took you into a site, so Esc can give it back.
    private var typedBeforeScope = ""
    /// The site's own color, a capsule in front of the field.
    private let chip = ColorView(color: .clear)
    /// The hairline between the site's name and what you type.
    private let chipRule = ColorView(color: Tokens.Color.separator)
    private let chipLabel = Label("", font: Tokens.Font.body(.medium), color: Tokens.Color.textPrimary)
    /// "Search YouTube  Tab", at the right of the field, when what you've typed names a site.
    private let hint = Label("", font: Tokens.Font.body(), color: Tokens.Color.textTertiary)
    private let hintKey = KeyCap("Tab")
    private var hinted: SiteSearch?
    /// For the guide: searching inside a site, or about to be (its name typed, Tab not yet pressed).
    var isSearchingSite: Bool { scope != nil }
    var isOfferingSiteSearch: Bool { hinted != nil }

    init(host: CommandBarHost) {
        self.host = host
        super.init()
        field.delegate = self
        // A word typed with the wrong layout on is fixed once a space follows it; an address has none.
        field.fixesLayoutAsYouType = true
        field.textInset = 2
        field.centersText = true
        // Paste and Go: what's on the clipboard, opened or searched in one step, as in Safari and Chrome.
        field.pasteMenuItems = { [weak self] in
            guard let self, let text = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty, !text.contains("\n") else { return [] }
            let destination = CommandRanker.destination(from: text)
            let title = destination != nil ? String(localized: "Paste and Go", comment: "Item in the command bar field's right-click menu: opens the copied address.")
                                : String(localized: "Paste and Search", comment: "Item in the command bar field's right-click menu: searches for the copied text.")
            return [SidebarMenus.Item(title) { [weak self] in
                // Straight to the page or the search, never a suggestion listed for what was typed before.
                self?.activate(CommandResult(kind: destination.map { .open($0.url, httpFallback: $0.httpFallback) } ?? .search(text),
                                             title: "", detail: ""), modifiers: [])
            }]
        }
        fieldIcon.image = Tokens.Symbol.image("magnifyingglass", size: Tokens.TypeSize.title)
        fieldIcon.contentTintColor = Tokens.Color.textTertiary
        fieldIcon.imageScaling = .scaleNone
        panel.addSubview(fieldIcon)
        panel.addSubview(field)
        panel.addSubview(divider)
        // ⌘Z undoes what you typed: the completion after it is never part of that, so it goes first.
        NotificationCenter.default.addObserver(self, selector: #selector(undoWillChange), name: .NSUndoManagerWillUndoChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(undoWillChange), name: .NSUndoManagerWillRedoChange, object: nil)
        chip.wantsLayer = true
        chip.layer?.cornerCurve = .continuous
        chip.addSubview(chipLabel)
        chip.isHidden = true
        hint.alignment = .right
        hint.isHidden = true
        hintKey.isHidden = true
        [chip, chipRule, hint, hintKey].forEach { panel.addSubview($0) }
        panel.onLayout = { [weak self] in self?.layoutPanel() }
        panel.onBarePress = { [weak self] event in self?.barePress(event) }
        scrim.onClick = { [weak self] in self?.dismiss() }
        scrim.letsThrough = { [weak self] point in self?.host?.commandBarLetsClickThrough(at: point) == true }
        history.onPages = { [weak self] in self?.mergeArrived() }
        history.onSites = { [weak self] in self?.completionArrived() }
        otherLayoutHistory.onPages = { [weak self] in self?.mergeArrived() }
        otherLayoutHistory.onSites = { [weak self] in self?.mergeArrived() }
    }

    // MARK: Showing

    /// The bar is glass, whatever the space: what's under it shows through. It belongs to the space by its accent,
    /// in the cursor, the selected text and the chosen row.
    /// The window went to another space while the bar is up (a new tab's, in its page): its colors follow.
    func refreshTheme(animated: Bool = false) {
        panel.refreshTheme(animated: animated)
        applySpaceTheme()
    }

    /// Typing goes to the bar again, where it left off, if it went elsewhere while the bar stayed up.
    func focusField() {
        guard isVisible, field.currentEditor() == nil else { return }
        host?.window?.makeFirstResponder(field)
        (field.currentEditor() as? NSTextView)?.selectedRange = NSRange(location: (field.stringValue as NSString).length, length: 0)
        applySpaceTheme()
        caret.attach()
    }

    /// Partway through a swipe between spaces: the bar's ground between the two (nil: its own space's again).
    /// Put away, the bar takes its own space's (nil): working its glass out again on each step of a swipe cost the
    /// fingers' frames for a bar nobody sees.
    func showPanelColor(_ color: NSColor?) { panel.panelColor = isVisible ? color : nil }

    private func applySpaceTheme() {
        guard let host else { return }
        let accent = Brand.Theme.of(host.commandBarIsPrivate ? nil : host.commandBarSpace).accent
        // The caret in the accent, drawn by the bar itself (`SmoothCaret`); the editor's own stays clear under it.
        caret.color = accent
        if let editor = field.currentEditor() as? NSTextView {
            editor.insertionPointColor = .clear
            editor.selectedTextAttributes = [.backgroundColor: accent.withAlphaComponent(Tokens.Color.textSelectionAlpha)]
        }
        rows.forEach { $0.stateDidChange(animated: false) }
    }


    /// How long the address takes to slide back into the capsule, and the panel to give way to it.
    static let leaveLength: TimeInterval = 0.22

    /// Where the bar opens while editing an address: the sidebar's address, or a split pane's (`show(anchor:)`).
    private weak var anchor: NSView?

    /// `anchor`: open over this address instead of the sidebar's (a split pane's), whether or not the sidebar shows.
    func show(mode: Mode, anchor: NSView? = nil) {
        guard let host else { return }
        // A different place to open from is a fresh bar: it moves there.
        if isVisible, anchor !== self.anchor { dismiss(restoringFocus: false) }
        self.anchor = mode == .editCurrent ? anchor : nil
        // A fresh bar, or a different one (⌘L over ⌘T): no leftover site scope, and no hint from the last thing typed.
        if !isVisible || mode != self.mode {
            typed = ""
            field.stringValue = ""
            setScope(nil)
            preload.discard()
        }
        if !isVisible || mode != self.mode { isForEmptyWindow = mode == .newTab && host.commandBarTab == nil }
        self.mode = mode
        if mode != .editCurrent { removeAddressGhosts() }
        // Already open and switching (⌘L, then ⌘T): the capsule is there again where the bar leaves it.
        if isVisible { host.commandBarCoversAddress(isAnchored) }
        fetcher.isPrivate = host.commandBarIsPrivate
        if !isVisible { clearAddressTravel() }
        mouseAtOpen = NSEvent.mouseLocation
        let card = host.commandBarPageFrame
        let opening = !isVisible
        if !isVisible {
            host.commandBarWillShow()
            isVisible = true
            // Over the capsule (⌘L) its link, site and buttons go out of sight; ⌘T's bar over the page leaves them be.
            // Their picture first, so they fade out under the bar rather than vanish.
            buttonsPicture = isAnchored && mode == .editCurrent ? pictureOfButtons(host: host) : nil
            linkPicture = nil
            if isAnchored, mode == .editCurrent, let pill = host.commandBarAnchor(asked: nil) as? PaneAddressView {
                linkPicture = picture(of: pill.leadingMark, in: pill)
            }
            host.commandBarCoversAddress(isAnchored)
            // The history of the profile the bar is used in. It may have changed since the bar was last open: nothing
            // found then is reused.
            history.use(host.commandBarProfile.history)
            history.reset()
            otherLayoutHistory.use(host.commandBarProfile.history)
            otherLayoutHistory.reset()
            layoutGuess = nil
            completionAsked = nil
            // Another window may have moved it.
            position = CommandBarPlacement.load()
            let holder = pageHolder ?? host.commandBarOverlay
            scrim.frame = isAnchored ? host.commandBarOverlay.bounds : pageHolder?.bounds ?? card
            holder.addSubview(scrim)
            holder.addSubview(panel)
            scrim.show()
            typingMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                self?.letterWillReplaceCompletion(event)
                return event
            }
            // A click on the sidebar slid out beside the bar is a click away from it: the bar goes, and the click does
            // what it does there (a tab's row goes to that tab).
            clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
                guard let self, self.isVisible, let host = self.host, event.window === host.window,
                      host.commandBarLetsClickThrough(at: event.locationInWindow) else { return event }
                self.dismiss()
                return event
            }
        }
        applySpaceTheme()
        // From the address: the sidebar's own size, so the text doesn't change as you click in; the centered bar for
        // a new tab is large. Regular weight both ways: what you type reads as text, not a heading.
        // Light type, the space name's voice: the sidebar's size over the address, large and airy for a new tab.
        // In the bar's field, a size up from the address's own, so what you type reads easily.
        let font = Tokens.Font.voice(inBar ? Self.inBarTextSize : isAnchored ? Tokens.Font.sidebarAddress().pointSize : 22)
        field.font = font
        let placeholder = mode == .history ? String(localized: "Search history", comment: "Placeholder of the command bar's field while it searches history.") : String(localized: "Search or enter address", comment: "Placeholder of the command bar's field.")
        field.placeholderAttributedString = NSAttributedString(string: placeholder,
                                                               attributes: [.font: font, .kern: Tokens.Font.voiceKern(font.pointSize), .foregroundColor: Tokens.Color.textTertiary])
        if mode == .editCurrent, let url = host.commandBarTab?.url {
            field.stringValue = url.absoluteString
        } else if mode == .newTab, let unsent, Date().timeIntervalSince(unsent.at) < Self.unsentMemory {
            // Closed by a stray click or Esc a moment ago: what you'd typed is still here, selected, so typing replaces it.
            field.stringValue = unsent.text
        } else {
            field.stringValue = ""
        }
        unsent = nil
        typed = field.stringValue
        refreshFieldIcon()
        // A site search hint from the last time the bar was open never carries over.
        refreshHint()
        completion = nil
        suggestions = []
        refreshResults(animated: false)
        // In the bar's capsule it starts as the capsule and grows (`openingFrame`).
        let growsFrom = opening ? openingFrame(in: host) : nil
        panel.frame = growsFrom ?? panelFrame()
        // Arrives once; asked again while open (⌘T twice), it simply stays. From a key (⌘T, ⌘L, the thing you do
        // most) it's simply there; clicked open, it grows out of the page's top, or fades in place over the address
        // it stands in for.
        // On a new tab's page the bar opens on the field drawn there, in its place: at once, so nothing blinks.
        if opening { panel.present(arrival: Tokens.Motion.isFromKey || showsNewTabPage || growsFrom != nil ? .instant : isAnchored ? .fade : .pop) }
        if opening, growsFrom == nil, inBar, mode == .editCurrent, !Tokens.Motion.reduceMotion { slideAddressIn(host: host) }
        if growsFrom != nil {
            // Growing at once, in this turn, from the capsule it was drawn as: what a key's open does besides it can't
            // set the final size first. A spring with a little bounce, so the glass swells and settles as Liquid Glass
            // does, the words coming in as it opens.
            // First laid out and committed as the capsule: the panel is reused, and what it drew last time (its full
            // size) is what a resize would otherwise set off from.
            // Its words out of sight for that first drawing, or they'd show sharp for a frame before they come in.
            for view in [field, fieldIcon] as [NSView] { view.alphaValue = 0 }
            Tokens.Motion.withoutAnimation { panel.layoutSubtreeIfNeeded() }
            CATransaction.flush()
            panel.resize(to: panelFrame(), response: Self.openResponse, bounce: Self.openBounce, launch: Self.openLaunch)
            for view in [field, fieldIcon] as [NSView] { Self.focusIn(view) }
        }
        host.window?.makeFirstResponder(field)
        applySpaceTheme()
        field.currentEditor()?.selectAll(nil)
        caret.attach()
    }

    /// What was typed into the new tab bar when it closed without opening anything, for a few seconds.
    private var unsent: (text: String, at: Date)?
    private static let unsentMemory: TimeInterval = 10

    func dismiss(restoringFocus: Bool = true) {
        guard isVisible, let host else { return }
        isVisible = false
        preload.discard()
        caret.detach()
        // Kept only for the new tab bar; opening something clears it (`activate`).
        unsent = mode == .newTab && !typed.isEmpty ? (typed, Date()) : nil
        if let typingMonitor { NSEvent.removeMonitor(typingMonitor) }
        typingMonitor = nil
        layoutPause?.cancel()
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
        fetcher.cancel()
        scrim.hide()
        dragStart = nil
        guides.show(x: nil, y: nil)
        // Esc or Return: gone at once, as it came.
        // Back to the field drawn on a new tab's page at once, in the same place.
        let onNewTabPage = showsNewTabPage
        if onNewTabPage { host.commandBarDidHide() }
        let finish: () -> Void = { [weak self, weak host] in
            self?.clearAddressTravel()
            self?.panel.dismiss(instantly: self?.isAnchored ?? true || Tokens.Motion.isFromKey || onNewTabPage) {
                // Faint while it left; whole again only now it's off the screen, or it flashed back for a few frames.
                self?.panel.alphaValue = 1
                // Shown again while it was leaving: it's still here.
                guard self?.isVisible == false else { return }
                host?.commandBarDidHide()
            }
        }
        // Over the capsule it goes the way it came: the address back to the name's place, and the capsule's own color comes
        // back as the panel's goes, the whole way and not only at its end (the user's recording, 2026-12-08: the panel stayed
        // dark through the slide and turned light in its last frames), its link and buttons turning from the panel's ink
        // to the capsule's as the text does.
        if inBar, mode == .editCurrent, !Tokens.Motion.reduceMotion, panel.window != nil, let travel = addressTravel(host: host), abs(travel.dx) > 1 {
            slideAddress(travel, entering: false)
            let length = Self.leaveLength * Tokens.Motion.debugSlowdown
            host.commandBarCoversAddress(false)
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = length
                context.timingFunction = Tokens.Motion.easeOut
                self.panel.animator().alphaValue = 0
            }, completionHandler: { [weak self] in
                guard let self, !self.isVisible else { return }
                finish()
            })
        } else {
            finish()
        }
        if restoringFocus { host.commandBarRestoreFocus() }
    }

    /// A page arrived another way (from Kavoom Mini, dragged in): close the empty window's bar.
    func pageArrived() {
        if isVisible, isForEmptyWindow { dismiss(restoringFocus: false) }
    }

    func reposition() {
        guard isVisible, let host else { return }
        scrim.frame = isAnchored ? host.commandBarOverlay.bounds : inPage?.bounds ?? host.commandBarPageFrame
        // The window got shorter than the list: drop the rows that no longer fit.
        if results.count > rowsThatFit { refreshResults(animated: false) }
        panel.frame = panelFrame()
    }

    // MARK: Layout

    private var listHeight: CGFloat {
        guard !results.isEmpty else { return 0 }
        return CGFloat(results.count) * rowHeight + Self.listInset * 2
    }

    /// Editing the address you're on opens right where it is: over the address field in the sidebar, reaching
    /// into the page, like a dropdown. New tabs and history keep the bar centered over the page, but for the field of
    /// the bar above the page (`commandBarAnchorsInBar`), where ⌘T opens too.
    private var isAnchored: Bool {
        // ⌘L edits the address in place; ⌘T is the bar centered over the page (the user's call, 2026-12-08).
        guard let host, mode == .editCurrent else { return false }
        return host.commandBarAnchor(asked: anchor.flatMap { $0.window != nil ? $0 : nil }) != nil
    }

    /// What you type in the bar's field: larger than the sidebar address's.
    static let inBarTextSize: CGFloat = 16

    /// Opened in the field of the bar above the page (`commandBarAnchorsInBar`): the command bar there, its icon before
    /// the text and the text where the rows' titles start.
    private var inBar: Bool { isAnchored && host?.commandBarAnchorsInBar == true }

    /// In the bar's field, editing the page's address as it is: the page's own icon before it; typing something else,
    /// or a new tab's search, the glass.
    private var showsPageIcon: Bool {
        guard inBar, mode == .editCurrent, let url = host?.commandBarTab?.url else { return false }
        return field.stringValue == url.absoluteString
    }

    /// The glass, or the page's icon (`showsPageIcon`).
    private func refreshFieldIcon() {
        if showsPageIcon {
            fieldIcon.image = host?.commandBarTab?.favicon ?? MenuPanel.placeholder
            fieldIcon.imageScaling = .scaleProportionallyUpOrDown
            fieldIcon.contentTintColor = host?.commandBarTab?.favicon == nil ? Tokens.Color.icon : nil
        } else {
            // In the bar's field, the rows' glass, at their icons' size; the centered bar's, large.
            fieldIcon.image = Tokens.Symbol.image("magnifyingglass", size: inBar ? Tokens.TypeSize.body : Tokens.TypeSize.title)
            fieldIcon.imageScaling = .scaleNone
            fieldIcon.contentTintColor = Tokens.Color.textTertiary
        }
    }

    /// The address the bar opens over, in the overlay's coordinates.
    private func anchorFrame(in host: CommandBarHost) -> NSRect {
        guard let view = host.commandBarAnchor(asked: anchor.flatMap { $0.window != nil ? $0 : nil }) else { return .zero }
        return view.convert(view.bounds, to: host.commandBarOverlay)
    }

    private func panelFrame() -> NSRect {
        guard let host else { return .zero }
        if isAnchored {
            let address = anchorFrame(in: host)
            // From the address's own corner, wide enough for the whole address at once, reaching over the page;
            // suggestions continue below in the same panel. Never past the window's right edge: a pane's address
            // on the right opens toward the left.
            // The address field itself, opened in place: its own height and corners, as wide as it is unless the
            // address needs more room (then only as wide as the address), suggestions below once you type.
            let bounds = host.commandBarOverlay.bounds
            let font = field.font ?? Tokens.Font.sidebarAddress()
            let textWidth = ceil((field.stringValue as NSString).size(withAttributes: [.font: font]).width)
            // The same 12pt on both sides of the text as the resting field, and a hair for the caret.
            let needed = textWidth + Tokens.Space.x3 * 2 - 1
            let wanted = results.isEmpty ? needed : max(needed, Tokens.Metric.commandBarWidth * 0.7)
            // A field wider than the bar (the address above the page) opens at its own width, never narrower.
            // Fitted to a strip's field, it stays that field's width until suggestions need the room.
            let widest = host.commandBarFitsAnchor && results.isEmpty ? address.width : max(Tokens.Metric.commandBarWidth, address.width)
            let wide = min(max(wanted, address.width), widest, bounds.width - Tokens.Space.x2 - Tokens.Space.x4)
            // A field that itself reaches nearer the edge keeps its place.
            let margin = min(Tokens.Space.x4, max(0, bounds.maxX - address.maxX))
            let x = max(Tokens.Space.x2, min(address.minX, bounds.maxX - margin - wide))
            // In the bar it stands a little wider than its capsule, as a lens of glass lifted off it.
            let swell = inBar && Self.growsOpen ? Self.inBarSwell : 0
            let left = max(Tokens.Space.x2, x - swell)
            return NSRect(x: left, y: address.minY, width: min(wide + swell * 2, bounds.width - Tokens.Space.x2 - left), height: fieldHeight + listHeight)
        }
        if let page = inPage {
            let field = page.field.frame, height = Tokens.Metric.commandBarFieldHeight + listHeight
            return NSRect(x: field.minX, y: page.isFlipped ? field.minY : field.maxY - height, width: field.width, height: height)
        }
        if host.commandBarIsMovable, !showsNewTabPage {
            let placement = self.placement(in: host)
            return NSRect(origin: placement.origin(for: position), size: NSSize(width: placement.width, height: Tokens.Metric.commandBarFieldHeight + listHeight))
        }
        let card = host.commandBarPageFrame
        // Room to breathe on both sides of the page, however narrow the window.
        let margin = Tokens.Space.x8
        let width = min(Tokens.Metric.commandBarWidth, card.width - margin * 2)
        let height = Tokens.Metric.commandBarFieldHeight + listHeight
        let top = panelTop(in: card)
        // Centered on the whole window, not just the page beside the sidebar, but never tight against either edge.
        // On the new tab page, under its wordmark: the middle of the page.
        let middle = showsNewTabPage ? card.midX : host.commandBarOverlay.bounds.midX
        let x = min(max(card.minX + margin, floor(middle - width / 2)), card.maxX - width - margin)
        return NSRect(x: x, y: top, width: width, height: height)
    }

    private func panelTop(in card: NSRect) -> CGFloat {
        // On the new tab page, its field in the middle of the page, under the wordmark.
        if showsNewTabPage { return round(card.midY - Tokens.Metric.commandBarFieldHeight / 2) }
        return card.minY + max(Tokens.Space.x12, floor(card.height * 0.18))
    }

    /// The bar for a new tab, which is open and empty (⌘T), on its page (`PageCardView`'s new tab page): in the
    /// middle of the page, under the wordmark, and what it opens goes in that tab.
    private var showsNewTabPage: Bool { NewTabPageView.isOn && mode == .newTab && !isAnchored && (isForEmptyWindow || host?.commandBarTab?.isBlank == true) }

    /// The new tab's page the bar opens in, in place of its field there, so it moves with the page.
    private var pageHolder: NewTabPageView? {
        guard showsNewTabPage, let page = host?.commandBarNewTabPage, page.window != nil else { return nil }
        return page
    }

    /// The new tab's page the bar is in now.
    private var inPage: NewTabPageView? { panel.superview as? NewTabPageView }

    /// How many rows fit under the field before the bar would run off the bottom of the window.
    private var rowsThatFit: Int {
        guard let host else { return Tokens.Metric.commandBarMaxRows }
        let top: CGFloat, bottom: CGFloat
        if isAnchored {
            top = anchorFrame(in: host).minY
            bottom = host.commandBarOverlay.bounds.maxY
        } else if host.commandBarIsMovable, !showsNewTabPage {
            let placement = self.placement(in: host)
            top = placement.origin(for: position).y
            bottom = placement.bottom(for: position)
        } else {
            let card = host.commandBarPageFrame
            top = panelTop(in: card)
            bottom = card.maxY
        }
        let room = bottom - Tokens.Space.x4 - top - fieldHeight - Self.listInset * 2
        return max(1, min(Tokens.Metric.commandBarMaxRows, Int(room / rowHeight)))
    }

    // MARK: Moving it

    /// The default unless dragged.
    private var position = CommandBarPlacement.load()
    private lazy var guides = CommandBarGuides()
    /// Top-left at drag start, and the guides it's on.
    private var dragStart: NSPoint?
    private var snapped = (x: false, y: false)

    /// Room a dragged bar always keeps: the field and this many rows.
    private static let minimumRows = 4

    private func placement(in host: CommandBarHost) -> CommandBarPlacement {
        CommandBarPlacement(bounds: host.commandBarOverlay.bounds, page: host.commandBarPageFrame,
                            minimumHeight: Tokens.Metric.commandBarFieldHeight + Self.listInset * 2 + Tokens.Metric.commandBarRowHeight * CGFloat(Self.minimumRows))
    }

    private var isMovable: Bool { isVisible && !isAnchored && host?.commandBarIsMovable == true }

    /// A press on the bar's background drags it past a few points, as Raycast's does; a double-click resets it.
    private func barePress(_ event: NSEvent) {
        guard isMovable, let host, let window = host.window else { return }
        if event.clickCount == 2 { resetPosition(); return }
        let overlay = host.commandBarOverlay
        let start = overlay.convert(event.locationInWindow, from: nil)
        var moving = false
        while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if next.type == .leftMouseUp { break }
            let now = overlay.convert(next.locationInWindow, from: nil)
            let delta = NSPoint(x: now.x - start.x, y: now.y - start.y)
            if !moving {
                guard hypot(delta.x, delta.y) >= CommandBarPlacement.dragThreshold else { continue }
                moving = true
                beginDrag()
            }
            drag(by: delta)
        }
        if moving { endDrag() }
    }

    private func beginDrag() {
        guard let host else { return }
        dragStart = panel.frame.origin
        snapped = (false, false)
        let overlay = host.commandBarOverlay
        guides.frame = overlay.bounds
        guides.color = Brand.Theme.of(host.commandBarIsPrivate ? nil : host.commandBarSpace).accent
        if guides.superview !== overlay { overlay.addSubview(guides, positioned: .below, relativeTo: panel) }
    }

    /// `delta`: pointer movement since drag start, top-down.
    private func drag(by delta: NSPoint) {
        guard let host, let start = dragStart else { return }
        let placement = self.placement(in: host)
        let drag = placement.drag(to: NSPoint(x: start.x + delta.x, y: start.y + delta.y))
        // Haptic tap on snapping to a guide, like Keynote.
        if (drag.snappedX && !snapped.x) || (drag.snappedY && !snapped.y) { Haptics.snap() }
        snapped = (drag.snappedX, drag.snappedY)
        position = drag.position
        guides.show(x: drag.snappedX ? placement.guideX : nil, y: drag.snappedY ? placement.guideY : nil)
        refitRows()
        panel.frame = panelFrame()
    }

    private func endDrag() {
        guard dragStart != nil else { return }
        dragStart = nil
        guides.show(x: nil, y: nil)
        CommandBarPlacement.save(position)
    }

    /// Animates back to the default position unless Reduce Motion is on.
    private func resetPosition() {
        position = .standard
        CommandBarPlacement.save(position)
        let from = panel.frame
        refitRows()
        let to = panelFrame()
        guard from != to else { return }
        panel.frame = from
        Tokens.Motion.animate(Tokens.Motion.snappy, moves: true) { self.panel.animator().frame = to }
    }

    /// Fit as many rows as the new height allows.
    private func refitRows() {
        guard let fresh = currentResults(), fresh.count != results.count else { return }
        display(fresh, animated: false)
    }

    /// Opened from the address it's the address field's own height, so clicking in changes nothing but the width.
    /// The corners of the field it opens over: a capsule stays one.
    private var anchoredRadius: CGFloat {
        guard let host, let view = host.commandBarAnchor(asked: anchor.flatMap { $0.window != nil ? $0 : nil }),
              let radius = view.layer?.cornerRadius, radius > 0 else { return Tokens.Sidebar.addressRadius }
        return radius >= view.bounds.height / 2 - 0.5 ? fieldHeight / 2 : radius
    }

    /// In the bar's capsule the field opens taller than the capsule is (the user's call): it grows from the capsule's
    /// height to this as it opens, its panel following it down over the page (`openGrowing`).
    /// The taller, growing field in the capsule (the glass motion) is off: ⌘L opens at the capsule's own size, as it did.
    static let growsOpen = false
    static let inBarFieldHeight: CGFloat = 48

    private var fieldHeight: CGFloat {
        guard isAnchored else { return Tokens.Metric.commandBarFieldHeight }
        if let host, host.commandBarFitsAnchor || host.commandBarAnchorsInBar {
            let height = anchorFrame(in: host).height
            if height > 0 { return inBar && Self.growsOpen ? max(height, Self.inBarFieldHeight) : height }
        }
        return Tokens.Sidebar.addressHeight
    }

    /// The line its icon is on, from the field's top: over the bar's field the bar's own, which the link there is on. That
    /// isn't the field's middle to the pixel (`TopBarView.fieldRow`), and the icon would drop as you click in.
    private var iconLine: CGFloat {
        guard inBar, let pill = host?.commandBarAnchor(asked: nil) as? PaneAddressView, pill.leadingMark.superview === pill.superview else { return fieldHeight / 2 }
        return pill.leadingMark.frame.midY - pill.frame.minY
    }

    /// Where the capsule's name and link are against where the field's address and icon are: they travel between the two,
    /// out as the bar opens over the capsule (⌘L), back as it goes.
    private struct AddressTravel {
        var dx: CGFloat
        var iconDx: CGFloat?
        var name: String
        var nameCenterX: CGFloat
        var markSymbol: String?
        var markSize: CGFloat
        var nameFont: NSFont
        var markCenterX: CGFloat
    }

    private func addressTravel(host: CommandBarHost) -> AddressTravel? {
        guard let pill = host.commandBarAnchor(asked: nil) as? PaneAddressView, !pill.text.isEmpty else { return nil }
        let capsule = anchorFrame(in: host)
        let font = field.font ?? Tokens.Font.sidebarAddress()
        let width = min(ceil((field.stringValue as NSString).size(withAttributes: [.font: font]).width), field.frame.width)
        // Where the address's middle is, in the overlay's terms, and where the name's is.
        let middle = panel.frame.minX + field.frame.minX + field.textInset + width / 2
        let mark = pill.leadingMark
        let markX = mark.superview.map { $0.convert(mark.frame, to: host.commandBarOverlay).midX }
        let iconX = panel.frame.minX + fieldIcon.frame.midX
        return AddressTravel(dx: capsule.midX - middle, iconDx: markX.map { $0 - iconX }, name: pill.text, nameCenterX: capsule.midX,
                             markSymbol: mark.isHidden ? nil : mark.symbol, markSize: mark.symbolSize, nameFont: pill.nameFont, markCenterX: markX ?? iconX)
    }

    /// The name and the link drift off and fade, the address and the icon come from where they were; `entering` false
    /// does it the other way, the address going back to the name's place.
    private func slideAddress(_ travel: AddressTravel, entering: Bool) {
        let slow = Tokens.Motion.debugSlowdown
        let length = 0.22 * slow
        func animate(_ layer: CALayer?, from: CGFloat, to: CGFloat, key: String, fade: (CGFloat, CGFloat)?, fadeLength: TimeInterval? = nil, spring: Bool = false) {
            guard let layer else { return }
            let move: CAAnimation
            if spring {
                let a = CASpringAnimation(perceptualDuration: 0.36 * slow, bounce: 0.12)
                a.keyPath = "transform.translation.x"
                a.fromValue = from; a.toValue = to
                a.duration = a.settlingDuration
                move = a
            } else {
                let a = CABasicAnimation(keyPath: "transform.translation.x")
                a.fromValue = from; a.toValue = to; a.duration = length
                a.timingFunction = Tokens.Motion.easeOut
                move = a
            }
            move.fillMode = .both
            move.isRemovedOnCompletion = false
            layer.add(move, forKey: key + ".move")
            if let fade {
                let a = CABasicAnimation(keyPath: "opacity")
                a.fromValue = fade.0; a.toValue = fade.1; a.duration = fadeLength ?? length
                a.timingFunction = Tokens.Motion.easeOut
                a.fillMode = .both
                a.isRemovedOnCompletion = false
                layer.add(a, forKey: key + ".fade")
            }
        }
        let font = field.font ?? Tokens.Font.sidebarAddress()
        var ghosts: [NSView] = []
        func ghost(_ view: NSView, centerX: CGFloat) -> CALayer? {
            view.wantsLayer = true
            view.frame.origin.x = centerX - panel.frame.minX - view.frame.width / 2
            if !(view is Label) { view.frame.origin.y = round((fieldHeight - view.frame.height) / 2) }
            panel.addSubview(view)
            ghosts.append(view)
            return view.layer
        }
        // Set as the capsule sets its name (a `Label`, its caps centered in its height), so it lands where the name is.
        let name = Label(travel.name, font: travel.nameFont, color: Tokens.Color.textPrimary)
        name.frame = NSRect(x: 0, y: name.centeredY(in: fieldHeight), width: name.inkWidth + Label.inset * 2, height: name.lineHeight)
        if let buttons = buttonsPicture, let host {
            let picture = NSImageView(image: Self.inked(buttons.image))
            picture.contentTintColor = Tokens.Color.chromeIcon
            picture.frame = NSRect(x: anchorFrame(in: host).minX - panel.frame.minX + buttons.x, y: buttons.y, width: buttons.image.size.width, height: buttons.image.size.height)
            picture.wantsLayer = true
            panel.addSubview(picture)
            ghosts.append(picture)
            // Coming back they are there at once, in the panel's ink, and go with the panel as the capsule's own come in.
            animate(picture.layer, from: 0, to: 0, key: "buttons", fade: entering ? (1, 0) : (0, 1), fadeLength: entering ? nil : 0.06 * slow)
        }
        let drift = -travel.dx * 0.6
        animate(ghost(name, centerX: travel.nameCenterX), from: entering ? 0 : drift, to: entering ? drift : 0, key: "name",
                fade: entering ? (1, 0) : (0, 1))
        if let link = linkPicture, let host {
            let view = NSImageView(image: Self.inked(link.image))
            view.contentTintColor = Tokens.Color.chromeIcon
            // On the screen's pixels, as the bar's own button is.
            let scale = panel.window?.backingScaleFactor ?? 2
            let origin = NSPoint(x: anchorFrame(in: host).minX - panel.frame.minX + link.x, y: link.y)
            view.frame = NSRect(x: (origin.x * scale).rounded() / scale, y: (origin.y * scale).rounded() / scale, width: link.image.size.width, height: link.image.size.height)
            view.wantsLayer = true
            panel.addSubview(view)
            ghosts.append(view)
            animate(view.layer, from: 0, to: 0, key: "link", fade: entering ? (1, 0) : (0, 1), fadeLength: entering ? nil : 0.06 * slow)
        }
        animate(field.layer, from: entering ? travel.dx : 0, to: entering ? 0 : travel.dx, key: "address", fade: entering ? (0, 1) : (1, 0), spring: entering)
        if let iconDx = travel.iconDx {
            animate(fieldIcon.layer, from: entering ? iconDx : 0, to: entering ? 0 : iconDx, key: "icon", fade: entering ? (0, 1) : (1, 0), spring: entering)
        }
        addressGhosts += ghosts
        DispatchQueue.main.asyncAfter(deadline: .now() + (entering ? 0.4 : 0.25) * slow) { ghosts.forEach { $0.removeFromSuperview() } }
    }

    /// The capsule's name, link and buttons drawn over the bar while it travels to or from the capsule. Taken off at
    /// once when another bar comes in their place (⌘T over ⌘L, or right after it closed): left until their own time
    /// ran out, they showed over the new tab bar as a link, a site name and Translate on its top line.
    private var addressGhosts: [NSView] = []

    private func removeAddressGhosts() {
        addressGhosts.forEach { $0.removeFromSuperview() }
        addressGhosts = []
    }

    /// A picture of the capsule's glyphs as a template, so it takes the panel's ink (light on its dark glass) rather than the
    /// capsule's own (dark on a light page) as the text does: the panel's look is what they travel over.
    private static func inked(_ image: NSImage) -> NSImage {
        let copy = (image.copy() as? NSImage) ?? image
        copy.isTemplate = true
        return copy
    }

    /// The capsule's buttons as they were when the bar opened over them, at their place in the capsule, for them to fade
    /// out as it opens and back in as it goes.
    private var buttonsPicture: (image: NSImage, x: CGFloat, y: CGFloat)?
    /// The same for the link before the name: drawn by its own button, so it lands exactly where that is.
    private var linkPicture: (image: NSImage, x: CGFloat, y: CGFloat)?

    private func picture(of view: NSView, in pill: PaneAddressView) -> (image: NSImage, x: CGFloat, y: CGFloat)? {
        guard !view.isHidden, view.frame.width > 4, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        let image = NSImage(size: view.bounds.size)
        image.addRepresentation(rep)
        return (image, view.frame.minX - pill.frame.minX, view.frame.minY - pill.frame.minY)
    }

    private func pictureOfButtons(host: CommandBarHost) -> (image: NSImage, x: CGFloat, y: CGFloat)? {
        guard let pill = host.commandBarAnchor(asked: nil) as? PaneAddressView, let bar = pill.superview, !pill.text.isEmpty else { return nil }
        // The buttons' own view, drawn alone: its picture has no ground of the capsule's gray to show against the panel's.
        guard let buttons = bar.subviews.first(where: { $0 is AddressView && !$0.isHidden && $0.frame.width > 8 && pill.frame.intersects($0.frame) }),
              let rep = buttons.bitmapImageRepForCachingDisplay(in: buttons.bounds) else { return nil }
        buttons.cacheDisplay(in: buttons.bounds, to: rep)
        let image = NSImage(size: buttons.bounds.size)
        image.addRepresentation(rep)
        let rect = buttons.frame
        return (image, rect.minX - pill.frame.minX, rect.minY - pill.frame.minY)
    }

    /// The leaving animations hold their last frame (faint, moved): taken off, or the next opening, a ⌘T, shows an empty
    /// field with no icon and no placeholder.
    private func clearAddressTravel() {
        for (layer, keys) in [(field.layer, ["address.move", "address.fade"]), (fieldIcon.layer, ["icon.move", "icon.fade"])] {
            keys.forEach { layer?.removeAnimation(forKey: $0) }
        }
    }

    private func slideAddressIn(host: CommandBarHost) {
        field.wantsLayer = true
        fieldIcon.wantsLayer = true
        guard let travel = addressTravel(host: host), abs(travel.dx) > 1 else { return }
        slideAddress(travel, entering: true)
    }

    /// How the field opens out of the capsule: a spring of this response with this much bounce, over `inBarSwell` more
    /// on each side than the capsule is wide; its words fade in over `openWordsFade`.
    private static let openResponse: TimeInterval = 0.5
    private static let openBounce: CGFloat = 0.35
    private static let openWordsFade: TimeInterval = 0.3
    /// It gathers itself first: sets off backward at this many ways a second, then spreads out past its place.
    private static let openLaunch: CGFloat = -6
    /// How blurred its words are as they come in, in points.
    private static let openBlur: CGFloat = 9

    /// Words coming into focus as the glass spreads out, as the system's menus bring theirs: blurred and faint, sharp as
    /// the shape settles. The blur is a Core Image filter on the view's layer for only as long as it runs.
    private static func focusIn(_ view: NSView) {
        guard !Tokens.Motion.reduceMotion, let layer = {
            view.wantsLayer = true
            view.layerUsesCoreImageFilters = true
            return view.layer
        }() else { return }
        let slow = Tokens.Motion.debugSlowdown
        // Shown as far as the view itself goes; the animation below holds it faint until it's their turn.
        view.alphaValue = 1
        let blur = CIFilter(name: "CIGaussianBlur")!
        blur.name = "focus"
        blur.setValue(0, forKey: kCIInputRadiusKey)
        layer.filters = [blur]
        CATransaction.begin()
        CATransaction.setCompletionBlock { layer.filters = nil }
        let sharpen = CABasicAnimation(keyPath: "filters.focus.inputRadius")
        sharpen.fromValue = openBlur
        sharpen.toValue = 0
        sharpen.duration = openWordsFade * slow
        sharpen.beginTime = CACurrentMediaTime() + 0.04 * slow
        sharpen.fillMode = .backwards
        sharpen.timingFunction = Tokens.Motion.easeOut
        layer.add(sharpen, forKey: "focus.blur")
        let appear = CABasicAnimation(keyPath: "opacity")
        appear.fromValue = 0
        appear.toValue = 1
        appear.duration = openWordsFade * 0.8 * slow
        appear.beginTime = CACurrentMediaTime() + 0.04 * slow
        appear.fillMode = .backwards
        appear.timingFunction = Tokens.Motion.easeOut
        layer.add(appear, forKey: "focus.opacity")
        CATransaction.commit()
    }
    private static let inBarSwell: CGFloat = 6

    /// Opening in the bar's capsule: the panel is the capsule at first, exactly over it, and grows to its height, the
    /// list's below it, with its corners, on the panel's resize spring: the field gets taller and draws the panel out
    /// under it, over the page. Nil where it isn't that (it comes as it did).
    private func openingFrame(in host: CommandBarHost) -> NSRect? {
        guard Self.growsOpen, inBar, !Tokens.Motion.reduceMotion else { return nil }
        let capsule = anchorFrame(in: host)
        let full = panelFrame()
        guard capsule.height > 0, full.height > capsule.height + 0.5 else { return nil }
        return NSRect(x: capsule.minX, y: full.minY, width: capsule.width, height: capsule.height)
    }

    /// Hanging from the sidebar's address, the suggestions are the sidebar's own rows in size; over the page, the
    /// larger rows of the new tab bar.
    /// Under the bar's own field, the larger rows still: it's the command bar there, only opened where you look.
    private var rowHeight: CGFloat { isAnchored && host?.commandBarAnchorsInBar != true ? Tokens.Sidebar.rowHeight : Tokens.Metric.commandBarRowHeight }

    /// Rows sit this far in from the panel's edges, so their corners run with the panel's.
    private static let listInset = Tokens.Space.x1

    private func layoutPanel() {
        let b = panel.bounds
        // Over the address with nothing below it, it keeps the field's corners; with suggestions, the panel's.
        panel.radius = isAnchored ? (results.isEmpty ? anchoredRadius : Tokens.Radius.panel) : mode == .newTab || mode == .editCurrent ? Tokens.Radius.search : Tokens.Radius.panel
        let fieldHeight = self.fieldHeight
        let inset = Self.listInset
        // The glass lines up with the rows under it: its middle over their icons, the text where their titles start.
        // The page's own icon at the rows' icons' size; the glass in a box of its own.
        let iconSize = showsPageIcon ? Tokens.Metric.favicon : Tokens.Space.x6
        let iconMid = inset + CardRow.inset + Tokens.Metric.favicon / 2
        fieldIcon.frame = NSRect(x: iconMid - iconSize / 2, y: iconLine - iconSize / 2, width: iconSize, height: iconSize)
        // Anchored there's no icon: the text starts exactly where the address's own text was. In the bar's field, the
        // command bar's own: its icon, the text where the rows' titles start.
        fieldIcon.isHidden = isAnchored && !inBar
        let textHeight = ceil(field.intrinsicContentSize.height)
        // Anchored, the text's first letter lands exactly where the resting address's does (12pt in), so nothing moves
        // as you click in; the field's own text inset and its editor's padding make up the rest.
        var fieldX = isAnchored && !inBar ? Tokens.Space.x3 - 4 : inset + CommandRowView.titleX
        if scope != nil {
            // The site's name in the field's own type, so it reads as the start of the line, then a hairline.
            let font = field.font ?? Tokens.Font.voice(22)
            chipLabel.font = font
            chipLabel.attributedStringValue = NSAttributedString(string: chipLabel.stringValue, attributes: [
                .font: font, .kern: Tokens.Font.voiceKern(font.pointSize), .foregroundColor: chipLabel.textColor ?? Tokens.Color.textPrimary,
            ])
            let ch = textHeight
            let cw = ceil(chipLabel.inkWidth) + Label.inset * 2
            chip.frame = NSRect(x: fieldX - Label.inset, y: round((fieldHeight - ch) / 2), width: cw, height: ch)
            chip.layer?.cornerRadius = 0
            chipLabel.frame = NSRect(x: 0, y: chipLabel.centeredY(in: ch), width: cw, height: chipLabel.lineHeight)
            chipLabel.alignment = .left
            let ruleHeight = round(font.pointSize * 0.9)
            chipRule.frame = NSRect(x: chip.frame.maxX + Tokens.Space.x2, y: round((fieldHeight - ruleHeight) / 2),
                                    width: Tokens.Metric.hairline, height: ruleHeight)
            fieldX = chipRule.frame.maxX + Tokens.Space.x2 + 2
        }
        chipRule.isHidden = scope == nil
        var fieldRight = b.width - (isAnchored ? Tokens.Space.x3 : Tokens.Space.x4)
        if !hint.isHidden {
            let kw = hintKey.width, kh = Tokens.Metric.keyCapHeight
            hintKey.frame = NSRect(x: fieldRight - kw, y: round((fieldHeight - kh) / 2), width: kw, height: kh)
            let hw = hint.textWidth + 4
            hint.frame = NSRect(x: hintKey.frame.minX - Tokens.Space.x2 - hw, y: hint.centeredY(in: fieldHeight), width: hw, height: hint.lineHeight)
            fieldRight = hint.frame.minX - Tokens.Space.x3
        }
        // A little taller and wider than the text, which the field keeps inside, so selections draw whole.
        let textInset = field.textInset, boxHeight = textHeight + textInset * 4
        // Caps centered, as every label's are.
        field.frame = NSRect(x: fieldX - textInset, y: field.centeredY(in: fieldHeight) - textInset * 2, width: max(40, fieldRight - fieldX) + textInset * 2, height: boxHeight)
        // A hairline between what you type and what it finds, held in from the edges like the rows.
        divider.frame = NSRect(x: Tokens.Space.x3, y: fieldHeight - Tokens.Metric.hairline, width: b.width - Tokens.Space.x3 * 2, height: Tokens.Metric.hairline)
        // No rule between what you type and what it finds: the space between them is enough.
        divider.isHidden = true
        var y = fieldHeight + inset
        for row in rows {
            row.frame = NSRect(x: inset, y: y, width: b.width - inset * 2, height: rowHeight)
            y += rowHeight
        }
    }

    // MARK: Results

    private func refreshResults(animated: Bool) {
        guard let fresh = currentResults() else { return }
        display(fresh, animated: animated)
    }

    /// Something read in the background arrived (History's pages, web suggestions) and joins the list. A row you've
    /// moved to stays the one picked; when it would go, the list waits for your next letter instead, so the selection
    /// never jumps under you and Return does what's showing.
    private func mergeArrived() {
        guard isVisible, let fresh = currentResults() else { return }
        guard selectedIndex != 0, results.indices.contains(selectedIndex) else { display(fresh, animated: true); return }
        guard let index = fresh.firstIndex(of: results[selectedIndex]) else { return }
        display(fresh, animated: true)
        select(index)
    }

    /// The rows for what's typed now, from what's at hand: History's part as far as it's been read.
    private func currentResults() -> [CommandResult]? {
        guard let host else { return nil }
        let editing = mode == .editCurrent && typed == host.commandBarTab?.url?.absoluteString
        let query = editing || scope != nil ? "" : typed
        let words = query.isEmpty ? [] : history.pages(for: query, limit: CommandRanker.historyLimit(historyOnly: mode == .history))
        // Pages close in meaning come under the ones with the words in them.
        let meaning = query.isEmpty ? [] : history.meaningPages(for: query)
        let pages = words.map { found in found + meaning.filter { page in !found.contains { $0.url == page.url } } }
        var results = CommandRanker.results(for: query, manager: host.commandBarTabs, profile: host.commandBarProfile, suggestions: suggestions, history: pages,
                                            editingCurrent: mode == .editCurrent, historyOnly: mode == .history,
                                            leavingOutFailed: controller == nil, otherLayout: otherLayout(for: query, in: host))
        if editing { results = [] }
        // Kavoom's commands act on a browser window's tabs: outside one there's nothing for them to act on.
        if controller == nil { results.removeAll { if case .action = $0.kind { true } else { false } } }
        if let scope {
            // Searching one site: the query there first, then suggestions, all searching that site.
            let q = typed.trimmingCharacters(in: .whitespaces)
            let queries = (q.isEmpty ? [] : [q]) + suggestions.filter { $0.lowercased() != q.lowercased() }.prefix(5)
            results = queries.compactMap { query in
                scope.url(for: query).map { CommandResult(kind: .searchOn($0), title: query, detail: String(localized: "Search \(scope.name)", comment: "Under each result while the command bar searches one site. The name is the site's, like YouTube."),
                                                         icon: FaviconStore.shared.cachedIcon(for: scope.home), symbol: "magnifyingglass") }
            }
            // What's typed read in another layout, when it's real words: searched there too, right under it.
            if let other = layoutGuess(for: q), other.readsFine, let url = scope.url(for: other.text) {
                let row = CommandResult(kind: .searchOn(url), title: other.text, detail: CommandRanker.otherLayoutDetail,
                                        icon: FaviconStore.shared.cachedIcon(for: scope.home), symbol: "keyboard")
                results.removeAll { $0 == row || $0.title == other.text }
                results.insert(row, at: min(1, results.count))
            }
            // Nothing typed yet: the site itself and where you've been on it, so the bar doesn't empty out at Tab.
            if q.isEmpty {
                let domain = (scope.home.host() ?? "").split(separator: ".").suffix(2).joined(separator: ".")
                var seen = Set([TabManager.normalize(scope.home)])
                results = [CommandResult(kind: .open(scope.home), title: scope.name, detail: CommandRanker.displayURL(scope.home),
                                         icon: FaviconStore.shared.cachedIcon(for: scope.home), symbol: "globe")]
                for entry in history.pages(for: domain, limit: 12) ?? [] where results.count < 6 {
                    let key = TabManager.normalize(entry.url)
                    guard entry.url.host()?.hasSuffix(domain) == true, entry.url.path.count > 1, !SearchFolding.isSearchResultsPage(entry.url),
                          seen.insert(key).inserted else { continue }
                    results.append(CommandResult(kind: .history(entry.url), title: entry.title.isEmpty ? CommandRanker.displayURL(entry.url) : entry.title,
                                                 detail: CommandRanker.displayURL(entry.url), icon: SiteIcons.shownIcon(for: entry.url, privateStore: host.commandBarTabs?.privateStore)))
                }
            }
        }
        // An inline completion becomes the first result.
        if let completionURL, !typed.isEmpty {
            let top = CommandResult(kind: .open(completionURL), title: CommandRanker.displayURL(completionURL), detail: "",
                                    icon: SiteIcons.shownIcon(for: completionURL, privateStore: host.commandBarTabs?.privateStore), symbol: "globe")
            results.removeAll { $0.kind == .open(completionURL) || $0.title == top.title }
            results.insert(top, at: 0)
            // After the search: the site you were on last, at the page you opened last there, when it isn't the one above.
            if let used = lastOpenedMatch(for: typed)?.url, TabManager.normalize(used) != TabManager.normalize(completionURL) {
                let row = CommandResult(kind: .open(used), title: CommandRanker.displayURL(used), detail: "",
                                        icon: SiteIcons.shownIcon(for: used, privateStore: host.commandBarTabs?.privateStore), symbol: "globe")
                results.removeAll { $0.kind == .open(used) || $0.title == row.title }
                results.insert(row, at: min(2, results.count))
            }
        }
        // A short window shows fewer rows rather than letting the list run off its bottom edge.
        return Array(results.prefix(rowsThatFit))
    }

    /// What's typed read in another keyboard layout, if it might have been typed in the wrong one: once for each text.
    /// Never while an input method is still composing, whose letters are on their way to being something else.
    private func layoutGuess(for query: String) -> LayoutFix.Guess? {
        if let layoutGuess, layoutGuess.typed == query { return layoutGuess.guess }
        guard (field.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return nil }
        let guess = query.isEmpty ? nil : LayoutFix.guesses(for: query, partial: true, layouts: layoutTyping.layouts()).first
        layoutGuess = (query, guess)
        return guess
    }

    /// The other layout's reading of what's typed, with what it matches: History's pages and the site it completes to
    /// (only when what's typed completes to none, whose completion stays first), read as the typed text's are. None
    /// when a pause in typing is about to fix the last word by the strict rules: it's not offered as well.
    private func otherLayout(for query: String, in host: CommandBarHost) -> CommandRanker.OtherLayout? {
        guard !query.isEmpty, let guess = layoutGuess(for: query), pauseFix(for: query)?.strict != true else { return nil }
        var other = CommandRanker.OtherLayout(text: guess.text, readsFine: guess.readsFine)
        other.history = otherLayoutHistory.pages(for: guess.text, limit: CommandRanker.historyLimit(historyOnly: mode == .history)) ?? []
        other.completion = otherLayoutCompletion(for: guess.text, in: host)
        return other
    }

    // MARK: Fixing the layout

    /// Fixes words typed in the wrong layout: after a space (the field's own, `FieldLayoutTyping`), and here after a
    /// pause in typing. Its switching of the Mac's layout and the words you took a fix back on, replaced in tests.
    var layoutTyping: FieldLayoutTyping { field.layoutTyping }
    /// How long typing pauses before the word being typed is looked at.
    static let layoutFixPause: TimeInterval = 0.5
    private var layoutPause: DispatchWorkItem?

    /// Each change starts the wait again; while an input method composes, there's nothing to look at.
    private func waitForPauseInTyping(_ editor: NSTextView) {
        layoutPause?.cancel()
        guard layoutTyping.isOn(), !editor.hasMarkedText() else { return }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.fixLayoutAfterPause() }
        }
        layoutPause = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.layoutFixPause, execute: work)
    }

    /// The fix a pause in typing makes: the last word, when the strict rules say it was typed in the wrong layout and
    /// isn't the start of a word as typed (`LayoutFix.autoFix`); or, the bar's own, the only word when its other
    /// layout's reading completes to a site you have, words or not ("нщгегиу" to "youtube", for youtube.com).
    private func pauseFix(for text: String) -> (word: String, conversion: KeyboardLayout.Conversion, strict: Bool)? {
        guard layoutTyping.isOn(), let last = text.last, !last.isWhitespace else { return nil }
        let word = String(text.reversed().prefix { !$0.isWhitespace }.reversed())
        let layouts = layoutTyping.layouts(), exceptions = layoutTyping.exceptions
        if let fix = LayoutFix.autoFix(word, layouts: layouts, exceptions: exceptions, partial: true) { return (word, fix, true) }
        guard word == text, !exceptions.contains(word.lowercased()), let guess = layoutGuess(for: text), let host,
              otherLayoutCompletion(for: guess.text, in: host) != nil,
              let conversion = LayoutFix.conversion(of: word, to: guess.text, layouts: layouts) else { return nil }
        return (word, conversion, false)
    }

    /// The site the other layout's reading completes to, as `otherLayout` finds it.
    private func otherLayoutCompletion(for text: String, in host: CommandBarHost) -> InlineCompletion.Match? {
        guard completion == nil, mode != .history, let prefix = CommandRanker.completionPrefix(for: text) else { return nil }
        let sites = otherLayoutHistory.completionSites(for: prefix) ?? []
        return CommandRanker.inlineCompletion(for: text, manager: host.commandBarTabs, profile: host.commandBarProfile, history: sites)
    }

    /// Typing paused: the last word, if it was typed in the wrong layout, is fixed in place and the layout switches
    /// (`FieldLayoutTyping.fix`); Delete or ⌘Z right after takes it back. Only with the caret at the end of what you
    /// typed, nothing selected (a completion showing means a site you've been to), and no input method composing.
    /// `strictOnly`: Return came first, and only a fix of words goes in before it; a site's row opens as it is.
    /// The short words before the word go with it (`LayoutAutoFix.plan`): "z yt ghbdtn" becomes "я не привет", and
    /// "z yt могу", typed after switching by hand, "я не могу".
    private func fixLayoutAfterPause(strictOnly: Bool = false) {
        layoutPause = nil
        guard isVisible, layoutTyping.isOn(), let editor = field.currentEditor() as? NSTextView, !editor.hasMarkedText(), field.stringValue == typed,
              editor.selectedRange() == NSRange(location: (typed as NSString).length, length: 0),
              let last = typed.last, !last.isWhitespace else { return }
        let word = String(typed.reversed().prefix { !$0.isWhitespace }.reversed())
        if let plan = layoutTyping.plan(for: word, in: typed) {
            layoutTyping.fix(plan, in: editor)
        } else if !strictOnly, let fix = pauseFix(for: typed), !fix.strict {
            layoutTyping.fix(fix.word, to: fix.conversion.text, words: [fix.word], with: fix.conversion, in: editor)
        }
    }

    /// Loads the first row ahead (`TopHitPreload`) where Return on it would open a web page in a new or empty tab.
    private func considerPreload() {
        guard LinkPrefetch.isOn, isVisible, scope == nil, mode != .history, let controller,
              case .open(let url, let httpFallback)? = results.first?.kind,
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""), !SettingsPage.isSettings(url),
              mode == .newTab || controller.tabManager.selectedTab?.isBlank == true,
              controller.routedSpace(for: url, arrival: .typed) == nil, beenTo(url) else {
            preload.consider(nil, httpFallback: false, in: nil)
            return
        }
        preload.consider(url, httpFallback: httpFallback, in: controller)
    }

    /// Only an address you've been to is loaded ahead, as Safari's Top Hit comes from history: what's typed is the
    /// first row as soon as it reads as an address, and a pause halfway through one ("paypal.co") mustn't run
    /// another site's page.
    private func beenTo(_ url: URL) -> Bool {
        if let completionURL, Tab.sameAddress(completionURL, url) { return true }
        if let requested = preload.requested, Tab.sameAddress(requested, url) { return true }
        return host?.commandBarProfile.history.item(for: url) != nil
    }

    private func display(_ fresh: [CommandResult], animated: Bool) {
        results = fresh
        while rows.count < results.count {
            let row = CommandRowView()
            row.onClick = { [weak self, weak row] event in
                guard let self, let row, let index = self.rows.firstIndex(where: { $0 === row }) else { return }
                self.activate(self.results[index], modifiers: event.modifierFlags)
            }
            row.hoverChanged = { [weak self, weak row] hovering in
                // Only a mouse that actually moved picks a row; a resting cursor must not steal the selection.
                guard let self, let row, hovering, NSEvent.mouseLocation != self.mouseAtOpen,
                      let index = self.rows.firstIndex(where: { $0 === row }) else { return }
                self.select(index)
            }
            rows.append(row)
            panel.addSubview(row)
        }
        while rows.count > results.count { rows.removeLast().removeFromSuperview() }
        for (row, result) in zip(rows, results) { row.isCompact = isAnchored; row.configure(result) }
        selectedIndex = min(selectedIndex, max(0, results.count - 1))
        if !results.isEmpty { selectedIndex = 0 }
        updateSelection()
        considerPreload()
        let frame = panelFrame()
        // While you type, the list never bounces: it grows at once to fit more, and gives back room only once the
        // results have stayed fewer for a moment (web suggestions arrive a beat after what's local). Either way its
        // edges go there on a spring, as Pastemind's search panel does (`FloatingPanelView.resize`): set off softly,
        // carried on at their speed when more results turn them mid-way.
        shrinkWork?.cancel()
        if animated, isVisible, frame.height < panel.frame.height, frame.minY == panel.frame.minY, frame.width == panel.frame.width {
            let work = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.isVisible else { return }
                    self.panel.resize(to: self.panelFrame())
                    self.panel.needsLayout = true
                }
            }
            shrinkWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: work)
            // Meanwhile the rows that are gone just aren't drawn; the panel keeps its size.
            panel.needsLayout = true
            return
        }
        if animated, isVisible { panel.resize(to: frame) } else { panel.frame = frame }
        panel.needsLayout = true
    }

    private func select(_ index: Int) {
        guard results.indices.contains(index) else { return }
        selectedIndex = index
        updateSelection()
    }

    /// Moves the selection by one row, wrapping around at either end.
    private func step(_ delta: Int) {
        guard !results.isEmpty else { return }
        land(on: (selectedIndex + delta + results.count) % results.count)
    }

    /// ⌘↑ and ⌘↓: the list's first row, or its last, as in a Mac list.
    private func jump(toEnd: Bool) {
        guard !results.isEmpty else { return }
        land(on: toEnd ? results.count - 1 : 0)
    }

    private func land(on index: Int) {
        select(index)
        // Focus stays in the field, so VoiceOver hears which row the keys landed on.
        let result = results[selectedIndex]
        Announcement.post([result.title, result.detail, result.actionLabel].filter { !$0.isEmpty }.joined(separator: ", "))
    }

    private func updateSelection() {
        // A note is never highlighted: there's nothing for Return to do on it.
        for (i, row) in rows.enumerated() { row.isSelected = i == selectedIndex && results[i].isActionable }
    }

    // MARK: Searching one site

    private func refreshHint() {
        hinted = scope == nil && mode != .history ? SiteSearch.match(typed) : nil
        hint.stringValue = hinted.map { String(localized: "Search \($0.name)", comment: "In the command bar, when what's typed names a site: Tab searches it. The name is the site's, like YouTube.") } ?? ""
        hint.isHidden = hinted == nil
        hintKey.isHidden = hinted == nil
        panel.needsLayout = true
    }

    #if DEBUG
    func debugTab() { if scope == nil, let site = hinted { setScope(site) } }
    #endif

    private func setScope(_ site: SiteSearch?) {
        let entering = site != nil && scope == nil, leaving = site == nil && scope != nil
        let before = field.frame
        scope = site
        if leaving { fadeOutChip() } else { chip.isHidden = site == nil }
        // The site's name in the space's accent, then a hairline, as a page heads itself ("mn | history"):
        // no capsule, no brand color.
        let theme = Brand.Theme.for(panel)
        chip.color = .clear
        chip.layer?.borderWidth = 0
        chipLabel.textColor = theme.accent
        chipLabel.stringValue = site?.name ?? ""
        completion = nil
        if site != nil {
            if entering { typedBeforeScope = typed }
            field.stringValue = ""
            typed = ""
            suggestions = []
        } else if leaving {
            // Back to exactly what you'd typed, cursor at its end: Tab by mistake costs nothing.
            field.stringValue = typedBeforeScope
            typed = typedBeforeScope
            (field.currentEditor() as? NSTextView)?.selectedRange = NSRange(location: (typedBeforeScope as NSString).length, length: 0)
        }
        let font = field.font ?? Tokens.Font.title(.regular)
        let placeholder = site.map { String(localized: "Search \($0.name)", comment: "Placeholder of the command bar's field while it searches one site. The name is the site's, like YouTube.") }
            ?? (mode == .history ? String(localized: "Search history", comment: "Placeholder of the command bar's field while it searches history.") : String(localized: "Search or enter address", comment: "Placeholder of the command bar's field."))
        field.placeholderAttributedString = NSAttributedString(string: placeholder,
                                                               attributes: [.font: font, .kern: Tokens.Font.voiceKern(font.pointSize), .foregroundColor: Tokens.Color.textTertiary])
        if let site { FaviconStore.shared.prefetch(for: site.home) }
        refreshHint()
        refreshResults(animated: true)
        if entering || leaving { animateScope(entering: entering, fieldFrom: before) }
    }

    /// Tab into a site: its chip pops in where your words were, and the field slides over to make room. Leaving
    /// slides it back. Nothing jumps.
    private func animateScope(entering: Bool, fieldFrom before: NSRect) {
        guard !Tokens.Motion.reduceMotion else { return }
        let curve = Tokens.Motion.snappy
        panel.layoutSubtreeIfNeeded()
        let after = field.frame
        if before != after, before != .zero {
            field.frame = before
            // Tab is how you get here, so it moves even from the keyboard.
            Tokens.Motion.animate(curve, evenFromKeyboard: true, moves: true) { self.field.animator().frame = after }
        }
        // The words you typed fade as the field empties, rather than vanishing.
        let fade = CATransition()
        fade.type = .fade
        fade.duration = Tokens.Motion.change.duration
        fade.timingFunction = Tokens.Motion.change.timing
        field.layer?.add(fade, forKey: "scope")
        guard entering, let layer = chip.layer else { return }
        // Grows from the chip's own middle: layers scale from their corner, so shift by half the shrink.
        let size = chip.bounds.size, k: CGFloat = 0.92
        let small = CATransform3DConcat(CATransform3DMakeScale(k, k, 1),
                                        CATransform3DMakeTranslation(size.width * (1 - k) / 2, size.height * (1 - k) / 2, 0))
        let pop = CABasicAnimation(keyPath: "transform")
        pop.fromValue = NSValue(caTransform3D: small)
        pop.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        pop.duration = Tokens.Motion.change.duration
        pop.timingFunction = Tokens.Motion.change.timing
        let show = CABasicAnimation(keyPath: "opacity")
        show.fromValue = 0
        show.toValue = 1
        show.duration = Tokens.Motion.snap.duration
        show.timingFunction = Tokens.Motion.snap.timing
        layer.add(pop, forKey: "pop")
        layer.add(show, forKey: "show")
    }

    private func fadeOutChip() {
        guard let layer = chip.layer, !chip.isHidden, !Tokens.Motion.reduceMotion else { chip.isHidden = true; return }
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            guard let self, self.scope == nil else { return }
            self.chip.isHidden = true
            layer.opacity = 1
            self.panel.needsLayout = true
        }
        let out = CABasicAnimation(keyPath: "opacity")
        out.fromValue = 1
        out.toValue = 0
        out.duration = Tokens.Motion.snap.duration
        out.timingFunction = Tokens.Motion.snap.timing
        layer.add(out, forKey: "hide")
        layer.opacity = 0
        CATransaction.commit()
    }

    // MARK: Typing

    func controlTextDidChange(_ obj: Notification) {
        guard let editor = field.currentEditor() as? NSTextView else { return }
        let text = field.stringValue
        let length = (text as NSString).length
        // What the field held before this change: what you'd typed, and the completion after it.
        let shown = completion.map { typed + $0.text.dropFirst(typed.count) } ?? typed
        let caretAtEnd = editor.selectedRange == NSRange(location: length, length: 0)
        let previous = completion
        let deleting = (deleteEvent != nil && NSApp.currentEvent === deleteEvent)
            || editor.undoManager?.isUndoing == true || editor.undoManager?.isRedoing == true
        let allowed = InlineCompletion.allowed(text, shown: shown, typed: typed, deleting: deleting,
                                               caretAtEnd: caretAtEnd, hasMarkedText: editor.hasMarkedText())
        typed = text
        // The page's icon goes once you type something else: what you'll open is no longer this page.
        let wasPageIcon = fieldIcon.imageScaling == .scaleProportionallyUpOrDown
        refreshFieldIcon()
        if wasPageIcon != showsPageIcon { panel.needsLayout = true }
        completion = nil
        completionAsked = nil
        // Not in a site search or history, and never while an input method is still composing.
        if allowed, scope == nil, host != nil, mode != .history {
            // A letter that agrees with the completion keeps it, unless it finished a host you've been to. One lookup per
            // keystroke, off the main thread: until History answers, only the completion already showing can stay.
            completion = InlineCompletion.next(previous: previous, found: foundCompletion(for: text), typed: text)
            fillCompletion(editor)
        } else {
            history.stopSites()
        }
        refreshHint()
        // The first row's page waits for typing to pause (`TopHitPreload.typed`).
        preload.typed()
        refreshResults(animated: true)
        waitForPauseInTyping(editor)
        // Searching history stays on this Mac: nothing you type there goes to the search engine.
        guard mode != .history, asksForSuggestions else { fetcher.cancel(); return }
        fetcher.fetch(text) { [weak self] list in
            guard let self, self.isVisible, self.typed == text else { return }
            self.suggestions = list
            self.mergeArrived()
        }
    }

    /// What History's sites complete the text to, once they're read; nil meanwhile (`completionArrived` follows up).
    private func foundCompletion(for text: String) -> InlineCompletion.Match? {
        guard let bare = CommandRanker.completionPrefix(for: text) else { return nil }
        guard let sites = history.completionSites(for: bare) else { completionAsked = text; return nil }
        guard let host else { return nil }
        return CommandRanker.inlineCompletion(for: text, manager: host.commandBarTabs, profile: host.commandBarProfile, history: sites)
    }

    /// The site the text means by when rather than by use: the one you were on last. Read with the completion's
    /// sites; nil until they are.
    private func lastOpenedMatch(for text: String) -> InlineCompletion.Match? {
        guard mode != .history, scope == nil, let host, let bare = CommandRanker.completionPrefix(for: text),
              let sites = history.lastOpenedSites(for: bare) else { return nil }
        return CommandRanker.inlineCompletion(for: text, manager: host.commandBarTabs, profile: host.commandBarProfile, history: sites, lastOpened: true)
    }

    /// What you typed stays as you typed it; the rest of the completion follows, selected, so the next letter replaces it.
    private func fillCompletion(_ editor: NSTextView) {
        guard let completion, completion.text.count > typed.count else { return }
        let length = (typed as NSString).length
        let rest = String(completion.text.dropFirst(typed.count))
        editor.replaceCharacters(in: NSRange(location: length, length: 0), with: rest)
        editor.selectedRange = NSRange(location: length, length: (rest as NSString).length)
    }

    /// History's sites arrived for what you typed: the completion they give fills in now, as if it had come at once,
    /// unless you've moved on since (the caret moved, a row picked with the arrows; another letter asks afresh).
    private func completionArrived() {
        guard isVisible, let asked = completionAsked, asked == typed, scope == nil, mode != .history, selectedIndex == 0,
              let editor = field.currentEditor() as? NSTextView, !editor.hasMarkedText() else { return }
        let atEnd = field.stringValue == typed && editor.selectedRange == NSRange(location: (typed as NSString).length, length: 0)
        guard atEnd || completionIsSelected(editor) else { return }
        completionAsked = nil
        let next = InlineCompletion.next(previous: completion, found: foundCompletion(for: typed), typed: typed)
        guard next != completion else { return }
        takeBackCompletion()
        completion = next
        fillCompletion(editor)
        refreshResults(animated: true)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveDown(_:)):
            step(1); return true
        case #selector(NSResponder.moveUp(_:)):
            step(-1); return true
        // ⌘↑ and ⌘↓: the first row and the last.
        case #selector(NSResponder.moveToBeginningOfDocument(_:)):
            jump(toEnd: false); return true
        case #selector(NSResponder.moveToEndOfDocument(_:)):
            jump(toEnd: true); return true
        case #selector(NSResponder.insertNewline(_:)):
            commit(modifiers: NSApp.currentEvent?.modifierFlags ?? []); return true
        // ⌥↩ reaches a text field as this, not as a plain newline.
        case #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
            commit(modifiers: (NSApp.currentEvent?.modifierFlags ?? []).union(.option)); return true
        case #selector(NSResponder.cancelOperation(_:)) where scope != nil:
            setScope(nil)
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            // The first Esc takes back the completion, leaving what you typed; the next closes the bar.
            if takeBackCompletion() {
                refreshResults(animated: true)
            } else {
                dismiss()
            }
            return true
        case #selector(NSResponder.insertTab(_:)):
            // Tab on a site's name searches that site; otherwise it accepts the inline completion.
            if scope == nil, let site = hinted {
                setScope(site)
            } else if completion != nil {
                acceptCompletion(textView)
            } else {
                step(1)
            }
            return true
        // Shift-Tab steps back up the list; focus stays in the field while the bar is open.
        case #selector(NSResponder.insertBacktab(_:)):
            step(-1)
            return true
        case #selector(NSResponder.deleteBackward(_:)) where scope != nil && field.stringValue.isEmpty:
            setScope(nil)
            return true
        // → and End take the completion as typed, caret after it. (End scrolls a text view rather than moving the caret.)
        case #selector(NSResponder.moveRight(_:)), #selector(NSResponder.moveToEndOfLine(_:)), #selector(NSResponder.moveToRightEndOfLine(_:)),
             #selector(NSResponder.moveToEndOfParagraph(_:)), #selector(NSResponder.scrollToEndOfDocument(_:)):
            guard completion != nil, field.stringValue != typed else { return false }
            acceptCompletion(textView)
            return true
        // Delete right after a word was fixed as you typed puts it back as typed.
        case #selector(NSResponder.deleteBackward(_:)) where field.layoutTyping.deleteBackward(in: textView):
            return true
        default:
            guard NSStringFromSelector(selector).hasPrefix("delete") else { return false }
            // Deleting the selected completion takes it back, the way Esc does, so Undo never brings it back as text.
            if completionIsSelected(textView), takeBackCompletion() {
                refreshResults(animated: true)
                return true
            }
            deleteEvent = NSApp.currentEvent
            return false
        }
    }

    /// The completion is showing after what you typed, selected the way it was filled in.
    private func completionIsSelected(_ editor: NSTextView) -> Bool {
        guard completion != nil, field.stringValue != typed, !editor.hasMarkedText() else { return false }
        let end = (typed as NSString).length
        return editor.selectedRange == NSRange(location: end, length: (field.stringValue as NSString).length - end)
    }

    /// Removes the completion from the field, leaving what you typed with the caret after it. It went in without
    /// Undo and leaves the same way, so Undo only ever sees what you typed.
    @discardableResult
    private func takeBackCompletion() -> Bool {
        guard completion != nil, field.stringValue != typed, let editor = field.currentEditor() as? NSTextView else { return false }
        let end = (typed as NSString).length
        editor.replaceCharacters(in: NSRange(location: end, length: (field.stringValue as NSString).length - end), with: "")
        editor.selectedRange = NSRange(location: end, length: 0)
        completion = nil
        return true
    }

    /// A letter about to replace the selected completion: it's taken back first, so the letter goes after what you
    /// typed and Undo doesn't remember the completion as something you replaced.
    private func letterWillReplaceCompletion(_ event: NSEvent) {
        guard isVisible, event.window === host?.window, let editor = field.currentEditor() as? NSTextView,
              editor.window?.firstResponder === editor, completionIsSelected(editor),
              event.modifierFlags.intersection([.command, .control]).isEmpty,
              let scalar = event.characters?.unicodeScalars.first,
              scalar.value >= 0x20, scalar.value != 0x7F, !(0xF700...0xF8FF).contains(scalar.value) else { return }
        takeBackCompletion()
    }

    @objc private func undoWillChange(_ note: Notification) {
        guard isVisible, let editor = field.currentEditor(), note.object as? UndoManager === editor.undoManager else { return }
        if takeBackCompletion() { refreshResults(animated: false) }
    }

    /// The completion becomes what you typed: the caret goes after it and it stays the first row.
    private func acceptCompletion(_ textView: NSTextView) {
        textView.selectedRange = NSRange(location: (field.stringValue as NSString).length, length: 0)
        typed = field.stringValue
    }

    private func commit(modifiers: NSEvent.ModifierFlags) {
        // Return before typing paused: a word about to be fixed is fixed first, so what's searched is what you meant.
        if let pause = layoutPause, !pause.isCancelled {
            pause.cancel()
            fixLayoutAfterPause(strictOnly: true)
        }
        if results.indices.contains(selectedIndex) {
            guard results[selectedIndex].isActionable else { return }
            activate(results[selectedIndex], modifiers: modifiers)
        } else if let destination = CommandRanker.destination(from: field.stringValue) {
            activate(CommandResult(kind: .open(destination.url, httpFallback: destination.httpFallback), title: "", detail: ""), modifiers: modifiers)
        } else if mode == .editCurrent, let tab = host?.commandBarTab, field.stringValue == tab.url?.absoluteString {
            tab.reload()
            dismiss()
        }
    }

    private func activate(_ result: CommandResult, modifiers: NSEvent.ModifierFlags) {
        guard let host, result.isActionable else { return }
        // From the new tab page, what's chosen opens in that new, empty tab.
        let editing = (mode == .editCurrent && host.commandBarTab != nil) || showsNewTabPage
        // The first row's page loaded ahead, taken before the bar goes (which lets go of it); closed if not opened.
        var ready = preload.handOver()
        defer { ready?.tab.close() }
        dismiss(restoringFocus: false)
        unsent = nil
        if host.commandBarOpen(result.kind, modifiers: modifiers, editing: editing) { return }
        guard let controller else { return }
        let manager = controller.tabManager
        let inBackground = modifiers.contains(.command)
        // ⌥↩ on Switch to Tab: a second copy of that page in a new tab instead.
        let forceNew = modifiers.contains(.option)
        let inCurrent = editing
        func open(_ url: URL, search: Bool = false, httpFallback: Bool = false) {
            if !inCurrent { Tutorial.complete("newTab") }
            // Routed sites open in their space (#286), never over the current page. Searches stay here.
            if !search, controller.openRouted(url, arrival: .typed, inBackground: inBackground && !inCurrent, by: .you,
                                              httpFallback: httpFallback) { return }
            // Loaded ahead: shown as it is, in the empty tab's place or as a new tab.
            if !search, !inBackground, let page = ready, Tab.sameAddress(url, page.requested) {
                let blank = manager.selectedTab.flatMap { $0.isBlank ? $0 : nil }
                if !inCurrent || blank != nil {
                    ready = nil
                    page.tab.preloadOpened()
                    if inCurrent, let blank { manager.replaceBlank(blank, with: page.tab) } else { manager.insertAsNewTab(page.tab) }
                    debugLog("preload opened \(url.absoluteString)")
                    return
                }
            }
            // Typed or chosen here: yours, so an app's link you typed opens without asking (the site's Block still holds).
            if inCurrent {
                manager.selectedTab?.load(url, by: .you, httpFallback: httpFallback)
                manager.selectedTab?.isSearchTab = search
            } else {
                let tab = manager.newTab(url: url, select: !inBackground, by: .you, httpFallback: httpFallback)
                tab.isSearchTab = search
            }
        }
        switch result.kind {
        case .open(let url, let httpFallback):
            // Back from the archive: it's a tab again, so it leaves the archive.
            TabArchive.shared.remove(url: url)
            open(url, httpFallback: httpFallback)
        case .history(let url):
            if let id = result.openTab, !forceNew, !inBackground, let tab = manager.tab(with: id) {
                manager.select(tab)
            } else {
                TabArchive.shared.remove(url: url)
                open(url)
            }
        case .search(let query), .suggestion(let query):
            open(Library.shared.searchEngine.searchURL(query), search: true)
        case .searchOn(let url):
            open(url, search: true)
        case .switchTo(let id):
            if forceNew || inBackground, let url = manager.tab(with: id)?.url {
                manager.newTab(url: url, select: !inBackground)
            } else if let tab = manager.tab(with: id) {
                manager.select(tab)
            }
        case .bookmark(let id):
            if let bookmark = Library.shared.bookmark(id) {
                if Library.shared.spaceID(ofBookmark: id) != manager.currentSpaceID, let space = Library.shared.spaceID(ofBookmark: id) {
                    manager.switchToSpace(space)
                }
                manager.openBookmark(bookmark)
            }
        case .action(let id):
            runAction(id)
            return
        case .note:
            return
        }
        if let webView = controller.selectedWebView { controller.window?.makeFirstResponder(webView) }
    }
}

extension CommandBarController {
    func runAction(_ id: String) {
        guard let controller else { return }
        switch id {
        case "import": ImportWindowController.show()
        case "passwords": PasswordsWindowController.show()
        case "clear-cache": controller.confirmClearCache()
        case "clear-cookies": controller.confirmClearCookies()
        case "feedback": Feedback.show(in: controller)
        case "report": ProblemReport.show(in: controller)
        case "history": HistoryPage.open(in: controller)
        case "archive": ArchivePage.open(in: controller)
        case "settings": SettingsPage.open(in: controller)
        // The page and window commands do what the menu bar's items of the same name do.
        case "pin", "unpin": controller.toggleBookmark(nil)
        case "favorite": controller.addToFavorites(nil)
        case "separate": controller.closeSplitView(nil)
        case "split":
            if let tab = controller.tabManager.selectedTab, let other = CommandRanker.splitPartner(for: tab, in: controller.tabManager) {
                controller.splitWithUndo(tab, with: other)
            }
        case "close-others": controller.closeOtherTabs(nil)
        case "close-below": controller.closeTabsBelow(nil)
        case "reopen": controller.reopenClosedTab(nil)
        case "new-space": controller.newSpace(nil)
        default:
            // A developer tool does what its menu item does.
            if let tool = DeveloperTool(commandID: id) { tool.run(in: controller); return }
            if let size = PageSizes.size(commandID: id) { controller.setPageSize(size.size); return }
            if id.hasPrefix("space:"), let space = UUID(uuidString: String(id.dropFirst(6))), Library.shared.space(space) != nil {
                controller.tabManager.switchToSpace(space)
            } else if id.hasPrefix("move:"), let space = UUID(uuidString: String(id.dropFirst(5))), Library.shared.space(space) != nil,
                      let tab = controller.tabManager.selectedTab, tab.bookmarkID == nil {
                controller.moveToSpaceWithToast(tab, spaceID: space)
            }
        }
    }
}

#if DEBUG
extension CommandBarController {
    func debugEnter() { commit(modifiers: []) }

    func debugType(_ text: String) {
        field.stringValue = text
        field.currentEditor()?.selectedRange = NSRange(location: (text as NSString).length, length: 0)
        controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
    }

    /// Types `text` into the field's editor a character at a time, as keys do.
    func debugTypeKeys(_ text: String) {
        guard let editor = field.currentEditor() as? NSTextView else { return }
        for character in text { editor.insertText(String(character), replacementRange: editor.selectedRange()) }
    }

    /// Delete in the field, as the key does.
    func debugDelete() { (field.currentEditor() as? NSTextView)?.doCommand(by: #selector(NSResponder.deleteBackward(_:))) }

    /// What's in the field, and the rows under it.
    var debugFieldText: String { field.stringValue }
    var debugRows: [CommandResult] { results }

    /// `preloadstate`: the first row's page loaded ahead, as it is now.
    var debugPreloadState: String {
        guard let tab = preload.tab else { return "preload none requested=\(preload.requested?.absoluteString ?? "-")" }
        return "preload tab url=\(tab.webView?.url?.absoluteString ?? "-") loading=\(tab.webView?.isLoading ?? false) audio=\(tab.isPlayingAudio) missed=\(tab.preloadMissed) muted=\(tab.isMuted)"
    }

    /// `bardrag`: drags the bar by its edge; `ending` releases.
    func debugDrag(_ dx: CGFloat, _ dy: CGFloat, ending: Bool) {
        guard isMovable else { return }
        if dragStart == nil { beginDrag() }
        drag(by: NSPoint(x: dx, y: dy))
        if ending { endDrag() }
    }

    /// `barreset`: as a double-click on the edge.
    func debugResetPosition() { if isMovable { resetPosition() } }

    var debugPanelFrame: NSRect { panel.frame }
    /// The bar's size as drawn this moment, mid-resize too (`barmotion`).
    var debugDrawnSize: NSSize { panel.debugDrawnSize }

    /// Esc in the field, as the key would press it.
    func debugEscape() {
        guard let editor = field.currentEditor() as? NSTextView else { dismiss(); return }
        _ = control(field, textView: editor, doCommandBy: #selector(NSResponder.cancelOperation(_:)))
    }
}
#endif

/// Dims the page under a floating panel; clicking it dismisses the panel.
final class ScrimView: ColorView {
    var onClick: (() -> Void)?

    init(dims: Bool = true) {
        super.init(color: dims ? Tokens.Color.scrim : nil)
        layer?.cornerRadius = Tokens.Radius.card
        layer?.cornerCurve = .continuous
    }

    required init?(coder: NSCoder) { fatalError() }

    override func mouseDown(with event: NSEvent) { onClick?() }
    override var mouseDownCanMoveWindow: Bool { false }

    /// Where the pointer reaches what's under it (in the window's terms): the sidebar slid out over the page under
    /// the command bar's.
    var letsThrough: ((NSPoint) -> Bool)?

    /// Clicks pass through while it fades out.
    private var isLeaving = false
    override func hitTest(_ point: NSPoint) -> NSView? {
        if isLeaving { return nil }
        if let letsThrough, let superview, letsThrough(superview.convert(point, to: nil)) { return nil }
        return super.hitTest(point)
    }

    /// Fades in from its current opacity, reversing a fade-out instead of flashing. `evenFromKeyboard`: fade even from
    /// a key (a peek), unlike the command bar. `animated` false: shown at once.
    func show(evenFromKeyboard: Bool = false, animated: Bool = true) {
        isLeaving = false
        let shown = layer?.presentation()?.opacity
        Tokens.Motion.withoutAnimation { alphaValue = animated ? shown.map { CGFloat($0) } ?? 0 : 1 }
        guard animated else { layer?.removeAnimation(forKey: "opacity"); return }
        Tokens.Motion.fadeBackdrop(self, entering: true, evenFromKeyboard: evenFromKeyboard)
    }

    /// `evenFromKeyboard`: it fades with something that leaves even from a key (a peek), rather than going at once
    /// with the command bar.
    func hide(evenFromKeyboard: Bool = false) {
        isLeaving = true
        Tokens.Motion.fadeBackdrop(self, entering: false, evenFromKeyboard: evenFromKeyboard) {
            if self.isLeaving { self.removeFromSuperview() }
        }
    }
}

/// An image view that passes presses through.
final class PassiveImageView: NSImageView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// The command bar's caret, blinking in a smooth fade. The Mac's own fades in four steps at ten frames a second
/// (`NSTextInsertionIndicator`): hardly seen on a small dark caret, but the bar's tall one in the space's accent showed
/// every step, and its blink read as stutter. The Mac's caret stays, clear, and says where the caret is and when it
/// shows; this one is drawn inside it, so it goes wherever the Mac's goes, solid while it moves and fading once it
/// rests, as the Mac's does.
@MainActor
final class SmoothCaret {
    private final class Bar: NSView {
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.cornerRadius = 1
        }
        required init?(coder: NSCoder) { fatalError() }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    private let bar = Bar()
    private weak var field: NSTextField?
    /// The window's editor while it types in the field, its own caret made clear.
    private weak var editor: NSTextView?
    /// The Mac's caret this one is drawn in, whose moves it hears.
    private weak var followed: NSTextInsertionIndicator?
    private var observers: [NSObjectProtocol] = []
    private var followToken: NSObjectProtocol?
    private static let blinkKey = "blink"

    var color: NSColor = .textInsertionPointColor { didSet { paint() } }

    init(field: NSTextField) { self.field = field }

    /// The field is being typed in: the Mac's caret goes clear, and this one takes its place.
    func attach() {
        guard let field, let editor = field.currentEditor() as? NSTextView else { return }
        editor.insertionPointColor = .clear
        self.editor = editor
        paint()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        let center = NotificationCenter.default
        // A caret moved by a letter, an arrow or a click comes back solid.
        observers.append(center.addObserver(forName: NSTextView.didChangeSelectionNotification, object: editor, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        })
        observers.append(center.addObserver(forName: NSControl.textDidEndEditingNotification, object: field, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.detach() }
        })
        if let window = field.window {
            for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
                // A turn later, once the Mac has shown or hidden its own.
                observers.append(center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    DispatchQueue.main.async { MainActor.assumeIsolated { self?.refresh() } }
                })
            }
        }
        refresh()
    }

    /// Typing left the field: the Mac's caret is whole again for whatever field takes the window's editor next.
    func detach() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        follow(nil)
        bar.layer?.removeAnimation(forKey: Self.blinkKey)
        bar.removeFromSuperview()
        editor?.insertionPointColor = .textInsertionPointColor
        editor = nil
    }

    /// Whether the Mac's caret shows (not over a selection, nor in a window you're not using); moved, the blink
    /// starts over, solid.
    private func refresh() {
        guard let field, let editor, field.currentEditor() === editor else { return }
        let indicator = Self.indicator(in: field)
        follow(indicator)
        guard let indicator, let window = field.window, window.isKeyWindow, window.firstResponder === editor,
              editor.selectedRange().length == 0, indicator.displayMode != .hidden else {
            bar.isHidden = true
            bar.layer?.removeAnimation(forKey: Self.blinkKey)
            return
        }
        // Inside the Mac's caret, as wide as its own line and centered on it: it carries this one wherever it goes.
        if bar.superview !== indicator { indicator.addSubview(bar) }
        bar.frame = NSRect(x: -1, y: 0, width: 2, height: indicator.bounds.height)
        bar.isHidden = false
        blink()
    }

    /// Hears the Mac's caret move, which it does after the selection changes, sometimes a turn later.
    private func follow(_ indicator: NSTextInsertionIndicator?) {
        guard indicator !== followed else { return }
        if let followToken { NotificationCenter.default.removeObserver(followToken) }
        followToken = nil
        followed = indicator
        guard let indicator else { return }
        indicator.postsFrameChangedNotifications = true
        followToken = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: indicator, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    /// Solid for half a second, then a soft fade out and back, a second each time round, as the Mac's caret keeps
    /// time; eased, and drawn at up to 60 frames a second.
    private func blink() {
        guard let layer = bar.layer else { return }
        layer.removeAnimation(forKey: Self.blinkKey)
        let blink = CAKeyframeAnimation(keyPath: "opacity")
        blink.values = [1, 1, 0, 0, 1]
        blink.keyTimes = [0, 0.5, 0.65, 0.85, 1]
        let hold = CAMediaTimingFunction(name: .linear), fade = CAMediaTimingFunction(name: .easeInEaseOut)
        blink.timingFunctions = [hold, fade, hold, fade]
        blink.duration = 1
        blink.repeatCount = .infinity
        blink.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        layer.add(blink, forKey: Self.blinkKey)
    }

    private func paint() {
        bar.effectiveAppearance.performAsCurrentDrawingAppearance { bar.layer?.backgroundColor = color.cgColor }
    }

    /// The Mac's caret for the field's editor: drawn over the field, beside the editor rather than inside it.
    private static func indicator(in field: NSView) -> NSTextInsertionIndicator? {
        func find(_ view: NSView) -> NSTextInsertionIndicator? {
            if let indicator = view as? NSTextInsertionIndicator { return indicator }
            for sub in view.subviews { if let found = find(sub) { return found } }
            return nil
        }
        return find(field)
    }
}

/// Snap guides for a dragged command bar: a vertical line at the default center and a horizontal one at its top, each
/// shown only while snapped.
final class CommandBarGuides: NSView {
    private let vertical = CALayer()
    private let horizontal = CALayer()
    var color: NSColor = Tokens.Color.textTertiary { didSet { refreshColor() } }
    private var x: CGFloat?
    private var y: CGFloat?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        for line in [vertical, horizontal] {
            line.opacity = 0
            line.cornerRadius = Tokens.Metric.hairline / 2
            layer?.addSublayer(line)
        }
        refreshColor()
    }

    required init?(coder: NSCoder) { fatalError() }

    nonisolated override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshColor()
    }

    private func refreshColor() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let line = cgColor(color.withAlphaComponent(0.7))
            Tokens.Motion.withoutAnimation { [vertical, horizontal].forEach { $0.backgroundColor = line } }
        }
    }

    /// In overlay coordinates; nil fades that line out.
    func show(x: CGFloat?, y: CGFloat?) {
        if let x { self.x = x }
        if let y { self.y = y }
        place()
        CATransaction.begin()
        CATransaction.setAnimationDuration(Tokens.Motion.snap.duration)
        CATransaction.setAnimationTimingFunction(Tokens.Motion.snap.timing)
        vertical.opacity = x == nil ? 0 : 1
        horizontal.opacity = y == nil ? 0 : 1
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        place()
    }

    private func place() {
        let inset = Tokens.Space.x2, line = Tokens.Metric.hairline
        Tokens.Motion.withoutAnimation {
            if let x { vertical.frame = NSRect(x: floor(x), y: inset, width: line, height: max(0, bounds.height - inset * 2)) }
            if let y { horizontal.frame = NSRect(x: inset, y: floor(y), width: max(0, bounds.width - inset * 2), height: line) }
        }
    }
}
