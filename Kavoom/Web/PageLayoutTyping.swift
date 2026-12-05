import AppKit
import WebKit

/// Fixing the keyboard layout as you type in a page's fields (`LayoutAutoFix`): after a space, the word before it is
/// read from the page, checked here, and put back fixed by the page itself (`insertText`), so its editors and its Undo
/// see an ordinary edit. All of it after the key has gone to the page, so typing never waits; a word that changed in
/// the meantime is left as it is. Delete or ⌘Z right after takes the fix back.
///
/// Some editors don't keep what you type where it can be read: Google Docs draws its page itself and takes the keys
/// in a hidden field it empties after each one. There the word is what the keys typed since the last space, as Punto
/// Switcher knows it, and it's retyped as keys would: Delete for each character and the space, then the fixed word.
///
/// Never in a password field, an e-mail, address or number field, a code editor (CodeMirror, Monaco, Ace), or code
/// and preformatted text.
@MainActor
final class PageLayoutTyping {
    private weak var webView: WKWebView?
    /// Switches the Mac's layout, and says which one is on: the Mac's own, replaced in tests, which must never switch it.
    var switchLayout: @MainActor (String) -> Void = { KeyboardLayout.select($0) }
    var currentLayout: @MainActor () -> String? = { KeyboardLayout.currentID() }
    var layouts: @MainActor () -> [KeyboardLayout] = { KeyboardLayout.enabled }
    var isOn: @MainActor () -> Bool = { LayoutAutoFix.isOn }
    /// Where the words you took a fix back on are kept.
    var defaults = UserDefaults.standard
    /// Off in a private window: a word taken back there is kept only until Kavoom quits, as nothing else is kept.
    var keepsWordsTakenBack = true
    private static var wordsTakenBackPrivately: Set<String> = []

    /// The fix just made, while the next key may still take it back.
    private(set) var lastFix: Fix?
    struct Fix {
        /// What the page now has before the caret, and what it had.
        let fixed: String
        let typed: String
        /// The words as typed, left alone from then on if it's taken back.
        let words: [String]
        /// The layout that was on before the switch.
        let previousLayout: String?
        /// Retyped with keys (`retype`), as the page couldn't be read: it's taken back the same way.
        var byKeys = false
        let at = Date()

        /// Still Delete's to take back: it can't tell the text is still there before the key is used up, so not for long.
        var isFresh: Bool { Date().timeIntervalSince(at) < 5 }
    }
    /// Words waiting to be looked at, each with what's been typed since its space: the page has that after the
    /// space once every key has reached it.
    private var waiting: [WaitingWord] = []
    final class WaitingWord {
        var typedSince = ""
        /// A key that isn't typing (an arrow, Delete, a shortcut) came since: the text isn't known any more.
        var isLost = false
        /// What the keys typed up to the space, for a page whose field doesn't keep it (`typedText`).
        let typedText: String?
        init(typedText: String? = nil) { self.typedText = typedText }
    }
    /// What the keys have typed since they started over, Delete taking the last character off: nil when Delete went
    /// past its start, until something starts it over. A click, a move, Return, a shortcut or an input method does.
    private var typedText: String? = ""

    init(webView: WKWebView) { self.webView = webView }

    /// A key on its way to the page. Delete right after a fix takes the fix back instead (true: the key is used up);
    /// any other key means the fix stays.
    func keyDown(_ event: NSEvent) -> Bool {
        guard let fix = lastFix, fix.isFresh else { lastFix = nil; return false }
        lastFix = nil
        guard event.keyCode == 51, event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty else { return false }
        Task { await takeBack(fix) }
        return true
    }

    /// ⌘Z right after a fix takes it back, as Delete does. Other keys aren't this one's.
    func undoKey(_ event: NSEvent) -> Bool {
        guard lastFix?.isFresh == true, event.type == .keyDown, event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command,
              Self.isZ(event), let fix = lastFix else { return false }
        lastFix = nil
        Task { await takeBack(fix) }
        return true
    }

    /// The Z key, whatever layout is on: by its letter in a Latin one ("z" is where Y is on a German keyboard), by its
    /// place otherwise.
    private static func isZ(_ event: NSEvent) -> Bool {
        guard let letter = event.charactersIgnoringModifiers?.lowercased(), !letter.isEmpty else { return false }
        return letter == "z" || (event.keyCode == 6 && !letter.unicodeScalars.allSatisfy(\.isASCII))
    }

    /// A click in the page, a shortcut, the page getting the keyboard back: the caret may be anywhere now, so Delete is
    /// Delete again, and what's typed next is a new word.
    func startOver() {
        lastFix = nil
        typedText = ""
        waiting.forEach { $0.isLost = true }
        waiting.removeAll()
    }

    /// A key that went to the page: a space (not while an input method composes) ends a word, which is looked at.
    func keyTyped(_ event: NSEvent, composing: Bool) {
        let characters = event.characters ?? ""
        let typing = !composing && event.modifierFlags.intersection([.command, .control]).isEmpty && !characters.isEmpty
            && characters.unicodeScalars.allSatisfy { $0.value >= 0x20 && $0.value != 0x7F && !(0xF700...0xF8FF).contains($0.value) }
        let deleting = event.keyCode == 51 && event.modifierFlags.intersection([.command, .control, .option]).isEmpty
        let typedBefore = typedText
        if typing {
            waiting.forEach { $0.typedSince += characters }
            // Only the last few words matter (the one finished and the short ones before it).
            typedText = typedText.map { String(($0 + characters).suffix(80)) }
        } else {
            waiting.forEach { $0.isLost = true }
            waiting.removeAll()
            typedText = deleting ? typedText.flatMap { $0.isEmpty ? nil : String($0.dropLast()) } : ""
        }
        guard typing, characters == " ", event.modifierFlags.intersection(.option).isEmpty, isOn() else { return }
        let word = WaitingWord(typedText: typedBefore)
        waiting.append(word)
        Task {
            await wordEnded(word)
            waiting.removeAll { $0 === word }
        }
    }

    /// Looks at the word before the space just typed, and fixes it when it was typed in the wrong layout. The space
    /// may not have reached the page yet when this asks (keys queue up while a page is busy): it asks again shortly.
    /// A field that doesn't keep what was typed (Docs' hidden one) gets the word its keys typed, retyped (`retype`):
    /// only once it's been asked three times and has stayed the same, so it isn't a busy page's field still catching
    /// up, and only with no key typed since. One or the other for each space, never both.
    @discardableResult
    func wordEnded(_ waiting: WaitingWord = WaitingWord()) async -> Bool {
        var earlier: String?
        for attempt in 0..<3 {
            if attempt > 0 { try? await Task.sleep(for: .milliseconds(40)) }
            guard !waiting.isLost, let before = await fieldText() else { return false }
            if let found = LayoutAutoFix.lastWord(in: before, tail: waiting.typedSince) {
                guard let plan = plan(for: found, in: before) else { return false }
                let previous = currentLayout()
                guard await replace(plan.expected, with: plan.replacement) else { return false }
                switchLayout(to: plan, from: previous)
                lastFix = Fix(fixed: plan.replacement, typed: plan.expected, words: plan.words, previousLayout: previous ?? plan.conversion.from.id)
                return true
            }
            if attempt == 2, before == earlier, let typed = waiting.typedText, let found = LayoutAutoFix.lastWord(in: typed + " "),
               !before.contains(found.word), waiting.typedSince.isEmpty {
                return retype(found, in: typed + " ")
            }
            earlier = before
        }
        return false
    }

    private var exceptions: Set<String> { LayoutAutoFix.exceptions(in: defaults).union(Self.wordsTakenBackPrivately) }

    /// The edit for the word a space finished in `text` (`LayoutAutoFix.plan`): it fixed, with the short words before it.
    private func plan(for found: (word: String, gap: String, tail: String), in text: String) -> LayoutAutoFix.Plan? {
        let available = layouts(), taken = exceptions
        let preceding = String(text.dropLast(found.word.count + found.gap.count + found.tail.count))
        return LayoutAutoFix.plan(preceding: preceding, word: found.word, gap: found.gap, tail: found.tail,
                                  fix: LayoutFix.autoFix(found.word, layouts: available, exceptions: taken), layouts: available, exceptions: taken)
    }

    /// The layout the fix is in, unless it's on already (the short words before a word typed after switching by hand).
    private func switchLayout(to plan: LayoutAutoFix.Plan, from previous: String?) {
        if previous != plan.conversion.to.id { switchLayout(plan.conversion.to.id) }
    }

    /// The text before the caret in the field being typed in, through same-site frames; nil when there's no field to
    /// fix in (none, another site's frame, a password field, a code editor), or when the page doesn't answer quickly.
    private func fieldText() async -> String? {
        guard let webView else { return nil }
        let asked = Date()
        let answer = try? await webView.runOwnScript(Self.helpers + Self.readBody, asFunction: true) as? String
        return Date().timeIntervalSince(asked) < 0.5 ? answer : nil
    }

    /// The word its keys typed, fixed by typing again: Delete for each character of it, the short words before it
    /// that go with it and the space after it, then all of it fixed, sent to the page as its own text input, in order
    /// after the space.
    private func retype(_ found: (word: String, gap: String, tail: String), in typed: String) -> Bool {
        guard let plan = plan(for: found, in: typed), let input = textInput else { return false }
        let previous = currentLayout()
        Self.type(plan.replacement, over: plan.expected.count, in: input)
        switchLayout(to: plan, from: previous)
        lastFix = Fix(fixed: plan.replacement, typed: plan.expected, words: plan.words, previousLayout: previous ?? plan.conversion.from.id, byKeys: true)
        return true
    }

    private var textInput: NSTextInputClient? { webView.flatMap { $0 as NSView as? NSTextInputClient } }

    private static func type(_ text: String, over count: Int, in input: NSTextInputClient) {
        for _ in 0..<count { input.doCommand(by: #selector(NSResponder.deleteBackward(_:))) }
        input.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
    }

    /// Puts the word back as typed, the layout back as it was, and keeps the word from being fixed again.
    @discardableResult
    func takeBack(_ fix: Fix) async -> Bool {
        if fix.byKeys, let input = textInput {
            Self.type(fix.typed, over: fix.fixed.count, in: input)
        } else {
            guard await replace(fix.fixed, with: fix.typed) else { return false }
        }
        if let previous = fix.previousLayout, currentLayout() != previous { switchLayout(previous) }
        for word in fix.words {
            if keepsWordsTakenBack { LayoutAutoFix.addException(word, in: defaults) } else { Self.wordsTakenBackPrivately.insert(word.lowercased()) }
        }
        return true
    }

    private func replace(_ expected: String, with replacement: String) async -> Bool {
        guard let webView else { return false }
        let answer = try? await webView.runOwnScript(Self.helpers + Self.replaceBody, asFunction: true,
                                                     arguments: ["expected": expected, "replacement": replacement])
        return answer as? String == "done"
    }

    /// The field typed in and whether it's one to fix in: the selection a caret, in a text field, a text area or rich
    /// text, none of those it's never done in. A field that turned spelling off is fine: search boxes do (YouTube's,
    /// Google's), and code editors are known by what they are. Rich text with no text at the caret (an empty field,
    /// Docs' hidden one) has none before it.
    private static let helpers = """
    const target = () => {
      let doc = document, el = doc.activeElement;
      while (el && (el.tagName === 'IFRAME' || el.tagName === 'FRAME')) {
        try { doc = el.contentDocument; el = doc && doc.activeElement; } catch (e) { return null; }
      }
      if (!el || !doc) return null;
      const field = el.tagName === 'TEXTAREA' || (el.tagName === 'INPUT' && /^(text|search)$/i.test(el.type || 'text'));
      if (!field && !el.isContentEditable) return null;
      if (el.readOnly || el.disabled) return null;
      const attr = (name) => ((el.getAttribute && el.getAttribute(name)) || '').toLowerCase();
      if (/password|username|email|one-time-code|^cc-|\\btel\\b|\\burl\\b/.test(attr('autocomplete'))) return null;
      if (/^(none|numeric|decimal|tel|email|url)$/.test(attr('inputmode'))) return null;
      if (el.closest && el.closest('input[type=password], .cm-editor, .cm-content, .CodeMirror, .monaco-editor, .ace_editor, code, pre')) return null;
      if (field) {
        if (el.selectionStart == null || el.selectionStart !== el.selectionEnd) return null;
        return { doc, el, field, caret: el.selectionStart, before: el.value.slice(0, el.selectionStart) };
      }
      const sel = doc.getSelection();
      if (!sel || sel.rangeCount === 0 || !sel.isCollapsed) return null;
      let node = sel.focusNode, caret = sel.focusOffset;
      if (!node) return null;
      // The caret right after a text rather than in it ("ghbdtn |" at the end of a paragraph): that text.
      if (node.nodeType !== Node.TEXT_NODE && caret > 0 && node.childNodes[caret - 1] && node.childNodes[caret - 1].nodeType === Node.TEXT_NODE) {
        node = node.childNodes[caret - 1];
        caret = node.data.length;
      }
      const holder = node.nodeType === Node.TEXT_NODE ? node.parentElement : node;
      if (holder && holder.closest('code, pre, .cm-editor, .monaco-editor, .ace_editor')) return null;
      if (node.nodeType !== Node.TEXT_NODE) return { doc, el, field, node: null, caret: 0, before: '' };
      return { doc, el, field, node, caret, before: node.data.slice(0, caret) };
    };

    """

    private static let readBody = """
    const t = target();
    return t ? t.before.slice(-80) : null;
    """

    private static let replaceBody = """
    const t = target();
    if (!t || !t.node && !t.field || !t.before.endsWith(expected)) return 'changed';
    const start = t.caret - expected.length;
    if (t.field) t.el.setSelectionRange(start, t.caret);
    else t.doc.getSelection().setBaseAndExtent(t.node, start, t.node, t.caret);
    if (!t.doc.execCommand('insertText', false, replacement)) return 'none';
    return 'done';
    """
}
