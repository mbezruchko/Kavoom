import AppKit
import WebKit

/// The web page as a card: rounded, lifted by a hairline and a whisper of shadow, inset from the window or, borderless,
/// meeting its edges.
final class PageCardView: NSView {
    /// The card's face: its rounded shape, its edge and its ground, the page's own color (`ground`). It follows
    /// the card's frame, gliding with it when that's animated (the sidebar coming or going), while the page on it
    /// takes its new size at once, as a website should be laid out only once. So the card narrows and widens in one
    /// piece: the room the page has yet to reach, or has just given up, is the card's own ground, never a hole onto
    /// the window's frame.
    private let surface = FlippedView()
    /// The page's place on the surface: at its final size from the moment the card starts to move.
    private let clip = NSView()
    private let edge = CALayer()
    private(set) weak var webView: WKWebView?
    /// The shown page's holder (`Tab.pageHolder`), borrowed while the card shows it.
    private weak var holder: PageHolder?
    /// In split view, the pane you're working in: its toolbar is at full strength, the other's dims. An outline
    /// would run along the window's own edges where a pane meets them.
    var isFocusedPane = false { didSet { refreshColors() } }
    /// In split view, a pane you're not working in.
    var isUnfocusedPane = false { didSet { refreshColors() } }
    /// In split view each pane gets its own small toolbar.
    let header = PaneHeaderView()
    var showsHeader = false { didSet { if !liftsHeader { header.isHidden = !showsHeader }; needsLayout = true } }
    /// Lent to the bar above the page (`BrowserRootView`): the header sits in the bar's row instead, and the page starts
    /// at the card's top. Given back, it's on the card again.
    var liftsHeader = false {
        didSet {
            guard liftsHeader != oldValue else { return }
            if !liftsHeader {
                header.isInBar = false
                header.isOnCard = false
                header.alphaValue = headerAlpha
                clip.addSubview(header)
                header.isHidden = !showsHeader
            }
            needsLayout = true
        }
    }
    /// The header's strength: dimmed on the pane you're not in.
    var headerAlpha: CGFloat { isUnfocusedPane ? Tokens.Color.unfocusedPaneAlpha : 1 }
    /// Whether the header takes the top of the card.
    private var headerOnCard: Bool { showsHeader && !liftsHeader }
    /// Under the bar above the page, the card's top this tall is the bar's: the page starts under it, and the card's
    /// ground shows there in the page's own color (`ground`), so the bar and the page read as one card: its
    /// corners, edge and shadow are the card's, and it moves with it.
    var band: CGFloat = 0 { didSet { if band != oldValue { needsLayout = true } } }
    /// A hairline across the card where the band ends, the bar's foot over the whole width of the page, as Safari draws
    /// one under its toolbar; in an ink that reads on the bar's color (`barColor`). Over everything the card shows, its
    /// own edge's level, so a switch's pictures and Reader's paper never cover it.
    private let barLine = CALayer()
    /// How long the band takes to go from one color to the next (`refreshBand`); the bar's ink turns partway through it.
    static let bandFade: TimeInterval = 0.4
    /// The curve the band fades on as the page scrolls: gentle at both ends.
    static let bandCurve = CAMediaTimingFunction(controlPoints: 0.3, 0, 0.2, 1)
    /// The band's own fill (`refreshBand`).
    private let bandFill = CALayer()
    #if DEBUG
    /// Whether the band is on its way from one color to another, for the tests.
    var debugBandFades: Bool { bandFill.animation(forKey: "band") != nil }
    #endif
    /// When the fade the band is on ends (`refreshBand`).
    private var bandFadeEnds: CFTimeInterval = 0
    /// The bar's color is the card's again (a swipe was called off or landed): the bar above it takes it.
    /// `fade`: a swipe called off, whose page goes over that long, or another tab's page coming in (`barGoesWithTab`), for
    /// the ink to turn with it; nil, at once.
    var onBarColorChange: ((_ fade: TimeInterval?) -> Void)?
    /// Settings' and History's card (`BrowserRootView.settingsCard`) covers the bar: its band is only room, with no foot.
    var drawsBarLine = true { didSet { if drawsBarLine != oldValue { needsLayout = true } } }
    /// The page's own color (`Tab.pageColor`), for the card's ground and what lies on it. None for a page at a
    /// size of its own: it stands on plain ground, so its edges show.
    var pageColor: NSColor? { pageSize == nil ? (webView as? BrowserWebView)?.owner?.pageColor : nil }
    /// The color the bar above the page takes, as the top of this card: the page's, or around a page at a size of its
    /// own, the ground it stands on, so the bar stays the card's top, as Chrome's device mode keeps its toolbar on it.
    /// The color at the page's top edge as it scrolls (`TopColor`) over the page's own, so the bar follows what's under it.
    /// Another tab's page still out of sight until it has drawn: the last one's, till the two go together (`barStays`).
    var barColor: NSColor? { peekInk ?? barStays ?? (showsNewTabPage ? newTabGround : pageSize != nil ? ground : (webView as? BrowserWebView)?.owner?.barColor) }
    /// The card's color wherever the page isn't: the page's own, so a split's two cards each have theirs; the plain
    /// card's with no page, under what covers it, or around a page at a size of its own.
    /// Around a page at a size of its own, the backdrop a PDF's pages lie on: the page reads as a sheet on it, as a
    /// device's screen does in a responsive view, whatever color the page is.
    private var ground: NSColor {
        if showsNewTabPage { return newTabGround }
        return pageColor ?? (pageSize != nil ? Tokens.Color.pdfBackdrop : Tokens.Color.cardBackground)
    }
    /// A hairline around a page at a size of its own, so its edges show on any backdrop, light page or dark.
    private let pageOutline = ColorView(color: Tokens.Color.cardEdge)
    /// Above a page at a size of its own, shown as itself: the page's look and size (`DeviceToolbar`).
    let deviceToolbar = DeviceToolbar()
    /// A new, empty tab's page (⌘T): Kavoom's own, the space's ground (`newTabGround`) with the wordmark over where the
    /// command bar opens, as Dia's new tab is. A click on it opens the bar again (`onNewTabPageClick`).
    let newTabPage = NewTabPageView()
    var newTabGround: NSColor = Tokens.Color.cardBackground {
        didSet {
            guard newTabGround != oldValue else { return }
            if showsNewTabPage { Tokens.Motion.withoutAnimation { surface.layer?.backgroundColor = cgColor(ground) } }
        }
    }

    /// The new tab's page in another space's ground: cross-faded into it when `animated`, as the window's color is.
    func setNewTabGround(_ color: NSColor, animated: Bool) {
        if animated, showsNewTabPage, color != newTabGround {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = Tokens.Motion.large
            fade.timingFunction = Tokens.Motion.drawer
            newTabPage.layer?.add(fade, forKey: "ground")
            surface.layer?.add(fade, forKey: "ground")
        }
        newTabGround = color
    }
    /// Whether the new tab page draws its field: not while the command bar is open over it.
    var showsNewTabField = true { didSet { newTabPage.field.isHidden = !showsNewTabField } }
    var onNewTabPageClick: (() -> Void)? {
        get { newTabPage.onClick }
        set { newTabPage.onClick = newValue }
    }
    /// The tab shown is new and empty, and nothing covers its page.
    var showsNewTabPage: Bool { NewTabPageView.isOn && (webView as? BrowserWebView)?.owner?.isBlank == true && document == nil && overlay == nil }
    /// The page's part of the card, in the superview's terms: under the band.
    var pageFrame: NSRect { NSRect(x: frame.minX, y: frame.minY + band, width: frame.width, height: max(0, frame.height - band)) }
    /// The page at a size of its own rather than filling the card: in the middle of its room, the card's plain
    /// ground around it. The Web Inspector docks at the card's edge, as in Chrome's device mode, and the page keeps
    /// its size in the middle of what's left (`PageHolder.pageSize`). What covers the page (a PDF, Reader)
    /// fills the room as ever.
    var pageSize: CGSize? {
        didSet {
            guard pageSize != oldValue else { return }
            needsLayout = true
            refreshGround()
        }
    }

    /// Where the page's holder goes in the page's room. No size: all of it. A size: that, plus the room what's
    /// docked beside the page takes, in the middle of the room both ways. A page larger than its room is shown
    /// smaller, whole (`pageFit`); without the view scale to do that, it's cut to the room.
    static func pageRect(content: NSRect, size: CGSize?, docked: NSSize, scales: Bool = false) -> NSRect {
        pageFit(content: content, size: size, docked: docked, scales: scales).frame
    }

    /// The holder's place for a page of `size` in `content`, and the scale the page is shown at: 1 where it fits.
    /// Larger than the room, it's laid out at its own size and shown smaller to fit, as a responsive view in Chrome
    /// or Polypane does, so a desktop width can be checked in a laptop's window. What's docked beside it (the Web
    /// Inspector) keeps its own size beside the page.
    static func pageFit(content: NSRect, size: CGSize?, docked: NSSize, scales: Bool) -> (frame: NSRect, scale: CGFloat) {
        guard let size, size.width > 0, size.height > 0 else { return (content, 1) }
        let room = NSSize(width: max(0, content.width - docked.width), height: max(0, content.height - docked.height))
        let scale = scales ? max(minimumScale, min(1, room.width / size.width, room.height / size.height)) : 1
        let page = NSSize(width: scale < 1 ? round(size.width * scale) : size.width, height: scale < 1 ? round(size.height * scale) : size.height)
        let width = min(content.width, page.width + docked.width), height = min(content.height, page.height + docked.height)
        let frame = NSRect(x: content.minX + floor((content.width - width) / 2), y: content.minY + floor((content.height - height) / 2), width: width, height: height)
        // The scale the page's whole points come to, a hair under, so it's laid out at exactly its width: WebKit
        // divides in single precision and drops the fraction, and 1040 / (1040 / 1920) came out 1919.
        return (frame, scale < 1 ? page.width / (size.width + 0.25) : 1)
    }

    /// The smallest a page is shown at: a full HD width still reads in a small window.
    static let minimumScale: CGFloat = 0.25

    /// WebKit's view scale (`_setViewScale:`, macOS only, private): the page is laid out at its view's size divided by
    /// it and drawn that much smaller. Asked before use, so a WebKit without it leaves the page cut to its room.
    static let setViewScale = NSSelectorFromString("_setViewScale:")
    static func canScale(_ webView: WKWebView?) -> Bool { webView?.responds(to: setViewScale) == true }

    /// The grips beside a page at a size of its own, to drag it to another (`PageSizeHandle`).
    private lazy var sizeHandles: [PageSizeHandle] = PageSizeHandle.Edge.allCases.map { edge in
        let handle = PageSizeHandle(edge: edge)
        handle.isHidden = true
        handle.current = { [weak self] in
            guard let self, let size = self.pageSize else { return nil }
            return (size, self.pageScale)
        }
        handle.onResize = { [weak self] size in self?.onResizePage?(size) }
        return handle
    }
    /// A grip was dragged: the size to give the page (the window's tab's choice, `BrowserWindowController`).
    var onResizePage: ((CGSize) -> Void)?

    /// The grips go beside the page while it has a size of its own and is shown as itself: not under Settings, a
    /// PDF or Reader. With the Web Inspector docked, in the room it leaves the page.
    private func placeHandles(in content: NSRect) {
        let shows = pageSize != nil && onResizePage != nil && document == nil && overlay == nil
        guard shows, let holder, holder.superview === clip, let page = shownPage(in: holder) else {
            for handle in sizeHandles where !handle.isHidden { handle.isHidden = true }
            return
        }
        let room = clip.convert(holder.pageRoom, from: holder)
        let frames = PageSizeHandle.frames(page: page, room: room, flipped: clip.isFlipped)
        for handle in sizeHandles {
            // Over the holder, which fills the room the grips are in: a holder put back in the card goes on top.
            if handle.superview !== clip || clip.subviews.firstIndex(of: handle).map({ $0 < (clip.subviews.firstIndex(of: holder) ?? 0) }) == true {
                clip.addSubview(handle, positioned: .above, relativeTo: holder)
            }
            if let frame = frames[handle.edge] {
                handle.frame = frame
                handle.isHidden = false
            } else {
                handle.isHidden = true
            }
        }
    }

    /// The scale the shown page is drawn at (`pageFit`), 1 at its own size.
    private(set) var pageScale: CGFloat = 1 { didSet { if pageScale != oldValue { onPageArea?(pageArea) } } }

    /// Gives a page the view scale, or takes it back to 1, only when it changes.
    static func apply(scale: CGFloat, to webView: WKWebView?) {
        guard let webView, canScale(webView) else { return }
        let now = webView.value(forKey: "viewScale") as? CGFloat ?? 1
        if abs(now - scale) > 0.0001 { webView.setValue(scale, forKey: "viewScale") }
    }

    /// While the card slides beside the sidebar: the width the page is being drawn at ahead of the card taking it
    /// (`FrameTween.followsPage`).
    var heldWidth: CGFloat? { didSet { if heldWidth != oldValue { needsLayout = true } } }

    /// A web page filling the card, laid out at its width (not a PDF, Settings or a page at a size of its own).
    var showsPlainPage: Bool { webView != nil && pageSize == nil && document == nil && overlay == nil && holder?.superview === clip }

    /// Places the shown page's holder, filling the page's room, and says the page's area. A page with a size of its
    /// own is placed in it by the holder, which keeps it that size as the card changes.
    private func place(_ holder: PageHolder, in content: NSRect) {
        holder.autoresizingMask = [.width, .height]
        // Held at the width it's being drawn at, from the card's leading edge, so what's still drawn doesn't move.
        if let heldWidth, pageSize == nil, heldWidth > 0 {
            holder.frame = NSRect(x: content.minX, y: content.minY, width: heldWidth, height: content.height)
        } else {
            holder.frame = content
        }
        holder.pageSize = pageSize
        // Inside the holder it's the page's points, which the interface size makes more or fewer than the card's.
        let scale = holder.undoneScale
        holder.topInset = showsDeviceToolbar ? DeviceToolbar.height * scale : 0
        holder.placeSizedPage()
        holder.fillIfAlone()
        pageScale = holder.pageScale
        // The page's own area, as its styles see it: its size when shown smaller, else what the holder leaves it.
        let docked = holder.dockedRoom
        let shown = pageSize != nil ? (holder.page?.frame.size ?? .zero)
            : NSSize(width: content.width * scale - docked.width, height: content.height * scale - docked.height)
        pageArea = pageScale < 1 ? (pageSize ?? shown) : shown
    }

    #if DEBUG
    /// The grips shown, in window points from the window's top left, for the debug bridge.
    var debugGrips: String {
        sizeHandles.filter { !$0.isHidden && $0.superview != nil }.map { handle in
            let frame = handle.convert(handle.bounds, to: nil), height = window?.frame.height ?? 0
            return "\(handle.edge)@\(Int(frame.midX)),\(Int(height - frame.midY))"
        }.joined(separator: " ")
    }
    #endif

    /// The device toolbar is above a page at a size of its own while the page shows as itself.
    private var showsDeviceToolbar: Bool { pageSize != nil && document == nil && overlay == nil }

    private func placeDeviceToolbar() {
        guard showsDeviceToolbar, let holder, holder.superview === clip, let band = holder.deviceBand else {
            if deviceToolbar.superview != nil { deviceToolbar.removeFromSuperview() }
            return
        }
        if deviceToolbar.superview !== clip || clip.subviews.firstIndex(of: deviceToolbar).map({ $0 < (clip.subviews.firstIndex(of: holder) ?? 0) }) == true {
            clip.addSubview(deviceToolbar, positioned: .above, relativeTo: holder)
        }
        deviceToolbar.frame = clip.convert(band, from: holder)
    }

    /// Called when the card starts or stops showing a new tab's page, which changes `barColor`.
    var onNewTabPageChange: (() -> Void)?
    /// Called after the new tab's page is laid out, for what sits in it to follow.
    var onNewTabPageLayout: (() -> Void)?
    private var showedNewTabPage = false

    private func placeNewTabPage(in content: NSRect) {
        if showedNewTabPage != showsNewTabPage {
            showedNewTabPage = showsNewTabPage
            Tokens.Motion.withoutAnimation { surface.layer?.backgroundColor = cgColor(ground) }
            onNewTabPageChange?()
        }
        // The card's own surface is the page's ground, under the bar too; a page of its own under it would show through
        // on the window's glass, so the tab's page steps aside while the new tab's shows.
        holder?.isHidden = showsNewTabPage
        guard showsNewTabPage else {
            if newTabPage.superview != nil { newTabPage.removeFromSuperview() }
            return
        }
        // Above the page's holder, which a tab coming back puts in again, every time: under it, the empty page shows.
        let subviews = clip.subviews
        if newTabPage.superview !== clip || (holder.flatMap { subviews.firstIndex(of: $0) } ?? -1) > (subviews.firstIndex(of: newTabPage) ?? -1) {
            clip.addSubview(newTabPage, positioned: .above, relativeTo: holder)
        }
        newTabPage.frame = content
        // The command bar's field sits in the middle of the page (`CommandBarController.panelTop`); the wordmark just
        // above it.
        newTabPage.placeField(in: content)
        defer { onNewTabPageLayout?() }
        let size = EmptySpaceMark.size, gap = Tokens.Space.x6
        // From the field's top edge up, whichever way up the page's view counts.
        let fieldTop = content.height / 2 - Tokens.Metric.commandBarFieldHeight / 2
        let bottom = fieldTop - gap + EmptySpaceMark.margin
        let y = newTabPage.isFlipped ? bottom - size.height : content.height - bottom
        newTabPage.mark.frame = NSRect(x: round(content.width / 2 - size.width / 2), y: round(y), width: size.width, height: size.height)
    }

    /// The page in the clip's terms while it's in `holder`.
    private func shownPage(in holder: PageHolder) -> NSRect? {
        guard let page = holder.page, page.superview === holder else { return nil }
        return clip.convert(page.frame, from: holder)
    }

    /// The hairline goes round the page while it has a size of its own, under its holder, and is hidden otherwise.
    private func placeOutline() {
        guard pageSize != nil, let holder, holder.superview === clip, let page = shownPage(in: holder) else {
            if !pageOutline.isHidden { pageOutline.isHidden = true }
            return
        }
        let line = Tokens.Metric.hairline
        if pageOutline.superview !== clip || clip.subviews.firstIndex(of: pageOutline).map({ $0 + 1 }) != clip.subviews.firstIndex(of: holder) {
            clip.addSubview(pageOutline, positioned: .below, relativeTo: holder)
        }
        pageOutline.frame = page.insetBy(dx: -line, dy: -line)
        pageOutline.isHidden = false
    }

    /// How far down the card the page starts: under the bar's band and a split pane's header.
    private var contentTop: CGFloat { band + (headerOnCard ? header.stripHeight : 0) }
    /// The page's own area as the card last laid it out, without what's docked beside it; whoever says the page's
    /// size hears when it changes.
    private(set) var pageArea = NSSize.zero { didSet { if pageArea != oldValue { onPageArea?(pageArea) } } }
    var onPageArea: ((NSSize) -> Void)?
    /// Reader, over the page, which stays loaded underneath.
    private(set) var overlay: NSView?
    var debugNewTabState: String { "document=\(document != nil) overlay=\(overlay.map { String(describing: type(of: $0)) } ?? "nil") page=\(newTabPage.superview != nil)" }
    /// What covers the shown tab's page: its PDF viewer, over WebKit's own, or Settings.
    private weak var document: NSView?
    /// Typing went to the PDF viewer that a switch took with its page (`slideSpaces`): it goes to the page that came.
    private var typedInDocument = false
    private var documentToken: SignalToken?
    /// A page that left the card while its video was in full screen: WebKit puts it back here when that ends.
    private var fullScreenWatch: NSKeyValueObservation?

    /// No corners, edge or shadow: the page fills the window.
    var isEdgeToEdge: Bool {
        get { edgeToEdge }
        set { setEdgeToEdge(newValue, duration: 0) }
    }
    private var edgeToEdge = false

    /// The right corners that are the window's own corners, which the window rounds itself: square here.
    var squaresRightCorners = (top: false, bottom: false) { didSet { if squaresRightCorners != oldValue { needsLayout = true } } }
    /// The same on the left: Kavoom Mini's borderless page meets both of the window's bottom corners.
    var squaresLeftCorners = (top: false, bottom: false) { didSet { if squaresLeftCorners != oldValue { needsLayout = true } } }
    /// Meeting the window's edges beside the sidebar (or under Kavoom Mini's strip): its corners curve like the window's, so a split's two panes
    /// match across the gap and the corner by the sidebar matches the window's.
    var isAttached = false { didSet { if isAttached != oldValue { needsLayout = true; refreshColors() } } }

    /// No corners edge to edge, the window's radius when attached, a card radius when floating.
    /// How wide its own edge is seen round it: none where it meets the window's edges, or the sidebar's page borderless.
    var edgeWidth: CGFloat { edgeToEdge || isAttached ? 0 : Tokens.Metric.hairline }
    private var cornerRadius: CGFloat { edgeToEdge ? 0 : isAttached ? Self.attachedRadius(in: window) : Tokens.Radius.card }
    #if DEBUG
    /// Debug: override the attached radius (`pagecorner <points>`, `pagecorner window` for the window's).
    static var attachedRadiusOverride: CGFloat?
    #endif

    /// Attached to the window edges, the page uses the window's corner radius so no frame shows at the corners (larger
    /// on newer macOS), and none in full screen, where a rounded corner left a wedge of frame (#283).
    static func attachedRadius(in window: NSWindow?) -> CGFloat {
        #if DEBUG
        if let attachedRadiusOverride { return attachedRadiusOverride }
        #endif
        guard let window else { return Tokens.Radius.attached }
        if window.styleMask.contains(.fullScreen) { return 0 }
        return systemCornerRadius(of: window) ?? Tokens.Radius.attached
    }

    /// Private AppKit selector for the window's corner radius; nil when unavailable.
    private static let windowCornerRadius = NSSelectorFromString("_cornerRadius")
    static func systemCornerRadius(of window: NSWindow) -> CGFloat? {
        guard window.responds(to: windowCornerRadius),
              let radius = (window.value(forKey: "_cornerRadius") as? NSNumber).map({ CGFloat($0.doubleValue) }),
              radius.isFinite, radius >= 0, radius <= 64 else { return nil }
        return radius
    }

    /// Beside the sidebar the page rests on the frame as a sheet: a soft shadow falls onto the sidebar along its edge
    /// (the window's own edges hide it everywhere else); floating, the card keeps its whisper of shadow.
    private var castsShadow: Bool { !edgeToEdge }

    #if DEBUG
    /// Debug (`cardfx`): turns parts of the card's look off, to measure what each costs: corners, mask, shadow, edge, aa.
    func debugEffects(_ arg: String) {
        let off = Set(arg.split(separator: " ").map(String.init))
        Tokens.Motion.withoutAnimation {
            surface.layer?.cornerRadius = off.contains("corners") ? 0 : cornerRadius
            for view in [surface, turning, clip] { view.layer?.masksToBounds = !off.contains("mask") }
            layer?.shadowOpacity = off.contains("shadow") ? 0 : castsShadow ? 1 : 0
            ambient.shadowOpacity = off.contains("shadow") ? 0 : castsShadow && isAttached ? 1 : 0
            edge.isHidden = off.contains("edge")
            surface.layer?.allowsEdgeAntialiasing = !off.contains("aa")
            // The page fading as one picture, or each of its layers by itself: to measure what the first costs.
            clip.layer?.allowsGroupOpacity = !off.contains("group")
        }
    }

    /// Debug (`switchlog`): what lies on the card's face now, bottom to top, each with how strongly it shows on screen
    /// (`empty`: the space's empty page; `still`: a still of it; `peek`: a swipe's picture, `+mark` with a wordmark).
    var debugFace: String {
        func name(_ view: NSView) -> String {
            if view === clip { return "clip" + (clip.layer?.backgroundColor.map { String(format: "(bg %.2f)", $0.alpha) } ?? "") }
            if view === backdrop { return "empty" }
            if view === peekVeil { return "veil" }
            if let peek = view as? PeekPicture { return peek.mark != nil ? "peek+mark" : "peek" }
            if view is PageHolder { return "page" }
            if view.subviews.contains(where: { $0 is NSImageView && $0.frame.size == EmptySpaceMark.size }) { return "still" }
            return String(describing: type(of: view))
        }
        func shown(_ view: NSView) -> String {
            String(format: "%.2f", view.isHidden ? 0 : (view.layer?.presentation() ?? view.layer)?.opacity ?? 1)
        }
        return surface.subviews.map { view in
            let inner = view === backdrop ? [] : view.subviews.filter { !($0 is WarmRoom || $0 is NSImageView) && !$0.isHidden }
            return "\(name(view))@\(shown(view))" + (inner.isEmpty ? "" : "[" + inner.map { "\(name($0))@\(shown($0))" }.joined(separator: ",") + "]")
        }.joined(separator: " ")
    }
    #endif

    /// Squares the corners off (or rounds them back) over `duration`, in step with the sidebar sliding away or back.
    func setEdgeToEdge(_ on: Bool, duration: TimeInterval) {
        guard on != edgeToEdge else { return }
        edgeToEdge = on
        let radius = cornerRadius
        CATransaction.begin()
        CATransaction.setDisableActions(duration == 0)
        CATransaction.setAnimationDuration(duration)
        CATransaction.setAnimationTimingFunction(Tokens.Motion.easeOut)
        surface.layer?.cornerRadius = radius
        edge.cornerRadius = radius
        edge.opacity = on ? 0 : 1
        header.cardEdge = edgeWidth
        layer?.shadowOpacity = castsShadow ? 1 : 0
        ambient.shadowOpacity = castsShadow && isAttached ? 1 : 0
        CATransaction.commit()
        needsLayout = true
    }

    /// The field that shows this card's page's address (the bar's above the page, the sidebar's, or a split pane's
    /// strip): while it's in sight, the page's load is light running round its edge (`LoadingGlow`) and the line
    /// below stays away. Nil, or a field out of sight (a sidebar put away): the line.
    var loadingField: (() -> NSView?)?
    /// The glow showing this page's load, when its field took it.
    private weak var glow: LoadingGlow?

    /// Page loading, in the space's accent: a thin line along the card's top edge that grows with the load and fades
    /// when done. Between WebKit's steps it keeps creeping on, so a slow page never looks stuck.
    private let progressLine = CALayer()
    private var progress: CGFloat = 0
    private var isShowingProgress = false
    private var creep: Timer?

    /// The page whose load the line shows: the one in this card, whichever tab is selected. In split view each card
    /// follows its own pane's page.
    private weak var loadingTab: Tab?
    private var loadingToken: SignalToken?

    func showLoading(of tab: Tab?) {
        guard tab !== loadingTab || loadingToken == nil else { return }
        loadingTab = tab
        loadingToken = tab?.changed.observe { [weak self, weak tab] change in
            guard let self, let tab, tab === self.loadingTab else { return }
            if change == .progress || change == .loading || change == .url || change == .navigation {
                self.setLoading(tab.isLoading || tab.isLoadingInPage, progress: tab.isLoading ? tab.progress : 0)
            }
        }
        // A different page: no line carried over from the last one, and nothing of it sweeping across this one.
        resetLoading()
        if let tab, tab.isLoading || tab.isLoadingInPage { setLoading(true, progress: tab.isLoading ? tab.progress : 0) }
    }

    /// The line gone at once, wherever it was.
    private func resetLoading() {
        glow?.stop(animated: false)
        glow = nil
        progressLine.removeAllAnimations()
        stopCreeping()
        isShowingProgress = false
        progress = 0
        Tokens.Motion.withoutAnimation {
            progressLine.opacity = 0
            if progressLine.superlayer != nil { Tokens.Motion.withoutAnimation { layoutProgress() } }
        }
    }

    private func setLoading(_ loading: Bool, progress value: Double) {
        if let glow {
            guard !loading else { glow.start(); return }
            glow.stop(animated: true)
            self.glow = nil
            return
        }
        // A fresh load glows round the field, when there's one in sight.
        if loading, !isShowingProgress, let field = loadingField?(), LoadingGlow.shows(on: field) {
            let glow = LoadingGlow.on(field)
            self.glow = glow
            // A page's load is the beam along the field's foot.
            glow.style = .beam
            glow.start()
            return
        }
        if progressLine.superlayer == nil {
            progressLine.opacity = 0
            // The surface is flipped: y counts from the top, so the line hangs from its top-left corner.
            progressLine.anchorPoint = CGPoint(x: 0, y: 0)
            // Above the page's own layer.
            progressLine.zPosition = 100
            surface.layer?.addSublayer(progressLine)
        }
        paintProgress()
        let target = loading ? max(0.08, CGFloat(value)) : 1
        guard loading || isShowingProgress else { return }
        if loading && !isShowingProgress {
            // A fresh load starts from the left edge.
            isShowingProgress = true
            progress = 0
            Tokens.Motion.withoutAnimation { progressLine.opacity = 1; layoutProgress() }
            startCreeping()
        }
        guard target >= progress || !loading else { return }
        progress = target
        CATransaction.begin()
        CATransaction.setAnimationDuration(loading ? Tokens.Motion.large : Tokens.Motion.standard)
        CATransaction.setAnimationTimingFunction(Tokens.Motion.easeOut)
        layoutProgress()
        CATransaction.commit()
        guard !loading else { return }
        isShowingProgress = false
        stopCreeping()
        CATransaction.begin()
        CATransaction.setAnimationDuration(Tokens.Motion.large)
        CATransaction.setAnimationTimingFunction(Tokens.Motion.easeOut)
        progressLine.opacity = 0
        CATransaction.commit()
    }

    private func layoutProgress() {
        let top = contentTop
        // On the surface, over the card's edge, along the top of the page (under the band or header, if any). The
        // surface is flipped, so y counts down from its top.
        progressLine.bounds = CGRect(x: 0, y: 0, width: clip.frame.width * progress, height: 2)
        progressLine.position = CGPoint(x: clip.frame.minX, y: clip.frame.minY + top)
    }

    private func paintProgress() {
        Tokens.Motion.withoutAnimation { progressLine.backgroundColor = cgColor(Brand.Theme.current.accent) }
    }

    /// While the page loads, the line inches toward 90% between WebKit's steps, slower the further it gets. Not with
    /// Reduce Motion.
    private func startCreeping() {
        stopCreeping()
        guard !Tokens.Motion.reduceMotion else { return }
        creep = Timer.scheduledTimer(withTimeInterval: Tokens.Motion.progressCreep, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isShowingProgress else { return }
                let next = self.progress + (0.9 - self.progress) * 0.05
                guard next > self.progress else { return }
                self.progress = next
                CATransaction.begin()
                CATransaction.setAnimationDuration(Tokens.Motion.progressCreep)
                CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .linear))
                self.layoutProgress()
                CATransaction.commit()
            }
        }
    }

    private func stopCreeping() {
        creep?.invalidate()
        creep = nil
    }

    func setOverlay(_ view: NSView?) {
        overlay?.removeFromSuperview()
        overlay = view
        if let view {
            // Placed at once and kept in step with the card, so nothing of the page shows around it.
            placeOverlay(view)
            view.autoresizingMask = [.width, .height]
            // Under the header while it's on the card; lent to the bar, the header isn't here.
            if header.superview === clip { clip.addSubview(view, positioned: .below, relativeTo: header) } else { clip.addSubview(view) }
        }
    }

    /// Reader takes the card but the header on it, the bar's band too, so the bar above the page lies on its paper as
    /// on a page's own color; it keeps what it shows under the band (`CardOverlay.barInset`).
    private func placeOverlay(_ view: NSView) {
        let header = headerOnCard ? self.header.stripHeight : 0
        // The clip isn't flipped: the band and the header are at its top edge.
        view.frame = NSRect(x: 0, y: 0, width: bounds.width, height: max(0, bounds.height - header - (headerOnCard ? band : 0)))
        (view as? CardOverlay)?.barInset = headerOnCard ? 0 : band
    }

    /// Out of sight under something opaque (the tab overview): the page is hidden, not just see-through, so WebKit
    /// knows it isn't shown and throttles it.
    var isCoveredOver = false { didSet { surface.isHidden = isCoveredOver } }

    /// Shown while a suspended tab wakes up so the card never flashes blank.
    private let placeholder = NSImageView()
    /// Beside the sidebar, the page's second shadow: wide and faint, spreading onto the sidebar under the tight one
    /// the card itself casts at its edge, the way a sheet of paper lies on a table.
    private let ambient = CALayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        ambient.zPosition = -1
        ambient.backgroundColor = .clear
        layer?.addSublayer(ambient)
        layer?.shadowOpacity = 1
        layer?.shadowRadius = Tokens.Shadow.cardRadius
        layer?.shadowOffset = Tokens.Shadow.cardOffset

        surface.wantsLayer = true
        surface.layer?.cornerRadius = Tokens.Radius.card
        surface.layer?.cornerCurve = .continuous
        surface.layer?.masksToBounds = true
        // Resized with the card as its frame is set, inside the animation when there is one, so it glides too.
        surface.autoresizingMask = [.width, .height]
        // Its edges are drawn where they are, between two pixels too, as what it shows is. Cut to whole pixels, an
        // edge stays put for a few frames and then jumps one, while the page glides on: at the end of a move, where
        // a frame covers less than a pixel, the page seemed to catch up with its card.
        surface.layer?.allowsEdgeAntialiasing = true
        surface.layer?.edgeAntialiasingMask = [.layerLeftEdge, .layerRightEdge, .layerBottomEdge, .layerTopEdge]
        turning.wantsLayer = true
        turning.layer?.cornerCurve = .continuous
        turning.layer?.masksToBounds = true
        turning.layer?.maskedCorners = []
        turning.autoresizingMask = [.width, .height]
        addSubview(turning)
        turning.addSubview(surface)
        clip.wantsLayer = true
        clip.layer?.masksToBounds = true
        surface.addSubview(clip)
        // The band under the bar, in the bar's own color (`barColor`): over the page's pictures in a switch and a swipe too, so
        // it and the bar are never two colors, under the bar's foot line and the card's edge.
        bandFill.zPosition = 9
        bandFill.actions = ["bounds": NSNull(), "position": NSNull(), "frame": NSNull(), "hidden": NSNull()]
        surface.layer?.addSublayer(bandFill)

        placeholder.imageScaling = .scaleProportionallyUpOrDown
        placeholder.imageAlignment = .alignTop
        placeholder.isHidden = true
        clip.addSubview(placeholder)

        edge.cornerRadius = Tokens.Radius.card
        edge.cornerCurve = .continuous
        edge.borderWidth = Tokens.Metric.hairline
        edge.zPosition = 10
        edge.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        surface.layer?.addSublayer(edge)
        barLine.zPosition = 10
        barLine.isHidden = true
        barLine.actions = ["bounds": NSNull(), "position": NSNull(), "frame": NSNull(), "hidden": NSNull(), "backgroundColor": NSNull()]
        surface.layer?.addSublayer(barLine)
        header.isHidden = true
        clip.addSubview(header)
        refreshColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Over the card under its band, in place of whatever it shows: Settings while the window shows them
    /// (`BrowserRootView.settingsCard`). On the surface, so it takes the card's shape and edge.
    var cover: NSView? {
        didSet {
            guard cover !== oldValue else { return }
            if oldValue?.superview === surface { oldValue?.removeFromSuperview() }
            guard let cover else { return }
            cover.autoresizingMask = []
            surface.addSubview(cover)
            needsLayout = true
        }
    }

    /// The space's empty page (`EmptyPageBackdrop`), placed on the surface under the page so it shares the card's shape
    /// and moves with it. Shown while the card has no page.
    func setBackdrop(_ backdrop: EmptyPageBackdrop) {
        self.backdrop = backdrop
        backdrop.frame = surface.bounds
        backdrop.autoresizingMask = [.width, .height]
        surface.addSubview(backdrop, positioned: .below, relativeTo: clip)
    }

    nonisolated override var isFlipped: Bool { true }

    private weak var backdrop: EmptyPageBackdrop?

    /// The card shows the space's empty page: no page on it, and the empty page under where one would be.
    private var showsEmptyPage: Bool {
        guard webView == nil, let backdrop, backdrop.superview === surface else { return false }
        return !backdrop.isHidden && backdrop.alphaValue > 0
    }

    /// The empty page this card showed as a switch between spaces began, as a still of itself (`EmptyPageBackdrop
    /// .still`): it goes off the next space's page as a page you leave does (`show`, `leaving`), while the empty page
    /// itself goes, or takes the next space's look, at once under it. For that switch only.
    private var emptyLeaving: NSView?

    /// A switch between spaces starts: the empty page on this card, if it shows one, is kept as it looks now to go
    /// with it, before the next space's look reaches it.
    func emptyPageLeaves() {
        // A swipe has one already, on screen (`peekSpace`).
        guard spacePeek?.empty == nil, let still = stillOfEmptyPage() else { return }
        emptyLeaving = still
        DispatchQueue.main.async { [weak self, weak still] in
            if let self, self.emptyLeaving === still { self.emptyLeaving = nil }
        }
    }

    /// The empty page this card shows, as a still of itself over the whole card; nil if it shows none.
    private func stillOfEmptyPage() -> NSView? {
        guard showsEmptyPage, let backdrop, backdrop.bounds.width > 0, backdrop.bounds.height > 0 else { return nil }
        let still = backdrop.still()
        still.frame = surface.bounds
        return still
    }

    /// Around the surface, for the length of a move: the corners turning square or round again (`turnCorners`).
    private let turning = FlippedView()
    /// The corners that are round, as the last layout left them, and when the corners now turning will have turned.
    private var roundCorners: CACornerMask = .all
    private var turnsUntil: CFTimeInterval = 0

    /// The animation a layout is part of (Borderless page switched): how long it is and how it eases.
    private typealias Move = (duration: TimeInterval, timing: CAMediaTimingFunction?)
    private var move: Move? {
        let context = NSAnimationContext.current
        return context.allowsImplicitAnimation && context.duration > 0 ? (context.duration, context.timingFunction) : nil
    }

    override func layout() {
        super.layout()
        // Everything is placed from the card's own bounds, not read back from the clip: inside an animation a view
        // still answers with the frame it had.
        let content = onPixelEdges(NSRect(x: 0, y: 0, width: bounds.width, height: bounds.height - contentTop))
        let move = move
        Tokens.Motion.withoutAnimation {
            turning.frame = bounds
            surface.frame = bounds
            clip.frame = bounds
            backdrop?.top = contentTop
            // The clip isn't flipped: the band and then the header are at its top edge, the page fills the rest below.
            if !liftsHeader {
                let height = header.stripHeight
                header.frame = NSRect(x: 0, y: bounds.height - band - height, width: bounds.width, height: height)
            }
            // The holder is sized, not the page (it fills the holder beside a docked Web Inspector, and in full screen
            // WebKit sizes it), and only while it's in this card: the mini player or another window may have borrowed it.
            if let holder, holder.superview === clip {
                // A page with a size of its own keeps it as the card changes; any other fills the card with it.
                place(holder, in: content)
            }
            refitWarm(to: content)
            // A picture standing in for a page coming in (`cover`) stays where the page will be as the card takes its
            // place: a switch into a split or out of one gives the card its new size and strip after the page.
            for case let picture as PeekPicture in clip.subviews {
                picture.frame = bounds
                picture.top = contentTop
            }
            placeOutline()
            placeHandles(in: content)
            placeDeviceToolbar()
            placeNewTabPage(in: content)
            document?.frame = content
            cover?.frame = NSRect(x: 0, y: contentTop, width: bounds.width, height: max(0, bounds.height - contentTop))
            placeholder.frame = content
            elsewhere?.frame = content
            if let overlay { placeOverlay(overlay) }
            edge.frame = surface.bounds
            placeBarLine()
            placeBand()
            if progressLine.superlayer != nil { layoutProgress() }
            // Inside an animation the corners and the shadows follow the card as it moves, not at once.
            let radius = cornerRadius
            for layer in [surface.layer, edge].compactMap({ $0 }) where layer.cornerRadius != radius {
                follow(move, layer, "cornerRadius", from: (layer.presentation() ?? layer).cornerRadius)
                layer.cornerRadius = radius
            }
            // A layer's own corners count from the bottom, whichever way up its view is: the top ones are at max Y.
            var corners = CACornerMask.all
            if squaresRightCorners.top { corners.remove(.layerMaxXMaxYCorner) }
            if squaresRightCorners.bottom { corners.remove(.layerMaxXMinYCorner) }
            if squaresLeftCorners.top { corners.remove(.layerMinXMaxYCorner) }
            if squaresLeftCorners.bottom { corners.remove(.layerMinXMinYCorner) }
            // A corner is round only where the page itself is: the Web Inspector docked at an edge meets the card's
            // corners there square, as a pane of the card, and a page at a size of its own touches none of them (the
            // device toolbar is along the top, the plain ground round the rest). Under the bar's band, the card's top
            // is the bar's, and keeps its corners. Which of the layer's corners are on top is read off the layer.
            let flipped = surface.layer?.contentsAreFlipped() ?? false
            let top: CACornerMask = flipped ? [.layerMinXMinYCorner, .layerMaxXMinYCorner] : [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
            let bottom: CACornerMask = flipped ? [.layerMinXMaxYCorner, .layerMaxXMaxYCorner] : [.layerMinXMinYCorner, .layerMaxXMinYCorner]
            let right: CACornerMask = [.layerMaxXMinYCorner, .layerMaxXMaxYCorner], left: CACornerMask = [.layerMinXMinYCorner, .layerMinXMaxYCorner]
            let before = corners
            if showsDeviceToolbar, holder?.superview === clip { corners = [] }
            if let holder, holder.superview === clip, let edge = holder.dockedEdge {
                switch edge {
                case .maxX: corners.subtract(right)
                case .minX: corners.subtract(left)
                case .minY: corners.subtract(bottom)
                default: break
                }
            }
            if band > 0 { corners.formUnion(top.intersection(before)) }
            corners = turnCorners(to: corners, radius: radius, over: move)
            surface.layer?.maskedCorners = corners
            edge.maskedCorners = corners
            // At their final outline at once, the shadows showed past the card as a band along the edges it had yet
            // to reach.
            let outline = CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
            ambient.frame = bounds
            for shadow in [layer, ambient].compactMap({ $0 }) {
                follow(move, shadow, "shadowPath", from: (shadow.presentation() ?? shadow).shadowPath)
                shadow.shadowPath = outline
            }
        }
    }

    /// Has a layer's property go from `from` to what it is set to next over `move`, when there is one.
    private func follow(_ move: Move?, _ layer: CALayer, _ keyPath: String, from: Any?) {
        guard let move, let from else { return }
        let animation = CABasicAnimation(keyPath: keyPath)
        animation.fromValue = from
        animation.duration = move.duration
        animation.timingFunction = move.timing
        // Until it starts, a frame later than the card's own move can, the layer shows where it comes from.
        animation.fillMode = .backwards
        layer.add(animation, forKey: keyPath)
    }

    /// Takes the round corners to `corners` and returns the ones the surface rounds itself. A corner going square, or
    /// round again, inside an animation turns over its length. A layer has one radius for all its corners, and the
    /// others are turning to another one meanwhile, so those corners are handed to `turning` for the move: it takes
    /// them from the radius they had to the one they are going to.
    private func turnCorners(to corners: CACornerMask, radius: CGFloat, over move: Move?) -> CACornerMask {
        let now = CACurrentMediaTime()
        guard let move, corners != roundCorners, let turner = turning.layer else {
            // A layout in the middle of a move leaves the corners to it.
            guard now >= turnsUntil else { return surface.layer?.maskedCorners ?? corners }
            // At rest the surface rounds every round corner itself.
            turning.layer?.maskedCorners = []
            turning.layer?.cornerRadius = 0
            roundCorners = corners
            return corners
        }
        let squaring = roundCorners.subtracting(corners), rounding = corners.subtracting(roundCorners)
        // One way at a time: with corners going both ways at once, the ones rounding just appear.
        let turned = squaring.isEmpty ? rounding : squaring
        turner.maskedCorners = turned
        follow(move, turner, "cornerRadius", from: squaring.isEmpty ? 0 : (surface.layer?.presentation() ?? surface.layer)?.cornerRadius ?? 0)
        turner.cornerRadius = squaring.isEmpty ? radius : 0
        roundCorners = corners
        // Once they have turned, a layout hands them back to the surface.
        turnsUntil = now + move.duration
        DispatchQueue.main.asyncAfter(deadline: .now() + move.duration) { [weak self] in self?.needsLayout = true }
        return corners.subtracting(turned)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshColors()
    }

    private func refreshColors() {
        paintProgress()
        Tokens.Motion.withoutAnimation {
            surface.layer?.backgroundColor = cgColor(ground)
            edge.borderColor = cgColor(Tokens.Color.cardEdge)
            // Meeting the window's edges, the page's own edge is its outline: a drawn one runs along the window's edge
            // and round the corners as an extra line.
            edge.borderWidth = isAttached ? 0 : Tokens.Metric.hairline
            header.cardEdge = edgeWidth
            header.alphaValue = headerAlpha
            layer?.shadowColor = cgColor(isAttached ? Tokens.Color.sheetContact : Tokens.Color.cardShadow)
            layer?.shadowOpacity = castsShadow ? 1 : 0
            layer?.shadowRadius = isAttached ? Tokens.Shadow.sheetContact : Tokens.Shadow.cardRadius
            layer?.shadowOffset = isAttached ? .zero : Tokens.Shadow.cardOffset
            ambient.shadowColor = cgColor(Tokens.Color.sheetShadow)
            ambient.shadowRadius = Tokens.Shadow.sheetRadius
            ambient.shadowOffset = .zero
            ambient.shadowOpacity = castsShadow && isAttached ? 1 : 0
        }
    }

    /// The page's color changed, or the page did: the card's ground follows, and so does the web view's own.
    /// At the band's foot while the card has one; the surface is flipped, so y counts down from its top.
    private func placeBarLine() {
        let line = 1 / pixelScale
        barLine.isHidden = !drawsBarLine || band < line
        guard !barLine.isHidden else { return }
        barLine.frame = CGRect(x: 0, y: band - line, width: bounds.width, height: line)
        paintBarLine()
    }

    /// Faint dark ink on a light bar, faint light ink on a dark one.
    private func paintBarLine() {
        guard !barLine.isHidden else { return }
        let color = PageBar.isDark(barColor ?? ground) ? Tokens.Color.barLineOnDark : Tokens.Color.barLineOnLight
        let cg = color.cgColor
        if barLine.backgroundColor != cg { barLine.backgroundColor = cg }
    }

    /// `animated` false: the band takes the color at once, as a tab chosen does (`show`): another page is there, not the
    /// same one changing color.
    /// `switchProgress`: how far a swipe had brought the switch this one belongs to, which `isSwitchingSpaces` no longer says
    /// by the time `show` has taken it up.
    /// `withTab`: the color is another tab's, whose page comes in over the last one's (`comeIn`): the band goes with it.
    private func refreshGround(animated: Bool = true, switchProgress: CGFloat? = nil, withTab: Bool = false) {
        paintBarLine()
        Tokens.Motion.withoutAnimation {
            surface.layer?.backgroundColor = cgColor(peekGround ?? ground)
            // The page's own color behind it right up to the card's top, under the bar too: the bar is the page's own
            // edge, and in a switch between spaces it goes and comes with the page, never a color of its own. No page:
            // nothing, so the space's empty page (`setBackdrop`, under it) keeps its color after a swipe.
            clip.layer?.backgroundColor = webView == nil ? nil : cgColor(ground)
        }
        // In a switch the band goes to the next page's color as that page comes and the last one goes (`spaceFade`), not
        // before it nor after.
        // The band goes on the very curve and over the very length the page leaving goes off the new one (`slideSpaces`),
        // so the bar and the page's top edge are one color at every moment of it.
        let inSwitch = switchProgress != nil || isSwitchingSpaces
        let left = 1 - Double(min(max(switchProgress ?? 0, 0), 1))
        // Not where the panes left go off it as one (`heldBySwitch`): they take their color with them, and one fading here
        // too would show the last page's over this one's.
        let tabFade = Tokens.Motion.tabFade
        refreshBand(animated: animated && !heldBySwitch && window != nil && !Tokens.Motion.reduceMotion,
                    duration: inSwitch ? max(Tokens.Motion.spaceFade * Tokens.Motion.debugSlowdown * left, 0.001)
                        : (withTab ? tabFade.duration : Self.bandFade) * Tokens.Motion.debugSlowdown,
                    timing: inSwitch ? Tokens.Motion.drawer : withTab ? tabFade.timing : Self.bandCurve, inSwitch: inSwitch)
        let pageColor = pageColor
        Self.paintGround(of: webView, pageColor)
        // The pane's strip lies on that color: its ink follows it.
        header.ground = pageColor
    }

    /// Where the band is, and whether it shows: not its color, so a layout never cuts short a fade in progress.
    private func placeBand() {
        let own = overlay != nil || document != nil || cover != nil || elsewhere != nil
        Tokens.Motion.withoutAnimation {
            bandFill.isHidden = own || band <= 0 || webView == nil && !showsNewTabPage
            bandFill.frame = CGRect(x: 0, y: 0, width: surface.bounds.width, height: band)
        }
    }

    /// The band under the bar in the bar's color (`barColor`), softly as it changes with the scroll; not in a switch or a
    /// swipe, where it follows at once. Not over what has a band of its own (Reader's paper, a PDF, a page shown elsewhere).
    private func refreshBand(animated: Bool, duration: TimeInterval = PageCardView.bandFade * Tokens.Motion.debugSlowdown,
                              timing: CAMediaTimingFunction = PageCardView.bandCurve, inSwitch: Bool = false) {
        placeBand()
        guard !bandFill.isHidden else { return }
        let color = cgColor(barColor ?? ground)
        guard bandFill.backgroundColor != color else { return }
        // Another color coming while a switch's fade is still on its way (the page's own after the card's, or its top edge's) goes
        // on within what is left of it, rather than starting the whole length again behind the page it goes with.
        let now = CACurrentMediaTime()
        var duration = duration
        if inSwitch, bandFill.animation(forKey: "band") != nil, bandFadeEnds > now {
            duration = max(min(duration, bandFadeEnds - now), 0.001)
        }
        if animated { bandFadeEnds = now + duration }
        if animated {
            // From where it's drawn, on a gentle curve at both ends: a header that comes and goes with the scroll changes
            // the target again and again, and each change carries on from the color it has got to.
            let fade = CABasicAnimation(keyPath: "backgroundColor")
            fade.fromValue = bandFill.presentation()?.backgroundColor ?? bandFill.backgroundColor
            fade.toValue = color
            fade.duration = duration
            fade.timingFunction = timing
            // A frame drawn before it starts has the color it goes from: the new one flashed there, then went back.
            fade.fillMode = .backwards
            bandFill.add(fade, forKey: "band")
        } else {
            bandFill.removeAnimation(forKey: "band")
        }
        Tokens.Motion.withoutAnimation { bandFill.backgroundColor = color }
    }

    private static let setGround = NSSelectorFromString("_setBackgroundColor:")



    /// What WebKit shows where a page hasn't drawn yet is a plain ground of its own, light or dark with the window:
    /// a white strip down a dark site (or a dark one down a light site) for the few frames after the page is given
    /// more room, as when the sidebar goes. In the page's own color it reads as more of the page; nil gives the web
    /// view its own back, as it leaves the card. Not public API, so only where WebKit has it; without it, that
    /// strip is as it was.
    private static func paintGround(of webView: WKWebView?, _ color: NSColor?) {
        guard let webView, webView.responds(to: setGround) else { return }
        webView.perform(setGround, with: color)
    }

    // MARK: Switching spaces

    /// How the window is switching spaces, for the `show` that brings the other space's page: which way (1 to the next
    /// space, on the right; -1 back), and the curve the sidebar's lists move on, so the page changes in step with them.
    var spaceSwitch: SpaceSwitch? {
        didSet { if spaceSwitch == nil { runAfterSwitch() } }
    }

    /// Whether a switch between spaces is coming (`spaceSwitch`) or on screen (`slideSpaces`, or the panes left going
    /// off the new ones: `heldBySwitch`).
    var isSwitchingSpaces: Bool { spaceSwitch != nil || spaceSlide != nil || heldBySwitch }

    /// The panes left in a switch that changes them are still going off the new ones (`BrowserRootView.leavePanes`):
    /// what waits for a switch to land (`afterSwitch`) waits for them too.
    var heldBySwitch = false {
        didSet { if !heldBySwitch, oldValue { runAfterSwitch() } }
    }

    /// The page this card is about to be given comes with a switch between spaces that changes the panes (into a
    /// split, out of one): until it has drawn, its picture stands in its place, as in a switch on one card
    /// (`show`), rather than the bare card.
    var comesWithSwitch = false
    /// The page this card shows was under Settings or History as a switch takes it away: it goes at once, as it
    /// wasn't seen, rather than fading off the next page under the cover going (`slideSpaces`). For the next switch only.
    var leavesUnseen = false

    /// A switch on this card still on screen lands now: another one is starting over it.
    func landSwitch() { landSpaceSlide(early: true) }

    /// Whether a page's picture was taken at the shape its page has on this card now. One taken at another (the
    /// card was wider, the sidebar came or went since) stands in drawn otherwise than the page it stands for, and the
    /// two ghost as one gives way to the other: better none.
    func pictureFits(_ image: NSImage) -> Bool {
        Self.picture(image, fits: NSSize(width: clip.bounds.width, height: clip.bounds.height - contentTop))
    }

    /// Whether a page's picture was taken at the shape of a page `room` in size (`pictureFits`).
    static func picture(_ image: NSImage, fits room: NSSize) -> Bool {
        guard image.size.width > 0, image.size.height > 0, room.width > 0, room.height > 0 else { return false }
        return abs(image.size.width / image.size.height - room.width / room.height) < 0.01
    }

    /// The color under this card's page now: the page's own, or the plain card's.
    var shownGround: NSColor { ground }

    /// How long the page leaving in a switch takes to go off the new one: `spaceFade`, or the whole switch if that's
    /// shorter, eased out on the drawer's curve, so the cut is only softened.
    /// How long the switch's own work takes, about, before what it sets up reaches the screen: its page change starts
    /// this far ahead, so it starts whole (`slideSpaces`).
    static let commitLead: TimeInterval = 0.035

    static func leavingFade(whole: TimeInterval) -> TimeInterval {
        min(whole, Tokens.Motion.spaceFade * Tokens.Motion.debugSlowdown)
    }

    /// This card as it looks now, to go with a switch between spaces that changes the panes (`BrowserRootView
    /// .leavePanes`): its ground, shape and edge, its strip as a picture, and its page itself, live, where it is. The
    /// card is left without the page, for the one the switch brings; the page fills its place again wherever it's
    /// shown next. With no page, the space's empty page as it was (`emptyPageLeaves`). Nil for a card not on screen.
    /// What covers a page here (a PDF, Reader, a new tab's page, a page another window shows) isn't taken: the card
    /// leaves as its color.
    func leaving() -> NSView? {
        // With no page, the space's empty page goes as its still, as it was before the next space's look came.
        let empty = webView == nil ? emptyLeaving ?? stillOfEmptyPage() : nil
        emptyLeaving = nil
        guard webView != nil || empty != nil, !isHidden, alphaValue > 0, superview != nil, bounds.width > 0, bounds.height > 0 else { return nil }
        landSwitch()
        bringPageIn()
        endCover()
        hasCome()
        let view = FlippedView(frame: frame)
        view.wantsLayer = true
        Tokens.Motion.withoutAnimation {
            guard let layer = view.layer else { return }
            layer.backgroundColor = surface.layer?.backgroundColor
            layer.cornerRadius = surface.layer?.cornerRadius ?? 0
            layer.cornerCurve = .continuous
            layer.maskedCorners = surface.layer?.maskedCorners ?? .all
            layer.masksToBounds = true
            layer.borderWidth = edge.borderWidth
            layer.borderColor = edge.borderColor
        }
        if let empty {
            empty.frame = view.bounds
            empty.autoresizingMask = [.width, .height]
            view.addSubview(empty)
        }
        if let holder, holder.superview === clip, document == nil, overlay == nil, elsewhere == nil, !showsNewTabPage,
           cover == nil {
            let place = convert(holder.frame, from: clip)
            holder.removeFromSuperview()
            holder.autoresizingMask = []
            holder.frame = place
            view.addSubview(holder)
        }
        // The pictures that stood under it until it drew (`cover`), still fading off as its own came in, go with it:
        // left on the card, the next page's band would show the last one's color for a moment.
        for case let picture as PeekPicture in clip.subviews { picture.removeFromSuperview() }
        standing = nil
        // The strip on the card, as a picture: the card keeps the real one for the page that comes.
        if headerOnCard, !header.isHidden, header.bounds.width > 0,
           let rep = header.bitmapImageRepForCachingDisplay(in: header.bounds) {
            header.cacheDisplay(in: header.bounds, to: rep)
            let image = NSImage(size: header.bounds.size)
            image.addRepresentation(rep)
            let strip = NSImageView(frame: convert(header.frame, from: clip))
            strip.image = image
            strip.imageScaling = .scaleAxesIndependently
            strip.alphaValue = header.alphaValue
            view.addSubview(strip)
        }
        return view
    }

    /// Waiting for the switch between spaces to land (`afterSwitch`).
    private var afterSwitchWork: [() -> Void] = []

    /// `work` once no switch between spaces, nor a change of tab (`isChangingTabs`), is coming or on screen, on a later
    /// turn of the run loop at the earliest:
    /// work that would hold the main thread for a while (the mini player taking the video of the page you leave) kept
    /// out of the switch's motion.
    func afterSwitch(_ work: @escaping () -> Void) {
        afterSwitchWork.append(work)
        runAfterSwitch()
    }

    private func runAfterSwitch() {
        guard !afterSwitchWork.isEmpty else { return }
        DispatchQueue.main.async { [weak self] in
            // Another switch under way by then: its landing runs it.
            guard let self, !self.isSwitchingSpaces, !self.isChangingTabs, !self.afterSwitchWork.isEmpty else { return }
            let work = self.afterSwitchWork
            self.afterSwitchWork = []
            work.forEach { $0() }
        }
    }

    struct SpaceSwitch {
        var direction: CGFloat
        var curve: Tokens.Motion.Curve
    }

    /// The switch on screen: what's moving, the page that left, and when it all lands.
    private var spaceSlide: (views: [NSView], holder: PageHolder?, webView: WKWebView?, container: NSView, landing: DispatchWorkItem)?

    /// The spaces lie in a stack, and the page changes in place, never sideways. The new page is there whole from the
    /// start, under the one you were on, which goes off it over the switch, on the lists' curve (`spaceGoing`): faded in
    /// over its own color instead, it looked dimmed all the way and then lit up as it arrived, a flash. The one leaving
    /// only fades, where it is, both ways (`spaceDepth` is none): coming toward you as it went, it read as the page
    /// swelling, and stepping back, drawn smaller about its middle, its top sank below the bar. Only their content would
    /// move: each page's color reaches the card's edges and its top, under the bar
    /// too, so the bar goes with its page and no other color shows round a page drawn smaller. Both are the live pages
    /// (the new one's picture under it until WebKit has drawn it), and the bar above stays. With Reduce Motion the old
    /// one only fades.
    ///
    /// After a swipe that already took it `progress` of the way (`peekSpace`), it carries on from there: what's left of
    /// it, from where the page and the picture of the new one had got to, the live page in the picture's place.
    ///
    /// The space's empty page goes the same way, as a still of itself (`empty`), and comes the same way: there whole
    /// under the page you leave (`old`, with no page to come), which goes off it.
    @discardableResult
    private func slideSpaces(from old: PageHolder?, _ slide: SpaceSwitch, progress: CGFloat = 0,
                             ground: CGColor? = nil, leavingWebView: WKWebView? = nil, empty: NSView? = nil) -> (NSView) -> Void {
        // The whole card, the band under the bar too, in the old page's color: the bar goes with the page. A page
        // already taken elsewhere (its tab shown in another window) leaves its color to go alone.
        let container = FlippedView(frame: surface.bounds)
        container.wantsLayer = true
        container.layer?.backgroundColor = ground
        if let empty {
            // Its ground is the color the switch carries on with if another one lands it early (`carryLight`): on
            // the container alone, not twice over where the window's glass shows through it.
            Tokens.Motion.withoutAnimation {
                empty.layer?.removeAllAnimations()
                empty.layer?.opacity = 1
                container.layer?.backgroundColor = empty.layer?.backgroundColor
                empty.layer?.backgroundColor = nil
            }
            empty.frame = container.bounds
            empty.autoresizingMask = [.width, .height]
            container.addSubview(empty)
        }
        if let page = old {
            let place = surface.convert(page.frame, from: clip)
            page.removeFromSuperview()
            page.frame = place
            page.autoresizingMask = []
            container.addSubview(page)
            // Its PDF viewer goes with it, over it: that's what you saw of it. Left behind, it was gone at once, and
            // WebKit's page under it, which you never saw, went in its place.
            if let document, document.superview === clip {
                let place = surface.convert(document.frame, from: clip)
                if let responder = window?.firstResponder as? NSView, responder.isDescendant(of: document) { typedInDocument = true }
                document.removeFromSuperview()
                document.frame = place
                document.autoresizingMask = []
                container.addSubview(document)
            }
        }
        let still = !Tokens.Motion.reduceMotion
        let whole = still ? slide.curve.duration : Tokens.Motion.crossfade
        let p = Double(min(max(progress, 0), 1))
        let duration = whole * (1 - p)
        let shown = SpacePeek.look(at: progress, onward: slide.direction > 0)
        // A moment ahead (`commitLead`): these reach the screen only with the switch's commit, tens of milliseconds
        // of work later. Timed from now, the page's fade began already that far in, a jump in light the eye takes for a
        // freeze, dark page to light; from here each starts at its first frame, holding the page as it is till then.
        let now = CACurrentMediaTime() + Self.commitLead

        /// From `from` to `to`, in `length` starting `delay` in; holding `from` until then.
        func animate(_ view: NSView, _ keyPath: String, from: Any, to: Any, delay: TimeInterval, length: TimeInterval,
                     timing: CAMediaTimingFunction) {
            guard let layer = view.layer else { return }
            layer.setValue(to, forKeyPath: keyPath)
            let change = CABasicAnimation(keyPath: keyPath)
            change.fromValue = from
            change.toValue = to
            change.beginTime = now + delay
            change.duration = length
            change.timingFunction = timing
            change.fillMode = .backwards
            layer.add(change, forKey: "space." + keyPath)
        }
        /// The view at `scale` about its middle, over AppKit's own transform for it (`scaledAboutMiddle`).
        func scaled(_ view: NSView, _ scale: CGFloat) -> CATransform3D { Self.scaledAboutMiddle(view, scale) }
        let near = 1 + Tokens.Motion.spaceDepth
        let onward = slide.direction > 0

        // The page that leaves goes off the new one, which is there whole under it from the start; each page's color
        // field (the band under the bar too) goes with it, and its content moves in depth (`SpacePeek.look`).
        surface.addSubview(container, positioned: .above, relativeTo: clip)
        // Between them, the new page's own color, shading it until it lifts (`SpacePeek.veil`).
        let veil = NSView(frame: surface.bounds)
        veil.wantsLayer = true
        veil.layer?.backgroundColor = cgColor(self.ground)
        veil.layer?.opacity = 0
        surface.addSubview(veil, positioned: .below, relativeTo: container)
        /// Over what's left of the switch, `progress` to the end, evenly in time: the value `at` each point the switch's
        /// look turns.
        func along(_ view: NSView, _ keyPath: String, _ at: (CGFloat) -> Any) {
            guard let layer = view.layer else { return }
            let marks = Array(Set([progress, CGFloat(Tokens.Motion.spaceGoing), 1].filter { $0 >= progress })).sorted()
            let change = CAKeyframeAnimation(keyPath: keyPath)
            change.values = marks.map(at)
            change.keyTimes = marks.map { NSNumber(value: Double(($0 - progress) / max(1 - progress, 0.0001))) }
            change.duration = max(duration, 0.001)
            change.beginTime = now
            change.fillMode = .both
            change.isRemovedOnCompletion = false
            layer.add(change, forKey: "space." + keyPath)
        }
        // The page leaving fades off the new one (`leavingFade`).
        let fade = still ? Self.leavingFade(whole: whole) * (1 - p) : duration
        let unseen = leavesUnseen
        leavesUnseen = false
        if let layer = container.layer {
            let going = CABasicAnimation(keyPath: "opacity")
            going.fromValue = unseen ? 0 : SpacePeek.look(at: progress, onward: onward).leaving.opacity
            going.toValue = 0
            going.beginTime = now
            going.duration = max(fade, 0.001)
            going.timingFunction = Tokens.Motion.drawer
            going.fillMode = .both
            going.isRemovedOnCompletion = false
            layer.add(going, forKey: "space.opacity")
        }
        // The shade holds while the old page goes, then lifts on the space switch's own length (even after a swipe's
        // quick settle) and the drawer's curve, slower and slower to the end, so the last of it goes gently.
        let shadeWhole = still ? Tokens.Motion.spaceSwitch.duration * Tokens.Motion.debugSlowdown : whole
        let lifts = Tokens.Motion.spaceShadeLifts
        let shadeLength = shadeWhole * (1 - max(p, lifts))
        // No shade at all (`spaceShade` 0): the veil stays out of the render server's way, hidden, rather than a
        // card-sized layer animated from nothing to nothing on every frame of the switch.
        if Tokens.Motion.spaceShade == 0 { veil.isHidden = true }
        if let layer = veil.layer, shadeLength > 0, Tokens.Motion.spaceShade > 0 {
            let lift = CABasicAnimation(keyPath: "opacity")
            lift.fromValue = SpacePeek.veil(at: progress)
            lift.toValue = 0
            lift.beginTime = now + shadeWhole * max(0, lifts - p)
            lift.duration = shadeLength
            lift.timingFunction = Tokens.Motion.drawer
            lift.fillMode = .both
            lift.isRemovedOnCompletion = false
            layer.add(lift, forKey: "space.opacity")
        }
        if still, let leaving = old {
            // No depth (`spaceDepth` 0): its scale is 1 the whole way, and an animation of it would only keep the
            // leaving page's layers animating for nothing.
            if Tokens.Motion.spaceDepth != 0 {
                along(leaving, "transform") { scaled(leaving, SpacePeek.look(at: $0, onward: onward).leaving.scale) }
            }
            Tokens.Motion.withoutAnimation { leaving.layer?.transform = scaled(leaving, onward ? near : 1) }
        }
        let landing = DispatchWorkItem { [weak self] in self?.landSpaceSlide() }
        spaceSlide = ([veil, container], old, leavingWebView, container, landing)
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.commitLead + max(duration, fade, shadeWhole * (1 - p)), execute: landing)
        // The coming page's content, once it's in the card: up to its place from where the look had it.
        return { view in
            guard still, Tokens.Motion.spaceComingMoves else { return }
            animate(view, "transform", from: scaled(view, shown.coming.scale), to: scaled(view, 1),
                    delay: 0, length: max(duration, 0.001), timing: slide.curve.timing)
        }
    }

    // MARK: Pages drawn ahead

    /// Where pages you're about to go to are drawn ahead (`warm`): in the window, so WebKit draws them, and hidden,
    /// so each stays hidden to itself (no `visibilitychange`, no animation frames, nothing that waits to be seen).
    /// A page shown from here moves into the card drawn already, and comes in a frame or two after the click
    /// (`cover`) rather than after its whole first paint.
    final class WarmRoom: NSView {}

    private lazy var warmRoom: WarmRoom = {
        let room = WarmRoom(frame: clip.bounds)
        room.isHidden = true
        room.autoresizingMask = [.width, .height]
        clip.addSubview(room, positioned: .below, relativeTo: nil)
        return room
    }()

    /// Draws `holder`'s page ahead, at the size it would show at in this card now, and again once the card has
    /// settled at another (`refitWarm`); or at `size`, where it will show somewhere else (another space's page, or a
    /// pane of its split: `PageWarmer.keepForSpaces`), which it keeps. False where it can't be: the holder is shown
    /// somewhere, or this card is mid-switch or shows a page at a size of its own.
    @discardableResult
    func warm(_ holder: PageHolder, size: NSSize? = nil) -> Bool {
        guard holder !== self.holder, holder.superview == nil || holder.superview === warmRoom, spaceSwitch == nil,
              pageSize == nil, bounds.width > 0, bounds.height > contentTop else { return false }
        let size = size ?? NSSize(width: bounds.width, height: bounds.height - contentTop)
        guard size.width > 0, size.height > 0 else { return false }
        warmRoom.frame = clip.bounds
        holder.autoresizingMask = []
        holder.frame = NSRect(origin: .zero, size: size)
        holder.pageSize = nil
        holder.topInset = 0
        holder.placeSizedPage()
        if holder.superview !== warmRoom { warmRoom.addSubview(holder) }
        if size == NSSize(width: bounds.width, height: bounds.height - contentTop) { warmAtOwnSize.remove(holder) } else { warmAtOwnSize.add(holder) }
        return true
    }

    /// Pages drawn ahead at a size of their own (`warm(_:size:)`): not this card's, so they don't follow it.
    private let warmAtOwnSize = NSHashTable<PageHolder>.weakObjects()

    /// Pages drawn ahead take the card's new size once it has settled: not every frame of a sidebar sliding beside it
    /// or of the window being resized, which would have each laid out again as often.
    private func refitWarm(to content: NSRect) {
        // Not while the root slides the cards to a new size frame by frame (the sidebar or the chat coming or going):
        // it lays them out again once the slide is done.
        let sliding = (superview as? BrowserRootView)?.cardTween?.isRunning == true
        guard let room = clip.subviews.first(where: { $0 is WarmRoom }), heldWidth == nil, !inLiveResize, !sliding else { return }
        for case let holder as PageHolder in room.subviews where holder.frame.size != content.size && !warmAtOwnSize.contains(holder) {
            holder.frame = content
            holder.placeSizedPage()
        }
    }

    override func viewDidEndLiveResize() {
        super.viewDidEndLiveResize()
        needsLayout = true
    }

    /// A page drawn ahead let go, unless it has been shown or taken somewhere else meanwhile.
    func cool(_ holder: PageHolder) {
        // Nor the page a switch brought, about to come out of there into the card.
        guard holder.superview === warmRoom, holder !== arriving?.holder else { return }
        warmAtOwnSize.remove(holder)
        holder.removeFromSuperview()
        holder.autoresizingMask = [.width, .height]
    }

    // MARK: A page coming in, a moment after the switch that brings it

    /// The page a switch between spaces brings, not in the card yet: its picture stands in its place (`stand`). A page
    /// coming into the window is the heaviest thing a switch does (hundreds of layers for a page of many parts), so it
    /// has a turn of its own, once the switch has landed, and waits for fingers already on the next swipe. Coming in
    /// while the lists were still sliding, it cost them a frame or two, and a heavy page's own frames many more (measured
    /// 2026-12-27: four of a landing's forty, down to two).
    private var arriving: (holder: PageHolder, webView: WKWebView, stand: PeekPicture, from: NSView?, waking: Tab?)?
    /// What waits for the page to be in the card (`whenPageIsIn`).
    private var arrivedWork: [() -> Void] = []

    /// Fingers are on a swipe between spaces: the page a switch brought waits for them too.
    var isSwiping: (() -> Bool)?

    /// The page a switch brought, on a turn of its own; not under fingers already on the next swipe, which would be held
    /// up by it, and often take its picture on with them (`takeArriving`).
    private func bringPageInWhenStill(after delay: TimeInterval = 0) {
        guard let coming = arriving?.holder else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, let arriving = self.arriving, arriving.holder === coming else { return }
            // With no picture of it to look at meanwhile, it comes as soon as it can.
            if self.isSwitchingSpaces, arriving.stand.hasPicture { self.afterSwitch { [weak self] in self?.bringPageInWhenStill() }; return }
            if self.isSwiping?() == true { self.bringPageInWhenStill(after: 0.1) } else { self.bringPageIn() }
        }
    }

    /// `work` at once with the shown page in the card, or as soon as it is.
    func whenPageIsIn(_ work: @escaping () -> Void) {
        if arriving == nil { work() } else { arrivedWork.append(work) }
    }

    /// The page a switch brought comes into the card, over its picture until it has drawn (`cover`): on its turn, or at
    /// once when something needs the page itself (a key, a click or a scroll meant for it).
    func bringPageIn() {
        guard let coming = arriving else { return }
        perfMark("bringPageIn")
        arriving = nil
        let waiting = arrivedWork
        arrivedWork = []
        defer { waiting.forEach { $0() } }
        // Taken somewhere else meanwhile (another window, the mini player): it's theirs.
        let place = coming.holder.superview
        guard coming.holder === holder, coming.webView === webView, coming.stand.superview === clip,
              place == nil || place === coming.from || place is WarmRoom else {
            coming.stand.removeFromSuperview()
            return
        }
        Tokens.Motion.withoutAnimation {
            coming.holder.alphaValue = 0
            coming.holder.frame = NSRect(x: 0, y: 0, width: clip.bounds.width, height: clip.bounds.height - contentTop)
        }
        clip.addSubview(coming.holder, positioned: .above, relativeTo: coming.stand)
        needsLayout = true
        cover(coming.holder, of: coming.webView, under: [coming.stand], picture: coming.stand, waking: coming.waking)
    }

    /// Another page comes before the last one was in: its picture, to go as that page would have.
    private func takeArriving() -> PeekPicture? {
        guard let coming = arriving else { return nil }
        arriving = nil
        arrivedWork = []
        return coming.stand
    }

    // MARK: Another tab's page, softly over the one you were on

    /// The page this card is about to be given is another tab's, chosen in the same space, each alone in the window: it
    /// comes in over the one you were on (`comeIn`) instead of taking its place at a cut.
    var comesSoftly = false {
        didSet { if !comesSoftly { runAfterSwitch() } }
    }

    /// The page coming in over what it replaces, bottom to top: the page you were on, and, from tab to tab quickly, the
    /// ones before it that were still seen through that.
    private var coming: (holder: PageHolder, under: [NSView])?
    /// The last page that set off so, when, and as which of them all: one chosen again while it was still coming in sets off
    /// anew, and the end of its first time isn't the end of this one.
    private var setOff: (page: ObjectIdentifier, at: CFTimeInterval, count: Int)?

    /// The bar's color while the page chosen is still out of sight (`cover`) over the one you were on: that one's. The bar
    /// is the page's own edge, so it goes as the page does (`barGoesWithTab`), not ahead of a page that takes a moment.
    private var barStays: NSColor?

    /// The band under the bar, and the ink on it, go to the color of the tab's page that comes in, over the same length and
    /// on the same curve. The ink turns as the color passes the middle, early on that curve.
    private func barGoesWithTab() {
        barStays = nil
        refreshGround(withTab: true)
        onBarColorChange?(Tokens.Motion.tabFade.duration * Tokens.Motion.debugSlowdown * 0.35)
    }

    /// Whether a page you left by choosing another tab is still seen under the one that comes, or is about to be: what
    /// would take it out of the card (the mini player taking its video) waits (`afterSwitch`).
    var isChangingTabs: Bool {
        comesSoftly || coming != nil || covering.map { $0.softly && $0.under.contains { $0 is PageHolder } } == true
    }

    /// Whether `newHolder`'s page can come in softly over the one shown: both are plain pages filling the card. A page of
    /// its own size, a PDF, the new tab's page, one shown elsewhere or in full screen, and one whose page has already been
    /// taken away (its tab closed), change at a cut.
    private func canComeSoftly(_ newHolder: PageHolder?, of tab: Tab?) -> Bool {
        guard comesSoftly, !isSwitchingSpaces, arriving == nil, covering == nil || covering?.softly == true, window?.isVisible == true,
              let newHolder, let tab, let old = webView, let oldHolder = holder, oldHolder !== newHolder, oldHolder.superview === clip,
              !oldHolder.isHidden, old.superview === oldHolder, old.fullscreenState == .notInFullscreen, tab.webView?.fullscreenState == .notInFullscreen,
              document == nil, tab.pdfViewer == nil, overlay == nil, elsewhere == nil, pageSize == nil,
              !showsNewTabPage, !(NewTabPageView.isOn && tab.isBlank) else { return false }
        return oldHolder.frame.size == NSSize(width: clip.bounds.width, height: clip.bounds.height - contentTop)
    }

    /// How strongly `view` shows right now, on its way in or in place.
    private func strength(of view: NSView) -> CGFloat {
        guard view.layer?.animation(forKey: Self.comingKey) != nil else { return view.alphaValue }
        // Set off a moment ago, and not on screen yet: the layer would say how it was before.
        if let setOff, setOff.page == ObjectIdentifier(view), CACurrentMediaTime() - setOff.at < 1.0 / 120 { return 0 }
        return CGFloat(view.layer?.presentation()?.opacity ?? 0)
    }
    private static let comingKey = "tab.opacity"

    /// The pages on the card as another tab is chosen, bottom to top, each as strong as it shows: the one you're on, and
    /// what still shows through it from the change before, which goes on coming in under the next. A page that hadn't drawn
    /// yet (`cover`) was never seen, and goes.
    private func pagesStillSeen() -> [NSView] {
        var seen = coming?.under ?? []
        coming = nil
        if let waiting = covering {
            wakeToken = nil
            if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
            clickMonitor = nil
            waiting.end.cancel()
            covering = nil
            seen = waiting.under
            putAway(waiting.holder, evenIfShown: true)
        } else if let holder {
            seen.append(holder)
        }
        seen.removeAll { $0.superview !== clip }
        // Tab after tab in a hurry: the lowest are as good as covered.
        while seen.count > 3 { putAway(seen.removeFirst()) }
        if let lowest = seen.first { standWhole(lowest) }
        return seen
    }

    /// `view` in its place at once, nothing seen through it.
    private func standWhole(_ view: NSView) {
        view.layer?.removeAnimation(forKey: Self.comingKey)
        Tokens.Motion.withoutAnimation { view.alphaValue = 1 }
    }

    /// A page no longer seen under the one that came: off the card, as whoever shows it next expects it. Not one shown
    /// again meanwhile, nor one another card or the mini player has by now.
    private func putAway(_ view: NSView, evenIfShown: Bool = false) {
        standWhole(view)
        guard view.superview === clip, evenIfShown || view !== holder else { return }
        view.removeFromSuperview()
        guard let left = view as? PageHolder else { return }
        left.autoresizingMask = [.width, .height]
        Self.paintGround(of: left.page, nil)
    }

    /// `holder`'s page, drawn, comes in over what it replaces (`under`), which stays whole under it till then: the light
    /// goes straight from one page to the other, never through the card's own color. It's the page itself from the first
    /// moment: a click or a scroll already goes to it. `strength`: how strongly it shows already.
    private func comeIn(_ holder: PageHolder, over under: [NSView], from strength: CGFloat = 0) {
        holder.wantsLayer = true
        coming = (holder, under)
        putLayerIn(holder, at: strength)
        barGoesWithTab()
        let count = (setOff?.count ?? 0) + 1
        setOff = (ObjectIdentifier(holder), CACurrentMediaTime(), count)
        guard !under.isEmpty, strength < 0.99, window?.isVisible == true else { return hasCome() }
        fadeIn(holder, from: strength) { [weak self] in if self?.setOff?.count == count { self?.hasCome() } }
    }

    /// The layer of `view`, just put in the card, is in it from now on, `view` as strong as it's to set off (`strength`).
    /// AppKit puts a layer where its view is only as the window next draws, and should Core Animation commit before that,
    /// as it does over and over while the page you're on scrolls, a fade on a layer still in no tree is thrown away: the
    /// page was there at a cut. So the window draws now, about a millisecond, before anything sets off.
    private func putLayerIn(_ view: NSView, at strength: CGFloat = 0) {
        guard view.layer?.superlayer !== clip.layer else { return }
        view.layer?.removeAnimation(forKey: Self.comingKey)
        Tokens.Motion.withoutAnimation { view.alphaValue = strength }
        window?.displayIfNeeded()
    }

    /// `view` goes from `strength` to whole; `then` once it has.
    private func fadeIn(_ view: NSView, from strength: CGFloat = 0, then: @escaping @MainActor () -> Void) {
        standWhole(view)
        let curve = Tokens.Motion.tabFade
        CATransaction.begin()
        CATransaction.setCompletionBlock { MainActor.assumeIsolated { then() } }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = strength
        fade.toValue = 1
        fade.duration = curve.duration * Tokens.Motion.debugSlowdown
        fade.timingFunction = curve.timing
        // A frame drawn before it starts has it as it sets off, not whole already.
        fade.fillMode = .backwards
        view.layer?.add(fade, forKey: Self.comingKey)
        CATransaction.commit()
    }

    /// The last page that came is in: what it came over goes, with the ones that came before it.
    private func hasCome() {
        guard let coming else { return }
        self.coming = nil
        standWhole(coming.holder)
        coming.under.forEach { putAway($0) }
        runAfterSwitch()
    }

    // MARK: A page coming in, until it has drawn

    /// The picture under the page a switch brought, until the switch lands (`show`).
    private weak var standing: PeekPicture?
    /// A page that came in, out of sight until WebKit has shown it drawn here (`cover`): what stands under it meanwhile,
    /// to go once it shows, and which of that is a picture of the page itself.
    /// `softly`: once drawn it comes in over that as another tab's page does (`comeIn`).
    private var covering: (holder: PageHolder, under: [NSView], picture: NSView?, fades: Bool, softly: Bool, end: DispatchWorkItem)?
    /// While a page back from sleep is out of sight: what says it has drawn, and what keeps clicks from it.
    private var wakeToken: SignalToken?
    private var clickMonitor: Any?
    #if DEBUG
    private var coverStarted: CFTimeInterval = 0
    #endif

    /// A page coming into the card shows at once whatever WebKit last drew of it: nothing, if it was put away a while
    /// (a blink of its plain color), or only its video on black, back from the mini player. It draws itself a moment
    /// later, slowly on a heavy page, and WebKit no longer holds the whole window still until then (`WebKitSetup`):
    /// the page stays out of sight meanwhile, over what's `under` it (the switch's picture of it, `picture`; or the
    /// page it replaces), past the switch's landing. At most `coverWait`. Over a picture it fades in (`endCover`); over
    /// the page it replaces it comes in as a tab you choose does (`softly`), or simply takes its place.
    ///
    /// A page coming back from sleep (`waking`) stays out of sight until it has something to show (`Tab.awaitsDrawing`),
    /// over the card in the page's color, or the switch's picture of it. At most `wakeWait`. It then shows as it goes on
    /// loading, yours to use: a picture of it in its place until it had loaded looked like the page and answered nothing.
    private func cover(_ holder: PageHolder, of webView: WKWebView, under: [NSView], picture: NSView?, waking: Tab? = nil, softly: Bool = false) {
        endCover()
        #if DEBUG
        coverStarted = CACurrentMediaTime()
        #endif
        debugLog("cover \(ObjectIdentifier(holder).hashValue % 10000) under=\(under.count) picture=\(picture != nil) waking=\(waking != nil)")
        Tokens.Motion.withoutAnimation { holder.alphaValue = 0 }
        let end = DispatchWorkItem { [weak self, weak holder] in self?.endCover(holder, animated: true) }
        covering = (holder, under, picture, picture != nil, softly, end)
        if let waking, waking.awaitsDrawing {
            wakeToken = waking.changed.observe { [weak webView] change in
                guard change == .woke else { return }
                // Drawn where it was put back before it shows.
                if webView?.afterNextPresentation({ end.perform() }) != true { end.perform() }
            }
            keepClicks(from: holder)
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.wakeWait, execute: end)
            return
        }
        guard webView.afterNextPresentation({ end.perform() }) else { endCover(); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.coverWait, execute: end)
    }

    /// The longest a page that came in waits out of sight to have drawn (`cover`).
    private static let coverWait: TimeInterval = 1
    /// The longest a page back from sleep waits out of sight to have drawn (`cover`).
    private static let wakeWait: TimeInterval = 2.5

    /// A page back from sleep takes no click until it shows: you can't see what it would land on.
    private func keepClicks(from holder: PageHolder) {
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self, weak holder] event in
            guard let self, let holder, event.window === self.window, self.covering?.holder === holder,
                  self.clip.bounds.contains(self.clip.convert(event.locationInWindow, from: nil)) else { return event }
            return nil
        }
    }

    /// The page back from the mini player, still out of sight (`cover`): its picture here has the card's last frame
    /// (`video.picture`) in the video's place (`video.rect`, in the web view's points), over the frame it had as you
    /// left it.
    func showVideoFrame(_ video: (picture: NSImage, rect: NSRect), of webView: WKWebView) {
        guard let covering, webView === self.webView, covering.holder === holder, let picture = covering.picture,
              picture.superview === clip else { debugLog("cover frame skipped"); return }
        debugLog("cover frame \(video.rect)")
        let frame = NSView(frame: clip.convert(video.rect, from: webView))
        frame.wantsLayer = true
        frame.layer?.contents = video.picture
        frame.layer?.contentsGravity = .resize
        frame.layer?.masksToBounds = true
        clip.addSubview(frame, positioned: .above, relativeTo: picture)
        self.covering?.under.append(frame)
    }

    /// The page that came in in sight, and what stood under it gone (a page it replaced, only if it's still here and
    /// not shown again): `holder`'s only, when given. `animated`: drawn now, it comes in over what's under it in a
    /// quick fade, so whatever differs (a picture taken a while ago, the card's frame a few times smaller than the
    /// page's) changes softly rather than at a cut.
    private func endCover(_ holder: PageHolder? = nil, animated: Bool = false) {
        guard let covering, holder == nil || covering.holder === holder else { return }
        perfMark("endCover")
        wakeToken = nil
        if let clickMonitor {
            NSEvent.removeMonitor(clickMonitor)
            self.clickMonitor = nil
        }
        #if DEBUG
        let took = Int((CACurrentMediaTime() - coverStarted) * 1000)
        #else
        let took = 0
        #endif
        debugLog("cover end \(ObjectIdentifier(covering.holder).hashValue % 10000) animated=\(animated) in=\(covering.holder.superview === clip) shown=\(covering.holder === self.holder) after=\(took)ms")
        self.covering = nil
        covering.end.cancel()
        let shown = self.holder
        let under = covering.under
        if animated, covering.softly {
            comeIn(covering.holder, over: under)
            return
        }
        let clear = { [weak self] in
            for view in under where view.superview === self?.clip && view !== shown {
                view.removeFromSuperview()
                // The page that stayed under at its own size (`show`) fills its place again wherever it goes next.
                if view is PageHolder { view.autoresizingMask = [.width, .height] }
            }
        }
        guard animated, covering.fades, !under.isEmpty else {
            Tokens.Motion.withoutAnimation { covering.holder.alphaValue = 1 }
            clear()
            if covering.softly {
                barGoesWithTab()
                runAfterSwitch()
            }
            return
        }
        Tokens.Motion.animate(Tokens.Motion.change, evenFromKeyboard: true, {
            covering.holder.animator().alphaValue = 1
        }, completion: { clear() })
    }

    // MARK: Swiping between spaces

    /// The page a swipe pulls in is the one a mini player's video is from: its picture has the card's frame now in the
    /// video's place (`video.rect`, in that page's points, the page `pageWidth` wide), so the video seems back in it as
    /// the card goes (`MiniPlayer.followSwipe`). It stays with the picture if the swipe lands.
    func peekVideoFrame(_ video: (picture: NSImage, rect: NSRect), pageWidth: CGFloat) {
        guard let picture = spacePeek?.picture, pageWidth > 0 else { return }
        peekFrame?.removeFromSuperview()
        let scale = picture.bounds.width / pageWidth
        let frame = NSView(frame: NSRect(x: video.rect.minX * scale, y: picture.top + video.rect.minY * scale,
                                         width: video.rect.width * scale, height: video.rect.height * scale))
        frame.wantsLayer = true
        frame.layer?.contents = video.picture
        frame.layer?.contentsGravity = .resize
        frame.layer?.masksToBounds = true
        picture.addSubview(frame)
        peekFrame = frame
    }
    private weak var peekFrame: NSView?

    /// The mini player's page, live in the picture of the page a swipe pulls in, showing only its video's part.
    private final class VideoHost: NSView {
        private let flips: Bool
        init(frame: NSRect, flipped: Bool) {
            flips = flipped
            super.init(frame: frame)
            autoresizesSubviews = false
        }
        required init?(coder: NSCoder) { fatalError() }
        override var isFlipped: Bool { flips }
    }
    private weak var videoHost: VideoHost?

    /// The page a swipe pulls in is the one a mini player's video is from: its page goes live into the picture, `rect`
    /// of it (the video, in the web view's points) in the same place there, so the video plays on in its page as it
    /// comes, under whatever is over the picture (the page you're leaving, its shade). Out of sight until WebKit has
    /// drawn it there, over the picture's frame meanwhile (`peekVideoFrame`). False with no swipe pulling a page in.
    func hostVideo(_ holder: PageHolder, of webView: WKWebView, at rect: NSRect) -> Bool {
        guard let picture = spacePeek?.picture, webView.isDescendant(of: holder), webView.bounds.width > 0 else { return false }
        unhostVideo()
        let scale = picture.bounds.width / webView.bounds.width
        let host = VideoHost(frame: NSRect(x: rect.minX * scale, y: picture.top + rect.minY * scale,
                                           width: rect.width * scale, height: rect.height * scale), flipped: holder.isFlipped)
        host.wantsLayer = true
        host.layer?.masksToBounds = true
        // Out of sight by its opacity, and in the window before the page moves in, straight from the card: a page out of a
        // window or in a hidden view, even for a moment, is hidden to WebKit, which then sent all of it anew (a big
        // page some 30 ms of the main thread, just as the fingers set off).
        host.alphaValue = 0
        picture.addSubview(host)
        let size = holder.frame.size
        holder.autoresizingMask = []
        host.addSubview(holder)
        holder.frame = NSRect(origin: .zero, size: size)
        // The video's part in the host's own points, which are the card's the holder is sized in: the page inside it
        // is in the screen's (`ActualSizeView`), more or fewer than the card's at another interface size. The holder
        // keeps undoing only that, so the page is drawn scaled into the picture, never laid out again.
        host.bounds = host.convert(rect, from: webView)
        videoHost = host
        let shown: @MainActor () -> Void = { [weak host] in
            guard let host else { return }
            Tokens.Motion.withoutAnimation { host.alphaValue = 1 }
        }
        if !webView.afterNextPresentation(shown) { shown() }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.coverWait, execute: shown)
        return true
    }

    /// The mini player's page out of the swipe's picture, if it's still there (a switch landing has put it in its
    /// place already, `show`).
    @discardableResult
    func unhostVideo() -> PageHolder? {
        guard let host = videoHost else { return nil }
        videoHost = nil
        let holder = host.subviews.first as? PageHolder
        holder?.removeFromSuperview()
        holder?.autoresizingMask = [.width, .height]
        host.removeFromSuperview()
        return holder
    }

    /// Mid-swipe, the page changes as far as the fingers have pulled the other space in, as the sidebar's lists and the
    /// window's color do: the page lifts (going on) and goes, and a picture of the other space's page comes in
    /// its place, all `share` of the way through the switch's own change. Letting go there, the switch carries on from
    /// it (`slideSpaces`); called off, the page comes back.
    /// `empty`: going from the space's empty page, a still of it, going off the picture as a page does.
    private var spacePeek: (direction: CGFloat, share: CGFloat, picture: PeekPicture, empty: NSView?)?
    /// The new page's color between the two meanwhile, for the dip in the switch's middle (`SpacePeek.veil`).
    private var peekVeil: NSView?
    /// The card's ground meanwhile: the other page's color, so the page fades into the color of the one coming, never
    /// into its own (a white page going to a dark one dims into it, rather than staying lit and then going out). The
    /// bar is each page's own edge over it (`refreshGround`), so it changes with them.
    private var peekGround: NSColor?
    /// The bar's ink meanwhile: light or dark as the colors on it are, as far as the swipe has come.
    private(set) var peekInk: NSColor?

    /// The other space's page mid-swipe: its picture across the top of the page's room, at the page's width, on the
    /// page's own color. The picture is drawn once in the screen's own format as the swipe begins, so following the
    /// fingers never has Core Animation convert it again (it took a few milliseconds a step on a large page).
    final class PeekPicture: NSView {
        private let picture = CALayer()
        private weak var shown: NSImage?
        var hasPicture: Bool { picture.contents != nil }
        /// Where the page starts, under the card's band.
        var top: CGFloat = 0 { didSet { if top != oldValue { needsLayout = true } } }
        /// The color of that band, the bar's with this page (`Tab.barColor`: a site's dark header over a white page); nil,
        /// the page's own.
        var bar: CGColor? {
            didSet {
                guard bar != oldValue else { return }
                Tokens.Motion.withoutAnimation { barLayer.backgroundColor = bar }
            }
        }
        private let barLayer = CALayer()
        /// Another space's empty page coming: its wordmark (`EmptySpaceMark.picture`), where it will be on it.
        var mark: NSImage? {
            didSet {
                guard mark !== oldValue else { return }
                Tokens.Motion.withoutAnimation {
                    markLayer.contents = mark
                    markLayer.contentsScale = pixelScale
                    if mark == nil { markLayer.removeFromSuperlayer() } else if markLayer.superlayer == nil { layer?.addSublayer(markLayer) }
                }
                needsLayout = true
            }
        }
        private let markLayer: CALayer = {
            let layer = CALayer()
            layer.contentsGravity = .resize
            return layer
        }()

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.masksToBounds = true
            layer?.addSublayer(barLayer)
            picture.contentsGravity = .resize
            layer?.addSublayer(picture)
        }

        required init?(coder: NSCoder) { fatalError() }

        nonisolated override var isFlipped: Bool { true }

        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            needsLayout = true
        }

        func show(_ image: NSImage?, colorSpace: CGColorSpace?) {
            if image !== shown {
                shown = image
                picture.contents = image.flatMap { image in
                    if let made = Self.made.object(forKey: image)?.image { return made }
                    // Not made yet: the picture as it is, shown now, and made off the main thread to take its place.
                    // Core Animation turns it into the screen's colors as it's committed, over 10 ms of the main thread
                    // for a big page: made ahead (`prepareAhead`), a swipe never comes to this.
                    guard let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
                    perfMark("peek picture waits")
                    Self.prepareAhead([image], colorSpace: colorSpace) { [weak self] done in
                        guard let self, self.shown === image else { return }
                        perfMark("peek picture in")
                        Tokens.Motion.withoutAnimation { self.picture.contents = done }
                    }
                    return source
                }
                picture.contentsScale = pixelScale
                needsLayout = true
            }
        }

        /// Pictures made ahead, by the picture they're of.
        private final class Made { let image: CGImage; init(_ image: CGImage) { self.image = image } }
        /// A few at most (each a page's worth of pixels, a few megabytes): the spaces either side, and a little more.
        private static let made: NSCache<NSImage, Made> = {
            let cache = NSCache<NSImage, Made>()
            cache.countLimit = 6
            return cache
        }()
        static func isPrepared(_ image: NSImage) -> Bool { made.object(forKey: image) != nil }

        /// Makes the pictures of the pages a swipe would bring in next, off the main thread, so its first step finds
        /// them ready instead of drawing one then (tens of milliseconds, a stall just as the fingers start).
        static func prepareAhead(_ images: [NSImage], colorSpace: CGColorSpace?, then: ((CGImage) -> Void)? = nil) {
            for image in images where made.object(forKey: image) == nil {
                guard let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { continue }
                // Once per picture: a swipe's first step and the switch before it both ask, and share the one made.
                let id = ObjectIdentifier(image)
                if making[id] != nil {
                    if let then { making[id]?.append(then) }
                    continue
                }
                making[id] = then.map { [$0] } ?? []
                nonisolated(unsafe) let key = image
                DispatchQueue.global(qos: .userInitiated).async {
                    let done = draw(source, colorSpace: colorSpace)
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated {
                            let waiting = making.removeValue(forKey: ObjectIdentifier(key)) ?? []
                            if let done { made.setObject(Made(done), forKey: key) }
                            // One that couldn't be made shows as it was taken, rather than not at all.
                            waiting.forEach { $0(done ?? source) }
                        }
                    }
                }
            }
        }
        /// Pictures being made off the main thread now (`prepareAhead`), and who waits for each.
        private static var making: [ObjectIdentifier: [(CGImage) -> Void]] = [:]

        override func layout() {
            super.layout()
            Tokens.Motion.withoutAnimation {
                barLayer.frame = NSRect(x: 0, y: 0, width: bounds.width, height: top)
                if mark != nil {
                    let page = NSRect(x: 0, y: top, width: bounds.width, height: max(0, bounds.height - top))
                    markLayer.frame = EmptySpaceMark.frame(in: page, flipped: isFlipped)
                }
                guard let image = shown, image.size.width > 0 else { picture.frame = .zero; return }
                picture.frame = NSRect(x: 0, y: top, width: bounds.width, height: round(bounds.width * image.size.height / image.size.width))
            }
        }

        /// The picture in 32-bit premultiplied pixels in `colorSpace`, as Core Animation draws them as they are.
        nonisolated private static func draw(_ source: CGImage, colorSpace: CGColorSpace?) -> CGImage? {
            let space = colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
            guard let context = CGContext(data: nil, width: source.width, height: source.height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
            context.interpolationQuality = .none
            context.draw(source, in: CGRect(x: 0, y: 0, width: source.width, height: source.height))
            return context.makeImage()
        }
    }

    /// The look of the two pages `progress` of the way through a switch: the one leaving, and the one coming.
    enum SpacePeek {
        struct Look: Equatable { var opacity: Float; var scale: CGFloat }
        /// How much of the new page's own color shades it `progress` of the way (`Motion.spaceShade`): lifting as the
        /// fingers go, all of it by the end.
        static func veil(at progress: CGFloat) -> Float {
            Float(Tokens.Motion.spaceShade * (1 - min(max(progress, 0), 1)))
        }

        static func look(at progress: CGFloat, onward: Bool) -> (leaving: Look, coming: Look) {
            let t = min(max(progress, 0), 1)
            let going = min(t / Tokens.Motion.spaceGoing, 1)
            let depth = Tokens.Motion.spaceDepth
            // Going on, the one leaving comes toward you, in depth, the whole way. Going back it stays its size and
            // only goes: drawn smaller about its middle, its top sank below the bar under the fingers, a drop. Only a
            // page's content moves: its color stays where the card is, round it too.
            // The coming page is there whole under the leaving one, which goes off it: faded in over its own color it
            // looked dimmed, and then lit up as it arrived, a flash.
            let still = !Tokens.Motion.spaceComingMoves
            return (Look(opacity: Float(1 - going), scale: onward ? 1 + depth * going : 1),
                    Look(opacity: 1, scale: still ? 1 : onward ? 1 - depth * (1 - t) : 1 + depth * (1 - t)))
        }


    }

    /// Shows the swipe `share` of the way to the space on that side (1: the next, -1: back), its page as `picture` on
    /// its own color. A share of nothing calls it off. `comesEmpty`: that space has no page, and its empty page comes,
    /// its wordmark on it.
    ///
    /// The space's empty page here goes as a page does: a still of it (`EmptyPageBackdrop.still`) over the picture,
    /// fading as the page would, for the switch to carry on with (`slideSpaces`).
    /// `barColor`: the color the bar above the page will have with the page that comes (its top edge's, `Tab.barColor`), which
    /// the bar goes toward as the fingers do; its ground where none.
    func peekSpace(direction: CGFloat, share: CGFloat, picture: NSImage?, ground: NSColor, barColor: NSColor? = nil, comesEmpty: Bool = false) {
        guard share > 0, direction != 0, !Tokens.Motion.reduceMotion, spaceSlide == nil else { endPeek(animated: true); return }
        let view: PeekPicture
        let empty: NSView?
        if let peek = spacePeek, peek.direction == direction {
            view = peek.picture
            empty = peek.empty
        } else {
            endPeek(animated: false)
            view = PeekPicture()
            surface.addSubview(view, positioned: .below, relativeTo: clip)
            view.mark = comesEmpty ? EmptySpaceMark.picture(in: effectiveAppearance) : nil
            empty = stillOfEmptyPage()
        }
        // The whole card, the band under the bar too, in the other page's color, its picture under the band.
        if view.frame != surface.bounds { view.frame = surface.bounds }
        view.top = contentTop
        view.bar = barColor.map { cgColor($0) }
        view.show(picture, colorSpace: window?.colorSpace?.cgColorSpace)
        spacePeek = (direction, share, view, empty)
        let veil = peekVeil ?? {
            let veil = NSView()
            veil.wantsLayer = true
            peekVeil = veil
            return veil
        }()
        if veil.superview !== surface { surface.addSubview(veil, positioned: .below, relativeTo: clip) }
        if veil.frame != surface.bounds { veil.frame = surface.bounds }
        // The empty page you're on, over both: it goes off them as the page would.
        if let empty {
            if empty.superview !== surface { surface.addSubview(empty, positioned: .below, relativeTo: clip) }
            if empty.frame != surface.bounds { empty.frame = surface.bounds }
        }
        let look = SpacePeek.look(at: share, onward: direction > 0)
        peekGround = ground
        // The bar goes to the next page's color as the page leaving goes off it (`look`), not as the fingers come: that page
        // is gone by the swipe's middle, and a bar still half the old color over the new page was out of step with it.
        // From the space's empty page, that page's own ground goes: the bar is the top of its card too.
        let leavingBar = empty != nil ? backdrop?.ground : showsNewTabPage ? newTabGround : (webView as? BrowserWebView)?.owner?.barColor
        peekInk = SpaceInfo.mix(leavingBar ?? self.ground, barColor ?? ground,
                                by: min(max(CGFloat(1 - look.leaving.opacity), 0), 1))
        refreshBand(animated: false)
        Tokens.Motion.withoutAnimation {
            surface.layer?.backgroundColor = cgColor(ground)
            view.layer?.backgroundColor = cgColor(ground)
            clip.layer?.opacity = look.leaving.opacity
            if let holder { holder.layer?.transform = scaledAboutMiddle(holder, look.leaving.scale) }
            view.layer?.opacity = look.coming.opacity
            view.layer?.transform = scaledAboutMiddle(view, look.coming.scale)
            veil.layer?.backgroundColor = cgColor(ground)
            veil.layer?.opacity = SpacePeek.veil(at: share)
            empty?.layer?.opacity = look.leaving.opacity
        }
    }

    /// Called off: the page comes back to its place as the lists spring home, and the picture goes.
    func endPeek(animated: Bool) {
        guard let peek = spacePeek else { return }
        spacePeek = nil
        let shown = (opacity: clip.layer?.opacity ?? 1, transform: holder?.layer?.transform ?? CATransform3DIdentity)
        peekGround = nil
        peekInk = nil
        Tokens.Motion.withoutAnimation {
            clip.layer?.opacity = 1
            if let holder { holder.layer?.transform = scaledAboutMiddle(holder, 1) }
        }
        refreshGround()
        let curve = Tokens.Motion.swipeSettle
        let length = curve.duration * Tokens.Motion.debugSlowdown * Double(max(peek.share, 0.2))
        // The other page's color goes on the settle's curve, most of it at the start: the ink turns early, with it.
        onBarColorChange?(animated ? length * 0.5 : nil)
        guard animated else {
            peek.picture.removeFromSuperview()
            peek.empty?.removeFromSuperview()
            peekVeil?.removeFromSuperview()
            peekVeil = nil
            return
        }
        for (layer, keyPath, from) in [(clip.layer, "opacity", shown.opacity as Any), (holder?.layer, "transform", shown.transform as Any)] {
            let back = CABasicAnimation(keyPath: keyPath)
            back.fromValue = from
            back.duration = length
            back.timingFunction = curve.timing
            layer?.add(back, forKey: "peek." + keyPath)
        }
        Tokens.Motion.withoutAnimation { peek.picture.layer?.opacity = 0 }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = SpacePeek.look(at: peek.share, onward: peek.direction > 0).coming.opacity
        fade.duration = length
        fade.timingFunction = curve.timing
        peek.picture.layer?.add(fade, forKey: "peek.opacity")
        let veil = peekVeil
        peekVeil = nil
        if let veil, let shown = veil.layer?.opacity, shown > 0 {
            Tokens.Motion.withoutAnimation { veil.layer?.opacity = 0 }
            let out = CABasicAnimation(keyPath: "opacity")
            out.fromValue = shown
            out.duration = length
            out.timingFunction = curve.timing
            veil.layer?.add(out, forKey: "peek.opacity")
        }
        // The empty page you're on comes back as the page would, its still over itself until then.
        if let empty = peek.empty, let shown = empty.layer?.opacity {
            Tokens.Motion.withoutAnimation { empty.layer?.opacity = 1 }
            let back = CABasicAnimation(keyPath: "opacity")
            back.fromValue = shown
            back.duration = length
            back.timingFunction = curve.timing
            empty.layer?.add(back, forKey: "peek.opacity")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + length) {
            peek.picture.removeFromSuperview()
            peek.empty?.removeFromSuperview()
            veil?.removeFromSuperview()
        }
    }

    /// The swipe let go on the other space: how far it had taken the switch, and its picture, for the switch to keep
    /// under the live page until that has drawn; and the still of the empty page you were on, for it to go on taking
    /// off.
    private func takePeek(direction: CGFloat) -> (share: CGFloat, picture: PeekPicture?, empty: NSView?) {
        guard let peek = spacePeek else { return (0, nil, nil) }
        spacePeek = nil
        peekGround = nil
        peekInk = nil
        refreshBand(animated: false)
        onBarColorChange?(nil)
        // The switch brings its own, from the same point.
        peekVeil?.removeFromSuperview()
        peekVeil = nil
        // The switch's animations start from where the look had the page; underneath, it's itself again.
        Tokens.Motion.withoutAnimation {
            clip.layer?.opacity = 1
            if let holder { holder.layer?.transform = scaledAboutMiddle(holder, 1) }
        }
        guard peek.direction == direction else {
            peek.picture.removeFromSuperview()
            peek.empty?.removeFromSuperview()
            return (0, nil, nil)
        }
        return (peek.share, peek.picture, peek.empty)
    }

    /// `view` at `scale` about its middle (its layer turns about its corner), over the transform AppKit itself gives
    /// its layer. A view whose bounds are scaled (a page's holder at another interface size, `ActualSizeView`) has a
    /// layer in its bounds' points and a transform from AppKit taking those to its frame: set outright, even to
    /// identity, that was lost, and the page drew at the interface size for as long as a switch or a swipe's look held
    /// it, a quarter larger at 125%. At 1 it's the layer as AppKit has it.
    static func scaledAboutMiddle(_ view: NSView, _ scale: CGFloat) -> CATransform3D {
        let middle = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        let look = CATransform3DMakeAffineTransform(CGAffineTransform(a: scale, b: 0, c: 0, d: scale,
                                                                      tx: middle.x * (1 - scale), ty: middle.y * (1 - scale)))
        guard view.bounds.width > 0, view.bounds.height > 0, !InterfaceScale.same(view.bounds.size, view.frame.size) else { return look }
        let own = CATransform3DMakeScale(view.frame.width / view.bounds.width, view.frame.height / view.bounds.height, 1)
        return CATransform3DConcat(look, own)
    }

    private func scaledAboutMiddle(_ view: NSView, _ scale: CGFloat) -> CATransform3D { Self.scaledAboutMiddle(view, scale) }

    /// The switch lands: what moved is put away, the page is as it was, and the page that left goes, unless it's been
    /// shown again meanwhile.
    private func landSpaceSlide(early: Bool = false) {
        guard let slide = spaceSlide else { return }
        perfMark("landSpaceSlide early=\(early)")
        spaceSlide = nil
        slide.landing.cancel()
        if early { carryLight(of: slide.container) }
        for key in ["space.transform", "space.opacity"] { clip.layer?.removeAnimation(forKey: key) }
        Tokens.Motion.withoutAnimation {
            clip.layer?.transform = CATransform3DIdentity
            clip.layer?.opacity = 1
        }
        // The page that left is at its own size again, wherever it's shown next.
        if let left = slide.holder {
            left.layer?.removeAnimation(forKey: "space.transform")
            Tokens.Motion.withoutAnimation { left.layer?.transform = scaledAboutMiddle(left, 1) }
        }
        holder?.layer?.removeAnimation(forKey: "space.transform")
        if let left = slide.holder, left.superview === slide.container {
            // Gone from sight: its own ground back now, not while it still faded out with WebKit's white in places
            // it hadn't drawn.
            Self.paintGround(of: slide.webView, nil)
            left.removeFromSuperview()
            left.autoresizingMask = [.width, .height]
        }
        slide.views.forEach { $0.removeFromSuperview() }
        runAfterSwitch()
    }

    /// A switch landing early, its page not yet gone (`Motion.spaceFade`): the page's color stays over the card for the
    /// rest of its fade, going on as the page was, so the light carries on rather than jumping as another switch starts.
    private func carryLight(of container: NSView) {
        guard let layer = container.layer, let color = layer.backgroundColor, (layer.presentation()?.opacity ?? 0) > 0.01,
              let fade = layer.animation(forKey: "space.opacity")?.copy() as? CAAnimation else { return }
        let left = fade.beginTime + fade.duration - CACurrentMediaTime()
        guard left > 0 else { return }
        let rest = PassThroughView(frame: container.frame)
        rest.autoresizingMask = [.width, .height]
        rest.wantsLayer = true
        rest.layer?.backgroundColor = color
        rest.layer?.opacity = 0
        rest.layer?.add(fade, forKey: "space.opacity")
        surface.addSubview(rest, positioned: .above, relativeTo: container)
        DispatchQueue.main.asyncAfter(deadline: .now() + left) { rest.removeFromSuperview() }
    }

    /// Puts a web view in the card, in its holder. The new one goes in before the old one leaves, so nothing flickers.
    func show(_ newWebView: WKWebView?, placeholderImage: NSImage? = nil) {
        // A page again: remove the shown-elsewhere placeholder.
        if newWebView != nil, elsewhere != nil { showElsewhere(nil) }
        perfMark("show begin")
        defer { perfMark("show end") }
        let slide = spaceSwitch
        // Taken before `spaceSwitch` is cleared: whether this page comes with a switch between spaces.
        let comesInSwitch = slide != nil || isSwitchingSpaces
        let emptyKept = emptyLeaving
        emptyLeaving = nil
        spaceSwitch = nil
        // The page you're on, said again while it's still coming in: it goes on coming.
        if slide == nil, coming != nil || covering?.softly == true, newWebView != nil, newWebView === webView, holder?.superview === clip {
            endPeek(animated: false)
            return
        }
        let softly = slide == nil && canComeSoftly((newWebView as? BrowserWebView)?.owner?.pageHolder, of: (newWebView as? BrowserWebView)?.owner)
        let seen = softly ? pagesStillSeen() : []
        // As the bar is now, before the page changes under it.
        let barBefore = softly ? barColor : nil
        if !softly {
            hasCome()
            endCover()
        }
        barStays = nil
        // The old page's own color, behind it to the card's top, for it to go with in a switch.
        let groundBefore = clip.layer?.backgroundColor
        // A swipe let go on the other space has taken the switch partway: it goes on from there. Any other page coming
        // in mid-swipe ends the look at once.
        let taken = slide.map { takePeek(direction: $0.direction) }
        let progress = taken?.share ?? 0
        if slide == nil { endPeek(animated: false) }
        guard newWebView !== webView else {
            taken?.picture?.removeFromSuperview()
            taken?.empty?.removeFromSuperview()
            return
        }
        // The page you were on may not have come in yet (paging on through the spaces): what you saw of it goes.
        let unarrived = takeArriving()
        // A switch still on screen lands before this one starts.
        landSpaceSlide(early: true)
        let old = webView, oldHolder = holder
        var lateHolder: PageHolder?
        var comingMove: ((NSView) -> Void)?
        let owner = (newWebView as? BrowserWebView)?.owner
        // A tab's page comes in the tab's own holder, with whatever is docked beside it.
        let newHolder = owner?.pageHolder
        // Live in the swipe's picture already (`hostVideo`), drawn whole: it simply takes its place.
        let hosted = newHolder != nil && videoHost.map { newHolder?.superview === $0 } == true
        // The space's empty page you were on goes with the switch as a page does: the swipe's still of it, or the one
        // kept as the switch began (`emptyPageLeaves`).
        let emptyGoing = slide != nil && old == nil && oldHolder == nil && newHolder != nil ? taken?.empty ?? emptyKept : slide != nil ? unarrived : nil
        if let still = taken?.empty, still !== emptyGoing { still.removeFromSuperview() }
        if let unarrived, unarrived !== emptyGoing { unarrived.removeFromSuperview() }
        // The page you were on goes with the switch, here still or already taken elsewhere (its tab shown in another
        // window). Its video going into the mini player waits for the switch to land (`afterSwitch`), so it goes live.
        let switching = slide != nil && (oldHolder != nil || emptyGoing != nil) && oldHolder !== newHolder
        let content = NSRect(x: 0, y: 0, width: clip.bounds.width, height: clip.bounds.height - contentTop)
        // Back from the panes a switch was still taking off (`BrowserRootView.leavePanes`), at this size: on screen
        // and drawn as it is, so it shows at once, not as a picture of a moment ago until it has drawn again.
        // So is one drawn ahead at this size (`warm`): in the window and drawn, it's what it was drawn ahead for.
        // Covered by its picture instead, one taken at another size, the two ghosted as one gave way to the other.
        let live = newHolder.map { holder in
            holder.window === window && holder.frame.size == content.size
                && (holder.superview?.superview is BrowserRootView.LeavingPanes || holder.superview is WarmRoom)
        } ?? false
        // With no switch, the page you were on stays under the new one until that has drawn (`cover`), and goes then.
        // Only under a page that comes in out of sight: one drawn already (`live`) takes its place at once. Left
        // under that, nothing took it away again: it stayed in the card under every page after, showing round a page
        // with a size of its own and on a space left empty, and its own tab, chosen again, stayed under the page left.
        // Nor under one back from sleep, which can take a while: the page you left, still there, would look as if
        // choosing the tab had done nothing. The card is in the new page's color until then.
        let keepsOld: PageHolder? = !softly && slide == nil && newWebView != nil && owner?.awaitsDrawing != true && !live && newHolder != nil && newHolder?.superview !== clip
            && old?.fullscreenState == .notInFullscreen && oldHolder !== newHolder && oldHolder?.superview === clip ? oldHolder : nil
        var covers: PageHolder?
        if let newHolder {
            if !hosted {
                newHolder.frame = content
                newHolder.autoresizingMask = [.width, .height]
            }
            newHolder.pageSize = pageSize
            // The Web Inspector docking beside a page with a size of its own makes room for itself.
            newHolder.onDockedRoomChange = { [weak self] in self?.needsLayout = true }
            if newHolder.superview !== clip {
                debugLog("show drawn ahead=\(newHolder.superview is WarmRoom)")
                // Coming with a switch between spaces, the page goes in only once the switch is on screen: WebKit holds
                // the main thread until a page coming into a window has painted (tens of milliseconds, the landing's
                // longest part), and the page is unseen for the switch's first part anyway.
                if switching { lateHolder = newHolder } else if softly {
                    Tokens.Motion.withoutAnimation { newHolder.alphaValue = 0 }
                    clip.addSubview(newHolder, positioned: .above, relativeTo: seen.last)
                } else {
                    if newWebView != nil, !live {
                        Tokens.Motion.withoutAnimation { newHolder.alphaValue = 0 }
                        covers = newHolder
                    }
                    if let keepsOld {
                        clip.addSubview(newHolder, positioned: .above, relativeTo: keepsOld)
                    } else {
                        clip.addSubview(newHolder, positioned: .below, relativeTo: placeholder)
                    }
                }
            }
        }
        webView = newWebView
        holder = newHolder
        // A holder hidden under a new tab's page shows again wherever it goes next; this card hides its own again
        // when it lays out (`placeNewTabPage`), right away, so a page never waits under that one.
        if oldHolder !== newHolder { oldHolder?.isHidden = false }
        needsLayout = true
        // The old page's holder goes, unless it's this one again (its tab has a new page) or another card has it by now.
        // One whose video is in full screen stays until that ends: WebKit puts the page back in it then, and taken
        // out now, the full screen would be left without it.
        // The page that left is whoever shows it next's to size, filling its place as ever.
        if let oldHolder, oldHolder !== newHolder {
            oldHolder.onDockedRoomChange = nil
            // Staying under the new page until that has drawn, it keeps its size, held at the card's top: a split
            // forming or parting with the switch (the card laid out again a moment later) would otherwise have WebKit
            // lay the page out at the new size and draw all of it again, for nothing, holding the main thread for
            // tens of milliseconds just after the landing (more for a page the mini player then takes at that
            // size, and again as it comes back). It fills its place again wherever it's shown next.
            oldHolder.autoresizingMask = oldHolder === keepsOld || (softly && oldHolder.superview === clip) ? [.minYMargin, .maxXMargin] : [.width, .height]
            oldHolder.pageSize = nil
            // At its own scale again wherever it's shown next (the mini player, another window).
            if old !== newWebView { Self.apply(scale: 1, to: old) }
            // Still seen, but no longer where you are: it lets go of the keyboard now, as a page taken out of the window does,
            // so nothing typed after choosing the other tab goes to it.
            if softly { (old as? BrowserWebView)?.letGoOfKeyboard() }
        }
        if let oldHolder, oldHolder !== newHolder, oldHolder.superview === clip {
            if let old, old.fullscreenState != .notInFullscreen {
                fullScreenWatch = old.observe(\.fullscreenState) { [weak self] page, _ in
                    // WebKit puts the page back as its full screen finishes: looked at once it has.
                    DispatchQueue.main.async { MainActor.assumeIsolated { self?.pageLeftFullScreen(page) } }
                }
            } else if let slide, newHolder != nil || showsEmptyPage {
                // To another page, or to the next space's empty page, there whole under it already.
                comingMove = slideSpaces(from: oldHolder, slide, progress: progress, ground: groundBefore, leavingWebView: old)
            } else if oldHolder !== keepsOld, !softly {
                oldHolder.removeFromSuperview()
            }
        } else if switching, let slide, newHolder != nil || (unarrived != nil && showsEmptyPage) {
            comingMove = slideSpaces(from: nil, slide, progress: progress, ground: groundBefore, empty: emptyGoing)
        }
        perfMark("show old out")
        if softly, let newHolder, let newWebView { bringSoftly(newHolder, of: newWebView, over: seen, drawn: live, tab: owner, bar: barBefore) }
        var keptPeek: PeekPicture?
        if let covers, let newWebView {
            // Coming with a switch from a space with no page, there's no page to stay under it: the swipe's picture
            // or the tab's own (only if made already), else the bare card shows until it has drawn, a blink.
            let picture = { (image: NSImage) -> PeekPicture in
                let view = PeekPicture()
                view.show(image, colorSpace: self.window?.colorSpace?.cgColorSpace)
                return view
            }
            let stand = slide == nil && !comesWithSwitch ? nil : taken?.picture
                ?? owner?.snapshot.flatMap { PeekPicture.isPrepared($0) && pictureFits($0) ? picture($0) : nil }
            if let stand {
                Tokens.Motion.withoutAnimation {
                    stand.layer?.removeAllAnimations()
                    stand.layer?.opacity = 1
                    stand.layer?.transform = CATransform3DIdentity
                    stand.layer?.backgroundColor = cgColor(ground)
                }
                stand.frame = clip.bounds
                stand.top = contentTop
                clip.addSubview(stand, positioned: .below, relativeTo: covers)
                if stand === taken?.picture { keptPeek = stand }
            }
            cover(covers, of: newWebView, under: (keepsOld.map { [$0] } ?? []) + (stand.map { [$0] } ?? []), picture: stand, waking: owner)
        }
        if let lateHolder {
            // The new page's colors first, the card's and its web view's own, so the switch never shows the old
            // page's color where the new one's is to be; then the switch to Core Animation, so it runs while WebKit
            // waits for the page it brings.
            refreshGround(animated: comesInSwitch, switchProgress: comesInSwitch ? progress : nil)
            // Under the page that comes, its picture (the swipe's, or the tab's own) until the switch lands: the live
            // page draws over it once WebKit has it, rather than the page being missing for those moments, a blink.
            // The tab's own picture only if it's made already (`PeekPicture.prepareAhead`): drawing one now would be
            // the very wait this keeps out of the landing.
            var stand: PeekPicture? = taken?.picture ?? owner?.snapshot.flatMap { picture in
                guard PeekPicture.isPrepared(picture), pictureFits(picture) else { return nil }
                let view = PeekPicture()
                view.show(picture, colorSpace: window?.colorSpace?.cgColorSpace)
                return view
            }
            if spaceSlide == nil { stand?.removeFromSuperview(); stand = nil }
            if let stand {
                Tokens.Motion.withoutAnimation {
                    stand.layer?.removeAllAnimations()
                    stand.layer?.opacity = 1
                    stand.layer?.transform = CATransform3DIdentity
                    stand.layer?.backgroundColor = cgColor(ground)
                }
                stand.frame = clip.bounds
                stand.top = contentTop
                clip.addSubview(stand, positioned: .below, relativeTo: placeholder)
                spaceSlide?.views.append(stand)
            }
            standing = stand
            if let stand { comingMove?(stand) }
            // Its own layer now, for the move to go on: one coming into a window for the first time has none yet.
            lateHolder.wantsLayer = true
            if let stand { spaceSlide?.views.removeAll { hosted ? false : $0 === stand } }
            if let stand, let newWebView, !hosted, !needsAtOnce(owner) {
                // The page itself on the next turn, its picture standing in till then.
                arriving = (lateHolder, newWebView, stand, lateHolder.superview, owner)
                bringPageInWhenStill()
            } else {
                if !hosted { Tokens.Motion.withoutAnimation { lateHolder.alphaValue = 0 } }
                CATransaction.flush()
                if let stand {
                    clip.addSubview(lateHolder, positioned: .above, relativeTo: stand)
                } else {
                    clip.addSubview(lateHolder, positioned: .below, relativeTo: placeholder)
                }
                if hosted {
                    Tokens.Motion.withoutAnimation {
                        lateHolder.frame = NSRect(x: 0, y: 0, width: clip.bounds.width, height: clip.bounds.height - contentTop)
                        lateHolder.autoresizingMask = [.width, .height]
                        lateHolder.alphaValue = 1
                    }
                    unhostVideo()
                }
                comingMove?(lateHolder)
                // Its picture stays past the switch's landing until the page has drawn.
                if let newWebView, !hosted {
                    cover(lateHolder, of: newWebView, under: stand.map { [$0] } ?? [], picture: stand, waking: owner)
                }
            }
        } else if keptPeek == nil {
            taken?.picture?.removeFromSuperview()
        }
        documentToken = owner?.changed.observe { [weak self] change in
            switch change {
            case .pdf:
                self?.refreshDocument()
                self?.refreshGround()
            case .themeColor, .darkPage, .topColor: self?.refreshGround()
            // A new tab's first address: its page is the page's now.
            case .url: self?.needsLayout = true
            default: break
            }
        }
        refreshDocument()
        placeholder.image = placeholderImage
        placeholder.isHidden = placeholderImage == nil
        // The page that left has its own ground back, whoever shows it next (one leaving in a switch, once it's gone);
        // the one that came has this card's.
        if spaceSlide?.webView !== old, !softly { Self.paintGround(of: old, nil) }
        // Another tab in the same space: the band (and the bar over it) goes to its color as its page comes in, or, where
        // that comes at a cut, is its color at once. In a switch between spaces it fades with the page.
        refreshGround(animated: comesInSwitch || softly, switchProgress: comesInSwitch ? progress : nil, withTab: softly)
    }

    /// Another tab's page (`holder`, in the card already) over the ones still `seen` there. `drawn` already, it sets off at
    /// once; else as soon as WebKit has drawn it (`cover`). One of those seen, chosen again before it was covered, comes on
    /// from as strongly as it still showed: from the same picture, only turned round.
    /// `bar`: the bar's color till now.
    private func bringSoftly(_ holder: PageHolder, of webView: WKWebView, over seen: [NSView], drawn: Bool, tab: Tab?, bar: NSColor?) {
        if let place = seen.firstIndex(where: { $0 === holder }) {
            let over = seen[(place + 1)...]
            let shown = over.reduce(strength(of: holder)) { $0 * (1 - strength(of: $1)) }
            var under = seen
            under.remove(at: place)
            if let lowest = under.first { standWhole(lowest) }
            if let top = under.last { clip.addSubview(holder, positioned: .above, relativeTo: top) }
            return comeIn(holder, over: under, from: shown)
        }
        if drawn { return comeIn(holder, over: seen) }
        var under = seen
        if tab?.awaitsDrawing == true {
            // Back from sleep, which can take a while: the page you left, still there, would look as if choosing the tab had
            // done nothing. The card's own color, the new page's, comes in over it meanwhile, and the page over that.
            let ground = NSView(frame: clip.bounds)
            ground.autoresizingMask = [.width, .height]
            ground.wantsLayer = true
            ground.layer?.backgroundColor = cgColor(self.ground)
            clip.addSubview(ground, positioned: .below, relativeTo: holder)
            under.append(ground)
            putLayerIn(ground)
            barGoesWithTab()
            fadeIn(ground) { [weak self, weak ground] in
                // The color alone from here: the pages under it are free to go where they're wanted.
                guard let self, let ground, let covering = self.covering, covering.under.contains(where: { $0 === ground }) else { return }
                covering.under.filter { $0 !== ground }.forEach { self.putAway($0) }
                self.covering?.under = [ground]
                self.runAfterSwitch()
            }
        } else if barColor != nil {
            barStays = bar
        }
        cover(holder, of: webView, under: under, picture: nil, waking: tab, softly: true)
    }

    /// A page that plays comes in with the switch itself: its picture would stand still in place of the video.
    private func needsAtOnce(_ tab: Tab?) -> Bool {
        guard let tab, let webView = tab.webView else { return true }
        return tab.isInMiniPlayer || tab.isPlayingAudio || PageVideos.shared.playing(in: webView, any: true) != nil
    }

    /// A page's full screen ended: WebKit put it back in its holder. Left here behind the page now shown, that holder
    /// goes, rather than staying under it with its page still on screen to itself.
    func pageLeftFullScreen(_ page: WKWebView) {
        guard page.fullscreenState == .notInFullscreen else { return }
        fullScreenWatch = nil
        if let left = page.superview, left !== holder, left.superview === clip { left.removeFromSuperview() }
        needsLayout = true
    }

    /// Puts the shown tab's PDF viewer over its page, or takes it away. Typing goes to it, as it did to
    /// the page.
    private func refreshDocument() {
        let owner = (webView as? BrowserWebView)?.owner
        let viewer: NSView? = owner?.pdfViewer
        guard viewer !== document else { return }
        if let document, document.superview === clip || document.superview === surface {
            // Typing was in the viewer going away: it goes back to the page rather than nowhere.
            if let window, let responder = window.firstResponder as? NSView, responder.isDescendant(of: document) {
                window.makeFirstResponder(webView)
            }
            document.removeFromSuperview()
        }
        if typedInDocument {
            typedInDocument = false
            window?.makeFirstResponder(webView)
        }
        document = viewer
        guard let viewer, let webView, let holder else { return }
        // The page's whole room, whatever the page's own size is: a page at a size of its own has a holder
        // smaller than that. Laid out again with the card.
        let room = NSRect(x: 0, y: 0, width: clip.bounds.width, height: max(0, clip.bounds.height - contentTop))
        needsLayout = true
        viewer.autoresizingMask = [.width, .height]
        viewer.frame = room
        clip.addSubview(viewer, positioned: .above, relativeTo: holder)
        if let window, window.firstResponder === webView { window.makeFirstResponder((viewer as? PDFViewerView)?.pdfView ?? viewer) }
    }

    func hidePlaceholder() {
        guard !placeholder.isHidden else { return }
        placeholder.isHidden = true
        placeholder.image = nil
    }

    /// Placeholder for a page shown in another sharing window (#162), with a Show Here button.
    private var elsewhere: ShownElsewhereView?
    /// The tab whose page is in another window, while the placeholder shows.
    private(set) weak var shownElsewhere: Tab?

    /// Shows that this tab's page is in another window (nil: show pages again). `showHere` moves it here.
    func showElsewhere(_ tab: Tab?, showHere: (() -> Void)? = nil) {
        shownElsewhere = tab
        guard let tab else {
            elsewhere?.removeFromSuperview()
            elsewhere = nil
            return
        }
        if let holder, holder.superview !== clip {
            // Already in the other window's card: just release it; its size and background are the other card's now.
            webView = nil
            self.holder = nil
            documentToken = nil
            refreshDocument()
            refreshGround()
        } else {
            show(nil)
        }
        let view = elsewhere ?? ShownElsewhereView()
        if elsewhere == nil {
            view.frame = NSRect(x: 0, y: 0, width: clip.bounds.width, height: max(0, clip.bounds.height - contentTop))
            view.autoresizingMask = [.width, .height]
            if header.superview === clip { clip.addSubview(view, positioned: .below, relativeTo: header) } else { clip.addSubview(view) }
            elsewhere = view
        }
        view.showHere.onClick = { _ in showHere?() }
    }
}

/// Placeholder for a page shown in another window (#162): the card background, "Shown in another window" and Show Here.
/// No page snapshot: its content would clash with the text.
final class ShownElsewhereView: NSView {
    private let ground = ColorView(color: Tokens.Color.cardBackground)
    private let message = Label(String(localized: "Shown in another window", comment: "Over a tab's picture, in place of its page, when another window has that page on screen."),
                                font: Tokens.Font.title(), color: Tokens.Color.textPrimary)
    let showHere = PillButton(title: String(localized: "Show Here", comment: "Button over a tab's picture that brings its page from the other window it's shown in to this one."),
                              style: .prominent)

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        message.alignment = .center
        [ground, message, showHere].forEach { addSubview($0) }
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(message.stringValue)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        ground.frame = bounds
        let height = message.lineHeight
        let button = NSSize(width: showHere.fittingWidth, height: Tokens.Page.controlHeight)
        let total = height + Tokens.Space.x4 + button.height
        let top = ((bounds.height + total) / 2).rounded()
        message.frame = NSRect(x: Tokens.Space.x4, y: top - height, width: max(0, bounds.width - Tokens.Space.x8), height: height)
        showHere.frame = NSRect(x: ((bounds.width - button.width) / 2).rounded(), y: top - total, width: button.width, height: button.height)
    }
}

private extension CACornerMask {
    static let all: CACornerMask = [.layerMinXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMinYCorner, .layerMaxXMaxYCorner]
}

/// A new tab's page (`PageCardView.showsNewTabPage`): a ground with the wordmark on it, and the command bar's field
/// always there in the middle, where the bar opens over it: drawn by the page while the bar is away, a click on it (or
/// anywhere) asking for the bar again.
final class NewTabPageView: ColorView {
    /// Off: ⌘T opens the floating command bar over the page you're on, as Kavoom first did, rather than a new, empty tab
    /// with its bar in the middle of Kavoom's own page; a window with no tab shows the empty page.
    static let isOn = false

    let mark = EmptySpaceMark()
    /// The bar's field at rest: its panel, the glass and the placeholder where the bar's own are.
    let field = FloatingPanelView()
    private let glass = PassiveImageView()
    private let placeholder = Label("", font: Tokens.Font.voice(22), color: Tokens.Color.textTertiary)
    var onClick: (() -> Void)?

    init() {
        super.init(color: nil)
        addSubview(mark)
        addSubview(field)
        field.radius = Tokens.Radius.search
        glass.image = Tokens.Symbol.image("magnifyingglass", size: Tokens.TypeSize.title)
        glass.contentTintColor = Tokens.Color.textTertiary
        glass.imageScaling = .scaleNone
        field.addSubview(glass)
        let font = Tokens.Font.voice(22)
        placeholder.attributedStringValue = NSAttributedString(string: String(localized: "Search or enter address", comment: "Placeholder of the command bar's field."),
                                                               attributes: [.font: font, .kern: Tokens.Font.voiceKern(font.pointSize), .foregroundColor: Tokens.Color.textTertiary])
        field.addSubview(placeholder)
        field.setAccessibilityElement(true)
        field.setAccessibilityRole(.button)
        field.setAccessibilityLabel(String(localized: "Search or enter address", comment: "Placeholder of the command bar's field."))
    }

    /// The field where the bar's opens over the page (`CommandBarController.panelFrame`), its insides as the bar lays
    /// out its own (`layoutPanel`).
    func placeField(in content: NSRect) {
        let margin = Tokens.Space.x8
        let width = min(Tokens.Metric.commandBarWidth, content.width - margin * 2), height = Tokens.Metric.commandBarFieldHeight
        field.frame = NSRect(x: round(content.width / 2 - width / 2), y: round(content.height / 2 - height / 2), width: max(0, width), height: height)
        let inset = Tokens.Space.x1, iconSize = Tokens.Space.x6
        let iconMid = inset + CardRow.inset + Tokens.Metric.favicon / 2
        let flipped = field.isFlipped
        func y(_ h: CGFloat) -> CGFloat { flipped ? (height - h) / 2 : (height - h) / 2 }
        glass.frame = NSRect(x: iconMid - iconSize / 2, y: y(iconSize), width: iconSize, height: iconSize)
        // The field's own text inset and its editor's padding put the bar's text this far past where its rows' titles start.
        let x = inset + CommandRowView.titleX + 2
        placeholder.frame = NSRect(x: x - Label.inset, y: placeholder.centeredY(in: height), width: max(0, width - x - Tokens.Space.x4), height: placeholder.lineHeight)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func mouseDown(with event: NSEvent) { onClick?() }
    override var mouseDownCanMoveWindow: Bool { false }

    /// The resting field is a picture of the bar's: a click on it is a click on the page, which opens the bar.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        if let hit, hit === field || hit.isDescendant(of: field) { return self }
        return hit
    }
}

/// What covers a card's page (Reader): under the bar above the page it reaches up under the bar's band, as the page's
/// own color does, and keeps what it shows below it.
protocol CardOverlay: AnyObject {
    /// How much of its top is under the bar.
    var barInset: CGFloat { get set }
}
