import AppKit
import WebKit

/// A floating text field we draw ourselves: no bezel, our font, our colors.
final class PlainTextField: NSTextField {
    var onCancel: (() -> Void)?
    /// Room at the sides for a selection and the first letter to draw whole (the address). Zero for fields lined up
    /// with a label they replace, like renaming.
    var textInset: CGFloat = 0
    /// Text centered top to bottom in a field taller than its line (the address). Off, the text sits where AppKit
    /// puts it, as every other field always has.
    var centersText = false
    /// Items to offer right after Paste in the field's right-click menu (the address's Paste and Go).
    var pasteMenuItems: (() -> [NSMenuItem])?
    /// A word typed with the wrong keyboard layout on is fixed once a space follows it (`FieldLayoutTyping`): for
    /// fields of words (the command bar, Find, names), not ones for addresses or codes.
    var fixesLayoutAsYouType = false
    private(set) lazy var layoutTyping = FieldLayoutTyping()

    /// The field's own editor while it fixes the layout as you type, so a word put right comes in lit; other fields
    /// edit in the window's (`PaddedTextFieldCell.fieldEditor`).
    var glowingEditor: GlowingFieldEditor? {
        guard fixesLayoutAsYouType else { return nil }
        if let ownEditor { return ownEditor }
        let editor = GlowingFieldEditor.make()
        editor.layoutTyping = layoutTyping
        ownEditor = editor
        return editor
    }
    private var ownEditor: GlowingFieldEditor?

    override func textDidChange(_ notification: Notification) {
        super.textDidChange(notification)
        if fixesLayoutAsYouType, let editor = currentEditor() as? NSTextView { layoutTyping.textDidChange(in: editor) }
    }

    /// The field editor asks its delegate, this field, for the menu it shows on a right-click.
    @objc(textView:menu:forEvent:atIndex:)
    func textView(_ textView: NSTextView, menu: NSMenu, for event: NSEvent, at charIndex: Int) -> NSMenu? {
        guard let items = pasteMenuItems?(), !items.isEmpty else { return menu }
        let paste = menu.items.firstIndex { $0.action == #selector(NSText.paste(_:)) }
        var index = paste.map { $0 + 1 } ?? 0
        for item in items { menu.insertItem(item, at: index); index += 1 }
        return menu
    }

    init(font: NSFont, placeholder: String) {
        super.init(frame: .zero)
        // A new cell starts out read-only; a text field you type in needs it editable again.
        cell = PaddedTextFieldCell(textCell: "")
        isEditable = true
        isSelectable = true
        self.font = font
        isBordered = false
        isBezeled = false
        drawsBackground = false
        focusRingType = .none
        textColor = Tokens.Color.textPrimary
        usesSingleLineMode = true
        lineBreakMode = .byTruncatingTail
        cell?.isScrollable = true
        cell?.wraps = false
        placeholderAttributedString = NSAttributedString(string: placeholder, attributes: [
            .font: font, .foregroundColor: Tokens.Color.textTertiary,
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    /// `centeredY` depends on backing scale; re-place on scale change (as `Label` does).
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        superview?.needsLayout = true
    }
}

/// Draws and edits the text a little in from the sides, and centered in its height if the field asks, so a selection
/// that runs to the edge, or the first letter of a long address, isn't cut off.
private final class PaddedTextFieldCell: NSTextFieldCell {
    private func textRect(in rect: NSRect) -> NSRect {
        let field = controlView as? PlainTextField
        var r = rect.insetBy(dx: field?.textInset ?? 0, dy: 0)
        guard field?.centersText == true else { return r }
        let height = ceil(cellSize(forBounds: r).height)
        if height < r.height { r.origin.y += floor((r.height - height) / 2); r.size.height = height }
        return r
    }

    override func drawingRect(forBounds rect: NSRect) -> NSRect { super.drawingRect(forBounds: textRect(in: rect)) }

    override func edit(withFrame rect: NSRect, in controlView: NSView, editor: NSText, delegate: Any?, event: NSEvent?) {
        super.edit(withFrame: textRect(in: rect), in: controlView, editor: editor, delegate: delegate, event: event)
    }

    override func select(withFrame rect: NSRect, in controlView: NSView, editor: NSText, delegate: Any?, start: Int, length: Int) {
        super.select(withFrame: textRect(in: rect), in: controlView, editor: editor, delegate: delegate, start: start, length: length)
    }

    /// The field's own editor when it has one (`PlainTextField.glowingEditor`), the window's otherwise.
    override func fieldEditor(for controlView: NSView) -> NSTextView? {
        (controlView as? PlainTextField)?.glowingEditor ?? super.fieldEditor(for: controlView)
    }
}

/// The editor of a field that fixes the keyboard layout as you type (`PlainTextField.fixesLayoutAsYouType`), its own
/// rather than the window's: a word put right comes in lit (`GlowingTextLayout`), whether the layout fix put it right
/// (`FieldLayoutTyping`) or the Mac's autocorrection, which gives way to the layout fix on a word that's the layout's.
/// TextKit 1, which the light is drawn in; otherwise set up as the window's own editor is.
final class GlowingFieldEditor: NSTextView {
    /// The field's fixing as you type.
    weak var layoutTyping: FieldLayoutTyping?

    var glow: GlowingTextLayout? { layoutManager as? GlowingTextLayout }

    static func make() -> GlowingFieldEditor {
        let editor = GlowingFieldEditor(usingTextLayoutManager: false)
        let layout = GlowingTextLayout()
        editor.textContainer?.replaceLayoutManager(layout)
        editor.textStorage?.delegate = layout
        layout.isOn = true
        editor.isFieldEditor = true
        editor.isRichText = false
        editor.importsGraphics = false
        editor.allowsUndo = true
        editor.drawsBackground = false
        editor.writingToolsBehavior = .limited
        // As the window's own editor is: one line, scrolled sideways by the field, as long as its text.
        editor.isHorizontallyResizable = true
        editor.isVerticallyResizable = true
        editor.maxSize = NSSize(width: 40000, height: 40000)
        editor.textContainerInset = .zero
        if let container = editor.textContainer {
            container.widthTracksTextView = false
            container.heightTracksTextView = false
            container.size = NSSize(width: 40000, height: 10_000_000)
            container.lineFragmentPadding = 2
        }
        return editor
    }

    /// What's typed goes in here, and a correction waiting for the word to end (the Mac's autocorrection) is made as
    /// the space after it goes in: it comes in lit. A space ending a word the layout fix is about to fix holds the
    /// Mac's correction back (`FieldLayoutTyping.inserting`).
    override func insertText(_ string: Any, replacementRange: NSRange) {
        let text = (string as? NSAttributedString)?.string ?? string as? String
        glow?.typing = text
        defer { glow?.typing = nil }
        guard let layoutTyping else { return super.insertText(string, replacementRange: replacementRange) }
        layoutTyping.inserting(text, in: self) { super.insertText(string, replacementRange: replacementRange) }
    }

    /// Spelling put right and text replaced can come through here too, after typing: what they put in comes in lit.
    /// Only their own words: the command bar fills in a completion as the text changes, which isn't one.
    override func handleTextCheckingResults(_ results: [NSTextCheckingResult], forRange range: NSRange, types checkingTypes: NSTextCheckingTypes,
                                            options: [NSSpellChecker.OptionKey: Any] = [:], orthography: NSOrthography, wordCount: Int) {
        let kept = layoutTyping?.corrections(results, in: self) ?? results
        let before = string as NSString
        super.handleTextCheckingResults(kept, forRange: range, types: checkingTypes, options: options, orthography: orthography, wordCount: wordCount)
        // Typing's own corrections are lit as they're made (`GlowingTextLayout.typing`).
        guard glow?.typing == nil, string != before as String else { return }
        let now = string as NSString
        var shift = 0
        for result in kept.sorted(by: { $0.range.location < $1.range.location })
        where [.correction, .replacement].contains(result.resultType) {
            guard let replacement = result.replacementString, NSMaxRange(result.range) <= before.length,
                  before.substring(with: result.range) != replacement else { continue }
            let put = NSRange(location: result.range.location + shift, length: (replacement as NSString).length)
            guard NSMaxRange(put) <= now.length, now.substring(with: put) == replacement else { continue }
            FieldLayoutTyping.light(put, in: self)
            shift += put.length - result.range.length
        }
    }
}

/// A window the find bar can search: a browser window or Kavoom Mini (#246).
protocol FindBarHost: AnyObject {
    var window: NSWindow? { get }
    /// The searched page's frame; the bar sits at its top right.
    var focusedPaneFrame: NSRect { get }
    /// Height of a split pane header above the page; the bar sits below it.
    var findBarHeaderHeight: CGFloat { get }
    /// View the bar is added to.
    var findBarOverlay: NSView { get }
    /// Something over the page (command bar, peek) gets Esc first.
    var findBarIsCovered: Bool { get }
    var findableWebView: WKWebView? { get }
    /// Kavoom's PDF viewer, which searches the PDF itself.
    var findablePDF: PDFViewerView? { get }
}

extension BrowserWindowController: FindBarHost {
    var findBarHeaderHeight: CGFloat { root.card.showsHeader ? PaneHeaderView.height(matchingBar: root.showsTopBar) : 0 }
    var findBarOverlay: NSView { root.overlay }
    var findBarIsCovered: Bool { commandBar.isVisible || peek.isVisible }
    var findablePDF: PDFViewerView? { selectedTab?.pdfViewer }
}

/// Find in page: a floating capsule at the top right of the page card holding a magnifying glass, the field, the count,
/// and round buttons whose circles run with the capsule's end.
final class FindBarController: NSObject, NSTextFieldDelegate {
    private weak var window: (any FindBarHost)?
    private let panel = FloatingPanelView()
    private let glass = NSImageView(image: Tokens.Symbol.image("magnifyingglass", size: Tokens.TypeSize.body))
    private let field = PlainTextField(font: Tokens.Font.body(), placeholder: String(localized: "Find on page", comment: "Placeholder of the find bar's field."))
    private let countLabel = Label("", font: Tokens.Font.small(), color: Tokens.Color.textSecondary)
    private let previousButton = IconButton(symbol: "chevron.up", toolTip: String(localized: "Previous", comment: "Tooltip of the find bar's button that goes to the previous match."))
    private let nextButton = IconButton(symbol: "chevron.down", toolTip: String(localized: "Next", comment: "Tooltip of the find bar's button that goes to the next match."))
    private let doneButton = IconButton(symbol: "xmark", toolTip: String(localized: "Done", comment: "Tooltip of the find bar's close button."))
    private(set) var isVisible = false
    private var query = ""
    var hasQuery: Bool { !query.isEmpty }
    /// What was typed before the field's text was fixed to another keyboard layout's reading of it: it found nothing
    /// on the page, and the reading did ("ghbdtn" typed with English on, "привет" on a Russian page). Nil once you
    /// type on, or take the fix back.
    private(set) var layoutFixedFrom: String?
    /// The fixing (`FieldLayoutTyping`): its layouts, its switching of the Mac's layout and the words you took a fix
    /// back on, the field's own, so a space typed in it and Find's fix are taken back alike.
    var layoutTyping: FieldLayoutTyping { field.layoutTyping }

    init(window: any FindBarHost) {
        self.window = window
        super.init()
        field.delegate = self
        field.fixesLayoutAsYouType = true
        panel.radius = Tokens.Metric.findBarHeight / 2
        // It drops down from the top of the page it searches, as the notices do, and goes back up the same way as it
        // leaves, however fast you press ⌘F.
        panel.slidesFromTop = true
        glass.contentTintColor = Tokens.Color.textTertiary
        glass.imageScaling = .scaleNone
        panel.addSubview(glass)
        panel.addSubview(field)
        panel.addSubview(countLabel)
        panel.addSubview(previousButton)
        panel.addSubview(nextButton)
        panel.addSubview(doneButton)
        previousButton.onClick = { [weak self] _ in self?.next(backwards: true) }
        nextButton.onClick = { [weak self] _ in self?.next(backwards: false) }
        doneButton.onClick = { [weak self] _ in self?.hide() }
        panel.onLayout = { [weak self] in self?.layoutPanel() }
        ticks.onPick = { [weak self] index in self?.search(backwards: false, toMatch: index) }
        NotificationCenter.default.addObserver(self, selector: #selector(keyChanged(_:)), name: NSWindow.didBecomeKeyNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(keyChanged(_:)), name: NSWindow.didResignKeyNotification, object: nil)
    }

    /// Stop updating match marks while another window is key: busy pages change constantly.
    @objc private func keyChanged(_ note: Notification) {
        guard let changed = note.object as? NSWindow, changed === window?.window, isVisible, let searched, searchedPDF == nil,
              FindMarks.isAvailable else { return }
        FindMarks.pause(!changed.isKeyWindow, in: searched)
    }

    /// Match ticks along the page's right edge (`FindMarks`).
    private let ticks = FindMarksView()

    /// The page the last search ran in, so its highlight goes when you move to the other pane.
    private weak var searched: WKWebView?
    /// The PDF the last search ran in, for the same reason.
    private weak var searchedPDF: PDFViewerView?
    /// A PDF is searched a moment after you stop typing: a long one takes a while, and each letter shouldn't wait.
    private var pdfSearch: DispatchWorkItem?

    /// Over the page it searches: in split view, the pane you're working in.
    private var frame: NSRect {
        guard let window else { return .zero }
        let card = window.focusedPaneFrame
        let height = Tokens.Metric.findBarHeight
        let width = Tokens.Metric.findBarWidth
        // Below a split pane's header, as far into the page as without one, clear of the header's buttons.
        let header = window.findBarHeaderHeight
        return NSRect(x: card.maxX - width - Tokens.Space.x3, y: card.minY + header + Tokens.Space.x3, width: width, height: height)
    }

    private func layoutPanel() {
        let b = panel.bounds
        let button = Tokens.Metric.findBarButton
        // As far in from the end as from the top and bottom, so Done's circle runs with the capsule's.
        let inset = (b.height - button) / 2
        doneButton.frame = NSRect(x: b.width - inset - button, y: inset, width: button, height: button)
        nextButton.frame = NSRect(x: doneButton.frame.minX - button, y: inset, width: button, height: button)
        previousButton.frame = NSRect(x: nextButton.frame.minX - button, y: inset, width: button, height: button)
        [previousButton, nextButton, doneButton].forEach { $0.radius = button / 2 }
        let countWidth = countLabel.textWidth
        let countHeight = countLabel.lineHeight
        countLabel.frame = NSRect(x: previousButton.frame.minX - Tokens.Space.x1 - countWidth, y: countLabel.centeredY(in: b.height), width: countWidth, height: countHeight)
        let side = Tokens.Metric.favicon
        glass.frame = NSRect(x: Tokens.Space.x3 + 2, y: (b.height - side) / 2, width: side, height: side)
        let fieldHeight = ceil(field.intrinsicContentSize.height)
        let x = glass.frame.maxX + Tokens.Space.x1 + 2
        field.frame = NSRect(x: x, y: field.centeredY(in: b.height), width: max(0, countLabel.frame.minX - x - Tokens.Space.x2), height: fieldHeight)
    }

    /// ⌘F: opens the bar, or puts you back in it; pressed again while you're typing in it, closes it.
    func toggle() {
        if isVisible, field.currentEditor() != nil { hide() } else { show() }
    }

    /// `animated` off: it comes back with the tab it belongs to, as part of that page, not as something new.
    func show(query newQuery: String? = nil, focus: Bool = true, animated: Bool = true) {
        guard let window else { return }
        if let newQuery { query = newQuery; field.stringValue = newQuery; layoutFixedFrom = nil }
        // With their shortcuts, as the sidebar's buttons say theirs; read each time, since shortcuts can be changed.
        previousButton.toolTip = Shortcuts.tooltip(String(localized: "Previous", comment: "Tooltip of the find bar's button that goes to the previous match."),
                                                   for: #selector(BrowserWindowController.findPreviousMatch(_:)))
        nextButton.toolTip = Shortcuts.tooltip(String(localized: "Next", comment: "Tooltip of the find bar's button that goes to the next match."),
                                               for: #selector(BrowserWindowController.findNextMatch(_:)))
        if !isVisible {
            isVisible = true
            panel.frame = frame
            window.findBarOverlay.addSubview(panel)
            panel.present(arrival: animated ? .pop : .instant)
            watchEscape()
        } else {
            panel.frame = frame
        }
        if focus {
            window.window?.makeFirstResponder(field)
            field.currentEditor()?.selectAll(nil)
        }
        if !query.isEmpty { search(backwards: false, fromStart: !focus) }
    }

    /// Esc closes the bar from the page too, not only from its field, so you never need the mouse for it.
    private var escapeMonitor: Any?
    private func watchEscape() {
        guard escapeMonitor == nil else { return }
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.keyCode == 53, self.isVisible, event.window === self.window?.window,
                  event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty,
                  // Something else in front (the address bar, peek) takes its own Esc first.
                  self.window?.findBarIsCovered != true else { return event }
            self.hide()
            return nil
        }
    }

    /// What you were finding in each tab: switching away puts the bar away, and coming back brings it back.
    private let remembered = NSMapTable<WKWebView, NSString>.weakToStrongObjects()

    /// Keeps the bar at the top of the page as the page moves: at once with layout, or riding a slide of the pages (the
    /// chat docking beside them) on its duration and curve, as the toasts do, instead of jumping when they land.
    func reposition(slide: TimeInterval? = nil, timing: CAMediaTimingFunction = Tokens.Motion.drawer) {
        guard isVisible else { return }
        let old = panel.frame
        panel.frame = frame
        let dx = old.minX - panel.frame.minX, dy = old.minY - panel.frame.minY
        guard let slide, abs(dx) > 0.5 || abs(dy) > 0.5, !Tokens.Motion.reduceMotion, let layer = panel.layer else { return }
        // Added to whatever the layer's own transform is (the interface size can scale it), never in its place.
        let move = CABasicAnimation(keyPath: "transform")
        move.fromValue = NSValue(caTransform3D: CATransform3DMakeTranslation(dx, dy, 0))
        move.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        move.isAdditive = true
        move.duration = slide
        move.timingFunction = timing
        move.fillMode = .backwards
        layer.add(move, forKey: "follow")
    }

    /// Another page came to the front. The other pane of a split: the bar moves over it and searches there. Another
    /// tab: the bar goes with the tab it was opened in, and comes back when you return to a tab you were finding in.
    func pageChanged() {
        let current = window?.findableWebView
        guard isVisible else {
            if let current, let saved = remembered.object(forKey: current) as String? { show(query: saved, focus: false, animated: false) }
            return
        }
        guard current !== searched else { return }
        // Still on screen (the other half of a split): follow over to the pane you're in. Otherwise it was another tab.
        let stillShown = searched.map { $0.window != nil && !$0.isHiddenOrHasHiddenAncestor } ?? false
        if !stillShown {
            if let searched, !query.isEmpty { remembered.setObject(query as NSString, forKey: searched) }
            hide(keepingMemory: true, focusPage: false, animated: false)
            if let current, let saved = remembered.object(forKey: current) as String? { show(query: saved, focus: false, animated: false) }
            return
        }
        clearHighlights()
        let target = frame
        Tokens.Motion.animate(Tokens.Motion.snappy, moves: true) { [panel] in panel.animator().frame = target }
        if query.isEmpty { countLabel.stringValue = ""; layoutPanel() } else { search(backwards: false, fromStart: true) }
    }

    func hide() { hide(keepingMemory: false, focusPage: true) }

    private func hide(keepingMemory: Bool, focusPage: Bool, animated: Bool = true) {
        guard isVisible else { return }
        isVisible = false
        if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
        escapeMonitor = nil
        // Closed on purpose: that tab's search is done.
        if !keepingMemory, let webView = searched ?? window?.findableWebView { remembered.removeObject(forKey: webView) }
        panel.dismiss(instantly: !animated)
        clearHighlights()
        if focusPage, let webView = window?.findableWebView { window?.window?.makeFirstResponder(webView) }
    }

    func next(backwards: Bool) {
        if !isVisible { show() }
        search(backwards: backwards)
    }

    func controlTextDidChange(_ obj: Notification) {
        query = field.stringValue
        layoutFixedFrom = nil
        if query.isEmpty { countLabel.stringValue = ""; clearHighlights(); layoutPanel(); return }
        search(backwards: false, fromStart: true)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            let shift = NSApp.currentEvent?.modifierFlags.contains(.shift) ?? false
            search(backwards: shift)
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            hide()
            return true
        // Delete right after a word was fixed as you typed puts it back as typed.
        case #selector(NSResponder.deleteBackward(_:)):
            return field.layoutTyping.deleteBackward(in: textView)
        default:
            return false
        }
    }

    /// `toMatch`: the match of a clicked tick.
    private func search(backwards: Bool, fromStart: Bool = false, toMatch: Int? = nil) {
        // A PDF is searched in its own viewer, which knows its pages and counts the matches itself.
        if let pdf = window?.findablePDF {
            searched = window?.findableWebView
            searchedPDF = pdf
            pdfSearch?.cancel()
            let query = query
            let work = DispatchWorkItem { [weak self, weak pdf] in
                // The helper has the PDF's text: the count comes once it's answered, unless you've typed on since.
                Task { @MainActor [weak self, weak pdf] in
                    guard let pdf, let found = await pdf.find(query, backwards: backwards, fromStart: fromStart),
                          let self, self.query == query, self.searchedPDF === pdf else { return }
                    self.showCount(query.isEmpty ? "" : found.count == 0 ? Self.noMatches
                        : found.count == 1 ? Self.matches(found.count) : Self.place(found.place, of: found.count))
                    self.countLabel.textColor = found.count > 0 ? Tokens.Color.textSecondary : Tokens.Color.textTertiary
                    self.layoutPanel()
                }
            }
            pdfSearch = work
            // Typing waits; Return and the arrows move at once.
            if fromStart { DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work) } else { work.perform() }
            return
        }
        guard let webView = window?.findableWebView, !query.isEmpty else { return }
        watch(webView)
        if fromStart { webView.runOwnScript("window.getSelection().removeAllRanges()") }
        // WebKit's own find, which counts the same matches it goes through (`PageFind`).
        guard PageFind.isAvailable else {
            let config = WKFindConfiguration()
            config.backwards = backwards
            config.caseSensitive = false
            config.wraps = true
            webView.find(query, configuration: config) { [weak self] result in
                self?.show(result.matchFound ? nil : PageFind.Result(count: 0))
            }
            return
        }
        let asked = query
        // Kavoom marks every match and the current one in a stronger color instead of WebKit's highlight.
        let marks = FindMarks.isAvailable
        Task { @MainActor [weak self, weak webView] in
            guard let webView else { return }
            if marks, let toMatch {
                await FindMarks.moveCaret(toMatch: toMatch, in: webView)
            } else if marks, !fromStart {
                await FindMarks.prepare(in: webView)
            }
            guard let result = await PageFind.find(asked, in: webView, backwards: backwards, showsIndicator: !marks) else { return }
            // Typed on since: the newer search says it.
            guard let self, self.query == asked, self.searched === webView else { return }
            // Nothing for what's typed: maybe it was typed in the wrong layout, and the page has what was meant. Then
            // that's what the field says, and what's searched (`fixLayout`).
            if result.count == 0, let other = await self.otherLayoutReading(of: asked, in: webView),
               self.query == asked, self.searched === webView, self.fixLayout(from: asked, to: other) { return }
            self.show(result)
            guard marks else { return }
            // WebKit's yellow highlight would cover the current match color.
            if webView.responds(to: Self.hideFindUI) { webView.perform(Self.hideFindUI) }
            await self.refreshMarks(in: webView, found: result.count)
        }
    }

    /// Marks all matches and adds edge ticks. `found`: WebKit's count; zero means nothing is marked.
    private func refreshMarks(in webView: WKWebView, found: Int) async {
        guard found > 0 else { clearMarks(in: webView); return }
        let asked = query
        // Refresh requested while another window is key (a page finished loading): wait until it's key again.
        let away = window?.window?.isKeyWindow == false
        guard let snapshot = await FindMarks.mark(asked, in: webView, paused: away), isVisible, query == asked, searched === webView else { return }
        ticks.attach(to: webView)
        ticks.snapshot = snapshot
        // WebKit counts from its last found match, so after a tick or page click its index can be wrong. When both
        // counts agree, use the marks' index.
        if let current = snapshot.current, snapshot.count == found, found <= PageFind.maxCount, current != place {
            show(PageFind.Result(count: found, index: current))
        }
        FindMarks.listen(to: webView) { [weak self, weak webView] snapshot in
            guard let self, let webView, self.isVisible, self.searched === webView, self.query == asked else { return }
            self.ticks.snapshot = snapshot
            // The page changed: recount.
            self.recount(in: webView, marking: false)
        }
    }

    private func clearMarks(in webView: WKWebView?) {
        if let webView { FindMarks.clear(in: webView) }
        ticks.snapshot = .empty
        ticks.removeFromSuperview()
    }

    /// The match you're on, from 0, so a recount can keep saying where you are.
    private var place: Int?

    /// The page being searched: once it finishes loading something new, its count is read again, so it never
    /// says what an earlier page had.
    private func watch(_ webView: WKWebView) {
        guard searched !== webView || loadingWatch == nil else { return }
        searched = webView
        place = nil
        loadingWatch = webView.observe(\.isLoading, options: [.new]) { [weak self] webView, change in
            MainActor.assumeIsolated {
                // Navigating away: clear the old page's ticks.
                if change.newValue == true { self?.ticks.snapshot = .empty } else { self?.recount(in: webView) }
            }
        }
    }
    private var loadingWatch: NSKeyValueObservation?

    /// `marking`: re-mark the matches too, as after a load.
    private func recount(in webView: WKWebView, marking: Bool = true) {
        guard isVisible, searched === webView, !query.isEmpty, PageFind.isAvailable else { return }
        let asked = query
        Task { @MainActor [weak self, weak webView] in
            guard let webView, let count = await PageFind.count(asked, in: webView) else { return }
            guard let self, self.query == asked, self.searched === webView else { return }
            let place = self.place.flatMap { $0 < count ? $0 : nil }
            self.show(PageFind.Result(count: count, index: place))
            if marking, FindMarks.isAvailable { await self.refreshMarks(in: webView, found: count) }
        }
    }

    /// The count for what was found: "3 of 12", "1 match", "No matches". Nil: found, how many unknown.
    private func show(_ result: PageFind.Result?) {
        place = result?.index
        let text: String
        switch result {
        case nil: text = ""
        case let result? where result.count == 0: text = Self.noMatches
        case let result? where result.isOverMax: text = Self.moreThanMax
        case let result? where result.count == 1: text = Self.matches(1)
        case let result?: text = result.index.map { Self.place($0 + 1, of: result.count) } ?? Self.matches(result.count)
        }
        showCount(text)
        countLabel.textColor = result?.count == 0 ? Tokens.Color.textTertiary : Tokens.Color.textSecondary
        layoutPanel()
    }

    /// Past what's counted: "More than 1,000 matches".
    private static var moreThanMax: String {
        String(localized: "More than \(PageFind.maxCount) matches", comment: "Find bar count when the page has more matches than are counted. The number is 1,000.")
    }

    private static var noMatches: String { String(localized: "No matches", comment: "Find bar count when the page has nothing that matches.") }

    /// "12 matches", or "1 match".
    private static func matches(_ count: Int) -> String { String(localized: "\(count) matches", comment: "Find bar count: how many matches the page has.") }

    /// "3 of 12": the match you're on, and how many there are.
    private static func place(_ place: Int, of count: Int) -> String {
        String(localized: "\(place) of \(count)", comment: "Find bar count: the match you're on, and how many there are, like 3 of 12.")
    }

    /// What's typed, read in another layout, that the page has: the first reading with a match. Not while fixing as
    /// you type is off, not for what you took a fix back on, and only on pages WebKit can count matches on.
    private func otherLayoutReading(of typed: String, in webView: WKWebView) async -> String? {
        guard layoutTyping.isOn(), PageFind.isAvailable, !layoutTyping.exceptions.contains(typed.lowercased()) else { return nil }
        for guess in LayoutFix.guesses(for: typed, partial: true, layouts: layoutTyping.layouts()).prefix(2) {
            if let count = await PageFind.count(guess.text, in: webView), count > 0 { return guess.text }
            guard query == typed else { return nil }
        }
        return nil
    }

    /// The field's text fixed to `fixed`, the reading the page has, in place of what was typed, and the Mac's layout
    /// switched to it, as typing a space after a word does (`FieldLayoutTyping`): the edit searches it. Delete or ⌘Z
    /// right after puts what was typed back and searches that, and it isn't fixed again. Shown again with the bar,
    /// not being typed in, only the search changes: there's nothing to take back with.
    private func fixLayout(from typed: String, to reading: String) -> Bool {
        guard let conversion = LayoutFix.conversion(of: typed, to: reading, layouts: layoutTyping.layouts()) else { return false }
        // The spaces around what was typed stay where they were.
        let fixed = String(typed.prefix { $0.isWhitespace }) + reading + String(typed.reversed().prefix { $0.isWhitespace }.reversed())
        if let editor = field.currentEditor() as? NSTextView {
            let length = (typed as NSString).length
            guard editor.string == typed, !editor.hasMarkedText() else { return false }
            // Selected whole as the bar opened: typing on would have replaced it, so the fix goes in its place too.
            if editor.selectedRange() == NSRange(location: 0, length: length) { editor.setSelectedRange(NSRange(location: length, length: 0)) }
            guard layoutTyping.fix(typed, to: fixed, with: conversion, in: editor) else { return false }
        } else {
            field.stringValue = fixed
            query = fixed
            search(backwards: false, fromStart: true)
        }
        layoutFixedFrom = typed
        Announcement.post(fixed)
        return true
    }

    /// Shows the match count, and has VoiceOver say it when it changes.
    private func showCount(_ text: String) {
        if text != countLabel.stringValue { Announcement.post(text) }
        countLabel.stringValue = text
    }

    private func clearHighlights() {
        pdfSearch?.cancel()
        (searchedPDF ?? window?.findablePDF)?.clearFind()
        searchedPDF = nil
        let webView = searched ?? window?.findableWebView
        clearMarks(in: webView)
        if let webView {
            webView.runOwnScript("window.getSelection().removeAllRanges()")
            // WebKit draws its own highlight over the match, apart from the selection; it stays until told to go.
            if webView.responds(to: Self.hideFindUI) { webView.perform(Self.hideFindUI) }
        }
        searched = nil
    }

    private static let hideFindUI = NSSelectorFromString("_hideFindUI")

    #if DEBUG
    /// Writes the bar, ticks and page script state as JSON to `path` (`findstate`).
    func debugState(to path: String) {
        let webView = searched ?? window?.findableWebView
        var state: [String: Any] = [
            "visible": isVisible, "query": query, "count": countLabel.stringValue, "marksAvailable": FindMarks.isAvailable,
            "field": field.stringValue, "layoutFixedFrom": layoutFixedFrom ?? "",
            "ticks": ticks.snapshot.marks.count, "current": ticks.snapshot.current ?? -1, "dark": ticks.snapshot.dark,
            "ticksShown": ticks.superview != nil && !ticks.isHidden,
            "ticksFrame": ticks.superview == nil ? "" : NSStringFromRect(ticks.convert(ticks.bounds, to: nil)),
            "webViewFrame": webView.map { NSStringFromRect($0.convert($0.bounds, to: nil)) } ?? "",
        ]
        Task { @MainActor in
            if let webView, let page = try? await webView.runOwnScript("return globalThis.__mnFind ? globalThis.__mnFind.state() : null", asFunction: true) {
                state["page"] = page
            }
            if let data = try? JSONSerialization.data(withJSONObject: state, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: URL(fileURLWithPath: path))
            }
        }
    }

    /// Same as clicking a tick (`findtick`).
    func debugPickTick(_ index: Int) { search(backwards: false, toMatch: index) }

    /// Types `text` into the field one character at a time, as keys do, each letter its own search (`findtype`):
    /// into its editor while it's being typed in, so Undo and Delete see it as typing.
    func debugType(_ text: String) {
        if !isVisible { show(query: "") }
        for character in text {
            if let editor = field.currentEditor() as? NSTextView {
                editor.insertText(String(character), replacementRange: editor.selectedRange())
            } else {
                field.stringValue += String(character)
                controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
            }
        }
    }

    /// Delete in the field, as the key does (`finddelete`).
    func debugDelete() { (field.currentEditor() as? NSTextView)?.doCommand(by: #selector(NSResponder.deleteBackward(_:))) }

    /// What the bar says now: what's in the field, the count, and what was typed before the field was fixed to
    /// another layout.
    var debugShown: (query: String, count: String, fixedFrom: String?) { (query, countLabel.stringValue, layoutFixedFrom) }
    #endif
}

/// Glass that is only a backdrop: a press on the panel goes to its rows or its surface, never to the glass.
@available(macOS 26.0, *)
private final class BackdropGlass: NSGlassEffectView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// A space's Clear glass (panels, the slid-out sidebar): Liquid Glass with the space's color over it only as thick as
/// See-through leaves it, and never so thin that the page under it fights the words.
enum ClearGlass {
    /// The least of the space's color over clear glass, all the way see-through, wherever the words allow it.
    nonisolated(unsafe) static var least: CGFloat = 0.12
    /// The least over a floating panel's glass (menus, toasts, Site Controls, the space editor): darker than the
    /// sidebar's least, so what a panel says reads over a busy page even with the space all the way see-through.
    nonisolated(unsafe) static var panelLeast: CGFloat = 0.3

    /// How thick `color` lies over the glass `seeThrough` of the way: all of it when solid, and all the way as thin as
    /// `ink` still reads over `page` (`cover(of:over:ink:least:in:)`), evenly between, so the whole slider moves it
    /// on any page. Thinned first and then held where the words needed more (a square root down to a tenth), all of
    /// the change came in its first stretch and the rest did nothing.
    static func cover(of color: NSColor, over page: NSColor?, ink: NSColor, seeThrough: Double, least: CGFloat = least,
                      in appearance: NSAppearance) -> CGFloat {
        let thinnest = cover(of: color, over: page, ink: ink, least: least, in: appearance)
        return thinnest + (1 - thinnest) * (1 - CGFloat(min(max(seeThrough, 0), 1)))
    }
    /// What the words want against what's under them: a little over AA, as the glass itself lightens or darkens it.
    static let contrast = 5.0

    /// How thick `color` lies over `page` for `ink` to read on the two, at least `least`. With no page known, the one
    /// the ink reads worst on.
    static func cover(of color: NSColor, over page: NSColor?, ink: NSColor, least: CGFloat, in appearance: NSAppearance) -> CGFloat {
        var result = max(least, 0)
        appearance.performAsCurrentDrawingAppearance {
            guard let c = color.usingColorSpace(.sRGB), let i = ink.usingColorSpace(.sRGB) else { return }
            let known = page?.usingColorSpace(.sRGB).flatMap { $0.alphaComponent > 0.5 ? $0 : nil }
            let under = known ?? (Brand.relativeLuminance(i) > 0.5 ? NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1) : NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
            var a = result
            while a < 1 {
                let mixed = NSColor(srgbRed: under.redComponent + (c.redComponent - under.redComponent) * a,
                                    green: under.greenComponent + (c.greenComponent - under.greenComponent) * a,
                                    blue: under.blueComponent + (c.blueComponent - under.blueComponent) * a, alpha: 1)
                if Brand.contrast(i, mixed) >= contrast { break }
                a += 0.02
            }
            result = min(a, 1)
        }
        return result
    }

    /// What lies under a view in a browser window: its page's color, or the space's empty page. Nil elsewhere.
    @MainActor static func page(under view: NSView) -> NSColor? {
        guard let controller = view.window?.windowController as? BrowserWindowController else { return nil }
        let manager = controller.tabManager
        return manager.selectedTab?.pageColor ?? EmptyPage.ground(for: manager.currentSpace, isPrivate: manager.isPrivate)
    }
}

/// A floating surface (the design's top layer, see Design/DESIGN.md): an opaque surface leaning toward the window's
/// space (`Brand.Theme.panel`), a crisp hairline edge, one soft small shadow, `Tokens.Radius.panel` corners, and an
/// eased arrival out of what opened it. Panels that belong to the sidebar (`liftedFrom`) or are tinted (`surfaceTint`)
/// take that color instead.
class FloatingPanelView: NSView {
    private let surface = ColorView(color: Tokens.Color.panelBackground)
    /// The Mac's own popover material under the surface: a panel reads as part of macOS, softly showing what's
    /// behind it, with the space's color washed thinly over it.
    private let material: NSVisualEffectView = {
        let view = NSVisualEffectView()
        view.material = .popover
        view.blendingMode = .withinWindow
        view.state = .followsWindowActiveState
        view.wantsLayer = true
        view.layer?.cornerCurve = .continuous
        view.layer?.masksToBounds = true
        view.layer?.zPosition = -1
        return view
    }()
    /// Liquid Glass in place of the popover material (`SpaceInfo.glassPanels`): the space's panel color tints it, thick enough that text reads over any page. Made on first use.
    private var glass: NSView?
    /// How much of the space's panel color tints the glass, and how thick a wash of it lies over the glass (none:
    /// the glass alone).
    nonisolated(unsafe) static var glassTint: CGFloat = 0.8
    nonisolated(unsafe) static var glassWash: CGFloat = 0

    /// How see-through a plain panel is: its space's See-through. A lifted or tinted one keeps its color, and Reduce
    /// Transparency or Increase Contrast keeps them all solid.
    private var seeThrough: Double {
        guard liftedFrom == nil, surfaceTint == nil, !Tokens.Contrast.isOpaque else { return 0 }
        return min(max(Brand.Theme.for(self).seeThrough, 0), 1)
    }

    /// Plain panels on macOS 26 take Liquid Glass where their space is see-through (or everywhere, with
    /// `SpaceInfo.glassPanels`); an arrowed one keeps its shape (glass takes no mask).
    private var usesGlass: Bool {
        guard #available(macOS 26.0, *), arrowX == nil, liftedFrom == nil, surfaceTint == nil, !Tokens.Contrast.isOpaque else { return false }
        return prefersGlass || SpaceInfo.glassPanels || (seeThrough > 0.005 && Brand.Theme.for(self).clearGlass)
    }

    /// The space is see-through, on Liquid Glass, and the panel has no glass of its own: the space's color over the
    /// glass only as thick as the page under it needs (`ClearGlass`).
    private var isClearChoice: Bool {
        !prefersGlass && ownGlassTint == nil && seeThrough > 0.005 && Brand.Theme.for(self).clearGlass
    }

    /// The color the panel's glass or frosting is washed with: its space's panel color, in the space's Tint where the
    /// page shows through it (`GlassTint`).
    private var washColor: NSColor {
        let theme = Brand.Theme.for(self)
        let color = panelColor ?? theme.panel
        guard seeThrough > 0.005, !prefersGlass, ownGlassTint == nil else { return color }
        return GlassTint.tinted(color, by: theme.glassTint, hue: theme.surfaceHue)
    }

    /// Liquid Glass whatever the space's See-through (toasts).
    var prefersGlass: Bool { false }
    /// The clear kind of glass, which shows what's behind it, in place of the regular kind.
    var prefersClearGlass: Bool { false }
    /// A tint of the panel's own for the glass, alpha included, in place of the space's panel color.
    var ownGlassTint: NSColor? { nil }
    /// What reads on the panel, for how thick its color lies over Clear glass under it (`ClearGlass`): its words.
    var glassInk: NSColor { Tokens.Color.textPrimary }

    /// Draws the panel again after something a subclass draws it from changed (its own glass tint, say).
    func redrawLook() { refreshColors() }
    var glassTintAmount: CGFloat { Self.glassTint }
    var glassWashAmount: CGFloat { Self.glassWash }

    /// How thick the space's panel color lies over the glass or the material: thinning with See-through, never so
    /// thin that text fights the page.
    private func cover(solid: CGFloat) -> CGFloat {
        solid - (solid - Self.leastCover) * CGFloat(seeThrough)
    }
    nonisolated(unsafe) static var leastCover: CGFloat = 0.6
    /// How thick a solid space's panel color lies over the popover material.
    static let solidWash: CGFloat = 0.88

    /// Corners no rounder than half its height: past that, continuous corners pinch into a point.
    private var shapeRadius: CGFloat { max(0, min(radius, bounds.height / 2, bounds.width / 2)) }

    private func refreshGlass() {
        guard #available(macOS 26.0, *) else { return }
        guard usesGlass else { glass?.isHidden = true; return }
        let view = glass as? NSGlassEffectView ?? {
            let made = BackdropGlass()
            made.style = .regular
            made.wantsLayer = true
            made.layer?.zPosition = -1
            // Straight into the surface, under everything: added through the panel, it would land wherever a
            // subclass files new views (Site Controls' first page), and hide with it.
            surface.addSubview(made, positioned: .below, relativeTo: nil)
            glass = made
            return made
        }()
        view.isHidden = false
        view.frame = stagedBounds
        view.cornerRadius = shapeRadius
        let clear = isClearChoice
        // The regular kind, which blurs what's behind it: over the clear kind the page showed through as itself, and
        // its words and pictures fought the panel's own. The space's color over it as thick as See-through leaves it,
        // never thinner than `ClearGlass.panelLeast`. The tour's card keeps the clear kind (`prefersClearGlass`).
        let style: NSGlassEffectView.Style = prefersClearGlass ? .clear : .regular
        if view.style != style { view.style = style }
        view.tintColor = ownGlassTint ?? (clear ? nil : washColor.withAlphaComponent(cover(solid: glassTintAmount)))
    }

    var onLayout: (() -> Void)?
    var radius: CGFloat = Tokens.Radius.panel { didSet { needsLayout = true } }
    /// In a window of its own with nothing else in it (Kavoom Mini's quick open), the material shows the desktop
    /// behind, as it shows the page behind in a browser window.
    var showsDesktop = false { didSet { material.blendingMode = showsDesktop ? .behindWindow : .withinWindow } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        surface.wantsLayer = true
        surface.layer?.cornerCurve = .continuous
        surface.layer?.masksToBounds = true
        surface.layer?.borderWidth = Tokens.Metric.hairline
        surface.layer?.zPosition = 1
        super.addSubview(material)
        addSubview(surface)
        refreshColors()
        themeToken = Brand.themeChanged.observe { [weak self] in self?.refreshColors() }
    }

    required init?(coder: NSCoder) { fatalError() }

    private var themeToken: SignalToken?

    /// Its window went to another space: the panel takes that space's colors, cross-faded into them when `animated`.
    func refreshTheme(animated: Bool = false) {
        if animated, window != nil {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = Tokens.Motion.large
            fade.timingFunction = Tokens.Motion.drawer
            surface.layer?.add(fade, forKey: "theme")
        }
        // Done with any color partway between two spaces.
        panelColor = nil
        refreshColors()
    }

    /// Partway between two spaces' panel colors (a swipe between them): used in place of the window's space's.
    var panelColor: NSColor? { didSet { if panelColor != oldValue { refreshColors() } } }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // Put away mid-resize: shown again, it's simply its size.
        if window == nil { endResize() }
        refreshColors()
    }

    nonisolated override var isFlipped: Bool { true }
    /// A panel is never a handle for the window (#216).
    override var mouseDownCanMoveWindow: Bool { false }

    /// Whether a view a press landed on is a panel's own surface rather than one of its controls: a gap, a label, a
    /// box of rows. Only the panel takes such a press; it never moves the window or reaches what's behind (#216).
    ///
    /// Walking up from the hit view, anything that handles a press itself ends the walk as not bare: a control, a text
    /// view, a field's own padding or bezel (the view around it that focuses it on a press), anything that takes first
    /// responder or has a mouseDown of its own. Words that are only words (a label) are surface.
    static func isBareSurface(_ hit: NSView?) -> Bool { bareSurfacePanel(hit) != nil }

    /// The panel whose bare surface was hit, or nil for a hit on its controls (`isBareSurface`).
    static func bareSurfacePanel(_ hit: NSView?) -> FloatingPanelView? {
        var view = hit
        while let current = view {
            if let panel = current as? FloatingPanelView { return panel }
            if handlesPress(current) { return nil }
            view = current.superview
        }
        return nil
    }

    /// Left presses on the panel's bare surface, which the window otherwise swallows (used to drag the command bar).
    var onBarePress: ((NSEvent) -> Void)?

    /// For panels that act as buttons (the new tab note): the window delivers surface press and release to it.
    var takesPress: Bool { false }

    private static func handlesPress(_ view: NSView) -> Bool {
        if let field = view as? NSTextField, isLabel(field) { return false }
        if view is NSControl || view is NSText || view is NSScroller || view is WKWebView { return true }
        if let scroll = view as? NSScrollView, scroll.documentView is NSText { return true }
        if !view.mouseDownCanMoveWindow || view.acceptsFirstResponder { return true }
        return overridesMouseDown(type(of: view))
    }

    /// Plain words: not typed in, not selected from, no bezel. Its mouseDown (NSControl's) only hands the press on.
    private static func isLabel(_ field: NSTextField) -> Bool {
        !field.isEditable && !field.isSelectable && !field.isBezeled
            && !(field is NSSearchField) && !(field is NSTokenField) && !(field is NSSecureTextField)
    }

    /// Whether a class answers a press itself rather than leaving it to NSView's, which only hands it on.
    private static func overridesMouseDown(_ cls: AnyClass) -> Bool {
        let selector = #selector(NSView.mouseDown(with:))
        return class_getMethodImplementation(cls, selector) != class_getMethodImplementation(NSView.self, selector)
    }

    /// Content goes in the surface so it is clipped to the rounded shape.
    override func addSubview(_ view: NSView) {
        if view === surface { super.addSubview(view) } else { surface.addSubview(view) }
    }

    /// An arrow on the top edge pointing up at what the panel is about, at this x; the panel's top `arrowHeight` is
    /// the arrow's.
    var arrowX: CGFloat? { didSet { needsLayout = true } }
    static let arrowHeight: CGFloat = 8
    private static let arrowWidth: CGFloat = 20
    /// The arrow's outline: the edge drawn along it, since a layer border can't follow it.
    private let outline = CAShapeLayer()

    /// The rounded body with the arrow on top, in the panel's own (flipped) coordinates.
    private func arrowPath(at x: CGFloat) -> CGPath {
        let h = Self.arrowHeight, half = Self.arrowWidth / 2, r = radius
        let body = NSRect(x: 0, y: h, width: bounds.width, height: bounds.height - h)
        let tipX = min(max(x, r + half), body.maxX - r - half)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: body.minX + r, y: body.minY))
        path.addLine(to: CGPoint(x: tipX - half, y: body.minY))
        path.addArc(tangent1End: CGPoint(x: tipX, y: 0), tangent2End: CGPoint(x: tipX + half, y: body.minY), radius: 3)
        path.addLine(to: CGPoint(x: tipX + half, y: body.minY))
        path.addArc(tangent1End: CGPoint(x: body.maxX, y: body.minY), tangent2End: CGPoint(x: body.maxX, y: body.maxY), radius: r)
        path.addArc(tangent1End: CGPoint(x: body.maxX, y: body.maxY), tangent2End: CGPoint(x: body.minX, y: body.maxY), radius: r)
        path.addArc(tangent1End: CGPoint(x: body.minX, y: body.maxY), tangent2End: CGPoint(x: body.minX, y: body.minY), radius: r)
        path.addArc(tangent1End: CGPoint(x: body.minX, y: body.minY), tangent2End: CGPoint(x: body.maxX, y: body.minY), radius: r)
        path.closeSubpath()
        return path
    }

    override func layout() {
        super.layout()
        // Sized again by something else mid-resize (the window got smaller, the bar was dragged): it's simply that size.
        if let resizing, resizing.target != bounds.size { endResize() }
        surface.frame = bounds
        material.frame = stagedBounds
        // What's in it first: whoever lays that out may give the panel its corners for this size (the command bar
        // does, rounder over a new tab), and they're drawn below in this same pass. After, the first opening kept
        // the corners it had before, and only the next one had the right ones.
        onLayout?()
        if (glass?.isHidden ?? true) == usesGlass { refreshColors() } else { refreshGlass() }
        // The glass follows the panel's size and corners as they change: made while the panel was still small (the new
        // tab page's field), it kept that little radius.
        if #available(macOS 26.0, *), let glass = glass as? NSGlassEffectView, !glass.isHidden {
            if glass.frame != stagedBounds { glass.frame = stagedBounds }
            if glass.cornerRadius != shapeRadius { glass.cornerRadius = shapeRadius }
        }
        if let arrowX {
            let path = arrowPath(at: arrowX)
            surface.layer?.cornerRadius = 0
            let mask = (surface.layer?.mask as? CAShapeLayer) ?? CAShapeLayer()
            mask.frame = surface.bounds
            mask.path = path
            surface.layer?.mask = mask
            // The material takes a mask image, not a layer mask.
            material.layer?.cornerRadius = 0
            material.maskImage = NSImage(size: bounds.size, flipped: true) { _ in
                guard let context = NSGraphicsContext.current?.cgContext else { return false }
                context.addPath(path)
                context.setFillColor(NSColor.black.cgColor)
                context.fillPath()
                return true
            }
            surface.layer?.borderWidth = 0
            Tokens.Motion.withoutAnimation {
                outline.frame = bounds
                outline.path = path
                outline.fillColor = nil
                outline.lineWidth = Tokens.Metric.hairline
                outline.zPosition = 2
                if outline.superlayer == nil { layer?.addSublayer(outline) }
            }
            layer?.shadowPath = path
        } else {
            let radius = shapeRadius
            surface.layer?.cornerRadius = radius
            material.layer?.cornerRadius = radius
            layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
        }
        matchCorners()
    }

    /// A button tucked into one of the panel's rounded corners follows that corner: its own radius is the panel's
    /// less the gap between them, so the two curves run side by side instead of a square-ish fill in a round shape.
    private func matchCorners() {
        for view in surface.subviews {
            guard view is IconButton || view is TextButton, !view.isHidden, let layer = view.layer else { continue }
            let f = view.frame
            let dx = min(f.minX, bounds.width - f.maxX), dy = min(f.minY, bounds.height - f.maxY)
            guard dx >= 0, dy >= 0, dx < radius, dy < radius else { continue }
            let fitted = min(max(radius - max(dx, dy), Tokens.Radius.control), min(f.width, f.height) / 2)
            if let button = view as? IconButton { button.radius = fitted } else { layer.cornerRadius = fitted }
            layer.cornerCurve = .continuous
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshColors()
    }

    /// A color mixed into the panel's surface, like the space's own, so the panel belongs to it. Nil is plain.
    var surfaceTint: NSColor? { didSet { refreshColors() } }
    /// How much of the tint goes in: more makes the panel read as part of what it's tinted from.
    var tintStrength: CGFloat? { didSet { refreshColors() } }
    /// Off for a panel that stands in for something in place (the address being edited): no shadow, no lift.
    var isElevated = true { didSet { refreshColors() } }
    /// The edge, if not the usual hairline (an edited field's soft accent outline).
    var edgeColor: NSColor? { didSet { refreshColors() } }
    /// Set for a panel that's part of the sidebar: the sidebar's color, which the panel takes lifted the way a
    /// selected tab is, so it reads as the sidebar's own and stands out clearly from it.
    var liftedFrom: NSColor? { didSet { refreshColors() } }
    /// What the panel sits over (the sidebar's tabs): faded back while it's open, so nothing peeks around it.
    var recedes: [NSView] = []

    private func refreshColors() {
        Tokens.Motion.withoutAnimation {
            let glassy = usesGlass
            material.isHidden = liftedFrom != nil || surfaceTint != nil || glassy
            refreshGlass()
            if let base = liftedFrom {
                effectiveAppearance.performAsCurrentDrawingAppearance {
                    let under = base.usingColorSpace(.sRGB) ?? base
                    let lift = Tokens.Color.selectedFill.usingColorSpace(.sRGB) ?? Tokens.Color.selectedFill
                    surface.color = under.blended(withFraction: lift.alphaComponent, of: lift.withAlphaComponent(1)) ?? under
                }
            } else if let tint = surfaceTint {
                effectiveAppearance.performAsCurrentDrawingAppearance {
                    let base = Tokens.Color.panelBackground.usingColorSpace(.sRGB) ?? Tokens.Color.panelBackground
                    let mixed = base.blended(withFraction: tintStrength ?? (effectiveAppearance.isDark ? 0.55 : 0.6), of: tint.usingColorSpace(.sRGB) ?? tint) ?? base
                    surface.color = mixed
                }
            } else {
                // The glass (or, in Low Power Mode and before macOS 26, the Mac's popover material) with the space's
                // panel color over it as thick as See-through leaves it and the words need on the page, never thinner
                // than `ClearGlass.panelLeast` (`ClearGlass`). A solid space's panels: that material
                // with the color nearly whole over it. Solid with Reduce Transparency or Increase Contrast.
                let color = washColor
                let seen = seeThrough > 0.005
                let bySpace = glassy ? isClearChoice : seen && !Tokens.Contrast.isOpaque
                let wash = bySpace
                    ? ClearGlass.cover(of: color, over: ClearGlass.page(under: self), ink: glassInk,
                                       seeThrough: seeThrough, least: ClearGlass.panelLeast, in: effectiveAppearance)
                    : glassy ? glassWashAmount : Tokens.Contrast.isOpaque ? 1 : Self.solidWash
                surface.color = color.withAlphaComponent(wash)
            }
            surface.layer?.borderColor = cgColor(edgeColor ?? Tokens.Color.panelEdge)
            // Glass draws its own edge.
            surface.layer?.borderWidth = arrowX != nil || (glassy && edgeColor == nil) ? 0 : edgeColor == nil ? Tokens.Metric.hairline : 1.5
            outline.strokeColor = cgColor(edgeColor ?? Tokens.Color.panelEdge)
            layer?.shadowColor = cgColor(Tokens.Color.panelShadow)
            layer?.shadowOpacity = isElevated ? 1 : 0
            layer?.shadowRadius = Tokens.Shadow.panelRadius / 2
            layer?.shadowOffset = Tokens.Shadow.panelOffset(flipped: isFlipped)
        }
    }

    /// How a panel arrives. Where it lives decides how it moves (`Tokens.Motion.present`), whether a key or the
    /// pointer asked for it:
    /// - opened from a button: it grows out of that button (`growsFrom`), from 96%, eased out in 180ms (`.pop`);
    ///   `.burst` starts a touch smaller, for a panel something just landed in (a download hitting its button);
    /// - attached to an edge (`attachedEdge`, the find bar): it slides those few points in from it;
    /// - living at the page's top edge (`slidesFromTop`): it comes down from above the window and leaves back up;
    /// - `.fade`: it fades where it is, standing in for what's under it (the address being edited);
    /// - `.instant`: it's simply there, for what you summon to type in or flick through many times an hour (the
    ///   command bar, the switchers), and for anything shown while ⌘T is handled.
    enum Arrival { case fade, instant, pop, burst }

    /// Where a panel grows from, in its own bounds from the top-left: (0, 0) its top-left corner, (0.5, 0) its top
    /// middle. Set it to the side nearest what opened it.
    var growsFrom = CGPoint(x: 0.5, y: 0)

    /// Grows out of `anchor` (superview coordinates, after its frame is set): from the top when opened below (a field's
    /// menu), from the bottom when opened above, starting at the anchor's edge.
    func grow(from anchor: NSRect) {
        guard frame.width > 0, frame.height > 0 else { return }
        let flipped = superview?.isFlipped ?? true
        let below = flipped ? anchor.midY <= frame.minY : anchor.midY >= frame.maxY
        let x = (anchor.minX + min(anchor.width, frame.width) / 2 - frame.minX) / frame.width
        growsFrom = CGPoint(x: min(max(x, 0), 1), y: below ? 0 : 1)
    }

    /// For a bar that hangs from an edge rather than a button (the find bar, from the page's top): it slides in from
    /// that edge and back toward it. `.minY` is the top as you look at it.
    var attachedEdge: NSRectEdge?

    private func recede(_ on: Bool) {
        for view in recedes {
            // Another panel still open over the same tabs keeps them back.
            let held = superview?.subviews.contains { other in
                guard let other = other as? FloatingPanelView, other !== self, !other.dismissing else { return false }
                return other.recedes.contains { $0 === view }
            } ?? false
            if !on && held { continue }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = (on ? Tokens.Motion.enter : Tokens.Motion.exit) * Tokens.Motion.debugSlowdown
                context.timingFunction = Tokens.Motion.easeOut
                view.animator().alphaValue = on ? Tokens.Opacity.receded : 1
            }
        }
    }

    override func viewWillMove(toSuperview newSuperview: NSView?) {
        if newSuperview == nil { recede(false) }
        super.viewWillMove(toSuperview: newSuperview)
    }

    /// For things that live at the top edge of the page (offers, prompts): they slide down from above the window's
    /// edge into place and leave back up the same way, instead of growing out of nothing. Where a thing lives decides
    /// how it moves: from its edge, or out of the button that opened it (`growsFrom`).
    var slidesFromTop = false
    /// Above the window's top edge: where a top-edge panel comes from and goes back to.
    private var offstage: CGFloat { frame.maxY + 12 }

    /// For notes on the sidebar's side (a background tab opened while hidden): slides in and out past that edge,
    /// `.minX` or `.maxX`.
    var slidesFromSide: NSRectEdge?

    /// Where it comes from and goes back to.
    private func origin(_ arrival: Arrival) -> Tokens.Motion.Origin {
        if slidesFromTop { return .offstage(.minY, offstage) }
        if let side = slidesFromSide {
            let width = superview?.bounds.width ?? frame.maxX
            return .offstage(side, (side == .maxX ? width - frame.minX : frame.maxX) + 12)
        }
        if let attachedEdge { return .edge(attachedEdge) }
        // What came without moving leaves without moving.
        return arrival == .fade || arrival == .instant ? .inPlace : .point(growsFrom)
    }

    /// How it last arrived, so it leaves back the same way.
    private var arrival: Arrival = .pop

    /// A panel you open in Kavoom (site controls, a menu, Downloads) takes the place of an extension's popup, which
    /// would otherwise stay open beside it. Notes and toasts leave it be.
    var replacesExtensionPopup: Bool { false }

    func present(arrival: Arrival = .pop) {
        if replacesExtensionPopup, #available(macOS 15.4, *) { ExtensionCenter.closePopups(in: window) }
        layoutSubtreeIfNeeded()
        recede(true)
        alphaValue = 1
        dismissing = false
        self.arrival = arrival
        // Something you summon to type in, many times a day, should never make you wait for it
        // (https://emilkowal.ski/ui/you-dont-need-animations): it's simply there. Anything else arrives with a short
        // movement out of where it came from, and shown again while it was leaving, turns around from where it is.
        guard arrival != .instant, !Tokens.Motion.isKeyboardDriven else { Tokens.Motion.settle(self); return }
        let turning = layer?.animation(forKey: "presence.opacity") != nil
        Tokens.Motion.present(self, from: origin(arrival), entering: true)
        guard arrival == .burst, !turning, !Tokens.Motion.reduceMotion, let layer else { return }
        // A download just landed in it: a touch smaller than a menu, so you see it come out of the button.
        let grow = CABasicAnimation(keyPath: "transform")
        grow.fromValue = NSValue(caTransform3D: Tokens.Motion.scale(0.94, of: layer, around: growsFrom, flipped: superview?.isFlipped ?? true))
        grow.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        grow.duration = Tokens.Motion.enter * Tokens.Motion.debugSlowdown
        grow.timingFunction = Tokens.Motion.easeOut
        layer.add(grow, forKey: "presence.transform")
    }

    /// Dismissing: ignores clicks so they reach what's below (`MenuPanel` sets it).
    var dismissing = false
    override func hitTest(_ point: NSPoint) -> NSView? { dismissing ? nil : super.hitTest(point) }

    /// A scroll over the panel stays the panel's: what in it scrolls (a list) has had it first, and what's left
    /// goes no further, or the page lying under it would scroll as though the panel weren't there.
    override func scrollWheel(with event: NSEvent) {}
    /// Counts the times it's been sent off, so only the latest going takes it away.
    private var exits = 0

    /// The one way a panel leaves: back the way it came, quicker and quieter, from wherever it is on screen.
    /// `instantly`: gone at once, for what arrived at once (the command bar from a key, the switchers).
    func dismiss(instantly: Bool = false, completion: (() -> Void)? = nil) {
        guard !instantly, !Tokens.Motion.isKeyboardDriven, superview != nil else {
            dismissing = false
            recede(false)
            removeFromSuperview()
            Tokens.Motion.settle(self)
            completion?()
            return
        }
        dismissing = true
        recede(false)
        exits += 1
        let exit = exits
        Tokens.Motion.present(self, from: origin(arrival), entering: false) { [weak self] in
            // Shown again while leaving (a repeat toast, ⌘F twice), or sent off again, which finishes the going: it
            // stays for now.
            guard let self, self.dismissing, self.exits == exit else { completion?(); return }
            self.dismissing = false
            self.removeFromSuperview()
            Tokens.Motion.settle(self)
            completion?()
        }
    }

    // MARK: Resizing on a spring

    /// The rounded shape as it's drawn: its top left from its frame's, its size and its corners.
    private struct Shape {
        var offset = CGPoint.zero
        var size = CGSize.zero
        var radius: CGFloat = 0
    }

    /// A resize under way (`resize(to:)`).
    private struct Resizing {
        /// The size it's going to.
        let target: NSSize
        /// The larger of where it set off from and where it's going: the glass and the material are laid out this
        /// large until it's there, so the edges moving over them never come to the end of them.
        let stage: NSSize
        /// Where its edges set off from and where they're going (their top left from the frame's then): a resize that
        /// turns them mid-way reads how fast they're moving off these.
        let from: Shape
        let to: Shape
    }

    private var resizing: Resizing?
    /// Counts the resizes, so only the latest one's end lays the panel out at its size again.
    private var resizes = 0
    private static let resizeKeys = ["resize.size", "resize.radius", "resize.offset", "resize.shadow"]

    /// Its bounds, or while it's resizing, the larger stage the glass and the material are laid out on.
    private var stagedBounds: NSRect { NSRect(origin: .zero, size: resizing?.stage ?? bounds.size) }

    /// Takes `frame` at once, so layout and clicks see the truth, and shows its edges going there on a spring with no
    /// bounce, from where they're drawn now and at the speed they're moving: the command bar's list fitting what's
    /// found as you type, as Pastemind's search panel does (`Tokens.Motion.resultsGrow`, `resultsShrink`). Nothing is
    /// laid out on the way: what's in it is laid out once at its new size, pinned to its top, and the glass and the
    /// material under it are made large enough for the whole way; the render server moves the rounded edges over them,
    /// the hairline, the corners and the shadow going with them. With Reduce Motion, or off screen, it's simply that size.
    /// `response` and `bounce`: another spring than the list's own (quicker to grow, none to overshoot), for a panel that
    /// opens as a shape growing out of another (the command bar out of the bar's capsule): a little bounce lets the glass
    /// swell past its place and settle back, as Liquid Glass morphs do.
    /// `launch`: it sets off at this speed, in whole ways a second (negative: away from where it's going), when no resize
    /// is under way to carry on from: a pull back first, as the system's glass gathers itself before it spreads out.
    func resize(to frame: NSRect, response customResponse: TimeInterval? = nil, bounce: CGFloat = 0, launch: CGFloat? = nil) {
        let was = self.frame
        // Already there or headed there (a letter that finds as many rows): nothing to lay out, and a resize under way
        // carries on as it was.
        guard frame != was else { return }
        guard let layer, let surfaceLayer = surface.layer, let materialLayer = material.layer, window != nil,
              superview?.isFlipped == true, arrowX == nil, !Tokens.Motion.reduceMotion, was.width > 0, was.height > 0 else {
            endResize()
            self.frame = frame
            return
        }
        // Where its edges are drawn now: their top left against the new frame's (the shape may still be on its way from
        // the last frame's place), their size and their corners. Nothing drawn yet, where it is.
        let now = CACurrentMediaTime()
        let drawn = surfaceLayer.presentation()
        let lead = drawn.map { CGPoint(x: $0.position.x - surfaceLayer.position.x, y: $0.position.y - surfaceLayer.position.y) } ?? .zero
        let shown = Shape(offset: CGPoint(x: was.minX + lead.x - frame.minX, y: was.minY + lead.y - frame.minY),
                          size: drawn?.bounds.size ?? was.size, radius: drawn?.cornerRadius ?? surfaceLayer.cornerRadius)
        // And how fast they're moving, each way, in points a second: still, unless a resize is under way. Not yet drawn
        // (asked again in the same turn), it's at the speed it was to set off at.
        var speed = [CGFloat](repeating: 0, count: 4)
        var carrying = false
        if let resizing, let running = surfaceLayer.animation(forKey: "resize.size") as? CASpringAnimation {
            carrying = running.beginTime > 0
            let rate = carrying ? Tokens.Motion.progressRate(of: running, at: surfaceLayer.convertTime(now, from: nil) - running.beginTime)
                : running.initialVelocity
            speed = zip(Self.channels(resizing.to), Self.channels(resizing.from)).map { ($0 - $1) * rate }
        }
        // Growing on the quicker spring, giving the room back on the other. Turned mid-way, it carries its speed along the
        // new way, in whole ways a second, but never toward its place faster than the spring's own pace: that would
        // carry it past.
        let growing = frame.height != shown.size.height ? frame.height > shown.size.height : frame.width > shown.size.width
        let response = customResponse ?? (growing ? Tokens.Motion.resultsGrow : Tokens.Motion.resultsShrink)
        let pace = Tokens.Motion.springAnimation(keyPath: "bounds.size", duration: response)
        let omega = (pace.stiffness / pace.mass).squareRoot()
        let way = [-shown.offset.x, -shown.offset.y, frame.width - shown.size.width, frame.height - shown.size.height]
        let length = way.reduce(0) { $0 + $1 * $1 }
        let along = launch.map { carrying ? 0 : $0 } ?? (length > 0.25 ? min(zip(speed, way).reduce(0) { $0 + $1.0 * $1.1 } / length, omega) : 0)
        // Heading away from its new place as it turns, it carries on a little before it comes round (critically damped
        // from there, what's left of the way peaks at (1 − v/ω)·e^(−ωt) at t = −v / (ω(ω − v))): the stage reaches as far.
        let turn = along < 0 ? -along / (omega * (omega - along)) : 0
        let past = along < 0 ? (1 - along / omega) * exp(-omega * turn) - 1 : 0
        // Room past its place for a spring that overshoots (`bounce`): the glass and the material under it reach as far.
        let overshoot: CGFloat = bounce > 0 ? 24 : 0
        let stage = NSSize(width: ceil(max(frame.width, shown.size.width, shown.size.width - way[2] * past)) + overshoot,
                           height: ceil(max(frame.height, shown.size.height, shown.size.height - way[3] * past)) + overshoot)
        resizing = Resizing(target: frame.size, stage: stage, from: shown, to: shown)
        Tokens.Motion.withoutAnimation {
            self.frame = frame
            needsLayout = true
            layoutSubtreeIfNeeded()
        }
        let target = Shape(size: frame.size, radius: surfaceLayer.cornerRadius)
        guard length > 0.25 || abs(target.radius - shown.radius) > 0.25, let outline = layer.shadowPath else { finishResize(); return }
        resizing = Resizing(target: frame.size, stage: stage, from: shown, to: target)
        func spring(_ keyPath: String, from: Any, to: Any) -> CASpringAnimation {
            let spring = CASpringAnimation(perceptualDuration: response * Tokens.Motion.debugSlowdown, bounce: bounce)
            spring.keyPath = keyPath
            spring.initialVelocity = along
            spring.duration = spring.settlingDuration
            spring.fromValue = from
            spring.toValue = to
            // Carrying on from what was drawn just now, rather than setting off once this turn's work is on screen.
            if carrying { spring.beginTime = surfaceLayer.convertTime(now, from: nil) }
            spring.preferredFrameRateRange = Tokens.Motion.fluidFrameRate
            return spring
        }
        resizes += 1
        let count = resizes
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            guard let self, self.resizes == count else { return }
            self.finishResize()
        }
        for clip in [surfaceLayer, materialLayer] {
            Self.resizeKeys.forEach { clip.removeAnimation(forKey: $0) }
            let size = spring("bounds.size", from: NSValue(size: shown.size), to: NSValue(size: target.size))
            if clip === materialLayer {
                // Laid out on the stage, it holds the size it lands at until it's laid out at that size.
                size.fillMode = .forwards
                size.isRemovedOnCompletion = false
            }
            clip.add(size, forKey: "resize.size")
            if abs(target.radius - shown.radius) > 0.01 {
                clip.add(spring("cornerRadius", from: shown.radius, to: target.radius), forKey: "resize.radius")
            }
            if abs(shown.offset.x) > 0.01 || abs(shown.offset.y) > 0.01 {
                let move = spring("position", from: NSValue(point: shown.offset), to: NSValue(point: .zero))
                move.isAdditive = true
                clip.add(move, forKey: "resize.offset")
            }
        }
        layer.add(spring("shadowPath", from: Self.outline(shown), to: outline), forKey: "resize.shadow")
        CATransaction.commit()
    }

    /// A shape's edges, in the order they're carried on: left, top, width, height.
    private static func channels(_ shape: Shape) -> [CGFloat] {
        [shape.offset.x, shape.offset.y, shape.size.width, shape.size.height]
    }

    /// The shadow's outline around a shape, as `layout` draws it.
    private static func outline(_ shape: Shape) -> CGPath {
        let rect = CGRect(origin: shape.offset, size: shape.size)
        let radius = max(0, min(shape.radius, rect.width / 2, rect.height / 2))
        return CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }

    /// Puts a resize under way away: drawn at its size, what's under its edges laid out at it by the next layout.
    private func endResize() {
        guard resizing != nil else { return }
        resizing = nil
        resizes += 1
        Tokens.Motion.withoutAnimation {
            for key in Self.resizeKeys {
                surface.layer?.removeAnimation(forKey: key)
                material.layer?.removeAnimation(forKey: key)
                layer?.removeAnimation(forKey: key)
            }
        }
        needsLayout = true
    }

    /// The resize is there: laid out at its size, nothing held.
    private func finishResize() {
        Tokens.Motion.withoutAnimation {
            endResize()
            layoutSubtreeIfNeeded()
        }
    }

    #if DEBUG
    /// The rounded shape's size as drawn this moment, mid-resize too.
    var debugDrawnSize: NSSize { surface.layer?.presentation()?.bounds.size ?? bounds.size }
    #endif
}

/// A brief confirmation pill at the top of the page ("Link Copied", "90%"). Shown at once, gone in a moment;
/// pressing the same shortcut again updates it in place instead of stacking another.
class ToastView: FloatingPanelView {
    let icon = NSImageView()
    let label = Label("", font: Tokens.Font.body(.medium), color: Tokens.Color.textPrimary)
    let actionButton = PillButton(style: .plain)
    /// Puts an offer away before it goes on its own ("This page is in French"), as the other offers at the top of
    /// the page are put away.
    let closeButton = IconButton(symbol: "xmark", size: .compact, toolTip: String(localized: "Not Now", comment: "Tooltip of the close button on a toast that offers something, like translating the page."))
    /// Something under way ("Writing report…"): the ribbon turns where the icon goes.
    let spinner = Spinner()

    override init(frame: NSRect) {
        super.init(frame: frame)
        icon.imageScaling = .scaleNone
        icon.contentTintColor = Tokens.Color.icon
        addSubview(icon)
        addSubview(spinner)
        addSubview(label)
        addSubview(actionButton)
        addSubview(closeButton)
        actionButton.isHidden = true
        closeButton.isHidden = true
        onLayout = { [weak self] in self?.layoutContent() }
    }

    required init?(coder: NSCoder) { fatalError() }

    // A toast is a plain panel: in its space's look, as the menus and the command bar are, solid in a solid space and
    // its Glass (Clear or Frosted), See-through and Tint in a see-through one, its words reading on any page as theirs
    // do (`ClearGlass`). Glass of its own, chosen before a space had a Glass and a Tint, looked like no space's.

    static let height = Tokens.Metric.toastHeight

    var fittingWidth: CGFloat {
        (icon.image == nil ? Tokens.Space.x4 : Tokens.Space.x3 + Tokens.Metric.favicon + Tokens.Space.x2) + label.inkWidth + trailingWidth
    }

    /// The right end: padding, or the action and the close button, the last one inset as evenly as it sits.
    private var trailingWidth: CGFloat {
        guard !actionButton.isHidden || !closeButton.isHidden else { return Tokens.Space.x4 }
        var width = actionButton.isHidden ? 0 : Tokens.Space.x3 + actionButton.fittingWidth
        if !closeButton.isHidden { width += (actionButton.isHidden ? Tokens.Space.x3 : Tokens.Space.x1) + closeButton.frame.width }
        return width + (Self.height - (closeButton.isHidden ? Tokens.Metric.toastButtonHeight : closeButton.frame.height)) / 2
    }

    /// The space around the text: the icon on the left, the action (or padding) on the right.
    private var chromeWidth: CGFloat { fittingWidth - label.inkWidth }

    /// One line if it fits, else two wrapped lines, never wider than the page.
    func size(maxWidth: CGFloat) -> NSSize {
        let width = min(ceil(fittingWidth), maxWidth)
        let textWidth = width - chromeWidth
        let wraps = label.inkWidth > textWidth + 0.5
        label.usesSingleLineMode = !wraps
        label.maximumNumberOfLines = wraps ? 2 : 1
        label.lineBreakMode = wraps ? .byWordWrapping : .byTruncatingTail
        label.cell?.wraps = wraps
        label.cell?.truncatesLastVisibleLine = true
        let textHeight = wraps ? ceil(label.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: textWidth + Label.inset * 2, height: 200)).height ?? label.lineHeight * 2) : label.lineHeight
        radius = wraps ? Tokens.Radius.panel : Self.height / 2
        return NSSize(width: width, height: max(Self.height, textHeight + Tokens.Space.x4))
    }

    private func layoutContent() {
        var x = icon.image == nil ? Tokens.Space.x4 : Tokens.Space.x3
        if icon.image != nil {
            icon.frame = NSRect(x: x, y: (bounds.height - Tokens.Metric.favicon) / 2, width: Tokens.Metric.favicon, height: Tokens.Metric.favicon)
            spinner.frame = icon.frame
            x = icon.frame.maxX + Tokens.Space.x2
        }
        let actionWidth = actionButton.isHidden ? 0 : actionButton.fittingWidth
        var right = bounds.width
        if !closeButton.isHidden {
            let side = closeButton.frame.width
            closeButton.frame.origin = NSPoint(x: bounds.width - (Self.height - side) / 2 - side, y: (bounds.height - side) / 2)
            right = closeButton.frame.minX - Tokens.Space.x1
        }
        if !actionButton.isHidden {
            // Inset evenly from the toast's edge, top, bottom and right alike, so the pill runs with the capsule. The
            // right inset is a one-line toast's, the room `fittingWidth` keeps, so wrapped text never runs under it.
            let h = Tokens.Metric.toastButtonHeight
            let end = closeButton.isHidden ? bounds.width - (Self.height - h) / 2 : right
            actionButton.frame = NSRect(x: end - actionWidth, y: (bounds.height - h) / 2, width: actionWidth, height: h)
        }
        let textWidth = bounds.width - chromeWidth
        let h = label.usesSingleLineMode ? label.lineHeight : bounds.height - Tokens.Space.x4
        // The text field draws its text Label.inset in from its edges: set it that much wider, so the ink sits
        // exactly where the padding ends, the same both ends.
        label.frame = NSRect(x: x - Label.inset, y: label.usesSingleLineMode ? label.centeredY(in: bounds.height) : (bounds.height - h) / 2,
                             width: textWidth + Label.inset * 2, height: h)
    }
}

enum Toast {
    /// Each window's toast and its timer, so a toast in one window never cancels another window's.
    private final class Showing {
        weak var toast: ToastView?
        var hideWork: DispatchWorkItem?
        /// The object the toast is about, for toasts that should go with it (an offer for a tab's page).
        weak var owner: AnyObject?
        /// Where it goes, for a toast that isn't at the top of the page (`show(_:byDownloadsIn:)`).
        var spot: Spot?
    }
    /// A toast's frame for its size; nil puts it at the top of the page after all.
    typealias Spot = (NSSize) -> NSRect?
    private static var showing: [ObjectIdentifier: Showing] = [:]

    /// Duration for Undo toasts (tabs closed, pins removed, History cleared); longer while hovered.
    static let undoDuration: TimeInterval = 7
    /// Duration for prompt confirmations ("Password saved"), which appear as the prompt slides away.
    static let confirmationDuration: TimeInterval = 3

    /// Whether an action shown at `shownAt` takes a click yet.
    static func acceptsAction(shownAt: Date, now: Date = Date()) -> Bool { now.timeIntervalSince(shownAt) > 0.5 }

    private static func state(for host: NSView) -> Showing {
        showing = showing.filter { $0.value.toast?.superview != nil }
        if let state = showing[ObjectIdentifier(host)] { return state }
        let state = Showing()
        showing[ObjectIdentifier(host)] = state
        return state
    }

    /// Takes down the toast showing in this window, if any.
    static func hide(in controller: BrowserWindowController) {
        let state = state(for: controller.root.overlay)
        guard let toast = state.toast, toast.superview === controller.root.overlay else { return }
        state.hideWork?.cancel()
        toast.dismiss()
        state.toast = nil
    }

    /// Hides this window's toast only if it's still the one for `owner`.
    static func hide(for owner: AnyObject, in controller: BrowserWindowController) {
        let state = state(for: controller.root.overlay)
        guard state.owner === owner, state.toast?.dismissing == false else { return }
        hide(in: controller)
    }

    /// The owner of this window's current toast, if any.
    static func owner(in controller: BrowserWindowController) -> AnyObject? {
        let state = state(for: controller.root.overlay)
        guard let toast = state.toast, toast.superview === controller.root.overlay, !toast.dismissing else { return nil }
        return state.owner
    }

    /// `closes` adds a close button, for offers. `owner`: for `hide(for:in:)`. `onClose`: runs when closed by its
    /// button.
    static func show(_ text: String, symbol: String? = nil, action: (title: String, run: () -> Void)? = nil,
                     duration: TimeInterval = 1.3, closes: Bool = false, owner: AnyObject? = nil, onClose: (() -> Void)? = nil,
                     in controller: BrowserWindowController) {
        show(text, symbol: symbol, action: action, duration: duration, closes: closes, over: controller.root.overlay, area: area(in: controller), onClose: onClose)
        state(for: controller.root.overlay).owner = owner
    }

    /// A download finished or failed: said where the Downloads panel opens, by the Downloads button, rather than at the
    /// top of the page, so a panel put away mid-download answers from where it was (`downloadsToastFrame`).
    static func show(_ text: String, symbol: String?, action: (title: String, run: () -> Void)?, duration: TimeInterval,
                     byDownloadsIn controller: BrowserWindowController) {
        show(text, symbol: symbol, action: action, duration: duration, over: controller.root.overlay, area: area(in: controller),
             spot: { [weak controller] size in controller?.downloadsToastFrame(size: size) })
        controller.hideFloatingDownloadsAfterToast()
    }

    /// Whether this window shows a toast now.
    static func isShowing(in controller: BrowserWindowController) -> Bool {
        let state = state(for: controller.root.overlay)
        guard let toast = state.toast else { return false }
        return toast.superview === controller.root.overlay && !toast.dismissing
    }

    /// The widest a toast by the Downloads button gets.
    static let spotWidth: CGFloat = 440

    /// Over the page, or with the desk open, over the desk, clear of its search field.
    static func area(in controller: BrowserWindowController) -> NSRect {
        if let desk = controller.desk.toastArea { return desk }
        // Under the bar of an AI app using the page, if there is one.
        var page = controller.root.cardFrame
        let reserved = AgentControl.shared.reservedHeight(in: controller)
        page.origin.y += reserved
        page.size.height -= reserved
        // Below any page question or top update note, never over them.
        return PageQuestions.area(page, below: PageQuestions.occupied(in: controller.root.overlay))
    }

    /// Something that takes a moment: the spinner and what's happening, up until the next toast or `hide` replaces it.
    static func working(_ text: String, in controller: BrowserWindowController) {
        show(text, duration: .greatestFiniteMagnitude, over: controller.root.overlay, area: area(in: controller), busy: true)
    }

    /// Top center of the page: where your eyes already are, clear of the content you're reading. Or its own `spot`.
    private static func place(_ toast: ToastView, in area: NSRect, spot: Spot? = nil) {
        if let spot, let frame = spot(toast.size(maxWidth: min(spotWidth, max(160, area.width - Tokens.Space.x12)))) {
            toast.frame = frame
            toast.needsLayout = true
            return
        }
        let size = toast.size(maxWidth: max(160, area.width - Tokens.Space.x12))
        toast.frame = NSRect(x: round(area.midX - size.width / 2), y: area.minY + Tokens.Space.x3, width: size.width, height: size.height)
        toast.needsLayout = true
    }

    /// Keeps the window's toast over the middle of the page when the page moves under it: the sidebar shown or
    /// hidden, full screen, a resize. Riding a sidebar slide (`slide` is its duration, `timing` its curve) it moves with the page, on the
    /// same curve.
    static func reposition(in controller: BrowserWindowController, slide: TimeInterval? = nil, timing: CAMediaTimingFunction = Tokens.Motion.drawer) {
        let host = controller.root.overlay
        guard let toast = showing[ObjectIdentifier(host)]?.toast, toast.superview === host, !toast.dismissing else { return }
        let old = toast.frame
        place(toast, in: area(in: controller), spot: showing[ObjectIdentifier(host)]?.spot)
        let dx = old.minX - toast.frame.minX, dy = old.minY - toast.frame.minY
        // Dragging the window's edge, it simply stays with the page; gliding there would trail behind.
        guard abs(dx) > 0.5 || abs(dy) > 0.5, !Tokens.Motion.reduceMotion, controller.window?.inLiveResize != true,
              let layer = toast.layer else { return }
        let move = CABasicAnimation(keyPath: "transform")
        move.fromValue = NSValue(caTransform3D: CATransform3DMakeTranslation(dx, dy, 0))
        move.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        move.duration = slide ?? Tokens.Motion.standard
        move.timingFunction = slide == nil ? Tokens.Motion.drawer : timing
        move.fillMode = .backwards
        layer.add(move, forKey: "follow")
    }

    /// Moves a notice below a question that just appeared in a window without browser chrome (Kavoom Mini, an installed
    /// app), using its toast area.
    static func reposition(in host: PromptHost) {
        let spot = host.promptToastPlace
        guard let state = showing[ObjectIdentifier(spot.over)], let toast = state.toast,
              toast.superview === spot.over, !toast.dismissing else { return }
        place(toast, in: spot.area)
    }

    /// Shows a toast at the top center of `area` in any flipped view (also used by Passwords).
    static func show(_ text: String, symbol: String? = nil, action: (title: String, run: () -> Void)? = nil,
                     duration: TimeInterval = 1.3, closes: Bool = false, over host: NSView, area: NSRect, busy: Bool = false,
                     onClose: (() -> Void)? = nil, spot: Spot? = nil) {
        let state = state(for: host)
        let toast: ToastView
        let isNew: Bool
        if let existing = state.toast, existing.superview === host {
            toast = existing
            isNew = false
            // Something opened over it since (the desk): it comes back on top.
            if host.subviews.last !== existing { host.addSubview(existing, positioned: .above, relativeTo: nil) }
        } else {
            toast = ToastView()
            isNew = true
        }
        toast.label.stringValue = text
        Announcement.post(text, priority: action == nil ? .medium : .high)
        // Busy: an empty picture keeps the icon's place for the spinner.
        toast.icon.image = busy ? NSImage(size: NSSize(width: Tokens.Metric.favicon, height: Tokens.Metric.favicon)) : symbol.map { Tokens.Symbol.image($0) }
        busy ? toast.spinner.startAnimation(nil) : toast.spinner.stopAnimation(nil)
        toast.actionButton.isHidden = action == nil
        if let action {
            toast.actionButton.title = action.title
            // No click for the first half second, as on a site's permission question: a toast a page can bring up
            // ("Pop-up blocked") never catches a click meant for the page on its action.
            let shownAt = Date()
            toast.actionButton.onClick = { [weak toast] _ in
                guard Toast.acceptsAction(shownAt: shownAt) else { return }
                action.run()
                toast?.dismiss()
            }
        }
        // A toast with something to do (Undo, Pin This Page) can be put away at once, as a notification can.
        toast.closeButton.isHidden = !(closes || action != nil)
        toast.closeButton.onClick = { [weak toast] _ in
            state.hideWork?.cancel()
            toast?.dismiss()
            state.toast = nil
            onClose?()
        }
        place(toast, in: area, spot: spot)
        state.spot = spot
        if isNew {
            host.addSubview(toast)
            // A confirmation of something you just did, often from a key: it drops the few points from the top of the
            // page it sits under, and lifts back as it goes. Quieter than a notice coming in from outside the window.
            // By the Downloads button at the foot, it rises the few points instead.
            toast.attachedEdge = spot == nil ? .minY : .maxY
            toast.present()
        } else if toast.dismissing {
            // Caught on its way out: it turns around from where it is rather than finishing the exit and vanishing.
            toast.present()
        }
        // A repeat that's still up (zoom 90% → 80%) only changes the number: it comes from a key, so nothing moves.
        state.toast = toast
        state.owner = nil
        state.hideWork?.cancel()
        // Toasts with an action wait for the pointer to leave before going, however long it stays, so Undo never
        // slips away from under it.
        @MainActor func hideWhenClear(_ toast: ToastView?) {
            // Shown again since (a repeat toast): that showing decides when it goes.
            guard let toast, toast.superview != nil, state.hideWork == nil else { return }
            if action != nil, toast.bounds.contains(toast.convert(toast.window?.mouseLocationOutsideOfEventStream ?? .zero, from: nil)) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak toast] in hideWhenClear(toast) }
                return
            }
            toast.dismiss()
        }
        // A busy toast stays until what replaces it.
        guard duration < .greatestFiniteMagnitude else { return }
        let work = DispatchWorkItem { [weak toast] in
            MainActor.assumeIsolated {
                state.hideWork = nil
                hideWhenClear(toast)
            }
        }
        state.hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }
}
