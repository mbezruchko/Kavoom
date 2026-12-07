import AppKit

/// A folder or space icon: one of Phosphor's (`PhosphorIcons`), or an emoji; chosen before, an SF Symbol. Pages may
/// also use an image file (`PageImageIcon`).
enum IconChoice {
    /// Enough to tell work, study, money, making things and the rest apart at a glance, and more of each below them:
    /// Phosphor's icons in their regular weight (`PhosphorIcons`), the rest found by name in the field under them.
    static let icons: [String] = [
        "star", "heart", "lightning", "fire", "leaf", "moon", "sun", "sparkle",
        "house", "briefcase", "buildings", "graduation-cap", "book-open", "bookmark-simple", "newspaper", "lightbulb",
        "code", "terminal-window", "hammer", "wrench", "paint-brush", "palette", "camera", "film-strip",
        "music-note", "game-controller", "person-simple-run", "airplane", "car", "map-trifold", "globe-hemisphere-west", "cloud",
        "shopping-cart", "bag", "credit-card", "chart-bar", "envelope", "chat-circle", "users", "calendar",
        "check-circle", "brain", "coffee", "fork-knife", "paw-print", "flag", "lock", "rocket",
        "planet", "atom", "flask", "microscope", "dna", "heartbeat", "first-aid", "barbell",
        "bicycle", "mountains", "tree", "plant", "flower", "cactus", "snowflake", "umbrella",
        "compass", "anchor", "tent", "train", "bus", "boat", "gift", "cake",
        "wine", "pizza", "hamburger", "cookie", "dog", "cat", "bird", "fish",
        "bug", "butterfly", "ghost", "alien", "robot", "cpu", "database", "git-branch",
        "shield", "key", "wallet", "bank", "coins", "piggy-bank", "receipt", "chart-line-up",
        "archive", "files", "note", "notebook", "pencil", "pen-nib", "scissors", "ruler",
        "puzzle-piece", "dice-five", "trophy", "medal", "crown", "target", "megaphone", "bell",
        "clock", "hourglass", "timer", "translate", "headphones", "microphone", "video-camera", "television",
        "monitor", "device-mobile", "laptop", "keyboard", "printer", "books", "student", "baby",
        "couch", "bed", "sun-horizon", "cloud-rain", "waves", "drop", "campfire", "flower-lotus",
        "smiley", "hand-heart", "handshake", "infinity", "yin-yang", "peace", "music-notes"
    ].map(PhosphorIcons.id)

    /// A drawing that takes the ink around it: one of Phosphor's, or an SF Symbol.
    static func isSymbol(_ icon: String) -> Bool { PhosphorIcons.isIcon(icon) || NSImage(systemSymbolName: icon, accessibilityDescription: nil) != nil }

    /// An emoji: neither a symbol nor an image file.
    static func isEmoji(_ icon: String) -> Bool { !PageImageIcon.isImage(icon) && !isSymbol(icon) }

    /// Symbols as templates, taking the surrounding text color; emoji and images in their own colors.
    static func image(_ icon: String, size: CGFloat) -> NSImage {
        if let drawn = PhosphorIcons.image(icon, side: round(size * PhosphorIcons.symbolScale)) { return drawn }
        if isSymbol(icon) { return Tokens.Symbol.image(icon, size: size) }
        if PageImageIcon.isImage(icon) { return PageImageIcon.image(icon, points: size) ?? Tokens.Symbol.image("globe", size: size) }
        return emoji(icon, size: size)
    }

    /// The icons made for pages so far, by icon: each one made once and kept, so a row set again with the same icon
    /// gets the same image and draws nothing new.
    private static var pageIcons: [String: NSImage] = [:]
    private static var pageIconIDs: Set<ObjectIdentifier> = []

    /// A tab, pinned page or favorite icon in a favicon square: symbols as templates, emoji and images in their own
    /// colors. A missing image file shows the globe.
    static func pageIcon(_ icon: String) -> NSImage {
        if let made = pageIcons[icon] { return made }
        let side = Tokens.Metric.favicon
        let image: NSImage
        if PageImageIcon.isImage(icon) {
            guard let kept = PageImageIcon.image(icon, points: side) else { return pageIcon("globe") }
            image = kept
            pictureIconIDs.insert(ObjectIdentifier(kept))
        } else if let drawn = PhosphorIcons.image(icon, side: side) {
            image = drawn
        } else if isSymbol(icon) {
            let symbol = Tokens.Symbol.image(icon, size: Tokens.Symbol.row)
            // A wide symbol shrinks to fit the square rather than spilling out of it.
            image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
                let size = symbol.size, scale = min(1, rect.width / max(size.width, 1), rect.height / max(size.height, 1))
                let w = size.width * scale, h = size.height * scale
                symbol.draw(in: NSRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h))
                return true
            }
            image.isTemplate = true
        } else {
            image = emoji(icon, size: side)
        }
        pageIcons[icon] = image
        pageIconIDs.insert(ObjectIdentifier(image))
        return image
    }

    /// Whether an image is one of `pageIcon`'s: drawn as chosen, never taken for a site's icon.
    static func isPageIcon(_ image: NSImage) -> Bool { pageIconIDs.contains(ObjectIdentifier(image)) }

    /// The pictures of your own among them (Choose Image…, From Link…): a one-color one takes the sidebar's ink, as a
    /// site's one-color icon does, so a black logo doesn't vanish at night.
    private static var pictureIconIDs: Set<ObjectIdentifier> = []
    static func isPictureIcon(_ image: NSImage) -> Bool { pictureIconIDs.contains(ObjectIdentifier(image)) }

    /// Exactly `size` square, like a symbol of that size, so it lines up wherever a symbol would. An emoji's glyph
    /// runs wider than its font size, so it's set a little smaller and centered on its own ink.
    private static func emoji(_ text: String, size: CGFloat) -> NSImage {
        let string = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: size * 0.8)])
        let ink = string.boundingRect(with: NSSize(width: size * 4, height: size * 4), options: [.usesLineFragmentOrigin, .usesFontLeading])
        return NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            string.draw(at: NSPoint(x: rect.midX - ink.midX, y: rect.midY - ink.midY))
            return true
        }
    }

    /// What a folder or a tab group is drawn as: a stack of cards, the front one solid, open or shut alike (the
    /// chevron and the folder's area say which).
    static let stackSymbol = "rectangle.stack.fill"
    /// The stack's size beside a favicon of `size`: a symbol's drawing runs taller than its point size, so it's set
    /// smaller to stand as large as the tabs' icons under it.
    static func stackSize(for size: CGFloat) -> CGFloat { round(size * 0.78) }

    /// A folder's or a group's icon: the stack, or the icon chosen for it in the stack's place, drawn as a tab's
    /// chosen icon is (`pageIcon`), so it's as large as the favicons of the rows under it.
    static func folder(_ icon: String?, size: CGFloat) -> NSImage {
        guard let icon else { return Tokens.Symbol.image(stackSymbol, size: stackSize(for: size)) }
        return pageIcon(icon)
    }
}

/// The choices in a grid, with the plain look first, six rows in sight and the rest a scroll away, fading out at the
/// bottom while there's more; and a field under them that takes an emoji, or finds an icon or an emoji by name (#163):
/// while there's a search, the grid shows what matches in the choices' place.
final class IconGrid: NSView, NSTextFieldDelegate {
    /// What "none" looks like here: a folder, or a space's dot.
    private let noneSymbol: String
    var selected: String? { didSet { refresh() } }
    var onPick: ((String?) -> Void)?

    private var cells: [IconButton] = []
    private let gridScroll = NSScrollView()
    private let gridList = FlippedView()
    private let gridFade = CAGradientLayer()
    /// The chosen one is brought into sight once, as the grid first shows.
    private var showedSelected = false

    /// What the grid holds with nothing searched for: the icons, or every emoji, switched at the top of the panel it's
    /// in (`IconPickerPanel`). A search looks among the same ones; an emoji typed or pasted is the icon either way.
    enum Kind { case icons, emoji }
    var kind: Kind = .icons {
        didSet {
            guard kind != oldValue else { return }
            search(query)
        }
    }
    private let emojiField = FilledField(placeholder: String(localized: "Search icons or type an emoji", comment: "Placeholder of the field above the icon choices (a space's, a folder's or a page's icon): type an icon's or an emoji's name to find it, or the emoji itself."))
    /// The emoji the field shows as the icon, if it's one: letters typed beside it start a search.
    private var shownEmoji: String?
    /// What's being searched for, as typed; nil when the field is empty or shows the icon.
    private(set) var query: String?
    /// The emoji found, best first, in the grid's place.
    private(set) var results: [EmojiSearch.Entry] = []
    private let resultsScroll = NSScrollView()
    private let resultsList = FlippedView()
    /// A cell of the results, and the one it shows: the result at `index`, which is `emoji`. Cells are only made for
    /// the rows in sight and a row past each edge, and move on to other results as the list scrolls: a letter can
    /// find hundreds, and making and drawing a cell for each took a letter longer than a frame has.
    private struct ResultCell {
        let button: IconButton
        var index: Int?
        var emoji: String?
    }
    private var resultCells: [ResultCell] = []
    /// The emoji's pictures in the results, made once each: drawing an emoji's text is the slow part of showing it.
    private static var resultImages: [String: NSImage] = [:]
    private let noResults = Label(String(localized: "Nothing found", comment: "In the icon choices, when no icon's or emoji's name matches what's typed in the field under them."),
                                  font: Tokens.Font.body(), color: Tokens.Color.textTertiary)

    static let columns = 8
    static let cell: CGFloat = 30
    static let gap: CGFloat = Tokens.Space.x1
    static let fieldHeight: CGFloat = 30
    /// How big an emoji found by name is drawn in its cell.
    static let resultSide: CGFloat = 20

    static var width: CGFloat { CGFloat(columns) * cell + CGFloat(columns - 1) * gap }
    /// The rows in sight; the rest scroll.
    static let visibleRows = 6
    static var gridHeight: CGFloat { CGFloat(visibleRows) * cell + CGFloat(visibleRows - 1) * gap }
    /// An icon's drawing in its cell: as big as a filled symbol of the row's size.
    static var iconSide: CGFloat { round(Tokens.Symbol.row * PhosphorIcons.symbolScale) }
    static var height: CGFloat { gridHeight + Tokens.Space.x3 + fieldHeight }

    /// `noneToolTip`: what the plain choice says it is, where that's more than no icon (a page's: its site's).
    /// `noneImage`: what the plain choice shows when it's a picture of its own (a page's: its site's icon, so it reads
    /// as "the site's icon" rather than one more icon to pick).
    init(noneSymbol: String, noneImage: NSImage? = nil, noneToolTip: String? = nil, selected: String?) {
        self.noneSymbol = noneSymbol
        self.selected = selected
        super.init(frame: .zero)
        let none = IconButton(symbol: noneSymbol, size: Self.cell, symbolSize: Tokens.Symbol.row,
                              toolTip: noneToolTip ?? String(localized: "No Icon", comment: "Tooltip of the choice that takes a space's or a folder's icon away."))
        if let noneImage { none.image = noneImage }
        none.onClick = { [weak self] _ in self?.pick(nil) }
        cells = [none] + IconChoice.icons.map { name in
            let button = IconButton(symbol: "", size: Self.cell, symbolSize: Tokens.Symbol.row,
                                    toolTip: name.dropFirst(PhosphorIcons.prefix.count).replacingOccurrences(of: "-", with: " ").capitalized)
            button.glyph = PhosphorIcons.image(name, side: Self.iconSide)
            // Clicking the chosen one again takes it away, back to no icon (a page's own site icon).
            button.onClick = { [weak self] _ in self.map { $0.pick(Self.toggled(name, from: $0.selected)) } }
            return button
        }
        // The chosen icon is the soft card, as the chosen row is anywhere.
        cells.forEach { $0.selectsAsCard = true; gridList.addSubview($0) }
        gridScroll.drawsBackground = false
        gridScroll.documentView = gridList
        gridScroll.useSlimScroller()
        gridScroll.wantsLayer = true
        gridScroll.layer?.mask = gridFade
        gridScroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(gridScrolled), name: NSView.boundsDidChangeNotification, object: gridScroll.contentView)
        addSubview(gridScroll)
        resultsScroll.drawsBackground = false
        resultsScroll.documentView = resultsList
        resultsScroll.useSlimScroller()
        resultsScroll.isHidden = true
        resultsScroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(resultsScrolled), name: NSView.boundsDidChangeNotification, object: resultsScroll.contentView)
        addSubview(resultsScroll)
        noResults.alignment = .center
        noResults.isHidden = true
        addSubview(noResults)
        emojiField.field.delegate = self
        if let selected, IconChoice.isEmoji(selected) { emojiField.stringValue = selected; shownEmoji = selected }
        addSubview(emojiField)
        // An emoji chosen: the emoji, where it is.
        if let selected, IconChoice.isEmoji(selected) { kind = .emoji }
        refresh()
        // Made now, while the grid is looked at, so it's there by the time a name is typed.
        EmojiSearch.index { _ in }
    }

    required init?(coder: NSCoder) { fatalError() }
    nonisolated override var isFlipped: Bool { true }

    fileprivate func pick(_ icon: String?) {
        selected = icon
        if let icon, !IconChoice.isSymbol(icon) {
            emojiField.stringValue = icon
            shownEmoji = icon
        } else {
            emojiField.stringValue = ""
            shownEmoji = nil
        }
        search(nil)
        onPick?(icon)
    }

    @objc private func gridScrolled() { SidebarView.fade(gridFade, for: gridScroll, list: gridList) }

    @objc private func resultsScrolled() { fillResults() }

    private func refresh() {
        for (i, cell) in cells.enumerated() {
            let name: String? = i == 0 ? nil : IconChoice.icons[i - 1]
            cell.isSelected = name == selected || (i == 0 && selected == nil)
        }
        for cell in resultCells { if let emoji = cell.emoji, cell.index != nil { cell.button.isSelected = emoji == selected } }
    }

    override func layout() {
        super.layout()
        for (i, cell) in cells.enumerated() { cell.frame = Self.cellFrame(i) }
        // The search on top, where the caret waits; the choices under it.
        emojiField.frame = NSRect(x: 0, y: 0, width: bounds.width, height: Self.fieldHeight)
        let top = Self.gridTop
        gridScroll.frame = NSRect(x: 0, y: top, width: bounds.width, height: Self.gridHeight)
        let rows = (cells.count + Self.columns - 1) / Self.columns
        gridList.frame = NSRect(x: 0, y: 0, width: Self.width, height: CGFloat(rows) * (Self.cell + Self.gap) - Self.gap)
        if !showedSelected, bounds.width > 0 {
            showedSelected = true
            if let chosen = cells.firstIndex(where: \.isSelected), chosen > 0 {
                gridList.scrollToVisible(Self.cellFrame(chosen).insetBy(dx: 0, dy: -Self.cell))
            }
        }
        SidebarView.fade(gridFade, for: gridScroll, list: gridList)
        resultsScroll.frame = NSRect(x: 0, y: top, width: bounds.width, height: Self.gridHeight)
        layoutResults()
        fillResults()
        let h = noResults.lineHeight
        noResults.frame = NSRect(x: 0, y: top + round((Self.gridHeight - h) / 2), width: bounds.width, height: h)
    }

    /// Where the choices start, under the search.
    static var gridTop: CGFloat { fieldHeight + Tokens.Space.x3 }

    private static func cellFrame(_ i: Int) -> NSRect {
        let row = i / columns, column = i % columns
        return NSRect(x: CGFloat(column) * (cell + gap), y: CGFloat(row) * (cell + gap), width: cell, height: cell)
    }

    private func layoutResults() {
        let rows = (results.count + Self.columns - 1) / Self.columns
        resultsList.frame = NSRect(x: 0, y: 0, width: Self.width, height: max(CGFloat(rows) * (Self.cell + Self.gap) - Self.gap, 0))
    }

    // MARK: Search

    /// Shows what matches `text` in the grid's place, among the icons or the emoji (`kind`); for nil or nothing but
    /// spaces, the icons' grid, or every emoji.
    private func search(_ text: String?) {
        query = text
        let searching = text.map { !EmojiSearch.normalized($0).isEmpty } == true
        let listing = searching || kind == .emoji
        gridScroll.isHidden = listing
        resultsScroll.isHidden = !listing
        guard listing else {
            results = []
            noResults.isHidden = true
            return
        }
        if kind == .icons, let text {
            showResults(EmojiSearch.search(text, in: PhosphorIcons.searchEntries))
            return
        }
        guard let index = EmojiSearch.madeIndex else {
            // Still being made (only just after the grid opened): the matches come when it is.
            showResults([])
            noResults.isHidden = true
            EmojiSearch.index { [weak self] _ in
                guard let self, self.query == text, self.kind == .emoji else { return }
                self.search(text)
            }
            return
        }
        showResults(text.map { EmojiSearch.search($0, in: index) } ?? EmojiSearch.pickerOrder(index))
    }

    /// `found` in the grid's place. New ones start at the top, or every emoji at the chosen one; the same ones again (a
    /// pick among them) stay where they're scrolled to.
    private func showResults(_ found: [EmojiSearch.Entry]) {
        let fresh = found != results
        results = found
        noResults.isHidden = !results.isEmpty || (kind == .emoji && query == nil)
        layoutResults()
        if fresh {
            let chosen = query == nil ? selected.flatMap { selected in results.firstIndex { $0.emoji == selected } } : nil
            resultsList.scroll(.zero)
            if let chosen { resultsList.scrollToVisible(Self.cellFrame(chosen).insetBy(dx: 0, dy: -Self.cell)) }
        }
        fillResults()
    }

    /// Gives the results in sight, and a row past each edge, a cell; the rest give theirs back. A cell already
    /// showing what's wanted where it is stays as it is. With VoiceOver on, every result has one, so nothing it could
    /// read is missing; Tab, with keyboard navigation on, scrolls to the next row and so makes its cells.
    private func fillResults() {
        guard !resultsScroll.isHidden else { return }
        let wanted = NSWorkspace.shared.isVoiceOverEnabled ? 0..<results.count
            : Self.inSight(of: results.count, top: resultsScroll.contentView.bounds.minY)
        // The one with the keyboard keeps its result, in sight or not.
        let focus = window?.firstResponder as? IconButton
        var free: [Int] = []
        var shown = Set<Int>()
        for (k, cell) in resultCells.enumerated() {
            if let i = cell.index, wanted.contains(i) || (cell.button === focus && results.indices.contains(i)), results[i].emoji == cell.emoji {
                shown.insert(i)
            } else {
                free.append(k)
            }
        }
        for i in wanted where !shown.contains(i) {
            let k = free.popLast() ?? makeResultCell()
            let entry = results[i]
            let button = resultCells[k].button
            if resultCells[k].emoji != entry.emoji {
                if PhosphorIcons.isIcon(entry.emoji) {
                    button.image = nil
                    button.glyph = PhosphorIcons.image(entry.emoji, side: Self.iconSide)
                } else {
                    button.glyph = nil
                    button.image = Self.resultImage(entry.emoji)
                }
                button.toolTip = entry.name
                resultCells[k].emoji = entry.emoji
            }
            button.frame = Self.cellFrame(i)
            button.isSelected = entry.emoji == selected
            button.isHidden = false
            resultCells[k].index = i
        }
        for k in free where resultCells[k].index != nil {
            resultCells[k].button.isHidden = true
            resultCells[k].index = nil
        }
    }

    /// The results with their row in sight, the list scrolled `top` down, and a row past each edge.
    static func inSight(of count: Int, top: CGFloat) -> Range<Int> {
        let step = cell + gap
        let first = max(0, Int(floor(top / step)) - 1)
        let last = Int(ceil((top + gridHeight) / step))
        return min(count, first * columns)..<min(count, (last + 1) * columns)
    }

    /// A new cell for the results, hidden until it's given one.
    private func makeResultCell() -> Int {
        let k = resultCells.count
        let button = IconButton(symbol: "", size: Self.cell, symbolSize: Tokens.Symbol.row, toolTip: nil)
        button.selectsAsCard = true
        button.imageSide = Self.resultSide
        button.isHidden = true
        button.onClick = { [weak self] _ in
            guard let self, let i = self.resultCells[k].index, self.results.indices.contains(i) else { return }
            self.pick(self.results[i].emoji)
        }
        resultCells.append(ResultCell(button: button))
        resultsList.addSubview(button)
        return k
    }

    private static func resultImage(_ emoji: String) -> NSImage {
        if let made = resultImages[emoji] { return made }
        let image = IconChoice.image(emoji, size: resultSide)
        resultImages[emoji] = image
        return image
    }

    #if DEBUG
    /// The results scrolled `top` points down, as a scroll would.
    func debugScrollResults(to top: CGFloat) {
        resultsList.scroll(NSPoint(x: 0, y: top))
    }

    /// How many results there are, how many cells were made for them, and what each cell shown shows, top to
    /// bottom: "index:emoji@y".
    var debugResults: String {
        let shown = resultCells.filter { $0.index != nil && !$0.button.isHidden }.sorted { $0.index! < $1.index! }
        let wrong = shown.filter { results[$0.index!].emoji != $0.emoji || $0.button.frame != Self.cellFrame($0.index!) }
        return "results=\(results.count) cells=\(resultCells.count) shown=\(shown.count) wrong=\(wrong.count) top=\(resultsScroll.contentView.bounds.minY) "
            + shown.map { "\($0.index!):\($0.emoji ?? "")@\(Int($0.button.frame.minY))" }.joined(separator: " ")
    }
    #endif

    /// The caret in the search field, to type a name or an emoji at once.
    func focusSearch() {
        window?.makeFirstResponder(emojiField.field)
    }

    /// Esc while searching: the search goes, and the field shows the icon again if it's an emoji. False when there's
    /// no search, so Esc closes what the grid is in, as before.
    @discardableResult func endSearch() -> Bool {
        guard query != nil else { return false }
        if let selected, IconChoice.isEmoji(selected) {
            emojiField.stringValue = selected
            shownEmoji = selected
        } else {
            emojiField.stringValue = ""
        }
        search(nil)
        return true
    }

    /// Return while searching picks the best match.
    @discardableResult func pickFirstResult() -> Bool {
        guard query != nil, let first = results.first else { return false }
        pick(first.emoji)
        return true
    }

    /// Puts `text` in the field as if it were typed (the debug bridge's `iconsearch`).
    func type(_ text: String) {
        emojiField.stringValue = text
        controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: emojiField.field))
    }

    func controlTextDidChange(_ obj: Notification) {
        // Mid-word in an input method (pinyin, kana), the text isn't settled: it's left as it is.
        guard (emojiField.field.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return }
        switch Self.fieldState(emojiField.stringValue, shown: shownEmoji) {
        case .empty:
            let wasEmoji = shownEmoji != nil
            shownEmoji = nil
            search(nil)
            // The emoji deleted: back to no icon (a page's own site icon), as the plain choice does.
            if wasEmoji, Self.clearsEmoji(text: "", selected: selected) { pick(nil) }
        case .emoji(let emoji):
            emojiField.stringValue = emoji
            shownEmoji = emoji
            search(nil)
            selected = emoji
            onPick?(emoji)
        case .search(let text):
            if emojiField.stringValue != text { emojiField.stringValue = text }
            shownEmoji = nil
            search(text)
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.insertNewline(_:)) { return pickFirstResult() }
        if selector == #selector(NSResponder.cancelOperation(_:)) { return endSearch() }
        return false
    }

    /// What the field holds: nothing, an emoji to make the icon, or a name to find one by.
    enum FieldState: Equatable {
        case empty
        case emoji(String)
        /// The text to keep in the field and search for.
        case search(String)
    }

    /// The field's text read as one of those. `shown`: the emoji it showed as the icon before this edit, so letters
    /// typed beside it are a search (and it steps aside for them), where a new emoji typed or pasted, even among
    /// words, is the icon, as it always was.
    static func fieldState(_ text: String, shown: String?) -> FieldState {
        if text.isEmpty { return .empty }
        let typed = shown.map { text.replacingOccurrences(of: $0, with: "") } ?? text
        if let emoji = lastEmoji(in: typed) { return .emoji(emoji) }
        if typed.isEmpty, let shown { return .emoji(shown) }
        return .search(typed)
    }

    /// What a click on a symbol picks: that symbol, or nothing when it's the one already chosen.
    static func toggled(_ symbol: String, from selected: String?) -> String? {
        symbol == selected ? nil : symbol
    }

    /// Whether an edit to the field takes the icon away: an emoji was the icon and the field is now empty. A symbol
    /// chosen from the grid isn't in the field, so emptying it leaves that alone.
    static func clearsEmoji(text: String, selected: String?) -> Bool {
        text.isEmpty && selected.map { !IconChoice.isSymbol($0) } == true
    }

    /// The last emoji in some text: one that shows as an emoji on its own (😀), a symbol asked to (❤️ ☀️ ✈️, with
    /// U+FE0F) or a keycap (1️⃣); never a plain digit, "#" or "*", which Unicode also counts as emoji.
    static func lastEmoji(in text: String) -> String? {
        text.reversed().first { character in
            let scalars = character.unicodeScalars
            if scalars.contains(where: { $0.properties.isEmojiPresentation }) { return true }
            return scalars.contains { $0.properties.isEmoji } && scalars.contains { $0.value == 0xFE0F || $0.value == 0x20E3 }
        }.map(String.init)
    }
}

/// A small floating panel beside the sidebar, level with the row it's for: an icon grid (`IconPickerPanel`) or a
/// folder's own color (`FolderColorPanel`). One shows at a time; a click outside it, or Esc, closes it. Open, it keeps
/// a slid-out sidebar out (`keepsRevealed`).
class SidebarPickerPanel: FloatingPanelView {
    private var monitor: Any?
    static weak var shown: SidebarPickerPanel?
    /// Open in `window`.
    static func isOpen(in window: NSWindow?) -> Bool { shown.map { $0.superview != nil && $0.window === window } ?? false }
    var preferredWidth: CGFloat { 0 }
    var preferredHeight: CGFloat { 0 }
    /// Esc, for the panel's own use first (ending a search): true if it took it and stays open.
    func takesEscape() -> Bool { false }
    /// Just shown, and just about to go: for a panel that takes the keyboard while it's open.
    func didShow() {}
    func willClose() {}

    override init(frame: NSRect) {
        super.init(frame: frame)
        radius = Tokens.Radius.panel
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Beside the sidebar, level with the row it's for.
    func show(beside row: NSView, in overlay: NSView, x: CGFloat) {
        let rowFrame = row.convert(row.bounds, to: overlay)
        // Opens away from the sidebar edge, left or right.
        show(at: NSPoint(x: x, y: rowFrame.minY - Tokens.Space.x2), in: overlay, growsFrom: CGPoint(x: x < rowFrame.minX ? 1 : 0, y: 0.1))
    }

    /// Top-left at `point`, clamped to the overlay; where Site Controls was, for site icons (#310).
    func show(at point: NSPoint, in overlay: NSView, growsFrom: CGPoint) {
        SidebarPickerPanel.shown?.close()
        let size = NSSize(width: preferredWidth, height: preferredHeight)
        let top = max(Tokens.Space.x2, min(point.y, overlay.bounds.height - size.height - Tokens.Space.x2))
        let x = max(Tokens.Space.x2, min(point.x, overlay.bounds.width - size.width - Tokens.Space.x2))
        frame = NSRect(origin: NSPoint(x: x, y: top), size: size)
        overlay.addSubview(self)
        self.growsFrom = growsFrom
        present(arrival: .pop)
        SidebarPickerPanel.shown = self
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
            guard let self else { return event }
            if event.type == .keyDown {
                // Mid-word in an input method (the emoji field takes any text), Esc belongs to it.
                if event.keyCode == 53, event.window === self.window,
                   (self.window?.firstResponder as? NSTextView)?.hasMarkedText() != true {
                    if !self.takesEscape() { self.close() }
                    return nil
                }
                return event
            }
            if event.window === self.window, !self.bounds.contains(self.convert(event.locationInWindow, from: nil)) { self.close() }
            return event
        }
        didShow()
    }

    func close() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        willClose()
        dismiss()
        if SidebarPickerPanel.shown === self { SidebarPickerPanel.shown = nil }
    }
}

/// The grid in a small floating panel, for a folder, a tab, a pinned page or a favorite in the sidebar.
final class IconPickerPanel: SidebarPickerPanel {
    let grid: IconGrid
    private let pad = Tokens.Space.x3
    /// The one open, if it's an icon grid.
    static var current: IconPickerPanel? { shown as? IconPickerPanel }
    /// How wide it is: the grid and its padding.
    override var preferredWidth: CGFloat { IconGrid.width + pad * 2 }

    /// Under the grid, the icons or the emoji, and on the same line, for pages and folders, buttons for an image of
    /// your own (Choose Image…) and a website's icon (From Link…), and for pages with an icon set, the site's own again
    /// (Use Site Icon, #303).
    private let kinds = SlidingSwitch([.text(String(localized: "Icons", comment: "Choice under the icon choices of a space, a folder or a page: shows the icons to pick from.")),
                                       .text(String(localized: "Emoji", comment: "Choice under the icon choices of a space, a folder or a page: shows every emoji to pick from."))])
    private let chooseImage: IconButton?
    private let fromLink: IconButton?
    private let useSite = IconButton(symbol: "globe", toolTip: SidebarMenus.useSiteIconTitle)
    /// The switch's row, under the grid: as tall as its buttons.
    private static let topRow: CGFloat = Tokens.Metric.iconButton
    private static let kindsWidth: CGFloat = 128
    override var preferredHeight: CGFloat { IconGrid.height + pad * 2 + Self.topRow + Tokens.Space.x3 }

    /// `onChooseImage`: a picker that also takes image files, and for a page (`offersSiteIcon`) can go back to the
    /// site's icon.
    /// `onIconFromLink`: also takes a website's own icon, from its address.
    init(noneSymbol: String, noneImage: NSImage? = nil, noneToolTip: String? = nil, selected: String?, offersSiteIcon: Bool = true,
         onChooseImage: (() -> Void)? = nil, onIconFromLink: (() -> Void)? = nil, onPick: @escaping (String?) -> Void) {
        grid = IconGrid(noneSymbol: noneSymbol, noneImage: noneImage, noneToolTip: noneToolTip, selected: selected)
        chooseImage = onChooseImage.map { _ in IconButton(symbol: "photo", toolTip: SidebarMenus.chooseImageTitle) }
        fromLink = onIconFromLink.map { _ in IconButton(symbol: "link", toolTip: SidebarMenus.iconFromLinkTitle) }
        super.init(frame: .zero)
        grid.onPick = { [weak self] icon in
            onPick(icon)
            self?.useSite.isHidden = icon == nil || !offersSiteIcon
            self?.needsLayout = true
        }
        kinds.selectedIndex = grid.kind == .emoji ? 1 : 0
        kinds.onChange = { [weak self] index in
            guard let self else { return }
            self.grid.kind = index == 1 ? .emoji : .icons
            self.grid.focusSearch()
        }
        addSubview(kinds)
        addSubview(grid)
        useSite.isHidden = true
        if let chooseImage, let onChooseImage {
            chooseImage.onClick = { _ in onChooseImage() }
            useSite.onClick = { [weak self] _ in self?.grid.pick(nil) }
            useSite.isHidden = selected == nil || !offersSiteIcon
            addSubview(chooseImage)
            addSubview(useSite)
        }
        if let fromLink, let onIconFromLink {
            fromLink.onClick = { _ in onIconFromLink() }
            addSubview(fromLink)
        }
        onLayout = { [weak self] in self?.layoutParts() }
    }

    required init?(coder: NSCoder) { fatalError() }

    /// The switch turned to the icons or the emoji, as a click on it turns it (the debug bridge's `iconkind`).
    func choose(emoji: Bool) {
        kinds.selectedIndex = emoji ? 1 : 0
        grid.kind = emoji ? .emoji : .icons
    }

    /// Esc ends a search first, then closes the panel.
    override func takesEscape() -> Bool { grid.endSearch() }

    /// What had the keyboard before the panel took it, to give it back.
    private weak var hadFocus: NSResponder?

    /// Open, it takes the keyboard: the caret waits in the search, so a name or an emoji can be typed at once.
    override func didShow() {
        hadFocus = window?.firstResponder
        grid.focusSearch()
    }

    /// Closing with the keyboard still in it, it gives it back where it was (the page, the sidebar).
    override func willClose() {
        guard let window else { return }
        let focus = window.firstResponder
        let inside = (focus as? NSView)?.isDescendant(of: self) == true
            || ((focus as? NSTextView)?.delegate as? NSView)?.isDescendant(of: self) == true
        guard inside else { return }
        if let back = hadFocus as? NSView, back.window === window, !back.isDescendant(of: self) {
            window.makeFirstResponder(back)
        } else {
            window.makeFirstResponder(nil)
        }
    }

    private func layoutParts() {
        let row = Self.topRow
        // The search and the choices on top; under them, the switch at the left edge, and at the right edge Choose
        // Image… and From Link…, From Link… last, Use Site Icon before them while it's there. Edges the grid's.
        grid.frame = NSRect(x: pad, y: pad, width: IconGrid.width, height: IconGrid.height)
        let y = pad + IconGrid.height + Tokens.Space.x3
        kinds.frame = NSRect(x: pad, y: y, width: min(Self.kindsWidth, IconGrid.width), height: row)
        var x = pad + IconGrid.width
        for button in [fromLink, chooseImage, chooseImage == nil ? nil : useSite].compactMap({ $0 }) where !button.isHidden {
            x -= row
            button.frame = NSRect(x: x, y: y, width: row, height: row)
        }
    }
}

/// The space editor's color wheel in a small panel beside a folder's or a group's row, from the last dot in its menu:
/// around the wheel the hue, out from the middle how much of it. Each move shows on the folder at once; letting go
/// keeps it.
final class FolderColorPanel: SidebarPickerPanel {
    let wheel = ColorWheel()
    private let pad = Tokens.Space.x3
    private static let side: CGFloat = 176
    /// The wheel's dots at about the depth of the menu's dots, so a color looks there as it will on its dot.
    private static let depth = 0.4
    override var preferredWidth: CGFloat { Self.side + pad * 2 }
    override var preferredHeight: CGFloat { Self.side + pad * 2 }

    /// `onChange`: the color as the knob moves (`final` false) and where it's let go (`final` true).
    init(color: FolderColor?, onChange: @escaping (FolderColor, Bool) -> Void) {
        super.init(frame: .zero)
        let start = color ?? FolderColor(.blue)
        wheel.show([ColorWheel.Spot(hue: start.hue, amount: start.amount)], depths: [Self.depth], selected: 0, animated: false)
        wheel.onChange = { _, spot, final in onChange(FolderColor(hue: spot.hue, amount: spot.amount), final) }
        addSubview(wheel)
        onLayout = { [weak self] in
            guard let self else { return }
            self.wheel.frame = NSRect(x: self.pad, y: self.pad, width: Self.side, height: Self.side)
        }
    }

    required init?(coder: NSCoder) { fatalError() }
}
