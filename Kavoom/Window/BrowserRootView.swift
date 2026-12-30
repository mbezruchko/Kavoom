import os
import AppKit
import WebKit

/// Holds the sidebar. Docked it is invisible chrome; floating it becomes a card of frosted glass with its own shadow:
/// the page under it showing through blurred, the space's color over it (`ClearGlass`), so it stays that space's.
final class SidebarContainer: NSView {
    let sidebar: SidebarView
    var isFloating = false { didSet { refresh() } }
    var tint: NSColor = SpaceColor.sky.background { didSet { refresh() } }
    /// Floating, it carries the window's look with it: the gradient (the same slice of it the window shows there)
    /// and the grain, so sliding it out never strips them.
    var gradient: (end: NSColor, angle: Double)? { didSet { refresh() } }
    var grain: Double = 0 { didSet { refresh() } }
    /// The window's own glass, while its space is see-through: floating, the sidebar is the same glass over the page,
    /// so it's the same color slid out as docked. Nil: a solid space, the page blurred under its color.
    var windowGlass: WindowGlass? { didSet { if windowGlass != oldValue { refresh() } } }
    /// The space's See-through: floating, how much of the page shows through. None: the space's solid color.
    var seeThrough: Double = 0 { didSet { if seeThrough != oldValue { refresh() } } }
    /// The space's Tint: how much of its color the glass takes, and the hue it goes toward (`GlassTint`).
    var glassTint: Double? { didSet { if glassTint != oldValue { refresh() } } }
    var tintHue: Double? { didSet { if tintHue != oldValue { refresh() } } }
    private let gradientLayer = CAGradientLayer()
    private let grainLayer = CALayer()
    /// Floating, the page under it is frosted, so it shows as soft color and never reads through the sidebar's own
    /// rows. Always the frosting, never Liquid Glass: its clear kind over the page, recomposing the page under it on
    /// every frame, cost the sidebar its smoothness (the floating panels keep it, `FloatingPanelView`).
    private let frost = NSVisualEffectView()
    #if DEBUG
    /// The frosted glass hidden, to time what it costs (`frost off`).
    var debugFrostHidden = false { didSet { refresh() } }
    #endif
    /// Reduce Transparency, or Low Power Mode on a Mac with Liquid Glass: floating it's the space's solid color, as
    /// before glass. On battery alone it stays glass: it's there only while the sidebar is out.
    private var isGlass: Bool {
        isFloating && seeThrough > 0.005 && !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
            && !(SpaceInfo.hasClearGlass && ProcessInfo.processInfo.isLowPowerModeEnabled)
    }

    init(sidebar: SidebarView) {
        self.sidebar = sidebar
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        frost.blendingMode = .withinWindow
        frost.material = .sidebar
        frost.state = .followsWindowActiveState
        frost.isHidden = true
        frost.wantsLayer = true
        frost.layer?.cornerCurve = .continuous
        frost.layer?.masksToBounds = true
        addSubview(frost)
        sidebar.wantsLayer = true
        sidebar.layer?.cornerCurve = .continuous
        addSubview(sidebar)
        // Behind the sidebar's own views, inside its rounded shape.
        let backdrop = CALayer()
        backdrop.masksToBounds = true
        backdrop.cornerCurve = .continuous
        // Top-down, like the window, so the gradient's slice lines up with the window around it.
        backdrop.isGeometryFlipped = true
        backdrop.addSublayer(gradientLayer)
        grainLayer.backgroundColor = MaterialImages.grain.cgColor
        backdrop.addSublayer(grainLayer)
        sidebar.layer?.insertSublayer(backdrop, at: 0)
        self.backdrop = backdrop
        // Links and files dropped on the sidebar open as tabs.
        registerForDraggedTypes([.URL, .fileURL, .string])
        dropRing.opacity = 0
        dropRing.borderWidth = 2
        dropRing.cornerCurve = .continuous
        dropRing.zPosition = 50
        layer?.addSublayer(dropRing)
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    nonisolated override var isFlipped: Bool { true }

    private var backdrop: CALayer?
    private let dropRing = CALayer()

    // MARK: What it covers

    /// Floating, the pointer crossed its edge, here in the window's terms: what's under the sidebar there lights up
    /// or goes dark (`BrowserRootView.refreshHoverUnderSidebar`). Their own tracking areas fire through the sidebar,
    /// so they never hear the pointer go under it or come out while it stays on them.
    var onPointerCrossed: ((NSPoint) -> Void)?
    private var crossingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let crossingArea { removeTrackingArea(crossingArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self)
        addTrackingArea(area)
        crossingArea = area
    }

    /// Only its own area's events: what its rows pass on goes on up as before.
    private func crosses(_ event: NSEvent) -> Bool {
        guard let crossingArea, event.trackingArea === crossingArea else { return false }
        return true
    }

    override func mouseEntered(with event: NSEvent) {
        guard crosses(event) else { super.mouseEntered(with: event); return }
        if isFloating { onPointerCrossed?(event.locationInWindow) }
    }

    override func mouseExited(with event: NSEvent) {
        guard crosses(event) else { super.mouseExited(with: event); return }
        if isFloating { onPointerCrossed?(event.locationInWindow) }
    }

    // MARK: Dropping links and files

    /// The links and files a drag from another app carries, the ones Kavoom opens: shared with the page area.
    static func droppedURLs(_ info: NSDraggingInfo) -> [URL] {
        let board = info.draggingPasteboard
        // A tab being moved inside Kavoom is its own kind of drag, handled by the list.
        if let source = info.draggingSource as? NSView, source.window?.windowController is BrowserWindowController { return [] }
        if let urls = board.readObjects(forClasses: [NSURL.self], options: nil) as? [URL], !urls.isEmpty {
            return urls.filter { ["http", "https", "file"].contains($0.scheme?.lowercased() ?? "") }
        }
        if let text = board.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
           let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host() != nil {
            return [url]
        }
        return []
    }

    private func showDropRing(_ on: Bool) { Self.showDropRing(dropRing, on, around: bounds.insetBy(dx: 4, dy: 4), in: self) }

    /// The ring that says "let go here": the same for the sidebar and the page.
    static func showDropRing(_ ring: CALayer, _ on: Bool, around frame: NSRect, in view: NSView) {
        Tokens.Motion.withoutAnimation {
            ring.frame = frame
            ring.cornerRadius = Tokens.Radius.card
            ring.borderColor = view.cgColor(Tokens.Color.accent)
        }
        // In and out from wherever it is, so it fades away too instead of vanishing.
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = ring.presentation()?.opacity ?? ring.opacity
        fade.toValue = on ? 1 : 0
        fade.duration = Tokens.Motion.selection
        fade.timingFunction = Tokens.Motion.easeOut
        Tokens.Motion.withoutAnimation { ring.opacity = on ? 1 : 0 }
        ring.isHidden = false
        ring.add(fade, forKey: "fade")
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard !Self.droppedURLs(sender).isEmpty else { return [] }
        showDropRing(true)
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { showDropRing(false) }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        showDropRing(false)
        return Self.open(Self.droppedURLs(sender), in: window)
    }

    /// Dropped links and files as tabs, the first in front and any others behind it.
    static func open(_ urls: [URL], in window: NSWindow?) -> Bool {
        guard !urls.isEmpty, let controller = window?.windowController as? BrowserWindowController else { return false }
        for (i, url) in urls.prefix(20).enumerated() {
            controller.open(url, disposition: i == 0 ? .foregroundTab : .backgroundTab, allowSwitch: false)
        }
        return true
    }

    /// The window-sized gradient, placed so this slice matches the window around it, wherever the sidebar is.
    private func placeGradient() {
        let window = superview?.bounds ?? bounds
        Tokens.Motion.withoutAnimation {
            gradientLayer.frame = CGRect(x: -frame.minX, y: -frame.minY, width: window.width, height: window.height)
        }
    }

    // Sliding out moves the sidebar without resizing it, so layout alone wouldn't follow.
    override func setFrameOrigin(_ newOrigin: NSPoint) {
        super.setFrameOrigin(newOrigin)
        placeGradient()
    }

    override func layout() {
        super.layout()
        sidebar.frame = bounds
        frost.frame = bounds
        Tokens.Motion.withoutAnimation {
            backdrop?.frame = sidebar.bounds
            backdrop?.cornerRadius = isFloating ? floatingRadius : 0
            placeGradient()
            grainLayer.frame = sidebar.bounds
            // The same fine noise as the window: drawn at the screen's resolution, not doubled up.
            let scale = self.pixelScale
            backdrop?.contentsScale = scale
            grainLayer.contentsScale = scale
        }
        // Only when its size or float changes: a new path, even the same shape, has the render server draw the
        // card-high shadow again, and a swipe over the sidebar lays it out on every step.
        let shadow = isFloating ? bounds : nil
        if shadow != shadowShape {
            shadowShape = shadow
            layer?.shadowPath = shadow.map { CGPath(roundedRect: $0, cornerWidth: Tokens.Radius.card, cornerHeight: Tokens.Radius.card, transform: nil) }
        }
    }

    /// The bounds the shadow's path was made for, nil with none.
    private var shadowShape: NSRect?

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refresh()
    }

    /// Floating, its corners follow the window's, inset by as much as it is: the window's radius less the gap, as Dia
    /// has it, never tighter than a card's.
    private var floatingRadius: CGFloat {
        max(Tokens.Radius.card, PageCardView.attachedRadius(in: window) - BrowserRootView.floatingSidebarInset)
    }

    /// The space's color as it lies over the glass: at the floating cover, see-through spaces too. Docked, a
    /// see-through space's thinner wash lies over the desktop; slid out it lies over the page, mostly darker and
    /// grayer than the desktop, and as thin there it read as a grayed version of the space.
    private func overGlass(_ color: NSColor) -> CGColor {
        guard isGlass else { return cgColor(color) }
        let color = GlassTint.tinted(color, by: glassTint, hue: tintHue)
        let solid = cgColor(color)
        // As thick as See-through leaves it and the rows need on any page (`ClearGlass`, no page named: the one the
        // rows read worst on), as on the panels' clear glass: the frosting only blurs what shows. Not the page's own
        // color: the sidebar keeps the space's color whatever page is under it, light or dark, Dark Pages on or off, a
        // different page after a switch.
        let cover = ClearGlass.cover(of: color, over: nil, ink: Tokens.Color.textPrimary,
                                     seeThrough: seeThrough, in: effectiveAppearance)
        return solid.copy(alpha: Self.floatingAlpha(of: solid.alpha, cover: cover)) ?? solid
    }

    /// How thick a color of `alpha` lies over the floating glass: the cover, however thin the space's own wash.
    static func floatingAlpha(of alpha: CGFloat, cover: CGFloat) -> CGFloat {
        alpha > 0 ? cover : 0
    }

    private func refresh() {
        Tokens.Motion.withoutAnimation {
            sidebar.layer?.cornerRadius = isFloating ? floatingRadius : 0
            // As glass the color lies once, in the backdrop: twice would thicken it.
            sidebar.layer?.backgroundColor = isFloating && !isGlass ? cgColor(tint) : nil
            frost.isHidden = !isFloating || (!isGlass && cgColor(tint).alpha > 0.99)
            #if DEBUG
            if debugFrostHidden { frost.isHidden = true }
            #endif
            frost.layer?.cornerRadius = floatingRadius
            // The grain blends inside this clipped layer, so the color sits here too, under it, as in the window.
            backdrop?.backgroundColor = isFloating ? overGlass(tint) : nil
            backdrop?.isHidden = !isFloating
            if let gradient, isFloating {
                let r = gradient.angle * .pi / 180
                let dx = cos(r) / 2, dy = sin(r) / 2
                // A gradient's points count up from the bottom even in a top-down layer: the vertical turns over.
                gradientLayer.startPoint = CGPoint(x: 0.5 - dx, y: 0.5 + dy)
                gradientLayer.endPoint = CGPoint(x: 0.5 + dx, y: 0.5 - dy)
                gradientLayer.colors = [overGlass(tint), overGlass(gradient.end)]
                gradientLayer.isHidden = false
            } else {
                gradientLayer.isHidden = true
            }
            grainLayer.opacity = Float(min(max(grain, 0), 1) * 0.18)
            sidebar.layer?.borderWidth = isFloating ? Tokens.Metric.hairline : 0
            sidebar.layer?.borderColor = cgColor(Tokens.Color.panelEdge)
            layer?.shadowColor = cgColor(Tokens.Color.panelShadow)
            layer?.shadowOpacity = isFloating ? 1 : 0
            layer?.shadowRadius = Tokens.Shadow.panelRadius / 2
            layer?.shadowOffset = Tokens.Shadow.panelOffset(flipped: isFlipped)
        }
        needsLayout = true
    }
}

/// Invisible strip for resizing: between sidebar and page, and between split panes.
final class ResizeHandle: NSView {
    var onBegin: (() -> Void)?
    var onDrag: ((CGFloat) -> Void)?
    var onEnd: (() -> Void)?
    var onDoubleClick: (() -> Void)?
    /// The pointer came onto the strip or left it, here in the window's terms: what lies under it goes dark or lights
    /// up again (`BrowserRootView.refreshHoverUnderSidebar`), as across the slid-out sidebar's edge. Under the strip
    /// it's covered (`isCovered(at:)`): a press there takes the edge.
    var onPointerCrossed: ((NSPoint) -> Void)?
    /// Drags up and down (reporting y in window coordinates) instead of sideways. Sideways it reports x in window
    /// coordinates too.
    var isVertical = false { didSet { window?.invalidateCursorRects(for: self) } }
    private var startX: CGFloat = 0
    private var pointerArea: NSTrackingArea?
    /// Keeps the window still under the strip where it runs up through the title bar's band, as a split pane's strip
    /// does (`TitleBandGuard`): the window server would take a press there and move the window, under a cursor that
    /// says a drag resizes. The press comes to the strip (`BrowserWindow.control(at:)`).
    let windowGuard = TitleBandGuard()

    override init(frame: NSRect) {
        super.init(frame: frame)
        windowGuard.frame = bounds
        windowGuard.autoresizingMask = [.width, .height]
        addSubview(windowGuard)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// The cursor that says the edge can be dragged.
    var resizeCursor: NSCursor { isVertical ? .rowResize : .columnResize }

    /// The cursor rect alone didn't always show it, on the slid-out sidebar least of all. Whenever the window's views or
    /// tracking areas change under a still pointer (the page under the slid-out sidebar loading or playing, its tracking
    /// put aside and back as the pointer goes over what covers it, `BrowserWebView.followCover`), AppKit sends a cursor
    /// update to the view a hit test finds there. A view that doesn't take it sets the cursor of the window's cursor
    /// rects only while they're valid, and such a change has just left them to be rebuilt: it passes the update on, the
    /// window sets the arrow, and the rect sets nothing again until the pointer leaves the strip and comes back. So the
    /// strip sets its cursor itself after AppKit's way has had its go, and its own area sends it an update as the
    /// pointer comes onto it. The cursor rect stays, and goes first: while the cursor is one a rect set, a page under
    /// the strip leaves it alone (WebKit asks for that cursor before it sets the page's own).
    override func resetCursorRects() {
        addCursorRect(bounds, cursor: resizeCursor)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let pointerArea { removeTrackingArea(pointerArea) }
        let area = NSTrackingArea(rect: .zero, options: [.cursorUpdate, .mouseEnteredAndExited, .mouseMoved, .activeInActiveApp, .inVisibleRect],
                                  owner: self)
        addTrackingArea(area)
        pointerArea = area
    }

    /// AppKit's way first, so the strip's cursor rect sets the cursor whenever the window's rects are valid; then the
    /// strip's own, for when they're still to be rebuilt and that reached the window's arrow.
    override func cursorUpdate(with event: NSEvent) {
        guard holdsPointer(event) else { super.cursorUpdate(with: event); return }
        guard !BrowserWindow.isMoveChord(NSEvent.modifierFlags) else { return }
        super.cursorUpdate(with: event)
        showCursor()
    }

    /// Moves along it set the cursor again: a page under the strip may have asked for its own a moment after the
    /// pointer came off it (outside the key window, where no cursor rect holds it back).
    override func mouseMoved(with event: NSEvent) {
        if holdsPointer(event) { showCursor() }
    }

    /// Once more a moment after the pointer comes on: the page it came off answers its last move with a cursor of its
    /// own a little later, and a WebKit that doesn't look at what's under the pointer by then sets it over the strip's,
    /// where the pointer, held still, sends no move to set it back.
    override func mouseEntered(with event: NSEvent) {
        if holdsPointer(event) {
            showCursor()
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.pageCursorDelay) { [weak self] in
                guard let self, let window, holdsPointer(at: [window.mouseLocationOutsideOfEventStream]) else { return }
                showCursor()
            }
        }
        onPointerCrossed?(event.locationInWindow)
    }

    override func mouseExited(with event: NSEvent) { onPointerCrossed?(event.locationInWindow) }

    /// How long after the pointer comes onto the strip its cursor is set once more, past a page's late answer.
    static let pageCursorDelay: TimeInterval = 0.12

    /// Whether the strip is what the pointer is on, where the event has it or where it is now: not something lying over
    /// it there (a menu, a preview, the floating chat), which keeps its own cursor.
    private func holdsPointer(_ event: NSEvent) -> Bool {
        holdsPointer(at: [event.locationInWindow, window?.mouseLocationOutsideOfEventStream].compactMap { $0 })
    }

    /// Whether the strip is what a hit test finds at any of `points`, in the window's terms.
    private func holdsPointer(at points: [NSPoint]) -> Bool {
        guard let window, let content = window.contentView, let frame = content.superview, !isHiddenOrHasHiddenAncestor else { return false }
        return points.contains { content.hitTest(frame.convert($0, from: nil)) === self }
    }

    /// Not while ⌥⌘ is held: the window's open hand says a press there moves the window (`BrowserWindow.isMoveChord`).
    /// Nor once it's already showing, which may be the cursor rect's: set again by hand, it would no longer be the one
    /// a page under the strip leaves alone.
    private func showCursor() {
        guard !BrowserWindow.isMoveChord(NSEvent.modifierFlags), NSCursor.current != resizeCursor else { return }
        resizeCursor.set()
    }

    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {
        startX = event.locationInWindow.x
        onBegin?()
        if event.clickCount == 2 { onDoubleClick?() }
    }

    override func mouseDragged(with event: NSEvent) {
        onDrag?(isVertical ? event.locationInWindow.y : event.locationInWindow.x)
    }

    override func mouseUp(with event: NSEvent) { onEnd?() }
}

/// The window's content: one continuous tinted background, the sidebar, and the page card.
final class BrowserRootView: SpaceFrameView {
    /// The least a pane gets while you drag the line between two: room for its header's six buttons and some of its
    /// address, or for its header and a little page when stacked.
    static let minimumPaneWidth: CGFloat = 260
    static let minimumPaneHeight: CGFloat = 160
    let sidebarContainer: SidebarContainer
    let card = PageCardView()
    /// With no tab open, the page card stays, empty, its own color apart from the sidebar's, with the wordmark on
    /// it (#210): the window still reads as a sidebar and a page, as it does with a page open. The space's tint or
    /// picture and the wordmark are one page on the card (`EmptyPageBackdrop`), under where a page would be. Only
    /// read while empty.
    let emptyBackdrop = EmptyPageBackdrop()
    /// Under the wordmark, the command bar's field at rest, as on a new tab's page (`NewTabPageView`): the window with
    /// no tab is that page too. A click anywhere on the page opens the bar there.
    let emptyField: NewTabPageView = {
        let view = NewTabPageView()
        view.mark.isHidden = true
        view.isHidden = true
        return view
    }()
    var isEmpty = false {
        didSet {
            guard oldValue != isEmpty else { return }
            // The bar above the page takes the empty page's ground, or the page's color again.
            // And has no address to show over it: that goes with the page.
            topBar.showsAddress = !isEmpty
            refreshGlassFrame()
            needsLayout = true
            emptyBackdrop.isActive = isEmpty
            emptyField.isHidden = !isEmpty || !NewTabPageView.isOn
            // Animate in-place changes; a new or restored window shows it immediately. So does a switch between
            // spaces: as with a page, the next space's empty page is there whole from the start and the page you
            // leave goes off it, and the empty page you leave goes off the next page as a still of itself
            // (`PageCardView.emptyPageLeaves`), never this one fading on its own under the page that came.
            guard window?.isVisible == true, !card.isSwitchingSpaces else {
                Tokens.Motion.withoutAnimation {
                    emptyBackdrop.layer?.removeAnimation(forKey: "opacity")
                    emptyBackdrop.alphaValue = isEmpty ? 1 : 0
                }
                return
            }
            Tokens.Motion.animate(Tokens.Motion.change) {
                self.emptyBackdrop.animator().alphaValue = self.isEmpty ? 1 : 0
            }
        }
    }

    /// Shows `space`'s empty page tint and picture; none in a private window. Changes only on screen: one out of
    /// sight (a page shows) simply takes the space's, to be there whole if a switch brings it.
    func showEmptyPage(of space: SpaceInfo, isPrivate: Bool, animated: Bool) {
        // Use the library's copy: one being edited is a snapshot from when the editor opened.
        let kept = Library.shared.space(space.id) ?? space
        emptyBackdrop.show(ground: EmptyPage.ground(for: space, isPrivate: isPrivate),
                           picture: EmptyPage.picture(for: kept, isPrivate: isPrivate), animated: animated && isEmpty && window?.isVisible == true)
        if isEmpty { topBar.pageColor = paintsTopBar ? barColor : nil }
    }

    /// Partway through a swipe: the empty page's wash `share` of the way to `next`'s. Its picture changes on landing.
    func showEmptyPage(of space: SpaceInfo, toward next: SpaceInfo, share: CGFloat) {
        let kept = Library.shared.space(space.id) ?? space
        let ground = SpaceInfo.mix(EmptyPage.ground(for: space, isPrivate: false), EmptyPage.ground(for: next, isPrivate: false), by: share)
        emptyBackdrop.show(ground: ground, picture: EmptyPage.picture(for: kept, isPrivate: false), animated: false)
        if isEmpty { topBar.pageColor = paintsTopBar ? barColor : nil }
    }

    /// Desk view hides the pages while their picture flies into or out of a card, so the two never show at once.
    /// They stay in the window and keep drawing, so they're ready the moment they show again.
    var pagesHidden = false {
        didSet {
            guard oldValue != pagesHidden else { return }
            Tokens.Motion.withoutAnimation {
                card.alphaValue = pagesHidden ? 0 : 1
                extraCards.forEach { $0.alphaValue = pagesHidden ? 0 : 1 }
            }
            refreshGlassOcclusion()
        }
    }
    /// Settings or History, while the window shows them (`BrowserWindowController.showSettings`, `showHistory`): one
    /// card over the whole page area, whatever pages and panes are under it, and over the bar above the page too, up to
    /// its top: the bar's address and buttons are a page's, and no page shows. What's on it starts where the page would,
    /// under the bar's height of its own ground (`band`), with no line at its foot.
    let settingsCard = PageCardView()
    private var settingsCoversBar: Bool { showsTopBar }
    /// Counts the card's comings and goings, so one that ends late leaves a later one be.
    private var settingsShowing = 0
    /// Where it goes: the page area, up to the bar's top when there's a bar.
    private var settingsFrame: NSRect { showsTopBar ? Self.joined(pageAreaFrame, barTop: topBarFrame.minY) : pageAreaFrame }
    /// On its way out: the card fades where it was, what's on it laid out as it was. Laid out again meanwhile, it jumped
    /// as it went: aside, into the room the slid-out sidebar tucking away with it had taken, or up over the bar for the
    /// split of the tab that came forward (⌘T, ⌘W, a page opened from it). Only the pages' slide still carrying it moves
    /// it on (`coverLeavesWithSlide`).
    private var settingsCardLeaves = false
    /// Settings or History on the card, and staying.
    private var coverShows: Bool { !settingsCard.isHidden && !settingsCardLeaves }
    /// Going while the pages' slide carries the card on, closed as the sidebar docks from out over it (⌘S, then Esc or
    /// a page opened): its frame keeps moving with the pages, so what's on it keeps beside the sidebar's edge with the
    /// room's glide. With the room held, it rode off with the card's edge, by as much as the sidebar's width.
    private var coverLeavesWithSlide: Bool {
        settingsCardLeaves && coverRoomGlide?.tween === cardTween && cardTween?.target(of: settingsCard) != nil
    }
    private var coverContent: CoverContent? { settingsCard.cover as? CoverContent }

    /// How much of the card the sidebar slid out over it covers, at either side: what's on it is laid out in the rest.
    typealias CoverRoom = (leading: CGFloat, trailing: CGFloat)

    /// The room the card at `card` leaves the sidebar slid out over it at `sidebar`; docked or out of sight (nil), none.
    static func coverRoom(card: NSRect, sidebar: NSRect?, onRight: Bool) -> CoverRoom {
        guard let sidebar else { return (0, 0) }
        return onRight ? (0, max(0, card.maxX - sidebar.minX)) : (max(0, sidebar.maxX - card.minX), 0)
    }

    /// `share` of the way from one room to another, in whole points.
    static func coverRoom(_ from: CoverRoom, _ to: CoverRoom, at share: CGFloat) -> CoverRoom {
        (round(from.leading + (to.leading - from.leading) * share), round(from.trailing + (to.trailing - from.trailing) * share))
    }

    /// The room changing with a slide of the sidebar, from what it was to what it'll be, as far as `tween` has come: the
    /// pages' slide as the sidebar docks from out over them, or one of its own as it comes out over the card or goes
    /// back. What's on the card keeps beside the sidebar's edge the whole way; set at once, it jumped aside as the slide
    /// started and the sidebar caught up with it after.
    private(set) var coverRoomGlide: (from: CoverRoom, to: CoverRoom, tween: FrameTween)?

    /// The room as things stand, the sidebar where it's going.
    private var coverRoomAtRest: CoverRoom {
        Self.coverRoom(card: settingsFrame, sidebar: isSidebarFloatingVisible ? sidebarFrame : nil, onRight: sidebarOnRight)
    }

    /// The room now: as far as a glide has come, or at rest.
    private var coverRoomNow: CoverRoom {
        guard let glide = coverRoomGlide, glide.tween.isRunning else { return coverRoomAtRest }
        return Self.coverRoom(glide.from, glide.to, at: glide.tween.fraction)
    }

    /// What's on the card laid out in the room it has now, on each step of a glide: staying, or going on the pages' slide.
    private func placeCoverRoom() {
        guard coverShows || coverLeavesWithSlide else { return }
        coverContent?.sideInsets = coverRoomNow
    }

    /// What's on the card moves aside for the sidebar sliding out over it, or back as it goes, from `before`, in step
    /// with the sidebar's slide (`duration` on `timing`); with no slide (Reduce Motion, ⌘T), at once.
    private func glideCoverRoom(from before: CoverRoom, duration: TimeInterval, timing: CAMediaTimingFunction) {
        dropCoverRoomGlide()
        needsLayout = true
        guard duration > 0, window != nil else { return }
        let tween = FrameTween(moves: [], duration: duration, timing: timing)
        coverRoomGlide = (before, coverRoomAtRest, tween)
        tween.onStep = { [weak self] in self?.placeCoverRoom() }
        tween.start(on: self) { [weak self] in
            guard let self, self.coverRoomGlide?.tween === tween else { return }
            self.coverRoomGlide = nil
            self.needsLayout = true
        }
    }

    /// The room's glide ends; a slide of the pages it rode on goes on without it.
    private func dropCoverRoomGlide() {
        if let tween = coverRoomGlide?.tween, tween !== cardTween { tween.stop() }
        coverRoomGlide = nil
    }

    /// Shows `view` on the Settings card, or takes the card away. It changes as the page does when you switch spaces
    /// (`PageCardView.slideSpaces`), in depth, with only what's on top moving and never past its place: going in, the
    /// card's ground comes over the page as it goes and Settings settle down onto it from just above; coming out,
    /// Settings lift off and go, and the ground after them, the page coming back under it. The bar above stays. With
    /// Reduce Motion they only fade, the same way.
    ///
    /// `withSwitch`: taken away by a switch between spaces, it goes as the page you leave does (`PageCardView
    /// .leavingFade`), the card and what's on it as one, off the next space's pages, rather than what's on it first
    /// and then its ground, which left the ground alone for a moment, dark over nothing.
    ///
    /// Turned mid-way (closed as they come, asked for again as they go), the card and what's on it carry on from where
    /// they're drawn: closed before they were in, they never show in full first.
    func showSettings(_ view: NSView?, animated: Bool, withSwitch: Bool = false, completion: (@MainActor @Sendable () -> Void)? = nil) {
        settingsShowing += 1
        let showing = settingsShowing
        let entering = view != nil
        // Going, it stays as it is, the room it leaves the sidebar where it had got to (`settingsCardLeaves`); carried on
        // by the pages' slide, the room keeps gliding with it (`coverLeavesWithSlide`).
        settingsCardLeaves = !entering
        if !entering, coverRoomGlide?.tween !== cardTween { dropCoverRoomGlide() }
        // Settings taking History's place on it, or History Settings': the card is there already, and only what's on it
        // changes.
        let swapping = entering && !settingsCard.isHidden && settingsCard.cover != nil && settingsCard.cover !== view
        let content = view ?? settingsCard.cover
        let moving = [settingsCard, content].compactMap { $0 }
        // How far the card and what's on it are drawn now; what isn't on it yet isn't drawn at all.
        let cardShown = settingsCard.isHidden ? 0 : Self.drawnOpacity(settingsCard)
        let onCard = !settingsCard.isHidden && content != nil && settingsCard.cover === content
        let contentShown = onCard ? content.map(Self.drawnOpacity) ?? 0 : 0
        let contentTransform = onCard ? content.flatMap(Self.drawnTransform) : nil
        for layer in moving.compactMap(\.layer) {
            layer.removeAnimation(forKey: "settings.opacity")
            layer.removeAnimation(forKey: "settings.transform")
        }
        if let view {
            settingsCard.cover = view
            settingsCard.isHidden = false
            needsLayout = true
            layoutSubtreeIfNeeded()
        }
        settingsCard.alphaValue = 1
        let finish: @MainActor @Sendable () -> Void = { [weak self] in
            // Opened again before this one ended: the card is theirs now.
            guard let self, self.settingsShowing == showing else { return }
            for layer in moving.compactMap(\.layer) {
                layer.removeAnimation(forKey: "settings.opacity")
                layer.removeAnimation(forKey: "settings.transform")
            }
            if !entering {
                self.settingsCard.isHidden = true
                self.settingsCard.cover = nil
                self.settingsCardLeaves = false
            }
            completion?()
        }
        guard animated, window?.isVisible == true, let content else { finish(); return }
        let still = !Tokens.Motion.reduceMotion
        let curve = Tokens.Motion.spaceSwitch
        let duration = still ? curve.duration * Tokens.Motion.debugSlowdown : Tokens.Motion.crossfade
        let leaving = duration * Tokens.Motion.spaceLeaving, coming = duration * Tokens.Motion.spaceComing
        let now = CACurrentMediaTime()
        /// From `from` to `to` over `length`, `delay` in; held at `from` before and at `to` after, until `finish`.
        func animate(_ shown: NSView, _ keyPath: String, from: Any, to: Any, delay: TimeInterval, length: TimeInterval, timing: CAMediaTimingFunction) {
            guard let layer = shown.layer else { return }
            let change = CABasicAnimation(keyPath: keyPath)
            change.fromValue = from
            change.toValue = to
            change.beginTime = now + delay
            change.duration = length
            change.timingFunction = timing
            change.fillMode = .both
            change.isRemovedOnCompletion = false
            layer.add(change, forKey: "settings." + keyPath)
        }
        /// Settings at `scale` about their middle, inside their card, which cuts them to its shape.
        func scaled(_ shown: NSView, _ scale: CGFloat) -> CATransform3D {
            let middle = CGPoint(x: shown.bounds.midX, y: shown.bounds.midY)
            return CATransform3DMakeAffineTransform(CGAffineTransform(a: scale, b: 0, c: 0, d: scale,
                                                                      tx: middle.x * (1 - scale), ty: middle.y * (1 - scale)))
        }
        let near = 1 + Tokens.Motion.settingsDepth
        if !entering, withSwitch {
            let fade = still ? PageCardView.leavingFade(whole: duration) : duration
            animate(settingsCard, "opacity", from: cardShown, to: 0, delay: 0, length: fade, timing: Tokens.Motion.drawer)
            // What's on it goes with it as it's drawn, partway in as it may be.
            animate(content, "opacity", from: contentShown, to: contentShown, delay: 0, length: fade, timing: Tokens.Motion.drawer)
            if let contentTransform { animate(content, "transform", from: contentTransform, to: contentTransform, delay: 0, length: fade, timing: Tokens.Motion.drawer) }
            DispatchQueue.main.asyncAfter(deadline: .now() + fade, execute: finish)
            return
        }
        if entering {
            if !swapping { animate(settingsCard, "opacity", from: cardShown, to: 1, delay: 0, length: leaving, timing: Tokens.Motion.easeOut) }
            // Settings settle onto the card once its ground has come; asked for again as they went, they come back at once
            // from where they'd got to.
            let wait = contentShown > 0 ? 0 : coming
            let start = contentTransform ?? (contentShown > 0 ? CATransform3DIdentity : scaled(content, near))
            animate(content, "opacity", from: contentShown, to: 1, delay: wait, length: duration - coming, timing: Tokens.Motion.easeOut)
            if still { animate(content, "transform", from: start, to: CATransform3DIdentity, delay: wait, length: duration - coming, timing: curve.timing) }
        } else {
            animate(content, "opacity", from: contentShown, to: 0, delay: 0, length: leaving, timing: Tokens.Motion.easeOut)
            if still { animate(content, "transform", from: contentTransform ?? CATransform3DIdentity, to: scaled(content, near), delay: 0, length: leaving, timing: curve.timing) }
            // The ground goes after them, as much later as they'd come over it: closed before they showed, it goes at once.
            animate(settingsCard, "opacity", from: cardShown, to: 0, delay: coming * Double(contentShown), length: duration - coming, timing: Tokens.Motion.easeOut)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: finish)
    }

    /// How opaque `view` is drawn: partway through Settings' card coming or going, or as it rests.
    private static func drawnOpacity(_ view: NSView) -> CGFloat {
        if let layer = view.layer, layer.animation(forKey: "settings.opacity") != nil, let shown = layer.presentation() {
            return CGFloat(shown.opacity)
        }
        return view.alphaValue
    }

    /// How Settings are drawn on their card partway through coming or going; nil at rest, in their place.
    private static func drawnTransform(_ view: NSView) -> CATransform3D? {
        guard let layer = view.layer, layer.animation(forKey: "settings.transform") != nil else { return nil }
        return layer.presentation()?.transform
    }

    /// The second page in split view.
    let secondCard = PageCardView()
    /// A tile group's third and fourth pages (#160).
    let thirdCard = PageCardView()
    let fourthCard = PageCardView()
    /// Every pane's card, in the group's order: the first is `card`.
    var paneCards: [PageCardView] { [card, secondCard, thirdCard, fourthCard] }
    /// Docking from floating out, until the page has slid out from under it (`setSidebarVisible`).
    private var arrivesDocked = false
    /// The pages' frames moving with the sidebar as it slides; layout leaves them to it meanwhile.
    private(set) var cardTween: FrameTween?
    /// The cards beside the first, there only in split view.
    private var extraCards: [PageCardView] { [secondCard, thirdCard, fourthCard] }
    /// The strips between panes you drag to resize them: the line between the columns, and between the rows.
    private let columnHandle = ResizeHandle()
    private let rowHandle = ResizeHandle()
    /// How the panes share the page area, a split's two or a tile group's three or four; nil with one page.
    private(set) var tiles: TileShape? { didSet { if tiles != oldValue { needsLayout = true } } }
    /// Share of the page area the left (or top) pane takes; nil when not split. Set alone, it makes a split of two.
    var splitRatio: CGFloat? {
        get { tiles.map { $0.isStacked ? $0.row : $0.column } }
        set {
            guard let newValue else { tiles = nil; return }
            var shape = tiles ?? TileShape(regions: [.left, .right])
            if shape.isStacked { shape.row = newValue } else { shape.column = newValue }
            tiles = shape
        }
    }
    /// A split of two stacked; set, it turns a split of two the other way at the same share.
    var splitVertical: Bool {
        get { tiles?.isStacked ?? false }
        set {
            guard let ratio = splitRatio, tiles?.regions.count == 2, newValue != splitVertical else { return }
            tiles = TileShape.pair(ratio: ratio, vertical: newValue)
        }
    }

    /// Lays the panes out as `shape` (nil: one page). Panes that stay slide to their new places, new ones fade in
    /// beside, and ones that go stay where they are and fade while the rest grow over their place.
    func setTiles(_ shape: TileShape?, animated: Bool) {
        guard shape != tiles else { return }
        let before = tiles?.regions.count ?? 1, after = shape?.regions.count ?? 1
        let old = paneCards.map(\.frame)
        tiles = shape
        // Like the sidebar, a split moves the window's layout: it animates from the keyboard too.
        guard animated, !Tokens.Motion.reduceMotion, window != nil else { needsLayout = true; return }
        placeStrips(animated: true)
        let cards = paneCards
        let leaving = after < before ? Array(cards[after..<before]) : []
        leavingCards.formUnion(leaving.map(ObjectIdentifier.init))
        layoutSubtreeIfNeeded()
        let frames = tileFrames.indices.map { cardViewFrame(tileFrames[$0], at: $0) }
        for i in 0..<min(before, after) { cards[i].frame = old[i] }
        for i in before..<max(before, after) {
            let target = frames[i], region = shape?.regions[i]
            cards[i].alphaValue = 0
            // From a little way off on its own side.
            let dx: CGFloat = region.map { $0.columns == 1...1 ? Tokens.Space.x6 : $0.columns == 0...0 ? -Tokens.Space.x6 : 0 } ?? 0
            let dy: CGFloat = region.map { $0.rows == 1...1 ? Tokens.Space.x6 : $0.rows == 0...0 ? -Tokens.Space.x6 : 0 } ?? 0
            cards[i].frame = target.offsetBy(dx: dx == 0 && dy == 0 ? Tokens.Space.x6 : dx, dy: dy)
        }
        for (i, card) in leaving.enumerated() { card.frame = old[after + i] }
        // At the standard pace, like the sidebar: a split is a change of layout you watch, not a show.
        Tokens.Motion.animate(Tokens.Motion.snappy, evenFromKeyboard: true, moves: true, {
            for i in 0..<after {
                cards[i].animator().frame = frames[i]
                if i >= before { cards[i].animator().alphaValue = self.pagesHidden ? 0 : 1 }
            }
            leaving.forEach { $0.animator().alphaValue = 0 }
        }, completion: {
            let count = self.tiles?.regions.count ?? 1
            for (i, card) in leaving.enumerated() where after + i >= count {
                self.leavingCards.remove(ObjectIdentifier(card))
                card.alphaValue = self.pagesHidden ? 0 : 1
            }
            self.needsLayout = true
        })
    }
    /// While closed panes fade, layout leaves them showing where they were.
    private var leavingCards: Set<ObjectIdentifier> = []

    // MARK: Panes changing with a switch between spaces

    /// Where each page of a space laid out as `shape` (nil: one page) would be in this window now, as `layoutCards`
    /// places their cards: each card's frame, and how far down it its page starts (under the bar's band, and the
    /// pane's strip where that stays on the card).
    func paneLayout(for shape: TileShape?, chatOpen: Bool? = nil) -> [(card: NSRect, top: CGFloat)] {
        let area = pagesArea(chatOpen: chatOpen)
        guard let shape else {
            let card = showsTopBar ? Self.joined(area, barTop: topBarFrame.minY) : area
            return [(card, card.height - area.height)]
        }
        return shape.frames(in: area, gap: paneGap).map { pane in
            // Along the top under the bar, a pane's strip goes up into the bar's row, and framed, its card with it.
            let lifted = showsTopBar && pane.minY <= area.minY + 0.5
            let card = lifted && topBarInset > 0 ? Self.joined(pane, barTop: topBarFrame.minY) : pane
            return (card, card.height - pane.height + (lifted ? 0 : PaneHeaderView.height(matchingBar: showsTopBar)))
        }
    }

    /// The size each page of a space laid out as `shape` would have here: what it's drawn ahead at (`PageWarmer`).
    /// `chatOpen`: whether that space's tab has its chat open, which another space's may have and this one's not.
    func pageSizes(for shape: TileShape?, chatOpen: Bool? = nil) -> [NSSize] {
        paneLayout(for: shape, chatOpen: chatOpen).map { NSSize(width: $0.card.width, height: max(0, $0.card.height - $0.top)) }
    }

    /// The pages' room with the chat open or not beside them (nil: as it is here now).
    private func pagesArea(chatOpen: Bool?) -> NSRect {
        guard let chatOpen else { return cardFrame }
        let panel: CGFloat? = chatOpen && !chatFloats ? chatPanelWidth : showsSidePanel ? ExtensionSidePanelView.width : nil
        guard let panel else { return pageAreaFrame }
        return Self.farPanelSplit(of: pageAreaFrame, width: panel, gap: paneGap, minimumPage: Self.minimumPaneWidth, onLeft: sidebarOnRight).page
    }

    /// The panes of the space you've left, going off the next space's (`leavePanes`). What waits for a switch to land
    /// finds the window's first card from a page in it (`MiniPlayer`).
    final class LeavingPanes: NSView {
        weak var card: PageCardView?
        nonisolated override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    private var leavingPanes: (piece: LeavingPanes, landing: DispatchWorkItem)?

    /// The other space's pages mid-swipe (`peekPanes`): only a look, never in the way of the pointer.
    private final class PanesLook: NSView {
        nonisolated override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    /// A switch between spaces that changes the panes (into a split, out of one, from one to another), before the
    /// next space's are laid out: the panes on screen go as one, as they look now, each card's page live in its place
    /// on its ground and in its shape, its strip on it (`PageCardView.leaving`), over the cards, which take the next
    /// space's pages under it at once, at the size they'll stay. It fades off them as a page alone does in a switch
    /// (`PageCardView.leavingFade`): from `opacity` (where a swipe's look had got to, `peekPanes`), over what's left of it.
    func leavePanes(whole: TimeInterval, from opacity: Float = 1) {
        retireLeavingPanes()
        let shown = subviews.compactMap { view in paneCards.first { $0 === view } }
        let views = shown.compactMap { $0.leaving() }
        endPanesPeek()
        guard let top = shown.last, !views.isEmpty else { return }
        let piece = LeavingPanes(frame: bounds)
        piece.card = card
        piece.wantsLayer = true
        views.forEach(piece.addSubview)
        addSubview(piece, positioned: .above, relativeTo: top)
        let p = Double(1 - min(max(opacity, 0), 1))
        let length = Tokens.Motion.reduceMotion ? Tokens.Motion.crossfade : PageCardView.leavingFade(whole: whole) * (1 - p)
        if let layer = piece.layer {
            let going = CABasicAnimation(keyPath: "opacity")
            going.fromValue = opacity
            going.toValue = 0
            going.duration = max(length, 0.001)
            going.timingFunction = Tokens.Motion.drawer
            going.fillMode = .both
            going.isRemovedOnCompletion = false
            layer.add(going, forKey: "space.opacity")
        }
        let landing = DispatchWorkItem { [weak self] in self?.landLeavingPanes() }
        leavingPanes = (piece, landing)
        card.heldBySwitch = true
        DispatchQueue.main.asyncAfter(deadline: .now() + length, execute: landing)
    }

    /// How strong the panes left in a switch still are on screen, mid-fade (`leavePanes`); nil once they've gone.
    var leavingPanesShown: Float? {
        leavingPanes.map { $0.piece.layer?.presentation()?.opacity ?? $0.piece.layer?.opacity ?? 0 }
    }

    /// The panes left in a switch have gone: their pages out of the window, unless one has been shown again
    /// meanwhile, each to fill its place again wherever it's shown next.
    func landLeavingPanes() {
        guard let leaving = leavingPanes else { return }
        leavingPanes = nil
        leaving.landing.cancel()
        Self.letGo(leaving.piece)
        card.heldBySwitch = false
    }

    /// Another switch starts while the panes the last one left still go: they leave the screen now, as strong as
    /// they were taken over (`leavingPanesShown`), but their pages leave the window only once the switch has put its
    /// own in place. One coming back is moved straight from here onto its card, never out of the window and in again,
    /// which would blank its video for a moment.
    func retireLeavingPanes() {
        guard let leaving = leavingPanes else { return }
        leavingPanes = nil
        leaving.landing.cancel()
        Tokens.Motion.withoutAnimation {
            leaving.piece.layer?.removeAllAnimations()
            leaving.piece.layer?.opacity = 0
        }
        DispatchQueue.main.async { [weak self] in
            Self.letGo(leaving.piece)
            if let self, self.leavingPanes == nil { self.card.heldBySwitch = false }
        }
    }

    private static func letGo(_ piece: LeavingPanes) {
        for pane in piece.subviews {
            for case let holder as PageHolder in pane.subviews {
                holder.removeFromSuperview()
                holder.autoresizingMask = [.width, .height]
            }
        }
        piece.removeFromSuperview()
    }

    /// Mid-swipe toward a space whose panes differ from these (a split there or here): that space's pages as their
    /// pictures, each in its place there on its own color, under these cards, which go off them as far as the fingers
    /// have come, as one page goes off the next on its card (`PageCardView.peekSpace`); between them, the window, as
    /// between panes. Built once for the space the swipe heads for; `cards`: those it fades.
    private var panesPeek: (space: UUID, view: NSView, cards: [PageCardView], leaving: Float)?
    /// The bar's color with the page that look brings, where it's one page here and one there (only the chat beside them
    /// differs): the bar's address goes with them, so its ink does too. Nil for a split, whose strips stay as they are.
    private var panesPeekBar: NSColor?

    /// The look `share` of the way to space `space`, its pages `pages` (each its picture and color) laid out as
    /// `shape`. A share of nothing calls it off. `comesEmpty`: that space has no page, and its empty page comes, its
    /// wordmark on it. `chatOpen`: whether that space's chat is open beside its pages, which takes their room.
    func peekPanes(toward space: UUID, pages: [(picture: NSImage?, ground: NSColor, bar: NSColor?)], shape: TileShape?, share: CGFloat,
                   comesEmpty: Bool = false, chatOpen: Bool? = nil) {
        guard share > 0, !Tokens.Motion.reduceMotion, leavingPanes == nil,
              let bottom = subviews.first(where: { view in paneCards.contains { $0 === view } }) else { endPanesPeek(animated: true); return }
        let view: NSView
        let cards: [PageCardView]
        if let peek = panesPeek, peek.space == space {
            view = peek.view
            cards = peek.cards
        } else {
            endPanesPeek()
            view = PanesLook(frame: bounds)
            view.wantsLayer = true
            let colorSpace = window?.colorSpace?.cgColorSpace
            for (page, place) in zip(pages, paneLayout(for: shape, chatOpen: chatOpen)) {
                let pane = PageCardView.PeekPicture(frame: place.card)
                pane.top = place.top
                // A picture taken at another shape would show the page stretched, and give way to it drawn otherwise
                // as the switch lands: only its color, then.
                let room = NSSize(width: place.card.width, height: place.card.height - place.top)
                pane.show(page.picture.flatMap { PageCardView.picture($0, fits: room) ? $0 : nil }, colorSpace: colorSpace)
                if comesEmpty { pane.mark = EmptySpaceMark.picture(in: effectiveAppearance) }
                if pages.count == 1 { pane.bar = page.bar?.cgColor }
                Tokens.Motion.withoutAnimation {
                    pane.layer?.backgroundColor = page.ground.cgColor
                    pane.layer?.cornerRadius = Tokens.Radius.card
                    pane.layer?.cornerCurve = .continuous
                }
                view.addSubview(pane)
            }
            addSubview(view, positioned: .below, relativeTo: bottom)
            cards = paneCards.filter { !$0.isHidden && $0.superview === self }
        }
        let leaving = PageCardView.SpacePeek.look(at: share, onward: true).leaving.opacity
        panesPeek = (space, view, cards, leaving)
        panesPeekBar = tiles == nil && pages.count == 1 ? pages[0].bar ?? pages[0].ground : nil
        Tokens.Motion.withoutAnimation {
            for card in cards {
                card.layer?.removeAnimation(forKey: "peek.opacity")
                card.layer?.opacity = leaving
            }
        }
    }

    /// How far the panes' look had got (`peekPanes`): the strength the panes left keep as their switch starts.
    var panesPeekLeaving: Float? { panesPeek?.leaving }

    /// Called off, or landed: the cards come back whole, at once or over the other space's pictures, which then go.
    func endPanesPeek(animated: Bool = false) {
        guard let peek = panesPeek else { return }
        panesPeek = nil
        panesPeekBar = nil
        let curve = Tokens.Motion.swipeSettle
        let length = curve.duration * Tokens.Motion.debugSlowdown * Double(max(1 - peek.leaving, 0.2))
        // Called off, the bar's ink turns back with the page, as on one card (`PageCardView.endPeek`).
        if animated {
            topBar.inkFade = length * 0.5
            topBar.pageColor = paintsTopBar ? barColor : nil
            topBar.inkFade = nil
        }
        Tokens.Motion.withoutAnimation { peek.cards.forEach { $0.layer?.opacity = 1 } }
        guard animated, peek.leaving < 1 else {
            peek.cards.forEach { $0.layer?.removeAnimation(forKey: "peek.opacity") }
            peek.view.removeFromSuperview()
            return
        }
        for card in peek.cards {
            let back = CABasicAnimation(keyPath: "opacity")
            back.fromValue = peek.leaving
            back.toValue = 1
            back.duration = length
            back.timingFunction = curve.timing
            card.layer?.add(back, forKey: "peek.opacity")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + length) { peek.view.removeFromSuperview() }
    }

    // MARK: Zoom (#160)

    /// The pane enlarged over the others for a moment (its index in the group), nil for none. Nothing in the layout
    /// changes: the others stay where they are, live, under Peek's dimming, and the pane goes back to its place.
    private(set) var zoomedPane: Int?
    /// Over the other panes, under the enlarged one, dimmed as under Peek; a click on it puts the pane back.
    let zoomScrim = ScrimView()

    /// The enlarged pane's frame: the page area inset as Peek's card is, so it reads as the same layer over the page.
    var zoomFrame: NSRect {
        let area = cardFrame
        let dx = max(Tokens.Space.x8, Tokens.Space.snap(area.width * Tokens.Metric.peekInsetRatio))
        let dy = max(Tokens.Space.x6, Tokens.Space.snap(area.height * Tokens.Metric.peekInsetRatio * 0.6))
        return area.insetBy(dx: dx, dy: dy)
    }

    /// Enlarges the pane at `index` over the rest (nil: puts it back), growing out of its place and settling back
    /// into it; with Reduce Motion, a crossfade.
    func setZoomedPane(_ index: Int?, animated: Bool) {
        let index = index.flatMap { paneCards.indices.contains($0) && tiles != nil ? $0 : nil }
        guard index != zoomedPane else { return }
        let old = zoomedPane
        zoomedPane = index
        let cards = paneCards
        if let index {
            if zoomScrim.superview !== self { addSubview(zoomScrim) }
            zoomScrim.color = Tokens.Color.peekScrim
            zoomScrim.frame = cardFrame
            orderForZoom(cards[index])
            zoomScrim.show(evenFromKeyboard: true, animated: animated)
        } else if zoomScrim.superview != nil {
            if animated { zoomScrim.hide(evenFromKeyboard: true) } else { zoomScrim.removeFromSuperview() }
        }
        let frames = tileFrames
        // The pane that leaves the zoom goes back to its place; the one that comes in grows out of it.
        let moving = [old, index].compactMap { $0 }.filter { cards.indices.contains($0) && frames.indices.contains($0) }
        let target = { (i: Int) -> NSRect in i == index ? self.zoomFrame : self.cardViewFrame(frames[i], at: i) }
        // Framed under the bar, the pane coming in takes its strip from the bar onto its card's top as it leaves the
        // bar's row, which its card's top was: the two go as one. Going back, the strip goes up again once it's there.
        if let index, splitJoinsBar, cards.indices.contains(index) {
            placeStrips(animated: false)
            cards[index].band = 0
        }
        guard animated, window != nil else {
            moving.forEach { cards[$0].frame = target($0) }
            needsLayout = true
            return
        }
        if Tokens.Motion.reduceMotion {
            for i in moving {
                cards[i].alphaValue = 0
                cards[i].frame = target(i)
            }
            Tokens.Motion.animate(Tokens.Motion.crossfading, evenFromKeyboard: true) { moving.forEach { cards[$0].animator().alphaValue = 1 } }
            needsLayout = true
            return
        }
        Tokens.Motion.animate(Tokens.Motion.snappy, evenFromKeyboard: true, moves: true, {
            moving.forEach { cards[$0].animator().frame = target($0) }
        }, completion: { self.needsLayout = true })
    }

    /// The scrim and then the enlarged pane just above the panes, under everything else (the sidebar floating in, the
    /// bar, what floats over the page), without taking any page out of the window to do it.
    private func orderForZoom(_ zoomed: PageCardView) {
        let original = subviews
        guard let last = original.lastIndex(where: { view in paneCards.contains { $0 === view } }) else { return }
        var ranks: [ObjectIdentifier: Double] = [:]
        for (i, view) in original.enumerated() { ranks[ObjectIdentifier(view)] = Double(i) }
        ranks[ObjectIdentifier(zoomScrim)] = Double(last) + 0.5
        ranks[ObjectIdentifier(zoomed)] = Double(last) + 0.7
        let box = Unmanaged.passRetained(RankBox(ranks))
        defer { box.release() }
        sortSubviews({ a, b, context in
            guard let context else { return .orderedSame }
            let ranks = Unmanaged<RankBox>.fromOpaque(context).takeUnretainedValue().ranks
            let x = ranks[ObjectIdentifier(a)] ?? 0, y = ranks[ObjectIdentifier(b)] ?? 0
            return x < y ? .orderedAscending : x > y ? .orderedDescending : .orderedSame
        }, context: box.toOpaque())
    }

    private final class RankBox {
        let ranks: [ObjectIdentifier: Double]
        init(_ ranks: [ObjectIdentifier: Double]) { self.ranks = ranks }
    }
    /// The panes' lines moved: the new shape, and whether the drag is done.
    var onTilesChange: ((TileShape, Bool) -> Void)?
    /// Back, forward, reload and the address above the page, when they're there (`addressAbovePage`).
    let topBar = TopBarView()
    /// The bar holds the address and its buttons (the setting), rather than being there for a page's tools alone,
    /// with the address in the sidebar. What follows the address up there (the sidebar's rows) follows this.
    var barHoldsAddress = false { didSet { if barHoldsAddress != oldValue { needsLayout = true } } }
    var showsTopBar = false {
        didSet {
            guard oldValue != showsTopBar else { return }
            topBar.isHidden = !showsTopBar
            // The panes' strips on their cards take the bar's size with it, and a pane's without it.
            for pane in paneCards {
                pane.header.matchesBar = showsTopBar
                pane.needsLayout = true
            }
            needsLayout = true
            refreshGlassFrame()
            refreshGlassOcclusion()
        }
    }
    /// Highlights where a dragged tab would open beside the current page.
    let splitDropHint = SplitDropHint()
    private let resizeHandle = ResizeHandle()
    /// Glow on the sidebar edge while a question waits that this window can't show.
    private let attentionEdge = AttentionEdge()
    private var attentionToken: SignalToken?
    /// Floating surfaces (command bar, previews, peek) live here, above everything.
    let overlay = PassthroughView()
    /// An extension's side panel, docked beside the page on the side away from the sidebar while open.
    let sidePanel = ExtensionSidePanelView()
    var showsSidePanel = false {
        didSet {
            guard oldValue != showsSidePanel else { return }
            // One panel at a time on that side: an extension's opening closes the chat.
            if showsSidePanel, chatDocked { setChatShown(false, animated: false) }
            sidePanel.isHidden = !showsSidePanel || chatDocked
            needsLayout = true
            onFarPanelChange?()
        }
    }
    /// The chat (⌘E), docked in the same place. While it shows, an extension's panel waits hidden behind it.
    /// Made the first time it's asked for: tens of views, not worth a window's opening when the chat is off or
    /// closed. What only keeps it up to date (layout, fades, the traffic lights) asks `madeChatPanel`.
    var chatPanel: AIChatPanelView {
        if let madeChatPanel { return madeChatPanel }
        let panel = AIChatPanelView()
        madeChatPanel = panel
        panel.isHidden = true
        panel.floats = chatFloats
        panel.leadingRoom = chatLeadingRoom
        shapeChatPanel()
        // Floating, it lies over the bar and the pages; docked, it's a pane among them.
        addSubview(panel, positioned: chatFloats ? .below : .above, relativeTo: chatFloats ? overlay : sidePanel)
        needsLayout = true
        onChatPanelMade?(panel)
        return panel
    }
    /// The chat, if it has been made (`chatPanel` makes it).
    private(set) var madeChatPanel: AIChatPanelView?
    /// Hears the chat as it's made, to wire its buttons.
    var onChatPanelMade: ((AIChatPanelView) -> Void)?
    /// Room at the start of the chat's top row for the window's traffic lights, made yet or not.
    var chatLeadingRoom: CGFloat = 0 { didSet { madeChatPanel?.leadingRoom = chatLeadingRoom } }
    private(set) var showsChatPanel = false
    /// The chat's width, as its edge was last dragged; the same in every window.
    var chatPanelWidth: CGFloat {
        get {
            let saved = UserDefaults.standard.double(forKey: "AIChatWidth")
            return saved > 0 ? min(max(saved, Tokens.Metric.chatPanelMinWidth), Tokens.Metric.chatPanelMaxWidth) : Tokens.Metric.chatPanelWidth
        }
        set { UserDefaults.standard.set(Double(newValue), forKey: "AIChatWidth") }
    }
    /// The chat floats instead of docking (its header's button, `AIChat.floats`): tucked away past the window's far
    /// edge, it slides out over the page as the hidden sidebar does, the page keeping its whole width.
    private(set) var chatFloats = AIChat.floats
    /// Floating, it's out over the page now.
    private(set) var chatRevealed = false
    /// The chat beside the page, taking its room.
    var chatDocked: Bool { showsChatPanel && !chatFloats }
    /// The pointer at the far edge, over time, for the floating chat as for the hidden sidebar (`SidebarEdgeReveal`).
    private var chatEdgeReveal = SidebarEdgeReveal()
    private var chatEdgeTimer: Timer?
    private var chatPointerTimer: Timer?
    /// What keeps the floating chat out wherever the pointer goes: typing in it, a menu from it.
    var chatHeld: (() -> Bool)?
    /// Between the page and the chat: drags the chat's width.
    private let chatResizeHandle = ResizeHandle()
    private var isDraggingChatEdge = false

    var sidebarVisible = true
    var sidebarWidth: CGFloat = Tokens.Metric.sidebarWidth
    private(set) var sidebarRevealed = false
    var onLayoutChange: (() -> Void)?
    /// Called when the sidebar starts a slide, with how long it lasts (0 = no animation) and its curve, so what rides
    /// along moves in step.
    var onSlide: ((TimeInterval, CAMediaTimingFunction) -> Void)?
    var onSidebarWidthChange: ((CGFloat) -> Void)?
    /// The width when a drag on the sidebar's edge began, kept if the drag closes it.
    private var widthBeforeDrag: CGFloat = Tokens.Metric.sidebarMinWidth
    /// Through the whole drag, closed or not, so it can be dragged back out.
    private var isDraggingSidebarEdge = false
    /// The drag began on the sidebar slid out over the page: it only changes its width there, never docks or closes it.
    private var isDraggingFloatingEdge = false

    private var trackingArea: NSTrackingArea?
    private var borderlessToken: NSObjectProtocol?
    /// Keeps the floating sidebar open, e.g. while a menu from it is showing.
    var holdReveal = false
    /// Also keeps it open: a panel that came out of it (the site panel, downloads) is still showing.
    var keepsRevealed: (() -> Bool)?
    private var isHeld: Bool { holdReveal || keepsRevealed?() == true }
    /// The other way round: something floats over the window where the sidebar would slide in (the command bar, a
    /// panel opened from the bar above the page), so the pointer at the edge leaves the sidebar hidden rather than
    /// sliding it in under that. Asking for it outright (`reveal`) still brings it out.
    var blocksEdgeReveal: (() -> Bool)?

    init(sidebar: SidebarView) {
        sidebarContainer = SidebarContainer(sidebar: sidebar)
        super.init(color: SpaceColor.sky.background)
        addSubview(card)
        sidePanel.isHidden = true
        addSubview(sidePanel)
        addSubview(emptyField)
        emptyBackdrop.alphaValue = 0
        card.setBackdrop(emptyBackdrop)
        for extra in extraCards {
            extra.isHidden = true
            addSubview(extra)
        }
        rowHandle.isVertical = true
        for handle in [columnHandle, rowHandle] {
            handle.isHidden = true
            addSubview(handle)
        }
        settingsCard.isHidden = true
        addSubview(settingsCard)
        settingsCard.drawsBarLine = false
        topBar.isHidden = true
        addSubview(topBar)

        // Never so narrow (or short) that a pane's header loses its buttons: a share of the window, and points too.
        columnHandle.onDrag = { [weak self] windowX in
            guard let self, var shape = self.tiles else { return }
            let area = self.cardFrame
            let x = self.convert(NSPoint(x: windowX, y: 0), from: nil).x
            shape.column = TileShape.clamped((x - area.minX) / area.width, length: area.width, minimum: Self.minimumPaneWidth)
            self.tiles = shape
            self.layoutSubtreeIfNeeded()
            self.onTilesChange?(shape, false)
        }
        rowHandle.onDrag = { [weak self] value in
            guard let self, var shape = self.tiles else { return }
            let area = self.cardFrame
            // Window y runs bottom-up; this view is flipped.
            let y = self.convert(NSPoint(x: 0, y: value), from: nil).y
            shape.row = TileShape.clamped((y - area.minY) / area.height, length: area.height, minimum: Self.minimumPaneHeight)
            self.tiles = shape
            self.layoutSubtreeIfNeeded()
            self.onTilesChange?(shape, false)
        }
        for handle in [columnHandle, rowHandle] {
            handle.onEnd = { [weak self] in
                guard let self, let shape = self.tiles else { return }
                self.onTilesChange?(shape, true)
            }
        }
        // Even again: the panes glide to halves rather than jumping.
        columnHandle.onDoubleClick = { [weak self] in
            guard let self, var shape = self.tiles else { return }
            shape.column = 0.5
            self.setTiles(shape, animated: true)
            self.onTilesChange?(shape, true)
        }
        rowHandle.onDoubleClick = { [weak self] in
            guard let self, var shape = self.tiles else { return }
            shape.row = 0.5
            self.setTiles(shape, animated: true)
            self.onTilesChange?(shape, true)
        }
        chatResizeHandle.isHidden = true
        addSubview(chatResizeHandle)
        chatResizeHandle.onBegin = { [weak self] in self?.isDraggingChatEdge = true }
        chatResizeHandle.onDrag = { [weak self] windowX in
            guard let self, self.showsChatPanel else { return }
            let area = self.pageAreaFrame
            let x = self.convert(NSPoint(x: windowX, y: 0), from: nil).x
            // From the page area's far edge to the pointer, less half the gap the handle sits in.
            let reach = self.sidebarOnRight ? x - area.minX - self.paneGap / 2 : area.maxX - x - self.paneGap / 2
            let width = Tokens.Space.snap(min(max(reach, Tokens.Metric.chatPanelMinWidth), Tokens.Metric.chatPanelMaxWidth))
            guard width != self.chatPanelWidth else { return }
            self.chatPanelWidth = width
            self.needsLayout = true
            self.layoutSubtreeIfNeeded()
        }
        chatResizeHandle.onEnd = { [weak self] in
            guard let self else { return }
            self.isDraggingChatEdge = false
            self.needsLayout = true
            self.onFarPanelChange?()
        }
        attentionEdge.isHidden = true
        attentionEdge.onClick = { [weak self] in
            guard let self else { return }
            self.setSidebarVisible(true, animated: true)
            // Select the tab the question is for so its banner shows.
            if let waiting = self.waitingTabs.first,
               let tabs = (self.window?.windowController as? BrowserWindowController)?.tabManager {
                tabs.select(waiting)
            }
        }
        addSubview(attentionEdge)
        addSubview(sidebarContainer)
        sidebarContainer.onPointerCrossed = { [weak self] point in self?.refreshHoverUnderSidebar(at: point) }
        // Over the sidebar, not under it: its edge is the handle's on both sides of the line, inside the sidebar too, so
        // a press there takes the edge rather than moving the window, and a cursor update there comes to the handle
        // rather than going from the sidebar on up to the window's arrow (`ResizeHandle.cursorUpdate`).
        addSubview(resizeHandle)
        for handle in [resizeHandle, chatResizeHandle, columnHandle, rowHandle] {
            handle.onPointerCrossed = { [weak self] point in self?.refreshHoverUnderSidebar(at: point) }
        }
        addSubview(splitDropHint)
        addSubview(overlay)
        borderlessToken = NotificationCenter.default.addObserver(forName: Self.borderlessChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                Tokens.Motion.animate(Tokens.Motion.gentle, moves: true) {
                    self.needsLayout = true
                    self.layoutSubtreeIfNeeded()
                }
            }
        }
        // Questions arriving or answered toggle the glow.
        attentionToken = PendingQuestions.changed.observe { [weak self] _ in self?.needsLayout = true }
        resizeHandle.onBegin = { [weak self] in
            guard let self else { return }
            self.widthBeforeDrag = self.sidebarWidth
            self.isDraggingSidebarEdge = true
            self.isDraggingFloatingEdge = self.isSidebarFloatingVisible
        }
        resizeHandle.onDrag = { [weak self] windowX in
            guard let self else { return }
            // The window's x in this view's points: the interface size (`InterfaceScale`) makes them differ.
            let point = self.convert(NSPoint(x: windowX, y: 0), from: nil).x
            let x = Self.reach(of: point, in: self.bounds, onRight: self.sidebarOnRight)
            // Slid out over the page, its edge follows the pointer as the docked one's does, between its narrowest and
            // widest; the page beside it stays where it is.
            if self.isDraggingFloatingEdge {
                guard self.isSidebarFloatingVisible else { return }
                let width = Self.floatingWidth(forReach: x)
                guard width != self.sidebarWidth else { return }
                self.sidebarWidth = width
                self.needsLayout = true
                self.layoutSubtreeIfNeeded()
                return
            }
            // Dragged well past its narrowest, it closes, as a Mac sidebar does; dragged back out in the same drag, it
            // opens again. Closed this way it keeps the width it had, for when it opens next.
            let closesAt = Tokens.Metric.sidebarMinWidth / 2
            if self.sidebarVisible, x < closesAt {
                self.sidebarWidth = self.widthBeforeDrag
                self.setSidebarVisible(false, animated: true)
                return
            }
            if !self.sidebarVisible {
                guard x >= closesAt else { return }
                self.sidebarWidth = Tokens.Metric.sidebarMinWidth
                self.setSidebarVisible(true, animated: true)
                return
            }
            let width = Tokens.Space.snap(min(max(x, Tokens.Metric.sidebarMinWidth), Tokens.Metric.sidebarMaxWidth))
            guard width != self.sidebarWidth else { return }
            self.sidebarWidth = width
            self.needsLayout = true
            self.layoutSubtreeIfNeeded()
        }
        resizeHandle.onEnd = { [weak self] in
            guard let self else { return }
            self.isDraggingSidebarEdge = false
            self.isDraggingFloatingEdge = false
            self.needsLayout = true
            self.onSidebarWidthChange?(self.sidebarWidth)
        }
        // Links and files dropped on the page area open as tabs too: an empty window, or with the sidebar hidden.
        // A page itself takes its own drops (a file into an upload box), as WebKit does.
        registerForDraggedTypes([.URL, .fileURL, .string])
        pageDropRing.isHidden = true
        pageDropRing.borderWidth = 2
        pageDropRing.cornerCurve = .continuous
        pageDropRing.zPosition = 50
        layer?.addSublayer(pageDropRing)
    }

    required init?(coder: NSCoder) { fatalError() }

    private let pageDropRing = CALayer()

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard !SidebarContainer.droppedURLs(sender).isEmpty else { return [] }
        SidebarContainer.showDropRing(pageDropRing, true, around: cardFrame.insetBy(dx: 4, dy: 4), in: self)
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        SidebarContainer.showDropRing(pageDropRing, false, around: cardFrame.insetBy(dx: 4, dy: 4), in: self)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        SidebarContainer.showDropRing(pageDropRing, false, around: cardFrame.insetBy(dx: 4, dy: 4), in: self)
        return SidebarContainer.open(SidebarContainer.droppedURLs(sender), in: window)
    }

    override var mouseDownCanMoveWindow: Bool { true }

    // MARK: Layout

    /// With the sidebar hidden, the page is the whole window, no frame around it; the sidebar that slides out from
    /// the edge is what moves and zooms the window. With the sidebar showing, the page floats in its frame.
    var isEdgeToEdge: Bool {
        !sidebarVisible && (Self.isBorderless || window?.styleMask.contains(.fullScreen) == true)
    }

    /// With the sidebar hidden, the page runs to the window's edges. Off unless turned on in Settings: the page floats
    /// inside the window, its own corners round, the window's frame showing round it.
    static var isBorderless: Bool {
        get { UserDefaults.standard.object(forKey: "borderlessPage") as? Bool ?? false }
        set {
            UserDefaults.standard.set(newValue, forKey: "borderlessPage")
            NotificationCenter.default.post(name: borderlessChanged, object: nil)
        }
    }
    static let borderlessChanged = Notification.Name("BorderlessPageChanged")

    /// Back, forward, reload and the address in a bar above the page instead of at the top of the sidebar, as in Arc.
    /// On unless turned off in Settings.
    static var addressAbovePage: Bool {
        get { addressAbovePage(in: .standard) }
        set {
            UserDefaults.standard.set(newValue, forKey: "addressAbovePage")
            NotificationCenter.default.post(name: addressPlaceChanged, object: nil)
        }
    }
    static let addressPlaceChanged = Notification.Name("AddressPlaceChanged")

    /// The setting from `defaults`: on until turned off.
    nonisolated static func addressAbovePage(in defaults: UserDefaults) -> Bool {
        defaults.object(forKey: "addressAbovePage") as? Bool ?? true
    }

    /// The sidebar along the window's right edge instead of its left (#166), as Arc's Sidebar on the Right. Off unless
    /// turned on in Settings › Appearance or the View menu.
    static var sidebarOnRight: Bool {
        get { UserDefaults.standard.bool(forKey: "sidebarOnRight") }
        set {
            UserDefaults.standard.set(newValue, forKey: "sidebarOnRight")
            NotificationCenter.default.post(name: sidebarSideChanged, object: nil)
        }
    }
    static let sidebarSideChanged = Notification.Name("SidebarSideChanged")

    /// Which edge this window's sidebar is on now: the setting, followed by `setSidebarOnRight`.
    private(set) var sidebarOnRight = BrowserRootView.sidebarOnRight

    /// Every frame is worked out with the sidebar on the left; on the right, it's the same frame turned over the
    /// window's middle, so the two layouts are mirror images and nothing has a side of its own to get wrong.
    static func mirrored(_ rect: NSRect, in bounds: NSRect, if onRight: Bool) -> NSRect {
        guard onRight else { return rect }
        return NSRect(x: bounds.minX + bounds.maxX - rect.maxX, y: rect.minY, width: rect.width, height: rect.height)
    }

    /// The bar above the page: from the sidebar's edge, or the window's with the sidebar hidden, to the window's other
    /// edge. `inset`: framed, the bar starts the frame's inset down, the top of the card it makes with the page, so its
    /// buttons and address sit in that card's middle.
    static func topBarFrame(in bounds: NSRect, sidebarVisible: Bool, sidebarWidth: CGFloat, inset: CGFloat = 0, onRight: Bool = false) -> NSRect {
        let x = sidebarVisible ? sidebarWidth : 0
        let y = min(bounds.height, inset)
        let bar = NSRect(x: bounds.minX + x, y: y, width: max(0, bounds.width - x), height: min(bounds.height - y, TopBarView.height))
        return mirrored(bar, in: bounds, if: onRight)
    }

    var topBarFrame: NSRect {
        let bar = Self.topBarFrame(in: bounds, sidebarVisible: sidebarVisible, sidebarWidth: sidebarWidth, inset: topBarInset, onRight: sidebarOnRight)
        guard farPanelReachesBar, let panel = shownFarPanel?.frame else { return bar }
        return Self.barBeside(panel, bar: bar, panelOnLeft: sidebarOnRight)
    }

    /// The bar over the page beside a panel that reaches up to the bar's top: it ends where the panel starts, so the
    /// bar is the top of the page's card alone and the panel has its column from top to bottom. A panel still out
    /// past the window's edge (coming in or going) leaves the bar whole.
    static func barBeside(_ panel: NSRect, bar: NSRect, panelOnLeft: Bool) -> NSRect {
        var bar = bar
        if panelOnLeft {
            let edge = min(max(panel.maxX, bar.minX), bar.maxX)
            bar.size.width = bar.maxX - edge
            bar.origin.x = edge
        } else {
            bar.size.width = max(min(panel.minX, bar.maxX), bar.minX) - bar.minX
        }
        return bar
    }

    /// A panel docked beside the page (the chat, or an extension's) reaches up to the bar's top as the page's card
    /// does, so the two are one row of cards under the window's frame: the bar's ground, the page's color, runs
    /// across the page alone instead of stopping short over the panel.
    var farPanelReachesBar: Bool { showsTopBar && (paintsTopBar || splitJoinsBar) }

    /// The panel on the side away from the sidebar as it's on screen now, mid-move too.
    private var shownFarPanel: NSView? {
        // Fading off with a switch, or only a swipe's look of it coming, it isn't in the bar's way.
        if let chat = madeChatPanel, !chat.isHidden, !chatFloats, !chatLeavesWithSwitch, chatPeek?.comes != true { return chat }
        if showsSidePanel, !sidePanel.isHidden { return sidePanel }
        return nil
    }

    /// The window's top corner on the sidebar's other side is the far panel's while it reaches up beside the bar: with
    /// the sidebar on the right and the address above the page, the traffic lights sit in the panel's top row.
    var farPanelHoldsWindowCorner: Bool {
        sidebarOnRight && ((farPanelReachesBar && (chatDocked || showsSidePanel)) || (chatFloats && showsChatPanel))
    }

    /// What's docked on the far side came or went: the traffic lights may move between the bar and the panel.
    var onFarPanelChange: (() -> Void)?
    /// The pages are on their way to new places, over `duration` on `timing`: the chat docking beside them or leaving.
    /// What floats over them (Find, a toast, a site's question) goes along, rather than waiting and jumping as they land.
    var onPagesSlide: ((TimeInterval, CAMediaTimingFunction) -> Void)?

    /// A docked panel's frame on screen: up to the bar's top when it reaches there.
    private func farPanelViewFrame(_ panel: NSRect) -> NSRect {
        guard farPanelReachesBar else { return panel }
        let barTop = Self.topBarFrame(in: bounds, sidebarVisible: sidebarVisible, sidebarWidth: sidebarWidth, inset: topBarInset, onRight: sidebarOnRight).minY
        return Self.joined(panel, barTop: barTop)
    }

    /// Framed, the bar is the top of the page's card; borderless or edge to edge, it starts at the window's top.
    private var topBarInset: CGFloat { isEdgeToEdge || Self.isBorderless ? 0 : Tokens.Metric.frameInset }

    var cardFrame: NSRect {
        guard let width = farPanelWidth else { return pageAreaFrame }
        return Self.farPanelSplit(of: pageAreaFrame, width: width, gap: paneGap, minimumPage: Self.minimumPaneWidth, onLeft: sidebarOnRight).page
    }

    /// Where the side panel or the chat sits: beside the page, a gap away, over the same height, reaching as far as the
    /// page would have on the side away from the sidebar. It reads as a second pane, like a split's.
    var sidePanelFrame: NSRect {
        Self.farPanelSplit(of: pageAreaFrame, width: farPanelWidth ?? 0, gap: paneGap, minimumPage: Self.minimumPaneWidth, onLeft: sidebarOnRight).panel
    }

    /// The width of what's docked on the side away from the sidebar, nil when nothing is.
    private var farPanelWidth: CGFloat? {
        chatDocked ? chatPanelWidth : showsSidePanel ? ExtensionSidePanelView.width : nil
    }

    /// The page area shared between the page and a panel docked on its far side (away from the sidebar): the panel
    /// takes `width` there, `gap` from the page, which keeps at least `minimumPage`. `onLeft`: the sidebar is on the
    /// right, so the panel goes on the left.
    static func farPanelSplit(of area: NSRect, width: CGFloat, gap: CGFloat, minimumPage: CGFloat, onLeft: Bool) -> (page: NSRect, panel: NSRect) {
        let panelWidth = max(0, min(width, area.width - minimumPage - gap))
        let pageWidth = max(0, area.width - panelWidth - gap)
        if onLeft {
            let panel = NSRect(x: area.minX, y: area.minY, width: panelWidth, height: area.height)
            return (NSRect(x: area.maxX - pageWidth, y: area.minY, width: pageWidth, height: area.height), panel)
        }
        let page = NSRect(x: area.minX, y: area.minY, width: pageWidth, height: area.height)
        return (page, NSRect(x: area.maxX - panelWidth, y: area.minY, width: panelWidth, height: area.height))
    }

    /// The handle on the chat's edge by the page, in the gap between them.
    private var chatResizeHandleFrame: NSRect {
        let panel = chatPanel.frame, width = Tokens.Metric.resizeHandleWidth
        let x = sidebarOnRight ? panel.maxX + paneGap / 2 - width / 2 : panel.minX - paneGap / 2 - width / 2
        return NSRect(x: x, y: panel.minY, width: width, height: panel.height)
    }

    /// The page area as a whole, before a side panel takes its share.
    private var pageAreaFrame: NSRect {
        onPixelEdges(Self.pageArea(in: bounds, sidebarVisible: sidebarVisible, sidebarWidth: sidebarWidth, edgeToEdge: isEdgeToEdge,
                                   borderless: Self.isBorderless, topBar: showsTopBar, barInset: topBarInset, onRight: sidebarOnRight))
    }

    /// Where the pages go. With the bar above the page, they start under it: framed, the bar stands in for the gap
    /// above the page; borderless or edge to edge, the page meets it in a straight line, as Kavoom Mini's meets its strip.
    /// `onRight`: the sidebar is on the right, and the page is the mirror image of its place beside a left one.
    static func pageArea(in bounds: NSRect, sidebarVisible: Bool, sidebarWidth: CGFloat, edgeToEdge: Bool, borderless: Bool, topBar: Bool,
                         barInset: CGFloat = 0, onRight: Bool = false) -> NSRect {
        let inset = Tokens.Metric.frameInset
        var area: NSRect
        if edgeToEdge {
            area = bounds
        } else if sidebarVisible {
            // Borderless, the page meets the window's edges and only its side by the sidebar is rounded.
            area = borderless ? NSRect(x: sidebarWidth, y: 0, width: max(0, bounds.width - sidebarWidth), height: bounds.height)
                : NSRect(x: sidebarWidth, y: inset, width: max(0, bounds.width - sidebarWidth - inset), height: max(0, bounds.height - inset * 2))
        } else {
            area = bounds.insetBy(dx: inset, dy: inset)
        }
        area = mirrored(area, in: bounds, if: onRight)
        guard topBar else { return area }
        let top = bounds.minY + min(bounds.height, barInset + TopBarView.height)
        area.size.height = max(0, area.maxY - top)
        area.origin.y = top
        return area
    }

    /// The left (or only) pane and the right pane, inside the page area: the first two of `tileFrames`.
    var paneFrames: (left: NSRect, right: NSRect?) {
        let frames = tileFrames
        return (frames[0], frames.count > 1 ? frames[1] : nil)
    }

    /// The gap between panes. Borderless, the pages meet at a hairline instead of floating apart.
    var paneGap: CGFloat { isEdgeToEdge ? 1 : Tokens.Metric.cardInset }

    /// Every pane's frame inside the page area, in the group's order; the whole of it with one page.
    var tileFrames: [NSRect] {
        guard let tiles else { return [cardFrame] }
        return tiles.frames(in: cardFrame, gap: paneGap)
    }

    /// Splits `area` (top-down) into a split's two panes, `gap` apart; the whole of it when there's no split. Desk
    /// cards draw a split the same way, so a card is the page area in small.
    static func paneFrames(in area: NSRect, ratio: CGFloat?, vertical: Bool, gap: CGFloat) -> (left: NSRect, right: NSRect?) {
        guard let ratio else { return (area, nil) }
        if vertical {
            let topHeight = floor((area.height - gap) * ratio)
            let top = NSRect(x: area.minX, y: area.minY, width: area.width, height: topHeight)
            return (top, NSRect(x: area.minX, y: top.maxY + gap, width: area.width, height: area.maxY - top.maxY - gap))
        }
        let leftWidth = floor((area.width - gap) * ratio)
        let left = NSRect(x: area.minX, y: area.minY, width: leftWidth, height: area.height)
        let right = NSRect(x: left.maxX + gap, y: area.minY, width: area.maxX - left.maxX - gap, height: area.height)
        return (left, right)
    }

    /// Every pane is a card of its own with all four corners at one radius, whichever window edge, gap, bar or other
    /// pane it meets, in every layout and in full screen, as a page alone is (DESIGN.md › Page): squaring the ones on
    /// the window's edge left a split's panes with corners that didn't match, square where the window doesn't round
    /// them (full screen, or under the bar) and round at the gap.
    private func squareCorners(of card: PageCardView) {
        card.squaresRightCorners = (false, false)
        card.squaresLeftCorners = (false, false)
    }

    /// The shown page's own color, for the bar above it (`paintTopBar`).
    private var pageColor: NSColor?

    /// The bar above the page in the page's color, nil for none: the page's card grows up under the bar, its top in
    /// that color, so the two read as one card and move as one. Not in split view, where two pages have two colors.
    func paintTopBar(_ color: NSColor?, inkFade: TimeInterval? = nil) {
        let before = (color: pageColor, painted: paintsTopBar)
        pageColor = color
        topBar.inkFade = inkFade
        topBar.pageColor = paintsTopBar ? barColor : nil
        topBar.inkFade = nil
        refreshToggleGround()
        // Only whether the bar is painted lays the window out (the card reaches up under it or doesn't); its color is
        // the bar's and the card's alone. Laying the whole window out for each color kept the main thread busy: on
        // every load and color report (#89), and on every step of a swipe between spaces, whose bar changes color with
        // the page.
        if before.painted != paintsTopBar { needsLayout = true }
        refreshGlassOcclusion()
    }

    /// The bar's color: the page's, or framed, the card's own when the page has none (Settings, a PDF, Reader), so
    /// the bar is still the top of the page's card rather than a strip on the glass with the card floating under it.
    /// With no tab chosen, the empty page's own ground, so the bar is the top of that page's card too.
    /// Mid-swipe to another space it's partway to the next page's, from the empty page too, so the address coming in with
    /// the swipe is in the ink that reads on that page, not in the empty page's: white on white until the switch landed.
    private var barColor: NSColor? {
        let own = isEmpty ? (topBarInset > 0 ? card.peekInk ?? emptyBackdrop.ground : nil)
            : pageColor ?? (topBarInset > 0 ? Tokens.Color.cardBackground : nil)
        guard let own, let panesPeek, let panesPeekBar else { return own }
        return SpaceInfo.mix(own, panesPeekBar, by: CGFloat(1 - panesPeek.leaving))
    }

    private var paintsTopBar: Bool { showsTopBar && barColor != nil && tiles == nil }



    /// Framed in split view under the bar, each pane whose strip is up in the bar's row is one card with it, as a page
    /// alone is with the bar: its card reaches up to the bar's top, its own ground (its page's color, or the card's)
    /// behind its strip, so no strip floats on the glass over a card. Between the panes the glass shows down to the
    /// window's frame, and the bar has no fill of its own across them. Borderless and edge to edge, the panes meet the
    /// bar in a straight line as before.
    private var splitJoinsBar: Bool { showsTopBar && tiles != nil && topBarInset > 0 && !isEmpty }

    /// Whether the card of the pane at `index` reaches up under the bar: a page alone under a bar in its color, or in
    /// split view framed, a pane whose strip is up in the bar (not one enlarged over the rest).
    private func joinsBar(_ index: Int) -> Bool {
        guard tiles != nil else { return index == 0 && paintsTopBar }
        guard splitJoinsBar, paneCards.indices.contains(index) else { return false }
        return cardsForBar.contains { $0 === paneCards[index] }
    }

    /// The page card's own frame for the pane at `index`, `pane`: joined to the bar (`joinsBar`), it reaches up to
    /// the bar's top.
    private func cardViewFrame(_ pane: NSRect, at index: Int) -> NSRect {
        guard joinsBar(index) else { return pane }
        return onPixelEdges(Self.joined(pane, barTop: topBarFrame.minY))
    }

    /// `pane` reaching up to `barTop`, the top of the bar it's one card with.
    static func joined(_ pane: NSRect, barTop: CGFloat) -> NSRect {
        let top = min(pane.minY, barTop)
        return NSRect(x: pane.minX, y: top, width: pane.width, height: pane.maxY - top)
    }

    private func layoutCards() {
        let frames = tileFrames
        emptyField.frame = frames[0]
        emptyField.placeField(in: NSRect(origin: .zero, size: frames[0].size))
        paneCards.forEach { $0.isEdgeToEdge = isEdgeToEdge }
        let left = cardViewFrame(frames[0], at: 0)
        let tweening = cardTween?.isRunning == true
        if !tweening { card.frame = left }
        card.band = left.height - frames[0].height
        topBar.pageColor = paintsTopBar ? barColor : nil
        let attached = sidebarVisible && Self.isBorderless
        squareCorners(of: card)
        card.isAttached = attached
        for (i, extra) in extraCards.enumerated() {
            let pane = frames.count > i + 1 ? frames[i + 1] : nil
            squareCorners(of: extra)
            extra.isAttached = attached
            if let pane {
                extra.isHidden = false
                let frame = cardViewFrame(pane, at: i + 1)
                if !tweening { extra.frame = frame }
                extra.band = frame.height - pane.height
            } else {
                extra.isHidden = !leavingCards.contains(ObjectIdentifier(extra))
            }
        }
        let lines = tiles?.dividers(in: cardFrame, gap: paneGap, slop: 2)
        // While a pane is enlarged the lines between the panes rest under the dimming.
        columnHandle.isHidden = lines?.column == nil || zoomedPane != nil
        rowHandle.isHidden = lines?.row == nil || zoomedPane != nil
        if let column = lines?.column { columnHandle.frame = column }
        if let row = lines?.row { rowHandle.frame = row }
        splitDropHint.frame = cardFrame
        if let zoomed = zoomedPane, tiles != nil, paneCards.indices.contains(zoomed) {
            paneCards[zoomed].band = 0
            paneCards[zoomed].frame = zoomFrame
            zoomScrim.frame = cardFrame
        }
        // Going, the card is left as it was, or to the pages' slide carrying it (`settingsCardLeaves`).
        if coverShows {
            settingsCard.isEdgeToEdge = isEdgeToEdge
            squareCorners(of: settingsCard)
            settingsCard.isAttached = sidebarVisible && Self.isBorderless
            let frame = settingsFrame
            // Moving with the pages as the docked sidebar comes or goes, it's left to their slide (`setSidebarVisible`):
            // put in its place by a layout partway, as a tab opened or closed then brings, it jumped there.
            if cardTween?.target(of: settingsCard) == nil { settingsCard.frame = frame }
            settingsCard.band = frame.height - pageAreaFrame.height
            let above = settingsCoversBar
            if let card = subviews.firstIndex(of: settingsCard), let bar = subviews.firstIndex(of: topBar), (card > bar) != above {
                addSubview(settingsCard, positioned: above ? .above : .below, relativeTo: topBar)
            }
            // Out over the page, the sidebar holds Settings' sections the whole time they show: what they open is laid
            // out in the room beside it rather than under it, as far as a slide of the sidebar has come.
            coverContent?.sideInsets = coverRoomNow
        }
        // Reaching up beside the bar, a panel's top row is the bar's row: its title on the address's line.
        let topRow = farPanelReachesBar ? TopBarView.height : nil
        if showsSidePanel, !chatDocked {
            sidePanel.frame = farPanelViewFrame(sidePanelFrame)
            sidePanel.setShape(radius: panelRadius, squareRight: (false, false))
            sidePanel.topRowHeight = topRow ?? ExtensionSidePanelView.headerHeight
        }
        shapeChatPanel()
        if !tweening, let chatPanel = madeChatPanel {
            if chatFloats {
                // Out over the page, or waiting past the far edge; hidden only once it's out of sight there.
                chatPanel.isHidden = !showsChatPanel || (!chatRevealed && !chatTucking)
                if showsChatPanel, !chatTucking { chatPanel.frame = chatRevealed ? floatingChatFrame : tuckedChatFrame }
            } else {
                // Coming with a swipe toward a space where it's open (`peekChat`), it's there already, in its place.
                chatPanel.isHidden = !showsChatPanel && chatPeek?.comes != true && !chatLeavesWithSwitch
                if showsChatPanel { chatPanel.frame = farPanelViewFrame(sidePanelFrame) } else if chatPeek?.comes == true { chatPanel.frame = dockedChatFrame }
            }
        }
        chatResizeHandle.isHidden = !chatDocked || tweening
        if !chatResizeHandle.isHidden {
            chatResizeHandle.frame = chatResizeHandleFrame
            window?.invalidateCursorRects(for: chatResizeHandle)
        }
    }

    /// A panel beside the page is shaped like a page pane: all four corners at its radius.
    private var panelRadius: CGFloat {
        isEdgeToEdge ? 0 : sidebarVisible && Self.isBorderless ? PageCardView.attachedRadius(in: window) : Tokens.Radius.card
    }

    /// The chat's corners and top row, as an extension's panel has them.
    private func shapeChatPanel() {
        madeChatPanel?.setShape(radius: panelRadius)
        madeChatPanel?.topRowHeight = farPanelReachesBar ? TopBarView.height : AIChatPanelView.headerHeight
    }

    /// Shows or hides the chat beside the page. The page gives it room (or takes it back) as the sidebar's does: its
    /// edge moves on every frame, at widths WebKit has drawn, and the chat comes in from the window's edge beside it.
    func setChatShown(_ shown: Bool, animated: Bool, laysOutNow: Bool = true) {
        guard shown != showsChatPanel else { return }
        // Made before anything lays out with it.
        let chatPanel = self.chatPanel
        if chatFloats {
            // Floating, the page keeps its room: the chat comes out over it from the edge (asked for), or waits
            // there tucked away (a tab coming forward with its chat open), or goes.
            defer { onFarPanelChange?() }
            if shown {
                showsChatPanel = true
                chatRevealed = false
                Tokens.Motion.withoutAnimation { chatPanel.frame = tuckedChatFrame }
                if animated { setChatRevealed(true) } else { needsLayout = true }
            } else {
                if chatRevealed, animated { setChatRevealed(false) }
                showsChatPanel = false
                chatRevealed = false
                watchChatPointer(false)
                needsLayout = true
            }
            return
        }
        let opened = dockedChatFrame
        showsChatPanel = shown
        sidePanel.isHidden = !showsSidePanel || chatDocked
        defer { onFarPanelChange?() }
        guard animated, !Tokens.Motion.reduceMotion, window != nil else {
            cardTween?.stop()
            cardTween = nil
            needsLayout = true
            if laysOutNow { layoutSubtreeIfNeeded() }
            return
        }
        // Out past the page area's edge: where it comes in from and goes back to.
        let outside = opened.offsetBy(dx: (sidebarOnRight ? -1 : 1) * (opened.width + paneGap), dy: 0)
        Tokens.Motion.withoutAnimation {
            if shown { chatPanel.frame = outside }
            chatPanel.isHidden = false
        }
        let curve = shown ? Tokens.Motion.edgeSlide : Tokens.Motion.edgeTuck
        let frames = tileFrames
        cardTween?.stop()
        let tween = FrameTween(moves: frames.indices.map { (paneCards[$0], paneCards[$0].frame, cardViewFrame(frames[$0], at: $0)) },
                               duration: curve.duration * Tokens.Motion.debugSlowdown, timing: curve.timing)
        // The chat keeps to the page's edge, wherever the page has got to, and the bar over the page ends where it does.
        tween.onStep = { [weak self] in
            self?.placeChatBesidePage(opened)
            if self?.showsTopBar == true { self?.placeTopBar() }
        }
        cardTween = tween
        if Self.slideWaitsForPage, tiles == nil, card.showsPlainPage, let page = card.webView { tween.followsPage(of: card, page) }
        chatResizeHandle.isHidden = true
        tween.start(on: self) { [weak self] in
            guard let self, self.cardTween === tween else { return }
            self.cardTween = nil
            self.needsLayout = true
            // The pages drawn ahead in them take the cards' new size now, once (`PageCardView.refitWarm`).
            self.paneCards.forEach { $0.needsLayout = true }
        }
        onPagesSlide?(curve.duration * Tokens.Motion.debugSlowdown, curve.timing)
    }

    // MARK: The floating chat

    /// Out over the page: as far in from the window's edges as the slid-out sidebar, at its own width.
    var floatingChatFrame: NSRect {
        let inset = Self.floatingSidebarInset
        let width = min(chatPanelWidth, max(0, bounds.width - inset * 2))
        let out = NSRect(x: bounds.maxX - inset - width, y: bounds.minY + inset, width: width, height: max(0, bounds.height - inset * 2))
        return Self.mirrored(out, in: bounds, if: sidebarOnRight)
    }

    /// Waiting past the far edge, out of sight.
    private var tuckedChatFrame: NSRect {
        let out = floatingChatFrame
        return out.offsetBy(dx: (sidebarOnRight ? -1 : 1) * (out.width + Self.floatingSidebarInset), dy: 0)
    }

    /// The floating chat on its way back past the edge, still drawn until it's there.
    private var chatTucking = false

    /// Docks the chat beside the page or lets it float: the page takes its room back or gives it, and the chat moves to
    /// its new place with it, out over the page while the pointer's on it.
    func setChatFloats(_ floats: Bool) {
        guard floats != chatFloats else { return }
        chatFloats = floats
        if let chatPanel = madeChatPanel {
            let typing = chatPanel.isTyping
            chatPanel.floats = floats
            // Floating, it lies over the bar and the pages; docked, it's a pane among them.
            addSubview(chatPanel, positioned: floats ? .below : .above, relativeTo: floats ? overlay : sidePanel)
            if typing { chatPanel.focus(quoting: nil) }
        }
        onFarPanelChange?()
        guard showsChatPanel, window != nil else { needsLayout = true; return }
        chatRevealed = floats
        if floats {
            chatEdgeReveal.shown(true, at: ProcessInfo.processInfo.systemUptime, settling: Tokens.Motion.edgeSlide.duration)
            watchChatPointer(true)
        } else {
            chatEdgeReveal.shown(false, at: 0, settling: 0)
            watchChatPointer(false)
        }
        let target = floats ? floatingChatFrame : dockedChatFrame
        let curve = floats ? Tokens.Motion.edgeTuck : Tokens.Motion.edgeSlide
        guard !Tokens.Motion.reduceMotion else { needsLayout = true; layoutSubtreeIfNeeded(); return }
        let frames = tileFrames
        cardTween?.stop()
        let tween = FrameTween(moves: frames.indices.map { (paneCards[$0], paneCards[$0].frame, cardViewFrame(frames[$0], at: $0)) },
                               duration: curve.duration * Tokens.Motion.debugSlowdown, timing: curve.timing)
        tween.onStep = { [weak self] in if self?.showsTopBar == true { self?.placeTopBar() } }
        cardTween = tween
        if Self.slideWaitsForPage, tiles == nil, card.showsPlainPage, let page = card.webView { tween.followsPage(of: card, page) }
        chatResizeHandle.isHidden = true
        tween.start(on: self) { [weak self] in
            guard let self, self.cardTween === tween else { return }
            self.cardTween = nil
            self.needsLayout = true
            // The pages drawn ahead in them take the cards' new size now, once (`PageCardView.refitWarm`).
            self.paneCards.forEach { $0.needsLayout = true }
        }
        onPagesSlide?(curve.duration * Tokens.Motion.debugSlowdown, curve.timing)
        let chat = chatPanel
        Tokens.Motion.animate(curve, evenFromKeyboard: true, moves: true) { chat.animator().frame = target }
    }

    /// The floating chat out over the page, or back past the edge: frames final at once, the drawing sliding, as the
    /// slid-out sidebar does.
    func setChatRevealed(_ show: Bool) {
        guard chatFloats, showsChatPanel, show != chatRevealed else { return }
        chatRevealed = show
        // Back past the edge as slowly as the slid-out sidebar goes (`floatingTuck`).
        let curve = show ? Tokens.Motion.edgeSlide : Tokens.Motion.floatingTuck
        let settling = Tokens.Motion.reduceMotion ? 0 : curve.duration * Tokens.Motion.debugSlowdown
        chatEdgeReveal.shown(show, at: ProcessInfo.processInfo.systemUptime, settling: settling)
        watchChatPointer(show)
        let target = show ? floatingChatFrame : tuckedChatFrame
        let offset = chatPanel.frame.minX - target.minX
        chatPanel.isHidden = false
        chatTucking = !show
        let duration = Self.together {
            Tokens.Motion.withoutAnimation { chatPanel.frame = target }
            return Tokens.Motion.slide(chatPanel, fromOffsetX: offset, curve: curve, fromKeyboard: true)
        }
        guard !show else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
            guard let self, !self.chatRevealed else { return }
            self.chatTucking = false
            self.needsLayout = true
        }
    }

    /// The far edge, where the floating chat waits: a strip as narrow as the window's frame there (the page's own
    /// scroll bar runs just inside it), and out past it, below the bar above the page.
    private var chatEdgeZone: SidebarEdgeZone {
        SidebarEdgeZone(bounds: bounds, sidebar: floatingChatFrame, onRight: !sidebarOnRight,
                        reservedTop: showsTopBar ? topBarFrame.maxY - bounds.minY : 0, strip: Tokens.Metric.frameInset)
    }

    private var chatCanComeOut: Bool { chatFloats && showsChatPanel && !chatRevealed && blocksEdgeReveal?() != true }

    /// The pointer met the far edge: decided a breath later, as for the sidebar (`SidebarEdgeReveal`).
    private func pointerAtChatEdge(at time: TimeInterval, speed: CGFloat) {
        guard chatCanComeOut else { return }
        chatEdgeReveal.met(at: time, speed: speed)
        guard chatEdgeTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            MainActor.assumeIsolated { self.decideChatEdge() }
        }
        timer.tolerance = 0.004
        RunLoop.main.add(timer, forMode: .common)
        chatEdgeTimer = timer
    }

    private func decideChatEdge() {
        let open: Bool?
        if let point = pointer, chatCanComeOut {
            open = chatEdgeReveal.decide(at: point, time: ProcessInfo.processInfo.systemUptime, in: chatEdgeZone)
        } else {
            open = false
        }
        guard let open else { return }
        chatEdgeTimer?.invalidate()
        chatEdgeTimer = nil
        if open { setChatRevealed(true) } else { chatEdgeReveal.dismiss() }
    }

    /// While the floating chat is out: the pointer looked at a tenth of a second apart (every frame once it has
    /// left), since a page swallows the moves over it, and back past the edge it goes once the pointer's gone from it.
    private func watchChatPointer(_ on: Bool) {
        chatPointerTimer?.invalidate()
        chatPointerTimer = nil
        guard on else { return }
        let interval = chatEdgeReveal.isLeaving ? 1.0 / 60 : 0.1
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            MainActor.assumeIsolated { self.followChatPointer() }
        }
        timer.tolerance = interval < 0.05 ? 0.004 : interval / 2
        RunLoop.main.add(timer, forMode: .common)
        chatPointerTimer = timer
    }

    private func followChatPointer() {
        guard let point = pointer, chatFloats, chatRevealed else { watchChatPointer(false); return }
        let wasLeaving = chatEdgeReveal.isLeaving
        let held = chatHeld?() == true || NSEvent.pressedMouseButtons != 0 || RunLoop.current.currentMode == .eventTracking
        if chatEdgeReveal.follow(at: point, time: ProcessInfo.processInfo.systemUptime, in: chatEdgeZone, held: held) {
            setChatRevealed(false)
        } else if chatEdgeReveal.isLeaving != wasLeaving {
            watchChatPointer(true)
        }
    }

    /// Docked beside the pages and open: where it is, or would be.
    private var dockedChatFrame: NSRect {
        farPanelViewFrame(Self.farPanelSplit(of: pageAreaFrame, width: chatPanelWidth, gap: paneGap, minimumPage: Self.minimumPaneWidth,
                                             onLeft: sidebarOnRight).panel)
    }

    // MARK: The chat in a switch between spaces

    /// Mid-swipe toward a space where the chat is open and not here, or here and not there (`peekChat`): whether it
    /// comes, and how strongly it shows.
    private var chatPeek: (comes: Bool, opacity: Float)?
    private let chatFadeKey = "chat.switch.opacity"

    /// The chat mid-swipe toward a space where it's open and not here (`comes`: in its place there, that space's
    /// conversation in it), or here and not there: it comes in or goes off as far as the fingers have come, as the
    /// pages do (`peekPanes`). A share of nothing calls it off.
    func peekChat(comes: Bool, share: CGFloat) {
        guard share > 0, !Tokens.Motion.reduceMotion, !chatFloats, comes != showsChatPanel else { endChatPeek(animated: true); return }
        let leaving = PageCardView.SpacePeek.look(at: share, onward: true).leaving.opacity
        let opacity = comes ? 1 - leaving : leaving
        chatPeek = (comes, opacity)
        chatHasLeft()
        Tokens.Motion.withoutAnimation {
            chatPanel.layer?.removeAnimation(forKey: chatFadeKey)
            chatPanel.layer?.opacity = opacity
            if comes {
                chatPanel.frame = dockedChatFrame
                chatPanel.isHidden = false
            }
        }
    }

    /// Whether a swipe has the chat coming (`peekChat`), the conversation it shows already that space's.
    var chatPeekComes: Bool { chatPeek?.comes == true }

    /// The swipe called off: the chat back as it was, there or out of sight, from as far as its look had got.
    func endChatPeek(animated: Bool) {
        guard let peek = chatPeek else { return }
        chatPeek = nil
        let target: Float = peek.comes ? 0 : 1
        let settle = { [weak self] in
            guard let self, self.chatPeek == nil, let chat = self.madeChatPanel, let layer = chat.layer else { return }
            Tokens.Motion.withoutAnimation {
                layer.removeAnimation(forKey: self.chatFadeKey)
                layer.opacity = 1
                if !self.showsChatPanel { chat.isHidden = true }
            }
        }
        guard animated, !Tokens.Motion.reduceMotion, let layer = madeChatPanel?.layer else { settle(); return }
        let curve = Tokens.Motion.swipeSettle
        let length = curve.duration * Tokens.Motion.debugSlowdown * Double(max(abs(target - peek.opacity), 0.2))
        let back = CABasicAnimation(keyPath: "opacity")
        back.fromValue = peek.opacity
        back.toValue = target
        back.duration = length
        back.timingFunction = curve.timing
        back.fillMode = .both
        back.isRemovedOnCompletion = false
        Tokens.Motion.withoutAnimation { layer.opacity = target }
        layer.add(back, forKey: chatFadeKey)
        DispatchQueue.main.asyncAfter(deadline: .now() + length, execute: settle)
    }

    /// The chat going off with a switch between spaces that takes it away: it stays where it was, over the page that
    /// has its room already, until it has faded (`chatGoesWithSwitch`), never in the pages' layout or the bar's.
    private var chatLeavesWithSwitch = false

    /// The chat going with a switch between spaces that takes it away, as the switch starts: from as strong as a
    /// swipe's look had left it, off where it was over what's left of the panes' fade (`leavePanes`). The chat itself
    /// fades, on the render server: nothing is drawn again for it, so the landing costs no frame.
    func chatGoesWithSwitch(whole: TimeInterval) {
        let opacity = chatPeek.map { $0.comes ? 0 : $0.opacity } ?? 1
        chatPeek = nil
        guard let chatPanel = madeChatPanel, let layer = chatPanel.layer else { return }
        layer.removeAnimation(forKey: chatFadeKey)
        guard !Tokens.Motion.reduceMotion, opacity > 0, !chatPanel.isHidden, chatPanel.bounds.width > 0 else {
            Tokens.Motion.withoutAnimation { layer.opacity = 1 }
            return
        }
        chatLeavesWithSwitch = true
        let length = max(PageCardView.leavingFade(whole: whole) * Double(opacity), 0.001)
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = opacity
        fade.toValue = 0
        fade.duration = length
        fade.timingFunction = Tokens.Motion.drawer
        Tokens.Motion.withoutAnimation { layer.opacity = 0 }
        layer.add(fade, forKey: chatFadeKey)
        DispatchQueue.main.asyncAfter(deadline: .now() + length) { [weak self] in self?.chatHasLeft() }
    }

    /// The chat has faded off with a switch: out of sight, whole again for the next time it shows.
    private func chatHasLeft() {
        guard chatLeavesWithSwitch else { return }
        chatLeavesWithSwitch = false
        Tokens.Motion.withoutAnimation {
            madeChatPanel?.layer?.removeAnimation(forKey: chatFadeKey)
            madeChatPanel?.layer?.opacity = 1
            if !showsChatPanel, chatPeek == nil { madeChatPanel?.isHidden = true }
        }
    }

    /// The chat coming with a switch between spaces, once it's there: from as strong as a swipe's look had it (none,
    /// for a switch with no swipe), in over what's left of the panes' fade (`leavePanes`).
    func chatComesWithSwitch(whole: TimeInterval) {
        let opacity = chatPeek.map { $0.comes ? $0.opacity : 0 } ?? 0
        chatPeek = nil
        chatLeavesWithSwitch = false
        guard let layer = chatPanel.layer else { return }
        layer.removeAnimation(forKey: chatFadeKey)
        Tokens.Motion.withoutAnimation { layer.opacity = 1 }
        guard !Tokens.Motion.reduceMotion, opacity < 1 else { return }
        let length = max(PageCardView.leavingFade(whole: whole) * Double(1 - opacity), 0.001)
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = opacity
        fade.toValue = 1
        fade.duration = length
        fade.timingFunction = Tokens.Motion.drawer
        layer.add(fade, forKey: chatFadeKey)
    }

    /// A picture of the chat going with a switch: only a look, never in the way of the pointer.
    private final class SwitchLook: NSImageView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    /// The chat beside the pages as they are now, mid-move: a gap from their far edge, at its open size.
    private func placeChatBesidePage(_ opened: NSRect) {
        let shown = paneCards.filter { !$0.isHidden }.map(\.frame)
        guard !shown.isEmpty else { return }
        var frame = opened
        if sidebarOnRight {
            frame.origin.x = (shown.map(\.minX).min() ?? opened.maxX) - paneGap - opened.width
        } else {
            frame.origin.x = (shown.map(\.maxX).max() ?? opened.minX) + paneGap
        }
        chatPanel.frame = frame
    }

    /// How far the sidebar floats in from the window's edges while it's slid out over the page.
    static let floatingSidebarInset = Tokens.Space.x1

    var sidebarFrame: NSRect {
        Self.sidebarFrame(in: bounds, width: sidebarWidth, visible: sidebarVisible, revealed: sidebarRevealed, onRight: sidebarOnRight)
    }

    /// The sidebar's frame: docked along the window's edge, floating a little in from it while slid out (closer than
    /// the page's frame, as Dia's: it takes nearly the window's height, its traffic lights at its top), or out of
    /// sight past that edge.
    static func sidebarFrame(in bounds: NSRect, width: CGFloat, visible: Bool, revealed: Bool, onRight: Bool) -> NSRect {
        let inset = floatingSidebarInset
        if visible { return mirrored(NSRect(x: bounds.minX, y: bounds.minY, width: width, height: bounds.height), in: bounds, if: onRight) }
        let x = bounds.minX + (revealed ? inset : -width - inset * 4)
        return mirrored(NSRect(x: x, y: bounds.minY + inset, width: width, height: bounds.height - inset * 2), in: bounds, if: onRight)
    }

    /// Where a panel `width` wide goes beside the sidebar, a little way out over the page: right of it, or left of it
    /// when it's on the right (tab previews, the space editor, the icon picker).
    func besideSidebar(width: CGFloat) -> CGFloat {
        let sidebar = sidebarContainer.frame
        return sidebarOnRight ? sidebar.minX - Tokens.Space.x2 - width : sidebar.maxX + Tokens.Space.x2
    }

    /// The resize handle, on the sidebar's page-facing edge.
    /// Glow frame while the sidebar is hidden: the window edge on the sidebar's side.
    static func attentionEdgeFrame(in bounds: NSRect, onRight: Bool) -> NSRect {
        AttentionEdge.frame(forPage: bounds, sidebarOnRight: onRight)
    }

    /// `floating`: on the sidebar slid out over the page, a little in from the window's edges, as long as it is.
    static func resizeHandleFrame(in bounds: NSRect, sidebarWidth: CGFloat, onRight: Bool, floating: Bool = false) -> NSRect {
        let width = Tokens.Metric.resizeHandleWidth
        let inset = floating ? floatingSidebarInset : 0
        return mirrored(NSRect(x: bounds.minX + inset + sidebarWidth - width / 2, y: bounds.minY + inset, width: width,
                               height: bounds.height - inset * 2), in: bounds, if: onRight)
    }

    /// The sidebar's width for a drag of its edge to `x`: how far that is from the window's edge it's on.
    static func reach(of x: CGFloat, in bounds: NSRect, onRight: Bool) -> CGFloat { onRight ? bounds.maxX - x : x - bounds.minX }

    /// The slid-out sidebar's width for a drag of its edge `reach` from the window's edge: it floats in from that
    /// edge, so its edge stays under the pointer; between its narrowest and widest, on the grid.
    static func floatingWidth(forReach reach: CGFloat) -> CGFloat {
        Tokens.Space.snap(min(max(reach - floatingSidebarInset, Tokens.Metric.sidebarMinWidth), Tokens.Metric.sidebarMaxWidth))
    }

    /// The handle on the sidebar's edge by the page, docked or slid out over it; with the sidebar out of sight, only
    /// through a drag that closed it, so it can be dragged back out.
    private func placeResizeHandle() {
        let floats = isSidebarFloatingVisible
        let frame = Self.resizeHandleFrame(in: bounds, sidebarWidth: sidebarWidth, onRight: sidebarOnRight, floating: floats)
        let hidden = !sidebarVisible && !floats && !isDraggingSidebarEdge
        guard frame != resizeHandle.frame || hidden != resizeHandle.isHidden else { return }
        resizeHandle.frame = frame
        resizeHandle.isHidden = hidden
        // Its cursor rect where it is now: it moves while hidden (from the docked place to the slid-out sidebar's edge as
        // that comes out) and then shows, and the rect is asked for again here rather than left to AppKit to notice.
        window?.invalidateCursorRects(for: resizeHandle)
    }

    /// Where the glass needs to be: only what you can see through. With the page meeting the sidebar, that's the
    /// sidebar alone; the page covers the rest, and a live blur under it would cost the window server a fresh blur
    /// of the whole window every frame the page changes (a video, an animation). Otherwise the whole window.
    override var glassFrame: NSRect {
        // Edge to edge under the bar above the page, only the bar shows the frame, as in Kavoom Mini.
        if showsTopBar, isEdgeToEdge, !card.isHidden { return topBarFrame }
        // Beside the sidebar too, the frame shows along the top and the side: glass under all of it.
        if showsTopBar { return bounds }
        // A split view's seam between its two pages shows the frame: glass under all of it then.
        guard sidebarVisible, card.isAttached, !card.isHidden,
              extraCards.allSatisfy({ $0.isHidden || $0.alphaValue == 0 }) else { return bounds }
        return Self.mirrored(NSRect(x: 0, y: 0, width: min(bounds.width, sidebarWidth + max(Tokens.Radius.attached, PageCardView.attachedRadius(in: window)) * 2), height: bounds.height),
                             in: bounds, if: sidebarOnRight)
    }

    /// Set while something opaque with glass of its own covers the whole window (the tab overview): the window's
    /// glass rests and the pages under it are hidden, so neither costs anything while out of sight.
    var glassCovered = false {
        didSet {
            guard oldValue != glassCovered else { return }
            paneCards.forEach { $0.isCoveredOver = glassCovered }
            refreshGlassOcclusion()
        }
    }

    /// Nothing to see through: the page runs edge to edge, or the tab overview covers the window with its own glass.
    override var glassIsCovered: Bool { (isEdgeToEdge && (!showsTopBar || paintsTopBar) && !card.isHidden) || glassCovered }

    override func layout() {
        super.layout()
        placeStrips(animated: false)
        layoutCards()
        layoutTopBar()
        sidebarContainer.frame = sidebarHeldUnder ?? sidebarFrame
        sidebarContainer.isFloating = (!sidebarVisible && !leavesDocked) || arrivesDocked
        // Docked beside the bar above the page, the sidebar's top row stays on the bar's middle line.
        sidebarContainer.sidebar.topRowDrop = sidebarTopRowDrop
        placeResizeHandle()
        // With the sidebar hidden, the glow goes on the window edge, not at the resize handle, which would sit inside
        // the page.
        attentionEdge.frame = Self.attentionEdgeFrame(in: bounds, onRight: sidebarOnRight)
        let waiting = waitingTabs
        attentionEdge.waiting = waiting.count
        attentionEdge.isHidden = sidebarVisible || waiting.isEmpty
        overlay.frame = bounds
        onLayoutChange?()
    }

    /// Full screen with the frame on: the page runs edge to edge while the sidebar is hidden, so the frame comes and
    /// goes with the sidebar, and the bar above the page moves down and up by its inset as it does.
    private var frameComesWithSidebar: Bool { !Self.isBorderless && window?.styleMask.contains(.fullScreen) == true }

    /// Tabs with a waiting question that nothing shows (background tab, hidden window); the glow is for them.
    private var waitingTabs: [Tab] {
        guard let tabs = (window?.windowController as? BrowserWindowController)?.tabManager.allTabs else { return [] }
        let host = window?.windowController as? PromptHost
        let visible = window?.isVisible == true
        return tabs.filter { PendingQuestions.waits(tabID: $0.id, isFront: host?.promptShows($0) ?? false, windowVisible: visible) }
    }

    /// How far down the docked sidebar's top row sits, to stay on the middle line of the bar above the page. Not
    /// where the frame comes and goes with the sidebar: there the row would move as the sidebar is shown, and its
    /// toggle, the one thing you reach for in that corner, stays where it is with the sidebar hidden.
    var sidebarTopRowDrop: CGFloat {
        showsTopBar && barHoldsAddress && !sidebarContainer.isFloating && !frameComesWithSidebar ? topBarFrame.minY : 0
    }

    private func layoutTopBar() {
        guard showsTopBar else { return }
        let page = pageAreaFrame
        placeTopBar()
        // Beside it, the sidebar's favorites and tabs start where the page does.
        if sidebarVisible { sidebarContainer.sidebar.contentTop = page.minY - sidebarFrame.minY }
    }

    /// The address's end is over the page's card, the bar being its top, beside a docked panel too (the bar ends
    /// where it starts, `farPanelReachesBar`). In split view framed, the panes' cards are the bar's top as a single
    /// page's is: the sidebar's toggle keeps as far in from the first one's edge as from a single page's, and stays
    /// put between them.
    private var addressEndsOnCard: Bool { paintsTopBar || splitJoinsBar }

    /// In split view framed, the sidebar's toggle lies on the card of the pane at its end of the bar: its ink reads on
    /// that card's ground, the page's color or the card's own.
    private func refreshToggleGround() {
        let cards = splitJoinsBar ? cardsForBar : []
        topBar.toggleGround = (topBar.sidebarOnRight ? cards.last : cards.first).map { $0.barColor ?? Tokens.Color.cardBackground }
        topBar.menuGround = cards.last.map { $0.barColor ?? Tokens.Color.cardBackground }
    }

    /// The bar's controls run from the page's left edge to its right: at the frame's inset, or just inside the
    /// window's edges when the page meets them.
    private func placeTopBar() {
        let bar = topBarSlideFrame ?? topBarFrame
        topBar.frame = bar
        topBar.rowTop = topBarFrame.minY - bar.minY
        // Beside a panel reaching up next to the bar, the page ends a gap before the bar does (mid-move too).
        var page = pageAreaFrame
        if farPanelReachesBar, shownFarPanel != nil, topBarSlideFrame == nil {
            if sidebarOnRight {
                page.size.width = page.maxX - min(page.maxX, bar.minX + paneGap)
                page.origin.x = min(page.maxX, bar.minX + paneGap)
            } else {
                page.size.width = max(0, min(page.maxX, bar.maxX - paneGap) - page.minX)
            }
        }
        (topBar.leadingInset, topBar.trailingInset) = TopBarView.insets(bar: bar, page: page, window: bounds, onCard: addressEndsOnCard)
        topBar.cardEdge = addressEndsOnCard && !card.isAttached ? Tokens.Metric.hairline : 0
        // Center the site pill over the page, as in split panes.
        topBar.addressCenter = page.midX - bar.minX
        let frames = tileFrames
        let over = liftedCards.map { lifted in paneCards.firstIndex { $0 === lifted }.flatMap { frames.indices.contains($0) ? frames[$0] : nil } ?? frames[0] }
        topBar.setStrips(liftedCards.map(\.header), panes: over.map { ($0.minX - bar.minX)...max($0.minX, $0.maxX) - bar.minX })
        for lifted in liftedCards { lifted.header.isOnCard = splitJoinsBar }
        topBar.stripInset = TopBarView.edgeInset(page: cardFrame, window: bounds)
        refreshToggleGround()
    }

    // MARK: Split view under the bar

    /// The cards whose strips are up in the bar's row now.
    private var liftedCards: [PageCardView] = []
    private var stripFades = 0

    /// Under the bar above the page, a split's strips are the bar: each pane's moves up into the bar's row, over its
    /// pane, and the bar's own back, forward, reload and address, which would belong to neither page, step aside.
    /// Stacked, the top pane's goes up; the bottom one keeps its own on its card. In a tile group, the panes along
    /// the top, left to right. A pane enlarged over the rest takes its strip with it, on its card.
    private var cardsForBar: [PageCardView] {
        guard showsTopBar, tiles != nil else { return [] }
        let frames = tileFrames, top = cardFrame.minY
        return frames.indices.filter { frames[$0].minY <= top + 0.5 && $0 != zoomedPane }.sorted { frames[$0].minX < frames[$1].minX }.map { paneCards[$0] }
    }

    /// Whether the bar's own controls have stepped aside for the panes' strips: in split view under the bar, also
    /// while the zoomed pane (stacked, the top one) has taken the only strip up there back to its card.
    private(set) var stripsInBar = false

    /// Moves the strips up into the bar or gives them back to their cards. Into a split or out of one, the bar holds
    /// still and its own controls and the strips cross-fade in place as the panes slide (the first pane's back, forward
    /// and reload come in where the bar's were); anything else changes at once.
    private func placeStrips(animated: Bool) {
        let cards = cardsForBar
        // A split's pages each have their own controls: the bar's stay out the whole time, zoomed or not.
        let stepsAside = showsTopBar && tiles != nil
        guard cards != liftedCards || stepsAside != stripsInBar else { return }
        let entering = stepsAside && !stripsInBar, leaving = !stepsAside && stripsInBar
        liftedCards = cards
        stripsInBar = stepsAside
        stripFades += 1
        let fade = stripFades
        for card in cards { card.liftsHeader = true }
        placeTopBar()
        let given = paneCards.filter { $0.liftsHeader && !cards.contains($0) }
        let own = topBar.ownControls
        guard animated, entering || leaving, window != nil, !Tokens.Motion.reduceMotion else {
            Tokens.Motion.withoutAnimation {
                given.forEach { $0.liftsHeader = false }
                cards.forEach { $0.header.alphaValue = $0.headerAlpha }
                own.forEach { $0.alphaValue = 1; $0.isHidden = stepsAside }
            }
            return
        }
        Tokens.Motion.withoutAnimation {
            if entering { cards.forEach { $0.header.alphaValue = 0 } } else { own.forEach { $0.alphaValue = 0; $0.isHidden = false } }
            topBar.layoutSubtreeIfNeeded()
        }
        Tokens.Motion.animate(Tokens.Motion.snappy, evenFromKeyboard: true, {
            for card in cards { card.header.animator().alphaValue = card.headerAlpha }
            for card in given { card.header.animator().alphaValue = 0 }
            for view in own { view.animator().alphaValue = entering ? 0 : 1 }
        }, completion: {
            // Not if another change took over meanwhile: that one settles it.
            guard self.stripFades == fade else { return }
            given.forEach { $0.liftsHeader = false }
            if entering { own.forEach { $0.isHidden = true; $0.alphaValue = 1 } }
        })
    }

    /// Where a click picks a pane in split view: the pane, and its strip up in the bar.
    var paneTargets: (left: NSRect, right: NSRect?) {
        let targets = tileTargets
        return (targets[0], targets.count > 1 ? targets[1] : nil)
    }

    /// The same for every pane, in the group's order.
    var tileTargets: [NSRect] {
        let frames = tileFrames
        guard stripsInBar else { return frames }
        let top = topBarFrame.minY
        return frames.indices.map { i in
            let pane = frames[i]
            guard liftedCards.contains(where: { $0 === paneCards[i] }) else { return pane }
            return NSRect(x: pane.minX, y: top, width: pane.width, height: pane.maxY - top)
        }
    }

    /// While the sidebar slides, the bar holds still over both where it was and where it's going, and only its
    /// controls move: a view gliding inside one that's moving too can't keep them in step.
    private var topBarSlideFrame: NSRect?
    private var topBarSlides = 0

    /// Under the bar above the page, the sidebar leaves as it sat, part of the window's frame like the bar, rather
    /// than as a floating card whose edge would cut across the bar; it floats once it's out of sight.
    private var leavesDocked = false

    /// While the docked sidebar comes or goes, it holds its docked place under the page, and the page slides over it
    /// or off it, as Dia's does. Nil otherwise.
    private var sidebarHeldUnder: NSRect?

    /// The sidebar back to its own place and above the page again (where it floats out over it).
    private func releaseHeldSidebar() {
        guard sidebarHeldUnder != nil else { return }
        sidebarHeldUnder = nil
        // Drawn live again: above the page it can float out, its frosted glass showing what's behind it.
        sidebarContainer.layer?.shouldRasterize = false
        sidebarContainer.layer?.removeAnimation(forKey: "opacity")
        sidebarContainer.alphaValue = 1
        addSubview(sidebarContainer, positioned: .above, relativeTo: attentionEdge)
        needsLayout = true
    }

    func setSidebarVisible(_ visible: Bool, animated: Bool) {
        guard visible != sidebarVisible else { return }
        perfMark("dock \(visible ? "show" : "hide")")
        // Docked from where it floated out: it keeps its own ground as the page slides out from under it, rather than
        // turning to see-through glass at once with the page still beneath.
        arrivesDocked = visible && sidebarRevealed && animated && !Tokens.Motion.reduceMotion
        let oldSidebar = sidebarContainer.frame
        let oldBar = topBar.frame, oldControls = topBar.controlPositions
        topBarSlides += 1
        let slide = topBarSlides
        // Settings over the pages, where they are now and the room they leave the sidebar out over them: they move on
        // from there with the pages.
        dropCoverRoomGlide()
        let coverFrom = coverShows ? (frame: settingsCard.frame, room: coverContent?.sideInsets ?? (0, 0)) : nil
        sidebarVisible = visible
        sidebarRevealed = false
        watchPointer(false)
        leavesDocked = !visible && animated && !Tokens.Motion.reduceMotion
        sidebarContainer.isFloating = (!visible && !leavesDocked) || arrivesDocked
        // It slides however it was asked for, the keyboard included: where the sidebar went is worth seeing.
        guard animated, !Tokens.Motion.reduceMotion else {
            needsLayout = true
            layoutSubtreeIfNeeded()
            return
        }
        // The page card resizes with AppKit's animator; the sidebar slides on the render server.
        let targetSidebar = visible ? sidebarFrame
            : Self.mirrored(NSRect(x: -sidebarWidth, y: 0, width: sidebarWidth, height: bounds.height), in: bounds, if: sidebarOnRight)
        // The move and the slide that covers it reach the screen together (`Self.together`).
        let curve = visible ? Tokens.Motion.edgeSlide : Tokens.Motion.edgeTuck
        let duration: TimeInterval
        if arrivesDocked {
            releaseHeldSidebar()
            duration = Self.together {
                Tokens.Motion.withoutAnimation { sidebarContainer.frame = targetSidebar }
                // A drawer: out in `drawerIn`, back in `drawerOut`, on the drawer curve, the page and bar with it.
                return Tokens.Motion.slide(sidebarContainer, fromOffsetX: oldSidebar.minX - targetSidebar.minX, curve: curve, fromKeyboard: true)
            }
        } else {
            // Docked to hidden and back: the sidebar stays put under the page, which slides over it or off it.
            let docked = Self.sidebarFrame(in: bounds, width: sidebarWidth, visible: true, revealed: false, onRight: sidebarOnRight)
            sidebarContainer.layer?.removeAllAnimations()
            Tokens.Motion.withoutAnimation { sidebarContainer.frame = docked }
            if sidebarHeldUnder == nil { addSubview(sidebarContainer, positioned: .below, relativeTo: paneCards.first ?? card) }
            sidebarHeldUnder = docked
            // Under a page you can see through (a new tab's, on the glass), the sidebar fades as it's covered rather
            // than showing under it, and comes back in as it's uncovered.
            if visible { sidebarContainer.alphaValue = 0 }
            duration = curve.duration
        }
        if showsTopBar, duration > 0 {
            topBarSlideFrame = (topBarSlideFrame ?? oldBar).union(topBarFrame)
            placeTopBar()
        }
        // Its lists as pictures of themselves while they fade or slide (`SidebarView.rasterizeWhileFading`); held
        // under the page and fading as one, the whole docked sidebar too (no frosted glass in it then, nothing that
        // has to show what's behind it live).
        if duration > 0 {
            sidebarContainer.sidebar.rasterizeWhileFading()
            if sidebarHeldUnder != nil, !sidebarContainer.isFloating, let layer = sidebarContainer.layer {
                layer.rasterizationScale = sidebarContainer.pixelScale
                layer.shouldRasterize = true
            }
        }
        onSlide?(duration, curve.timing)
        // Borderless: the corners square off as the page grows to the window's edges, and round again as it shrinks.
        // Beside the sidebar, borderless, the page rounds like the window's corner; floating, like a card.
        for pageCard in paneCards + (coverFrom != nil ? [settingsCard] : []) {
            squareCorners(of: pageCard)
            pageCard.isAttached = visible && Self.isBorderless
            pageCard.setEdgeToEdge(isEdgeToEdge, duration: duration)
        }
        refreshGlassOcclusion()
        // The bar's controls and the page move as one: nothing in the bar jumps to its new place.
        if topBarSlideFrame != nil { topBar.slideControls(from: oldControls, curve: curve) }
        // The pages are resized on every frame of the slide rather than once, so what's on them is laid out at each
        // width on the way and keeps up with the sidebar instead of jumping when it lands.
        let frames = tileFrames
        cardTween?.stop()
        var moves: [(NSView, NSRect, NSRect)] = frames.indices.map { (paneCards[$0], paneCards[$0].frame, cardViewFrame(frames[$0], at: $0)) }
        // Settings' card over them moves with them, Settings laid out at each width on the way as a page is. Left to
        // layout, it jumped to its new place whenever a layout came: partway, when a tab was opened or closed meanwhile,
        // or as the slide ended.
        if let coverFrom { moves.append((settingsCard, coverFrom.frame, settingsFrame)) }
        let tween = FrameTween(moves: moves, duration: curve.duration * Tokens.Motion.debugSlowdown, timing: curve.timing)
        cardTween = tween
        if let coverFrom {
            // Docked from out over them, what's on the card keeps to the sidebar's edge as it slides the little way to
            // the window's, the card shrinking out from under it. The page under the card can't be seen: it moves on
            // every frame with the card rather than waiting for its draws.
            coverRoomGlide = (coverFrom.room, coverRoomAtRest, tween)
            tween.onStep = { [weak self] in self?.placeCoverRoom() }
        } else if Self.slideWaitsForPage, tiles == nil, card.showsPlainPage, let page = card.webView {
            tween.followsPage(of: card, page)
        }
        // The sidebar held under the page goes back above it only once the page has finished moving, which can
        // outlast the curve while WebKit catches up.
        tween.start(on: self) { [weak self] in
            guard let self, self.cardTween === tween else { return }
            self.cardTween = nil
            perfMark("dock tween end")
            self.paneCards.forEach { $0.needsLayout = true }
            if self.arrivesDocked {
                self.arrivesDocked = false
                self.sidebarContainer.isFloating = !self.sidebarVisible && !self.leavesDocked
            }
            if self.topBarSlides == slide { self.releaseHeldSidebar() }
            self.needsLayout = true
        }
        Tokens.Motion.animate(curve, evenFromKeyboard: true, moves: true, {
            if self.topBarSlideFrame == nil, self.showsTopBar { self.topBar.animator().frame = self.topBarFrame }
            if self.sidebarHeldUnder != nil { self.sidebarContainer.animator().alphaValue = visible ? 1 : 0 }
        }, completion: {
            self.leavesDocked = false
            if self.topBarSlides == slide {
                self.sidebarContainer.sidebar.endFadeRasterizing()
                self.sidebarContainer.layer?.shouldRasterize = false
            }
            // Not if another slide took over meanwhile: that one ends it.
            if self.topBarSlides == slide, self.topBarSlideFrame != nil { self.topBarSlideFrame = nil }
            self.needsLayout = true
        })
    }

    /// The card takes each width only once WebKit has drawn the page at it (`FrameTween.followsPage`).
    nonisolated(unsafe) static var slideWaitsForPage = true

    /// Once WebKit has drawn what the page has been asked for so far.
    static func afterNextDraw(of page: WKWebView, _ done: @escaping () -> Void) {
        let selector = NSSelectorFromString("_doAfterNextPresentationUpdate:")
        guard page.responds(to: selector) else { DispatchQueue.main.async(execute: done); return }
        (page as? BrowserWebView)?.goesOn()
        let block: @convention(block) () -> Void = { DispatchQueue.main.async(execute: done) }
        page.perform(selector, with: block)
    }

    /// Moves the sidebar to the window's other edge (Settings › Appearance › Sidebar on the right). Frames are final
    /// at once; the sidebar slides across on the render server while the pages glide over to their new places and
    /// the bar's controls with them, as the sidebar's show and hide moves them. A slid-out sidebar tucks away first.
    func setSidebarOnRight(_ onRight: Bool, animated: Bool) {
        guard onRight != sidebarOnRight else { return }
        if sidebarRevealed { reveal(false) }
        let oldSidebar = sidebarContainer.frame
        let oldCards = paneCards.map(\.frame)
        let farPanel: NSView? = showsChatPanel ? chatPanel : showsSidePanel ? sidePanel : nil
        let oldFar = farPanel?.frame
        // Settings over the pages, chosen there, cross with them rather than jumping to the other side ahead of them.
        let oldCover = coverShows ? settingsCard.frame : nil
        let oldBar = topBar.frame, oldControls = topBar.controlPositions
        topBarSlides += 1
        let slide = topBarSlides
        sidebarOnRight = onRight
        window?.invalidateCursorRects(for: resizeHandle)
        needsLayout = true
        layoutSubtreeIfNeeded()
        refreshGlassFrame()
        refreshGlassOcclusion()
        guard animated, sidebarVisible, !Tokens.Motion.reduceMotion, window != nil else { onSlide?(0, Tokens.Motion.gentle.timing); return }
        let curve = Tokens.Motion.gentle
        let duration = Tokens.Motion.slide(sidebarContainer, fromOffsetX: oldSidebar.minX - sidebarContainer.frame.minX, curve: curve, fromKeyboard: true)
        onSlide?(duration, curve.timing)
        if showsTopBar, duration > 0 {
            topBarSlideFrame = oldBar.union(topBarFrame)
            placeTopBar()
            topBar.slideControls(from: oldControls, curve: curve)
        }
        let cards = paneCards, frames = cards.map(\.frame)
        let farFrame = farPanel?.frame
        let coverFrame = settingsCard.frame
        Tokens.Motion.withoutAnimation {
            for (card, old) in zip(cards, oldCards) where !card.isHidden && !old.isEmpty { card.frame = old }
            if let farPanel, let oldFar { farPanel.frame = oldFar }
            if let oldCover { settingsCard.frame = oldCover }
        }
        Tokens.Motion.animate(curve, evenFromKeyboard: true, moves: true, {
            for (card, frame) in zip(cards, frames) where !card.isHidden { card.animator().frame = frame }
            // The panel on the far side crosses to the new far side with them.
            if let farPanel, let farFrame { farPanel.animator().frame = farFrame }
            if oldCover != nil { self.settingsCard.animator().frame = coverFrame }
        }, completion: {
            if self.topBarSlideFrame != nil, self.topBarSlides == slide { self.topBarSlideFrame = nil }
            self.needsLayout = true
        })
    }

    // MARK: Edge reveal

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        trackingArea = area
    }

    /// The sidebar's edge of the window as the pointer meets it while the sidebar is hidden: where the pointer brings
    /// the sidebar out and where it keeps it out, worked out in one place (`SidebarEdgeZone`).
    private var edgeZone: SidebarEdgeZone {
        // The bar's strip at the window's left edge holds the traffic lights while the sidebar is hidden: reaching
        // for them there leaves the sidebar be, so they don't move off into it under the pointer. (A sidebar on the
        // right comes out at the other edge, clear of them.)
        let lights = showsTopBar && !sidebarVisible && !sidebarOnRight ? topBarFrame.maxY : 0
        let out = Self.sidebarFrame(in: bounds, width: sidebarWidth, visible: false, revealed: true, onRight: sidebarOnRight)
        return SidebarEdgeZone(bounds: bounds, sidebar: out, onRight: sidebarOnRight, reservedTop: lights)
    }

    /// Where the pointer is now, in this view's terms, whatever event is being handled and wherever the pointer is
    /// on screen, outside the window included.
    var pointer: NSPoint? {
        #if DEBUG
        if let debugPointer { return debugPointer }
        #endif
        return window.map { convert($0.mouseLocationOutsideOfEventStream, from: nil) }
    }

    /// The pointer at the edge, over time: whether it meant to bring the sidebar out, decided once, and when it has
    /// left it again (`SidebarEdgeReveal`).
    private var edgeReveal = SidebarEdgeReveal()
    /// The last moved event's time and speed, to tell how fast the pointer met the edge.
    private var lastMoveTime: TimeInterval = 0
    private var lastMoveSpeed: CGFloat = 0

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        // Toward the sidebar's edge, in points a second. From the event's own movement rather than its place: at the
        // screen's edge the pointer stops, but the hand's push still shows.
        let elapsed = event.timestamp - lastMoveTime
        lastMoveSpeed = elapsed > 0 && elapsed < 0.1 ? (sidebarOnRight ? event.deltaX : -event.deltaX) / max(elapsed, 1.0 / 240) : 0
        lastMoveTime = event.timestamp
        let point = convert(event.locationInWindow, from: nil)
        if edgeZone.opens(at: point) { pointerAtEdge(at: event.timestamp, speed: lastMoveSpeed) }
        // The far edge, for the floating chat: toward it is the other way.
        if chatFloats, chatEdgeZone.opens(at: point) {
            let speed = elapsed > 0 && elapsed < 0.1 ? (sidebarOnRight ? -event.deltaX : event.deltaX) / max(elapsed, 1.0 / 240) : 0
            pointerAtChatEdge(at: event.timestamp, speed: speed)
        }
    }

    /// The speed of the last moved event, if it came just now: entering and leaving carry none of their own.
    private func recentSpeed(at time: TimeInterval) -> CGFloat { time - lastMoveTime < 0.05 ? lastMoveSpeed : 0 }

    /// Leaving through the sidebar's edge of the window counts too: a quick move may never land a moved event
    /// inside the edge strip, and may be out past the edge's reach by the time the window hears it leave. Where it
    /// goes in the moment after decides (`pointerAtEdge`): nothing more comes from out there.
    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        if edgeZone.meetsLeaving(at: convert(event.locationInWindow, from: nil)) { pointerAtEdge(at: event.timestamp, speed: recentSpeed(at: event.timestamp)) }
        if chatFloats, chatEdgeZone.meetsLeaving(at: convert(event.locationInWindow, from: nil)) { pointerAtChatEdge(at: event.timestamp, speed: 0) }
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        if edgeZone.opens(at: convert(event.locationInWindow, from: nil)) { pointerAtEdge(at: event.timestamp, speed: recentSpeed(at: event.timestamp)) }
        if chatFloats, chatEdgeZone.opens(at: convert(event.locationInWindow, from: nil)) { pointerAtChatEdge(at: event.timestamp, speed: 0) }
    }

    /// Looks at the pointer every frame in the moment after it meets the edge, outside the window too, where no
    /// events come, until `edgeReveal` has decided.
    private var edgeTimer: Timer?

    /// The hidden sidebar's edge, step by step (met, decided, tucked away and why), in the Mac's own log, so a
    /// flicker on someone's Mac can be read afterward: `log show --predicate 'category == "sidebar-edge"'`. Positions
    /// and timings only, a few lines each time the sidebar comes or goes.
    static let edgeLog = Logger(subsystem: "com.mbezruchko.mn", category: "sidebar-edge")
    /// Whether the window's sidebar edge lies on its screen's edge, where the pointer stops (for the log).
    private var windowMeetsScreenEdge: Bool {
        guard let window, let screen = window.screen else { return false }
        return sidebarOnRight ? abs(window.frame.maxX - screen.frame.maxX) < 2 : abs(window.frame.minX - screen.frame.minX) < 2
    }

    private func pointerAtEdge(at time: TimeInterval, speed: CGFloat) {
        guard !sidebarVisible, !sidebarRevealed, blocksEdgeReveal?() != true else { return }
        if case .hidden = edgeReveal.phase, let p = pointer {
            Self.edgeLog.notice("met x=\(Int(p.x), privacy: .public) y=\(Int(p.y), privacy: .public) speed=\(Int(speed), privacy: .public) w=\(Int(self.bounds.width), privacy: .public) screenEdge=\(self.windowMeetsScreenEdge, privacy: .public)")
        }
        edgeReveal.met(at: time, speed: speed)
        guard edgeTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            MainActor.assumeIsolated { self.decideEdge() }
        }
        timer.tolerance = 0.004
        RunLoop.main.add(timer, forMode: .common)
        edgeTimer = timer
    }

    private func decideEdge() {
        // Something may have opened over the window in the meantime (⌘L with the pointer resting here).
        let open: Bool?
        if let point = pointer, !sidebarVisible, !sidebarRevealed, blocksEdgeReveal?() != true {
            open = edgeReveal.decide(at: point, time: ProcessInfo.processInfo.systemUptime, in: edgeZone)
        } else {
            open = false
        }
        guard let open else { return }
        Self.edgeLog.notice("decided \(open ? "open" : "stay hidden", privacy: .public) at x=\(Int(self.pointer?.x ?? -1), privacy: .public)")
        edgeTimer?.invalidate()
        edgeTimer = nil
        if open { reveal(true) } else { edgeReveal.dismiss() }
    }

    private var pointerTimer: Timer?
    private var pointerObservers: [NSObjectProtocol] = []

    /// While the sidebar floats, follow the pointer itself: web views swallow mouse-moved events,
    /// and nothing arrives at all once the pointer is outside the window.
    private func watchPointer(_ on: Bool) {
        pointerTimer?.invalidate()
        pointerTimer = nil
        pointerObservers.forEach(NotificationCenter.default.removeObserver)
        pointerObservers = []
        guard on, let window else { return }
        // How closely to follow depends on whether you're using this window, so it's rechecked whenever that changes.
        let app: [Notification.Name] = [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification]
        let own: [Notification.Name] = [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification, NSWindow.didChangeOcclusionStateNotification]
        for (names, object) in [(app, nil as NSWindow?), (own, window)] {
            for name in names {
                pointerObservers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.pacePointer() }
                })
            }
        }
        pacePointer()
    }

    /// Every frame while you're using the window, so the sidebar hides the moment you leave it. Otherwise a
    /// look twice a second is plenty to tuck it away, and none at all while the window can't be seen.
    private func pacePointer() {
        pointerTimer?.invalidate()
        pointerTimer = nil
        guard let window, !sidebarVisible, sidebarRevealed, window.occlusionState.contains(.visible) else { return }
        // Every frame only once the pointer has left, to time the hide exactly; while it rests on the sidebar a tenth of
        // a second is quick enough to notice it leave, and doesn't wake the Mac sixty times a second meanwhile.
        let attentive = NSApp.isActive && window.isKeyWindow
        let interval = !attentive ? 0.5 : !edgeReveal.isLeaving ? 0.1 : 1.0 / 60
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] timer in
            // The view went away while the sidebar floated: nothing left to follow for.
            guard let self else { timer.invalidate(); return }
            MainActor.assumeIsolated { self.followPointer() }
        }
        timer.tolerance = interval < 0.05 ? 0.004 : interval / 2
        RunLoop.main.add(timer, forMode: .common)
        pointerTimer = timer
    }

    isolated deinit {
        pointerTimer?.invalidate()
        edgeTimer?.invalidate()
        chatEdgeTimer?.invalidate()
        chatPointerTimer?.invalidate()
        pointerObservers.forEach(NotificationCenter.default.removeObserver)
        if let borderlessToken { NotificationCenter.default.removeObserver(borderlessToken) }
    }

    private func followPointer() {
        guard let point = pointer, !sidebarVisible, sidebarRevealed else { watchPointer(false); return }
        let wasLeaving = edgeReveal.isLeaving
        // A menu open (the menu bar's View, say, to dock it) holds it out too: the pointer went there on purpose.
        let held = isHeld || NSEvent.pressedMouseButtons != 0 || RunLoop.current.currentMode == .eventTracking
        if edgeReveal.follow(at: point, time: ProcessInfo.processInfo.systemUptime, in: edgeZone, held: held) {
            let zone = edgeZone
            Self.edgeLog.notice("tuck at x=\(Int(point.x), privacy: .public) y=\(Int(point.y), privacy: .public) keeps=\(zone.keeps(at: point), privacy: .public) past=\(zone.isPast(point), privacy: .public) sidebar=\(Int(zone.sidebar.minX), privacy: .public)-\(Int(zone.sidebar.maxX), privacy: .public) active=\(NSApp.isActive, privacy: .public)")
            reveal(false)
        } else if edgeReveal.isLeaving != wasLeaving {
            pacePointer()
        }
    }

    /// Something carried in the window (a pane, `PaneDrag`) has come to the hidden sidebar's edge: out it comes, for
    /// what's carried to go into its list, as the pointer meeting that edge brings it. Along the bar too: a pane
    /// carried there isn't reaching for the traffic lights. Out, it stays while the button is held (`followPointer`).
    func revealForCarry(at windowPoint: NSPoint) {
        guard !sidebarVisible, !sidebarRevealed, blocksEdgeReveal?() != true else { return }
        let out = Self.sidebarFrame(in: bounds, width: sidebarWidth, visible: false, revealed: true, onRight: sidebarOnRight)
        let zone = SidebarEdgeZone(bounds: bounds, sidebar: out, onRight: sidebarOnRight, reservedTop: 0)
        guard zone.opens(at: convert(windowPoint, from: nil)) else { return }
        reveal(true)
    }

    func reveal(_ show: Bool) {
        guard !sidebarVisible, show != sidebarRevealed else { return }
        if !show && isHeld { return }
        if show { releaseHeldSidebar() }
        Self.edgeLog.notice("reveal \(show ? "out" : "in", privacy: .public)")
        let old = sidebarContainer.frame
        #if DEBUG
        revealMeter.begin(show ? "out" : "in", in: self)
        #endif
        // Settings make room beside it as it comes out over them, and take it back as it goes, from the room they have
        // now (`glideCoverRoom`). Closing with them, it's theirs no more: they fade where they were.
        let roomBefore = coverShows ? coverContent?.sideInsets : nil
        sidebarRevealed = show
        // Its edge can be dragged out there too, as the docked one's: the handle comes out and goes with it.
        placeResizeHandle()
        let curve = show ? Tokens.Motion.edgeSlide : Tokens.Motion.floatingTuck
        // Out, it slides all the way before the pointer can send it back: one slide, never cut short and begun again.
        let slide = Tokens.Motion.reduceMotion ? Tokens.Motion.crossfade * Tokens.Motion.debugSlowdown : curve.duration
        edgeReveal.shown(show, at: ProcessInfo.processInfo.systemUptime, settling: slide)
        watchPointer(show)
        let target = sidebarFrame
        // Once its frame is where it's going: what it now covers under a pointer that hasn't moved goes dark, and what
        // it leaves lights up again.
        defer { if let pointer { refreshHoverUnderSidebar(at: convert(pointer, to: nil)) } }
        // Frames are final at once; only the drawing slides, the card whole (its glass, color, shadow and rows) as one
        // layer, with nothing laid out on the way. The real traffic lights can't follow, so a picture of them rides
        // inside the sidebar until the slide ends.
        let offset = old.minX - target.minX
        if Tokens.Motion.reduceMotion {
            Self.together {
                Tokens.Motion.withoutAnimation { sidebarContainer.frame = target }
                Self.crossfadeReveal(sidebarContainer, show: show, from: offset)
            }
            if let roomBefore { glideCoverRoom(from: roomBefore, duration: 0, timing: curve.timing) }
            onSlide?(0, curve.timing)
            return
        }
        sidebarContainer.layer?.removeAnimation(forKey: Self.revealFadeKey)
        let duration = Self.together {
            Tokens.Motion.withoutAnimation { sidebarContainer.frame = target }
            return Tokens.Motion.slide(sidebarContainer, fromOffsetX: offset, curve: curve)
        }
        perfMark("reveal \(show ? "out" : "in") dur=\(duration)")
        if let roomBefore { glideCoverRoom(from: roomBefore, duration: duration, timing: curve.timing) }
        onSlide?(duration, curve.timing)
    }

    /// Changes that must reach the screen in one go: a view moved to where it's headed and the slide that shows it
    /// traveling there. `withoutAnimation` commits on its own, so without an outer transaction the move reached the
    /// screen a frame before its slide, and the sidebar showed for one frame where it was going (out or gone) before
    /// sliding: the flash of it opening, closing and opening again.
    @discardableResult
    static func together<T>(_ changes: () -> T) -> T {
        CATransaction.begin()
        defer { CATransaction.commit() }
        return changes()
    }

    static let revealFadeKey = "revealFade"

    /// Reduce Motion: the sidebar comes out and goes back without traveling, fading in where it lands, or out where it
    /// was (`offset` back from where its frame now is, out of sight) before it's gone.
    static func crossfadeReveal(_ view: NSView, show: Bool, from offset: CGFloat) {
        guard let layer = view.layer else { return }
        layer.removeAnimation(forKey: "slide")
        let duration = Tokens.Motion.crossfade * Tokens.Motion.debugSlowdown
        let fade = CABasicAnimation(keyPath: "opacity")
        // From where a fade under way is; otherwise from nothing coming out, from whole going back.
        let fading = layer.animation(forKey: revealFadeKey) != nil
        fade.fromValue = fading ? layer.presentation()?.opacity ?? 1 : (show ? 0 : 1)
        fade.toValue = show ? 1 : 0
        let group = CAAnimationGroup()
        if show {
            group.animations = [fade]
        } else {
            // Held where it was while it fades, then gone to where its frame already is.
            let stay = CABasicAnimation(keyPath: "transform.translation.x")
            stay.fromValue = offset
            stay.toValue = offset
            group.animations = [fade, stay]
        }
        group.duration = duration
        group.timingFunction = Tokens.Motion.easeOut
        group.fillMode = .backwards
        Tokens.Motion.withoutAnimation { layer.opacity = 1 }
        layer.add(group, forKey: revealFadeKey)
    }

    /// True while the sidebar is in its floating, slid-in state.
    var isSidebarFloatingVisible: Bool { !sidebarVisible && sidebarRevealed }

    /// The controls at `windowPoint` (in the window's terms) take their hover again, the bar's glass with them, as the
    /// slid-out sidebar comes or goes over them or the pointer crosses its edge: under it they're dark, out from under
    /// it they light up (`isCovered`). Their tracking areas fire through the sidebar, by where they are, so none of that
    /// reaches them. The same as the pointer comes onto a resize handle's strip or leaves it (`ResizeHandle`), which
    /// covers them too. Only views that hold the point are looked at, as only they can be hovered; the sidebar's own
    /// controls keep their own hover.
    private func refreshHoverUnderSidebar(at windowPoint: NSPoint) {
        func refresh(_ view: NSView) {
            guard !view.isHidden, view.bounds.contains(view.convert(windowPoint, from: nil)) else { return }
            (view as? InteractiveView)?.refreshHover(at: windowPoint)
            view.subviews.forEach(refresh)
        }
        subviews.filter { $0 !== sidebarContainer }.forEach(refresh)
        if !topBar.isHidden { topBar.refreshHoveredCapsule(atWindowPoint: windowPoint) }
    }

    #if DEBUG
    /// Testing builds: how evenly the frames come while the sidebar slides out or back (debug.log).
    private let revealMeter = DeskMeter("reveal")

    /// Testing builds: the pointer counts as here (top-down, in the window's terms; left of the window is negative),
    /// wherever the real one is.
    private var debugPointer: NSPoint?

    /// Testing builds: the pointer moves to `point` (nil: back to the real one), as the edge sees it.
    func debugEdgePointer(_ point: NSPoint?) {
        let now = ProcessInfo.processInfo.systemUptime
        // As fast as it came from the last place it was put, toward the sidebar's edge.
        var speed: CGFloat = 0
        if let point, let last = debugPointer, now - debugPointerTime < 0.1 {
            speed = (sidebarOnRight ? point.x - last.x : last.x - point.x) / max(now - debugPointerTime, 1.0 / 240)
        }
        // Leaving the window counts as its exited event would: out past the reach already, after a quick move.
        let leaves = debugPointer.map { bounds.contains($0) } ?? true
        debugPointer = point
        debugPointerTime = now
        if let point, edgeZone.opens(at: point) || (leaves && !bounds.contains(point) && edgeZone.meetsLeaving(at: point)) {
            pointerAtEdge(at: now, speed: speed)
        }
        // The floating chat's edge, on the far side.
        if chatFloats, let point, chatEdgeZone.opens(at: point) { pointerAtChatEdge(at: now, speed: 0) }
    }
    private var debugPointerTime: TimeInterval = 0

    /// Testing builds: a drag on the sidebar's edge, step by step ("begin", an x, "end"), as the handle reports it.
    func debugEdgeDrag(_ step: String) {
        switch step {
        case "begin": resizeHandle.onBegin?()
        case "end": resizeHandle.onEnd?()
        default: if let x = Double(step) { resizeHandle.onDrag?(CGFloat(x)) }
        }
    }
    #endif
}

/// The sidebar's edge of a window whose sidebar is hidden, as the pointer meets it: where the pointer brings the
/// sidebar out (`opens`), and where it keeps it out once it's there (`keeps`). Both read the same shape, so they
/// can't disagree: wherever the pointer opens the sidebar, it also keeps it. Top-down, in the window's own terms, and
/// the pointer may be anywhere on screen, outside the window included. Worked out for a sidebar on the left, as the
/// window's frames are; on the right it's the same shape turned over the window's middle.
struct SidebarEdgeZone: Equatable {
    /// The window's whole area.
    var bounds: NSRect
    /// Where the sidebar sits once it's out.
    var sidebar: NSRect
    /// The sidebar is along the window's right edge.
    var onRight = false
    /// A strip along the top, measured from the window's top, where the edge doesn't open the sidebar: the bar above
    /// the page keeps the traffic lights there.
    var reservedTop: CGFloat = 0
    /// How far out past the window's edge the pointer still counts as at it. Further out it's somewhere else: on
    /// the desktop, or on the display beside this one.
    var reach: CGFloat = Tokens.Metric.edgeRevealReach
    /// How far in from the window's edge the strip that opens it reaches.
    var strip: CGFloat = Tokens.Metric.edgeRevealWidth

    /// The point, and the sidebar, as they'd be with the sidebar on the left.
    private func turned(_ point: NSPoint) -> NSPoint {
        onRight ? NSPoint(x: bounds.minX + bounds.maxX - point.x, y: point.y) : point
    }
    private var turnedSidebar: NSRect { BrowserRootView.mirrored(sidebar, in: bounds, if: onRight) }

    /// The strip just inside the window's edge ends here.
    private var stripEnd: CGFloat { bounds.minX + strip }

    /// Level with the window, and no further out past its edge than the reach.
    private func isBeside(_ point: NSPoint) -> Bool {
        point.y >= bounds.minY && point.y <= bounds.maxY && point.x >= bounds.minX - reach
    }

    /// At the sidebar's edge of the window: in the strip just inside it, or just out past it.
    func opens(at point: NSPoint) -> Bool {
        let point = turned(point)
        return isBeside(point) && point.x <= stripEnd && point.y >= bounds.minY + reservedTop
    }

    /// On the sidebar, a little around it, or past it toward the window's edge as far as the edge reaches: that's
    /// where the pointer went to summon it. The whole strip counts, so the pointer that opened it never lets it go by standing still.
    func keeps(at point: NSPoint) -> Bool {
        let point = turned(point), sidebar = turnedSidebar
        return sidebar.insetBy(dx: -Tokens.Space.x1, dy: -Tokens.Space.x1).contains(point)
            || (isBeside(point) && point.x <= max(stripEnd, sidebar.minX))
    }

    /// Out past the sidebar's edge of the window, level with it, further than the reach: where a quick move to the
    /// edge carries on for a moment before the hand brings it back, or where it goes on its way to the next display.
    func isPast(_ point: NSPoint) -> Bool {
        let point = turned(point)
        return point.x < bounds.minX - reach && point.y >= bounds.minY && point.y <= bounds.maxY
    }

    /// Leaving the window here meets the edge: through the strip, or out past the reach already, as a quick move
    /// leaves it, the window hearing nothing of it between one moved event inside and the next one far out.
    func meetsLeaving(at point: NSPoint) -> Bool {
        opens(at: point) || (isPast(point) && point.y >= bounds.minY + reservedTop)
    }
}

/// The hidden sidebar's edge over time, as the pointer meets it and leaves it: whether it meant to bring the sidebar
/// out, decided once, and then one slide out that nothing cuts short. Times are seconds, on any one clock.
///
/// It decides a breath after the pointer met the edge (`grace`), so touching it and coming straight back to the page
/// (a web app's own list along that side) leaves the sidebar be. A quick move counts as meaning it: it may run on
/// past the edge for a moment and come back (`comeBack`), or, stopped by the screen's edge, bounce back onto where
/// the sidebar lands, and either way the sidebar comes out once. Gone on past the edge to the next display, it
/// stays hidden. Once out, it waits for the slide to end before the pointer can send it back, and out past the edge
/// the pointer has as long again to come back.
struct SidebarEdgeReveal: Equatable {
    enum Phase: Equatable {
        case hidden
        /// The pointer met the edge at `since`; `flick`: it came quickly.
        case deciding(since: TimeInterval, flick: Bool)
        /// Out, sliding until `settles`; `leftAt`: when the pointer left it, while it's on its way back.
        case out(settles: TimeInterval, leftAt: TimeInterval?)
    }

    private(set) var phase = Phase.hidden
    /// How long the pointer at the edge waits before the sidebar comes out: just long enough that brushing past it
    /// and straight back leaves it be, and short enough that reaching for it feels immediate.
    static let grace: TimeInterval = 0.06
    /// How long a pointer that ran out past the edge's reach has to come back to it.
    static let comeBack: TimeInterval = 0.4
    /// Points a second toward the edge: a move at least this quick into it means it, as a flick.
    static let flickSpeed: CGFloat = 1200

    /// The pointer met the edge. Meeting it again while deciding keeps the first moment, and a quick arrival.
    mutating func met(at time: TimeInterval, speed: CGFloat) {
        let flick = speed >= Self.flickSpeed
        if case let .deciding(since, wasFlick) = phase {
            phase = .deciding(since: since, flick: wasFlick || flick)
        } else {
            phase = .deciding(since: time, flick: flick)
        }
    }

    /// While deciding, with the pointer at `point`: true to bring the sidebar out, false to leave it hidden, nil to
    /// look again a frame later.
    func decide(at point: NSPoint, time: TimeInterval, in zone: SidebarEdgeZone) -> Bool? {
        guard case let .deciding(since, flick) = phase else { return false }
        let waited = time - since >= Self.grace
        if zone.opens(at: point) { return waited ? true : nil }
        if zone.isPast(point) { return time - since < Self.comeBack ? nil : false }
        if flick, zone.keeps(at: point) { return waited ? true : nil }
        return false
    }

    /// It decided against it, or something else took over.
    mutating func dismiss() {
        if case .deciding = phase { phase = .hidden }
    }

    /// The sidebar came out (sliding for `settling`) or went back, by the pointer or any other way.
    mutating func shown(_ out: Bool, at time: TimeInterval, settling: TimeInterval) {
        phase = out ? .out(settles: time + settling, leftAt: nil) : .hidden
    }

    /// The pointer has left the sidebar, and it's about to go back.
    var isLeaving: Bool {
        if case .out(_, leftAt: .some) = phase { return true }
        return false
    }

    /// While it's out, with the pointer at `point`: true once it should go back. `held`: something keeps it out (a
    /// menu from it, a button pressed). Off toward the page it goes back at once; out past the edge it waits as long
    /// as a quick move has to come back (`comeBack`), since the move that brought it out may still be running on out
    /// there when the slide ends, and the hand on its way back.
    mutating func follow(at point: NSPoint, time: TimeInterval, in zone: SidebarEdgeZone, held: Bool) -> Bool {
        guard case let .out(settles, leftAt) = phase else { return false }
        if time < settles || held || zone.keeps(at: point) {
            phase = .out(settles: settles, leftAt: nil)
            return false
        }
        guard let leftAt else {
            phase = .out(settles: settles, leftAt: time)
            return false
        }
        return time - leftAt > (zone.isPast(point) ? Self.comeBack : Tokens.Motion.edgeHideDelay)
    }
}

/// A full-size layer for floating UI that lets clicks fall through where it has nothing.
final class PassthroughView: NSView {
    nonisolated override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }
}

/// Shown while a tab is dragged over the page: where it would open, beside what's there (`TileDrop`): a half or a
/// quarter of the page, or in place of a page that can't split again.
final class SplitDropHint: NSView {
    private let zone = ColorView()
    /// What the hint says, on a toast's pill so it reads over any page, kept clear of what the pointer carries.
    private let pill = FloatingPanelView()
    private let label = Label("", font: Tokens.Font.body(.medium), color: Tokens.Color.textPrimary)
    /// The pointer, in this view's terms, while something is carried over the page: the label keeps out from under
    /// the picture that hangs below it.
    private var pointer: CGPoint?
    /// Where a drop now would go, in this view's terms (it covers the page area); nil while it's not over the page.
    private(set) var drop: TileDrop?

    override init(frame: NSRect) {
        super.init(frame: frame)
        zone.wantsLayer = true
        zone.layer?.cornerRadius = Tokens.Radius.card
        zone.layer?.cornerCurve = .continuous
        zone.layer?.borderWidth = 2
        addSubview(zone)
        pill.radius = Tokens.Metric.toastHeight / 2
        // Laid out with the pill, inside its surface, as a toast lays out its label.
        pill.onLayout = { [weak self] in self?.layoutLabel() }
        pill.addSubview(label)
        addSubview(pill)
        label.alignment = .center
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError() }

    nonisolated override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Where a pane dragged by its strip would go now (`PaneMove`), in this view's terms; nil while it would stay.
    private(set) var move: PaneMove?

    func show(_ drop: TileDrop?) {
        guard drop != self.drop || move != nil else { return }
        self.drop = drop
        move = nil
        present(drop?.frame, title: drop.map { Self.title(for: $0.kind) })
    }

    /// The same hint for a pane picked up by its strip: where it lands, the same zone, named for the move.
    func show(move: PaneMove?) {
        guard move != self.move || drop != nil else { return }
        self.move = move
        drop = nil
        present(move?.frame, title: move.map { Self.title(forMove: $0.kind) })
    }

    private func present(_ frame: CGRect?, title: String?) {
        isHidden = frame == nil
        guard let frame else { return }
        let target = frame.insetBy(dx: Tokens.Space.x2, dy: Tokens.Space.x2)
        zone.color = Tokens.Color.accent.withAlphaComponent(0.16)
        zone.layer?.borderColor = cgColor(Tokens.Color.accent.withAlphaComponent(0.6))
        label.stringValue = title ?? ""
        let place = labelFrame(in: target)
        Tokens.Motion.animate(Tokens.Motion.feedback, moves: true) {
            self.zone.animator().frame = target
            self.pill.animator().frame = place
        }
        if zone.frame.isEmpty { zone.frame = target }
        if pill.frame.isEmpty { pill.frame = place }
        pill.needsLayout = true
    }

    /// The pointer moved (a window point; nil: nothing carried): the label moves out of its way if it has to.
    func follow(_ windowPoint: NSPoint?) {
        pointer = windowPoint.map { convert($0, from: nil) }
        guard !isHidden, !zone.frame.isEmpty else { return }
        let place = labelFrame(in: zone.frame)
        guard place != pill.frame else { return }
        Tokens.Motion.animate(Tokens.Motion.feedback, moves: true) { self.pill.animator().frame = place }
    }

    /// The label's pill in `zone`: centered across it, near its top, or near its bottom while the pointer is in its
    /// upper half, as what's carried hangs below the pointer.
    private func labelFrame(in zone: CGRect) -> CGRect {
        let h = Tokens.Metric.toastHeight, inset = Tokens.Space.x4
        // A few points in hand, as a field's text keeps before it cuts.
        let w = min(ceil(label.inkWidth) + Tokens.Space.x2 + inset * 2, max(0, zone.width - inset * 2))
        // Clear of a pane's strip at the top, so the pane's address still shows.
        let strip = PaneHeaderView.height(matchingBar: (superview as? BrowserRootView)?.showsTopBar ?? false)
        let top = zone.minY + strip + Tokens.Space.x3
        let high = pointer.map { $0.y < zone.midY } ?? false
        let y = high ? max(top, zone.maxY - inset - h) : min(top, max(zone.minY, zone.maxY - inset - h))
        return CGRect(x: round(zone.midX - w / 2), y: round(y), width: w, height: h)
    }

    private func layoutLabel() {
        let h = label.lineHeight
        label.frame = NSRect(x: Tokens.Space.x4 - Label.inset, y: (pill.bounds.height - h) / 2,
                             width: max(0, pill.bounds.width - Tokens.Space.x4 * 2 + Label.inset * 2), height: h)
    }

    /// What the hint says over where the page would open.
    static func title(for kind: TileDrop.Kind) -> String {
        guard case .place(let region, _) = kind else {
            return String(localized: "Open Here", comment: "Shown over a page of a split view while a tab is dragged there: the tab opens in that page's place, and the page goes back to being a tab of its own.")
        }
        return switch region {
        case .left: String(localized: "Open on the Left", comment: "Shown over the left half of the page while a link or tab is dragged there, to open it in a split view.")
        case .right: String(localized: "Open on the Right", comment: "Shown over the right half of the page while a link or tab is dragged there, to open it in a split view.")
        case .top: String(localized: "Open at the Top", comment: "Shown over the top half of the page while a tab is dragged there, to open it in a split view, above the page.")
        case .bottom: String(localized: "Open at the Bottom", comment: "Shown over the bottom half of the page while a tab is dragged there, to open it in a split view, below the page.")
        case .topLeft: String(localized: "Open Top Left", comment: "Shown over the top left quarter of the page while a tab is dragged there, to open it there in a split view.")
        case .topRight: String(localized: "Open Top Right", comment: "Shown over the top right quarter of the page while a tab is dragged there, to open it there in a split view.")
        case .bottomLeft: String(localized: "Open Bottom Left", comment: "Shown over the bottom left quarter of the page while a tab is dragged there, to open it there in a split view.")
        case .bottomRight: String(localized: "Open Bottom Right", comment: "Shown over the bottom right quarter of the page while a tab is dragged there, to open it there in a split view.")
        }
    }

    /// Where a drop at a window point would go beside the panes on screen (`shape`, nil for a page alone, `gap`
    /// apart), or nil if it isn't over the page.
    func drop(at windowPoint: NSPoint, shape: TileShape?, gap: CGFloat) -> TileDrop? {
        let p = convert(windowPoint, from: nil)
        // Beside a page alone, the halves meet in the middle, as they always did.
        return TileDrop.target(at: p, in: bounds, shape: shape, gap: shape == nil ? 0 : gap)
    }

    /// Where the pane at `index` of the group on screen would go, let go at a window point; nil where it stays.
    func move(moving index: Int, at windowPoint: NSPoint, shape: TileShape, gap: CGFloat) -> PaneMove? {
        PaneMove.target(moving: index, at: convert(windowPoint, from: nil), in: bounds, shape: shape, gap: gap)
    }

    /// What the hint says over where a pane would go.
    static func title(forMove kind: PaneMove.Kind) -> String {
        guard case .place(let region, _) = kind else {
            return String(localized: "Swap Places", comment: "Shown over a page of a split view while another page of it is dragged there by its strip: the two trade places.")
        }
        return switch region {
        case .left: String(localized: "Move to the Left", comment: "Shown over the left half of the page while a page of a split view is dragged there by its strip.")
        case .right: String(localized: "Move to the Right", comment: "Shown over the right half of the page while a page of a split view is dragged there by its strip.")
        case .top: String(localized: "Move to the Top", comment: "Shown over the top half of the page while a page of a split view is dragged there by its strip.")
        case .bottom: String(localized: "Move to the Bottom", comment: "Shown over the bottom half of the page while a page of a split view is dragged there by its strip.")
        case .topLeft: String(localized: "Move Top Left", comment: "Shown over the top left quarter of the page while a page of a split view is dragged there by its strip.")
        case .topRight: String(localized: "Move Top Right", comment: "Shown over the top right quarter of the page while a page of a split view is dragged there by its strip.")
        case .bottomLeft: String(localized: "Move Bottom Left", comment: "Shown over the bottom left quarter of the page while a page of a split view is dragged there by its strip.")
        case .bottomRight: String(localized: "Move Bottom Right", comment: "Shown over the bottom right quarter of the page while a page of a split view is dragged there by its strip.")
        }
    }
}


/// What a space with no tabs shows on its empty page card: the wordmark lightly engraved into it. The letters' floor is a
/// shade darker, their upper wall casts a soft shadow inside them, and their lower rim catches a thin line of light,
/// so it reads as pressed in on any color, black and white included. Nothing to click or dismiss; ⌘T and the
/// sidebar's New Tab are where a tab comes from.
final class EmptySpaceMark: NSView {
    /// Margin for the text shadow on pictures, so it isn't clipped.
    static let margin: CGFloat = 6
    static let size = NSSize(width: 48 * WordmarkView.aspect + margin * 2, height: 48 + margin * 2)
    /// On a space picture (`EmptyPageBackdrop`) the engraving isn't legible, so the text draws white with a soft shadow
    /// (`Color.markOnPicture`).
    var onPicture = false { didSet { if onPicture != oldValue { needsDisplay = true } } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError() }
    nonisolated override var isFlipped: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }
    override func layout() { super.layout(); needsDisplay = true }

    /// Where the wordmark goes on a page with no tab, `page` in its view's terms: in the middle, or with a new tab's
    /// page on, just above where the command bar's field sits there.
    static func frame(in page: NSRect, flipped: Bool) -> NSRect {
        guard NewTabPageView.isOn else {
            return NSRect(x: round(page.midX - size.width / 2), y: round(page.midY - size.height / 2), width: size.width, height: size.height)
        }
        let gap = Tokens.Metric.commandBarFieldHeight / 2 + Tokens.Space.x6 - margin
        let y = flipped ? page.midY - gap - size.height : page.midY + gap
        return NSRect(x: round(page.midX - size.width / 2), y: round(y), width: size.width, height: size.height)
    }

    /// The wordmark as it's drawn now, as a picture, for a switch between spaces to take with the page it's on.
    func picture() -> NSImage? {
        guard bounds.width > 0, bounds.height > 0, let rep = bitmapImageRepForCachingDisplay(in: bounds) else { return nil }
        cacheDisplay(in: bounds, to: rep)
        let image = NSImage(size: bounds.size)
        image.addRepresentation(rep)
        return image
    }

    /// The engraved wordmark (not the one for a picture) in `appearance`, for another space's empty page mid-swipe.
    static func picture(in appearance: NSAppearance) -> NSImage? {
        let mark = EmptySpaceMark(frame: NSRect(origin: .zero, size: size))
        mark.appearance = appearance
        return mark.picture()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        // A dark space has little to shade, so light carries the cut; a light one has little to light, so shade does.
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let ink = WordmarkView.outline(in: bounds.insetBy(dx: 2 + Self.margin, dy: 2 + Self.margin))
        if onPicture {
            var fill = NSColor.white.cgColor, shade = NSColor.black.cgColor
            effectiveAppearance.performAsCurrentDrawingAppearance {
                fill = Tokens.Color.markOnPicture.cgColor
                shade = Tokens.Color.markOnPictureShadow.cgColor
            }
            context.saveGState()
            context.setShadow(offset: CGSize(width: 0, height: -Tokens.Shadow.liftDrop), blur: Tokens.Shadow.liftRadius, color: shade)
            context.addPath(ink)
            context.setFillColor(fill)
            context.fillPath()
            context.restoreGState()
            return
        }
        let below = CGMutablePath(); below.addPath(ink, transform: CGAffineTransform(translationX: 0, y: -1))

        // The rim of light under each letter: the outline nudged down, less the letters themselves.
        context.saveGState()
        context.addPath(below.subtracting(ink))
        context.setFillColor(NSColor.white.withAlphaComponent(dark ? 0.2 : 0.75).cgColor)
        context.fillPath()
        context.restoreGState()

        // The floor: a shade darker than a light surface; on a dark one, darker can't show, so it takes a breath of light.
        context.saveGState()
        context.addPath(ink)
        context.setFillColor((dark ? NSColor.white.withAlphaComponent(0.07) : NSColor.black.withAlphaComponent(0.025)).cgColor)
        context.fillPath()
        context.restoreGState()

        // The upper wall's shadow, inside the letters: everything but the letters casts it, clipped to them.
        context.saveGState()
        context.addPath(ink); context.clip()
        let surround = CGMutablePath(); surround.addRect(bounds.insetBy(dx: -20, dy: -20)); surround.addPath(ink)
        context.setShadow(offset: CGSize(width: 0, height: -1.2), blur: 1.4,
                          color: NSColor.black.withAlphaComponent(dark ? 0.6 : 0.13).cgColor)
        context.addPath(surround)
        context.setFillColor(NSColor.black.cgColor)
        context.fillPath(using: .evenOdd)
        context.restoreGState()
    }
}

/// Moves views' frames on every screen refresh along a curve, instead of handing the move to the render server, so
/// they stay real views the whole way (a page's card beside the sliding sidebar).
@MainActor
final class FrameTween: NSObject {
    private let moves: [(view: NSView, from: NSRect, to: NSRect)]
    let duration: TimeInterval
    private let curve: (x1: Double, y1: Double, x2: Double, y2: Double)
    private var startTime: CFTimeInterval?
    private var link: CADisplayLink?
    private var completion: (() -> Void)?
    var isRunning: Bool { link != nil }
    /// A page alone in its card: each width is drawn by WebKit before the card takes it (`followsPage`).
    private var page: (card: PageCardView, view: WKWebView)?
    /// The card's next frame, waiting for its page to be drawn at that width, and since when.
    private var pending: (frame: NSRect, since: CFTimeInterval)?
    private var reachedEnd = false
    /// How far along its curve the move has come, 0 to 1, as of its last step: for what changes with it without being
    /// a frame (the room Settings leave the sidebar, `BrowserRootView.coverRoomGlide`).
    private(set) var fraction: CGFloat = 0
    /// Cleared once the page misses `drawDeadline`: for the rest of the slide the card moves on every frame and the
    /// page catches up, as Chrome's does. A light page draws a width in about 9 ms; a heavy one (a long Wikipedia
    /// article) takes over 100, and waiting for it moved the card in a few big jumps.
    private var followsDraws = true
    private static let drawDeadline: CFTimeInterval = 0.012
    /// After each move of the views: what keeps to them (the chat beside the page) is placed again.
    var onStep: (() -> Void)?

    /// The card moves only to widths its page has been drawn at. WebKit lays a page out a frame or two after its
    /// view changes size; a card resized on every frame showed the page drawn for an older width, its content running
    /// ahead with the card's edge and swinging back. Here the page gets each width first, inside the card as it is
    /// (from its leading edge, so what's drawn doesn't move), and the card follows once WebKit has drawn it.
    func followsPage(of card: PageCardView, _ view: WKWebView) { page = (card, view) }

    /// Where it takes `view` while it runs; nil once it has stopped, or for a view it doesn't move. Layout leaves such a
    /// view's frame to it.
    func target(of view: NSView) -> NSRect? {
        guard isRunning else { return nil }
        return moves.first { $0.view === view }?.to
    }

    init(moves: [(NSView, NSRect, NSRect)], duration: TimeInterval, timing: CAMediaTimingFunction) {
        self.moves = moves.map { (view: $0.0, from: $0.1, to: $0.2) }
        self.duration = max(duration, 0.001)
        var a: [Float] = [0, 0], b: [Float] = [0, 0]
        timing.getControlPoint(at: 1, values: &a)
        timing.getControlPoint(at: 2, values: &b)
        curve = (Double(a[0]), Double(a[1]), Double(b[0]), Double(b[1]))
    }

    func start(on view: NSView, completion: @escaping () -> Void) {
        self.completion = completion
        let link = view.displayLink(target: self, selector: #selector(step(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func stop() {
        link?.invalidate()
        link = nil
        page?.card.heldWidth = nil
        pending = nil
    }

    @objc private func step(_ link: CADisplayLink) { step(at: CACurrentMediaTime()) }

    /// One step, at `now`: the display link's on each frame, or one a test takes it to.
    func step(at now: CFTimeInterval) {
        if startTime == nil { startTime = now }
        if page != nil, moves.count == 1 {
            if let pending {
                if now - pending.since < Self.drawDeadline { return }
                applyPending(askingNext: false)
                followsDraws = false
            }
            advancePage(at: now)
            return
        }
        let time = elapsed(at: now)
        fraction = CGFloat(progress(at: time))
        for move in moves { move.view.frame = frame(move, at: time) }
        onStep?()
        guard time >= 1 else { return }
        finish()
    }

    private func elapsed(at now: CFTimeInterval) -> Double { min(1, (now - (startTime ?? now)) / duration) }

    private func frame(_ move: (view: NSView, from: NSRect, to: NSRect), at time: Double) -> NSRect {
        let p = CGFloat(progress(at: time)), f = move.from, t = move.to
        // On whole points at 100%, as always; at another interface size a point isn't whole pixels (2.2 at 110%), and
        // a frame rounded to points sat off the pixels the window's own layout puts it on: each step the page was
        // sized twice, by the slide and by the layout, a fraction of a pixel apart, and laid out again for each.
        let grid = abs((move.view.superview?.pointScale ?? 1) - 1) < 0.001 ? 1 : (move.view.superview?.pixelScale ?? 1)
        // What doesn't move is left exactly as the layout has it (the page's height as the sidebar slides): rounded
        // here, it came out a fraction of a pixel off the layout's and the page was sized back and forth every step.
        func step(_ from: CGFloat, _ to: CGFloat) -> CGFloat {
            if from == to { return grid == 1 ? from.rounded() : to }
            return ((from + (to - from) * p) * grid).rounded() / grid
        }
        return NSRect(x: step(f.minX, t.minX), y: step(f.minY, t.minY), width: step(f.width, t.width), height: step(f.height, t.height))
    }

    /// The page's card toward where it should be now: at once, or once its page is drawn at that width.
    private func advancePage(at now: CFTimeInterval) {
        guard let page else { return }
        let time = elapsed(at: now)
        fraction = CGFloat(progress(at: time))
        let target = frame(moves[0], at: time)
        if !followsDraws || abs(target.width - page.card.frame.width) < 0.5 {
            page.card.frame = target
            onStep?()
        } else {
            page.card.heldWidth = target.width
            page.card.layoutSubtreeIfNeeded()
            pending = (target, now)
            BrowserRootView.afterNextDraw(of: page.view) { [weak self] in self?.applyPending(askingNext: true) }
        }
        if time >= 1 { reachedEnd = true }
        if reachedEnd, pending == nil { finish() }
    }

    /// The page has been drawn at the card's next width: the card takes it, the page filling it again. Drawn in time,
    /// the page is asked for the next width straight away rather than at the next display frame, which halved the
    /// slide's pace.
    private func applyPending(askingNext: Bool) {
        guard let page, let next = pending else { return }
        pending = nil
        page.card.frame = next.frame
        page.card.heldWidth = nil
        page.card.layoutSubtreeIfNeeded()
        onStep?()
        if reachedEnd { finish(); return }
        if askingNext, followsDraws, link != nil { advancePage(at: CACurrentMediaTime()) }
    }

    private func finish() {
        guard link != nil else { return }
        stop()
        completion?()
        completion = nil
    }

    /// The cubic Bezier's height where it has come `time` of the way across.
    private func progress(at time: Double) -> Double {
        func bezier(_ s: Double, _ p1: Double, _ p2: Double) -> Double {
            let u = 1 - s
            return 3 * u * u * s * p1 + 3 * u * s * s * p2 + s * s * s
        }
        var low = 0.0, high = 1.0, s = time
        for _ in 0..<24 {
            s = (low + high) / 2
            if bezier(s, curve.x1, curve.x2) < time { low = s } else { high = s }
        }
        return bezier(s, curve.y1, curve.y2)
    }
}
