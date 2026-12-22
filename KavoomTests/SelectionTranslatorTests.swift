import Foundation
import Testing
import WebKit
@testable import Kavoom

/// The Translate button beside selected text: what language the words are taken to be in, where the button and its
/// card go, and what the page says about a selection.
@MainActor
struct SelectionTranslatorTests {
    private static let german = Locale.Language(identifier: "de")
    private static let russian = Locale.Language(identifier: "ru")
    private static let japanese = Locale.Language(identifier: "ja")

    // MARK: Language

    @Test func aFewWordsInThePagesLettersAreInItsLanguage() {
        #expect(PageTranslator.selectionLanguage("Haus", page: Self.german)?.languageCode == "de")
        #expect(PageTranslator.selectionLanguage("東京", page: Self.japanese)?.languageCode == "ja")
    }

    @Test func aFewWordsInOtherLettersAreNotThePages() {
        // A Latin word on a Russian page can't be Russian.
        #expect(PageTranslator.selectionLanguage("Haus", page: Self.russian)?.languageCode != "ru")
        #expect(PageTranslator.selectionLanguage("привет, как дела", page: Locale.Language(identifier: "en"))?.languageCode == "ru")
    }

    @Test func enoughWordsAreToldFromTheirOwn() {
        let english = "We spent most of the week walking along the river and eating far too many dumplings with friends."
        #expect(PageTranslator.selectionLanguage(english, page: Self.russian)?.languageCode == "en")
        #expect(PageTranslator.selectionLanguage(english, page: Self.german)?.languageCode == "en")
    }

    @Test func noLettersNoLanguage() {
        #expect(PageTranslator.selectionLanguage("12 345, 67", page: Self.german) == nil)
        #expect(PageTranslator.selectionLanguage("", page: nil) == nil)
    }

    // MARK: The pointer over the page

    /// Under something else of the window (Settings, Reader, a panel) the page doesn't answer the pointer: the moves
    /// are what's over it. Beside it, and once it's gone, they're the page's again.
    @Test func thePageUnderSomethingElseIsCovered() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.titled], backing: .buffered, defer: true)
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        window.contentView = content
        let page = BrowserWebView(frame: content.bounds, configuration: WKWebViewConfiguration())
        content.addSubview(page)
        let cover = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 600))
        content.addSubview(cover)
        #expect(page.pageIsCovered(at: NSPoint(x: 200, y: 300)))
        #expect(!page.pageIsCovered(at: NSPoint(x: 600, y: 300)))
        cover.isHidden = true
        #expect(!page.pageIsCovered(at: NSPoint(x: 200, y: 300)))
        // A view of Kavoom's own inside the page that isn't the Translate button or its card is the page's, as WebKit's are.
        let inside = NSView(frame: NSRect(x: 500, y: 0, width: 100, height: 100))
        page.addSubview(inside)
        #expect(!page.pageIsCovered(at: NSPoint(x: 550, y: 50)))
    }

    /// WebKit follows the pointer through tracking areas of its own, owned by an object of its own, so the page's
    /// `mouseMoved` never sees those moves: over something covering the page (the floating chat, the slid-out sidebar)
    /// they're put aside, and the page doesn't light up under it; back over the page, they're back.
    @Test func overSomethingCoveringItThePageStopsFollowingThePointer() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.titled], backing: .buffered, defer: true)
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        window.contentView = content
        let page = BrowserWebView(frame: content.bounds, configuration: WKWebViewConfiguration())
        content.addSubview(page)
        content.addSubview(NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 600)))
        func isWatch(_ area: NSTrackingArea) -> Bool { area.owner.map { String(describing: type(of: $0)) } == "CoverWatch" }
        // WebKit's: not a view's (its cursor's is the page's own), not the watch.
        func webKits() -> [NSTrackingArea] { page.trackingAreas.filter { !($0.owner is NSView) && !isWatch($0) } }
        let all = webKits().count
        try #require(all > 0)
        try #require(page.trackingAreas.contains(where: isWatch))
        func move(to point: NSPoint) {
            guard let event = NSEvent.mouseEvent(with: .mouseMoved, location: point, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                                                 context: nil, eventNumber: 0, clickCount: 0, pressure: 0) else { return }
            for area in page.trackingAreas where isWatch(area) { (area.owner as? NSResponder)?.mouseMoved(with: event) }
        }
        move(to: NSPoint(x: 600, y: 300))
        #expect(webKits().count == all)
        move(to: NSPoint(x: 200, y: 300))
        #expect(webKits().isEmpty)
        move(to: NSPoint(x: 250, y: 320))
        #expect(webKits().isEmpty)
        move(to: NSPoint(x: 600, y: 300))
        #expect(webKits().count == all)
    }

    // MARK: Where it goes

    private static let page = NSRect(x: 0, y: 0, width: 800, height: 600)

    @Test func theButtonIsJustPastTheEndOfTheSelection() {
        let line = NSRect(x: 100, y: 200, width: 8, height: 18)
        let chip = SelectionTranslator.chipFrame(after: line, in: Self.page, side: 28, gap: 4, margin: 8)
        #expect(chip == NSRect(x: 112, y: 222, width: 28, height: 28))
    }

    @Test func theButtonStaysInsideThePage() {
        // At the right edge it comes back in; at the bottom it goes over the line instead.
        let right = SelectionTranslator.chipFrame(after: NSRect(x: 790, y: 100, width: 8, height: 18), in: Self.page, side: 28, gap: 4, margin: 8)
        #expect(right.maxX == 792)
        let bottom = SelectionTranslator.chipFrame(after: NSRect(x: 100, y: 570, width: 8, height: 18), in: Self.page, side: 28, gap: 4, margin: 8)
        #expect(bottom.maxY == 566)
    }

    @Test func theCardOpensUnderTheButtonOrOverTheLine() {
        let line = NSRect(x: 100, y: 200, width: 8, height: 18)
        let chip = NSRect(x: 112, y: 222, width: 28, height: 28)
        let below = SelectionTranslator.cardFrame(size: NSSize(width: 340, height: 120), under: chip, line: line, in: Self.page, gap: 4, margin: 8)
        #expect(below == NSRect(x: 112, y: 254, width: 340, height: 120))
        // No room under it: over the line.
        let low = NSRect(x: 100, y: 500, width: 8, height: 18)
        let lowChip = NSRect(x: 112, y: 522, width: 28, height: 28)
        let above = SelectionTranslator.cardFrame(size: NSSize(width: 340, height: 120), under: lowChip, line: low, in: Self.page, gap: 4, margin: 8)
        #expect(above == NSRect(x: 112, y: 376, width: 340, height: 120))
        // Near the right edge, it moves left to stay inside.
        let edge = SelectionTranslator.cardFrame(size: NSSize(width: 340, height: 120), under: NSRect(x: 700, y: 222, width: 28, height: 28),
                                                 line: line, in: Self.page, gap: 4, margin: 8)
        #expect(edge.maxX == 792)
    }

    @Test func aCardTallerThanEitherSideIsCutToTheRoomier() {
        let line = NSRect(x: 100, y: 200, width: 8, height: 18)
        let chip = NSRect(x: 112, y: 222, width: 28, height: 28)
        let card = SelectionTranslator.cardFrame(size: NSSize(width: 340, height: 500), under: chip, line: line, in: Self.page, gap: 4, margin: 8)
        #expect(card.minY == 254)
        #expect(card.maxY == 592)
    }

    @Test func pointsPerCSSPixelFollowThePagesWidth() {
        #expect(SelectionTranslator.scale(viewWidth: 1200, pageWidth: 1000, zoom: 1) == 1.2)
        // No width from the page: the zoom.
        #expect(SelectionTranslator.scale(viewWidth: 1200, pageWidth: 0, zoom: 1.5) == 1.5)
    }

    @Test func paragraphsAreTranslatedOneByOne() {
        let (all, worded) = TextTranslationHost.lines(of: "Erster Absatz.\r\n\n2024\nZweiter Absatz.")
        #expect(all == ["Erster Absatz.", "", "2024", "Zweiter Absatz."])
        #expect(worded == [0, 3])
    }

    // MARK: The language it's translated into

    private static let listed: [(id: String, name: String)] = [
        ("zh", "Chinese"), ("zh-TW", "Chinese (Taiwan)"), ("en", "English"), ("en-GB", "English (United Kingdom)"),
        ("de", "German"), ("de-AT", "German (Austria)"), ("ru", "Russian"),
    ]

    /// The card's menu lists the languages Apple translates into, but not the selection's own, with the one it's
    /// translated into now chosen, found by its id or, for a Mac in a variant the list doesn't name, by its language.
    @Test func theMenuChoosesTheLanguageItsTranslatedIntoNow() {
        let fromGerman = SelectionTranslator.targetChoices(Self.listed, source: Self.german, current: Locale.Language(identifier: "ru-RU"), name: "Russian")
        #expect(fromGerman.choices.map(\.id) == ["zh", "zh-TW", "en", "en-GB", "ru"])
        #expect(fromGerman.choices[fromGerman.chosen].id == "ru")
        let british = SelectionTranslator.targetChoices(Self.listed, source: Self.german, current: Locale.Language(identifier: "en-GB"), name: "English")
        #expect(british.choices[british.chosen].id == "en-GB")
        // English as written in Germany: the list's English. Traditional Chinese of Hong Kong: Taiwan's, in its script.
        let inGermany = SelectionTranslator.targetChoices(Self.listed, source: Self.russian, current: Locale.Language(identifier: "en-DE"), name: "English")
        #expect(inGermany.choices[inGermany.chosen].id == "en")
        let hongKong = SelectionTranslator.targetChoices(Self.listed, source: Self.german, current: Locale.Language(identifier: "zh-Hant-HK"), name: "Chinese")
        #expect(hongKong.choices[hongKong.chosen].id == "zh-TW")
    }

    @Test func aLanguageTheListDoesntHaveIsAddedFirst() {
        let czech = SelectionTranslator.targetChoices(Self.listed, source: Self.german, current: Locale.Language(identifier: "cs"), name: "Czech")
        #expect(czech.chosen == 0)
        #expect(czech.choices.first?.id == "cs" && czech.choices.first?.name == "Czech")
        #expect(czech.choices.count == 6)
        // The list not loaded yet: the language alone.
        let alone = SelectionTranslator.targetChoices([], source: Self.german, current: Self.russian, name: "Russian")
        #expect(alone.choices.map(\.id) == ["ru"] && alone.chosen == 0)
    }

    // MARK: The language it's in

    /// The menu of what the selection is in has each language once, whatever its countries, without the one it's
    /// translated into.
    @Test func theLanguageItsInIsChosenFromEachLanguageOnce() {
        let dutch = Self.listed + [("nl", "Dutch")]
        let made = SelectionTranslator.sourceChoices(dutch, target: Self.russian, current: Locale.Language(identifier: "nl"), name: "Dutch")
        #expect(made.choices.map(\.id) == ["zh", "zh-TW", "en", "de", "nl"])
        #expect(made.choices[made.chosen].id == "nl")
        // The country listed first gives way to the language alone.
        let british = SelectionTranslator.sourceChoices([("en-GB", "English (United Kingdom)"), ("en", "English")], target: Self.russian,
                                                        current: Locale.Language(identifier: "en-US"), name: "English")
        #expect(british.choices.map(\.id) == ["en"] && british.chosen == 0)
    }

    @Test func aLanguageFoundThatTheListDoesntHaveIsChosenStill() {
        let made = SelectionTranslator.sourceChoices(Self.listed, target: Self.russian, current: Locale.Language(identifier: "lb"), name: "Luxembourgish")
        #expect(made.chosen == 0 && made.choices.first?.id == "lb")
        #expect(made.choices.contains { $0.id == "de" })
    }

    @Test func aCountryIsntAnotherLanguageButAScriptIs() {
        #expect(SelectionTranslator.sameWriting(Locale.Language(identifier: "pt"), Locale.Language(identifier: "pt-PT")))
        #expect(!SelectionTranslator.sameWriting(Locale.Language(identifier: "zh"), Locale.Language(identifier: "zh-TW")))
        #expect(!SelectionTranslator.sameWriting(Self.german, Locale.Language(identifier: "nl")))
    }

    /// Long names share the heading's line; a short one keeps its own width.
    @Test func theTwoMenusShareTheLine() {
        #expect(SelectionTranslationCard.menuWidths(80, 90, in: 260) == (80, 90))
        #expect(SelectionTranslationCard.menuWidths(80, 240, in: 260) == (80, 180))
        #expect(SelectionTranslationCard.menuWidths(240, 80, in: 260) == (180, 80))
        #expect(SelectionTranslationCard.menuWidths(240, 200, in: 260) == (130, 130))
    }

    /// Chosen in the card, a language is kept as Settings keeps it; the Mac's own follows the Mac again.
    @Test func theMacsOwnLanguageFollowsTheMacAgain() {
        #expect(SelectionTranslator.setting(choosing: "ru", system: "ru-RU") == nil)
        #expect(SelectionTranslator.setting(choosing: "en", system: "en-US") == nil)
        #expect(SelectionTranslator.setting(choosing: "en", system: "ru-RU") == "en")
        #expect(SelectionTranslator.setting(choosing: "en-GB", system: "en-US") == "en-GB")
    }

    // MARK: What translates

    /// The AI service translates only while it's chosen and connected; otherwise Apple's translation does.
    @Test func theAITranslatesOnlyWhileItsChosenAndReady() {
        #expect(PageTranslator.engine(chosen: .ai, aiReady: true) == .ai)
        #expect(PageTranslator.engine(chosen: .ai, aiReady: false) == .apple)
        #expect(PageTranslator.engine(chosen: .apple, aiReady: true) == .apple)
        // With Apple's chosen, the AI isn't asked about (its key is in the Keychain), on every page that loads.
        var asked = false
        #expect(PageTranslator.engine(chosen: .apple, aiReady: { asked = true; return true }()) == .apple)
        #expect(!asked)
    }

    /// A page translated by Apple isn't put back for a translation asked of the AI, nor the other way round.
    @Test func aPageKeptIsKeptForWhatTranslatedIt() throws {
        let url = try #require(URL(string: "https://example.de/artikel"))
        let apple = TranslatedPage.Key(url, article: false, into: Self.russian)
        #expect(apple == TranslatedPage.Key(url, article: false, into: Self.russian, by: .apple))
        #expect(apple != TranslatedPage.Key(url, article: false, into: Self.russian, by: .ai))
    }

    // MARK: What the page says

    private final class Loading: NSObject, WKNavigationDelegate {
        var done: CheckedContinuation<Void, Never>?
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { done?.resume(); done = nil }
    }

    private func page(_ html: String) async -> (WKWebView, Loading) {
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        let loading = Loading()
        webView.navigationDelegate = loading
        await withCheckedContinuation { done in
            loading.done = done
            webView.loadHTMLString(html, baseURL: URL(string: "https://example.com/"))
        }
        return (webView, loading)
    }

    private func found(in webView: WKWebView, selecting select: String) async throws -> SelectionTranslator.Found? {
        _ = try await webView.evaluateJavaScript(select)
        let answer = try await webView.evaluateJavaScript(SelectionTranslator.script, in: nil, contentWorld: .defaultClient) as? String
        return try answer.map { try JSONDecoder().decode(SelectionTranslator.Found.self, from: Data($0.utf8)) }
    }

    private static let article = """
    <html><body style="margin:0;font:16px/20px sans-serif">
    <p id="a" style="margin:0;width:400px">Das ist ein kurzer Absatz über das Wetter in Berlin.</p>
    <p id="b" style="margin:0">Zweiter Absatz.</p>
    <textarea id="t">Etwas Text in einem Feld</textarea>
    <div style="height:3000px"></div>
    <p id="far">Ganz unten auf der Seite.</p>
    </body></html>
    """

    @Test func theSelectionsWordsAndWhereTheyEnd() async throws {
        let (webView, loading) = await page(Self.article)
        defer { _ = loading }
        let found = try #require(try await found(in: webView, selecting: """
            (() => { const r = document.createRange(); r.selectNodeContents(document.getElementById('a'));
              getSelection().removeAllRanges(); getSelection().addRange(r); return true; })()
            """))
        #expect(found.text == "Das ist ein kurzer Absatz über das Wetter in Berlin.")
        #expect(found.width == 800)
        // Its last letter: on the paragraph's last line, inside its 400px.
        #expect(found.right <= 400 && found.right > 0)
        #expect(found.bottom > found.top && found.bottom <= 60)
    }

    @Test func aParagraphPickedWholeEndsAtItsWordsNotTheNextOnesStart() async throws {
        let (webView, loading) = await page(Self.article)
        defer { _ = loading }
        // As a triple click selects: to the start of the next paragraph.
        let found = try #require(try await found(in: webView, selecting: """
            (() => { const r = document.createRange();
              r.setStart(document.getElementById('a').firstChild, 0); r.setEnd(document.getElementById('b'), 0);
              getSelection().removeAllRanges(); getSelection().addRange(r); return true; })()
            """))
        #expect(found.bottom <= 60)
        #expect(found.top < 40)
    }

    @Test func nothingForTextInAField() async throws {
        let (webView, loading) = await page(Self.article)
        defer { _ = loading }
        let found = try await found(in: webView, selecting: "(() => { const t = document.getElementById('t'); t.focus(); t.select(); return true; })()")
        #expect(found == nil)
    }

    @Test func nothingForASelectionOffScreen() async throws {
        let (webView, loading) = await page(Self.article)
        defer { _ = loading }
        let found = try await found(in: webView, selecting: """
            (() => { const r = document.createRange(); r.selectNodeContents(document.getElementById('far'));
              getSelection().removeAllRanges(); getSelection().addRange(r); return true; })()
            """)
        #expect(found == nil)
    }
}
