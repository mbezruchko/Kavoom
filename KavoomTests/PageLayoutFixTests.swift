import AppKit
import Foundation
import Testing
import WebKit
@testable import Kavoom

/// Fixing text typed into a page's field with the wrong keyboard layout on, when you ask: the page makes the edit
/// itself, as typing would, and a password field is never read or changed.
@MainActor
struct PageLayoutFixTests {
    /// Read in the test, on the main thread: Text Input Sources insist on it.
    private var layouts: [KeyboardLayout] { KeyboardLayout.installed(["com.apple.keylayout.ABC", "com.apple.keylayout.Russian"]) }

    private final class Loading: NSObject, WKNavigationDelegate {
        var done: CheckedContinuation<Void, Never>?
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { done?.resume(); done = nil }
    }

    /// A page with `body`, its first field focused with the caret at the end (or `select` selected); every input
    /// event the page hears is counted in its own world.
    private func page(_ body: String, select: (start: Int, end: Int)? = nil) async -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.preferences.inactiveSchedulingPolicy = .none
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 600, height: 400), configuration: configuration)
        let loading = Loading()
        webView.navigationDelegate = loading
        await withCheckedContinuation { done in
            loading.done = done
            webView.loadHTMLString("<html><body>\(body)<script>window.inputs = []; document.addEventListener('input', e => inputs.push(e.inputType), true)</script></body></html>",
                                   baseURL: URL(string: "https://layout-fix.test"))
        }
        withExtendedLifetime(loading) {}
        let range = select.map { "[\($0.start), \($0.end)]" } ?? "null"
        _ = try? await webView.evaluateJavaScript("""
        (() => {
          const el = document.querySelector('input, textarea, [contenteditable]');
          el.focus();
          const range = \(range);
          if (el.isContentEditable) {
            const text = el.firstChild, r = document.createRange();
            if (range) { r.setStart(text, range[0]); r.setEnd(text, range[1]); } else { r.setStart(text, text.length); r.collapse(true); }
            getSelection().removeAllRanges(); getSelection().addRange(r);
          } else if (range) { el.setSelectionRange(range[0], range[1]); } else { el.setSelectionRange(el.value.length, el.value.length); }
          return true;
        })()
        """)
        return webView
    }

    private func value(_ webView: WKWebView) async -> String? {
        try? await webView.evaluateJavaScript("(() => { const el = document.querySelector('input, textarea, [contenteditable]'); return el.isContentEditable ? el.textContent : el.value })()") as? String
    }

    private func caret(_ webView: WKWebView) async -> Int? {
        try? await webView.evaluateJavaScript("document.querySelector('input, textarea').selectionEnd") as? Int
    }

    @Test func theWordBeforeTheCaretIsFixed() async throws {
        let webView = await page("<input value=\"ghbdtn\">")
        #expect(await PageLayoutFix.read(in: webView) == "ghbdtn")
        #expect(await PageLayoutFix.fix(in: webView, layouts: layouts))
        #expect(await value(webView) == "привет")
        // An ordinary edit, as typing makes: the page heard it.
        #expect(try await webView.evaluateJavaScript("inputs.join()") as? String == "insertText")
    }

    @Test func spacesAfterTheWordStayWithTheCaretPastThem() async {
        let webView = await page("<input value=\"ok ghbdtn  \">")
        #expect(await PageLayoutFix.fix(in: webView, layouts: layouts))
        #expect(await value(webView) == "ok привет  ")
        #expect(await caret(webView) == 11)
    }

    @Test func aSelectionIsFixedWhole() async {
        let webView = await page("<textarea>ok ghbdtn rfr ltkf</textarea>", select: (3, 18))
        #expect(await PageLayoutFix.read(in: webView) == "ghbdtn rfr ltkf")
        #expect(await PageLayoutFix.fix(in: webView, layouts: layouts))
        #expect(await value(webView) == "ok привет как дела")
    }

    @Test func richTextIsFixedToo() async {
        let webView = await page("<div contenteditable>руддщ</div>")
        #expect(await PageLayoutFix.fix(in: webView, layouts: layouts))
        #expect(await value(webView) == "hello")
    }

    /// Asked for, it's done even when what's there reads fine, so a second press takes a fix back.
    @Test func askingTwiceTakesItBack() async {
        let webView = await page("<input value=\"ghbdtn\">")
        #expect(await PageLayoutFix.fix(in: webView, layouts: layouts))
        #expect(await PageLayoutFix.fix(in: webView, layouts: layouts))
        #expect(await value(webView) == "ghbdtn")
    }

    @Test func passwordFieldsAreNeverReadOrChanged() async {
        for field in ["<input type=password value=\"ghbdtn\">", "<input type=text autocomplete=\"current-password\" value=\"ghbdtn\">",
                      "<input autocomplete=\"username new-password\" value=\"ghbdtn\">"] {
            let webView = await page(field)
            #expect(await PageLayoutFix.read(in: webView) == nil, "\(field)")
            #expect(await !PageLayoutFix.fix(in: webView, layouts: layouts), "\(field)")
            #expect(await !PageLayoutFix.replace("ghbdtn", with: "привет", in: webView), "\(field)")
            #expect(await value(webView) == "ghbdtn", "\(field)")
        }
    }

    /// The menu's item puts in what it offered only while the text is still what it named.
    @Test func aFixForTextThatChangedSinceIsLeftOut() async {
        let webView = await page("<input value=\"ghbdtn\">", select: (0, 6))
        #expect(await !PageLayoutFix.replace("ghbd", with: "прив", in: webView))
        #expect(await value(webView) == "ghbdtn")
    }

    /// The right-click menu offers a fix only for text that's real words in the other layout and not as typed.
    @Test func theMenuOffersOnlyABetterReading() {
        #expect(PageLayoutFix.offer(for: "ghbdtn", layouts: layouts) == "привет")
        #expect(PageLayoutFix.offer(for: "hello", layouts: layouts) == nil)
        #expect(PageLayoutFix.offer(for: "xjqz", layouts: layouts) == nil)
        #expect(PageLayoutFix.offer(for: "lf", layouts: layouts) == nil)
        #expect(PageLayoutFix.fixed(" lf ", layouts: layouts) == " да ")
    }

    /// The word the menu offers to fix is the one WebKit's Look Up names, in the quotes of the language it speaks.
    @Test func theWordComesFromLookUpInAnyLanguagesQuotes() {
        func menu(_ title: String) -> NSMenu {
            let menu = NSMenu(), item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.identifier = NSUserInterfaceItemIdentifier("WKMenuItemIdentifierLookUp")
            menu.addItem(item)
            return menu
        }
        #expect(BrowserWebView.lookUpText(in: menu("Look Up “ghbdtn”")) == "ghbdtn")
        #expect(BrowserWebView.lookUpText(in: menu("Найти «ghbdtn rfr»")) == "ghbdtn rfr")
        #expect(BrowserWebView.lookUpText(in: menu("„ghbdtn“ nachschlagen")) == "ghbdtn")
        #expect(BrowserWebView.lookUpText(in: menu("Rechercher «\u{00A0}ghbdtn\u{00A0}»")) == "ghbdtn")
        // Cut short: not the whole selection, so nothing to offer.
        #expect(BrowserWebView.lookUpText(in: menu("Look Up “ghbdtn rfr ltkf xnj nfv…”")) == nil)
        #expect(BrowserWebView.lookUpText(in: NSMenu()) == nil)
    }

    @Test func fixKeyboardLayoutIsControlCommandL() throws {
        func items(_ menu: NSMenu) -> [NSMenuItem] { menu.items.flatMap { [$0] + ($0.submenu.map(items) ?? []) } }
        let all = items(MainMenu.build())
        let fix = try #require(all.first { $0.action == #selector(BrowserWebView.fixKeyboardLayout(_:)) })
        #expect(fix.keyEquivalent == "l" && fix.keyEquivalentModifierMask == [.command, .control])
        // No other item answers to it.
        #expect(all.filter { $0.keyEquivalent == "l" && $0.keyEquivalentModifierMask == [.command, .control] }.count == 1)
    }
}

/// Find on a page, typed with the wrong layout on: when what's typed finds nothing and the other layout's reading
/// finds something, the field is fixed to that reading, which is searched, and the layout switches; Delete or ⌘Z right
/// after puts what was typed back. The Mac's layout is only ever switched in `Switches` here.
@MainActor
@Suite(.serialized)
struct FindOtherLayoutTests {
    private static let abc = "com.apple.keylayout.ABC", russian = "com.apple.keylayout.Russian"

    private final class Host: FindBarHost {
        let window: NSWindow?
        let webView: WKWebView
        let overlay = NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        init(window: NSWindow, webView: WKWebView) { self.window = window; self.webView = webView }
        var focusedPaneFrame: NSRect { overlay.bounds }
        var findBarHeaderHeight: CGFloat { 0 }
        var findBarOverlay: NSView { overlay }
        var findBarIsCovered: Bool { false }
        var findableWebView: WKWebView? { webView }
        var findablePDF: PDFViewerView? { nil }
    }

    /// The Mac's layout as these tests switch it.
    @MainActor private final class Switches {
        var current = FindOtherLayoutTests.abc
        var made: [String] = []
        func select(_ id: String) { made.append(id); current = id }
    }

    private final class Loading: NSObject, WKNavigationDelegate {
        var done: CheckedContinuation<Void, Never>?
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { done?.resume(); done = nil }
    }

    /// The bar over a page with `text`, open and being typed in, fixing on ABC and Russian.
    private func bar(on text: String, focused: Bool = true) async -> (FindBarController, Host, Switches) {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.preferences.inactiveSchedulingPolicy = .none
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
        let window = NSWindow(contentRect: webView.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        // The page and, beside it, what floats over it, as in a browser window.
        let content = NSView(frame: webView.frame)
        content.addSubview(webView)
        window.contentView = content
        let loading = Loading()
        webView.navigationDelegate = loading
        await withCheckedContinuation { done in
            loading.done = done
            webView.loadHTMLString("<html><body><p>\(text)</p></body></html>", baseURL: URL(string: "https://find-layout.test"))
        }
        withExtendedLifetime(loading) {}
        let host = Host(window: window, webView: webView)
        content.addSubview(host.overlay)
        let bar = FindBarController(window: host)
        let switches = Switches()
        bar.layoutTyping.switchLayout = { switches.select($0) }
        bar.layoutTyping.currentLayout = { switches.current }
        bar.layoutTyping.layouts = { KeyboardLayout.installed([Self.abc, Self.russian]) }
        bar.layoutTyping.isOn = { true }
        bar.layoutTyping.defaults = UserDefaults(suiteName: "find-layout-\(UUID().uuidString)")!
        if focused { bar.show(query: "", focus: true, animated: false) }
        return (bar, host, switches)
    }

    /// Keys pressed as on an ABC keyboard, typing what the layout that's on now types: once a fix switches it to
    /// Russian, the same keys type Russian.
    private func press(_ keys: String, on bar: FindBarController, _ switches: Switches, pace: Duration? = nil) async {
        let layouts = KeyboardLayout.installed([Self.abc, Self.russian])
        for key in keys {
            bar.debugType(switches.current == Self.russian ? layouts[0].retyped(String(key), in: layouts[1]) : String(key))
            if let pace { try? await Task.sleep(for: pace) }
        }
    }

    private func settle(_ seconds: TimeInterval = 5, until done: () -> Bool) async {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, !done() { try? await Task.sleep(for: .milliseconds(50)) }
        try? await Task.sleep(for: .milliseconds(150))
    }

    @Test func nothingFoundAsTypedIsFixedToWhatThePageHas() async {
        let (bar, host, switches) = await bar(on: "Привет, мир! Как дела?")
        defer { host.window?.close() }
        await press("ghbdtn", on: bar, switches)
        await settle { bar.debugShown.query == "привет" }
        #expect(bar.debugShown.query == "привет")
        #expect(bar.debugShown.fixedFrom == "ghbdtn")
        #expect(bar.debugShown.count == "1 match")
        #expect(switches.made == [Self.russian])
        // Delete right after: what was typed, searched as typed, and left that way.
        bar.debugDelete()
        await settle { bar.debugShown.count == "No matches" }
        #expect(bar.debugShown.query == "ghbdtn")
        #expect(bar.debugShown.fixedFrom == nil)
        #expect(switches.current == Self.abc)
        #expect(bar.layoutTyping.exceptions.contains("ghbdtn"))
        try? await Task.sleep(for: .milliseconds(400))
        #expect(bar.debugShown.query == "ghbdtn")
        bar.hide()
    }

    /// Short words typed with Russian on, found nothing as typed, are fixed to the phrase they read as, which the page has.
    @Test func shortWordsAreFoundAsAPhrase() async {
        let (bar, host, switches) = await bar(on: "I go to the school every day.")
        defer { host.window?.close() }
        switches.current = Self.russian
        await press("I go to the", on: bar, switches)
        // Fixed as soon as what's typed reads as words the page has ("Ш пщ", I go), and typed on in English from there.
        await settle { bar.debugShown.query == "I go to the" }
        #expect(bar.debugShown.query == "I go to the")
        #expect(bar.debugShown.count == "1 match")
        #expect(switches.made == [Self.abc])
        bar.hide()
    }

    /// A word split by ABC's punctuation keys ("fh[bd", архив: "[" is "х") is fixed in Find as any other is.
    @Test func aWordSplitByPunctuationKeysIsFound() async {
        let (bar, host, switches) = await bar(on: "Старый архив города.")
        defer { host.window?.close() }
        await press("fh[bd", on: bar, switches)
        await settle { bar.debugShown.query == "архив" }
        #expect(bar.debugShown.query == "архив")
        #expect(bar.debugShown.fixedFrom == "fh[bd")
        #expect(bar.debugShown.count == "1 match")
        #expect(switches.made == [Self.russian])
        bar.hide()
    }

    @Test func undoTakesTheFixBack() async {
        let (bar, host, switches) = await bar(on: "Привет, мир! Как дела?")
        defer { host.window?.close() }
        // Typed as one step of Undo, as a keystroke is, so the fix after it is a step of its own.
        let undo = (host.window?.firstResponder as? NSTextView)?.undoManager
        undo?.groupsByEvent = false
        undo?.beginUndoGrouping()
        await press("rfr", on: bar, switches)
        undo?.endUndoGrouping()
        await settle { bar.debugShown.query == "как" }
        #expect(bar.debugShown.query == "как")
        (host.window?.firstResponder as? NSTextView)?.undoManager?.undo()
        await settle { bar.debugShown.count == "No matches" }
        #expect(bar.debugShown.query == "rfr")
        #expect(switches.current == Self.abc)
        #expect(bar.layoutTyping.exceptions.contains("rfr"))
        bar.hide()
    }

    /// At a person's pace, each letter's search done before the next: once the start of the word is found in the
    /// other layout ("ecr" is the start of "ecru", "ecrj" of nothing), the field is fixed and the layout switches, so
    /// the rest of it is typed in the right one.
    @Test func typedAtAPersonsPaceTheRestComesInTheRightLayout() async {
        let (bar, host, switches) = await bar(on: "Ускорение сборки. Ещё раз: ускорение.")
        defer { host.window?.close() }
        await press("ecrjhtybt", on: bar, switches, pace: .milliseconds(250))
        await settle { bar.debugShown.count == "1 of 2" }
        #expect(bar.debugShown.query == "ускорение")
        #expect(bar.debugShown.count == "1 of 2")
        #expect(switches.made == [Self.russian])
    }

    /// Typed faster than the page answers: only the last letter's search decides.
    @Test func typedQuicklyTheWholeWordIsFixed() async {
        let (bar, host, switches) = await bar(on: "Ускорение сборки. Ещё раз: ускорение.")
        defer { host.window?.close() }
        await press("ecrjhtybt", on: bar, switches)
        await settle { bar.debugShown.query == "ускорение" }
        #expect(bar.debugShown.query == "ускорение")
        #expect(bar.debugShown.fixedFrom == "ecrjhtybt")
        #expect(bar.debugShown.count == "1 of 2")
    }

    /// A chat page: dark, its text changing as an answer streams in, the word in a message and in the composer, which
    /// had the focus.
    @Test func aBusyChatPageStillFindsIt() async {
        let page = """
        <style>body { background: #1f1e1d; color: #eee }</style>
        <div id=chat><p>Нужно ускорение сборки.</p></div>
        <div contenteditable id=composer>проверка: ускорение</div>
        <script>
          document.getElementById('composer').focus();
          let n = 0; setInterval(() => { const p = document.createElement('p'); p.textContent = 'строка ' + (++n); chat.append(p) }, 30);
        </script>
        """
        let (bar, host, switches) = await bar(on: page)
        defer { host.window?.close() }
        await press("ecrjhtybt", on: bar, switches, pace: .milliseconds(120))
        await settle { bar.debugShown.query == "ускорение" && bar.debugShown.count.hasSuffix("of 2") }
        #expect(bar.debugShown.query == "ускорение")
        #expect(bar.debugShown.count.hasSuffix("of 2"))
    }

    /// A long page, where each search goes through a lot of text, typed into quickly.
    @Test func aLongPageTypedIntoQuicklyStillFindsIt() async {
        let page = """
        <div id=chat></div><p>Последнее: ускорение.</p>
        <script>
          const words = 'строка текста про сборку тестирование проверка фичи и много другого'.split(' ');
          let html = '';
          for (let i = 0; i < 30000; i++) html += '<p>' + words[i % words.length] + ' ' + i + ' ' + words[(i * 7) % words.length] + '</p>';
          chat.innerHTML = html;
        </script>
        """
        let (bar, host, switches) = await bar(on: page)
        defer { host.window?.close() }
        await press("ecrjhtybt", on: bar, switches, pace: .milliseconds(40))
        await settle(10) { bar.debugShown.query == "ускорение" && bar.debugShown.count == "1 match" }
        #expect(bar.debugShown.query == "ускорение")
        #expect(bar.debugShown.count == "1 match")
    }

    @Test func textThatReadsFineOrIsntOnThePageStaysAsTyped() async {
        let (bar, host, switches) = await bar(on: "hello world, vbh")
        defer { host.window?.close() }
        // Not on the page either way.
        await press("ghbdtn", on: bar, switches)
        await settle(1) { false }
        #expect(bar.debugShown.query == "ghbdtn")
        // "мир" is a word as typed: meant, though its other reading is on the page.
        bar.show(query: "", focus: true, animated: false)
        bar.debugType("мир")
        await settle(1) { false }
        #expect(bar.debugShown.query == "мир")
        #expect(switches.made.isEmpty)
        bar.hide()
    }

    @Test func turnedOffNothingIsFixed() async {
        let (bar, host, switches) = await bar(on: "Привет, мир!")
        defer { host.window?.close() }
        bar.layoutTyping.isOn = { false }
        await press("ghbdtn", on: bar, switches)
        await settle(1) { false }
        #expect(bar.debugShown.query == "ghbdtn")
        #expect(bar.debugShown.count == "No matches")
        #expect(switches.made.isEmpty)
    }

    /// Shown again for a tab, not being typed in: the search is fixed, and the field says so, but the layout is left
    /// as it is: you aren't typing.
    @Test func notBeingTypedInOnlyTheSearchIsFixed() async {
        let (bar, host, switches) = await bar(on: "Привет, мир!", focused: false)
        defer { host.window?.close() }
        bar.show(query: "ghbdtn", focus: false, animated: false)
        await settle { bar.debugShown.query == "привет" }
        #expect(bar.debugShown.query == "привет")
        #expect(bar.debugShown.count == "1 match")
        #expect(switches.made.isEmpty)
        bar.hide()
    }
}
