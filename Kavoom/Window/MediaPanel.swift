import AppKit
import WebKit

/// What the page's video or audio can be downloaded as, under the address bar's Download Video button: the title and
/// length yt-dlp found, then a few plain choices (the best quality, a couple of smaller ones, the sound alone, as MP3,
/// the whole playlist). A choice goes to Downloads like any download. While yt-dlp looks, a spinner; when it can't,
/// why in a few words; with no yt-dlp on the Mac, an offer to install it. A floating panel like the site controls.
final class MediaPanel: FloatingPanelView {
    override var replacesExtensionPopup: Bool { true }
    private(set) static weak var current: MediaPanel?
    static func closeCurrent() { current?.close() }

    /// The button's name: its tooltip, and the panel's for VoiceOver.
    static var buttonTitle: String {
        String(localized: "Download Video or Audio", comment: "Tooltip of the address bar's button that shows on a page with a video or sound yt-dlp can download, and VoiceOver's name for its panel.")
    }

    private enum State {
        case looking
        /// No yt-dlp on this Mac.
        case missing
        case installing
        case installFailed(String)
        case failed(MediaFailure)
        case ready(MediaInfo, [MediaOption], hasFFmpeg: Bool)
    }

    private weak var controller: BrowserWindowController?
    private weak var anchor: NSView?
    private weak var opener: IconButton?
    private let tab: Tab
    private let page: URL
    private var state = State.looking
    private var monitor: Any?
    private var pageToken: SignalToken?

    private let titleField: NSTextField = {
        let field = NSTextField(wrappingLabelWithString: "")
        field.font = Tokens.Font.heading()
        field.textColor = Tokens.Color.textPrimary
        field.isSelectable = false
        field.maximumNumberOfLines = 2
        field.lineBreakMode = .byTruncatingTail
        field.cell?.truncatesLastVisibleLine = true
        return field
    }()
    private let detail = Label("", font: Tokens.Font.detail(), color: Tokens.Color.textSecondary)
    private let spinner = Spinner()
    private let status = Label("", font: Tokens.Font.body(), color: Tokens.Color.textSecondary)
    private let message = NSTextField.dialogText("")
    private let button = PillButton(title: "", style: .prominent)
    private var rows: [PanelLinkRow] = []
    private let note = NSTextField.dialogText("", font: Tokens.Font.small())

    private static let pad = Tokens.Space.x3
    private var width = SitePanel.width
    fileprivate var maxHeight: CGFloat = .greatestFiniteMagnitude

    private init(controller: BrowserWindowController, tab: Tab, page: URL) {
        self.controller = controller
        self.tab = tab
        self.page = page
        super.init(frame: .zero)
        radius = Tokens.Radius.panel
        note.textColor = Tokens.Color.textTertiary
        detail.lineBreakMode = .byTruncatingTail
        spinner.frame.size = NSSize(width: 16, height: 16)
        [titleField, detail, spinner, status, message, button, note].forEach { addSubview($0) }
        titleField.stringValue = tab.displayTitle
        detail.stringValue = page.host()?.withoutWWW ?? ""
        button.onClick = { [weak self] _ in self?.act() }
        onLayout = { [weak self] in _ = self?.layoutContent() }
        setAccessibilityElement(true)
        setAccessibilityRole(.popover)
        setAccessibilityLabel(Self.buttonTitle)
        // It's about this page: another one in its tab takes it away.
        pageToken = tab.changed.observe { [weak self] change in
            guard let self, change == .url, self.tab.url != self.page else { return }
            self.close()
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Whether it's about the page in this tab.
    func describes(_ other: Tab?) -> Bool { other === tab && tab.url == page }

    // MARK: Showing

    /// Opens under the address's Download Video button, or closes the one open.
    static func toggle(in controller: BrowserWindowController, from button: IconButton) {
        if let current, current.superview != nil {
            let here = current.window === controller.window
            current.close()
            if here { return }
        }
        guard let tab = controller.tabManager.selectedTab, let page = tab.url, MediaDetection.isOffered(page) else { return }
        controller.closeFloatingPanels()
        let panel = MediaPanel(controller: controller, tab: tab, page: page)
        let overlay = controller.root.overlay
        // Placed as the site controls are: along the address field in the sidebar, or under the bar's end above the page.
        let field = controller.sidebar.address
        panel.anchor = field
        panel.opener = button
        let anchorFrame = field.convert(field.bounds, to: overlay)
        let aboveThePage = field.isDescendant(of: controller.root.topBar)
        panel.width = SitePanel.fittingWidth(in: overlay.bounds.width)
        if controller.root.sidebarVisible, !controller.root.isSidebarFloatingVisible, !aboveThePage {
            panel.recedes = [controller.sidebar.list]
        }
        let alongAddress = !aboveThePage && anchorFrame.minX >= 0
        let x = aboveThePage || (alongAddress && controller.root.sidebarOnRight) ? anchorFrame.maxX - panel.width : anchorFrame.minX
        panel.frame.origin = NSPoint(x: SitePanelSizing.x(x, alongAddress: alongAddress, inset: Tokens.Metric.cardInset, width: panel.width,
                                                          overlayWidth: overlay.bounds.width),
                                     y: anchorFrame.maxY + 4)
        panel.maxHeight = SitePanelSizing.maxHeight(overlayHeight: overlay.bounds.height, top: panel.frame.minY)
        panel.look()
        panel.frame.size = NSSize(width: panel.width, height: panel.fittedHeight)
        overlay.addSubview(panel)
        panel.needsLayout = true
        let b = button.convert(button.bounds, to: overlay)
        panel.growsFrom = CGPoint(x: min(max((b.midX - panel.frame.minX) / max(panel.frame.width, 1), 0), 1), y: 0)
        panel.present(arrival: .pop)
        button.isSelected = true
        current = panel
        panel.monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak panel] event in
            guard let panel else { return event }
            return panel.handle(event)
        }
    }

    /// In its own window only: Esc closes it, and so does a click outside it and its button. A menu open over it
    /// takes both.
    private func handle(_ event: NSEvent) -> NSEvent? {
        guard event.window === window, MenuPanel.current == nil else { return event }
        if event.type == .keyDown {
            guard event.keyCode == 53 else { return event }
            close()
            return nil
        }
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        let onButton = opener.map { $0.bounds.contains($0.convert(event.locationInWindow, from: nil)) } ?? false
        if !inside, !onButton { close() }
        return event
    }

    func close() {
        pageToken = nil
        opener?.isSelected = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if Self.current === self { Self.current = nil }
        dismiss()
    }

    // MARK: Looking

    /// Asks yt-dlp what the page has, unless it was asked a little while ago; with no yt-dlp, offers to install it.
    private func look() {
        let tools = MediaTools.locate()
        guard tools.ytdlp != nil else { show(.missing); return }
        MediaTools.updateIfDue(tools)
        let store = tab.webView?.configuration.websiteDataStore ?? tab.privateStore
        var answeredNow = true
        MediaLookups.shared.look(page, store: store, tools: tools) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let info):
                let options = MediaOption.options(for: info, hasFFmpeg: tools.ffmpeg != nil)
                if options.isEmpty {
                    let why: MediaFailure = info.hasDRM ? .drm : (info.isLive || info.isUpcoming) ? .recordNeedsFFmpeg : .unavailable
                    self.show(.failed(why), animated: !answeredNow)
                } else {
                    self.show(.ready(info, options, hasFFmpeg: tools.ffmpeg != nil), animated: !answeredNow)
                }
            case .failure(let failure):
                self.show(.failed(failure), animated: !answeredNow)
            }
        }
        answeredNow = false
        if MediaLookups.shared.isLooking(page, store: store) { show(.looking, animated: false) }
    }

    /// The button under the message: Install yt-dlp, or Try Again.
    private func act() {
        switch state {
        case .missing, .installFailed: install()
        case .failed:
            MediaLookups.shared.forget(page)
            show(.looking)
            look()
        default: break
        }
    }

    private func install() {
        show(.installing)
        Task { [weak self] in
            do throws(MediaInstall.Problem) {
                try await MediaInstall.install(to: MediaTools.kavoomCopy)
                MediaTools.installed()
                guard let self, self.superview != nil else { return }
                self.look()
            } catch {
                self?.show(.installFailed(MediaInstall.reason(error)))
            }
        }
    }

    private func choose(_ option: MediaOption, from info: MediaInfo) {
        guard let controller else { return }
        let webView = tab.webView
        let request = MediaRequest(page: page, choice: option.choice, title: info.title, ext: option.ext,
                                   workFolder: MediaRequest.makeWorkFolder(beside: DownloadManager.folder), estimate: option.estimate,
                                   startsAt: info.isUpcoming ? info.startsAt : nil)
        DownloadManager.shared.startMedia(request, store: webView?.configuration.websiteDataStore ?? tab.privateStore,
                                          isPrivate: tab.isPrivate || controller.tabManager.isPrivate,
                                          profile: Profiles.shared.profile(ofPage: webView).id, window: controller.window)
        close()
    }

    // MARK: Content

    private func show(_ next: State, animated: Bool = true) {
        state = next
        rows.forEach { $0.removeFromSuperview() }
        rows = []
        spinner.stopAnimation(nil)
        status.isHidden = true
        message.isHidden = true
        button.isHidden = true
        note.isHidden = true
        switch next {
        case .looking:
            spinner.startAnimation(nil)
            status.stringValue = String(localized: "Looking for video and audio…", comment: "In the panel of the address bar's Download Video button while yt-dlp reads the page.")
            status.isHidden = false
        case .missing:
            message.stringValue = String(localized: "Downloading a page’s video needs yt-dlp, a free downloader. Kavoom can install it from yt-dlp’s releases on GitHub and keep it up to date.", comment: "In the panel of the address bar's Download Video button when yt-dlp isn't on the Mac.")
            message.isHidden = false
            button.title = Self.installTitle
            button.isHidden = false
        case .installing:
            spinner.startAnimation(nil)
            status.stringValue = String(localized: "Installing yt-dlp…", comment: "In the panel of the address bar's Download Video button while yt-dlp downloads.")
            status.isHidden = false
        case .installFailed(let reason):
            message.stringValue = String(localized: "Couldn’t install yt-dlp. \(reason).", comment: "In the panel of the address bar's Download Video button when installing yt-dlp failed. The placeholder is why, a few words.")
            message.isHidden = false
            button.title = Self.installTitle
            button.isHidden = false
        case .failed(let failure):
            message.stringValue = failure.reason
            message.isHidden = false
            button.title = String(localized: "Try Again", comment: "Button in the panel of the address bar's Download Video button: asks yt-dlp about the page again.")
            button.isHidden = false
        case .ready(let info, let options, let hasFFmpeg):
            titleField.stringValue = info.title
            let place = page.host()?.withoutWWW ?? ""
            let length = info.isPlaylist ? String(localized: "Playlist", comment: "Under the title in the panel of the address bar's Download Video button, before the site: the page is a playlist.")
                : info.isLive ? String(localized: "Live", comment: "Under the title in the panel of the address bar's Download Video button, before the site: the page is a live stream, on now.")
                : info.isUpcoming ? String(localized: "Upcoming", comment: "Under the title in the panel of the address bar's Download Video button, before the site: a live stream or premiere that hasn't started.")
                : info.duration.map(Self.clock)
            detail.stringValue = [length, place].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
            for option in options {
                let row = PanelLinkRow(option.title, value: option.detail) { [weak self] in self?.choose(option, from: info) }
                addSubview(row)
                rows.append(row)
            }
            if !hasFFmpeg {
                note.stringValue = String(localized: "Higher quality and MP3 need ffmpeg.", comment: "Small, at the foot of the panel of the address bar's Download Video button, when ffmpeg isn't installed.")
                note.isHidden = false
            }
        }
        resize(animated: animated)
    }

    private static var installTitle: String {
        String(localized: "Install yt-dlp", comment: "Button in the panel of the address bar's Download Video button: downloads yt-dlp from its GitHub releases into Kavoom's folder.")
    }

    /// "4:05", or "1:02:03".
    static func clock(_ seconds: Double) -> String { MediaClock.text(seconds) }

    private var fittedHeight: CGFloat { min(layoutContent(dryRun: true), maxHeight) }

    private func resize(animated: Bool) {
        guard superview != nil else { return }
        let size = NSSize(width: width, height: fittedHeight)
        if animated { resize(to: NSRect(origin: frame.origin, size: size)) } else { frame.size = size }
        needsLayout = true
    }

    /// Lays out what's showing, top down, and says how tall that is.
    @discardableResult
    private func layoutContent(dryRun: Bool = false) -> CGFloat {
        let pad = Self.pad, inner = width - pad * 2
        func place(_ view: NSView, _ rect: NSRect) { if !dryRun { view.frame = rect } }
        var y = pad
        let titleHeight = titleField.wrappedHeight(inner)
        place(titleField, NSRect(x: pad, y: y, width: inner, height: titleHeight))
        y += titleHeight
        if !detail.stringValue.isEmpty {
            place(detail, NSRect(x: pad - Label.inset, y: y + 2, width: inner + Label.inset * 2, height: detail.lineHeight))
            y += 2 + detail.lineHeight
        }
        y += Tokens.Space.x2
        if !status.isHidden {
            let line = PanelLinkRow.height
            place(spinner, NSRect(x: pad, y: y + (line - 16) / 2, width: 16, height: 16))
            place(status, NSRect(x: pad + 16 + Tokens.Space.x2 - Label.inset, y: y + status.centeredY(in: line),
                                 width: inner - 16 - Tokens.Space.x2 + Label.inset * 2, height: status.lineHeight))
            y += line
        }
        if !message.isHidden {
            let height = message.wrappedHeight(inner)
            place(message, NSRect(x: pad, y: y, width: inner, height: height))
            y += height
        }
        if !button.isHidden {
            y += Tokens.Space.x3
            let control = Tokens.Page.controlHeight
            place(button, NSRect(x: pad, y: y, width: max(button.fittingWidth, 0), height: control))
            y += control
        }
        // Rows inset from the panel's edge so their corners run with its corners; their words line up with the title.
        let inset = Tokens.Space.x1
        for (index, row) in rows.enumerated() {
            if index > 0 { y += PanelLinkRow.gap }
            place(row, NSRect(x: inset, y: y, width: width - inset * 2, height: PanelLinkRow.height))
            y += PanelLinkRow.height
        }
        if !note.isHidden {
            y += Tokens.Space.x2
            let height = note.wrappedHeight(inner)
            place(note, NSRect(x: pad, y: y, width: inner, height: height))
            y += height
        }
        return y + (rows.isEmpty || !note.isHidden ? pad : Tokens.Space.x1)
    }

    #if DEBUG
    /// What it shows, for tests and the debug bridge.
    var debugRows: [String] { rows.map(\.debugTitle) }
    #endif
}

// MARK: - What yt-dlp said, kept a while

/// The last answer yt-dlp gave about each page, kept ten minutes so the panel opens on it at once, and the questions
/// still out, so opening the panel again while yt-dlp is looking waits for the same answer. Kept by the page's store
/// too: a private window's answer is never another window's.
@MainActor
final class MediaLookups {
    static let shared = MediaLookups()
    static let keptFor: TimeInterval = 10 * 60

    private struct Kept {
        var page: String
        weak var store: WKWebsiteDataStore?
        var hadStore: Bool
        var info: MediaInfo
        var at: Date
    }
    private struct Waiting {
        var page: String
        weak var store: WKWebsiteDataStore?
        var hadStore: Bool
        var answers: [(Result<MediaInfo, MediaFailure>) -> Void]
    }
    private var kept: [Kept] = []
    private var waiting: [Waiting] = []

    private static func same(_ store: WKWebsiteDataStore?, _ other: WKWebsiteDataStore?, hadStore: Bool) -> Bool {
        hadStore ? (store != nil && store === other) : other == nil
    }

    func isLooking(_ page: URL, store: WKWebsiteDataStore?) -> Bool {
        waiting.contains { $0.page == page.absoluteString && Self.same($0.store, store, hadStore: $0.hadStore) }
    }

    /// The page asked about afresh next time.
    func forget(_ page: URL) { kept.removeAll { $0.page == page.absoluteString } }

    /// What yt-dlp says about `page`, with its site's cookies from `store`: at once when it said so lately.
    func look(_ page: URL, store: WKWebsiteDataStore?, tools: MediaTools.Found, answer: @escaping (Result<MediaInfo, MediaFailure>) -> Void) {
        let address = page.absoluteString
        kept.removeAll { Date().timeIntervalSince($0.at) > Self.keptFor || ($0.hadStore && $0.store == nil) }
        if let known = kept.first(where: { $0.page == address && Self.same($0.store, store, hadStore: $0.hadStore) }) {
            answer(.success(known.info))
            return
        }
        if let index = waiting.firstIndex(where: { $0.page == address && Self.same($0.store, store, hadStore: $0.hadStore) }) {
            waiting[index].answers.append(answer)
            return
        }
        guard let ytdlp = tools.ytdlp else { answer(.failure(.other)); return }
        waiting.append(Waiting(page: address, store: store, hadStore: store != nil, answers: [answer]))
        Task {
            let cookies = await MediaCookies.file(from: store, for: page)
            let result = await MediaProbe.run(page: page, executable: ytdlp, environment: MediaTools.environment(tools), cookies: cookies)
            guard let index = waiting.firstIndex(where: { $0.page == address && Self.same($0.store, store, hadStore: $0.hadStore) }) else { return }
            let answers = waiting.remove(at: index).answers
            if case .success(let info) = result {
                kept.append(Kept(page: address, store: store, hadStore: store != nil, info: info, at: Date()))
                if kept.count > 30 { kept.removeFirst() }
            }
            answers.forEach { $0(result) }
        }
    }
}

// MARK: - The button

/// The address bar's Download Video button for the page in front of one window: there on a web page yt-dlp has a site
/// extractor for (`MediaSites`, matched off the main thread), or with a video of 10 seconds or more playing in it
/// (`PageVideos`). Nothing runs yt-dlp to decide.
@MainActor
final class MediaOffer {
    private weak var controller: BrowserWindowController?
    private var videosToken: SignalToken?
    /// The address the site check last answered for, and what it said.
    private var site: (address: String, matched: Bool)?

    init(controller: BrowserWindowController) {
        self.controller = controller
        videosToken = PageVideos.shared.reported.observe { [weak self] webView in
            guard let self, webView === self.controller?.tabManager.selectedTab?.webView else { return }
            self.update()
        }
    }

    /// The button as the page in front wants it now. A page whose site hasn't been checked keeps the button as it was
    /// for the moment the check takes, so it doesn't blink on its way between two video pages.
    func update() {
        guard let controller else { return }
        let tab = controller.tabManager.selectedTab
        if let panel = MediaPanel.current, panel.window === controller.window, !panel.describes(tab) { panel.close() }
        guard let tab, let url = tab.url, MediaDetection.isOffered(url), !tab.showsErrorPage else { show(false); return }
        let videos = tab.webView.map { PageVideos.shared.frames(in: $0).flatMap(\.videos) } ?? []
        if MediaDetection.hasLongMedia(videos) { show(true); return }
        let address = url.absoluteString
        if let site, site.address == address { show(site.matched); return }
        if let known = MediaSites.shared.known(url) {
            site = (address, known)
            show(known)
            return
        }
        MediaSites.shared.check(url, isPrivate: tab.isPrivate) { [weak self] matched in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.controller?.tabManager.selectedTab?.url?.absoluteString == address else { return }
                    self.site = (address, matched)
                    self.update()
                }
            }
        }
    }

    private func show(_ available: Bool) {
        controller?.sidebar.address.setMedia(available: available)
    }
}
