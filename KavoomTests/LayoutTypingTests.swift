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

    /// Russian letters on ABC's punctuation keys (ж ; б , ю . х [ ъ ] э '): typed with ABC on, the word is split there,
    /// and a short piece of it can read as an abbreviation ("uhf", "db", "fh"). It's fixed all the same when its reading
    /// is one whole word.
    @Test func wordsSplitByPunctuationKeysAreFixed() {
        #expect(fix("uhf;lfyt", [abc, russian, ukrainian]) == "граждане")
        #expect(fix("k.,db", [abc, russian, ukrainian]) == "любви")
        #expect(fix("fh[bd", [abc, russian, ukrainian]) == "архив")
        #expect(fix("Uhf;lfyt") == "Граждане")
    }

    /// Text with punctuation in it as it's meant stays as typed: abbreviations, contractions, a word and its comma or
    /// full stop, names in code, addresses and paths.
    @Test func punctuationThatsMeantStays() {
        for word in ["e.g.", "i.e.", "a.m.", "U.S.", "etc.", "Mrs.", "Inc.", "re.", "Re.", "cf.", "don't", "it's", "I'm", "can't",
                     "hello,", "hello.", "ok.", "yes,", "no.", "foo.bar", "a[0]", "x;y", "self.view", "os.path", "np.array", "df.head",
                     "arr[idx]", "map[key]", "v1.2", "file.txt", "readme.md", "user@mail.com", "path/to/file", "www.example.com",
                     // An abbreviation, or a short word, with its comma or full stop after it.
                     "API,", "PDF.", "URL,", "CDN,", "UTC.", "GPU;", "Net.", "ext,", "lek."] {
            #expect(fix(word, [abc, russian, ukrainian]) == nil, "\(word)")
        }
        // A reading with capitals inside isn't a word for having them ("ЗВАб" is "PDF," read in Russian), as the
        // checker would let it through as a name.
        #expect(!speller.isWord("ЗВАб", in: "ru"))
        #expect(speller.isWord("ПРИВЕТ", in: "ru"))
    }

    /// Apple's Russian spelling dictionary hasn't "готовка" or its forms; the Russian lemmatizer has them, so
    /// "ujnjdrf" (готовка typed with ABC on) is fixed as any word the dictionary has is.
    @Test func aWordOnlyTheLemmatizerKnowsIsFixed() {
        #expect(speller.isWord("готовка", in: "ru"))
        #expect(fix("ujnjdrf") == "готовка")
        #expect(fix("ujnjdrf", [abc, russian, ukrainian]) == "готовка")
        #expect(fix("Ujnjdrf", [abc, russian, ukrainian]) == "Готовка")
        #expect(fix("ujnjdrb", [abc, russian, ukrainian]) == "готовки")
        #expect(fix("ujnjdrjq", [abc, russian, ukrainian]) == "готовкой")
        // Typed in Russian, it's a word: left as it is.
        #expect(fix("готовка", [abc, russian, ukrainian]) == nil)
    }

    /// A long name in code reads as one long word in the other layout, which Apple's Ukrainian dictionary lets
    /// through at 37 letters or more: longer than words get, it's none.
    @Test func longNamesInCodeStay() {
        #expect(!speller.isWord("цльутгшеуьшвутешашукщзутдштлшттуццштвщц", in: "uk"))
        #expect(fix("wkmenuitemidentifieropenlinkinnewwindow", [abc, russian, ukrainian]) == nil)
        #expect(fix("reloadignoringlocalandremotecachedata", [abc, russian, ukrainian]) == nil)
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
        // Three letters are one of them too, when they read as a common word: "ytn" is "нет".
        #expect(plan("ytn z ghbdtn ")?.replacement == "нет я привет ")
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

    /// Short words typed with the wrong layout on, each too short to tell by alone ("пщ"), or a word of its own elsewhere
    /// ("еру" is one in Ukrainian), fixed by the words around them: as a run of two or more, after a word in the layout
    /// they read in, or before one typed in it by hand.
    @Test func shortWordsAreFixedByTheWordsAroundThem() {
        let ids = [abc, russian, ukrainian]
        // "I go to the school", typed with Russian on up to "the".
        let run = plan("Ш пщ ещ еру ", ids: ids)
        #expect(run?.expected == "Ш пщ ещ еру " && run?.replacement == "I go to the ")
        #expect(run?.conversion.to.id == abc)
        #expect(run?.words == ["Ш", "пщ", "ещ", "еру"])
        #expect(plan("Ш пщ ", ids: ids)?.replacement == "I go ")
        // The layout switched by hand before "school": the run before it.
        #expect(plan("Ш пщ ещ еру school ", ids: ids)?.replacement == "I go to the school ")
        // One alone, after words in the layout it reads in.
        #expect(plan("I go to еру ", ids: ids)?.replacement == "the ")
        // Russian typed with ABC on.
        #expect(plan("z yt pyf. ", ids: ids)?.replacement == "я не знаю ")
        #expect(plan("z yt ", ids: [abc, russian])?.replacement == "я не ")
        // A word only Ukrainian has: Ukrainian, which typing goes on in.
        #expect(plan("lj vb ", ids: ids)?.replacement == "до ми ")
        #expect(plan("lj vb ", ids: ids)?.conversion.to.id == ukrainian)
        // Words both Russian and Ukrainian have: which one isn't known yet, till a word that tells.
        #expect(plan("lj yf ", ids: ids) == nil)
        #expect(plan("lj yf vsq ", ids: ids)?.replacement == "до на мій ")
        #expect(plan("lj yf ", ids: [abc, russian])?.replacement == "до на ")
    }

    /// Short words typed as they're meant stay: real phrases of short words, a capital letter that names something,
    /// abbreviations, and a word alone before or after others in the other script.
    @Test func shortWordsTypedAsMeantStay() {
        let ids = [abc, russian, ukrainian]
        for text in ["я не знаю ", "он и она ", "да и нет ", "а ты где ", "что это за ", "ну и что ", "мы с ним ", "так и быть ",
                     "I go to the school ", "it is on the way ", "you and me ", "how are you ", "I'm on my way ", "ok so ",
                     "plan A vs B ", "Plan B ", "vitamin C ", "вариант B ", "Export a CSV ", "CSV ", "API key ", "%s там ",
                     "файл PDF ", "до ми ", "ми ", "the ", "Ш "] {
            #expect(plan(text, ids: ids) == nil, "\(text)")
        }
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

    /// Short words typed with the wrong layout on are fixed as a run in a page's field too.
    @Test func shortWordsAreFixedAsARun() async {
        let (webView, typing, switches) = await page("<input value=\"Ш пщ ещ еру \">")
        switches.current = russian
        #expect(await typing.wordEnded())
        #expect(await value(webView) == "I go to the ")
        #expect(switches.made == [abc])
    }

    /// A word split by ABC's punctuation keys, which are Russian letters, is fixed in a page's field too.
    @Test func aWordSplitByPunctuationKeysIsFixed() async {
        let (webView, typing, switches) = await page("<input value=\"uhf;lfyt \">")
        #expect(await typing.wordEnded())
        #expect(await value(webView) == "граждане ")
        #expect(switches.made == [russian])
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

    /// Whether the page is asked to keep still (the Mac reduces motion): then nothing lights.
    private func reducesMotion(_ webView: WKWebView) async -> Bool {
        (try? await webView.evaluateJavaScript("matchMedia('(prefers-reduced-motion: reduce)').matches") as? Bool) ?? false
    }

    private func lit(_ webView: WKWebView) async -> Int? {
        try? await webView.evaluateJavaScript("document.querySelectorAll('kavoom-light').length") as? Int
    }

    /// The word put right comes in lit over the field, in a layer of Kavoom's own that's gone in under a second; the
    /// field keeps just the fixed word. A fix taken back isn't lit.
    @Test func aFixedWordIsLitOverTheField() async {
        for field in ["<input value=\"ghbdtn \">", "<textarea>ok ghbdtn </textarea>", "<div contenteditable>ghbdtn&nbsp;</div>"] {
            let (webView, typing, _) = await page(field)
            let still = await reducesMotion(webView)
            #expect(await typing.wordEnded(), "\(field)")
            #expect(await lit(webView) == (still ? 0 : 1), "\(field)")
            #expect(await value(webView)?.replacingOccurrences(of: "\u{A0}", with: " ").hasSuffix("привет ") == true, "\(field)")
            try? await Task.sleep(for: .seconds(1))
            #expect(await lit(webView) == 0, "\(field)")
            if let fix = typing.lastFix { await typing.takeBack(fix) }
            #expect(await lit(webView) == 0, "\(field)")
        }
    }

    /// Where each lit character is drawn: over the field's own, inside its border and padding, scrolled as it is.
    @Test func theLightLiesOverTheWord() async throws {
        let (webView, _, _) = await page("<input style=\"position:absolute;left:20px;top:30px;width:200px;border:2px solid;padding:3px 10px;font:16px Helvetica\" value=\"ok привет\">")
        guard !(await reducesMotion(webView)) else { return }
        let script = PageLayoutTyping.lightSource + "const el = document.querySelector('input'); return mnLight.field(el, 3, 9, '#ff0000');"
        let boxes = try #require(try await webView.runOwnScript(script, asFunction: true) as? [[String: Any]])
        #expect(boxes.map { $0["ch"] as? String } == ["п", "р", "и", "в", "е", "т"])
        let lefts = boxes.compactMap { $0["left"] as? Double }, tops = boxes.compactMap { $0["top"] as? Double }
        // "ok " before it, from the padding's edge on: a few dozen points in, rising left to right, on one line.
        #expect(lefts.count == 6 && lefts[0] > 20 + 2 + 10 + 10 && lefts[0] < 20 + 2 + 10 + 40)
        #expect(zip(lefts, lefts.dropFirst()).allSatisfy { $0 < $1 })
        #expect(Set(tops.map { Int($0.rounded()) }).count == 1 && tops[0] > 30 && tops[0] < 30 + 30)
        // A long value scrolled to its end: what's drawn stays inside the field.
        _ = try? await webView.evaluateJavaScript("""
        (() => { const el = document.querySelector('input'); el.value = 'слово '.repeat(20) + 'привет'; el.setSelectionRange(el.value.length, el.value.length); el.scrollLeft = 100000; return 1 })()
        """)
        let end = try #require(try await webView.runOwnScript(PageLayoutTyping.lightSource + """
        const el = document.querySelector('input'); return mnLight.field(el, el.value.length - 6, el.value.length, '#ff0000');
        """, asFunction: true) as? [[String: Any]])
        let last = try #require(end.last)
        #expect(((last["left"] as? Double) ?? 0) + ((last["width"] as? Double) ?? 0) <= 20 + 2 + 200 + 20 + 2)
        #expect(((last["left"] as? Double) ?? 0) > 20 + 100)
    }

    /// The page's own corrections are found by what changed: from the first character that differs to the last.
    @Test func whatACorrectionChangedIsFound() async throws {
        let (webView, _, _) = await page("<input value=\"x\">")
        let script = PageLayoutTyping.lightSource + """
        return [mnLight.changed('teh cat ', 'the cat '), mnLight.changed('a b', 'a b'), mnLight.changed('ok ghbdtn', 'ok привет'), mnLight.changed('ab', 'abc')];
        """
        let answer = try #require(try await webView.runOwnScript(script, asFunction: true) as? [Any])
        #expect(answer.count == 4)
        #expect(answer[0] as? [Int] == [1, 3])
        #expect(answer[1] is NSNull || (answer[1] as? [Int]) == nil)
        #expect(answer[2] as? [Int] == [3, 9])
        #expect(answer[3] as? [Int] == [2, 3])
    }

    /// The position math on its own: a field drawn at one and a half times its size (page zoom, a transform) is
    /// measured on a copy of its own size scaled as it is, its text shown inside its border, and a character moved as
    /// far as its text is scrolled, scaled too.
    @Test func whereAFieldsTextIsLaidOut() async throws {
        let (webView, _, _) = await page("<input value=\"x\">")
        let script = PageLayoutTyping.lightSource + """
        const styles = { 'border-left-width': '2px', 'border-top-width': '1px', 'border-right-width': '2px', 'border-bottom-width': '1px',
                         'padding-top': '3px', 'padding-bottom': '3px', 'padding-left': '10px', 'font-size': '16px', 'letter-spacing': '1px',
                         'text-indent': '4px', 'direction': 'rtl' };
        const shape = mnLight.geometry({ left: 100, top: 50, width: 300, height: 39 }, { width: 200, height: 26 }, styles, true);
        const area = mnLight.geometry({ left: 0, top: 0, width: 200, height: 80 }, { width: 200, height: 80 }, styles, false);
        return { scale: shape.scale, copy: shape.copy, clip: shape.clip, areaCopy: area.copy,
                 placed: mnLight.placed({ left: 150, top: 60, width: 9, height: 18 }, { left: 40, top: 6 }, 1.5) };
        """
        let answer = try #require(try await webView.runOwnScript(script, asFunction: true) as? [String: Any])
        #expect(answer["scale"] as? Double == 1.5)
        let copy = try #require(answer["copy"] as? [String: String])
        #expect(copy["left"] == "100px" && copy["top"] == "50px" && copy["width"] == "200px" && copy["height"] == "26px")
        #expect(copy["transform"] == "scale(1.5)" && copy["transform-origin"] == "0 0")
        // One line in the middle of the field: as tall as inside its border and padding.
        #expect(copy["line-height"] == "18px" && copy["white-space"] == "pre")
        #expect(copy["letter-spacing"] == "1px" && copy["text-indent"] == "4px" && copy["direction"] == "rtl" && copy["padding-left"] == "10px")
        let area = try #require(answer["areaCopy"] as? [String: String])
        #expect(area["white-space"] == "pre-wrap" && area["overflow-wrap"] == "break-word" && area["transform"] == "none")
        let clip = try #require(answer["clip"] as? [String: Double])
        #expect(clip == ["left": 103, "top": 51.5, "width": 294, "height": 36])
        let placed = try #require(answer["placed"] as? [String: Double])
        #expect(placed == ["left": 90, "top": 51, "width": 9, "height": 18])
    }

    /// A field drawn larger than its size (a transform, as page zoom draws it) is lit where it shows.
    @Test func aScaledFieldIsLitWhereItShows() async throws {
        let (webView, _, _) = await page("<input style=\"position:absolute;left:10px;top:10px;width:200px;border:0;padding:0 5px;font:16px Helvetica;transform:scale(2);transform-origin:0 0\" value=\"ok привет\">")
        guard !(await reducesMotion(webView)) else { return }
        let plain = try #require(try await webView.runOwnScript(PageLayoutTyping.lightSource + """
        const el = document.querySelector('input'); el.style.transform = 'none'; const boxes = mnLight.field(el, 3, 9, '#ff0000');
        el.style.transform = 'scale(2)'; return boxes;
        """, asFunction: true) as? [[String: Any]])
        let scaled = try #require(try await webView.runOwnScript(PageLayoutTyping.lightSource + """
        const el = document.querySelector('input'); return mnLight.field(el, 3, 9, '#ff0000');
        """, asFunction: true) as? [[String: Any]])
        let x = { (boxes: [[String: Any]], index: Int) in (boxes[index]["left"] as? Double ?? 0) - 10 }
        #expect(plain.count == 6 && scaled.count == 6)
        #expect(abs(x(scaled, 0) - 2 * x(plain, 0)) < 2)
        #expect(abs(x(scaled, 5) - 2 * x(plain, 5)) < 2)
    }

    /// A component's own field (in an open shadow root) is fixed and lit too.
    @Test func aComponentsOwnFieldIsFixedAndLit() async throws {
        let (webView, typing, switches) = await page("<div id=box></div>")
        _ = try? await webView.evaluateJavaScript("""
        (() => {
          const root = document.getElementById('box').attachShadow({ mode: 'open' });
          root.innerHTML = '<input value="ghbdtn ">';
          const el = root.querySelector('input');
          el.focus();
          el.setSelectionRange(el.value.length, el.value.length);
          return 1;
        })()
        """)
        let still = await reducesMotion(webView)
        #expect(await typing.wordEnded())
        let value = try? await webView.evaluateJavaScript("document.getElementById('box').shadowRoot.querySelector('input').value") as? String
        #expect(value == "привет ")
        #expect(switches.made == [russian])
        #expect(await lit(webView) == (still ? 0 : 1))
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

    /// Typed with ABC on, the layout switched by hand to Russian before the space: the word is fixed all the same,
    /// and the layout, on already, stays.
    @Test func aWordIsFixedAfterTheLayoutWasSwitchedByHand() {
        let (textView, typing, switches, window) = field("ujnjdrf ")
        defer { window.close() }
        typing.layouts = { KeyboardLayout.installed([abc, russian, ukrainian]) }
        switches.current = russian
        #expect(typing.wordEnded(in: textView))
        #expect(textView.string == "готовка ")
        #expect(switches.made.isEmpty)
        // Taken back, it stays on Russian, which it was on.
        #expect(typing.deleteBackward(in: textView))
        #expect(textView.string == "ujnjdrf ")
        #expect(switches.made.isEmpty)
    }

    /// "I go to the" typed with Russian on is fixed as a run at the space after "the", the layout switched once; typed
    /// on in English by hand ("school"), it's fixed with it and the layout, on already, stays.
    @Test func shortWordsAreFixedAsARun() {
        let (textView, typing, switches, window) = field("Ш пщ ещ еру ")
        defer { window.close() }
        typing.layouts = { KeyboardLayout.installed([abc, russian, ukrainian]) }
        switches.current = russian
        #expect(typing.wordEnded(in: textView))
        #expect(textView.string == "I go to the ")
        #expect(switches.made == [abc])
        // Delete right after: all of it back as typed, the layout back.
        #expect(typing.deleteBackward(in: textView))
        #expect(textView.string == "Ш пщ ещ еру ")
        #expect(switches.current == russian)
        let (byHand, handTyping, handSwitches, handWindow) = field("Ш пщ ещ еру school ")
        defer { handWindow.close() }
        handTyping.layouts = { KeyboardLayout.installed([abc, russian, ukrainian]) }
        #expect(handTyping.wordEnded(in: byHand))
        #expect(byHand.string == "I go to the school ")
        #expect(handSwitches.made.isEmpty)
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
    /// A browser window as the bar sees it (the other suites here use it too).
    final class Host: CommandBarHost {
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

    /// "ujnjdrf торта" for "готовка торта": the first word, typed with ABC on, is fixed at the pause after it or at
    /// the space, the layout switched by hand before it or not.
    @Test func aWordOnlyTheLemmatizerKnowsIsFixed() async throws {
        let (bar, host, switches) = bar()
        defer { bar.dismiss(restoringFocus: false) }
        bar.layoutTyping.layouts = { KeyboardLayout.installed([abc, russian, ukrainian]) }
        type("ujnjdrf", into: bar, host)
        await pause()
        #expect(bar.debugFieldText == "готовка")
        #expect(switches.made == [russian])
        let (switched, switchedHost, switchedSwitches) = self.bar(on: russian)
        defer { switched.dismiss(restoringFocus: false) }
        switched.layoutTyping.layouts = { KeyboardLayout.installed([abc, russian, ukrainian]) }
        type("ujnjdrf ", into: switched, switchedHost)
        // The space, as the field's own fix as you type hears it.
        let editor = try #require(switchedHost.window?.firstResponder as? NSTextView)
        #expect(switched.layoutTyping.wordEnded(in: editor))
        #expect(switched.debugFieldText == "готовка ")
        type("торта", into: switched, switchedHost)
        await pause()
        #expect(switched.debugFieldText == "готовка торта")
        #expect(switchedSwitches.made.isEmpty)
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

    /// Short words typed with Russian on, then a word typed in English by hand: a pause fixes them with it.
    @Test func shortWordsBeforeAWordTypedByHandAreFixed() async {
        let (bar, host, switches) = bar()
        defer { bar.dismiss(restoringFocus: false) }
        type("Ш пщ ещ еру school", into: bar, host)
        await pause()
        #expect(bar.debugFieldText == "I go to the school")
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

/// A word put right comes in lit in Kavoom's own fields: those that fix the layout edit in an editor of their own that
/// draws the light (`GlowingFieldEditor`), and the chat's field fixes the layout as they do.
@MainActor
@Suite(.serialized)
struct CorrectionLightTests {
    /// A window that says it's in front, so a field's editor sets up its caret as it would there.
    private final class FrontWindow: NSWindow {
        override var isKeyWindow: Bool { true }
        override var canBecomeKey: Bool { true }
    }

    private func window() -> NSWindow {
        let window = FrontWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        return window
    }

    /// A field in `window`, typed in, on ABC and Russian, switching only `Switches`.
    private func field(fixes: Bool = true, in window: NSWindow) -> (PlainTextField, Switches) {
        let field = PlainTextField(font: Tokens.Font.title(.regular), placeholder: "")
        field.frame = NSRect(x: 10, y: 10, width: 400, height: 30)
        field.fixesLayoutAsYouType = fixes
        let switches = Switches()
        field.layoutTyping.switchLayout = { switches.select($0) }
        field.layoutTyping.currentLayout = { switches.current }
        field.layoutTyping.layouts = { KeyboardLayout.installed([abc, russian]) }
        field.layoutTyping.isOn = { true }
        field.layoutTyping.defaults = UserDefaults(suiteName: "correction-light-\(UUID().uuidString)")!
        window.contentView?.addSubview(field)
        window.makeFirstResponder(field)
        return (field, switches)
    }

    private func type(_ text: String, in editor: NSTextView) {
        editor.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
    }

    private func sparks(_ editor: NSTextView?) -> [NSRange] {
        ((editor as? GlowingFieldEditor)?.glow?.sparks ?? []).map(\.range)
    }

    private static func characters(_ location: Int, _ count: Int) -> [NSRange] {
        (location..<location + count).map { NSRange(location: $0, length: 1) }
    }

    @Test func aFieldThatFixesTheLayoutEditsInItsOwnEditor() async throws {
        let window = window()
        defer { window.close() }
        let (fixing, _) = field(in: window)
        let editor = try #require(fixing.currentEditor() as? GlowingFieldEditor)
        // TextKit 1, which the light is drawn in, set up as the window's editor is.
        #expect(editor.textLayoutManager == nil)
        #expect(editor.isFieldEditor && !editor.isRichText && editor.allowsUndo && !editor.drawsBackground)
        #expect(editor.textContainer?.lineFragmentPadding == 2)
        // The Mac's caret, which the command bar's own is drawn inside (`SmoothCaret`), is there as with the window's.
        editor.updateInsertionPointStateAndRestartTimer(true)
        try? await Task.sleep(for: .milliseconds(200))
        func caret(_ view: NSView) -> Bool { view is NSTextInsertionIndicator || view.subviews.contains(where: caret) }
        #expect(caret(fixing))
        // A field that doesn't fix the layout edits in the window's, and the first comes back to its own.
        let (plain, _) = field(fixes: false, in: window)
        #expect(plain.currentEditor() != nil && !(plain.currentEditor() is GlowingFieldEditor))
        window.makeFirstResponder(fixing)
        #expect(fixing.currentEditor() === editor)
    }

    @Test func aFixedWordComesInLitAndTakenBackIsnt() throws {
        let window = window()
        defer { window.close() }
        let (field, switches) = field(in: window)
        let editor = try #require(field.currentEditor() as? GlowingFieldEditor)
        type("ok ghbdtn ", in: editor)
        // Typing itself isn't lit.
        #expect(sparks(editor).isEmpty)
        #expect(field.layoutTyping.wordEnded(in: editor))
        #expect(editor.string == "ok привет ")
        #expect(switches.made == [russian])
        if !Tokens.Motion.reduceMotion { #expect(sparks(editor) == Self.characters(3, 6)) }
        #expect(field.layoutTyping.deleteBackward(in: editor))
        #expect(editor.string == "ok ghbdtn ")
        #expect(sparks(editor).isEmpty)
    }

    /// The Mac's own correction comes in lit too: made as the space after the word goes in, it replaces the word with
    /// another. Text put in after what's typed (the command bar's completion) isn't one.
    @Test func theMacsCorrectionComesInLit() async throws {
        let window = window()
        defer { window.close() }
        let (field, _) = field(in: window)
        let editor = try #require(field.currentEditor() as? GlowingFieldEditor)
        type("teh", in: editor)
        // As AppKit corrects as the space goes in: the word replaced while the space is being typed.
        var corrected = false
        let watch = NotificationCenter.default.addObserver(forName: NSText.didChangeNotification, object: editor, queue: nil) { _ in
            MainActor.assumeIsolated {
                guard !corrected, editor.string == "teh " else { return }
                corrected = true
                editor.replaceCharacters(in: NSRange(location: 0, length: 3), with: "the")
            }
        }
        defer { NotificationCenter.default.removeObserver(watch) }
        type(" ", in: editor)
        #expect(editor.string == "the ")
        // Lit once the edit is done.
        try? await Task.sleep(for: .milliseconds(50))
        if !Tokens.Motion.reduceMotion { #expect(sparks(editor) == Self.characters(0, 3)) }
        // Text put in after what's typed, as the command bar puts its completion, while typing goes in.
        let before = sparks(editor).count
        editor.glow?.typing = "e"
        editor.replaceCharacters(in: NSRange(location: 4, length: 0), with: "end")
        editor.glow?.typing = nil
        try? await Task.sleep(for: .milliseconds(50))
        #expect(sparks(editor).count == before)
    }

    /// A space ending a word the layout fix will fix holds the Mac's correction back; its corrections checked before
    /// the fix aren't made to the fixed word.
    @Test func theMacsCorrectionGivesWayToTheLayoutFix() throws {
        let window = window()
        defer { window.close() }
        let (field, _) = field(in: window)
        let editor = try #require(field.currentEditor() as? GlowingFieldEditor)
        type("ok ghbdtn", in: editor)
        #expect(field.layoutTyping.willFix(in: editor))
        editor.isAutomaticSpellingCorrectionEnabled = true
        var during: Bool?
        field.layoutTyping.inserting(" ", in: editor) { during = editor.isAutomaticSpellingCorrectionEnabled }
        #expect(during == false)
        #expect(editor.isAutomaticSpellingCorrectionEnabled)
        type(" ", in: editor)
        #expect(field.layoutTyping.wordEnded(in: editor))
        let stale = NSTextCheckingResult.correctionCheckingResult(range: NSRange(location: 3, length: 6), replacementString: "ghetto")
        let other = NSTextCheckingResult.correctionCheckingResult(range: NSRange(location: 0, length: 2), replacementString: "OK")
        #expect(field.layoutTyping.corrections([stale, other], in: editor) == [other])
        // A word that's meant: the Mac's correction stays on.
        type("helo", in: editor)
        #expect(!field.layoutTyping.willFix(in: editor))
        field.layoutTyping.inserting(" ", in: editor) { during = editor.isAutomaticSpellingCorrectionEnabled }
        #expect(during == true)
    }

    /// The command bar still completes and selects as it did, in its own editor, and its completion isn't lit.
    @Test func theCommandBarStillCompletes() async throws {
        let space = Library.shared.spaces[0].id
        let manager = TabManager(spaceID: space)
        defer { manager.invalidate() }
        manager.newTab(url: URL(string: "https://zqxlayout.example/")!, spaceID: space, select: false, title: "zqx layout")
        let host = CommandBarLayoutFixTests.Host()
        host.tabs = manager
        host.profile = Profiles.shared.profile(forSpace: space)
        let bar = CommandBarController(host: host)
        bar.asksForSuggestions = false
        bar.layoutTyping.isOn = { false }
        bar.show(mode: .newTab)
        defer { bar.dismiss(restoringFocus: false) }
        let editor = try #require(host.window?.firstResponder as? GlowingFieldEditor)
        bar.debugTypeKeys("zqx")
        try? await Task.sleep(for: .milliseconds(400))
        #expect(bar.debugFieldText == "zqxlayout.example")
        #expect(editor.selectedRange() == NSRange(location: 3, length: 14))
        #expect(sparks(editor).isEmpty)
        // A letter that agrees keeps it; Esc takes it back, leaving what's typed.
        bar.debugTypeKeys("l")
        #expect(bar.debugFieldText == "zqxlayout.example")
        #expect(editor.selectedRange() == NSRange(location: 4, length: 13))
        editor.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        #expect(bar.debugFieldText == "zqxl")
        #expect(editor.selectedRange() == NSRange(location: 4, length: 0))
        #expect(sparks(editor).isEmpty)
    }
}

/// The chat's field fixes the layout in prose, as Kavoom's other fields do, and lights the fix; never in code.
@MainActor
struct ChatFieldLayoutTests {
    private func chatField(prose: Bool = true) throws -> (MultilineField, NSTextView, Switches, NSWindow) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let field = MultilineField(text: "")
        field.frame = NSRect(x: 10, y: 10, width: 400, height: 120)
        field.isProse = prose
        field.lightsCorrections = true
        window.contentView?.addSubview(field)
        field.layout()
        let switches = Switches()
        field.layoutTyping.switchLayout = { switches.select($0) }
        field.layoutTyping.currentLayout = { switches.current }
        field.layoutTyping.layouts = { KeyboardLayout.installed([abc, russian]) }
        field.layoutTyping.isOn = { true }
        field.layoutTyping.defaults = UserDefaults(suiteName: "chat-layout-\(UUID().uuidString)")!
        let textView = try #require(field.subviews.compactMap { $0 as? NSScrollView }.first?.documentView as? NSTextView)
        field.focus()
        return (field, textView, switches, window)
    }

    private func type(_ text: String, in textView: NSTextView) {
        textView.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
    }

    @Test func proseIsFixedWordByWordAndDeleteTakesItBack() throws {
        let (field, textView, switches, window) = try chatField()
        defer { window.close() }
        for word in ["ntcnbhjdfybt ", ",jkmijq ", "vjltkb "] {
            type(word, in: textView)
            #expect(field.layoutTyping.wordEnded(in: textView), "\(word)")
        }
        #expect(field.text == "тестирование большой модели ")
        #expect(switches.made == [russian])
        if !Tokens.Motion.reduceMotion { #expect((textView.layoutManager as? GlowingTextLayout)?.sparks.isEmpty == false) }
        // Delete right after: the last word back as typed, the word left alone from then on, and the layout as it was
        // before that fix: Russian, which the first word's fix switched to.
        textView.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        #expect(field.text == "тестирование большой vjltkb ")
        #expect(switches.made == [russian])
        #expect(LayoutAutoFix.exceptions(in: field.layoutTyping.defaults).contains("vjltkb"))
    }

    /// A field for code (script arguments, JSON) doesn't hand Delete to the fixing: it deletes.
    @Test func codeIsLeftAlone() throws {
        let (field, textView, _, window) = try chatField(prose: false)
        defer { window.close() }
        type("ghbdtn ", in: textView)
        // Fixed by hand here, which typing never does in code: Delete is still Delete.
        #expect(field.layoutTyping.wordEnded(in: textView))
        textView.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        #expect(field.text == "привет")
    }
}

/// The chat's composer: a card with the text above a row of buttons, its field part of it.
@MainActor
struct ChatComposerTests {
    private func textArea(of field: MultilineField) throws -> NSScrollView {
        try #require(field.subviews.compactMap { $0 as? NSScrollView }.first)
    }

    @Test func aBareFieldHasNoFillAndNoRingOfItsOwn() throws {
        let field = MultilineField(text: "")
        field.frame = NSRect(x: 0, y: 0, width: 300, height: 80)
        field.isBare = true
        field.cornerRadius = 24
        field.layout()
        #expect(field.layer?.borderWidth == 0)
        #expect(field.layer?.backgroundColor == nil)
        #expect(field.layer?.cornerRadius == 24)
        // The text fills it, to its edges, where a framed field keeps a hair of ring round it.
        #expect(try textArea(of: field).frame == field.bounds)
        field.isBare = false
        field.layout()
        #expect(field.layer?.borderWidth == 1.5)
        #expect(try textArea(of: field).frame == field.bounds.insetBy(dx: 1.5, dy: 1.5))
    }

    @Test func theRoomUnderTheTextKeepsItAboveTheRow() throws {
        let field = MultilineField(text: "")
        field.frame = NSRect(x: 0, y: 0, width: 300, height: 100)
        field.isBare = true
        field.bottomReserve = 40
        field.layout()
        let area = try textArea(of: field)
        // A view that isn't flipped counts from its bottom: the room is the bottom 40, the text the 60 above it.
        #expect(area.frame.height == 60 && area.frame.minY == 40)
        field.trailingReserve = 50
        field.layout()
        #expect(try textArea(of: field).frame.width == 250)
    }

    @Test func theCardIsAFilledFieldWhereThereIsNoGlass() {
        let card = ComposerCard(frame: NSRect(x: 0, y: 0, width: 300, height: 76))
        card.radius = 24
        card.layout()
        // The test host has no glass; the card draws its own fill and edge, rounded to its radius.
        #expect(!card.usesGlass)
        #expect(card.layer?.cornerRadius == 24)
        #expect(card.layer?.backgroundColor != nil && card.layer?.borderWidth ?? 0 > 0)
        // Never rounder than half its height.
        card.frame = NSRect(x: 0, y: 0, width: 300, height: 30)
        card.layout()
        #expect(card.layer?.cornerRadius == 15)
        // It only shows: clicks go to what's over it.
        #expect(card.hitTest(NSPoint(x: 10, y: 10)) == nil)
    }
}
