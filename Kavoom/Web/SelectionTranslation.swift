import AppKit
import SwiftUI
import Translation
import WebKit

/// The Translate button beside text you select on a page in another language, as in Google Translate's extension:
/// it shows just past where the selection ends, and a click opens a card with the translation, by Apple's
/// Translation framework on this Mac, or by the AI service connected for the chat once it's chosen in Settings ›
/// Translation (`PageTranslator.engine`), which is then sent the words. A card rather than the page's own text: a
/// selection can run across a link or half a paragraph, which a translation put in its place would break, and the
/// words you selected stay to read beside it. Translate Page is there for the whole page in place. The card's heading
/// chooses the language it's translated into, for this selection and from then on, and the one it's in, where it was
/// taken for another (Dutch for German), for this page.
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
    /// The AI service's translation while it runs, in place of `host`.
    private var aiRun: Task<Void, Never>?
    /// The ids of the languages the card's two menus list, in their order.
    private var sourceIDs: [String] = []
    private var targetIDs: [String] = []
    /// What you said a language found on this page really is, by the id of the one found: Dutch that's German is
    /// German for the next selection too, and when this one is read again after a scroll.
    private var corrections: [String: Locale.Language] = [:]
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
        /// What the words were taken to be in, before anything you chose.
        let detected: Locale.Language
        /// What they're translated from: `detected`, or the language you chose in its place.
        let source: Locale.Language
        let target: Locale.Language
        /// What translates it, as it was when the button showed.
        let engine: PageTranslator.Engine
        let line: NSRect
        var key: String { engine.rawValue + "|" + source.minimalIdentifier + ">" + target.minimalIdentifier + ":" + text }
    }

    init(webView: BrowserWebView) {
        self.webView = webView
        chip.button.onClick = { [weak self] _ in self?.toggleCard() }
        card.onClose = { [weak self] in self?.closeCard() }
        card.onChooseSource = { [weak self] index in self?.chooseSource(index) }
        card.onChooseTarget = { [weak self] index in self?.chooseTarget(index) }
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
        corrections = [:]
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

    /// Shows the button for what was selected, if it's in a language that can be translated into yours: by Apple
    /// here, or by the AI service, which takes any. The button is only ever for the selection there is: for anything
    /// else, one still showing goes.
    private func consider(_ found: Found, ticket: Int) async {
        guard let webView else { return }
        let target = PageTranslator.readerLanguage
        let engine = PageTranslator.engine
        let page = await languageOfPage(webView)
        guard ticket == reads else { return }
        guard let detected = PageTranslator.selectionLanguage(found.text, page: page) else { hide(); return }
        let corrected = corrections[detected.minimalIdentifier]
        let source = corrected ?? detected
        guard source.languageCode != target.languageCode else { hide(); return }
        let route = await route(from: source, to: target, by: engine)
        guard ticket == reads else { return }
        // A language you chose that can't be translated here keeps the button: its card says so, and is where to
        // choose another.
        guard route.status != .unsupported || corrected != nil, let line = found.line(in: webView) else { hide(); return }
        if cardShown, shown?.text != found.text { closeCard() }
        shown = Shown(text: found.text, detected: detected, source: source, target: target, engine: engine, line: line)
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

    /// Whether the pair can be translated here, and with Apple's quick model. The AI service takes any pair.
    private func route(from source: Locale.Language, to target: Locale.Language,
                       by engine: PageTranslator.Engine) async -> (status: LanguageAvailability.Status, quick: Bool) {
        if engine == .ai { return (.installed, false) }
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
        Self.loadTargetLanguages()
        nameChip()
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

    /// "Translate to English": the language you read now.
    private func nameChip() {
        chip.button.toolTip = PageTranslator.menuTitle(translated: false)
        chip.button.setAccessibilityLabel(PageTranslator.menuTitle(translated: false))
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
        showLanguages(of: shown)
        showTranslation(of: shown)
        if card.superview !== layer { layer.addSubview(card) }
        place(card, in: layer)
        card.grow(from: chip.frame)
        cardShown = true
        chip.button.isSelected = true
        card.present(arrival: .pop)
    }

    /// The translation of `shown`: at once if it was done a moment ago, otherwise on its way, or why there's none.
    /// Only the last one asked for goes on.
    private func showTranslation(of shown: Shown) {
        stopTranslating()
        if let translated = done[shown.key] {
            card.show(translation: translated)
            return
        }
        card.show(status: String(localized: "Translating…", comment: "In the card of text selected on a page, while its translation is on its way."))
        let ticket = translations
        Task { @MainActor [weak self] in
            guard let self else { return }
            let route = await self.route(from: shown.source, to: shown.target, by: shown.engine)
            guard ticket == self.translations, self.cardShown, self.shown?.key == shown.key else { return }
            guard route.status == .unsupported else { self.translate(shown, quick: route.quick); return }
            self.card.show(status: String(localized: "Can’t translate \(PageTranslator.name(of: shown.source)) into \(PageTranslator.name(of: shown.target)) on this Mac.",
                                          comment: "In the card of text selected on a page, after choosing a language Apple's translation can't translate the text into on this Mac. The languages are names, like German and Thai."))
            if let layer = self.layer { self.place(self.card, in: layer) }
        }
    }

    private func closeCard(instantly: Bool = false) {
        guard cardShown else { return }
        cardShown = false
        chip.button.isSelected = false
        stopTranslating()
        card.closeMenus()
        card.dismiss(instantly: instantly) { [weak self] in self?.removeLayerIfIdle() }
    }

    /// The card's heading for `shown`: the menu of languages it can be in, and of those it can be translated into.
    private func showLanguages(of shown: Shown) {
        let from = Self.sourceChoices(Self.targetLanguages, target: shown.target, current: shown.source, name: PageTranslator.name(of: shown.source))
        let into = Self.targetChoices(Self.targetLanguages, source: shown.source, current: shown.target, name: PageTranslator.name(of: shown.target))
        sourceIDs = from.choices.map(\.id)
        targetIDs = into.choices.map(\.id)
        card.setLanguages(from: from.choices.map(\.name), chosen: from.chosen, into: into.choices.map(\.name), chosen: into.chosen)
    }

    /// The language the selection is really in, chosen in the card's first menu: it's translated from that, and so is
    /// what's taken for the same language on this page from then on (`corrections`). Nothing of it is kept past the
    /// page. The one found, chosen again, takes the correction back.
    private func chooseSource(_ index: Int) {
        guard cardShown, let was = shown, sourceIDs.indices.contains(index) else { return }
        let chosen = Locale.Language(identifier: sourceIDs[index])
        guard !Self.sameWriting(chosen, was.source) else { return }
        let found = Self.sameWriting(chosen, was.detected)
        corrections[was.detected.minimalIdentifier] = found ? nil : chosen
        retranslate(from: found ? was.detected : chosen, into: was.target)
    }

    /// Another language chosen in the card's second menu: the selection is translated into it, and it's the language you
    /// read from then on, for pages too, as if chosen in Settings (`PageTranslator.chosenLanguage`): one setting, so
    /// a selection's card and a page never disagree about what you read.
    private func chooseTarget(_ index: Int) {
        guard cardShown, let was = shown, targetIDs.indices.contains(index) else { return }
        let id = targetIDs[index]
        let target = Locale.Language(identifier: id)
        guard target.minimalIdentifier != was.target.minimalIdentifier else { return }
        PageTranslator.chosenLanguage = Self.setting(choosing: id, system: PageTranslator.systemLanguage)
        nameChip()
        retranslate(from: was.source, into: target)
    }

    /// The open card's words again, between other languages: its heading says them at once, so a choice in one menu
    /// right after the other goes on from it.
    private func retranslate(from source: Locale.Language, into target: Locale.Language) {
        guard let was = shown else { return }
        let next = Shown(text: was.text, detected: was.detected, source: source, target: target, engine: PageTranslator.engine, line: was.line)
        shown = next
        showLanguages(of: next)
        showTranslation(of: next)
        if let layer { place(card, in: layer) }
    }

    // MARK: Languages to translate from and into

    /// The languages Apple translates into here, by id and name, as Settings lists them: asked for once, as the first
    /// button shows, so the card's menus have them by the time it opens.
    private static var targetLanguages: [(id: String, name: String)] = []
    private static var asksTargetLanguages = false

    private static func loadTargetLanguages() {
        guard targetLanguages.isEmpty, !asksTargetLanguages else { return }
        asksTargetLanguages = true
        Task { @MainActor in
            targetLanguages = await PageTranslator.targetLanguages()
            asksTargetLanguages = false
        }
    }

    /// What the card's menu offers to translate into: `languages` (by id and name) but the selection's own, into which
    /// there's nothing to translate, with `current` chosen. It's found by its id, or else as the first of its
    /// language in its script ("English" for a Mac in "en-DE"); a language the list doesn't have (not loaded yet) is
    /// added first, by `name`.
    nonisolated static func targetChoices(_ languages: [(id: String, name: String)], source: Locale.Language, current: Locale.Language,
                                          name: String) -> (choices: [(id: String, name: String)], chosen: Int) {
        var choices = languages.filter { Locale.Language(identifier: $0.id).languageCode != source.languageCode }
        if let exact = choices.firstIndex(where: { Locale.Language(identifier: $0.id).minimalIdentifier == current.minimalIdentifier }) {
            return (choices, exact)
        }
        if let near = choices.firstIndex(where: { sameWriting(Locale.Language(identifier: $0.id), current) }) {
            return (choices, near)
        }
        choices.insert((current.minimalIdentifier, name), at: 0)
        return (choices, 0)
    }

    /// What the card's menu offers as the selection's own language: `languages` but the one it's translated into, with
    /// `current` chosen, found or added as in `targetChoices`. A language's countries are one choice, by its shortest
    /// id: they're read alike, British English or American; another script (Taiwan's Chinese) is another.
    nonisolated static func sourceChoices(_ languages: [(id: String, name: String)], target: Locale.Language, current: Locale.Language,
                                          name: String) -> (choices: [(id: String, name: String)], chosen: Int) {
        var apart: [(id: String, name: String)] = []
        for language in languages {
            let made = Locale.Language(identifier: language.id)
            if let same = apart.firstIndex(where: { sameWriting(Locale.Language(identifier: $0.id), made) }) {
                if language.id.count < apart[same].id.count { apart[same] = language }
            } else {
                apart.append(language)
            }
        }
        return targetChoices(apart, source: target, current: current, name: name)
    }

    /// The same language in the same script, whatever the country.
    nonisolated static func sameWriting(_ one: Locale.Language, _ other: Locale.Language) -> Bool {
        func script(_ language: Locale.Language) -> Locale.Script? { Locale.Language(identifier: language.maximalIdentifier).script }
        return one.languageCode == other.languageCode && script(one) == script(other)
    }

    /// What's kept for a language chosen in the card: its id, or nil for the Mac's own language, which then follows
    /// the Mac again, as Settings' first choice does.
    nonisolated static func setting(choosing id: String, system: String) -> String? {
        Locale.Language(identifier: id).minimalIdentifier == Locale.Language(identifier: system).minimalIdentifier ? nil : id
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

    private func translate(_ shown: Shown, quick: Bool) {
        stopTranslating()
        guard let layer else { return }
        translations += 1
        let ticket = translations
        if shown.engine == .ai {
            translateWithAI(shown, ticket: ticket)
            return
        }
        let host = TextTranslationHost()
        self.host = host
        layer.addSubview(host.view)
        host.translate(shown.text, from: shown.source, to: shown.target, quick: quick) { [weak self] result in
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

    /// The same by the AI service connected for the chat, on its connection as it is now: its words show as they
    /// come, and the copy button once they're all in. Each word that comes starts the wait again.
    private func translateWithAI(_ shown: Shown, ticket: Int) {
        let connection = AIChat.connection(model: AIChat.translationModel)
        aiRun = Task { @MainActor [weak self] in
            do {
                let text = try await AITranslator.translate(shown.text, from: shown.source, to: shown.target, over: connection) { [weak self] words in
                    guard let self, ticket == self.translations, self.cardShown, self.shown?.key == shown.key else { return }
                    self.card.show(translation: words, coming: true)
                    if let layer = self.layer { self.place(self.card, in: layer) }
                    self.watch(ticket, shown)
                }
                guard let self, ticket == self.translations else { return }
                self.stopTranslating()
                self.remember(text, for: shown.key)
                guard self.cardShown, self.shown?.key == shown.key else { return }
                self.card.show(translation: text)
                if let layer = self.layer { self.place(self.card, in: layer) }
            } catch {
                guard let self, ticket == self.translations else { return }
                self.stopTranslating()
                self.failed(shown, error: error)
            }
        }
        watch(ticket, shown)
    }

    /// The card says what went wrong: what the AI service said, a language whose download was closed, or anything
    /// else.
    private func failed(_ shown: Shown, error: Error? = nil) {
        if shown.engine == .ai {
            guard cardShown, self.shown?.key == shown.key else { return }
            card.show(status: error.flatMap(AITranslator.message(for:))
                      ?? String(localized: "Couldn’t translate this. Try again in a moment.", comment: "In the card of text selected on a page, when its translation failed."))
            if let layer { place(card, in: layer) }
            return
        }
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
    /// sheet on this window), it waits for you; while the AI service is writing, it waits for the next words.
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
        aiRun?.cancel()
        aiRun = nil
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

    /// Opens one of the card's menus of languages, as a click on it does.
    func debugOpenMenu(source: Bool) { card.debugOpenMenu(source: source) }

    /// Chooses the language with this id ("de") as the selection's own, as a click on it in the card's menu does.
    /// False when the menu doesn't list it.
    func debugChooseSource(_ id: String) -> Bool {
        guard cardShown, let index = sourceIDs.firstIndex(of: id) else { return false }
        card.debugChoose(index, source: true)
        return true
    }

    /// Chooses the language with this id ("en", "en-GB") in the card's menu, as a click on it there does. False when
    /// the menu doesn't list it.
    func debugChooseTarget(_ id: String) -> Bool {
        guard cardShown, let index = targetIDs.firstIndex(of: id) else { return false }
        card.debugChoose(index, source: false)
        return true
    }

    var debugState: String {
        let frames = [chipShown ? "chip \(NSStringFromRect(chip.frame))" : "no chip", cardShown ? "card \(NSStringFromRect(card.frame))" : "no card"]
        let words = shown.map { "\($0.engine.rawValue) \($0.source.minimalIdentifier)→\($0.target.minimalIdentifier) “\($0.text.prefix(60))” line \(NSStringFromRect($0.line))" } ?? "nothing"
        return "\(frames.joined(separator: ", ")); \(words); \(card.debugHeading) of \(sourceIDs.count) and \(targetIDs.count); card: \(card.debugText.prefix(200))"
    }
    #endif

    /// The web view's whole area, for the button and card to lie in, top-down. It takes no clicks itself: they reach
    /// the page under it.
    final class Layer: NSView {
        nonisolated override var isFlipped: Bool { true }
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

/// The translation of a selection: the language it's from and the one it's in, each a menu to choose another, the
/// translation (selectable, scrolling past a few paragraphs) and a way to copy it. A floating panel like the site controls.
final class SelectionTranslationCard: FloatingPanelView {
    static let width: CGFloat = 340
    /// Taller translations scroll.
    static let mostHeight: CGFloat = 280
    private static let pad = Tokens.Space.x3

    /// The language it's translated from, to choose the right one when it was taken for another, and the one it's
    /// translated into, with an arrow between.
    private let sourceMenu = SelectionTranslationCard.languageMenu(
        String(localized: "Translate from", comment: "VoiceOver label of the menu in the card of text selected on a page that chooses the language the text is in."))
    private let arrow = Label("→", font: Tokens.Font.label(), color: Tokens.Color.textTertiary)
    private let targetMenu = SelectionTranslationCard.languageMenu(
        String(localized: "Translate into", comment: "VoiceOver label of the menu in the card of text selected on a page that chooses the language it's translated into."))
    /// The menus as wide as the language chosen, not the longest they list, so their arrows stay by the name.
    private var sourceWidth: CGFloat = 0
    private var targetWidth: CGFloat = 0
    /// From a menu's edge to its name: less than the card's own padding, so the first one's fill under the pointer
    /// keeps off the card's edge with its name in line with the translation.
    private static let menuInset = Tokens.Space.x2

    /// Quiet, as the chat's model menu is in its header, a compact button's height so the heading's line keeps its
    /// place, and its menu in the card's look (the page's, under Dark Pages) rather than the window's.
    private static func languageMenu(_ label: String) -> DropdownButton {
        let menu = DropdownButton()
        menu.look = .quiet
        menu.textInset = menuInset
        menu.menuTakesOwnLook = true
        menu.setAccessibilityLabel(label)
        return menu
    }
    private let copyButton = IconButton(symbol: "doc.on.doc", size: .compact,
                                        toolTip: String(localized: "Copy", comment: "Button that copies something to the clipboard."))
    private let scroll = NSScrollView()
    private let text = SelectionTranslationText()
    private var translation: String?
    private var copiedReset: DispatchWorkItem?
    var onClose: (() -> Void)?
    /// Another language was chosen in one of its menus, by its place there.
    var onChooseSource: ((Int) -> Void)?
    var onChooseTarget: ((Int) -> Void)?

    /// The heading: the languages the selection can be in, then those it can be translated into, by name, each with
    /// the one it is now chosen.
    func setLanguages(from sources: [String], chosen source: Int, into targets: [String], chosen target: Int) {
        sourceMenu.options = sources.map { DropdownButton.Option(title: $0) }
        sourceMenu.selectedIndex = source
        targetMenu.options = targets.map { DropdownButton.Option(title: $0) }
        targetMenu.selectedIndex = target
        fitMenus()
    }

    /// The menus' choices, as their words are now: `naturalWidth` of a menu holding that one alone.
    private func fitMenus() {
        func width(_ menu: DropdownButton) -> CGFloat {
            let sizer = DropdownButton()
            sizer.textInset = menu.textInset
            if menu.options.indices.contains(menu.selectedIndex) { sizer.options = [menu.options[menu.selectedIndex]] }
            return sizer.naturalWidth
        }
        sourceWidth = width(sourceMenu)
        targetWidth = width(targetMenu)
        needsLayout = true
    }

    /// Its menu goes with it: the card closing under it (a scroll, another tab) leaves no menu over the page.
    func closeMenus() {
        if let menu = MenuPanel.current, menu.anchor === sourceMenu || menu.anchor === targetMenu { menu.close(animated: false) }
    }

    /// The two menus' widths in `room`: their own when both fit; otherwise the longer name is cut, and two long ones
    /// have half each.
    nonisolated static func menuWidths(_ source: CGFloat, _ target: CGFloat, in room: CGFloat) -> (source: CGFloat, target: CGFloat) {
        let room = max(room, 0)
        if source + target <= room { return (source, target) }
        if source <= room / 2 { return (source, room - source) }
        if target <= room / 2 { return (room - target, target) }
        return (room / 2, room / 2)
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
        sourceMenu.onSelect = { [weak self] index in
            self?.fitMenus()
            self?.onChooseSource?(index)
        }
        targetMenu.onSelect = { [weak self] index in
            self?.fitMenus()
            self?.onChooseTarget?(index)
        }
        addSubview(sourceMenu)
        addSubview(arrow)
        addSubview(targetMenu)
        addSubview(copyButton)
        addSubview(scroll)
        onLayout = { [weak self] in self?.placeContent() }
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Escape closes it, wherever the keyboard is in it.
    override func cancelOperation(_ sender: Any?) { onClose?() }

    /// The translation, or as much of it as has come (`coming`, from the AI service as it writes): copied only once
    /// it's whole.
    func show(translation: String, coming: Bool = false) {
        self.translation = coming ? nil : translation
        copyButton.isEnabled = !coming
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

    /// The heading's line, which the copy button's glyph and the menus' words are centered on.
    private var headerHeight: CGFloat { max(Tokens.Symbol.compactGlyph, arrow.lineHeight) }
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
        let header = NSRect(x: pad, y: pad, width: max(bounds.width - pad * 2, 1), height: headerHeight)
        // The copy button's glyph at the text's right edge, on the heading's line.
        let side = Tokens.Metric.compactIconButton
        let inset = (side - Tokens.Symbol.compactGlyph) / 2
        copyButton.frame = NSRect(x: header.maxX - side + inset, y: header.midY - side / 2, width: side, height: side)
        // The menus as tall as the copy button and on the same line, all reaching past it alike, so the card keeps its
        // height. The first one's name starts where the translation does.
        let start = header.minX - Self.menuInset
        let line = NSRect(x: start, y: header.midY - side / 2, width: copyButton.frame.minX - Tokens.Space.x1 - start, height: side)
        let widths = Self.menuWidths(sourceWidth, targetWidth, in: line.width - arrow.inkWidth)
        sourceMenu.frame = NSRect(x: line.minX, y: line.minY, width: widths.source, height: line.height)
        arrow.frame = NSRect(x: sourceMenu.frame.maxX - Label.inset, y: line.minY + arrow.centeredY(in: line.height),
                             width: arrow.textWidth, height: arrow.lineHeight)
        targetMenu.frame = NSRect(x: sourceMenu.frame.maxX + arrow.inkWidth, y: line.minY, width: widths.target, height: line.height)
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
    /// The heading as laid out: the two menus with their choices.
    var debugHeading: String {
        func said(_ menu: DropdownButton) -> String { "“\(menu.accessibilityValue() as? String ?? "")” \(NSStringFromRect(menu.frame))" }
        return "heading \(said(sourceMenu)) → \(said(targetMenu))"
    }
    func debugOpenMenu(source: Bool) { (source ? sourceMenu : targetMenu).openMenu() }
    func debugChoose(_ index: Int, source: Bool) {
        let menu = source ? sourceMenu : targetMenu
        menu.selectedIndex = index
        menu.onSelect?(index)
    }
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
