import AppKit

/// The slim strip on top of each pane in split view, on the page card's own surface: back, forward and reload at the
/// leading end, the page's site, and the split's own buttons at the trailing end. A hairline under it keeps it apart
/// from the page. The pane you're not in dims it (`PageCardView`).
///
/// Every strip, up in the bar or on its card, looks as the bar does over a single page (`TopBarView`), so a split
/// reads as that bar cut in pieces: the bar's glyphs in its ink, and the page's name as the bar has it, plain text at
/// the leading end that turns a field under the pointer, Site Controls showing only then. Up in the bar its buttons
/// and field are the bar's size too, and so they are on a card under the bar (a stacked split's lower panes,
/// `matchesBar`), so every strip in the window is one height; on a card in a window without the bar, a pane's.
///
/// Everything in it belongs to its own pane's page (`show(_:)`), never the selected tab: its buttons act on that page,
/// and its address and loading state are that page's.
final class PaneHeaderView: NSView {
    let back = PaneHeaderView.button("chevron.left", toolTip: String(localized: "Back", comment: "Tooltip of a button in the strip on top of each page of a split view: goes back."))
    let forward = PaneHeaderView.button("chevron.right", toolTip: String(localized: "Forward", comment: "Tooltip of a button in the strip on top of each page of a split view: goes forward."))
    let reload = PaneHeaderView.button("arrow.clockwise", toolTip: String(localized: "Reload", comment: "Tooltip of a button in the strip on top of each page of a split view: reloads the page."))
    let orientation = PaneHeaderView.button("rectangle.split.1x2", toolTip: String(localized: "Stack Vertically", comment: "Tooltip of a button in the strip on top of each page of a split view: stacks the two pages one above the other."))
    let swap = PaneHeaderView.button("arrow.left.arrow.right", toolTip: String(localized: "Swap Sides", comment: "Tooltip of a button in the strip on top of each page of a split view: swaps the two pages."))
    /// Enlarges this pane over the others for a moment, and puts it back (#160).
    let zoom = PaneHeaderView.button("arrow.up.left.and.arrow.down.right", toolTip: PaneHeaderView.zoomTitle(false))
    /// This pane is the one enlarged over the others: its zoom button puts it back.
    var isZoomed = false {
        didSet {
            guard isZoomed != oldValue else { return }
            zoom.symbol = isZoomed ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right"
            zoom.toolTip = Self.zoomTitle(isZoomed)
        }
    }

    /// Zoom Pane, or Return Pane while it's zoomed: the button's, the menu bar's and ⋯'s name for it.
    static func zoomTitle(_ zoomed: Bool) -> String {
        zoomed ? String(localized: "Return Pane", comment: "Tooltip and menu item: puts the enlarged page of a split view back in its place among the others.")
               : String(localized: "Zoom Pane", comment: "Tooltip and menu item: enlarges one page of a split view over the others for a moment, without changing where it is.")
    }
    let close = PaneHeaderView.button("rectangle.split.2x1.slash", toolTip: String(localized: "Separate Tabs", comment: "Tooltip of a button in the strip on top of each page of a split view: ends the split view, keeping both tabs."))
    /// Closes this pane's page; the other one fills the window, as closing either half from the sidebar does.
    let closeTab = PaneHeaderView.button("xmark", toolTip: String(localized: "Close Tab", comment: "Tooltip of a button in the strip on top of each page of a split view: closes that page's tab, leaving the other page."))
    /// Where the split's own buttons go when the pane is too narrow for them beside its address.
    let more = PaneHeaderView.button("ellipsis", toolTip: String(localized: "More", comment: "Tooltip of a button in the strip on top of each page of a narrow split view: opens a menu with the split's buttons that don't fit."))
    /// The page's address: click it to edit it, as the sidebar's address does for the page you're in.
    let address = PaneAddressView()
    private let line = ColorView(color: Tokens.Color.separator)
    /// Keeps the window still under the strip on the page, in the title bar's band too (`TitleBandGuard`).
    let windowGuard = TitleBandGuard()
    private(set) weak var tab: Tab?
    private var token: SignalToken?
    /// A strip's height on its card in a window without the bar above the page.
    static let height = Tokens.Pane.height
    /// On its card in a window with the bar above the page: the bar's size, as the strips up in the bar are, so a
    /// stacked split's lower panes have the strip the top one has (`BrowserRootView.showsTopBar`).
    var matchesBar = false { didSet { if matchesBar != oldValue { needsLayout = true } } }
    /// The bar's height with the bar above the page, a pane's without it.
    static func height(matchingBar: Bool) -> CGFloat { matchingBar ? TopBarView.height : height }
    /// Its height now: up in the bar or matching it, the bar's.
    var stripHeight: CGFloat { Self.height(matchingBar: barSized) }
    /// Up in the bar or matching it: the bar's buttons and field.
    private var barSized: Bool { isInBar || matchesBar }
    static let siteControlsTitle = String(localized: "Site Controls", comment: "Name of the button by the address that opens the site panel: its tooltip and VoiceOver name.")
    /// Clicked the address: edit this pane's page's address (the window focuses the pane first).
    var onEditAddress: ((Tab) -> Void)?
    /// The link before the address clicked: copy this pane's page's address.
    var onCopyLink: ((Tab) -> Void)?
    /// Site Controls asked for, from the button at the address's end or ⋯: for this pane's page, under this view (#160).
    var onSiteControls: ((Tab, NSView) -> Void)?
    /// A split of two has swap and the layout; a tile group's pages keep the places they were dropped in (#160).
    var arrangesSplit = true { didSet { if arrangesSplit != oldValue { needsLayout = true } } }
    /// Up in the bar above the page (`TopBarView.strips`) instead of on the pane's card: the bar's height, on the
    /// window's frame, no hairline, and like the bar it moves the window and zooms it on a double-click; pressed with
    /// ⌘, it picks its pane up instead (`mouseDown`).
    var isInBar = false {
        didSet {
            guard isInBar != oldValue else { return }
            line.isHidden = isInBar
            refreshInk()
            needsLayout = true
        }
    }
    /// Up in the bar with its pane's card reaching up behind it (framed, `BrowserRootView.joinsBar`): its ink reads
    /// on the card's ground, its page's color, as on the card, rather than on the window's frame.
    var isOnCard = false { didSet { if isOnCard != oldValue { refreshInk(); needsLayout = true } } }
    /// Its card's own edge along the strip's top, none on a card that meets the window's.
    var cardEdge = Tokens.Metric.hairline { didSet { if cardEdge != oldValue { needsLayout = true } } }
    /// The bar's glyph, in the bar's ink.
    static func button(_ symbol: String, toolTip: String) -> IconButton {
        let button = IconButton(symbol: symbol, size: Tokens.Pane.button, symbolSize: Tokens.Sidebar.glyph, toolTip: toolTip)
        button.isChrome = true
        return button
    }

    private var buttons: [IconButton] { [back, forward, reload, zoom, swap, orientation, close, more, closeTab] }

    /// The side of the strip's buttons: the bar's in the bar, or matching it.
    private var buttonSide: CGFloat { barSized ? Tokens.Sidebar.button : Tokens.Pane.button }
    /// How far in from the strip's ends its first and last buttons keep (`layout`).
    var edge: CGFloat { !overCard ? 0 : isInBar ? Tokens.Sidebar.edge : Tokens.Radius.card }

    override init(frame: NSRect) {
        super.init(frame: frame)
        // The link over the address's field, inside its start.
        [windowGuard, back, forward, reload, address, address.leadingMark, zoom, swap, orientation, close, more, closeTab, line].forEach { addSubview($0) }
        // As the bar's own over a single page: the site in the pane's middle after a link that copies it, a field only
        // under the pointer, with Site Controls at its end then.
        address.isCapsule = true
        address.siteControlsOnHover = true
        address.linkToolTip = String(localized: "Copy Link", comment: "Edit menu item.")
        // Another site's name: laid out again for its width.
        address.onFittingChange = { [weak self] in self?.needsLayout = true }
        address.leadingMark.onClick = { [weak self] _ in
            guard let self, let tab = self.tab else { return }
            self.onCopyLink?(tab)
        }
        more.onClick = { [weak self] _ in self?.showMore() }
        back.onClick = { [weak self] _ in self?.tab?.goBack() }
        forward.onClick = { [weak self] _ in self?.tab?.goForward() }
        reload.onClick = { [weak self] _ in
            guard let tab = self?.tab else { return }
            tab.isLoading ? tab.stopLoading() : tab.reload()
        }
        address.onClick = { [weak self] _ in
            guard let self, let tab = self.tab else { return }
            self.onEditAddress?(tab)
        }
        address.drop.onDrop = { [weak self] destination in
            guard let tab = self?.tab else { return false }
            tab.load(destination.url, httpFallback: destination.httpFallback)
            return true
        }
        address.siteControls.onClick = { [weak self] _ in self?.openSiteControls() }
        address.siteControls.onRightClick = { [weak self] _ in self?.openSiteControls(); return nil }
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Site Controls for this pane's page: under the address, or under ⋯ while the address has no room for its button.
    private func openSiteControls() {
        guard let tab else { return }
        onSiteControls?(tab, address.isHidden ? more : address)
    }

    nonisolated override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { isInBar }

    /// Pressed on the strip (not its buttons or address) and moved past `dragThreshold`: the pane is picked up, to be
    /// put somewhere else in its group (#160). Called with the press and the move that got past it.
    var onDrag: ((Tab, _ press: NSEvent, _ moved: NSEvent) -> Void)?
    /// How far the pointer goes before a press is a drag, so a click stays a click.
    static let dragThreshold: CGFloat = 4

    override func mouseDown(with event: NSEvent) {
        // Up in the bar, the strip is the bar's: it moves the window, as the rest of the bar does. With ⌘ held it's the
        // pane's, to carry it elsewhere in the group or out into the sidebar, as on its card. The press comes here
        // first either way: the strip's guard keeps the window server from taking it (`TitleBandGuard`).
        if isInBar, !event.modifierFlags.contains(.command) { window?.titleBarMouseDown(event); return }
        guard let window, let tab, let onDrag else { super.mouseDown(with: event); return }
        let start = event.locationInWindow
        var moved: NSEvent?
        window.trackEvents(matching: [.leftMouseDragged, .leftMouseUp], timeout: .infinity, mode: .eventTracking) { next, stop in
            guard let next else { return }
            if next.type == .leftMouseUp { stop.pointee = true; return }
            if hypot(next.locationInWindow.x - start.x, next.locationInWindow.y - start.y) >= Self.dragThreshold {
                moved = next
                stop.pointee = true
            }
        }
        if let moved { onDrag(tab, event, moved) }
    }

    // MARK: Ink

    /// The color under the strip, its pane's page color on the card (nil: the card's plain ground). Its icons and text
    /// turn light or dark, whichever reads more clearly on it, as the bar above the page does (`TopBarView.pageColor`):
    /// on a dark page they'd be dark on dark otherwise.
    var ground: NSColor? {
        didSet {
            guard ground != oldValue else { return }
            refreshInk()
        }
    }

    private func refreshInk() {
        // Up in the bar on the window's frame, the bar's own appearance is the strip's; over its card, its card's.
        appearance = overCard ? PageBar.inkAppearance(on: ground).flatMap(NSAppearance.init(named:)) : nil
        // On its card the washes under the pointer are a page's, whatever its color: the frame's white ones are for
        // the window's frame.
        let onPage = overCard
        (buttons + [address.siteControls, address.leadingMark]).forEach { $0.isOnPage = onPage }
    }

    func setVertical(_ vertical: Bool) {
        orientation.symbol = vertical ? "rectangle.split.2x1" : "rectangle.split.1x2"
        orientation.toolTip = vertical ? String(localized: "Side by Side", comment: "Tooltip of a button in the strip on top of each page of a split view: lays the two pages side by side.")
                                     : String(localized: "Stack Vertically", comment: "Tooltip of a button in the strip on top of each page of a split view: stacks the two pages one above the other.")
        swap.symbol = vertical ? "arrow.up.arrow.down" : "arrow.left.arrow.right"
        swap.toolTip = vertical ? String(localized: "Swap Top and Bottom", comment: "Tooltip of a button in the strip on top of each page of a split view: swaps the two stacked pages.")
                              : String(localized: "Swap Sides", comment: "Tooltip of a button in the strip on top of each page of a split view: swaps the two pages.")
        // The whole split's, not this page's: with its shortcut, as the window's own buttons say theirs.
        close.toolTip = Shortcuts.tooltip(String(localized: "Separate Tabs", comment: "Tooltip of a button in the strip on top of each page of a split view: ends the split view, keeping both tabs."),
                                          for: #selector(BrowserWindowController.closeSplitView(_:)))
    }

    func show(_ tab: Tab?) {
        if tab !== self.tab || token == nil {
            self.tab = tab
            token = tab?.changed.observe { [weak self, weak tab] change in
                // Only this pane's own page: a change from a page the header no longer shows is old news.
                guard let self, let tab, tab === self.tab else { return }
                if change == .url || change == .navigation || change == .loading { self.refresh() }
            }
        }
        refresh()
    }

    private func refresh() {
        back.isEnabled = tab?.canGoBackOrReturn ?? false
        forward.isEnabled = tab?.canGoForward ?? false
        let loading = tab?.isLoading ?? false
        reload.symbol = loading ? "xmark" : "arrow.clockwise"
        reload.toolTip = loading ? String(localized: "Stop", comment: "Tooltip of a button in the strip on top of each page of a split view: stops the page loading.") : String(localized: "Reload", comment: "Tooltip of a button in the strip on top of each page of a split view: reloads the page.")
        // The page's name as the bar has it over a single page: its site.
        address.text = TopBarView.addressText(for: tab?.url)
        address.notSecure = tab?.isNotSecure == true && tab?.url != nil
        needsLayout = true
    }

    /// What the strip shows at a width, most first: its buttons give way one step at a time so the address keeps
    /// `Pane.addressMinWidth` and the close button is never cut. Swap and the layout go into ⋯ first, then Separate,
    /// then Forward, then Reload; Back and close stay.
    enum Fit: Int, CaseIterable, Comparable {
        case all, splitInMore, separateInMore, noForward, noReload
        static func < (a: Fit, b: Fit) -> Bool { a.rawValue < b.rawValue }
        var showsForward: Bool { self < .noForward }
        var showsReload: Bool { self < .noReload }
        var showsSplitButtons: Bool { self == .all }
        var showsSeparate: Bool { self < .separateInMore }
        var showsMore: Bool { self > .all }
        /// Buttons at the leading end, and at the trailing end before the close button.
        var leading: Int { 1 + (showsForward ? 1 : 0) + (showsReload ? 1 : 0) }
        /// Zoom, swap and the layout go together.
        var trailing: Int { (showsSplitButtons ? 3 : 0) + (showsSeparate ? 1 : 0) + (showsMore ? 1 : 0) }
    }

    /// The first fit, most buttons first, that leaves the address its room. Zoom, swap and the layout stay out only
    /// while the address shows whole, up to twice `Pane.addressMinWidth`; the rest give way only to keep it that
    /// minimum. Too narrow for any, the fewest buttons.
    /// Without swap and the layout (`arrangesSplit` off), they take no room in any fit; zoom does. `button`: the
    /// buttons' side, the bar's in the bar.
    static func fit(width: CGFloat, edge: CGFloat, address: CGFloat, splitButtons: Bool = true, button: CGFloat = Tokens.Pane.button) -> Fit {
        let b = button, gap = Tokens.Space.x2
        for fit in Fit.allCases {
            let need = min(address, Tokens.Pane.addressMinWidth * (fit == .all ? 2 : 1))
            let lo = edge + CGFloat(fit.leading) * b + gap
            let trailing = fit.trailing - (!splitButtons && fit.showsSplitButtons ? 2 : 0)
            let hi = width - edge - b - gap - CGFloat(trailing) * b - gap
            if hi - lo >= need { return fit }
        }
        return .noReload
    }

    /// The address pill in a button row: centered on `center` (the page's middle), as wide as its address (`fitting`),
    /// within the `room` the buttons leave and shifted to avoid clipping. Over the card it widens to a comfortable
    /// width (`addressMaxWidth`), like an address field. The top bar's, when its address doesn't span its room (#275).
    static func pillFrame(center: CGFloat, room: ClosedRange<CGFloat>, fitting: CGFloat, overCard: Bool, midY: CGFloat) -> NSRect {
        let h = Tokens.Pane.addressHeight
        let width = max(0, min(room.upperBound - room.lowerBound, overCard ? addressMaxWidth : fitting))
        let x = min(max(center - width / 2, room.lowerBound), room.upperBound - width)
        return NSRect(x: round(x), y: midY - h / 2, width: width, height: h)
    }

    /// Hidden when too narrow to read.
    static func pillFits(_ frame: NSRect) -> Bool { frame.width >= PaneAddressView.padding * 3 }

    private var currentFit = Fit.all
    /// The widest the address grows over its card.
    static let addressMaxWidth: CGFloat = 560
    /// On its card's top, on the card or up in the bar with the card behind it, rather than on the window's frame.
    private var overCard: Bool { !isInBar || isOnCard }

    /// The buttons the strip has no room for, in its own menu under ⋯.
    private func showMore() {
        if let open = MenuPanel.current, open.anchor === more { open.close(); return }
        func item(_ button: IconButton, title: String? = nil) -> MenuPanel.Entry {
            .item(.init(title: title ?? button.toolTip ?? "", symbol: button.symbol, isEnabled: button.isEnabled) { [weak button] in
                if let button, let event = NSApp.currentEvent { button.onClick?(event) }
            })
        }
        var entries: [MenuPanel.Entry] = []
        // The address too narrow for its own button: Site Controls comes here, first, as it's about the page.
        if !address.showsSiteControls, tab != nil {
            entries.append(.item(.init(title: Self.siteControlsTitle, symbol: address.siteControls.symbol) { [weak self] in self?.openSiteControls() }))
            entries.append(.separator)
        }
        if !currentFit.showsForward { entries.append(item(forward)) }
        if !currentFit.showsReload { entries.append(item(reload)) }
        if !entries.isEmpty { entries.append(.separator) }
        entries.append(item(zoom))
        if arrangesSplit { entries += [item(swap), item(orientation)] }
        if !currentFit.showsSeparate {
            entries.append(item(close, title: String(localized: "Separate Tabs", comment: "Tooltip of a button in the strip on top of each page of a split view: ends the split view, keeping both tabs.")))
        }
        more.isSelected = true
        MenuPanel.show(entries, from: more) { [weak self] in self?.more.isSelected = false }
    }

    override func layout() {
        super.layout()
        let b = buttonSide
        // In the bar on the window's frame, the buttons start and end at the strip's edges (the bar sets them where its
        // own would be), on its middle line, the traffic lights' line. Over its card's top in the bar, they keep in from
        // its edges as the bar's own do from a single page's card (`TopBarView.insets`). On the card, they keep the
        // card's radius in, so the first and last clear its rounded corners and sit as far in from one edge as from
        // the other: every pane's strip in a window alike.
        let edge = self.edge
        let y = barSized ? round((bounds.height - b) / 2) : floor((bounds.height - Tokens.Metric.hairline - b) / 2)
        let fit = Self.fit(width: bounds.width, edge: edge, address: address.text.isEmpty ? 0 : address.fittingWidth + PaneAddressView.leadingRoom,
                           splitButtons: arrangesSplit, button: b)
        currentFit = fit
        forward.isHidden = !fit.showsForward
        reload.isHidden = !fit.showsReload
        swap.isHidden = !fit.showsSplitButtons || !arrangesSplit
        orientation.isHidden = !fit.showsSplitButtons || !arrangesSplit
        zoom.isHidden = !fit.showsSplitButtons
        close.isHidden = !fit.showsSeparate
        more.isHidden = !fit.showsMore
        var x = edge
        for button in [back, forward, reload] where !button.isHidden {
            button.frame = NSRect(x: x, y: y, width: b, height: b)
            x += b
        }
        closeTab.frame = NSRect(x: bounds.width - edge - b, y: y, width: b, height: b)
        // A little room between the split's own buttons and the one that closes the page, so it isn't hit by mistake.
        var trailing = closeTab.frame.minX - Tokens.Space.x2
        for button in [more, close, orientation, swap, zoom] where !button.isHidden {
            button.frame = NSRect(x: trailing - b, y: y, width: b, height: b)
            trailing -= b
        }
        buttons.forEach { $0.isRound = true }
        // As the bar's own over a single page: a field over the pane's middle, as wide as the buttons leave it up to
        // `addressMaxWidth`, the site in its middle, the link inside its start and Site Controls inside its end. On a
        // card in a window without the bar, a pane's height.
        let h = barSized ? TopBarView.fieldHeight : Tokens.Pane.addressHeight
        let room = (x + Tokens.Space.x1)...max(x + Tokens.Space.x1, trailing - Tokens.Space.x1)
        let field = PaneHeaderView.pillFrame(center: bounds.midX, room: room, fitting: Self.addressMaxWidth, overCard: false, midY: y + b / 2)
        address.frame = NSRect(x: field.minX, y: round(y + b / 2 - h / 2), width: field.width, height: h)
        if barSized, overCard { (address.frame.origin.y, address.frame.size.height) = TopBarView.fieldRow(cardEdge: cardEdge, pixel: pixelScale) }
        address.isHidden = address.text.isEmpty || !Self.pillFits(address.frame)
        let mark = min(b, h - 4)
        address.leadingMark.frame = NSRect(x: address.frame.minX + (h - mark) / 2, y: round(y + b / 2 - mark / 2), width: mark, height: mark)
        address.leadingMark.isHidden = address.isHidden
        address.leadingReserve = address.leadingMark.frame.maxX - address.frame.minX
        // The bar's size, it ends in the bar's own line.
        let foot = barSized ? 1 / pixelScale : Tokens.Metric.hairline
        line.frame = NSRect(x: 0, y: bounds.height - foot, width: bounds.width, height: foot)
        windowGuard.frame = bounds
    }
}

/// Laid under a view in the band where a title bar would be, keeps a press there from moving the window. With
/// `.fullSizeContentView` the window server itself starts moving the window on a press in that band, before the app
/// sees it, everywhere but the parts AppKit marks as taken. It marks only controls (`NSControl`s) whose
/// `mouseDownCanMoveWindow` is false; a plain view's own false counts below the band but not in it. This control
/// marks its frame, and takes no clicks itself: they go to the view it lies under. Hidden, it marks nothing.
final class TitleBandGuard: NSControl {
    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var mouseDownCanMoveWindow: Bool { false }
    /// Out of the key view loop. Not by refusing first responder: AppKit then leaves the control out of the region.
    override var canBecomeKeyView: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// A pane's address, and the top bar's: the page's site, plain text that turns a field under the pointer
/// (`spansRoom`), or a small field with a faint fill and 1px border; clicking edits it. The top bar has one too
/// (`TopBarView.pill`) for a single page (#275).
final class PaneAddressView: InteractiveView {

    // MARK: Dropping a link or words (#182)

    /// Where a link, an address or words dropped on the field go (`AddressDrop`).
    private(set) lazy var drop = AddressDrop(self)
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { drop.entered(sender) }
    override func draggingExited(_ sender: NSDraggingInfo?) { drop.exited() }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { drop.perform(sender) }
    private let label = Label("", font: .systemFont(ofSize: Tokens.Pane.addressText + 2), color: Tokens.Color.textSecondary)
    /// The type the name is set in: what a ghost of it (the command bar's, as it comes and goes) must match.
    var nameFont: NSFont { label.font ?? .systemFont(ofSize: Tokens.Pane.addressText + 2) }
    static let padding = Tokens.Space.x2 + 2
    /// Site Controls for this pane's page, at the field's end as in the sidebar's address (#160).
    let siteControls = IconButton(symbol: "slider.horizontal.3", size: PaneAddressView.buttonSide, symbolSize: Tokens.Pane.glyph - 1,
                                  toolTip: PaneHeaderView.siteControlsTitle)
    static let buttonSide = Tokens.Pane.addressHeight - buttonInset * 2
    static let buttonInset: CGFloat = 2
    /// What the field keeps for its button: the button, its inset from the end, less the padding it stands in.
    static var buttonRoom: CGFloat { buttonSide + buttonInset * 2 - padding + Tokens.Space.x1 }
    /// The least of a cut address the field shows beside its button; any narrower and the button goes into the
    /// strip's ⋯, leaving the address its room.
    static let minTextWithButton: CGFloat = 56

    /// Whether the button shows at a width: beside the whole address, or beside enough of a cut one to read.
    static func showsButton(width: CGFloat, fitting: CGFloat, hasText: Bool) -> Bool {
        hasText && (width >= fitting - 0.5 || width >= padding * 2 + buttonRoom + minTextWithButton)
    }
    var showsSiteControls: Bool { !isHidden && !siteControls.isHidden }
    /// Whether the field has its own Site Controls. The top bar keeps the address buttons beside it instead
    /// (`TopBarView.pill`), so its field has none.
    var hasSiteControls = true { didSet { if hasSiteControls != oldValue { needsLayout = true } } }
    /// Site Controls only while the pointer is over the field, as the bar's address buttons are over a single page
    /// (`TopBarView.refreshAddressButtons`): a split's strip up in the bar.
    var siteControlsOnHover = false { didSet { if siteControlsOnHover != oldValue { refreshSiteControlsShown(animated: false) } } }

    private func refreshSiteControlsShown(animated: Bool) {
        let shown: CGFloat = !siteControlsOnHover || isHovered || isPressed ? 1 : 0
        guard siteControls.alphaValue != shown else { return }
        guard animated else { Tokens.Motion.withoutAnimation { siteControls.alphaValue = shown }; return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Tokens.Motion.exit
            context.timingFunction = Tokens.Motion.easeOut
            siteControls.animator().alphaValue = shown
        }
    }

    /// Not secure (http, or a certificate allowed from the warning page): shows the not-secure mark before the address,
    /// as in the sidebar.
    var notSecure = false {
        didSet {
            guard notSecure != oldValue else { return }
            refreshMark()
            refreshAccessibilityLabel()
            needsLayout = true
        }
    }

    /// The bar's own address (`TopBarView.pill`), as Safari's: the site in the middle of the bar, plain text on the bar
    /// that becomes a field only under the pointer, as wide as the site; a click opens the command bar. A link stands
    /// before it, outside the field (`leadingMark`), the not-secure mark in its place when that's due.
    var isPlain = false {
        didSet {
            guard isPlain != oldValue else { return }
            refreshMark()
            stateDidChange(animated: false)
            needsLayout = true
        }
    }

    /// The bar's own address (`TopBarView.pill`) as Safari's field: a field always, with the sidebar address's fill and
    /// edge, as wide as the bar has room for up to `TopBarView.capsuleMaxWidth`, over the page's middle; the site in its
    /// middle, the link inside it at its start (`leadingMark`, placed by the bar) and the address's buttons inside it at
    /// its end. A click opens the command bar.
    var isCapsule = false {
        didSet {
            guard isCapsule != oldValue else { return }
            label.alignment = .center
            // In a field, the site in the text's own ink, as Safari's and the sidebar's field have it.
            label.textColor = isCapsule ? Tokens.Color.textPrimary : Tokens.Color.textSecondary
            refreshMark()
            stateDidChange(animated: false)
            needsLayout = true
        }
    }
    /// In a capsule, the room the link takes at its start, as `trailingReserve` is what the buttons take at its end:
    /// the site stays in the middle between the two.
    var leadingReserve: CGFloat = 0 { didSet { if leadingReserve != oldValue { needsLayout = true } } }

    /// The mark before the address: in the field, not secure; plain, outside it (`leadingMark`), a link or not secure.
    private func refreshMark() {
        mark.isHidden = !showsMark
        mark.toolTip = notSecure ? SitePanel.notSecure : nil
        leadingMark.symbol = notSecure ? SitePanel.notSecureSymbol : Self.linkSymbol
        leadingMark.toolTip = notSecure ? SitePanel.notSecure : linkToolTip
    }
    private static let linkSymbol = "link"
    /// Whether the not-secure mark shows in the field, and takes its room before the address.
    private var showsMark: Bool { notSecure && !isPlain && !isCapsule }

    /// Plain, the link before the address, outside its field: a button of the bar's, lit under the pointer as they are,
    /// that copies the page's address (`onClick`, set by whoever holds the address). They put it beside the field
    /// (`TopBarView`, `MiniStripView`), `leadingRoom` before it, and show it while the address has a site.
    let leadingMark: IconButton = {
        let button = SidebarView.chromeButton("link", toolTip: "")
        return button
    }()
    /// What the link says it does: Copy Link, with its shortcut.
    var linkToolTip: String? { didSet { refreshMark() } }
    /// The link's width and its gap to the field.
    static let leadingRoom: CGFloat = Tokens.Sidebar.button + 2
    private let mark = NSImageView()
    /// Width of the mark plus its gap.
    private static var markRoom: CGFloat { Tokens.Space.x3 + Tokens.Space.x1 }

    var text: String = "" {
        didSet {
            label.stringValue = text
            refreshAccessibilityLabel()
            needsLayout = true
            if text != oldValue { onFittingChange?() }
        }
    }

    /// Its width to fit changed (a new site, or another one crossing over it): whoever places it lays it out again.
    var onFittingChange: (() -> Void)?

    /// Shows or hides the other address crossing over this one, saying so when that changes the width it fits.
    private func showOther(_ shown: Bool) {
        guard otherLabel.isHidden == shown else { return }
        otherLabel.isHidden = !shown
        onFittingChange?()
    }

    // MARK: Another page's address coming in

    /// Another page's address over this one, partway, as the space's name changes in the sidebar between spaces: the
    /// two cross-fade where they stand. A swipe's look (`showIncoming`), or the switch itself (`change`).
    private let otherLabel: Label = {
        let label = Label("", font: .systemFont(ofSize: Tokens.Pane.addressText + 2), color: Tokens.Color.textSecondary)
        label.isHidden = true
        label.setAccessibilityElement(false)
        return label
    }()
    private enum Crossing { case none, looking, changing(Int) }
    private var crossing = Crossing.none
    private var crossings = 0

    /// Mid-swipe: `incoming` over this address `share` of the way. Nil or none of the way: this one alone again.
    func showIncoming(_ incoming: String?, share: CGFloat) {
        guard let incoming, share > 0 else { endIncoming(animated: true); return }
        crossing = .looking
        if otherLabel.stringValue != incoming || otherLabel.isHidden {
            let widens = otherLabel.stringValue != incoming
            otherLabel.stringValue = incoming
            showOther(true)
            if widens { onFittingChange?() }
            needsLayout = true
        }
        let share = min(share, 1)
        Tokens.Motion.withoutAnimation {
            for view in [label, mark] as [NSView] { view.layer?.removeAnimation(forKey: "address.opacity"); view.alphaValue = 1 - share }
            otherLabel.layer?.removeAnimation(forKey: "address.opacity")
            otherLabel.alphaValue = share
        }
    }

    /// A swipe called off: the address comes back as the lists spring home.
    func endIncoming(animated: Bool) {
        guard case .looking = crossing else { return }
        crossing = .none
        let shown = otherLabel.alphaValue
        Tokens.Motion.withoutAnimation {
            for view in [label, mark] as [NSView] { view.alphaValue = 1 }
            otherLabel.alphaValue = 0
        }
        showOther(false)
        guard animated, shown > 0 else { return }
        let length = Tokens.Motion.swipeSettle.duration * Tokens.Motion.debugSlowdown
        for view in [label, mark] as [NSView] { Self.fade(view, from: 1 - shown, length: length, timing: Tokens.Motion.swipeSettle.timing) }
    }

    /// The address becomes `newText`, from `share` of the way there (a swipe let go partway), over `duration`: the
    /// old one goes as the new one comes, where they stand.
    func change(to newText: String, from share: CGFloat, duration: TimeInterval, timing: CAMediaTimingFunction) {
        let old = label.stringValue
        crossings += 1
        let mine = crossings
        crossing = .changing(mine)
        let share = min(max(share, 0), 1)
        otherLabel.stringValue = old
        showOther(!(old.isEmpty || old == newText))
        text = newText
        layoutSubtreeIfNeeded()
        Tokens.Motion.withoutAnimation {
            for view in [label, mark] as [NSView] { view.alphaValue = 1 }
            otherLabel.alphaValue = 0
        }
        guard !otherLabel.isHidden, duration > 0 else { showOther(false); crossing = .none; return }
        for view in [label, mark] as [NSView] { Self.fade(view, from: share, length: duration, timing: timing) }
        Self.fade(otherLabel, from: 1 - share, length: duration, timing: timing)
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
            guard let self, case .changing(let now) = self.crossing, now == mine else { return }
            self.crossing = .none
            self.showOther(false)
        }
    }

    /// From `from` to what it is now, over `length`.
    private static func fade(_ view: NSView, from: CGFloat, length: TimeInterval, timing: CAMediaTimingFunction) {
        guard let layer = view.layer else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = Float(from)
        fade.duration = length
        fade.timingFunction = timing
        layer.add(fade, forKey: "address.opacity")
    }

    private func refreshAccessibilityLabel() {
        let name = text.isEmpty ? String(localized: "Address", comment: "VoiceOver name of the address in a split view page's strip, while it has none.") : text
        setAccessibilityLabel(notSecure && !text.isEmpty ? String(localized: "\(name), \(SitePanel.notSecure)", comment: "Accessibility label of the address in the sidebar on a plain http page: the site, then that it's not secure.") : name)
    }

    /// As wide as the whole address and the padding, with the few points a middle-truncating field keeps in hand
    /// before it cuts (centered, so they never show).
    /// While another address crosses over it (a switch between spaces, or a swipe toward one), as wide as the wider
    /// of the two, so neither is cut as they cross.
    var fittingWidth: CGFloat {
        let other = otherLabel.isHidden ? 0 : Self.textWidth(otherLabel.stringValue, font: label.font)
        return max(fullTextWidth, other) + Self.padding * 2 + Self.slack + (hasSiteControls ? Self.buttonRoom : 0) + (showsMark ? Self.markRoom : 0)
    }

    private static func textWidth(_ text: String, font: NSFont?) -> CGFloat {
        let cell = NSTextFieldCell(textCell: text)
        cell.font = font
        let ink = ceil((text as NSString).size(withAttributes: [.font: font ?? Tokens.Font.body()]).width)
        return max(ceil(cell.cellSize.width) - Label.inset * 2, ink)
    }
    private static let slack: CGFloat = Tokens.Space.x2
    /// The whole address's width, measured as the field draws it, whatever it shows now.
    private var fullTextWidth: CGFloat {
        let cell = NSTextFieldCell(textCell: text)
        cell.font = label.font
        let ink = ceil((text as NSString).size(withAttributes: [.font: label.font ?? Tokens.Font.body()]).width)
        return max(ceil(cell.cellSize.width) - Label.inset * 2, ink)
    }

    /// The bar's own (`TopBarView.pill`): the whole room from the bar's buttons to its trailing ones, the address at its
    /// leading end, plain text until the pointer is over it, then a field, as Dia's. Off, a pane's centered field.
    /// Room kept at its trailing end for what lies over it there (the bar's address buttons, `TopBarView`).
    var trailingReserve: CGFloat = 0 { didSet { if trailingReserve != oldValue { needsLayout = true } } }

    /// Under the pointer, the bar shows Liquid Glass behind it (`TopBarView`) in place of the hover fill.
    var hoverShowsGlass = false { didSet { if hoverShowsGlass != oldValue { stateDidChange(animated: false) } } }
    var spansRoom = false {
        didSet {
            guard spansRoom != oldValue else { return }
            label.alignment = spansRoom ? .left : .center
            stateDidChange(animated: false)
            needsLayout = true
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        label.lineBreakMode = .byTruncatingMiddle
        label.alignment = .center
        layer?.cornerRadius = Tokens.Radius.control
        layer?.cornerCurve = .continuous
        addSubview(label)
        addSubview(otherLabel)
        mark.image = Tokens.Symbol.image(SitePanel.notSecureSymbol, size: Tokens.Symbol.inline)
        mark.imageScaling = .scaleNone
        mark.contentTintColor = Tokens.Color.textTertiary
        mark.isHidden = true
        addSubview(mark)
        siteControls.radius = Tokens.Radius.control - Self.buttonInset
        siteControls.pressOutset = NSEdgeInsets(top: Self.buttonInset, left: 1, bottom: Self.buttonInset, right: Self.buttonInset)
        addSubview(siteControls)
        _ = drop
        setAccessibilityRole(.button)
        refreshAccessibilityLabel()
        setAccessibilityHelp(String(localized: "Edit this page’s address", comment: "VoiceOver hint of the address in a split view page's strip."))
    }

    required init?(coder: NSCoder) { fatalError() }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        // The bar's address rounds as the sidebar's does, so the buttons at its end keep inside its corners; a pane's,
        // a control. A capsule rounds as the command bar's panel does when it opens over it (`Radius.panel`, the
        // user's call), so the capsule becomes the panel with its corners as they were.
        layer?.cornerRadius = isCapsule ? Tokens.Radius.panel : spansRoom ? Tokens.Sidebar.addressRadius : isPlain ? Tokens.Radius.field : Tokens.Radius.control
        let h = label.lineHeight
        if isCapsule {
            // Its own Site Controls inside its end (a pane's), as the bar's address buttons lie inside the bar's.
            let button = hasSiteControls && !text.isEmpty
            siteControls.isHidden = !button
            let control = Self.buttonSide, inset = (bounds.height - control) / 2
            siteControls.frame = NSRect(x: bounds.width - inset - control, y: inset, width: control, height: control)
            let trailing = max(trailingReserve, button ? control + inset : 0)
            // The site in the field's middle, as far from either end as the wider of what lies inside them.
            let side = max(leadingReserve, trailing) + Tokens.Space.x2
            label.frame = NSRect(x: side - Label.inset, y: label.centeredY(in: bounds.height),
                                 width: max(0, bounds.width - side * 2 + Label.inset * 2), height: h)
            let fits = label.frame.width - Label.inset * 2 >= fullTextWidth - 0.5
            let host = text.split(separator: "/", maxSplits: 1).first.map(String.init) ?? text
            let shown = fits || host == text ? text : host
            if label.stringValue != shown { label.stringValue = shown }
            label.lineBreakMode = shown == text && fits ? .byTruncatingMiddle : AddressView.lineBreak(forName: shown)
            otherLabel.frame = label.frame
            otherLabel.font = label.font
            otherLabel.textColor = label.textColor
            otherLabel.alignment = label.alignment
            otherLabel.lineBreakMode = AddressView.lineBreak(forName: otherLabel.stringValue)
            toolTip = shown == text && fits ? nil : text
            return
        }
        let button = hasSiteControls && Self.showsButton(width: bounds.width, fitting: fittingWidth, hasText: !text.isEmpty)
        siteControls.isHidden = !button
        let side = Self.buttonSide
        siteControls.frame = NSRect(x: bounds.width - Self.buttonInset - side, y: (bounds.height - side) / 2, width: side, height: side)
        let markRoom = showsMark ? Self.markRoom : 0
        // Across the bar, as far in as the address buttons' ink lying over its other end, as in the sidebar's field.
        let lead = spansRoom ? floor(AddressView.contentInset(height: bounds.height)) : Self.padding
        label.frame = NSRect(x: lead + markRoom - Label.inset, y: label.centeredY(in: bounds.height),
                             width: max(0, bounds.width - lead - Self.padding - markRoom - (button ? Self.buttonRoom : 0) - trailingReserve + Label.inset * 2), height: h)
        // An address too long for the strip shows its host alone, cut so its domain stays whole (#189): cut in the
        // middle, "gemini.goo…/app" would hide whose site it is.
        let fits = label.frame.width - Label.inset * 2 >= fullTextWidth - 0.5
        let host = text.split(separator: "/", maxSplits: 1).first.map(String.init) ?? text
        let shown = fits || host == text ? text : host
        if label.stringValue != shown { label.stringValue = shown }
        label.lineBreakMode = shown == text && fits ? .byTruncatingMiddle : AddressView.lineBreak(forName: shown)
        // The other address in the same place, in the same type and ink, cut the same way.
        otherLabel.frame = label.frame
        otherLabel.font = label.font
        otherLabel.textColor = label.textColor
        otherLabel.alignment = label.alignment
        otherLabel.lineBreakMode = AddressView.lineBreak(forName: otherLabel.stringValue)
        toolTip = shown == text && fits ? nil : text
        guard showsMark else { return }
        if spansRoom {
            mark.frame = NSRect(x: label.frame.minX + Label.inset - markRoom, y: 0, width: Tokens.Space.x3, height: bounds.height)
            return
        }
        // The mark sits just before the first letter. In a field wider than the address (centered), the address shifts
        // by half the mark so both stay centered.
        let ink = min(ceil((shown as NSString).size(withAttributes: [.font: label.font ?? Tokens.Font.body()]).width), label.frame.width - Label.inset * 2)
        if label.frame.width - Label.inset * 2 - ink >= markRoom { label.frame.origin.x -= markRoom / 2 }
        mark.frame = NSRect(x: round(label.frame.midX - ink / 2 - markRoom), y: 0, width: Tokens.Space.x3, height: bounds.height)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        stateDidChange(animated: false)
    }

    override func stateDidChange(animated: Bool) {
        refreshSiteControlsShown(animated: animated)
        if (spansRoom || isPlain) && !isCapsule {
            let fill: NSColor = isPressed ? Tokens.Color.pressedFill : isHovered && !hoverShowsGlass ? Tokens.Color.chromeHover : .clear
            layer?.set(backgroundColor: cgColor(fill), animated: animated && !isHovered)
            Tokens.Motion.withoutAnimation { layer?.borderWidth = 0 }
            return
        }
        // The sidebar address's look, smaller: a faint fill and a 1px edge, a step deeper under the pointer.
        let fill = isPressed ? Tokens.Color.pressedFill : isHovered ? Tokens.Color.chromeHover : Tokens.Color.chromeFill
        layer?.set(backgroundColor: cgColor(fill), animated: animated && !isHovered)
        Tokens.Motion.withoutAnimation {
            layer?.borderWidth = Tokens.Metric.hairline
            // The capsule is set as the command bar's panel is (its edge and its soft shadow, the user's call, 2026-12-08),
            // in its own gray.
            // The panel's edge in the dark look. Not its shadow: a layer's shadow is drawn under the layer's own fill, and
            // under this translucent one it showed through as a dark smudge on a light bar.
            let panelLike = isCapsule && effectiveAppearance.isDark
            layer?.borderColor = cgColor(panelLike ? Tokens.Color.panelEdge : Tokens.Color.chromeEdge)
            layer?.shadowOpacity = 0
        }
    }
}
