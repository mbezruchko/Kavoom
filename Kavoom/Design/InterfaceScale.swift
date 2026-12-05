import AppKit

/// Settings › Appearance › Interface size: all of Kavoom's own interface larger or smaller together: the sidebar, the
/// bar above the page, the toolbar's buttons, the command bar, Kavoom's menus, panels and sheets, Settings, History and
/// the new tab page. Web pages aren't part of it: they stay at the screen's own points and their own zoom (Page zoom,
/// ⌘+ and ⌘−), as a site's text never grows because the browser's buttons did.
///
/// Nothing is drawn small and blown up. A window's content view takes bounds that much smaller than its frame
/// (`fit`), so every view lays out in the points it always has, and AppKit draws each one at the scale it's shown at:
/// text, symbols and edges come out crisp, the text on whole pixels. A web page sits in a view that undoes it
/// (`ActualSizeView`), so WebKit lays it out and draws it exactly as at 100%.
@MainActor
enum InterfaceScale {
    /// The sizes offered, as a share of the interface as designed.
    static let steps: [CGFloat] = [0.8, 0.9, 1, 1.1, 1.25, 1.5]

    /// The size chosen: 1 is the interface as designed.
    static var current: CGFloat {
        get { stored }
        set {
            let scale = nearestStep(to: newValue)
            guard scale != stored else { return }
            stored = scale
            if scale == 1 { UserDefaults.standard.removeObject(forKey: key) } else { UserDefaults.standard.set(Double(scale), forKey: key) }
            refitAllWindows()
            changed.send()
        }
    }

    /// After `current` changes, once the open windows have taken it: for what measures the window's own parts in the
    /// content's points (Kavoom Mini's and an app's traffic lights).
    static let changed = Signal<Void>()

    private static let key = "InterfaceScale"
    /// Read once: layout asks for it all the time.
    private static var stored: CGFloat = load(from: .standard)

    /// The size `by` steps from `scale` (+1 a step larger), held at the smallest and largest.
    static func step(from scale: CGFloat, by steps: Int) -> CGFloat {
        let index = self.steps.firstIndex(of: nearestStep(to: scale)) ?? self.steps.firstIndex(of: 1) ?? 0
        return self.steps[min(max(index + steps, 0), self.steps.count - 1)]
    }

    static func nearestStep(to scale: CGFloat) -> CGFloat {
        steps.min { abs($0 - scale) < abs($1 - scale) } ?? 1
    }

    /// The size saved, or, from before there was one, Settings › Appearance › Sidebar size taken as the nearest whole
    /// interface size: Small a step down, Large a step up (it made the sidebar's type 15% larger).
    static func load(from defaults: UserDefaults) -> CGFloat {
        let saved = defaults.double(forKey: key)
        if saved > 0 { return nearestStep(to: saved) }
        guard let old = defaults.string(forKey: oldKey) else { return 1 }
        defaults.removeObject(forKey: oldKey)
        let scale: CGFloat = switch old {
        case "small": 0.9
        case "large": 1.1
        default: 1
        }
        if scale != 1 { defaults.set(Double(scale), forKey: key) }
        return scale
    }
    private static let oldKey = "SidebarSize"

    /// A size as people read it: "110%".
    static func percent(_ scale: CGFloat) -> String { ZoomLevels.percent(scale) }

    // MARK: Windows

    /// Draws `content`, a window's content view, at the interface size: its bounds that much smaller than its frame,
    /// keeping their origin. AppKit keeps the two in proportion as the window resizes, but doesn't autoresize the
    /// subviews of a view whose bounds are scaled: the content view calls this from `setFrameSize` with its bounds'
    /// size before (`old`), and its subviews are moved and sized as their masks say.
    static func fit(_ content: NSView, from old: NSSize? = nil, scale: CGFloat = current) {
        let wanted = NSSize(width: content.frame.width / scale, height: content.frame.height / scale)
        let before = old ?? content.bounds.size
        if !same(content.bounds.size, wanted) {
            content.setBoundsSize(wanted)
            content.needsLayout = true
        }
        if !same(before, content.bounds.size) { autoresizeSubviews(of: content, from: before) }
    }

    /// The interface size changed: every window drawn at it takes the new one, and the pages in them stay as they
    /// were (`ActualSizeView`), once, not on every frame. AppKit gives each view its new scale to draw at (and tells
    /// it, `viewDidChangeBackingProperties`), but draws again only what's asked to: the interface is, once, at its new
    /// sharpness, and laid out again for what's measured in pixels (hairlines, icons drawn to their pixels). A page,
    /// at the size it was, is left alone.
    static func refit(_ window: NSWindow) {
        guard let content = window.contentView as? InterfaceScaled, content.followsInterfaceScale else { return }
        fit(content)
        content.interfaceScaleChanged()
        var hosts: [ActualSizeView] = []
        func redraw(_ view: NSView) {
            for subview in view.subviews {
                if let host = subview as? ActualSizeView {
                    hosts.append(host)
                    continue
                }
                subview.needsLayout = true
                subview.needsDisplay = true
                redraw(subview)
            }
        }
        redraw(content)
        // Laid out at the new size first, so a page takes its new size once, from where its holder ends up: taken
        // before, from where the holder still was, it went to a size it never shows at first (1597 points, then 1424
        // at 110%), and the page was laid out twice. A holder whose frame stayed (one of a fixed width) takes the
        // new scale after.
        content.layoutSubtreeIfNeeded()
        for host in hosts { host.refit() }
    }

    static func refitAllWindows() {
        for window in NSApp.windows { refit(window) }
    }

    // MARK: Autoresizing, done by hand

    /// Moves and sizes `view`'s subviews from bounds of `old` to its bounds now, as their autoresizing masks say: what
    /// AppKit does for a view whose bounds aren't scaled.
    static func autoresizeSubviews(of view: NSView, from old: NSSize, masks: ((NSView) -> NSView.AutoresizingMask)? = nil) {
        guard view.autoresizesSubviews else { return }
        let new = view.bounds.size
        let pixels = view.window?.backingScaleFactor ?? 2
        for subview in view.subviews {
            let mask = masks?(subview) ?? subview.autoresizingMask
            guard !mask.isEmpty else { continue }
            let frame = autoresized(subview.frame, mask: mask, from: old, to: new, pixels: pixels)
            // Not for a difference of a rounding error: a page given a new size lays itself out again.
            if !same(frame.origin, subview.frame.origin) || !same(frame.size, subview.frame.size) { subview.frame = frame }
        }
    }

    /// `frame` in a superview going from `old` to `new`: what changes is shared among the flexible margins and size
    /// along each axis, in proportion to them (evenly when they're all nothing), as AppKit shares it, a shared change
    /// coming down to the pixel below (`pixels` to a point) as AppKit's does.
    nonisolated static func autoresized(_ frame: NSRect, mask: NSView.AutoresizingMask, from old: NSSize, to new: NSSize, pixels: CGFloat = 2) -> NSRect {
        func axis(_ low: CGFloat, _ size: CGFloat, _ high: CGFloat, flexible: (low: Bool, size: Bool, high: Bool), by delta: CGFloat) -> (low: CGFloat, size: CGFloat) {
            let parts = [(flexible.low, low), (flexible.size, size), (flexible.high, high)].filter(\.0).map { max(0, $0.1) }
            guard !parts.isEmpty, delta != 0 else { return (low, size) }
            let total = parts.reduce(0, +)
            func share(_ isFlexible: Bool, _ value: CGFloat) -> CGFloat {
                guard isFlexible else { return 0 }
                return total > 0 ? delta * max(0, value) / total : delta / CGFloat(parts.count)
            }
            let moved = low + share(flexible.low, low), sized = max(0, size + share(flexible.size, size))
            guard parts.count > 1 else { return (moved, sized) }
            return ((moved * pixels).rounded(.down) / pixels, (sized * pixels).rounded(.down) / pixels)
        }
        let x = axis(frame.minX, frame.width, old.width - frame.maxX,
                     flexible: (mask.contains(.minXMargin), mask.contains(.width), mask.contains(.maxXMargin)), by: new.width - old.width)
        let y = axis(frame.minY, frame.height, old.height - frame.maxY,
                     flexible: (mask.contains(.minYMargin), mask.contains(.height), mask.contains(.maxYMargin)), by: new.height - old.height)
        return NSRect(x: x.low, y: y.low, width: x.size, height: y.size)
    }

    nonisolated static func same(_ a: NSSize, _ b: NSSize) -> Bool {
        abs(a.width - b.width) < 0.001 && abs(a.height - b.height) < 0.001
    }

    nonisolated static func same(_ a: NSPoint, _ b: NSPoint) -> Bool {
        abs(a.x - b.x) < 0.001 && abs(a.y - b.y) < 0.001
    }
}

/// A window's content view drawn at the interface size (`InterfaceScale.fit`). It calls `fit` from `setFrameSize`,
/// and hears when the size changes, for what lies outside it (a window's traffic lights, its smallest size).
@MainActor
protocol InterfaceScaled: NSView {
    var followsInterfaceScale: Bool { get }
    func interfaceScaleChanged()
}

/// A window's content drawn at the interface size around one view of Kavoom's own that fills it (the Passwords window's):
/// the window's own smallest size grows and shrinks with it, so the view always has the same room.
final class InterfaceScaledHost: NSView, InterfaceScaled {
    let content: NSView
    /// The window's smallest content size, in the content's points.
    private let contentPointsMinSize: NSSize

    init(_ content: NSView, frame: NSRect, minSize: NSSize) {
        self.content = content
        contentPointsMinSize = minSize
        super.init(frame: frame)
        content.frame = bounds
        content.autoresizingMask = [.width, .height]
        addSubview(content)
    }

    required init?(coder: NSCoder) { fatalError() }

    var followsInterfaceScale: Bool { true }

    override func setFrameSize(_ newSize: NSSize) {
        let old = bounds.size
        let appKitResizes = InterfaceScale.same(bounds.size, frame.size)
        super.setFrameSize(newSize)
        InterfaceScale.fit(self, from: appKitResizes ? bounds.size : old)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        InterfaceScale.fit(self)
        interfaceScaleChanged()
    }

    func interfaceScaleChanged() {
        let scale = pointScale
        window?.contentMinSize = NSSize(width: ceil(contentPointsMinSize.width * scale), height: ceil(contentPointsMinSize.height * scale))
    }
}

extension NSView {
    /// How many of the window's points one of this view's takes: the interface size in a window drawn at it, inside
    /// any `ActualSizeView` 1 again. Outside a window, as far up as it's held.
    var pointScale: CGFloat {
        let size = convert(NSSize(width: 1, height: 1), to: nil)
        return abs(size.width) > 0 ? abs(size.width) : 1
    }

    /// The interface size its window is drawn at (`InterfaceScale.fit`): its content view's, 1 in a window that isn't
    /// drawn at it (the mini player's, a pop-up's) and out of every window. Unlike `pointScale`, never a scale a view
    /// on the way draws at on purpose (the mini player showing its video's part of a page, larger).
    var windowInterfaceScale: CGFloat { window?.contentView?.pointScale ?? 1 }

    /// Pixels on screen to one of this view's points: what a layer it draws into by hand takes as its
    /// `contentsScale`, so it's as sharp as the views around it at any interface size.
    var pixelScale: CGFloat { (window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2) * pointScale }

    /// `rect`, in this view's points, moved and sized by less than a pixel to lie on whole pixels of the screen, as
    /// many across as down it covers: the frame for a layer drawn by hand at exactly its pixels, so it isn't resampled
    /// at an interface size that makes a point part of a pixel more or less (110%: 2.2 on Retina). AppKit does as much
    /// for its own image views. Where a point is whole pixels (100%, 150% on Retina) and out of a window, `rect` as it
    /// is, as before there were interface sizes: laid out mid-scroll, it would stay off by as much once scrolled back.
    func onWholePixels(_ rect: NSRect) -> NSRect {
        let pixels = pixelScale
        guard window != nil, abs(pixels - pixels.rounded()) > 0.001 else { return rect }
        return backingAlignedRect(rect, options: [.alignMinXNearest, .alignMinYNearest, .alignWidthNearest, .alignHeightNearest])
    }

    /// `rect` with each edge on the nearest whole pixel of the screen, as AppKit's own layout puts a view's frame: for
    /// frames placed by hand beside ones AppKit places. Where a point is whole pixels (100%, 150% on Retina), as it is.
    /// At 110% a frame placed a fraction of a pixel off where AppKit puts it was moved there and back every pass, and a
    /// page in it laid out again each time.
    func onPixelEdges(_ rect: NSRect) -> NSRect {
        let pixels = pixelScale
        guard window != nil, abs(pixels - pixels.rounded()) > 0.001 else { return rect }
        return backingAlignedRect(rect, options: .alignAllEdgesNearest)
    }

    /// Every view under this one, depth first.
    var descendants: [NSView] {
        subviews.flatMap { [$0] + $0.descendants }
    }
}

/// Holds web content (a tab's page in its `PageHolder`, History's page, Reader's) at the screen's own points inside an
/// interface drawn larger or smaller (`InterfaceScale`): its bounds undo the interface size of the window it's in, so
/// WebKit lays out what's in it and draws it as at 100%, crisp, and a page keeps its own zoom. Its subviews are in
/// those points. Only the interface size: a view that draws a page larger or smaller on purpose (the mini player
/// showing its video's part, a swipe's picture with that page live in it) has it drawn so, never laid out again.
///
/// Two things AppKit would do for a view whose bounds aren't scaled it does itself: it moves and sizes its subviews
/// as their masks say, and it keeps its point (0, 0) on a whole pixel, which the scale above it seldom leaves it on:
/// WebKit draws a page from there, and half a pixel off, the whole page is blurred. Subviews that fill it go from
/// (0, 0) (`room`); the half pixel's difference at the far edges is never seen.
class ActualSizeView: NSView {
    /// How many of its own points one of its window content's takes: the interface size it's in, 1 outside it.
    private(set) var undoneScale: CGFloat = 1
    /// The scale it undoes changed (it moved into a window drawn at another size, or the size changed): History's
    /// page, which is Kavoom's own, zooms by as much to follow the interface after all.
    var onScaleChange: ((CGFloat) -> Void)?

    /// Its whole room for what fills it, from (0, 0), in its own points.
    var room: NSRect { NSRect(origin: .zero, size: bounds.size) }

    // MARK: Autoresizing masks, kept here while the bounds are scaled

    /// What's in it is sized as its autoresizing mask says, by hand while the bounds are scaled (AppKit doesn't
    /// autoresize then). The masks themselves are kept here meanwhile and each view's own is empty: AppKit's layout
    /// makes a view's mask into constraints measured against this view's frame, not its bounds, so a page whose mask
    /// said "as wide as the holder" was, to AppKit, a tenth narrower at 110%, and WebKit, which lays its own drawing out
    /// by those constraints, drew the page clipped to that. With an empty mask the constraints are the page's frame as
    /// it is, which is right. Back at the same scale, or taken out, a view gets its mask back.
    private var keptMasks: [ObjectIdentifier: NSView.AutoresizingMask] = [:]
    private var isScaled: Bool { !InterfaceScale.same(bounds.size, frame.size) }

    /// The mask `view` is sized by: the one kept for it while the bounds are scaled, else its own.
    func autoresizingMask(of view: NSView) -> NSView.AutoresizingMask { keptMasks[ObjectIdentifier(view)] ?? view.autoresizingMask }

    /// Gives a subview its autoresizing mask: kept here while the bounds are scaled (its own stays empty), else its own.
    func setAutoresizingMask(_ mask: NSView.AutoresizingMask, of view: NSView) {
        if view.superview === self, isScaled {
            keptMasks[ObjectIdentifier(view)] = mask
            if !view.autoresizingMask.isEmpty { view.autoresizingMask = [] }
        } else {
            keptMasks[ObjectIdentifier(view)] = nil
            view.autoresizingMask = mask
        }
    }

    /// Takes the masks into keeping as the bounds become scaled, and gives them back as they stop being. A mask set on
    /// a subview by other code while scaled is taken in too.
    private func keepMasks() {
        // A view whose mask changes is laid out again: what's in it (WebKit's own drawing, in a page) is placed by
        // what AppKit now makes of it.
        if isScaled {
            for view in subviews where !view.autoresizingMask.isEmpty {
                keptMasks[ObjectIdentifier(view)] = view.autoresizingMask
                view.autoresizingMask = []
                view.needsLayout = true
            }
        } else if !keptMasks.isEmpty {
            for view in subviews {
                guard let mask = keptMasks[ObjectIdentifier(view)] else { continue }
                view.autoresizingMask = mask
                view.needsLayout = true
            }
            keptMasks = [:]
        }
    }

    override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        if isScaled { keepMasks() }
    }

    override func willRemoveSubview(_ subview: NSView) {
        // It leaves with its own mask, for wherever it goes next.
        if let mask = keptMasks.removeValue(forKey: ObjectIdentifier(subview)) { subview.autoresizingMask = mask }
        super.willRemoveSubview(subview)
    }

    override func setFrameSize(_ newSize: NSSize) {
        let old = bounds.size
        // Its window's interface size changed and it hasn't taken it yet: AppKit would size what's in it for the
        // size it's leaving (a page at 1295 points on its way from 1452 to 1424 at 110%), laid out once for nothing.
        // `refit` sizes it once, for the new one.
        let rescales = window != nil && abs(windowInterfaceScale - undoneScale) > 0.0001
        // AppKit autoresizes the subviews itself only while the bounds aren't scaled.
        let appKitResizes = !rescales && InterfaceScale.same(bounds.size, frame.size)
        let resizes = autoresizesSubviews
        if rescales { autoresizesSubviews = false }
        super.setFrameSize(newSize)
        if rescales { autoresizesSubviews = resizes }
        guard !isMoving else { return }
        refit(from: appKitResizes ? bounds.size : old)
    }

    /// Partway through `move(into:at:)`: it takes its new scale and size once, at the end.
    private var isMoving = false

    /// Moves it into `host` at `frame` (in the host's points), what's in it resized once, from how it was to how it
    /// ends up: going to a window drawn at another size, put in the host first and sized after, a page would be laid
    /// out at a size it never shows at in between.
    func move(into host: NSView, at frame: NSRect) {
        let before = bounds.size
        let resizes = autoresizesSubviews
        autoresizesSubviews = false
        isMoving = true
        host.addSubview(self)
        self.frame = frame
        isMoving = false
        autoresizesSubviews = resizes
        refit(from: before)
    }

    override func setFrameOrigin(_ newOrigin: NSPoint) {
        super.setFrameOrigin(newOrigin)
        alignOrigin()
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        if !isMoving { refit() }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if !isMoving { refit() }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        alignOrigin()
    }

    override func layout() {
        // AppKit's layout sets each subview from what it makes of its autoresizing mask, which it measures against
        // this view's frame, not its bounds: with the bounds scaled the page would be sized to the frame's points
        // (1295 of 1424 at 110%), WebKit would lay its own drawing out for that size, and set back by hand after, the
        // page drew clipped to it, reflowing twice on every pass. While the bounds are scaled, what's in it is sized by
        // hand alone (`InterfaceScale.autoresizeSubviews`, from `setFrameSize` and `refit`), and AppKit's pass is left out.
        keepMasks()
        if InterfaceScale.same(bounds.size, frame.size) { super.layout() }
        alignOrigin()
    }

    /// Its frame's size in `host` with what's in it kept at its size: going between a window drawn at the interface
    /// size and one that isn't (the mini player's), a page stays the size it's laid out at and never reflows.
    func frameSize(keepingItsPointsIn host: NSView) -> NSSize {
        let scale = host.windowInterfaceScale
        return NSSize(width: bounds.width / scale, height: bounds.height / scale)
    }

    /// Takes the scale of where it is now, its subviews keeping their place in its points.
    func refit(from old: NSSize? = nil) {
        let before = old ?? bounds.size
        // Out of every window (History kept for next time, a page put away), it keeps the scale it had: it comes back
        // to the same, and in between there's nothing to lay out again for.
        let scale = window != nil ? windowInterfaceScale : undoneScale
        let wanted = NSSize(width: frame.width * scale, height: frame.height * scale)
        if !InterfaceScale.same(bounds.size, wanted) { setBoundsSize(wanted) }
        // The masks kept or given back for the new scale first: a page sized while AppKit still took its mask as
        // "as wide as the holder" had WebKit lay its own drawing out a tenth narrower, and nothing laid it out again.
        keepMasks()
        if !InterfaceScale.same(before, bounds.size) { InterfaceScale.autoresizeSubviews(of: self, from: before, masks: autoresizingMask(of:)) }
        alignOrigin()
        if scale != undoneScale {
            undoneScale = scale
            onScaleChange?(scale)
        }
    }

    /// Puts its point (0, 0) on a whole pixel of the screen, by moving its bounds' origin by less than a pixel. Not
    /// while it's drawn larger or smaller on purpose (`windowInterfaceScale`): a page drawn scaled is resampled
    /// anyway, and a pixel of its own isn't one of the screen's.
    private func alignOrigin() {
        guard window != nil, superview != nil, abs(pointScale - 1) < 0.001 else { return }
        let backing = window?.backingScaleFactor ?? 2
        let shown = convert(NSPoint.zero, to: nil)
        let dx = shown.x - (shown.x * backing).rounded() / backing
        let dy = shown.y - (shown.y * backing).rounded() / backing
        guard abs(dx) > 0.0001 || abs(dy) > 0.0001 else { return }
        // The origin's own move: one point more of it puts (0, 0) a point less far along the window's x, and along its
        // y the same, or the other way in a flipped view.
        var origin = bounds.origin
        origin.x += dx
        origin.y += isFlipped ? -dy : dy
        // Whole pixels of it change nothing: it stays within half of one, so what fills it never drifts off.
        origin.x -= (origin.x * backing).rounded() / backing
        origin.y -= (origin.y * backing).rounded() / backing
        setBoundsOrigin(origin)
    }
}
