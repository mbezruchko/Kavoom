import AppKit
import Translation
import UniformTypeIdentifiers
import WebKit

/// One browser window: its tabs, its sidebar, its page card, and everything floating above them.
final class BrowserWindowController: NSWindowController, NSWindowDelegate {
    /// Where tabs moved out of this window go back to on ⌘Z (#167): this window, or once it has closed, the window ⌘Z
    /// opened in its place.
    final class MoveHome {
        weak var window: BrowserWindowController?
        var frame: NSRect?
        var space = UUID()
    }
    var moveHome = MoveHome()

    /// The last to be asked about a key: one nothing took goes by quietly (`QuietKeys`).
    override func noResponder(for eventSelector: Selector) {
        if QuietKeys.passQuietly(eventSelector, NSApp.currentEvent) { return }
        super.noResponder(for: eventSelector)
    }

    let tabManager: TabManager
    let sidebar = SidebarView()
    let root: BrowserRootView
    var browserWindow: BrowserWindow { window as! BrowserWindow }

    private var tokens: [SignalToken] = []
    private var selectedTabToken: SignalToken?
    /// The chat beside the page: turned off in Settings, it closes.
    private var aiChatToken: SignalToken?
    /// Whose chat was last shown (or would have been): a tab, or a space with no page. Another one comes forward, its
    /// chat shows as it left it.
    private var shownChatOwner: UUID?
    private weak var shownTab: Tab?
    /// Settings, while the window shows them (`showSettings`): their sections in the sidebar, the chosen one over
    /// the pages. Nil the rest of the time.
    var settingsView: SettingsView?
    /// The section Settings showed last: where they open again.
    var settingsPane = SettingsPane.general
    /// This window's Settings, kept between showings (`showSettings`).
    var settingsKept: SettingsView?
    /// Esc while Settings show, wherever the keyboard is in the window (`showSettings`).
    var settingsKeyMonitor: Any?
    /// History while the window shows it over the pages (`showHistory`), and kept to be shown again quickly.
    var historyView: HistoryView?
    var historyKept: HistoryView?
    var historyKeyMonitor: Any?
    private var fadeTimer: Timer?
    var onClose: ((BrowserWindowController) -> Void)?
    var onStateChange: (() -> Void)?

    lazy var commandBar = CommandBarController(host: self)
    lazy var findBar = FindBarController(window: self)
    lazy var desk = DeskController(window: self)
    lazy var previews = TabPreviewController(controller: self)
    lazy var warmer: PageWarmer = {
        let warmer = PageWarmer(card: root.card)
        warmer.size = { [weak self] tab in self?.warmSize(for: tab) }
        return warmer
    }()

    /// The size `tab`'s page shows at here when its chat is open beside it and not beside the page now, or the other
    /// way round; nil when it's the card's (a split's panes keep theirs).
    private func warmSize(for tab: Tab) -> NSSize? {
        let chatOpen = chatIsOpen(for: tab)
        guard !root.chatFloats, chatOpen != root.showsChatPanel, tabManager.split(for: tab) == nil else { return nil }
        return root.pageSizes(for: nil, chatOpen: chatOpen).first
    }
    /// The tab that comes forward if the one you're in closes, drawn ahead while the pointer is on its close button.
    private weak var closingNext: Tab?
    lazy var switcher = TabSwitcher(controller: self)
    lazy var spaceSwitcher = SpaceSwitcher(controller: self)
    /// Holding ⌘ a moment: the number on each favorite and row that ⌘ goes to.
    private(set) var numberHints: NumberHints?
    /// ⌘Z for sidebar actions; also the window's undo manager, so page text editing shares it.
    /// Each step it remembers holds on to the tabs it can bring back, closed ones too, so it keeps the last hundred
    /// rather than a whole day's worth.
    let sidebarUndo: UndoManager = {
        let undo = UndoManager()
        undo.levelsOfUndo = 100
        return undo
    }()
    /// Inside a `pageChange`: the steps it's made of (pin, then into a folder) are its own, one ⌘Z and one redo.
    var isInPageChange = false
    lazy var linkStatus = LinkStatusController(overlay: root.overlay)
    /// With the sidebar hidden, notes a link opened in a background tab (#272).
    lazy var newTabNote = NewTabNote(controller: self)
    lazy var peek = PeekController(controller: self)
    /// The address bar's Download Video button for the page in front.
    lazy var mediaOffer = MediaOffer(controller: self)
    /// A playing video you've left, in a small card over the page.
    lazy var miniPlayer = MiniPlayer(controller: self)
    var peekController: PeekController? { peek }

    /// The window comes up before its page is made: as Kavoom opens, a web view and its scripts are the longest part of
    /// making the window, and nothing of the page shows for a while after anyway. The card is plain until then.
    /// `showHeldPage` makes it, once the window is on screen.
    private var holdsPage: Bool
    /// The page chosen now waits to be made (`holdsPage`).
    private var owesPage = false

    /// `holdsPage`: without the page of the tab you're on, for `showHeldPage` to bring.
    init(tabManager: TabManager, frame: NSRect?, sidebarVisible: Bool = true, sidebarWidth: CGFloat = Tokens.Metric.sidebarWidth,
         holdsPage: Bool = false) {
        self.tabManager = tabManager
        self.holdsPage = holdsPage
        root = BrowserRootView(sidebar: sidebar)
        let rect = frame ?? BrowserWindowController.defaultFrame()
        let window = BrowserWindow(contentRect: rect)
        super.init(window: window)
        window.delegate = self
        window.contentView = root
        root.followsInterfaceScale = true
        window.sidebar = sidebar
        window.setFrame(rect, display: false)
        root.sidebarVisible = sidebarVisible
        // A width saved before the toolbar's buttons grew can be narrower than they now need.
        root.sidebarWidth = min(max(sidebarWidth, Tokens.Metric.sidebarMinWidth), Tokens.Metric.sidebarMaxWidth)
        root.onLayoutChange = { [weak self] in
            guard let self else { return }
            self.layoutTrafficLights()
            self.commandBar.reposition()
            self.findBar.reposition()
            self.peek.reposition()
            self.miniPlayer.place()
            PermissionPrompt.reposition(in: self)
            NoticeCard.reposition(in: self)
            Toast.reposition(in: self)
            self.newTabNote.reposition()
            AgentControl.shared.reposition(in: self)
            if self.floatingDownloads.superview != nil {
                if self.root.sidebarVisible { self.hideFloatingDownloads() } else { self.showFloatingDownloads() }
            }
            DownloadsPanel.followSidebar(in: self.window)
            self.placeFloatingUpdate()
        }
        root.onSidebarWidthChange = { [weak self] _ in
            self?.onStateChange?()
            self?.pagesRoomChanged()
        }
        root.onSlide = { [weak self] duration, timing in
            guard let self else { return }
            self.sidebarSliding(duration)
            PermissionPrompt.reposition(in: self, slide: duration, timing: timing)
            NoticeCard.reposition(in: self, slide: duration, timing: timing)
            Toast.reposition(in: self, slide: duration, timing: timing)
            self.newTabNote.reposition()
            AgentControl.shared.reposition(in: self)
            self.placeFloatingUpdate()
            // The download note in the page's corner steps out of the way of the sidebar sliding out over it.
            DownloadsPanel.followSidebar(in: self.window, slide: duration)
        }
        // The chat docking beside the page, or leaving: Find, a toast (a translation offer) and a site's question over the
        // page go along with it, on the same curve.
        root.onPagesSlide = { [weak self] duration, timing in
            guard let self else { return }
            self.findBar.reposition(slide: duration, timing: timing)
            PermissionPrompt.reposition(in: self, slide: duration, timing: timing)
            NoticeCard.reposition(in: self, slide: duration, timing: timing)
            Toast.reposition(in: self, slide: duration, timing: timing)
        }
        // A panel opened from the slid-out sidebar keeps it out until the panel closes, so it's never left floating alone.
        // So does the guide while it points at something in it.
        root.keepsRevealed = { [weak self] in
            SitePanel.isOpen(in: self?.window) || DownloadsPanel.isPanelOpen(in: self?.window) || IconPickerPanel.isOpen(in: self?.window)
                || GuidedTour.holdsSidebar(in: self?.window)
                || self?.popupHoldsSidebar == true
                // A menu out of it (the +'s, opening beside it over the page; a right-click's): the pointer on the
                // menu is still at the sidebar.
                || self.flatMap { controller in MenuPanel.current?.anchor.map { $0.isDescendant(of: controller.sidebar) } } == true
                // Settings' sections or History's days are in it: out over the page, it stays out while they show.
                || self?.showsCover == true
        }
        // One floating thing at a time, the sidebar that slides out included: while the command bar is up, or a panel
        // opened from the bar above the page, the pointer at the window's edge leaves it hidden. It would slide in
        // under them, and under a panel it would then be held there.
        root.blocksEdgeReveal = { [weak self] in
            // Not the command bar: the sidebar comes out beside it as beside any page, to look along the tabs or go to
            // one while typing (a click there closes the bar, `commandBarLetsClickThrough`).
            SitePanel.isOpen(in: self?.window) || DownloadsPanel.isPanelOpen(in: self?.window)
        }
        // A click beside a zoomed pane puts it back, as one beside Peek puts it away.
        root.zoomScrim.onClick = { [weak self] in self?.unzoomPane() }
        root.onTilesChange = { [weak self] shape, final in
            guard let self, final, let tab = self.tabManager.selectedTab else { return }
            self.tabManager.setTileRatios(column: shape.column, row: shape.row, for: tab)
            self.onStateChange?()
        }

        sidebar.delegate = self
        sidebar.onEditSpace = { [weak self] id in self?.openSpaceEditor(id, anchor: self?.sidebar.dot(for: id)) }

        // From the sidebar itself (its back arrow, a swipe back over it): it stays, and the rows come back in it.
        sidebar.onCloseSettings = { [weak self] in self?.closeCover(fromSidebar: true) }
        sidebar.onOpenSettings = { [weak self] in self.map { SettingsPage.open(in: $0) } }
        sidebar.onSwipeSpace = { [weak self] offset in
            guard let self else { return false }
            let before = self.tabManager.currentSpaceID
            self.tabManager.switchSpace(by: offset)
            return before != self.tabManager.currentSpaceID
        }
        sidebar.landsBeforeSwitch = { [weak self] in self?.showsSwipeLook == true && self?.wholeLookFollows == true }
        sidebar.onSwipeLook = { [weak self] space, share in self?.swipeLook(toward: space, share: share) }
        root.card.isSwiping = { [weak self] in self?.sidebar.isBusyWithSwipes == true }
        sidebar.backButton.onClick = { [weak self] _ in self?.goBack(nil) }
        // Right-click Back or Forward: the pages that way, to jump several at once.
        sidebar.backButton.onRightClick = { [weak self] _ in self?.historyMenu(back: true) }
        sidebar.forwardButton.onRightClick = { [weak self] _ in self?.historyMenu(back: false) }
        // Held down: the same pages in Kavoom's own menu, under the button, chosen with the button still down.
        sidebar.backButton.onHold = { [weak self] in Self.showHistory(of: self?.selectedWebView, back: true, from: self?.sidebar.backButton) }
        sidebar.forwardButton.onHold = { [weak self] in Self.showHistory(of: self?.selectedWebView, back: false, from: self?.sidebar.forwardButton) }
        sidebar.sidebarButton.onClick = { [weak self] _ in self?.toggleBrowserSidebar(nil) }
        root.topBar.sidebarButton.onClick = { [weak self] _ in self?.toggleBrowserSidebar(nil) }
        root.topBar.menuButton.onClick = { [weak self] _ in
            guard let self else { return }
            BrowserMenu.toggle(from: self.root.topBar.menuButton, in: self)
        }
        root.topBar.downloadsButton.onClick = { [weak self] _ in self?.showDownloads(nil) }
        // Its check over, the bar's Downloads goes if nothing else keeps it.
        root.topBar.downloadsRing.onSettled = { [weak self] in self?.refreshBarDownloads() }
        sidebar.menuButton.onClick = { [weak self] _ in
            guard let self else { return }
            BrowserMenu.toggle(from: self.sidebar.menuButton, in: self)
        }
        setUpAIChat()
        sidebar.forwardButton.onClick = { [weak self] _ in self?.goForward(nil) }
        sidebar.address.onRightClick = { [weak self] _ in
            if let self { SitePanel.toggle(in: self, from: self.sidebar.address) }
            return nil
        }
        sidebar.address.readerButton.onClick = { [weak self] _ in self?.toggleReader() }
        // The pointer on Reader's button: the article is read while it's on its way to a click.
        sidebar.address.readerButton.hoverChanged = { [weak self] over in
            guard over, let self, self.reader == nil, let tab = self.tabManager.selectedTab, tab.isArticle, let webView = tab.webView else { return }
            Reader.prepare(webView)
        }
        sidebar.address.translateButton.onClick = { [weak self] _ in self?.translateFromButton() }
        sidebar.address.mediaButton.onClick = { [weak self] _ in
            guard let self else { return }
            MediaPanel.toggle(in: self, from: self.sidebar.address.mediaButton)
        }
        // The site pill above the page (#275) acts as the address: click opens the command bar over it, as in split
        // panes; right-click, middle-click and drop act as on the sidebar address.
        let pill = root.topBar.pill
        pill.onClick = { [weak self, weak pill] _ in
            guard let self, let pill else { return }
            if let tab = self.tabManager.selectedTab { self.editAddress(of: tab, from: pill) } else {
                self.tuckSidebar(offAddress: pill)
                self.commandBar.show(mode: .editCurrent, anchor: pill)
            }
        }
        pill.onRightClick = { [weak self] _ in
            if let self { SitePanel.toggle(in: self, from: self.sidebar.address) }
            return nil
        }
        pill.onMiddleClick = { [weak self] in self?.closeTab(nil) }
        // The link before the address copies it, as ⇧⌘C does.
        pill.leadingMark.onClick = { [weak self] _ in self?.copyPageURL(nil) }
        pill.linkToolTip = Shortcuts.tooltip(String(localized: "Copy Link", comment: "Edit menu item."), for: #selector(copyPageURL(_:)))
        pill.drop.onDrop = { [weak self] destination in
            self?.open(destination.url, disposition: .currentTab, httpFallback: destination.httpFallback)
            return self != nil
        }
        // A link or words dropped on the address: the page you're on goes there (#182).
        sidebar.address.drop.onDrop = { [weak self] destination in
            self?.open(destination.url, disposition: .currentTab, httpFallback: destination.httpFallback)
            return self != nil
        }
        // The address stands for the tab you're on: a middle-click closes it, as on the tab's own row.
        sidebar.address.onMiddleClick = { [weak self] in self?.closeTab(nil) }
        sidebar.address.onPinsMoved = { [weak self] in
            if #available(macOS 15.4, *), let self { ExtensionCenter.repositionPinPopups(of: self) }
        }
        sidebar.address.onPinDragBegan = { [weak self] in
            if #available(macOS 15.4, *) { ExtensionCenter.closePopups(in: self?.window) }
        }
        sidebar.address.onPinsReordered = { [weak self] in self?.installs.reorderPins(visible: $0) }
        sidebar.address.siteControlsButton.onClick = { [weak self] _ in
            if let self { SitePanel.toggle(in: self, from: self.sidebar.address) }
        }
        sidebar.address.siteControlsButton.onRightClick = { [weak self] _ in
            if let self { SitePanel.toggle(in: self, from: self.sidebar.address) }
            return nil
        }
        sidebar.address.captureButton.onClick = { [weak self] _ in
            guard let self, let tab = self.tabManager.selectedTab, let origin = SiteOrigin.of(tab.url) else { return }
            var items: [MenuPanel.Entry] = [
                .item(.init(title: String(localized: "Stop Camera and Microphone", comment: "Menu item of the address bar's camera button: stops the page using the camera and microphone."), symbol: "stop.circle") { tab.stopCapture() }),
            ]
            // Ask holds for this page only; Always Allow saves for the site and Ask Every Time removes that. Private
            // windows save nothing. Only what's in use now: an audio call never grants the camera permanently or
            // overrides a Block.
            let inUse = [tab.isUsingCamera ? SitePermission.camera : nil, tab.isUsingMicrophone ? SitePermission.microphone : nil].compactMap { $0 }
            if !tab.isPrivate, !inUse.isEmpty {
                let allAllowed = inUse.allSatisfy { SitePermissions.choice($0, origin: origin) == .allow }
                if allAllowed {
                    items.append(.item(.init(title: String(localized: "Ask Every Time", comment: "Menu item of the address bar's camera button: the site, allowed the camera and microphone for good, asks again on every visit."), symbol: "arrow.counterclockwise") {
                        inUse.forEach { SitePermissions.setChoice(.ask, for: $0, origin: origin) }
                    }))
                } else {
                    items.append(.item(.init(title: String(localized: "Always Allow on This Site", comment: "Menu item of the address bar's camera button: the site may use the camera and microphone from now on without asking."), symbol: "checkmark.circle") {
                        inUse.forEach { SitePermissions.setChoice(.allow, for: $0, origin: origin) }
                    }))
                }
            }
            MenuPanel.show(items, from: self.sidebar.address.captureButton)
        }
        sidebar.onNowPlayingShow = { [weak self] tab in self?.tabManager.select(tab) }
        sidebar.onNowPlayingToggle = { [weak self] tab in self?.toggleNowPlaying(tab) }
        sidebar.onNowPlayingHide = { [weak self] tab in self?.hideNowPlaying(tab) }
        sidebar.onNowPlayingMenu = { [weak self] tab in self?.nowPlayingMenu(for: tab) }
        // Updates show in every window, private too: they're app-wide, and restarting closes private windows like
        // quitting.
        sidebar.updateCard.onRestart = { Updater.shared.restartToUpdate() }
        sidebar.updateCard.onHide = { Updater.shared.dismissCard() }
        sidebar.setUpdateCard(Updater.shared.cardState)
        tokens.append(Updater.changed.observe { [weak self] in
            guard let self else { return }
            // Closed in this window: hide like a closed card; fade in others.
            let hiding = Updater.shared.readiness.isDismissed && self.window?.isKeyWindow == true
            self.sidebar.setUpdateCard(Updater.shared.cardState, hiding: hiding)
            self.placeFloatingUpdate(hiding: hiding)
        })
        sidebar.reloadButton.onClick = { [weak self] _ in
            guard let tab = self?.tabManager.selectedTab else { return }
            tab.isLoading ? tab.stopLoading() : tab.reload()
        }

        UndoClock.start()
        tabManager.host = self
        tokens.append(tabManager.changed.observe { [weak self] change in self?.tabManagerChanged(change) })
        tokens.append(Library.shared.changed.observe { [weak self] in self?.libraryChanged() })
        // Tools above the page turned on or off (Settings › Developer): the page you're on gains or loses them.
        tokens.append(DeveloperTools.changed.observe { [weak self] in self?.showDeveloperBarTools() })
        // Reader's button turned on or off in Settings: an article you're on gains or loses it.
        tokens.append(Reader.buttonChanged.observe { [weak self] in self?.updateReaderButton() })
        // Reduce Transparency turned on or off while Kavoom is open: the window follows at once.
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(displayOptionsChanged),
                                                          name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        // Plugged in or on battery, Low Power Mode on or off: clear glass comes and goes with it.
        PowerSaving.start()
        NotificationCenter.default.addObserver(self, selector: #selector(displayOptionsChanged), name: PowerSaving.changed, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(placeAddress), name: BrowserRootView.addressPlaceChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(placeSidebarSide), name: BrowserRootView.sidebarSideChanged, object: nil)
        placeAddress()
        tokens.append(DownloadManager.shared.changed.observe { [weak self] _ in self?.downloadsChanged() })
        tokens.append(DownloadManager.shared.started.observe { [weak self] item, window in
            guard let self, window == nil || window === self.window else { return }
            self.flyDownload(item)
        })
        if #available(macOS 15.4, *) {
            tokens.append(ExtensionCenter.changed.observe { [weak self] in self?.scheduleExtensionActions() })
            tokens.append(ExtensionCenter.popupsChanged.observe { [weak self] in self?.scheduleExtensionActions() })
            // Badges tick for every request an ad blocker stops, in every tab: only the tab shown here is drawn
            // again, and no more than ten times a second.
            tokens.append(ExtensionCenter.actionUpdated.observe { [weak self] tab in
                guard let self, ExtensionCenter.update(for: tab, concerns: self.tabManager.selectedTab) else { return }
                self.scheduleExtensionActions(after: 0.1)
            })
        }

        // Fading is slow; checking once a minute is plenty.
        fadeTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sidebar.list.refreshRows() }
        }
        fadeTimer?.tolerance = 10

        if tabManager.isPrivate {
            // Private windows are always dark and say so, so you never wonder which one you're in.
            window.appearance = NSAppearance(named: .darkAqua)
            sidebar.list.privateLabel = true
            sidebar.isPrivate = true
        }
        applySpaceColor(animated: false)
        sidebar.reloadSpaces(current: tabManager.currentSpaceID)
        sidebar.onMoveSpace = { [weak self] id, index in
            guard let self, !self.tabManager.isPrivate else { return }
            self.libraryChange(String(localized: "Move Space", comment: "What Edit › Undo undoes after a space is dragged to a new place.")) {
                Library.shared.moveSpace(id, to: index)
            }
        }
        sidebar.favorites.onOpen = { [weak self] favorite in self?.tabManager.openBookmark(favorite) }
        // A split favorite unloads both its pages, as its Unload Pages does.
        sidebar.favorites.onClose = { [weak self] favorite in
            guard let self else { return }
            let ids = Library.shared.pinnedSplit(containing: favorite.id).map(\.ids) ?? [favorite.id]
            let pages = ids.compactMap(self.tabManager.bookmarkTab(for:))
            if !pages.isEmpty { self.tabManager.close(pages) }
        }
        sidebar.favorites.onMenu = { [weak self] favorite in
            guard let self else { return nil }
            return SidebarMenus.favoriteMenu(for: favorite, controller: self)
        }
        sidebar.favorites.onDragMove = { [weak self] _, point in
            guard let self, let window = self.window else { return false }
            if self.favoriteDragOrigin == nil { self.favoriteDragOrigin = self.tabManager.currentSpaceID }
            // Over the tab list, its rows make room for it as for one of their own; over another window's list, that
            // one's do.
            let picture = self.sidebar.favorites.carriedRowPicture
            let other = self.otherWindowForFavorite(at: point)
            if self.favoriteDropWindow !== other { self.favoriteDropWindow?.sidebar.list.externalHover(at: nil) }
            self.favoriteDropWindow = other
            other?.sidebar.list.externalHover(at: point, allowsPinned: true, picture: picture)
            let over = other == nil && !self.tabManager.isPrivate && self.isOverList(point)
            self.sidebar.list.externalHover(at: over ? point : nil, allowsPinned: true, picture: picture)
            self.favoriteSpring(at: other == nil ? window.convertPoint(fromScreen: point) : nil)
            self.sidebar.list.carryToEdge(at: other == nil ? point : nil)
            return over || other != nil
        }
        sidebar.favorites.onDrop = { [weak self] favorite, point, copying in
            guard let self, !self.tabManager.isPrivate, let window = self.window else { return (false, nil) }
            // With ⌥: a copy among the pinned tabs or the tabs, right where it was let go; the favorite stays.
            if copying {
                guard self.copyLandsFromFavorites(at: point) else { return (false, nil) }
                return (true, self.dropFavoriteCopy(favorite, at: point))
            }
            if let other = self.otherWindowForFavorite(at: point) {
                return (true, other.takeFavorite(favorite, from: self, at: point))
            }
            // Let go on a space's dot: it becomes a tab there, at the top, whichever space is showing.
            if let dot = self.sidebar.spaceDot(at: window.convertPoint(fromScreen: point)) {
                self.unfavoriteWithUndo(favorite.id, to: 0, in: dot)
                return (true, nil)
            }
            guard self.isOverList(point) else { return (false, nil) }
            return (true, self.dropFavorite(favorite, at: point))
        }
        sidebar.favorites.onDragEnd = { [weak self] cancelled in
            guard let self else { return }
            self.favoriteDropWindow?.sidebar.list.externalHover(at: nil)
            self.favoriteDropWindow = nil
            self.sidebar.list.externalHover(at: nil)
            self.favoriteSpring(at: nil)
            self.sidebar.list.carryToEdge(at: nil)
            self.sidebar.clearDropTargets()
            // Called off: back to the space it started in, as if it had never moved.
            if cancelled, let origin = self.favoriteDragOrigin { self.tabManager.showSpaceKeepingPage(origin) }
            self.favoriteDragOrigin = nil
            self.listDropFinished()
        }
        sidebar.favorites.copyLands = { [weak self] point in self?.copyLandsFromFavorites(at: point) ?? false }
        sidebar.favorites.onCopy = { [weak self] favorite, slot in
            guard let self, let source = self.copySource(ofPinned: favorite.id),
                  case .bookmark(let id) = self.copyWithUndo(source, to: .favorites(slot: slot)) else { return nil }
            return id
        }
        sidebar.favorites.onJoin = { [weak self] favorite, targetID, onRight in
            guard let self, !self.tabManager.isPrivate else { return }
            self.pageChange(String(localized: "Split View", comment: "Undo action name, shown in the Edit menu as Undo Split View.")) { [tabManager = self.tabManager] in
                Library.shared.joinFavorite(favorite, onto: targetID, onRight: onRight)
                tabManager.openBookmark(favorite)
            }
        }
        sidebar.favorites.onReorder = { [weak self] favorite, index in
            guard let self, !self.tabManager.isPrivate else { return }
            self.pageChange(String(localized: "Move Favorite", comment: "Undo action name, shown in the Edit menu as Undo Move Favorite.")) { Library.shared.moveFavorite(favorite.id, to: index) }
        }
        reloadFavorites()
        sidebar.currentSpaceID = tabManager.currentSpaceID
        sidebar.list.reload(animated: false)
        showSelectedTab()
        downloadsChanged()
        window.eventInterceptor = { [weak self] event in self?.intercept(event) ?? false }
        numberHints = NumberHints(controller: self)
    }

    required init?(coder: NSCoder) { fatalError() }

    static func defaultFrame() -> NSRect {
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = NSSize(width: min(Tokens.Metric.windowDefaultSize.width, screen.width - Tokens.Space.x16),
                          height: min(Tokens.Metric.windowDefaultSize.height, screen.height - Tokens.Space.x16))
        return NSRect(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2, width: size.width, height: size.height)
    }

    // MARK: Model changes

    private func tabManagerChanged(_ change: TabManager.Change) {
        switch change {
        case .structure:
            // Many at once (`TabManager.together`): once, when they're all done.
            if tabManager.isBatching { break }
            sidebar.list.reload(animated: window?.isVisible == true)
            // A favorite opened or closed: its tile shows it.
            reloadFavorites()
            numberHints?.placesChanged()
            desk.tabsChanged()
            // A playing tab closed in the background: Now Playing lets it go, and so does the mini player.
            updateNowPlaying()
            miniPlayer.tabsChanged()
            // A page came into the tab's split or left it: the chat names the pages that go with a question now.
            if root.showsChatPanel { root.chatPanel.panesChanged() }
        case .selection:
            if tabManager.selectedTab != nil { commandBar.pageArrived() }
            showSelectedTab()
            // An AI app's bar goes with the tab it's using.
            AgentControl.shared.refresh(self)
            // "Translating…" belongs to its tab: it goes on there quietly, and shows again when you're back.
            translationViewChanged()
        case .space:
            spaceChanged()
        case .content:
            updateNowPlaying()
            miniPlayer.soundChanged()
        }
        onStateChange?()
    }

    private var lastSpaceID: UUID?
    private var handoff: NSUserActivity?
    /// When this window last switched spaces, in seconds since the Mac started (as events have it).
    private var lastSpaceSwitch: TimeInterval = 0

    /// How long ago the spaces last moved here: a switch, or a swipe between them (its fingers or its momentum) or a
    /// scroll over the sidebar. Zero while fingers are on a swipe between spaces.
    var sinceSpacesMoved: TimeInterval {
        guard !sidebar.isSwipingSpaces else { return 0 }
        return max(0, ProcessInfo.processInfo.systemUptime - max(lastSpaceSwitch, sidebar.lastSwipeEventTime))
    }

    /// Whether the spaces have stayed still a moment (`MiniPlayer.restAfterSwitch`), no switch still on screen.
    var spacesRest: Bool { sinceSpacesMoved >= MiniPlayer.restAfterSwitch && !root.card.isSwitchingSpaces }

    /// Runs `work` once the spaces rest (`spacesRest`): work that holds the main thread for a while (a web view made,
    /// a page loading) never lands in a switch, its landing or a swipe.
    func whenSpacesRest(_ work: @escaping () -> Void) {
        guard spacesRest else {
            let wait = max(MiniPlayer.restAfterSwitch - sinceSpacesMoved, 0.1)
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in self?.whenSpacesRest(work) }
            return
        }
        work()
    }

    private func spaceChanged() {
        perfMark("spaceChanged begin")
        defer { perfMark("spaceChanged end") }
        lastSpaceSwitch = ProcessInfo.processInfo.systemUptime
        // The page kept for the next tab is for the last space's profile: one for this space's, once the spaces rest.
        if !tabManager.isPrivate { SparePage.prepareSoon(for: tabManager.profile) }
        let spaces = Library.shared.spaces
        let old = lastSpaceID
        let oldIndex = old.flatMap { id in spaces.firstIndex { $0.id == id } } ?? 0
        let newIndex = spaces.firstIndex { $0.id == tabManager.currentSpaceID } ?? 0
        // Only a drag needs a picture of the list: otherwise the old list itself slides away.
        let snapshot = sidebar.list.isDragging ? sidebar.listSnapshot() : nil
        // The empty page you leave for a page goes off it as a page does: kept as it looks now, before the next
        // space's look reaches it (`applySpaceColor`).
        if newIndex != oldIndex, old != nil, root.isEmpty, tabManager.selectedTab != nil { root.card.emptyPageLeaves() }
        #if DEBUG
        var marks: [(String, CFTimeInterval)] = [("start", CACurrentMediaTime())]
        func mark(_ name: String) { marks.append((name, CACurrentMediaTime())) }
        defer {
            mark("end")
            debugLog("spacechanged " + zip(marks.dropFirst(), marks).map { "\($0.0.0)=\(String(format: "%.1f", ($0.0.1 - $0.1.1) * 1000))" }.joined(separator: " "))
        }
        #else
        func mark(_ name: String) {}
        #endif
        // An address being edited was the last space's page's: it goes with the switch, as a click away would put it.
        if old != nil, old != tabManager.currentSpaceID, commandBar.isVisible, commandBar.mode == .editCurrent {
            commandBar.dismiss()
        }
        lastSpaceID = tabManager.currentSpaceID
        sidebar.currentSpaceID = tabManager.currentSpaceID
        sidebar.reloadSpaces(current: tabManager.currentSpaceID)
        mark("spaces")
        sidebar.transitionList(direction: CGFloat((newIndex - oldIndex).signum()), from: old, snapshot: snapshot)
        mark("list")
        // The page changes in step with the lists (`PageCardView.slideSpaces`), on one card: a split's or the Desk's
        // pages don't, and neither does a page leaving for a split: the split's panes are simply there, in their
        // places (`spaceSwitching`).
        let arrivesInSplit = tabManager.selectedTab.flatMap { tabManager.split(for: $0) } != nil
        // The chat docked beside the page there and not here, or here and not there: the pages' room changes with the
        // switch, as for a split's (`chatTakesOtherRoom`).
        let chatChanges = chatTakesOtherRoom(for: tabManager.selectedTab, space: tabManager.currentSpaceID)
        if newIndex != oldIndex, old != nil {
            spaceSwitching = true
            DispatchQueue.main.async { [weak self] in self?.spaceSwitching = false }
            // The panes a switch before this one left, still going: as strong as they still are noted, for the panes
            // this one leaves to go on from (`leavePanesWithSwitch`, which retires them as it starts).
            panesStillLeaving = root.leavingPanesShown
        }
        // A switch that changes the panes (into a split, out of one, from one to another): the panes you leave go off
        // the next space's as one, as the next space's are laid out under them (`leavePanesWithSwitch`).
        if newIndex != oldIndex, old != nil, root.tiles != nil || arrivesInSplit || chatChanges, !desk.isVisible, !sidebar.list.isDragging {
            let curve = sidebar.lastSlide ?? Tokens.Motion.spaceSwitch
            panesLeave = curve.duration * Tokens.Motion.debugSlowdown
            DispatchQueue.main.async { [weak self] in self?.panesLeave = nil; self?.panesStillLeaving = nil }
        } else {
            root.endPanesPeek()
            if newIndex != oldIndex, old != nil { root.retireLeavingPanes() }
        }
        if newIndex != oldIndex, old != nil, root.tiles == nil, !arrivesInSplit, !chatChanges, !desk.isVisible, !sidebar.list.isDragging {
            var curve = sidebar.lastSlide ?? Tokens.Motion.spaceSwitch
            #if DEBUG
            // KAVOOM_SLOW_ANIMATIONS: the page's change too, to look at it.
            curve = Tokens.Motion.Curve(duration: curve.duration * Tokens.Motion.debugSlowdown, bounce: curve.bounce, timing: curve.timing)
            #endif
            root.card.spaceSwitch = PageCardView.SpaceSwitch(direction: CGFloat((newIndex - oldIndex).signum()), curve: curve)
            // The bar's address changes with the page, from as far as a swipe had taken it.
            addressSwitch = (swipeLookShare ?? 0, curve)
            // Only for the page this switch brings: a switch that keeps the page (a favorite open in both) doesn't move it.
            DispatchQueue.main.async { [weak self] in
                self?.root.card.spaceSwitch = nil
                self?.addressSwitch = nil
            }
        } else if newIndex != oldIndex, old != nil, root.tiles == nil, !arrivesInSplit, chatChanges, !desk.isVisible, !sidebar.list.isDragging {
            // The chat open on one side only: the pages go as a split's do, one page each side all the same, so the
            // bar's address changes with the page, from as far as a swipe had taken it, as in any switch.
            addressSwitch = (swipeLookShare ?? 0, sidebar.lastSlide ?? Tokens.Motion.spaceSwitch)
            DispatchQueue.main.async { [weak self] in self?.addressSwitch = nil }
        }
        // The slide goes to Core Animation first, so it carries on from the fingers at once: the new color (and with
        // it light or dark, which restyles everything) follows a moment later, and the page after that (tens of
        // milliseconds of WebKit work). From here they run on their own, so a swipe never catches on that work.
        CATransaction.flush()
        mark("flush1")
        // No window-wide cross-fade on a switch: the list is already sliding in, and a fade through a picture of the
        // window would freeze that slide and ghost the traffic lights.
        applySpaceColor(animated: true, crossFadesMode: false)
        mark("color")
        desk.spaceChanged()
        CATransaction.flush()
        mark("flush2")
        // The pages left go on once they're off the screen (at once, where the switch leaves them on it).
        root.card.afterSwitch { [weak self] in self?.resumePages() }
        prepareSwipePictures()
    }

    /// Once a switch has settled, the pictures of the pages either side (a split's, each pane's) are made ahead, for a
    /// swipe's first step and for each page a switch brings to stand in its place until it has drawn; and the pages
    /// themselves are drawn ahead (`warmSpacesAhead`).
    private func prepareSwipePictures() {
        swipePictureWork?.cancel()
        // The pictures at once, on the next turn (made off the main thread): paging on through the spaces never
        // rests the 0.6 s below, and the next swipe's first step then drew the next page's picture itself, a stall
        // just as the fingers went on.
        DispatchQueue.main.async { [weak self] in self?.preparePicturesBeside() }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.warmSpacesAhead()
            self.preparePicturesBeside()
        }
        swipePictureWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    /// The pictures of the pages either side made ahead (`PeekPicture.prepareAhead`); ones made already are kept.
    private func preparePicturesBeside() {
        guard !tabManager.isPrivate else { return }
        let pictures = spacesBeside().flatMap { tabManager.panes(of: $0) }.compactMap(\.snapshot)
        PageCardView.PeekPicture.prepareAhead(pictures, colorSpace: window?.colorSpace?.cgColorSpace)
    }

    /// The tabs the spaces either side show, the next one's first.
    private func spacesBeside() -> [Tab] {
        let spaces = Library.shared.spaces
        guard let at = spaces.firstIndex(where: { $0.id == tabManager.currentSpaceID }) else { return [] }
        return [at + 1, at - 1].filter(spaces.indices.contains).compactMap { tabManager.selectedTab(in: spaces[$0].id) }
    }

    private var warmSpacesWork: DispatchWorkItem?

    /// The pages the spaces either side show, drawn ahead at the sizes they'd show at there, a split's each in its pane
    /// (`PageWarmer.keepForSpaces`): a switch to either finds them drawn and shows them at once, rather than once
    /// WebKit has drawn again a page out of the window a while (a few hundred milliseconds for a video site), its
    /// picture standing in meanwhile. Only once the spaces have rested (`MiniPlayer.restAfterSwitch`): a page coming
    /// into the window is WebKit work that would catch a swipe. Not in Low Power Mode, nor for a page held still.
    #if DEBUG
    /// Debug (`warmahead off`): no page of the spaces either side drawn ahead, to measure what that drawing costs.
    static var debugNoWarm = false
    private var warmsAhead: Bool { !Self.debugNoWarm }
    #else
    private var warmsAhead: Bool { true }
    #endif

    private func warmSpacesAhead() {
        warmSpacesWork?.cancel()
        guard window?.isVisible == true, !desk.isVisible, !PowerSaving.isOn, warmsAhead else { warmer.keepForSpaces([]); return }
        let still = sinceSpacesMoved
        guard still >= MiniPlayer.restAfterSwitch, !root.card.isSwitchingSpaces else {
            let work = DispatchWorkItem { [weak self] in self?.warmSpacesAhead() }
            warmSpacesWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + max(MiniPlayer.restAfterSwitch - still, 0.1), execute: work)
            return
        }
        var pages: [(tab: Tab, size: NSSize)] = []
        for tab in spacesBeside() {
            let panes = tabManager.panes(of: tab)
            let pair = tabManager.split(for: tab)
            // At the width they'll have there: beside their chat, if it's open on that tab.
            let sizes = root.pageSizes(for: panes.count > 1 && panes.count == pair?.count ? pair?.shape : nil, chatOpen: chatIsOpen(for: tab))
            for (page, size) in zip(panes, sizes) where canWarmAhead(page) { pages.append((page, size)) }
        }
        warmer.keepForSpaces(Array(pages.prefix(PageWarmer.spacesLimit)))
    }

    /// A page of another space that can be drawn ahead here: live and not held still, shown nowhere, and at no size
    /// of its own.
    private func canWarmAhead(_ tab: Tab) -> Bool {
        !tab.isClosed && tab.webView != nil && !tab.isFrozen && tabManager.mayShow(tab) && !tabManager.isShownElsewhere(tab)
            && tab.developerInEffect.size == nil && !tab.isInMiniPlayer && !tab.isInPageFullScreen
    }

    /// A favorite held over another space's dot opens that space after a beat, so it can be dropped among that
    /// space's tabs, as a tab can. Nil: the drag is over.
    private var favoriteSpringTarget: (space: UUID, work: DispatchWorkItem)?
    /// The space a favorite's drag started in, to go back to if it's called off.
    private var favoriteDragOrigin: UUID?
    private func favoriteSpring(at windowPoint: NSPoint?) {
        let hovered = windowPoint.flatMap { sidebar.spaceDot(at: $0) }
        guard hovered != favoriteSpringTarget?.space else { return }
        favoriteSpringTarget?.work.cancel()
        favoriteSpringTarget = nil
        guard let hovered else { return }
        Haptics.snap()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.tabManager.showSpaceKeepingPage(hovered) }
        }
        favoriteSpringTarget = (hovered, work)
        if hovered != tabManager.currentSpaceID { DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: work) }
    }

    private func isOverList(_ screenPoint: NSPoint) -> Bool {
        guard let window else { return false }
        let list = sidebar.list.enclosingScrollView ?? sidebar.list
        return list.convert(list.bounds, to: nil).contains(window.convertPoint(fromScreen: screenPoint))
    }

    /// The window showing where a favorite carried from here would land, when that's another window's list.
    private weak var favoriteDropWindow: BrowserWindowController?

    /// Another window whose list is in front at a screen point, to take a favorite carried from here. Never to or
    /// from a private window: its pages stay in it.
    private func otherWindowForFavorite(at screenPoint: NSPoint) -> BrowserWindowController? {
        guard !tabManager.isPrivate, let (controller, _) = SidebarListView.list(at: screenPoint), controller !== self,
              !controller.tabManager.isPrivate else { return nil }
        return controller
    }

    /// A favorite let go over this window's list: a pinned tab among the pinned ones (in a folder, if it's let go
    /// among a folder's pages), or a regular tab among the tabs, right where it was dropped. Returns its new row.
    func dropFavorite(_ favorite: Bookmark, at screenPoint: NSPoint) -> NSView? {
        let landing = sidebar.list.dropTarget(at: screenPoint, allowsPinned: true)
        let space = tabManager.currentSpaceID
        if landing.section == .bookmarks {
            pageChange(String(localized: "Pin Tab", comment: "Undo action name, shown in the Edit menu as Undo Pin Tab.")) {
                Library.shared.pinFavorite(favorite.id, in: space, at: landing.index)
                if let folder = landing.folder { Library.shared.moveBookmark(favorite.id, to: landing.index, in: space, folder: .some(folder)) }
            }
            return sidebar.list.row(forBookmark: favorite.id)
        }
        unfavoriteWithUndo(favorite.id, to: landing.index)
        let tabs = tabManager.tabs(in: space)
        return tabs.indices.contains(landing.index) ? sidebar.list.row(for: tabs[landing.index]) : nil
    }

    /// Where a favorite carried with ⌥ leaves a copy outside the grid: this window's tab list (not a private one's).
    func copyLandsFromFavorites(at screenPoint: NSPoint) -> Bool {
        !tabManager.isPrivate && otherWindowForFavorite(at: screenPoint) == nil && isOverList(screenPoint)
    }

    /// A favorite let go with ⌥ over this window's list: a copy of it among the pinned tabs (in a folder, if it's let
    /// go among a folder's pages) or the tabs, right where it was dropped. Returns the copy's row.
    func dropFavoriteCopy(_ favorite: Bookmark, at screenPoint: NSPoint) -> NSView? {
        let landing = sidebar.list.dropTarget(at: screenPoint, allowsPinned: true)
        guard let source = copySource(ofPinned: favorite.id) else { return nil }
        let place: SidebarListView.DropPlace = landing.section == .bookmarks ? .pinned(index: landing.index, folder: landing.folder)
            : .tabs(index: landing.index, parent: nil, group: nil)
        switch copyWithUndo(source, to: .list(place)) {
        case .tab(let id): return tabManager.tab(with: id).flatMap { sidebar.list.row(for: $0) }
        case .bookmark(let id): return sidebar.list.row(forBookmark: id)
        default: return nil
        }
    }

    /// A pinned page carried over from another window's list: its open pages come along (one already open here stays
    /// instead), it lands among the pinned tabs or the tabs right where it was dropped, and this window comes forward.
    func takePinned(_ bookmarkID: UUID, from source: BrowserWindowController, at screenPoint: NSPoint) -> NSView? {
        let ids = Library.shared.pinnedSplit(containing: bookmarkID).map(\.ids) ?? [bookmarkID]
        // Sharing windows have the same pages (#162): nothing to bring over.
        for id in ids where source.tabManager.store !== tabManager.store {
            if tabManager.bookmarkTab(for: id) != nil {
                if let live = source.tabManager.bookmarkTab(for: id) { source.tabManager.close(live) }
            } else if let live = source.tabManager.detachBookmarkTab(id) {
                tabManager.insertBookmarkTab(live, bookmarkID: id)
            }
        }
        let landing = sidebar.list.dropTarget(at: screenPoint, allowsPinned: true)
        let space = tabManager.currentSpaceID
        window?.makeKeyAndOrderFront(nil)
        if landing.section == .bookmarks {
            pageChange(String(localized: "Move Pinned Tab", comment: "Undo action name, shown in the Edit menu as Undo Move Pinned Tab.")) { Library.shared.moveBookmark(bookmarkID, to: landing.index, in: space, folder: .some(landing.folder)) }
            return sidebar.list.row(forBookmark: bookmarkID)
        }
        pageChange(String(localized: "Unpin Tab", comment: "Undo action name, shown in the Edit menu as Undo Unpin Tab.")) { [tabManager] in
            // Into this space first, so it comes down among the tabs you're looking at.
            Library.shared.moveBookmark(bookmarkID, to: Int.max, in: space)
            tabManager.unbookmark(bookmarkID, toIndex: landing.index)
        }
        let tabs = tabManager.tabs(in: space)
        return tabs.indices.contains(landing.index) ? sidebar.list.row(for: tabs[landing.index]) : nil
    }

    /// A favorite carried over from another window's Favorites: its open pages come along (one already open here
    /// stays instead), it lands as it would from this window's own, and this window comes forward.
    func takeFavorite(_ favorite: Bookmark, from source: BrowserWindowController, at screenPoint: NSPoint) -> NSView? {
        let ids = Library.shared.favoriteSplits.first { $0.contains(favorite.id) }.map(\.ids) ?? [favorite.id]
        for id in ids where source.tabManager.store !== tabManager.store {
            if tabManager.bookmarkTab(for: id) != nil {
                if let live = source.tabManager.bookmarkTab(for: id) { source.tabManager.close(live) }
            } else if let live = source.tabManager.detachBookmarkTab(id) {
                tabManager.insertBookmarkTab(live, bookmarkID: id)
            }
        }
        let row = dropFavorite(favorite, at: screenPoint)
        window?.makeKeyAndOrderFront(nil)
        return row
    }

    private func reloadFavorites() {
        // The tiles are the profile's of the space you're in.
        if let shown = favorites(of: tabManager.currentSpaceID) { sidebar.showFavorites(shown) }
        sidebar.needsLayout = true
    }

    /// A space's favorites: its profile's tiles, the one chosen there, and their tabs.
    func favorites(of space: UUID) -> SidebarFavorites? {
        // A private window shows no favorites.
        if tabManager.isPrivate { return SidebarFavorites(favorites: [], selectedID: nil, tabs: [:]) }
        let profile = Library.shared.profileID(ofSpace: space)
        let favorites = Library.shared.favorites(in: profile)
        let tabs = Dictionary(uniqueKeysWithValues: favorites.compactMap { favorite in tabManager.bookmarkTab(for: favorite.id).map { (favorite.id, $0) } })
        let chosen = tabManager.selectedTab(in: space)
        return SidebarFavorites(favorites: Library.shared.favoriteTiles(in: profile), selectedID: chosen?.isFavorite == true ? chosen?.bookmarkID : nil, tabs: tabs)
    }

    private func libraryChanged() {
        // The list and favorites reload once already: the tab manager hears the same change first and sends
        // `.structure` (`tabManagerChanged`).
        applySpaceColor(animated: true)
        sidebar.reloadSpaces(current: tabManager.currentSpaceID)
    }

    private func historyMenu(back: Bool) -> NSMenu? { Self.historyMenu(of: selectedWebView, back: back) }

    /// The pages behind or ahead of `webView`'s page, nearest first, for a right-click on Back or Forward.
    static func historyMenu(of webView: WKWebView?, back: Bool) -> NSMenu? {
        let items = historyPages(of: webView, back: back)
        guard !items.isEmpty else { return nil }
        let menu = NSMenu()
        for item in items {
            let entry = SidebarMenus.Item(String(item.title.prefix(60)), item.go)
            if let icon = SiteIcons.shownIcon(for: item.url, privateStore: (webView as? BrowserWebView)?.owner?.privateStore) {
                let small = icon.copy() as! NSImage
                small.size = NSSize(width: 16, height: 16)
                entry.image = small
            }
            menu.addItem(entry)
        }
        return menu
    }

    /// The pages behind or ahead of `webView`'s page, nearest first, in Kavoom's own menu under `button`, for Back or
    /// Forward held down.
    static func showHistory(of webView: WKWebView?, back: Bool, from button: NSView?) -> MenuPanel? {
        guard let button else { return nil }
        let items = historyPages(of: webView, back: back)
        guard !items.isEmpty else { return nil }
        let privateStore = (webView as? BrowserWebView)?.owner?.privateStore
        let entries = items.map { item in
            MenuPanel.Entry.item(MenuPanel.Item(title: String(item.title.prefix(60)),
                                                image: SiteIcons.shownIcon(for: item.url, privateStore: privateStore) ?? MenuPanel.placeholder,
                                                action: item.go))
        }
        return MenuPanel.show(entries, from: button, placement: .below)
    }

    /// The pages behind or ahead of `webView`'s page, nearest first, at most 15: its tab's whole history that way
    /// (`Tab.history`, the pages held behind or ahead of a page loaded ahead too), or the page's own without a tab.
    static func historyPages(of webView: WKWebView?, back: Bool) -> [(title: String, url: URL, go: () -> Void)] {
        guard let webView else { return [] }
        if let owner = (webView as? BrowserWebView)?.owner {
            return owner.history(back: back).map { page in (page.title, page.url, { [weak owner] in owner?.go(to: page) }) }
        }
        let list = webView.backForwardList
        return (back ? Array(list.backList.reversed()) : list.forwardList).prefix(15).map { item in
            (Tab.historyTitle(item.title, item.url), item.url, { [weak webView] in webView?.go(to: item) })
        }
    }

    /// Opens the space panel beside the sidebar (or closes it, if it's already showing that space).
    func openSpaceEditor(_ spaceID: UUID, anchor: NSView? = nil) {
        if !root.sidebarVisible && !root.isSidebarFloatingVisible { root.reveal(true) }
        previews.hide()
        SpaceEditorPanel.toggle(spaceID: spaceID, anchor: anchor, in: self)
    }

    /// While anything is being dragged in the space editor: the window shows that version of the space, unsaved.
    func previewSpace(_ draft: SpaceInfo) {
        sidebar.previewDotColor(draft.swatch, for: draft.id)
        guard draft.id == tabManager.currentSpaceID, !tabManager.isPrivate else { return }
        render(draft, animated: false)
    }

    @objc private func displayOptionsChanged() { applySpaceColor(animated: false) }

    /// Settings › Appearance › Address bar above the page: the sidebar's own back, forward, reload and address move
    /// to the bar above the page, or back. The same views, so everything that hangs from them follows; what was open
    /// from them is put away first. At once: a setting you change, not a layout you watch.
    @objc func placeAddress() {
        let above = BrowserRootView.addressAbovePage
        guard sidebar.holdsAddress == above else { return }
        if window?.isVisible == true { closeFloatingPanels() }
        sidebar.holdsAddress = !above
        if above {
            root.topBar.hold(buttons: sidebar.addressButtons, address: sidebar.address)
            showBarAddress(of: tabManager.selectedTab)
        }
        root.barHoldsAddress = above
        showTopBar()
    }

    /// Settings › Appearance › Sidebar on the right, or View › Move Sidebar to Right: the sidebar slides over to the
    /// other edge and the pages glide the other way. What was open beside the sidebar is put away first.
    @objc func placeSidebarSide() {
        let onRight = BrowserRootView.sidebarOnRight
        guard root.sidebarOnRight != onRight else { return }
        let shown = window?.isVisible == true
        if shown { closeFloatingPanels() }
        previews.hide()
        hideFloatingDownloads()
        switchingSides = true
        root.setSidebarOnRight(onRight, animated: shown)
        switchingSides = false
        layoutTrafficLights()
    }

    /// While the sidebar changes sides: the lights' room in its row follows at once, with no picture riding over.
    private var switchingSides = false

    /// Handoff, as in Safari: the web page you're on, offered to your iPhone, iPad or other Mac. Never a private
    /// window's, and never Kavoom's own pages or a local file.
    private func updateHandoff() {
        guard !tabManager.isPrivate, let url = tabManager.selectedTab?.url, ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
            handoff?.invalidate()
            handoff = nil
            return
        }
        if handoff == nil { handoff = NSUserActivity(activityType: NSUserActivityTypeBrowsingWeb) }
        handoff?.webpageURL = url
        handoff?.title = tabManager.selectedTab?.displayTitle
        if window?.isKeyWindow == true { handoff?.becomeCurrent() }
    }

    /// Whether the window shows a look partway to another space, mid-swipe.
    private var showsSwipeLook = false
    /// Everything that's the space's goes with the fingers, so a swipe let go of can land before the space is switched
    /// (`SidebarView.Landing`): the page or pages, the address and the window's color. Not the chat's room, the address in
    /// the sidebar, or light and dark, which change with the switch itself: after the landing, they'd be seen to come late.
    private var wholeLookFollows = false
    private func landsAsItIs(_ space: SpaceInfo, toward next: SpaceInfo) -> Bool {
        root.showsTopBar && Self.modeName(of: space) == Self.modeName(of: next)
    }
    /// Light or dark, as the window is in `space`.
    private static func modeName(of space: SpaceInfo) -> NSAppearance.Name? {
        switch space.readableAppearance {
        case "light": .aqua
        case "dark": .darkAqua
        default: NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua])
        }
    }
    /// How far that look has come, for the switch it lands on to go on from.
    private var swipeLookShare: CGFloat?
    /// Making the pictures for the next swipe, once a switch has settled (`prepareSwipePictures`).
    private var swipePictureWork: DispatchWorkItem?
    /// A switch between spaces under way, for the bar's address to change with the page: from how far, on what curve.
    private var addressSwitch: (from: CGFloat, curve: Tokens.Motion.Curve)?
    /// A switch between spaces under way: a split it brings or takes away is laid out at once (`showPages`). Its
    /// panes' frames moving would lay every one of their pages out again on each frame of the switch's landing.
    private(set) var spaceSwitching = false

    /// Mid-swipe: the window's look `share` of the way to `id`'s, as far as the fingers have pulled that space in. Nil
    /// or none of the way: the current space's own again, as when a swipe is called off.
    private func swipeLook(toward id: UUID?, share: CGFloat) {
        guard !tabManager.isPrivate else { return }
        let space = tabManager.currentSpace
        guard let id, id != space.id, share > 0, let next = Library.shared.space(id) else {
            resumePages()
            if showsSwipeLook { applySpaceColor(animated: true, crossFadesMode: false) }
            root.card.endPeek(animated: true)
            root.endPanesPeek(animated: true)
            root.endChatPeek(animated: true)
            root.topBar.peekTrailing(opacity: nil)
            swipeBarEnd = nil
            root.topBar.peekPage(url: nil, share: 0)
            miniPlayer.followSwipe(toward: nil, share: 0)
            swipeLookShare = nil
            GuidedTour.followSwipe(in: self, from: space, toward: nil, share: 0)
            return
        }
        wholeLookFollows = false
        // The page changes with the lists too, as far as they've come: a picture of the other space's page in, made
        // ahead (`prepareSwipePictures`), so following the fingers costs no frames.
        if !desk.isVisible, !showsCover {
            let spaces = Library.shared.spaces
            let way = (spaces.firstIndex { $0.id == id } ?? 0) - (spaces.firstIndex { $0.id == space.id } ?? 0)
            let tab = tabManager.selectedTab(in: id)
            // What ends the bar goes off with the page, where it would be otherwise there (worked out once a swipe).
            if swipeBarEnd?.space != id {
                swipeBarEnd = (id, root.showsTopBar && barEndChanges(to: tab, chatOpen: chatIsOpen(for: tab, space: id)))
            }
            root.topBar.peekTrailing(opacity: swipeBarEnd?.changes == true
                                     ? PageCardView.SpacePeek.look(at: share, onward: true).leaving.opacity : nil)
            let pair = tab.flatMap { tabManager.split(for: $0) }
            let chatThere = chatIsOpen(for: tab, space: id)
            if root.tiles != nil || pair != nil || chatTakesOtherRoom(for: tab, space: id) {
                // The panes differ there (a split there or here, or the chat beside them there and not here): each of
                // that space's pages in its place there, over the panes here (`BrowserRootView.peekPanes`); the bar and
                // a mini player stay as they are.
                root.card.endPeek(animated: false)
                let panes = tab.map { tabManager.panes(of: $0) } ?? []
                let pages = panes.isEmpty ? [(picture: NSImage?.none, ground: EmptyPage.ground(for: next, isPrivate: false), bar: NSColor?.none)]
                    : panes.map { (picture: $0.snapshot, ground: $0.pageColor ?? Tokens.Color.cardBackground, bar: $0.barColor) }
                root.peekPanes(toward: id, pages: pages, shape: panes.count == pair?.count ? pair?.shape : nil, share: share,
                               comesEmpty: panes.isEmpty, chatOpen: chatThere)
                // Only the chat differs: one page here, one there, and the bar's address and the mini player follow the
                // fingers as in any swipe; a split has its strips, and they stay as they are.
                let onePageEach = root.tiles == nil && pair == nil
                // The chat comes in or goes off with them, where it's open on one side only; coming, with that
                // space's conversation in it.
                if chatTakesOtherRoom(for: tab, space: id) {
                    if chatThere, !root.chatPeekComes { root.chatPanel.show(tab, owner: tab?.id ?? id) }
                    root.peekChat(comes: chatThere, share: share)
                } else {
                    root.endChatPeek(animated: true)
                }
                root.topBar.peekPage(url: onePageEach ? tab?.url : nil, share: onePageEach ? share : 0, towardEmpty: tab == nil)
                miniPlayer.followSwipe(toward: onePageEach ? tab : nil, share: onePageEach ? share : 0)
                swipeLookShare = onePageEach ? share : nil
                wholeLookFollows = !onePageEach && !chatTakesOtherRoom(for: tab, space: id) && landsAsItIs(space, toward: next)
            } else {
                root.endPanesPeek()
                root.endChatPeek(animated: true)
                if tab == nil, root.isEmpty {
                    // One empty page to another: no picture over it, its color goes with the window's, as far as the
                    // fingers have come (`showEmptyPage(of:toward:share:)`).
                    root.card.endPeek(animated: false)
                } else {
                    // A picture taken at another shape would show the page stretched and then jumping to the page as
                    // it lands: only its color, then (`pictureFits`).
                    root.card.peekSpace(direction: CGFloat(way.signum()), share: share,
                                        picture: tab?.snapshot.flatMap { root.card.pictureFits($0) ? $0 : nil },
                                        ground: tab?.pageColor ?? EmptyPage.ground(for: next, isPrivate: false),
                                        barColor: tab?.barColor, comesEmpty: tab == nil)
                }
                root.topBar.peekPage(url: tab?.url, share: share, towardEmpty: tab == nil)
                miniPlayer.followSwipe(toward: tab, share: share)
                swipeLookShare = share
                wholeLookFollows = landsAsItIs(space, toward: next)
            }
        }
        if !showsSwipeLook { standPagesStill() }
        showsSwipeLook = true
        let (color, end) = root.paint(space, toward: next, share: share)
        root.sidebarContainer.tint = color
        root.sidebarContainer.gradient = end.map { ($0, share < 0.5 ? space.gradientAngle : next.gradientAngle) }
        let t = Double(min(share, 1))
        root.sidebarContainer.grain = (space.grain ?? 0) * (1 - t) + (next.grain ?? 0) * t
        root.sidebarContainer.seeThrough = Self.sidebarSeeThrough(space) * (1 - t) + Self.sidebarSeeThrough(next) * t
        root.sidebarContainer.glassTint = (space.glassTint ?? GlassTint.standard) * (1 - t) + (next.glassTint ?? GlassTint.standard) * t
        let tabThere = tabManager.selectedTab(in: id)
        // Toward a page, the empty page here goes off it as a page would (`PageCardView.peekSpace`), in its own color.
        root.showEmptyPage(of: space, toward: next, share: tabThere == nil ? share : 0)
        // A new tab's page and the bar on it too, the whole way.
        root.card.setNewTabGround(SpaceInfo.mix(EmptyPage.ground(for: space, isPrivate: false), EmptyPage.ground(for: next, isPrivate: false), by: share), animated: false)
        paintTopBar()
        // The fields' panels on the way only where one shows: each one's glass worked out again on every step of
        // the fingers was most of what a swipe's steps cost. One out of sight takes its own space's color (nil).
        let fields = [root.card.newTabPage.field, root.emptyField.field]
        let seen = fields.filter { $0.window != nil && !$0.isHiddenOrHasHiddenAncestor && $0.alphaValue > 0 }
        let panel = seen.isEmpty && !commandBar.isVisible ? nil
            : SpaceInfo.mix(Brand.Theme.of(space).panel, Brand.Theme.of(next).panel, by: share)
        for field in fields { field.panelColor = seen.contains { $0 === field } ? panel : nil }
        commandBar.showPanelColor(panel)
        GuidedTour.followSwipe(in: self, from: space, toward: next, share: share)
    }

    #if DEBUG
    /// Testing builds: `standstill off` lets pages go on drawing under a swipe, to compare.
    static var debugStandsStill = true
    #endif

    /// The pages a swipe is taking away, drawing nothing new meanwhile (`Tab.standStill`).
    private var stillPages: [BrowserWebView] = []
    private var resumeWork: DispatchWorkItem?
    /// The longest they stand still, for fingers that stay on halfway: a page you go on looking at goes on.
    private static let longestStill: TimeInterval = 1.5

    /// The fingers have set off for another space: the pages here stand still until they're home again or gone.
    private func standPagesStill() {
        resumePages()
        #if DEBUG
        guard Self.debugStandsStill else { return }
        #endif
        // After the swipe's first step, which has enough to do.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.showsSwipeLook, self.sidebar.isSwipingSpaces, let tab = self.tabManager.selectedTab else { return }
            self.stillPages = self.tabManager.panes(of: tab).compactMap { $0.standStill() }
            guard !self.stillPages.isEmpty else { return }
            let work = DispatchWorkItem { [weak self] in self?.resumePages() }
            self.resumeWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.longestStill, execute: work)
        }
    }

    func resumePages() {
        resumeWork?.cancel()
        resumeWork = nil
        let pages = stillPages
        stillPages = []
        for page in pages { page.standStill(false) }
    }

    /// How see-through the slid-out sidebar is: the space's own See-through, even while the window stays solid.
    static func sidebarSeeThrough(_ space: SpaceInfo) -> Double { max(space.seeThrough, space.asShown.seeThrough) }

    private func applySpaceColor(animated: Bool, crossFadesMode: Bool = true) {
        showsSwipeLook = false
        lastSpaceID = tabManager.currentSpaceID
        render(tabManager.currentSpace, animated: animated, crossFadesMode: crossFadesMode)
    }

    /// Draws the window for a space: its mode, color, gradient, how see-through it is, and grain.
    private func render(_ space: SpaceInfo, animated: Bool, crossFadesMode: Bool = true) {
        let (color, end) = root.paint(space, isPrivate: tabManager.isPrivate, animated: animated, crossFadesMode: crossFadesMode)
        root.sidebarContainer.tint = color
        root.sidebarContainer.gradient = end.map { ($0, space.gradientAngle) }
        root.sidebarContainer.grain = tabManager.isPrivate ? 0 : space.grain ?? 0
        root.sidebarContainer.windowGlass = root.windowGlass
        root.sidebarContainer.seeThrough = tabManager.isPrivate ? 0 : Self.sidebarSeeThrough(space)
        root.sidebarContainer.glassTint = tabManager.isPrivate ? nil : space.glassTint
        root.sidebarContainer.tintHue = space.isNeutral ? nil : space.baseHue
        root.showEmptyPage(of: space, isPrivate: tabManager.isPrivate, animated: animated)
        root.card.setNewTabGround(EmptyPage.ground(for: space, isPrivate: tabManager.isPrivate), animated: animated)
        paintTopBar()
        // The search field on a new tab's page, and the bar open there, in this space's colors too.
        for field in [root.card.newTabPage.field, root.emptyField.field] { field.refreshTheme(animated: animated) }
        commandBar.refreshTheme(animated: animated && commandBar.isVisible)
    }

    /// A switch between spaces that changes the panes, for the page it brings: the length of the whole switch.
    private var panesLeave: TimeInterval?
    /// How strong the panes a switch before this one left still were as this one started (`leavingPanesShown`).
    private var panesStillLeaving: Float?

    /// The panes you leave in a switch that changes them go off the next space's as one, each page live in its place
    /// (`BrowserRootView.leavePanes`), from as far as a swipe's look had got; each page coming stands as its picture
    /// until it has drawn, as a page alone does in a switch. Taken just before the next space's panes are laid out
    /// (`showPages`), so the two go to the screen together: the panes left without their pages never show.
    private func leavePanesWithSwitch(covered: Bool = false) {
        guard let whole = panesLeave else { return }
        panesLeave = nil
        // Back before a switch's fade is done, these were only as strong as that had left them: they go on from there,
        // not from whole.
        let shown = min(root.panesPeekLeaving ?? 1, 1 - (panesStillLeaving ?? 0))
        panesStillLeaving = nil
        // Under Settings or History, they weren't seen: nothing of them goes off the next space's, only the cover does.
        root.leavePanes(whole: whole, from: covered ? 0 : shown)
        root.paneCards.forEach { $0.comesWithSwitch = true }
        DispatchQueue.main.async { [weak self] in self?.root.paneCards.forEach { $0.comesWithSwitch = false } }
    }

    /// Pages are made as they show again (`holdsPage`). Before a link is opened in the window, whose tab then takes the
    /// place of the one that waited: that one loads when you go to it, as every other tab that came back.
    func stopHoldingPage() { holdsPage = false }

    /// The page of the tab you're on, if it's still to be made (`holdsPage`).
    func showHeldPage() {
        holdsPage = false
        guard owesPage else { return }
        shownTab = nil
        showSelectedTab()
    }

    private func showSelectedTab() {
        perfMark("showSelectedTab")
        owesPage = holdsPage
        previews.hide()
        settleUnseenPages()
        // Settings or History over the pages as the space changes: they go off the next space's pages as the page you
        // leave would, and the page under them, which wasn't seen, doesn't go too.
        let coverGoesWithSwitch = showsCover && spaceSwitching
        leavePanesWithSwitch(covered: coverGoesWithSwitch)
        let tab = tabManager.selectedTab
        // The site panel describes one page; another tab coming forward takes it away.
        if SitePanel.isOpen(in: window), SitePanel.shown?.describes(tab) == false { SitePanel.closeCurrent() }
        updateHandoff()
        let cameForward = tab !== shownTab
        // Another tab, the space and the window as they are: its page comes in softly over the one you were on. Said before
        // anything takes that one away (the mini player its video, `MiniPlayer.switched`).
        root.card.comesSoftly = cameForward && changesSoftly(to: tab)
        defer { root.card.comesSoftly = false }
        if tab !== shownTab {
            // Another page coming forward (a tab chosen from the keyboard, ⌘T, a link from another app, another
            // space) comes out from under Settings or History, rather than changing out of sight behind them.
            closeCover(withSwitch: coverGoesWithSwitch)
            if coverGoesWithSwitch { root.paneCards.forEach { $0.leavesUnseen = true } }
            // The page left behind gets its picture as it goes: the next swipe's, made ahead once it has.
            prepareSwipePictures()
            // A peek is a look from the page you were on: going to another tab or space puts it away.
            peek.close()
            // Reader stays over its pane when you click into the other half of the split; anywhere else, it goes.
            let readerStillShown = readerTab != nil && (tab.map { tabManager.partners(of: $0) } ?? []).contains { $0 === readerTab }
            if !readerStillShown { closeReader() }
            // A video playing in a page you're leaving follows you in the mini player; coming back puts it in its page.
            let before = root.paneCards.enumerated().compactMap { i, card in i == 0 || !card.isHidden ? card.webView : nil }
                .compactMap { ($0 as? BrowserWebView)?.owner }
            miniPlayer.switched(from: before, to: tab.map { tabManager.panes(of: $0) } ?? [])
            shownTab = tab
            selectedTabToken = tab?.changed.observe { [weak self] change in self?.selectedTabChanged(change) }
            if !holdsPage, let tab, !tabManager.isShownElsewhere(tab), case let webView = tab.ensureWebView(), window?.isKeyWindow == true {
                // After `showPages`, which closes a new tab's bar this tab leaves behind.
                DispatchQueue.main.async { [weak self] in
                    // With the page in its card: one still to come in (`PageCardView.bringPageIn`) can't take the keyboard.
                    self?.root.card.whenPageIsIn { [weak self] in
                        guard let self, !self.commandBar.isVisible, self.selectedTab === tab else { return }
                        self.window?.makeFirstResponder(webView)
                    }
                }
            }
        }
        // A switch between spaces: what's seen changing (the page, its address, the bar's color) goes first, and to
        // Core Animation at once; the rest waits a turn of the run loop, so the landing never holds the window still
        // in one long piece, and a swipe begun right after is followed from its first step.
        let switching = addressSwitch != nil || spaceSwitching
        // The chat beside the page is the tab's own: another tab, another conversation, open or closed as that tab
        // left it, and the pages laid out for it from the start (before `showPages`), so none is ever drawn at the
        // other width: a tab chosen is simply there, the chat with it. In a switch between spaces the next space's
        // layout is there at once, its pages at their own width (drawn ahead at it, `warmSpacesAhead`; the swipe
        // showed them so, `peekPanes`) under the panes going off as one (`leavePanesWithSwitch`), and the chat comes
        // or goes with them, from as far as the swipe had brought it.
        let whole = (sidebar.lastSlide ?? Tokens.Motion.spaceSwitch).duration * Tokens.Motion.debugSlowdown
        if switching { swipeBarEnd = nil }
        // The address's buttons and pins are the next page's at once, through the rest of the landing below.
        if switching { sidebar.address.changesAtOnce = true }
        // An empty page's switch takes the bar's address off over the whole of it (`TopBarView.showsAddress`).
        root.topBar.addressFadeLength = switching ? whole : nil
        defer { root.topBar.addressFadeLength = nil }
        // What ends the bar over the page is otherwise there (the chat beside the page there and not here, other
        // extensions pinned), or a swipe has it going: it goes off and comes in with the pages.
        if switching, root.showsTopBar,
           root.topBar.trailingPeek != nil || barEndChanges(to: tab, chatOpen: chatIsOpen(for: tab)) {
            root.topBar.crossfadeTrailingWithSwitch(length: PageCardView.leavingFade(whole: whole))
        }
        if chatOwner != shownChatOwner {
            shownChatOwner = chatOwner
            let chatOpen = chatIsOpen(for: tab)
            let changes = chatOpen != root.showsChatPanel
            if switching, changes, !chatOpen { root.chatGoesWithSwitch(whole: whole) }
            if chatOpen { root.chatPanel.show(tab, owner: chatOwner) }
            if changes {
                let wasTyping = root.madeChatPanel?.isTyping == true
                root.setChatShown(chatOpen, animated: false, laysOutNow: false)
                if wasTyping, !chatOpen, let webView = tab?.webView { window?.makeFirstResponder(webView) }
                pagesRoomChanged()
                if switching, chatOpen { root.chatComesWithSwitch(whole: whole) }
            }
        }
        // A swipe's look of the chat that this landing didn't take up goes.
        root.endChatPeek(animated: false)
        perfMark("sst before pages")
        showPages()
        if coverGoesWithSwitch { root.paneCards.forEach { $0.leavesUnseen = false } }
        if cameForward { keepPreviousPageWarm() }
        sidebar.update(tab: tab)
        perfMark("sst sidebar")
        showBarAddress(of: tab)
        perfMark("sst address")
        // The ink turns where the band's color passes the middle: early, on the drawer's curve (`PageCardView.refreshGround`).
        // With another tab's page the card says when (`PageCardView.barGoesWithTab`).
        paintTopBar(inkFade: switching ? Tokens.Motion.spaceFade * Tokens.Motion.debugSlowdown * 0.35 : nil)
        guard switching else { finishShowingSelectedTab(tab); return }
        // To Core Animation now, as the lists' slide went: the page's change, its address and the bar start with the
        // lists, rather than waiting on the rest and then jumping ahead.
        perfMark("sst bar")
        CATransaction.flush()
        perfMark("sst flushed")
        DispatchQueue.main.async { [weak self, weak tab] in
            guard let self else { return }
            defer {
                self.sidebar.address.changesAtOnce = false
                // What ends the bar is the next page's now: in it comes.
                self.root.topBar.trailingComesWithSwitch()
            }
            guard self.tabManager.selectedTab === tab else { return }
            self.finishShowingSelectedTab(tab)
        }
    }

    /// Whether the page of `tab`, just chosen, comes in over the one shown (`PageCardView.comesSoftly`): each alone in the
    /// window, the space the same, with nothing over the pages and the chat beside both or neither (the page is another width
    /// with it). The card itself says which pages can.
    private func changesSoftly(to tab: Tab?) -> Bool {
        guard let tab, shownTab?.isClosed == false, !holdsPage, addressSwitch == nil, !spaceSwitching,
              !showsCover, readerTab == nil, root.tiles == nil, window?.isVisible == true else { return false }
        return tabManager.split(for: tab) == nil && tabManager.mayShow(tab) && chatIsOpen(for: tab) == root.showsChatPanel
    }

    /// The rest of a tab coming forward, after its page and address: the sidebar's rows, the favorites, the title,
    /// the extensions' buttons, the mini player and the rest.
    private func finishShowingSelectedTab(_ tab: Tab?) {
        perfMark("finishShowingSelectedTab")
        // Shown in a pane some other way (split beside the page you're on): the mini player lets it go.
        miniPlayer.tabsChanged()
        // Back on the tab whose video went to the mini player: return it to the page.
        AutoPictureInPicture.shared.reconsider()
        // A collapsed pinned section and a folded tab group (#209) show the current tab, so they update with the
        // selection.
        let space = tabManager.currentSpaceID
        if sidebar.isHandingOff {
            // The list on screen is the one a switch is taking away: the one coming in is brought up to date as it
            // lands (`SidebarView.endHandOff`), and refreshing every row of this one now was work in the switch's
            // first frames for nothing.
        } else if SidebarListView.isCollapsed(space) || tabManager.groups(in: space).contains(where: { !$0.isOpen }) {
            sidebar.list.reload(animated: true)
        } else {
            sidebar.list.refreshRows()
        }
        reloadFavorites()
        sidebar.address.setCapture(camera: tab?.isUsingCamera ?? false, microphone: tab?.isUsingMicrophone ?? false)
        // The window's title (the Window menu, Mission Control) once the spaces rest, and after the mini player has
        // started then: AppKit lays the title bar out again and rebuilds the Window menu for each new title, a few
        // milliseconds in the middle of a switch for something no one sees there. The page accessibility clients are
        // told of at once.
        if spacesRest {
            updateWindowTitle()
        } else {
            window?.setAccessibilityDocument(tab?.url?.absoluteString)
            DispatchQueue.main.asyncAfter(deadline: .now() + MiniPlayer.restAfterSwitch + 0.1) { [weak self] in
                self?.whenSpacesRest { self?.updateWindowTitle() }
            }
        }
        refreshExtensionActions()
        updateNowPlaying()
        offerWebStoreExtension()
        updateReaderButton()
        updateTranslateButton()
        mediaOffer.update()
        findBar.pageChanged()
        perfMark("finishShowing end")
    }

    /// What the profile you're in decided about its extensions: the menus and the pins by the address are about those.
    private var installs: ExtensionInstalls { tabManager.profile.installs }

    /// Where an extension may read and change pages, Chrome's three choices.
    private func siteAccessItem(for id: String) -> NSMenuItem {
        let item = NSMenuItem(title: String(localized: "Site Access", comment: "Submenu of an extension's menu: which sites the extension may read and change."), action: nil, keyEquivalent: "")
        item.image = Tokens.Symbol.image("globe")
        let menu = NSMenu()
        menu.autoenablesItems = false
        let installs = installs
        let access = installs.siteAccess(id)
        let tab = tabManager.selectedTab
        let site = ContentBlocker.site(of: tab?.url)
        let all = SidebarMenus.Item(String(localized: "On All Sites", comment: "Site Access choice: the extension works on every site.")) { installs.setSiteAccess(id, .all); tab?.reload() }
        all.state = access == .all && !tabManager.profile.extensions.asksForSitesOnlyOptionally(id) ? .on : .off
        let click = SidebarMenus.Item(String(localized: "When You Click It", comment: "Site Access choice: the extension works on a site only after its button is clicked.")) { installs.setSiteAccess(id, .click, sites: []); tab?.reload() }
        click.state = access == .click ? .on : .off
        menu.addItem(all)
        menu.addItem(click)
        if let site {
            let sites = access == .sites ? installs.accessSites(id) : []
            let listed = sites.contains(site)
            let only = SidebarMenus.Item(access == .sites ? String(localized: "On \(site)", comment: "Site Access choice: the extension works on this site, one of the sites listed for it. The site is a domain.")
                                                                 : String(localized: "Only on \(site)", comment: "Site Access choice: the extension works only on this site. The site is a domain.")) {
                let next = listed ? sites.filter { $0 != site } : sites + [site]
                installs.setSiteAccess(id, .sites, sites: next)
                tab?.reload()
            }
            only.state = listed ? .on : .off
            menu.addItem(.separator())
            menu.addItem(only)
            // Turned off from the high energy notice: choosing it turns it back on.
            if installs.offSites(id).contains(site) {
                let off = SidebarMenus.Item(String(localized: "Off on \(site)", comment: "Site Access choice, checked: the extension is turned off on this site. Choosing it turns it back on there. The site is a domain.")) {
                    installs.setOff(id, on: site, false)
                    tab?.reload()
                }
                off.state = .on
                menu.addItem(off)
            }
            if access == .sites {
                for other in sites where other != site {
                    let entry = SidebarMenus.Item(String(localized: "On \(other)", comment: "Site Access choice: the extension works on this site, one of the sites listed for it. The site is a domain.")) { installs.setSiteAccess(id, .sites, sites: sites.filter { $0 != other }) }
                    entry.state = .on
                    menu.addItem(entry)
                }
            }
        }
        item.submenu = menu
        return item
    }

    /// What you can change for the site you're on: right-click the address.
    /// Clearing can't be taken back, so it asks first, even for the cache, which only costs a slower first load.
    func confirmClearCache() {
        // The profile you're in when you ask; a private window's own store.
        let store = tabManager.privateStore ?? tabManager.profile.store
        let only = ProfileSheets.onlyNote(tabManager.isPrivate ? nil : tabManager.profile.id)
        ConfirmSheet.show(in: root.overlay, title: String(localized: "Clear the cache for every site?", comment: "Title of the sheet that asks before clearing every site's cache."),
                          message: Words.sentences(String(localized: "Pages load a little slower the first time you open them again. You stay signed in.", comment: "Message of the sheet that asks before clearing every site's cache."), only),
                          confirmTitle: String(localized: "Clear Cache", comment: "Button that clears the cache, in the sheet that asks first."), destructive: false) { [weak self] confirmed in
            guard confirmed else { return }
            Task { @MainActor in
                await WebsiteData.clear(.cache, in: store)
                if let self { Toast.show(String(localized: "Cache cleared", comment: "Toast after every site's cache is cleared."), symbol: "arrow.clockwise", duration: 2, in: self) }
            }
        }
    }

    /// Signing out of every site is a big step, so it asks first.
    func confirmClearCookies() {
        // The profile you're in when you ask; a private window's own store.
        let store = tabManager.privateStore ?? tabManager.profile.store
        let only = ProfileSheets.onlyNote(tabManager.isPrivate ? nil : tabManager.profile.id)
        ConfirmSheet.show(in: root.overlay, title: String(localized: "Clear cookies for every site?", comment: "Title of the sheet that asks before clearing every site's cookies."),
                          message: Words.sentences(String(localized: "You’ll be signed out of every site. Your passwords, pinned tabs and history stay.", comment: "Message of the sheet that asks before clearing every site's cookies."), only),
                          confirmTitle: String(localized: "Clear Cookies", comment: "Button that clears cookies, in the sheet that asks first."), destructive: true) { [weak self] confirmed in
            guard confirmed else { return }
            Task { @MainActor in
                await WebsiteData.clear(.cookies, in: store)
                self?.tabManager.selectedTab?.reload()
                if let self { Toast.show(String(localized: "Cookies cleared. You’re signed out everywhere.", comment: "Toast after every site's cookies are cleared."), symbol: "trash", duration: 2.4, in: self) }
            }
        }
    }

    /// Clears one site's cache or cookies, then loads its page again: from Site Controls' ⋯ menu, View › Developer
    /// and the command bar, which all ask the same way. Only a web site has a cache and cookies of its own.
    func confirmClear(_ kind: WebsiteData.Kind, of tab: Tab) {
        Self.confirmClear(kind, of: tab, over: root.overlay) { [weak self] text in
            if let self { Toast.show(text, symbol: "checkmark.circle", in: self) }
        }
    }

    /// The sheet over `overlay` that asks before clearing one site's cache or cookies, then clears them; `done` says
    /// what was cleared. A browser window's, and Kavoom Mini's (#225).
    static func confirmClear(_ kind: WebsiteData.Kind, of tab: Tab, over overlay: NSView, done: @escaping @MainActor (String) -> Void) {
        guard let url = tab.url, ["http", "https"].contains(url.scheme?.lowercased() ?? ""), let site = ContentBlocker.site(of: url) else { return }
        let cookies = kind == .cookies
        let message = cookies ? String(localized: "You’ll be signed out of \(site). Other sites aren’t touched.", comment: "Message of the sheet that asks before clearing one site's cookies.")
                              : String(localized: "It loads a little slower the first time. You stay signed in.", comment: "Message of the sheet that asks before clearing one site's cache.")
        ConfirmSheet.show(in: overlay,
                          title: cookies ? String(localized: "Clear cookies for \(site)?", comment: "Title of the sheet that asks before clearing one site's cookies. The site is a domain, like example.com.")
                                         : String(localized: "Clear the cache for \(site)?", comment: "Title of the sheet that asks before clearing one site's cache. The site is a domain, like example.com."),
                          message: Words.sentences(message, tab.isDevelopment ? Self.everyPortNote(for: url, site: site) : nil),
                          confirmTitle: cookies ? String(localized: "Clear Cookies", comment: "Button that clears cookies, in the sheet that asks first.")
                                                : String(localized: "Clear Cache", comment: "Button that clears the cache, in the sheet that asks first."), destructive: cookies) { [weak tab] confirmed in
            guard confirmed, let tab else { return }
            Task { @MainActor in
                await WebsiteData.clear(kind, site: site, in: tab.privateStore ?? tab.profile.store)
                tab.reload()
                done(kind == .cache ? String(localized: "Cache cleared for \(site)", comment: "Toast after one site's cache is cleared. The site is a domain, like example.com.")
                                    : String(localized: "Cookies cleared for \(site)", comment: "Toast after one site's cookies are cleared. The site is a domain, like example.com."))
            }
        }
    }

    /// Added to that sheet on a development tab whose address has a port of its own (a development server): what
    /// a site keeps is kept for its host, so clearing localhost:3000 clears every other project on localhost too.
    /// `site`: the site as the sheet names it.
    static func everyPortNote(for url: URL, site: String) -> String? {
        guard let port = url.port, port != (url.scheme?.lowercased() == "https" ? 443 : 80) else { return nil }
        return String(localized: "That’s every port of \(site), not only \(String(port)).", comment: "Added to the message of the sheet that asks before clearing one site's cache or cookies, on a development site whose address has a port, like localhost:3000. The first placeholder is the site, the second the port's number.")
    }

    private var offeredExtensionID: String?

    /// On an extension's Chrome Web Store page, offers to add it to Kavoom (the store's own button only works in Chrome).
    private func offerWebStoreExtension() {
        guard #available(macOS 15.4, *) else { return }
        let id = ExtensionStore.webStoreID(from: tabManager.selectedTab?.url)
        guard id != offeredExtensionID else { return }
        if offeredExtensionID != nil { WebStoreOffer.hide() }
        offeredExtensionID = id
        guard let id, !installs.isInstalled(id) else { return }
        // Shown once the page has its title, so the bar can name the extension, and only where the store's own
        // button hasn't taken over (WebStoreButton): the bar stays for a store page that no longer asks it.
        DispatchQueue.main.asyncAfter(deadline: .now() + WebStoreButton.grace) { [weak self] in
            guard let self, self.offeredExtensionID == id, !WebStoreButton.isEngaged(self.selectedWebView, for: id) else { return }
            WebStoreOffer.show(id, in: self)
        }
    }

    /// The store's own button asked about the listing on screen: the bar over it steps aside.
    func webStoreButtonTookOver(_ id: String) {
        guard offeredExtensionID == id else { return }
        WebStoreOffer.hide()
    }

    /// The store's own button: Kavoom's usual download, review sheet and toasts, then whether it went in.
    func installExtensionFromStore(_ id: String) async -> Bool {
        await withCheckedContinuation { done in
            var finished = false
            installExtension(id, also: { stage in
                guard !finished else { return }
                switch stage {
                case .added: finished = true; done.resume(returning: true)
                case .failed, .cancelled: finished = true; done.resume(returning: false)
                case .downloading, .reviewing, .adding: break
                }
            })
        }
    }

    /// Adding from the store: verify the package, show what it can do, install only once confirmed.
    enum InstallStage {
        case downloading, reviewing, adding, added(String), failed(String), cancelled
        var isReviewing: Bool { if case .reviewing = self { true } else { false } }
    }

    /// Installs from the store: verify the package, show its permissions, install once confirmed. `progress` gets each
    /// stage (the store bar); without it, toasts show them. `also` gets stages alongside toasts (the store button waits
    /// on it). `into`: the sheet's starting profile when not the window's (from Settings).
    func installExtension(_ id: String, into chosenProfile: Profile? = nil, progress: ((InstallStage) -> Void)? = nil, also: ((InstallStage) -> Void)? = nil) {
        guard #available(macOS 15.4, *) else { also?(.failed("")); return }
        // The profile you were in when you asked: it's added there, wherever you are by the time it's ready.
        let profile = chosenProfile ?? tabManager.profile
        let report: (InstallStage) -> Void = { [weak self] stage in
            also?(stage)
            if let progress { progress(stage); return }
            guard let self else { return }
            switch stage {
            case .downloading: Toast.show(String(localized: "Downloading extension…", comment: "Toast while an extension downloads from the Chrome Web Store."), symbol: "arrow.down.circle", duration: 3600, in: self)
            case .reviewing, .cancelled: Toast.hide(in: self)
            case .adding: Toast.show(String(localized: "Adding…", comment: "Toast while an extension is being added."), symbol: "arrow.down.circle", duration: 3600, in: self)
            case .added(let name): Toast.show(String(localized: "Added \(name)", comment: "Toast after an extension is added. The name is the extension's."), symbol: "checkmark.circle", duration: 2, in: self)
            case .failed(let message): Toast.show(message, symbol: "exclamationmark.triangle", duration: 4, in: self)
            }
        }
        report(.downloading)
        Task { [weak self] in
            let result = await ExtensionStore.prepareInstall(id)
            guard let self else { return }
            switch result {
            case .failure(let error):
                report(.failed(error.message))
            case .success(let prepared):
                report(.reviewing)
                let info = prepared.extensionInfo
                let content = ExtensionSheet.Content(
                    icon: info.icon(for: NSSize(width: 40, height: 40)),
                    title: info.displayName.map { String(localized: "Add \($0)?", comment: "Title of the sheet that asks before adding an extension. The name is the extension's.") }
                        ?? String(localized: "Add this extension?", comment: "Title of the sheet that asks before adding an extension that has no name."),
                    subtitle: String(localized: "Version \(prepared.version), from the Chrome Web Store", comment: "Under the title of the sheet that asks before adding an extension."),
                    heading: String(localized: "It will be able to", comment: "Heading over the list of what an extension can do, in the sheet that asks before adding it."),
                    report: prepared.report,
                    confirm: String(localized: "Add Extension", comment: "Button that adds the extension, in the sheet that asks first."),
                    cancel: String(localized: "Cancel", comment: "Button that closes a sheet without doing anything."))
                // With more than one profile, the sheet says which it's added to, and lets you choose another.
                let profiles = Library.shared.profiles
                var asked = content
                if profiles.count > 1 {
                    asked.destination = ExtensionSheet.Destination(
                        label: String(localized: "Add to", comment: "Label in the sheet that asks before adding an extension, before the choice of the profile it's added to."),
                        options: ProfileChoice.options(profiles),
                        selected: profiles.firstIndex { $0.id == profile.id } ?? 0)
                }
                var sheet: ExtensionSheet?
                sheet = ExtensionSheet.present(asked, in: self, onConfirm: {
                    let chosen = sheet.map { $0.destinationIndex }.flatMap { profiles.indices.contains($0) ? profiles[$0] : nil }
                    // The profile chosen, held while the extension goes into it so it isn't removed meanwhile. One
                    // removed while the sheet was up gets nothing: never the first profile in its place.
                    guard let profile = Profiles.shared.listed(profiles.count > 1 ? chosen?.id ?? profile.id : profile.id),
                          Profiles.shared.hold(profile.id) else {
                        ExtensionStore.discard(prepared)
                        report(.failed(String(localized: "The profile this was going to has been deleted. Nothing was added.", comment: "Toast when the profile chosen in the sheet that adds an extension was deleted before the extension went in.")))
                        return
                    }
                    report(.adding)
                    Task {
                        defer { Profiles.shared.done(profile.id) }
                        switch await ExtensionStore.finishInstall(prepared, in: profile) {
                        case .success(let name):
                            report(.added(name))
                            // After the store bar has gone, when it's up, so the two never sit on each other.
                            DispatchQueue.main.asyncAfter(deadline: .now() + (progress == nil ? 1.5 : 3.4)) { [weak controller = self] in
                                controller?.offerSearchEngine(of: id)
                                controller?.offerICloudPasswords(of: id, in: profile)
                            }
                        case .failure(let error): report(.failed(error.message))
                        }
                    }
                }, onCancel: {
                    ExtensionStore.discard(prepared)
                    report(.cancelled)
                })
            }
        }
    }


    /// An extension just added that gives a search engine ("ChatGPT search"): asked, never switched to behind your
    /// back. Not now, it stays one of the engines in Settings.
    private func offerSearchEngine(of id: String) {
        guard let provider = ExtensionSearchProvider.provider(for: id), !ExtensionSearchProvider.isChosen(id) else { return }
        Toast.show(String(localized: "\(provider.name) can be your search engine", comment: "Toast after adding an extension that gives a search engine. The name is the engine's, like ChatGPT."),
                   symbol: "magnifyingglass",
                   action: (String(localized: "Use", comment: "Button in the toast offering an extension's search engine: makes it the one Kavoom searches with."), { ExtensionSearchProvider.use(provider) }),
                   duration: 10, closes: true, in: self)
    }

    /// iCloud Passwords extension added while Kavoom still uses iCloud for passwords: ask once whether it takes over
    /// (#248), never switch silently. Also in Settings › Passwords.
    private func offerICloudPasswords(of id: String, in profile: Profile) {
        let offered = ProfileKey.iCloudPasswordsOffered.name(in: profile.id)
        guard id == ICloudPasswords.id, ICloudPasswords.isOn(in: profile),
              PasswordFiller.offersSwitch(chosen: PasswordFiller.chosen(in: profile.id),
                                          mnHandles: PasswordCapture.offersToSave(in: profile) || Autofill.isOn(in: profile),
                                          offered: UserDefaults.standard.bool(forKey: offered)) else { return }
        UserDefaults.standard.set(true, forKey: offered)
        Toast.show(String(localized: "Use iCloud Passwords instead of Kavoom’s?", comment: "Toast after adding Apple's iCloud Passwords extension while Kavoom itself still saves and fills passwords. iCloud Passwords is the extension's name, as Apple writes it."),
                   symbol: "key",
                   action: (String(localized: "Use", comment: "Button in the toast offering iCloud Passwords: it fills passwords instead of Kavoom."), { ICloudPasswords.use(in: profile) }),
                   duration: 10, closes: true, in: self)
    }

    /// An update that wants more access waits for this.
    func reviewExtensionUpdate(_ id: String) {
        guard #available(macOS 15.4, *) else { return }
        Task { [weak self] in
            guard let (info, report) = await ExtensionStore.pendingUpdateReport(id), let self else { return }
            let content = ExtensionSheet.Content(
                icon: info.icon(for: NSSize(width: 40, height: 40)),
                title: info.displayName.map { String(localized: "\($0) wants more access", comment: "Title of the sheet shown when an extension's update asks for more access. The name is the extension's.") }
                    ?? String(localized: "This extension wants more access", comment: "Title of the sheet shown when an update of an extension with no name asks for more access."),
                subtitle: info.version.map { String(localized: "Version \($0) is ready. Until you allow it, the current version keeps running.", comment: "Under the title of the sheet shown when an extension's update asks for more access.") }
                    ?? String(localized: "An update is ready. Until you allow it, the current version keeps running.", comment: "Under the title of the sheet shown when an extension's update asks for more access, when the update has no version."),
                heading: String(localized: "It would also be able to", comment: "Heading over the list of what an extension's update could also do."),
                report: report,
                confirm: String(localized: "Allow and Update", comment: "Button that allows an extension's update its new access."),
                cancel: String(localized: "Not Now", comment: "Button that leaves an extension's update waiting."))
            ExtensionSheet.present(content, in: self, onConfirm: {
                Task { await ExtensionStore.approvePendingUpdate(id) }
            })
        }
    }

    /// Tabs with Now Playing cards, and those the user hid.
    private var nowPlayingChoice = NowPlayingChoice()

    /// The pane enlarged over the others for a moment, if any (#160).
    private(set) var paneZoom = PaneZoom()
    /// The split's pages, shape and zoomed pane as last shown, to tell when the panes move (`showPages`).
    private var shownPaneLayout = ""
    private var zoomEscMonitor: Any?

    /// Zooms `tab`'s pane over the rest of its split or group, or puts it back if it's the one zoomed. Zoomed, it's
    /// the pane you're in.
    func toggleZoom(_ tab: Tab) {
        guard let pair = tabManager.split(for: tab) else { return }
        paneZoom.toggle(tab.id, in: pair.ids, places: pair.shape.regions)
        if paneZoom.isZoomed, tabManager.selectedTab !== tab { tabManager.select(tab) } else { showPages() }
        if paneZoom.isZoomed, let webView = tab.webView { window?.makeFirstResponder(webView) }
    }

    /// Puts the zoomed pane back, if one is.
    func unzoomPane() {
        guard paneZoom.isZoomed else { return }
        paneZoom.clear()
        showPages()
    }

    /// While a pane is zoomed, Esc puts it back, as it puts Peek away; other keys go to the page as usual.
    private func refreshZoomEsc() {
        if paneZoom.isZoomed, zoomEscMonitor == nil {
            zoomEscMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, self.paneZoom.isZoomed, event.keyCode == 53, event.window === self.window,
                      event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
                      !(self.window?.firstResponder is NSText), self.peekController?.isVisible != true else { return event }
                self.unzoomPane()
                return nil
            }
        } else if !paneZoom.isZoomed, let monitor = zoomEscMonitor {
            NSEvent.removeMonitor(monitor)
            zoomEscMonitor = nil
        }
    }

    /// The developer tools' buttons (#141), in the bar above the page of a development tab shown on its own.
    private lazy var developerBarTools: DeveloperBarTools = {
        let tools = DeveloperBarTools()
        // Its error count and the choices in effect show on Kavoom's ⋯, whose Developer page has the rest of its tools.
        tools.indicatorButton = root.topBar.menuButton
        // It says the size the page really is, which the card knows.
        root.card.onPageArea = { [weak tools, weak card = root.card] area in
            tools?.pageScale = card?.pageScale ?? 1
            tools?.pageRoom = area
            card?.deviceToolbar.pageScale = card?.pageScale ?? 1
            card?.deviceToolbar.pageRoom = area
        }
        tools.pageScale = root.card.pageScale
        tools.pageRoom = root.card.pageArea
        return tools
    }()

    /// Gives the page you're on its developer tools in the bar above it, or takes them away: a development tab, on
    /// its own. With the address kept in the sidebar, the bar comes for them alone.
    private func showDeveloperBarTools() {
        let tab = tabManager.selectedTab
        showPageSize()
        let shows = showsDeveloperBarTools(for: tab)
        // Never made for a window that has no use for it.
        let had = root.topBar.accessory != nil
        guard shows || had else { return }
        root.topBar.accessory = shows ? developerBarTools : nil
        // Its count and state on the ⋯ in sight: the bar's with the address in it, else the sidebar's.
        developerBarTools.indicatorButton = root.topBar.holdsAddress ? root.topBar.menuButton : sidebar.menuButton
        developerBarTools.show(shows ? tab : nil, in: self)
        if shows != had { showTopBar() }
    }

    /// The bar above the page is there while it holds the address (Settings › Appearance) or a page's own tools.
    /// The address and the sidebar's rows are where the setting puts them either way: nothing in the sidebar moves
    /// for a bar that's there for the tools alone.
    private func showTopBar() {
        let hadBar = root.showsTopBar
        root.showsTopBar = root.barHoldsAddress || root.topBar.accessory != nil
        if root.showsTopBar != hadBar { pagesRoomChanged() }
        root.needsLayout = true
        root.layoutSubtreeIfNeeded()
        layoutTrafficLights()
        paintTopBar()
    }

    /// Gives the page you're on the size chosen for it with the developer tools, or its room back. A page's own
    /// size is for a page shown on its own: a split's panes share the window as they are.
    private func showPageSize() {
        let tab = tabManager.selectedTab
        let size = tab.flatMap { tabManager.split(for: $0) } == nil ? tab?.developerInEffect.size : nil
        // Dragging a grip beside the page gives it that size, as choosing one does.
        if size != nil, root.card.onResizePage == nil { root.card.onResizePage = { [weak self] size in self?.setPageSize(size) } }
        root.card.deviceToolbar.show(size != nil ? tab : nil, in: self)
        guard root.card.pageSize != size else { return }
        root.card.pageSize = size
        paintTopBar()
    }

    /// Whether a tab has the tools in the bar above its page: Site Controls shows them where it doesn’t.
    func showsDeveloperBarTools(for tab: Tab?) -> Bool {
        DeveloperBarTools.shows(isDevelopment: tab?.isDevelopment == true, showsInBar: DeveloperTools.showsInBar,
                             inSplit: tab.flatMap { tabManager.split(for: $0) } != nil)
    }

    /// Puts the selected tab in the page card, or the pages of its split or tile group side by side, each in a card.
    private func showPages() {
        perfMark("showPages begin")
        defer { perfMark("showPages end") }
        leavePanesWithSwitch()
        // Before the page goes on its card, so it never takes the size of the page that was there.
        showPageSize()
        // A new, empty tab's page is in the space's ground (`render`); a click on it brings the bar back.
        if root.card.onNewTabPageClick == nil {
            root.card.onNewTabPageClick = { [weak self] in self?.commandBar.show(mode: .newTab) }
            root.card.onNewTabPageChange = { [weak self] in
                self?.paintTopBar()
                self?.keepNewTabBarOpen()
            }
            root.card.onNewTabPageLayout = { [weak self] in self?.commandBar.reposition() }
            root.card.onBarColorChange = { [weak self] fade in self?.paintTopBar(inkFade: fade) }
            root.emptyField.onClick = { [weak self] in self?.commandBar.show(mode: .newTab) }
        }
        if slashMonitor == nil {
            slashMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, event.window === self.window, event.charactersIgnoringModifiers == "/",
                      event.modifierFlags.intersection([.command, .control, .option]).isEmpty, self.isOnNewTabPage,
                      !self.commandBar.isVisible, !(self.window?.firstResponder is NSText) else { return event }
                self.commandBar.show(mode: .newTab)
                return nil
            }
        }
        if commandBar.isVisible, commandBar.mode == .newTab, let barTab = newTabPageBarTab, barTab !== selectedTab {
            if let tab = selectedTab, tab.isBlank {
                // From one new tab's page to another's (another space's): the same bar stays where it is, emptied,
                // rather than closing and opening again.
                newTabPageBarTab = tab
                commandBar.show(mode: .newTab)
            } else {
                newTabPageBarTab = nil
                commandBar.dismiss(restoringFocus: false)
            }
        }
        // A window never stands empty: with no tab chosen (none open, the last one closed, or a space where none was
        // left chosen), its search is a new tab's: the space's blank tab if it has one, else a new one.
        if NewTabPageView.isOn, selectedTab == nil, !offeringBlankTab {
            offeringBlankTab = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.offeringBlankTab = false
                guard self.window?.isVisible == true, self.selectedTab == nil else { return }
                if let blank = self.tabManager.tabs(in: self.tabManager.currentSpaceID).first(where: \.isBlank) {
                    self.tabManager.select(blank)
                } else {
                    self.tabManager.newTab(url: nil)
                }
            }
        }
        if selectedTab?.isBlank == true { keepNewTabBarOpen() }
        // Editing a space you've just left (a new one, named as it's made, then swiped away from): done with it.
        if let editor = SpaceEditorPanel.current, editor.window === window, editor.spaceID != tabManager.currentSpaceID { editor.close() }
        defer { paintTopBar() }
        defer { showDeveloperBarTools() }
        // A link address belongs to the page it was pointed at in: a different page, a different space, it goes.
        linkStatus.show(nil, in: root.cardFrame)
        let tab = tabManager.selectedTab
        let pair = tab.flatMap { tabManager.split(for: $0) }
        let pages = pair.map { $0.ids.compactMap { tabManager.tab(with: $0) } } ?? []
        let cards = root.paneCards
        // The zoom lasts while its group is on screen as it was; anything else (a swap, a move, another layout) puts
        // the pane back.
        // Going to another pane of it (a click on its part of the row) puts the zoomed one back too.
        if paneZoom.isZoomed, paneZoom.tabID != tab?.id { paneZoom.clear() }
        let zoomed = paneZoom.index(in: pages.count == pair?.count ? pair?.ids : nil, places: pair?.shape.regions)
        // Site Controls opened from a pane's strip sits under it: when the panes move (the split parts, a pane goes,
        // swaps or zooms), it would be left over nothing.
        let layout = pages.count == pair?.count ? "\(pair?.ids ?? []) \(String(describing: pair?.shape)) \(zoomed ?? -1)" : ""
        let panesMoved = layout != shownPaneLayout
        if layout != shownPaneLayout {
            shownPaneLayout = layout
            if SitePanel.isOpen(in: window), SitePanel.shown?.isFromPane == true { SitePanel.closeCurrent() }
        }
        defer {
            refreshZoomEsc()
            sidebar.list.zoomedTabID = paneZoom.tabID
            // The panes moved under a pointer that may be resting: it hasn't come into the one now under it.
            if panesMoved { settlePaneFocus() }
        }
        if let tab, let pair, pages.count == pair.count {
            root.setTiles(pair.shape, animated: !spaceSwitching)
            root.setZoomedPane(zoomed, animated: true)
            root.isEmpty = false
            if spaceSwitching {
                // Each card at its place and size first, its strip on it: a page coming in a switch (drawn ahead at
                // the size it'll show at) never shows for a moment at the size the card had in the space left.
                for (i, card) in cards.enumerated() { card.showsHeader = pages.indices.contains(i) }
                root.layoutSubtreeIfNeeded()
            }
            let first = pages[0]
            for (i, card) in cards.enumerated() {
                guard pages.indices.contains(i) else { clear(card); continue }
                let page = pages[i]
                // Swap and the layout are a split of two's; a tile group's pages keep the places they were dropped in.
                card.header.arrangesSplit = !pair.isGroup
                card.header.setVertical(pair.vertical)
                card.header.orientation.onClick = { [weak self] _ in self?.tabManager.toggleSplitOrientation(for: first) }
                card.header.swap.onClick = { [weak self] _ in self?.tabManager.swapSplit(for: first) }
                // A page another sharing window shows stays there; the card says so (#162).
                if tabManager.mayShow(page) {
                    if !holdsPage { card.show(page.ensureWebView()) }
                } else {
                    card.showElsewhere(page) { [weak self] in self?.showHere(page) }
                }
                // Any page may have crashed while out of sight (a space switch brings it back, not only selecting it).
                page.reloadIfItStopped()
                card.isFocusedPane = page === tab
                card.isUnfocusedPane = page !== tab
                card.showsHeader = true
                // Each pane's header, line and address are its own page's, whichever of them you're in.
                card.header.show(page)
                card.loadingField = { [weak card] in card?.header.address }
                card.showLoading(of: page)
                // A split of two ends showing the other page; a tile group's pages part, this one shown.
                let keep = pair.isGroup ? page : pages[i == 0 ? 1 : 0]
                card.header.close.onClick = { [weak self] _ in self?.unsplitWithUndo(page, keep: keep) }
                card.header.closeTab.onClick = { [weak self] _ in self?.closeWithUndo(page) }
                card.header.isZoomed = i == zoomed
                card.header.zoom.onClick = { [weak self] _ in self?.toggleZoom(page) }
                // Pressed and dragged, the strip carries its pane somewhere else (#160).
                card.header.onDrag = { [weak self] tab, press, moved in self?.dragPane(tab, press: press, moved: moved) }
                card.header.onEditAddress = { [weak self, weak card] tab in
                    guard let self, let card else { return }
                    self.editAddress(of: tab, from: card.header.address)
                }
                card.header.onSiteControls = { [weak self] tab, anchor in self?.showSiteControls(for: tab, from: anchor) }
                card.header.onCopyLink = { [weak self] tab in if let url = tab.url { self?.copyLink(url, title: tab.displayTitle) } }
            }
        } else {
            root.setZoomedPane(nil, animated: false)
            root.setTiles(nil, animated: !spaceSwitching)
            root.isEmpty = tab == nil
            if spaceSwitching {
                // The card at its size first (out of a split, the whole page area), as above.
                root.card.showsHeader = false
                root.layoutSubtreeIfNeeded()
            }
            if let tab, !tabManager.mayShow(tab) {
                root.card.showElsewhere(tab) { [weak self] in self?.showHere(tab) }
            } else {
                root.card.showElsewhere(nil)
                if !holdsPage { root.card.show(tab?.ensureWebView()) }
            }
            tab?.reloadIfItStopped()
            // The load glows round the address: the bar's above the page, or the sidebar's.
            root.card.loadingField = { [weak self] in
                guard let self else { return nil }
                return self.root.topBar.holdsAddress ? self.root.topBar.pill : self.sidebar.address
            }
            root.card.showLoading(of: tab)
            root.card.isFocusedPane = false
            root.card.isUnfocusedPane = false
            root.card.showsHeader = false
            cards.dropFirst().forEach(clear)
        }
        func clear(_ card: PageCardView) {
            card.showElsewhere(nil)
            card.show(nil)
            card.showLoading(of: nil)
            card.header.show(nil)
            card.isFocusedPane = false
            card.isUnfocusedPane = false
            card.showsHeader = false
        }
    }

    /// Show Here (#162): moves the loaded page into this window; the other shows a placeholder.
    func showHere(_ tab: Tab) {
        guard !tab.isClosed, tabManager.tab(with: tab.id) === tab else { return }
        tabManager.select(tab)
        if let webView = tab.webView, window?.isKeyWindow == true { window?.makeFirstResponder(webView) }
    }

    // MARK: Downloads with the sidebar hidden

    /// With the sidebar hidden, its Downloads button stands in on its own, in the same bottom-left corner: a download
    /// flies into it and the panel opens above it, exactly as with the sidebar out. It goes once the panel closes.
    private(set) lazy var floatingDownloads: FloatingPanelView = {
        // A round glass button, the button filling it so its hover is the same circle.
        let chip = FloatingPanelView()
        chip.radius = Tokens.Metric.floatingButton / 2
        let button = IconButton(symbol: "arrow.down.circle", size: Tokens.Metric.floatingButton, symbolSize: Tokens.Symbol.glyph, toolTip: String(localized: "Downloads", comment: "Tooltip of the floating downloads button, shown while the sidebar is hidden."))
        button.onClick = { [weak self] _ in self?.showDownloads(nil) }
        chip.addSubview(button)
        chip.onLayout = { [weak chip, weak button] in
            guard let chip, let button else { return }
            button.frame = chip.bounds
            button.radius = chip.bounds.height / 2
        }
        return chip
    }()

    var floatingDownloadsButton: NSView { floatingDownloads.subviews.first ?? floatingDownloads }

    /// Where the stand-in Downloads button goes with the sidebar hidden: the page's top corner on the sidebar's side,
    /// under the bar, near where Downloads stands in the sidebar (at the end of the space's name).
    private var floatingDownloadsFrame: NSRect {
        let side = Tokens.Metric.floatingButton
        let inset = Tokens.Metric.sidebarPadding
        let x = root.sidebarOnRight ? root.overlay.bounds.width - side - inset : inset
        return NSRect(x: x, y: root.cardFrame.minY + inset, width: side, height: side)
    }

    /// That corner with nothing showing in it: what a download that lands with the sidebar hidden flies to, and its
    /// panel and toast open from, in its place, with no stand-in button over them.
    private(set) lazy var downloadsSpot: NSView = {
        let spot = NSView()
        spot.isHidden = true
        return spot
    }()

    func placeDownloadsSpot() {
        downloadsSpot.frame = floatingDownloadsFrame
        if downloadsSpot.superview !== root.overlay { root.overlay.addSubview(downloadsSpot) }
    }

    /// Downloads where it's in sight: the sidebar's; with the sidebar hidden, the bar's after reload
    /// (`TopBarView.downloadsButton`); with no bar for it (the address in the sidebar), the page's top corner
    /// (`downloadsSpot`).
    var downloadsInSight: NSView {
        if root.sidebarVisible || root.isSidebarFloatingVisible { return sidebar.downloadsAnchor }
        let bar = root.topBar.downloadsButton
        if root.showsTopBar, !bar.isHidden, bar.window != nil { return bar }
        placeDownloadsSpot()
        return downloadsSpot
    }

    /// A finished download said by its row coming out where Downloads opens, in place of a toast: the compact panel on
    /// just that download, "Just downloaded" and its check, tidying itself away a while after. False when it can't
    /// come now (another floating panel is open, so as not to close it): the toast says it then.
    func revealFinishedDownload(_ item: DownloadItem) -> Bool {
        // Open already (folded to its button in the corner while another comes, say): it shows this one there.
        if DownloadsPanel.isOpen(in: window) {
            DownloadsPanel.reveal(from: downloadsInSight, in: self, closingAfter: item)
            return true
        }
        guard !hasFloatingPanel else { return false }
        bringBarDownloads()
        let anchor = downloadsInSight
        guard anchor.window != nil else { return false }
        // By itself, as a toast would: in the page's corner it comes in past the window's edge, as a notification does.
        DownloadsPanel.reveal(from: anchor, in: self, closingAfter: item, background: true)
        return true
    }

    /// Shows the stand-in Downloads button where the sidebar's would be, if the sidebar is hidden.
    func showFloatingDownloads() {
        guard !(root.sidebarVisible || root.isSidebarFloatingVisible) else { return }
        floatingDownloads.frame = floatingDownloadsFrame
        // With its shortcut, as the sidebar's Downloads button says it.
        (floatingDownloadsButton as? IconButton)?.toolTip = Shortcuts.tooltip(String(localized: "Downloads", comment: "Tooltip of the floating downloads button, shown while the sidebar is hidden."),
                                                                             for: #selector(showDownloads(_:)))
        guard floatingDownloads.superview == nil else { return }
        root.overlay.addSubview(floatingDownloads)
        floatingDownloads.growsFrom = CGPoint(x: 0.5, y: 0.5)
        floatingDownloads.present(arrival: .pop)
    }

    /// Where a download's toast goes (`Toast.show(_:byDownloadsIn:)`): where the Downloads panel opens. With the
    /// sidebar hidden, in the page's top corner where the panel opens (`downloadsSpot`); with it shown, beside the
    /// sidebar, level with the Downloads button. Nil where the button isn't to be seen: the top of the page then.
    func downloadsToastFrame(size: NSSize) -> NSRect? {
        let overlay = root.overlay
        guard root.sidebarVisible || root.isSidebarFloatingVisible else {
            // Under the bar's Downloads, as its panel opens.
            let bar = root.topBar.downloadsButton
            if root.showsTopBar, !bar.isHidden, bar.window != nil {
                let button = bar.convert(bar.bounds, to: overlay)
                let x = min(max(Tokens.Space.x2, button.minX), overlay.bounds.width - size.width - Tokens.Space.x2)
                return NSRect(x: x, y: button.maxY + Tokens.Space.x2, width: size.width, height: size.height)
            }
            let spot = floatingDownloadsFrame
            // Its edge in line with the corner's, as the panel's.
            let x = root.sidebarOnRight ? spot.maxX - size.width : spot.minX
            return NSRect(x: x, y: spot.minY, width: size.width, height: size.height)
        }
        let anchor = sidebar.downloadsAnchor
        guard anchor.window != nil, !anchor.isHiddenOrHasHiddenAncestor else { return nil }
        let button = anchor.convert(anchor.bounds, to: overlay)
        let x = min(max(Tokens.Space.x2, root.besideSidebar(width: size.width)), overlay.bounds.width - size.width - Tokens.Space.x2)
        // Level with the button: from its top where it stands high in the window (at the end of the space's name), from
        // its foot where it's low, as the panel opens.
        let high = overlay.isFlipped ? button.midY < overlay.bounds.midY : button.midY > overlay.bounds.midY
        let y = high ? max(Tokens.Space.x2, button.minY) : min(button.maxY - size.height, overlay.bounds.height - size.height - Tokens.Space.x2)
        return NSRect(x: x, y: y, width: size.width, height: size.height)
    }

    /// The stand-in Downloads button, brought back for a download's toast, goes once the toast has.
    func hideFloatingDownloadsAfterToast() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, self.floatingDownloads.superview != nil else { return }
            if Toast.isShowing(in: self) { self.hideFloatingDownloadsAfterToast() } else { self.hideFloatingDownloads() }
        }
    }

    /// The panel closed, or the sidebar came back: the stand-in steps away.
    func hideFloatingDownloads() {
        guard floatingDownloads.superview != nil, !DownloadsPanel.isOpen(in: window) else { return }
        floatingDownloads.dismiss()
    }

    // MARK: The update card with the sidebar hidden

    /// With the sidebar hidden, the update card floats in the sidebar's corner on a small panel, for a requested update
    /// and once when one is ready (`Updater.cardFloats`). Closed by its button or Restart, and for good once the
    /// sidebar returns.
    private lazy var floatingUpdate: (panel: FloatingPanelView, card: UpdateCard) = {
        let panel = FloatingPanelView()
        let card = UpdateCard()
        card.isFloating = true
        card.onRestart = { Updater.shared.restartToUpdate() }
        card.onHide = { Updater.shared.dismissCard() }
        panel.addSubview(card)
        panel.onLayout = { [weak panel, weak card] in
            guard let panel, let card else { return }
            card.frame = panel.bounds
            // Concentric with the panel it fills.
            card.layer?.cornerRadius = panel.radius
        }
        return (panel, card)
    }()

    /// Shows, moves or hides the floating update card for the current state.
    func placeFloatingUpdate(hiding: Bool = false) {
        let updater = Updater.shared
        let (panel, card) = floatingUpdate
        guard let state = updater.cardState, updater.cardFloats, !root.sidebarVisible, !root.isSidebarFloatingVisible else {
            guard panel.superview != nil, !panel.dismissing else { return }
            panel.growsFrom = CGPoint(x: 0.5, y: 0.5)
            panel.dismiss(instantly: hiding && Tokens.Motion.isFromKey)
            return
        }
        card.show(state)
        // Same width and insets as in the sidebar, at its foot (the stand-in Downloads button is at the top).
        let pad = Tokens.Metric.sidebarPadding
        let width = root.sidebarWidth - Tokens.Sidebar.edge * 2
        let height = UpdateCard.height(for: state)
        let bottom = root.overlay.bounds.height - pad
        let x = root.sidebarOnRight ? root.overlay.bounds.width - width - pad : pad
        let frame = NSRect(x: x, y: bottom - height, width: width, height: height)
        let isNew = panel.superview == nil || panel.dismissing
        if panel.superview == nil { root.overlay.addSubview(panel) }
        if isNew {
            panel.frame = frame
            panel.growsFrom = CGPoint(x: 0.5, y: 0.5)
            panel.present(arrival: .pop)
        } else if panel.frame != frame {
            Tokens.Motion.animate(Tokens.Motion.snappy, moves: true) { panel.animator().frame = frame }
        }
    }

    /// The bar above the page in the shown page's color (`Tab.pageColor`). None over what covers the page (a PDF,
    /// Settings, Reader), which has a color of its own: the bar is the plain one then.
    /// The bar above the page names the page shown, or Settings while they show. Brought by a switch between spaces,
    /// it changes as the page does.
    func showBarAddress(of tab: Tab?) {
        if showsSettings { root.topBar.showPage(url: SettingsPage.url, notSecure: false); return }
        if showsHistory { root.topBar.showPage(url: HistoryPage.url, notSecure: false); return }
        let change = addressSwitch.map { switching in
            (from: switching.from, duration: switching.curve.duration * Double(1 - min(max(switching.from, 0), 1)), timing: switching.curve.timing)
        }
        addressSwitch = nil
        root.topBar.showPage(url: tab?.url, notSecure: tab?.isNotSecure ?? false, change: change)
    }

    func paintTopBar(inkFade: TimeInterval? = nil) {
        // Reader's paper is under the bar as a page's color is (`ReaderView.barInset`); Settings has none: the bar is
        // the top of the card it's on.
        if let reader, readerCard === root.card { return root.paintTopBar(reader.paper) }
        // The card's own word on its color: the page's, or the ground a page at a size of its own stands on.
        root.paintTopBar(showsCover ? nil : root.card.barColor, inkFade: inkFade)
    }

    /// Where popovers that belong to the address bar (extension popups) open from: the address bar while the sidebar
    /// shows, or the top left of the page while it's hidden, so they never open off screen.
    var addressAnchor: (view: NSView, rect: NSRect) {
        // In split view the panes' strips stand in for the bar's address: from the address of the pane you're in.
        if root.stripsInBar {
            let address = focusedPaneAddress
            if !address.isHidden { return (address, address.bounds) }
            let pane = focusedPaneFrame
            return (root.overlay, NSRect(x: pane.minX + Tokens.Space.x3, y: pane.minY + Tokens.Space.x2, width: 1, height: 1))
        }
        // Above the page, from the address's end, where the Site Controls and the extensions are.
        if root.showsTopBar {
            let button = sidebar.address.siteControlsButton
            return (button, button.bounds)
        }
        if root.sidebarVisible || root.isSidebarFloatingVisible { return (sidebar.address, sidebar.address.bounds) }
        let card = root.cardFrame
        return (root.overlay, NSRect(x: card.minX + Tokens.Space.x3, y: card.minY + Tokens.Space.x2, width: 1, height: 1))
    }

    /// Where a popup opens from: under its pinned button when it was opened from one still showing, otherwise
    /// `addressAnchor`. `id` nil for any other popup.
    func popupAnchor(forPin id: String?) -> (view: NSView, rect: NSRect) {
        guard let id, root.sidebarVisible || root.isSidebarFloatingVisible, sidebar.address.visiblePinIDs.contains(id),
              let button = sidebar.address.pinButton(for: id) else { return addressAnchor }
        return (sidebar.address, button.convert(button.bounds, to: sidebar.address))
    }

    private var popupHoldsSidebar: Bool {
        guard #available(macOS 15.4, *) else { return false }
        return ExtensionCenter.holdsSidebar(in: window)
    }

    /// The address in the strip of the split pane you're in.
    var focusedPaneAddress: NSView { (root.paneCards.first { $0.isFocusedPane } ?? root.card).header.address }

    /// The page you're working in: the whole page area, or in split view the focused pane.
    var focusedPaneFrame: NSRect {
        guard let tab = tabManager.selectedTab, let pair = tabManager.split(for: tab), root.tiles != nil,
              let index = pair.ids.firstIndex(of: tab.id) else { return root.cardFrame }
        let frames = root.tileFrames
        return frames.indices.contains(index) ? frames[index] : frames[0]
    }

    /// A split pane's address clicked: that pane becomes the one you're in, and its address opens for editing right
    /// over the pill, as the sidebar's does for the page you're in.
    func editAddress(of tab: Tab, from anchor: NSView) {
        if tabManager.selectedTab !== tab { tabManager.select(tab) }
        tuckSidebar(offAddress: anchor)
        commandBar.show(mode: .editCurrent, anchor: anchor)
    }

    /// The sidebar slid out over the address about to open for editing (the bar's above the page, a pane's) tucks away
    /// first, so the field opens over the address itself and not over the sidebar's top, its space's name and the
    /// traffic lights. The sidebar's own address opens as a bar beside it instead (`commandBarAnchor`), so it stays.
    func tuckSidebar(offAddress asked: NSView?) {
        guard root.isSidebarFloatingVisible else { return }
        // The bar's own field opens the command bar in it (`commandBarAnchor`): out of its way.
        if asked === root.topBar.pill || asked == nil && root.showsTopBar && root.topBar.holdsAddress && !root.stripsInBar {
            root.reveal(false)
            return
        }
        guard let anchor = commandBarAnchor(asked: asked), anchor.window != nil else { return }
        let sidebar = root.sidebarContainer
        guard anchor.convert(anchor.bounds, to: nil).intersects(sidebar.convert(sidebar.bounds, to: nil)) else { return }
        root.reveal(false)
    }

    /// Site Controls from a split pane's strip: that pane becomes the one you're in, and the panel is about its page,
    /// under its address (#160).
    func showSiteControls(for tab: Tab, from anchor: NSView) {
        if SitePanel.isOpen(in: window), SitePanel.shown?.describes(tab) == false { SitePanel.closeCurrent() }
        guard let page = tabManager.siteControlsTab(from: tab), page === tab else { return }
        SitePanel.toggle(in: self, from: anchor, tab: page)
    }

    /// In split view, clicking a pane makes its tab the one you're working in.
    func focusPane(at windowPoint: NSPoint) {
        guard let tab = tabManager.selectedTab, let pair = tabManager.split(for: tab) else { return }
        // A pane zoomed over the rest is the one you're in; a click beside it puts it back (the scrim's).
        guard !paneZoom.isZoomed else { return }
        // A pane's strip up in the bar above the page is that pane's too.
        let panes = root.tileTargets
        let point = root.convert(windowPoint, from: nil)
        // Clicks on what floats over the page (find, the command bar, a prompt) are for it, not the pane below.
        if let base = root.overlay.superview, root.overlay.hitTest(base.convert(windowPoint, from: nil)) != nil { return }
        guard let clickedID = Self.pane(at: point, frames: panes, ids: pair.ids, current: tab.id),
              let clicked = tabManager.tab(with: clickedID) else { return }
        tabManager.select(clicked)
    }

    /// The pane at a point of the page, when it isn't the one you're in already: the one to go to. Nil between panes,
    /// outside them, or on the pane you're in.
    nonisolated static func pane(at point: NSPoint, frames: [NSRect], ids: [UUID], current: UUID) -> UUID? {
        guard let index = frames.firstIndex(where: { $0.contains(point) }), ids.indices.contains(index) else { return nil }
        return ids[index] == current ? nil : ids[index]
    }

    // MARK: Focus following the pointer

    /// In split view the pane the pointer comes into and rests on becomes the one you're in (`PaneHoverFocus`), as a
    /// click on it would make it: the bar's address and the keys go to its page, as they do after a click.
    private var paneHover = PaneHoverFocus()
    private var paneHoverTimer: Timer?

    /// The pane under a point of the window, the one you're in included: its page, or its strip up in the bar. None
    /// between the panes, outside them, under the sidebar slid out over them, or under what floats over the page.
    private func paneUnder(_ windowPoint: NSPoint) -> UUID? {
        guard root.tiles != nil, let tab = tabManager.selectedTab, let pair = tabManager.split(for: tab) else { return nil }
        if let base = root.overlay.superview, root.overlay.hitTest(base.convert(windowPoint, from: nil)) != nil { return nil }
        let point = root.convert(windowPoint, from: nil)
        if root.sidebarVisible || root.isSidebarFloatingVisible, root.sidebarContainer.frame.contains(point) { return nil }
        guard let index = root.tileTargets.firstIndex(where: { $0.contains(point) }), pair.ids.indices.contains(index) else { return nil }
        return pair.ids[index]
    }

    /// Whether the pointer may choose the pane you're in now: the window in front with its split shown as it is, no
    /// button held (text being selected, something dragged), nothing open over the page (a menu, a panel, the command
    /// bar, find, Peek, a switcher, Settings), and no typing in a field of Kavoom's own (a row's name, find's field), whose
    /// keys would otherwise go to the page under the pointer.
    private var pointerMayFocusPane: Bool {
        guard let window, window.isKeyWindow, NSApp.isActive, root.tiles != nil, !paneZoom.isZoomed,
              NSEvent.pressedMouseButtons == 0, !(window.firstResponder is NSText) else { return false }
        if commandBar.isVisible || findBar.isVisible || peek.isVisible || desk.isVisible || showsCover { return false }
        if switcher.isActive || spaceSwitcher.isActive || sidebar.list.isDragging || popupHoldsSidebar { return false }
        if MenuPanel.current?.window === window || SpaceEditorPanel.current?.window === window { return false }
        return !SitePanel.isOpen(in: window) && !DownloadsPanel.isPanelOpen(in: window) && !IconPickerPanel.isOpen(in: window)
    }

    /// The pointer moved over the window: into another pane, it waits to make it the one you're in.
    private func pointerMoved(_ event: NSEvent) {
        let point = event.locationInWindow, pane = paneUnder(point)
        // Asked only where it can matter, coming into a pane or waiting in one: not on every move about a pane.
        let allowed = (pane == paneHover.over && paneHover.waiting == nil) || pointerMayFocusPane
        paneHover.moved(to: point, over: pane, current: tabManager.selectedTab?.id, allowed: allowed, at: event.timestamp)
        waitForPaneFocus()
    }

    /// Sets the wait going for when the pointer will have rested long enough, or stops it.
    private func waitForPaneFocus() {
        guard let deadline = paneHover.deadline else {
            paneHoverTimer?.invalidate()
            paneHoverTimer = nil
            return
        }
        let fire = Date(timeIntervalSinceNow: max(0, deadline - ProcessInfo.processInfo.systemUptime))
        if let timer = paneHoverTimer, timer.isValid {
            timer.fireDate = fire
            return
        }
        // In the run loop's default mode only: never while a menu of the Mac's own is open and tracking the pointer.
        let timer = Timer(fire: fire, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.focusPaneUnderPointer() }
        }
        RunLoop.main.add(timer, forMode: .default)
        paneHoverTimer = timer
    }

    /// The wait is over: the pane the pointer rests in becomes the one you're in, if it may still, and the pointer
    /// is still there.
    private func focusPaneUnderPointer() {
        paneHoverTimer = nil
        guard let window, let pane = paneHover.due(at: ProcessInfo.processInfo.systemUptime) else {
            waitForPaneFocus()
            return
        }
        paneHover.cancel()
        guard pointerMayFocusPane, paneUnder(window.mouseLocationOutsideOfEventStream) == pane,
              let tab = tabManager.tab(with: pane), tab !== tabManager.selectedTab else { return }
        tabManager.select(tab)
    }

    /// A press or a key: the pane the pointer came into isn't chosen after all (the click decides for itself, and
    /// typing stays in the pane you're in).
    private func stopPaneFocus() {
        guard paneHover.waiting != nil || paneHoverTimer != nil else { return }
        paneHover.cancel()
        waitForPaneFocus()
    }

    /// The panes changed: the pointer is over whichever is under it now, without having come into it.
    private func settlePaneFocus() {
        paneHover.settle(over: window.flatMap { paneUnder($0.mouseLocationOutsideOfEventStream) })
        waitForPaneFocus()
    }

    /// A card per tab playing audio (or paused from its card) that isn't on screen, unless hidden for that media
    /// (`NowPlayingChoice`). `hiding`: the tab whose card was just hidden.
    private func updateNowPlaying(hiding: UUID? = nil) {
        let selected = tabManager.selectedTab
        // With shared tabs (#162), only this window's tabs; a tab shown elsewhere has its card there.
        let tabs = tabManager.recentTabs.filter { holds($0) && !tabManager.isShownElsewhere($0) }
        let candidates = tabs.map {
            NowPlayingChoice.Candidate(id: $0.id, page: NowPlayingChoice.page(of: $0.url),
                                       sounding: NowPlayingChoice.isSounding(playing: $0.isPlayingAudio, pausedFromCard: $0.isPlaybackPaused, inMiniPlayer: miniPlayer.holds($0)),
                                       isSelected: $0 === selected)
        }
        let byID = Dictionary(tabs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let shown = nowPlayingChoice.pick(from: candidates).compactMap { byID[$0] }
        sidebar.setNowPlaying(shown.map { (tab: $0, paused: isPausedForNowPlaying($0)) }, hiding: hiding)
    }

    /// Paused from its card, or a video stopped in the mini player.
    private func isPausedForNowPlaying(_ tab: Tab) -> Bool {
        let playing = NowPlayingChoice.isPlaying(sound: tab.isPlayingAudio, miniPlayerVideo: miniPlayer.holds(tab) ? miniPlayer.isPlaying(tab) : nil)
        return NowPlayingChoice.isPaused(playing: playing, pausedFromCard: tab.isPlaybackPaused, inMiniPlayer: miniPlayer.holds(tab))
    }

    /// The mini player took or released a video; Now Playing keeps the card while it holds one.
    func miniPlayerChanged() { updateNowPlaying() }

    /// The mini player released a tab still on screen (taken when Kavoom went to the background); its card takes the
    /// page back.
    func miniPlayerGaveBack(_ webView: WKWebView) {
        let cards = root.paneCards.filter { $0.webView === webView }
        guard !cards.isEmpty else { return }
        cards.forEach { $0.show(nil) }
        showPages()
    }

    /// Now Playing's play button and menu item. A mini player video toggles there so the two agree; otherwise via
    /// WebKit media control.
    private func toggleNowPlaying(_ tab: Tab) {
        if !tab.isPlaybackPaused, miniPlayer.togglePlayback(of: tab) { return }
        tab.setPlaybackPaused(!tab.isPlaybackPaused)
    }

    /// Hides a tab's Now Playing card for its current media. Audio keeps playing; the card returns when the tab
    /// navigates.
    func hideNowPlaying(_ tab: Tab) {
        nowPlayingChoice.hide(tab.id, page: NowPlayingChoice.page(of: tab.url))
        updateNowPlaying(hiding: tab.id)
    }

    /// Context menu for a Now Playing card: its actions by name, and Hide.
    private func nowPlayingMenu(for tab: Tab) -> NSMenu? {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(SidebarMenus.Item(String(localized: "Show Tab", comment: "VoiceOver action on the sidebar's Now Playing control: goes to the tab playing sound.")) { [weak self] in
            self?.tabManager.select(tab)
        })
        menu.addItem(.separator())
        menu.addItem(SidebarMenus.Item(isPausedForNowPlaying(tab) ? String(localized: "Play", comment: "Tooltip of a button in the sidebar's Now Playing control, for a tab playing sound in the background.")
                                       : String(localized: "Pause", comment: "Tooltip of a button in the sidebar's Now Playing control, for a tab playing sound in the background.")) { [weak self] in
            self?.toggleNowPlaying(tab)
        })
        menu.addItem(SidebarMenus.Item(tab.isMuted ? String(localized: "Unmute Tab", comment: "Tooltip of a button in the sidebar's Now Playing control, for a tab playing sound in the background.")
                                       : String(localized: "Mute Tab", comment: "Tooltip of a button in the sidebar's Now Playing control, for a tab playing sound in the background.")) {
            tab.setMuted(!tab.isMuted)
        })
        menu.addItem(.separator())
        menu.addItem(SidebarMenus.Item(String(localized: "Hide", comment: "Tooltip, VoiceOver action and menu item of the close button on the sidebar's Now Playing control: hides the control; the tab keeps playing.")) { [weak self] in
            self?.hideNowPlaying(tab)
        })
        return menu
    }

    /// One button by the address, for everything about this page: quick actions, extensions, the site's own
    /// settings, and clearing its data. It shows a dot when an extension needs attention.
    private let extensionActionRefresh = Coalescer()

    /// Draws the buttons again once for a burst of changes.
    private func scheduleExtensionActions(after delay: TimeInterval = 0) {
        extensionActionRefresh.schedule(after: delay) { [weak self] in self?.refreshExtensionActions() }
    }

    func refreshExtensionActions() {
        extensionActionRefresh.cancel()
        let tab = tabManager.selectedTab
        // Always there, even on a new tab: it's also where your extensions live.
        _ = tab?.url
        var attention = false
        var pins: [AddressView.Pin] = []
        var animated = false
        // Extensions don't run in a private window: no host, so nothing to show.
        if #available(macOS 15.4, *), let host = tab?.extensionHost ?? tabManager.extensionHost {
            attention = host.needsAttention(for: tab)
            pins = host.pinnedActions(for: tab).map { addressPin(for: $0, host: host) }
            animated = host.finishedLoading
        }
        sidebar.address.setSiteControls(needsAttention: attention)
        sidebar.address.setPins(pins, animated: animated)
        shownPinIDs = pins.map(\.id)
    }

    /// The extensions pinned by the address now (`refreshExtensionActions`).
    private var shownPinIDs: [String] = []
    /// Whether a swipe toward a space changes what ends the bar, worked out once for the space it heads for.
    private var swipeBarEnd: (space: UUID, changes: Bool)?

    /// Whether what ends the bar over the page would be otherwise for `tab` (its chat open or not, `chatOpen`): in
    /// another place, the chat docked beside the page there and not here or here and not there, or other extensions
    /// pinned by the address.
    func barEndChanges(to tab: Tab?, chatOpen: Bool) -> Bool {
        if !root.chatFloats, chatOpen != root.showsChatPanel { return true }
        guard root.topBar.holdsAddress else { return false }
        var pins: [String] = []
        if #available(macOS 15.4, *), let host = tab?.extensionHost ?? tabManager.extensionHost {
            pins = host.pinnedActions(for: tab).map(\.id)
        }
        return pins != shownPinIDs
    }

    @available(macOS 15.4, *)
    private func addressPin(for item: ExtensionHost.ActionItem, host: ExtensionHost) -> AddressView.Pin {
        AddressView.Pin(id: item.id, image: item.icon, label: item.label, badge: item.badge, needsAttention: item.attention != nil,
                               isActive: host.isPopupOnScreen(item.id, in: window),
                               action: { [weak self] button in
            guard let self else { return }
            if let press = button.currentPress, host.popupClosed(item.id, in: self.window, since: press) { return }
            host.performAction(item, tab: self.tabManager.selectedTab, in: self, fromPin: true)
        }, menu: { [weak self] in self?.extensionMenu(for: item.context) })
    }

    var isShowingReader: Bool { reader != nil }

    private func extensionsFooterMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(SidebarMenus.Item(String(localized: "Manage Extensions…", comment: "Item at the bottom of the extensions menu: opens Settings › Extensions."), symbol: "puzzlepiece.extension") { [weak self] in
            if let self { SettingsPage.open(.extensions, in: self) }
        })
        menu.addItem(SidebarMenus.Item(String(localized: "Get Extensions…", comment: "Item at the bottom of the extensions menu: opens the Chrome Web Store."), symbol: "bag") { [weak self] in
            self?.tabManager.newTab(url: ExtensionStore.webStoreURL, returningTo: self?.tabManager.selectedTab)
        })
        return menu
    }

    private func addPinItems(to menu: NSMenu, id: String) {
        let installs = installs
        let pinned = installs.pins.contains(id)
        let item = SidebarMenus.Item(pinned ? SitePanel.unpinTitle : SitePanel.pinTitle, symbol: pinned ? "pin.slash" : "pin") { installs.togglePin(id) }
        if !pinned, !installs.canPin(id) {
            item.isEnabled = false
            item.toolTip = SitePanel.pinLimitTip
        }
        menu.addItem(item)
        let visible = sidebar.address.visiblePinIDs
        guard visible.count > 1, let index = visible.firstIndex(of: id) else { return }
        menu.addItem(.separator())
        let left = SidebarMenus.Item(AddressView.moveLeftTitle, symbol: "arrow.left") { [weak self] in self?.sidebar.address.movePin(id, by: -1) }
        left.isEnabled = index > 0
        menu.addItem(left)
        let right = SidebarMenus.Item(AddressView.moveRightTitle, symbol: "arrow.right") { [weak self] in self?.sidebar.address.movePin(id, by: 1) }
        right.isEnabled = index < visible.count - 1
        menu.addItem(right)
        menu.addItem(.separator())
    }

    @available(macOS 15.4, *)
    func extensionMenu(for context: WKWebExtensionContext, footer: Bool = true) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let id = context.uniqueIdentifier
        let profile = tabManager.profile
        let installs = profile.installs
        let title = NSMenuItem(title: context.webExtension.displayName ?? String(localized: "Extension", comment: "Heading of an extension's menu when the extension has no name."), action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)
        if let options = context.optionsPageURL {
            menu.addItem(SidebarMenus.Item(String(localized: "Settings", comment: "Item in an extension's menu: opens the extension's own settings page."), symbol: "gearshape") { [weak self] in
                self?.tabManager.newTab(url: options, title: context.webExtension.displayName, returningTo: self?.tabManager.selectedTab)
            })
        }
        menu.addItem(siteAccessItem(for: id))
        addPinItems(to: menu, id: id)
        menu.addItem(SidebarMenus.Item(String(localized: "Turn Off", comment: "Item in an extension's menu: turns the extension off."), symbol: "pause.circle") { installs.setEnabled(id, false) })
        menu.addItem(SidebarMenus.Item(String(localized: "Remove from Kavoom…", comment: "Item in an extension's menu: removes the extension."), symbol: "trash") { [weak self] in
            guard let self else { return }
            ConfirmSheet.removeExtension(id: id, name: context.webExtension.displayName, from: profile, in: self.root.overlay)
        })
        guard footer else { return menu }
        menu.addItem(.separator())
        extensionsFooterMenu().items.forEach { $0.menu?.removeItem($0); menu.addItem($0) }
        return menu
    }

    private func selectedTabChanged(_ change: Tab.Change) {
        guard let tab = shownTab else { return }
        // Each card shows its own page's load (`PageCardView.showLoading`); the sidebar follows the page you're in.
        switch change {
        case .url, .navigation, .loading:
            if change == .url {
                refreshExtensionActions()
                updateHandoff()
                // A pinned tab that moved on shows it right away. Only its own row: a page may rewrite its address many
                // times a second as it's scrolled.
                if tab.bookmarkID != nil { sidebar.list.refreshRow(of: tab) }
                // Remove the translation offer for the previous page.
                withdrawStaleTranslationOffer()
                mediaOffer.update()
            }
            sidebar.update(tab: tab)
            showBarAddress(of: tab)
            paintTopBar()
            updateWindowTitle()
            offerWebStoreExtension()
        case .title:
            updateWindowTitle()
        case .webView:
            showPages()
            paintTopBar()
        case .pdf:
            paintTopBar()
        case .developer:
            showDeveloperBarTools()
        case .capture:
            sidebar.address.setCapture(camera: tab.isUsingCamera, microphone: tab.isUsingMicrophone)
        case .reader:
            updateReaderButton()
        case .language:
            offerTranslation()
            updateTranslateButton()
        case .themeColor, .darkPage:
            paintTopBar()
        case .topColor:
            // The band fades to it as the page scrolls: the ink turns partway, with it. In a switch the band takes it at
            // once (`PageCardView.refreshBand`), and so does the ink.
            paintTopBar(inkFade: (root.card.isSwitchingSpaces ? Tokens.Motion.spaceFade * 0.35 : PageCardView.bandFade) * Tokens.Motion.debugSlowdown)
        default:
            break
        }
        // Reader belongs to the page it was opened on.
        if change == .url, readerTab === tab, tab.url != readerURL { closeReader() }
    }

    // MARK: Translation

    /// One page's translation, running on its own: its own session with Apple's translation (its own invisible
    /// host), or its own requests to the AI service, its own toast, shown only while its page is the one in view.
    private final class PageTranslation {
        weak var tab: Tab?
        weak var webView: WKWebView?
        /// The page it was asked for: another page in the tab ends it.
        let page: URL?
        let target: Locale.Language
        /// What translates it: Apple's translation, or the AI service connected for the chat.
        let engine: PageTranslator.Engine
        /// The language it's translated into, by name ("English").
        var into: String { PageTranslator.name(of: target) }
        let site: String?
        /// The page's text as read for it, and what it translates: every group, those translated before included.
        let pieces: [String]
        let groups: [PageTranslator.Group]
        /// The page's main language, assumed for the site's next pages.
        var source: Locale.Language? { groups.first?.source }
        /// Where what it puts in the page is kept for its tab (`TranslationMemory`), and how things stood there when
        /// it was asked for (`TranslationMemory.generation(for:)`).
        let memory: TranslatedPage.Key?
        let generation: Int
        let host = TranslationHost()
        var token: SignalToken?
        var timeout: DispatchWorkItem?
        /// Some of the page is in the new language now.
        var started = false
        /// What it put in the page so far, by piece; all of `groups` once it's `complete`.
        var translated: [Int: String] = [:]
        var complete = false

        init(tab: Tab, webView: WKWebView, into target: Locale.Language, by engine: PageTranslator.Engine, site: String?, pieces: [String],
             groups: [PageTranslator.Group], generation: Int) {
            self.tab = tab
            self.webView = webView
            self.page = webView.url
            self.target = target
            self.engine = engine
            self.site = site
            self.pieces = pieces
            self.groups = groups
            memory = TranslatedPage.Key(webView.url, article: webView !== tab.webView, into: target, by: engine)
            self.generation = generation
        }
    }

    /// Each tab's translation while it runs.
    private var translations = TranslationRuns<ObjectIdentifier, PageTranslation>()
    /// Tabs whose page is being read to work out what to translate, before their translation starts.
    private var planningTranslation: Set<ObjectIdentifier> = []
    /// Sites already offered this session, so browsing a site in another language doesn't ask on every page.
    private var translationOffered: Set<String> = []
    /// Sites translated this session and their source language; their other pages auto-translate when in that language.
    private var translatedSites: [String: Locale.Language] = [:]
    /// How long a translation may go without putting anything in the page before it says so instead of spinning on:
    /// Apple's translation can wait on a prompt that never comes up, or not answer at all.
    private static let translationTimeout: TimeInterval = 45

    /// The article Reader shows is in your language now (the page under it keeps its own state, `Tab.isTranslated`).
    private var readerTranslated = false

    /// What Translate works on for a tab: the article while Reader shows it, otherwise the page. Runs and their
    /// planning go by this web view, so the article and the page under it translate apart.
    private func translationTarget(for tab: Tab) -> WKWebView? {
        if let reader, readerTab === tab { return reader.webView }
        return tab.webView
    }

    private func isTranslated(_ webView: WKWebView, of tab: Tab) -> Bool {
        webView === tab.webView ? tab.isTranslated : webView === reader?.webView && readerTranslated
    }

    /// Whether what's shown of a tab is translated: the article in Reader, otherwise the page. For the menus' and the
    /// site panel's Translate or Show Original.
    func showsTranslated(_ tab: Tab) -> Bool {
        translationTarget(for: tab).map { isTranslated($0, of: tab) } ?? tab.isTranslated
    }

    /// The page in view: the one peeked at while Peek is open, otherwise the tab you're on.
    private func translationInView(_ tab: Tab) -> Bool {
        PageTranslator.isInView(tab, selected: tabManager.selectedTab, peeked: peek.isVisible ? peek.tab : nil)
    }

    /// The page the visible translation offer is for; removed when the tab or page changes.
    private var translationOfferPage: URL?

    /// Removes the translation offer when its page is no longer in view: another tab, a navigation, or the page turned
    /// out to be in your language.
    private func withdrawStaleTranslationOffer() {
        guard let tab = Toast.owner(in: self) as? Tab else { return }
        let inView = peek.isVisible ? peek.tab : tabManager.selectedTab
        if tab !== inView || !PageTranslator.offerStands(offeredFor: translationOfferPage, now: tab.url, foreign: tab.foreignLanguage != nil, translated: tab.isTranslated) {
            Toast.hide(for: tab, in: self)
        }
    }

    private func offerTranslation() {
        withdrawStaleTranslationOffer()
        guard let tab = tabManager.selectedTab, let language = tab.foreignLanguage, !tab.isTranslated,
              PageTranslator.readsLanguage(of: tab.url, errorPage: tab.showsErrorPage),
              let site = ContentBlocker.site(of: tab.url) else { return }
        // Languages you always translate, and sites you translated a moment ago, translate on their own.
        if translatedSites[site] != nil || PageTranslator.translatesAlways(language) { translatePage(asked: false); return }
        guard PageTranslator.offers, !translationOffered.contains(site) else { return }
        translationOffered.insert(site)
        showTranslationOffer(tab, language: language)
    }

    private func showTranslationOffer(_ tab: Tab, language: Locale.Language) {
        translationOfferPage = tab.url
        Toast.show(String(localized: "This page is in \(PageTranslator.name(of: language))", comment: "Toast offering to translate a page. The language is its name, like French."), symbol: "translate",
                   action: (title: String(localized: "Translate", comment: "Button in the toast that offers to translate a page."), run: { [weak self, weak tab] in
                       if let tab { self?.translatePage(tab: tab) }
                   }), duration: 6, closes: true, owner: tab, in: self)
    }

    /// The address's Translate button, there on every page: on one that reads as already in your language, it says so
    /// first, as the offer for a page in another language does, with Translate to go on anyway (a stray paragraph in
    /// another language is still translated then); nothing is sent to be translated until you ask. Otherwise, as
    /// Translate does.
    private func translateFromButton() {
        guard let tab = tabManager.selectedTab, let webView = translationTarget(for: tab) else { return }
        let busy = translations.run(for: ObjectIdentifier(webView)) != nil || planningTranslation.contains(ObjectIdentifier(webView))
        guard tab.foreignLanguage == nil, !busy, !isTranslated(webView, of: tab) else { translatePage(); return }
        Toast.show(String(localized: "This page is already in \(PageTranslator.name(of: PageTranslator.readerLanguage))", comment: "Toast when Translate is clicked on a page that's already in the language you read: nothing on it needs translating. The language is its name, like English."),
                   symbol: "translate",
                   action: (title: String(localized: "Translate", comment: "Button in the toast that offers to translate a page."), run: { [weak self, weak tab] in
                       if let tab { self?.translatePage(tab: tab) }
                   }), duration: 5, closes: true, owner: tab, in: self)
    }

    /// Translates the current tab or `chosen` (sidebar tab menu, page menu, Peek), or reverts it: the article while
    /// Reader shows it, otherwise the page. Tabs translate independently; toasts show only while the page is in view.
    /// `asked` is false for automatic translation, which never opens macOS's download sheet (#231).
    func translatePage(tab chosen: Tab? = nil, asked: Bool = true) {
        guard let tab = chosen ?? tabManager.selectedTab, let webView = translationTarget(for: tab) else { return }
        let key = ObjectIdentifier(webView)
        let site = ContentBlocker.site(of: tab.url)
        // Asked again while it's on its way, or once it's done: the page as it was.
        if let running = translations.run(for: key) {
            guard asked else { return }
            Toast.hide(for: running, in: self)
            endTranslation(running, for: key)
            showOriginal(tab, webView: webView, site: site)
            return
        }
        guard !planningTranslation.contains(key) else { return }
        if isTranslated(webView, of: tab) {
            // Only when asked: an automatic one never undoes a translation (Reader's article stays translated when the
            // page under it reloads and its site translates it again).
            guard asked else { return }
            showOriginal(tab, webView: webView, site: site)
            return
        }
        planningTranslation.insert(key)
        // Read the page's language again now: what was seen as it loaded can be out of date (a site that changes
        // its page without loading a new one), and translating from the wrong language never finishes.
        // Still loading, there's too little text to tell yet: what was seen of it so far stands.
        // Asked for, every part of the page not in your language is translated, not only a page that's all in
        // another one (#197): an English page with a paragraph of Chinese has that paragraph translated.
        // Seen as in your language, or as too little to tell, it's asked for anyway: the whole page is read again
        // to find what it's in (#218).
        // Translated before in this tab (`TranslationMemory`), and reading just as it did: the same words go back at
        // once, with nothing to work out or ask of Apple's translation. Reading a little differently, the pieces it
        // still has go back at once, and only the rest is translated.
        // A page coming in its place meanwhile (a reload too) ends it, with nothing to say: what was read is gone. The
        // site changing the address of the page it shows (a jump to a part of it) doesn't.
        let address = webView.url, commits = tab.pageCommits, generation = TranslationMemory.shared.generation(for: tab.id)
        Task { @MainActor [weak self] in
            defer { self?.planningTranslation.remove(key) }
            // An article is read for Reader before its page is translated, so Reader shows it as written.
            // Asked of the page itself: a translation can start before the tab has heard whether it's an article.
            if webView === tab.webView, await Reader.isArticle(webView) { await Reader.keep(webView) }
            let target = PageTranslator.readerLanguage
            let engine = PageTranslator.engine
            let text = await PageTranslator.text(in: webView)
            let before = TranslatedPage.Key(address, article: webView !== tab.webView, into: target, by: engine)
                .flatMap { TranslationMemory.shared.page($0, in: tab.id) }
            if let before, let all = before.translations(for: text.pieces) {
                guard let self, self.stillReads(webView, of: tab, since: commits) else { return }
                self.startTranslating(tab, webView: webView, pieces: text.pieces, groups: before.groups, remembered: all, left: [],
                                      into: target, by: engine, site: webView === tab.webView ? site : nil, generation: generation)
                return
            }
            let kept = site.flatMap { self?.translatedSites[$0] }
            let seen = await PageTranslator.pageLanguage(of: webView) ?? (webView.isLoading ? tab.foreignLanguage : nil)
            let planned = await Task.detached(priority: .userInitiated) {
                let page = PageTranslator.keeping(kept, over: PageTranslator.sourceLanguage(seen: seen, text: text, into: target))
                return PageTranslator.plan(text, page: page, into: target)
            }.value
            var routed: [PageTranslator.Group] = [], status: [LanguageAvailability.Status] = []
            for var group in planned {
                // The AI service takes any language, with nothing to download.
                let route = engine == .ai ? (status: LanguageAvailability.Status.installed, quick: false)
                    : await PageTranslator.route(from: group.source, to: target)
                group.quick = route.quick
                routed.append(group)
                status.append(route.status)
            }
            let (groups, unsupported, offer) = PageTranslator.runnable(routed, status: status, asked: asked)
            guard let self, self.stillReads(webView, of: tab, since: commits) else { return }
            // Language not installed: offer it so the user starts the download.
            if offer {
                if self.translationInView(tab), let language = planned.first?.source { self.showTranslationOffer(tab, language: language) }
                return
            }
            guard !groups.isEmpty else {
                guard self.translationInView(tab) else { return }
                if let language = unsupported.first {
                    Toast.show(String(localized: "Can’t translate \(PageTranslator.name(of: language)) on this Mac", comment: "Toast when the page's text is in a language Apple's translation can't translate on this Mac. The language is its name, like Latin."), symbol: "translate", duration: 3, in: self)
                } else {
                    // The button is there on every page, so on one already in your language it says so, as the offer
                    // to translate a page in another one does, and stays a moment longer.
                    Toast.show(String(localized: "This page is already in \(PageTranslator.name(of: target))", comment: "Toast when Translate is clicked on a page that's already in the language you read: nothing on it needs translating. The language is its name, like English."),
                               symbol: "translate", duration: 4, closes: true, in: self)
                }
                return
            }
            let (remembered, left) = before?.reuse(groups, pieces: text.pieces) ?? ([:], groups)
            // The article translated in Reader leaves the site's next pages as they come.
            self.startTranslating(tab, webView: webView, pieces: text.pieces, groups: groups, remembered: remembered, left: left,
                                  into: target, by: engine, site: webView === tab.webView ? site : nil, generation: generation)
        }
    }

    /// Whether the page read for translating is still there to translate: it's still what Translate works on for its
    /// tab, and its tab's page hasn't been replaced since `commits` (`Tab.pageCommits`).
    private func stillReads(_ webView: WKWebView, of tab: Tab, since commits: Int) -> Bool {
        translationTarget(for: tab) === webView && !tab.isClosed && (webView !== tab.webView || tab.pageCommits == commits)
    }

    /// The page as it was, and its site no longer translated on its own; or the article in Reader as it was.
    private func showOriginal(_ tab: Tab, webView: WKWebView, site: String?) {
        PageTranslator.restore(in: webView)
        if webView === tab.webView {
            tab.isTranslated = false
            if let site { translatedSites[site] = nil }
        } else if webView === reader?.webView {
            readerTranslated = false
        }
        updateTranslateButton()
    }

    /// The first words of the page are in your language: says so for a moment, with the way back.
    private func showTranslated(_ run: PageTranslation) {
        Toast.show(String(localized: "Translated to \(run.into)", comment: "Toast once a page starts showing translated. The language is the one it's translated into, by name, like English."), symbol: "translate",
                   action: (title: String(localized: "Show Original", comment: "Button in the toast after a page is translated: shows it untranslated again."), run: { [weak self, run] in
                       if let tab = run.tab { self?.translatePage(tab: tab) }
                   }), duration: Self.translatedToastDuration, owner: run, in: self)
    }

    private static let translatedToastDuration: TimeInterval = 3

    /// Another page came into view (another tab chosen, Peek opened or put away): the toast of a translation for the
    /// page that left goes.
    func translationViewChanged() {
        withdrawStaleTranslationOffer()
        if let run = Toast.owner(in: self) as? PageTranslation, run.tab.map(translationInView) != true { Toast.hide(for: run, in: self) }
        updateTranslateButton()
    }

    /// The address's Translate button for the page in view: there on any page that can be translated, whatever language
    /// it seems to be in (one already in yours says so when clicked), on while it's shown translated or on its way. In
    /// Reader, for the article.
    private func updateTranslateButton() {
        let tab = tabManager.selectedTab
        let translated = tab.map { tab in
            showsTranslated(tab) || translationTarget(for: tab).map { translations.run(for: ObjectIdentifier($0)) != nil } == true
        } ?? false
        let available = tab.map(PageTranslator.canTranslate) ?? false
        sidebar.address.setTranslate(available: available, translated: translated)
    }

    /// Translates `groups` of the page's `pieces`: those `remembered` from translating it before go in at once, and
    /// the groups `left` are translated. `generation` is the tab's in `TranslationMemory` when it was asked for.
    private func startTranslating(_ tab: Tab, webView: WKWebView, pieces: [String], groups: [PageTranslator.Group], remembered: [Int: String],
                                  left: [PageTranslator.Group], into target: Locale.Language, by engine: PageTranslator.Engine, site: String?,
                                  generation: Int) {
        let run = PageTranslation(tab: tab, webView: webView, into: target, by: engine, site: site, pieces: pieces, groups: groups,
                                  generation: generation)
        let key = ObjectIdentifier(webView)
        guard translations.begin(run, for: key) else { return }
        updateTranslateButton()
        if !remembered.isEmpty {
            run.translated = remembered
            PageTranslator.putBack(remembered, in: webView)
            translationStarted(run, tab: tab)
        }
        guard !left.isEmpty else {
            translationEnded(run, for: key, result: .success(()))
            return
        }
        root.overlay.addSubview(run.host.view)
        // Another page in the tab: that page isn't translated, and there's nothing to say. (Reader closes for another
        // page, and ends the article's translation with it.)
        if webView === tab.webView {
            run.token = tab.changed.observe { [weak self, weak run, weak tab] change in
                guard change == .url, let self, let run, tab?.webView?.url != run.page else { return }
                Toast.hide(for: run, in: self)
                self.endTranslation(run, for: key)
            }
        }
        watchTranslation(run, for: key)
        run.host.translate(webView, pieces: pieces, groups: left, into: target, by: engine, progress: { [weak self, weak run, weak tab] translated, _ in
            guard let self, let run, self.translations.isCurrent(run, for: key) else { return }
            run.translated.merge(translated) { $1 }
            self.watchTranslation(run, for: key)
            if let tab { self.translationStarted(run, tab: tab) }
        }, completion: { [weak self, weak run] result in
            guard let self, let run else { return }
            self.translationEnded(run, for: key, result: result)
        })
    }

    /// The first words of the page are in your language: its tab (or Reader) shows it translated, and the toast says
    /// so while it's in view.
    private func translationStarted(_ run: PageTranslation, tab: Tab) {
        guard !run.started else { return }
        run.started = true
        if run.webView === tab.webView { tab.isTranslated = true } else if run.webView === reader?.webView { readerTranslated = true }
        if translationInView(tab) { showTranslated(run) }
    }

    /// All of it in, the page stays so and its site's next pages translate on their own; failed, the page goes back to
    /// how it was and says so.
    private func translationEnded(_ run: PageTranslation, for key: ObjectIdentifier, result: Result<Void, Error>) {
        guard translations.isCurrent(run, for: key) else { return }
        if case .success = result { run.complete = true }
        endTranslation(run, for: key)
        guard let tab = run.tab, !tab.isClosed, let shown = run.webView, shown === tab.webView || shown === reader?.webView,
              shown.url == run.page else { return }
        if case .failure(let error) = result, error is TranslationHost.Cancelled { return }
        switch result {
        case .success:
            if let site = run.site, let source = run.source { translatedSites[site] = source }
        case .failure(let error):
            // Half done is no use to read: the page (or the article) goes back to how it was.
            showOriginal(tab, webView: shown, site: nil)
            guard translationInView(tab) else { return }
            // What the AI service said (a key it refused, its limit reached), as the chat would say it.
            if run.engine == .ai, let message = AITranslator.message(for: error) {
                Toast.show(message, symbol: "exclamationmark.triangle", duration: 6, in: self)
                return
            }
            // Nothing to download for the AI service: only that it couldn't.
            showTranslationFailed(tab, from: run.engine == .ai ? [] : run.groups.map(\.source), into: run.target)
        }
    }

    /// Shows a translation failure. If macOS's download sheet was closed without downloading, offers Translate again to
    /// reopen it; otherwise suggests retrying.
    private func showTranslationFailed(_ tab: Tab, from sources: [Locale.Language], into target: Locale.Language) {
        Task { @MainActor [weak self, weak tab] in
            let missing = await PageTranslator.notDownloaded(sources, into: target)
            guard let self, let tab, !tab.isClosed, self.translationInView(tab) else { return }
            let message = PageTranslator.failureMessage(notDownloaded: missing)
            guard missing != nil else {
                Toast.show(message, symbol: "exclamationmark.triangle", duration: 3, in: self)
                return
            }
            Toast.show(message, symbol: "translate",
                       action: (title: String(localized: "Translate", comment: "Button in the toast that offers to translate a page."), run: { [weak self, weak tab] in
                           if let tab { self?.translatePage(tab: tab) }
                       }), duration: 6, in: self)
        }
    }

    /// No answer in time: it stops, the page goes back to how it was, and it says it couldn't. Each batch put in the
    /// page starts the wait again, so a long page takes as long as it needs. While macOS asks to download the
    /// language (its sheet on this window), it waits for you, however long that takes.
    private func watchTranslation(_ run: PageTranslation, for key: ObjectIdentifier) {
        run.timeout?.cancel()
        let work = DispatchWorkItem { [weak self, weak run] in
            guard let self, let run, self.translations.isCurrent(run, for: key) else { return }
            guard let tab = run.tab, !tab.isClosed else { self.endTranslation(run, for: key); return }
            if self.window?.attachedSheet != nil {
                self.watchTranslation(run, for: key)
                return
            }
            self.endTranslation(run, for: key)
            if let webView = run.webView, webView.url == run.page { self.showOriginal(tab, webView: webView, site: nil) }
            guard self.translationInView(tab) else { return }
            self.showTranslationFailed(tab, from: run.engine == .ai ? [] : run.source.map { [$0] } ?? [], into: PageTranslator.readerLanguage)
        }
        run.timeout = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.translationTimeout, execute: work)
    }

    /// Done, given up, or its page gone: its session stops. Its toast stays its moment. What it put in the page is
    /// kept for the tab (`TranslationMemory`), so translating the page again puts it back at once; never for a tab
    /// that closed, or whose pages were forgotten for memory while it ran.
    private func endTranslation(_ run: PageTranslation, for key: ObjectIdentifier) {
        guard translations.end(run, for: key) else { return }
        run.host.cancel()
        run.host.view.removeFromSuperview()
        run.token = nil
        run.timeout?.cancel()
        if let tab = run.tab, !tab.isClosed, let memory = run.memory, !run.translated.isEmpty {
            TranslationMemory.shared.remember(TranslatedPage(key: memory, pieces: run.pieces, translations: run.translated, groups: run.groups,
                                                             complete: run.complete), in: tab.id, since: run.generation)
        }
        updateTranslateButton()
    }

    // MARK: Reader

    private var reader: ReaderView?
    #if DEBUG
    var debugReaderWebView: WKWebView? { reader?.webView }
    #endif
    private weak var readerTab: Tab?
    /// The pane the reading page covers: in a split, the one its tab is in.
    private weak var readerCard: PageCardView?
    var isReaderOpen: Bool { readerCard != nil }
    private var readerURL: URL?
    private var readerKeyMonitor: Any?
    /// "/" on a new tab's page, or a window with no tab, opens its command bar, as it focuses a search field on a site.
    private var slashMonitor: Any?

    /// The new, empty tab the command bar was opened on, in its page's middle: the bar belongs to it and goes when
    /// another tab comes up.
    private weak var newTabPageBarTab: Tab?
    /// A split pane's address and its link, out of sight while the command bar lies over it (`coverAddress`).
    private var coveredPaneViews: [NSView] = []
    private var offeringBlankTab = false
    var isNewTabPageBarOpen: Bool {
        commandBar.isVisible && commandBar.mode == .newTab && newTabPageBarTab != nil && newTabPageBarTab === selectedTab
    }

    /// Whether the page you're on is Kavoom's own new tab page: a new, empty tab, or no tab at all.
    var isOnNewTabPage: Bool { NewTabPageView.isOn && (root.isEmpty || selectedTab?.isBlank == true) }

    /// ⌘+, ⌘− and ⌘0 while Reader is up size its text instead of the page underneath. False when it isn't up.
    func zoomReader(_ delta: Int) -> Bool {
        guard let reader, readerTab === tabManager.selectedTab else { return false }
        let percent = reader.stepTextSize(delta).percent
        Toast.show(String(localized: "Text \(percent)%", comment: "Toast when Reader's text size changes, like Text 120%."), symbol: delta < 0 ? "textformat.size.smaller" : "textformat.size.larger", in: self)
        return true
    }

    /// What Find searches: the article while Reader covers the page you're on, otherwise the page.
    var findableWebView: WKWebView? {
        if let reader, readerTab === tabManager.selectedTab { return reader.webView }
        return selectedWebView
    }

    /// What Print and Export as PDF take: the peek in front, the article Reader shows, or the page.
    var printableWebView: WKWebView? {
        if peek.isVisible, let webView = peek.tab?.webView { return webView }
        if let reader, readerTab === tabManager.selectedTab { return reader.webView }
        return selectedWebView
    }

    /// Reader requested while loading: opens when the load finishes (#233).
    private var readerWait: SignalToken?
    private var readerWaitLimit: DispatchWorkItem?
    /// The tab Reader is waiting for.
    private weak var readerWaitTab: Tab?

    func toggleReader() {
        if reader != nil { closeReader(); return }
        // Pressed again on the same tab: cancel. On another tab: the first wait ends and Reader is for this one.
        if readerWait != nil {
            let same = Self.readerPressCancelsWait(waitingFor: readerWaitTab, selected: tabManager.selectedTab)
            endReaderWait()
            if same { return }
        }
        guard let tab = tabManager.selectedTab, let webView = tab.webView, tab.url != nil else { return }
        // Mid-load the content may be missing or the old page: wait. Pages that never finish loading (a stalled image)
        // are read anyway.
        guard !webView.isLoading else {
            Toast.show(String(localized: "Reader opens once the page loads", comment: "Toast when Reader is pressed while the page is still loading."), symbol: "doc.plaintext", duration: 2, in: self)
            readerWait = tab.changed.observe { [weak self, weak tab] change in
                guard case .loading = change, let self, let tab, tab.webView?.isLoading == false else { return }
                self.endReaderWait()
                self.openReader(in: tab)
            }
            let limit = DispatchWorkItem { [weak self, weak tab] in
                guard let self, let tab, self.readerWait != nil else { return }
                self.endReaderWait()
                self.openReader(in: tab)
            }
            readerWaitLimit = limit
            readerWaitTab = tab
            DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: limit)
            return
        }
        openReader(in: tab)
    }

    /// Only a press on the waiting tab cancels the wait.
    static func readerPressCancelsWait(waitingFor: Tab?, selected: Tab?) -> Bool {
        waitingFor != nil && waitingFor === selected
    }

    private func endReaderWait() {
        readerWait?.cancel()
        readerWait = nil
        readerWaitLimit?.cancel()
        readerWaitLimit = nil
        readerWaitTab = nil
    }

    private func openReader(in tab: Tab) {
        // The tab changed while waiting: skip.
        guard reader == nil, tabManager.selectedTab === tab, let webView = tab.webView, let url = tab.url else { return }
        Task { [weak self] in
            guard let article = await Reader.article(in: webView), let self else {
                if let self { Toast.show(String(localized: "This page doesn’t have an article to read", comment: "Toast when Reader can't find an article on the page."), symbol: "doc.plaintext", duration: 2, in: self) }
                return
            }
            guard self.tabManager.selectedTab === tab, self.reader == nil else { return }
            let view = ReaderView(store: webView.configuration.websiteDataStore)
            view.onClose = { [weak self] in self?.closeReader() }
            view.onPaper = { [weak self] in self?.paintTopBar() }
            // The article's links are the page's, wherever they open.
            view.onOpenLink = { [weak self] link in self?.closeReader(); tab.load(link, by: .page) }
            view.onPeekLink = { [weak self] link in self?.open(link, disposition: .peek, opener: tab, by: .page) }
            view.onBackgroundLink = { [weak self] link in self?.open(link, disposition: .backgroundTab, opener: tab, by: .page) }
            view.onForegroundLink = { [weak self] link in self?.open(link, disposition: .foregroundTab, opener: tab, allowSwitch: false, by: .page) }
            view.show(article, from: url, icon: tab.favicon)
            self.reader = view
            self.readerTab = tab
            tab.readerWebView = view.webView
            self.readerURL = url
            let index = self.tabManager.split(for: tab)?.ids.firstIndex(of: tab.id) ?? 0
            let card = self.root.paneCards[min(index, self.root.paneCards.count - 1)]
            self.readerCard = card
            card.setOverlay(view)
            // Visible from the start (WebKit doesn't paint into a hidden view); the article is local and draws
            // within a few frames, well inside the fade.
            Self.readerTransition(view, entering: true)
            self.window?.makeFirstResponder(view.webView)
            // Opened again quickly: one listener, never two.
            if let old = self.readerKeyMonitor { NSEvent.removeMonitor(old) }
            self.readerKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                // A peek opened from the article is in front: Esc closes that first, and Reader stays. So does the
                // command bar or a panel over it, and mid-word in an input method, Esc belongs to that.
                guard let self, event.keyCode == 53, event.window === self.window, self.reader != nil, !self.peek.isVisible,
                      !self.hasFloatingPanel, (self.window?.firstResponder as? NSTextInputClient)?.hasMarkedText() != true else { return event }
                self.closeReader()
                return nil
            }
            self.updateReaderButton()
            self.paintTopBar()
            // An open Find follows the article in, and back out to the page.
            self.findBar.pageChanged()
            // The article is read from the page as it was before any translation (`Reader.prepare`): a page shown
            // translated, or on its way, has its article translated too. As asked: the page's translation was, and
            // its languages are here (an automatic one only offers a language not yet downloaded).
            self.readerTranslated = false
            if tab.isTranslated || self.translations.run(for: ObjectIdentifier(webView)) != nil {
                self.translatePage(tab: tab, asked: true)
            }
            self.updateTranslateButton()
        }
    }

    private func closeReader() {
        guard let view = reader else { return }
        // The article's translation goes with it; the page under it is as it was.
        let readerKey = ObjectIdentifier(view.webView)
        if let run = translations.run(for: readerKey) {
            Toast.hide(for: run, in: self)
            endTranslation(run, for: readerKey)
        }
        readerTranslated = false
        reader = nil
        readerTab?.readerWebView = nil
        readerTab = nil
        readerURL = nil
        let card = readerCard ?? root.card
        readerCard = nil
        if let monitor = readerKeyMonitor { NSEvent.removeMonitor(monitor) }
        readerKeyMonitor = nil
        Self.readerTransition(view, entering: false) {
            guard card.overlay === view else { view.removeFromSuperview(); return }
            card.setOverlay(nil)
        }
        if let webView = tabManager.selectedTab?.webView { window?.makeFirstResponder(webView) }
        updateReaderButton()
        updateTranslateButton()
        paintTopBar()
        findBar.pageChanged()
    }

    /// Reader stands in for the page in place, so it only crossfades, quickly both ways: nothing rises or zooms.
    /// Moving or transforming a view that hosts web content stops WebKit drawing into it, and so does a fully
    /// transparent start (hence 0.01).
    private static func readerTransition(_ view: NSView, entering: Bool, completion: (@MainActor () -> Void)? = nil) {
        if entering { view.alphaValue = 0.01 }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = Tokens.Motion.crossfade * Tokens.Motion.debugSlowdown
            ctx.timingFunction = Tokens.Motion.easeOut
            view.animator().alphaValue = entering ? 1 : 0.01
        }, completionHandler: Tokens.Motion.completion(completion))
    }

    private func updateReaderButton() {
        let tab = tabManager.selectedTab
        // Off in Settings, the button shows only while Reader is open: it's the way back to the page.
        sidebar.address.setReader(available: Reader.showsButton && tab?.isArticle == true, active: reader != nil && readerTab === tab)
    }

    private func updateWindowTitle() {
        let tab = tabManager.selectedTab
        // Every title change makes AppKit lay out the title bar again, so skip no-op changes. Setting `representedURL`
        // does too, even to nil, so it's never set: no document icon.
        let title = tab?.displayTitle ?? Brand.name
        if window?.title != title { window?.title = title }
        // Lets accessibility clients (1Password, Raycast, Shortcuts) know which page is showing; only when it changes,
        // as the title.
        let document = tab?.url?.absoluteString
        if window?.accessibilityDocument() != document { window?.setAccessibilityDocument(document) }
    }

    private func downloadsChanged() {
        let manager = DownloadManager.shared
        let mine = manager.items(isPrivate: tabManager.isPrivate)
        let active = mine.filter { $0.state == .downloading }
        let progress = active.isEmpty ? 1 : active.map(\.fractionCompleted).reduce(0, +) / Double(active.count)
        // A file that was coming and has landed: the buttons say so. Paused, cancelled or failed, they don't.
        let landed = mine.contains { $0.state == .finished && comingDownloads.contains($0.id) }
        comingDownloads = Set(active.map(\.id))
        sidebar.updateDownloads(active: active.count, hasAny: !mine.isEmpty, progress: progress, landed: landed)
        root.topBar.downloadsRing.update(active: active.count, progress: progress, landed: landed)
        refreshBarDownloads()
    }

    /// The downloads coming as the list last changed, to tell one that has landed from one stopped.
    private var comingDownloads: Set<UUID> = []

    /// The bar's Downloads (`TopBarView.downloadsButton`) is there while it has something to say: downloads coming, one
    /// just done (its check), or its panel or a download's row open under it; then it goes, softly.
    func refreshBarDownloads() {
        let bar = root.topBar
        // A paused download is still to come, and keeps it.
        let unfinished = DownloadManager.shared.items(isPrivate: tabManager.isPrivate).contains { $0.state == .downloading || $0.state == .paused }
        bar.downloadsWanted = unfinished || bar.downloadsRing.isCelebrating || DownloadsPanel.isOpen(from: bar.downloadsButton)
    }

    /// The bar's Downloads brought in for a moment (⌘J, a download's row), where the sidebar's is out of sight.
    func bringBarDownloads() {
        guard !(root.sidebarVisible || root.isSidebarFloatingVisible), root.showsTopBar, root.topBar.holdsAddress else { return }
        root.topBar.downloadsWanted = true
        root.topBar.layoutSubtreeIfNeeded()
    }

    /// The file's own icon lifts off where you clicked and arcs into the Downloads button, which answers with a
    /// small pulse: you see where it went without a word. With the sidebar hidden, just the pulse is skipped; with
    /// Reduce Motion, just the flight.
    #if DEBUG
    func debugFlyDownload(_ name: String) {
        sidebar.updateDownloads(active: 1, hasAny: true, progress: 0.35)
        flyDownload(DownloadItem(filename: name, sourceURL: nil, isPrivate: false), refresh: false)
    }
    #endif

    /// Downloads on their way to the button: one that finishes mid-flight waits for the landing before it's announced.
    private(set) var flyingDownloads: Set<UUID> = []

    private func flyDownload(_ item: DownloadItem, refresh: Bool = true) {
        if refresh { downloadsChanged() }
        sidebar.layoutSubtreeIfNeeded()
        let overlay = root.overlay
        guard let host = overlay.layer, let window else { return }
        // Into the sidebar's Downloads; with the sidebar hidden, the bar's after reload (come in for it), or with no
        // bar for it, the page's top corner, where its panel opens in place of a button.
        if refresh { root.topBar.layoutSubtreeIfNeeded() } else { bringBarDownloads() }
        let target = downloadsInSight
        // The landing is one moment: the file goes into the button and the panel opens out of it, showing the file
        // come in, and tidies itself away a while after it's done. The ring on the button says the rest.
        let land = { [weak self] in
            guard let self else { return }
            if refresh, !self.hasFloatingPanel, self.window?.isKeyWindow == true {
                DownloadsPanel.reveal(from: target, in: self, closingAfter: item)
            }
        }
        // With Reduce Motion nothing flies: it lands at once.
        guard !Tokens.Motion.reduceMotion else { land(); return }
        let card = root.cardFrame
        // From the pointer if it's over the page, otherwise the middle of the page.
        let mouse = overlay.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        let start = card.contains(mouse) ? mouse : NSPoint(x: card.midX, y: card.midY)
        floatingDownloads.layoutSubtreeIfNeeded()
        // Into the button, or the corner it stands for; a button out of sight, the page's top corner, where Downloads is.
        let end: NSPoint = target === downloadsSpot || !target.isHiddenOrHasHiddenAncestor
            ? overlay.convert(NSPoint(x: target.bounds.midX, y: target.bounds.midY), from: target)
            : NSPoint(x: card.minX + 24, y: card.minY + 24)
        let ext = (item.filename as NSString).pathExtension
        let icon = NSWorkspace.shared.icon(for: UTType(filenameExtension: ext) ?? .data)
        let size: CGFloat = 56
        let flyer = CALayer()
        flyer.contents = icon
        flyer.contentsGravity = .resizeAspect
        flyer.bounds = CGRect(x: 0, y: 0, width: size, height: size)
        flyer.position = end
        flyer.zPosition = 2000
        // Carried, like a row picked up: the small carry shadow.
        flyer.shadowColor = NSColor.black.cgColor
        flyer.shadowOpacity = 0.14
        flyer.shadowRadius = Tokens.Shadow.carryRadius
        flyer.shadowOffset = CGSize(width: 0, height: Tokens.Shadow.carryDrop)
        flyer.opacity = 0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        host.addSublayer(flyer)
        CATransaction.commit()
        // A throw, like a ball: it slows as it rises, hangs at the top for a beat, and speeds up as it drops into
        // the button. Sampled from a real parabola in time, so the speed comes from the arc itself.
        // High enough to read as a throw, never off the top of the page.
        // Started right at the page's top, it still rises a little, so the arc stays an arc.
        let topY = min(min(start.y, end.y) - 40, max(card.minY + 40, min(start.y, end.y) - max(200, min(340, abs(end.x - start.x) * 0.4 + 140))))
        let drop = end.y - start.y, rise = start.y - topY
        // y(t) = a·t² + b·t + y0 through both ends, with its highest point at topY (y grows downward).
        let a = ((2 * drop + 4 * rise) + max(0, (2 * drop + 4 * rise) * (2 * drop + 4 * rise) - 4 * drop * drop).squareRoot()) / 2
        let b = drop - a
        let samples = 36
        var points: [NSValue] = []
        for i in 0...samples {
            let t = CGFloat(i) / CGFloat(samples)
            // Sideways it eases a little, so the throw leaves quickly and settles straight down into the button.
            let side = 1 - pow(1 - t, 1.25)
            points.append(NSValue(point: NSPoint(x: start.x + (end.x - start.x) * side, y: start.y + b * t + a * t * t)))
        }
        // Slow and high, like Arc's: a lob you watch all the way down (`Motion.flight`), the one movement allowed past
        // `large` because it crosses the whole window. The parabola is sampled evenly in time, so its own shape sets
        // the speed: slowing as it rises, hanging at the top, quickening as it drops in.
        let duration = Tokens.Motion.flight * Tokens.Motion.debugSlowdown
        let move = CAKeyframeAnimation(keyPath: "position")
        move.values = points
        move.calculationMode = .linear
        move.timingFunction = CAMediaTimingFunction(name: .linear)
        let scale = CAKeyframeAnimation(keyPath: "transform.scale")
        // Grows to its size as it leaves and shrinks into the button: no overshoot, no tilt.
        scale.values = [0.6, 1.0, 0.5]
        scale.keyTimes = [0, 0.3, 1]
        scale.timingFunctions = [Tokens.Motion.easeOut, CAMediaTimingFunction(name: .linear)]
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0, 1, 1, 1]
        fade.keyTimes = [0, 0.1, 0.9, 1]
        let group = CAAnimationGroup()
        group.animations = [move, scale, fade]
        group.duration = duration
        flyingDownloads.insert(item.id)
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            self?.flyingDownloads.remove(item.id)
            Tokens.Motion.withoutAnimation { flyer.removeFromSuperlayer() }
            land()
        }
        flyer.add(group, forKey: "fly")
        CATransaction.commit()
    }

    // MARK: Traffic lights

    private var trafficLightsPicture: NSImage?
    /// Until this moment the sidebar is visually sliding, and the real traffic lights stay hidden.
    private var slideEndsAt = Date.distantPast
    private var isSliding: Bool { Date() < slideEndsAt }
    /// Until this moment the sidebar slides under the bar above the page with the lights staying put: its toggle
    /// stays put with them, in the bar, and the sidebar's own (riding with it) is out of sight.
    private var toggleHeldUntil = Date.distantPast
    private var holdsToggle: Bool { Date() < toggleHeldUntil }

    /// The chat's buttons and links.
    private func wire(_ chat: AIChatPanelView) {
        chat.onClose = { [weak self] in self?.setAIChatOpen(false) }
        chat.onOpenSettings = { [weak self] in
            guard let self else { return }
            SettingsPage.open(.aiFeatures, in: self)
        }
        chat.onOpenLink = { [weak self] url in
            guard let self else { return }
            self.tabManager.newTab(url: url, returningTo: self.selectedTab)
        }
        chat.onReturnToPage = { [weak self] in
            guard let self, let webView = self.selectedWebView else { return }
            self.window?.makeFirstResponder(webView)
        }
        // The pages beside the tab in its split or tile group go with a question too.
        chat.panesOf = { [weak self] tab in self?.tabManager.panes(of: tab) ?? [tab] }
        chat.onToggleFloat = { AIChat.floats.toggle() }
    }

    /// What the chat does to the window, and its closing when it's turned off.
    private func setUpAIChat() {
        root.onChatPanelMade = { [weak self] in self?.wire($0) }
        // The traffic lights move between the bar and a panel docked at the window's left as it comes and goes; the
        // pages of the spaces either side are drawn ahead again at the room they'd have now (floating, the chat takes
        // none; docked, as wide as it's been made).
        root.onFarPanelChange = { [weak self] in
            self?.layoutTrafficLights()
            self?.pagesRoomChanged()
        }
        // Floating, it stays out while you type in it or a menu from it is open.
        root.chatHeld = { [weak self] in
            guard let self, let chat = self.root.madeChatPanel else { return false }
            return chat.isTyping || MenuPanel.current?.anchor.map { $0.isDescendant(of: chat) } == true
        }
        aiChatToken = AIChat.changed.observe { [weak self] in
            guard let self else { return }
            // Docked or floating, in every window alike.
            if self.root.chatFloats != AIChat.floats { self.root.setChatFloats(AIChat.floats) }
            self.makeChatAhead()
            guard !AIChat.isOn, self.root.showsChatPanel else { return }
            self.showAIChat(false, animated: true, focus: false)
        }
        makeChatAhead()
    }

    /// With the chat turned on, its panel is made once the window has settled, so neither the window's opening nor the
    /// first ⌘E or swipe toward an open chat waits for it. Turned off, never.
    private func makeChatAhead() {
        guard AIChat.isOn, root.madeChatPanel == nil else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            self?.whenSpacesRest {
                guard let self, AIChat.isOn, self.window?.isVisible == true else { return }
                _ = self.root.chatPanel
            }
        }
    }

    /// While the sidebar slides, the real buttons hide and their picture moves with the sidebar.
    /// Visibility is recomputed from the clock, so nothing can leave the buttons stuck hidden.
    /// The pages' room changed size (the sidebar came or went, the window was resized, the bar above the page came
    /// or went): the spaces either side's pages are drawn ahead again at the sizes they'd show at now, so a switch
    /// to one shows them as they'll stay, not drawn at the old size and then laid out again, a jump.
    func pagesRoomChanged() {
        prepareSwipePictures()
    }

    private func sidebarSliding(_ duration: TimeInterval) {
        pagesRoomChanged()
        if !browserWindow.trafficLightsHidden, let image = browserWindow.trafficLightsImage() { trafficLightsPicture = image }
        // Docked and in the bar above the page, the lights are in the same spot: they stay put while the sidebar
        // slides out from under them or back, and go straight back to it as the floating sidebar leaves.
        // Beside a sidebar on the right they're in the bar holding the address the whole time, slid out or not; with
        // only a page's tools there, they ride in the sidebar at the window's other edge, and go with it.
        let barKeepsLights = root.sidebarOnRight && root.barHoldsAddress
        let stays = root.showsTopBar && (barKeepsLights || (!root.sidebarOnRight && !root.isSidebarFloatingVisible))
        // On either side the bar's toggle is where the sidebar's lands (on the right, both at the window's right end).
        if stays, duration > 0 {
            toggleHeldUntil = Date().addingTimeInterval(duration)
            DispatchQueue.main.asyncAfter(deadline: .now() + duration + 0.01) { [weak self] in self?.layoutTrafficLights() }
        }
        guard duration > 0, !stays else { slideEndsAt = .distantPast; layoutTrafficLights(); return }
        slideEndsAt = Date().addingTimeInterval(duration)
        layoutTrafficLights()
        DispatchQueue.main.asyncAfter(deadline: .now() + duration + 0.01) { [weak self] in perfMark("slide lights"); self?.layoutTrafficLights() }
    }

    func layoutTrafficLights() {
        let window = browserWindow
        // The sidebar's top row line can lag the window's layout as the sidebar comes or goes: the lights go on the
        // line it's moving to, never jumping there after.
        sidebar.topRowDrop = root.sidebarTopRowDrop
        let floating = root.isSidebarFloatingVisible
        let docked = root.sidebarVisible
        let sliding = isSliding
        // The picture shows only mid-slide, and only when the sidebar is (or is becoming) visible.
        // Not in full screen: the lights live in the title bar that comes down with the menu bar there, so a picture of
        // them on the sliding sidebar would only flash and vanish.
        let fullScreen = window.styleMask.contains(.fullScreen)
        // With the sidebar hidden they're out of sight, as in Dia, and come with the sidebar as it floats out over the
        // page. Beside a sidebar on the right, the bar holding the address keeps them always: the window's top left.
        // Without it they're in the sidebar's top row on either side, the page running up to the top as on the left
        // (#166), and a bar there for a page's tools alone leaves them be, as on the left.
        let onRight = root.sidebarOnRight
        let barKeepsLights = onRight && root.barHoldsAddress
        let inBar = root.showsTopBar && barKeepsLights
        let room = fullScreen || barKeepsLights ? 0 : window.trafficLightsWidth
        // Their room in the sidebar's row comes at once as it slides out, and goes only once it's out of sight, so
        // nothing in the row moves while it's on screen; until then their picture rides in it.
        if switchingSides || !(sliding && room < sidebar.trafficLightsWidth) { sidebar.trafficLightsWidth = room }
        sidebar.showTrafficLightsPicture(sliding && !fullScreen && sidebar.trafficLightsWidth > 0 ? trafficLightsPicture : nil)
        window.trafficLightsHidden = sliding || !(docked || floating || inBar)
        let container = root.sidebarContainer.frame
        let lightHeight = window.trafficLightHeight
        // Docked, from where the docked sidebar starts: the window's left edge, or on the right its width in from the
        // right edge.
        let dockedMinX = onRight ? root.bounds.width - root.sidebarWidth : 0
        // Docked, as far in from the window's corner as on the floating sidebar, which stands that far off its edges.
        let inset = docked && !inBar ? BrowserRootView.floatingSidebarInset : 0
        // Not dropped to the bar's line either: in the same spot docked as floating.
        let drop = docked && !inBar ? sidebar.topRowDrop : 0
        sidebar.lightsShift = CGVector(dx: onRight ? -inset : inset, dy: inset - drop)
        let x = (inBar ? 0 : docked ? dockedMinX + (onRight ? -inset : inset) : container.minX) + SidebarView.trafficLightsX
        // In the bar, on its middle line, wherever the bar starts: not the sidebar's line, which is still the docked
        // one while it slides away.
        let center = inBar ? root.topBarFrame.minY + Tokens.Sidebar.lightsCenter : (docked ? inset - drop : container.minY) + sidebar.trafficLightCenterY
        let y = center - lightHeight / 2
        window.trafficLightOrigin = NSPoint(x: x, y: y)
        if !sliding, docked || floating || inBar, let image = window.trafficLightsImage() { trafficLightsPicture = image }
        // No room for them in the bar while they're out of sight: the sidebar's toggle starts the bar. With a panel
        // docked at the window's left beside the bar (the chat, an extension's), they're in that panel's top row: the
        // room is the panel's, and the bar starts after it.
        let overPanel = inBar && !fullScreen && root.farPanelHoldsWindowCorner
        root.topBar.trafficLightsWidth = root.showsTopBar && barKeepsLights && !fullScreen && !overPanel ? window.trafficLightsWidth : 0
        let panelRoom = overPanel ? SidebarView.trafficLightsX + window.trafficLightsWidth + Tokens.Sidebar.lightsGap - root.sidePanelFrame.minX : 0
        root.chatLeadingRoom = panelRoom
        root.sidePanel.leadingRoom = panelRoom
        // With the bar above the page, the sidebar's toggle is the bar's, at its leading end whether the sidebar shows
        // or not, as Dia has it; the sidebar's own is for a window without the bar.
        root.topBar.showsSidebarButton = root.showsTopBar
        // The sidebar's Downloads out of sight: the bar's, after reload.
        root.topBar.showsDownloads = root.showsTopBar && root.topBar.holdsAddress && !root.sidebarVisible
        root.topBar.sidebarOnRight = onRight
        sidebar.isOnRight = onRight
        root.topBar.heldSidebarButtonOrigin = nil
        sidebar.sidebarButton.isHidden = root.showsTopBar
        sidebar.sidebarButton.alphaValue = 1
        sidebar.sidebarButton.isSelected = false
        // The tooltips only change with the sidebar shown or not and the shortcuts: made again only then, as each one
        // looks its shortcut up in the menus and setting one resets the view's tooltip tracking.
        let loading = selectedTab?.isLoading ?? false
        // Not while an installed web app's menu bar is the app's (`WebAppMenuBar`): it has none of these shortcuts.
        let menu = NSApp.mainMenu.map(ObjectIdentifier.init)
        guard lightsTips?.docked != docked || lightsTips?.loading != loading || lightsTips?.shortcuts != Shortcuts.generation
            || lightsTips?.menu != menu else { return }
        lightsTips = (docked, loading, Shortcuts.generation, menu)
        sidebar.sidebarButton.toolTip = Shortcuts.tooltip(docked ? String(localized: "Hide Sidebar", comment: "Tooltip of the sidebar button while the sidebar shows.")
                                                                  : String(localized: "Show Sidebar", comment: "Tooltip of the sidebar button while the sidebar is hidden."),
                                                           for: #selector(toggleBrowserSidebar(_:)))
        root.topBar.sidebarButton.toolTip = Shortcuts.tooltip(docked ? String(localized: "Hide Sidebar", comment: "Tooltip of the sidebar button while the sidebar shows.")
                                                                     : String(localized: "Show Sidebar", comment: "Tooltip of the sidebar button while the sidebar is hidden."),
                                                              for: #selector(toggleBrowserSidebar(_:)))
        sidebar.backButton.toolTip = Shortcuts.tooltip(String(localized: "Back", comment: "Tooltip of the sidebar's back button."), for: #selector(goBack(_:)))
        sidebar.forwardButton.toolTip = Shortcuts.tooltip(String(localized: "Forward", comment: "Tooltip of the sidebar's forward button."), for: #selector(goForward(_:)))
        sidebar.reloadButton.toolTip = SidebarView.reloadTip(loading: selectedTab?.isLoading ?? false)
        sidebar.downloadsButton.toolTip = Shortcuts.tooltip(String(localized: "Downloads", comment: "Tooltip of the sidebar's downloads button."), for: #selector(showDownloads(_:)))
        root.topBar.downloadsButton.toolTip = sidebar.downloadsButton.toolTip
    }

    /// What the traffic lights' layout last made the toolbar tooltips for.
    private var lightsTips: (docked: Bool, loading: Bool, shortcuts: Int, menu: ObjectIdentifier?)?

    func windowDidResize(_ notification: Notification) { layoutTrafficLights(); onStateChange?(); pagesRoomChanged() }
    func windowDidMove(_ notification: Notification) { onStateChange?() }
    func windowDidEndLiveResize(_ notification: Notification) { layoutTrafficLights() }
    func windowDidChangeOcclusionState(_ notification: Notification) { settleUnseenPages() }

    /// The pages in a window out of sight hand over the frames they owe (`BrowserWebView.settle`).
    private func settleUnseenPages() {
        guard let window, !window.occlusionState.contains(.visible), let tab = tabManager.selectedTab else { return }
        let pages = [tab] + tabManager.panes(of: tab).filter { $0 !== tab }
        pages.forEach { $0.webView?.settleOutOfSight() }
    }

    /// Bar behind the traffic lights when they drop down with the menu bar in full screen. AppKit draws nothing there
    /// when the page runs under the title bar, so with the sidebar hidden the buttons floated over the page. Uses the
    /// title bar material, like Safari's toolbar.
    private var fullScreenBar: NSVisualEffectView?

    private func showFullScreenBar(_ on: Bool) {
        fullScreenBar?.removeFromSuperview()
        fullScreenBar = nil
        guard on, let titlebar = browserWindow.standardWindowButton(.closeButton)?.superview else { return }
        let bar = NSVisualEffectView(frame: titlebar.bounds)
        bar.material = .titlebar
        bar.blendingMode = .behindWindow
        bar.state = .followsWindowActiveState
        bar.autoresizingMask = [.width, .height]
        titlebar.addSubview(bar, positioned: .below, relativeTo: nil)
        fullScreenBar = bar
    }

    /// The window's place before it went full screen: what's saved, so leaving full screen after a relaunch gives
    /// back the window you had, not one the size of the screen.
    private(set) var windowedFrame: NSRect?

    /// In full screen the traffic lights come down with the menu bar, in AppKit's title bar. Transparent, as Kavoom's
    /// is everywhere else, it left them floating over the page; there it gets the system's bar behind them, as in Safari.
    func windowWillEnterFullScreen(_ notification: Notification) {
        windowedFrame = window?.frame
        browserWindow.titlebarAppearsTransparent = false
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        browserWindow.titlebarAppearsTransparent = false
        showFullScreenBar(true)
        layoutTrafficLights()
        root.needsLayout = true
    }

    func windowWillExitFullScreen(_ notification: Notification) {
        showFullScreenBar(false)
        browserWindow.titlebarAppearsTransparent = true
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        showFullScreenBar(false)
        browserWindow.titlebarAppearsTransparent = true
        windowedFrame = nil
        layoutTrafficLights()
        root.needsLayout = true
    }
    func windowDidResignKey(_ notification: Notification) {
        switcher.windowResignedKey()
        spaceSwitcher.windowResignedKey()
        stopPaneFocus()
    }

    /// Whether the window has been in front yet (`windowDidBecomeKey`).
    private var hasBeenKey = false

    func windowDidBecomeKey(_ notification: Notification) {
        updateHandoff()
        if selectedTab?.isBlank == true { keepNewTabBarOpen() }
        // The first time the window comes forward, typing goes to the page.
        if !hasBeenKey {
            hasBeenKey = true
            // A new tab's bar takes it (`keepNewTabBarOpen`); with no page, nothing has it.
            if selectedTab?.isBlank != true, window?.firstResponder === window {
                window?.makeFirstResponder(selectedWebView)
            }
        }
        // Brand moments in other windows (Settings, Passwords) follow the space in front.
        Brand.themeChanged.send(())
        layoutTrafficLights()
        WindowManager.shared.windowBecameKey(self)
    }

    func windowWillClose(_ notification: Notification) {
        fadeTimer?.invalidate()
        numberHints?.stop()
        Autofill.shared.forget(windowOf: window)
        // The peeked page isn't one of the window's tabs: it goes with the window, not whenever this is freed.
        peek.close()
        closeCover(animated: false)
        // The mini player floats in a panel of its own: it goes with the window too.
        miniPlayer.windowClosing()
        // So is a folder's icon picker, and the event monitor it holds.
        iconPicker?.close()
        // Nor does Reader's key monitor outlive it.
        closeReader()
        // Nor the key monitors of the command bar, find and this window's panels, which stay installed until they close.
        commandBar.dismiss(restoringFocus: false)
        if findBar.isVisible { findBar.hide() }
        if SitePanel.isOpen(in: window) { SitePanel.closeCurrent() }
        if DownloadsPanel.isOpen(in: window) { DownloadsPanel.closeCurrent() }
        if let media = MediaPanel.current, media.window === window { media.close() }
        if let editor = SpaceEditorPanel.current, editor.window === window { editor.close() }
        // Nor the zoomed pane's Esc.
        if let monitor = zoomEscMonitor { NSEvent.removeMonitor(monitor) }
        zoomEscMonitor = nil
        // Its page is no longer on offer to your other devices.
        handoff?.invalidate()
        onClose?(self)
    }

    // MARK: Opening pages

    /// Opens a URL as requested, switching to an existing tab if the page is open. `sender`: who gave the address; a
    /// page's link (⌘-click, Reader) is `.page`. `httpFallback`: `url` is https for a scheme-less address, retried over
    /// http if unreachable (`CommandRanker.Destination`); Peek and new windows don't fall back.
    func open(_ url: URL, disposition: OpenDisposition = .foregroundTab, opener: Tab? = nil, allowSwitch: Bool = true, by sender: Tab.LoadSender = .mn,
              httpFallback: Bool = false) {
        // Settings' addresses open them in the sidebar; they're never a page.
        if SettingsPage.isSettings(url) { SettingsPage.open(SettingsPage.pane(for: url), in: self); return }
        // History's too: it shows over the pages.
        if HistoryPage.isHistory(url) { HistoryPage.open(in: self); return }
        // A page that comes to the front, or this one going somewhere, comes out from under Settings or History.
        if disposition == .foregroundTab || disposition == .currentTab { closeCover() }
        // A page that comes to the front, say a link from Mail, isn't left under the command bar the empty window opened with.
        if disposition == .foregroundTab || disposition == .currentTab, commandBar.isVisible { commandBar.dismiss(restoringFocus: false) }
        if allowSwitch, disposition == .foregroundTab, let existing = tabManager.existingTab(for: url) {
            tabManager.select(existing)
            return
        }
        switch disposition {
        case .currentTab:
            // Use the requesting tab, not the selected one: in a split they differ.
            if let tab = opener ?? tabManager.selectedTab {
                tab.load(url, by: sender, httpFallback: httpFallback)
            } else {
                tabManager.newTab(url: url, by: sender, httpFallback: httpFallback)
            }
        case .foregroundTab:
            tabManager.newTab(url: url, opener: opener, by: sender, httpFallback: httpFallback)
        case .backgroundTab:
            let tab = tabManager.newTab(url: url, select: false, opener: opener, by: sender, httpFallback: httpFallback)
            // Background link with the sidebar hidden: show a note. Not for tabs Kavoom opened itself (guide, restore).
            if sender == .page { newTabNote.show(tab) }
        case .peek:
            showPeek(url: url, configuration: nil, by: sender)
        case .newWindow:
            // A private window's links stay private.
            WindowManager.shared.newWindow(url: url, isPrivate: tabManager.isPrivate)
        case .privateWindow:
            WindowManager.shared.newWindow(url: url, showCommandBar: false, isPrivate: true)
        }
    }

    @discardableResult
    func showPeek(url: URL?, configuration: WKWebViewConfiguration?, by sender: Tab.LoadSender = .mn) -> WKWebView? {
        commandBar.dismiss(restoringFocus: false)
        return peek.show(url: url, configuration: configuration, opener: tabManager.selectedTab, by: sender)
    }

    private func sidebarContains(_ event: NSEvent) -> Bool { sidebarTakesScroll(at: event.locationInWindow) }

    /// Whether a scroll at this point (in the window's terms) is over the sidebar, to swipe between spaces
    /// (`sidebarScrollPoint`).
    func sidebarTakesScroll(at windowPoint: NSPoint) -> Bool {
        let container = root.sidebarContainer
        guard root.sidebarVisible || root.isSidebarFloatingVisible,
              let point = Self.sidebarScrollPoint(root.convert(windowPoint, from: nil), sidebar: container.frame, bounds: root.bounds,
                                                  onRight: root.sidebarOnRight) else { return false }
        // Only where the sidebar is what's under the pointer: a panel over it (Site Controls, a menu) keeps its own
        // scrolls, which would otherwise switch spaces behind it (#216). The handle on its edge by the page lies over
        // the sidebar's own edge too: there, inside the sidebar, the scroll is the sidebar's.
        let inWindow = root.convert(point, to: nil)
        let hit = root.hitTest(root.superview.map { $0.convert(inWindow, from: nil) } ?? inWindow)
        return Self.isInSidebar(hit, container) || hit is ResizeHandle
    }

    /// Where a scroll at `point` is over the sidebar, all in the window's terms: the point itself, or, from the strip
    /// between the sidebar and the window's edge beside it and a little past that edge, the sidebar's own edge there.
    /// The pointer pushed against the window's edge (where it takes that edge to resize the window, and where the
    /// hidden sidebar comes out from, a few points in from it) swipes between spaces as it does further in. Nil:
    /// not over the sidebar.
    nonisolated static func sidebarScrollPoint(_ point: NSPoint, sidebar: NSRect, bounds: NSRect, onRight: Bool) -> NSPoint? {
        var point = point
        if onRight {
            if point.x >= sidebar.maxX, point.x <= bounds.maxX + edgeReach { point.x = sidebar.maxX - 1 }
        } else if point.x < sidebar.minX, point.x >= bounds.minX - edgeReach {
            point.x = sidebar.minX + 1
        }
        return sidebar.contains(point) ? point : nil
    }

    /// How far past the window's edge a scroll still counts as over the sidebar beside it: the band outside the
    /// window where the pointer takes its edge.
    nonisolated static let edgeReach: CGFloat = 8

    /// Whether the view a point hits is the sidebar's, not something floating over it.
    static func isInSidebar(_ hit: NSView?, _ container: NSView) -> Bool {
        hit?.isDescendant(of: container) ?? false
    }

    /// Closes the peek, which floats above the page, so ⌘W puts it away before the tab. Find belongs to the tab and
    /// goes with it, as in Safari; Esc closes find on its own. Returns true if something closed.
    func dismissFloatingContent() -> Bool {
        if peek.isVisible { peek.close(); return true }
        return false
    }

    // MARK: Event interception

    private func intercept(_ event: NSEvent) -> Bool {
        if (event.type == .keyDown || event.type == .flagsChanged), switcher.handle(event) { return true }
        if switcher.handleMouse(event) { return true }
        if spaceSwitcher.handle(event) { return true }
        // A mouse's side buttons go back and forward (`BrowserWindow.SideButton`). In a split, the page under the
        // pointer is the one that goes, made the one you're in first as a click would, not whichever pane you were
        // last in (#170).
        if BrowserWindow.SideButton(event.type, button: event.buttonNumber) == .press, root.tiles != nil {
            focusPane(at: event.locationInWindow)
        }
        if event.type == .leftMouseDown, root.tiles != nil { focusPane(at: event.locationInWindow) }
        // In a split the pane the pointer comes to rest in becomes the one you're in (`PaneHoverFocus`); a press or a
        // key while it waits calls that off.
        switch event.type {
        case .mouseMoved where root.tiles != nil: pointerMoved(event)
        case .leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown: stopPaneFocus()
        default: break
        }
        // A click anywhere else finishes a name being typed into a sidebar row, as in Finder: rows don't take focus,
        // so without this the name stays open through drags and ⌘Z keeps going to it.
        if event.type == .leftMouseDown, let editor = window?.firstResponder as? NSTextView, editor.isFieldEditor,
           let field = editor.delegate as? NSTextField, field.isDescendant(of: sidebar.list),
           !field.bounds.contains(field.convert(event.locationInWindow, from: nil)) {
            window?.makeFirstResponder(nil)
        }
        #if DEBUG
        if event.type == .scrollWheel, sidebarContains(event) { DebugBridge.recordScroll(event) }
        #endif
        if event.type == .scrollWheel, !desk.isVisible, sidebarContains(event) {
            let handled = sidebar.handleSwipe(event)
            #if DEBUG
            DebugBridge.recordGesture(event, handled: handled, state: sidebar.debugSwipeState)
            #endif
            if handled { return true }
        }
        if event.type == .keyDown, #available(macOS 15.4, *), !event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
           ExtensionCenter.performCommand(for: event) {
            return true
        }
        return false
    }
}

extension BrowserWindowController: SwipeArrowHost {
    var swipeArrowLayer: NSView { root.overlay }
}

// MARK: - TabHost

extension BrowserWindowController: TabHost {
    var hostWindow: NSWindow? { window }

    func tab(_ tab: Tab, openURL url: URL, disposition: OpenDisposition, by sender: Tab.LoadSender = .page) {
        // Inside peek, another peek just navigates the card.
        // A page's link: the page's doing wherever it opens, never yours (Tab sends only links to the web here).
        if tab.isPeek, disposition == .peek { tab.load(url, by: sender); return }
        // A result opened from a search page keeps the search one Back away.
        if disposition == .backgroundTab || disposition == .foregroundTab, let current = tab.url, SearchFolding.isSearchResultsPage(current),
           let history = tab.interactionStateForSaving {
            let newTab = tabManager.newTab(url: nil, select: disposition == .foregroundTab, opener: tab, title: url.host(), site: url)
            newTab.restoreHistory(history, thenLoad: url, by: sender)
            if disposition == .backgroundTab { newTabNote.show(newTab, site: url) }
            return
        }
        open(url, disposition: disposition, opener: tab, allowSwitch: false, by: sender)
    }

    func tab(_ tab: Tab, routesLink url: URL, arrival: SiteRoutes.Arrival, inBackground: Bool) -> Bool {
        openRouted(url, arrival: arrival, from: tab, inBackground: inBackground, by: .page)
    }

    func tab(_ tab: Tab, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, features: WKWindowFeatures) -> WKWebView? {
        // Site routes (#286) apply to Open Link in New Tab and clicked new-tab links. Sized windows (sign-in pop-ups)
        // and peeks are skipped.
        if let url = action.request.url, Tab.route(forPageLink: url, from: tab.url) == .load,
           features.width == nil, features.height == nil {
            let pending = BrowserWebView.pendingDisposition(for: tab.webView)
            let clicked = pending == nil && action.navigationType == .linkActivated && PopupNotice.isUserInitiated(action)
            if pending == .foregroundTab || pending == .backgroundTab || clicked {
                let flags = action.modifierFlags
                let background = pending == .backgroundTab || (clicked && flags.contains(.command) && !flags.contains(.shift))
                if openRouted(url, arrival: .linkNewTab, from: tab, inBackground: background, by: .page) {
                    _ = BrowserWebView.takePendingDisposition(for: tab.webView)
                    return nil
                }
            }
        }
        if let pending = BrowserWebView.takePendingDisposition(for: tab.webView) {
            if pending == .peek { return showPeek(url: nil, configuration: configuration) }
            // A new window gets its own fresh page, not one tied to this tab (and a private one never shares anything).
            // From a private window, it is private too. Only a link to the web: an app's asks from the page here.
            if pending == .newWindow || pending == .privateWindow, let url = action.request.url {
                if Tab.route(forPageLink: url, from: tab.url) == .load {
                    WindowManager.shared.newWindow(url: url, showCommandBar: false, isPrivate: tabManager.isPrivate || pending == .privateWindow, by: .page)
                } else {
                    tab.openFromPage(url, isClick: true, asker: action.sourceFrame.securityOrigin)
                }
                return nil
            }
            let newTab = tabManager.newTab(url: nil, select: false, configuration: configuration, opener: tab, site: action.request.url)
            if pending == .backgroundTab { newTabNote.show(newTab, site: action.request.url) }
            return newTab.ensureWebView()
        }
        // Peeked pages open their links in the card itself, as the page's doing: an app's link asks, as it would
        // from the page, and the site's Block holds.
        if tab.isPeek, features.width == nil, features.height == nil, let url = action.request.url {
            tab.openFromPage(url, isClick: PopupNotice.isUserInitiated(action), asker: action.sourceFrame.securityOrigin)
            return nil
        }
        // Search folding: a result that wants a new tab replaces the search instead, so Back returns to it.
        if action.navigationType == .linkActivated, action.modifierFlags.intersection([.command, .shift, .option]).isEmpty,
           features.width == nil, features.height == nil,
           let current = tab.url, SearchFolding.isSearchResultsPage(current), let url = action.request.url {
            tab.openFromPage(url, isClick: PopupNotice.isUserInitiated(action), asker: action.sourceFrame.securityOrigin)
            return nil
        }
        // Sized window.open() calls are sign-in and payment popups: give them a real small window.
        if features.width != nil || features.height != nil || features.toolbarsVisibility?.boolValue == false {
            return PopupWindowController.open(configuration: configuration, features: features, parent: window, opener: tab)
        }
        let flags = action.modifierFlags
        let background = flags.contains(.command) && !flags.contains(.shift)
        let newTab = tabManager.newTab(url: nil, select: !background, configuration: configuration, opener: tab, site: action.request.url)
        return newTab.ensureWebView()
    }

    func tabDidRequestClose(_ tab: Tab) {
        // A peeked link that only fetched a file (or a page that closed itself): the card goes, not a tab.
        if tab.isPeek, peek.tab === tab { peek.close(); return }
        tabManager.close(tab)
    }

    /// A page loaded ahead for a link in `source` that opens a new tab (`LinkPreload`), shown as that tab.
    func openPreloaded(_ tab: Tab, from source: Tab) {
        tab.preloadOpened()
        tabManager.insertOpened(tab, from: source)
    }

    func tabWantsToReturnToOpener(_ tab: Tab) {
        guard let opener = tab.opener else { return }
        tabManager.returnPane(of: tab, to: opener)
        // The page closed itself: the tabs it opened stay.
        closeWithUndo(tab, alone: true)
        if !opener.isClosed { tabManager.select(opener) }
    }

    func tabWantsToBeShown(_ tab: Tab) {
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
        if tabManager.selectedTab !== tab { tabManager.select(tab) }
    }

    func tabWantsFocus(_ tab: Tab) {
        // Only another pane of the split on screen, unless one is zoomed over the rest (that one is where you are).
        guard let selected = tabManager.selectedTab, selected !== tab, !paneZoom.isZoomed,
              tabManager.partners(of: selected).contains(where: { $0 === tab }) else { return }
        tabManager.select(tab)
    }

    func tab(_ tab: Tab, hoveringLink url: URL?) {
        guard tab === tabManager.selectedTab || tab.isPeek else { return }
        // Nothing about the page while a panel is over it.
        linkStatus.show(hasFloatingPanel ? nil : url, in: tab.isPeek ? peek.contentFrame : root.cardFrame)
    }

    /// One floating thing at a time: the command bar, site panel, downloads and space editor each close the
    /// others when they open, and previews and the link bubble stay away while any of them is up.
    var hasFloatingPanel: Bool { commandBar.isVisible || hasOtherFloatingPanel }
    /// Something floating here other than the command bar.
    var hasOtherFloatingPanel: Bool {
        switcher.isActive || SitePanel.isOpen(in: window) || DownloadsPanel.isPanelOpen(in: window) || SpaceEditorPanel.current != nil || desk.isVisible || iconPicker != nil
    }

    /// A folder's icon picker or color wheel, when it's open in this window.
    private var iconPicker: SidebarPickerPanel? {
        SidebarPickerPanel.shown.flatMap { $0.window === window ? $0 : nil }
    }

    func closeFloatingPanels() {
        if commandBar.isVisible { commandBar.dismiss(restoringFocus: false) }
        SitePanel.closeCurrent()
        // The page corner's note on a download stays, out of the way (`closeForOther`).
        DownloadsPanel.closeForOther()
        MediaPanel.closeCurrent()
        SpaceEditorPanel.current?.close()
        iconPicker?.close()
        previews.hide()
        linkStatus.show(nil, in: root.cardFrame)
    }
}

// MARK: - SidebarDelegate

extension BrowserWindowController: SidebarDelegate {
    func sidebarFavorites(of space: UUID) -> SidebarFavorites? { favorites(of: space) }
    func listSelect(_ tab: Tab) { tabManager.select(tab) }
    func listOpenBookmark(_ bookmark: Bookmark) { tabManager.openBookmark(bookmark) }
    func listClose(_ tab: Tab) { closeWithUndo(tab) }
    func listClose(_ tabs: [Tab]) { closeManyWithUndo(tabs) }

    func listRenameBookmark(_ id: UUID, to name: String) {
        libraryChange(String(localized: "Rename Pinned Tab", comment: "Undo action name, shown in the Edit menu as Undo Rename Pinned Tab.")) { Library.shared.updateBookmark(id, title: name, named: true) }
    }

    // MARK: Undo (⌘Z) for sidebar actions

    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? { sidebarUndo }

    /// Settings › Tabs: after closing a pinned tab that went to another page, offer to pin that page instead.
    static var offersToPinWanderedPage: Bool {
        get { UserDefaults.standard.object(forKey: "OffersToPinWanderedPage") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "OffersToPinWanderedPage") }
    }

    /// Closes a tab; ⌘Z brings it back with its history, ⇧⌘Z closes it again. With the tabs under it folded away they
    /// close with it, as one step, and a toast says how many (#155); `alone` closes just this one.
    func closeWithUndo(_ tab: Tab, alone: Bool = false) {
        if !alone {
            let closing = tabManager.closing(tab)
            if closing.count > 1 { closeManyWithUndoToast(closing); return }
        }
        let wasBookmark = tab.bookmarkID != nil
        let id = tab.id
        // A pinned page you'd wandered away from: the pin keeps its own address, and the note offers to keep where
        // you were instead, so the page you were reading isn't simply gone.
        if let bookmarkID = tab.bookmarkID, let here = tab.url, let pin = Library.shared.bookmark(bookmarkID),
           TabManager.normalize(here) != TabManager.normalize(pin.url) {
            // The page it was on, by the name a pin would give it: taken before the tab goes.
            let title = TabManager.pinTitle(for: tab, at: here)
            tabManager.close(tab)
            // A private window never writes where it's been into your pins, so there's nothing to offer. Nor when you
            // turned the offer off: on a site like DeepSeek every new chat is a new address.
            guard !tabManager.isPrivate, Self.offersToPinWanderedPage else { return }
            // The note names the page you were on, the one it offers to pin (the pin's own page is in the sidebar). A
            // long title would stretch it across the page: its start says which.
            let page = title ?? here.host() ?? here.absoluteString
            let name = page.count > 32 ? String(page.prefix(31)).trimmingCharacters(in: .whitespaces) + "…" : page
            Toast.show(String(localized: "\(name) isn’t pinned", comment: "Toast after closing a pinned tab that had wandered to another page: that page isn't the pinned one, which the pin keeps. The placeholder is the title of the page the tab was on."), symbol: "pin",
                       action: (String(localized: "Pin This Page", comment: "Button in the toast after closing a pinned tab that had wandered: pins the page it was on instead."), { [weak self] in
                // The pin takes the page's name too (the one it had was the old page's), unless you named it.
                self?.libraryChange(String(localized: "Update Pinned Page", comment: "Undo action name, shown in the Edit menu as Undo Update Pinned Page.")) {
                    Library.shared.movePin(bookmarkID, to: here, pageTitle: title)
                }
            }), duration: 5, in: self)
            return
        }
        tabManager.close(tab)
        guard !wasBookmark else { return }
        sidebarUndo.registerUndo(withTarget: self) { controller in
            guard let reopened = controller.tabManager.reopenClosedTab(id) else { return }
            controller.sidebarUndo.registerUndo(withTarget: controller) { $0.closeWithUndo(reopened) }
            controller.sidebarUndo.setActionName(String(localized: "Close Tab", comment: "Undo action name, shown in the Edit menu as Undo Close Tab."))
        }
        sidebarUndo.setActionName(String(localized: "Close Tab", comment: "Undo action name, shown in the Edit menu as Undo Close Tab."))
    }

    /// Moves a tab within or between spaces, undoably. Within its space, the tabs nested under it come along; to
    /// another space it goes alone, and they move up a level where they are.
    func moveWithUndo(_ tab: Tab, to index: Int, in spaceID: UUID, nesting: TabManager.Nesting = .fit, grouping: TabManager.Grouping = .fit,
                      then done: (() -> Void)? = nil) {
        // To a space on another profile, an open page reloads there: that's asked first, wherever the move began (a
        // menu, a drag, the command bar).
        confirmProfileCrossing(tabManager.panes(of: tab), to: spaceID) { [weak self] in
            self?.moveNow(tab, to: index, in: spaceID, nesting: nesting, grouping: grouping)
            done?()
        }
    }

    /// Asks before pages that are loaded move to a space on another profile, where they're rebuilt with that
    /// profile's sign-ins and extensions; `move` runs at once when nothing would change profile. Undoing such a
    /// move doesn't ask: it only puts back what was.
    func confirmProfileCrossing(_ tabs: [Tab], to spaceID: UUID, then move: @escaping () -> Void) {
        // Not moved after all: a row dragged there goes back to where it was.
        ProfileSheets.confirmCrossing(tabs, to: spaceID, in: root.overlay, cancelled: { [weak self] in self?.sidebar.list.reload(animated: true) }, then: move)
    }

    /// The same question for a pinned page, whose open page goes where it does.
    private func confirmProfileCrossing(pinned id: UUID, to spaceID: UUID, then move: @escaping () -> Void) {
        let ids = Library.shared.pinnedSplit(containing: id).map(\.ids) ?? [id]
        confirmProfileCrossing(ids.compactMap { tabManager.bookmarkTab(for: $0) }, to: spaceID, then: move)
    }

    private func moveNow(_ tab: Tab, to index: Int, in spaceID: UUID, nesting: TabManager.Nesting, grouping: TabManager.Grouping) {
        pageChange(spaceID == tab.spaceID ? String(localized: "Move Tab", comment: "Undo action name, shown in the Edit menu as Undo Move Tab.") : String(localized: "Move to Space", comment: "Undo action name, shown in the Edit menu as Undo Move to Space.")) { [weak self] in
            guard let self else { return }
            let oldSpace = tab.spaceID
            if spaceID == oldSpace { tabManager.move(tab, to: index, nesting: nesting, grouping: grouping) } else { tabManager.moveTabToSpace(tab, spaceID: spaceID, at: index, grouping: grouping) }
            // Dropped into the space a drag opened, with the old page still showing: you're there now, so it's this tab.
            if spaceID != oldSpace, spaceID == tabManager.currentSpaceID, shownTab !== tabManager.selectedTab { tabManager.select(tab) }
        }
    }

    /// Sends a tab to another space. It leaves the screen, so a toast says where it went, with Undo to bring it back.
    func moveToSpaceWithToast(_ tab: Tab, spaceID: UUID) {
        guard let name = Library.shared.space(spaceID)?.name, spaceID != tab.spaceID else { return }
        moveWithUndo(tab, to: 0, in: spaceID) { [weak self] in self?.toastMoved(to: name) }
    }

    private func toastMoved(to name: String) {
        // Undo brings back this tab, never whatever else was done since.
        Toast.show(String(localized: "Moved to \(name)", comment: "Toast after a tab moves to another space. The name is the space's."), symbol: "arrow.right.square", action: (String(localized: "Undo", comment: "Button in a toast: takes back what was just done."), { [weak self] in
            guard let undo = self?.sidebarUndo, undo.canUndo, undo.undoActionName == String(localized: "Move to Space", comment: "Undo action name, shown in the Edit menu as Undo Move to Space.") else { return }
            undo.undo()
        }), duration: Toast.undoDuration, in: self)
    }

    /// Bookmarks a tab, undoably. A grouped tab pins its group unless `keepingGroup` is false.
    func bookmarkWithUndo(_ tab: Tab, at index: Int?, in spaceID: UUID, keepingGroup: Bool = true) {
        Tutorial.complete("pin")
        pageChange(String(localized: "Pin Tab", comment: "Undo action name, shown in the Edit menu as Undo Pin Tab.")) { [tabManager] in tabManager.bookmarkTab(tab, at: index, in: spaceID, keepingGroup: keepingGroup) }
    }

    /// Turns a bookmark back into a tab, undoably. Half of a pinned split unpins the pair.
    func unbookmarkWithUndo(_ bookmarkID: UUID, to index: Int?) {
        pageChange(String(localized: "Unpin Tab", comment: "Undo action name, shown in the Edit menu as Undo Unpin Tab.")) { [tabManager] in tabManager.unbookmark(bookmarkID, toIndex: index) }
    }

    /// A tab dropped on a pinned page: the two become one pinned split where the pinned page is, open side by side.
    func listPinSplit(_ tab: Tab, onto bookmarkID: UUID, tabOnRight: Bool) {
        guard !tabManager.isPrivate else { return }
        pageChange(String(localized: "Split View", comment: "Undo action name, shown in the Edit menu as Undo Split View.")) { [tabManager] in tabManager.pinSplit(tab, with: bookmarkID, tabOnRight: tabOnRight) }
    }

    /// A pinned page dropped on another: the two become one pinned split, open side by side.
    func listJoinPinned(_ bookmarkID: UUID, onto targetID: UUID, onRight: Bool) {
        guard !tabManager.isPrivate else { return }
        pageChange(String(localized: "Split View", comment: "Undo action name, shown in the Edit menu as Undo Split View.")) { [tabManager] in tabManager.joinPinned(bookmarkID, onto: targetID, onRight: onRight) }
    }

    /// A pinned page dropped on a tab: it comes down among the tabs, beside that one, and the two open side by side.
    func listUnpinSplit(_ bookmarkID: UUID, onto tab: Tab, pinnedOnRight: Bool) {
        guard !tabManager.isPrivate else { return }
        pageChange(String(localized: "Split View", comment: "Undo action name, shown in the Edit menu as Undo Split View.")) { [tabManager] in
            // From another space: into the tab's first, so the two end up side by side where the tab is.
            if Library.shared.spaceID(ofBookmark: bookmarkID) != tab.spaceID { Library.shared.moveBookmark(bookmarkID, to: Int.max, in: tab.spaceID) }
            let index = tabManager.tabs(in: tab.spaceID).firstIndex { $0 === tab }.map { $0 + 1 }
            if let unpinned = tabManager.unbookmark(bookmarkID, toIndex: index) {
                tabManager.makeSplit(tab, with: unpinned, otherOnRight: pinnedOnRight)
            }
        }
    }
    func listNewTab() { commandBar.show(mode: .newTab) }

    func listClearTabs() {
        // The tabs you've drifted away from, else every tab but yours (TabManager.tabsToClear).
        let closing = tabManager.tabsToClear(in: tabManager.currentSpaceID).tabs
        guard !closing.isEmpty else { return }
        closeManyWithUndo(closing, leavingSpaceEmpty: true)
        showClosedToast(closing.count)
    }

    /// "Closed 3 tabs", with an Undo that brings back these tabs, never whatever else was done since.
    func showClosedToast(_ count: Int) {
        Toast.show(String(localized: "Closed \(count) tabs", comment: "Toast after tabs are closed, with Undo."), symbol: "xmark.circle", action: (String(localized: "Undo", comment: "Button in a toast: takes back what was just done."), { [weak self] in
            guard let undo = self?.sidebarUndo, undo.canUndo, undo.undoActionName == String(localized: "Close Tabs", comment: "Undo action name, shown in the Edit menu as Undo Close Tabs.") else { return }
            undo.undo()
        }), duration: Toast.undoDuration, in: self)
    }
    func listHover(_ tab: Tab?, row: NSView?, bookmark: Bookmark?) {
        previews.hover(tab, row: row, bookmark: bookmark)
    }
    func listHoverClose(_ tab: Tab, hovering: Bool) {
        // Only closing the tab you're in brings another forward.
        if hovering, tabManager.selectedTab === tab {
            closingNext = tabManager.tabComingForward(ifClosing: tab)
            warmPage(of: closingNext)
        } else {
            warmer.letGo(closingNext)
            closingNext = nil
        }
    }

    /// Draws `tab`'s page ahead of it being shown (`PageWarmer`), if it can be: a live page of its own, here and not
    /// shown anywhere, at the size the card shows pages at now. Not a split's page, nor while the window shows a
    /// split: the card would show it at another size.
    func warmPage(of tab: Tab?) {
        guard let tab else { return }
        // Held still, it goes on first: the pointer resting on it, or ⌃Tab stopping on it, means you're about to go there.
        if tab.isFrozen, tab !== tabManager.selectedTab, window?.isVisible == true { tab.thaw() }
        guard canWarm(tab) else { return }
        warmer.warm(tab)
    }

    private func canWarm(_ tab: Tab) -> Bool {
        guard !tab.isClosed, tab.webView != nil, let selected = tabManager.selectedTab, tab !== selected else { return false }
        return tabManager.split(for: tab) == nil && tabManager.split(for: selected) == nil && tabManager.mayShow(tab)
            && !tabManager.isShownElsewhere(tab) && tab.developerInEffect.size == nil && !tab.isInMiniPlayer
            && !tab.isInPageFullScreen && window?.isVisible == true
    }

    /// The tab you were on before stays drawn ahead (`PageWarmer.keep`): ⌃Tab's first card, and the tab a keyboard
    /// switch most often goes back to, with no pointer resting anywhere to draw it ahead. Asleep, it stays asleep.
    private func keepPreviousPageWarm() {
        let selected = tabManager.selectedTab
        let shown = selected.map { tabManager.partners(of: $0) + [$0] } ?? []
        let previous = tabManager.recentTabs.first { tab in !shown.contains { $0 === tab } }
        warmer.keep(previous.flatMap { canWarm($0) ? $0 : nil }, after: PageWarmer.settle)
    }
    func listDragHoverSpace(at windowPoint: NSPoint) -> UUID? { sidebar.spaceDot(at: windowPoint) }
    func listDragEnded() {
        sidebar.clearDropTargets()
        sidebar.favorites.isDropTarget = false
        root.splitDropHint.show(nil)
    }
    func listFavoriteTile(for bookmarkID: UUID) -> NSView? { sidebar.favorites.tile(for: bookmarkID) }
    /// A drag that opened another space kept the page on screen. Dropped in that space, you stay there, with its
    /// own page, as if you'd switched to it; dropped back home, the page you were on stays in front. Either way the
    /// selection matches what's showing, so ⌘W closes the page you see.
    func listDropFinished() {
        guard shownTab !== tabManager.selectedTab else { return }
        if let shown = shownTab, tabManager.tab(with: shown.id) != nil, shown.spaceID == tabManager.currentSpaceID {
            tabManager.select(shown)
        } else {
            tabManager.settleInShownSpace()
            showSelectedTab()
        }
    }
    func listMoveBookmark(_ id: UUID, to index: Int, in spaceID: UUID) {
        confirmProfileCrossing(pinned: id, to: spaceID) { [weak self] in
            self?.pageChange(String(localized: "Move Pinned Tab", comment: "Undo action name, shown in the Edit menu as Undo Move Pinned Tab.")) { Library.shared.moveBookmark(id, to: index, in: spaceID) }
        }
    }
    /// A pinned page dropped at a place in the list, landing in a folder or out of one.
    func listMoveBookmark(_ id: UUID, to index: Int, in spaceID: UUID, folder: UUID?) {
        confirmProfileCrossing(pinned: id, to: spaceID) { [weak self] in
            self?.pageChange(String(localized: "Move Pinned Tab", comment: "Undo action name, shown in the Edit menu as Undo Move Pinned Tab.")) { Library.shared.moveBookmark(id, to: index, in: spaceID, folder: .some(folder)) }
        }
    }
    func listMoveFolder(_ id: UUID, to index: Int, in spaceID: UUID, parent: UUID?) {
        pageChange(parent == nil ? String(localized: "Move Folder", comment: "Undo action name, shown in the Edit menu as Undo Move Folder.") : String(localized: "Move into Folder", comment: "Undo action name, shown in the Edit menu as Undo Move into Folder.")) { Library.shared.moveFolder(id, to: index, in: spaceID, parent: .some(parent)) }
    }
    func listSetFolderOpen(_ id: UUID, _ open: Bool) {
        // Opening and closing isn't an edit to undo. Shut on purpose, it hides its pages that are open now, in any
        // window, as well as the rest (#154).
        let folders = Library.shared.spaces.first { $0.folders?.contains { $0.id == id } == true }?.folders ?? []
        let pages = open ? [] : folders.pages(in: id)
        let tucking = pages.filter { page in WindowManager.shared.controllers.contains { $0.tabManager.bookmarkTab(for: page) != nil } }
        Library.shared.setFolderOpen(id, open, tucking: tucking)
    }
    func listCloseGroup(_ id: UUID) { closeGroupWithUndo(id) }
    func listSetGroupOpen(_ id: UUID, _ open: Bool) {
        // Folding isn't undoable, as for folders.
        tabManager.setGroupOpen(id, open)
    }
    func listRenameGroup(_ id: UUID, to name: String) {
        pageChange(String(localized: "Rename Group", comment: "Undo action name, shown in the Edit menu as Undo Rename Group.")) { [tabManager] in tabManager.renameGroup(id, to: name) }
    }
    func listMoveGroup(_ id: UUID, to index: Int, in spaceID: UUID) {
        let tabs = tabManager.tabs(inGroup: id)
        confirmProfileCrossing(tabs.flatMap(tabManager.panes(of:)), to: spaceID) { [weak self] in
            guard let self else { return }
            pageChange(spaceID == tabs.first?.spaceID ? String(localized: "Move Group", comment: "Undo action name, shown in the Edit menu as Undo Move Group.")
                       : String(localized: "Move to Space", comment: "Undo action name, shown in the Edit menu as Undo Move to Space.")) { [tabManager] in
                tabManager.moveGroup(id, to: index, in: spaceID)
            }
        }
    }
    func listAddToGroup(_ tabs: [Tab], group: UUID) {
        let space = tabManager.tabs(inGroup: group).first?.spaceID ?? tabManager.currentSpaceID
        confirmProfileCrossing(tabs.filter { $0.spaceID != space }.flatMap(tabManager.panes(of:)), to: space) { [weak self] in
            guard let self else { return }
            pageChange(String(localized: "Add to Group", comment: "Undo action name, shown in Edit › Undo.")) { [tabManager] in
                for tab in tabs where tab.bookmarkID == nil {
                    // From another space: move it into the group's first spot.
                    if tab.spaceID != space { tabManager.moveTabToSpace(tab, spaceID: space, at: 0) }
                    tabManager.setGroup(of: tab, to: group)
                }
            }
        }
    }
    func listRenameFolder(_ id: UUID, to name: String) {
        libraryChange(String(localized: "Rename Folder", comment: "Undo action name, shown in the Edit menu as Undo Rename Folder.")) { Library.shared.renameFolder(id, to: name) }
    }
    func listAsOne(_ name: String, _ body: @escaping () -> Void) { pageChange(name, body) }
    func listSetFolder(of bookmarkID: UUID, to folderID: UUID?) {
        pageChange(folderID == nil ? String(localized: "Remove from Folder", comment: "Undo action name, shown in the Edit menu as Undo Remove from Folder.") : String(localized: "Add to Folder", comment: "Undo action name, shown in the Edit menu as Undo Add to Folder.")) { Library.shared.setFolder(of: bookmarkID, to: folderID) }
    }

    /// A new folder in the current space, holding these pinned pages (or none), named right away in the sidebar.
    /// `inside`: the folder it goes in; left out, the folder its pages share, if any.
    func newFolder(with bookmarkIDs: [UUID] = [], inside: UUID? = nil) {
        var made: BookmarkFolder?
        libraryChange(String(localized: "New Folder", comment: "Undo action name, shown in the Edit menu as Undo New Folder.")) {
            made = Library.shared.addFolder(named: String(localized: "New Folder", comment: "Name a new folder of pinned tabs gets, until it's renamed."), with: bookmarkIDs, in: tabManager.currentSpaceID,
                                            parent: inside.map { .some($0) } ?? .none)
        }
        guard let made else { return }
        revealNewFolder(made.id)
    }

    /// A folder just made shows, with its name ready to type.
    func revealNewFolder(_ id: UUID) {
        if SidebarListView.isCollapsed(tabManager.currentSpaceID) { SidebarListView.setCollapsed(tabManager.currentSpaceID, false) }
        sidebar.list.reload(animated: true)
        DispatchQueue.main.async { [weak self] in self?.sidebar.list.renameFolder(id) }
    }
    func listMove(_ tab: Tab, to index: Int, in spaceID: UUID, nesting: TabManager.Nesting, grouping: TabManager.Grouping) {
        moveWithUndo(tab, to: index, in: spaceID, nesting: nesting, grouping: grouping)
    }
    func listSetNestedTabsCollapsed(_ tab: Tab, _ collapsed: Bool) { tabManager.setNestedTabsCollapsed(tab, collapsed) }
    func listEditSpace(_ id: UUID, from anchor: NSView) {
        guard !tabManager.isPrivate else { return }
        openSpaceEditor(id, anchor: anchor)
    }
    func listBookmark(_ tab: Tab, at index: Int, in spaceID: UUID) {
        // Pins are shared by every window: a private one's tabs stay out of them.
        guard !tabManager.isPrivate else { return }
        confirmProfileCrossing([tab], to: spaceID) { [weak self] in self?.bookmarkWithUndo(tab, at: index, in: spaceID, keepingGroup: false) }
    }
    func listPinGroup(_ id: UUID, at index: Int, in spaceID: UUID, folder: UUID?) {
        // Pins are shared by every window: a private one's tabs stay out of them.
        let tabs = tabManager.tabs(inGroup: id)
        guard !tabManager.isPrivate, let first = tabs.first else { return }
        confirmProfileCrossing(tabs, to: spaceID) { [weak self] in
            guard let self else { return }
            Tutorial.complete("pin")
            self.pageChange(String(localized: "Pin Group", comment: "Item in a tab's context menu in the sidebar. The tab is in a group of tabs; the whole group pins as a folder.")) { [tabManager] in
                tabManager.bookmarkTab(first, at: index, in: spaceID, keepingGroup: true)
                // Dropped among a folder's pages or onto its row: the new folder goes in that one, where it was dropped.
                if let folder, let page = first.bookmarkID, let pinned = Library.shared.pinnedGroup(containing: page) {
                    Library.shared.moveFolder(pinned.id, to: index, in: spaceID, parent: .some(folder))
                }
            }
        }
    }
    func listUnbookmark(_ bookmarkID: UUID, to index: Int, under parent: UUID?, group: UUID?) {
        // Pins are shared by every window: a private one doesn't take them away.
        guard !tabManager.isPrivate else { return }
        let space = tabManager.currentSpaceID
        confirmProfileCrossing(pinned: bookmarkID, to: space) { [weak self, tabManager] in
            self?.pageChange(String(localized: "Unpin Tab", comment: "Undo action name, shown in the Edit menu as Undo Unpin Tab.")) {
                // Carried here from another space: into this one first, so it comes down among the tabs you're looking at.
                if Library.shared.spaceID(ofBookmark: bookmarkID) != space { Library.shared.moveBookmark(bookmarkID, to: Int.max, in: space) }
                tabManager.unbookmark(bookmarkID, toIndex: index, under: parent, group: group)
            }
        }
    }
    /// A tab in a window of its own, a little down and to the right of this one, so both stay in view.
    func moveToNewWindow(_ tab: Tab) {
        guard !tabManager.isPrivate, let frame = window?.frame else { return }
        let target = WindowManager.shared.newWindow(spaceID: tab.spaceID, showCommandBar: false)
        target.window?.setFrame(frame.offsetBy(dx: 30, dy: -30), display: true)
        move([tab], to: target, at: 0)
    }

    /// Whether a tab's menu offers Open in Kavoom Mini (and a tab ⌥-dragged out of the windows goes there).
    func canOpenInMini(_ tab: Tab) -> Bool {
        !tab.isClosed && MiniWindowController.canTake(tab.url, isPinned: tab.bookmarkID != nil, isPrivate: tabManager.isPrivate)
    }

    /// Open in Kavoom Mini: the tab's page, live, goes into a Kavoom Mini window over this one (or where the tab was
    /// let go, `point`), and the tab leaves the list, as if the page had been opened there. ⌘O there brings it back
    /// as a new tab; ⌘Z here puts it back in its place.
    func openInMini(_ tab: Tab, at point: NSPoint? = nil) {
        guard canOpenInMini(tab), let place = tabManager.release(tab) else { return }
        let mini = MiniWindowController.open(moving: tab, from: window, at: point)
        sidebarUndo.registerUndo(withTarget: self) { [weak mini] controller in
            guard let tab = mini?.handBack() else { return }
            controller.tabManager.putBack(tab, at: place)
            controller.window?.makeKeyAndOrderFront(nil)
            controller.sidebarUndo.registerUndo(withTarget: controller) { $0.openInMini(tab) }
            controller.sidebarUndo.setActionName(Self.openInMiniName)
        }
        sidebarUndo.setActionName(Self.openInMiniName)
    }

    static var openInMiniTitle: String {
        String(localized: "Open in Kavoom Mini", comment: "Item in a tab's context menu in the sidebar: moves the tab's page into a Kavoom Mini window (the small window for one page, without the sidebar). Kavoom Mini is a name, kept in Latin letters.")
    }

    private static var openInMiniName: String {
        String(localized: "Open in Kavoom Mini", comment: "Undo action name, shown in the Edit menu as Undo Open in Kavoom Mini.")
    }

    /// Tabs into another window's list at `index` (#167), pages and all, as they are: the window they land in shows
    /// the first and comes forward, and one ⌘Z there sends them back to where they were. A window the move leaves
    /// with no tabs closes, as in Chrome (`closeIfEmptied`).
    func move(_ tabs: [Tab], to target: BrowserWindowController, at index: Int) {
        let moving = tabs.filter { !$0.isClosed && $0.bookmarkID == nil && tabManager.tab(with: $0.id) === $0 }
        guard target !== self, let first = moving.first else { return }
        // Sharing windows (#162) already have them; show the first.
        if target.tabManager.store === tabManager.store {
            hand(first, to: target)
            return
        }
        let places = moving.map { tab in (tab, tabManager.tabs(in: tab.spaceID).firstIndex { $0 === tab } ?? 0) }
        let home = moveHome
        home.window = self
        home.frame = window?.frame
        home.space = tabManager.currentSpaceID
        // Each in at the same place, last first, so they keep their order.
        for tab in moving.reversed() { transfer(tab, to: target, at: index) }
        // The first is the one on screen there, whatever came in after it.
        if target.tabManager.selectedTab !== first { target.tabManager.select(first) }
        target.window?.makeKeyAndOrderFront(nil)
        target.sidebarUndo.registerUndo(withTarget: target) { target in
            let back = places.filter { tab, _ in target.tabManager.tab(with: tab.id) === tab }
            guard !back.isEmpty else { return }
            // Its window closed when they left: they come back in a window where it was.
            // Its window closed when they left: they come back in a window where it was, and so do tabs a later ⌘Z
            // sends back to it.
            let source: BrowserWindowController
            if let open = home.window, WindowManager.shared.controllers.contains(where: { $0 === open }) {
                source = open
            } else {
                source = WindowManager.shared.newWindow(spaceID: home.space, showCommandBar: false)
                if let frame = home.frame { source.window?.setFrame(frame, display: true) }
                source.moveHome = home
                home.window = source
            }
            // Lowest first, so each goes back in at the place it left.
            for (tab, index) in back.sorted(by: { $0.1 < $1.1 }) where target.tabManager.tab(with: tab.id) === tab {
                target.transfer(tab, to: source, at: index)
            }
            source.window?.makeKeyAndOrderFront(nil)
            target.closeIfEmptied()
        }
        target.sidebarUndo.setActionName(String(localized: "Move to Window", comment: "Undo action name, shown in the Edit menu as Undo Move to Window."))
        closeIfEmptied()
    }

    /// Shows `tab`'s page in `target`, a sharing window (#162), and brings it forward; this window selects another tab.
    private func hand(_ tab: Tab, to target: BrowserWindowController) {
        guard target !== self, target.tabManager.store === tabManager.store, !tab.isClosed else { return }
        target.tabManager.select(tab)
        tabManager.moveOn(from: tab)
        target.window?.makeKeyAndOrderFront(nil)
    }

    /// A tab into another window's list (`TabManager.take`); extensions hear it left this window for that one.
    private func transfer(_ tab: Tab, to target: BrowserWindowController, at index: Int) {
        let moved = target.tabManager.take(tab, from: tabManager, at: index)
        if #available(macOS 15.4, *) {
            for (page, place) in moved { ExtensionCenter.tabMoved(page, from: place, in: self) }
        }
    }

    /// Left with no tabs in any space by tabs moving out, the window closes, as in Chrome; pinned tabs and favorites
    /// are every window's, so they don't keep it. Not the only window: that one stays, as an empty window would.
    private func closeIfEmptied() {
        guard !tabManager.isPrivate, !tabManager.hasTabs, WindowManager.shared.controllers.contains(where: { $0 !== self }) else { return }
        // After the drag or menu that moved them is done with this window.
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.tabManager.hasTabs else { return }
            self.window?.close()
        }
    }

    func listDropOutside(_ tabs: [Tab], at screenPoint: NSPoint) -> Bool {
        guard !tabManager.isPrivate, let tab = tabs.first else { return false }
        let over = SidebarListView.window(at: screenPoint)
        // Let go with ⌥ held, one tab becomes a Kavoom Mini window there instead of a browser window.
        if NSEvent.modifierFlags.contains(.option), tabs.count == 1, canOpenInMini(tab),
           !WindowManager.shared.controllers.contains(where: { $0.window?.frame.contains(screenPoint) == true }) {
            openInMini(tab, at: screenPoint)
            return true
        }
        // Onto another window's page: the tabs go there, the first on screen.
        if let over, over !== self {
            guard !over.tabManager.isPrivate else { return false }
            over.window?.makeKeyAndOrderFront(nil)
            over.confirmProfileCrossing(tabs.flatMap(tabManager.panes(of:)), to: over.tabManager.currentSpaceID) { [weak self, weak over] in
                guard let self, let over else { return }
                self.move(tabs, to: over, at: 0)
            }
            return true
        }
        guard over == nil else { return false }
        // Somewhere that isn't a Kavoom window: a new window, roughly where the tab was let go.
        let target = WindowManager.shared.newWindow(spaceID: tab.spaceID, showCommandBar: false)
        if let window = target.window {
            var frame = window.frame
            frame.origin = NSPoint(x: screenPoint.x - 120, y: screenPoint.y - frame.height + 40)
            window.setFrame(frame, display: true)
        }
        move(tabs, to: target, at: 0)
        return true
    }

    func listDragOverFavorites(at windowPoint: NSPoint?, carrying: TabManager.SplitSide?) -> Bool {
        let favorites = sidebar.favorites
        // Favorites are shared by every window: a private one doesn't change them.
        guard let windowPoint, !tabManager.isPrivate else {
            favorites.isDropTarget = false
            return false
        }
        // An empty grid still takes drops in the band under the address, or under the top row with the address above
        // the page. It shows only while something is over it, and the band stays the same then, so the pointer at its
        // edge doesn't make the grid come and go (and a drop there land on it after all).
        var zone = favorites.convert(favorites.bounds, to: nil)
        if favorites.isHidden || !favorites.hasTiles {
            let top = sidebar.holdsAddress ? sidebar.address.convert(sidebar.address.bounds, to: nil).minY : zone.maxY
            zone = NSRect(x: zone.minX, y: top - Tokens.Space.x10, width: zone.width, height: Tokens.Space.x10)
        }
        let over = !tabManager.isPrivate && zone.insetBy(dx: 0, dy: -Tokens.Space.x2).contains(windowPoint)
        favorites.isDropTarget = over
        if over { favorites.hoverDrop(at: windowPoint, carrying: carrying) }
        return over
    }

    func listDropOnFavorites(_ items: [SidebarItem], dragged: SidebarItem) -> Bool {
        guard sidebar.favorites.isDropTarget, !tabManager.isPrivate else { return false }
        let index = sidebar.favorites.dropIndex, split = sidebar.favorites.splitTarget
        // The room the tiles made goes at once: the new favorite takes its place.
        sidebar.favorites.takeDrop()
        if let split {
            // A pinned page not loaded yet opens as part of the change, so ⌘Z puts it back unloaded.
            pageChange(String(localized: "Split View", comment: "Undo action name, shown in the Edit menu as Undo Split View.")) { [weak self] in
                guard let self else { return }
                let tab: Tab? = switch dragged {
                case .tab(let id): tabManager.tab(with: id)
                case .bookmark(let id): Library.shared.bookmark(id).map(tabManager.pageTab(for:))
                default: nil
                }
                if let tab { joinFavoriteWithUndo(tab, onto: split.id, onRight: split.onRight) }
            }
            return true
        }
        // Each a tile after the one before (a split's two pages make one), in list order.
        var slot = index
        for item in items {
            let tiles = Library.shared.favoriteTiles(in: tabManager.profile.id).count, at = slot
            switch item {
            case .tab(let id): if let tab = tabManager.tab(with: id) { favoriteWithUndo(tab, at: at) }
            case .bookmark(let id): pageChange(String(localized: "Add to Favorites", comment: "Undo action name, shown in the Edit menu as Undo Add to Favorites.")) { [tabManager] in tabManager.favoriteBookmark(id, at: at) }
            default: break
            }
            slot = slot.map { $0 + Library.shared.favoriteTiles(in: tabManager.profile.id).count - tiles }
        }
        return true
    }

    /// A folder's area takes a color, or none; it can be undone.
    func setColor(_ color: FolderColor?, forFolder id: UUID) {
        libraryChange(Self.changeColorName) { Library.shared.setColor(color?.id, forFolder: id) }
    }

    /// A tab group's area takes a color, or none, as a folder's does.
    func setColor(_ color: FolderColor?, forGroup id: UUID) {
        pageChange(Self.changeColorName) { [tabManager] in tabManager.setGroupColor(id, color?.id) }
    }

    private static var changeColorName: String { String(localized: "Change Color", comment: "Undo action name, shown in the Edit menu as Undo Change Color: a folder's or a group's color.") }

    /// The color wheel beside a folder's row, for a color of its own: the folder takes each move at once, and each
    /// time it's let go, a step ⌘Z takes back.
    func chooseCustomColor(forFolder id: UUID) {
        guard let folder = Library.shared.folder(id), let row = sidebar.list.folderRow(id) else { return }
        var before = folder.color
        showColorWheel(FolderColor(id: folder.color), beside: row) { [weak self] color, final in
            // Shown as it moves; kept, from where it was when the knob was picked up, as one change.
            Library.shared.setColor(color.id, forFolder: id)
            guard final else { return }
            Library.shared.setColor(before, forFolder: id)
            self?.setColor(color, forFolder: id)
            before = color.id
        }
    }

    /// The same for a tab group's color.
    func chooseCustomColor(forGroup id: UUID) {
        guard let group = tabManager.group(id), let row = sidebar.list.groupRow(id) else { return }
        var before = group.color
        showColorWheel(FolderColor(id: group.color), beside: row) { [weak self] color, final in
            guard let self else { return }
            self.tabManager.setGroupColor(id, color.id)
            guard final else { return }
            self.tabManager.setGroupColor(id, before)
            self.setColor(color, forGroup: id)
            before = color.id
        }
    }

    private func showColorWheel(_ color: FolderColor?, beside row: NSView, onChange: @escaping (FolderColor, Bool) -> Void) {
        closeFloatingPanels()
        let panel = FolderColorPanel(color: color, onChange: onChange)
        panel.show(beside: row, in: root.overlay, x: root.besideSidebar(width: panel.preferredWidth))
    }

    /// The icon grid beside the sidebar, level with the folder's row; each pick shows at once and can be undone.
    func chooseFolderIcon(_ id: UUID) {
        guard let folder = Library.shared.folder(id), let row = sidebar.list.folderRow(id) else { return }
        closeFloatingPanels()
        let set: (String?) -> Void = { [weak self] icon in
            self?.libraryChange(String(localized: "Change Icon", comment: "Undo action name, shown in the Edit menu as Undo Change Icon.")) { Library.shared.setIcon(icon, forFolder: id) }
        }
        // As a page's, a picture of your own can stand for it (#303); the stack, the first choice, puts it back.
        let panel = IconPickerPanel(noneSymbol: "rectangle.stack", selected: folder.icon, offersSiteIcon: false,
                                    onChooseImage: { [weak self] in self?.pickPageImage(forFolder: true) { set($0) } },
                                    onIconFromLink: { [weak self] in self?.pickLinkIcon { set($0) } }, onPick: set)
        panel.show(beside: row, in: root.overlay, x: root.besideSidebar(width: panel.preferredWidth))
    }

    /// The icon grid beside a tab's row, as for a folder; its plain choice is the site's own icon. A private window's
    /// tabs take one too: it lasts as long as the tab.
    func chooseIcon(for tab: Tab) {
        guard let row = sidebar.list.tabRow(tab.id) else { return }
        closeFloatingPanels()
        let id = tab.id
        // The plain choice is the site's own icon, shown as it is.
        let siteIcon = tab.favicon ?? tab.url.flatMap { FaviconStore.shared.cachedIcon(for: $0) }
        let panel = IconPickerPanel(noneSymbol: "globe", noneImage: siteIcon, noneToolTip: SidebarMenus.useSiteIconTitle, selected: tab.customIcon,
                                    onChooseImage: { [weak self] in if let self, let tab = self.tabManager.tab(with: id) { self.chooseImageIcon(for: tab) } },
                                    onIconFromLink: { [weak self] in
                                        self?.pickLinkIcon { icon in if let self, let tab = self.tabManager.tab(with: id) { self.setIconWithUndo(icon, for: tab) } }
                                    }) { [weak self] icon in
            guard let self, let tab = self.tabManager.tab(with: id) else { return }
            self.setIconWithUndo(icon, for: tab)
        }
        panel.show(beside: row, in: root.overlay, x: root.besideSidebar(width: panel.preferredWidth))
    }

    /// The icon grid beside a pinned page's row or a favorite's tile. Kept in the library, so never from a private
    /// window.
    func chooseIcon(forBookmark id: UUID) {
        guard !tabManager.isPrivate, let bookmark = Library.shared.bookmark(id) else { return }
        let anchor = Library.shared.isFavorite(id) ? sidebar.favorites.tile(for: id) : sidebar.list.bookmarkRow(id)
        guard let anchor else { return }
        closeFloatingPanels()
        let siteIcon = tabManager.bookmarkTab(for: id)?.favicon ?? FaviconStore.shared.cachedIcon(for: bookmark.url)
        let panel = IconPickerPanel(noneSymbol: "globe", noneImage: siteIcon, noneToolTip: SidebarMenus.useSiteIconTitle, selected: bookmark.icon,
                                    onChooseImage: { [weak self] in self?.chooseImageIcon(forBookmark: id) },
                                    onIconFromLink: { [weak self] in self?.pickLinkIcon { self?.setIconWithUndo($0, forBookmark: id) } }) { [weak self] icon in
            self?.setIconWithUndo(icon, forBookmark: id)
        }
        panel.show(beside: anchor, in: root.overlay, x: root.besideSidebar(width: panel.preferredWidth))
    }

    /// Choose Image… in the icon grid: uses an image file as the tab's icon (#303), copied into Kavoom's folder.
    func chooseImageIcon(for tab: Tab) {
        let id = tab.id
        pickPageImage { [weak self] icon in
            guard let self, let tab = self.tabManager.tab(with: id) else { return }
            self.setIconWithUndo(icon, for: tab)
        }
    }

    /// Choose Image… for a pinned page or a favorite.
    func chooseImageIcon(forBookmark id: UUID) {
        guard !tabManager.isPrivate, Library.shared.bookmark(id) != nil else { return }
        pickPageImage { [weak self] icon in self?.setIconWithUndo(icon, forBookmark: id) }
    }

    /// The icon grid for a site, from Site Controls (#310): every tab, pinned page and favorite on the site uses it
    /// unless it has its own. Use Site Icon reverts. Private windows keep it only for the window.
    func chooseSiteIcon(for tab: Tab, at point: NSPoint, besideSidebar: Bool) {
        guard let site = SiteIcons.site(of: tab.url) else { return }
        closeFloatingPanels()
        let store = tabManager.privateStore
        let siteIcon = tab.favicon ?? tab.url.flatMap { FaviconStore.shared.cachedIcon(for: $0) }
        let set: (String?) -> Void = { icon in SiteIcons.set(icon, forSite: site, privateStore: store) }
        let panel = IconPickerPanel(noneSymbol: "globe", noneImage: siteIcon, noneToolTip: SidebarMenus.useSiteIconTitle,
                                    selected: SiteIcons.icon(forSite: site, privateStore: store),
                                    onChooseImage: { [weak self] in self?.pickPageImage(forSite: true, set) },
                                    onIconFromLink: { [weak self] in self?.pickLinkIcon(set) }, onPick: set)
        if besideSidebar {
            let x = root.besideSidebar(width: panel.preferredWidth)
            panel.show(at: NSPoint(x: x, y: point.y), in: root.overlay, growsFrom: CGPoint(x: root.sidebarOnRight ? 1 : 0, y: 0.1))
        } else {
            panel.show(at: point, in: root.overlay, growsFrom: CGPoint(x: 0.5, y: 0))
        }
    }

    private func pickPageImage(forSite: Bool = false, forFolder: Bool = false, _ done: @escaping (String) -> Void) {
        guard let window else { return }
        closeFloatingPanels()
        let panel = NSOpenPanel()
        panel.allowedContentTypes = PageImageIcon.types
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = String(localized: "Choose", comment: "Button of the panel that picks an image file as a tab's, pinned tab's or favorite's icon.")
        panel.message = forSite
            ? String(localized: "Choose an image to use as this site’s icon.", comment: "Message of the panel that picks an image file (SVG, PNG and others) as a whole site's icon, from Choose Image… under the icon choices Site Controls opens.")
            : forFolder
            ? String(localized: "Choose an image to use as this folder’s icon.", comment: "Message of the panel that picks an image file (SVG, PNG and others) as a folder's icon in the sidebar, from Choose Image… under its icon choices.")
            : String(localized: "Choose an image to use as this page’s icon.", comment: "Message of the panel that picks an image file (SVG, PNG and others) as a tab's, pinned tab's or favorite's icon, from Choose Image… under its icon choices.")
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.usePageImage(url, done)
        }
    }

    /// From Link… under the icon choices: asks for a website's address and keeps that website's own icon as a picture
    /// of your own, as Choose Image… keeps a file.
    func pickLinkIcon(_ done: @escaping (String) -> Void) {
        guard let host = window?.contentView else { return }
        closeFloatingPanels()
        let field = FilledField(placeholder: "github.com")
        FormSheet.show(in: host, title: String(localized: "Icon from a Link", comment: "Title of the sheet From Link… opens under the icon choices: it asks for a website whose own icon to use."),
                       symbol: "link",
                       message: String(localized: "Type a website’s address or paste a link to it: its own icon is used.", comment: "Under the title of the sheet that takes an icon from a website's address, from From Link… under the icon choices."),
                       rows: [FormSheet.Row(label: nil, view: field)],
                       confirmTitle: String(localized: "Use Icon", comment: "Button of the sheet that takes an icon from a website's address."),
                       canConfirm: { [weak field] in Self.linkIconURL(field?.stringValue ?? "") != nil }) { [weak self] confirmed in
            guard confirmed, let url = Self.linkIconURL(field.stringValue) else { return }
            self?.useLinkIcon(url, done)
        }
    }

    /// Fetches `url`'s website's icon and keeps it as a picture of your own, or says it couldn't.
    func useLinkIcon(_ url: URL, _ done: @escaping (String) -> Void) {
        FaviconStore.shared.icon(for: url) { [weak self] image in
            guard let self else { return }
            guard let image, let tiff = image.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else {
                self.linkIconFailed()
                return
            }
            Task { [weak self] in
                do throws(PageImageIcon.Failure) {
                    done(try await PageImageIcon.store(png))
                } catch {
                    self?.linkIconFailed()
                }
            }
        }
    }

    private func linkIconFailed() {
        guard let host = window?.contentView else { return }
        ConfirmSheet.notice(in: host, title: String(localized: "Couldn’t get an icon from this link", comment: "Title of the notice when From Link… under the icon choices found no icon at the website's address."),
                            message: String(localized: "The website didn’t give one. Try its main address, like github.com.", comment: "Message of the notice when From Link… under the icon choices found no icon at the website's address."))
    }

    /// The website an address typed into From Link… means: a link as it is, or an address with no scheme (github.com)
    /// over https; nil for anything that isn't one.
    nonisolated static func linkIconURL(_ text: String) -> URL? {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty, !typed.contains(" ") else { return nil }
        let full = typed.contains("://") ? typed : "https://" + typed
        guard let url = URL(string: full), url.scheme == "http" || url.scheme == "https",
              let host = url.host(), host.contains(".") || host == "localhost" else { return nil }
        return url
    }

    /// Reads the file into an icon, or shows why it can't.
    func usePageImage(_ url: URL, _ done: @escaping (String) -> Void) {
        Task { [weak self] in
            do throws(PageImageIcon.Failure) {
                done(try await PageImageIcon.store(url))
            } catch {
                guard let host = self?.window?.contentView else { return }
                ConfirmSheet.notice(in: host, title: String(localized: "Couldn’t use this picture", comment: "Title of the notice when an image file chosen as a page's icon can't be used."),
                                    message: Self.pageImageFailure(error))
            }
        }
    }

    static func pageImageFailure(_ failure: PageImageIcon.Failure) -> String {
        switch failure {
        case .tooLarge:
            String(localized: "That file is larger than 1 MB. Choose a smaller image.", comment: "Message of the notice when an image file chosen as a page's icon is too big.")
        case .unreadable:
            String(localized: "Kavoom can’t read that file as an image. Choose an SVG, PNG, JPEG, HEIC, PDF or ICNS file.", comment: "Message of the notice when an image file chosen as a page's icon can't be read.")
        }
    }

    func listSplit(_ tab: Tab, with other: Tab, otherOnRight: Bool) { splitWithUndo(tab, with: other, otherOnRight: otherOnRight) }
    func listJoinSplit(_ tab: Tab, onto other: Tab, onRight: Bool) {
        guard let kind = tabManager.joining(tab, onto: other, onRight: onRight) else { return }
        pageChange(String(localized: "Split View", comment: "Undo action name, shown in the Edit menu as Undo Split View.")) { [tabManager] in
            tabManager.tile(tab, beside: other, kind)
        }
    }
    func listZoomPane(_ tab: Tab) { toggleZoom(tab) }

    func listDragOverPage(at windowPoint: NSPoint?, item: SidebarItem) {
        guard let windowPoint, canDropBeside(item), let current = shownTab ?? tabManager.selectedTab else { root.splitDropHint.show(nil); return }
        showDropHint(at: windowPoint, beside: current)
    }

    /// Where a tab let go at a window point would open beside `current` and the pages with it (#160): the hint over
    /// that half or quarter, with a tick as it moves to another.
    func showDropHint(at windowPoint: NSPoint, beside current: Tab) {
        root.splitDropHint.follow(windowPoint)
        let drop = root.splitDropHint.drop(at: windowPoint, shape: tabManager.split(for: current)?.shape, gap: root.paneGap)
        if let drop, drop.kind != root.splitDropHint.drop?.kind { Haptics.snap() }
        root.splitDropHint.show(drop)
    }

    func listDropOnPage(_ item: SidebarItem) -> Bool {
        let drop = root.splitDropHint.drop
        root.splitDropHint.show(nil)
        // The page showing, which after a space flip mid-drag isn't that space's selected tab.
        guard let drop, canDropBeside(item), let current = shownTab ?? tabManager.selectedTab else { return false }
        // A pinned page not loaded yet opens as part of the change, so ⌘Z puts it back unloaded.
        pageChange(String(localized: "Split View", comment: "Undo action name, shown in the Edit menu as Undo Split View.")) { [weak self] in
            guard let self else { return }
            let tab: Tab? = switch item {
            case .tab(let id): tabManager.tab(with: id)
            case .bookmark(let id): Library.shared.bookmark(id).map(tabManager.pageTab(for:))
            default: nil
            }
            guard let tab else { return }
            // Beside a page alone the two make a split, as they always did; into a split or a group, it's tiled in.
            if tabManager.split(for: current) == nil, case .place(let region, _) = drop.kind {
                splitWithUndo(current, with: tab, otherOnRight: region == .right || region == .bottom, vertical: !region.isColumn)
            } else {
                tabManager.tile(tab, beside: current, drop.kind)
            }
        }
        return true
    }

    /// Another tab, or a pinned page beside a tab, opens beside the page you're on; neither may already be half of a
    /// split. Into a split of two tabs or a tile group of three, another tab of its own (`TabManager.canTile`).
    private func canDropBeside(_ item: SidebarItem) -> Bool {
        guard let current = shownTab ?? tabManager.selectedTab else { return false }
        switch item {
        case .tab(let id):
            guard let tab = tabManager.tab(with: id) else { return false }
            return tabManager.canTile(tab, beside: current)
        case .bookmark(let id):
            // Not loaded yet, it opens at its pinned address.
            guard current.bookmarkID == nil else { return false }
            return TabManager.canSplit(tabManager.splitSide(ofBookmark: id), onto: tabManager.splitSide(of: current))
        default:
            return false
        }
    }

    func listMoveToWindow(_ tabs: [Tab], controller: BrowserWindowController, index: Int) -> Bool {
        guard !tabManager.isPrivate, !controller.tabManager.isPrivate else { return false }
        controller.window?.makeKeyAndOrderFront(nil)
        let space = controller.tabManager.currentSpaceID
        controller.confirmProfileCrossing(tabs.flatMap(tabManager.panes(of:)), to: space) { [weak self, weak controller] in
            guard let self, let controller else { return }
            guard controller.tabManager.store === self.tabManager.store, let first = tabs.first else {
                self.move(tabs, to: controller, at: index)
                return
            }
            // Sharing windows (#162): move to the same list position in that window's space and show the first.
            controller.pageChange(String(localized: "Move to Window", comment: "Undo action name, shown in the Edit menu as Undo Move to Window.")) {
                // Insert last first at one index to keep their order.
                for tab in tabs.reversed() where !tab.isClosed && tab.bookmarkID == nil {
                    // Index counted with the tab still in the list, as the other window draws it; moves count without.
                    let at = controller.tabManager.tabs(in: space).firstIndex { $0 === tab } ?? Int.max
                    if tab.spaceID == space { controller.tabManager.move(tab, to: at < index ? index - 1 : index) } else { controller.tabManager.move(tab, to: index, in: space) }
                }
            }
            self.hand(first, to: controller)
        }
        return true
    }

    func listMovePinnedToWindow(_ bookmarkID: UUID, controller: BrowserWindowController, at screenPoint: NSPoint) -> NSView? {
        guard !tabManager.isPrivate, !controller.tabManager.isPrivate else { return nil }
        return controller.takePinned(bookmarkID, from: self, at: screenPoint)
    }

    func listSwitchSpaceDuringDrag(_ spaceID: UUID) {
        // Switch without changing the selected tab, so the page doesn't jump while you drag.
        tabManager.showSpaceKeepingPage(spaceID)
    }

    func listMenu(forMarked items: [SidebarItem]) -> NSMenu? { SidebarMenus.markedMenu(for: items, controller: self) }

    /// Pinned pages for picked rows, pinning the tabs among them (in order) first.
    func pinnedIDs(for items: [SidebarItem]) -> [UUID] {
        items.compactMap { item in
            switch item {
            case .bookmark(let id): return id
            case .tab(let id):
                guard let tab = tabManager.tab(with: id), tab.url != nil else { return nil }
                if tab.bookmarkID == nil { bookmarkWithUndo(tab, at: nil, in: tab.spaceID, keepingGroup: false) }
                return tab.bookmarkID
            default: return nil
            }
        }
    }

    func listMenu(for item: SidebarItem) -> NSMenu? {
        switch item {
        case .header: return sidebarSpaceMenu(for: tabManager.currentSpaceID)
        case .tab(let id): return tabManager.tab(with: id).map { SidebarMenus.tabMenu(for: $0, controller: self) }
        case .bookmark(let id): return Library.shared.bookmark(id).map { SidebarMenus.bookmarkMenu(for: $0, controller: self) }
        case .tabGroup(let id): return tabManager.group(id).map { SidebarMenus.groupMenu(for: $0, controller: self) }
        default: return nil
        }
    }

    func listMenuPanel(for item: SidebarItem) -> [MenuPanel.Entry]? {
        guard case .folder(let id) = item, let folder = Library.shared.folder(id) else { return nil }
        return SidebarMenus.folderMenu(for: folder, controller: self)
    }

    func sidebarOpenCommandBar() { commandBar.show(mode: .editCurrent) }
    func sidebarSwitchSpace(_ id: UUID) { tabManager.switchToSpace(id) }
    func sidebarAddMenu() -> [MenuPanel.Entry] { SidebarMenus.addPanel(controller: self) }
    func sidebarBlankMenu() -> [MenuPanel.Entry] { SidebarMenus.blankPanel(controller: self) }
    /// Same as ⌘T: the new tab command bar, or an extension's new tab page.
    func sidebarDoubleClickedBlank() { if !(commandBar.isVisible && commandBar.mode == .newTab) { newTab(nil) } }
    func sidebarShowDownloads(from view: NSView) { DownloadsPanel.show(from: view, in: self) }
    func sidebarSpaceMenu(for id: UUID) -> NSMenu? {
        let menu = SidebarMenus.spaceMenu(for: id, controller: self)
        return menu.items.isEmpty ? nil : menu
    }
}

// MARK: - Debug hooks

#if DEBUG
extension BrowserWindowController {
    func debugHover(index: Int) {
        let tabs = tabManager.currentTabs
        guard tabs.indices.contains(index), let row = sidebar.list.row(for: tabs[index]) else { previews.debugRow = nil; return }
        previews.debugRow = row
        previews.hover(tabs[index], row: row, bookmark: nil)
    }
    var debugTabSwitcher: TabSwitcher { switcher }
    /// `switcher [left|right|up|down|esc]`: Control+Tab pressed (Control left held), or a key while its cards are up.
    func debugSwitcher(_ key: String = "") {
        let keys: [String: (UInt16, String)] = ["": (48, "\t"), "left": (123, ""), "right": (124, ""), "up": (126, ""), "down": (125, ""), "esc": (53, "\u{1b}")]
        guard let (code, chars) = keys[key] else { return }
        let down = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.control], timestamp: 0, windowNumber: window?.windowNumber ?? 0,
                                    context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!
        _ = switcher.handle(down)
    }
    func debugSpaceSwitcher(_ arg: String) {
        if arg.hasPrefix("state ") {
            try? spaceSwitcher.debugState.write(toFile: String(arg.dropFirst(6)), atomically: true, encoding: .utf8)
            return
        }
        // "again" and "back": ⌥⌘S and ⇧⌥⌘S pressed while it's up, as the window hands them over.
        let keys: [String: (UInt16, String, NSEvent.ModifierFlags)] = [
            "down": (125, "", []), "up": (126, "", []), "tab": (48, "\t", []), "return": (36, "\r", []), "esc": (53, "\u{1b}", []),
            "again": (1, "s", [.command, .option]), "back": (1, "S", [.command, .option, .shift]),
        ]
        guard let (code, chars, flags) = keys[arg] ?? Int(arg).map({ (UInt16(18), String($0), []) }) else { showSpaceSwitcher(nil); return }
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window?.windowNumber ?? 0,
                                     context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!
        _ = spaceSwitcher.handle(event)
    }
}
#endif

// MARK: - The command bar in a browser window

extension BrowserWindowController: CommandBarHost {
    var commandBarOverlay: NSView { root.overlay }
    var commandBarPageFrame: NSRect { root.cardFrame }
    /// A split pane's address when asked for; else the sidebar's while the sidebar shows docked. The address above the
    /// page is none: small in the bar's middle, it opens the command bar itself over the page, where ⌘T's opens, the
    /// address in it to change, as Safari's opens its field.
    func commandBarAnchor(asked: NSView?) -> NSView? {
        if let asked { return asked }
        // In split view under the bar, the bar's address steps aside: the address of the pane you're in, as ⌘L edits
        // that pane's page.
        if root.stripsInBar { return focusedPaneAddress.isHidden ? nil : focusedPaneAddress }
        // The bar's own field, Safari's way, when it shows a site; with none (too narrow, a page with no address), the
        // bar centered over the page.
        if root.showsTopBar, root.topBar.holdsAddress { return root.topBar.pill.isHidden ? nil : root.topBar.pill }
        if root.showsTopBar { return sidebar.address }
        return root.sidebarVisible && !root.isSidebarFloatingVisible ? sidebar.address : nil
    }
    var commandBarTabs: TabManager? { tabManager }
    var commandBarAnchorsInBar: Bool {
        root.showsTopBar && root.topBar.holdsAddress && !root.stripsInBar && !root.topBar.pill.isHidden
    }
    /// A pane's field up in the bar: the bar opens at that field's own size, as over Kavoom Mini's.
    var commandBarFitsAnchor: Bool { root.showsTopBar && root.stripsInBar }
    var commandBarIsMovable: Bool { true }
    var commandBarProfile: Profile { tabManager.profile }
    var commandBarTab: Tab? { tabManager.selectedTab }
    var commandBarNewTabPage: NewTabPageView? { root.card.showsNewTabPage ? root.card.newTabPage : nil }
    var commandBarSpace: SpaceInfo? { tabManager.currentSpace }
    var commandBarIsPrivate: Bool { tabManager.isPrivate }

    /// One floating thing at a time. Over the tab overview, the overview steps aside: whatever you open or search for
    /// shows in the window, not behind the overview.
    func commandBarDidHide() {
        root.card.showsNewTabField = true
        root.emptyField.field.isHidden = false
        coverAddress(false)
        keepNewTabBarOpen()
    }

    /// The address the command bar lies over (the capsule above the page, or the focused pane's in a split) shows
    /// nothing of its own meanwhile: the panel is translucent, and its link, site and buttons showed through it.
    private func coverAddress(_ covered: Bool) {
        root.topBar.addressIsCovered = covered && commandBarAnchorsInBar
        for view in coveredPaneViews { view.alphaValue = 1 }
        coveredPaneViews = []
        if covered, root.stripsInBar, let address = focusedPaneAddress as? PaneAddressView {
            coveredPaneViews = [address, address.leadingMark]
            coveredPaneViews.forEach { $0.alphaValue = 0 }
        }
    }

    /// A new tab's page always has its bar open, ready to type in: it comes back as soon as it goes (Esc empties it).
    /// Anything else floating here first (naming a new space, say) has its turn: the bar comes once it's closed. Up
    /// already, typing goes back to it: on a new tab's page, it's where typing goes, whatever was clicked.
    func keepNewTabBarOpen() {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.window?.isVisible == true, self.selectedTab?.isBlank == true, !self.hasOtherFloatingPanel,
                  self.root.card.showsNewTabPage else { return }
            if self.commandBar.isVisible {
                if self.commandBar.mode == .newTab { self.commandBar.focusField() }
            } else {
                self.commandBar.show(mode: .newTab)
            }
        }
    }

    func commandBarCoversAddress(_ covers: Bool) { coverAddress(covers) }

    func commandBarWillShow() {
        newTabPageBarTab = isOnNewTabPage ? selectedTab : nil
        root.card.showsNewTabField = false
        root.emptyField.field.isHidden = true
        if desk.isVisible { desk.hide(openingTab: nil) }
        SitePanel.closeCurrent()
        DownloadsPanel.closeForOther()
        MediaPanel.closeCurrent()
        SpaceEditorPanel.current?.close()
        // Over a peek, Esc and ⌘L would go to the peek's page or the tab behind it: put the peek away first.
        peek.close()
        previews.hide()
        linkStatus.show(nil, in: root.cardFrame)
        // The sidebar slid out over the page stays: you may be looking along the tabs as you type, and a click there
        // goes to it (`commandBarLetsClickThrough`). It tucks away as it would anyway, once the pointer leaves it.
    }

    func commandBarRestoreFocus() {
        if let selectedWebView { window?.makeFirstResponder(selectedWebView) }
    }

    /// The sidebar slid out over the page beside the bar takes its clicks.
    func commandBarLetsClickThrough(at windowPoint: NSPoint) -> Bool {
        guard root.isSidebarFloatingVisible else { return false }
        let sidebar = root.sidebarContainer
        return sidebar.convert(sidebar.bounds, to: nil).contains(windowPoint)
    }
}
