import AppKit
import WebKit

/// Text typed into a page's field with the wrong keyboard layout on (`LayoutFix`), fixed only when you ask: Edit ›
/// Transformations › Fix Keyboard Layout, or Fix Layout in the field's right-click menu. Never on its own, and never
/// in a password field. The page makes the change itself, as typing would (`insertText`), so its own Undo and its
/// editors (React's fields, rich text) see an ordinary edit rather than a value set behind their backs.
enum PageLayoutFix {
    /// The text a fix would change in the field you're typing in: the selection, or with none, the word before the
    /// caret. Nil outside a text field, with nothing there, and in a password field, which is never read.
    static func read(in webView: WKWebView) async -> String? {
        try? await webView.runOwnScript(helpers + readBody, asFunction: true) as? String
    }

    /// Puts `replacement` where `expected` is, if it's still there (the selection, or the word before the caret) and the
    /// field isn't a password field. The caret ends up after it, past any spaces it had after it.
    @discardableResult
    static func replace(_ expected: String, with replacement: String, in webView: WKWebView) async -> Bool {
        let answer = try? await webView.runOwnScript(helpers + replaceBody, asFunction: true, arguments: ["expected": expected, "replacement": replacement])
        return answer as? String == "done"
    }

    /// Fix Keyboard Layout: the selection, or the word before the caret, retyped with the other layout's keys. Asked
    /// for, so it's done even where nothing says the text is wrong ("hello" becomes "руддщ", and back again): the
    /// reading that's real words when there is one, else the first other layout's.
    @discardableResult
    static func fix(in webView: WKWebView, layouts: [KeyboardLayout] = KeyboardLayout.enabled) async -> Bool {
        guard let text = await read(in: webView), let fixed = fixed(text, layouts: layouts) else { return false }
        return await replace(text, with: fixed, in: webView)
    }

    /// What `text` becomes in the other layout, its spaces kept: the reading that's real words, or the first one.
    static func fixed(_ text: String, layouts: [KeyboardLayout] = KeyboardLayout.enabled) -> String? {
        let core = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !core.isEmpty, core.count <= LayoutFix.maxLength,
              let converted = LayoutFix.guesses(for: core, partial: false, layouts: layouts).first(where: \.readsFine)?.text
                ?? KeyboardLayout.conversions(of: core, among: layouts).first?.text else { return nil }
        let leading = text.prefix { $0.isWhitespace }, trailing = String(text.reversed().prefix { $0.isWhitespace }.reversed())
        return leading + converted + trailing
    }

    /// The menu's offer for a selection or a misspelled word: only when the other layout's reading is real words and
    /// what's there isn't (`LayoutFix`).
    static func offer(for text: String, layouts: [KeyboardLayout] = KeyboardLayout.enabled) -> String? {
        guard let guess = LayoutFix.guesses(for: text, partial: false, layouts: layouts).first, guess.readsFine else { return nil }
        return guess.text
    }

    /// The field typed in, through same-site frames; a password field, by its type or what it says it's for (one
    /// whose Show button made it plain text still asks for a current or new password).
    private static let helpers = """
    const target = () => {
      let doc = document, el = doc.activeElement;
      while (el && (el.tagName === 'IFRAME' || el.tagName === 'FRAME')) {
        try { doc = el.contentDocument; el = doc && doc.activeElement; } catch (e) { return null; }
      }
      if (!el || !doc) return null;
      const field = el.tagName === 'TEXTAREA' || (el.tagName === 'INPUT' && /^(text|search|url|tel|password)$/i.test(el.type || 'text'));
      if (!field && !el.isContentEditable) return null;
      return { doc, el, field };
    };
    const secret = (el) => {
      const type = ((el.getAttribute && el.getAttribute('type')) || el.type || '').toLowerCase();
      const purpose = ((el.getAttribute && el.getAttribute('autocomplete')) || '').toLowerCase();
      if (type === 'password' || (el.type || '').toLowerCase() === 'password' || /\\b(current|new)-password\\b/.test(purpose)) return true;
      const holder = el.closest && el.closest('input[type=password], [autocomplete~="current-password"], [autocomplete~="new-password"]');
      return !!holder;
    };
    const wordBefore = (text) => text.match(/(\\S+)(\\s*)$/u);

    """

    private static let readBody = """
    const t = target();
    if (!t) return null;
    if (secret(t.el)) return null;
    if (t.field) {
      const s = t.el.selectionStart, e = t.el.selectionEnd;
      if (s == null || e == null) return null;
      if (s !== e) return t.el.value.slice(s, e);
      const m = wordBefore(t.el.value.slice(0, s));
      return m ? m[1] : null;
    }
    const sel = t.doc.getSelection();
    if (!sel || sel.rangeCount === 0) return null;
    if (!sel.isCollapsed) return sel.toString();
    const node = sel.focusNode;
    if (!node || node.nodeType !== Node.TEXT_NODE) return null;
    const m = wordBefore(node.data.slice(0, sel.focusOffset));
    return m ? m[1] : null;
    """

    private static let replaceBody = """
    const t = target();
    if (!t) return 'none';
    if (secret(t.el)) return 'password';
    let after = 0;
    if (t.field) {
      const el = t.el;
      let s = el.selectionStart, e = el.selectionEnd;
      if (s == null || e == null || el.readOnly || el.disabled) return 'none';
      if (s === e) {
        const m = wordBefore(el.value.slice(0, s));
        if (!m) return 'none';
        after = m[2].length;
        e = s - after;
        s = e - m[1].length;
        el.setSelectionRange(s, e);
      }
      if (el.value.slice(s, e) !== expected) return 'changed';
      if (!t.doc.execCommand('insertText', false, replacement)) return 'none';
      if (after) { const p = el.selectionEnd + after; el.setSelectionRange(p, p); }
      return 'done';
    }
    const sel = t.doc.getSelection();
    if (!sel || sel.rangeCount === 0) return 'none';
    if (sel.isCollapsed) {
      const node = sel.focusNode, offset = sel.focusOffset;
      if (!node || node.nodeType !== Node.TEXT_NODE) return 'none';
      const m = wordBefore(node.data.slice(0, offset));
      if (!m) return 'none';
      after = m[2].length;
      const end = offset - after;
      sel.setBaseAndExtent(node, end - m[1].length, node, end);
    }
    if (sel.toString() !== expected) return 'changed';
    if (!t.doc.execCommand('insertText', false, replacement)) return 'none';
    for (let i = 0; i < after; i++) sel.modify('move', 'forward', 'character');
    return 'done';
    """
}
