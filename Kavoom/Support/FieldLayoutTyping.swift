import AppKit

/// Fixing the keyboard layout as you type in Kavoom's own fields, the command bar and Find (`LayoutAutoFix`): the
/// word before a space just typed, fixed in the field's editor once that keystroke is done. The fix is a step of its
/// own in the field's Undo, so ⌘Z takes it back as Delete right after does; either way the layout switches back and
/// the word stays as typed from then on.
@MainActor
final class FieldLayoutTyping: NSObject {
    /// Switches the Mac's layout, and says which one is on: the Mac's own, replaced in tests, which must never switch it.
    var switchLayout: @MainActor (String) -> Void = { KeyboardLayout.select($0) }
    var currentLayout: @MainActor () -> String? = { KeyboardLayout.currentID() }
    var layouts: @MainActor () -> [KeyboardLayout] = { KeyboardLayout.enabled }
    var isOn: @MainActor () -> Bool = { LayoutAutoFix.isOn }
    /// Where the words you took a fix back on are kept.
    var defaults = UserDefaults.standard

    /// The fix just made, while it can still be taken back: the next change to the field ends that.
    private(set) var lastFix: Fix?
    struct Fix {
        weak var editor: NSTextView?
        /// Where the fixed text starts, what it is now and what was typed.
        let location: Int
        let fixed: String
        let typed: String
        /// The words as typed, left alone from then on if it's taken back.
        let words: [String]
        let previousLayout: String?
    }
    /// The field's own change for a fix, which isn't a change of yours.
    private var applying = false
    /// The fix ⌘Z is taking back.
    private var undoing: Fix?

    override init() {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(undoWillChange), name: .NSUndoManagerWillUndoChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(undoDidChange), name: .NSUndoManagerDidUndoChange, object: nil)
    }

    /// The field's text changed: a space just typed ends a word, looked at once this keystroke is done. Any other
    /// change of yours keeps the last fix for good.
    func textDidChange(in editor: NSTextView) {
        guard !applying else { return }
        if editor.undoManager?.isUndoing != true { lastFix = nil }
        guard isOn(), let event = NSApp.currentEvent, event.type == .keyDown, event.characters == " ",
              event.modifierFlags.intersection([.command, .control, .option]).isEmpty, !editor.hasMarkedText() else { return }
        DispatchQueue.main.async { [weak self, weak editor] in
            MainActor.assumeIsolated {
                guard let self, let editor else { return }
                self.wordEnded(in: editor)
            }
        }
    }

    /// The words you took a fix back on: they stay as typed.
    var exceptions: Set<String> { LayoutAutoFix.exceptions(in: defaults) }

    /// Fixes the word before the space before the caret when it was typed in the wrong layout.
    @discardableResult
    func wordEnded(in editor: NSTextView) -> Bool {
        let caret = editor.selectedRange()
        guard caret.length == 0, !editor.hasMarkedText(), editor.isEditable else { return false }
        let text = String((editor.string as NSString).substring(to: caret.location).suffix(80))
        guard let found = LayoutAutoFix.lastWord(in: text), let plan = plan(for: found.word, in: text, gap: found.gap) else { return false }
        return fix(plan, in: editor)
    }

    /// The edit for `word`, ending `text` but for `gap` after it (`LayoutAutoFix.plan`): it fixed, with the short words
    /// before it.
    func plan(for word: String, in text: String, gap: String = "") -> LayoutAutoFix.Plan? {
        let available = layouts(), taken = exceptions
        return LayoutAutoFix.plan(preceding: String(text.dropLast(word.count + gap.count)), word: word, gap: gap,
                                  fix: LayoutFix.autoFix(word, layouts: available, exceptions: taken, partial: gap.isEmpty),
                                  layouts: available, exceptions: taken)
    }

    /// Makes the edit a plan says (`fix(_:to:words:with:in:)`).
    @discardableResult
    func fix(_ plan: LayoutAutoFix.Plan, in editor: NSTextView) -> Bool {
        fix(plan.expected, to: plan.replacement, words: plan.words, with: plan.conversion, in: editor)
    }

    /// Puts `fixed` in place of `typed`, the text right before the caret, as a step of its own in the field's Undo,
    /// and switches to the layout `conversion` reads it in. Delete or ⌘Z right after takes it back, and `words` (what
    /// was typed) stay as typed from then on. The command bar's pause in typing and Find use it too.
    @discardableResult
    func fix(_ typed: String, to fixed: String, words: [String]? = nil, with conversion: KeyboardLayout.Conversion, in editor: NSTextView) -> Bool {
        guard !editor.hasMarkedText() else { return false }
        let previous = currentLayout()
        guard let location = replace(typed, with: fixed, in: editor) else { return false }
        if previous != conversion.to.id { switchLayout(conversion.to.id) }
        lastFix = Fix(editor: editor, location: location, fixed: fixed, typed: typed, words: words ?? [typed],
                      previousLayout: previous ?? conversion.from.id)
        return true
    }

    /// Delete right after a fix puts the word back as typed instead of deleting. True: it did.
    func deleteBackward(in editor: NSTextView) -> Bool {
        guard let fix = lastFix, fix.editor === editor else { return false }
        lastFix = nil
        guard replace(fix.fixed, with: fix.typed, in: editor) != nil else { return false }
        tookBack(fix)
        return true
    }

    private func tookBack(_ fix: Fix) {
        if let previous = fix.previousLayout, currentLayout() != previous { switchLayout(previous) }
        for word in fix.words { LayoutAutoFix.addException(word, in: defaults) }
    }

    /// Replaces `expected`, right before the caret, as an edit of its own in the field's Undo, the caret after it.
    /// Where it starts; nil if the text before the caret isn't that any more.
    private func replace(_ expected: String, with replacement: String, in editor: NSTextView) -> Int? {
        let caret = editor.selectedRange()
        let length = (expected as NSString).length
        guard caret.length == 0, caret.location >= length else { return nil }
        let range = NSRange(location: caret.location - length, length: length)
        guard (editor.string as NSString).substring(with: range) == expected else { return nil }
        applying = true
        // A group of its own in Undo when it isn't inside one already, so ⌘Z takes back the fix and not the typing too.
        let undo = editor.undoManager, grouped = (undo?.groupingLevel ?? 1) == 0
        if grouped { undo?.beginUndoGrouping() }
        defer {
            if grouped { undo?.endUndoGrouping() }
            applying = false
        }
        editor.breakUndoCoalescing()
        guard editor.shouldChangeText(in: range, replacementString: replacement) else { return nil }
        editor.replaceCharacters(in: range, with: replacement)
        editor.didChangeText()
        editor.breakUndoCoalescing()
        editor.setSelectedRange(NSRange(location: range.location + (replacement as NSString).length, length: 0))
        return range.location
    }

    @objc private func undoWillChange(_ note: Notification) {
        guard let fix = lastFix, let editor = fix.editor, note.object as? UndoManager === editor.undoManager else { return }
        undoing = fix
        lastFix = nil
    }

    /// ⌘Z took the fix back: the caret goes back after what was typed, as it was, rather than on the word Undo selects.
    @objc private func undoDidChange(_ note: Notification) {
        guard let fix = undoing, let editor = fix.editor, note.object as? UndoManager === editor.undoManager else { return }
        undoing = nil
        let end = fix.location + (fix.typed as NSString).length
        if end <= (editor.string as NSString).length { editor.setSelectedRange(NSRange(location: end, length: 0)) }
        tookBack(fix)
        // Undo puts the text back without the field hearing of it: its owner (Find, the command bar) goes by what's
        // typed, so it's told, as typing tells it.
        editor.didChangeText()
    }
}
