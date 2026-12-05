import AppKit
import SwiftUI
import Translation
import WebKit

/// The Translate button beside text you select on a page in another language, as in Google Translate's extension:
/// it shows just past where the selection ends, and a click opens a card with the translation, by Apple's
/// Translation framework on this Mac. A card rather than the page's own text: a selection can run across a link or
/// half a paragraph, which a translation put in its place would break, and the words you selected stay to read
/// beside it. Translate Page is there for the whole page in place.
///
/// Native and quiet: the page never learns you selected or translated anything (its text is read in Kavoom's own world
/// once you let go of the mouse, never by a script left in the page), the button only shows for text that isn't in
/// your language, and it steps aside while the page scrolls or you type. One per web view, made on its first click.
@MainActor
final class SelectionTranslator {
    private weak var webView: BrowserWebView?
    /// What the button and the card sit in: the web view's whole area, taking no clicks of its own. Only there while
    /// either shows.
    private var layer: Layer?
    private let chip = SelectionTranslateChip()
    private let card = SelectionTranslationCard()

    /// Whether `view` is the button's or the card's: over the page, the pointer is theirs there, not the page's
    /// (`BrowserWebView.mouseMoved`).
    func holds(_ view: NSView) -> Bool { view.isDescendant(of: chip) || view.isDescendant(of: card) }
    private var chipShown = false
    private var cardShown = false
    /// What the button is for: the words, the languages, and the last line of them on screen (the layer's top-down
    /// coordinates).
    private(set) var shown: Shown?
    /// Bumped by anything that makes a read on its way stale: a press, a key, the page leaving.
    private var reads = 0
    /// Bumped as a translation starts or is given up, so a late answer changes nothing.
    private var translations = 0
    private var host: TextTranslationHost?
    private var watchdog: DispatchWorkItem?
    private var pressedAt: NSPoint?
    /// The button stepped aside for a scroll or a resize, to come back once the page is still.
    private var comesBack = false
    private let settle = Debouncer(delay: 0.3)
    /// The page's own language, read once per page: what a few selected words are taken to be in.
    private var pageLanguage: (page: URL?, language: Locale.Language?)?
    /// Whether Apple translates each language into yours here, and with its quick model (`PageTranslator.route`).
    private var routes: [String: (status: LanguageAvailability.Status, quick: Bool)] = [:]
    /// The last few translations, so opening the card again (after a scroll) is instant.
    private var done: [String: String] = [:]
    private var doneOrder: [String] = []
    private var pageWatch: NSKeyValueObservation?

    struct Shown {
        let text: String
        let source: Locale.Language
        let target: Locale.Language
        let quick: Bool
        let line: NSRect
        var key: String { source.minimalIdentifier + ">" + target.minimalIdentifier + ":" + text }
    }

    init(webView: BrowserWebView) {
        self.webView = webView
        chip.button.onClick = { [weak self] _ in self?.toggleCard() }
        card.onClose = { [weak self] in self?.closeCard() }
        pageWatch = webView.observe(\.url, options: [.new]) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.pageChanged() }
        }
    }

    // MARK: What the web view tells it

    /// A press in the page: whatever it selects or clears, the button and card for the last selection go.
    func pressed(_ event: NSEvent) {
        pressedAt = event.locationInWindow
        reads += 1
        comesBack = false
        hide()
    }

    /// Let go: a drag, a double or triple click or a shift-click selected something, maybe. A plain click only
    /// cleared it, and isn't read.
    func released(_ event: NSEvent) {
        guard let start = pressedAt else { return }
        pressedAt = nil
        let moved = hypot(event.locationInWindow.x - start.x, event.locationInWindow.y - start.y) > 3
        guard moved || event.clickCount >= 2 || event.modifierFlags.contains(.shift) else { return }
        // WebKit hands the page the release on its way: the selection is settled a moment later.
        read(after: 0.05)
    }

    /// The page scrolled, or the web view changed size: the text moved under the button, which steps aside until it
    /// stops and comes back by the text, if it's still on screen. The card closes, as macOS's own popovers over text
    /// do; the button opens it again at once.
    func moved() {
        guard chipShown || cardShown || comesBack else { return }
        if chipShown || cardShown {
            comesBack = true
            reads += 1
            hide()
        }
        settle.call { [weak self] in
            guard let self, self.comesBack else { return }
            self.comesBack = false
            self.read(after: 0)
        }
    }

    /// Typing goes on in the page; Escape closes the card first, and is the page's again once it's closed. True when
    /// the key was the card's.
    func keyDown(_ event: NSEvent) -> Bool {
        guard chipShown || cardShown else { return false }
        if event.keyCode == 53, cardShown {
            closeCard()
            return true
        }
        reads += 1
        comesBack = false
        hide()
        return false
    }

    /// Its tab went to the back, or the window closed.
    func leftWindow() {
        reads += 1
        comesBack = false
        hide(instantly: true)
    }

    private func pageChanged() {
        pageLanguage = nil
        reads += 1
        comesBack = false
        hide(instantly: true)
    }

    // MARK: Reading the selection

    /// The selection's words and where they end, read in Kavoom's own world: the page's scripts never see it asked.
    func read(after delay: TimeInterval) {
        reads += 1
        let ticket = reads
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, ticket == self.reads, let webView = self.webView, webView.window != nil,
                  PageTranslator.translatesSelection, let tab = webView.owner, PageTranslator.offersTranslation(tab) else { return }
            webView.runOwnScript(Self.script) { [weak self] result in
                MainActor.assumeIsolated {
                    guard let self, ticket == self.reads else { return }
                    guard case .success(let value) = result, let json = value as? String,
                          let found = try? JSONDecoder().decode(Found.self, from: Data(json.utf8)) else { self.hide(); return }
                    Task { @MainActor [weak self] in await self?.consider(found, ticket: ticket) }
                }
            }
        }
    }

    /// Shows the button for what was selected, if it's in a language Apple can translate into yours. The button is
    /// only ever for the selection there is: for anything else, one still showing goes.
    private func consider(_ found: Found, ticket: Int) async {
        guard let webView else { return }
        let target = PageTranslator.readerLanguage
        let page = await languageOfPage(webView)
        guard ticket == reads else { return }
        guard let source = PageTranslator.selectionLanguage(found.text, page: page), source.languageCode != target.languageCode else { hide(); return }
        let route = await route(from: source, to: target)
        guard ticket == reads else { return }
        guard route.status != .unsupported, let line = found.line(in: webView) else { hide(); return }
        if cardShown, shown?.text != found.text { closeCard() }
        shown = Shown(text: found.text, source: source, target: target, quick: route.quick, line: line)
        showChip()
    }

    private func languageOfPage(_ webView: BrowserWebView) async -> Locale.Language? {
        if let pageLanguage, pageLanguage.page == webView.url { return pageLanguage.language }
        let page = webView.url
        // A page in another language says so as it loads; one in yours is read now, once.
        let language: Locale.Language?
        if let foreign = webView.owner?.foreignLanguage { language = foreign } else { language = await PageTranslator.pageLanguage(of: webView) }
        if webView.url == page { pageLanguage = (page, language) }
        return language
    }

    private func route(from source: Locale.Language, to target: Locale.Language) async -> (status: LanguageAvailability.Status, quick: Bool) {
        let key = source.minimalIdentifier + ">" + target.minimalIdentifier
        // Only what's here for good is kept: a language not yet downloaded may be by the next selection.
        if let known = routes[key], known.status == .installed { return known }
        let route = await PageTranslator.routeInstalledFirst(from: source, to: target)
        routes[key] = route
        return route
    }

    /// What the page answers: the selected words, and the box of their last letter on screen (CSS pixels, from the
    /// top left of the page's viewport, whose width comes along to scale them by).
    struct Found: Decodable {
        let text: String
        let left: Double
        let top: Double
        let right: Double
        let bottom: Double
        let width: Double

        /// In the web view's points, top-down from its top left, as the layer lays out.
        func line(in webView: WKWebView) -> NSRect? {
            let scale = SelectionTranslator.scale(viewWidth: webView.bounds.width, pageWidth: width, zoom: webView.pageZoom * webView.magnification)
            let rect = NSRect(x: left * scale, y: top * scale, width: max(1, (right - left) * scale), height: max(1, (bottom - top) * scale))
            return rect.intersects(webView.bounds) ? rect : nil
        }
    }

    /// Points per CSS pixel: the web view's width over the page's, which takes in its zoom and any view scale; the
    /// zoom alone when the page gave no width.
    static func scale(viewWidth: CGFloat, pageWidth: Double, zoom: CGFloat) -> CGFloat {
        guard pageWidth > 0, viewWidth > 0 else { return zoom > 0 ? zoom : 1 }
        return viewWidth / CGFloat(pageWidth)
    }

    /// Most of a selection translated at once: a few paragraphs.
    static let mostCharacters = 5000

    /// In the page's main frame, or a frame of the same site it's in. Nothing for text in a field or an editor: that
    /// selection is for editing, and a button there would be in the way.
    static let script = """
    (() => {
      const most = \(mostCharacters);
      const typing = (node) => {
        const element = node && (node.nodeType === 1 ? node : node.parentElement);
        return !!element && (element.isContentEditable || !!element.closest('input, textarea, select'));
      };
      // The box of the selection's last letter on screen: where its words end, not the end of a paragraph's box.
      const end = (range, doc, win) => {
        const root = range.commonAncestorContainer;
        const nodes = [];
        if (root.nodeType === 3) nodes.push(root);
        else {
          const walker = doc.createTreeWalker(root, NodeFilter.SHOW_TEXT);
          while (walker.nextNode() && nodes.length < 20000) { if (range.intersectsNode(walker.currentNode)) nodes.push(walker.currentNode); }
        }
        const onScreen = (r) => r.bottom > 0 && r.top < win.innerHeight && r.right > 0 && r.left < win.innerWidth;
        for (let i = nodes.length - 1; i >= 0; i--) {
          const node = nodes[i], text = node.nodeValue || '';
          const from = node === range.startContainer ? range.startOffset : 0;
          let to = node === range.endContainer ? range.endOffset : text.length;
          while (to > from && /\\s/.test(text[to - 1])) to--;
          if (to <= from) continue;
          const letter = doc.createRange();
          letter.setStart(node, to - 1);
          letter.setEnd(node, to);
          const boxes = Array.from(letter.getClientRects()).filter((r) => r.width > 0 || r.height > 0);
          const box = boxes[boxes.length - 1];
          if (!box) continue;
          if (onScreen(box)) return box;
          // Its end is off screen: the last line of it that's on screen.
          const shown = Array.from(range.getClientRects()).filter((r) => r.width > 0 && r.height > 0 && onScreen(r));
          return shown.length ? shown[shown.length - 1] : null;
        }
        return null;
      };
      const read = (win, dx, dy) => {
        const selection = win.getSelection();
        if (!selection || selection.isCollapsed || !selection.rangeCount) return null;
        const active = win.document.activeElement;
        if (active && (active.tagName === 'INPUT' || active.tagName === 'TEXTAREA')) return null;
        const range = selection.getRangeAt(selection.rangeCount - 1);
        if (typing(range.startContainer) || typing(range.endContainer)) return null;
        const text = selection.toString().slice(0, most * 2).trim().slice(0, most);
        if (!/\\p{L}/u.test(text)) return null;
        const box = end(range, win.document, win);
        if (!box) return null;
        return { text, left: box.left + dx, top: box.top + dy, right: box.right + dx, bottom: box.bottom + dy };
      };
      let found = read(window, 0, 0);
      if (!found) {
        try {
          const frame = document.activeElement;
          if (frame && frame.contentWindow && frame.contentDocument) {
            const r = frame.getBoundingClientRect();
            found = read(frame.contentWindow, r.left + frame.clientLeft, r.top + frame.clientTop);
          }
        } catch (e) {}
      }
      return found ? JSON.stringify({ ...found, width: innerWidth }) : null;
    })()
    """

    // MARK: The button

    private func ensureLayer() -> Layer? {
        guard let webView else { return nil }
        if let layer, layer.superview === webView { return layer }
        let made = layer ?? Layer()
        made.frame = webView.bounds
        made.autoresizingMask = [.width, .height]
        webView.addSubview(made)
        layer = made
        return made
    }

    private func showChip() {
        guard let shown, let layer = ensureLayer() else { return }
        chip.button.toolTip = PageTranslator.menuTitle(translated: false)
        chip.button.setAccessibilityLabel(PageTranslator.menuTitle(translated: false))
        chip.button.isSelected = cardShown
        // Already there (the same selection read again): it only moves to the words.
        let there = chipShown && chip.superview === layer && !chip.dismissing
        chip.frame = Self.chipFrame(after: shown.line, in: layer.bounds)
        // Out of the corner nearest the words.
        chip.growsFrom = CGPoint(x: 0, y: chip.frame.minY >= shown.line.maxY ? 0 : 1)
        if chip.superview !== layer { layer.addSubview(chip) }
        chipShown = true
        if !there { chip.present(arrival: .pop) }
    }

    /// Takes the button and card away, back the way they came, or at once.
    private func hide(instantly: Bool = false) {
        if cardShown { closeCard(instantly: instantly) }
        guard chipShown else { if instantly { removeLayerIfIdle() }; return }
        chipShown = false
        chip.dismiss(instantly: instantly) { [weak self] in self?.removeLayerIfIdle() }
    }

    /// Once the button and card are both gone (each calls here as it goes), nothing of it is left over the page.
    private func removeLayerIfIdle() {
        guard !chipShown, !cardShown, chip.superview == nil, card.superview == nil else { return }
        stopTranslating()
        layer?.removeFromSuperview()
    }

    /// Just past the end of the selection, under its last line, as Google's is; inside the page. Where there's no
    /// room under the line, over it. `line` and `bounds` top-down.
    static func chipFrame(after line: NSRect, in bounds: NSRect, side: CGFloat = SelectionTranslateChip.side,
                          gap: CGFloat = Tokens.Space.x1, margin: CGFloat = Tokens.Space.x2) -> NSRect {
        var x = line.maxX + gap
        var y = line.maxY + gap
        x = min(x, bounds.maxX - margin - side)
        if y + side > bounds.maxY - margin { y = line.minY - gap - side }
        x = max(x, bounds.minX + margin)
        y = max(y, bounds.minY + margin)
        return NSRect(x: x, y: y, width: side, height: side)
    }

    // MARK: The card

    private func toggleCard() {
        if cardShown { closeCard() } else { openCard() }
    }

    private func openCard() {
        guard let shown, let layer = ensureLayer(), chipShown else { return }
        card.heading = "\(PageTranslator.name(of: shown.source)) → \(PageTranslator.name(of: shown.target))"
        if let translated = done[shown.key] {
            card.show(translation: translated)
        } else {
            card.show(status: String(localized: "Translating…", comment: "In the card of text selected on a page, while its translation is on its way."))
            translate(shown)
        }
        if card.superview !== layer { layer.addSubview(card) }
        place(card, in: layer)
        card.grow(from: chip.frame)
        cardShown = true
        chip.button.isSelected = true
        card.present(arrival: .pop)
    }

    private func closeCard(instantly: Bool = false) {
        guard cardShown else { return }
        cardShown = false
        chip.button.isSelected = false
        stopTranslating()
        card.dismiss(instantly: instantly) { [weak self] in self?.removeLayerIfIdle() }
    }

    /// Under the button, or over the selection's line when there's no room under it; inside the page, as tall as the
    /// translation up to a few paragraphs, which then scroll.
    private func place(_ card: SelectionTranslationCard, in layer: Layer) {
        guard let shown else { return }
        let margin = Tokens.Space.x2
        let width = min(SelectionTranslationCard.width, layer.bounds.width - margin * 2)
        let size = NSSize(width: width, height: card.height(forWidth: width, most: min(SelectionTranslationCard.mostHeight, layer.bounds.height * 0.6)))
        card.frame = Self.cardFrame(size: size, under: chip.frame, line: shown.line, in: layer.bounds)
        card.needsLayout = true
    }

    /// Top-down, like `chipFrame`: its left edge under the button's, below it if it fits, else above the line, else
    /// on the side with more room, cut to fit.
    static func cardFrame(size: NSSize, under chip: NSRect, line: NSRect, in bounds: NSRect,
                          gap: CGFloat = Tokens.Space.x1, margin: CGFloat = Tokens.Space.x2) -> NSRect {
        let x = max(bounds.minX + margin, min(chip.minX, bounds.maxX - margin - size.width))
        let below = chip.maxY + gap
        let aboveEnd = min(line.minY, chip.minY) - gap
        let roomBelow = bounds.maxY - margin - below
        let roomAbove = aboveEnd - (bounds.minY + margin)
        if size.height <= roomBelow { return NSRect(x: x, y: below, width: size.width, height: size.height) }
        if size.height <= roomAbove { return NSRect(x: x, y: aboveEnd - size.height, width: size.width, height: size.height) }
        if roomBelow >= roomAbove { return NSRect(x: x, y: below, width: size.width, height: max(roomBelow, 0)) }
        let height = max(roomAbove, 0)
        return NSRect(x: x, y: aboveEnd - height, width: size.width, height: height)
    }

    // MARK: Translating

    private func translate(_ shown: Shown) {
        stopTranslating()
        guard let layer else { return }
        translations += 1
        let ticket = translations
        let host = TextTranslationHost()
        self.host = host
        layer.addSubview(host.view)
        host.translate(shown.text, from: shown.source, to: shown.target, quick: shown.quick) { [weak self] result in
            guard let self, ticket == self.translations else { return }
            self.stopTranslating()
            switch result {
            case .success(let text):
                self.remember(text, for: shown.key)
                guard self.cardShown, self.shown?.key == shown.key else { return }
                self.card.show(translation: text)
                if let layer = self.layer { self.place(self.card, in: layer) }
            case .failure:
                self.failed(shown)
            }
        }
        watch(ticket, shown)
    }

    /// The card says what went wrong: a language whose download was closed, or anything else.
    private func failed(_ shown: Shown) {
        Task { @MainActor [weak self] in
            let missing = await PageTranslator.notDownloaded([shown.source], into: shown.target)
            guard let self, self.cardShown, self.shown?.key == shown.key else { return }
            self.card.show(status: missing != nil ? PageTranslator.failureMessage(notDownloaded: missing)
                : String(localized: "Couldn’t translate this. Try again in a moment.", comment: "In the card of text selected on a page, when its translation failed."))
            if let layer = self.layer { self.place(self.card, in: layer) }
        }
    }

    /// Long enough for a few paragraphs from Apple Intelligence's model, which the default is with it on.
    private static let patience: TimeInterval = 60

    /// No answer in time: it says it couldn't, rather than waiting on. While macOS asks to download the language (its
    /// sheet on this window), it waits for you.
    private func watch(_ ticket: Int, _ shown: Shown) {
        watchdog?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, ticket == self.translations else { return }
            if self.webView?.window?.attachedSheet != nil { self.watch(ticket, shown); return }
            self.stopTranslating()
            self.failed(shown)
        }
        watchdog = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.patience, execute: work)
    }

    private func stopTranslating() {
        translations += 1
        watchdog?.cancel()
        watchdog = nil
        host?.cancel()
        host?.view.removeFromSuperview()
        host = nil
    }

    private func remember(_ translation: String, for key: String) {
        if done[key] == nil { doneOrder.append(key) }
        done[key] = translation
        while doneOrder.count > 8 { done[doneOrder.removeFirst()] = nil }
    }

    // MARK: Debug

    #if DEBUG
    /// Opens or closes the card, as a click on the button does.
    func debugToggle() { toggleCard() }

    var debugState: String {
        let frames = [chipShown ? "chip \(NSStringFromRect(chip.frame))" : "no chip", cardShown ? "card \(NSStringFromRect(card.frame))" : "no card"]
        let words = shown.map { "\($0.source.minimalIdentifier)→\($0.target.minimalIdentifier) “\($0.text.prefix(60))” line \(NSStringFromRect($0.line))" } ?? "nothing"
        return "\(frames.joined(separator: ", ")); \(words); card: \(card.debugText.prefix(200))"
    }
    #endif

    /// The web view's whole area, for the button and card to lie in, top-down. It takes no clicks itself: they reach
    /// the page under it.
    final class Layer: NSView {
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? {
            let hit = super.hitTest(point)
            return hit === self ? nil : hit
        }
    }
}

// MARK: - The button

/// The translate glyph in a small round floating chip, the address bar's Translate button set beside the words.
final class SelectionTranslateChip: FloatingPanelView {
    static let side = Tokens.Metric.controlHeight
    let button = IconButton(symbol: "translate", size: .compact)

    override init(frame: NSRect) {
        super.init(frame: NSRect(x: 0, y: 0, width: Self.side, height: Self.side))
        radius = Self.side / 2
        // Concentric with the chip, the gap all round.
        button.radius = (Tokens.Metric.compactIconButton) / 2
        addSubview(button)
        onLayout = { [weak self] in
            guard let self else { return }
            let side = Tokens.Metric.compactIconButton
            self.button.frame = NSRect(x: (self.bounds.width - side) / 2, y: (self.bounds.height - side) / 2, width: side, height: side)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    // Its rim round the button is the chip's too: a press there never reaches the page (see the card's), nor a scroll.
    override func mouseDown(with event: NSEvent) {}
    override func rightMouseDown(with event: NSEvent) {}
    override func scrollWheel(with event: NSEvent) {}
}

// MARK: - The card

/// The translation of a selection: which languages, the translation (selectable, scrolling past a few paragraphs) and
/// a way to copy it. A floating panel like the site controls.
final class SelectionTranslationCard: FloatingPanelView {
    static let width: CGFloat = 340
    /// Taller translations scroll.
    static let mostHeight: CGFloat = 280
    private static let pad = Tokens.Space.x3

    private let headingLabel = Label("", font: Tokens.Font.label(), color: Tokens.Color.textTertiary)
    private let copyButton = IconButton(symbol: "doc.on.doc", size: .compact,
                                        toolTip: String(localized: "Copy", comment: "Button that copies something to the clipboard."))
    private let scroll = NSScrollView()
    private let text = SelectionTranslationText()
    private var translation: String?
    private var copiedReset: DispatchWorkItem?
    var onClose: (() -> Void)?

    var heading: String {
        get { headingLabel.stringValue }
        set { headingLabel.stringValue = newValue }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        text.isEditable = false
        text.isSelectable = true
        text.drawsBackground = false
        text.isRichText = false
        text.textContainerInset = .zero
        text.textContainer?.lineFragmentPadding = 0
        text.textContainer?.widthTracksTextView = true
        text.isVerticallyResizable = true
        text.isHorizontallyResizable = false
        text.autoresizingMask = [.width]
        text.onCancel = { [weak self] in self?.onClose?() }
        scroll.documentView = text
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        copyButton.onClick = { [weak self] _ in self?.copy() }
        copyButton.isEnabled = false
        addSubview(headingLabel)
        addSubview(copyButton)
        addSubview(scroll)
        onLayout = { [weak self] in self?.placeContent() }
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Escape closes it, wherever the keyboard is in it.
    override func cancelOperation(_ sender: Any?) { onClose?() }

    func show(translation: String) {
        self.translation = translation
        copyButton.isEnabled = true
        setText(translation, color: Tokens.Color.textPrimary)
    }

    /// Translating, or why it couldn't.
    func show(status: String) {
        translation = nil
        copyButton.isEnabled = false
        setText(status, color: Tokens.Color.textSecondary)
    }

    private func setText(_ string: String, color: NSColor) {
        copiedReset?.cancel()
        copyButton.symbol = "doc.on.doc"
        text.textStorage?.setAttributedString(NSAttributedString(string: string, attributes: Self.attributes(color)))
        text.scroll(.zero)
        needsLayout = true
    }

    private static func attributes(_ color: NSColor) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 2
        return [.font: Tokens.Font.body(), .foregroundColor: color, .paragraphStyle: paragraph]
    }

    /// The heading's line, which the copy button's glyph is centered on.
    private var headerHeight: CGFloat { max(Tokens.Symbol.compactGlyph, headingLabel.lineHeight) }
    private static let headerGap = Tokens.Space.x2

    /// The card's height at this width: its text whole, or `most` and scrolling.
    func height(forWidth width: CGFloat, most: CGFloat) -> CGFloat {
        let chrome = Self.pad + headerHeight + Self.headerGap + Self.pad
        return min(chrome + textHeight(forWidth: max(width - Self.pad * 2, 1)), max(most, chrome + 40))
    }

    /// The whole text's height at this width. Measured rather than left to the text view, which lays out only what
    /// it shows: it stayed a line tall, the height of "Translating…", once the translation came.
    private func textHeight(forWidth width: CGFloat) -> CGFloat {
        let string = text.textStorage.map { NSAttributedString(attributedString: $0) } ?? NSAttributedString()
        return ceil(string.boundingRect(with: NSSize(width: width, height: .greatestFiniteMagnitude),
                                        options: [.usesLineFragmentOrigin, .usesFontLeading]).height) + 1
    }

    private func placeContent() {
        let pad = Self.pad
        let lineHeight = headingLabel.lineHeight
        let header = NSRect(x: pad, y: pad, width: max(bounds.width - pad * 2, 1), height: headerHeight)
        // The copy button's glyph at the text's right edge, on the heading's line.
        let side = Tokens.Metric.compactIconButton
        let inset = (side - Tokens.Symbol.compactGlyph) / 2
        copyButton.frame = NSRect(x: header.maxX - side + inset, y: header.midY - side / 2, width: side, height: side)
        headingLabel.frame = NSRect(x: pad - Label.inset, y: header.midY - lineHeight / 2,
                                    width: copyButton.frame.minX - pad + Label.inset, height: lineHeight)
        let top = header.maxY + Self.headerGap
        scroll.frame = NSRect(x: pad, y: top, width: header.width, height: max(bounds.height - top - pad, 1))
        let width = scroll.contentSize.width
        text.minSize = NSSize(width: 0, height: 0)
        text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        text.frame = NSRect(x: 0, y: 0, width: width, height: max(textHeight(forWidth: width), scroll.contentSize.height))
    }

    // A press on the card's own surface stays the card's: it never reaches the page under it (which would clear the
    // selection) in a window that doesn't take it already (`BrowserWindow.swallowsPanelPress`). A scroll the
    // translation has no more room for stays too, rather than going on to the page, the card's view's next responder.
    override func mouseDown(with event: NSEvent) {}
    override func rightMouseDown(with event: NSEvent) {}
    override func scrollWheel(with event: NSEvent) {}

    private func copy() {
        guard let translation else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(translation, forType: .string)
        copyButton.symbol = "checkmark"
        copyButton.toolTip = String(localized: "Copied", comment: "Shown on a Copy button for a moment after it copies.")
        copiedReset?.cancel()
        let reset = DispatchWorkItem { [weak self] in
            self?.copyButton.symbol = "doc.on.doc"
            self?.copyButton.toolTip = String(localized: "Copy", comment: "Button that copies something to the clipboard.")
        }
        copiedReset = reset
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: reset)
    }

    #if DEBUG
    var debugText: String { "[text \(Int(text.frame.height)) in \(Int(scroll.frame.height))] " + text.string }
    #endif
}

/// The card's text: selectable, and Escape in it closes the card.
final class SelectionTranslationText: NSTextView {
    var onCancel: (() -> Void)?
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

// MARK: - Translating some text

/// Apple's Translation framework hands out sessions through a SwiftUI task, so a translation keeps an invisible host
/// for it, beside the card. It also gives macOS a window to show its own "download this language?" prompt on.
/// One per translation: a new one starts with its own configuration.
@MainActor
final class TextTranslationHost {
    private let model = Model()
    let view: NSView

    init() {
        view = NSHostingView(rootView: HostView(model: model))
        view.frame = .zero
    }

    /// Translates `text` paragraph by paragraph, so its breaks stay where they were, and calls back once.
    func translate(_ text: String, from source: Locale.Language, to target: Locale.Language, quick: Bool,
                   completion: @escaping (Result<String, Error>) -> Void) {
        model.request = Model.Request(text: text, completion: completion)
        model.configuration = PageTranslator.configuration(from: source, to: target, quick: quick)
    }

    /// Nothing more is called back.
    func cancel() { model.request = nil }

    /// The lines of `text` that have words in them, by index: blank lines and lines of figures stay as they are.
    nonisolated static func lines(of text: String) -> (all: [String], worded: [Int]) {
        let all = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        let worded = all.indices.filter { all[$0].unicodeScalars.contains { $0.properties.isAlphabetic } }
        return (all, worded)
    }

    @Observable @MainActor final class Model {
        struct Request {
            let text: String
            let completion: (Result<String, Error>) -> Void
        }

        var configuration: TranslationSession.Configuration?
        @ObservationIgnored var request: Request?

        func run(_ session: TranslationSession) async {
            guard let request else { return }
            self.request = nil
            let parts = TextTranslationHost.lines(of: request.text)
            var lines = parts.all
            let worded = parts.worded
            guard !worded.isEmpty else { request.completion(.success(request.text)); return }
            do {
                // The framework hands the session to this task alone; its types just aren't marked as safe to pass
                // to the framework's own executor.
                nonisolated(unsafe) let requests = worded.map {
                    TranslationSession.Request(sourceText: lines[$0].trimmingCharacters(in: .whitespaces), clientIdentifier: String($0))
                }
                nonisolated(unsafe) let session = session
                let responses = try await session.translations(from: requests)
                for response in responses {
                    if let index = response.clientIdentifier.flatMap(Int.init), lines.indices.contains(index) { lines[index] = response.targetText }
                }
                request.completion(.success(lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)))
            } catch {
                request.completion(.failure(error))
            }
        }
    }

    private struct HostView: View {
        @Bindable var model: Model
        var body: some View {
            Color.clear
                .frame(width: 1, height: 1)
                .translationTask(model.configuration) { session in await model.run(session) }
        }
    }
}
