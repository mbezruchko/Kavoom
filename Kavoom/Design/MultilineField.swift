import AppKit

/// A multiline plain text field (script arguments, JSON bodies) with `FilledField`'s look and smart quotes and dashes
/// off.
final class MultilineField: NSView, NSTextViewDelegate {
    private let scroll = NSScrollView()
    private let textView: FieldTextView
    private var responderWatch: NSKeyValueObservation?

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

    /// `font`: body by default (monospaced for code).
    init(text: String, font: NSFont = Tokens.Font.body()) {
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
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
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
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

    func textDidChange(_ notification: Notification) {
        needsLayout = true
        placeholderLabel.isHidden = placeholder.isEmpty || !textView.string.isEmpty
        onChange?(textView.string)
    }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.insertNewline(_:)),
           let flags = NSApp.currentEvent?.modifierFlags, flags.contains(.shift) || flags.contains(.option) {
            textView.insertNewlineIgnoringFieldEditor(nil)
            return true
        }
        return onCommand?(selector) ?? false
    }

    /// Focuses it once in a window.
    func focus() { window?.makeFirstResponder(textView) }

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
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = Tokens.Color.fieldFill.cgColor
            let ring = accent.withAlphaComponent(Tokens.Color.focusAlpha)
            layer?.borderColor = (isEditing ? ring : .clear).cgColor
        }
        // The caret and the selection in the same accent, never the system's blue.
        textView.insertionPointColor = accent
        textView.selectedTextAttributes = [.backgroundColor: accent.withAlphaComponent(Tokens.Color.textSelectionAlpha)]
    }

    override func layout() {
        super.layout()
        scroll.frame = bounds.insetBy(dx: 1.5, dy: 1.5)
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
}
