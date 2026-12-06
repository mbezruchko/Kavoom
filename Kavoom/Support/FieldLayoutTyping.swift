import AppKit

/// Fixing the keyboard layout as you type in Kavoom's own fields, the command bar, Find and the chat's (`LayoutAutoFix`):
/// the word before a space just typed, fixed in the field's editor once that keystroke is done, and lit as it goes in
/// where the editor draws that (`light`). The fix is a step of its own in the field's Undo, so ⌘Z takes it back as
/// Delete right after does; either way the layout switches back and the word stays as typed from then on.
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
    /// before it. `partial`: the word may not be finished (no space after it yet, typing only paused).
    func plan(for word: String, in text: String, gap: String = "", partial: Bool? = nil) -> LayoutAutoFix.Plan? {
        let available = layouts(), taken = exceptions
        return LayoutAutoFix.plan(preceding: String(text.dropLast(word.count + gap.count)), word: word, gap: gap,
                                  fix: LayoutFix.autoFix(word, layouts: available, exceptions: taken, partial: partial ?? gap.isEmpty),
                                  layouts: available, exceptions: taken)
    }

    /// Whether a space typed now, at the caret, would end a word this fixes: asked before the space goes in.
    func willFix(in editor: NSTextView) -> Bool {
        let caret = editor.selectedRange()
        guard isOn(), caret.length == 0, !editor.hasMarkedText(), editor.isEditable else { return false }
        let text = String((editor.string as NSString).substring(to: caret.location).suffix(80))
        let word = String(text.reversed().prefix { !$0.isWhitespace }.reversed())
        return !word.isEmpty && plan(for: word, in: text, partial: false) != nil
    }

    /// Puts in what's typed (`insert`, the editor's own `insertText`). A space ending a word this is about to fix to
    /// another layout goes in with the Mac's own correction (autocorrection, text replacement) held back: the word is
    /// the layout's to fix, and a guess at an English word put in its place would leave nothing to fix.
    func inserting(_ string: String?, in editor: NSTextView, _ insert: () -> Void) {
        guard string == " ", editor.isAutomaticSpellingCorrectionEnabled || editor.isAutomaticTextReplacementEnabled,
              willFix(in: editor) else { return insert() }
        let correcting = editor.isAutomaticSpellingCorrectionEnabled, replacing = editor.isAutomaticTextReplacementEnabled
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        defer {
            editor.isAutomaticSpellingCorrectionEnabled = correcting
            editor.isAutomaticTextReplacementEnabled = replacing
        }
        insert()
    }

    /// Of the Mac's corrections for `editor` (spelling, text replacement), those it may still make: none to the words
    /// just fixed, whose check began before the fix.
    func corrections(_ results: [NSTextCheckingResult], in editor: NSTextView) -> [NSTextCheckingResult] {
        guard let fix = lastFix, fix.editor === editor else { return results }
        let fixed = NSRange(location: fix.location, length: (fix.fixed as NSString).length)
        return results.filter { result in
            ![.correction, .replacement, .spelling].contains(result.resultType) || NSIntersectionRange(result.range, fixed).length == 0
        }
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
        guard let location = replace(typed, with: fixed, in: editor, lights: true) else { return false }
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
    /// Where it starts; nil if the text before the caret isn't that any more. `lights`: what goes in comes in lit, as
    /// a word put right does (`light`); a fix taken back doesn't.
    private func replace(_ expected: String, with replacement: String, in editor: NSTextView, lights: Bool = false) -> Int? {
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
        if lights { Self.light(NSRange(location: range.location, length: (replacement as NSString).length), in: editor) }
        return range.location
    }

    /// The characters in `range`, but for spaces at its ends, come in lit one after another, as a word put right does
    /// (`GlowingTextLayout`), in an editor that draws them so: a field's own (`GlowingFieldEditor`), the chat's. Not
    /// more than a correction puts in (`GlowingTextLayout.mostCorrected`): a text replacement can be a paragraph.
    static func light(_ range: NSRange, in editor: NSTextView) {
        // Asked for its layout manager, a TextKit 2 view would turn into a TextKit 1 one: only a TextKit 1 view is.
        guard range.length <= GlowingTextLayout.mostCorrected, editor.textLayoutManager == nil, let glow = editor.layoutManager as? GlowingTextLayout,
              NSMaxRange(range) <= (editor.string as NSString).length else { return }
        let text = (editor.string as NSString).substring(with: range) as NSString
        let letters = CharacterSet.whitespacesAndNewlines.inverted
        let first = text.rangeOfCharacter(from: letters), last = text.rangeOfCharacter(from: letters, options: .backwards)
        guard first.location != NSNotFound else { return }
        glow.light(NSRange(location: range.location + first.location, length: NSMaxRange(last) - first.location),
                   over: GlowingTextLayout.correctionSpread)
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
