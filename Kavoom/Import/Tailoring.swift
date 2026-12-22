import AppKit

/// Setting Kavoom up your way, in the welcome: five questions about how the window looks and what its tabs do, each
/// with a small picture of the window answering as you choose. Offered after the everyday steps and skipped unless
/// asked for; every answer is a setting in Settings › Appearance or Tabs.
enum Tailoring: CaseIterable {
    case address, side, frame, newTabs, archive

    var title: String {
        switch self {
        case .address: String(localized: "Where should the address bar be?", comment: "Title of a step in the welcome window that sets Kavoom up your way. The answers: Above the Page, In the Sidebar.")
        case .side: String(localized: "Which side for the sidebar?", comment: "Title of a step in the welcome window that sets Kavoom up your way. The answers: On the Left, On the Right.")
        case .frame: String(localized: "A frame around the page?", comment: "Title of a step in the welcome window that sets Kavoom up your way: whether the window's color shows around the page. The answers: With a Frame, Edge to Edge.")
        case .newTabs: String(localized: "Where should new tabs go?", comment: "Title of a step in the welcome window that sets Kavoom up your way. The answers: At the Top, At the Bottom, Next to the Current Tab, Next to Tabs from the Same Site.")
        case .archive: String(localized: "Put away tabs you don’t use?", comment: "Title of a step in the welcome window that sets Kavoom up your way. The answers: Never, After 12 Hours, After a Day, After a Week.")
        }
    }

    var body: String {
        switch self {
        case .address: String(localized: "Back, forward and reload go with it.", comment: "Line under “Where should the address bar be?” in the welcome window: the buttons sit beside the address bar.")
        case .side: String(localized: "Your tabs, favorites and spaces are there.", comment: "Line under “Which side for the sidebar?” in the welcome window.")
        case .frame: String(localized: "The space’s color can show all around the page, or only in the sidebar.", comment: "Line under “A frame around the page?” in the welcome window.")
        case .newTabs: String(localized: "This is their place in the sidebar’s list.", comment: "Line under “Where should new tabs go?” in the welcome window.")
        case .archive: String(localized: "They move to the archive. The address bar still finds them.", comment: "Line under “Put away tabs you don’t use?” in the welcome window: typing in the address bar finds archived tabs.")
        }
    }

    fileprivate static let newTabPlaces: [TabManager.NewTabPlace] = [.top, .bottom, .next, .sameSite]
    fileprivate static let archiveAfters: [TabArchive.After] = [.never, .twelveHours, .day, .week]

    /// The answers, in the order they're listed.
    var answers: [String] {
        switch self {
        case .address: [String(localized: "Above the Page", comment: "An answer to “Where should the address bar be?” in the welcome window."),
                        String(localized: "In the Sidebar", comment: "An answer to “Where should the address bar be?” in the welcome window.")]
        case .side: [String(localized: "On the Left", comment: "An answer to “Which side for the sidebar?” in the welcome window."),
                     String(localized: "On the Right", comment: "An answer to “Which side for the sidebar?” in the welcome window.")]
        case .frame: [String(localized: "With a Frame", comment: "An answer to “A frame around the page?” in the welcome window: the window's color shows around the page."),
                      String(localized: "Edge to Edge", comment: "An answer to “A frame around the page?” in the welcome window: the page meets the window's edges.")]
        case .newTabs: Self.newTabPlaces.map(\.title)
        case .archive: Self.archiveAfters.map(\.title)
        }
    }
}

/// What the five questions set. Read from the settings as they are, changed as you choose, and one question's answer
/// saved as you go on from it; Skip and Back leave the setting alone.
struct TailoredSettings: Equatable {
    var addressAbovePage = true
    var sidebarOnRight = false
    var borderless = false
    var newTabs = TabManager.NewTabPlace.top
    var archive = TabArchive.After.never

    static var stored: TailoredSettings {
        TailoredSettings(addressAbovePage: BrowserRootView.addressAbovePage, sidebarOnRight: BrowserRootView.sidebarOnRight,
                         borderless: BrowserRootView.isBorderless, newTabs: TabManager.newTabPlace, archive: TabArchive.after)
    }

    /// Which of the question's answers is the one now.
    func answer(to question: Tailoring) -> Int {
        switch question {
        case .address: addressAbovePage ? 0 : 1
        case .side: sidebarOnRight ? 1 : 0
        case .frame: borderless ? 1 : 0
        case .newTabs: Tailoring.newTabPlaces.firstIndex(of: newTabs) ?? 0
        case .archive: Tailoring.archiveAfters.firstIndex(of: archive) ?? 0
        }
    }

    mutating func choose(_ answer: Int, for question: Tailoring) {
        switch question {
        case .address: addressAbovePage = answer == 0
        case .side: sidebarOnRight = answer == 1
        case .frame: borderless = answer == 1
        case .newTabs: newTabs = Tailoring.newTabPlaces[answer]
        case .archive: archive = Tailoring.archiveAfters[answer]
        }
    }

    /// Saves this question's answer alone. Only a change is written, but for the archive: “Never” chosen here is an
    /// answer, so Kavoom doesn't offer to archive tabs later on (`TabArchive.offerIfCrowded`).
    func save(_ question: Tailoring) {
        let now = Self.stored
        switch question {
        case .address: if addressAbovePage != now.addressAbovePage { BrowserRootView.addressAbovePage = addressAbovePage }
        case .side: if sidebarOnRight != now.sidebarOnRight { BrowserRootView.sidebarOnRight = sidebarOnRight }
        case .frame: if borderless != now.borderless { BrowserRootView.isBorderless = borderless }
        case .newTabs: if newTabs != now.newTabs { TabManager.newTabPlace = newTabs }
        case .archive: TabArchive.after = archive
        }
    }
}

// MARK: - The steps

/// The offer itself: go through the questions, or carry on with Kavoom as it comes, which is what's picked.
final class TailorOffer: StepContent {
    private let yes = Onboard.outline(String(localized: "Customize", comment: "Answer in the welcome window to “Set Kavoom up your way?”: shows a few steps with choices."))
    private let no = Onboard.outline(String(localized: "Not Now", comment: "Answer in the welcome window’s default browser step."))
    private var wants: Bool { didSet { mark() } }
    private let onAnswered: (Bool) -> Void

    init(wants: Bool, onAnswered: @escaping (Bool) -> Void) {
        self.wants = wants
        self.onAnswered = onAnswered
        super.init(frame: .zero)
        yes.onClick = { [weak self] _ in self?.wants = true }
        no.onClick = { [weak self] _ in self?.wants = false }
        [yes, no].forEach { addSubview($0) }
        mark()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func mark() { Onboard.mark(chosen: wants ? yes : no, other: wants ? no : yes) }

    override var isQuestion: Bool { true }
    override func preferredHeight(for width: CGFloat) -> CGFloat { Onboard.answerHeight }

    override func commit(_ done: @escaping () -> Void) {
        onAnswered(wants)
        done()
    }

    #if DEBUG
    func debugPick(_ index: Int) { wants = index == 0 }
    #endif

    override func layout() {
        super.layout()
        Onboard.layoutAnswers([yes, no], in: bounds)
    }
}

/// The five questions on one card: the answers on the left, the picture on the right. The same view goes from question
/// to question, so the little window stays where it is and only changes shape.
final class TailorPicker: StepContent {
    private(set) var question = Tailoring.address
    private var settings = TailoredSettings.stored
    private let list = TailorAnswers()
    private let miniature = TailorPreview()

    override init(frame: NSRect) {
        super.init(frame: frame)
        list.onPick = { [weak self] answer in
            guard let self else { return }
            self.settings.choose(answer, for: self.question)
            self.miniature.show(self.settings, for: self.question, animated: true)
        }
        [list, miniature].forEach { addSubview($0) }
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Turns to a question. An answer picked on another one and not gone on with (Skip, Back) is let go.
    func ask(_ next: Tailoring, animated: Bool) {
        question = next
        settings = .stored
        list.show(next, answer: settings.answer(to: next), animated: animated)
        miniature.show(settings, for: next, animated: animated)
    }

    override var cardWidth: CGFloat? { 880 }
    override func preferredHeight(for width: CGFloat) -> CGFloat { 340 }

    override func commit(_ done: @escaping () -> Void) {
        settings.save(question)
        done()
    }

    #if DEBUG
    func debugPick(_ index: Int) { list.debugPick(index) }
    #endif

    override func layout() {
        super.layout()
        let listWidth: CGFloat = 276, gap = Tokens.Space.x6
        list.frame = NSRect(x: 0, y: 0, width: listWidth, height: bounds.height)
        miniature.frame = NSRect(x: listWidth + gap, y: 0, width: max(0, bounds.width - listWidth - gap), height: bounds.height)
    }
}

/// A question's answers, one under the other, one of them picked.
private final class TailorAnswers: NSView {
    var onPick: ((Int) -> Void)?
    private var rows: [TailorAnswer] = []

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.radioGroup)
    }

    required init?(coder: NSCoder) { fatalError() }
    nonisolated override var isFlipped: Bool { true }

    func show(_ question: Tailoring, answer: Int, animated: Bool) {
        let old = rows
        rows = question.answers.enumerated().map { index, title in
            let row = TailorAnswer(title)
            row.isSelected = index == answer
            row.onClick = { [weak self] _ in self?.pick(index) }
            addSubview(row)
            return row
        }
        setAccessibilityLabel(question.title)
        needsLayout = true
        layoutSubtreeIfNeeded()
        guard animated, !old.isEmpty else { old.forEach { $0.removeFromSuperview() }; return }
        rows.forEach { $0.alphaValue = 0 }
        Tokens.Motion.animate(evenFromKeyboard: true) { [rows] in
            old.forEach { $0.animator().alphaValue = 0 }
            rows.forEach { $0.animator().alphaValue = 1 }
        } completion: { old.forEach { $0.removeFromSuperview() } }
    }

    private func pick(_ index: Int) {
        guard rows.indices.contains(index), !rows[index].isSelected else { return }
        for (i, row) in rows.enumerated() { row.isSelected = i == index }
        onPick?(index)
    }

    #if DEBUG
    func debugPick(_ index: Int) { pick(index) }
    #endif

    override func layout() {
        super.layout()
        let gap = Tokens.Space.x2
        let heights = rows.map { $0.height(for: bounds.width) }
        let total = heights.reduce(0, +) + gap * CGFloat(max(0, rows.count - 1))
        var y = max(0, round((bounds.height - total) / 2))
        for (row, height) in zip(rows, heights) {
            row.frame = NSRect(x: 0, y: y, width: bounds.width, height: height)
            y += height + gap
        }
    }
}

/// One answer: a round mark and its words, which wrap in a longer language.
private final class TailorAnswer: InteractiveView {
    private let mark = ColorView(color: .clear)
    private let dot = ColorView(color: Onboard.onAccent)
    private let words: NSTextField
    private static let side: CGFloat = 18
    private static let textX = Tokens.Space.x4 + side + Tokens.Space.x3

    init(_ title: String) {
        words = Onboard.line(title)
        super.init(frame: .zero)
        words.textColor = Onboard.ink
        layer?.cornerRadius = Tokens.Radius.panel
        layer?.cornerCurve = .continuous
        mark.layer?.cornerRadius = Self.side / 2
        mark.layer?.borderWidth = Tokens.Metric.fieldRing
        dot.layer?.cornerRadius = 3
        mark.addSubview(dot)
        [mark, words].forEach { addSubview($0) }
        setAccessibilityRole(.radioButton)
        setAccessibilityLabel(title)
        stateDidChange(animated: false)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func accessibilityValue() -> Any? { isSelected ? 1 : 0 }

    private func textHeight(for width: CGFloat) -> CGFloat {
        ceil(words.sizeThatFits(NSSize(width: width - Self.textX - Tokens.Space.x3, height: 200)).height)
    }

    func height(for width: CGFloat) -> CGFloat { max(48, textHeight(for: width) + Tokens.Space.x6) }

    override func stateDidChange(animated: Bool) {
        Onboard.tintCheckbox(mark, on: isSelected)
        dot.isHidden = !isSelected
        let fill = isSelected ? Onboard.accent.withAlphaComponent(0.12)
            : Onboard.tint.withAlphaComponent(isPressed ? 0.1 : isHovered ? 0.07 : 0.04)
        layer?.backgroundColor = cgColor(fill)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        stateDidChange(animated: false)
    }

    override func layout() {
        super.layout()
        mark.frame = NSRect(x: Tokens.Space.x4, y: round((bounds.height - Self.side) / 2), width: Self.side, height: Self.side)
        dot.frame = mark.bounds.insetBy(dx: 6, dy: 6)
        let h = textHeight(for: bounds.width)
        words.frame = NSRect(x: Self.textX, y: round((bounds.height - h) / 2), width: bounds.width - Self.textX - Tokens.Space.x3, height: h)
    }
}

// MARK: - The picture

/// Where everything in the little window goes for a set of answers: worked out with the sidebar on the left and turned
/// over the window's middle for the right, as the real window is (`BrowserRootView.mirrored`).
struct TailorLayout: Equatable {
    static let sidebarWidth: CGFloat = 168
    static let barHeight: CGFloat = 30
    static let lights = NSSize(width: 36, height: 8)
    static let buttons = NSSize(width: 58, height: 14)

    let sidebar: NSRect
    /// The page's card, the bar above the page its top when it's there.
    let card: NSRect
    let lightsFrame: NSRect
    let buttonsFrame: NSRect
    let address: NSRect
    /// How far down the card the page starts.
    let pageTop: CGFloat
    /// Where the sidebar's favorites start.
    let listTop: CGFloat

    init(_ settings: TailoredSettings, in bounds: NSRect) {
        let onRight = settings.sidebarOnRight, above = settings.addressAbovePage
        let inset: CGFloat = settings.borderless ? 0 : 8
        sidebar = BrowserRootView.mirrored(NSRect(x: 0, y: 0, width: Self.sidebarWidth, height: bounds.height), in: bounds, if: onRight)
        card = BrowserRootView.mirrored(NSRect(x: Self.sidebarWidth, y: inset, width: max(0, bounds.width - Self.sidebarWidth - inset),
                                               height: max(0, bounds.height - inset * 2)), in: bounds, if: onRight)
        // The traffic lights are the sidebar's, but for a sidebar on the right with the bar above the page: then
        // they're first in the bar, at the window's left.
        let lightsInBar = onRight && above
        let barMiddle = card.minY + Self.barHeight / 2
        let rowMiddle: CGFloat = above ? barMiddle : 18
        lightsFrame = NSRect(x: (lightsInBar ? card.minX : sidebar.minX) + 12, y: (lightsInBar ? barMiddle : rowMiddle) - Self.lights.height / 2,
                             width: Self.lights.width, height: Self.lights.height)
        if above {
            let x = lightsInBar ? lightsFrame.maxX + 12 : card.minX + 12
            buttonsFrame = NSRect(x: x, y: barMiddle - Self.buttons.height / 2, width: Self.buttons.width, height: Self.buttons.height)
            address = NSRect(x: buttonsFrame.maxX + 10, y: barMiddle - 10, width: max(0, card.maxX - 10 - buttonsFrame.maxX - 10), height: 20)
        } else {
            buttonsFrame = NSRect(x: sidebar.maxX - 12 - Self.buttons.width, y: rowMiddle - Self.buttons.height / 2, width: Self.buttons.width, height: Self.buttons.height)
            address = NSRect(x: sidebar.minX + 10, y: 34, width: Self.sidebarWidth - 20, height: 24)
        }
        pageTop = above ? Self.barHeight : 0
        listTop = above ? 40 : 68
    }
}

/// The tabs in the picture and what an answer does to them.
enum TailorTabs {
    struct Tab: Equatable {
        let id: Int
        let title: String
        let symbol: String
        let color: NSColor
        /// Hours since it was last used; nil for the one you're on.
        let unused: Double?
    }

    static let current = 2
    static let added = 100

    static var open: [Tab] {
        [Tab(id: 0, title: "YouTube", symbol: "play.fill", color: .systemRed, unused: 2),
         Tab(id: 1, title: String(localized: "Recipes", comment: "A sample tab’s title in the welcome window’s picture of Kavoom."), symbol: "fork.knife", color: .systemOrange, unused: 72),
         Tab(id: current, title: "Wikipedia", symbol: "book.fill", color: .systemGray, unused: nil),
         Tab(id: 3, title: String(localized: "Trip ideas", comment: "A sample tab’s title in the welcome window’s picture of Kavoom."), symbol: "airplane", color: .systemTeal, unused: 216),
         Tab(id: 4, title: "Gmail", symbol: "envelope.fill", color: .systemBlue, unused: 16)]
    }

    /// The tab that opens: any page, or for “Next to Tabs from the Same Site”, one more from a site already open.
    static func new(for place: TabManager.NewTabPlace) -> Tab {
        if place == .sameSite { return Tab(id: added, title: "YouTube", symbol: "play.fill", color: .systemRed, unused: nil) }
        return Tab(id: added, title: String(localized: "New Tab", comment: "A tab’s title before it has a page, in the sidebar."), symbol: "globe", color: .systemGray, unused: nil)
    }

    /// Where it lands among `count` tabs, as `TabManager` places one.
    static func index(for place: TabManager.NewTabPlace, count: Int = 5) -> Int {
        switch place {
        case .top: 0
        case .bottom: count
        case .next: current + 1
        case .sameSite: 1
        }
    }

    /// The tabs still in the list once those unused for longer have gone.
    static func kept(_ tabs: [Tab], after: TabArchive.After) -> [Tab] {
        guard let interval = after.interval else { return tabs }
        return tabs.filter { ($0.unused ?? 0) * 3600 < interval }
    }

    /// "16h", "3d", in the app's language.
    static func age(_ hours: Double) -> String {
        Duration.seconds(hours * 3600).formatted(.units(allowed: [.days, .hours], width: .narrow, maximumUnitCount: 1))
    }
}

/// A small Kavoom window in your space's color that changes with the answers: the address, the sidebar and the page
/// glide to where they'd be, a new tab lands in its place, tabs you haven't used leave. Each plays once as you choose
/// and rests on the outcome, so the still picture says it too. Nothing in it takes clicks.
final class TailorPreview: NSView {
    private let pane = ColorView()
    private let gradient = CAGradientLayer()
    private let sidebar = FlippedView()
    private let card = ColorView(color: Tokens.Color.cardBackground)
    private let page = FlippedView()
    private let shot = NSImageView()
    private let lights = NSView()
    private let buttons = NSView()
    private let address = ColorView(color: Tokens.Color.fieldFill)
    private let addressText = Label("wikipedia.org", font: Tokens.Font.small(), color: Tokens.Color.textSecondary)
    private var favorites: [ColorView] = []
    private let addRow = TailorTabRow(symbol: "plus", title: String(localized: "New Tab", comment: "A tab’s title before it has a page, in the sidebar."))
    private var rows: [Int: TailorTabRow] = [:]

    private var settings = TailoredSettings()
    private var question = Tailoring.address
    /// The tabs in the list as it stands, top to bottom.
    private var listed: [TailorTabs.Tab] = TailorTabs.open
    /// Counts the pictures asked for: a step of one that's been replaced since doesn't play.
    private var turn = 0
    private var shotsToken: SignalToken?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.22
        layer?.shadowRadius = 14
        layer?.shadowOffset = CGSize(width: 0, height: 6)
        pane.layer?.cornerRadius = Tokens.Radius.card
        pane.layer?.cornerCurve = .continuous
        pane.layer?.masksToBounds = true
        gradient.zPosition = -1
        pane.layer?.addSublayer(gradient)
        card.layer?.cornerRadius = Tokens.Radius.row
        card.layer?.cornerCurve = .continuous
        card.layer?.masksToBounds = true
        address.layer?.cornerRadius = Tokens.Radius.control
        address.layer?.cornerCurve = .continuous
        [sidebar, page, lights, buttons].forEach { $0.wantsLayer = true }
        shot.imageScaling = .scaleAxesIndependently
        addSubview(pane)
        [sidebar, card, lights, buttons, address].forEach { pane.addSubview($0) }
        card.addSubview(page)
        address.addSubview(addressText)
        for (i, color) in [NSColor.systemRed, .systemYellow, .systemGreen].enumerated() {
            let dot = ColorView(color: color)
            dot.layer?.cornerRadius = 4
            dot.frame = NSRect(x: CGFloat(i) * 14, y: 0, width: 8, height: 8)
            lights.addSubview(dot)
        }
        for (i, symbol) in ["chevron.left", "chevron.right", "arrow.clockwise"].enumerated() {
            let glyph = NSImageView()
            glyph.image = Tokens.Symbol.image(symbol, size: 10)
            glyph.contentTintColor = Tokens.Color.textSecondary
            glyph.frame = NSRect(x: CGFloat(i) * 22, y: 0, width: 14, height: 14)
            buttons.addSubview(glyph)
        }
        favorites = (0..<4).map { _ in
            let tile = ColorView(color: Tokens.Color.chromeFill)
            tile.layer?.cornerRadius = Tokens.Radius.control
            sidebar.addSubview(tile)
            return tile
        }
        sidebar.addSubview(addRow)
        drawStandIn()
        page.addSubview(shot)
        shotsToken = PageShots.shared.changed.observe { [weak self] in self?.showShot() }
        showShot()
        syncRows()
        takeSpaceColor()
    }

    required init?(coder: NSCoder) { fatalError() }
    nonisolated override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    // A picture of what the answers already say.
    override func isAccessibilityElement() -> Bool { false }
    override func accessibilityChildren() -> [Any]? { [] }

    // MARK: Color and page

    /// The first space's color, solid, and light or dark as its window is.
    private func takeSpaceColor() {
        let space = Library.shared.spaces.first
        let mode = space?.readableAppearance
        pane.appearance = mode == "dark" ? NSAppearance(named: .darkAqua) : mode == "light" ? NSAppearance(named: .aqua) : nil
        pane.color = space?.background ?? SpaceColor.sky.background
        gradient.isHidden = space?.background2 == nil
        if let space, let end = space.background2 {
            gradient.colors = [pane.cgColor(space.background), pane.cgColor(end)]
            let angle = space.gradientAngle * .pi / 180
            gradient.startPoint = CGPoint(x: 0.5 - cos(angle) / 2, y: 0.5 - sin(angle) / 2)
            gradient.endPoint = CGPoint(x: 0.5 + cos(angle) / 2, y: 0.5 + sin(angle) / 2)
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        takeSpaceColor()
    }

    /// Wikipedia's front page once it's been pictured (`PageShots`); until then, and offline, lines of a page.
    private func showShot() {
        shot.image = PageShots.shared.images[.wikipedia]
        shot.isHidden = shot.image == nil
    }

    private func drawStandIn() {
        let ink = Tokens.Color.textPrimary.withAlphaComponent(0.1)
        func block(_ frame: NSRect, _ radius: CGFloat) {
            let view = ColorView(color: ink)
            view.layer?.cornerRadius = radius
            view.frame = frame
            page.addSubview(view)
        }
        block(NSRect(x: 20, y: 22, width: 120, height: 14), 4)
        for (i, width) in [270, 246, 258, 190].enumerated() { block(NSRect(x: 20, y: 54 + CGFloat(i) * 14, width: CGFloat(width), height: 6), 3) }
        block(NSRect(x: 20, y: 124, width: 270, height: 110), Tokens.Radius.field)
        for (i, width) in [262, 238, 200].enumerated() { block(NSRect(x: 20, y: 252 + CGFloat(i) * 14, width: CGFloat(width), height: 6), 3) }
    }

    // MARK: Answers

    /// The picture for these settings. Animated, what's different glides there; a new tab or the archive then plays
    /// out a beat later.
    func show(_ next: TailoredSettings, for question: Tailoring, animated: Bool) {
        turn += 1
        settings = next
        self.question = question
        let plays = animated && !Tokens.Motion.reduceMotion
        listed = plays ? TailorTabs.open : outcome
        syncRows()
        place(animated: plays)
        guard plays, listed != outcome else { return }
        let mine = turn
        DispatchQueue.main.asyncAfter(deadline: .now() + Tokens.Motion.large + 0.15) { [weak self] in
            guard let self, self.turn == mine else { return }
            self.listed = self.outcome
            self.syncRows()
            self.place(animated: true)
        }
    }

    /// The list as this question's answer leaves it.
    private var outcome: [TailorTabs.Tab] {
        var tabs = TailorTabs.open
        switch question {
        case .newTabs: tabs.insert(TailorTabs.new(for: settings.newTabs), at: TailorTabs.index(for: settings.newTabs, count: tabs.count))
        case .archive: tabs = TailorTabs.kept(tabs, after: settings.archive)
        default: break
        }
        return tabs
    }

    /// Rows for the tabs listed; the others fade where they are and stay for later.
    private func syncRows() {
        for tab in listed {
            let row = rows[tab.id] ?? {
                let made = TailorTabRow(symbol: tab.symbol, title: tab.title)
                made.alphaValue = 0
                rows[tab.id] = made
                sidebar.addSubview(made)
                return made
            }()
            row.set(tab)
            row.age = question == .archive ? tab.unused.map(TailorTabs.age) : nil
            row.look = tab.id == TailorTabs.added ? .new : tab.id == TailorTabs.current ? .current : .plain
        }
    }

    // MARK: Layout

    private static let rowHeight: CGFloat = 24
    private static let rowPitch: CGFloat = 26

    override func layout() {
        super.layout()
        layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: Tokens.Radius.card, cornerHeight: Tokens.Radius.card, transform: nil)
        guard pane.frame != bounds else { return }
        pane.frame = bounds
        Tokens.Motion.withoutAnimation { gradient.frame = bounds }
        place(animated: false)
    }

    private func place(animated: Bool) {
        guard bounds.width > 0 else { return }
        let plan = TailorLayout(settings, in: bounds)
        func move(_ view: NSView, _ frame: NSRect, resizes: Bool = false) {
            if animated {
                Tokens.Motion.glide(view, to: frame, duration: Tokens.Motion.large, resizes: resizes)
            } else {
                view.layer?.removeAllAnimations()
                view.frame = frame
            }
        }
        move(sidebar, plan.sidebar)
        move(card, plan.card, resizes: true)
        move(lights, plan.lightsFrame)
        move(buttons, plan.buttonsFrame)
        move(address, plan.address, resizes: true)
        let text = addressText.lineHeight
        move(addressText, NSRect(x: 8, y: round((plan.address.height - text) / 2), width: max(0, plan.address.width - 16), height: text))
        // The page keeps one size, as wide as it's ever shown, and the card uncovers more or less of it.
        let widest = bounds.width - TailorLayout.sidebarWidth
        move(page, NSRect(x: 0, y: plan.pageTop, width: widest, height: bounds.height))
        if let size = shot.image?.size, size.width > 0, size.height > 0 {
            let scale = max(widest / size.width, bounds.height / size.height)
            shot.frame = NSRect(x: 0, y: 0, width: size.width * scale, height: size.height * scale)
        }
        var y = plan.listTop
        let side: CGFloat = 10, gap: CGFloat = 5
        let width = TailorLayout.sidebarWidth - side * 2
        let tile = (width - gap * 3) / 4
        for (i, favorite) in favorites.enumerated() {
            move(favorite, NSRect(x: side + CGFloat(i) * (tile + gap), y: y, width: tile, height: 28))
        }
        y += 28 + 10
        move(addRow, NSRect(x: side, y: y, width: width, height: Self.rowHeight))
        y += Self.rowPitch
        var fading: [(TailorTabRow, CGFloat)] = []
        for (i, tab) in listed.enumerated() {
            guard let row = rows[tab.id] else { continue }
            let frame = NSRect(x: side, y: y + CGFloat(i) * Self.rowPitch, width: width, height: Self.rowHeight)
            // One just arriving comes in where it goes; it doesn't travel there from its last place.
            if row.alphaValue < 0.5 { row.layer?.removeAnimation(forKey: "glide"); row.frame = frame } else { move(row, frame) }
            fading.append((row, 1))
        }
        let shown = Set(listed.map(\.id))
        fading += rows.filter { !shown.contains($0.key) }.map { ($0.value, 0) }
        guard animated else { fading.forEach { $0.0.alphaValue = $0.1 }; return }
        Tokens.Motion.animate(evenFromKeyboard: true) {
            for (row, alpha) in fading where row.alphaValue != alpha { row.animator().alphaValue = alpha }
        }
    }

    #if DEBUG
    /// The titles in the list as drawn, top to bottom.
    var debugListed: [String] { listed.map(\.title) }
    /// How far down the picture the favorites, the + New Tab row and the listed tabs start, in that order.
    var debugTops: [CGFloat] {
        ([favorites[0], addRow] + listed.compactMap { rows[$0.id] }).map { convert($0.bounds, from: $0).minY }
    }
    #endif
}

/// A tab in the picture: its icon, its name, and for the archive how long since it was used.
private final class TailorTabRow: NSView {
    enum Look { case plain, current, new }
    private let ground = ColorView()
    private let chip = ColorView()
    private let glyph = NSImageView()
    private let title: Label
    private let when = Label("", font: Tokens.Font.small(), color: Tokens.Color.textTertiary)
    private let isPlain: Bool

    /// Without a color of its own (the + New Tab row), the glyph stands on the sidebar as it is.
    init(symbol: String, title text: String) {
        title = Label(text, font: Tokens.Font.small(), color: Tokens.Color.textSecondary)
        isPlain = symbol == "plus"
        super.init(frame: .zero)
        wantsLayer = true
        ground.layer?.cornerRadius = Tokens.Radius.control
        chip.layer?.cornerRadius = Tokens.Radius.small
        glyph.image = Tokens.Symbol.image(symbol, size: isPlain ? 10 : 8)
        glyph.contentTintColor = isPlain ? Tokens.Color.textSecondary : .white
        when.alignment = .right
        [ground, chip, glyph, title, when].forEach { addSubview($0) }
    }

    required init?(coder: NSCoder) { fatalError() }
    nonisolated override var isFlipped: Bool { true }

    func set(_ tab: TailorTabs.Tab) {
        title.stringValue = tab.title
        glyph.image = Tokens.Symbol.image(tab.symbol, size: 8)
        chip.color = tab.color
    }

    var age: String? { didSet { when.stringValue = age ?? ""; needsLayout = true } }

    var look = Look.plain {
        didSet {
            switch look {
            case .plain: ground.color = .clear
            case .current: ground.color = Tokens.Color.selectedFill
            case .new: ground.color = Onboard.accent.withAlphaComponent(0.22)
            }
            title.textColor = look == .plain ? Tokens.Color.textSecondary : Tokens.Color.textPrimary
        }
    }

    override func layout() {
        super.layout()
        ground.frame = bounds
        chip.frame = NSRect(x: 6, y: round((bounds.height - 14) / 2), width: 14, height: 14)
        glyph.frame = chip.frame
        let whenWidth = age == nil ? 0 : when.inkWidth + Label.inset * 2
        when.frame = NSRect(x: bounds.width - 5 - whenWidth, y: when.centeredY(in: bounds.height), width: whenWidth, height: when.lineHeight)
        let x = chip.frame.maxX + 6
        title.frame = NSRect(x: x - Label.inset, y: title.centeredY(in: bounds.height), width: max(0, when.frame.minX - x), height: title.lineHeight)
    }
}
