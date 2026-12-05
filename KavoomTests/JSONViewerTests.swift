import Foundation
import Testing
import WebKit
@testable import Kavoom

/// JSON opened on its own shows as a tree you can fold, with Raw for the text as it came; anything else is left alone.
@MainActor
struct JSONViewerTests {
    private final class Loading: NSObject, WKNavigationDelegate {
        var done: CheckedContinuation<Void, Never>?
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { done?.resume(); done = nil }
    }

    private func page(_ text: String, type: String) async -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.addUserScript(JSONViewer.script)
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
        let loading = Loading()
        webView.navigationDelegate = loading
        await withCheckedContinuation { done in
            loading.done = done
            webView.load(Data(text.utf8), mimeType: type, characterEncodingName: "utf-8", baseURL: URL(string: "https://api.example.com/item.json")!)
        }
        withExtendedLifetime(loading) {}
        return webView
    }

    private func run(_ script: String, in webView: WKWebView) async -> String {
        ((try? await webView.evaluateJavaScript(script)) as? String) ?? ""
    }

    private func texts(_ selector: String, in webView: WKWebView) async -> [String] {
        let joined = await run("[...document.querySelectorAll('\(selector)')].map(e => e.textContent).join('\\n')", in: webView)
        return joined.isEmpty ? [] : joined.components(separatedBy: "\n")
    }

    static let sample = #"{"id": 12345678901234567890, "ratio": 1.0, "ok": true, "none": null, "list": [1, 2], "empty": {}, "link": "https://example.com/a", "name": "Kavoom"}"#

    @Test func jsonShowsAsATreeColoredAsCode() async {
        let webView = await page(Self.sample, type: "application/json")
        #expect(await run("document.documentElement.className", in: webView).contains("mnj-json"))
        // Numbers keep the text they came as, even where JavaScript can't hold them.
        #expect(await texts(".mnj-number", in: webView) == ["12345678901234567890", "1.0", "1", "2"])
        #expect(await texts(".mnj-literal", in: webView) == ["true", "null"])
        #expect(await texts(".mnj-key", in: webView) == [#""id""#, #""ratio""#, #""ok""#, #""none""#, #""list""#, #""empty""#, #""link""#, #""name""#])
        #expect(await run("document.querySelector('.mnj-link').href", in: webView) == "https://example.com/a")
        // The text as it came is still there, hidden while the tree shows.
        #expect(await run("getComputedStyle(document.querySelector('body > pre')).display", in: webView) == "none")
        #expect(await run("String(document.querySelectorAll('.mnj-switch button').length)", in: webView) == "2")
    }

    @Test func rawShowsTheTextAsItCame() async {
        let webView = await page(Self.sample, type: "application/json")
        _ = await run("document.querySelector('.mnj-switch button').click(); ''", in: webView)
        #expect(await run("getComputedStyle(document.querySelector('body > pre')).display", in: webView) == "block")
        #expect(await run("getComputedStyle(document.querySelector('.mnj-tree')).display", in: webView) == "none")
        #expect(await run("document.querySelector('body > pre').textContent", in: webView) == Self.sample)
        _ = await run("document.querySelectorAll('.mnj-switch button')[1].click(); ''", in: webView)
        #expect(await run("getComputedStyle(document.querySelector('.mnj-tree')).display", in: webView) == "block")
    }

    /// Folded, a list says how many items are in it; open again, it shows them.
    @Test func aFoldedListSaysHowManyItemsItHas() async {
        let webView = await page(Self.sample, type: "application/json")
        let list = "[...document.querySelectorAll('.mnj-node .mnj-node')].find(n => n.querySelector('.mnj-key').textContent === '\"list\"')"
        #expect(await run("String(\(list).classList.contains('mnj-open'))", in: webView) == "true")
        _ = await run("\(list).querySelector('.mnj-toggle').click(); ''", in: webView)
        #expect(await run("String(\(list).classList.contains('mnj-open'))", in: webView) == "false")
        #expect(await run("getComputedStyle(\(list).querySelector('.mnj-count')).display", in: webView) != "none")
        #expect(await run("\(list).querySelector('.mnj-count').textContent", in: webView) == "2 items")
        _ = await run("\(list).querySelector('.mnj-count').click(); ''", in: webView)
        #expect(await run("String(\(list).classList.contains('mnj-open'))", in: webView) == "true")
    }

    /// A big answer opens its first levels and starts the rest folded, so it draws at once.
    @Test func aBigAnswerFoldsItsLowerLevels() async {
        let row = "{" + (0..<100).map { "\"k\($0)\": \($0)" }.joined(separator: ", ") + "}"
        let webView = await page("[" + Array(repeating: row, count: 60).joined(separator: ", ") + "]", type: "application/json")
        let open = Int(await run("String(document.querySelectorAll('.mnj-node.mnj-open').length)", in: webView)) ?? 0
        #expect(open > 1 && open < 61, "\(open) open")
        #expect(await run("String(document.querySelector('.mnj-tree > .mnj-node').classList.contains('mnj-open'))", in: webView) == "true")
    }

    @Test func plainTextThatHoldsJSONShowsAsATree() async {
        let webView = await page(#"[{"a": 1}]"#, type: "text/plain")
        #expect(await run("document.documentElement.className", in: webView).contains("mnj-json"))
    }

    @Test func anythingElseIsLeftAlone() async {
        for (text, type) in [("Not JSON { at all", "text/plain"), (#"{"broken": }"#, "application/json"), ("\"just a string\"", "application/json"),
                             (#"<pre>{"a": 1}</pre>"#, "text/html")] {
            let webView = await page(text, type: type)
            #expect(await run("document.documentElement.className", in: webView).isEmpty, "\(type): \(text)")
            #expect(await run("String(document.querySelectorAll('.mnj-tree').length)", in: webView) == "0")
        }
    }
}
