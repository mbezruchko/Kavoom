import AppKit
import WebKit

/// Arc's mini player: leave a tab while its video plays and the video keeps playing in a small card, until you come
/// back to the tab or close the card. The card floats in a panel of its own (#172), over the window and other apps,
/// on every space and beside full screen windows, as the Mac's Picture in Picture does. It is the tab's own live
/// page, moved into the card and scaled so only its video shows: nothing is copied or reloaded, the page keeps its
/// layout (its size never changes, so it never reflows), and sound simply carries on. It drags anywhere on screen;
/// minimized, it goes and the video plays on in its tab, out of sight. One per window, in private windows too, kept across spaces.
/// Settings › Tabs › Show a mini player when you switch tabs turns it off, as does Turn Off Mini Player in its menu.
final class MiniPlayer {
    private weak var controller: BrowserWindowController?
    private var model = MiniPlayerModel()
    private(set) weak var tab: Tab?
    /// The tab whose video comes into the card once the switch between spaces leaving it has landed (`start`).
    private weak var waiting: Tab?
    private weak var webView: BrowserWebView?
    private(set) var card: MiniPlayerView?
    /// The floating panel the card is in, while it shows.
    private var panel: MiniPlayerPanel?
    /// The window moving or resizing, or the screens changing: the card keeps to its place.
    private var windowWatch: [NSObjectProtocol] = []
    /// The frame the video is in, and which of its videos it is.
    private var frameID: String?
    private var videoIndex = 0
    private var video: PageVideo?
    /// Where that frame's viewport starts in the page, in CSS pixels.
    private var frameOrigin: CGPoint = .zero
    /// Where the video was in its page as you left it, in the web view's points: where it'll be as you come back.
    private var leftAt: NSRect?
    /// A swipe between spaces is pulling its page in (`followSwipe`).
    private var followsSwipe = false
    /// The page is live in that swipe's picture of it (`takePageAlong`), the card holding still on `stillShown`.
    private var hostsPage = false
    private var stillShown: NSView?
    private var tokens: [SignalToken] = []
    /// The video went missing: the player waits a moment for it (a page moving on to the next video), then goes.
    private var lostWait: DispatchWorkItem?
    /// The frame whose video is shown alone (`isolate`), to give back as it was.
    private var isolatedFrame: PageVideos.Frame?
    /// Minimized videos' pages, playing on out of sight (MiniPlayerParking).
    private var parked: [Parked] = []
    /// Tucked away past that side of the screen, only its tab showing, the video playing on. Not kept: the next video
    /// comes out where this one was let go.
    private var tucked: MiniPlayerLayout.Side?
    private struct Parked {
        weak var tab: Tab?
        weak var webView: BrowserWebView?
        /// What waits in the window: the page in its holder.
        weak var holder: PageHolder?
        /// The card fading out with the page still in it, until it hands the page over.
        weak var card: MiniPlayerView?
        var frame: PageVideos.Frame?
        var tokens: [SignalToken] = []
        /// The video stopped: the page is let go of after a moment, unless it plays again.
        var stopped: DispatchWorkItem?
    }
    private lazy var parking: MiniPlayerParking = {
        let view = MiniPlayerParking()
        controller?.root.addSubview(view, positioned: .below, relativeTo: nil)
        return view
    }()

    init(controller: BrowserWindowController) {
        self.controller = controller
    }

    /// Where the card rests, as you last let it go: a corner of the page area, or a place of its own. None until
    /// it's first moved: it starts at the bottom right of the page.
    static var place: MiniPlayerLayout.Place? {
        get { UserDefaults.standard.string(forKey: "MiniPlayerPlace").flatMap(MiniPlayerLayout.Place.init(stored:)) }
        set { UserDefaults.standard.set(newValue?.stored, forKey: "MiniPlayerPlace") }
    }

    /// The screen the card was last let go on, for a place on the screen (its corner, or a place of its own): by
    /// the screen's number, as macOS gives it. None, or a screen that's gone: the window's screen.
    static var screenID: UInt32? {
        get { (UserDefaults.standard.object(forKey: "MiniPlayerScreen") as? NSNumber)?.uint32Value }
        set { UserDefaults.standard.set(newValue.map { NSNumber(value: $0) }, forKey: "MiniPlayerScreen") }
    }

    /// The card's size as you last left it, by its longer side, for a video of any shape. None until it's first
    /// resized: it's a third of the page area wide.
    static var extent: CGFloat? {
        get { let value = UserDefaults.standard.double(forKey: "MiniPlayerSize"); return value > 0 ? value : nil }
        set { UserDefaults.standard.set(newValue.map(Double.init), forKey: "MiniPlayerSize") }
    }

    var isShowing: Bool { model.tab != nil }

    /// The pointer is on the card, or the card is being dragged: the sidebar's hover previews hold off for the tabs
    /// under it, which you're not pointing at.
    var isUnderPointer: Bool {
        guard let card, let window = card.window, card.superview != nil, !card.isHiddenOrHasHiddenAncestor else { return false }
        #if DEBUG
        if debugPointerOnCard { return true }
        #endif
        if card.isDragging { return true }
        return card.frame.contains(card.superview!.convert(window.mouseLocationOutsideOfEventStream, from: nil))
    }
    #if DEBUG
    /// Scripted checks: the pointer counts as on the card, wherever the real one is.
    var debugPointerOnCard = false
    #endif

    // MARK: Moving between tabs

    /// The tabs on screen changed: `before` were in the page cards, `after` are going in now (two in a split). Called
    /// before the cards change, while a tab you're leaving is still in its card.
    func switched(from before: [Tab], to after: [Tab]) {
        let shown = Set(after.map(\.id))
        // A minimized video's tab coming back: its page goes into the page card, as from the card.
        unpark { $0.tab.map { shown.contains($0.id) } ?? true }
        let playing = PictureInPicture.followsTabs ? before.first { !shown.contains($0.id) && $0.id != model.tab && follows($0) } : nil
        apply(model.switched(shown: shown, playing: playing?.id))
        // Any other page you leave playing sound stays in the window, out of sight: out of it, WebKit counts it as
        // hidden and won't load or start its next song, so music stopped at the end of each one (#199).
        for tab in before where !shown.contains(tab.id) && tab.id != model.tab && !tab.isPeek && !tab.isClosed {
            guard let webView = tab.webView, webView.window != nil, Self.isInPageCard(tab.pageHolder),
                  MiniPlayerLayout.keepsInWindow(playingSound: tab.isPlayingAudio, followed: false,
                                                 inFullScreen: webView.fullscreenState != .notInFullscreen) else { continue }
            // Going off the next space's panes with its switch (`BrowserRootView.leavePanes`), or still seen under the next
            // tab's page as that comes in (`PageCardView.comesSoftly`): kept once it has gone.
            if let holder = tab.pageHolder, let card = Self.pageCard(of: holder),
               holder.superview?.superview is BrowserRootView.LeavingPanes || card.isChangingTabs {
                card.afterSwitch { [weak self, weak tab, weak webView] in
                    guard let self, let tab, let webView, !tab.isClosed, !self.isOnScreen(tab), tab.pageHolder?.superview == nil else { return }
                    self.keepInWindow(webView, of: tab)
                }
                continue
            }
            keepInWindow(webView, of: tab)
        }
    }

    /// A tab's sound started or stopped. One playing while it's out of the window (started again from Now Playing,
    /// or by a page in the background) goes back in, out of sight, as one you leave playing does.
    func soundChanged() {
        guard let controller else { return }
        // Skip tabs another sharing window shows (#162).
        for tab in controller.tabManager.allTabs where tab.isPlayingAudio && !tab.isPeek && !tab.isClosed && tab.id != model.tab && !isOnScreen(tab)
            && controller.holds(tab) && !controller.tabManager.isShownElsewhere(tab) {
            // One drawn ahead is hidden to itself there, and would stop at the end of its song as out of the window.
            let drawnAhead = tab.pageHolder?.superview is PageCardView.WarmRoom
            guard let webView = tab.webView, !webView.isInSight, tab.pageHolder?.superview == nil || drawnAhead,
                  !parked.contains(where: { $0.webView === webView }) else { continue }
            keepInWindow(webView, of: tab)
        }
    }

    /// Keeps a page that's leaving the screen in the window, out of sight, until it stops playing (`park`).
    private func keepInWindow(_ webView: BrowserWebView, of tab: Tab) {
        guard let holder = tab.pageHolder else { return }
        park(webView, of: tab, frame: nil)
        parking.park(holder)
        parkedPageReported(webView)
    }

    /// Whether the tab is the one on screen in this window, or beside it in a split.
    private func isOnScreen(_ tab: Tab) -> Bool {
        guard let manager = controller?.tabManager, let front = manager.selectedTab else { return false }
        return manager.panes(of: front).contains { $0 === tab }
    }

    /// Whether this tab's video would follow you out of it: its page is on screen, and plays a video you were
    /// watching (`MiniPlayerLayout.followed`), not one it's leaving behind for a page on its way in.
    private func follows(_ tab: Tab) -> Bool {
        guard !tab.isPeek, !tab.isClosed, let webView = tab.webView, webView.window != nil, Self.isInPageCard(tab.pageHolder) else { return false }
        return PageVideos.shared.followed(in: webView, leavingPage: tab.isLeavingPage) != nil
    }

    /// The window's page card a page is shown in, however deep in it its holder sits.
    private static func pageCard(of holder: PageHolder) -> PageCardView? {
        var view = holder.superview
        while let current = view {
            if current is PageCardView.WarmRoom { return nil }
            if let card = current as? PageCardView { return card }
            // Going off the next space's panes with its switch: the window's first card says when that has landed.
            if let leaving = current as? BrowserRootView.LeavingPanes { return leaving.card }
            if current is MiniPlayerView { return nil }
            view = current.superview
        }
        return nil
    }

    /// The card's picture (of a card `size` points big) less its rim: inside its rounded corners and its hairline, the
    /// video alone. Laid over the video in the page, a few times bigger, the rim showed as a light rounded border. The
    /// picture's own size is its pixels' (WebKit's), not the card's points.
    private static func videoAlone(_ picture: NSImage, of size: CGSize) -> NSImage? {
        guard let image = picture.cgImage(forProposedRect: nil, context: nil, hints: nil), size.width > 0 else { return nil }
        // Where the corner's curve meets the diagonal, and its hairline: past that, nothing of the rim.
        let rim = Tokens.Radius.panel * (1 - 1 / 2.squareRoot()) + Tokens.Metric.hairline
        let scale = CGFloat(image.width) / size.width
        let inner = CGRect(x: 0, y: 0, width: image.width, height: image.height).insetBy(dx: ceil(rim * scale), dy: ceil(rim * scale))
        guard inner.width > 0, inner.height > 0, let cropped = image.cropping(to: inner) else { return nil }
        return NSImage(cgImage: cropped, size: NSSize(width: inner.width / scale, height: inner.height / scale))
    }

    /// Whether the page is shown in one of the window's page cards (not the mini player's, nor a peek's), however
    /// deep in it its holder sits.
    private static func isInPageCard(_ holder: PageHolder?) -> Bool {
        var view = holder?.superview
        while let current = view {
            if current is PageCardView.WarmRoom { return false }
            if current is PageCardView || current is BrowserRootView.LeavingPanes { return true }
            if current is MiniPlayerView { return false }
            view = current.superview
        }
        return false
    }

    /// Tabs came or went: one closed, or moved to another window, takes the player with it.
    func tabsChanged() {
        unpark { entry in
            guard let tab = entry.tab, let webView = entry.webView else { return true }
            // Or that another sharing window has since shown (#162).
            let elsewhere = controller?.tabManager.store.isShared == true && webView.window != nil && webView.window !== controller?.window
                && webView.fullscreenState == .notInFullscreen
            return tab.isClosed || controller?.tabManager.tab(with: tab.id) !== tab || tab.webView !== webView || elsewhere
        }
        guard let id = model.tab else { return }
        if let tab, !tab.isClosed, controller?.tabManager.tab(with: id) === tab, let webView, tab.webView === webView,
           let card, webView.isDescendant(of: card) { return }
        // Still to come once its switch has landed (`start`).
        if let waiting, waiting.id == id, !waiting.isClosed, controller?.tabManager.tab(with: id) === waiting { return }
        apply(model.lost(id))
    }

    /// Kavoom went to the background with `tab` playing a watched video on screen (`AutoPictureInPicture`): the video
    /// moves into the card and keeps playing over other apps. Not when the card already has a video. Returns whether it
    /// did.
    func takeOnLeaving(_ tab: Tab) -> Bool {
        guard model.tab == nil, card == nil, isOnScreen(tab), follows(tab) else { return false }
        apply(model.left(tab.id))
        return holds(tab)
    }

    /// Back in Kavoom with the taken tab still on screen: its video returns to the page, still playing.
    func cameBack() {
        guard let tab, let manager = controller?.tabManager, let front = manager.selectedTab, isOnScreen(tab) else { return }
        apply(model.switched(shown: Set(manager.panes(of: front).map(\.id)), playing: nil))
    }

    /// Its close button: the video stops, and the player goes.
    func close() {
        apply(model.close())
    }

    /// Returns to the tab (arrow, site name, double-click), switching spaces if needed; the playing video goes back
    /// into the page card. Finds the tab in any window (#333); closes the card if it's gone.
    func returnToTab() {
        guard let controller else { return }
        let home = Self.home(of: tab, here: controller, in: WindowManager.shared.controllers) { window, tab in
            !window.tabManager.isInvalidated && window.tabManager.tab(with: tab.id) === tab
        }
        guard let home, let tab else {
            close()
            return
        }
        // Moved to another window: give the page back first.
        if home !== controller { apply(model.lost(tab.id)) }
        home.tabManager.select(tab)
        // Already selected: select() changes nothing, so end the card here.
        if home === controller, model.tab == tab.id, isOnScreen(tab), let front = controller.tabManager.selectedTab {
            apply(model.switched(shown: Set(controller.tabManager.panes(of: front).map(\.id)), playing: nil))
        }
        // From over another app, or a window put away in the Dock: the window comes forward with its tab.
        if let window = home.window {
            if window.isMiniaturized { window.deminiaturize(nil) }
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
        }
    }

    /// The window holding the tab, this one first; nil if closed or in none.
    static func home<Window: AnyObject>(of tab: Tab?, here: Window, in windows: [Window], holds: (Window, Tab) -> Bool) -> Window? {
        guard let tab, !tab.isClosed else { return nil }
        if holds(here, tab) { return here }
        return windows.first { $0 !== here && holds($0, tab) }
    }

    /// Its window is closing: the card goes with it, and minimized videos' pages too.
    func windowClosing() {
        unpark { _ in true }
        guard let id = model.tab else { return }
        windowIsClosing = true
        defer { windowIsClosing = false }
        apply(model.lost(id))
    }
    /// While its window closes: the keyboard isn't handed back to it.
    private var windowIsClosing = false

    /// Its minimize button: the card goes and the video plays on in its tab, out of sight; the sidebar's now-playing
    /// row goes back to it.
    func minimize() {
        apply(model.minimize())
    }

    /// Undo of Turn Off Mini Player: the video it was showing goes back into the player, as when you left its tab,
    /// unless you've gone to that tab meanwhile.
    private func bringBack(_ id: UUID?) {
        guard let id, model.tab == nil, let controller, let tab = controller.tabManager.tab(with: id),
              let current = controller.tabManager.selectedTab else { return }
        let shown = Set(controller.tabManager.panes(of: current).map(\.id))
        guard !shown.contains(id) else { return }
        unpark { $0.tab?.id == id }
        apply(model.switched(shown: shown, playing: tab.id))
    }

    /// Right-click on the card: its buttons by name, and turning the mini player off.
    private func menu() -> NSMenu? {
        guard let card, tab != nil else { return nil }
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(SidebarMenus.Item(String(localized: "Back to \(card.siteName)", comment: "Tooltip of the mini player's site name: goes back to the tab its video is from. The placeholder is a domain, like youtube.com.")) { [weak self] in
            self?.returnToTab()
        })
        menu.addItem(SidebarMenus.Item(card.isPlaying ? String(localized: "Pause", comment: "Tooltip of the mini player's play button while the video plays.")
                                       : String(localized: "Play", comment: "Tooltip of the mini player's play button while the video is paused.")) { [weak self] in
            self?.command("toggle")
        })
        menu.addItem(SidebarMenus.Item(card.isSilent ? MiniPlayerVolume.unmuteName : MiniPlayerVolume.muteName) { [weak self] in
            self?.toggleSound()
        })
        // A live stream has no end to start over from.
        if let video, video.duration != nil {
            let item = SidebarMenus.Item(MiniPlayerView.repeatName) { [weak self] in
                self?.command("loop", [("on", !video.loops)])
            }
            item.state = video.loops ? .on : .off
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(SidebarMenus.Item(String(localized: "Minimize", comment: "Tooltip of the mini player's button that hides it; the video keeps playing in its tab.")) { [weak self] in
            self?.minimize()
        })
        menu.addItem(SidebarMenus.Item(String(localized: "Close", comment: "Tooltip of the mini player's close button: stops the video and closes the player.")) { [weak self] in
            self?.close()
        })
        // Taken when Kavoom went to the background with its tab on screen: that's the other Settings › Tabs switch.
        if let tab, isOnScreen(tab) { return menu }
        menu.addItem(.separator())
        menu.addItem(SidebarMenus.Item(String(localized: "Turn Off Mini Player", comment: "Item in the mini player's right-click menu: videos stop following you into a mini player when you switch tabs (Settings › Tabs).")) { [weak self] in
            self?.turnOff()
        })
        return menu
    }

    /// Videos stop following you out of their tabs, as with the setting off. This one plays on in its tab, out of
    /// sight, as minimized; a toast says where the setting is, and takes it back.
    func turnOff() {
        let id = model.tab
        PictureInPicture.followsTabs = false
        minimize()
        guard let controller else { return }
        Toast.show(String(localized: "Mini player is off. Turn it on again in Settings › Tabs.", comment: "Toast after turning off the mini player from its menu. Settings › Tabs is where its setting is."),
                   symbol: "pip.remove",
                   action: (String(localized: "Undo", comment: "Button in a toast: takes back what was just done."), { [weak self] in
                       PictureInPicture.followsTabs = true
                       // The player comes back for the video it was showing, not only for the next one.
                       self?.bringBack(id)
                   }),
                   duration: Toast.undoDuration, in: controller)
    }

    private func apply(_ steps: [MiniPlayerModel.Step]) {
        for step in steps {
            // A tab still waiting for its switch to land (`start`) has nothing in the card to let go of: it simply
            // doesn't come, and its video, still in its page, stops if it's to.
            if let waiting, step.tab == waiting.id, step != .show(waiting.id) {
                self.waiting = nil
                if case .pause = step { waiting.webView?.pauseAllMediaPlayback(completionHandler: nil) }
                continue
            }
            switch step {
            case .show(let id):
                if let tab = controller?.tabManager.tab(with: id) { start(tab) }
            case .pause:
                pause()
            case .end:
                finish(closing: steps.contains { if case .pause = $0 { true } else { false } })
            case .hide:
                finish(closing: true, parking: true)
            }
        }
    }

    // MARK: Showing and going

    /// How long the spaces stay still after a switch that left a video before it comes into the card. Landing is when
    /// the fingers most often go on to the next space: the card's own work then (a window of its own, WebKit moving the
    /// page into it and drawing it there, some 30 ms of the main thread) held up that swipe's first steps. Gone on
    /// further meanwhile, it waits for that switch too; back on the video's page, it doesn't come at all, and the page
    /// never leaves the window.
    static let restAfterSwitch: TimeInterval = 0.4

    /// The video waiting for its switch (`start`) comes into the card once the spaces have stayed still
    /// `restAfterSwitch`: no swipe between them under way, none or no switch for that long.
    private func startWhenSpacesRest(_ tab: Tab) {
        let still = controller?.sinceSpacesMoved ?? .infinity
        guard still >= Self.restAfterSwitch else {
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.restAfterSwitch - still) { [weak self, weak tab] in
                guard let self, let tab, self.waiting === tab else { return }
                // Another switch on screen by then: its landing first.
                if let card = self.controller?.root.card, card.isSwitchingSpaces || card.isChangingTabs {
                    card.afterSwitch { [weak self, weak tab] in
                        guard let self, let tab, self.waiting === tab else { return }
                        self.startWhenSpacesRest(tab)
                    }
                } else {
                    self.startWhenSpacesRest(tab)
                }
            }
            return
        }
        waiting = nil
        // Back on its page by then without the model having seen it go: nothing to bring.
        guard !isOnScreen(tab) else { _ = model.lost(tab.id); return }
        start(tab)
    }

    private func start(_ tab: Tab) {
        perfMark("miniplayer start")
        // Leaving its page in a switch between spaces, the video comes into the card once the switch has landed and the
        // spaces have rested (`startWhenSpacesRest`): the page goes with the switch whole and live, and the card's own
        // work (a window of its own, WebKit moving the page into it, tens of milliseconds) holds up neither the switch
        // nor a swipe on to the next space.
        waiting = nil
        // A switch to a split has no slide to wait for: the card comes a turn later, after the switch has gone to the
        // screen (`afterSwitch` runs on a later turn).
        // Nor under the next tab's page as that comes in over it (`PageCardView.isChangingTabs`).
        if let pageCard = tab.pageHolder.flatMap(Self.pageCard(of:)), pageCard.isSwitchingSpaces || pageCard.isChangingTabs || controller?.spaceSwitching == true {
            waiting = tab
            debugLog("mini waits for the switch to land \(tab.id.uuidString.prefix(4))")
            pageCard.afterSwitch { [weak self, weak tab] in
                guard let self, let tab, self.waiting === tab else { return }
                self.startWhenSpacesRest(tab)
            }
            return
        }
        guard let controller, let webView = tab.webView, let holder = tab.pageHolder,
              let (frame, video) = PageVideos.shared.followed(in: webView, leavingPage: tab.isLeavingPage) else {
            _ = model.lost(tab.id)
            return
        }
        debugLog("mini start \(tab.id.uuidString.prefix(4)) main=\(frame.isMain) shown=\(isOnScreen(tab))")
        self.tab = tab
        self.webView = webView
        frameID = frame.id
        videoIndex = video.index
        self.video = video
        frameOrigin = .zero
        leftAt = frame.isMain ? pictureRect(in: webView) : nil

        let card = MiniPlayerView()
        card.siteName = Self.siteName(tab.url)
        card.onBack = { [weak self] in self?.returnToTab() }
        card.onClose = { [weak self] in self?.close() }
        card.onMinimize = { [weak self] in self?.minimize() }
        card.onToggle = { [weak self] in self?.command("toggle") }
        card.onSeek = { [weak self] by in self?.command("seek", [("by", by)]) }
        card.onSeekTo = { [weak self] fraction in self?.command("seekTo", [("f", fraction)]) }
        card.onMute = { [weak self] in self?.toggleSound() }
        card.onVolume = { [weak self] level, done in self?.setVolume(level, done: done) }
        card.onRepeat = { [weak self] on in self?.command("loop", [("on", on)]) }
        card.soundMuted = tab.isMuted
        heardAt = video.volume >= Self.heardLeast ? video.volume : 1
        card.onMoved = { [weak self] release in self?.dropped(release) }
        card.onResize = { [weak self] in self?.place() }
        card.onResized = { [weak self] in self?.resized() }
        card.onUntuck = { [weak self] in self?.untuck() }
        tucked = nil
        // A tab's hover preview never stays over the card you're on.
        card.onPointer = { [weak self] in self?.controller?.previews.hide() }
        card.onMenu = { [weak self] in self?.menu() }
        self.card = card
        let panel = MiniPlayerPanel(card: card)
        self.panel = panel
        card.adopt(holder)
        tab.isInMiniPlayer = true
        place()
        card.update(video)
        panel.orderFrontRegardless()
        card.appear(corner: MiniPlayerLayout.growPoint(of: card.globalFrame, in: movableArea(for: currentPlace)))
        watchWindow()
        controller.miniPlayerChanged()

        tokens = [
            PageVideos.shared.reported.observe { [weak self, weak webView] page in
                guard let self, page === webView else { return }
                self.pageReported()
            },
            tab.changed.observe { [weak self, weak tab] change in
                guard let self, let tab else { return }
                if change == .url { self.card?.siteName = Self.siteName(tab.url) }
                // Muted or heard again from its row, Now Playing, the menu bar or the card.
                if change == .audio { self.card?.soundMuted = tab.isMuted }
                guard change == .webView || change == .url else { return }
                if tab.webView !== self.webView { self.apply(self.model.lost(tab.id)) }
            },
        ]
        // Into view if you'd scrolled past it, then reporting four times a second while it's here.
        Task { [weak self] in
            guard let self, self.webView === webView else { return }
            if !frame.isMain, let origin = await PageVideos.shared.origin(of: frame, in: webView) { self.frameOrigin = origin; self.place() }
            _ = await PageVideos.shared.run("reveal", [("i", video.index)], in: frame, of: webView)
            _ = await PageVideos.shared.run("watch", [("on", true)], in: frame, of: webView)
            self.isolate()
        }
    }

    /// Lets the page go. Coming back to its tab, it's put back in the page card next, and scrolled back to where you
    /// left it; closed, the card fades as it goes. `parking`: minimized, the page stays in the window, out of sight,
    /// so its video plays on even with no sound (`park`).
    private func finish(closing: Bool, parking: Bool = false) {
        // Taken on leaving with its tab still on screen: return the page to its card, never park it.
        let onScreen = tab.map(isOnScreen) ?? false
        let parking = parking && !onScreen
        lostWait?.cancel()
        lostWait = nil
        goesAlong?.cancel()
        goesAlong = nil
        tokens = []
        // In a swipe's picture still: landed, it stays there for its page card to take, drawn whole already (`show`);
        // otherwise back into the card, under its still, for the card to let go of as ever.
        if hostsPage, !onScreen, let holder = controller?.root.card.unhostVideo() { card?.adopt(holder) }
        hostsPage = false
        stillShown = nil
        let webView = webView, frame = currentFrame, isolated = isolatedFrame
        isolatedFrame = nil
        // Its video gone while you're still away from its tab (a playlist between two songs, most often): the card
        // goes, but the page stays in the window, out of sight, so the next song can load and play (#199).
        let keeps = !closing && !parking && !windowIsClosing && webView != nil && tab.map { tab in
            !tab.isClosed && controller?.tabManager.tab(with: tab.id) === tab && tab.webView === webView && !isOnScreen(tab)
        } ?? false
        if let webView {
            // The page whole again, and where you left it, before it's back on screen: sent now, ahead of its move
            // into its card, it first draws there whole, rather than as the card had it (only its video, on black)
            // and a moment later whole, a blink.
            if let isolated { Self.unisolate(isolated, in: webView) }
            if let frame {
                PageVideos.shared.send("watch", [("on", false)], in: frame, of: webView)
                // Parked, the video stays in view in its page (one scrolled out of it may be paused): the page is
                // scrolled back as it's let go of.
                if !parking { PageVideos.shared.send("restore", in: frame, of: webView) }
            }
        }
        debugLog("mini finish \(tab?.id.uuidString.prefix(4) ?? "-") closing=\(closing) parking=\(parking) keeps=\(keeps) shown=\(onScreen) isolated=\(isolated != nil) alpha=\(card?.window?.alphaValue ?? -1) swipe=\(followsSwipe)")
        if parking || keeps, let tab, let webView {
            park(webView, of: tab, frame: currentFrame)
        } else {
            tab?.isInMiniPlayer = false
        }
        // It had the keyboard: back to the page you're on, in its window, when Kavoom is the app you're in. Not to a
        // window that's closing: the Mac picks the next one.
        if let card, let window = card.window, window.isKeyWindow, !windowIsClosing, let browser = controller?.window {
            if NSApp.isActive { browser.makeKeyAndOrderFront(nil) }
            browser.makeFirstResponder(controller?.tabManager.selectedTab?.webView)
        }
        // What the card shows now: it holds still on that as it goes, and coming back to its page, the page's picture
        // has it in the video's place until the page has drawn (`PageCardView.cover`), when nothing of the card's own
        // is over the video.
        var last: NSImage?, lastIsVideo = false, lastSize = CGSize.zero
        // Tucked away, almost all of it is off screen: nothing of it to hold still on.
        if !closing, tucked == nil, let card, let webView, webView.isDescendant(of: card) {
            lastIsVideo = card.showsOnlyVideo
            last = webView.windowPicture(of: card.globalFrame)
            lastSize = card.globalFrame.size
        }
        windowWatch.forEach(NotificationCenter.default.removeObserver)
        windowWatch = []
        if let spaceWatch { NSWorkspace.shared.notificationCenter.removeObserver(spaceWatch) }
        spaceWatch = nil
        panel = nil
        if let card {
            if closing {
                card.disappear(handOff: parking ? { [weak self] holder in
                    guard let self, self.parked.contains(where: { $0.holder === holder }) else { return }
                    self.parking.park(holder)
                } : nil)
            } else {
                // Still on its last picture, it fades in its corner as it goes, while the video plays on in its page.
                if let last { card.still(last) }
                if let holder = card.release(), keeps { self.parking.park(holder) }
                card.disappear()
            }
        }
        // Back on screen, its page card keeps it out of sight over its picture until it has drawn whole
        // (`PageCardView.cover`): the picture has the card's last frame in the video's place.
        if onScreen, let webView, lastIsVideo, let video = last.flatMap({ Self.videoAlone($0, of: lastSize) }).flatMap({ picture in leftAt.map { (picture: picture, rect: $0) } }) {
            DispatchQueue.main.async { [weak self] in
                // In its card by now (`showPages`).
                self?.controller?.root.paneCards.first { $0.webView === webView }?.showVideoFrame(video, of: webView)
            }
        }
        leftAt = nil
        followsSwipe = false
        tucked = nil
        if parking, let index = parked.indices.last { parked[index].card = card }
        card = nil
        tab = nil
        self.webView = nil
        frameID = nil
        video = nil
        if keeps, let webView { parkedPageReported(webView) }
        if onScreen, let webView { controller?.miniPlayerGaveBack(webView) }
        controller?.miniPlayerChanged()
    }

    // MARK: Swiping toward its page

    /// A swipe between spaces is pulling `coming` in (the page the space it would land on shows), `share` of the way.
    /// Toward this card's page, the card goes as the page comes, as faded as the page you're leaving
    /// (`PageCardView.SpacePeek`), all of it by half way, and the page's picture coming in has the video's frame now in
    /// its place, so the video seems to settle back into its page. Away from it, or called off, the card comes back.
    /// Landing, it goes on with the switch (`finish`).
    func followSwipe(toward coming: Tab?, share: CGFloat) {
        guard let card, let panel = card.window, let tab, let controller else { return }
        guard let coming, coming === tab, share > 0 else {
            // Landed, the switch's own `finish` lets it go.
            guard followsSwipe, !isOnScreen(tab) else { return }
            debugLog("mini swipe called off, page=\(hostsPage)")
            followsSwipe = false
            goesAlong?.cancel()
            goesAlong = nil
            bringPageBack()
            Tokens.Motion.animate(Tokens.Motion.snap, evenFromKeyboard: true) { panel.animator().alphaValue = 1 }
            return
        }
        if !followsSwipe {
            followsSwipe = true
            if tucked == nil { takePageAlong(card: card, into: controller.root.card) }
            debugLog("mini swipe toward its page")
        }
        // Whole until its picture is taken, a frame or two on: that's of the card as it was.
        guard !awaitsPicture else { return }
        panel.alphaValue = CGFloat(PageCardView.SpacePeek.look(at: share, onward: true).leaving.opacity)
    }

    /// The card's picture for the page coming in is on its way (`takePageAlong`).
    private var awaitsPicture = false

    /// The page goes along with the swipe, live into the picture of it coming in with its video in its place there
    /// (`PageCardView.hostVideo`), whole and scrolled back as it'll be once there; the card holds still on what it
    /// showed. Where it can't (a frame's video, no picture coming in), the picture has the video's frame alone.
    private func takePageAlong(card: MiniPlayerView, into pageCard: PageCardView) {
        guard let webView, let rect = leftAt, webView.isDescendant(of: card), !awaitsPicture else { return }
        // Asked for off the main thread: waiting for it here stopped the lists for two or three frames, just as the
        // fingers set off.
        awaitsPicture = true
        let size = card.globalFrame.size
        webView.windowPictureSoon(of: card.globalFrame) { [weak self, weak card, weak pageCard, weak webView] picture in
            guard let self else { return }
            self.awaitsPicture = false
            guard let picture, let card, let pageCard, let webView, self.followsSwipe, !self.hostsPage, self.card === card,
                  self.webView === webView, self.tucked == nil, webView.isDescendant(of: card) else { return }
            self.takePageAlong(picture, of: size, card: card, into: pageCard, webView: webView, at: rect)
        }
    }

    private func takePageAlong(_ picture: NSImage, of size: CGSize, card: MiniPlayerView, into pageCard: PageCardView, webView: WKWebView, at rect: NSRect) {
        if card.showsOnlyVideo, let video = Self.videoAlone(picture, of: size) {
            pageCard.peekVideoFrame((video, rect), pageWidth: webView.bounds.width)
        }
        guard let frame = currentFrame, frame.isMain else { return }
        // The page itself a few frames on: its layers all go to the other window at once, some 10 ms for a big page, on
        // top of the swipe's own first step. The picture has the video's frame meanwhile.
        let work = DispatchWorkItem { [weak self, weak card, weak pageCard, weak webView] in
            guard let self, let card, let pageCard, let webView else { return }
            self.goesAlong = nil
            guard self.followsSwipe, !self.hostsPage, self.card === card, self.webView === webView, self.tucked == nil,
                  webView.isDescendant(of: card), self.currentFrame?.id == frame.id else { return }
            self.hostPage(frame, still: picture, card: card, into: pageCard, of: webView, at: rect)
        }
        goesAlong = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.alongAfter, execute: work)
    }

    /// The page on its way into the swipe's picture (`takePageAlong`), and how long after the swipe's first step it goes.
    private var goesAlong: DispatchWorkItem?
    private static let alongAfter: TimeInterval = 0.025

    private func hostPage(_ frame: PageVideos.Frame, still picture: NSImage, card: MiniPlayerView, into pageCard: PageCardView, of webView: WKWebView, at rect: NSRect) {
        let still = card.still(picture)
        guard let holder = card.release(staysInPlace: true) else { still.removeFromSuperview(); return }
        guard pageCard.hostVideo(holder, of: webView, at: rect) else {
            card.adopt(holder)
            still.removeFromSuperview()
            return
        }
        stillShown = still
        hostsPage = true
        if let isolated = isolatedFrame { Self.unisolate(isolated, in: webView) }
        isolatedFrame = nil
        PageVideos.shared.send("restore", in: frame, of: webView)
    }

    /// Called off: the page back in the card, its video brought into view and alone again, the card's still over it
    /// until WebKit has drawn it there.
    private func bringPageBack() {
        guard hostsPage, let card, let webView else { return }
        hostsPage = false
        let still = stillShown
        stillShown = nil
        guard let holder = controller?.root.card.unhostVideo() ?? tab?.pageHolder.flatMap({ $0.window == nil ? $0 : nil }) else { return }
        card.adopt(holder)
        if let frame = currentFrame { PageVideos.shared.send("reveal", [("i", videoIndex)], in: frame, of: webView) }
        isolate()
        place()
        let clear: @MainActor () -> Void = { still?.removeFromSuperview() }
        if !webView.afterNextPresentation(clear) { clear() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: clear)
    }

    // MARK: Minimized

    /// Keeps a page in the window, out of sight (a minimized video's, or one you left playing sound), until you go to
    /// its tab, it closes, its tab gets a new page, or nothing in it has played for a while. WebKit pauses a muted or
    /// silent video in a page that isn't in a window (only sound plays on there), and won't load or start the next
    /// song of a playlist there; in the window, however small and hidden, its page counts as on screen and plays on.
    /// The tab stays awake meanwhile.
    private func park(_ webView: BrowserWebView, of tab: Tab, frame: PageVideos.Frame?) {
        debugLog("mini park \(tab.id.uuidString.prefix(4))")
        unpark { $0.webView === webView }
        let tokens = [
            PageVideos.shared.reported.observe { [weak self, weak webView] page in
                guard let self, let webView, page === webView else { return }
                self.parkedPageReported(webView)
            },
            tab.changed.observe { [weak self, weak tab, weak webView] change in
                guard let self, let tab else { return }
                if change == .audio, let webView { self.parkedPageReported(webView) }
                guard change == .webView, tab.webView !== webView else { return }
                self.unpark { $0.tab === tab }
            },
        ]
        parked.append(Parked(tab: tab, webView: webView, holder: tab.pageHolder, frame: frame, tokens: tokens))
        tab.isInMiniPlayer = true
    }

    /// A parked page stopped playing (paused from Now Playing, ended): with nothing playing again for a while, long
    /// enough for a playlist's next song (`MiniPlayerLayout.nextItemWait`), the page is let go of, as it would be with
    /// no mini player.
    private func parkedPageReported(_ webView: BrowserWebView) {
        guard let index = parked.firstIndex(where: { $0.webView === webView }) else { return }
        if Self.playsOn(webView, of: parked[index].tab) {
            parked[index].stopped?.cancel()
            parked[index].stopped = nil
            return
        }
        guard parked[index].stopped == nil else { return }
        let wait = DispatchWorkItem { [weak self, weak webView] in
            guard let self, let webView, let index = self.parked.firstIndex(where: { $0.webView === webView }) else { return }
            self.parked[index].stopped = nil
            guard !Self.playsOn(webView, of: self.parked[index].tab) else { return }
            self.unpark { $0.webView === webView }
        }
        parked[index].stopped = wait
        DispatchQueue.main.asyncAfter(deadline: .now() + MiniPlayerLayout.nextItemWait, execute: wait)
    }

    /// Whether a parked page still plays: a video, or any sound.
    private static func playsOn(_ webView: BrowserWebView, of tab: Tab?) -> Bool {
        tab?.isPlayingAudio == true || PageVideos.shared.playing(in: webView, any: true) != nil
    }

    /// Lets go of the parked pages that `which` picks: out of the window (or into the page card that's about to take
    /// them), scrolled back to where you left them.
    private func unpark(_ which: (Parked) -> Bool) {
        let going = parked.filter(which)
        guard !going.isEmpty else { return }
        parked.removeAll(where: which)
        for entry in going {
            entry.stopped?.cancel()
            entry.card?.release()
            if let holder = entry.holder { parking.release(holder) }
            guard let webView = entry.webView else { continue }
            if entry.tab?.id != model.tab { entry.tab?.isInMiniPlayer = false }
            if let frame = entry.frame { Task { _ = await PageVideos.shared.run("restore", in: frame, of: webView) } }
        }
    }

    private func pause() {
        guard let webView else { return }
        if let frame = currentFrame {
            let index = videoIndex
            Task { _ = await PageVideos.shared.run("pause", [("i", index)], in: frame, of: webView) }
        } else {
            webView.pauseAllMediaPlayback(completionHandler: nil)
        }
    }

    /// Shows only the video in its page (the site's own controls and overlays, and the page around it, made
    /// invisible), and with a frame's video, only that frame in the page. Called as the page reports; the same video
    /// again changes nothing, and a new one (the page replaced it, an ad ended) is shown alone in its place.
    private func isolate() {
        guard !hostsPage, let webView, let frame = currentFrame else { return }
        if isolatedFrame?.id != frame.id { debugLog("mini isolate \(tab?.id.uuidString.prefix(4) ?? "-")") }
        let index = videoIndex, origin = frameOrigin, previous = isolatedFrame
        isolatedFrame = frame
        Task { [weak self] in
            if let previous, previous.id != frame.id { Self.unisolate(previous, in: webView) }
            guard self?.webView === webView else { debugLog("mini isolate dropped"); return }
            _ = await PageVideos.shared.run("isolate", [("i", index)], in: frame, of: webView)
            guard !frame.isMain, self?.webView === webView else { return }
            _ = await PageVideos.shared.run("isolateFrame", [("x", origin.x), ("y", origin.y)], in: nil, of: webView)
        }
    }

    /// The page exactly as it was: the frame's video, and the page around a frame.
    private static func unisolate(_ frame: PageVideos.Frame, in webView: WKWebView) {
        PageVideos.shared.send("unisolate", in: frame, of: webView)
        if !frame.isMain { PageVideos.shared.send("unisolate", in: nil, of: webView) }
    }

    private func command(_ name: String, _ arguments: [(String, Any)] = []) {
        guard let webView, let frame = currentFrame else { return }
        let all = [("i", videoIndex as Any)] + arguments
        Task {
            _ = await PageVideos.shared.run(name, all, in: frame, of: webView)
            _ = await PageVideos.shared.run("report", in: frame, of: webView)
        }
    }

    // MARK: Sound and repeat

    /// The last volume the video was heard at, to bring its sound back at after it was turned all the way down.
    private var heardAt: Double = 1
    /// Quieter than this, a volume isn't one to come back to.
    private static let heardLeast = 0.05

    /// The card's speaker. Sound off is the tab muted, as its speaker in the sidebar does, so its row and Now Playing
    /// say so too; back on, the tab heard again, and the video too if it was muted itself or turned all the way down
    /// (back up to where it was heard last).
    private func toggleSound() {
        guard let tab, let video else { return }
        guard tab.isMuted || video.isMuted else {
            tab.setMuted(true)
            return
        }
        if tab.isMuted { tab.setMuted(false) }
        if video.isMuted { command("unmute", [("to", heardAt)]) }
    }

    /// The card's volume line: the video's own volume, the tab heard again if it was muted and the volume is turned
    /// up. Dragged, each step is sent without waiting, so it's heard as it goes; let go, it's sent and reported.
    private func setVolume(_ level: Double, done: Bool) {
        guard let tab, let webView, let frame = currentFrame else { return }
        if level > 0, tab.isMuted { tab.setMuted(false) }
        if done {
            command("volume", [("f", level)])
        } else {
            PageVideos.shared.send("volume", [("i", videoIndex), ("f", level)], in: frame, of: webView)
        }
    }

    /// `tab`'s video is in the card, playing or paused.
    func holds(_ tab: Tab) -> Bool { self.tab === tab && card != nil }

    /// `tab`'s video is in the card and playing (muted or silent counts).
    func isPlaying(_ tab: Tab) -> Bool { holds(tab) && video?.isPlaying == true }

    /// Toggles `tab`'s video if it's in the card, like the card's button. False otherwise.
    func togglePlayback(of tab: Tab) -> Bool {
        guard holds(tab), currentFrame != nil else { return false }
        command("toggle")
        return true
    }

    private var currentFrame: PageVideos.Frame? {
        guard let webView, let frameID else { return nil }
        return PageVideos.shared.frames(in: webView).first { $0.id == frameID }
    }

    // MARK: Following the page

    /// The page said something about its videos: the card follows the video's place, shape and time. No video for a
    /// couple of seconds (the page went somewhere else), or the page floats it itself, and the player goes.
    private func pageReported() {
        guard let webView, let tab else { return }
        if PageVideos.shared.isPresentingItself(webView) { apply(model.lost(tab.id)); return }
        let frame = currentFrame
        // Another video playing on the page (the next one in a feed).
        let elsewhere = PageVideos.shared.playing(in: webView).flatMap { found in
            found.frame.id == frameID && found.video.index == videoIndex ? nil : found
        }
        let found = frame.flatMap { frame -> PageVideo? in
            if let same = frame.videos.first(where: { $0.index == videoIndex }), same.natural.width > 0 {
                return MiniPlayerLayout.keeps(same, whilePlaying: elsewhere?.video) ? same : nil
            }
            return elsewhere == nil ? MiniPlayerLayout.choose(frame.videos, viewport: frame.viewport) : nil
        } ?? elsewhere.map { found in
            frameID = found.frame.id
            frameOrigin = .zero
            return found.video
        }
        guard let found else {
            if lostWait == nil {
                let wait = DispatchWorkItem { [weak self] in
                    guard let self, let id = self.model.tab else { return }
                    self.apply(self.model.lost(id))
                }
                lostWait = wait
                DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: wait)
            }
            return
        }
        lostWait?.cancel()
        lostWait = nil
        // Heard at this volume: where its sound comes back to (not while its line is dragged down through it).
        if found.volume >= Self.heardLeast, !found.isMuted, card?.isAdjustingVolume != true { heardAt = found.volume }
        videoIndex = found.index
        let wasPlaying = video?.isPlaying
        video = found
        card?.update(found)
        // Played or paused from the page, card or media key: update Now Playing.
        if wasPlaying != found.isPlaying { controller?.miniPlayerChanged() }
        place()
        isolate()
        // A frame moves with its page: its place is asked again as it reports.
        if let frame = currentFrame, !frame.isMain {
            Task { [weak self] in
                guard let origin = await PageVideos.shared.origin(of: frame, in: webView), let self, self.webView === webView else { return }
                if origin != self.frameOrigin { self.frameOrigin = origin; self.place() }
            }
        }
    }

    /// The video's picture in the page's own points.
    private func pictureRect(in webView: WKWebView) -> NSRect {
        guard let video else { return .zero }
        let css = MiniPlayerLayout.pictureRect(of: video).offsetBy(dx: frameOrigin.x, dy: frameOrigin.y)
        let main = PageVideos.shared.frames(in: webView).first(where: \.isMain)?.viewport.width ?? 0
        let scale = main > 0 ? webView.bounds.width / main : webView.pageZoom * webView.magnification
        let rect = NSRect(x: css.minX * scale, y: css.minY * scale, width: css.width * scale, height: css.height * scale)
        // Only what the page has on screen can show.
        let seen = rect.intersection(webView.bounds)
        return seen.isNull || seen.width < 1 || seen.height < 1 ? rect : seen
    }

    // MARK: Where it goes

    // The card's arithmetic (MiniPlayerLayout) is done with y running down from the top of the main screen, across
    // every screen: `global` turns the Mac's screen coordinates into that, and back.

    static func global(_ rect: NSRect) -> NSRect {
        MiniPlayerLayout.flipped(rect, mainScreenHeight: NSScreen.screens.first?.frame.maxY ?? 0)
    }

    /// Each screen, and its usable part (clear of the menu bar and the Dock), as the card's arithmetic has them.
    private static var screens: [(id: UInt32?, visible: NSRect, frame: NSRect)] {
        NSScreen.screens.map { screen in
            ((screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value, global(screen.visibleFrame), global(screen.frame))
        }
    }

    /// The sides of the screen at a point (the nearest, off every screen) with no screen beyond them and no Dock along
    /// them: tucked there, the card would hang under the Dock beside its tab.
    private static func openSides(at point: NSPoint) -> Set<MiniPlayerLayout.Side> {
        let all = screens
        guard let screen = screen(at: point, among: all) else { return [] }
        return openSides(of: screen, among: all)
    }

    private static func openSides(of screen: (id: UInt32?, visible: NSRect, frame: NSRect),
                                  among all: [(id: UInt32?, visible: NSRect, frame: NSRect)]) -> Set<MiniPlayerLayout.Side> {
        var sides = MiniPlayerLayout.openSides(of: screen.frame, among: all.map(\.frame))
        if screen.visible.minX > screen.frame.minX + 1 { sides.remove(.left) }
        if screen.visible.maxX < screen.frame.maxX - 1 { sides.remove(.right) }
        return sides
    }

    /// The screen that has this point, or the one nearest it.
    private static func screen(at point: NSPoint, among all: [(id: UInt32?, visible: NSRect, frame: NSRect)])
        -> (id: UInt32?, visible: NSRect, frame: NSRect)? {
        func distance(_ frame: NSRect) -> CGFloat { hypot(frame.midX - point.x, frame.midY - point.y) }
        return all.first { $0.frame.contains(point) } ?? all.min { distance($0.frame) < distance($1.frame) }
    }

    /// Where a card this size may be held with the pointer at a point (`MiniPlayerLayout.room`), past only those of
    /// the open sides it was against as it was taken hold of (`tuckable`).
    private static func dragRoom(at point: NSPoint, size: CGSize, tuckable: Set<MiniPlayerLayout.Side>) -> MiniPlayerLayout.Room {
        let all = screens
        guard let screen = screen(at: point, among: all) else { return MiniPlayerLayout.Room(rect: movableArea(at: point)) }
        return MiniPlayerLayout.room(for: size, in: MiniPlayerLayout.movableArea(onScreen: screen.visible),
                                     open: openSides(of: screen, among: all).intersection(tuckable),
                                     shared: MiniPlayerLayout.sharedEdges(of: screen.frame, among: all.map(\.frame)))
    }

    /// The open sides of its screen a card at `frame` is against (`MiniPlayerLayout.sidesAgainst`).
    private static func sidesAgainst(_ frame: NSRect) -> Set<MiniPlayerLayout.Side> {
        let middle = NSPoint(x: frame.midX, y: frame.midY)
        return MiniPlayerLayout.sidesAgainst(frame, in: movableArea(at: middle), open: openSides(at: middle))
    }

    /// Whether the window is where you can see it: open, not put away in the Dock, and on the space you're on (the
    /// card floats on every space; a window on another one is nowhere near it).
    private static func isShowing(_ window: NSWindow?) -> Bool {
        guard let window else { return false }
        return window.isVisible && !window.isMiniaturized && window.isOnActiveSpace
    }

    /// The window's page area on screen; nil while the window isn't showing (`isShowing`): the card takes the
    /// screen's corner then.
    private var pageArea: NSRect? {
        guard let root = controller?.root, let window = root.window, Self.isShowing(window) else { return nil }
        return Self.global(window.convertToScreen(root.convert(root.cardFrame, to: nil)))
    }

    /// The whole window on screen, the sidebar too: let go over it, the card goes to the page's corner.
    private var windowArea: NSRect? {
        guard let window = controller?.window, Self.isShowing(window) else { return nil }
        return Self.global(window.frame)
    }

    /// Where the card may go on the screen that has this point, or the one nearest it.
    private static func movableArea(at point: NSPoint) -> NSRect {
        let all = screens
        func distance(_ frame: NSRect) -> CGFloat { hypot(frame.midX - point.x, frame.midY - point.y) }
        let screen = all.first { $0.frame.contains(point) } ?? all.min { distance($0.frame) < distance($1.frame) }
        return MiniPlayerLayout.movableArea(onScreen: screen?.visible ?? NSRect(x: 0, y: 0, width: 1440, height: 900))
    }

    /// Where the card may go for its place: the page's screen for its corner; the screen it was let go on for a place
    /// on the screen, else the window's.
    private func movableArea(for place: MiniPlayerLayout.Place) -> NSRect {
        if case .corner = place, let page = pageArea { return Self.movableArea(at: NSPoint(x: page.midX, y: page.midY)) }
        if let id = Self.screenID, let screen = Self.screens.first(where: { $0.id == id }) { return MiniPlayerLayout.movableArea(onScreen: screen.visible) }
        let window = windowArea ?? Self.global(NSScreen.main?.visibleFrame ?? .zero)
        return Self.movableArea(at: NSPoint(x: window.midX, y: window.midY))
    }

    /// Where it goes before it's ever moved (`MiniPlayerLayout.firstCorner`).
    private var firstPlace: MiniPlayerLayout.Place {
        .corner(MiniPlayerLayout.firstCorner(sidebarOnRight: controller?.root.sidebarOnRight == true))
    }

    /// Its place: a corner of the page whose window isn't on screen is the same corner of the screen meanwhile.
    private var currentPlace: MiniPlayerLayout.Place {
        let place = Self.place ?? firstPlace
        if case .corner(let corner) = place, pageArea == nil { return .screen(corner) }
        return place
    }

    /// Sizes the card for the video, where you left it (or where it's being dragged).
    func place() {
        guard let card, let webView, let rest = restFrame() else { return }
        var target = rest.frame
        if let side = tucked {
            // A screen put beside it meanwhile: out again, rather than showing on that one.
            if Self.openSides(at: NSPoint(x: target.midX, y: target.midY)).contains(side) {
                target = MiniPlayerLayout.tucked(target, at: side, in: rest.area)
            } else {
                tucked = nil
                card.tuckedSide = nil
            }
        }
        card.dragArea = { Self.movableArea(at: $0) }
        card.dragRoom = { Self.dragRoom(at: $0, size: $1, tuckable: $2) }
        card.sidesAgainst = { Self.sidesAgainst($0) }
        if !card.isDragging, !card.isSettling, card.globalFrame != target { card.globalFrame = target }
        card.show(card.shown(rest.picture, of: webView))
    }

    /// Where the card rests at its place, out on screen even while tucked away; the room it has there; and where the
    /// video is in its page.
    private func restFrame() -> (frame: NSRect, area: NSRect, picture: NSRect)? {
        guard let controller, let webView else { return nil }
        let place = currentPlace
        let area = movableArea(for: place)
        let picture = pictureRect(in: webView)
        let aspect = picture.height > 0 ? picture.width / picture.height : 16 / 9
        let size = Self.extent.map { MiniPlayerLayout.cardSize(aspect: aspect, extent: $0, in: area.size) }
            ?? MiniPlayerLayout.cardSize(aspect: aspect, in: controller.root.cardFrame.size)
        // Until it's first moved, at the bottom of the page away from the sidebar.
        return (MiniPlayerLayout.frame(for: place, size: size, page: pageArea ?? area, in: area), area, picture)
    }

    /// Its tab clicked, or the card brought back in: out again where it was let go, carrying on at the fingers' speed.
    private func untuck(velocity: CGVector = .zero) {
        guard let card, tucked != nil, let rest = restFrame() else { return }
        tucked = nil
        card.tuckedSide = nil
        card.settle(at: rest.frame, velocity: velocity)
    }

    /// Follows the window as it moves, resizes or goes to the Dock, and the screens as they change.
    private func watchWindow() {
        let center = NotificationCenter.default
        let moved: @Sendable (Notification) -> Void = { [weak self] _ in MainActor.assumeIsolated { self?.place() } }
        let names: [Notification.Name] = [NSWindow.didMoveNotification, NSWindow.didResizeNotification, NSWindow.didChangeScreenNotification,
                                          NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification]
        windowWatch = names.map { center.addObserver(forName: $0, object: controller?.window, queue: .main, using: moved) }
            + [center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main, using: moved)]
        // Off to another space, the window is out of sight there as in the Dock: the screen's corner meanwhile.
        spaceWatch = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification,
                                                                       object: nil, queue: .main, using: moved)
    }
    /// The space you're on changing, which takes the window out of sight or back.
    private var spaceWatch: NSObjectProtocol?

    /// Let go after a drag: it stays exactly where it was let go, kept on screen. Its place, and its screen, are kept
    /// for the next video too.
    /// `frame`: where it comes to rest from, if not where it is (a pinch let go past its smallest).
    private func dropped(_ release: MiniPlayerView.Release = .init(), from frame: NSRect? = nil) {
        guard let card else { return }
        let frame = frame ?? card.globalFrame
        let middle = NSPoint(x: frame.midX, y: frame.midY)
        let area = Self.movableArea(at: middle)
        let outcome = MiniPlayerLayout.letGo(frame, velocity: release.velocity, moved: release.moved, fromTucked: release.fromTucked,
                                             in: area, open: Self.openSides(at: middle).intersection(release.tuckable))
        debugLog("mini player let go \(outcome) after \(release.duration.map { "\(Int($0 * 1000)) ms" } ?? "-") from=\(release.fromTucked.map { "\($0)" } ?? "-") moved=\(Int(release.moved.width)),\(Int(release.moved.height)) at \(Int(release.velocity.dx)),\(Int(release.velocity.dy))/s")
        switch outcome {
        case .comesOut(let side):
            tucked = side
            untuck(velocity: release.velocity)
        case .thrown(let corner):
            // On into that corner of the screen, kept there for the next video too.
            let place = MiniPlayerLayout.Place.screen(corner)
            Self.place = place
            if let id = Self.screens.first(where: { MiniPlayerLayout.movableArea(onScreen: $0.visible) == area })?.id { Self.screenID = id }
            tucked = nil
            card.tuckedSide = nil
            card.settle(at: MiniPlayerLayout.frame(for: place, size: frame.size, page: pageArea ?? area, in: area), velocity: release.velocity)
        case .stays, .tucks:
            // Let go on the move, it carries on a little way before it stops, as far as it was found to be going.
            let landing = outcome == .stays ? MiniPlayerLayout.coasted(frame, velocity: release.velocity, duration: Tokens.Motion.state) : frame
            let (target, place) = MiniPlayerLayout.rest(landing, free: true, page: pageArea ?? area, window: windowArea, in: area)
            Self.place = place
            let resting = NSPoint(x: target.midX, y: target.midY)
            if let id = Self.screens.first(where: { $0.frame.contains(resting) })?.id { Self.screenID = id }
            // Tucked away, kept in place as if let go against that side.
            if case .tucks(let side) = outcome { tucked = side } else { tucked = nil }
            card.tuckedSide = tucked
            let shown = tucked.map { MiniPlayerLayout.tucked(target, at: $0, in: area) } ?? target
            card.settle(at: shown, velocity: release.velocity)
        }
    }

    /// Let go after resizing: its size is kept, for the next video too, and it stays where it is (or, never moved
    /// yet, in its first corner).
    private func resized() {
        guard let card else { return }
        let sized = card.resizedTo ?? card.globalFrame
        Self.extent = max(sized.width, sized.height)
        let place = currentPlace
        if case .free = place { dropped(from: sized); return }
        if Self.place == nil { Self.place = firstPlace }
        let area = movableArea(for: place)
        card.settle(at: MiniPlayerLayout.frame(for: place, size: sized.size, page: pageArea ?? area, in: area))
    }

    static func siteName(_ url: URL?) -> String {
        guard let host = url?.host(), !host.isEmpty else { return url?.absoluteString ?? "" }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    #if DEBUG
    /// The card's state for scripted checks.
    var debugState: [String: Any] {
        ["showing": isShowing, "tab": tab?.displayTitle ?? "", "frame": card.map { NSStringFromRect($0.globalFrame) } ?? "",
         "anchor": Self.place?.stored ?? "", "area": NSStringFromRect(movableArea(for: currentPlace)), "tucked": tucked.map { "\($0)" } ?? "",
         "page": pageArea.map(NSStringFromRect) ?? "",
         "panel": panel.map { ["number": $0.windowNumber, "visible": $0.isVisible, "level": $0.level.rawValue, "key": $0.isKeyWindow] as [String: Any] } ?? [:], "playing": video?.isPlaying ?? false, "time": video?.time ?? 0,
         "selected": controller?.tabManager.selectedTab?.displayTitle ?? "", "space": controller?.tabManager.currentSpaceID.uuidString ?? "",
         "follows": controller?.tabManager.allTabs.filter(follows).map(\.displayTitle) ?? [],
         // Each tab's videos as its page last told them, and whether its page is on its way out.
         "videos": controller?.tabManager.allTabs.map { tab -> [String: Any] in
             let videos = tab.webView.map { PageVideos.shared.frames(in: $0).flatMap(\.videos) } ?? []
             return ["tab": tab.displayTitle, "leaving": tab.isLeavingPage, "videos": videos.map { String(describing: $0) },
                     "inWindow": tab.webView?.window != nil, "inCard": Self.isInPageCard(tab.pageHolder),
                     "presenting": tab.webView.map { PageVideos.shared.isPresentingItself($0) } ?? false]
         } ?? [],
         "reporting": controller?.tabManager.allTabs.filter { $0.webView.map { !PageVideos.shared.frames(in: $0).isEmpty } ?? false }.map(\.displayTitle) ?? [],
         "hovered": card?.showsControls ?? false, "sound": ["volume": video?.volume ?? -1, "muted": video?.isMuted ?? false, "loops": video?.loops ?? false,
                                                            "tabMuted": tab?.isMuted ?? false, "heardAt": heardAt, "card": card?.debugBottomRow ?? [:]] as [String: Any], "webViewInCard": webView.map { $0.isDescendant(of: card ?? NSView()) } ?? false,
         "parked": parked.compactMap { $0.tab?.displayTitle }, "parkedInWindow": parked.compactMap { $0.holder.map { $0.superview === parking && $0.window != nil } }]
    }
    #endif
}

// MARK: - Minimized

/// Where a minimized video's page waits while its video plays on (MiniPlayer's `park`): in the window, so WebKit
/// counts the page as on screen, but a single point at the back of it, clipped and transparent, so nothing of it
/// shows; it never takes the pointer, and VoiceOver passes over it. The page keeps its size, so it never reflows.
final class MiniPlayerParking: NSView {
    override init(frame: NSRect) {
        super.init(frame: NSRect(x: 0, y: 0, width: 1, height: 1))
        wantsLayer = true
        clipsToBounds = true
        layer?.masksToBounds = true
        alphaValue = 0
        autoresizingMask = []
        autoresizesSubviews = false
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func isAccessibilityElement() -> Bool { false }
    override func accessibilityChildren() -> [Any]? { [] }

    func park(_ holder: PageHolder) {
        holder.autoresizingMask = []
        holder.move(into: self, at: NSRect(origin: .zero, size: holder.frameSize(keepingItsPointsIn: self)))
    }

    /// Out of the window, unless something else has already taken it (its tab's page card).
    func release(_ holder: PageHolder) {
        guard holder.superview === self else { return }
        holder.removeFromSuperview()
        holder.autoresizingMask = [.width, .height]
    }
}

// MARK: - The card

/// The card the video plays in: rounded, the page inside scaled so its video fills it, in a floating panel of its own
/// (`MiniPlayerPanel`) whose shadow is the window's. Pointing at it dims the picture and brings its controls; it drags
/// anywhere on screen, its panel with it. Where it is (`globalFrame`) runs down from the top of the main screen.
final class MiniPlayerView: NSView {
    /// Rounds the page inside: an AppKit view only clips what's in it (the page's layers included) with
    /// `clipsToBounds` on, whatever its layer says.
    private let clip = NSView()
    /// Holds the page at its own size; its bounds are the part of the page that shows, so the page is scaled into the
    /// card without being laid out again.
    private let host = MiniPlayerPage()
    private let edge = MiniPlayerShape()
    private let controls = MiniPlayerControls()
    /// Under the controls: an even dim over the picture, deeper at the top and bottom where the words and the time
    /// sit, so white reads on any video, words in it included.
    private let scrim = MiniPlayerScrim()
    private let backButton = MiniPlayerSiteButton()
    private let minimizeButton = MiniPlayerView.overlayButton("minus", side: MiniPlayerView.topSide, glyph: MiniPlayerView.topGlyph,
        tip: String(localized: "Minimize", comment: "Tooltip of the mini player's button that hides it; the video keeps playing in its tab."))
    private let closeButton = MiniPlayerView.overlayButton("xmark", side: MiniPlayerView.topSide, glyph: MiniPlayerView.topGlyph,
        tip: String(localized: "Close", comment: "Tooltip of the mini player's close button: stops the video and closes the player."))
    private let rewindButton = MiniPlayerView.overlayButton("gobackward.15", side: MiniPlayerView.centerSide, glyph: MiniPlayerView.skipGlyph,
        tip: String(localized: "Back 15 Seconds", comment: "Tooltip of the mini player's button that skips the video back 15 seconds."))
    private let playButton = MiniPlayerView.overlayButton("pause.fill", side: MiniPlayerView.centerSide, glyph: MiniPlayerView.playGlyph,
        tip: String(localized: "Pause", comment: "Tooltip of the mini player's play button while the video plays."))
    private let forwardButton = MiniPlayerView.overlayButton("goforward.15", side: MiniPlayerView.centerSide, glyph: MiniPlayerView.skipGlyph,
        tip: String(localized: "Forward 15 Seconds", comment: "Tooltip of the mini player's button that skips the video ahead 15 seconds."))
    private let progress = MiniPlayerProgress()
    private let volume = MiniPlayerVolume()
    private let repeatButton = MiniPlayerView.overlayButton("repeat", side: MiniPlayerView.topSide, glyph: MiniPlayerView.topGlyph,
        tip: MiniPlayerView.repeatName)
    private weak var holder: PageHolder?

    var onBack: (() -> Void)?
    var onClose: (() -> Void)?
    var onMinimize: (() -> Void)?
    var onToggle: (() -> Void)?
    var onSeek: ((Double) -> Void)?
    var onSeekTo: ((Double) -> Void)?
    /// The speaker: the sound off, or back on.
    var onMute: (() -> Void)?
    /// The volume, 0 to 1: as its line is dragged (`done` false), and as it's let go or stepped (true).
    var onVolume: ((_ level: Double, _ done: Bool) -> Void)?
    /// Repeat turned on or off.
    var onRepeat: ((Bool) -> Void)?
    /// Let go after a drag or a swipe.
    var onMoved: ((Release) -> Void)?
    /// How a drag or a swipe let go: how fast (points a second, y running down; still, for the pointer), how far it
    /// moved, and whether it was tucked away as it began.
    struct Release {
        var velocity: CGVector = .zero
        var moved: CGSize = .zero
        var fromTucked: MiniPlayerLayout.Side?
        /// The sides it was against as it was taken hold of: the only ones it may tuck away past.
        var tuckable: Set<MiniPlayerLayout.Side> = []
        /// How long two fingers had it, from touching it to lifting (for the log).
        var duration: TimeInterval?
    }
    /// Resized by an edge or a corner: as it goes, and once let go.
    var onResize: (() -> Void)?
    var onResized: (() -> Void)?
    /// The pointer came onto the card, or pressed on it.
    var onPointer: (() -> Void)?
    /// Its right-click menu (VoiceOver's Show Menu too).
    var onMenu: (() -> NSMenu?)?
    /// Playing, as its play button shows.
    private(set) var isPlaying = true
    /// Where it may be dragged, for the pointer at a point: the room on that point's screen.
    var dragArea: (NSPoint) -> NSRect = { _ in .infinite }
    /// Where a card this size may be held, for the pointer at a point (`MiniPlayerLayout.room`).
    var dragRoom: (NSPoint, CGSize, Set<MiniPlayerLayout.Side>) -> MiniPlayerLayout.Room = { _, _, _ in MiniPlayerLayout.Room(rect: .infinite) }
    /// The open sides of its screen a card at a frame is against: the ones a hold taken there may send it past.
    var sidesAgainst: (NSRect) -> Set<MiniPlayerLayout.Side> = { _ in [] }
    /// Those, as this hold began.
    private var tuckable: Set<MiniPlayerLayout.Side> = []
    /// Tucked away past that side of the screen: only its tab shows, an arrow on it pointing back in. Clicked, or
    /// pulled back out, it comes back.
    var tuckedSide: MiniPlayerLayout.Side? {
        didSet {
            guard tuckedSide != oldValue else { return }
            if let tuckedSide { tuckTab.side = tuckedSide }
            tuckTab.isHovered = false
            if tuckedSide != nil { setControls(false, animated: true) }
            showControls(animated: true)
            // The tab comes as the card slides off, there as it lands; it goes at once as the card is taken back out.
            tuckTab.show(tuckedSide != nil)
            toolTip = tuckedSide == nil ? nil : MiniPlayerTuckTab.label
            window?.invalidateCursorRects(for: self)
            needsLayout = true
        }
    }
    var onUntuck: (() -> Void)?
    private let tuckTab = MiniPlayerTuckTab()
    /// The first click of a double-click brought it back: the second isn't one to go to the tab.
    private var untuckedByClick = false

    /// Where the card is on screen, y running down from the top of the main screen (`MiniPlayer.global`): its panel's
    /// frame. Set, the panel moves.
    var globalFrame: NSRect {
        get { window.map { MiniPlayer.global($0.frame) } ?? frame }
        set {
            guard let window else { frame = newValue; return }
            let target = MiniPlayer.global(newValue)
            // Drawn there at once only once it's on screen: a panel not shown yet is drawn as it comes forward, and
            // drawing it here too held the main thread as the mini player started.
            if window.frame != target { window.setFrame(target, display: window.isVisible) }
        }
    }
    var siteName = "" {
        didSet {
            guard siteName != oldValue else { return }
            backButton.title = siteName
            setAccessibilityLabel(String(localized: "Video from \(siteName)", comment: "VoiceOver's name for the mini player. The site is a domain, like youtube.com."))
            needsLayout = true
        }
    }

    /// The buttons along the top: 28pt circles (the site's name a pill as tall), one 13pt glyph size for all three.
    static let topSide: CGFloat = 28
    static let topGlyph: CGFloat = 13
    /// The three in the middle: 44pt circles, the skips' glyphs a step under play and pause, so the filled one doesn't
    /// outweigh the outlined two.
    static let centerSide: CGFloat = 44
    static let skipGlyph: CGFloat = 22
    static let playGlyph: CGFloat = 26
    /// The room around the controls, the same at every edge: the top row's circles, and the time line, this far in.
    static let controlsInset: CGFloat = Tokens.Space.x2
    /// The controls go this long after the pointer stops moving over the video.
    private static let idleHide: TimeInterval = 2.5
    /// The volume stays open this long after the pointer leaves it, so a pointer slipping off it a moment doesn't
    /// close it under you.
    static let volumeLinger: TimeInterval = 0.4
    /// How far the keyboard's arrows turn the volume up or down.
    static let volumeStep: Double = 0.1
    static let repeatName = String(localized: "Repeat", comment: "Tooltip of the mini player's button that plays the video over again each time it ends, and the item in its right-click menu.")

    /// A white glyph on the picture, a step bolder than the window's own, on a soft shadow so it reads on white too.
    static func overlayButton(_ symbol: String, side: CGFloat, glyph: CGFloat, tip: String) -> IconButton {
        let button = IconButton(symbol: symbol, size: side, symbolSize: glyph, toolTip: tip)
        button.isOverMedia = true
        setGlyph(symbol, size: glyph, on: button)
        return button
    }

    /// The button's glyph, its ink in the middle of its circle.
    private static func setGlyph(_ symbol: String, size: CGFloat, on button: IconButton) {
        let image = overlayGlyph(symbol, size: size)
        button.glyph = image
        button.glyphInk = Tokens.Symbol.inkOffset(of: image, key: "overlay \(symbol) \(size)")
    }

    static func overlayGlyph(_ symbol: String, size: CGFloat) -> NSImage {
        NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: size, weight: .semibold)) ?? NSImage()
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        autoresizingMask = [.width, .height]
        clip.wantsLayer = true
        clip.clipsToBounds = true
        clip.layer?.masksToBounds = true
        clip.layer?.cornerCurve = .continuous
        clip.layer?.backgroundColor = .black
        addSubview(clip)
        // The page keeps its size whatever its holder's mask says: the page card it left sets that mask as the cards
        // change, after the page is here, and the card's own resizes would otherwise reflow the page by as much.
        host.autoresizesSubviews = false
        clip.addSubview(host)
        tuckTab.onPress = { [weak self] in self?.onUntuck?() }
        clip.addSubview(tuckTab)

        // The controls draw as they would at night: white glyphs and washes over the picture.
        controls.appearance = NSAppearance(named: .darkAqua)
        controls.wantsLayer = true
        // The dim takes the card's shape too.
        controls.clipsToBounds = true
        controls.layer?.masksToBounds = true
        controls.layer?.cornerCurve = .continuous
        controls.alphaValue = 0
        controls.addSubview(scrim)
        for view in [backButton, minimizeButton, closeButton, rewindButton, playButton, forwardButton, progress, repeatButton, volume] as [NSView] {
            controls.addSubview(view)
        }
        addSubview(controls)
        showControls(animated: false)

        edge.layer?.borderWidth = Tokens.Metric.hairline
        addSubview(edge)

        backButton.onClick = { [weak self] _ in self?.onBack?() }
        minimizeButton.onClick = { [weak self] _ in self?.onMinimize?() }
        closeButton.onClick = { [weak self] _ in self?.onClose?() }
        rewindButton.onClick = { [weak self] _ in self?.onSeek?(-15) }
        forwardButton.onClick = { [weak self] _ in self?.onSeek?(15) }
        playButton.onClick = { [weak self] _ in self?.onToggle?() }
        progress.onSeek = { [weak self] fraction in self?.onSeekTo?(fraction) }
        // Holding the bar keeps the controls up.
        progress.onScrub = { [weak self] _ in self?.keepControls() }
        progress.onStep = { [weak self] by in self?.onSeek?(by) }
        volume.speaker.onClick = { [weak self] _ in self?.onMute?() }
        volume.line.onScrub = { [weak self] level in
            guard let self else { return }
            self.keepControls()
            self.volume.show(level: level, silent: level <= 0)
            self.onVolume?(level, false)
        }
        volume.line.onSeek = { [weak self] level in
            guard let self else { return }
            self.volume.show(level: level, silent: level <= 0)
            self.onVolume?(level, true)
            // Let go off it: it closes as it would have.
            if let window = self.window, let superview = self.superview {
                self.followVolume(at: self.convert(superview.convert(window.mouseLocationOutsideOfEventStream, from: nil), from: superview))
            }
        }
        volume.line.onStep = { [weak self] by in self?.stepVolume(by) }
        repeatButton.onClick = { [weak self] _ in self?.toggleRepeat() }
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        refreshColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    nonisolated override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    // MARK: The page inside

    /// Takes the page in, in its holder, at the size it had in the page card.
    func adopt(_ holder: PageHolder) {
        self.holder = holder
        holder.autoresizingMask = []
        holder.move(into: host, at: NSRect(origin: .zero, size: holder.frameSize(keepingItsPointsIn: host)))
        perfMark("miniplayer adopt")
    }

    /// A part of the page, in the web view's own points, as it lies in what the card shows: the same, unless the Web
    /// Inspector is docked to the page's left. When the page isn't in the card (WebKit has it in full screen for a
    /// moment while the window resizes), as given.
    func shown(_ rect: NSRect, of webView: WKWebView) -> NSRect {
        webView.isDescendant(of: host) ? host.convert(rect, from: webView) : rect
    }

    /// Lets the page go, unless something else has already taken it (its tab shown in another window), and says
    /// which it let go of.
    ///
    /// `staysInPlace`: it's still in the card's window until whoever takes it moves it on (`PageCardView.hostVideo`), so it
    /// never leaves the screen for WebKit.
    @discardableResult
    func release(staysInPlace: Bool = false) -> PageHolder? {
        guard let holder, holder.superview === host else { return nil }
        perfMark("miniplayer release")
        if !staysInPlace { holder.removeFromSuperview() }
        holder.autoresizingMask = [.width, .height]
        self.holder = nil
        return holder
    }

    /// The part of the page it shows (the video's, in the web view's points), filling the card at whatever size it
    /// is: worked out again at every layout, so a card resized on its way somewhere (a pinch let go past its largest,
    /// a glide into a corner at a new size) never shows the page around the video for a frame.
    private var showing: CGRect = .zero

    func show(_ picture: CGRect) {
        guard picture != showing else { return }
        showing = picture
        needsLayout = true
    }

    override func layout() {
        super.layout()
        Tokens.Motion.withoutAnimation {
            let radius = Tokens.Radius.panel
            clip.frame = bounds
            clip.layer?.cornerRadius = radius
            host.frame = clip.bounds
            host.bounds = MiniPlayerLayout.placement(showing: showing, in: bounds.size).visible(in: bounds.size)
            let tab = MiniPlayerLayout.tuckedShowing
            tuckTab.frame = NSRect(x: tuckTab.side == .right ? 0 : bounds.width - tab, y: 0, width: tab, height: bounds.height)
            edge.frame = bounds
            edge.radius = radius
            controls.layer?.cornerRadius = radius
            layoutControls()
        }
        // The panel's shadow takes the card's rounded shape at its new size.
        window?.invalidateShadow()
    }

    private func layoutControls() {
        controls.frame = bounds
        scrim.frame = bounds
        let pad = Self.controlsInset, top = Self.topSide
        // The top row: the site's pill from the left edge, minimize and close from the right, all the same height and
        // the same distance in, so the arrow and the close sit as far from their corners.
        closeButton.frame = NSRect(x: bounds.width - pad - top, y: pad, width: top, height: top)
        minimizeButton.frame = NSRect(x: closeButton.frame.minX - Tokens.Space.x1 - top, y: pad, width: top, height: top)
        let room = max(top, minimizeButton.frame.minX - Tokens.Space.x2 - pad)
        backButton.frame = NSRect(x: pad, y: pad, width: min(backButton.fittingWidth, room), height: top)
        layoutBottomRow()
        // The three in the middle, on the card's own middle, the same distance apart, as a player's controls sit.
        let side = Self.centerSide
        let middle = NSPoint(x: bounds.midX, y: round(bounds.midY))
        let gap = round(min(max(bounds.width * 0.18, side + Tokens.Space.x2), 76))
        for (button, dx) in [(rewindButton, -gap), (playButton, 0), (forwardButton, gap)] {
            button.frame = NSRect(x: round(middle.x + dx - side / 2), y: round(middle.y - side / 2), width: side, height: side)
        }
    }

    /// The bottom row, as the top row: Repeat in the left corner, the speaker in the right, as far in, and the time
    /// line between them along their middle. The volume rises out of the speaker as it opens, as tall as it has room
    /// for under the top row (`MiniPlayerVolume`); its view is that tall already, the speaker at its foot.
    private func layoutBottomRow() {
        let pad = Self.controlsInset, side = Self.topSide
        let y = bounds.height - pad - side
        repeatButton.frame = NSRect(x: pad, y: y, width: side, height: side)
        let room = y + side - (pad + side + Tokens.Space.x2)
        let height = max(side, min(MiniPlayerVolume.openHeight, room))
        volume.frame = NSRect(x: bounds.width - pad - side, y: y + side - height, width: side, height: height)
        let start = repeatButton.frame.maxX + Tokens.Space.x1, end = volume.frame.minX - Tokens.Space.x1
        progress.frame = NSRect(x: start, y: round(y + side / 2 - MiniPlayerProgress.height / 2), width: max(0, end - start), height: MiniPlayerProgress.height)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshColors()
    }

    private func refreshColors() {
        Tokens.Motion.withoutAnimation {
            edge.layer?.borderColor = cgColor(Tokens.Color.panelEdge)
        }
    }

    // MARK: State

    /// The video's state: play or pause, its time, and whether it can be skipped through at all (not a live stream).
    func update(_ video: PageVideo) {
        let playing = video.isPlaying
        let changed = playing != isPlaying
        isPlaying = playing
        if changed, !isGoing { showControls(animated: true) }
        let symbol = playing ? "pause.fill" : "play.fill"
        if playButton.symbol != symbol {
            let tip = playing ? String(localized: "Pause", comment: "Tooltip of the mini player's play button while the video plays.")
                : String(localized: "Play", comment: "Tooltip of the mini player's play button while the video is paused.")
            playButton.symbol = symbol
            Self.setGlyph(symbol, size: Self.playGlyph, on: playButton)
            playButton.toolTip = tip
        }
        let seekable = video.duration != nil
        rewindButton.isHidden = !seekable
        forwardButton.isHidden = !seekable
        progress.isHidden = !seekable
        // A live stream has no end to start over from.
        repeatButton.isHidden = !seekable
        if !repeatButton.isPressed { repeatButton.isSelected = video.loops }
        if let duration = video.duration, duration > 0 { progress.setFraction(video.time / duration) }
        videoSound = (video.volume, video.isMuted)
        refreshSound()
    }

    /// The tab is muted (its speaker in the sidebar, or the card's own): the card's speaker shows no sound.
    var soundMuted = false {
        didSet { if soundMuted != oldValue { refreshSound() } }
    }
    /// The video's own volume, and whether it's muted or turned all the way down.
    private var videoSound: (volume: Double, muted: Bool) = (1, false)

    /// Nothing heard: the tab or the video muted, or the video turned all the way down.
    var isSilent: Bool { volume.isSilent }

    private func refreshSound() {
        // Held, its line stays where the pointer has it.
        guard !volume.line.isScrubbing else { return }
        volume.show(level: videoSound.volume, silent: soundMuted || videoSound.muted)
    }

    /// Repeat on or off: shown at once, the page told.
    private func toggleRepeat() {
        repeatButton.isSelected.toggle()
        onRepeat?(repeatButton.isSelected)
    }

    /// The volume a step up or down (the keyboard's arrows, VoiceOver's increment): it opens to show where it is.
    private func stepVolume(_ by: Double) {
        let level = min(max(volume.level + by, 0), 1)
        keepControls()
        setVolumeOpen(true)
        volume.show(level: level, silent: level <= 0)
        onVolume?(level, true)
    }

    // MARK: The volume

    private var volumeClose: DispatchWorkItem?
    /// The volume open or closed: the pill rising out of the speaker, its line showing.
    func setVolumeOpen(_ open: Bool, animated: Bool = true) {
        volumeClose?.cancel()
        volumeClose = nil
        volume.setOpen(open, animated: animated)
    }
    var isVolumeOpen: Bool { volume.isOpen }
    /// Its volume line is held.
    var isAdjustingVolume: Bool { volume.line.isScrubbing }

    /// The pointer on the speaker opens the volume; off it a moment, it closes again, unless its line is held.
    private func followVolume(at local: NSPoint) {
        guard showsControls, tuckedSide == nil, !isGoing else { return }
        if volume.shownRect.offsetBy(dx: volume.frame.minX, dy: volume.frame.minY).insetBy(dx: -Tokens.Space.x1, dy: -Tokens.Space.x1).contains(local) {
            setVolumeOpen(true)
        } else if volume.isOpen, volumeClose == nil, !volume.line.isScrubbing {
            let close = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.volumeClose = nil
                if !self.volume.line.isScrubbing { self.setVolumeOpen(false) }
            }
            volumeClose = close
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.volumeLinger * Tokens.Motion.debugSlowdown, execute: close)
        }
    }

    // MARK: Showing up and going

    /// Shows up in its corner (`corner`, 0 to 1 from its top left), as a panel does from what opened it: the video is
    /// simply there, nothing travels across the screen. With Reduce Motion it only crossfades in place.
    func appear(corner: CGPoint) {
        layoutSubtreeIfNeeded()
        Tokens.Motion.present(self, from: .point(corner), entering: true)
    }

    /// Fades as it goes, then lets the page go: to `handOff` when given (a minimized video's page, to be kept in the
    /// window), unless something else took it meanwhile.
    func disappear(handOff: ((PageHolder) -> Void)? = nil) {
        stopGliding()
        giveKeyboardBack()
        isGoing = true
        setControls(false, animated: false)
        Tokens.Motion.present(self, from: .point(CGPoint(x: 0.5, y: 0.5)), entering: false) { [weak self] in
            guard let self else { return }
            if let handOff, let holder, holder.superview === host {
                self.holder = nil
                handOff(holder)
            } else {
                release()
            }
            dismiss()
        }
    }

    /// Nothing of its own over the video: no controls, nor the play button of a paused one, nor any on their way.
    var showsOnlyVideo: Bool {
        (controls.layer?.presentation()?.opacity ?? Float(controls.alphaValue)) < 0.01 && controls.alphaValue < 0.01
    }

    /// Holds still on `picture` (what it showed), over all of it, so it can let its page go and still fade.
    @discardableResult
    func still(_ picture: NSImage) -> NSView {
        let still = NSView(frame: bounds)
        still.wantsLayer = true
        still.layer?.contents = picture
        still.layer?.contentsGravity = .resize
        still.autoresizingMask = [.width, .height]
        addSubview(still)
        return still
    }

    /// Out of sight at once, its panel with it.
    func dismiss() {
        let panel = window
        removeFromSuperview()
        panel?.orderOut(nil)
    }
    private var isGoing = false

    // MARK: Pointer

    /// Only the controls take clicks; everywhere else the card is one thing to drag, click or double-click. The page
    /// inside never gets the pointer, so it can't be clicked or scrolled from here.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isGoing, !isHidden, frame.contains(point) else { return nil }
        if tuckedSide != nil { return self }
        let local = convert(point, from: superview)
        // A button wins over the edge it sits near, so a press on close or the site's corner is never a resize; the
        // edges resize everywhere else, the time line's bottom included, which the time line has the rest of.
        if let hit = controlHit(at: local), hit is InteractiveView { return hit }
        if !MiniPlayerLayout.edges(at: local, in: bounds.size).isEmpty { return self }
        return controlHit(at: local) ?? self
    }

    /// The control under a point in the card's own terms, while the controls show.
    private func controlHit(at local: NSPoint) -> NSView? {
        guard showsControls, let hit = controls.hitTest(local), hit is InteractiveView || hit is MiniPlayerProgress, !hit.isHidden else { return nil }
        return hit
    }

    private var tracking: NSTrackingArea?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        // Over another app too: it floats there.
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        onPointer?()
        keepControls()
        tuckTab.isHovered = tuckedSide != nil
        takeKeyboard()
    }
    override func mouseMoved(with event: NSEvent) {
        keepControls()
        let local = convert(event.locationInWindow, from: nil)
        showResizeCursor(at: local)
        followVolume(at: local)
    }
    override func mouseExited(with event: NSEvent) {
        tuckTab.isHovered = false
        if !isDragging { NSCursor.arrow.set() }
        guard !isDragging, !progress.isScrubbing, !volume.line.isScrubbing else { return }
        giveKeyboardBack()
        hideTimer?.invalidate()
        setControls(false, animated: true)
    }
    // MARK: Keyboard

    /// Where the keyboard goes back to as the pointer leaves, having come to the card only because the pointer did:
    /// Kavoom's window it was in, or the app in front if that wasn't Kavoom.
    private var keyboardFrom: (window: NSWindow?, app: NSRunningApplication?)?

    /// Pointed at, it takes the keyboard (and a trackpad's gestures) at once, as a click does, never bringing Kavoom in
    /// front of the app you're in.
    private func takeKeyboard() {
        guard let window, !window.isKeyWindow, !isGoing else { return }
        let front = NSWorkspace.shared.frontmostApplication
        keyboardFrom = (NSApp.isActive ? NSApp.keyWindow : nil, NSApp.isActive || front == .current ? nil : front)
        window.makeKey()
        window.makeFirstResponder(self)
    }

    /// The pointer gone, the keyboard goes back where it was, unless the card was clicked meanwhile.
    private func giveKeyboardBack() {
        guard let from = keyboardFrom else { return }
        keyboardFrom = nil
        guard window?.isKeyWindow == true else { return }
        if let app = from.app {
            app.activate(options: [])
        } else if let back = from.window, back.isVisible {
            back.makeKey()
        }
    }

    /// Clicked, it takes the keyboard, as a player window does: Space plays or pauses, the arrows up and down turn it
    /// up and down, M mutes it, Esc and ⌘W close it. The page you were on gets it back when you click there, or as
    /// the card goes.
    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        let plain = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function]).isEmpty
        if plain, event.keyCode == 49 { onToggle?(); return }
        if plain, event.keyCode == 53 { onClose?(); return }
        // The arrows up and down turn it up and down, M mutes it, as a player's keys do.
        if plain, event.keyCode == 126 || event.keyCode == 125 { stepVolume(event.keyCode == 126 ? Self.volumeStep : -Self.volumeStep); return }
        if plain, event.charactersIgnoringModifiers?.lowercased() == "m" { onMute?(); return }
        super.keyDown(with: event)
    }

    /// ⌘W in its own panel, which the menu bar may not reach while another app is in front.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
        if window?.firstResponder === self, flags == .command, event.charactersIgnoringModifiers == "w" { onClose?(); return true }
        return super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_ sender: Any?) { onClose?() }

    override func menu(for event: NSEvent) -> NSMenu? { onMenu?() }

    override func accessibilityPerformShowMenu() -> Bool {
        guard let menu = onMenu?() else { return false }
        menu.popUp(positioning: nil, at: NSPoint(x: bounds.midX, y: bounds.midY), in: self)
        return true
    }

    /// ⌘W (File › Close Tab) closes the card while it has the keyboard, not the tab under it.
    @objc func closeTab(_ sender: Any?) { onClose?() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private(set) var showsControls = false
    private var hideTimer: Timer?

    /// Up, and up for a while longer: the pointer is on the card.
    private func keepControls() {
        guard tuckedSide == nil else { return }
        setControls(true, animated: true)
        hideTimer?.invalidate()
        hideTimer = Timer.scheduledTimer(withTimeInterval: Self.idleHide, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.isDragging, !self.progress.isScrubbing, !self.volume.line.isScrubbing else { return }
                // Over a button, they stay.
                if let window = self.window, let hit = self.hitTest(self.superview?.convert(window.mouseLocationOutsideOfEventStream, from: nil) ?? .zero),
                   hit !== self { return }
                self.setControls(false, animated: true)
            }
        }
    }

    /// The controls come and go in a quick fade: they sit over a moving picture, so a cut would flash.
    func setControls(_ on: Bool, animated: Bool) {
        guard on != showsControls else { return }
        showsControls = on
        showControls(animated: animated)
        if !on {
            [backButton, minimizeButton, closeButton, rewindButton, playButton, forwardButton, repeatButton, volume.speaker].forEach { $0.isHovered = false }
            // Going with them: it's closed the next time they come.
            setVolumeOpen(false, animated: animated)
        }
    }

    /// When paused, the play button stays visible without hover; other controls show only on hover.
    private func showControls(animated: Bool) {
        let all: CGFloat = showsControls ? 1 : 0
        let play: CGFloat = (showsControls || !isPlaying) && tuckedSide == nil ? 1 : 0
        let rest: [NSView] = [scrim, backButton, minimizeButton, closeButton, rewindButton, forwardButton, progress, repeatButton, volume]
        let apply = {
            self.controls.animator().alphaValue = play
            rest.forEach { $0.animator().alphaValue = all }
        }
        if animated {
            Tokens.Motion.animate(Tokens.Motion.feedback) { apply() }
        } else {
            Tokens.Motion.withoutAnimation {
                self.controls.alphaValue = play
                rest.forEach { $0.alphaValue = all }
            }
        }
    }

    // MARK: Dragging

    /// Moved or resized by the pointer, right now.
    private(set) var isDragging = false
    private var pressPoint: NSPoint?
    private var pressFrame: NSRect = .zero
    /// The edges a press took hold of, to resize the card by; none to move it.
    private var resizing: MiniPlayerLayout.Edges = []

    override func mouseDown(with event: NSEvent) {
        stopGliding()
        let edges = tuckedSide == nil ? MiniPlayerLayout.edges(at: convert(event.locationInWindow, from: nil), in: bounds.size) : []
        let afterUntuck = untuckedByClick
        untuckedByClick = false
        // Twice on the card: back to its tab, as Arc's does.
        if event.clickCount == 2, edges.isEmpty, tuckedSide == nil, !afterUntuck { pressPoint = nil; onBack?(); return }
        onPointer?()
        pressPoint = Self.pointer
        pressFrame = globalFrame
        resizing = edges
        tuckedAtPress = tuckedSide
        tuckable = sidesAgainst(pressFrame)
    }
    private var tuckedAtPress: MiniPlayerLayout.Side?

    override func mouseDragged(with event: NSEvent) {
        guard let start = pressPoint else { return }
        // On screen, not in the panel, which moves under the pointer.
        let point = Self.pointer
        let dx = point.x - start.x, dy = point.y - start.y
        if !isDragging {
            // An edge takes hold at once; the card itself after a few points, so a click stays a click.
            guard !resizing.isEmpty || hypot(dx, dy) > 4 else { return }
            isDragging = true
            // Pulled back out: where it's let go decides whether it tucks away again.
            tuckedSide = nil
        }
        if resizing.isEmpty {
            moveTo(NSPoint(x: pressFrame.minX + dx, y: pressFrame.minY + dy))
        } else {
            resize(by: CGSize(width: dx, height: dy))
        }
    }

    /// Its held edges follow the pointer, the video's shape kept.
    private func resize(by delta: CGSize) {
        let target = MiniPlayerLayout.resized(pressFrame, from: resizing, by: delta, in: dragArea(NSPoint(x: pressFrame.midX, y: pressFrame.midY)))
        guard target != globalFrame else { return }
        globalFrame = target
        onResize?()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        window?.invalidateCursorRects(for: self)
    }

    /// The resize arrows along its edges and at its corners, as a window's.
    override func resetCursorRects() {
        super.resetCursorRects()
        let w = bounds.width, h = bounds.height, g = MiniPlayerLayout.grip, c = MiniPlayerLayout.cornerGrip
        guard tuckedSide == nil, w > c * 2, h > c * 2 else { return }
        let zones: [(NSRect, NSCursor.FrameResizePosition)] = [
            (NSRect(x: c, y: 0, width: w - c * 2, height: g), .top),
            (NSRect(x: c, y: h - g, width: w - c * 2, height: g), .bottom),
            (NSRect(x: 0, y: c, width: g, height: h - c * 2), .left),
            (NSRect(x: w - g, y: c, width: g, height: h - c * 2), .right),
            (NSRect(x: 0, y: 0, width: c, height: c), .topLeft),
            (NSRect(x: w - c, y: 0, width: c, height: c), .topRight),
            (NSRect(x: 0, y: h - c, width: c, height: c), .bottomLeft),
            (NSRect(x: w - c, y: h - c, width: c, height: c), .bottomRight),
        ]
        for (rect, position) in zones { addCursorRect(rect, cursor: .frameResize(position: position, directions: .all)) }
    }

    /// The resize arrows as the pointer nears an edge or a corner. Cursor rectangles only work in the key window and
    /// the card's panel almost never is, so the pointer's moves set them, as they do for any window behind others.
    private func showResizeCursor(at point: NSPoint) {
        guard !isDragging else { return }
        // Over a button the pointer is a pointer: the button takes the press, not the edge.
        let edges: MiniPlayerLayout.Edges = tuckedSide != nil || controlHit(at: point) is InteractiveView ? [] : MiniPlayerLayout.edges(at: point, in: bounds.size)
        let position: NSCursor.FrameResizePosition? = switch edges {
        case [.top, .left]: .topLeft
        case [.top, .right]: .topRight
        case [.bottom, .left]: .bottomLeft
        case [.bottom, .right]: .bottomRight
        case [.top]: .top
        case [.bottom]: .bottom
        case [.left]: .left
        case [.right]: .right
        default: nil
        }
        (position.map { NSCursor.frameResize(position: $0, directions: .all) } ?? .arrow).set()
    }

    // MARK: Gliding

    /// Glides to where it comes to rest, its panel moved a frame at a time (a panel isn't a layer the render server can
    /// move), so taking hold of it again takes it from where it is on screen. Let go on the move (`velocity`, points a
    /// second), it leaves at that speed and eases to a stop (`MiniPlayerLayout.carried`), within `large`; otherwise
    /// it goes on `curve`. At once with Reduce Motion. The page inside keeps the card's size on the way, so nothing
    /// jumps.
    func settle(at target: NSRect, velocity: CGVector = .zero, curve: Tokens.Motion.Curve = Tokens.Motion.snappy) {
        stopGliding()
        guard target != globalFrame else { return }
        // Off every screen its display stops ticking: it's simply put there.
        guard let window, window.screen != nil, !Tokens.Motion.reduceMotion else {
            globalFrame = target
            onResize?()
            return
        }
        let duration = velocity == .zero ? curve.duration
            : MiniPlayerLayout.carryDuration(from: globalFrame, to: target, velocity: velocity, shortest: Tokens.Motion.state, longest: Tokens.Motion.large)
        let start = CACurrentMediaTime()
        gliding = Glide(from: globalFrame, to: target, velocity: velocity, duration: duration, timing: velocity == .zero ? curve.timing : nil, start: start)
        let link = displayLink(target: self, selector: #selector(glideStep(_:)))
        link.add(to: .main, forMode: .common)
        glideLink = link
        // Should its display stop ticking on the way (the panel carried off every screen), it lands all the same.
        DispatchQueue.main.asyncAfter(deadline: .now() + duration * Tokens.Motion.debugSlowdown + 0.25) { [weak self] in
            guard let self, let glide = self.gliding, glide.start == start else { return }
            debugLog("mini player glide landed late, \(glide.frames) frames shown")
            self.globalFrame = glide.to
            self.stopGliding()
            self.onResize?()
        }
    }
    var isSettling: Bool { gliding != nil }
    private var settlingTo: NSRect? { gliding?.to }

    private struct Glide {
        var from: NSRect
        var to: NSRect
        var velocity: CGVector
        var duration: TimeInterval
        /// Its ease when it wasn't let go on the move; nil, it carries on from the fingers' speed.
        var timing: CAMediaTimingFunction?
        var start: CFTimeInterval
        /// For the log: frames shown, the longest step between two, and how fast the first went.
        var frames = 0
        var shown: NSRect?
        var longestStep: CGFloat = 0
        var firstSpeed: CGFloat = 0

        /// Where it is `t` seconds in, and whether it's there.
        func frame(at t: TimeInterval) -> (NSRect, Bool) {
            let done = t >= duration
            guard !done else { return (to, true) }
            guard let timing else {
                func axis(_ a: CGFloat, _ b: CGFloat, _ v: CGFloat) -> CGFloat { MiniPlayerLayout.carried(from: a, to: b, velocity: v, duration: duration, at: t) }
                return (NSRect(x: axis(from.minX, to.minX, velocity.dx), y: axis(from.minY, to.minY, velocity.dy),
                               width: axis(from.width, to.width, 0), height: axis(from.height, to.height, 0)), false)
            }
            let p = CGFloat(MiniPlayerLayout.eased(t / max(duration, 0.001), timing))
            return (done ? to : NSRect(x: from.minX + (to.minX - from.minX) * p, y: from.minY + (to.minY - from.minY) * p,
                                       width: from.width + (to.width - from.width) * p, height: from.height + (to.height - from.height) * p), done)
        }
    }
    private var gliding: Glide?
    private var glideLink: CADisplayLink?

    @objc private func glideStep(_ link: CADisplayLink) {
        guard var glide = gliding else { stopGliding(); return }
        let (frame, done) = glide.frame(at: (link.targetTimestamp - glide.start) / Tokens.Motion.debugSlowdown)
        globalFrame = pixelAligned(frame)
        let step = hypot(frame.minX - (glide.shown ?? glide.from).minX, frame.minY - (glide.shown ?? glide.from).minY)
        if glide.frames == 0 { glide.firstSpeed = step / max(link.targetTimestamp - glide.start, link.duration) }
        glide.longestStep = max(glide.longestStep, step)
        glide.frames += 1
        glide.shown = frame
        gliding = glide
        guard done else { return }
        debugLog("mini player glided \(glide.frames) frames in \(Int((CACurrentMediaTime() - glide.start) * 1000)) ms, let go at \(Int(hypot(glide.velocity.dx, glide.velocity.dy)))/s, first frame \(Int(glide.firstSpeed))/s, longest step \(Int(glide.longestStep.rounded()))pt")
        stopGliding()
        // The window may have changed meanwhile: placed again for it.
        onResize?()
    }

    /// Stops where it is on screen, for a new hold to take it from there.
    private func stopGliding() {
        glideLink?.invalidate()
        glideLink = nil
        gliding = nil
    }

    private func pixelAligned(_ rect: NSRect) -> NSRect {
        let scale = window?.backingScaleFactor ?? 2
        func a(_ v: CGFloat) -> CGFloat { (v * scale).rounded() / scale }
        return NSRect(x: a(rect.minX), y: a(rect.minY), width: a(rect.width), height: a(rect.height))
    }

    /// Follows the pointer: a side with no screen beyond lets all but its tab past, an edge another screen shares lets it
    /// on across, and anywhere else it gives way, the stiffer the further, until it's let go.
    private func moveTo(_ origin: NSPoint, pointer: NSPoint? = nil) {
        let size = globalFrame.size
        let at = pointer ?? Self.pointer
        globalFrame = pixelAligned(MiniPlayerLayout.rubberBanded(NSRect(origin: origin, size: size), in: dragRoom(at, size, tuckable)))
    }

    /// The pointer on screen, as `globalFrame` has it.
    private static var pointer: NSPoint {
        MiniPlayer.global(NSRect(origin: NSEvent.mouseLocation, size: .zero)).origin
    }

    override func mouseUp(with event: NSEvent) {
        guard let start = pressPoint else { return }
        pressPoint = nil
        let resized = !resizing.isEmpty
        resizing = []
        if isDragging {
            isDragging = false
            let point = Self.pointer
            // It stays where it was let go: a player you place yourself shouldn't jump to a corner.
            if resized { onResized?() } else {
                onMoved?(Release(moved: CGSize(width: point.x - start.x, height: point.y - start.y), fromTucked: tuckedAtPress, tuckable: tuckable))
            }
        } else if tuckedSide != nil {
            untuckedByClick = true
            onUntuck?()
        } else {
            // The keyboard, as a player's window takes it; its panel never brings Kavoom in front of the app you're in.
            // Clicked, it keeps it after the pointer leaves.
            keyboardFrom = nil
            window?.makeKey()
            window?.makeFirstResponder(self)
            keepControls()
        }
    }

    // MARK: Two fingers

    private var isPanning = false
    /// Where two fingers have taken it, unrounded, so a slow move adds up.
    private var panOrigin: NSPoint = .zero
    private var panStart: NSPoint = .zero
    private var tuckedAtPan: MiniPlayerLayout.Side?
    /// The fingers' last moves and when, for how fast they were going as they lifted.
    private var panMoves: [(time: TimeInterval, delta: CGSize)] = []
    private var panSteps = 0
    /// How far back the fingers' speed as they lift is taken from.
    private static let releaseWindow: TimeInterval = 0.1

    /// Two fingers on a trackpad move it as a drag does, going where they go; a mouse's wheel does nothing here.
    /// Thrown, it flies on into a corner of the screen.
    override func scrollWheel(with event: NSEvent) {
        // The momentum the trackpad sends once the fingers lift: lifted, if their own end went astray.
        if !event.momentumPhase.isEmpty, isPanning, let last = panMoves.last?.time {
            liftWait?.cancel()
            liftWait = nil
            debugLog("mini player heard the lift by its momentum")
            endPan(velocity: releaseVelocity(at: last), live: true, duration: panBeganAt.map { last - $0 })
            return
        }
        guard event.hasPreciseScrollingDeltas, event.momentumPhase.isEmpty, !isPinching else { return }
        let phase = event.phase
        if phase.contains(.began) || (phase.contains(.changed) && !isPanning) {
            beginPan()
            panBeganAt = event.timestamp
            // The fingers move the card, not the pointer: the rest of the gesture comes by way of a catcher left under
            // the pointer, wherever the card goes.
            GestureCatcher.start(at: NSEvent.mouseLocation, for: self)
        }
        guard isPanning else { return }
        if phase.contains(.changed) {
            // The deltas are where the page under the fingers would go: the other way unless scrolling is natural.
            let sign: CGFloat = event.isDirectionInvertedFromDevice ? 1 : -1
            let delta = CGSize(width: event.scrollingDeltaX * sign, height: event.scrollingDeltaY * sign)
            panMoves.append((event.timestamp, delta))
            panMoves.removeAll { event.timestamp - $0.time > Self.releaseWindow }
            pan(by: delta, live: true)
            waitForLift(after: event.timestamp)
        }
        if phase.contains(.ended) || phase.contains(.cancelled) {
            liftWait?.cancel()
            liftWait = nil
            endPan(velocity: releaseVelocity(at: event.timestamp), live: true, duration: panBeganAt.map { event.timestamp - $0 })
        }
    }

    /// Should the fingers' lift still go astray (`MiniPlayerPanel.sendEvent` has every scroll the panel gets come to the
    /// card), nothing heard from them for `liftAfter` is taken as lifted, going as fast as they last were, so it's
    /// still thrown. Fingers held still on it that long are let go the same way, placing it there; moving again, they
    /// take hold of it afresh.
    private var liftWait: DispatchWorkItem?
    static let liftAfter: TimeInterval = 0.25

    private func waitForLift(after time: TimeInterval) {
        liftWait?.cancel()
        let wait = DispatchWorkItem { [weak self] in
            guard let self, self.isPanning, !self.isPinching else { return }
            self.liftWait = nil
            debugLog("mini player heard no lift: let go as last moved")
            self.endPan(velocity: self.releaseVelocity(at: time), live: true, duration: self.panBeganAt.map { time - $0 })
        }
        liftWait = wait
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.liftAfter, execute: wait)
    }
    /// When the fingers took hold of it, by the events' clock.
    private var panBeganAt: TimeInterval?

    private func beginPan() {
        stopGliding()
        isPanning = true
        isDragging = true
        tuckedAtPan = tuckedSide
        tuckedSide = nil
        tuckable = sidesAgainst(globalFrame)
        panOrigin = globalFrame.origin
        panStart = panOrigin
        panMoves = []
        panSteps = 0
        onPointer?()
    }

    /// The fingers' speed over their last moves: still, if they stopped before lifting.
    private func releaseVelocity(at time: TimeInterval) -> CGVector {
        let recent = panMoves.filter { time - $0.time <= Self.releaseWindow }
        guard let first = recent.first else { return .zero }
        let span = max(time - first.time, 1.0 / 60)
        return CGVector(dx: recent.reduce(0) { $0 + $1.delta.width } / span, dy: recent.reduce(0) { $0 + $1.delta.height } / span)
    }

    /// The pointer goes along as far as the card stays on screen, not as it's sent past an edge; the catcher goes with
    /// the pointer, so the rest of the gesture reaches the card either way. `live`: real fingers, a real pointer.
    private func pan(by delta: CGSize, live: Bool) {
        let before = globalFrame
        panOrigin.x += delta.width
        panOrigin.y += delta.height
        let middle = NSPoint(x: panOrigin.x + before.width / 2, y: panOrigin.y + before.height / 2)
        moveTo(panOrigin, pointer: middle)
        panSteps += 1
        guard live else { return }
        let area = dragArea(middle)
        let was = MiniPlayerLayout.clamp(before, in: area), now = MiniPlayerLayout.clamp(globalFrame, in: area)
        Self.movePointer(by: CGSize(width: now.minX - was.minX, height: now.minY - was.minY))
        GestureCatcher.follow(NSEvent.mouseLocation)
    }

    private static func movePointer(by delta: CGSize) {
        guard abs(delta.width) >= 0.5 || abs(delta.height) >= 0.5 else { return }
        let at = pointer
        CGWarpMouseCursorPosition(CGPoint(x: at.x + delta.width, y: at.y + delta.height))
        // A warp holds the mouse still for a quarter of a second; tying them again lets it go at once.
        CGAssociateMouseAndMouseCursorPosition(1)
    }

    /// `live`: real fingers lifted, whose catcher goes with them.
    private func endPan(velocity: CGVector, live: Bool, duration: TimeInterval? = nil) {
        guard isPanning else { return }
        isPanning = false
        isDragging = false
        panBeganAt = nil
        debugLog("mini player panned \(panSteps) steps in \(duration.map { "\(Int($0 * 1000)) ms" } ?? "-") to \(globalFrame) at \(Int(velocity.dx)),\(Int(velocity.dy))/s")
        onMoved?(Release(velocity: velocity, moved: CGSize(width: panOrigin.x - panStart.x, height: panOrigin.y - panStart.y),
                         fromTucked: tuckedAtPan, tuckable: tuckable, duration: duration))
        // Gone from under the pointer, the catcher stays for the momentum the trackpad sends after the lift, which would
        // scroll whatever the card uncovered; still under it, the card takes the momentum itself.
        if live { GestureCatcher.lift(staying: !(settlingTo ?? globalFrame).contains(Self.pointer)) }
    }

    private var isPinching = false
    private var pinchFrame: NSRect = .zero
    private var pinchPoint: NSPoint = .zero
    private var pinchScale: CGFloat = 1

    /// Pinched on a trackpad, it grows or shrinks about the point under the pointer, which stays under it, so the rest
    /// of the pinch still comes to the card. Let go, its size is kept, as a resize's is.
    override func magnify(with event: NSEvent) { pinched(event, via: "card") }

    /// A pinch on the card, however it came (`via`, for the log).
    private func pinched(_ event: NSEvent, via: String) {
        // Two fingers that started as a move and turned into a pinch: the move is let go where it is, and the catcher
        // (if the pinch comes by way of it) stays on until the pinch ends.
        if isPanning { endPan(velocity: .zero, live: false) }
        guard tuckedSide == nil else { return }
        if event.phase.contains(.began) || !isPinching { beginPinch(via: via) }
        pinch(by: event.magnification)
        if event.phase.contains(.ended) || event.phase.contains(.cancelled) { endPinch() }
    }

    private func beginPinch(via: String = "script") {
        stopGliding()
        resizedTo = nil
        isPinching = true
        isDragging = true
        pinchFrame = globalFrame
        pinchPoint = Self.pointer
        pinchScale = 1
        debugLog("mini player pinch began at \(pinchFrame) via \(via), key=\(window?.isKeyWindow == true) active=\(NSApp.isActive)")
        onPointer?()
    }

    // MARK: Pinches wherever the keyboard is

    /// AppKit hands a trackpad's pinch only to the key or main window of the app in front, where two fingers moving
    /// (a scroll) go to whatever window is under the pointer. So a pinch on the card went to whatever had the keyboard
    /// whenever its panel wasn't key (the card come or glided under a pointer that hadn't moved, the keyboard handed
    /// back to another window); it moved under two fingers but never grew. Every pinch Kavoom is sent is looked at here
    /// first instead: one on the card (its panel the window under the pointer, or the catcher carrying it) is the
    /// card's, wherever it was sent, and is kept from going on to what had the keyboard. With Kavoom behind another app no
    /// pinch reaches Kavoom at all, not even an event monitor for other apps': the trackpad is read then (`watchTrackpad`).
    private var pinchWatch: [Any] = []

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        watchPinches(window != nil)
    }

    private func watchPinches(_ on: Bool) {
        pinchWatch.forEach(NSEvent.removeMonitor)
        pinchWatch = []
        appWatch.forEach(NotificationCenter.default.removeObserver)
        appWatch = []
        defer { watchTrackpad() }
        guard on else { return }
        // Kavoom going behind another app, or coming back in front: the trackpad read for pinches meanwhile, or no longer.
        appWatch = [NSApplication.didResignActiveNotification, NSApplication.didBecomeActiveNotification].map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.watchTrackpad() }
            }
        }
        if let mine = NSEvent.addLocalMonitorForEvents(matching: .magnify, handler: { [weak self] event in
            guard let self, self.takesPinch(event) else { return event }
            self.pinched(event, via: "Kavoom")
            return nil
        }) { pinchWatch.append(mine) }
    }

    // MARK: Pinches with Kavoom behind another app

    /// Even an event monitor never sees a pinch while Kavoom is behind another app: then the trackpad itself is read
    /// (`TrackpadTouches`), and two fingers spreading or closing over the card are its pinch (`TrackpadPinch`). Only
    /// while the card shows and Kavoom isn't in front; in front, AppKit's own pinch comes as ever.
    private var appWatch: [NSObjectProtocol] = []
    private var trackpadWatch: TrackpadTouches.Watch?
    private var trackpadPinch = TrackpadPinch()

    private func watchTrackpad() {
        let wanted = window != nil && superview != nil && !NSApp.isActive
        guard wanted != (trackpadWatch != nil) else { return }
        if wanted {
            trackpadWatch = TrackpadTouches.shared.watch { [weak self] frame in self?.trackpadRead(frame) }
        } else {
            trackpadWatch = nil
            if trackpadPinch.isPinching { endPinch() }
            trackpadPinch = TrackpadPinch()
        }
    }

    private func trackpadRead(_ frame: TrackpadTouches.Frame) {
        let may = !NSApp.isActive && tuckedSide == nil && !isGoing && !isPinching && pointerOnCard
        guard let step = trackpadPinch.read(frame, may: may) else { return }
        switch step {
        case .began(let scale):
            // Two fingers that started as a move: the move is let go where it is.
            if isPanning { endPan(velocity: .zero, live: false) }
            beginPinch(via: "trackpad")
            pinch(toScale: scale)
        case .changed(let scale):
            if isPinching { pinch(toScale: scale) }
        case .ended:
            endPinch()
        }
    }

    /// The card is the window under the pointer, or the catcher carrying it.
    private var pointerOnCard: Bool {
        guard let panel = window, panel.isVisible else { return false }
        let under = NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0)
        return under == panel.windowNumber || under == GestureCatcher.number(carrying: self)
    }

    /// Whether a pinch is the card's (`takesPinch(phase:…)`), from where the pointer is now. A new pinch elsewhere
    /// while the card still counts itself in one (its end went elsewhere) lets that one go.
    private func takesPinch(_ event: NSEvent) -> Bool {
        guard let panel = window, panel.isVisible, !isGoing, superview != nil else { return false }
        let under = NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0)
        let takes = Self.takesPinch(phase: event.phase, pinching: isPinching, under: under, panel: panel.windowNumber,
                                    catcher: GestureCatcher.number(carrying: self))
        if !takes, isPinching, event.phase.contains(.began) { endPinch() }
        return takes
    }

    /// Whose pinch this is. One the card is in stays its own to the end, wherever the pointer goes; one beginning (or
    /// arriving already under way) is its own when the window under the pointer is its panel, or the catcher carrying
    /// it on to the card (`GestureCatcher`). The end of a pinch that was elsewhere is no one's.
    nonisolated static func takesPinch(phase: NSEvent.Phase, pinching: Bool, under: Int, panel: Int, catcher: Int?) -> Bool {
        if pinching, !phase.contains(.began) { return true }
        if phase.contains(.ended) || phase.contains(.cancelled) { return false }
        return under == panel || (catcher != nil && under == catcher)
    }

    private func pinch(by magnification: CGFloat) {
        guard magnification != 0 else { return }
        pinch(toScale: pinchScale * (1 + magnification))
    }

    private func pinch(toScale scale: CGFloat) {
        guard pinchFrame.width > 0, scale > 0, scale.isFinite else { return }
        pinchScale = scale
        let target = MiniPlayerLayout.pinched(pinchFrame, scale: pinchScale, about: pinchPoint, in: dragArea(pinchPoint), giving: true)
        guard target != globalFrame else { return }
        globalFrame = target
        onResize?()
    }

    private func endPinch() {
        guard isPinching else { return }
        isPinching = false
        isDragging = false
        GestureCatcher.lift(staying: false)
        // Past its smallest or largest, it comes back to it as it's placed.
        resizedTo = MiniPlayerLayout.pinched(pinchFrame, scale: pinchScale, about: pinchPoint, in: dragArea(pinchPoint))
        debugLog("mini player pinched to \(resizedTo ?? globalFrame)")
        onResized?()
        resizedTo = nil
    }
    /// The size a pinch let go of comes to, while it's placed (`onResized`).
    private(set) var resizedTo: NSRect?

    #if DEBUG
    /// Scripted checks: the controls as the pointer brings them, without a pointer.
    func debugHover(_ on: Bool) {
        if on { setControls(true, animated: false); hideTimer?.invalidate() } else { setControls(false, animated: false) }
    }
    /// One control as if the pointer were on it (`hover`), pressing it (`press`), or neither (`off`).
    func debugButton(_ name: String, _ state: String) {
        let all: [String: InteractiveView] = ["site": backButton, "minimize": minimizeButton, "close": closeButton,
                                              "rewind": rewindButton, "play": playButton, "forward": forwardButton,
                                              "repeat": repeatButton, "speaker": volume.speaker]
        guard let button = all[name] else { return }
        button.isHovered = state != "off"
        button.isPressed = state == "press"
    }
    func debugPress(_ name: String) {
        switch name {
        case "back", "site": onBack?()
        case "close": onClose?()
        case "minimize": onMinimize?()
        case "play": onToggle?()
        case "rewind": onSeek?(-15)
        case "forward": onSeek?(15)
        case "mute": onMute?()
        case "repeat": toggleRepeat()
        case "volup": stepVolume(Self.volumeStep)
        case "voldown": stepVolume(-Self.volumeStep)
        case "double": onBack?()
        case "untuck": onUntuck?()
        default: break
        }
    }
    /// The volume opened (`on`) or closed as the pointer does it, or its line dragged to a level and let go there.
    func debugVolume(_ arg: String) {
        switch arg {
        case "on", "off":
            keepControls()
            setVolumeOpen(arg == "on")
        default:
            guard let level = Double(arg) else { return }
            volume.line.onScrub?(level)
            volume.line.onSeek?(level)
        }
    }
    /// What the bottom row shows, for scripted checks.
    var debugBottomRow: [String: Any] {
        ["volumeOpen": volume.isOpen, "volume": volume.level, "silent": volume.isSilent, "speaker": volume.speaker.toolTip ?? "",
         "repeat": repeatButton.isSelected, "repeatShown": !repeatButton.isHidden,
         "volumeFrame": NSStringFromRect(volume.frame), "lineFrame": NSStringFromRect(progress.frame), "repeatFrame": NSStringFromRect(repeatButton.frame)]
    }
    /// A drag of these edges (l, r, t, b; "tl" a corner) by this much, let go where it ends.
    func debugResize(_ edges: String, dx: CGFloat, dy: CGFloat) {
        let names: [Character: MiniPlayerLayout.Edges] = ["l": .left, "r": .right, "t": .top, "b": .bottom]
        resizing = MiniPlayerLayout.Edges(edges.compactMap { names[$0] })
        pressFrame = globalFrame
        isDragging = true
        resize(by: CGSize(width: dx, height: dy))
        isDragging = false
        resizing = []
        onResized?()
    }
    /// A drag of the card by this much, let go where it ends.
    func debugDrag(dx: CGFloat, dy: CGFloat) {
        isDragging = true
        tuckable = sidesAgainst(globalFrame)
        let from = globalFrame
        let to = NSPoint(x: from.minX + dx, y: from.minY + dy)
        moveTo(to, pointer: NSPoint(x: to.x + from.width / 2, y: to.y + from.height / 2))
        isDragging = false
        onMoved?(Release(moved: CGSize(width: dx, height: dy), tuckable: tuckable))
    }
    /// Two fingers moving it this far, in this many steps, then lifted going this fast; the pointer left where it is.
    func debugPan(dx: CGFloat, dy: CGFloat, steps: Int, velocity: CGVector = .zero, duration: TimeInterval? = nil) {
        beginPan()
        let n = CGFloat(max(steps, 1))
        for _ in 0..<max(steps, 1) { pan(by: CGSize(width: dx / n, height: dy / n), live: false) }
        endPan(velocity: velocity, live: false, duration: duration)
    }
    /// A pinch to this scale, about this point on the card (0 to 1 from its top left), in this many steps.
    func debugPinch(scale: CGFloat, at point: CGPoint, steps: Int) {
        beginPinch()
        let frame = globalFrame
        pinchPoint = NSPoint(x: frame.minX + frame.width * point.x, y: frame.minY + frame.height * point.y)
        let step = pow(scale, 1 / CGFloat(max(steps, 1))) - 1
        for _ in 0..<max(steps, 1) { pinch(by: step) }
        endPinch()
    }
    #endif
}

/// The site's name with the arrow back to its tab, in the card's top left: one button, the name as much as the arrow.
final class MiniPlayerSiteButton: InteractiveView {
    private let arrow = NSImageView()
    private let label = Label("", font: Tokens.Font.small(.semibold), color: .white)
    var title = "" {
        didSet {
            label.stringValue = title
            toolTip = String(localized: "Back to \(title)", comment: "Tooltip of the mini player's site name: goes back to the tab its video is from. The placeholder is a domain, like youtube.com.")
            needsLayout = true
        }
    }
    /// The arrow in a circle of the top row's size at the pill's left end, as the close's at the right; the name
    /// after it, and the pill's round end after the name.
    private static var side: CGFloat { MiniPlayerView.topSide }
    private static let trail: CGFloat = 12
    private var arrowInk: CGSize = .zero

    override init(frame: NSRect) {
        super.init(frame: frame)
        pressScales = true
        layer?.cornerRadius = MiniPlayerView.topSideRadius
        layer?.cornerCurve = .continuous
        let image = MiniPlayerView.overlayGlyph("arrow.up.left", size: MiniPlayerView.topGlyph)
        arrow.image = image
        arrowInk = Tokens.Symbol.inkOffset(of: image, key: "overlay arrow.up.left \(MiniPlayerView.topGlyph)")
        arrow.imageScaling = .scaleNone
        arrow.contentTintColor = .white
        label.lineBreakMode = .byTruncatingTail
        for view in [arrow, label] as [NSView] {
            addSubview(view)
            view.wantsLayer = true
            view.layer?.shadowColor = .black
            view.layer?.shadowOpacity = 0.5
            view.layer?.shadowRadius = 3
            view.layer?.shadowOffset = .zero
        }
        setAccessibilityRole(.button)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var toolTip: String? { didSet { setAccessibilityLabel(toolTip) } }

    /// Wide enough for the whole name.
    var fittingWidth: CGFloat { ceil(Self.side - Label.inset + ceil((title as NSString).size(withAttributes: [.font: label.font ?? Tokens.Font.small(.semibold)]).width) + Label.inset * 2 + Self.trail) }

    override func layout() {
        super.layout()
        // The arrow's ink in the middle of the left circle, as a glyph is in the close's.
        let side = Self.side
        arrow.frame = NSRect(x: 0, y: 0, width: side, height: side).offsetBy(dx: -arrowInk.width, dy: arrowInk.height)
        // The name's letters centered on the glyphs: the middle of its capitals on the pill's middle line.
        let font = label.font ?? Tokens.Font.small(.semibold)
        let h = ceil(label.intrinsicContentSize.height)
        let baseline = bounds.height / 2 + font.capHeight / 2
        let x = side - Label.inset
        label.frame = NSRect(x: x, y: round(baseline - font.ascender), width: max(0, bounds.width - x - Self.trail), height: h)
    }

    override func stateDidChange(animated: Bool) {
        // The card's other buttons' washes (`IconButton.isOverMedia`).
        let fill: NSColor? = isPressed ? Tokens.Color.mediaPressed : isHovered ? Tokens.Color.mediaHover : nil
        layer?.set(backgroundColor: fill?.cgColor, animated: animated && !isHovered)
    }
}

extension MiniPlayerView {
    static var topSideRadius: CGFloat { topSide / 2 }
}

/// The card's sound, in its bottom right: a speaker that mutes the video and brings its sound back, opening under the
/// pointer into a pill rising out of it with the volume up along it, as a Mac's volume slider stands. The speaker shows
/// how loud it is: its waves fill as the volume goes up, and it's struck through when nothing is heard. The view is as
/// tall as the open pill (the card gives it what room there is under its top row), the speaker at its foot; only the
/// pill grows and shrinks in it, so the speaker never moves.
final class MiniPlayerVolume: NSView {
    /// The volume's line in the open pill, the room under it above the speaker's circle, and over it to the pill's
    /// round end.
    static let lineLength: CGFloat = 72
    private static let lead: CGFloat = 4
    private static let trail: CGFloat = 12
    static var openHeight: CGFloat { MiniPlayerView.topSide + lead + lineLength + trail }
    static let muteName = String(localized: "Mute", comment: "Tooltip of the mini player's speaker, and the item in its right-click menu: silences the video.")
    static let unmuteName = String(localized: "Unmute", comment: "Tooltip of the mini player's speaker while the video is muted, and the item in its right-click menu: the video is heard again.")

    let speaker = MiniPlayerView.overlayButton("speaker.wave.3.fill", side: MiniPlayerView.topSide, glyph: MiniPlayerView.topGlyph,
                                                tip: MiniPlayerVolume.muteName)
    let line = MiniPlayerProgress(label: String(localized: "Volume", comment: "VoiceOver's name for the mini player's volume slider."))
    /// The pill: the speaker's circle closed, all of the view open, its line inside it uncovered as it rises. Its y runs
    /// up, so the line stays put over the speaker as it does.
    private let plate = NSView()
    private(set) var isOpen = false
    /// What's heard, 0 to 1: none when muted.
    private(set) var level: Double = 1
    private(set) var isSilent = false
    /// How many of the speaker's waves show (none struck through: -1), for drawing it again only when that changes.
    private var waves: Int?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        plate.wantsLayer = true
        plate.clipsToBounds = true
        plate.layer?.masksToBounds = true
        plate.layer?.cornerRadius = MiniPlayerView.topSideRadius
        plate.layer?.cornerCurve = .continuous
        addSubview(plate)
        line.isVertical = true
        line.step = MiniPlayerView.volumeStep
        line.lineInsets = (Self.lead, Self.trail)
        line.alphaValue = 0
        plate.addSubview(line)
        addSubview(speaker)
        show(level: 1, silent: false)
    }

    required init?(coder: NSCoder) { fatalError() }

    nonisolated override var isFlipped: Bool { true }

    /// What shows of it, in its own terms: the speaker's circle closed, the whole pill open.
    var shownRect: NSRect {
        let side = MiniPlayerView.topSide
        return isOpen ? bounds : NSRect(x: 0, y: bounds.height - side, width: side, height: side)
    }

    /// Opened, the pill rises out of the speaker with the hover's wash and its line shows; closed, it sinks back into
    /// the speaker.
    func setOpen(_ open: Bool, animated: Bool) {
        guard open != isOpen else { return }
        isOpen = open
        let apply = {
            self.plate.layer?.set(backgroundColor: open ? Tokens.Color.mediaHover.cgColor : nil, animated: animated,
                                  duration: Tokens.Motion.snappy.duration * Tokens.Motion.debugSlowdown)
            self.line.alphaValue = open ? 1 : 0
            self.plate.frame = self.shownRect
        }
        if animated { Tokens.Motion.animate(Tokens.Motion.snappy, evenFromKeyboard: true, moves: true, apply) } else { Tokens.Motion.withoutAnimation(apply) }
    }

    /// What the video's sound is now: the line at its volume (none when silent), the speaker showing as much.
    func show(level: Double, silent: Bool) {
        let level = min(max(level.isFinite ? level : 0, 0), 1)
        isSilent = silent || level <= 0
        self.level = isSilent ? 0 : level
        line.setFraction(self.level)
        let waves = isSilent ? -1 : self.level > 2.0 / 3 ? 3 : self.level > 1.0 / 3 ? 2 : 1
        guard waves != self.waves else { return }
        self.waves = waves
        // One speaker whose waves fill as it's turned up, so it doesn't shift as they come and go; struck through
        // when nothing is heard.
        let symbol = isSilent ? "speaker.slash.fill" : "speaker.wave.3.fill"
        let image = NSImage(systemSymbolName: symbol, variableValue: isSilent ? 1 : Double(waves) / 3, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: MiniPlayerView.topGlyph, weight: .semibold)) ?? NSImage()
        speaker.symbol = symbol
        speaker.glyph = image
        speaker.glyphInk = Tokens.Symbol.inkOffset(of: MiniPlayerView.overlayGlyph(symbol, size: MiniPlayerView.topGlyph), key: "overlay \(symbol) \(MiniPlayerView.topGlyph)")
        speaker.toolTip = isSilent ? Self.unmuteName : Self.muteName
    }

    override func layout() {
        super.layout()
        let side = MiniPlayerView.topSide
        speaker.frame = NSRect(x: 0, y: bounds.height - side, width: side, height: side)
        plate.frame = shownRect
        // Over the speaker, all the way up the open pill, as wide as it, so a press anywhere there is on the line. The
        // pill's y runs up: the line keeps to its foot as it rises.
        line.frame = NSRect(x: 0, y: side, width: side, height: max(0, bounds.height - side))
    }
}

/// The dim under the card's controls: even over the whole picture, deeper toward the top and bottom edges.
/// What shows of a tucked card: a handle of Liquid Glass over its edge, as an iPhone's tucked Picture in Picture has,
/// the video showing through it bent and blurred and its rounded side catching the light, a white arrow on it pointing
/// back in; a step brighter under the pointer. Before macOS 26, frosted glass with a light gray through it. With Reduce
/// Transparency the glass is solid. The glass can't fade (it ignores alpha), so it's simply there while tucked; the
/// arrow fades.
private final class MiniPlayerTuckTab: NSView {
    static let label = String(localized: "Show Video", comment: "VoiceOver name and tooltip of the mini player tucked away past the side of the screen; pressed, it comes back.")
    /// Made the first time the card is tucked, not with every card: the glass has a SwiftUI view inside, a few
    /// milliseconds as the mini player started, and most cards are never tucked.
    private lazy var surface: NSView = {
        self.surfaceMade = true
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.style = .regular
            glass.cornerRadius = Tokens.Radius.panel
            return glass
        }
        let frosted = NSVisualEffectView()
        frosted.material = .hudWindow
        frosted.blendingMode = .withinWindow
        frosted.state = .active
        frosted.appearance = NSAppearance(named: .darkAqua)
        frosted.addSubview(ColorView(color: NSColor(white: 0.62, alpha: 0.42)))
        return frosted
    }()
    /// Under the pointer, a step brighter.
    private let wash = ColorView(color: .white)
    private let arrow = NSImageView()
    var onPress: (() -> Void)?
    var side: MiniPlayerLayout.Side = .right {
        didSet {
            arrow.image = MiniPlayerView.overlayGlyph(side == .right ? "chevron.left" : "chevron.right", size: 17)
            needsLayout = true
        }
    }
    var isHovered = false {
        didSet {
            guard isHovered != oldValue else { return }
            Tokens.Motion.animate(Tokens.Motion.feedback) { self.wash.animator().alphaValue = self.isHovered ? 0.1 : 0 }
        }
    }
    private var surfaceMade = false

    /// Made at rest a moment after the card is out, so a tuck later only shows it: made in the tuck itself, it was the
    /// slide's first frame that paid.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, !surfaceMade else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, self.window != nil, !self.surfaceMade else { return }
            self.surface.isHidden = true
            self.addSubview(self.surface, positioned: .below, relativeTo: self.wash)
            self.needsLayout = true
        }
    }

    /// Tucked: the glass there at once, the arrow coming in `entering`; out, both gone at once.
    func show(_ on: Bool) {
        if on, !surfaceMade {
            surface.isHidden = true
            addSubview(surface, positioned: .below, relativeTo: wash)
            needsLayout = true
            layoutSubtreeIfNeeded()
        }
        if surfaceMade { surface.isHidden = !on }
        wash.isHidden = !on
        Tokens.Motion.animate(on ? Tokens.Motion.entering : Tokens.Motion.feedback) { self.arrow.animator().alphaValue = on ? 1 : 0 }
    }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        wash.alphaValue = 0
        wash.isHidden = true
        addSubview(wash)
        arrow.imageScaling = .scaleNone
        arrow.contentTintColor = .white
        arrow.alphaValue = 0
        arrow.shadow = {
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
            shadow.shadowBlurRadius = 3
            return shadow
        }()
        addSubview(arrow)
        side = .right
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(Self.label)
    }

    required init?(coder: NSCoder) { fatalError() }

    nonisolated override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func accessibilityPerformPress() -> Bool { onPress?(); return true }
    override func isAccessibilityElement() -> Bool { surfaceMade && !surface.isHidden }

    override func layout() {
        super.layout()
        // Wider than the tab on its far side, off the screen, so only its own rounded side shows, catching the light.
        let reach = Tokens.Radius.panel * 2
        if surfaceMade {
            surface.frame = NSRect(x: side == .right ? 0 : -reach, y: 0, width: bounds.width + reach, height: bounds.height)
            surface.subviews.first?.frame = surface.bounds
        }
        wash.frame = bounds
        let size = arrow.image?.size ?? .zero
        arrow.frame = NSRect(x: round((bounds.width - size.width) / 2), y: round((bounds.height - size.height) / 2), width: size.width, height: size.height)
    }
}

private final class MiniPlayerScrim: NSView {
    private let dim = CALayer()
    private let top = CAGradientLayer()
    private let bottom = CAGradientLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        dim.backgroundColor = NSColor.black.withAlphaComponent(0.38).cgColor
        layer?.addSublayer(dim)
        for shade in [top, bottom] {
            shade.colors = [NSColor.black.withAlphaComponent(0.55).cgColor, NSColor.black.withAlphaComponent(0).cgColor]
            layer?.addSublayer(shade)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    nonisolated override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        Tokens.Motion.withoutAnimation {
            let shade = min(bounds.height * 0.42, 72)
            dim.frame = bounds
            // A flipped view's layer runs down too: the top shade darkens toward y 0.
            top.frame = CGRect(x: 0, y: 0, width: bounds.width, height: shade)
            top.startPoint = CGPoint(x: 0.5, y: 0)
            top.endPoint = CGPoint(x: 0.5, y: 1)
            bottom.frame = CGRect(x: 0, y: bounds.height - shade, width: bounds.width, height: shade)
            bottom.startPoint = CGPoint(x: 0.5, y: 1)
            bottom.endPoint = CGPoint(x: 0.5, y: 0)
        }
    }
}

/// A holder whose y runs down, for the card's controls.
private final class MiniPlayerControls: NSView {
    nonisolated override var isFlipped: Bool { true }
}

/// The card's rounded outline: drawn, never clicked.
private final class MiniPlayerShape: NSView {
    var radius: CGFloat = 0 { didSet { layer?.cornerRadius = radius } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerCurve = .continuous
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// A view whose y runs down, as the page's does, so the part of the page that shows is placed from its top.
private final class MiniPlayerPage: NSView {
    nonisolated override var isFlipped: Bool { true }
    // The page inside never takes the pointer.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// The video's time as a thin line along the card's bottom; press or drag on it to go to a point. The volume's line
/// in its pill too (`MiniPlayerVolume`).
final class MiniPlayerProgress: NSView {
    static let height: CGFloat = 16
    static let line: CGFloat = 3
    private let track = CALayer()
    private let fill = CALayer()
    private(set) var fraction: Double = 0
    var onSeek: ((Double) -> Void)?
    var onScrub: ((Double) -> Void)?
    /// VoiceOver's increment and decrement, by `step` on or back: 15 seconds, as the card's buttons go.
    var onStep: ((Double) -> Void)?
    var step: Double = 15
    /// How far in from its ends the line is drawn (its left or, upright, its foot first); a press there is at the
    /// line's end.
    var lineInsets: (start: CGFloat, end: CGFloat) = (0, 0) { didSet { needsLayout = true } }
    /// Upright, filling from its foot up (the volume's).
    var isVertical = false { didSet { needsLayout = true } }
    private(set) var isScrubbing = false

    init(label: String = String(localized: "Time", comment: "VoiceOver's name for the mini player's progress bar.")) {
        super.init(frame: .zero)
        wantsLayer = true
        track.backgroundColor = NSColor.white.withAlphaComponent(0.3).cgColor
        fill.backgroundColor = NSColor.white.cgColor
        for line in [track, fill] {
            line.cornerRadius = Self.line / 2
            layer?.addSublayer(line)
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.slider)
        setAccessibilityLabel(label)
    }

    required init?(coder: NSCoder) { fatalError() }

    func setFraction(_ value: Double) {
        guard !isScrubbing else { return }
        let value = min(max(value.isFinite ? value : 0, 0), 1)
        guard value != fraction else { return }
        fraction = value
        needsLayout = true
    }

    private var lineLength: CGFloat { max(0, (isVertical ? bounds.height : bounds.width) - lineInsets.start - lineInsets.end) }

    override func layout() {
        super.layout()
        let place = {
            let start = self.lineInsets.start, length = self.lineLength, filled = length * self.fraction
            if self.isVertical {
                // Its layer's y runs up, as the view's does.
                let x = (self.bounds.width - Self.line) / 2
                self.track.frame = CGRect(x: x, y: start, width: Self.line, height: length)
                self.fill.frame = CGRect(x: x, y: start, width: Self.line, height: filled)
            } else {
                let y = (self.bounds.height - Self.line) / 2
                self.track.frame = CGRect(x: start, y: y, width: length, height: Self.line)
                self.fill.frame = CGRect(x: start, y: y, width: filled, height: Self.line)
            }
        }
        // Laid out in an animation (the volume opening beside it), the line goes along; otherwise at once.
        if NSAnimationContext.current.allowsImplicitAnimation { place() } else { Tokens.Motion.withoutAnimation(place) }
        setAccessibilityValue(fraction)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func accessibilityPerformIncrement() -> Bool { onStep?(step); return true }
    override func accessibilityPerformDecrement() -> Bool { onStep?(-step); return true }

    private func scrub(_ event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let along = (isVertical ? point.y : point.x) - lineInsets.start
        fraction = Double(min(max(along / max(lineLength, 1), 0), 1))
        needsLayout = true
        onScrub?(fraction)
    }

    override func mouseDown(with event: NSEvent) {
        isScrubbing = true
        scrub(event)
    }

    override func mouseDragged(with event: NSEvent) { scrub(event) }

    override func mouseUp(with event: NSEvent) {
        scrub(event)
        isScrubbing = false
        onSeek?(fraction)
    }
}

/// The mini player's own floating window (#172): borderless and see-through around the card, it never makes Kavoom
/// the app in front, floats over other apps' windows, on every space and beside full screen windows, as the Mac's
/// Picture in Picture does, and stays when Kavoom isn't in front. Its shadow is the window's, in the card's shape.
final class MiniPlayerPanel: NSPanel {
    private weak var card: MiniPlayerView?

    init(card: MiniPlayerView) {
        self.card = card
        super.init(contentRect: NSRect(x: 0, y: 0, width: 320, height: 180), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        // As the browser window's: the page comes and goes between them without being drawn again.
        if let space = NSWindow.pagesColorSpace { colorSpace = space }
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovable = false
        isReleasedWhenClosed = false
        isExcludedFromWindowsMenu = true
        animationBehavior = .none
        tabbingMode = .disallowed
        let content = MiniPlayerPanelContent(frame: NSRect(origin: .zero, size: frame.size))
        contentView = content
        card.frame = content.bounds
        content.addSubview(card)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Every scroll the panel gets is the card's. Two fingers carry the card and the pointer along, and macOS goes on
    /// sending the rest of their gesture here at where the pointer was: off the card by then (taken by its bottom
    /// edge and swiped up, the fingers' lift landed below it), AppKit found no view there and dropped it, so the card
    /// never heard the lift, stopped where the fingers left it, and wasn't thrown.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .scrollWheel, let card, card.superview != nil {
            card.scrollWheel(with: event)
            return
        }
        super.sendEvent(event)
    }
}

/// The panel's view, running down as the card's places on screen do.
private final class MiniPlayerPanelContent: NSView {
    nonisolated override var isFlipped: Bool { true }
}

/// Under the pointer while two fingers move the card. The fingers move the card, not the pointer, so the gesture would
/// soon be over whatever the card left behind: here, it comes on to the card wherever it's gone. After the lift, it
/// stays for the momentum the trackpad keeps sending, if the card has gone from under the pointer, so that doesn't
/// scroll the page or app it uncovered. Never seen: one step short of transparent, which is enough for the window server
/// to send it events. It goes when the momentum ends, at a click, or in a second and a half.
private final class GestureCatcher: NSPanel {
    private static var current: GestureCatcher?
    private static let side: CGFloat = 160
    private static let longest: TimeInterval = 1.5
    fileprivate weak var card: MiniPlayerView?

    /// At `point` on screen, as `NSEvent.mouseLocation` has it.
    static func start(at point: NSPoint, for card: MiniPlayerView) {
        current?.close()
        let catcher = GestureCatcher(contentRect: NSRect(x: point.x - side / 2, y: point.y - side / 2, width: side, height: side),
                                     styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        catcher.card = card
        catcher.level = .floating
        catcher.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
        catcher.isOpaque = false
        catcher.backgroundColor = NSColor.black.withAlphaComponent(1 / 255)
        catcher.hasShadow = false
        catcher.hidesOnDeactivate = false
        catcher.isReleasedWhenClosed = false
        catcher.isExcludedFromWindowsMenu = true
        catcher.animationBehavior = .none
        catcher.contentView = GestureCatcherView()
        catcher.orderFrontRegardless()
        current = catcher
    }

    /// Under the pointer again, where the card took it.
    static func follow(_ point: NSPoint) {
        current?.setFrameOrigin(NSPoint(x: point.x - side / 2, y: point.y - side / 2))
    }

    /// The fingers lifted: nothing more goes on to the card; `staying`, it waits out the momentum.
    static func lift(staying: Bool) {
        guard let catcher = current else { return }
        catcher.card = nil
        guard staying else { catcher.close(); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + longest) { [weak catcher] in catcher?.close() }
    }

    /// The catcher's window while it carries `card`'s gesture on to it.
    static func number(carrying card: MiniPlayerView) -> Int? {
        guard let current, current.card === card, current.isVisible else { return nil }
        return current.windowNumber
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func close() {
        super.close()
        if Self.current === self { Self.current = nil }
    }
}

private final class GestureCatcherView: NSView {
    private var catcher: GestureCatcher? { window as? GestureCatcher }

    override func scrollWheel(with event: NSEvent) {
        if let card = catcher?.card { card.scrollWheel(with: event); return }
        // Lifted: the momentum is swallowed until it ends; anything else means it's over.
        let momentum = event.momentumPhase
        if momentum.contains(.ended) || momentum.contains(.cancelled) || momentum.isEmpty { window?.close() }
    }
    override func magnify(with event: NSEvent) { catcher?.card?.magnify(with: event) }
    override func mouseDown(with event: NSEvent) { window?.close() }
    override func rightMouseDown(with event: NSEvent) { window?.close() }
    override func isAccessibilityElement() -> Bool { false }
}
