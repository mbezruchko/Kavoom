import AppKit
import WebKit

/// The look going from light to dark or back, cross-faded instead of flipped: the Mac's appearance changing (by hand,
/// or on its own at sunset), and dark pages drawing the pages on screen another way (View › Dark Pages ⇧⌘D, Settings
/// › Appearance › Dark pages and Pure black backgrounds, On a Schedule's times coming, a site's own Dark page choice).
///
/// Just before the change, each window it changes is pictured as the window server shows it, its pages included
/// (`WKWebView.windowPicture`), and the picture is laid over the window. It holds still there while the window draws
/// its new look and each of its pages takes it (WebKit asked for the other look, Dark Reader starting or stepping
/// aside) and has drawn it, then fades off it, as the whole window changing does (`Tokens.Motion.appearanceFade`).
/// So the change is seen as one soft fade, rather than the window flipping first, then each page as it restyles
/// (flashing on the way), then the bar above it once the page has said its new color.
///
/// Never in the way: the picture takes no clicks, so everything under it works as ever, and a click, a scroll or a
/// key in the window fades it at once. It holds at most `Tokens.Motion.appearanceHold`. A switch coming while it
/// holds keeps it (it's still the window as it was) and waits for that switch too; one coming while it fades
/// pictures what's on screen then, the fade as far as it had come, and goes on from there. With Reduce Motion the fade
/// is the short crossfade. A window with no page in it (a panel, a menu) cross-fades on the render server, as a
/// space's light or dark does (`SpaceFrameView.paint`): all of it is drawn again at once.
@MainActor
enum AppearanceCrossfade {
    // MARK: Holding, then fading

    /// Where a window's picture is: holding still over the window while it draws the new look, then fading off it.
    struct Hold {
        enum Phase { case holding, fading }

        var phase: Phase = .holding
        /// When it was laid over the window (`CACurrentMediaTime`).
        var started: CFTimeInterval
        /// The change isn't made yet, or what heard of it hasn't had its turn (`changed`).
        var awaitsChange = true
        /// Counts the changes begun over it, so the turn one of them waits for doesn't let go of a later one.
        var begun = 1
        /// Pages dark pages will tell of the change, not told yet (their turn in `DarkPages.refreshAll` is to come).
        var pending: Set<ObjectIdentifier> = []
        /// Pages drawing it, with how many waits each has under way.
        var drawing: [ObjectIdentifier: Int] = [:]

        /// Whether it fades now: everything it waits for is done, or it has held as long as it may.
        func fades(at now: CFTimeInterval, longest: TimeInterval = Tokens.Motion.appearanceHold) -> Bool {
            guard phase == .holding else { return false }
            return now - started >= longest || (!awaitsChange && pending.isEmpty && drawing.isEmpty)
        }

        /// A switch coming over this one: a picture still holding is still the window as it was, so it stays and
        /// waits for both; one fading (or none) is replaced by a picture of what's on screen now.
        static func keepsPicture(_ hold: Hold?) -> Bool { hold?.phase == .holding }

        /// A page was told of the change: no longer pending, it's drawing it.
        mutating func took(_ page: ObjectIdentifier) {
            pending.remove(page)
            draws(page)
        }

        mutating func draws(_ page: ObjectIdentifier) { drawing[page, default: 0] += 1 }

        mutating func drew(_ page: ObjectIdentifier) {
            guard let count = drawing[page] else { return }
            drawing[page] = count > 1 ? count - 1 : nil
        }
    }

    /// A window's picture over it, and what it waits for.
    private final class Cover {
        weak var window: NSWindow?
        let still: Still
        var hold: Hold
        /// Fades it once it has held as long as it may.
        var longest: DispatchWorkItem?
        /// The window going, or changing its size: the picture goes at once.
        var watch: [NSObjectProtocol] = []

        init(window: NSWindow, still: Still, hold: Hold) {
            self.window = window
            self.still = still
            self.hold = hold
        }
    }

    /// The window as it was, over it: it takes no clicks, and there's nothing in it to read out.
    private final class Still: NSView {
        init(picture: NSImage, frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.contents = picture
            layer?.contentsGravity = .resize
            autoresizingMask = [.width, .height]
            setAccessibilityElement(false)
        }

        required init?(coder: NSCoder) { fatalError() }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    /// Each window's picture, by its window.
    private static var covers: [ObjectIdentifier: Cover] = [:]
    private static var reachMonitor: Any?

    // MARK: The Mac's appearance

    private static var appearanceWatch: NSKeyValueObservation?
    /// The Mac's look as its change began; nil once it's made.
    private static var lookBefore: NSAppearance.Name?

    /// Follows the Mac's appearance from now on. AppKit says it's about to change before it changes anything: the
    /// window server still shows every window as it was then, so that's when they're pictured.
    static func start() {
        guard appearanceWatch == nil else { return }
        appearanceWatch = NSApp.observe(\.effectiveAppearance, options: [.prior]) { _, change in
            let before = change.isPrior
            guard Thread.isMainThread else { return }
            MainActor.assumeIsolated {
                if before { macWillChange() } else { macChanged() }
            }
        }
    }

    private static func macWillChange() {
        lookBefore = NSApp.effectiveAppearance.name
        for window in shownWindows {
            let held = pages(in: window)
            if let page = held.first(where: isInSight) ?? held.first, window.contentView is ColorView {
                // A window keeping its own light or dark (a light or dark space, a private window) looks the same after
                // the change, unless a page in sight follows the Mac: nothing to fade, so it isn't pictured.
                guard window.appearance == nil || held.contains(where: { isInSight($0) && DarkPages.followsMac($0) }) else { continue }
                if cover(for: window, through: page) == nil, window.appearance == nil { fadeOnRenderServer(window) }
            } else if held.isEmpty, window.appearance == nil {
                // Only what AppKit draws, all of it again in the same turn: the render server fades from what was on
                // screen to that.
                fadeOnRenderServer(window)
            }
        }
    }

    private static func macChanged() {
        // No word before the change: nothing is drawn again before this turn ends, so the windows are still as they were.
        if lookBefore == nil { macWillChange() }
        debugLog("appearance mac \(lookBefore?.rawValue ?? "-") → \(NSApp.effectiveAppearance.name.rawValue) covers=\(covers.count)")
        lookBefore = nil
        changed()
    }

    /// The app's windows you can see now.
    private static var shownWindows: [NSWindow] {
        NSApp.windows.filter { window in
            window.isVisible && !window.isMiniaturized && window.alphaValue > 0 && window.occlusionState.contains(.visible)
                && !PictureInPicture.isPanel(window)
        }
    }

    /// A window with nothing of WebKit's to wait for: everything in it is drawn again in this turn of the run loop,
    /// and the render server fades from what it showed to that.
    private static func fadeOnRenderServer(_ window: NSWindow) {
        guard let frame = window.contentView?.superview?.layer else { return }
        let curve = Tokens.Motion.appearanceFade
        let fade = CATransition()
        fade.type = .fade
        fade.duration = curve.duration * Tokens.Motion.debugSlowdown
        fade.timingFunction = curve.timing
        frame.add(fade, forKey: "appearance")
    }

    // MARK: Dark pages

    /// Dark pages are about to draw these pages another way: each window with one of them in sight is pictured now,
    /// and its picture waits for them to have been told (`restyled`) and to have drawn it.
    static func willChange(pages: [WKWebView]) {
        for page in pages where isInSight(page) {
            guard let window = page.window, let cover = cover(for: window, through: page) else { continue }
            cover.hold.pending.insert(ObjectIdentifier(page))
        }
    }

    /// Dark pages have told a page of the change (the look it's asked for, its script's new choices). Where its window's
    /// picture holds, it waits for the page to draw that, say how it looks now (the bar above it takes the page's color
    /// from what it says), and draw once more.
    static func restyled(_ page: WKWebView) {
        guard !covers.isEmpty, let window = page.window, let cover = covers[ObjectIdentifier(window)], cover.hold.phase == .holding else { return }
        let id = ObjectIdentifier(page)
        guard cover.hold.pending.contains(id) || isInSight(page) else { return }
        cover.hold.took(id)
        settle(page) { [weak cover] in
            guard let cover else { return }
            cover.hold.drew(id)
            fadeIfDone(cover)
        }
    }

    /// `done` once the page has drawn what it was told, said how it looks now, and drawn that too.
    private static func settle(_ page: WKWebView, done: @escaping @MainActor () -> Void) {
        let drawnAgain: @MainActor () -> Void = { [weak page] in
            guard let page, page.afterNextPresentation(done) else { done(); return }
        }
        let drawn: @MainActor () -> Void = { [weak page] in
            guard let page else { done(); return }
            DarkPages.recheck(page, then: drawnAgain)
        }
        if !page.afterNextPresentation(drawn) { done() }
    }

    // MARK: The change

    /// The change is made. Once what heard of it in this turn of the run loop has had its own (dark pages telling the
    /// pages, AppKit drawing each window), a picture waits only for its window's pages to draw.
    static func changed() {
        // Each picture as it is now: one a later change has begun over by then waits for that one's turn instead.
        let waiting = covers.values.filter(\.hold.awaitsChange).map { ($0, $0.hold.begun) }
        guard !waiting.isEmpty else { return }
        DispatchQueue.main.async {
            DispatchQueue.main.async {
                for (cover, begun) in waiting {
                    guard cover.hold.phase == .holding, cover.hold.begun == begun, covers.values.contains(where: { $0 === cover }) else { continue }
                    cover.hold.awaitsChange = false
                    // Each page in it draws once more: WebKit tells it of the window's new look as AppKit does, and one
                    // dark pages had nothing to say to (Reader, the chat) restyles on its own.
                    for page in cover.window.map(pages(in:)) ?? [] where isInSight(page) {
                        let id = ObjectIdentifier(page)
                        cover.hold.draws(id)
                        let drew: @MainActor () -> Void = { [weak cover] in
                            guard let cover else { return }
                            cover.hold.drew(id)
                            fadeIfDone(cover)
                        }
                        if !page.afterNextPresentation(drew) { drew() }
                    }
                    fadeIfDone(cover)
                }
            }
        }
    }

    /// The window's picture holding over it for a change about to be made: the one holding already, or a new one of
    /// what the window server shows now, taken through one of its pages, in place of one fading. Nil where none can
    /// be taken.
    @discardableResult
    private static func cover(for window: NSWindow, through page: WKWebView) -> Cover? {
        let key = ObjectIdentifier(window)
        if let cover = covers[key], Hold.keepsPicture(cover.hold) {
            cover.hold.awaitsChange = true
            cover.hold.begun += 1
            return cover
        }
        guard let content = window.contentView, content is ColorView, page.window === window else { return nil }
        let asked = CACurrentMediaTime()
        let rect = window.convertToScreen(content.convert(content.bounds, to: nil))
        guard let picture = page.windowPicture(of: MiniPlayer.global(rect)) else { return nil }
        debugLog("appearance picture \(Int(rect.width))×\(Int(rect.height)) in \(Int((CACurrentMediaTime() - asked) * 1000))ms, over \(covers[key] == nil ? "nothing" : "a fade")")
        // One fading is in the picture just taken, as far as it had faded: the new one takes its place.
        if let fading = covers[key] { drop(fading) }
        let still = Still(picture: picture, frame: content.bounds)
        content.addSubview(still, positioned: .above, relativeTo: nil)
        let cover = Cover(window: window, still: still, hold: Hold(started: CACurrentMediaTime()))
        covers[key] = cover
        // Resized, closed, made small or full screen, the picture no longer fits it: it goes at once.
        let center = NotificationCenter.default
        for name in [NSWindow.willStartLiveResizeNotification, NSWindow.didResizeNotification, NSWindow.willCloseNotification,
                     NSWindow.willMiniaturizeNotification, NSWindow.willEnterFullScreenNotification,
                     NSWindow.willExitFullScreenNotification, NSWindow.didChangeBackingPropertiesNotification] {
            cover.watch.append(center.addObserver(forName: name, object: window, queue: .main) { [weak cover] _ in
                MainActor.assumeIsolated { if let cover { drop(cover) } }
            })
        }
        let longest = DispatchWorkItem { [weak cover] in
            MainActor.assumeIsolated { if let cover { fade(cover, why: "longest") } }
        }
        cover.longest = longest
        DispatchQueue.main.asyncAfter(deadline: .now() + Tokens.Motion.appearanceHold, execute: longest)
        watchReach()
        return cover
    }

    private static func fadeIfDone(_ cover: Cover) {
        if cover.hold.fades(at: CACurrentMediaTime()) { fade(cover, why: "drawn") }
    }

    /// The picture fades off the window's new look, on the render server, and goes.
    private static func fade(_ cover: Cover, why: String) {
        guard cover.hold.phase == .holding else { return }
        cover.hold.phase = .fading
        cover.longest?.cancel()
        debugLog("appearance fade (\(why)) after \(Int((CACurrentMediaTime() - cover.hold.started) * 1000))ms")
        let still = cover.still
        Tokens.Motion.animate(Tokens.Motion.appearanceFade, evenFromKeyboard: true, {
            still.animator().alphaValue = 0
        }, completion: { [weak cover] in
            if let cover { drop(cover) } else { still.removeFromSuperview() }
        })
        stopWatchingReachIfIdle()
    }

    /// The picture gone at once.
    private static func drop(_ cover: Cover) {
        cover.longest?.cancel()
        cover.watch.forEach(NotificationCenter.default.removeObserver)
        cover.watch = []
        cover.still.removeFromSuperview()
        if let key = covers.first(where: { $0.value === cover })?.key { covers[key] = nil }
        stopWatchingReachIfIdle()
    }

    // MARK: Reaching through it

    /// A click, a scroll begun or a key in a window whose picture holds: it fades now, and what you did goes on to
    /// the window as ever.
    private static func watchReach() {
        guard reachMonitor == nil else { return }
        reachMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel, .magnify, .keyDown]) { event in
            guard let window = event.window, let cover = covers[ObjectIdentifier(window)], cover.hold.phase == .holding else { return event }
            // A scroll's momentum, or the rest of one begun before, isn't reaching for the page.
            if event.type == .scrollWheel, !event.phase.contains(.began), !(event.phase.isEmpty && event.momentumPhase.isEmpty) { return event }
            fade(cover, why: "reached")
            return event
        }
    }

    private static func stopWatchingReachIfIdle() {
        guard let reachMonitor, !covers.values.contains(where: { $0.hold.phase == .holding }) else { return }
        NSEvent.removeMonitor(reachMonitor)
        self.reachMonitor = nil
    }

    // MARK: Pages

    /// The pages in a window, shown or not (one drawn ahead is there, hidden): any of them takes its picture.
    private static func pages(in window: NSWindow) -> [WKWebView] {
        var found: [WKWebView] = []
        func look(in view: NSView) {
            for subview in view.subviews {
                if let page = subview as? WKWebView { found.append(page) } else { look(in: subview) }
            }
        }
        if let content = window.contentView { look(in: content) }
        return found
    }

    /// Whether some of a page shows: in a window you can see, nothing on the way up to it hidden or see-through, and
    /// nothing over its middle (Settings over the page, say).
    static func isInSight(_ page: WKWebView) -> Bool {
        guard let window = page.window, window.isVisible, !window.isMiniaturized, window.occlusionState.contains(.visible) else { return false }
        var view: NSView? = page
        while let shown = view {
            if shown.isHidden || shown.alphaValue == 0 { return false }
            view = shown.superview
        }
        let rect = page.visibleRect
        guard !rect.isEmpty, let frame = window.contentView?.superview else { return false }
        guard let hit = frame.hitTest(page.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)) else { return true }
        return hit === page || hit.isDescendant(of: page)
    }
}
