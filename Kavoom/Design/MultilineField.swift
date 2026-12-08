import AppKit

/// A multiline plain text field (script arguments, JSON bodies) with `FilledField`'s look, and smart quotes, dashes
/// and corrections off unless it's for prose (`isProse`, the chat's field).
final class MultilineField: NSView, NSTextViewDelegate {
    private let scroll = NSScrollView()
    private let textView: FieldTextView
    private var responderWatch: NSKeyValueObservation?
    private var keyWatches: [NSObjectProtocol] = []
    /// The light round its edge as typing comes to it (`glowsOnFocus`), made the first time it's needed.
    private var edgeGlow: LoadingGlow?
    private var glowEnd: DispatchWorkItem?
    /// Typing went here when the colors were last brought up to date: the light comes only as it arrives.
    private var wasEditing = false

    /// As typing comes to it, light runs round its edge for a moment, as round the address field while a page loads
    /// (`LoadingGlow`), then fades into the accent ring: the chat's field. Typing before it's done settles it into the
    /// ring at once. Only in the window in front, and with Metal.
    var glowsOnFocus = false

    /// The text's room from the field's edges (the text container's inset): the chat's gives its words more air.
    var textInsets: NSSize {
        get { textView.textContainerInset }
        set { textView.textContainerInset = newValue; needsLayout = true }
    }

    /// Room kept at its trailing end for buttons lying inside it: the text wraps before them.
    var trailingReserve: CGFloat = 0 { didSet { if trailingReserve != oldValue { needsLayout = true } } }

    /// Room kept below the text for what lies over the field's foot (the chat's row of buttons): the text and its
    /// scrolling stay above it, and a click on the room focuses the field.
    var bottomReserve: CGFloat = 0 { didSet { if bottomReserve != oldValue { needsLayout = true } } }

    /// Part of something with a look of its own (the chat's card of glass): no fill and no ring here, only the text
    /// and the light that runs round its edge.
    var isBare = false {
        didSet {
            guard isBare != oldValue else { return }
            layer?.borderWidth = isBare ? 0 : 1.5
            updateColors()
            needsLayout = true
        }
    }

    /// The corners it has: those its fill and ring follow, and the light runs along.
    var cornerRadius: CGFloat {
        get { layer?.cornerRadius ?? 0 }
        set { layer?.cornerRadius = newValue }
    }

    /// The light comes in, passes along its foot as the address field's beam does while a page loads, and fades into
    /// the ring: 1.5 s in all, and quicker as typing starts.
    private static let glowIn: TimeInterval = 0.35
    private static let glowRuns: TimeInterval = 0.6
    private static let glowOut: TimeInterval = 0.55
    private static let glowOutTyping: TimeInterval = 0.3

    /// Prose rather than code (the chat's field): spelling checked and corrected, text replaced, and quotes and dashes
    /// made smart, each as the Mac's settings have it (Keyboard › Text Input), and a word typed with the wrong keyboard
    /// layout on fixed once a space follows it (`layoutTyping`). Off by default, for arguments and JSON.
    var isProse = false {
        didSet {
            applyTextChecking()
            textView.layoutTyping = isProse ? layoutTyping : nil
        }
    }

    /// Fixing the keyboard layout as you type, in prose (`FieldLayoutTyping`): Delete or ⌘Z right after takes a fix
    /// back. Its switching of the Mac's layout and the words you took a fix back on, replaced in tests.
    private(set) lazy var layoutTyping = FieldLayoutTyping()

    /// A word put right as you type (autocorrection, a text replacement) comes in lit, as the AI's reply does
    /// (`GlowingTextLayout`).
    var lightsCorrections: Bool {
        get { (textView.layoutManager as? GlowingTextLayout)?.isOn ?? false }
        set { (textView.layoutManager as? GlowingTextLayout)?.isOn = newValue }
    }

    /// What the field takes from a drop or a paste before its text does: the pasteboard's contents as something else
    /// (pictures into the chat), true when taken; otherwise they go in as text.
    var takesPasteboard: TakesPasteboard? {
        get { textView.taker }
        set { textView.taker = newValue }
    }

    var text: String {
        get { textView.string }
        set {
            textView.string = newValue
            if !placeholder.isEmpty { placeholderLabel.isHidden = !newValue.isEmpty }
            needsLayout = true
        }
    }

    /// Called on every edit with the current text.
    var onChange: ((String) -> Void)?

    /// A key's command while typing (`insertNewline:`, `cancelOperation:`): true when it was handled here. The chat
    /// sends on Return this way; ⇧Return and ⌥Return still break the line.
    var onCommand: ((Selector) -> Bool)?

    /// Shown while it's empty.
    var placeholder = "" {
        didSet { placeholderLabel.stringValue = placeholder; placeholderLabel.isHidden = placeholder.isEmpty || !text.isEmpty }
    }
    private lazy var placeholderLabel: Label = {
        let label = Label(placeholder, font: textView.font ?? Tokens.Font.body(), color: Tokens.Color.textTertiary)
        addSubview(label)
        return label
    }()

    /// The height that shows all it holds, for a field that grows as it's typed in.
    var contentHeight: CGFloat {
        guard let container = textView.textContainer, let layout = textView.layoutManager else { return 0 }
        layout.ensureLayout(for: container)
        return ceil(layout.usedRect(for: container).height) + textView.textContainerInset.height * 2 + 3
    }

    /// One line's height, for a field's least and most.
    var lineHeight: CGFloat { ceil(textView.layoutManager?.defaultLineHeight(for: textView.font ?? Tokens.Font.body()) ?? 16) }

    /// Typing goes here now.
    var isFocused: Bool { isEditing }

    /// The caret is on the first line of what's typed (↑ has nowhere further up to go), or on the last (↓ hasn't).
    /// Both while a word is still being composed in an input method: the keys are its.
    var caretOnFirstLine: Bool { caretLine(first: true) }
    var caretOnLastLine: Bool { caretLine(first: false) }

    private func caretLine(first: Bool) -> Bool {
        guard !textView.hasMarkedText() else { return false }
        guard let layout = textView.layoutManager, let container = textView.textContainer, textView.selectedRange().length == 0 else { return false }
        let length = (textView.string as NSString).length
        guard length > 0 else { return true }
        layout.ensureLayout(for: container)
        let caret = textView.selectedRange().location
        let line = caret >= length && !layout.extraLineFragmentRect.isEmpty
            ? layout.extraLineFragmentRect
            : layout.lineFragmentRect(forGlyphAt: layout.glyphIndexForCharacter(at: min(caret, length - 1)), effectiveRange: nil)
        let used = layout.usedRect(for: container)
        return first ? line.minY <= used.minY + 0.5 : line.maxY >= used.maxY - 0.5
    }

    /// What's typed replaced by `text`, the caret after it, as a past message called back is (not an edit of yours:
    /// `onChange` isn't told).
    func recall(_ text: String) {
        self.text = text
        textView.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        textView.scrollRangeToVisible(textView.selectedRange())
        textView.undoManager?.removeAllActions(withTarget: textView)
    }

    /// `font`: body by default (monospaced for code).
    init(text: String, font: NSFont = Tokens.Font.body()) {
        let storage = NSTextStorage()
        let layout = GlowingTextLayout()
        storage.addLayoutManager(layout)
        storage.delegate = layout
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layout.addTextContainer(container)
        textView = FieldTextView(frame: .zero, textContainer: container)
        super.init(frame: .zero)
        textView.string = text
        textView.font = font
        textView.delegate = self
        textView.textColor = Tokens.Color.textPrimary
        textView.drawsBackground = false
        textView.isRichText = false
        applyTextChecking()
        textView.allowsUndo = true
        textView.textContainerInset = NSSize(width: 4, height: 6)
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        scroll.documentView = textView
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        addSubview(scroll)
        wantsLayer = true
        layer?.cornerRadius = Tokens.Radius.field
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1.5
    }

    required init?(coder: NSCoder) { fatalError() }

    private var isEditing: Bool { window?.firstResponder === textView }

    private func applyTextChecking() {
        textView.isContinuousSpellCheckingEnabled = isProse
        textView.isAutomaticSpellingCorrectionEnabled = isProse && PageTextChecking.correctsSpelling
        textView.isAutomaticTextReplacementEnabled = isProse && NSSpellChecker.isAutomaticTextReplacementEnabled
        textView.isAutomaticQuoteSubstitutionEnabled = isProse && NSSpellChecker.isAutomaticQuoteSubstitutionEnabled
        textView.isAutomaticDashSubstitutionEnabled = isProse && NSSpellChecker.isAutomaticDashSubstitutionEnabled
    }

    func textDidChange(_ notification: Notification) {
        // Typing: the light has done its part.
        if edgeGlow?.isGlowing == true { endFlash(animated: true, fadeOut: Self.glowOutTyping) }
        needsLayout = true
        placeholderLabel.isHidden = placeholder.isEmpty || !textView.string.isEmpty
        if isProse { layoutTyping.textDidChange(in: textView) }
        onChange?(textView.string)
    }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        // Delete right after a word was fixed as you typed puts it back as typed.
        if selector == #selector(NSResponder.deleteBackward(_:)), isProse, layoutTyping.deleteBackward(in: textView) { return true }
        if selector == #selector(NSResponder.insertNewline(_:)),
           let flags = NSApp.currentEvent?.modifierFlags, flags.contains(.shift) || flags.contains(.option) {
            textView.insertNewlineIgnoringFieldEditor(nil)
            return true
        }
        return onCommand?(selector) ?? false
    }

    /// Focuses it once in a window.
    func focus() { window?.makeFirstResponder(textView) }

    /// A click in the room round the text (its border, the reserve under it) is a click in the field.
    override func mouseDown(with event: NSEvent) { focus() }

    override func setAccessibilityLabel(_ label: String?) {
        super.setAccessibilityLabel(label)
        textView.setAccessibilityLabel(label)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // Focus ring follows the first responder, as on one-line fields.
        responderWatch = window?.observe(\.firstResponder, options: [.new]) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.updateColors() }
        }
        // The light only in the window in front.
        keyWatches.forEach(NotificationCenter.default.removeObserver)
        keyWatches = []
        if let window {
            keyWatches = [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification].map { name in
                NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.updateColors() }
                }
            }
        }
        updateColors()
    }

    override func viewDidHide() {
        super.viewDidHide()
        updateColors()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        updateColors()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    /// Its window's space's accent again, for the ring, the caret and what's selected: when the space in front
    /// changes, whoever holds the field calls this.
    func refreshAccent() { updateColors() }

    private func updateColors() {
        let accent = Brand.Theme.for(self).accent
        let editing = isEditing
        var inFront = window?.isKeyWindow == true
        #if DEBUG
        inFront = inFront || (Self.debugInFront && window != nil)
        #endif
        let shown = editing && inFront && !isHiddenOrHasHiddenAncestor
        if glowsOnFocus, shown, !wasEditing, GlowRenderer.shared != nil { flash() }
        if !shown, edgeGlow?.isGlowing == true { endFlash(animated: window != nil, fadeOut: Self.glowOut) }
        wasEditing = editing
        let glowing = edgeGlow?.isGlowing == true
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = isBare ? nil : Tokens.Color.fieldFill.cgColor
            let ring = accent.withAlphaComponent(Tokens.Color.focusAlpha)
            setRing((editing && !glowing && !isBare ? ring : .clear).cgColor)
        }
        // The caret and the selection in the same accent, never the system's blue.
        textView.insertionPointColor = accent
        textView.selectedTextAttributes = [.backgroundColor: accent.withAlphaComponent(Tokens.Color.textSelectionAlpha)]
    }

    /// Typing came to it: the light runs a moment, then fades into the ring.
    private func flash() {
        if edgeGlow == nil {
            edgeGlow = LoadingGlow.on(self)
            // The address field's beam (`BeamMotion`), as the user asked: one pass along its foot.
            edgeGlow?.style = .beam
        }
        // One pass from its leading end to its trailing one over the whole of its time, fading as it ends.
        edgeGlow?.start(fadeIn: Self.glowIn, sweep: Self.glowIn + Self.glowRuns + Self.glowOut,
                        beamPass: Self.glowIn + Self.glowRuns + Self.glowOut)
        glowEnd?.cancel()
        let end = DispatchWorkItem { [weak self] in self?.endFlash(animated: true, fadeOut: Self.glowOut) }
        glowEnd = end
        DispatchQueue.main.asyncAfter(deadline: .now() + (Self.glowIn + Self.glowRuns) * Tokens.Motion.debugSlowdown, execute: end)
    }

    private func endFlash(animated: Bool, fadeOut: TimeInterval) {
        glowEnd?.cancel()
        glowEnd = nil
        edgeGlow?.stop(animated: animated, fadeOut: fadeOut)
        ringFade = animated ? fadeOut : 0
        updateColors()
        ringFade = 0
    }

    /// The ring comes back as the light fades, over as long, not at once.
    private var ringFade: TimeInterval = 0

    private func setRing(_ color: CGColor) {
        guard let layer, layer.borderColor != color else { return }
        let from = layer.presentation()?.borderColor ?? layer.borderColor
        layer.borderColor = color
        guard ringFade > 0, !Tokens.Motion.reduceMotion else { return }
        let fade = CABasicAnimation(keyPath: "borderColor")
        fade.fromValue = from
        fade.toValue = color
        fade.duration = ringFade * Tokens.Motion.debugSlowdown
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(fade, forKey: "ring")
    }

    override func layout() {
        super.layout()
        var text = isBare ? bounds : bounds.insetBy(dx: 1.5, dy: 1.5)
        text.size.width = max(0, text.width - trailingReserve)
        text.size.height = max(0, text.height - bottomReserve)
        // The room below is at the bottom of the view's own coordinates unless they run downward.
        if !isFlipped { text.origin.y += bottomReserve }
        scroll.frame = text
        let used = textView.textContainer.flatMap { textView.layoutManager?.usedRect(for: $0).height } ?? 0
        textView.frame = NSRect(origin: .zero, size: NSSize(width: scroll.contentSize.width,
                                                           height: max(scroll.contentSize.height, ceil(used) + textView.textContainerInset.height * 2)))
        if !placeholder.isEmpty {
            // Where the first line's text starts.
            let inset = textView.textContainerInset, padding = textView.textContainer?.lineFragmentPadding ?? 0
            let height = ceil(placeholderLabel.intrinsicContentSize.height)
            placeholderLabel.frame = NSRect(x: scroll.frame.minX + inset.width + padding - Label.inset,
                                            y: isFlipped ? scroll.frame.minY + inset.height : scroll.frame.maxY - inset.height - height,
                                            width: max(0, scroll.frame.width - inset.width * 2 - padding), height: height)
        }
    }

    #if DEBUG
    /// `aichat infront on`: its light as if its window were in front, for pictures of Kavoom Dev behind other apps.
    static var debugInFront = false

    /// `aichat key up|down`: the arrow's command, as its key sends it.
    func debugCommand(_ selector: Selector) { textView.doCommand(by: selector) }

    /// `aichat insert <text>`: the text put in as typing puts it.
    func debugInsert(_ text: String) { textView.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0)) }

    /// `aichat check`: its first word corrected the way typing has it corrected (`handleTextCheckingResults` with the
    /// spell checker's correction), since a debug command can't type.
    func debugCheck() {
        let text = textView.string as NSString
        let word = text.range(of: "^\\S+", options: .regularExpression)
        guard word.length > 0, let fixed = NSSpellChecker.shared.correction(forWordRange: word, in: textView.string, language: "en",
                                                                             inSpellDocumentWithTag: textView.spellCheckerDocumentTag) else { return }
        textView.handleTextCheckingResults([NSTextCheckingResult.correctionCheckingResult(range: word, replacementString: fixed)],
                                           forRange: NSRange(location: 0, length: text.length), types: NSTextCheckingResult.CheckingType.correction.rawValue,
                                           options: [:], orthography: NSOrthography.defaultOrthography(forLanguage: "en"), wordCount: 1)
    }

    /// `aichat glowstate`: the light round its edge, and whether typing is here.
    var debugGlowState: String {
        "text=\(textView.string) sparks=\((textView.layoutManager as? GlowingTextLayout)?.sparks.count ?? -1) correcting=\(textView.isAutomaticSpellingCorrectionEnabled) spelling=\(textView.isContinuousSpellCheckingEnabled) editing=\(isEditing) wasEditing=\(wasEditing) key=\(window?.isKeyWindow == true) glow=\(edgeGlow?.debugState ?? "none") ending=\(glowEnd != nil)"
    }
    #endif
}

/// Something that takes what's dropped on or pasted into a field before its text does.
@MainActor
protocol TakesPasteboard: AnyObject {
    /// Whether it takes `pasteboard`'s contents: asked as a drag comes over and before a paste.
    func takes(_ pasteboard: NSPasteboard) -> Bool
    /// They're its: dropped, or pasted.
    func take(_ pasteboard: NSPasteboard)
    /// A drag it takes is over the field, or left it.
    func dragHovers(_ hovers: Bool)
}

/// The field's text, letting `taker` have drops and pastes it takes.
private final class FieldTextView: NSTextView {
    weak var taker: TakesPasteboard?
    /// The drag over it now is the taker's.
    private var taking = false

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        taking = taker?.takes(sender.draggingPasteboard) == true
        guard taking else { return super.draggingEntered(sender) }
        taker?.dragHovers(true)
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        taking ? .copy : super.draggingUpdated(sender)
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        guard taking else { return super.draggingExited(sender) }
        taking = false
        taker?.dragHovers(false)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        taking || super.prepareForDragOperation(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard taking else { return super.performDragOperation(sender) }
        taking = false
        taker?.dragHovers(false)
        taker?.take(sender.draggingPasteboard)
        return true
    }

    override func concludeDragOperation(_ sender: NSDraggingInfo?) {
        if !taking { super.concludeDragOperation(sender) }
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        if taking {
            taking = false
            taker?.dragHovers(false)
        }
        super.draggingEnded(sender)
    }

    override func paste(_ sender: Any?) {
        let pasteboard = NSPasteboard.general
        if let taker, taker.takes(pasteboard) { taker.take(pasteboard); return }
        super.paste(sender)
    }

    /// The field's fixing of the keyboard layout as you type, in prose (`MultilineField.layoutTyping`).
    weak var layoutTyping: FieldLayoutTyping?

    /// What's typed goes in here; a correction waiting for the word to end (the Mac's autocorrection) is made here too,
    /// as the space or stop after it goes in: it lights up (`MultilineField.lightsCorrections`). A space ending a word
    /// the layout fix is about to fix holds the Mac's correction back (`FieldLayoutTyping.inserting`).
    override func insertText(_ string: Any, replacementRange: NSRange) {
        let glow = layoutManager as? GlowingTextLayout
        let text = (string as? NSAttributedString)?.string ?? string as? String
        glow?.typing = text
        defer { glow?.typing = nil }
        guard let layoutTyping else { return super.insertText(string, replacementRange: replacementRange) }
        layoutTyping.inserting(text, in: self) { super.insertText(string, replacementRange: replacementRange) }
    }

    /// Spelling put right and text replaced as you type can come through here too: what they put in lights up. Never
    /// a word the layout fix just put right, whose check began before it.
    override func handleTextCheckingResults(_ results: [NSTextCheckingResult], forRange range: NSRange, types checkingTypes: NSTextCheckingTypes,
                                            options: [NSSpellChecker.OptionKey: Any] = [:], orthography: NSOrthography, wordCount: Int) {
        let glow = layoutManager as? GlowingTextLayout
        glow?.lightsEdits = true
        defer { glow?.lightsEdits = false }
        let kept = layoutTyping?.corrections(results, in: self) ?? results
        super.handleTextCheckingResults(kept, forRange: range, types: checkingTypes, options: options, orthography: orthography, wordCount: wordCount)
    }
}
