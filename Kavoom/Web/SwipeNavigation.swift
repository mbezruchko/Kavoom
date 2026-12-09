import AppKit
import WebKit

/// Two fingers sideways on a page goes back or forward, the way Arc and Chrome do it: a round arrow slides in from
/// the page's edge as you swipe, fills once you've gone far enough, and letting go moves at once, with no slow
/// slide of the whole page. A page that can scroll sideways where you are (a carousel, a map, a wide table) keeps
/// the swipe for itself, and so does one that handles the scroll itself (Canva, Figma, Google Maps pan with their own
/// code) or asks for no overscroll (`overscroll-behavior-x`), in whichever frame the swipe lands (Excel's sheet is in
/// one): as in Safari and Chrome, the page sees the swipe's first steps and answers before anything moves. The
/// system's "Swipe between pages" setting is respected, and Settings › Tabs can turn swiping off in Kavoom alone.
@MainActor
final class SwipeNavigator {
    private static let key = "SwipeBetweenPages"
    /// Two fingers sideways go back and forward. On unless turned off in Settings; then every swipe is the page's.
    static var isOn: Bool {
        get { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    private weak var webView: BrowserWebView?
    private var arrow: SwipeArrowView?

    private enum State { case idle, deciding, tracking, ignoring, finishing }
    private var state = State.idle
    private var dx: CGFloat = 0
    private var dy: CGFloat = 0
    /// -1: back, 1: forward, once the swipe has a direction.
    private var direction = 0
    /// What the page can scroll sideways under the pointer, once the page has answered.
    private var pageScrolls: (left: Bool, right: Bool)?
    /// The pointer is over a frame: only the page inside can say whether it keeps the swipe.
    private var overFrame = false
    /// Whether the page kept this gesture's sideways scrolls for itself (SwipeAnswers), once it has said.
    private var page = SwipeDecision.Page.unknown
    /// When the gesture began, to wait a moment for the page's answer and no longer.
    private var began: TimeInterval = 0
    /// The same moment as wall-clock milliseconds, the time the page's answers carry: one about an earlier gesture's
    /// scrolls (its momentum) arriving now isn't about this one.
    private var beganAt: Double = 0
    /// Counts gestures, so the probe's answer for one that's over is dropped.
    private var gesture = 0
    /// Something covering the page has this gesture (a zoomed-in PDF), and says what room it has.
    private var covered = false
    /// The page pinched in: which ways it pans before it's at an edge (`zoomedRoom`), whatever the page itself says.
    private var zoomed: (left: Bool, right: Bool)?
    private var armed = false
    /// When the trackpad taps for this gesture.
    private var tap = SwipeTap()
    /// Recent finger movement, to tell a quick flick from a slow drag.
    private var samples: [(time: TimeInterval, dx: CGFloat)] = []
    /// Clears the arrow if the gesture's end never arrives (macOS sometimes drops it between quick swipes).
    private var watchdog: DispatchWorkItem?
    /// While the fingers rest mid-swipe no events come at all, which looks the same as a lost end. A rest keeps the
    /// swipe where it is; only doing something else (moving the pointer, a click, a key) shows the fingers are gone.
    private var restMonitor: Any?

    /// How far to swipe before letting go navigates.
    private static let threshold: CGFloat = 85

    /// The page's history that way, opened from the arrow once the swipe has been held ready a moment: the fingers
    /// move up and down it, and letting go goes to the page they're on.
    private var history: MenuPanel?
    private var historyItems: [HistoryItem] = []
    /// A page the history offers, and how to go there.
    private struct HistoryItem {
        let title: String
        let url: URL
        let go: () -> Void
    }
    private var historyWait: DispatchWorkItem?
    /// The item the history opened on (the next page that way), and how far the fingers have gone down since.
    private var historyStart = 0
    private var historyTravel: CGFloat = 0
    private static let historyDwell: TimeInterval = 0.5
    /// Finger travel from one item to the next.
    private static let historyStep: CGFloat = 24
    private static let historyLength = 12

    init(webView: BrowserWebView) {
        self.webView = webView
    }

    isolated deinit {
        watchdog?.cancel()
        stopWatchingRest()
    }

    /// The page left its window (another tab came to the front mid-swipe): its gesture's end will never come here,
    /// so the swipe is dropped now rather than holding over a page that isn't shown.
    func leftWindow() {
        watchdog?.cancel()
        stopWatchingRest()
        if state == .tracking { cancel() }
        state = .idle
    }

    /// Returns true when it took the event, so the page doesn't also scroll with it. `room`, from something
    /// covering the page (a zoomed-in PDF), is which way it can still scroll sideways, in place of asking the page.
    func handle(_ event: NSEvent, room: (left: Bool, right: Bool)? = nil) -> Bool {
        // A video in full screen keeps every swipe: going back there would leave the page from under it.
        guard let webView, event.hasPreciseScrollingDeltas, NSEvent.isSwipeTrackingFromScrollEventsEnabled, Self.isOn,
              webView.fullscreenState == .notInFullscreen else { return false }
        // Momentum after a swipe that navigated (or was abandoned) is part of it, not a scroll.
        if !event.momentumPhase.isEmpty {
            if event.momentumPhase == .ended || event.momentumPhase == .cancelled { if state == .finishing { state = .idle } }
            return state == .finishing
        }
        switch event.phase {
        case .began:
            // A new gesture: anything left from the last one goes now.
            closeHistory()
            if let arrow { arrow.removeFromSuperview(); self.arrow = nil }
            watchdog?.cancel()
            stopWatchingRest()
            guard webView.window != nil else { state = .idle; return false }
            state = .deciding
            dx = 0; dy = 0; direction = 0; armed = false; tap = SwipeTap(); pageScrolls = nil; overFrame = false; samples = []
            began = event.timestamp
            beganAt = (Date().timeIntervalSince1970 - (ProcessInfo.processInfo.systemUptime - event.timestamp)) * 1000
            gesture += 1
            // Something covering the page has the scroll, not the page: what it says is its room.
            covered = room != nil
            page = covered ? .left : .unknown
            zoomed = covered ? nil : Self.zoomedRoom(webView)
            if let room { pageScrolls = room } else {
                pageScrolls = zoomed
                probe(at: webView.convert(event.locationInWindow, from: nil))
            }
            return false
        case .changed:
            // What covers the page knows its room as it scrolls: it's kept up to date through the gesture.
            if let room { pageScrolls = room }
            // Back is a scroll toward the page's left edge, as in Safari: fingers to the right with natural
            // scrolling, to the left without it.
            dx += event.scrollingDeltaX
            dy += event.scrollingDeltaY
            samples.append((event.timestamp, dx))
            if samples.count > 8 { samples.removeFirst(samples.count - 8) }
            switch state {
            case .deciding:
                switch SwipeDecision.decide(dx: dx, dy: dy, canGoBack: webView.owner?.canGoBackOrReturn ?? webView.canGoBack,
                                            canGoForward: webView.owner?.canGoForward ?? webView.canGoForward, pageScrolls: pageScrolls, page: page,
                                            waited: event.timestamp - began, overFrame: overFrame) {
                case .undecided:
                    return false
                case .ignore:
                    state = .ignoring
                    return false
                case .track(let wanted):
                    direction = wanted
                    state = .tracking
                    showArrow()
                    update()
                    armWatchdog()
                    return true
                }
            case .tracking:
                // The page answered late that it scrolls this way: hand the swipe back.
                if page == .took || pageTakes(direction) { cancel(); state = .ignoring; return false }
                if history != nil {
                    // Up and down the history; back to where the swipe began calls it off.
                    if progress >= 0.4 {
                        followHistory(event)
                        armWatchdog()
                        return true
                    }
                    closeHistory()
                }
                update()
                armWatchdog()
                return true
            default:
                return false
            }
        case .ended, .cancelled:
            let wasTracking = state == .tracking
            watchdog?.cancel()
            stopWatchingRest()
            if wasTracking {
                if event.phase == .ended, history != nil { goToHistory() } else if event.phase == .ended, progress >= 1 || isFlick { go() } else { cancel() }
                state = .finishing
            } else {
                state = .idle
            }
            // The page saw the gesture begin, so it sees it end too (an end carries no movement to scroll by).
            return false
        default:
            return state == .tracking
        }
    }

    /// The page's answer for one of this gesture's sideways scrolls, from the frame it landed in: whether it keeps
    /// them (`kept`). `at` is when that scroll came, in wall-clock milliseconds.
    func pageAnswered(kept: Bool, at: Double) {
        // Covered by something else (a zoomed-in PDF), the page isn't what's scrolling.
        guard !covered, state == .deciding || state == .tracking else { return }
        page = SwipeDecision.page(page, answered: kept, at: at, began: beganAt)
        // It took it after all, answering after the swipe had started: the arrow goes and the page has the rest.
        if page == .took, state == .tracking { cancel(); state = .ignoring }
    }

    private var progress: CGFloat { max(0, CGFloat(-direction) * dx) / Self.threshold }

    /// A quick flick the right way counts even if it's short, as in Safari.
    private var isFlick: Bool {
        guard progress > SwipeTap.flickReach, let last = samples.last,
              let first = samples.first(where: { last.time - $0.time < 0.1 }), last.time > first.time else { return false }
        let speed = CGFloat(-direction) * (last.dx - first.dx) / CGFloat(last.time - first.time)
        return speed > 450
    }

    private func armWatchdog() {
        watchdog?.cancel()
        stopWatchingRest()
        // Still for a moment: the fingers may be resting (to read a little more before going back), so the swipe
        // holds. Anything else the hand does means the gesture ended without saying so, and it's dropped then.
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.state == .tracking else { return }
            // Not shown any more: there's no resting on a page that's gone.
            guard self.webView?.window != nil else { self.abandonRest(); return }
            self.restMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
                MainActor.assumeIsolated { self?.abandonRest() }
                return event
            }
            // A rest that long is a lost gesture, not a pause.
            let lost = DispatchWorkItem { [weak self] in self?.abandonRest() }
            self.watchdog = lost
            DispatchQueue.main.asyncAfter(deadline: .now() + 20, execute: lost)
        }
        watchdog = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    private func abandonRest() {
        stopWatchingRest()
        guard state == .tracking else { return }
        cancel()
        state = .idle
    }

    private func stopWatchingRest() {
        if let restMonitor { NSEvent.removeMonitor(restMonitor) }
        restMonitor = nil
    }

    /// A page pinched in (`magnification`) pans sideways with two fingers until it's at its left or right edge, and only
    /// then do they go back or forward, as in Safari. WebKit knows where it is (`_pinnedState`); the page's own script
    /// doesn't, since pinching moves the view, not the page's scroll. Nil when it isn't pinched in.
    static func zoomedRoom(_ webView: WKWebView) -> (left: Bool, right: Bool)? {
        guard webView.magnification > 1.001, webView.responds(to: NSSelectorFromString("_pinnedState")),
              let pinned = webView.value(forKey: "_pinnedState") as? UInt else { return nil }
        return SwipeDecision.room(pinned: pinned)
    }

    private func pageTakes(_ direction: Int) -> Bool {
        guard let pageScrolls else { return false }
        return direction < 0 ? pageScrolls.left : pageScrolls.right
    }

    /// Asks the page, before the gesture's first scroll reaches it, whether anything under the pointer (or the page
    /// itself) can scroll sideways and which way, whether it asked for no overscroll, and whether the pointer is over
    /// a frame, which only the frame's own answer can speak for.
    private func probe(at point: NSPoint) {
        guard let webView else { return }
        let zoom = webView.pageZoom
        let x = point.x / zoom, y = (webView.isFlipped ? point.y : webView.bounds.height - point.y) / zoom
        let script = """
        (() => {
          const el = document.elementFromPoint(\(x), \(y));
          const room = (\(SwipeAnswers.sideways))(el, getComputedStyle, document.scrollingElement, [document.documentElement, document.body]);
          return [room.left, room.right, !!el && /^(IFRAME|FRAME|EMBED|OBJECT)$/.test(el.tagName), room.still];
        })()
        """
        let gesture = gesture
        webView.evaluateJavaScript(script, in: nil, in: .defaultClient) { [weak self] result in
            guard let self, self.gesture == gesture, !self.covered,
                  case .success(let value) = result, let answer = value as? [Bool], answer.count == 4 else { return }
            // Pinched in, the page pans until it's at an edge, whatever scrolls under the pointer.
            self.pageScrolls = (answer[0] || self.zoomed?.left == true, answer[1] || self.zoomed?.right == true)
            self.overFrame = answer[2]
            // The page asked for no overscroll: like a page that cancels the scrolls, it keeps the gesture.
            if answer[3] { self.pageAnswered(kept: true, at: .infinity) }
        }
    }

    #if DEBUG
    /// Debug builds: holds a swipe at `progress` toward navigating (1 arms it), so a test copy can show it without a
    /// trackpad (`swipestep back 0.5`). `nil` releases without navigating.
    func debugHold(direction wanted: Int, progress value: CGFloat?) {
        guard let value else {
            if state == .tracking, history != nil { goToHistory(); state = .idle; return }
            if state == .tracking { cancel() }
            state = .idle
            return
        }
        if state != .tracking || direction != wanted {
            if state == .tracking { cancel() }
            direction = wanted
            armed = false
            tap = SwipeTap()
            samples = []
            state = .tracking
            showArrow()
        }
        dx = CGFloat(-wanted) * value * Self.threshold
        update()
    }

    /// Debug builds: the fingers `steps` items down the history a held swipe opened (up when negative).
    func debugMoveHistory(_ steps: Int) {
        historyTravel += CGFloat(steps) * Self.historyStep
        moveHistory()
    }
    #endif

    // MARK: The arrow

    private func showArrow() {
        guard let webView, let overlay = (webView.window?.windowController as? SwipeArrowHost)?.swipeArrowLayer else { return }
        arrow?.removeFromSuperview()
        // In its window's look, as every panel is: its color over the glass is as thick as the arrow needs on the page.
        let arrow = SwipeArrowView(back: direction < 0)
        overlay.addSubview(arrow)
        self.arrow = arrow
    }

    /// How far the arrow has come in with the fingers, at most `maxSlide`, with resistance so it slows as it goes.
    private var slide: CGFloat {
        let pulled = max(0, CGFloat(-direction) * dx)
        return Self.maxSlide * (1 - exp(-pulled / (Self.maxSlide * 3.2)))
    }
    private static let maxSlide: CGFloat = 36

    private func update() {
        guard let webView, let arrow, let overlay = arrow.superview else { return }
        // The page stays put; only the arrow comes in from its edge with the fingers.
        let page = overlay.convert(webView.bounds, from: webView)
        arrow.frame = SwipeArrowView.frame(in: page, slide: slide, back: direction < 0)
        arrow.progress = min(progress, 1)
        let nowArmed = progress >= 1
        if nowArmed != armed {
            armed = nowArmed
            arrow.isArmed = nowArmed
            if nowArmed { waitForHistory() } else { historyWait?.cancel() }
        }
        if tap.moved(progress: progress, flick: isFlick) { Haptics.pageGesture() }
    }

    // MARK: The history

    /// Held ready a moment, the swipe offers the page's history that way.
    private func waitForHistory() {
        historyWait?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.openHistory() } }
        historyWait = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.historyDwell, execute: work)
    }

    /// Out of the arrow, the next page that way under it and the rest in the order they were visited; only with more
    /// than one page to choose from.
    private func openHistory() {
        guard state == .tracking, armed, history == nil, let webView, let arrow, arrow.window != nil else { return }
        let back = direction < 0
        // The tab's whole history that way, the pages held behind or ahead of a page loaded ahead too (`Tab.history`),
        // in the order they were visited.
        let nearestFirst: [HistoryItem]
        if let owner = webView.owner {
            nearestFirst = owner.history(back: back, limit: Self.historyLength).map { page in
                HistoryItem(title: page.title, url: page.url) { [weak owner] in owner?.go(to: page) }
            }
        } else {
            let list = webView.backForwardList
            nearestFirst = (back ? Array(list.backList.reversed()) : list.forwardList).prefix(Self.historyLength).map { item in
                HistoryItem(title: Tab.historyTitle(item.title, item.url), url: item.url) { [weak webView] in webView?.go(to: item) }
            }
        }
        let items = back ? Array(nearestFirst.reversed()) : nearestFirst
        guard items.count > 1 else { return }
        let nearest = back ? items.count - 1 : 0
        let entries = items.map { item in
            MenuPanel.Entry.item(MenuPanel.Item(title: item.title,
                                                image: FaviconStore.shared.cachedIcon(for: item.url) ?? MenuPanel.placeholder) { [weak self] in
                // Clicked mid-swipe: that page, and the swipe is over.
                guard let self, self.state == .tracking else { return }
                self.history = nil
                self.historyWait?.cancel()
                self.navigate(to: item)
                self.arrow?.removeFromSuperview()
                self.arrow = nil
                self.state = .finishing
            })
        }
        let inset = (SwipeArrowView.size - Tokens.Metric.favicon) / 2
        guard let menu = MenuPanel.show(entries, from: arrow, placement: .over(nearest, textInset: inset), workedByGesture: true, closed: { [weak self] in
            // Closed from outside (the window went to the back): the arrow is back for the rest of the swipe.
            guard let self, self.history != nil else { return }
            self.history = nil
            self.arrow?.isHidden = false
        }) else { return }
        history = menu
        historyItems = items
        historyStart = nearest
        historyTravel = 0
        arrow.isHidden = true
    }


    /// Fingers up and down, the highlight with them, an item for every `historyStep` they go.
    private func followHistory(_ event: NSEvent) {
        let down = event.isDirectionInvertedFromDevice ? event.scrollingDeltaY : -event.scrollingDeltaY
        historyTravel += down
        moveHistory()
    }

    private func moveHistory() {
        guard let history, !historyItems.isEmpty else { return }
        let steps = Int((historyTravel / Self.historyStep).rounded(.towardZero))
        let index = min(max(historyStart + steps, 0), historyItems.count - 1)
        // Held at an end, the fingers needn't come all the way back to move off it.
        historyTravel = CGFloat(index - historyStart) * Self.historyStep + historyTravel.truncatingRemainder(dividingBy: Self.historyStep)
        history.highlightItem(index)
    }

    /// The history goes; the arrow is back for the rest of the swipe unless it's over.
    private func closeHistory(arrowBack: Bool = true) {
        historyWait?.cancel()
        guard let menu = history else { return }
        history = nil
        menu.close()
        arrow?.isHidden = !arrowBack
    }

    /// Let go on an item: that page. The history fades as the arrow would have.
    private func goToHistory() {
        guard let index = history?.highlightedIndex, historyItems.indices.contains(index) else { cancel(); return }
        let item = historyItems[index]
        closeHistory(arrowBack: false)
        navigate(to: item)
        arrow?.removeFromSuperview()
        arrow = nil
    }

    private func navigate(to item: HistoryItem) {
        watchdog?.cancel()
        stopWatchingRest()
        guard let webView, webView.window != nil else { return }
        if let owner = webView.owner { owner.host?.tabWantsFocus(owner) }
        item.go()
    }

    private func go() {
        closeHistory()
        watchdog?.cancel()
        stopWatchingRest()
        // Let go after its tab went to the back: it isn't where you're looking, so it doesn't move.
        guard let webView, webView.window != nil else { cancel(); return }
        // In a split, the page swiped is the one that goes, and the one you're in from now on (#170).
        if let owner = webView.owner { owner.host?.tabWantsFocus(owner) }
        if direction < 0 { if let owner = webView.owner { owner.goBack() } else { webView.goBack() } } else if let owner = webView.owner { owner.goForward() } else { webView.goForward() }
        arrow?.leave(toward: direction, navigated: true)
        arrow = nil
    }

    private func cancel() {
        closeHistory()
        watchdog?.cancel()
        stopWatchingRest()
        arrow?.leave(toward: -direction, navigated: false)
        arrow = nil
    }
}

/// Whether a two-finger swipe on a page goes back or forward, from how far the fingers have gone and what the page
/// said about it.
enum SwipeDecision: Equatable {
    /// Not sure yet: the page keeps getting the swipe meanwhile, as if nothing were deciding.
    case undecided
    /// Back (-1) or forward (1): the arrow comes and the page gets no more of the gesture.
    case track(Int)
    /// The page's, or a scroll: it gets the whole gesture.
    case ignore

    /// What the page did with the gesture's sideways scrolls, as SwipeAnswers hears it.
    enum Page { case unknown, left, took }

    /// How long a swipe waits for the page to answer before going on without it. Pages answer well within this,
    /// so on most a swipe never waits; one too busy to answer can still take it back late.
    static let answerWait: TimeInterval = 0.05
    /// Over a frame (a web app's sheet or editor) only the frame can answer, and a busy app takes longer: Chrome
    /// doesn't go back before it has. Also while it's not yet known what's under the pointer.
    static let frameWait: TimeInterval = 0.12

    /// What the page did with the gesture once a frame answers that it kept (`kept`) or left a scroll that came at
    /// `at`, for a gesture that began at `began` (both wall-clock milliseconds).
    static func page(_ page: Page, answered kept: Bool, at: Double, began: Double) -> Page {
        // About an earlier gesture (its momentum, answered late): not this one's.
        guard at >= began - 1, page != .took else { return page }
        // Kept once, it's the page's for the rest of the gesture: a sheet that had room when the gesture started
        // stays the page's after this same gesture scrolls it to its edge, as in Chrome.
        return kept ? .took : .left
    }

    /// `pageScrolls` is the room the page (or what covers it) can still scroll sideways under the pointer, once known;
    /// `waited`, the time since the gesture began; `overFrame`, that the pointer is over a frame in the page. `dx` is
    /// the scroll, not the fingers: positive is toward the page's left edge, whichever way the Mac scrolls.
    /// Which ways a page can still pan sideways, from the edges WebKit says it's pinned to (`_pinnedState`, a mask of
    /// `CGRectEdge`s).
    static func room(pinned: UInt) -> (left: Bool, right: Bool) {
        (pinned & 1 << UInt(CGRectEdge.minXEdge.rawValue) == 0, pinned & 1 << UInt(CGRectEdge.maxXEdge.rawValue) == 0)
    }

    static func decide(dx: CGFloat, dy: CGFloat, canGoBack: Bool, canGoForward: Bool,
                       pageScrolls: (left: Bool, right: Bool)?, page: Page, waited: TimeInterval,
                       overFrame: Bool = false) -> SwipeDecision {
        // A page that pans with its own code (a canvas, a map), scrolls there, or asked for no overscroll has the
        // gesture, as in Safari and Chrome.
        if page == .took { return .ignore }
        guard abs(dx) > 10 || abs(dy) > 10 else { return .undecided }
        // Mostly sideways is enough: a natural swipe is rarely dead level.
        let sideways = abs(dx) > abs(dy) * 1.2
        let wanted = dx > 0 ? -1 : 1
        let canGo = wanted < 0 ? canGoBack : canGoForward
        // Swiping toward "back" scrolls toward the page's left edge, so it's the room there that matters.
        let pageTakes = pageScrolls.map { wanted < 0 ? $0.left : $0.right } ?? false
        guard sideways, canGo, !pageTakes else { return .ignore }
        if page == .unknown, waited < (overFrame || pageScrolls == nil ? frameWait : answerWait) { return .undecided }
        return .track(wanted)
    }
}

/// When the trackpad taps during a swipe back or forward: the moment letting go would go, as the fingers reach the mark
/// or, short of it, move fast enough to flick. That's while they're still on the pad: a tap as they lift isn't felt, so
/// a flick taps as it gets fast, not as it lets go. Once a push: a fast swipe that flicks on its way to the mark taps
/// there and not again at the mark. Brought back under the mark, or back where a flick doesn't count, going again taps
/// again.
struct SwipeTap {
    /// How much of the way to the mark a flick has to come to count.
    static let flickReach: CGFloat = 0.25

    private var reachedMark = false
    private var tapped = false

    /// The fingers moved: the swipe is `progress` of the way to the mark (1), and fast enough to flick or not. True
    /// when the trackpad taps now.
    mutating func moved(progress: CGFloat, flick: Bool) -> Bool {
        let atMark = progress >= 1
        if atMark {
            reachedMark = true
        } else if reachedMark && !flick || progress <= Self.flickReach {
            // Brought back under the mark (a fast swipe's jitter at it, still flicking, isn't), or to where it began.
            reachedMark = false
            tapped = false
        }
        guard atMark || flick, !tapped else { return false }
        tapped = true
        return true
    }
}

/// The page's side of a swipe, from inside whichever frame it lands in (Excel's sheet is in one, which the page
/// around it can't see into): whether the page keeps the gesture's sideways scrolls, as Safari and Chrome would let
/// it. It does when it calls preventDefault() on them, as Canva, Figma, Google Maps and Sheets do to pan or scroll
/// with their own code, when something under the pointer can still scroll that way, or when it asked for no
/// overscroll (`overscroll-behavior-x: none` or `contain`). Kavoom's own script world sees the page's events (and
/// when they're cancelled) while the page can't see it or speak for it; it says so for sideways scrolls only.
final class SwipeAnswers: NSObject, WKScriptMessageHandler {
    static let shared = SwipeAnswers()
    static let messageName = "mnWheelTaken"

    /// A function of the element under the pointer: which way it, the things around it, or the page itself can
    /// still scroll sideways (`left`, `right`), and whether one asked not to pass its overscroll on (`still`).
    /// `style` is getComputedStyle; `root`, the page's scrolling element; `ends`, its root and body.
    static let sideways = """
    (el, style, root, ends) => {
      let left = false, right = false, still = false;
      const room = (box, rtl) => {
        const max = box.scrollWidth - box.clientWidth, at = rtl ? max + box.scrollLeft : box.scrollLeft;
        left = left || at > 0.5; right = right || at < max - 1;
      };
      for (; el; el = el.parentElement || (el.parentNode && el.parentNode.host) || null) {
        if (el.nodeType === 3) continue;
        const s = style(el);
        const scrollsX = /(auto|scroll|overlay)/.test(s.overflowX) && el.scrollWidth > el.clientWidth;
        const scrollsY = /(auto|scroll|overlay)/.test(s.overflowY) && el.scrollHeight > el.clientHeight;
        // A few pixels too wide is usually by accident.
        if (scrollsX && el.scrollWidth > el.clientWidth + 24) room(el, s.direction === 'rtl');
        // Something that scrolls and asked to keep its overscroll: the gesture never goes past it.
        if ((scrollsX || scrollsY) && /(none|contain)/.test(s.overscrollBehaviorX)) still = true;
      }
      // The page itself only counts when it's really wide: many are a few pixels too wide by accident.
      if (root && root.scrollWidth > root.clientWidth + 80) room(root, style(root).direction === 'rtl');
      // The page's own setting is what turns off going back and forward.
      for (const end of ends) if (end && /(none|contain)/.test(style(end).overscrollBehaviorX)) still = true;
      return { left, right, still };
    }
    """

    /// Whether the page keeps a sideways scroll of `deltaX` (the page's sign: negative moves toward its left edge),
    /// given its room and whether it cancelled it.
    static let keeps = """
    (room, deltaX, prevented) => prevented || !!room && (room.still || (deltaX < 0 ? room.left : room.right))
    """

    static let script = WKUserScript(source: """
    (() => {
      const sideways = \(sideways), keeps = \(keeps);
      let sent = null, sentAt = -1e9, lastAt = -1e9;
      window.addEventListener('wheel', (e) => {
        if (!e.isTrusted || e.ctrlKey || e.deltaX === 0 || Math.abs(e.deltaX) < Math.abs(e.deltaY)) return;
        const now = performance.now(), fresh = now - lastAt > 80;
        lastAt = now;
        // The room there is now, before the page's listeners or the scroll itself have moved anything.
        let room = null;
        try { room = sideways(e.composedPath()[0] || e.target, getComputedStyle, document.scrollingElement, [document.documentElement, document.body]); } catch (_) {}
        // When the scroll came, in wall-clock time: Kavoom drops answers about an earlier gesture.
        const age = now - e.timeStamp, at = Date.now() - (age >= 0 && age < 2000 ? age : 0);
        // Once the page's own listeners have all had it.
        setTimeout(() => {
          const kept = keeps(room, e.deltaX, e.defaultPrevented), later = performance.now();
          // The first of a gesture always; then on a change, or every 40 ms.
          if (!fresh && kept === sent && later - sentAt < 40) return;
          sent = kept; sentAt = later;
          try { window.webkit.messageHandlers.\(messageName).postMessage({ kept, at }); } catch (_) {}
        }, 0);
      }, { capture: true, passive: true });
    })();
    """, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .defaultClient)

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        // From any frame: one in a frame is the page's answer as much as one from the page around it.
        guard message.name == Self.messageName, let body = message.body as? [String: Any], let kept = body["kept"] as? Bool,
              let at = body["at"] as? Double, let webView = message.webView as? BrowserWebView else { return }
        webView.pageAnsweredSwipe(kept: kept, at: at)
    }
}

/// A window whose page can be swiped back or forward: where the arrow floats while it does, over the page and the
/// frame around it, so a browser window and Kavoom Mini show the same one.
@MainActor
protocol SwipeArrowHost: AnyObject {
    var swipeArrowLayer: NSView { get }
}

/// The round arrow at the page's edge during a swipe: a small floating button in its space's look, as every panel is
/// (`FloatingPanelView`: solid in a solid space, and in a see-through one its Glass, Clear or Frosted, its See-through
/// and its Tint), in the space's accent once letting go will navigate, laid as thick as the arrow needs to read on it.
final class SwipeArrowView: NSView {
    static let size = Tokens.Metric.floatingButton
    /// The button: a panel, round, the arrow in it.
    private final class Body: FloatingPanelView {
        var ink: NSColor = Tokens.Color.icon
        override var glassInk: NSColor { ink }
    }
    private let body = Body(frame: NSRect(x: 0, y: 0, width: SwipeArrowView.size, height: SwipeArrowView.size))
    private let symbol = NSImageView()
    var progress: CGFloat = 0 { didSet { refresh() } }
    var isArmed = false { didSet { if isArmed != oldValue { refresh(animated: true) } } }

    /// The arrow over the page at `page`, come in `slide` points from its edge: a margin in at first, so it never
    /// overlaps the sidebar, the next pane or the window edge.
    static func frame(in page: NSRect, slide: CGFloat, back: Bool) -> NSRect {
        let margin = Tokens.Space.x2
        let x = back ? page.minX + margin + slide : page.maxX - margin - size - slide
        return NSRect(x: round(x), y: round(page.midY - size / 2), width: size, height: size)
    }

    init(back: Bool) {
        super.init(frame: NSRect(x: 0, y: 0, width: Self.size, height: Self.size))
        wantsLayer = true
        layer?.masksToBounds = false
        body.radius = Self.size / 2
        symbol.image = Tokens.Symbol.image(back ? "arrow.left" : "arrow.right", size: Tokens.Symbol.glyph)
        symbol.imageScaling = .scaleNone
        // In the panel's surface, over its glass.
        body.addSubview(symbol)
        body.onLayout = { [weak self] in
            guard let self else { return }
            self.symbol.frame = self.body.bounds
        }
        addSubview(body)
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        body.frame = bounds
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        refresh()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refresh()
    }

    private func refresh(animated: Bool = false) {
        let theme = Brand.Theme.for(self)
        let ink = isArmed ? theme.onAccent : Tokens.Color.icon
        if animated, window != nil {
            // Taking the accent, or giving it back, as a state changes: a quick fade from the one to the other.
            let fade = CATransition()
            fade.type = .fade
            fade.duration = Tokens.Motion.snap.duration * Tokens.Motion.debugSlowdown
            fade.timingFunction = Tokens.Motion.snap.timing
            body.layer?.add(fade, forKey: "armed")
        }
        // Armed, the space's accent in place of its panel color, laid as the panel lays its own; the arrow on it reads.
        body.ink = ink
        body.panelColor = isArmed ? theme.accent : nil
        body.redrawLook()
        symbol.contentTintColor = ink
        // Fades in as you swipe; once letting go will move, it takes the accent.
        alphaValue = min(1, max(0, (progress - 0.1) * 2))
    }

    /// Fades as the page settles back. Navigated, it shows filled first, however fast the swipe was.
    func leave(toward direction: Int, navigated: Bool) {
        if navigated {
            progress = 1
            isArmed = true
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = navigated ? Tokens.Motion.Role.large.duration() : Tokens.Motion.Role.present.duration(entering: false)
            context.timingFunction = Tokens.Motion.easeOut
            self.animator().alphaValue = 0
        }, completionHandler: { [weak self] in MainActor.assumeIsolated { self?.removeFromSuperview() } })
    }
}

/// At the page's top, pulling further down past the edge reloads the page, as on the iPhone: the page comes down over
/// a gap in its own color with a spinner filling in it. Its last tick shows, and the trackpad taps, once letting go
/// will reload, as a swipe back's arrow fills; let go there and the page reloads, the spinner swells and turns. Pushed
/// back under the mark before letting go, it doesn't. The page waits where the reload left it until the new one has
/// loaded (the loading line under the bar goes), then slides back up over the spinner. Trackpad only.
///
/// It takes a deliberate pull (`PullMark`): far enough, by the fingers alone (a flick's momentum carries nothing), and
/// clearly down. Flicking up to the top, or a swipe across the top that drifted down, reloaded pages by accident.
///
/// The page is moved here, not by WebKit's rubber band: that one stiffens so fast a reload took a long pull, and a
/// reload resets it, so the page snapped up. WebKit still decides whose pull it is: only once it starts stretching the
/// page itself is it the page's (not a box in it scrolled to its own top). From then on WebKit is told the gesture
/// ended, lets its stretch go, and sees no more of it, unless the fingers push all the way back, when it's handed the
/// rest as a gesture of its own and scrolls the page on down.
@MainActor
final class PullToRefresh: NSObject {
    private static let key = "PullToReload"
    /// Two fingers pulling the page down at its top reload it. Off unless turned on in Settings; then the page's top is
    /// WebKit's own, bounce and all.
    static var isOn: Bool {
        get { UserDefaults.standard.object(forKey: key) as? Bool ?? false }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    private weak var webView: BrowserWebView?
    private enum State {
        case idle
        /// At the top as the fingers went down: waiting to see whether WebKit stretches the page, in a pull down.
        case watching
        case pulling
        /// Let go: the page goes back up, or waits down for its reload first.
        case settling
    }
    private var state = State.idle
    /// How far the fingers have pulled past the top.
    private var pulled: CGFloat = 0
    /// How far they've gone sideways meanwhile, to tell a pull from a swipe some other way.
    private var across: CGFloat = 0
    /// Letting go now reloads.
    private var armed = false
    private var reloadedAt: CFTimeInterval?
    private var sawLoading = false
    private var waitsForLoad = false
    private var settles = 0
    /// The gesture under way is the pull's: WebKit was told it ended, and sees none of it, momentum included.
    private var owns = false
    /// The reload's page has arrived.
    private var committed = false
    private let spinner = PullSpinnerView(frame: NSRect(x: 0, y: 0, width: 26, height: 26))
    /// Behind the page's top, in its color: what shows as the page comes down, with the spinner in it.
    private let gap: NSView = {
        let gap = NSView()
        gap.wantsLayer = true
        gap.isHidden = true
        return gap
    }()
    private var link: CADisplayLink?
    /// Where the page is shown now, eased toward where the fingers have it: a fast pull's events come far apart.
    private var shown: CGFloat = 0
    private var lastTick: CFTimeInterval?
    /// WebKit's scrolled layer for the page, which its rubber band moves: how far it's stretched, read off it.
    private weak var scrolled: CALayer?
    private var rest: CGFloat = 0

    /// How far the fingers pull for letting go to reload.
    static let reach = PullMark.reach
    /// How far down the page is once letting go reloads, and where it waits, reloading, until the new page has loaded.
    static let hold: CGFloat = 78
    private static let gapHeight: CGFloat = 120
    private static let topEdge: UInt = 1 << UInt(CGRectEdge.minYEdge.rawValue)

    /// Where the page is for a pull this far: behind the fingers, more so the further it goes, at `hold` by `reach`.
    static func offset(for pulled: CGFloat) -> CGFloat {
        hold * (1 - exp(-easing * min(max(0, pulled), reach) / reach)) / (1 - exp(-easing))
    }
    private static func travel(for offset: CGFloat) -> CGFloat {
        -reach / easing * log(1 - min(max(0, offset), hold - 1) / hold * (1 - exp(-easing)))
    }
    /// About half as fast as the fingers at first, as an iPhone's rubber band, a little slower toward `hold`: the page
    /// comes down with some weight, so getting it there takes a pull that means it.
    private static let easing: CGFloat = 0.5

    init(webView: BrowserWebView) {
        self.webView = webView
        super.init()
        gap.addSubview(spinner)
    }

    /// Takes in a scroll, and says whether it's the pull's alone (true) or WebKit's to have too.
    func handle(_ event: NSEvent) -> Bool {
        guard let webView, event.hasPreciseScrollingDeltas else { return false }
        // A flick's momentum after a pull is still the pull's, but moves nothing: only the fingers reload. A flick
        // up to the top that carried on past it reloaded pages nobody meant to.
        if !event.momentumPhase.isEmpty { return owns }
        switch event.phase {
        case .mayBegin:
            owns = false
        case .began:
            // A gesture whose end never came here (taken by the swipe on the way): let go of it, reloading nothing.
            if owns, state == .pulling { settle() }
            owns = false
            guard state == .idle, Self.canPull(webView) else { return false }
            pulled = max(0, event.scrollingDeltaY)
            across = event.scrollingDeltaX
            armed = false
            findScrolledLayer()
            if scrolled != nil { state = .watching }
        case .changed:
            let dy = event.scrollingDeltaY
            switch state {
            case .watching:
                pulled += dy
                across += event.scrollingDeltaX
                if pulled < 0 || !Self.isAtTop(webView) { state = .idle; return false }
                // Only a pull clearly down is one: until then the page has the gesture, and stretches by itself. A
                // diagonal mostly the other way, a swipe back or along a carousel that drifted, never takes it.
                guard PullMark.isPull(down: pulled, across: across) else { return false }
                if layerStretch >= 1 || Self.engagesWithoutRubberBand && pulled >= 12 {
                    engage(from: event)
                    return true
                }
            case .pulling:
                guard owns else { return false }
                if dy < 0, pulled + dy <= 0 {
                    // Pushed all the way back: WebKit has the rest as a gesture of its own, and scrolls the page down.
                    pulled = 0
                    owns = false
                    settle()
                    if let began = Self.rephased(event, as: .began) { webView.passOnScroll(began) }
                    return false
                }
                pulled = max(0, pulled + dy)
                arm(PullMark.reloads(pulled: pulled))
                return true
            case .settling:
                // Let go already: what's left of the gesture is still the pull's.
                return owns
            default:
                break
            }
        case .ended, .cancelled:
            if state == .watching { state = .idle }
            if owns, state == .pulling {
                // Let go past the mark: the page reloads. A gesture called off (the system took it) never does.
                if event.phase == .ended, armed { reload() }
                settle()
            }
            return owns
        default:
            break
        }
        return false
    }

    /// The fingers crossed the mark: past it the spinner's last tick shows and the trackpad taps, while they're still
    /// on the pad to feel it (as a swipe back taps); back under it, the tick goes, and crossing again taps again.
    private func arm(_ now: Bool) {
        guard now != armed else { return }
        armed = now
        if armed { Haptics.pageGesture() }
    }

    /// The event as one of another phase, going nowhere: what tells WebKit, there and then, a gesture ended or began.
    private static func rephased(_ event: NSEvent, as phase: CGScrollPhase) -> NSEvent? {
        guard let copy = event.cgEvent?.copy() else { return nil }
        copy.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase.rawValue))
        copy.setIntegerValueField(.scrollWheelEventMomentumPhase, value: 0)
        for field: CGEventField in [.scrollWheelEventDeltaAxis1, .scrollWheelEventDeltaAxis2, .scrollWheelEventPointDeltaAxis1, .scrollWheelEventPointDeltaAxis2] {
            copy.setIntegerValueField(field, value: 0)
        }
        copy.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: 0)
        copy.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: 0)
        return NSEvent(cgEvent: copy)
    }

    /// The reload's page arrived: the page needn't wait down for the rest of it to load.
    func pageCommitted() {
        if reloadedAt != nil { committed = true }
    }

    /// Off the screen (the tab went to the back, the window closed): the page back in place at once.
    func cancel() {
        if state != .idle { finish() }
    }

    /// A plain page at its top, filling its holder: not one in a device's size or beside the Web Inspector.
    private static func canPull(_ webView: BrowserWebView) -> Bool {
        guard webView.fullscreenState == .notInFullscreen, webView.window != nil,
              let holder = webView.superview as? PageHolder, holder.pageSize == nil, holder.dockedRoom == .zero,
              webView.layer?.affineTransform() == .identity else { return false }
        return isAtTop(webView)
    }

    /// The page is scrolled all the way up: WebKit's own word (`_pinnedState`, the top edge).
    private static func isAtTop(_ webView: WKWebView) -> Bool {
        guard webView.responds(to: NSSelectorFromString("_pinnedState")),
              let pinned = webView.value(forKey: "_pinnedState") as? UInt else { return false }
        return pinned & topEdge != 0
    }

    private static func offset(of layer: CALayer) -> CGFloat { layer.bounds.origin.y - layer.position.y }

    private func findScrolledLayer() {
        guard let root = webView?.layer else { scrolled = nil; return }
        // The main frame's, the first one from the top down.
        var queue = [root], found: CALayer?
        while !queue.isEmpty, found == nil, queue.count < 4000 {
            let layer = queue.removeFirst()
            if layer.name?.contains("frame scrolled contents") == true { found = layer } else { queue.append(contentsOf: layer.sublayers ?? []) }
        }
        scrolled = found
        rest = found.map(Self.offset) ?? 0
    }

    /// How far WebKit's own rubber band has the page down.
    private var layerStretch: CGFloat {
        guard let scrolled, let webView, Self.isAtTop(webView) else { return 0 }
        return max(0, abs(Self.offset(of: scrolled) - rest))
    }

    /// What's left of WebKit's own stretch since the pull took over: it only lets go from there, so a reading of more
    /// (the page's layer off somewhere else once a reload replaces it) isn't one.
    private var residual: CGFloat {
        residualCap = min(residualCap, layerStretch)
        return residualCap
    }
    private var residualCap: CGFloat = 0

    /// The pull is the page's: from here on it's moved here, and WebKit lets go of its stretch.
    private func engage(from event: NSEvent?) {
        guard let webView, let holder = webView.superview as? PageHolder else { state = .idle; return }
        state = .pulling
        owns = true
        committed = false
        armed = false
        settles += 1
        if let event, let ended = Self.rephased(event, as: .ended) { webView.passOnScroll(ended) }
        residualCap = layerStretch
        pulled = Self.travel(for: residualCap)
        shown = residualCap
        lastTick = nil
        if gap.superview !== holder { holder.addSubview(gap, positioned: .below, relativeTo: webView) }
        placeGap()
        holder.wantsLayer = true
        holder.layer?.masksToBounds = true
        let color = webView.owner?.pageColor ?? webView.underPageBackgroundColor ?? .white
        Tokens.Motion.withoutAnimation {
            gap.layer?.backgroundColor = color.cgColor
            gap.isHidden = false
            spinner.layer?.removeAllAnimations()
        }
        // Dark ticks on a light page, light on a dark one, whatever the window's look.
        spinner.isOnDark = PageBar.inkAppearance(on: color) == .darkAqua
        spinner.progress = 0
        spinner.isSpinning = false
        spinner.alphaValue = 0
        #if DEBUG
        biggestStep = 0
        biggestStepWhen = ""
        lastTop = nil
        #endif
        if link == nil {
            let link = webView.displayLink(target: self, selector: #selector(tick))
            link.add(to: .main, forMode: .common)
            self.link = link
        }
    }

    /// Let go armed: the page reloads, and the spinner swells and turns. The trackpad tapped as it armed: a tap as the
    /// fingers lift isn't felt.
    private func reload() {
        // The page's layer goes with the page.
        scrolled = nil
        residualCap = 0
        reloadedAt = CACurrentMediaTime()
        sawLoading = false
        spinner.progress = 1
        spinner.alphaValue = 1
        spinner.isSpinning = true
        spinner.pop()
        if let owner = webView?.owner { owner.reload() } else { webView?.reload() }
    }

    @objc private func tick() {
        guard let webView, webView.window != nil, state != .idle else { finish(); return }
        let now = CACurrentMediaTime()
        defer { lastTick = now }
        if reloadedAt != nil, webView.isLoading { sawLoading = true }
        switch state {
        case .pulling:
            let step = min(1.0 / 30, now - (lastTick ?? now - 1.0 / 120))
            shown += (Self.offset(for: pulled) - shown) * (1 - exp(-step / 0.03))
            follow(shown)
        case .settling:
            if waitsForLoad, loaded(now) {
                waitsForLoad = false
                slide(to: 0)
            }
        default:
            break
        }
        #if DEBUG
        noteStep()
        #endif
    }

    /// The new page is in, as the loading line under the bar says (it goes when loading stops), or it's been long
    /// enough to stop waiting.
    private func loaded(_ now: CFTimeInterval) -> Bool {
        guard let reloadedAt, let webView else { return true }
        let since = now - reloadedAt
        return since >= 3 || (sawLoading || committed) && !webView.isLoading
    }

    private func transform(_ offset: CGFloat) -> CGAffineTransform {
        let down = (webView?.superview?.isFlipped ?? false) ? offset : -offset
        return CGAffineTransform(translationX: 0, y: down)
    }

    /// The page `offset` down with the fingers, less what WebKit's rubber band still has it down by.
    private func follow(_ offset: CGFloat) {
        guard let layer = webView?.layer else { return }
        Tokens.Motion.withoutAnimation {
            layer.removeAnimation(forKey: "pull.settle")
            layer.setAffineTransform(transform(max(0, offset - residual)))
            spinner.layer?.removeAnimation(forKey: "pull.settle")
            spinner.frame.origin = spinnerOrigin(for: offset)
        }
        if state == .pulling {
            spinner.progress = PullMark.fill(shown: offset / Self.hold, armed: armed, ticks: PullSpinnerView.count)
            spinner.alphaValue = min(1, max(0, (offset - 8) / 22))
        }
    }

    /// In the middle of the gap above the page once it's tall enough; until then at its top, so only the page cuts it.
    private func spinnerOrigin(for offset: CGFloat) -> NSPoint {
        let size = spinner.frame.size, room = Self.gapHeight
        return NSPoint(x: round((gap.bounds.width - size.width) / 2), y: round(min(room - size.height, room - (offset + size.height) / 2)))
    }

    private func placeGap() {
        guard let webView, let holder = gap.superview else { return }
        let page = holder.convert(webView.bounds, from: webView)
        Tokens.Motion.withoutAnimation {
            gap.frame = NSRect(x: page.minX, y: holder.isFlipped ? page.minY : page.maxY - Self.gapHeight, width: page.width, height: Self.gapHeight)
        }
    }

    /// Let go: up it goes, or, reloading, to where it waits for the page first.
    private func settle() {
        let reloading = reloadedAt != nil
        state = .settling
        armed = false
        if reloading, !loaded(CACurrentMediaTime()) {
            waitsForLoad = true
            slide(to: Self.hold)
        } else {
            slide(to: 0)
        }
        #if DEBUG
        debugLog("pull settles pulled=\(Int(pulled)) across=\(Int(across)) offset=\(Int(Self.offset(for: pulled))) shown=\(Int(shown)) reloaded=\(reloading)")
        #endif
    }

    /// The page springs to `offset` down, the spinner with it to the middle of what's left above; at 0, all's done.
    private func slide(to offset: CGFloat) {
        guard let layer = webView?.layer else { finish(); return }
        settles += 1
        let settle = settles
        let from = layer.presentation()?.affineTransform() ?? layer.affineTransform()
        let to = transform(offset)
        let spinnerFrom = spinner.layer?.presentation()?.position ?? spinner.layer?.position
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.settles == settle, offset == 0 else { return }
                self.finish()
            }
        }
        Tokens.Motion.withoutAnimation {
            layer.removeAnimation(forKey: "pull.settle")
            layer.setAffineTransform(to)
            if offset > 0 { spinner.frame.origin = spinnerOrigin(for: offset) }
        }
        if !Tokens.Motion.reduceMotion, from != to {
            let back = Tokens.Motion.springAnimation(keyPath: "transform", duration: Tokens.Motion.large)
            back.fromValue = NSValue(caTransform3D: CATransform3DMakeAffineTransform(from))
            back.toValue = NSValue(caTransform3D: CATransform3DMakeAffineTransform(to))
            layer.add(back, forKey: "pull.settle")
            if offset > 0, let spinnerLayer = spinner.layer, let spinnerFrom, spinnerFrom != spinnerLayer.position {
                let move = Tokens.Motion.springAnimation(keyPath: "position", duration: Tokens.Motion.large)
                move.fromValue = NSValue(point: spinnerFrom)
                move.toValue = NSValue(point: spinnerLayer.position)
                spinnerLayer.add(move, forKey: "pull.settle")
            }
        }
        CATransaction.commit()
    }

    private func finish() {
        #if DEBUG
        if state != .idle, state != .watching { debugLog("pull done biggestStep=\(String(format: "%.1f", biggestStep)) \(biggestStepWhen)") }
        #endif
        state = .idle
        link?.invalidate()
        link = nil
        settles += 1
        waitsForLoad = false
        reloadedAt = nil
        armed = false
        if let webView {
            Tokens.Motion.withoutAnimation {
                webView.layer?.removeAnimation(forKey: "pull.settle")
                webView.layer?.setAffineTransform(.identity)
            }
        }
        committed = false
        if !gap.isHidden { gap.superview?.layer?.masksToBounds = false }
        spinner.isSpinning = false
        gap.isHidden = true
    }

    #if DEBUG
    /// The biggest jump, in points, of the page's top between two frames of this pull: a smooth one stays small.
    private var biggestStep: CGFloat = 0
    private var biggestStepWhen = ""
    private var lastTop: CGFloat?

    private func noteStep() {
        guard let layer = webView?.layer else { return }
        let top = abs((layer.presentation() ?? layer).affineTransform().ty) + residual
        if let lastTop, abs(top - lastTop) > biggestStep {
            biggestStep = abs(top - lastTop)
            biggestStepWhen = "\(state) at \(Int(top)) stretch=\(Int(residual))"
        }
        lastTop = top
    }

    /// Debug (`pullshow <points>`): the page held that far down, as a pull shows it; 0 puts it back.
    func debugShow(_ offset: CGFloat) {
        guard offset > 0 else { finish(); return }
        if state == .idle {
            findScrolledLayer()
            engage(from: nil)
            owns = false
            state = .settling
        }
        placeGap()
        follow(offset)
        spinner.progress = min(1, offset / Self.hold)
        spinner.alphaValue = 1
        spinner.isSpinning = offset >= Self.hold
    }

    /// Debug (`pullstep <points>`): the fingers held `fingers` past the page's top, as a pull has them, the spinner
    /// filling and arming past the mark; nil lets go there, reloading if armed.
    func debugPull(_ fingers: CGFloat?) {
        guard let fingers else {
            guard state == .pulling else { return }
            if armed { reload() }
            settle()
            return
        }
        if state == .idle {
            findScrolledLayer()
            engage(from: nil)
            // No gesture of its own: real scrolls meanwhile stay the page's.
            owns = false
        }
        guard state == .pulling else { return }
        pulled = max(0, fingers)
        arm(PullMark.reloads(pulled: pulled))
    }

    /// Set from `KAVOOM_PULL_TEST`: synthetic scrolls seldom get WebKit to stretch the page, so tests start the pull without.
    private static let engagesWithoutRubberBand = ProcessInfo.processInfo.environment["KAVOOM_PULL_TEST"] != nil
    #else
    private static let engagesWithoutRubberBand = false
    #endif
}

/// When a pull to refresh reloads: the fingers pull the page far enough past its top (`reach`), clearly down rather
/// than sideways, and let go there. Only the fingers count, not a flick's momentum after them.
struct PullMark {
    /// How far the fingers pull for letting go to reload: a long pull, past where a flick that starts at the top ends.
    static let reach: CGFloat = 185
    /// How much further down than sideways a pull goes: within about 27° of straight down. A swipe back or forward goes
    /// mostly sideways (`SwipeDecision`), so a diagonal between the two is neither, and stays the page's.
    static let steepness: CGFloat = 2

    /// A gesture that has gone `down` past the page's top and `across` sideways is a pull, not a swipe some other way.
    static func isPull(down: CGFloat, across: CGFloat) -> Bool {
        down > 0 && down >= abs(across) * steepness
    }

    /// Letting go with the fingers `pulled` past the top reloads.
    static func reloads(pulled: CGFloat) -> Bool { pulled >= reach }

    /// How full the spinner of `ticks` is, 0 to 1, with the page `shown` of the way down to where it reloads: its last
    /// tick only once letting go reloads (`armed`), so a full spinner always means a reload.
    static func fill(shown: CGFloat, armed: Bool, ticks: Int) -> CGFloat {
        armed ? 1 : min(1, max(0, shown)) * CGFloat(ticks - 1) / CGFloat(ticks)
    }
}

/// Pull to refresh's spinner, as Safari's: eight ticks round a circle that appear one by one as the page is pulled
/// (`progress`), then turn (`isSpinning`).
final class PullSpinnerView: NSView {
    static let count = 8
    private let wheel = CALayer()
    private var ticks: [CALayer] = []

    /// How far round it has filled, 0 to 1.
    var progress: CGFloat = 0 { didSet { if progress != oldValue { refresh() } } }
    var isSpinning = false {
        didSet {
            guard isSpinning != oldValue else { return }
            refresh()
            if isSpinning {
                // A step at a time, as the Mac's spinner turns.
                let turn = CAKeyframeAnimation(keyPath: "transform.rotation.z")
                turn.values = (0...Self.count).map { -CGFloat($0) * 2 * .pi / CGFloat(Self.count) }
                turn.calculationMode = .discrete
                turn.duration = Tokens.Motion.Ambient.spin
                turn.repeatCount = .infinity
                wheel.add(turn, forKey: "turn")
            } else {
                wheel.removeAnimation(forKey: "turn")
            }
        }
    }
    /// Light ticks, for a dark page.
    var isOnDark = false { didSet { if isOnDark != oldValue { refresh() } } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(wheel)
        for _ in 0..<Self.count {
            let tick = CALayer()
            tick.cornerCurve = .continuous
            wheel.addSublayer(tick)
            ticks.append(tick)
        }
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        Tokens.Motion.withoutAnimation {
            wheel.bounds = bounds
            wheel.position = CGPoint(x: bounds.midX, y: bounds.midY)
            let radius = min(bounds.width, bounds.height) / 2
            let length = radius * 0.42, width = max(2, radius * 0.17)
            for (i, tick) in ticks.enumerated() {
                tick.bounds = CGRect(x: 0, y: 0, width: width, height: length)
                tick.cornerRadius = width / 2
                // Clockwise from the top.
                let angle = -CGFloat(i) * 2 * .pi / CGFloat(Self.count)
                let mid = radius - length / 2 - 1
                tick.position = CGPoint(x: bounds.midX + mid * -sin(angle), y: bounds.midY + mid * cos(angle))
                tick.transform = CATransform3DMakeRotation(angle, 0, 0, 1)
            }
        }
    }

    private func refresh() {
        Tokens.Motion.withoutAnimation {
            let color = isOnDark ? NSColor(white: 0.82, alpha: 1) : NSColor(white: 0.36, alpha: 1)
            let filled = progress * CGFloat(Self.count)
            for (i, tick) in ticks.enumerated() {
                tick.backgroundColor = color.cgColor
                // Turning, they fade behind the lead tick; filling, each shows as the pull reaches it.
                tick.opacity = isSpinning ? Float(1 - 0.75 * CGFloat((Self.count - i) % Self.count) / CGFloat(Self.count))
                    : Float(min(1, max(0, filled - CGFloat(i))))
            }
        }
    }

    /// Swells a little and settles: the reload is on.
    func pop() {
        guard !Tokens.Motion.reduceMotion else { return }
        let swell = CAKeyframeAnimation(keyPath: "transform.scale")
        swell.values = [1, 1.3, 1]
        swell.keyTimes = [0, 0.4, 1]
        swell.timingFunctions = [Tokens.Motion.easeOut, Tokens.Motion.easeOut]
        swell.duration = Tokens.Motion.large
        wheel.add(swell, forKey: "pop")
    }
}
