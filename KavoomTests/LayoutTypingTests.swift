import AppKit
import Foundation
import Testing
import WebKit
@testable import Kavoom

private let abc = "com.apple.keylayout.ABC"
private let russian = "com.apple.keylayout.Russian"
private let ukrainian = "com.apple.keylayout.Ukrainian-PC"
private let german = "com.apple.keylayout.German"

/// The Mac's layout as these tests switch it: only ever here, never the Mac's own.
@MainActor
private final class Switches {
    var current = abc
    var made: [String] = []
    func select(_ id: String) { made.append(id); current = id }
}

/// A word typed with the wrong layout on, fixed once a space follows it: which words are, and which never are.
@MainActor
struct LayoutAutoFixTests {
    /// Only the layouts' own languages: the Mac's listed languages would make the answers this Mac's.
    private let speller = Speller(preferred: [])

    private func fix(_ word: String, _ ids: [String] = [abc, russian], exceptions: Set<String> = []) -> String? {
        LayoutFix.autoFix(word, layouts: KeyboardLayout.installed(ids), speller: speller, exceptions: exceptions)?.text
    }

    @Test func aWordTypedInTheWrongLayoutIsFixed() {
        #expect(fix("ghbdtn") == "привет")
        #expect(fix("Ghbdtn") == "Привет")
        #expect(fix("руддщ") == "hello")
        #expect(fix("ghjdthrf") == "проверка")
        #expect(fix("ntcnbhjdfybz") == "тестирования")
        #expect(fix("[jhjij") == "хорошо")
        // Punctuation goes by the same key: Apple's Russian comma is ⇧6.
        #expect(fix("ghbdtn^") == "привет,")
        // The layout it's fixed to.
        #expect(LayoutFix.autoFix("ghbdtn", layouts: KeyboardLayout.installed([abc, russian]), speller: speller)?.to.id == russian)
        #expect(LayoutFix.autoFix("руддщ", layouts: KeyboardLayout.installed([abc, russian]), speller: speller)?.to.id == abc)
    }

    @Test func ukrainianAndGermanAreFixedToo() {
        #expect(fix("ghbdsn", [abc, ukrainian]) == "привіт")
        #expect(fix("ghbdsn", [abc, russian, ukrainian]) == "привіт")
        #expect(fix("ghbdtn", [abc, russian, ukrainian]) == "привет")
        // QWERTZ: Z where QWERTY has Y, and ü ö ä where Russian has х ж э.
        #expect(fix("нгь", [russian, german]) == "zum")
        #expect(fix("гтв", [russian, german]) == "und")
        #expect(fix("üjhjij", [german, russian]) == "хорошо")
    }

    @Test func wordsThatAreMeantStayAsTheyAre() {
        // Real words as typed, too short, digits, e-mail and address parts, nothing either way.
        for word in ["hello", "привет", "мир", "lf", "ok", "ghbdtn2", "user@mail", "ghbdtn/", "http:", "youtube.com", "президент.рф",
                     "github", "xjqz"] {
            #expect(fix(word) == nil, "\(word)")
        }
        // A real word in Russian and in Ukrainian ("дым", "дім"): which was meant isn't clear.
        #expect(fix("lsv", [abc, russian, ukrainian]) == nil)
        #expect(fix("lsv", [abc, russian]) == "дым")
        // One you took a fix back on.
        #expect(fix("ghbdtn", exceptions: ["ghbdtn"]) == nil)
    }

    @Test func theWordBeforeTheSpaceIsFound() {
        let found = LayoutAutoFix.lastWord(in: "ok ghbdtn ")
        #expect(found?.word == "ghbdtn" && found?.gap == " " && found?.tail == "")
        // Typed on since the space, before it was looked at.
        let fast = LayoutAutoFix.lastWord(in: "ok ghbdtn rf", tail: "rf")
        #expect(fast?.word == "ghbdtn" && fast?.tail == "rf")
        // Rich text puts a no-break space at the end.
        #expect(LayoutAutoFix.lastWord(in: "ghbdtn\u{A0}")?.gap == "\u{A0}")
        // The space hasn't reached the page yet, or Return ended the line.
        #expect(LayoutAutoFix.lastWord(in: "ok ghbdtn") == nil)
        #expect(LayoutAutoFix.lastWord(in: "ghbdtn\n") == nil)
        let layouts = KeyboardLayout.installed([abc, russian])
        if let fix = LayoutFix.autoFix("ghbdtn", layouts: layouts, speller: speller), let fast {
            let change = LayoutAutoFix.replacement(for: fast, with: fix)
            #expect(change.expected == "ghbdtn rf" && change.replacement == "привет ка")
        } else {
            Issue.record("ghbdtn should be fixed")
        }
    }

    private func plan(_ text: String, ids: [String] = [abc, russian], exceptions: Set<String> = []) -> LayoutAutoFix.Plan? {
        let layouts = KeyboardLayout.installed(ids)
        guard let found = LayoutAutoFix.lastWord(in: text) else { return nil }
        let fix = LayoutFix.autoFix(found.word, layouts: layouts, speller: speller, exceptions: exceptions)
        return LayoutAutoFix.plan(preceding: String(text.dropLast(found.word.count + found.gap.count)), word: found.word, gap: found.gap,
                                  fix: fix, layouts: layouts, speller: speller, exceptions: exceptions)
    }

    /// Short words ("z" for "я", "yt" for "не") are fixed with the word after them: when it's fixed into their other
    /// layout, or typed in it already, the layout switched by hand.
    @Test func shortWordsGoWithTheWordAfterThem() {
        let fixed = plan("z yt ghbdtn ")
        #expect(fixed?.expected == "z yt ghbdtn ")
        #expect(fixed?.replacement == "я не привет ")
        #expect(fixed?.words == ["z", "yt", "ghbdtn"])
        #expect(fixed?.conversion.to.id == russian)
        let switched = plan("ok, z yt могу ")
        #expect(switched?.expected == "z yt могу ")
        #expect(switched?.replacement == "я не могу ")
        #expect(switched?.words == ["z", "yt"])
        // Only right before it: a word that isn't one of them ends the run.
        #expect(plan("hello z ghbdtn ")?.replacement == "я привет ")
        #expect(plan("ytn z ghbdtn ")?.replacement == "я привет ")
    }

    @Test func shortWordsThatAreMeantStay() {
        // A short word of its own layout: "a" could be "ф", but it's English.
        #expect(plan("a ghbdtn ")?.replacement == "привет ")
        #expect(plan("I am ") == nil)
        #expect(plan("z axis ") == nil)
        // Another line, or punctuation of its own between them.
        #expect(plan("z\nghbdtn ")?.replacement == "привет ")
        #expect(plan("z - ghbdtn ")?.replacement == "привет ")
        // Nothing to go with: a word typed in its own layout, alone.
        #expect(plan("могу ") == nil)
        // One taken back before.
        #expect(plan("z yt могу ", exceptions: ["yt"]) == nil)
    }

    /// A word ends on every space typed: what it costs.
    @Test func aWordIsCheckedQuickly() {
        let layouts = KeyboardLayout.installed([abc, russian, ukrainian])
        let speller = Speller(preferred: ["en", "ru", "uk"])
        let words = ["ghjdthrf", "ntcnbhjdfybz", "hello", "world", "привет", "руддщ", "github", "ghbdtn", "rfr", "ltkf"]
        var times: [Double] = []
        for word in words {
            let start = Date()
            _ = LayoutFix.autoFix(word, layouts: layouts, speller: speller)
            times.append(Date().timeIntervalSince(start) * 1000)
        }
        print("LayoutFix.autoFix per word: average \(times.reduce(0, +) / Double(times.count)) ms, max \(times.max() ?? 0) ms")
        #expect(times.reduce(0, +) / Double(times.count) < 5)
    }
}

/// The same in a page's fields: fixed by the page itself, taken back by Delete or ⌘Z, and never in a password field
/// or a code editor.
@MainActor
@Suite(.serialized)
struct PageLayoutTypingTests {
    private final class Loading: NSObject, WKNavigationDelegate {
        var done: CheckedContinuation<Void, Never>?
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { done?.resume(); done = nil }
    }

    /// A page with `body`, its field focused, the caret at the end; and what fixes as you type there, on ABC and
    /// Russian, switching only `Switches`.
    private func page(_ body: String) async -> (WKWebView, PageLayoutTyping, Switches) {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.preferences.inactiveSchedulingPolicy = .none
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 600, height: 400), configuration: configuration)
        let loading = Loading()
        webView.navigationDelegate = loading
        await withCheckedContinuation { done in
            loading.done = done
            webView.loadHTMLString("<html><body>\(body)</body></html>", baseURL: URL(string: "https://layout-typing.test"))
        }
        withExtendedLifetime(loading) {}
        _ = try? await webView.evaluateJavaScript("""
        (() => {
          const el = document.querySelector('input, textarea, [contenteditable]');
          el.focus();
          if (el.isContentEditable) {
            const text = el.firstChild, r = document.createRange();
            r.setStart(text, text.length); r.collapse(true);
            getSelection().removeAllRanges(); getSelection().addRange(r);
          } else { el.setSelectionRange(el.value.length, el.value.length); }
          return true;
        })()
        """)
        let switches = Switches()
        let typing = PageLayoutTyping(webView: webView)
        typing.switchLayout = { switches.select($0) }
        typing.currentLayout = { switches.current }
        typing.layouts = { KeyboardLayout.installed([abc, russian]) }
        typing.isOn = { true }
        typing.defaults = UserDefaults(suiteName: "layout-typing-\(UUID().uuidString)")!
        return (webView, typing, switches)
    }

    private func value(_ webView: WKWebView) async -> String? {
        try? await webView.evaluateJavaScript("(() => { const el = document.querySelector('input, textarea, [contenteditable]'); return el.isContentEditable ? el.textContent : el.value })()") as? String
    }

    private static func key(_ characters: String, code: UInt16, modifiers: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0, context: nil,
                         characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
    }

    @Test func aWordIsFixedWhenASpaceFollowsIt() async {
        for field in ["<input value=\"ghbdtn \">", "<input type=search value=\"ghbdtn \">", "<textarea>ok ghbdtn </textarea>",
                      "<div contenteditable>ghbdtn&nbsp;</div>",
                      // Search boxes turn spelling off (YouTube's, Google's): they're fixed all the same.
                      "<input name=search_query class=ytSearchboxComponentInput spellcheck=false autocomplete=off value=\"rfr ghbdtn \">",
                      "<div contenteditable spellcheck=false>ghbdtn&nbsp;</div>"] {
            let (webView, typing, switches) = await page(field)
            #expect(await typing.wordEnded(), "\(field)")
            #expect(await value(webView)?.replacingOccurrences(of: "\u{A0}", with: " ").hasSuffix("привет ") == true, "\(field)")
            #expect(switches.made == [russian], "\(field)")
        }
    }

    @Test func lettersTypedSinceTheSpaceAreFixedWithIt() async {
        let (webView, typing, _) = await page("<input value=\"ghbdtn rf\">")
        let word = PageLayoutTyping.WaitingWord()
        word.typedSince = "rf"
        #expect(await typing.wordEnded(word))
        #expect(await value(webView) == "привет ка")
    }

    /// The key itself: a space ends a word, looked at once the page has it; with the setting off, nothing happens.
    @Test func aSpaceKeyStartsIt() async {
        let (webView, typing, _) = await page("<input value=\"ghbdtn \">")
        typing.isOn = { false }
        typing.keyTyped(Self.key(" ", code: 49), composing: false)
        try? await Task.sleep(for: .milliseconds(300))
        #expect(await value(webView) == "ghbdtn ")
        typing.isOn = { true }
        // Not while an input method was composing.
        typing.keyTyped(Self.key(" ", code: 49), composing: true)
        try? await Task.sleep(for: .milliseconds(300))
        #expect(await value(webView) == "ghbdtn ")
        typing.keyTyped(Self.key(" ", code: 49), composing: false)
        let end = Date().addingTimeInterval(3)
        while Date() < end, await value(webView) == "ghbdtn " { try? await Task.sleep(for: .milliseconds(50)) }
        #expect(await value(webView) == "привет ")
    }

    @Test func deleteRightAfterTakesTheFixBack() async {
        let (webView, typing, switches) = await page("<input value=\"ghbdtn \">")
        #expect(await typing.wordEnded())
        #expect(typing.keyDown(Self.key("\u{7F}", code: 51)))
        let end = Date().addingTimeInterval(3)
        while Date() < end, await value(webView) != "ghbdtn " { try? await Task.sleep(for: .milliseconds(50)) }
        #expect(await value(webView) == "ghbdtn ")
        #expect(switches.made == [russian, abc])
        #expect(LayoutAutoFix.exceptions(in: typing.defaults).contains("ghbdtn"))
        // From then on it stays as typed.
        #expect(await !typing.wordEnded())
        #expect(await value(webView) == "ghbdtn ")
    }

    @Test func commandZRightAfterTakesTheFixBackToo() async {
        let (webView, typing, switches) = await page("<textarea>ghbdtn </textarea>")
        #expect(await typing.wordEnded())
        #expect(typing.undoKey(Self.key("z", code: 6, modifiers: .command)))
        let end = Date().addingTimeInterval(3)
        while Date() < end, await value(webView) != "ghbdtn " { try? await Task.sleep(for: .milliseconds(50)) }
        #expect(await value(webView) == "ghbdtn ")
        #expect(switches.current == abc)
    }

    /// Another key after the fix: the fix stays, and Delete deletes as it always does.
    @Test func anotherKeyFirstKeepsTheFix() async {
        let (webView, typing, _) = await page("<input value=\"ghbdtn \">")
        #expect(await typing.wordEnded())
        #expect(!typing.keyDown(Self.key("a", code: 0)))
        #expect(!typing.keyDown(Self.key("\u{7F}", code: 51)))
        #expect(await value(webView) == "привет ")
    }

    @Test func passwordsCodeAndFieldsThatArentProseAreLeftAlone() async {
        for field in ["<input type=password value=\"ghbdtn \">", "<input autocomplete=\"current-password\" value=\"ghbdtn \">",
                      "<input type=email value=\"ghbdtn \">", "<input autocomplete=username value=\"ghbdtn \">",
                      "<div class=cm-editor><div class=cm-content contenteditable>ghbdtn&nbsp;</div></div>",
                      "<div class=monaco-editor><textarea>ghbdtn </textarea></div>", "<div class=ace_editor><textarea>ghbdtn </textarea></div>",
                      "<pre contenteditable>ghbdtn&nbsp;</pre>", "<div contenteditable><code>ghbdtn&nbsp;</code></div>"] {
            let (webView, typing, switches) = await page(field)
            let before = await value(webView)
            #expect(await !typing.wordEnded(), "\(field)")
            #expect(await value(webView) == before, "\(field)")
            #expect(switches.made.isEmpty, "\(field)")
        }
    }

    @Test func shortWordsBeforeTheWordAreFixedWithItAndTakenBackWithIt() async {
        let (webView, typing, switches) = await page("<input value=\"z yt ghbdtn \">")
        #expect(await typing.wordEnded())
        #expect(await value(webView) == "я не привет ")
        #expect(switches.made == [russian])
        #expect(typing.keyDown(Self.key("\u{7F}", code: 51)))
        let end = Date().addingTimeInterval(3)
        while Date() < end, await value(webView) != "z yt ghbdtn " { try? await Task.sleep(for: .milliseconds(50)) }
        #expect(await value(webView) == "z yt ghbdtn ")
        #expect(LayoutAutoFix.exceptions(in: typing.defaults).isSuperset(of: ["z", "yt", "ghbdtn"]))
    }

    /// The layout switched by hand before "могу": the short words typed before the switch are fixed, and the layout
    /// stays as it is.
    @Test func shortWordsBeforeAWordTypedAfterSwitchingAreFixed() async {
        let (webView, typing, switches) = await page("<div contenteditable>z yt могу&nbsp;</div>")
        switches.current = russian
        #expect(await typing.wordEnded())
        #expect(await value(webView)?.replacingOccurrences(of: "\u{A0}", with: " ") == "я не могу ")
        #expect(switches.made.isEmpty)
    }

    /// YouTube's search box, as the person typed in it: "как приготовить борщ" with English on, a word at a time.
    @Test func youTubesSearchBoxIsFixedWordByWord() async {
        let (webView, typing, _) = await page("<input name=search_query class=ytSearchboxComponentInput spellcheck=false autocomplete=off value=\"rfr \">")
        #expect(await typing.wordEnded())
        #expect(await value(webView) == "как ")
        _ = try? await webView.evaluateJavaScript("(() => { const el = document.querySelector('input'); el.value += 'ghbujnjdbnm ,jho '; el.setSelectionRange(el.value.length, el.value.length); return 1 })()")
        // Only the word before the last space is looked at; the one before it stays as it is.
        #expect(await typing.wordEnded())
        #expect(await value(webView) == "как ghbujnjdbnm борщ ")
    }

    @Test func aWordChangedSinceIsLeftAlone() async {
        let (webView, typing, switches) = await page("<input value=\"ghbdtn r\">")
        // A letter typed since the space that the check doesn't know of: the text isn't what it expects.
        #expect(await !typing.wordEnded())
        #expect(await value(webView) == "ghbdtn r")
        #expect(switches.made.isEmpty)
    }
}

/// The same in Kavoom's own fields: fixed in the field's editor, one step of its Undo.
@MainActor
struct FieldLayoutTypingTests {
    private func field(_ text: String) -> (NSTextView, FieldLayoutTyping, Switches, NSWindow) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 40), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let textView = NSTextView(frame: window.contentLayoutRect)
        textView.allowsUndo = true
        window.contentView = textView
        textView.string = text
        textView.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        let switches = Switches()
        let typing = FieldLayoutTyping()
        typing.switchLayout = { switches.select($0) }
        typing.currentLayout = { switches.current }
        typing.layouts = { KeyboardLayout.installed([abc, russian]) }
        typing.isOn = { true }
        typing.defaults = UserDefaults(suiteName: "field-layout-typing-\(UUID().uuidString)")!
        return (textView, typing, switches, window)
    }

    @Test func aWordIsFixedAndDeleteTakesItBack() {
        let (textView, typing, switches, window) = field("ok ghbdtn ")
        defer { window.close() }
        #expect(typing.wordEnded(in: textView))
        #expect(textView.string == "ok привет ")
        #expect(textView.selectedRange() == NSRange(location: 10, length: 0))
        #expect(switches.made == [russian])
        #expect(typing.deleteBackward(in: textView))
        #expect(textView.string == "ok ghbdtn ")
        #expect(switches.current == abc)
        #expect(LayoutAutoFix.exceptions(in: typing.defaults).contains("ghbdtn"))
        #expect(!typing.wordEnded(in: textView))
    }

    @Test func shortWordsGoWithTheWordAsOneStep() {
        let (textView, typing, _, window) = field("z yt ghbdtn ")
        defer { window.close() }
        #expect(typing.wordEnded(in: textView))
        #expect(textView.string == "я не привет ")
        #expect(typing.deleteBackward(in: textView))
        #expect(textView.string == "z yt ghbdtn ")
    }

    @Test func undoTakesItBack() async {
        let (textView, typing, switches, window) = field("ghbdtn ")
        defer { window.close() }
        #expect(typing.wordEnded(in: textView))
        #expect(textView.string == "привет ")
        // The run loop closes the Undo group, as after a keystroke.
        try? await Task.sleep(for: .milliseconds(50))
        textView.undoManager?.undo()
        #expect(textView.string == "ghbdtn ")
        #expect(textView.selectedRange() == NSRange(location: 7, length: 0))
        #expect(switches.current == abc)
        #expect(LayoutAutoFix.exceptions(in: typing.defaults).contains("ghbdtn"))
    }

    @Test func meantWordsAndPartsOfAWordStayAsTyped() {
        for text in ["hello ", "привет ", "ghbdtn", "ghbdtn\n"] {
            let (textView, typing, switches, window) = field(text)
            #expect(!typing.wordEnded(in: textView), "\(text)")
            #expect(textView.string == text)
            #expect(switches.made.isEmpty)
            window.close()
        }
    }
}

/// The command bar fixes the word being typed once typing pauses, as well as after a space: by the strict rules, or
/// when the other layout's reading completes to a site you have. What it fixes isn't offered as a row as well.
@MainActor
@Suite(.serialized)
struct CommandBarLayoutFixTests {
    private final class Host: CommandBarHost {
        let window: NSWindow? = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: [.titled], backing: .buffered, defer: true)
        let overlay = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
        var tabs: TabManager?
        var profile = Profiles.shared.default
        var opened: CommandResult.Kind?
        init() { window?.isReleasedWhenClosed = false; window?.contentView = overlay }
        var commandBarOverlay: NSView { overlay }
        var commandBarPageFrame: NSRect { overlay.bounds }
        func commandBarAnchor(asked: NSView?) -> NSView? { nil }
        var commandBarTabs: TabManager? { tabs }
        var commandBarProfile: Profile { profile }
        var commandBarTab: Tab? { nil }
        var commandBarSpace: SpaceInfo? { nil }
        var commandBarIsPrivate: Bool { false }
        func commandBarWillShow() {}
        func commandBarRestoreFocus() {}
        func commandBarOpen(_ kind: CommandResult.Kind, modifiers: NSEvent.ModifierFlags, editing: Bool) -> Bool { opened = kind; return true }
        func commandBarDidHide() {}
        func commandBarLetsClickThrough(at windowPoint: NSPoint) -> Bool { false }
    }

    private func bar(_ host: Host = Host(), on layout: String = abc) -> (CommandBarController, Host, Switches) {
        let bar = CommandBarController(host: host)
        // What's typed here stays on this Mac.
        bar.asksForSuggestions = false
        let switches = Switches()
        switches.current = layout
        bar.layoutTyping.switchLayout = { switches.select($0) }
        bar.layoutTyping.currentLayout = { switches.current }
        bar.layoutTyping.layouts = { KeyboardLayout.installed([abc, russian]) }
        bar.layoutTyping.isOn = { true }
        bar.layoutTyping.defaults = UserDefaults(suiteName: "bar-layout-\(UUID().uuidString)")!
        bar.show(mode: .newTab)
        return (bar, host, switches)
    }

    private func pause() async { try? await Task.sleep(for: .seconds(CommandBarController.layoutFixPause + 0.3)) }

    private func offersOtherLayout(_ bar: CommandBarController) -> Bool {
        bar.debugRows.contains { $0.detail == CommandRanker.otherLayoutDetail }
    }

    /// Typed as keys type it, as one step of Undo: as a keystroke is, so the fix after it is a step of its own.
    private func type(_ text: String, into bar: CommandBarController, _ host: Host) {
        let undo = (host.window?.firstResponder as? NSTextView)?.undoManager
        undo?.groupsByEvent = false
        undo?.beginUndoGrouping()
        bar.debugTypeKeys(text)
        undo?.endUndoGrouping()
    }

    @Test func aWordIsFixedWhenTypingPauses() async {
        let (bar, host, switches) = bar()
        defer { bar.dismiss(restoringFocus: false) }
        type("ghbdtn", into: bar, host)
        // About to be fixed: not offered as a row too.
        #expect(!offersOtherLayout(bar))
        await pause()
        #expect(bar.debugFieldText == "привет")
        #expect(switches.made == [russian])
        // Delete right after: back as typed, the layout back, and the word left alone from then on, offered instead.
        bar.debugDelete()
        #expect(bar.debugFieldText == "ghbdtn")
        #expect(switches.current == abc)
        #expect(bar.layoutTyping.exceptions.contains("ghbdtn"))
        await pause()
        #expect(bar.debugFieldText == "ghbdtn")
        #expect(offersOtherLayout(bar))
    }

    @Test func undoTakesItBack() async {
        let (bar, host, switches) = bar()
        defer { bar.dismiss(restoringFocus: false) }
        type("ghbdtn", into: bar, host)
        await pause()
        #expect(bar.debugFieldText == "привет")
        (host.window?.firstResponder as? NSTextView)?.undoManager?.undo()
        #expect(bar.debugFieldText == "ghbdtn")
        #expect(switches.current == abc)
        #expect(bar.layoutTyping.exceptions.contains("ghbdtn"))
    }

    /// The start of a word, paused in ("hel" for "hello"), and a word that's meant stay as typed.
    @Test func theStartOfAWordAndRealWordsStay() async {
        let (bar, host, switches) = bar()
        defer { withExtendedLifetime(host) {} }
        defer { bar.dismiss(restoringFocus: false) }
        bar.debugTypeKeys("hel")
        await pause()
        #expect(bar.debugFieldText == "hel")
        bar.debugTypeKeys("lo")
        await pause()
        #expect(bar.debugFieldText == "hello")
        #expect(switches.made.isEmpty)
    }

    /// The last word, after words already fixed.
    @Test func theLastWordIsFixed() async {
        let (bar, host, _) = bar()
        defer { withExtendedLifetime(host) {} }
        defer { bar.dismiss(restoringFocus: false) }
        bar.debugTypeKeys("привет rfr")
        await pause()
        #expect(bar.debugFieldText == "привет как")
    }

    /// Short words before it go with it, as one edit: fixed with the word, or before a word typed after switching by hand.
    @Test func shortWordsGoWithTheLastWord() async {
        let (bar, host, _) = bar()
        defer { bar.dismiss(restoringFocus: false) }
        type("z yt ghbdtn", into: bar, host)
        await pause()
        #expect(bar.debugFieldText == "я не привет")
        bar.debugDelete()
        #expect(bar.debugFieldText == "z yt ghbdtn")
        let (switched, switchedHost, switches) = self.bar(on: russian)
        defer { switched.dismiss(restoringFocus: false) }
        type("z yt могу", into: switched, switchedHost)
        await pause()
        #expect(switched.debugFieldText == "я не могу")
        #expect(switches.made.isEmpty)
    }

    /// Not words, but a site you have: "яйчдфн" typed with Russian on is "zqxlay", which completes to a tab's site.
    @Test func aSiteYouHaveIsReasonEnough() async {
        let space = Library.shared.spaces[0].id
        let manager = TabManager(spaceID: space)
        defer { manager.invalidate() }
        manager.newTab(url: URL(string: "https://zqxlayout.example/")!, spaceID: space, select: false, title: "zqx layout")
        let host = Host()
        host.tabs = manager
        host.profile = Profiles.shared.profile(forSpace: space)
        let (bar, _, switches) = bar(host, on: russian)
        defer { bar.dismiss(restoringFocus: false) }
        bar.debugTypeKeys("яйчдфн")
        // Until then, the site is the first row.
        #expect(bar.debugRows.first?.kind == .open(URL(string: "https://zqxlayout.example")!))
        await pause()
        #expect(bar.debugFieldText.hasPrefix("zqxlay"))
        #expect(switches.made == [abc])
    }

    @Test func returnBeforeThePauseSearchesWhatWasMeant() async {
        let (bar, host, _) = bar()
        bar.debugTypeKeys("ghbdtn")
        bar.debugEnter()
        #expect(host.opened == .search("привет"))
    }

    @Test func nothingWhileAnInputMethodComposesOrWhenOff() async {
        let (bar, host, switches) = bar()
        defer { bar.dismiss(restoringFocus: false) }
        let editor = host.window?.firstResponder as? NSTextView
        editor?.setMarkedText("ghbdtn", selectedRange: NSRange(location: 6, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        await pause()
        #expect(editor?.hasMarkedText() == true)
        #expect(switches.made.isEmpty)
        editor?.unmarkText()
        bar.layoutTyping.isOn = { false }
        bar.debugTypeKeys(" rfr")
        await pause()
        #expect(bar.debugFieldText == "ghbdtn rfr")
        #expect(switches.made.isEmpty)
    }
}


/// Google Docs: the keys go to a hidden field in a frame of the page's own, which empties itself, so the word before
/// the caret can't be read. The word is what the keys typed, and it's retyped as keys: Delete for each character and the
/// space, then the fixed word. Never in a password field, there or anywhere.
@MainActor
@Suite(.serialized)
struct KeysLayoutTypingTests {
    private final class Loading: NSObject, WKNavigationDelegate {
        var done: CheckedContinuation<Void, Never>?
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { done?.resume(); done = nil }
    }

    /// A page whose focused field is `field` in a frame of its own, made by the page, with the caret at its end; every
    /// edit it's asked for is written down in `events`, as Docs would hear it.
    private func page(_ field: String) async -> (WKWebView, PageLayoutTyping, Switches, NSWindow) {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.preferences.inactiveSchedulingPolicy = .none
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 600, height: 400), configuration: configuration)
        let window = NSWindow(contentRect: webView.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = webView
        window.makeFirstResponder(webView)
        let loading = Loading()
        webView.navigationDelegate = loading
        await withCheckedContinuation { done in
            loading.done = done
            webView.loadHTMLString("<html><body><p>A document drawn elsewhere.</p></body></html>", baseURL: URL(string: "https://docs-like.test"))
        }
        withExtendedLifetime(loading) {}
        _ = try? await webView.evaluateJavaScript("""
        (() => {
          window.events = [];
          const frame = document.createElement('iframe');
          frame.className = 'docs-texteventtarget-iframe';
          document.body.append(frame);
          const doc = frame.contentDocument;
          doc.body.innerHTML = \(Self.jsString(field));
          const el = doc.querySelector('input, [contenteditable]');
          el.addEventListener('input', e => events.push(e.inputType + (e.data ? ':' + e.data : '')));
          frame.contentWindow.focus();
          el.focus();
          if (el.isContentEditable) {
            const r = doc.createRange(); r.selectNodeContents(el); r.collapse(false);
            doc.getSelection().removeAllRanges(); doc.getSelection().addRange(r);
          } else { el.setSelectionRange(el.value.length, el.value.length); }
          return true;
        })()
        """)
        let switches = Switches()
        let typing = PageLayoutTyping(webView: webView)
        typing.switchLayout = { switches.select($0) }
        typing.currentLayout = { switches.current }
        typing.layouts = { KeyboardLayout.installed([abc, russian]) }
        typing.isOn = { true }
        typing.defaults = UserDefaults(suiteName: "keys-layout-typing-\(UUID().uuidString)")!
        return (webView, typing, switches, window)
    }

    private static func jsString(_ text: String) -> String {
        String(data: try! JSONSerialization.data(withJSONObject: [text]), encoding: .utf8)!.dropFirst().dropLast().description
    }

    private static func key(_ characters: String, code: UInt16 = 0) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                         characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
    }

    /// The keys, as they'd come: each a character, Delete as itself.
    private func type(_ keys: String, into typing: PageLayoutTyping) {
        for key in keys {
            typing.keyTyped(key == "⌫" ? Self.key("\u{7F}", code: 51) : Self.key(String(key), code: key == " " ? 49 : 0), composing: false)
        }
    }

    private func events(_ webView: WKWebView, count: Int) async -> [String] {
        let end = Date().addingTimeInterval(3)
        var events: [String] = []
        while Date() < end {
            events = (try? await webView.evaluateJavaScript("events") as? [String]) ?? []
            if events.count >= count { break }
            try? await Task.sleep(for: .milliseconds(50))
        }
        try? await Task.sleep(for: .milliseconds(200))
        return (try? await webView.evaluateJavaScript("events") as? [String]) ?? events
    }

    /// Docs' field holds nothing of what was typed (here, only what was there before): the word from the keys is
    /// retyped, and Delete right after retypes it back.
    @Test func aFieldThatDoesntKeepTheWordGetsItRetyped() async {
        let (webView, typing, switches, window) = await page("<div contenteditable>xxxxxxxxxxxxxxxxxxxx</div>")
        defer { window.close() }
        // A slip and its Delete, as typed.
        type("ghbdtnn⌫ ", into: typing)
        let fixed = await events(webView, count: 8)
        #expect(fixed == Array(repeating: "deleteContentBackward", count: 7) + ["insertText:привет "])
        #expect(switches.made == [russian])
        #expect(typing.keyDown(Self.key("\u{7F}", code: 51)))
        let back = await events(webView, count: 16)
        #expect(Array(back.dropFirst(8)) == Array(repeating: "deleteContentBackward", count: 7) + ["insertText:ghbdtn "])
        #expect(switches.current == abc)
        #expect(LayoutAutoFix.exceptions(in: typing.defaults).contains("ghbdtn"))
    }

    @Test func shortWordsAreRetypedWithTheWord() async {
        let (webView, typing, switches, window) = await page("<div contenteditable>xxxxxxxxxxxxxxxxxxxx</div>")
        defer { window.close() }
        type("z yt ghbdtn ", into: typing)
        let fixed = await events(webView, count: 13)
        #expect(fixed == Array(repeating: "deleteContentBackward", count: 12) + ["insertText:я не привет "])
        #expect(switches.made == [russian])
    }

    @Test func aPasswordFieldInAFrameIsLeftAlone() async {
        let (webView, typing, switches, window) = await page("<input type=password value=\"xxxxxxxxxxxxxxxx\">")
        defer { window.close() }
        type("ghbdtn ", into: typing)
        #expect(await events(webView, count: 1).isEmpty)
        #expect(switches.made.isEmpty)
    }

    /// Delete past the word's start, or a word that's meant: nothing's retyped.
    @Test func aWordThatIsntKnownOrIsMeantIsLeftAlone() async {
        let (webView, typing, switches, window) = await page("<div contenteditable>xxxxxxxxxxxxxxxxxxxx</div>")
        defer { window.close() }
        type("⌫ghbdtn ", into: typing)
        type("hello ", into: typing)
        #expect(await events(webView, count: 1).isEmpty)
        #expect(switches.made.isEmpty)
    }

    /// A field that keeps what's typed is fixed by the page, and never retyped too.
    @Test func aFieldThatKeepsTheWordIsFixedOnlyOnce() async {
        let (webView, typing, switches, window) = await page("<div contenteditable>ghbdtn&nbsp;</div>")
        defer { window.close() }
        type("ghbdtn ", into: typing)
        let events = await events(webView, count: 1)
        #expect(events == ["insertText:привет\u{A0}"])
        #expect(switches.made == [russian])
    }
}
