import AppKit
import WebKit

/// What shows on the card over the pages while the window shows it (Settings, History: `BrowserRootView
/// .showSettings`): laid out in the room beside the sidebar slid out over it, rather than under it.
protocol CoverContent: NSView {
    var sideInsets: (leading: CGFloat, trailing: CGFloat) { get set }
}

extension SettingsView: CoverContent {}

/// History in the window, as Settings are (`BrowserWindowController.showHistory`), never a tab: the History page on the
/// card over the pages, the bar above naming it, and its days in the sidebar in the space's rows' place
/// (`HistorySidebarColumn`), the one at the top of the list lit. A day chosen there starts the list at it, older days
/// below. A page chosen opens in a new tab in front and History goes; with ⌘ or the middle button it opens behind, and
/// History stays for the next.
@MainActor
final class HistoryView: NSView, CoverContent, WKNavigationDelegate {
    /// The profile whose history it shows: the window's space's when it opened.
    let profile: UUID
    let webView: HistoryWebView
    /// The page's own holder: it's laid out at the screen's points (`ActualSizeView`) and zoomed as far as the
    /// interface is (`InterfaceScale`), so History, Kavoom's own page, comes out as large as Settings beside it, and crisp.
    private let pageHost = ActualSizeView()
    /// Its days, for the sidebar.
    let column = HistorySidebarColumn()
    weak var controller: BrowserWindowController?
    /// The address it's loaded from: the History page, told it's in the window (`inWindow` in its script).
    static let url = URL(string: "\(HistoryPage.url.absoluteString)?window")!

    var sideInsets: (leading: CGFloat, trailing: CGFloat) = (0, 0) {
        didSet { if sideInsets != oldValue { needsLayout = true } }
    }

    /// The space's accent it was drawn in: shown again from another space, it's drawn afresh in that one's.
    private var drawnAccent: NSColor?

    init(profile: Profile, controller: BrowserWindowController) {
        self.profile = profile.id
        self.controller = controller
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = profile.store
        HistoryPage.attach(to: configuration)
        webView = HistoryWebView(frame: .zero, configuration: configuration)
        super.init(frame: .zero)
        // The card's own ground shows until the page has drawn, not a white page in the dark.
        webView.setValue(false, forKey: "drawsBackground")
        webView.navigationDelegate = self
        webView.frame = pageHost.room
        webView.autoresizingMask = [.width, .height]
        pageHost.addSubview(webView)
        pageHost.onScaleChange = { [weak webView] scale in
            if let webView, webView.pageZoom != scale { webView.pageZoom = scale }
        }
        addSubview(pageHost)
        column.onPick = { [weak self] day in self?.jump(to: day) }
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError() }

    nonisolated override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        let leading = min(sideInsets.leading, bounds.width), trailing = min(sideInsets.trailing, bounds.width - leading)
        pageHost.frame = NSRect(x: leading, y: 0, width: bounds.width - leading - trailing, height: bounds.height)
    }

    // MARK: Showing

    /// Shown, or shown again: from now, the search empty, in the space's accent, with the days as they are now.
    func reset() {
        let accent = controller.map { Brand.Theme.for($0.window?.contentView).accent }
        if webView.url == nil || accent != drawnAccent {
            drawnAccent = accent
            webView.load(URLRequest(url: Self.url))
        } else {
            webView.evaluateJavaScript("window.mnJump && window.mnJump(null)")
        }
        column.select(nil, animated: false)
        reloadDays()
    }

    /// History changed (a page removed, a clear, ⌘Z bringing pages back): the list and the days as they are now.
    func refresh() {
        webView.evaluateJavaScript("window.mnRefresh && window.mnRefresh()")
        reloadDays()
    }

    func reloadDays() {
        let history = Profiles.shared.profile(ofPage: webView).history
        column.show(days: history.days())
    }

    /// Starts the list at `day`: its end, the newest day from now.
    func jump(to day: Date) {
        column.select(day, animated: true)
        let calendar = Calendar.current
        let newest = column.days.first.map { calendar.isDate($0, inSameDayAs: day) } ?? true
        let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: day))
        let ms = newest ? "null" : end.map { String(Int($0.timeIntervalSince1970 * 1000)) } ?? "null"
        webView.evaluateJavaScript("window.mnJump && window.mnJump(\(ms))")
    }

    /// The page's list has the day of `time` at its top: it's lit in the sidebar, and its name goes to the page's title.
    func dayShown(_ time: Date?) -> String {
        guard let time else {
            column.select(nil, animated: false)
            return String(localized: "History", comment: "Title of the History page.")
        }
        let day = Calendar.current.startOfDay(for: time)
        column.select(day, animated: true)
        return Self.name(of: day)
    }

    /// Esc: what the page has open lets go first (its menu, everything selected, a search); false when nothing did.
    func escape(_ done: @escaping @MainActor (Bool) -> Void) {
        webView.evaluateJavaScript("window.mnEscape ? window.mnEscape() : false") { result, _ in
            MainActor.assumeIsolated { done(result as? Bool == true) }
        }
    }

    // MARK: Days' names

    /// "Today", "Yesterday", the weekday through the past week, then the date, with its year when it isn't this one's.
    static func name(of day: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: day), to: calendar.startOfDay(for: now)).day ?? 0
        switch days {
        case ...0: return String(localized: "Today", comment: "History's day in the sidebar, and the title over its pages.")
        case 1: return String(localized: "Yesterday", comment: "History's day in the sidebar, and the title over its pages.")
        case 2..<7: return formatter("EEEE", calendar: calendar).string(from: day)
        default:
            let sameYear = calendar.component(.year, from: day) == calendar.component(.year, from: now)
            return formatter(sameYear ? "MMMMd" : "yMMMMd", calendar: calendar).string(from: day)
        }
    }

    private static func formatter(_ template: String, calendar: Calendar) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Words.dates
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.formattingContext = .beginningOfSentence
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter
    }

    // MARK: Pages chosen

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url, !HistoryPage.isHistory(url) else { return .allow }
        if action.targetFrame?.isMainFrame != false {
            let behind = action.modifierFlags.contains(.command) || action.buttonNumber == 2
            controller?.openFromHistory(url, behind: behind)
        }
        return .cancel
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        webView.load(URLRequest(url: Self.url))
    }
}

/// The History page in the window: Select All (⌘A, which the menu takes before the page sees it) selects its pages, as
/// in the page's own tab.
final class HistoryWebView: WKWebView {
    override func selectAll(_ sender: Any?) {
        evaluateJavaScript("window.mnSelectAll && window.mnSelectAll()") { [weak self] result, _ in
            MainActor.assumeIsolated {
                if result as? Bool != true { self?.superSelectAll(sender) }
            }
        }
    }

    private func superSelectAll(_ sender: Any?) { super.selectAll(sender) }
}

/// History's days in the sidebar while the window shows it, newest first, as Settings' sections are there: the sidebar's
/// rows, the one at the top of the list on the card the sidebar's chosen tab has.
final class HistorySidebarColumn: SidebarModeColumn {
    var onPick: ((Date) -> Void)?
    private(set) var days: [Date] = []
    private(set) var selected: Date?
    private let scroll = OverlayScrollView()
    private let list = FlippedView()
    private let selection = SelectionCardView()
    private var items: [DayItem] = []

    override init() {
        super.init()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.documentView = list
        selection.isHidden = true
        list.addSubview(selection)
        addSubview(scroll)
        setAccessibilityElement(true)
        setAccessibilityRole(.radioGroup)
        setAccessibilityLabel(String(localized: "History", comment: "Over History's days in the sidebar, where the space's name is."))
    }

    required init?(coder: NSCoder) { fatalError() }

    /// The days with history, newest first, each its first moment.
    func show(days: [Date], now: Date = Date()) {
        let calendar = Calendar.current
        let names = days.map { HistoryView.name(of: $0, now: now, calendar: calendar) }
        guard days != self.days || names != items.map(\.title) else { return }
        self.days = days
        items.forEach { $0.removeFromSuperview() }
        items = zip(days, names).map { day, name in
            let item = DayItem(day: day, title: name)
            item.drawsSelection = false
            item.inSidebar = true
            item.onClick = { [weak self] _ in self?.onPick?(day) }
            list.addSubview(item)
            return item
        }
        let kept = selected
        selected = nil
        select(kept, animated: false)
        needsLayout = true
    }

    /// Lights `day` (nil: none), gliding there when `animated`, and keeps it in sight.
    func select(_ day: Date?, animated: Bool) {
        let calendar = Calendar.current
        selected = day.map(calendar.startOfDay(for:))
        let chosen = day.flatMap { day in items.first { calendar.isDate($0.day, inSameDayAs: day) } }
        guard items.first(where: { $0.isSelected }) !== chosen else { return }
        for item in items { item.isSelected = item === chosen }
        moveSelection(animated: animated)
        if let chosen, window != nil { list.scrollToVisible(chosen.frame.insetBy(dx: 0, dy: -Tokens.Sidebar.rowGap)) }
    }

    private func moveSelection(animated: Bool) {
        let frame = items.first { $0.isSelected }?.frame ?? .zero
        selection.isHidden = frame.isEmpty
        selection.refresh()
        if animated, window != nil, !Tokens.Motion.isFromKey, !Tokens.Motion.reduceMotion, selection.frame.width > 0, frame.width > 0 {
            Tokens.Motion.glide(selection, to: frame, duration: Tokens.Motion.highlightGlide, timing: Tokens.Motion.easeOut, resizes: true)
        } else {
            selection.layer?.removeAnimation(forKey: "glide")
            Tokens.Motion.withoutAnimation { selection.frame = frame }
        }
    }

    override func layoutContent(in size: NSSize) {
        scroll.frame = NSRect(origin: .zero, size: size)
        let rowHeight = Tokens.Sidebar.rowHeight, rowGap = Tokens.Sidebar.rowGap
        var y: CGFloat = 0
        for item in items {
            item.frame = NSRect(x: 0, y: y, width: size.width, height: rowHeight)
            y += rowHeight + rowGap
        }
        list.frame = NSRect(x: 0, y: 0, width: size.width, height: ceil(y + Tokens.Space.x2))
        moveSelection(animated: false)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        selection.refresh()
    }
}

/// One of History's days in the sidebar: a list item, as Settings' sections there are.
private final class DayItem: ListItem {
    let day: Date

    init(day: Date, title: String) {
        self.day = day
        super.init(title: title, symbol: "calendar")
        setAccessibilityRole(.radioButton)
    }

    required init?(coder: NSCoder) { fatalError() }
}
