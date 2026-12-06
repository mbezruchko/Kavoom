import AppKit
import WebKit

/// Fixing the keyboard layout as you type in a page's fields (`LayoutAutoFix`): after a space, the word before it is
/// read from the page, checked here, and put back fixed by the page itself (`insertText`), so its editors and its Undo
/// see an ordinary edit. All of it after the key has gone to the page, so typing never waits; a word that changed in
/// the meantime is left as it is. Delete or ⌘Z right after takes the fix back. The word put right comes in lit over
/// the field (`lightSource`), as WebKit's own corrections there do (`correctionScript`).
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
                guard await replace(plan.expected, with: plan.replacement, lights: true) else { return false }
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
        let answer = try? await webView.runOwnScript(Self.helpers + Self.readBody, asFunction: true, arguments: ["accent": accent]) as? String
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

    /// `lights`: what goes in comes in lit over the field (`lightSource`), as a word put right does in Kavoom's own
    /// fields; a fix taken back doesn't.
    private func replace(_ expected: String, with replacement: String, lights: Bool = false) async -> Bool {
        guard let webView else { return false }
        let answer = try? await webView.runOwnScript(Self.helpers + Self.lightSource + Self.replaceBody, asFunction: true,
                                                     arguments: ["expected": expected, "replacement": replacement, "lights": lights,
                                                                 "accent": accent])
        return answer as? String == "done"
    }

    /// The space's accent, which a word put right lights up in on a light page (a dark one's light is white).
    private var accent: String {
        guard let webView else { return "" }
        var hex = ""
        webView.effectiveAppearance.performAsCurrentDrawingAppearance { hex = DarkPages.hex(Brand.Theme.for(webView).accent) }
        return hex
    }

    /// A word put right in a page's field comes in lit, as in Kavoom's own fields (`GlowingTextLayout`): each character
    /// up out of nothing to its brightest in 0.27 s, one after another over 0.12 s, with a soft halo (white where the
    /// field's text is light, the space's accent where it's dark), then down into the field's own color in 0.3 s.
    /// Drawn over the field, in a layer of Kavoom's own whose contents the page's styles don't reach, that takes no
    /// clicks and is gone in under a second; the field, its value and its layout are never touched.
    ///
    /// Where the characters are is measured. In a text field or text area, on a copy of it laid out as it is (its font,
    /// letter and word spacing, indent, padding, border, direction, how it wraps), placed and scaled as the field is
    /// (page zoom, a transform: `geometry`) and moved as its text is scrolled (`placed`); in rich text, on the text
    /// itself. Where it can't be (an editor that draws its own text, as Google Docs does), nothing is drawn.
    ///
    /// Styles are set one by one and the motion with Web Animations, which a page's Content Security Policy allows;
    /// nothing when the Mac reduces motion, nor for more than a few words (a paste isn't a word put right).
    static let lightSource = """
    const mnLight = (() => {
      const RISE = 270, SETTLE = 300, SPREAD = 120, MOST = 80;
      const quiet = (win) => { try { return win.matchMedia('(prefers-reduced-motion: reduce)').matches; } catch (e) { return true; } };
      const rgb = (hex) => {
        const m = /^#?([0-9a-f]{6})$/i.exec(hex || '');
        const n = m ? parseInt(m[1], 16) : 0x3478f6;
        return [n >> 16 & 255, n >> 8 & 255, n & 255];
      };
      const bright = (color) => {
        const [r = 0, g = 0, b = 0] = (String(color).match(/[\\d.]+/g) || []).map(Number);
        return (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255 > 0.6;
      };
      const px = (value) => parseFloat(value) || 0;
      const set = (el, styles) => { for (const name in styles) el.style.setProperty(name, styles[name], 'important'); };
      const layer = (doc) => {
        const host = doc.createElement('kavoom-light');
        set(host, { all: 'initial', position: 'fixed', left: '0', top: '0', width: '0', height: '0', 'z-index': '2147483647',
                    'pointer-events': 'none', display: 'block' });
        const root = host.attachShadow({ mode: 'closed' });
        doc.documentElement.appendChild(host);
        return { host, root };
      };
      const fonts = ['font-family', 'font-size', 'font-weight', 'font-style', 'font-stretch', 'font-variant', 'font-kerning',
                     'font-feature-settings', 'font-variation-settings', 'text-transform'];
      const sides = ['top', 'right', 'bottom', 'left'];
      const copied = [...fonts, 'direction', 'unicode-bidi', 'letter-spacing', 'word-spacing', 'text-indent', 'text-align', 'tab-size',
                      'line-height', ...sides.map((side) => 'border-' + side + '-width'), ...sides.map((side) => 'padding-' + side)];
      // Where a text field's text is laid out, from where it is on screen (`box`), its own size before any zoom or
      // transform (`size`) and its styles (`styles`, by name): the scale it's drawn at, the copy to measure on (its own
      // size, where the field is, scaled as it is) and the area its text shows in (inside its border).
      const geometry = (box, size, styles, single) => {
        const scale = size.width > 0 ? box.width / size.width : 1;
        const copy = { position: 'fixed', left: box.left + 'px', top: box.top + 'px', width: size.width + 'px', height: size.height + 'px',
                       'box-sizing': 'border-box', 'border-style': 'solid', 'border-color': 'transparent', margin: '0', overflow: 'hidden',
                       visibility: 'hidden', 'white-space': single ? 'pre' : 'pre-wrap', 'overflow-wrap': single ? 'normal' : 'break-word',
                       'transform-origin': '0 0', transform: scale !== 1 ? `scale(${scale})` : 'none' };
        for (const name of copied) if (styles[name] != null && styles[name] !== '') copy[name] = styles[name];
        if (single) {
          // A text field's one line sits in the middle of it, whatever its line height.
          const inner = size.height - px(styles['border-top-width']) - px(styles['border-bottom-width'])
            - px(styles['padding-top']) - px(styles['padding-bottom']);
          if (inner > 0) copy['line-height'] = inner + 'px';
        }
        const clip = { left: box.left + px(styles['border-left-width']) * scale, top: box.top + px(styles['border-top-width']) * scale,
                       width: box.width - (px(styles['border-left-width']) + px(styles['border-right-width'])) * scale,
                       height: box.height - (px(styles['border-top-width']) + px(styles['border-bottom-width'])) * scale };
        return { scale, copy, clip };
      };
      // A character measured on the copy, where the field shows it: moved as the field's text is scrolled.
      const placed = (rect, scroll, scale) => ({ left: rect.left - scroll.left * scale, top: rect.top - scroll.top * scale,
                                                 width: rect.width, height: rect.height });
      const stylesOf = (cs) => { const styles = {}; for (const name of copied) styles[name] = cs.getPropertyValue(name); return styles; };
      // Each character of a text field's value from start to end, where the field draws it.
      const inField = (el, start, end, root, shape) => {
        const doc = el.ownerDocument, copy = doc.createElement('div');
        set(copy, shape.copy);
        const value = el.value, marks = [];
        copy.append(value.slice(0, start));
        for (const ch of value.slice(start, end)) {
          const mark = doc.createElement('span');
          mark.textContent = ch;
          copy.append(mark);
          marks.push(mark);
        }
        copy.append(value.slice(end));
        root.appendChild(copy);
        const scroll = { left: el.scrollLeft, top: el.scrollTop };
        const boxes = marks.map((mark) => ({ ch: mark.textContent, ...placed(mark.getBoundingClientRect(), scroll, shape.scale) }));
        copy.remove();
        return boxes;
      };
      // Each character of a text node from start to end, where it's drawn.
      const inText = (node, start, end) => {
        const range = node.ownerDocument.createRange(), boxes = [];
        for (let i = start; i < end;) {
          const size = node.data.codePointAt(i) > 0xffff ? 2 : 1;
          range.setStart(node, i);
          range.setEnd(node, Math.min(end, i + size));
          const r = range.getBoundingClientRect();
          boxes.push({ ch: node.data.slice(i, i + size), left: r.left, top: r.top, width: r.width, height: r.height });
          i += size;
        }
        return boxes;
      };
      // The characters lit, over `clip` (the field), in the style `cs` draws them in at `scale`: where each is, or null.
      const draw = (doc, cs, clip, scale, measure, accent) => {
        const { host, root } = layer(doc);
        const boxes = measure(root).filter((box) => box.width > 0 && box.height > 0 && !/\\s/.test(box.ch));
        if (!boxes.length) { host.remove(); return null; }
        const color = cs.getPropertyValue('color'), dark = bright(color);
        const [r, g, b] = dark ? [255, 255, 255] : rgb(accent);
        const hot = `rgb(${r}, ${g}, ${b})`, size = (px(cs.getPropertyValue('font-size')) || 13) * scale, blur = size * 0.42;
        const halo = (heat) => `0 0 ${blur}px rgba(${r}, ${g}, ${b}, ${heat * (dark ? 0.55 : 0.3)}), ` +
                               `0 0 ${blur / 3}px rgba(${r}, ${g}, ${b}, ${heat * (dark ? 0.9 : 0.45)})`;
        const frame = doc.createElement('div');
        set(frame, { position: 'fixed', left: clip.left + 'px', top: clip.top + 'px', width: Math.max(0, clip.width) + 'px',
                     height: Math.max(0, clip.height) + 'px', overflow: 'hidden', margin: '0', padding: '0' });
        root.appendChild(frame);
        const step = SPREAD / boxes.length;
        boxes.forEach((box, index) => {
          const mark = doc.createElement('span');
          const styles = { position: 'absolute', left: (box.left - clip.left) + 'px', top: (box.top - clip.top) + 'px',
                           height: box.height + 'px', 'line-height': box.height + 'px', 'white-space': 'pre', margin: '0', padding: '0',
                           color: hot, opacity: '0' };
          for (const name of fonts) styles[name] = cs.getPropertyValue(name);
          styles['font-size'] = size + 'px';
          set(mark, styles);
          mark.textContent = box.ch;
          frame.appendChild(mark);
          mark.animate([
            { opacity: 0, color: hot, textShadow: halo(1), easing: 'cubic-bezier(0.25, 0.6, 0.45, 1)' },
            { opacity: 1, color: hot, textShadow: halo(1), offset: RISE / (RISE + SETTLE), easing: 'ease-in-out' },
            { opacity: 1, color, textShadow: halo(0), offset: 0.92 },
            { opacity: 0, color, textShadow: halo(0) },
          ], { duration: RISE + SETTLE, delay: index * step, fill: 'both' });
        });
        doc.defaultView.setTimeout(() => host.remove(), RISE + SETTLE + SPREAD + 100);
        return boxes;
      };
      const ready = (doc, length) => length > 0 && length <= MOST && doc.documentElement && !quiet(doc.defaultView);
      // The scale an element is drawn at: page zoom, a transform.
      const scaleOf = (el) => { const width = el.offsetWidth; return width > 0 ? el.getBoundingClientRect().width / width : 1; };
      return {
        geometry,
        placed,
        // Characters start to end of a text field or text area's value: where each was lit, or null.
        field(el, start, end, accent) {
          const doc = el.ownerDocument;
          if (!ready(doc, end - start)) return null;
          const cs = doc.defaultView.getComputedStyle(el), box = el.getBoundingClientRect();
          const shape = geometry(box, { width: el.offsetWidth, height: el.offsetHeight }, stylesOf(cs), el.tagName === 'INPUT');
          return draw(doc, cs, shape.clip, shape.scale, (root) => inField(el, start, end, root, shape), accent);
        },
        // Characters start to end of a text node in rich text (`holder`: the field it's in): where each was lit, or null.
        text(node, start, end, holder, accent) {
          const doc = node.ownerDocument, parent = node.parentElement;
          if (!ready(doc, end - start) || !parent) return null;
          return draw(doc, doc.defaultView.getComputedStyle(parent), (holder || parent).getBoundingClientRect(), scaleOf(parent),
                      () => inText(node, start, end), accent);
        },
        // Where `after` differs from `before`: start and end in `after`, null when they're the same.
        changed(before, after) {
          let start = 0;
          while (start < before.length && start < after.length && before[start] === after[start]) start++;
          let end = 0;
          while (end < before.length - start && end < after.length - start && before[before.length - 1 - end] === after[after.length - 1 - end]) end++;
          return after.length - end > start ? [start, after.length - end] : null;
        },
      };
    })();

    """

    /// WebKit's own corrections in a page's fields (autocorrection, a text replacement: an `insertReplacementText` edit)
    /// light up the same way (`lightSource`). In every frame, in Kavoom's world, which the page's scripts can't see,
    /// hearing only edits the person made (`isTrusted`), in a field in the page or in a component's own (an open shadow
    /// root); never in a password or code field. On a light page it's in the accent the last layout fix there brought
    /// (`readBody`), or the system's blue before one.
    ///
    /// `__kavoomLightReplaced(target, start, end)`, in Kavoom's world, lights characters start to end of a field's value
    /// (`target` a text field or text area), of a text node, or of an element's first text: for trying it on a page. In
    /// a debug build a `kavoom-light-replaced` event sent to a field from the page lights its selected text.
    static let correctionScript = WKUserScript(source: """
    (() => {
      if (globalThis.__mnCorrectionLight) return;
      globalThis.__mnCorrectionLight = true;
      \(lightSource)
      const before = new WeakMap();
      const fieldOf = (el) => el && (el.tagName === 'TEXTAREA' || (el.tagName === 'INPUT' && /^(text|search)$/i.test(el.type || 'text')));
      const left = (el) => !el || !el.closest || el.closest('input[type=password], code, pre, .cm-editor, .CodeMirror, .monaco-editor, .ace_editor');
      // The field itself, when the edit is in a component's own (an open shadow root) and the event names the component.
      const origin = (event) => (event.composedPath && event.composedPath()[0]) || event.target;
      const accent = () => globalThis.__mnLightAccent;
      const textIn = (el) => el.nodeType === Node.TEXT_NODE ? el
        : el.ownerDocument.createTreeWalker(el, NodeFilter.SHOW_TEXT).nextNode();
      globalThis.__kavoomLightReplaced = (target, start, end) => {
        if (!target) return null;
        if (fieldOf(target)) return mnLight.field(target, start, end, accent());
        const node = textIn(target);
        return node ? mnLight.text(node, start, end, target.nodeType === Node.ELEMENT_NODE ? target : null, accent()) : null;
      };
      addEventListener('beforeinput', (event) => {
        const el = origin(event);
        if (!event.isTrusted || event.inputType !== 'insertReplacementText' || left(el)) return;
        if (fieldOf(el)) { before.set(el, el.value); return; }
        const range = event.getTargetRanges ? event.getTargetRanges()[0] : null;
        if (range && range.startContainer === range.endContainer && range.startContainer.nodeType === Node.TEXT_NODE) {
          before.set(el, { node: range.startContainer, data: range.startContainer.data });
        }
      }, true);
      addEventListener('input', (event) => {
        const el = origin(event), was = before.get(el);
        before.delete(el);
        if (!event.isTrusted || event.inputType !== 'insertReplacementText' || was == null) return;
        try {
          if (typeof was === 'string') {
            const span = mnLight.changed(was, el.value);
            if (span) mnLight.field(el, span[0], span[1], accent());
          } else if (was.node.isConnected) {
            const span = mnLight.changed(was.data, was.node.data);
            if (span) mnLight.text(was.node, span[0], span[1], el, accent());
          }
        } catch (e) {}
      }, true);
      \(debugLightTrigger)
    })();
    """, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .defaultClient)

    /// In a debug build, `kavoom-light-replaced` sent to a field from the page (`js` in Kavoom Dev) lights what's selected
    /// in it, or `detail.start` to `detail.end`.
    #if DEBUG
    private static let debugLightTrigger = """
    addEventListener('kavoom-light-replaced', (event) => {
      const el = origin(event), detail = event.detail || {};
      if (fieldOf(el)) {
        const start = detail.start != null ? detail.start : el.selectionStart, end = detail.end != null ? detail.end : el.selectionEnd;
        globalThis.__kavoomLightReplaced(el, start, end);
        return;
      }
      const sel = el.ownerDocument.getSelection();
      if (sel && sel.rangeCount && sel.anchorNode === sel.focusNode && sel.anchorNode.nodeType === Node.TEXT_NODE) {
        globalThis.__kavoomLightReplaced(sel.anchorNode, Math.min(sel.anchorOffset, sel.focusOffset), Math.max(sel.anchorOffset, sel.focusOffset));
      }
    }, true);
    """
    #else
    private static let debugLightTrigger = ""
    #endif

    /// The field typed in and whether it's one to fix in: the selection a caret, in a text field, a text area or rich
    /// text, in the page, a same-site frame or a component's own fields (an open shadow root), none of those it's never
    /// done in. A field that turned spelling off is fine: search boxes do (YouTube's,
    /// Google's), and code editors are known by what they are. Rich text with no text at the caret (an empty field,
    /// Docs' hidden one) has none before it.
    private static let helpers = """
    const target = () => {
      let doc = document, el = doc.activeElement;
      // Into same-site frames, and into a component's own field (an open shadow root's).
      for (;;) {
        if (el && (el.tagName === 'IFRAME' || el.tagName === 'FRAME')) {
          try { doc = el.contentDocument; el = doc && doc.activeElement; } catch (e) { return null; }
        } else if (el && el.shadowRoot && el.shadowRoot.activeElement) {
          el = el.shadowRoot.activeElement;
        } else break;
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

    /// Also leaves the space's accent where the page's own corrections light up in it (`correctionScript`).
    private static let readBody = """
    globalThis.__mnLightAccent = accent;
    const t = target();
    return t ? t.before.slice(-80) : null;
    """

    private static let replaceBody = """
    const t = target();
    if (!t || !t.node && !t.field || !t.before.endsWith(expected)) return 'changed';
    globalThis.__mnLightAccent = accent;
    const start = t.caret - expected.length;
    if (t.field) t.el.setSelectionRange(start, t.caret);
    else t.doc.getSelection().setBaseAndExtent(t.node, start, t.node, t.caret);
    if (!t.doc.execCommand('insertText', false, replacement)) return 'none';
    if (lights) {
      try {
        const end = start + replacement.length;
        if (t.field) {
          if (t.el.value.slice(start, end) === replacement) mnLight.field(t.el, start, end, accent);
        } else {
          const sel = t.doc.getSelection(), node = sel.focusNode, at = sel.focusOffset;
          if (node && node.nodeType === Node.TEXT_NODE && at >= replacement.length && node.data.slice(at - replacement.length, at) === replacement) {
            mnLight.text(node, at - replacement.length, at, t.el, accent);
          }
        }
      } catch (e) {}
    }
    return 'done';
    """
}
