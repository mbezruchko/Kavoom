import AppKit

/// The bar above the page (Settings › Appearance › Address bar above the page), like Arc's and Chrome's top bar: back,
/// forward and reload at the leading end, the site in a pill over the page's middle (`pill`, as in split panes), and
/// the address buttons at the trailing end (#275). The buttons are the sidebar's own views moved here, so actions,
/// panels, popups, the command bar and tooltips work the same. It sits on the window frame like the sidebar, centered
/// on the traffic lights' line, and drags the window and zooms on double-click.
///
/// Pages can add tools at the trailing end (`accessory`), after the address. With the address in the sidebar, the bar
/// holds only those.
final class TopBarView: NSView {
    /// Twice the traffic lights' center line: the lights, the sidebar's toggle and everything here sit on one line.
    static let height: CGFloat = Tokens.Sidebar.lightsCenter * 2

    /// The traffic lights' width while they sit at the bar's leading end (the sidebar hidden); 0 while they're
    /// elsewhere or in full screen's own title bar.
    var trafficLightsWidth: CGFloat = 0 { didSet { if trafficLightsWidth != oldValue { needsLayout = true } } }
    /// From the bar's leading edge to its first button while the traffic lights aren't there: the page's left edge,
    /// plus the inset the address keeps from the page's right edge, so both ends match.
    var leadingInset: CGFloat = Tokens.Sidebar.edge { didSet { if leadingInset != oldValue { needsLayout = true } } }
    /// From the bar's trailing edge to the address's end: where the page ends, or `Sidebar.edge` before it while the
    /// bar is the top of the page's card (`insets`).
    var trailingInset: CGFloat = Tokens.Sidebar.edge { didSet { if trailingInset != oldValue { needsLayout = true } } }

    /// The sidebar's toggle, first after the traffic lights while the sidebar is hidden: the sidebar's own is out of
    /// sight with it then. Shown, the sidebar keeps it in its own top row. For a sidebar on the right it's last, at
    /// the bar's trailing end, the side the sidebar comes out of.
    let sidebarButton = SidebarView.chromeButton(SidebarView.toggleSymbol(onRight: false), toolTip: String(localized: "Show Sidebar", comment: "Tooltip of the sidebar button while the sidebar is hidden."))
    /// Whether the sidebar is on the window's right: the toggle sits at the bar's trailing end and its glyph mirrors.
    var sidebarOnRight = false {
        didSet {
            guard sidebarOnRight != oldValue else { return }
            sidebarButton.symbol = SidebarView.toggleSymbol(onRight: sidebarOnRight)
            needsLayout = true
        }
    }
    var showsSidebarButton = false { didSet { if showsSidebarButton != oldValue { refreshSidebarButton() } } }
    /// While the sidebar slides back in, its toggle stays here where the sidebar's own will land (this place in the
    /// window), still as the traffic lights, until the sidebar arrives with its own. Takes no room.
    var heldSidebarButtonOrigin: NSPoint? { didSet { if heldSidebarButtonOrigin != oldValue { refreshSidebarButton() } } }

    private func refreshSidebarButton() {
        sidebarButton.isHidden = !showsSidebarButton && heldSidebarButtonOrigin == nil
        needsLayout = true
    }

    /// The page's own color under the bar (the page's card reaches up under it, `PageCardView.band`), nil while the
    /// window's frame shows through. Icons and text turn light or dark, whichever reads more clearly on it, and the
    /// fills turn the neutral washes a page's own controls use: the frame's white washes would vanish on a white page.
    var pageColor: NSColor? {
        didSet {
            guard pageColor != oldValue else { return }
            // Only when the ink turns: a new appearance, even the same one, has the whole bar draw itself again, and
            // mid-swipe the color changes on every step.
            let ink = PageBar.inkAppearance(on: pageColor)
            inkTurn?.cancel()
            inkTurn = nil
            if appearance?.name != ink {
                // The color under it goes over `PageCardView.bandFade`: the ink turns about halfway, as the color passes where
                // it would read the other way, rather than at the start, dark on the dark it's leaving.
                if let fade = inkFade, window != nil, !Tokens.Motion.reduceMotion, pageColor != nil, oldValue != nil {
                    let turn = DispatchWorkItem { [weak self] in self?.turnInk(to: ink) }
                    inkTurn = turn
                    DispatchQueue.main.asyncAfter(deadline: .now() + fade * 0.45, execute: turn)
                } else {
                    turnInk(to: ink)
                }
            }
            if (pageColor == nil) != (oldValue == nil) { refreshOnPage(); needsLayout = true }
        }
    }

    private var inkTurn: DispatchWorkItem?
    /// The color now set fades in under the bar over this long (the page's top edge as it scrolls, or a switch between
    /// spaces): the ink turns partway through. Nil, any other change (a swipe, a new page) is at once, and so is the ink.
    var inkFade: TimeInterval?

    private func turnInk(to ink: NSAppearance.Name?) {
        inkTurn = nil
        if appearance?.name != ink { appearance = ink.flatMap(NSAppearance.init(named:)) }
    }

    private func refreshOnPage() {
        let onPage = pageColor != nil
        for case let button as IconButton in [sidebarButton, pill.leadingMark, menuButton, downloadsButton] + buttons { button.isOnPage = onPage }
        if toggleGround != nil { sidebarButton.isOnPage = true }
        if menuGround != nil { menuButton.isOnPage = true }
        (address as? AddressView)?.isOnPage = onPage
        accessory?.isOnPage = onPage
    }

    /// The page's own tools, at the bar's trailing end after the address: as wide as they ask for in the room
    /// there is, which leaves the address `addressMinWidth` at least. The bar only gives them their place; whoever
    /// sets them owns what's in them.
    var accessory: TopBarAccessory? {
        didSet {
            guard accessory !== oldValue else { return }
            if oldValue?.superview === self { oldValue?.removeFromSuperview() }
            if let accessory { addSubview(accessory) }
            refreshOnPage()
            needsLayout = true
        }
    }
    /// The least the address keeps beside a page's tools, which give way first.
    static let addressMinWidth: CGFloat = 200

    /// Between two glyphs of the bar's leading buttons, ink to ink.
    static let inkGap: CGFloat = 15

    /// The glyph's width of a button of the bar's leading row, for even spacing (`frames(inks:)`); nil for one that
    /// isn't a symbol button.
    func inkWidth(of view: NSView) -> CGFloat? {
        if view === downloadsButton { return DownloadGlyph.circle(glyph: Tokens.Sidebar.glyph) + DownloadGlyph.line }
        guard let button = view as? IconButton, !button.symbol.isEmpty else { return nil }
        // Reload's stop (×, while a page loads) keeps reload's place, centered in it, so nothing after it moves.
        let symbol = button.symbol == "xmark" ? "arrow.clockwise" : button.symbol
        return Tokens.Symbol.inkSize(symbol, size: button.symbolSize).width
    }

    /// The address as a field, Safari's way (`PaneAddressView.isCapsule`): the bar's room for it, no wider than this,
    /// over the page's middle.
    static let capsuleMaxWidth: CGFloat = 680

    /// Downloads, right after reload while the sidebar (and its own Downloads) is out of sight (`showsDownloads`): the
    /// arrow in its circle, the ring filling as downloads come (`downloadsRing`), the panel opening under it.
    let downloadsButton: IconButton = {
        let button = SidebarView.chromeButton("arrow.down.circle", toolTip: "")
        button.glyph = DownloadGlyph.image(.arrow, glyph: Tokens.Sidebar.glyph)
        button.isHidden = true
        return button
    }()
    private(set) lazy var downloadsRing = DownloadRing(button: downloadsButton, glyph: Tokens.Sidebar.glyph)
    /// Set by the window: the sidebar hidden, with the address here.
    var showsDownloads = false { didSet { if showsDownloads != oldValue { needsLayout = true } } }
    /// Set by the window: something for it to say now (downloads coming, one just done, its panel open under it).
    /// It comes in softly when there is, and goes softly once there isn't.
    var downloadsWanted = false { didSet { if downloadsWanted != oldValue { refreshDownloadsWanted() } } }
    /// Its slot after reload is kept, while it fades out too.
    private var downloadsInSlot = false

    private func refreshDownloadsWanted() {
        let slow = Tokens.Motion.debugSlowdown
        if downloadsWanted {
            let appearing = !downloadsInSlot
            downloadsInSlot = true
            // A narrow window's address, which starts after the buttons, glides aside rather than jumping.
            if appearing { glidesAddress = true }
            needsLayout = true
            layoutSubtreeIfNeeded()
            guard appearing, window != nil, !Tokens.Motion.reduceMotion else { downloadsButton.alphaValue = 1; return }
            downloadsButton.alphaValue = 0
            NSAnimationContext.runAnimationGroup { context in
                context.duration = Tokens.Motion.enter * slow
                context.timingFunction = Tokens.Motion.easeOut
                downloadsButton.animator().alphaValue = 1
            }
        } else {
            guard downloadsInSlot else { return }
            let gone = { [weak self] in
                guard let self, !self.downloadsWanted else { return }
                self.downloadsInSlot = false
                self.downloadsButton.alphaValue = 1
                self.glidesAddress = true
                self.needsLayout = true
            }
            guard window != nil, !Tokens.Motion.reduceMotion else { gone(); return }
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.45 * slow
                context.timingFunction = Tokens.Motion.easeOut
                downloadsButton.animator().alphaValue = 0
            }, completionHandler: gone)
        }
    }

    /// ⋯ at the bar's very end, after the pinned extensions: Kavoom's own menu (`BrowserMenu`), always there with the
    /// address.
    let menuButton = SidebarView.chromeButton("ellipsis", toolTip: String(localized: "More", comment: "Tooltip of the ⋯ at the end of the bar above the page: opens Kavoom's menu, with new tabs and windows, History, Downloads, Settings and Help."))
    /// From the pinned extensions (or the address's buttons) to ⋯.
    static let menuGap = Tokens.Space.x1

    private var buttons: [NSView] = []
    private weak var address: NSView?
    /// The address's pinned extensions, which come and go with it.
    private var shelf: NSView? { (address as? AddressView)?.shelf }
    /// The address is here (Settings › Appearance › Address bar above the page), not in the sidebar.
    var holdsAddress: Bool { address?.superview === self }
    /// The glyphs' widths of the leading row (the toggle when it leads, the buttons, Downloads), so they stand evenly
    /// apart; nil when any isn't a symbol button.
    private var leadingInks: [CGFloat]? {
        let leads = showsSidebarButton && !sidebarOnRight
        let views: [NSView] = (leads ? [sidebarButton] : []) + buttons + (barShowsDownloads ? [downloadsButton] : [])
        let inks = views.compactMap(inkWidth(of:))
        return inks.count == views.count ? inks : nil
    }

    /// Downloads shows, after the address's own buttons (back, forward, reload) it goes with.
    private var barShowsDownloads: Bool { showsDownloads && downloadsInSlot && holdsAddress && !buttons.isEmpty }

    /// The site, as Safari's bar has it: a field over the page's middle, as wide as the bar has room for up to
    /// `capsuleMaxWidth` (`PaneAddressView.isCapsule`), the site's name in its middle, the link inside its start and the
    /// address's buttons (`AddressView.buttonsOnly`) inside its end. Click or ⌘L opens the command bar over it. The
    /// pinned extensions and ⋯ stay at the bar's trailing end, so it has no Site Controls of its own.
    let pill: PaneAddressView = {
        let pill = PaneAddressView()
        pill.hasSiteControls = false
        pill.isCapsule = true
        pill.isHidden = true
        return pill
    }()
    /// The address's width to fit changed since it was last laid out: it glides to the new one (`layout`).
    private var glidesAddress = false
    /// The plain address's height: a toolbar button's, so its field under the pointer lines up with theirs.
    static let plainHeight: CGFloat = Tokens.Sidebar.button

    /// The hairline at the bar's foot while it's on the window's frame, not the top of the page's card (which draws its
    /// own, `PageCardView.barLine`): the bar's edge, as Safari draws one under its toolbar.
    private let footLine = ColorView(color: Tokens.Color.separator)
    /// Pill center from the bar's leading edge (the page's middle); nil centers it in its room.
    var addressCenter: CGFloat? { didSet { if addressCenter != oldValue { needsLayout = true } } }

    /// Shows the site in the pill, named as in the sidebar address (History, a file name) or the new tab prompt, with
    /// the not-secure mark when needed.
    /// `change`: the page comes with a switch between spaces, its address in the old one's place as the page itself
    /// changes, from as far as a swipe had already taken it.
    func showPage(url: URL?, notSecure: Bool, change: (from: CGFloat, duration: TimeInterval, timing: CAMediaTimingFunction)? = nil) {
        let text = Self.addressText(for: url)
        if let change {
            pill.change(to: text, from: change.from, duration: change.duration, timing: change.timing)
        } else {
            pill.endIncoming(animated: false)
            pill.text = text
        }
        pill.notSecure = notSecure && url != nil
        needsLayout = true
        // Brought by a switch from an empty page, which had none: in its place at once, so it comes in from the switch's
        // first frame, with the page.
        if change != nil, showsAddress, pill.isHidden { layoutSubtreeIfNeeded() }
    }

    /// Mid-swipe between spaces: the other space's page's address coming in over this one `share` of the way.
    /// `towardEmpty`: that space's page is its empty one, which has no address: the capsule, its link and its buttons go
    /// off with the text as the fingers go, rather than standing whole until the switch lands. From an empty page they come
    /// in the same way, with the other space's page.
    func peekPage(url: URL?, share: CGFloat, towardEmpty: Bool = false) {
        guard showsAddress else {
            let comes = url != nil && holdsAddress && strips.isEmpty && !addressIsCovered
            peekAddressComing(comes ? Self.addressText(for: url) : "", share: share)
            return
        }
        pill.showIncoming(share > 0 ? Self.addressText(for: url) : nil, share: share)
        peekAddressGoing(towardEmpty && showsAddress && !addressIsCovered ? min(max(share, 0), 1) : 0)
    }

    /// How far the address has gone off in a swipe toward an empty page (0: not at all).
    private var addressPeek: CGFloat = 0

    private var addressViews: [NSView] {
        var views: [NSView] = [pill, pill.leadingMark]
        if let address, holdsAddress { views.append(address) }
        return views
    }

    private func peekAddressGoing(_ share: CGFloat) {
        guard share != addressPeek else { return }
        let went = addressPeek
        addressPeek = share
        if share == 0 {
            // Called off: it comes back as the lists spring home.
            let settle = Tokens.Motion.swipeSettle
            fadeAddress(to: addressIsCovered ? 0 : 1, from: { $0.alphaValue }, length: settle.duration * Tokens.Motion.debugSlowdown * Double(max(went, 0.2)),
                        timing: settle.timing)
        } else {
            holdAddress(at: 1 - share)
        }
        refreshCapsuleVisibility()
    }

    /// Mid-swipe: the capsule, its link and the address's buttons this strong, whatever was taking them elsewhere.
    private func holdAddress(at strength: CGFloat) {
        Tokens.Motion.withoutAnimation {
            for view in addressViews {
                view.layer?.removeAnimation(forKey: Self.addressFadeKey)
                view.alphaValue = strength
            }
        }
    }

    /// How far the address has come in, in a swipe from an empty page toward a page (0: not at all).
    private(set) var addressComing: CGFloat = 0
    /// That swipe was called off, and the address is going again: it stays in place until it has.
    private var comingGoesOff = false

    /// From an empty page, mid-swipe: the address of the page coming in, `share` as strong as it will show. Nothing to
    /// say or none of the way: it goes again.
    private func peekAddressComing(_ text: String, share: CGFloat) {
        let share = text.isEmpty ? 0 : min(max(share, 0), 1)
        guard share > 0 else {
            guard addressComing > 0 else { return }
            let came = addressComing
            addressComing = 0
            comingGoesOff = true
            let settle = Tokens.Motion.swipeSettle
            fadeAddress(to: 0, from: { $0.alphaValue }, length: settle.duration * Tokens.Motion.debugSlowdown * Double(max(came, 0.2)),
                        timing: settle.timing) { [weak self] in
                guard let self else { return }
                self.comingGoesOff = false
                self.pill.text = ""
                self.refreshPill()
            }
            return
        }
        let begins = addressComing == 0 || pill.text != text
        addressComing = share
        if begins {
            // Whatever was still going gives way to it.
            fadeCount += 1
            fadesAway = false
            comingGoesOff = false
            pill.change(to: text, from: 1, duration: 0, timing: Tokens.Motion.drawer)
            // Put in its place out of sight (`layout`), then shown there: seen, it would glide from where it last was.
            pill.isHidden = true
            needsLayout = true
            layoutSubtreeIfNeeded()
        }
        holdAddress(at: share)
    }

    private static let addressFadeKey = "address.fade"

    /// The capsule, its link and the address's buttons go to `to`, each from how strongly it shows (`from`); `done` once
    /// they have, unless something else has taken them over since. Each is what it's going to be at once, and only shown
    /// on its way there, so laying the bar out meanwhile doesn't cut it short.
    private func fadeAddress(to: CGFloat, from: (NSView) -> CGFloat, length: TimeInterval, timing: CAMediaTimingFunction,
                             done: @escaping @MainActor () -> Void = {}) {
        fadeCount += 1
        let mine = fadeCount
        let starts = addressViews.map { ($0, from($0)) }
        let moves = window != nil && !Tokens.Motion.reduceMotion && !isHidden && length > 0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if moves {
            CATransaction.setCompletionBlock { [weak self] in
                MainActor.assumeIsolated { if self?.fadeCount == mine { done() } }
            }
        }
        for (view, start) in starts {
            view.layer?.removeAnimation(forKey: Self.addressFadeKey)
            view.alphaValue = to
            guard moves, start != to else { continue }
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = Float(start)
            fade.toValue = Float(to)
            fade.duration = length
            fade.timingFunction = timing
            view.layer?.add(fade, forKey: Self.addressFadeKey)
        }
        CATransaction.commit()
        if !moves { done() }
    }

    /// What the address says for `url`: its site, as the sidebar's address names it; a split's strips in the bar say
    /// the same. A new tab's is empty: its page has the field to search or type in.
    static func addressText(for url: URL?) -> String {
        let name = AddressView.name(of: url)
        return url == nil ? "" : name.isEmpty ? String(localized: "Search or enter address", comment: "Placeholder of the address in the sidebar, on a new tab.") : name
    }

    /// Liquid Glass under the leading buttons, grouped as macOS 26 groups a toolbar's: one capsule for the sidebar's
    /// toggle, one for back, forward and reload, and one for the address, rounded as the address is. Each shows only
    /// under the pointer. Nil
    /// before macOS 26, with Reduce Transparency, and without the window's own glass.
    private lazy var capsules: (toggle: NSView, nav: NSView, address: NSView)? = {
        guard #available(macOS 26.0, *), SpaceInfo.glassPanels, !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency else { return nil }
        func make() -> NSView {
            let glass = PassiveGlassView()
            glass.style = .regular
            glass.isHidden = true
            addSubview(glass, positioned: .below, relativeTo: subviews.first)
            return glass
        }
        pill.hoverShowsGlass = true
        return (make(), make(), make())
    }()

    /// The capsule under the pointer, nil when none is.
    private var hoveredCapsule: NSView? { didSet { if hoveredCapsule !== oldValue { refreshCapsuleVisibility() } } }
    /// The capsules that have controls to go around now.
    private var placedCapsules: Set<ObjectIdentifier> = []

    /// Glass ignores its view's alpha, so a capsule shows or hides outright.
    private func refreshCapsuleVisibility() {
        guard let capsules else { return }
        for view in [capsules.toggle, capsules.nav, capsules.address] {
            let goes = view === capsules.address && (addressIsCovered || !showsAddress || addressPeek > 0.5)
            view.isHidden = view !== hoveredCapsule || !placedCapsules.contains(ObjectIdentifier(view)) || goes
        }
    }

    /// How long the address takes to go as a switch between spaces brings an empty page, or to come as one leaves it (the
    /// whole switch); nil, any other time.
    var addressFadeLength: TimeInterval?
    private var fadeCount = 0
    /// The address is going over a switch: its capsule and link stay until it has.
    private var fadesAway = false

    /// Whether the address shows: its capsule, the link in it and the address's buttons. Not on a space's empty page (no
    /// page, so no site to name; the page has a field of its own): they go softly with the switch there, as the page does,
    /// and come back with a page.
    var showsAddress = true {
        didSet {
            guard showsAddress != oldValue else { return }
            // A swipe that brought it here has taken the address partway off, or partway in: it goes on from there. So does
            // one still on its way from the switch before.
            let peeked = addressPeek > 0 || addressComing > 0
            addressPeek = 0
            addressComing = 0
            comingGoesOff = false
            let shown = { [showsAddress] (view: NSView) -> CGFloat in
                if peeked { return view.alphaValue }
                if let layer = view.layer, layer.animation(forKey: Self.addressFadeKey) != nil { return CGFloat(layer.presentation()?.opacity ?? layer.opacity) }
                return showsAddress ? 0 : view.alphaValue
            }
            // In a switch between spaces it comes or goes over the whole switch, as the page does. Going, it stays put (the
            // capsule and the link, though the address is empty already) until it has gone, rather than vanishing as the
            // switch lands.
            let long = window != nil && !Tokens.Motion.reduceMotion && !isHidden && !addressIsCovered ? addressFadeLength : nil
            fadesAway = !showsAddress && long != nil
            let length = addressIsCovered ? 0 : long ?? Tokens.Motion.change.duration * Tokens.Motion.debugSlowdown
            fadeAddress(to: showsAddress && !addressIsCovered ? 1 : 0, from: shown, length: length,
                        timing: long != nil ? Tokens.Motion.drawer : Tokens.Motion.change.timing) { [weak self] in
                guard let self else { return }
                self.fadesAway = false
                if !self.showsAddress { self.refreshPill(); self.needsLayout = true }
            }
            refreshPill()
            refreshAddressButtons()
            refreshCapsuleVisibility()
            needsLayout = true
        }
    }

    /// The command bar is open in the capsule: it lies over the address, and what's under it (the link, the site, the
    /// address's buttons and the page's tools) stays out of sight, so none of it shows through the panel. The pins and ⋯
    /// after the capsule stay.
    var addressIsCovered = false {
        didSet {
            guard addressIsCovered != oldValue else { return }
            addressViews.forEach { $0.layer?.removeAnimation(forKey: Self.addressFadeKey) }
            for view in [pill, pill.leadingMark] { view.alphaValue = addressIsCovered || !showsAddress ? 0 : 1 }
            // The buttons and tools show as the pointer has them (`refreshAddressButtons`), or not at all while covered.
            refreshAddressButtons()
            // Uncovered, they come back softly (the command bar going over them fades as they do).
            if !addressIsCovered, window != nil, !Tokens.Motion.reduceMotion {
                var coming: [NSView] = [pill, pill.leadingMark]
                if !pill.spansRoom, holdsAddress, strips.isEmpty { coming += [address, accessory].compactMap { $0 } }
                for view in coming where view.alphaValue > 0 {
                    view.alphaValue = 0
                    NSAnimationContext.runAnimationGroup { context in
                        context.duration = CommandBarController.leaveLength * Tokens.Motion.debugSlowdown
                        context.timingFunction = Tokens.Motion.easeOut
                        view.animator().alphaValue = 1
                    }
                }
            }
            refreshCapsuleVisibility()
        }
    }

    /// None under the slid-out sidebar, which lies over the bar's leading end: the glass would show through it
    /// (`isCovered`).
    private func refreshHoveredCapsule(at point: NSPoint?) {
        guard let capsules, let point, strips.isEmpty, window?.isKeyWindow == true || NSApp.isActive || isDebugHovered,
              !isCovered(at: convert(point, to: nil)) else { hoveredCapsule = nil; return }
        if !pill.isHidden, holdsAddress, pill.isHovered || pill.frame.contains(point) {
            hoveredCapsule = capsules.address
            return
        }
        hoveredCapsule = [capsules.toggle, capsules.nav].first { placedCapsules.contains(ObjectIdentifier($0)) && $0.frame.contains(point) }
    }

    private var hoverArea: NSTrackingArea?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self)
        addTrackingArea(area)
        hoverArea = area
    }
    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        refreshHoveredCapsule(at: convert(event.locationInWindow, from: nil))
    }
    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        refreshHoveredCapsule(at: convert(event.locationInWindow, from: nil))
    }
    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        hoveredCapsule = nil
    }

    /// The glass under the pointer again, at `windowPoint`: the slid-out sidebar came or went over it with the pointer
    /// still (`BrowserRootView.refreshHoverUnderSidebar`).
    func refreshHoveredCapsule(atWindowPoint windowPoint: NSPoint) {
        refreshHoveredCapsule(at: convert(windowPoint, from: nil))
    }

    /// As if the pointer were at this point of the bar, with the window behind others too (Dev's `barhover`); nil, gone.
    func debugHover(at point: NSPoint?) {
        isDebugHovered = point != nil
        for case let button as InteractiveView in buttons + [sidebarButton, menuButton, pill] {
            button.isHovered = point.map { !button.isHidden && button.frame.contains($0) } ?? false
        }
        refreshHoveredCapsule(at: point)
    }
    private var isDebugHovered = false

    /// Where each capsule goes for controls at `frames`: around them, as tall as a button and a little wider, so the
    /// glyphs at the ends sit as far from the capsule's ends as from its top. Nil: no capsule.
    private func capsuleFrames(_ frames: [ObjectIdentifier: NSRect]) -> (toggle: NSRect?, nav: NSRect?) {
        func around(_ rects: [NSRect]) -> NSRect? {
            guard let first = rects.first else { return nil }
            return rects.dropFirst().reduce(first) { $0.union($1) }.insetBy(dx: -Self.capsulePad, dy: 0)
        }
        let toggle = sidebarButton.isHidden ? nil : frames[ObjectIdentifier(sidebarButton)]
        let nav = buttons.filter { $0.superview === self && !$0.isHidden }.compactMap { frames[ObjectIdentifier($0)] }
        return (toggle.flatMap { around([$0]) }, around(nav))
    }
    private static let capsulePad: CGFloat = 3

    private func placeCapsules(_ frames: (toggle: NSRect?, nav: NSRect?), glide curve: Tokens.Motion.Curve? = nil, from old: (toggle: NSRect?, nav: NSRect?)? = nil) {
        guard let capsules else { return }
        let address = capsules.address
        placedCapsules = []
        if !pill.isHidden, holdsAddress {
            placedCapsules.insert(ObjectIdentifier(address))
            address.frame = pill.frame
            if #available(macOS 26.0, *) { (address as? NSGlassEffectView)?.cornerRadius = pill.layer?.cornerRadius ?? Tokens.Sidebar.addressRadius }
            if let index = subviews.firstIndex(of: pill), subviews.firstIndex(of: address).map({ $0 > index }) ?? false {
                addSubview(address, positioned: .below, relativeTo: pill)
            }
        }
        defer { refreshCapsuleVisibility() }
        for (view, rect, start) in [(capsules.toggle, frames.toggle, old?.toggle), (capsules.nav, frames.nav, old?.nav)] {
            guard let rect else { continue }
            placedCapsules.insert(ObjectIdentifier(view))
            if #available(macOS 26.0, *) { (view as? NSGlassEffectView)?.cornerRadius = rect.height / 2 }
            if let curve, let start {
                Tokens.Motion.withoutAnimation { view.frame = start }
                Tokens.Motion.glide(view, to: rect, duration: curve.duration, timing: curve.timing, resizes: true, keepsSpeed: false)
            } else {
                view.frame = rect
            }
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityRole(.toolbar)
        sidebarButton.isHidden = true
        addSubview(sidebarButton)
        addSubview(pill)
        addSubview(pill.leadingMark)
        footLine.isHidden = true
        addSubview(footLine)
        menuButton.isHidden = true
        addSubview(menuButton)
        addSubview(downloadsButton)
        // Another site's name (a new page, or one crossing over in a switch between spaces): the address and its link
        // glide to their new width rather than jump.
        pill.onFittingChange = { [weak self] in
            self?.glidesAddress = true
            self?.needsLayout = true
        }
        pill.hoverChanged = { [weak self] _ in
            guard let self else { return }
            self.refreshAddressButtons()
            self.refreshHoveredCapsule(at: self.window.map { self.convert($0.mouseLocationOutsideOfEventStream, from: nil) })
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    nonisolated override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { true }
    override func mouseDown(with event: NSEvent) { window?.titleBarMouseDown(event) }

    /// Takes the sidebar's buttons and address, in order; here the address shows only its buttons and the pill shows
    /// the site (the sidebar restores its field when it takes it back).
    func hold(buttons: [NSView], address: NSView) {
        self.buttons = buttons
        self.address = address
        (address as? AddressView)?.buttonsOnly = true
        (buttons + [address] + [shelf].compactMap { $0 }).forEach(addSubview)
        refreshOnPage()
        needsLayout = true
    }

    struct Frames: Equatable {
        var sidebarButton: NSRect?
        var buttons: [NSRect]
        /// The address: its buttons at the room's trailing end when `addressWidth` is given, else the whole room.
        var address: NSRect
        /// The site pill, centered over the page in the room before the address buttons.
        var pill: NSRect?
        /// Plain, the link before it, outside its field (`PaneAddressView.leadingMark`).
        var mark: NSRect?
        /// The page's tools, when they take any room: the bar's whole height, ending where the address would.
        var accessory: NSRect?
        /// The address's pinned extensions, at the trailing end after it (`AddressView.shelf`).
        var pins: NSRect?
        /// ⋯, last of all.
        var menu: NSRect?
    }

    /// From the address's buttons to its first pinned extension: a little more than between two buttons, so Kavoom's
    /// own and the extensions read as two groups.
    static let pinsGap = Tokens.Space.x3

    /// The sidebar toggle when here, then the buttons a button apart, then the address to the trailing inset, all
    /// centered on the lights' line. After the traffic lights the first glyph sits `Sidebar.lightsGap` after them, as
    /// in the sidebar's top row; without them it starts at `leadingInset`. `onRight`: the toggle goes at the trailing
    /// end (`trailingToggle`), the address ending as far before it as it starts after the buttons. `accessory`: width
    /// of page tools at the trailing end. `addressWidth`: width of the address buttons; `pill`: the pill's width,
    /// centered on `pillCenter` in the room before them (`PaneHeaderView.pillFrame`); `onCard`: the pill widens to a
    /// field's width. `pins`: width of the pinned extensions, last of all, after the address and the page's tools; they
    /// give way to the address's buttons and the room the site keeps.
    static func frames(width: CGFloat, buttons: Int, sidebarButton: Bool = false, onRight: Bool = false, trafficLightsWidth: CGFloat,
                       leadingInset: CGFloat = Tokens.Sidebar.edge, trailingInset: CGFloat, accessory: CGFloat = 0,
                       addressWidth: CGFloat? = nil, pill: CGFloat? = nil, pillCenter: CGFloat? = nil, onCard: Bool = false,
                       pillSpans: Bool = false, plainPill: Bool = false, capsulePill: Bool = false, capsulePad: CGFloat = 0, pins: CGFloat = 0,
                       menu: Bool = false, inks: [CGFloat]? = nil, pixel: CGFloat = 2) -> Frames {
        let mid = height / 2, b = Tokens.Sidebar.button
        let leads = sidebarButton && !onRight
        // Glass capsules around the buttons (`capsules`) keep their own edges where the buttons' would be, and apart.
        var x = leadX(sidebarButton: leads, trafficLightsWidth: trafficLightsWidth, leadingInset: leadingInset) + capsulePad
        // `inks`: each button's glyph's width (the toggle's first when it leads), so the glyphs stand an even
        // `inkGap` apart however wide each is; the buttons keep their size to press. Without, a button apart.
        var inkIndex = 0
        var inkRight: CGFloat?
        func next() -> NSRect {
            if let inks, inkIndex < inks.count {
                let ink = inks[inkIndex]
                inkIndex += 1
                let center = inkRight.map { $0 + inkGap + ink / 2 } ?? x + b / 2
                // On the screen's pixels, and the next one measured from where this one landed, so the gaps don't
                // drift by a rounding each.
                let rect = NSRect(x: (round((center - b / 2) * pixel) / pixel), y: mid - b / 2, width: b, height: b)
                inkRight = rect.midX + ink / 2
                x = rect.maxX
                return rect
            }
            defer { x += b }
            return NSRect(x: x, y: mid - b / 2, width: b, height: b)
        }
        let first = leads ? next() : nil
        if leads, buttons > 0, capsulePad > 0 { x += capsulePad * 2 + Tokens.Space.x2 }
        let rects = (0..<buttons).map { _ in next() }
        let last = sidebarButton && onRight ? trailingToggle(width: width) : nil
        let start = x + capsulePad + Tokens.Space.x2, h = Tokens.Sidebar.addressHeight
        var end = min(width - trailingInset, last.map { $0.minX - Tokens.Space.x2 } ?? .infinity)
        let menuFrame = menu ? NSRect(x: end - b, y: mid - b / 2, width: b, height: b) : nil
        if menu { end -= b + menuGap }
        let keeps = (addressWidth ?? 0) + (pill != nil ? addressMinWidth : 0)
        let pinsWide = pins > 0 ? min(pins, max(0, end - start - keeps - pinsGap)) : 0
        let pinsFrame = pins > 0 ? NSRect(x: end - pinsWide, y: round(mid - h / 2), width: pinsWide, height: h) : nil
        if pinsWide > 0 { end -= pinsWide + pinsGap }
        // Spanning, the field ends here, and the buttons lying over its end keep inside it as the sidebar field's do
        // (`AddressView.buttonInset`), so their ink is as far from its end as its text is from its start.
        let fieldEnd = end
        if pillSpans, pill != nil, addressWidth != nil { end -= (fieldHeight - AddressView.buttonSide) / 2 }
        let tools = accessory > 0 ? NSRect(x: max(start, end - accessory), y: 0, width: min(accessory, max(0, end - start)), height: height) : nil
        let addressEnd = tools.map { $0.minX - Tokens.Space.x2 } ?? end
        let room = max(0, addressEnd - start)
        let addressWide = min(addressWidth ?? room, room)
        var address = NSRect(x: start + room - addressWide, y: round(mid - h / 2), width: addressWide, height: h)
        // A field, Safari's way: the room from the buttons to the pins (or the page's tools), no wider than
        // `capsuleMaxWidth`, over the page's middle; the address's buttons inside its end, the link inside its start.
        if capsulePill, pill != nil {
            let inset = (fieldHeight - AddressView.buttonSide) / 2
            let left = start - Tokens.Space.x2 + fieldInset
            let right = tools.map { $0.minX - Tokens.Space.x2 } ?? fieldEnd
            let w = max(0, min(right - left, capsuleMaxWidth))
            let center = pillCenter ?? (left + right) / 2
            let x0 = min(max(center - w / 2, left), max(left, right - w))
            let field = NSRect(x: round(x0), y: round((height - fieldHeight) / 2), width: round(w), height: fieldHeight)
            let wide = min(addressWidth ?? 0, max(0, field.width - inset * 2))
            address = NSRect(x: field.maxX - inset - wide, y: round(mid - h / 2), width: wide, height: h)
            let mark = NSRect(x: field.minX + (fieldHeight - b) / 2, y: mid - b / 2, width: b, height: b)
            return Frames(sidebarButton: first ?? last, buttons: rects, address: address, pill: field, mark: mark, accessory: tools, pins: pinsFrame,
                          menu: menuFrame)
        }
        let pillFrame = pill.map { fitting in
            let hi = max(start, addressWidth == nil || addressWide <= 0 ? start + room : address.minX - Tokens.Space.x2)
            // Spanning, the whole room from the buttons to the card's edge less `fieldInset`, and the bar's height less it
            // above and below, its text at the leading end; the address's buttons and the page's tools lie over its end.
            if pillSpans {
                // As far from the last button and from the card's edge as the first button is from its other edge.
                let left = start - Tokens.Space.x2 + fieldInset, right = fieldEnd + Tokens.Sidebar.edge - fieldInset
                return NSRect(x: left, y: round((height - fieldHeight) / 2), width: max(0, right - left), height: fieldHeight)
            }
            guard plainPill else {
                return PaneHeaderView.pillFrame(center: pillCenter ?? (start + hi) / 2, room: start...hi, fitting: fitting, overCard: onCard, midY: mid)
            }
            // Plain, the link and the site's field together centered, as wide as the site whatever is under it, a
            // toolbar button's height; the field after the link.
            let lead = PaneAddressView.leadingRoom
            let group = PaneHeaderView.pillFrame(center: pillCenter ?? (start + hi) / 2, room: start...hi, fitting: fitting + lead, overCard: false, midY: mid)
            return NSRect(x: group.minX + lead, y: round(mid - plainHeight / 2), width: max(0, group.width - lead), height: plainHeight)
        }
        let markFrame = plainPill ? pillFrame.map { NSRect(x: $0.minX - PaneAddressView.leadingRoom, y: mid - b / 2, width: b, height: b) } : nil
        return Frames(sidebarButton: first ?? last, buttons: rects, address: address, pill: pillFrame, mark: markFrame, accessory: tools, pins: pinsFrame,
                      menu: menuFrame)
    }

    /// How far the spanning address keeps from the buttons before it and from the card's edge: as far as the first
    /// button is from the card's other edge.
    static let fieldInset = Tokens.Sidebar.edge
    /// Its height: between the bar's buttons' (their fill under the pointer) and the bar's own, so it reads as the
    /// bar's field without filling it.
    static let fieldHeight: CGFloat = 30

    /// Where the field stands in the bar: as much of the bar seen above it, up to the edge of the card the bar is the top
    /// of (`cardEdge`, none on the window's frame), as below it down to the line at the bar's foot, to the screen's pixel.
    /// The two lines aren't of one weight on Retina, a point and a pixel: in the bar's very middle the field was nearer
    /// the edge. A pixel that can't be shared out is the field's.
    static func fieldRow(cardEdge: CGFloat, pixel: CGFloat) -> (y: CGFloat, height: CGFloat) {
        let top = (cardEdge * pixel).rounded(), foot = (height * pixel).rounded() - 1
        var field = (fieldHeight * pixel).rounded()
        if (foot - top - field).truncatingRemainder(dividingBy: 2) != 0 { field -= 1 }
        return ((top + (foot - top - field) / 2) / pixel, field / pixel)
    }
    /// The card's own edge along the bar's top, while the bar is the top of a card that has one.
    var cardEdge: CGFloat = 0 { didSet { if cardEdge != oldValue { needsLayout = true } } }

    /// The toggle at the bar's trailing end, for a sidebar on the right: `Sidebar.edge` in from the window's edge
    /// (the bar reaches it while the sidebar is hidden), where the sidebar's own sits in its top row
    /// (`SidebarView.topRowFrames`), so it stays put as the sidebar comes and goes, framed or not.
    private static func trailingToggle(width: CGFloat) -> NSRect {
        let b = Tokens.Sidebar.button
        return NSRect(x: width - Tokens.Sidebar.edge - b, y: height / 2 - b / 2, width: b, height: b)
    }

    /// Where the first control goes: its glyph `Sidebar.lightsGap` after the traffic lights, or `leadingInset` in.
    static func leadX(sidebarButton: Bool, trafficLightsWidth: CGFloat, leadingInset: CGFloat) -> CGFloat {
        let b = Tokens.Sidebar.button
        let glyph = Tokens.Symbol.inkSize(sidebarButton ? SidebarView.toggleSymbol(onRight: false) : "chevron.left", size: Tokens.Sidebar.glyph).width
        return trafficLightsWidth > 0 ? round(Tokens.Sidebar.lightsX + trafficLightsWidth + Tokens.Sidebar.lightsGap - (b - glyph) / 2) : leadingInset
    }

    /// The inset the controls keep from the page's edges: none framed, `Sidebar.edge` where the page meets the
    /// window's edge, so nothing comes closer to it than that: its right edge, or its left one beside a sidebar on
    /// the right.
    static func edgeInset(page: NSRect, window: NSRect) -> CGFloat {
        max(0, Tokens.Sidebar.edge - min(window.maxX - page.maxX, page.minX - window.minX))
    }

    /// Where the bar's controls start and end, from its own edges: the page's edges, pulled in by one inset on both
    /// ends, enough that the address never comes closer than `Sidebar.edge` to the window's edge. Framed, that's the
    /// page's edges themselves; borderless, the page meets the window, so they sit `Sidebar.edge` inside it.
    /// `onCard`: the bar is the top of the page's card, in the page's color. The card's right edge is then an edge
    /// the address has to keep clear of too, framed as well: it ends `Sidebar.edge` before it, and the first button
    /// starts as far in from the left edge, so the two ends of the card's top match. On the plain bar, over Settings
    /// or a PDF, there's no such edge, and the frame's own inset is all the room it needs.
    static func insets(bar: NSRect, page: NSRect, window: NSRect, onCard: Bool = false) -> (leading: CGFloat, trailing: CGFloat) {
        let inset = edgeInset(page: page, window: window)
        let card = onCard ? max(inset, Tokens.Sidebar.edge) : inset
        return (page.minX - bar.minX + card, bar.maxX - page.maxX + (onCard ? Tokens.Sidebar.edge : inset))
    }

    // MARK: Split view

    /// In split view, the color of the card the sidebar's toggle lies on (the pane's at its end of the row, reaching
    /// up under the bar): its ink reads on that, as the strip beside it does, not on the window's frame, which isn't
    /// there. Nil: the bar's own.
    var toggleGround: NSColor? {
        didSet {
            guard toggleGround != oldValue else { return }
            sidebarButton.appearance = toggleGround.flatMap { PageBar.inkAppearance(on: $0).flatMap(NSAppearance.init(named:)) }
            sidebarButton.isOnPage = toggleGround != nil || pageColor != nil
        }
    }

    /// The same for ⋯, which lies on the card of the last pane in the row.
    var menuGround: NSColor? {
        didSet {
            guard menuGround != oldValue else { return }
            menuButton.appearance = menuGround.flatMap { PageBar.inkAppearance(on: $0).flatMap(NSAppearance.init(named:)) }
            menuButton.isOnPage = menuGround != nil || pageColor != nil
        }
    }

    /// In split view, each pane's own strip (`PaneHeaderView`) is the bar over that pane, in place of the bar's own
    /// buttons and address, which would belong to neither page: one set of controls per page, in one row.
    private(set) var strips: [PaneHeaderView] = []
    /// Each strip's pane, its left and right edges in the bar's terms, in order with `strips`.
    private var stripPanes: [ClosedRange<CGFloat>] = []
    /// How far in from its pane's edges a strip keeps: the bar's own inset from the page's (`edgeInset`).
    var stripInset: CGFloat = 0 { didSet { if stripInset != oldValue { needsLayout = true } } }

    /// Takes the panes' strips into the row, over these panes (none: the row is the bar's own again). The bar's own
    /// controls are left as they are: the window fades them out or in (`ownControls`).
    func setStrips(_ strips: [PaneHeaderView], panes: [ClosedRange<CGFloat>]) {
        for strip in strips {
            if strip.superview !== self { addSubview(strip) }
            strip.isInBar = true
            strip.isHidden = false
        }
        if strips != self.strips || panes != stripPanes { needsLayout = true }
        self.strips = strips
        stripPanes = panes
    }

    /// The bar's own back, forward, reload and address, which step aside for the panes' strips.
    var ownControls: [NSView] { buttons + [address, shelf].compactMap { $0 } + (holdsAddress ? [pill, pill.leadingMark] : []) }

    struct Strip: Equatable {
        var frame: NSRect
    }

    /// Each pane's strip: the bar's height, over its pane, `inset` in from the pane's edges, and clear of the traffic
    /// lights and the sidebar's toggle at the row's leading end, so the first pane's back button is where the bar's
    /// own would be: `edge` before it, as far as a strip keeps its buttons in from its ends (`PaneHeaderView.edge`).
    /// For a sidebar on the right the toggle is at the row's trailing end instead (`frames`), and the last strip ends
    /// where it starts. `menu`: where ⋯ starts, which stays at the bar's end over the panes: the last strip's button that
    /// closes its page comes before it, as far off as from the split's own, so neither is hit for the other.
    static func stripFrames(panes: [ClosedRange<CGFloat>], sidebarButton: Bool = false, onRight: Bool = false, width: CGFloat = 0,
                            trafficLightsWidth: CGFloat, leadingInset: CGFloat, inset: CGFloat, edge: CGFloat = 0, menu: CGFloat? = nil) -> [Strip] {
        let leads = sidebarButton && !onRight
        let start = leadX(sidebarButton: leads, trafficLightsWidth: trafficLightsWidth, leadingInset: leadingInset)
            + (leads ? Tokens.Sidebar.button : 0) - edge
        let end = menu.map { $0 - Tokens.Space.x2 + edge } ?? (sidebarButton && onRight ? trailingToggle(width: width).minX : .infinity)
        return panes.map { pane in
            let minX = max(pane.lowerBound + inset, start), maxX = max(minX, min(pane.upperBound - inset, end))
            return Strip(frame: NSRect(x: minX, y: 0, width: maxX - minX, height: height))
        }
    }

    /// How far below the bar's own top its row sits. While the sidebar slides, the bar is held over both where it was
    /// and where it's going; when those differ in height (the frame comes back with the sidebar in full screen), the
    /// row is where the bar will be, so the controls glide down or up with the page and nothing drops at the end.
    var rowTop: CGFloat = 0 { didSet { if rowTop != oldValue { needsLayout = true } } }

    /// Each control showing here and where it goes.
    private var places: [(view: NSView, frame: NSRect)] {
        let holdsAddress = self.holdsAddress
        func frames(accessory: CGFloat, alone: Bool = false) -> Frames {
            Self.frames(width: bounds.width, buttons: buttons.count + (barShowsDownloads ? 1 : 0), sidebarButton: showsSidebarButton, onRight: sidebarOnRight,
                        trafficLightsWidth: trafficLightsWidth, leadingInset: leadingInset, trailingInset: trailingInset, accessory: accessory,
                        addressWidth: alone ? nil : (address as? AddressView)?.buttonsWidth,
                        pill: holdsAddress && !alone ? pill.fittingWidth : nil, pillCenter: addressCenter, onCard: pageColor != nil,
                        pillSpans: pill.spansRoom, plainPill: pill.isPlain, capsulePill: pill.isCapsule && (!pill.text.isEmpty || fadesAway), capsulePad: capsules == nil ? 0 : Self.capsulePad,
                        pins: holdsAddress ? (address as? AddressView)?.shelfWidth ?? 0 : 0, menu: holdsAddress,
                        // The glass capsules round the buttons keep their own spacing.
                        inks: capsules == nil ? leadingInks : nil,
                        pixel: window?.backingScaleFactor ?? 2)
        }
        // The page's tools take what they ask for of the room the address has, less what the address keeps while
        // it's here; with the panes' strips in the row (a split), there are none.
        var tools: CGFloat = 0
        if let accessory, strips.isEmpty {
            tools = accessory.width(fitting: max(0, frames(accessory: 0, alone: true).address.width - (holdsAddress ? Self.addressMinWidth + Tokens.Space.x2 : 0)))
        }
        accessory?.isHidden = tools <= 0
        let frames = frames(accessory: tools)
        var places: [(view: NSView, frame: NSRect)] = []
        if let accessory, let rect = frames.accessory { places.append((accessory, rect)) }
        if let toggle = frames.sidebarButton { places.append((sidebarButton, toggle)) }
        for (button, rect) in zip(buttons, frames.buttons) where button.superview === self { places.append((button, rect)) }
        // Downloads in the slot after reload.
        if barShowsDownloads, let rect = frames.buttons.last { places.append((downloadsButton, rect)) }
        if let address, address.superview === self { places.append((address, frames.address)) }
        if let shelf, shelf.superview === self {
            places.append((shelf, frames.pins ?? NSRect(x: frames.address.maxX, y: frames.address.minY, width: 0, height: frames.address.height)))
        }
        if let rect = frames.mark { places.append((pill.leadingMark, rect)) }
        if let rect = frames.menu { places.append((menuButton, rect)) }
        if var rect = frames.pill {
            if pill.isCapsule || pill.spansRoom { (rect.origin.y, rect.size.height) = Self.fieldRow(cardEdge: cardEdge, pixel: pixelScale) }
            places.append((pill, rect))
            // Spanning, its text stops before the buttons lying over its end.
            let over = [holdsAddress ? frames.address : nil, frames.accessory].compactMap { $0 }.filter { $0.width > 0 }.map(\.minX).min()
            pill.trailingReserve = pill.spansRoom || pill.isCapsule ? over.map { max(0, rect.maxX - $0) } ?? 0 : 0
            // A capsule keeps its site in its middle between the link and the buttons.
            pill.leadingReserve = pill.isCapsule ? frames.mark.map { max(0, $0.maxX - rect.minX) } ?? 0 : 0
        }
        for (strip, place) in zip(strips, stripPlaces(menu: frames.menu?.minX)) where strip.superview === self { places.append((strip, place.frame)) }
        places = places.map { ($0.view, $0.frame.offsetBy(dx: 0, dy: rowTop)) }
        // Held for the sidebar's own: where that one lands in the window, whatever the bar's row is doing.
        if frames.sidebarButton == nil, let origin = heldSidebarButtonOrigin {
            let b = Tokens.Sidebar.button
            places.append((sidebarButton, NSRect(x: origin.x - frame.minX, y: origin.y - frame.minY, width: b, height: b)))
        }
        return places
    }

    private func stripPlaces(menu: CGFloat?) -> [Strip] {
        Self.stripFrames(panes: stripPanes, sidebarButton: showsSidebarButton, onRight: sidebarOnRight, width: bounds.width,
                         trafficLightsWidth: trafficLightsWidth, leadingInset: leadingInset, inset: stripInset, edge: strips.first?.edge ?? 0, menu: menu)
    }

    override func layout() {
        super.layout()
        let places = self.places
        let glides = glidesAddress && window != nil && !Tokens.Motion.reduceMotion
        glidesAddress = false
        for place in places {
            let address = place.view === pill || place.view === pill.leadingMark
            if glides, address, place.view.frame.width > 0, place.view.frame != place.frame, !place.view.isHidden {
                Tokens.Motion.glide(place.view, to: place.frame, resizes: true)
            } else {
                place.view.frame = place.frame
            }
        }
        // On the frame, under the address: its own foot line, across the whole bar.
        let line = 1 / pixelScale
        footLine.isHidden = pageColor != nil || !holdsAddress || !strips.isEmpty
        menuButton.isHidden = !places.contains { $0.view === menuButton }
        downloadsButton.isHidden = !places.contains { $0.view === downloadsButton }
        downloadsRing.layout()
        footLine.frame = NSRect(x: 0, y: bounds.height - line, width: bounds.width, height: line)
        // The spanning address under its buttons, so they take their clicks.
        if pill.spansRoom, let index = subviews.firstIndex(of: pill), index > 0 { addSubview(pill, positioned: .below, relativeTo: subviews.first) }
        refreshPill()
        placeCapsules(capsuleFrames(Dictionary(places.map { (ObjectIdentifier($0.view), $0.frame) }) { a, _ in a }))
        refreshAddressButtons()
    }

    // MARK: What ends the bar in a switch between spaces

    private static let switchFadeKey = "switch.fade"
    /// How strongly what ends the bar shows mid-swipe (`peekTrailing`); nil when no swipe has it going.
    private(set) var trailingPeek: Float?

    /// What ends the bar and goes off with a switch: its pinned extensions and the page's tools. Not the address's
    /// buttons (Translate, Site Controls), which stay in their place through a swipe and a switch, as the capsule does
    /// (the user's call, 2026-12-08): they only change to the next page's once it lands.
    private var trailingViews: [NSView] {
        [shelf, accessory].compactMap { $0 }.filter { $0.superview === self && !$0.isHidden }
    }

    /// Mid-swipe toward a space where what ends the bar would be otherwise (in another place, the chat beside the page
    /// there and not here, or other extensions pinned): it goes off as the page does, `opacity` as strong as it shows
    /// otherwise (the address's buttons over the spanning address show only under the pointer: hidden, they stay so).
    /// Nil: the swipe was called off, and it comes back.
    func peekTrailing(opacity: Float?) {
        guard let opacity, !Tokens.Motion.reduceMotion else { endTrailingPeek(); return }
        trailingPeek = opacity
        Tokens.Motion.withoutAnimation {
            for view in trailingViews {
                view.layer?.removeAnimation(forKey: Self.switchFadeKey)
                view.layer?.opacity = opacity * Float(view.alphaValue)
            }
        }
    }

    private func endTrailingPeek() {
        guard let peek = trailingPeek else { return }
        trailingPeek = nil
        let curve = Tokens.Motion.swipeSettle
        let length = curve.duration * Tokens.Motion.debugSlowdown * Double(max(1 - peek, 0.2))
        for view in trailingViews {
            guard let layer = view.layer else { continue }
            let shown = Float(view.alphaValue)
            let back = CABasicAnimation(keyPath: "opacity")
            back.fromValue = peek * shown
            back.toValue = shown
            back.duration = length
            back.timingFunction = curve.timing
            Tokens.Motion.withoutAnimation { layer.opacity = shown }
            layer.add(back, forKey: Self.switchFadeKey)
        }
    }

    /// How long what ends the bar takes to come in once it's the next page's (`trailingComesWithSwitch`); nil when a
    /// switch isn't holding it out of sight.
    private var trailingWaitsToCome: TimeInterval?

    /// A switch between spaces lands where what ends the bar is otherwise: it goes off where it was, as its picture,
    /// from as strong as a swipe had left it, and stays out of sight in its new place until it's the next page's (its
    /// pins and buttons come a moment later), then comes in (`trailingComesWithSwitch`): come in at once, it showed the
    /// last page's pins there for a frame or two first. Each only as strong as it shows otherwise: the address's
    /// buttons hidden until the pointer's on the address stay hidden. Called before anything of the next space is laid
    /// out.
    func crossfadeTrailingWithSwitch(length: TimeInterval) {
        let from = trailingPeek ?? 1
        trailingPeek = nil
        let views = trailingViews
        Tokens.Motion.withoutAnimation {
            for view in views {
                view.layer?.removeAnimation(forKey: Self.switchFadeKey)
                view.layer?.opacity = Float(view.alphaValue)
            }
        }
        guard !Tokens.Motion.reduceMotion, !isHidden, window != nil else { return }
        if from > 0.01 {
            for view in views where view.frame.width > 0 && view.alphaValue > 0 {
                guard let image = CarriedCopy.picture(of: view) else { continue }
                let picture = SwitchLook(frame: view.frame)
                picture.image = image
                picture.imageScaling = .scaleAxesIndependently
                picture.wantsLayer = true
                addSubview(picture, positioned: .above, relativeTo: view)
                let going = CABasicAnimation(keyPath: "opacity")
                going.fromValue = from * Float(view.alphaValue)
                going.toValue = 0
                going.duration = length * Double(from)
                going.timingFunction = Tokens.Motion.drawer
                Tokens.Motion.withoutAnimation { picture.layer?.opacity = 0 }
                picture.layer?.add(going, forKey: Self.switchFadeKey)
                DispatchQueue.main.asyncAfter(deadline: .now() + length) { picture.removeFromSuperview() }
            }
        }
        // What comes in had no look in the swipe (only what goes did): it takes a crossfade's time at least, even when
        // a swipe held almost all the way leaves the switch next to none of its own.
        trailingWaitsToCome = max(length, Tokens.Motion.crossfade * Tokens.Motion.debugSlowdown)
        Tokens.Motion.withoutAnimation { for view in views { view.layer?.opacity = 0 } }
    }

    /// What ends the bar is the next page's now (its pins, its buttons): in it comes, held out of sight by a switch
    /// (`crossfadeTrailingWithSwitch`).
    func trailingComesWithSwitch() {
        guard let length = trailingWaitsToCome else { return }
        trailingWaitsToCome = nil
        for view in trailingViews {
            guard let layer = view.layer else { continue }
            let shown = Float(view.alphaValue)
            layer.removeAnimation(forKey: Self.switchFadeKey)
            Tokens.Motion.withoutAnimation { layer.opacity = shown }
            guard shown > 0, !Tokens.Motion.reduceMotion else { continue }
            let coming = CABasicAnimation(keyPath: "opacity")
            coming.fromValue = 0
            coming.toValue = shown
            coming.duration = length
            coming.timingFunction = Tokens.Motion.drawer
            coming.fillMode = .backwards
            layer.add(coming, forKey: Self.switchFadeKey)
        }
    }

    /// A control's picture going off with a switch: only a look, never in the way of the pointer.
    private final class SwitchLook: NSImageView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    /// The pill shows while the address is here and it fits; with pane strips in the row, it fades with the bar's other
    /// controls (`ownControls`).
    override func willRemoveSubview(_ subview: NSView) {
        super.willRemoveSubview(subview)
        // The sidebar took the address back: hide the pill.
        if subview === address { pill.isHidden = true; pill.leadingMark.isHidden = true }
    }

    /// Over the spanning address, its buttons and the page's tools show only while the pointer is on the address, or
    /// while a menu of theirs is open, as Dia has them.
    private func refreshAddressButtons() {
        // The address's buttons are going with the address (a switch to an empty page, or a swipe toward one), or coming
        // with it in a swipe from one: that has them.
        let goes = fadesAway || addressPeek > 0 || addressComing > 0
        let views = [holdsAddress ? address : nil, accessory as NSView?].compactMap { $0 }.filter { !(goes && $0 === address) }
        guard !addressIsCovered else {
            views.forEach { $0.alphaValue = 0 }
            return
        }
        guard pill.spansRoom, holdsAddress, strips.isEmpty else {
            // The accessory (the page's tools) stays; the address's own buttons go with the empty page.
            for view in views { view.alphaValue = view === address && !showsAddress ? 0 : 1 }
            return
        }
        let anchor = MenuPanel.current?.anchor
        let open = anchor.map { anchor in views.contains { anchor === $0 || anchor.isDescendant(of: $0) } } ?? false
        for view in views {
            let shown: CGFloat = (pill.isHovered || open) && !(view === address && !showsAddress) ? 1 : 0
            guard view.alphaValue != shown else { continue }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = Tokens.Motion.exit
                context.timingFunction = Tokens.Motion.easeOut
                view.animator().alphaValue = shown
            }
        }
    }

    private func refreshPill() {
        if !holdsAddress { pill.isHidden = true } else if strips.isEmpty {
            // A capsule with no site (a new tab, whose page has its own field) isn't shown.
            // Coming in with a swipe from an empty page, it shows already.
            let shows = showsAddress || addressComing > 0 || comingGoesOff
            if !fadesAway { pill.isHidden = !PaneHeaderView.pillFits(pill.frame) || (pill.isCapsule && pill.text.isEmpty) || !shows }
        }
        // The link goes with the address, and only while it names a site (a new tab's page has its own field).
        pill.leadingMark.isHidden = pill.isHidden || (pill.text.isEmpty && !fadesAway)
    }

    /// Where each control showing is now, in the superview's terms: taken before the sidebar comes or goes.
    var controlPositions: [ObjectIdentifier: NSRect] {
        Dictionary(uniqueKeysWithValues: ([sidebarButton, pill, pill.leadingMark, downloadsButton] + buttons + [address, shelf, accessory].compactMap { $0 } + (strips as [NSView]))
            .filter { $0.superview === self && !$0.isHidden }
            .map { (ObjectIdentifier($0), $0.frame.offsetBy(dx: frame.minX, dy: frame.minY)) })
    }

    /// With the bar where it stays for the slide: each control glides from where it was (`old`, from
    /// `controlPositions`) to its new place, so none jumps as the sidebar comes or goes. One that wasn't showing
    /// (the sidebar's toggle) appears where it goes, and stays put there as the traffic lights do.
    /// Each is in its new place at once and shown traveling there (`Motion.glide`), which says where it starts
    /// rather than leaving that to where it was last drawn: the bar has just moved under them, so that would be
    /// the wrong place, a sidebar's width off.
    func slideControls(from old: [ObjectIdentifier: NSRect], curve: Tokens.Motion.Curve) {
        let places = self.places
        let ends = Dictionary(places.map { (ObjectIdentifier($0.view), $0.frame) }) { a, _ in a }
        let starts = ends.mapValues { $0 }.merging(old.mapValues { $0.offsetBy(dx: -frame.minX, dy: -frame.minY) }) { _, b in b }
        placeCapsules(capsuleFrames(ends), glide: curve, from: capsuleFrames(starts))
        for place in places {
            let start = old[ObjectIdentifier(place.view)]?.offsetBy(dx: -frame.minX, dy: -frame.minY) ?? place.frame
            // In step with the page, whose own move starts afresh on the curve when the sidebar is sent back mid-way.
            Tokens.Motion.withoutAnimation { place.view.frame = start }
            Tokens.Motion.glide(place.view, to: place.frame, duration: curve.duration, timing: curve.timing, resizes: true, keepsSpeed: false)
        }
    }
}

/// A page's own tools in the bar above it (`TopBarView.accessory`).
protocol TopBarAccessory: NSView {
    /// The width they take when they have `room`: all of them, or as many as fit.
    func width(fitting room: CGFloat) -> CGFloat
    /// The bar is the top of the page's card, in the page's color: their fills are a page's, not the frame's.
    var isOnPage: Bool { get set }
}

/// Glass that only shows: clicks go to what's under it, the bar, so it still drags the window.
@available(macOS 26.0, *)
private final class PassiveGlassView: NSGlassEffectView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
