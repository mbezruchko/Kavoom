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
