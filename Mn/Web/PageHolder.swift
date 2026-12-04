import AppKit
import WebKit

/// A page's own parent, holding the web view and nothing else. WebKit docks the Web Inspector beside the page, in
/// the page's parent and as large as it. A tab keeps its own (`Tab.pageHolder`) and whatever shows the tab borrows
/// it, so the inspector goes where its page goes.
///
/// A page at a size of its own (`pageSize`, the developer tools' Page Size) stands in the middle of the holder, which
/// fills the card as ever: the inspector docks against an empty slot as large as the holder (WebKit's inspector
/// attachment view), so it takes the card's edge at its full height or width, as Chrome's device mode has it, and the
/// page keeps its size in the middle of what the slot leaves. WebKit won't dock beside a page narrower than 500
/// points by itself; against the slot it measures the slot.
///
/// Whatever the interface size, the page is at the screen's own points (`ActualSizeView`): the holder's frame is in
/// the card's points, everything inside it in the page's.
final class PageHolder: ActualSizeView {
    /// The page it holds.
    private(set) weak var page: WKWebView?
    private var pageObserver: NSObjectProtocol?
    private var lastDocked = NSSize.zero
    /// The page's full screen, watched so the page is settled back in here once WebKit is done with it.
    private var fullScreenWatch: NSKeyValueObservation?
    /// The room what's docked beside the page takes changed: whoever sizes the holder for the page's sake hears.
    var onDockedRoomChange: (() -> Void)?

    /// The page's own size while it has one (`PageCardView.pageSize`); nil, it fills the holder.
    var pageSize: CGSize? {
        didSet {
            guard pageSize != oldValue else { return }
            updateSlot()
        }
    }
    /// Room kept along the top of a page at a size of its own, for the device toolbar above it (`DeviceToolbar`).
    var topInset: CGFloat = 0 {
        didSet { if topInset != oldValue { placeSizedPage() } }
    }
    /// The device toolbar's place, in the holder's terms: the top of the room the docked inspector leaves.
    var deviceBand: NSRect? {
        guard let slot, topInset > 0 else { return nil }
        return NSRect(x: slot.frame.minX, y: slot.frame.maxY - topInset, width: slot.frame.width, height: topInset)
    }
    /// The scale a page at its own size is shown at: 1 where it fits (`PageCardView.pageFit`).
    private(set) var pageScale: CGFloat = 1
    /// What the Web Inspector docks against while the page has a size of its own.
    private var slot: DockSlot?
    private var slotObserver: NSObjectProtocol?
    private static let setAttachmentView = NSSelectorFromString("_setInspectorAttachmentView:")

    /// The room what's docked beside the page (the Web Inspector) takes of the holder: its width at a side, its
    /// height at the bottom. WebKit lays the two out in the holder and keeps the inspector's own size whatever the
    /// holder's is, so a holder made a page's size plus this leaves the page exactly that size. None with nothing
    /// docked.
    var dockedRoom: NSSize {
        guard let page, subviews.contains(where: { $0 !== page && $0 !== slot && $0 !== expandButton && !$0.isHidden }) else { return .zero }
        let left = slot?.frame ?? page.frame
        return NSSize(width: max(0, bounds.width - left.width), height: max(0, bounds.height - left.height))
    }

    /// The holder's edge the Web Inspector is docked at: the one its view runs the whole length of. None undocked.
    var dockedEdge: NSRectEdge? {
        guard let page, let docked = subviews.first(where: { $0 !== page && $0 !== slot && $0 !== expandButton && !$0.isHidden }) else { return nil }
        let frame = docked.frame
        if frame.height >= bounds.height - 1 {
            if frame.maxX >= bounds.maxX - 1, frame.minX > bounds.minX + 1 { return .maxX }
            if frame.minX <= bounds.minX + 1, frame.maxX < bounds.maxX - 1 { return .minX }
        }
        if frame.width >= bounds.width - 1 { return frame.minY <= bounds.minY + 1 ? .minY : .maxY }
        return nil
    }

    /// What's left to the page beside what's docked, in the holder's terms.
    var pageRoom: NSRect {
        if let slot {
            var room = slot.frame
            room.size.height = max(0, room.height - topInset)
            return room
        }
        return page.map { $0.superview === self ? $0.frame : room } ?? room
    }

    isolated deinit {
        if let pageObserver { NotificationCenter.default.removeObserver(pageObserver) }
        if let slotObserver { NotificationCenter.default.removeObserver(slotObserver) }
    }

    /// A holder the size of the page, with the page in it.
    convenience init(holding webView: WKWebView) {
        self.init(frame: webView.frame)
        hold(webView)
    }

    /// Takes the page in, filling the holder.
    func hold(_ webView: WKWebView) {
        guard webView.superview !== self else { return }
        webView.frame = room
        addSubview(webView)
        setAutoresizingMask([.width, .height], of: webView)
        page = webView
        if let pageObserver { NotificationCenter.default.removeObserver(pageObserver) }
        // WebKit moves the page as the inspector docks, leaves or is dragged wider: said once the room really changed.
        // WebKit takes the page to a window of its own for an element's full screen, and puts it back here after.
        fullScreenWatch = webView.observe(\.fullscreenState) { [weak self] page, _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, page === self.page, page.fullscreenState == .notInFullscreen else { return }
                    self.settlePage(relayout: true)
                }
            }
        }
        webView.postsFrameChangedNotifications = true
        pageObserver = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: webView, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.noteDockedRoom() }
        }
        if let slot { dock(webView, against: slot) }
    }

    // MARK: A page at a size of its own

    /// Puts the slot in while the page has a size of its own, and takes it out when it fills the holder again. WebKit
    /// moves a docked inspector over at once either way: to the slot's edge, or back beside the page, which fills
    /// what the inspector left it first.
    private func updateSlot() {
        if pageSize != nil {
            if slot == nil {
                let slot = DockSlot(frame: page.map { $0.superview === self ? $0.frame : room } ?? room)
                setAutoresizingMask([.width, .height], of: slot)
                addSubview(slot, positioned: .below, relativeTo: nil)
                slot.postsFrameChangedNotifications = true
                slotObserver = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: slot, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.placeSizedPage()
                        self?.noteDockedRoom()
                    }
                }
                self.slot = slot
                if let page { dock(page, against: slot) }
            }
            placeSizedPage()
        } else if let slot {
            if let page, page.superview === self {
                page.frame = slot.frame
                setAutoresizingMask([.width, .height], of: page)
                PageCardView.apply(scale: 1, to: page)
            }
            if let page, page.responds(to: Self.setAttachmentView) { page.perform(Self.setAttachmentView, with: nil) }
            if let slotObserver { NotificationCenter.default.removeObserver(slotObserver) }
            slotObserver = nil
            slot.removeFromSuperview()
            self.slot = nil
            pageScale = 1
            noteDockedRoom()
        }
    }

    private func dock(_ page: WKWebView, against slot: DockSlot) {
        setAutoresizingMask([], of: page)
        if page.responds(to: Self.setAttachmentView) { page.perform(Self.setAttachmentView, with: slot) }
    }

    /// The page at its own size in the middle of what the slot leaves it, shown smaller when it doesn't fit.
    func placeSizedPage() {
        guard let pageSize, slot != nil, let page, page.superview === self, page.fullscreenState == .notInFullscreen else { return }
        let fit = PageCardView.pageFit(content: pageRoom, size: pageSize, docked: .zero, scales: PageCardView.canScale(page))
        if page.frame != fit.frame { page.frame = fit.frame }
        PageCardView.apply(scale: fit.scale, to: page)
        pageScale = fit.scale
    }

    /// Alone here (nothing docked beside it, no size of its own, not in full screen), the page fills the holder
    /// exactly. Autoresizing only carries a difference on: one that crept in while the page was away (the mini
    /// player, a swipe's picture) stayed for good, the page a few points taller or shorter than the holder, its top
    /// under the bar or below it, and the page jumped by as much as its picture gave way to it after a switch.
    func fillIfAlone() {
        guard let page, page.superview === self, slot == nil, page.fullscreenState == .notInFullscreen, page.frame != room,
              !subviews.contains(where: { $0 !== page && $0 !== expandButton && !$0.isHidden }) else { return }
        page.frame = room
        setAutoresizingMask([.width, .height], of: page)
    }

    /// Says the docked room changed, if it did.
    private func noteDockedRoom() {
        guard dockedRoom != lastDocked else { return }
        lastDocked = dockedRoom
        onDockedRoomChange?()
    }

    /// The inspector comes into the holder after WebKit has made room for it, with no move of the page to say so:
    /// looked at again as it comes in. (Its leaving moves the page, which says it.)
    override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        // Only WebKit puts the page back in here (`hold` adds it before it's the page): its full screen is ending.
        if subview === page { settlePage(relayout: false); return }
        noteDockedRoom()
    }

    /// A docked inspector leaves the holder as it closes, or as it moves to a window of its own.
    override func willRemoveSubview(_ subview: NSView) {
        super.willRemoveSubview(subview)
        guard subview !== page, subview !== slot, subview !== expandButton else { return }
        DispatchQueue.main.async { MainActor.assumeIsolated { InspectorTheming.noteClosed() } }
    }

    /// The page back from its full screen (#204). WebKit puts it back at the frame it kept for it, which is only
    /// right if nothing moved meanwhile, and lays the page out for it only as it finishes: a page that went full
    /// screen by itself could be left laid out for the screen, with a band along its top and running past the card's
    /// edge, until the window was resized. So the page is kept within its holder (filling it unless the Web Inspector
    /// is docked beside it), the card lays out again, and once WebKit is done (`relayout`) the page is given its size
    /// afresh, as resizing the window would.
    func settlePage(relayout: Bool) {
        guard let page, page.superview === self else { return }
        if slot != nil {
            placeSizedPage()
            superview?.needsLayout = true
            return
        }
        if !room.insetBy(dx: -1, dy: -1).contains(page.frame) || page.frame.isEmpty { page.frame = room }
        setAutoresizingMask([.width, .height], of: page)
        superview?.needsLayout = true
        guard relayout else { return }
        let size = page.frame.size
        guard size.width > 1, size.height > 1 else { return }
        page.setFrameSize(NSSize(width: size.width, height: size.height - 1))
        page.setFrameSize(size)
    }

    // MARK: Into real full screen

    /// On a page-filled video (Full screen videos fill: The Page), a top-corner button that sends it to real full
    /// screen (#257). Shows on pointer movement and hides after a moment, like player controls.
    var showsExpand = false {
        didSet {
            guard showsExpand != oldValue else { return }
            if showsExpand { revealExpand() } else { removeExpand() }
        }
    }
    var onExpand: (() -> Void)?
    private var expandButton: IconButton?
    private var expandIdle: DispatchWorkItem?
    private var expandTracking: NSTrackingArea?
    private static let expandSide: CGFloat = 32
    private static let expandIdleHide: TimeInterval = 2.5

    private func revealExpand() {
        let button = expandButton ?? makeExpandButton()
        placeExpand()
        Tokens.Motion.animate(Tokens.Motion.change, { button.animator().alphaValue = 1 })
        expandIdle?.cancel()
        let idle = DispatchWorkItem { [weak self] in
            guard let self, let button = self.expandButton, !button.isHovered else { return }
            Tokens.Motion.animate(Tokens.Motion.leaving, { button.animator().alphaValue = 0 })
        }
        expandIdle = idle
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.expandIdleHide, execute: idle)
    }

    private func makeExpandButton() -> IconButton {
        let tip = String(localized: "Enter Full Screen", comment: "Tooltip of the button over a video that fills the page: puts it in the screen's own full screen.")
        let button = MiniPlayerView.overlayButton("arrow.up.left.and.arrow.down.right", side: Self.expandSide, glyph: 15, tip: tip)
        button.alphaValue = 0
        button.onClick = { [weak self] _ in self?.onExpand?() }
        addSubview(button)
        expandButton = button
        let tracking = NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(tracking)
        expandTracking = tracking
        return button
    }

    private func removeExpand() {
        expandIdle?.cancel()
        expandButton?.removeFromSuperview()
        expandButton = nil
        if let expandTracking { removeTrackingArea(expandTracking) }
        expandTracking = nil
    }

    private func placeExpand() {
        guard let button = expandButton else { return }
        let inset = Tokens.Space.x3
        button.frame = NSRect(x: bounds.maxX - inset - Self.expandSide, y: isFlipped ? inset : bounds.maxY - inset - Self.expandSide,
                              width: Self.expandSide, height: Self.expandSide)
        // Keep it on top.
        if subviews.last !== button { addSubview(button, positioned: .above, relativeTo: nil) }
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        if showsExpand { revealExpand() }
    }

    override func layout() {
        super.layout()
        placeSizedPage()
        placeExpand()
    }

    /// Around a page at a size of its own the holder is empty card: a click there is the card's, and the grips beside
    /// the page (`PageSizeHandle`) get theirs.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }
}

/// The room the Web Inspector docks against beside a page at a size of its own (`PageHolder`): empty, and never in
/// the way of a click.
final class DockSlot: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
