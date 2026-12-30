import AppKit
import Testing
@testable import Kavoom

/// The address bar above the page (Settings › Appearance): where the bar, its buttons and the page go, with the
/// sidebar shown or hidden, framed or borderless.
@MainActor
struct TopBarTests {
    let window = NSRect(x: 0, y: 0, width: 1280, height: 800)
    let bar = TopBarView.height
    let inset = Tokens.Metric.frameInset

    /// Settings › Appearance › Address bar above the page: on for anyone who never set it, off once turned off.
    @Test func theAddressIsAboveThePageUntilTurnedOff() throws {
        let suite = "TopBarTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(BrowserRootView.addressAbovePage(in: defaults))
        defaults.set(false, forKey: "addressAbovePage")
        #expect(!BrowserRootView.addressAbovePage(in: defaults))
        defaults.set(true, forKey: "addressAbovePage")
        #expect(BrowserRootView.addressAbovePage(in: defaults))
    }

    @Test func barSitsOnTheTrafficLightsLine() {
        #expect(bar / 2 == Tokens.Sidebar.lightsCenter)
        let frames = TopBarView.frames(width: 1000, buttons: 3, trafficLightsWidth: 0, trailingInset: 6)
        for rect in frames.buttons + [frames.address] { #expect(rect.midY == Tokens.Sidebar.lightsCenter) }
        #expect(frames.address.height == Tokens.Sidebar.addressHeight)
    }

    /// The same of the bar over the address as under it, whatever edge the card has and at any size of the interface.
    @Test(arguments: [0, 1], [1, 2, 1.8, 2.2, 2.5, 3]) func theFieldStandsEvenly(edge: CGFloat, pixel: CGFloat) {
        let (y, height) = TopBarView.fieldRow(cardEdge: edge, pixel: pixel)
        let over = (y * pixel).rounded() - (edge * pixel).rounded(), under = (bar * pixel).rounded() - 1 - ((y + height) * pixel).rounded()
        #expect(over == under)
        #expect(abs(y * pixel - (y * pixel).rounded()) < 0.001 && abs(height - TopBarView.fieldHeight) <= 1.5 / pixel)
    }

    @Test func buttonsThenTheAddressToThePagesEdge() {
        let frames = TopBarView.frames(width: 1000, buttons: 3, trafficLightsWidth: 0, trailingInset: inset)
        #expect(frames.buttons.count == 3)
        #expect(frames.buttons[0].minX == Tokens.Sidebar.edge)
        #expect(frames.buttons[1].minX == frames.buttons[0].maxX && frames.buttons[2].minX == frames.buttons[1].maxX)
        #expect(frames.address.minX > frames.buttons[2].maxX)
        #expect(frames.address.maxX == 1000 - inset)
    }

    @Test func withTheLightsTheButtonsStartAfterThem() {
        let lights: CGFloat = 52
        let frames = TopBarView.frames(width: 1000, buttons: 3, trafficLightsWidth: lights, trailingInset: 6)
        #expect(frames.buttons[0].minX > Tokens.Sidebar.lightsX + lights)
        // Same room as the sidebar's toggle after them: under a full gap away.
        #expect(frames.buttons[0].minX < Tokens.Sidebar.lightsX + lights + Tokens.Sidebar.lightsGap)
    }

    @Test func withTheSidebarHiddenItsToggleComesFirstAfterTheLights() throws {
        let lights: CGFloat = 52
        let frames = TopBarView.frames(width: 1000, buttons: 3, sidebarButton: true, trafficLightsWidth: lights, trailingInset: 6)
        let toggle = try #require(frames.sidebarButton)
        // Spaced from the lights exactly as the sidebar's own toggle is in its top row.
        let ink = Tokens.Symbol.inkSize("sidebar.left", size: Tokens.Sidebar.glyph).width
        let b = Tokens.Sidebar.button
        #expect(toggle.minX == round(Tokens.Sidebar.lightsX + lights + Tokens.Sidebar.lightsGap - (b - ink) / 2))
        #expect(toggle.midY == Tokens.Sidebar.lightsCenter && toggle.width == b && toggle.height == b)
        #expect(frames.buttons[0].minX == toggle.maxX)
        // Without the lights (full screen), it starts the row.
        let fullScreen = TopBarView.frames(width: 1000, buttons: 3, sidebarButton: true, trafficLightsWidth: 0, leadingInset: inset, trailingInset: inset)
        #expect(fullScreen.sidebarButton?.minX == inset)
        // With the sidebar shown, the sidebar keeps its own: none here.
        #expect(TopBarView.frames(width: 1000, buttons: 3, trafficLightsWidth: 0, trailingInset: 6).sidebarButton == nil)
    }

    @Test func theSidebarsToggleIsInTheBarOnlyWhileTheSidebarIsHidden() {
        let topBar = TopBarView()
        #expect(topBar.sidebarButton.superview === topBar && topBar.sidebarButton.isHidden)
        topBar.showsSidebarButton = true
        #expect(!topBar.sidebarButton.isHidden)
        topBar.showsSidebarButton = false
        #expect(topBar.sidebarButton.isHidden)
    }

    @Test func theControlsRunFromThePagesLeftEdgeToItsRight() {
        let shown = BrowserRootView.topBarFrame(in: window, sidebarVisible: true, sidebarWidth: 240)
        // Framed: the controls run from the page's left edge to its right, pulled in by as much as the frame falls
        // short of `Sidebar.edge`, so the address ends that edge in from the window's.
        let framed = BrowserRootView.pageArea(in: window, sidebarVisible: true, sidebarWidth: 240, edgeToEdge: false, borderless: false, topBar: true)
        let pull = max(0, Tokens.Sidebar.edge - inset)
        var ends = TopBarView.insets(bar: shown, page: framed, window: window)
        var frames = TopBarView.frames(width: shown.width, buttons: 3, trafficLightsWidth: 0, leadingInset: ends.leading, trailingInset: ends.trailing)
        #expect(shown.minX + frames.buttons[0].minX == framed.minX + pull)
        #expect(shown.minX + frames.address.maxX == framed.maxX - pull)
        #expect(window.maxX - (shown.minX + frames.address.maxX) == max(Tokens.Sidebar.edge, inset))
        // The bar as the top of the page's card: the address ends an inset before the card's right edge, never on it,
        // and the first button starts as far in from its left edge.
        ends = TopBarView.insets(bar: shown, page: framed, window: window, onCard: true)
        frames = TopBarView.frames(width: shown.width, buttons: 3, trafficLightsWidth: 0, leadingInset: ends.leading, trailingInset: ends.trailing)
        #expect(shown.minX + frames.buttons[0].minX == framed.minX + Tokens.Sidebar.edge)
        #expect(shown.minX + frames.address.maxX == framed.maxX - Tokens.Sidebar.edge)
        // Borderless, the page meets the window: the same inset in from both of its edges, clear of the window's.
        let borderless = BrowserRootView.pageArea(in: window, sidebarVisible: true, sidebarWidth: 240, edgeToEdge: false, borderless: true, topBar: true)
        ends = TopBarView.insets(bar: shown, page: borderless, window: window)
        frames = TopBarView.frames(width: shown.width, buttons: 3, trafficLightsWidth: 0, leadingInset: ends.leading, trailingInset: ends.trailing)
        let lead = shown.minX + frames.buttons[0].minX - borderless.minX, trail = borderless.maxX - (shown.minX + frames.address.maxX)
        #expect(lead == trail && lead == Tokens.Sidebar.edge)
        // The sidebar hidden, framed: the same rule with the page a frame's inset in on both sides.
        let hiddenBar = BrowserRootView.topBarFrame(in: window, sidebarVisible: false, sidebarWidth: 240)
        let hidden = BrowserRootView.pageArea(in: window, sidebarVisible: false, sidebarWidth: 240, edgeToEdge: false, borderless: false, topBar: true)
        ends = TopBarView.insets(bar: hiddenBar, page: hidden, window: window)
        #expect(ends.leading == hidden.minX + pull && hiddenBar.maxX - ends.trailing == hidden.maxX - pull)
        ends = TopBarView.insets(bar: hiddenBar, page: hidden, window: window, onCard: true)
        #expect(hiddenBar.maxX - ends.trailing == hidden.maxX - Tokens.Sidebar.edge)
        // Borderless, on the card or not, it's the same inset from the window's edge.
        #expect(TopBarView.insets(bar: shown, page: borderless, window: window, onCard: true).trailing == Tokens.Sidebar.edge)
    }

    /// Where a control gliding to its place (`Motion.glide`) is shown starting from, in its superview's terms; its
    /// own frame when it isn't gliding.
    private func glideStart(_ view: NSView) -> NSRect {
        var start = view.frame
        if let move = view.layer?.animation(forKey: "glide") as? CABasicAnimation, let from = (move.fromValue as? NSValue)?.caTransform3DValue {
            start.origin.x += from.m41
            start.origin.y += from.m42
        }
        if let grow = view.layer?.animation(forKey: "glideSize") as? CABasicAnimation, let from = grow.fromValue as? NSValue {
            start.size = from.sizeValue
        }
        return start
    }

    @Test func heldOverBothPlacesTheRowIsWhereTheBarWillBe() {
        // Full screen, framed: the sidebar comes back and the frame with it, so the bar moves the inset down. While
        // it's held over both places its row is already at the lower one: the controls glide down with the page,
        // and nothing drops when the bar takes its own frame at the end.
        let parent = NSView(frame: window)
        parent.wantsLayer = true
        let topBar = TopBarView(frame: NSRect(x: 0, y: 0, width: 1280, height: bar))
        parent.addSubview(topBar)
        let buttons = (0..<3).map { _ in NSView() }, address = NSView()
        (buttons + [address]).forEach { $0.wantsLayer = true }
        topBar.hold(buttons: buttons, address: address)
        topBar.layoutSubtreeIfNeeded()
        let before = topBar.controlPositions
        topBar.frame = NSRect(x: 0, y: 0, width: 1280, height: bar + inset)
        topBar.rowTop = inset
        topBar.slideControls(from: before, curve: Tokens.Motion.edgeSlide)
        // In their new places at once, the inset lower, and shown starting from where they were.
        let held = buttons[0].frame.minY
        #expect(held == before[ObjectIdentifier(buttons[0])]!.minY + inset)
        if !Tokens.Motion.reduceMotion {
            for view in buttons + [address] { #expect(glideStart(view) == before[ObjectIdentifier(view)]) }
        }
        // The bar in its own frame, the inset down: the same place in the window.
        topBar.frame = NSRect(x: 0, y: inset, width: 1280, height: bar)
        topBar.rowTop = 0
        topBar.layoutSubtreeIfNeeded()
        #expect(topBar.frame.minY + buttons[0].frame.minY == held)
    }

    @Test func theHeldToggleStaysWhereTheSidebarsLands() {
        // Full screen, framed: the sidebar comes back and the bar's row moves down with the frame. The toggle held
        // for the sidebar's own keeps to where that one lands in the window, not to the row.
        let topBar = TopBarView(frame: NSRect(x: 0, y: 0, width: 1280, height: bar + inset))
        topBar.rowTop = inset
        topBar.heldSidebarButtonOrigin = NSPoint(x: 6, y: 9)
        topBar.layoutSubtreeIfNeeded()
        #expect(!topBar.sidebarButton.isHidden && topBar.sidebarButton.frame.origin == NSPoint(x: 6, y: 9))
        // The bar in its own frame, the inset down: the same place in the window.
        topBar.frame = NSRect(x: 240, y: inset, width: 1040, height: bar)
        topBar.rowTop = 0
        topBar.layoutSubtreeIfNeeded()
        #expect(topBar.sidebarButton.frame.offsetBy(dx: 240, dy: inset).origin == NSPoint(x: 6, y: 9))
        topBar.heldSidebarButtonOrigin = nil
        #expect(topBar.sidebarButton.isHidden)
    }

    @Test func asTheSidebarGoesTheControlsStartWhereTheyWere() {
        // The sidebar hides: the bar holds still over the whole width, and its controls start from where they were.
        let parent = NSView(frame: window)
        parent.wantsLayer = true
        let topBar = TopBarView(frame: NSRect(x: 240, y: 0, width: 1040, height: bar))
        parent.addSubview(topBar)
        let buttons = (0..<3).map { _ in NSView() }, address = NSView()
        (buttons + [address]).forEach { $0.wantsLayer = true }
        topBar.hold(buttons: buttons, address: address)
        topBar.layoutSubtreeIfNeeded()
        let before = topBar.controlPositions
        #expect(before[ObjectIdentifier(buttons[0])]?.minX == 240 + Tokens.Sidebar.edge)
        topBar.frame = NSRect(x: 0, y: 0, width: 1280, height: bar)
        topBar.trafficLightsWidth = 52
        topBar.showsSidebarButton = true
        topBar.slideControls(from: before, curve: Tokens.Motion.edgeSlide)
        // Each is in its new place at once, so layout and clicks see the truth, and is shown gliding there from
        // where it was: the address from its old width too.
        let frames = TopBarView.frames(width: 1280, buttons: 3, sidebarButton: true, trafficLightsWidth: 52, trailingInset: Tokens.Sidebar.edge, menu: true)
        #expect(buttons.map(\.frame) == frames.buttons && address.frame == frames.address)
        if !Tokens.Motion.reduceMotion {
            for view in buttons + [address] {
                #expect(glideStart(view).offsetBy(dx: topBar.frame.minX, dy: 0) == before[ObjectIdentifier(view)])
            }
        }
        // The toggle, new, appears where it goes and stays there: by the lights, as in the sidebar.
        #expect(!topBar.sidebarButton.isHidden && topBar.sidebarButton.frame == frames.sidebarButton)
        #expect(topBar.sidebarButton.layer?.animation(forKey: "glide") == nil)
        // Layout in the middle of it changes nothing.
        topBar.layoutSubtreeIfNeeded()
        #expect(buttons.map(\.frame) == frames.buttons)
    }

    @Test func theSiteIsInAPillOverThePagesMiddleWithTheButtonsAtTheEnd() throws {
        // #275: address buttons trailing, pill sized to the site and centered over the page, like a split pane's strip.
        let frames = TopBarView.frames(width: 1000, buttons: 3, trafficLightsWidth: 0, trailingInset: inset,
                                       addressWidth: 54, pill: 120, pillCenter: 480)
        let pill = try #require(frames.pill)
        #expect(frames.address.maxX == 1000 - inset && frames.address.width == 54)
        #expect(pill.width == 120 && pill.midX == 480)
        #expect(pill.height == Tokens.Pane.addressHeight && pill.midY == Tokens.Sidebar.lightsCenter)
        #expect(pill.minX > frames.buttons[2].maxX && pill.maxX < frames.address.minX)
        #expect(pill == PaneHeaderView.pillFrame(center: 480, room: frames.buttons[2].maxX + Tokens.Space.x2...frames.address.minX - Tokens.Space.x2,
                                                 fitting: 120, overCard: false, midY: Tokens.Sidebar.lightsCenter))
        // On the card: field width, like a pane over its card.
        let onCard = TopBarView.frames(width: 1000, buttons: 3, trafficLightsWidth: 0, trailingInset: inset,
                                       addressWidth: 54, pill: 120, pillCenter: 480, onCard: true)
        #expect(onCard.pill?.width == PaneHeaderView.addressMaxWidth && onCard.pill?.midX == 480)
        // Centered near the buttons: nudged clear instead of cut.
        let nudged = try #require(TopBarView.frames(width: 1000, buttons: 3, trafficLightsWidth: 0, trailingInset: inset,
                                                    addressWidth: 54, pill: 300, pillCenter: 900).pill)
        #expect(nudged.width == 300 && nudged.maxX == frames.address.minX - Tokens.Space.x2)
        // Plain, as the bar's own is: as wide as the site on the card too, a toolbar button's height, the link and the
        // site's field centered over the page together, the link before the field, outside it.
        let plain = TopBarView.frames(width: 1000, buttons: 3, trafficLightsWidth: 0, trailingInset: inset,
                                      addressWidth: 54, pill: 120, pillCenter: 480, onCard: true, plainPill: true)
        let field = try #require(plain.pill), mark = try #require(plain.mark)
        #expect(field.width == 120 && field.height == TopBarView.plainHeight && field.midY == Tokens.Sidebar.lightsCenter)
        #expect(mark.minX + PaneAddressView.leadingRoom == field.minX && mark.maxX < field.minX)
        #expect((mark.minX + field.maxX) / 2 == 480)
        #expect(frames.mark == nil)
    }

    @Test func theBarKeepsTheAddressesButtonsAndTheSidebarGetsItsFieldBack() {
        withBorderless(true) {
            let sidebar = SidebarView()
            let root = BrowserRootView(sidebar: sidebar)
            root.frame = window
            sidebar.holdsAddress = false
            root.topBar.hold(buttons: sidebar.addressButtons, address: sidebar.address)
            root.showsTopBar = true
            root.topBar.showPage(url: URL(string: "https://fontsinuse.com"), notSecure: false)
            root.layoutSubtreeIfNeeded()
            let bar = root.topBar, address = sidebar.address
            #expect(address.buttonsOnly && address.frame.width == address.buttonsWidth)
            // The site in a field over the middle of the page, as Safari's bar has it: no wider than its most, the link
            // inside its start and the address's buttons inside its end, always in view; Kavoom's ⋯ last of all.
            #expect(!bar.pill.isHidden && bar.pill.isCapsule && !bar.pill.isPlain && !bar.pill.spansRoom)
            // As far under the card's edge as over the line at the bar's foot, to the pixel.
            let pixel = bar.pixelScale, field = bar.pill.frame
            #expect(field.minY - bar.cardEdge == TopBarView.height - 1 / pixel - field.maxY && TopBarView.fieldHeight - field.height <= 1 / pixel)
            // Rounded as the command bar's panel is when it opens over it, so the capsule turns into it corner for corner.
            #expect(bar.pill.layer?.cornerRadius == Tokens.Radius.panel)
            #expect(bar.pill.frame.width <= TopBarView.capsuleMaxWidth)
            #expect(abs(bar.pill.frame.midX - (bar.addressCenter ?? bar.pill.frame.midX)) <= 1)
            let mark = bar.pill.leadingMark
            #expect(mark.superview === bar && !mark.isHidden && mark.frame.minX > bar.pill.frame.minX && mark.frame.maxX < bar.pill.frame.midX)
            #expect(address.siteControlsButton.superview === address && !address.siteControlsButton.isHidden)
            #expect(address.frame.maxX == bar.pill.frame.maxX - (TopBarView.fieldHeight - AddressView.buttonSide) / 2)
            #expect(address.frame.minX > bar.pill.frame.midX && address.alphaValue == 1)
            #expect(!bar.menuButton.isHidden && bar.menuButton.frame.maxX == bar.bounds.width - bar.trailingInset)
            #expect(bar.pill.frame.maxX < bar.menuButton.frame.minX)
            #expect(address.siteControlsButton.frame.maxX == address.bounds.width)
            // Back in the sidebar: the field again.
            sidebar.holdsAddress = true
            #expect(!address.buttonsOnly)
            root.layoutSubtreeIfNeeded()
            #expect(bar.pill.isHidden)
        }
    }

    /// Pinned extensions come last, after the address: the spanning field and its buttons end a few points before them.
    @Test func thePinsComeAfterTheAddressAtTheBarsEnd() throws {
        let frames = TopBarView.frames(width: 1000, buttons: 3, trafficLightsWidth: 0, trailingInset: inset,
                                       addressWidth: 54, pill: 120, pillSpans: true, pins: 54)
        let pins = try #require(frames.pins), pill = try #require(frames.pill)
        #expect(pins.maxX == 1000 - inset && pins.width == 54)
        #expect(pill.maxX == pins.minX - TopBarView.pinsGap)
        #expect(frames.address.maxX == pill.maxX - AddressView.buttonInset && frames.address.width == 54)
        #expect(pins.midY == frames.address.midY)
        // Narrow, they give way to the address's buttons and the room the site keeps, never past the bar's start.
        let narrow = TopBarView.frames(width: 420, buttons: 3, trafficLightsWidth: 0, trailingInset: inset,
                                       addressWidth: 54, pill: 120, pillSpans: true, pins: 300)
        let squeezed = try #require(narrow.pins)
        #expect(squeezed.width < 300 && squeezed.width >= 0)
        #expect(narrow.address.minX - narrow.buttons[2].maxX >= TopBarView.addressMinWidth)
        #expect(TopBarView.frames(width: 1000, buttons: 3, trafficLightsWidth: 0, trailingInset: inset, addressWidth: 54).pins == nil)
    }

    /// Landing in a space whose page has other extensions pinned (another profile's), the last page's pins go at once,
    /// out of sight with what ends the bar: animated off, one was lifted out of its hidden shelf into the bar and showed,
    /// whole, on the next space as it went.
    @Test func aSwitchTakesTheLastPagesPinsAwayAtOnce() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 200), styleMask: [.titled], backing: .buffered, defer: true)
        let sidebar = SidebarView()
        let topBar = TopBarView(frame: NSRect(x: 0, y: 0, width: 1200, height: TopBarView.height))
        window.contentView?.addSubview(topBar)
        let address = sidebar.address
        sidebar.holdsAddress = false
        topBar.hold(buttons: sidebar.addressButtons, address: address)
        address.setPins([AddressView.Pin(id: "a", image: nil, label: "a", action: { _ in }, menu: { nil })], animated: false)
        topBar.layoutSubtreeIfNeeded()
        let pin = try #require(address.shelf.subviews.first { $0 is IconButton })
        address.changesAtOnce = true
        address.setPins([], animated: true)
        address.changesAtOnce = false
        #expect(pin.superview == nil)
    }

    @Test func theBarAndTheSidebarEachKeepThePinsAfterTheirAddress() {
        withBorderless(true) {
            let sidebar = SidebarView()
            let root = BrowserRootView(sidebar: sidebar)
            root.frame = window
            let address = sidebar.address
            address.setPins(["a", "b"].map { AddressView.Pin(id: $0, image: nil, label: $0, action: { _ in }, menu: { nil }) }, animated: false)
            root.layoutSubtreeIfNeeded()
            #expect(address.shelf.superview === sidebar)
            #expect(address.visiblePinIDs == ["a", "b"])
            #expect(address.shelf.frame.minX - address.frame.maxX == AddressView.shelfGap)

            sidebar.holdsAddress = false
            root.topBar.hold(buttons: sidebar.addressButtons, address: address)
            root.showsTopBar = true
            root.topBar.showPage(url: URL(string: "https://fontsinuse.com"), notSecure: false)
            root.layoutSubtreeIfNeeded()
            let bar = root.topBar
            #expect(address.shelf.superview === bar)
            #expect(address.visiblePinIDs == ["a", "b"])
            #expect(address.shelf.frame.maxX == bar.menuButton.frame.minX - TopBarView.menuGap)
            // The address's buttons inside the field, the pins after it.
            #expect(address.frame.maxX <= bar.pill.frame.maxX)
            #expect(bar.pill.frame.maxX <= address.shelf.frame.minX - TopBarView.pinsGap)

            sidebar.holdsAddress = true
            root.showsTopBar = false
            root.layoutSubtreeIfNeeded()
            #expect(address.shelf.superview === sidebar)
            #expect(address.shelf.frame.minX - address.frame.maxX == AddressView.shelfGap)
        }
    }

    @Test func narrowBarNeverGivesTheAddressANegativeWidth() {
        let frames = TopBarView.frames(width: 40, buttons: 3, trafficLightsWidth: 52, trailingInset: 6)
        #expect(frames.address.width == 0)
    }

    @Test func barStartsAtThePageBesideTheSidebarAndAtTheWindowWithoutIt() {
        let shown = BrowserRootView.topBarFrame(in: window, sidebarVisible: true, sidebarWidth: 240)
        #expect(shown == NSRect(x: 240, y: 0, width: 1040, height: bar))
        let hidden = BrowserRootView.topBarFrame(in: window, sidebarVisible: false, sidebarWidth: 240)
        #expect(hidden == NSRect(x: 0, y: 0, width: 1280, height: bar))
    }

    @Test func framedTheBarIsTheTopOfThePagesCard() {
        // Its buttons and address sit in the card's middle: the bar starts the inset down, the page right under it.
        let barFrame = BrowserRootView.topBarFrame(in: window, sidebarVisible: true, sidebarWidth: 240, inset: inset)
        #expect(barFrame == NSRect(x: 240, y: inset, width: 1040, height: bar))
        #expect(BrowserRootView.pageArea(in: window, sidebarVisible: true, sidebarWidth: 240, edgeToEdge: false, borderless: false, topBar: true, barInset: inset).minY
                == barFrame.maxY)
    }

    @Test func thePagesColorTurnsTheBarsIconsToMatch() {
        let topBar = TopBarView()
        topBar.pageColor = .black
        #expect(topBar.appearance?.name == .darkAqua)
        topBar.pageColor = .white
        #expect(topBar.appearance?.name == .aqua)
        topBar.pageColor = nil
        #expect(topBar.appearance == nil)
    }

    /// Page tools of a fixed width, for the bar's trailing end.
    private final class Tools: NSView, TopBarAccessory {
        func width(fitting room: CGFloat) -> CGFloat { min(room, 80) }
        var isOnPage = false
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
        }
        required init?(coder: NSCoder) { fatalError() }
    }

    /// A swipe from a space's empty page, which has no address, to one with a page: the address comes in with the fingers,
    /// and goes on from there as the switch lands, as it goes off the other way.
    @Test func fromAnEmptyPageTheAddressComesInWithTheSwipe() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 200), styleMask: [.titled], backing: .buffered, defer: true)
        window.contentView?.wantsLayer = true
        let sidebar = SidebarView()
        let bar = TopBarView(frame: NSRect(x: 0, y: 0, width: 1200, height: TopBarView.height))
        window.contentView?.addSubview(bar)
        sidebar.holdsAddress = false
        bar.hold(buttons: sidebar.addressButtons, address: sidebar.address)
        bar.showsAddress = false
        bar.showPage(url: nil, notSecure: false)
        bar.layoutSubtreeIfNeeded()
        let pill = bar.pill, views = [pill, pill.leadingMark, sidebar.address]
        #expect(pill.isHidden && views.allSatisfy { $0.alphaValue == 0 })
        let site = URL(string: "https://fontsinuse.com")

        // As strong as the fingers have brought the page, in its own place, and laying the bar out leaves it so.
        bar.peekPage(url: site, share: 0.4)
        bar.needsLayout = true
        bar.layoutSubtreeIfNeeded()
        #expect(!pill.isHidden && !pill.leadingMark.isHidden && pill.text == "fontsinuse.com")
        #expect(pill.frame.width == TopBarView.capsuleMaxWidth)
        #expect(views.allSatisfy { abs($0.alphaValue - 0.4) < 0.01 })

        // Landed, it goes on from there over the whole switch.
        bar.peekPage(url: site, share: 0.995)
        bar.addressFadeLength = 0.3
        bar.showsAddress = true
        bar.addressFadeLength = nil
        bar.showPage(url: site, notSecure: false, change: (from: 0.995, duration: 0.1, timing: Tokens.Motion.drawer))
        #expect(!pill.isHidden && pill.frame.width == TopBarView.capsuleMaxWidth)
        for view in views {
            let fade = try #require(view.layer?.animation(forKey: "address.fade") as? CABasicAnimation)
            #expect(view.alphaValue == 1 && fade.duration == 0.3)
            #expect(try abs(#require(fade.fromValue as? Float) - 0.995) < 0.01)
        }

        // Another empty page, or a new tab's, has none to bring.
        bar.showsAddress = false
        bar.showPage(url: nil, notSecure: false)
        bar.peekPage(url: nil, share: 0.5)
        #expect(bar.addressComing == 0 && views.allSatisfy { $0.alphaValue == 0 })

        // Called off, it goes again.
        bar.peekPage(url: site, share: 0.5)
        #expect(bar.addressComing == 0.5)
        bar.peekPage(url: nil, share: 0)
        #expect(bar.addressComing == 0 && views.allSatisfy { $0.alphaValue == 0 })
    }

    /// The address coming in with a swipe from an empty page is in the ink that reads on the page coming, not the empty
    /// page's, which on a white page left it white on white until the switch landed; called off, it's the empty page's again.
    @Test func fromAnEmptyPageTheInkIsThePagesThatComes() {
        withBorderless(false) {
            let root = BrowserRootView(sidebar: SidebarView())
            root.frame = window
            root.showsTopBar = true
            root.card.onBarColorChange = { [weak root] fade in root?.paintTopBar(root?.card.barColor, inkFade: fade) }
            root.isEmpty = true
            for (empty, page, before, after) in [(NSColor.black, NSColor.white, NSAppearance.Name.darkAqua, NSAppearance.Name.aqua),
                                                 (.white, .black, .aqua, .darkAqua)] {
                root.emptyBackdrop.show(ground: empty, picture: nil, animated: false)
                root.emptyBackdrop.alphaValue = 1
                root.needsLayout = true
                root.layoutSubtreeIfNeeded()
                #expect(root.topBar.appearance?.name == before)

                func swipe(_ share: CGFloat) {
                    root.card.peekSpace(direction: 1, share: share, picture: nil, ground: page)
                    root.paintTopBar(root.card.barColor)
                }
                swipe(0.02)
                #expect(root.topBar.appearance?.name == before)
                swipe(0.6)
                #expect(root.topBar.appearance?.name == after)
                // Laid out meanwhile, it stays so.
                root.needsLayout = true
                root.layoutSubtreeIfNeeded()
                #expect(root.topBar.appearance?.name == after)
                root.card.endPeek(animated: false)
                #expect(root.topBar.appearance?.name == before)

                // One page each side, the chat beside it on one only: the same.
                root.peekPanes(toward: UUID(), pages: [(picture: nil, ground: page, bar: nil)], shape: nil, share: 0.6)
                root.paintTopBar(root.card.barColor)
                #expect(root.topBar.appearance?.name == after)
                root.endPanesPeek()
                root.paintTopBar(root.card.barColor)
                #expect(root.topBar.appearance?.name == before)
            }
        }
    }

    /// A switch between spaces where what ends the bar is otherwise (the chat open beside the page on one side only,
    /// other extensions pinned): it goes off where it was, as its picture, and comes in where it lands, as the pages
    /// do; a swipe has it going off as far as the fingers have come, and back if it's called off.
    @Test func whatEndsTheBarGoesWithTheSwitch() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 200), styleMask: [.titled], backing: .buffered, defer: true)
        let topBar = TopBarView(frame: NSRect(x: 0, y: 0, width: 1200, height: TopBarView.height))
        window.contentView?.addSubview(topBar)
        let tools = Tools()
        topBar.accessory = tools
        topBar.layoutSubtreeIfNeeded()
        let was = tools.frame
        try #require(was.width > 0)
        func pictures() -> [NSView] { topBar.subviews.filter { $0 is NSImageView && $0.frame == was } }

        // A switch with no swipe: its picture where it was, the tools out of sight until they're the next page's, then
        // coming in, wherever they land.
        topBar.crossfadeTrailingWithSwitch(length: 0.3)
        #expect(pictures().count == 1)
        #expect(tools.layer?.opacity == 0)
        topBar.trailingComesWithSwitch()
        #expect(tools.layer?.opacity == 1)
        #expect(tools.layer?.animation(forKey: "switch.fade") != nil)
        topBar.setFrameSize(NSSize(width: 800, height: TopBarView.height))
        topBar.layoutSubtreeIfNeeded()
        #expect(tools.frame.minX < was.minX)

        // Mid-swipe it goes off with the page; called off, it comes back.
        topBar.peekTrailing(opacity: 0.4)
        #expect(tools.layer?.opacity == 0.4)
        topBar.peekTrailing(opacity: nil)
        #expect(tools.layer?.opacity == 1)
        #expect(topBar.trailingPeek == nil)

        // Landed after a swipe that had taken it all the way off: nothing left of it to fade, it only comes in.
        let before = topBar.subviews.count
        topBar.peekTrailing(opacity: 0)
        topBar.crossfadeTrailingWithSwitch(length: 0.3)
        #expect(topBar.subviews.count == before)
        topBar.trailingComesWithSwitch()
        #expect(tools.layer?.opacity == 1)
        #expect(tools.layer?.animation(forKey: "switch.fade") != nil)

        // Hidden as it is otherwise (the address's buttons over the spanning address, until the pointer's on it), it
        // stays hidden through a swipe and a landing: never shown by the switch.
        tools.alphaValue = 0
        topBar.peekTrailing(opacity: 0.6)
        #expect(tools.layer?.opacity == 0)
        topBar.crossfadeTrailingWithSwitch(length: 0.3)
        topBar.trailingComesWithSwitch()
        #expect(tools.layer?.opacity == 0)
        #expect(tools.alphaValue == 0)
    }

    @Test func thePagesColorTakesTheNeutralFills() {
        let topBar = TopBarView()
        let back = SidebarView.chromeButton("chevron.left", toolTip: "")
        let address = AddressView()
        topBar.hold(buttons: [back], address: address)
        topBar.pageColor = .white
        #expect(back.isOnPage && address.isOnPage && topBar.sidebarButton.isOnPage)
        topBar.pageColor = nil
        #expect(!back.isOnPage && !address.isOnPage)
        // Light or dark controls, whichever contrasts more: a mid gray keeps dark ones.
        #expect(PageBar.isDark(.black) && !PageBar.isDark(.white))
        #expect(PageBar.isDark(NSColor(srgbRed: 0.05, green: 0.07, blue: 0.09, alpha: 1)))
        #expect(PageBar.isDark(NSColor(srgbRed: 0.18, green: 0.44, blue: 0.31, alpha: 1)))
        #expect(!PageBar.isDark(NSColor(srgbRed: 0.54, green: 0.56, blue: 0.6, alpha: 1)))
    }

    @Test func underThePagesColorTheCardReachesUpUnderTheBar() {
        withBorderless(true) {
            let sidebar = SidebarView()
            let root = BrowserRootView(sidebar: sidebar)
            root.frame = window
            sidebar.holdsAddress = false
            root.topBar.hold(buttons: sidebar.addressButtons, address: sidebar.address)
            root.showsTopBar = true
            root.layoutSubtreeIfNeeded()
            let page = root.cardFrame
            #expect(root.card.frame == page && root.card.band == 0)

            root.paintTopBar(.black)
            root.layoutSubtreeIfNeeded()
            // One card: its top is the bar's, in the page's color, and the page itself stays where it was.
            #expect(root.card.frame.minY == root.topBar.frame.minY && root.card.frame.maxY == page.maxY)
            #expect(root.card.frame.minX == page.minX && root.card.frame.width == page.width)
            #expect(root.card.band == page.minY - root.topBar.frame.minY)
            #expect(root.topBar.pageColor == .black)
            #expect(root.cardFrame == page && root.card.pageFrame == page)

            // Two panes have two colors: the plain bar.
            root.splitRatio = 0.5
            root.layoutSubtreeIfNeeded()
            #expect(root.card.band == 0 && root.topBar.pageColor == nil)
            root.splitRatio = nil
            root.layoutSubtreeIfNeeded()
            #expect(root.card.band > 0)

            // No color, or the setting off: as before.
            root.paintTopBar(nil)
            root.layoutSubtreeIfNeeded()
            #expect(root.card.frame == page && root.card.band == 0)
            root.paintTopBar(.white)
            root.showsTopBar = false
            root.layoutSubtreeIfNeeded()
            #expect(root.card.band == 0 && root.topBar.pageColor == nil)
        }
    }

    @Test func framedTheEmptyPageIsOneCardWithTheBar() {
        withBorderless(false) {
            let sidebar = SidebarView()
            let root = BrowserRootView(sidebar: sidebar)
            root.frame = window
            sidebar.holdsAddress = false
            root.topBar.hold(buttons: sidebar.addressButtons, address: sidebar.address)
            root.showsTopBar = true
            root.showEmptyPage(of: SpaceInfo(name: "S", color: .sky), isPrivate: false, animated: false)
            root.isEmpty = true
            root.paintTopBar(.black)
            root.layoutSubtreeIfNeeded()
            let page = root.cardFrame
            #expect(root.topBar.pageColor == root.emptyBackdrop.ground)
            #expect(root.card.frame.minY == root.topBar.frame.minY && root.card.frame.maxY == page.maxY)
            #expect(root.card.band == page.minY - root.topBar.frame.minY && root.card.band > 0)

            root.isEmpty = false
            root.layoutSubtreeIfNeeded()
            #expect(root.topBar.pageColor == .black)
        }
    }

    @Test func borderlessTheEmptyPageLeavesTheBarPlain() {
        withBorderless(true) {
            let sidebar = SidebarView()
            let root = BrowserRootView(sidebar: sidebar)
            root.frame = window
            sidebar.holdsAddress = false
            root.topBar.hold(buttons: sidebar.addressButtons, address: sidebar.address)
            root.showsTopBar = true
            root.isEmpty = true
            root.paintTopBar(.black)
            root.layoutSubtreeIfNeeded()
            #expect(root.topBar.pageColor == nil && root.card.band == 0)
        }
    }

    @Test func offTheLayoutIsUnchanged() {
        #expect(BrowserRootView.pageArea(in: window, sidebarVisible: true, sidebarWidth: 240, edgeToEdge: false, borderless: true, topBar: false)
                == NSRect(x: 240, y: 0, width: 1040, height: 800))
        #expect(BrowserRootView.pageArea(in: window, sidebarVisible: true, sidebarWidth: 240, edgeToEdge: false, borderless: false, topBar: false)
                == NSRect(x: 240, y: inset, width: 1040 - inset, height: 800 - inset * 2))
        #expect(BrowserRootView.pageArea(in: window, sidebarVisible: false, sidebarWidth: 240, edgeToEdge: true, borderless: true, topBar: false) == window)
    }

    @Test func pageStartsUnderTheBar() {
        // Borderless beside the sidebar: flush under the bar, to the window's other edges.
        #expect(BrowserRootView.pageArea(in: window, sidebarVisible: true, sidebarWidth: 240, edgeToEdge: false, borderless: true, topBar: true)
                == NSRect(x: 240, y: bar, width: 1040, height: 800 - bar))
        // Framed: the bar stands in for the gap above; the sides and bottom keep theirs.
        #expect(BrowserRootView.pageArea(in: window, sidebarVisible: true, sidebarWidth: 240, edgeToEdge: false, borderless: false, topBar: true)
                == NSRect(x: 240, y: bar, width: 1040 - inset, height: 800 - bar - inset))
        #expect(BrowserRootView.pageArea(in: window, sidebarVisible: false, sidebarWidth: 240, edgeToEdge: false, borderless: false, topBar: true)
                == NSRect(x: inset, y: bar, width: 1280 - inset * 2, height: 800 - bar - inset))
        // Edge to edge: everything under the bar.
        #expect(BrowserRootView.pageArea(in: window, sidebarVisible: false, sidebarWidth: 240, edgeToEdge: true, borderless: true, topBar: true)
                == NSRect(x: 0, y: bar, width: 1280, height: 800 - bar))
    }

    @Test func theAddressMovesBetweenTheSidebarAndTheBar() {
        withBorderless(true) {
            let sidebar = SidebarView()
            let root = BrowserRootView(sidebar: sidebar)
            root.frame = window
            root.layoutSubtreeIfNeeded()
            #expect(sidebar.address.superview === sidebar)

            sidebar.holdsAddress = false
            root.topBar.hold(buttons: sidebar.addressButtons, address: sidebar.address)
            root.showsTopBar = true
            root.layoutSubtreeIfNeeded()
            #expect(sidebar.address.superview === root.topBar)
            #expect(sidebar.addressButtons.allSatisfy { $0.superview === root.topBar })
            #expect(!root.topBar.isHidden)
            #expect(root.topBar.frame.minX == root.sidebarWidth)
            #expect(root.card.frame.minY == root.topBar.frame.maxY)
            // The favorites start where the page does: as far under the top row as the page.
            #expect(sidebar.favorites.frame.minY == root.card.frame.minY)
            // The back button starts and the address's buttons end the same inset in from the page's edges; the site sits
            // over the page's middle between them.
            let address = sidebar.address.convert(sidebar.address.bounds, to: root)
            let field = root.topBar.pill.convert(root.topBar.pill.bounds, to: root)
            let back = sidebar.backButton.convert(sidebar.backButton.bounds, to: root)
            // Kavoom's ⋯ is last, after the address's buttons.
            let menu = root.topBar.menuButton.convert(root.topBar.menuButton.bounds, to: root)
            #expect(back.minX - root.cardFrame.minX == root.cardFrame.maxX - menu.maxX)
            #expect(menu.maxX == root.bounds.maxX - max(Tokens.Sidebar.edge, root.bounds.maxX - root.cardFrame.maxX))
            // No site yet (a new tab, whose page has its own field): no field in the bar, the address's buttons at its
            // end before ⋯.
            #expect(root.topBar.pill.isHidden)
            #expect(address.maxX == menu.minX - TopBarView.menuGap)
            #expect(field.minX > back.maxX && field.maxX < address.minX)
            // All of the top row on one line, the bar's middle: the sidebar's toggle (and the lights) too.
            let line = root.topBar.frame.minY + Tokens.Sidebar.lightsCenter
            let toggle = sidebar.sidebarButton.convert(sidebar.sidebarButton.bounds, to: root)
            #expect(back.midY == line && address.midY == line && toggle.midY == line)
            #expect(sidebar.trafficLightCenterY == line)

            sidebar.holdsAddress = true
            root.showsTopBar = false
            root.layoutSubtreeIfNeeded()
            #expect(sidebar.address.superview === sidebar)
            #expect(sidebar.addressButtons.allSatisfy { $0.superview === sidebar })
            #expect(root.topBar.isHidden)
            #expect(sidebar.address.frame.minY == Tokens.Sidebar.addressTop)
        }
    }

    // MARK: Split view (#97)

    @Test func inSplitViewEachPanesStripIsTheBarOverItsPane() throws {
        let lights: CGFloat = 52
        let panes: [ClosedRange<CGFloat>] = [0...639, 640...1280]
        let strips = TopBarView.stripFrames(panes: panes, sidebarButton: true, trafficLightsWidth: lights,
                                            leadingInset: 0, inset: Tokens.Sidebar.edge)
        #expect(strips.count == 2)
        // The bar's height, on the lights' line.
        for strip in strips { #expect(strip.frame.minY == 0 && strip.frame.height == bar && strip.frame.midY == Tokens.Sidebar.lightsCenter) }
        // The first starts after the lights and the sidebar's toggle, where the bar's own back button would be.
        let own = TopBarView.frames(width: 1280, buttons: 3, sidebarButton: true, trafficLightsWidth: lights, trailingInset: Tokens.Sidebar.edge)
        let toggle = try #require(own.sidebarButton)
        #expect(strips[0].frame.minX == toggle.maxX && strips[0].frame.minX == own.buttons[0].minX)
        #expect(strips[0].frame.maxX == 639 - Tokens.Sidebar.edge)
        // The second keeps the inset from its pane's edges, the window's edge included.
        #expect(strips[1].frame.minX == 640 + Tokens.Sidebar.edge && strips[1].frame.maxX == 1280 - Tokens.Sidebar.edge)
        // With the sidebar shown there's nothing at the row's leading end: the first starts at its pane, framed.
        let framed = TopBarView.stripFrames(panes: [0...500, 508...1032], trafficLightsWidth: 0, leadingInset: 0, inset: 0)
        #expect(framed[0].frame.minX == 0 && framed[1].frame.minX == 508 && framed[1].frame.maxX == 1032)
        // Strips that keep their buttons in from their ends (over their cards): the first one's back button is still
        // where the bar's own would be, right after the toggle; the others keep only the inset from their panes.
        let edge = Tokens.Sidebar.edge
        let kept = TopBarView.stripFrames(panes: panes, sidebarButton: true, trafficLightsWidth: lights, leadingInset: 0,
                                          inset: Tokens.Sidebar.edge, edge: edge)
        #expect(kept[0].frame.minX + edge == toggle.maxX && kept[1].frame.minX == 640 + Tokens.Sidebar.edge)
    }

    private func splitRoot(vertical: Bool = false) -> (BrowserRootView, SidebarView) {
        let sidebar = SidebarView()
        let root = BrowserRootView(sidebar: sidebar)
        root.frame = window
        sidebar.holdsAddress = false
        root.topBar.hold(buttons: sidebar.addressButtons, address: sidebar.address)
        root.showsTopBar = true
        root.splitRatio = 0.5
        root.splitVertical = vertical
        root.card.showsHeader = true
        root.secondCard.showsHeader = true
        root.layoutSubtreeIfNeeded()
        return (root, sidebar)
    }

    @Test func inSplitViewThePanesStripsTakeTheBarsRow() {
        withBorderless(true) {
            let (root, sidebar) = splitRoot()
            let panes = root.paneFrames
            #expect(root.stripsInBar)
            // The bar's own back, forward, reload and address step aside: one set of controls per page.
            #expect(sidebar.addressButtons.allSatisfy(\.isHidden) && sidebar.address.isHidden)
            for (card, pane) in [(root.card, panes.left), (root.secondCard, panes.right!)] {
                let strip = card.header
                #expect(strip.superview === root.topBar && strip.isInBar && !strip.isHidden)
                let frame = strip.convert(strip.bounds, to: root)
                // In the bar's row, over its own pane, on the lights' line.
                #expect(frame.minY == root.topBar.frame.minY && frame.height == bar)
                #expect(frame.midY == root.topBar.frame.minY + Tokens.Sidebar.lightsCenter)
                #expect(frame.minX >= pane.minX && frame.maxX <= pane.maxX)
                // The page starts right under the bar, with no strip of its own: the row the bar gave up.
                #expect(card.frame.minY == root.topBar.frame.maxY && card.pageFrame.minY == root.topBar.frame.maxY)
            }
            // A click on a strip picks its pane.
            #expect(root.paneTargets.left.minY == root.topBar.frame.minY && root.paneTargets.right?.minY == root.topBar.frame.minY)
        }
    }

    /// Kavoom's ⋯ stays at the bar's end over the panes: the button that closes the last one's page is before it, not
    /// under it, side by side and stacked, framed or not, the sidebar on either side.
    @Test(arguments: [false, true], [false, true]) func theLastPanesCloseButtonKeepsClearOfTheMenu(vertical: Bool, borderless: Bool) {
        withBorderless(borderless) {
            for onRight in [false, true] {
                let (root, _) = splitRoot(vertical: vertical)
                root.topBar.sidebarOnRight = onRight
                root.topBar.showsSidebarButton = onRight
                root.topBar.layoutSubtreeIfNeeded()
                let menu = root.topBar.menuButton, last = vertical ? root.card.header : root.secondCard.header
                last.layoutSubtreeIfNeeded()
                let close = last.closeTab.convert(last.closeTab.bounds, to: root.topBar)
                #expect(!menu.isHidden && !last.closeTab.isHidden && last.superview === root.topBar)
                #expect(menu.frame.minX - close.maxX == Tokens.Space.x2 && last.frame.maxX <= menu.frame.minX)
            }
        }
    }

    /// The card's edge is reckoned with only where it's drawn: framed, not where the page meets the window's edges.
    @Test(arguments: [false, true], [false, true]) func theFieldKeepsToTheEdgeThatIsSeen(borderless: Bool, sidebarVisible: Bool) {
        withBorderless(borderless) {
            let sidebar = SidebarView(), root = BrowserRootView(sidebar: sidebar)
            root.frame = window
            sidebar.holdsAddress = false
            root.topBar.hold(buttons: sidebar.addressButtons, address: sidebar.address)
            root.showsTopBar = true
            root.paintTopBar(.white)
            root.topBar.showPage(url: URL(string: "https://fontsinuse.com"), notSecure: false)
            root.setSidebarVisible(sidebarVisible, animated: false)
            root.layoutSubtreeIfNeeded()
            let bar = root.topBar, field = bar.pill.frame, edge = borderless ? 0 : Tokens.Metric.hairline
            #expect(bar.pageColor != nil && !bar.pill.isHidden && bar.cardEdge == edge)
            #expect(field.minY - edge == bar.bounds.height - 1 / bar.pixelScale - field.maxY)
        }
    }

    /// ⋯ reads on the page of the card it lies on, not on the window's frame.
    @Test func inASplitTheMenusInkIsItsCards() {
        let (root, _) = splitRoot()
        let menu = root.topBar.menuButton
        root.topBar.menuGround = .white
        #expect(menu.appearance?.name == .aqua && menu.isOnPage)
        root.topBar.menuGround = .black
        #expect(menu.appearance?.name == .darkAqua && menu.isOnPage)
        root.topBar.menuGround = nil
        #expect(menu.appearance == nil)
    }

    @Test func aZoomedPaneTakesItsStripWithIt() {
        let (root, _) = splitRoot()
        root.setZoomedPane(0, animated: false)
        root.layoutSubtreeIfNeeded()
        // Enlarged over the rest, its strip is on its card, at its top, not left behind in the bar.
        let strip = root.card.header
        #expect(strip.isDescendant(of: root.card) && !strip.isHidden && !strip.isInBar)
        #expect(root.card.frame == root.zoomFrame)
        // The other pane's strip stays up in the bar.
        #expect(root.secondCard.header.superview === root.topBar && root.stripsInBar)
        // Back in its place, its strip goes up again.
        root.setZoomedPane(nil, animated: false)
        root.layoutSubtreeIfNeeded()
        #expect(root.card.header.superview === root.topBar && root.card.header.isInBar)
    }

    @Test func stackedOnlyTheTopPanesStripGoesUp() {
        let (root, sidebar) = splitRoot(vertical: true)
        #expect(root.card.header.superview === root.topBar)
        // The bottom pane has no row above it: it keeps its strip on its card.
        #expect(root.secondCard.header.superview !== root.topBar && root.secondCard.header.isDescendant(of: root.secondCard))
        #expect(!root.secondCard.header.isHidden && !root.secondCard.header.isInBar)
        #expect(sidebar.address.isHidden)
        #expect(root.paneTargets.right == root.paneFrames.right)
    }

    /// Stacked, the bottom pane's strip on its card is the bar's size, as the top one's up in the bar is: one height,
    /// one field, one size of button. Without the bar, it's a pane's again.
    @Test func stackedTheBottomStripIsTheBarsSize() {
        let (root, _) = splitRoot(vertical: true)
        root.layoutSubtreeIfNeeded()
        let bottom = root.secondCard.header, top = root.card.header
        #expect(bottom.frame.height == TopBarView.height && bottom.frame.height == top.frame.height)
        #expect(bottom.address.frame.height == top.address.frame.height)
        #expect(bottom.back.frame.size == top.back.frame.size)
        root.showsTopBar = false
        root.layoutSubtreeIfNeeded()
        #expect(root.secondCard.header.frame.height == PaneHeaderView.height)
    }

    @Test func stackedTheZoomedTopPaneLeavesTheBarsControlsAside() {
        let (root, sidebar) = splitRoot(vertical: true)
        root.setZoomedPane(0, animated: false)
        root.layoutSubtreeIfNeeded()
        // The top pane took the only strip in the bar with it; the bar's own controls stay out all the same.
        #expect(root.card.header.isDescendant(of: root.card) && !root.card.header.isInBar)
        #expect(sidebar.addressButtons.allSatisfy(\.isHidden) && sidebar.address.isHidden)
        #expect(root.stripsInBar)
        root.setZoomedPane(nil, animated: false)
        root.layoutSubtreeIfNeeded()
        #expect(root.card.header.superview === root.topBar && sidebar.address.isHidden)
    }

    @Test func outOfSplitOrWithTheBarOffTheStripsGoBack() {
        var (root, sidebar) = splitRoot()
        root.splitRatio = nil
        root.card.showsHeader = false
        root.secondCard.showsHeader = false
        root.layoutSubtreeIfNeeded()
        #expect(!root.stripsInBar)
        #expect(root.card.header.isDescendant(of: root.card) && root.card.header.isHidden && !root.card.header.isInBar)
        #expect(sidebar.addressButtons.allSatisfy { !$0.isHidden && $0.alphaValue == 1 } && !sidebar.address.isHidden)
        #expect(root.card.header.alphaValue == 1)

        // The setting turned off while split: the strips go back on their cards, and the sidebar's controls show again.
        (root, sidebar) = splitRoot()
        sidebar.holdsAddress = true
        root.showsTopBar = false
        root.layoutSubtreeIfNeeded()
        for card in [root.card, root.secondCard] {
            #expect(card.header.isDescendant(of: card) && !card.header.isHidden && !card.header.isInBar)
            #expect(card.header.frame.height == PaneHeaderView.height)
        }
        #expect(sidebar.address.superview === sidebar && !sidebar.address.isHidden)
        #expect(sidebar.addressButtons.allSatisfy { !$0.isHidden })
        // And on again.
        sidebar.holdsAddress = false
        root.topBar.hold(buttons: sidebar.addressButtons, address: sidebar.address)
        root.showsTopBar = true
        root.layoutSubtreeIfNeeded()
        #expect(root.card.header.superview === root.topBar && sidebar.address.isHidden)
    }

    @Test func theStripOfThePaneYoureNotInDimsInTheBarToo() {
        let (root, _) = splitRoot()
        root.secondCard.isUnfocusedPane = true
        #expect(root.secondCard.header.alphaValue == Tokens.Color.unfocusedPaneAlpha && root.card.header.alphaValue == 1)
    }

    @Test func withTheSidebarHiddenTheFirstStripStartsAfterTheLightsAndToggle() {
        withBorderless(true) {
            let (root, _) = splitRoot()
            root.setSidebarVisible(false, animated: false)
            root.topBar.trafficLightsWidth = 52
            root.topBar.showsSidebarButton = true
            root.layoutSubtreeIfNeeded()
            let strip = root.card.header.convert(root.card.header.bounds, to: root)
            let toggle = root.topBar.sidebarButton.convert(root.topBar.sidebarButton.bounds, to: root)
            #expect(strip.minX == toggle.maxX && toggle.minX > Tokens.Sidebar.lightsX + 52)
            #expect(root.card.frame.minX == 0 && root.card.frame.minY == root.topBar.frame.maxY)
        }
    }

    /// Runs `body` with Borderless page set to `borderless` for this process only (the arguments domain, never saved),
    /// then as it was.
    private func withBorderless(_ borderless: Bool, _ body: () -> Void) {
        let defaults = UserDefaults.standard
        let before = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        var arguments = before
        arguments["borderlessPage"] = borderless
        defaults.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(before, forName: UserDefaults.argumentDomain) }
        body()
    }

    /// Framed, each pane whose strip is up in the bar is one card with it: the card reaches up to the bar's top, its
    /// page starts under the bar, and the gap between the panes stays open up to the window's top.
    @Test func framedEachPaneInTheBarIsOneCardWithItsStrip() {
        withBorderless(false) {
            let (root, _) = splitRoot()
            let barTop = root.topBarFrame.minY
            #expect(barTop == inset)
            let panes = root.tileFrames
            for (card, pane) in zip([root.card, root.secondCard], panes) {
                #expect(card.frame == NSRect(x: pane.minX, y: barTop, width: pane.width, height: pane.maxY - barTop))
                #expect(card.pageFrame == pane && card.band == pane.minY - barTop)
                #expect(card.header.isInBar && card.header.isOnCard)
            }
            #expect(root.secondCard.frame.minX - root.card.frame.maxX == root.paneGap)
            // The bar has no color of its own across the gap.
            #expect(root.topBar.pageColor == nil)
            // The sidebar's toggle lies on the first pane's card: its ink reads on that card's ground, as on a single
            // page's, and it keeps as far in from the card's edge.
            #expect(root.topBar.toggleGround == (root.card.barColor ?? Tokens.Color.cardBackground))
            #expect(root.topBar.leadingInset == root.card.frame.minX - root.topBar.frame.minX + Tokens.Sidebar.edge)
        }
        withBorderless(true) {
            // Edge to edge the panes meet the bar in a line: the toggle is on the bar.
            #expect(splitRoot().0.topBar.toggleGround == nil)
        }
    }

    /// The toggle's ink follows the card it lies on in split view, light on a dark page, dark on a light one.
    @Test func theTogglesInkReadsOnTheCardUnderIt() {
        let bar = TopBarView(frame: NSRect(x: 0, y: 0, width: 1000, height: TopBarView.height))
        #expect(bar.sidebarButton.appearance == nil && !bar.sidebarButton.isOnPage)
        bar.toggleGround = NSColor(srgbRed: 0.05, green: 0.07, blue: 0.09, alpha: 1)
        #expect(bar.sidebarButton.appearance?.name == .darkAqua && bar.sidebarButton.isOnPage)
        bar.toggleGround = .white
        #expect(bar.sidebarButton.appearance?.name == .aqua)
        bar.toggleGround = nil
        #expect(bar.sidebarButton.appearance == nil && !bar.sidebarButton.isOnPage)
    }

    @Test func framedStackedOnlyTheTopPaneJoinsTheBar() {
        withBorderless(false) {
            let (root, _) = splitRoot(vertical: true)
            let panes = root.tileFrames
            #expect(root.card.frame.minY == root.topBarFrame.minY && root.card.pageFrame == panes[0])
            #expect(root.secondCard.frame == panes[1] && root.secondCard.band == 0)
            #expect(!root.secondCard.header.isOnCard)
        }
    }

    @Test func framedTheTopRowOfFourJoinsTheBar() {
        withBorderless(false) {
            let (root, _) = splitRoot()
            root.thirdCard.showsHeader = true
            root.fourthCard.showsHeader = true
            root.setTiles(TileShape(regions: [.topLeft, .topRight, .bottomLeft, .bottomRight]), animated: false)
            root.layoutSubtreeIfNeeded()
            let panes = root.tileFrames, barTop = root.topBarFrame.minY
            for i in 0..<2 { #expect(root.paneCards[i].frame.minY == barTop && root.paneCards[i].pageFrame == panes[i]) }
            for i in 2..<4 { #expect(root.paneCards[i].frame == panes[i] && root.paneCards[i].band == 0) }
        }
    }

    @Test func framedAZoomedPaneLeavesTheBarAndComesBack() {
        withBorderless(false) {
            let (root, _) = splitRoot()
            root.setZoomedPane(1, animated: false)
            root.layoutSubtreeIfNeeded()
            #expect(root.secondCard.frame == root.zoomFrame && root.secondCard.band == 0)
            #expect(root.card.frame.minY == root.topBarFrame.minY)
            root.setZoomedPane(nil, animated: false)
            root.layoutSubtreeIfNeeded()
            #expect(root.secondCard.frame.minY == root.topBarFrame.minY && root.secondCard.pageFrame == root.tileFrames[1])
        }
    }

    @Test func framedTheSidebarHiddenOrOnTheRightKeepsThePanesJoined() {
        withBorderless(false) {
            let (root, _) = splitRoot()
            for (visible, onRight) in [(false, false), (true, true), (false, true)] {
                root.setSidebarVisible(visible, animated: false)
                root.setSidebarOnRight(onRight, animated: false)
                root.layoutSubtreeIfNeeded()
                for (card, pane) in zip([root.card, root.secondCard], root.tileFrames) {
                    #expect(card.frame.minY == root.topBarFrame.minY && card.pageFrame == pane, "visible \(visible), right \(onRight)")
                }
            }
        }
    }

    /// Borderless, the panes meet the bar in a straight line as ever, and the strips keep the bar's ink.
    @Test func borderlessThePanesStartUnderTheBar() {
        withBorderless(true) {
            let (root, _) = splitRoot()
            for (card, pane) in zip([root.card, root.secondCard], root.tileFrames) {
                #expect(card.frame == pane && card.band == 0 && !card.header.isOnCard)
            }
        }
    }
}
