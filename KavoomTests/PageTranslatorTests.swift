import Foundation
import Testing
import WebKit
@testable import Kavoom

/// Translating a page with more than one language in it (#197): the parts not in your language are translated,
/// the parts already in it are left alone, and a page only says it's already in your language when all of it is.
@MainActor
struct PageTranslatorTests {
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

    private static let english = Locale.Language(identifier: "en")
    private static let chinese = Locale.Language(identifier: "zh-Hans")

    /// An English page with a paragraph of Chinese and a quote in Japanese.
    static let englishWithChineseAndJapanese = """
    <html><body>
    <nav><a href="/">Home</a> <a href="/news">News</a></nav>
    <h1>Notes from a week in Shanghai</h1>
    <p>We spent most of the week walking along the river and eating far too many dumplings. The weather was warm and
    the evenings were long, so we stayed out late every night and saw a different part of the city each time.</p>
    <p id="zh">上海是一座充满活力的城市，外滩的夜景非常美丽。我们每天晚上都在江边散步，品尝当地的小吃，感受这座城市独特的魅力。</p>
    <blockquote id="ja">旅はいつも新しい発見をくれる。知らない街を歩くと、自分のことも少しずつわかってくる。</blockquote>
    <p>Next time we want to take the train out to the water towns, which everyone told us not to miss.</p>
    <pre><code>let city = "上海"</code></pre>
    <input value="上海是一座城市">
    <div contenteditable="true">我在这里写的东西不应该被翻译</div>
    </body></html>
    """

    /// A Chinese page with English code blocks and a short English button.
    static let chineseWithCode = """
    <html><body>
    <h1>如何在终端里安装这个工具</h1>
    <p>首先打开终端，然后输入下面的命令。安装完成以后，重新启动终端，就可以开始使用了。如果遇到问题，请查看常见问题页面。</p>
    <pre><code>brew install example-tool
    example-tool --version</code></pre>
    <p>安装好之后，你可以用下面这行命令检查它是否正常工作，输出应该显示当前的版本号。</p>
    <code>example-tool doctor</code>
    <button>Copy</button>
    </body></html>
    """

    private func texts(_ text: PageTranslator.PageText, _ group: PageTranslator.Group?) -> [String] {
        (group?.pieces ?? []).map { text.pieces[$0] }
    }

    // MARK: Pages in a real web view

    @Test func anEnglishPageHasJustItsChineseAndJapaneseTranslatedIntoEnglish() async throws {
        let (webView, loading) = await page(Self.englishWithChineseAndJapanese)
        defer { _ = loading }
        let language = await PageTranslator.pageLanguage(of: webView)
        #expect(language?.languageCode == .english)
        let text = await PageTranslator.text(in: webView)
        // Code, fields and what you're editing are never read for translating.
        #expect(!text.pieces.contains { $0.contains("let city") || $0.contains("不应该") || $0 == "上海是一座城市" })
        let groups = PageTranslator.plan(text, page: language, into: Self.english)
        #expect(groups.count == 2)
        #expect(groups.map { $0.source.languageCode } == [.chinese, .japanese])
        #expect(texts(text, groups.first).count == 1 && texts(text, groups.first).first?.hasPrefix("上海是") == true)
        #expect(texts(text, groups.last).first?.hasPrefix("旅は") == true)
        // English, including the menu's short words, is left alone.
        let chosen = Set(groups.flatMap(\.pieces))
        #expect(!chosen.contains { text.pieces[$0] == "Home" || text.pieces[$0].hasPrefix("We spent") })
    }

    @Test func intoChineseTheEnglishIsTranslatedAndTheChineseLeftAlone() async throws {
        let (webView, loading) = await page(Self.englishWithChineseAndJapanese)
        defer { _ = loading }
        let language = await PageTranslator.pageLanguage(of: webView)
        let text = await PageTranslator.text(in: webView)
        let groups = PageTranslator.plan(text, page: language, into: Self.chinese)
        #expect(groups.map { $0.source.languageCode } == [.english, .japanese])
        let english = texts(text, groups.first)
        #expect(english.contains("Home") && english.contains { $0.hasPrefix("We spent") })
        #expect(!english.contains { $0.hasPrefix("上海是") })
    }

    @Test func aChinesePageWithCodeIsAlreadyInChinese() async throws {
        let (webView, loading) = await page(Self.chineseWithCode)
        defer { _ = loading }
        let language = await PageTranslator.pageLanguage(of: webView)
        #expect(language?.languageCode == .chinese)
        let text = await PageTranslator.text(in: webView)
        #expect(!text.pieces.contains { $0.contains("brew") || $0.contains("doctor") })
        // Nothing to translate: the page says it's already in Chinese.
        #expect(PageTranslator.plan(text, page: language, into: Self.chinese).isEmpty)
        // Into English, the Chinese is translated; the code stays as it is.
        let groups = PageTranslator.plan(text, page: language, into: Self.english)
        #expect(groups.count == 1 && groups.first?.source.languageCode == .chinese)
        #expect(texts(text, groups.first).contains { $0.hasPrefix("首先") })
    }

    @Test func translationsLandInPlaceAndTheOriginalComesBack() async throws {
        let (webView, loading) = await page(Self.englishWithChineseAndJapanese)
        defer { _ = loading }
        let text = await PageTranslator.text(in: webView)
        let groups = PageTranslator.plan(text, page: Self.english, into: Self.english)
        let zh = try #require(groups.first?.pieces.first)
        await PageTranslator.apply([zh: "Shanghai is a lively city."], in: webView)
        #expect(try await webView.evaluateJavaScript("document.getElementById('zh').textContent") as? String == "Shanghai is a lively city.")
        #expect(try await webView.evaluateJavaScript("document.getElementById('ja').textContent")as? String == "旅はいつも新しい発見をくれる。知らない街を歩くと、自分のことも少しずつわかってくる。")
        PageTranslator.restore(in: webView)
        try await Task.sleep(for: .milliseconds(100))
        #expect((try await webView.evaluateJavaScript("document.getElementById('zh').textContent") as? String)?.hasPrefix("上海是") == true)
    }

    @Test func aPageTypedIntoATranslatedTabIsntTakenAsTranslated() {
        // Without this, Translate on the new page took it as translated and only "showed the original".
        let tab = Tab(url: URL(string: "http://127.0.0.1:1/a.html"), spaceID: UUID())
        tab.isTranslated = true
        tab.load(URL(string: "http://127.0.0.1:1/b.html")!)
        #expect(!tab.isTranslated)
    }

    /// Reloaded, a translated page arrives as its site wrote it: the tab doesn't take it as translated, so a site you
    /// translated translates it again (at once, from what was kept), rather than Translate only showing the original.
    @Test func aReloadedPageIsntTakenAsTranslated() async throws {
        let tab = Tab(url: nil, spaceID: UUID())
        defer { tab.close() }
        let webView = tab.ensureWebView()
        webView.loadHTMLString("<p>上海是一座充满活力的城市</p>", baseURL: nil)
        for _ in 0..<100 where !tab.hasLoadedOnce || webView.isLoading { try await Task.sleep(for: .milliseconds(50)) }
        try #require(tab.hasLoadedOnce && !webView.isLoading)
        tab.isTranslated = true
        tab.reload()
        for _ in 0..<100 where tab.isTranslated { try await Task.sleep(for: .milliseconds(50)) }
        #expect(!tab.isTranslated)
    }

    /// What read a page for translating tells by `pageCommits` whether it's still there: a reload is another page, a
    /// jump within it isn't (a page that changes its address as you scroll still translates).
    @Test func aReloadIsAnotherPageAndAJumpWithinItIsnt() async throws {
        let tab = Tab(url: nil, spaceID: UUID())
        defer { tab.close() }
        let webView = tab.ensureWebView()
        let html = "<p id='shanghai'>上海是一座充满活力的城市</p>"
        webView.loadHTMLString(html, baseURL: URL(string: "https://example.com/shanghai"))
        for _ in 0..<100 where !tab.hasLoadedOnce || webView.isLoading { try await Task.sleep(for: .milliseconds(50)) }
        try #require(tab.hasLoadedOnce && !webView.isLoading)
        let loaded = tab.pageCommits
        #expect(loaded > 0)
        _ = try await webView.evaluateJavaScript("location.hash = 'shanghai'; 0")
        for _ in 0..<40 where webView.url?.fragment != "shanghai" { try await Task.sleep(for: .milliseconds(50)) }
        try #require(webView.url?.fragment == "shanghai")
        #expect(tab.pageCommits == loaded)
        // Reloaded: a page without an address of its own, so the reload doesn't go out to the site.
        webView.loadHTMLString(html, baseURL: nil)
        for _ in 0..<100 where tab.pageCommits == loaded || webView.isLoading { try await Task.sleep(for: .milliseconds(50)) }
        let shown = tab.pageCommits
        tab.reload()
        for _ in 0..<100 where tab.pageCommits == shown || webView.isLoading { try await Task.sleep(for: .milliseconds(50)) }
        #expect(tab.pageCommits == shown + 1)
    }

    // MARK: Choosing what to translate

    private func text(_ blocks: [[String]]) -> PageTranslator.PageText {
        var pieces: [String] = [], places: [Int] = [], blockTexts: [String] = []
        for (index, block) in blocks.enumerated() {
            for piece in block { pieces.append(piece); places.append(index) }
            blockTexts.append(block.joined(separator: " "))
        }
        return PageTranslator.PageText(pieces: pieces, blocks: places, blockTexts: blockTexts)
    }

    @Test func aPageAllInTheTargetLanguageHasNothingToTranslate() {
        let page = text([["Home"], ["The quick brown fox jumps over the lazy dog, again and again, all afternoon."]])
        #expect(PageTranslator.plan(page, page: Self.english, into: Self.english).isEmpty)
    }

    @Test func shortWordsInThePagesAlphabetGoWithThePage() {
        // "Inicio" alone could be anything: on an English page it's left, on a Spanish one it's translated.
        let page = text([["Inicio"], ["Contacto"]])
        #expect(PageTranslator.plan(page, page: Self.english, into: Self.english).isEmpty)
        let spanish = PageTranslator.plan(page, page: Locale.Language(identifier: "es"), into: Self.english)
        #expect(spanish.first?.pieces == [0, 1])
    }

    @Test func aFewWordsInAnotherScriptAreToldOnTheirOwn() {
        #expect(PageTranslator.blockLanguage("ひらがなとカタカナのニュース", page: Self.english)?.languageCode == .japanese)
        #expect(PageTranslator.blockLanguage("这是一段很短的中文", page: Self.english)?.languageCode == .chinese)
        #expect(PageTranslator.blockLanguage("Новости дня", page: Self.english)?.languageCode == .russian)
    }

    @Test func aPieceGoesWithItsWholeBlock() {
        // A link inside a Chinese paragraph is Chinese, short as it is.
        let page = text([["在这里", "阅读全文", "，然后告诉我们你的想法。我们会认真阅读每一条留言。"], ["Read more about our work and our team on the about page."]])
        let groups = PageTranslator.plan(page, page: Self.english, into: Self.english)
        #expect(groups.count == 1 && groups.first?.pieces == [0, 1, 2])
    }

    @Test func blocksWithoutLettersAreLeftAlone() {
        let page = text([["12:30"], ["→"]])
        #expect(PageTranslator.plan(page, page: Self.chinese, into: Self.english).isEmpty)
    }

    @Test func theLanguageWithTheMostTextComesFirst() {
        let page = text([
            ["这是一个很短的句子。"],
            ["日本語の文章はこちらです。少し長めに書いておきます。もっと長くするためにもう一文を足します。"],
        ])
        let groups = PageTranslator.plan(page, page: Self.english, into: Self.english)
        #expect(groups.map { $0.source.languageCode } == [.japanese, .chinese])
    }

    // MARK: Script variants and downloads (#231)

    private static let traditional = Locale.Language(identifier: "zh-Hant")

    /// Simplified Wikipedia with a Traditional variant menu and notice: one translation, from Simplified.
    @Test func aPagesOwnLanguageInAnotherScriptGoesWithThePage() {
        let page = text([
            ["豫园是建于明朝时期的古典园林，座落于中华人民共和国上海市黄浦区，原上海老城厢东北部，北靠福佑路，东临安仁街。"],
            ["我們支援澳門繁體，選取內容的語言變體。儲存您偏好的中文語言變體，以避免顯示簡繁混雜的內容。"],
        ])
        let groups = PageTranslator.plan(page, page: Self.chinese, into: Self.english)
        #expect(groups.count == 1)
        #expect(groups.first?.source.minimalIdentifier == Self.chinese.minimalIdentifier)
        #expect(groups.first?.pieces == [0, 1])
    }

    /// A site translated from Simplified keeps Simplified on its next page, even if detected as Traditional.
    @Test func aTranslatedSitesNextPageKeepsItsLanguage() {
        #expect(PageTranslator.keeping(Self.chinese, over: Self.traditional) == Self.chinese)
        #expect(PageTranslator.keeping(Self.chinese, over: Locale.Language(identifier: "ja")) == Locale.Language(identifier: "ja"))
        #expect(PageTranslator.keeping(nil, over: Self.traditional) == Self.traditional)
        #expect(PageTranslator.keeping(Self.chinese, over: nil) == nil)
    }

    // MARK: Titles mixing scripts

    /// A Chinese GitHub issue with an English product name in the title, lang="en", and English template headings and replies: reads as English.
    static let chineseIssue = """
    <html lang="en"><body>
    <h1><bdi class="markdown-title">类似Little Arc功能</bdi><span> #246</span></h1>
    <h3>What you're trying to do</h3>
    <p>我的当前默认浏览器已改为mn</p>
    <ol><li>运行一个py脚本，里面使用了vectorbt.Portfolio画曲线图</li>
    <li>最后vectorbt.Portfolio.plot().show()时，打开的网页显示在主窗口(增加了一个标签)，而不是弹出桌面小窗口</li></ol>
    <h3>What you'd like</h3>
    <p>当在其他应用需要授权登录的时候，希望弹出一个类似Little Arc的小窗口。这是一个非常实用的功能。</p>
    <p>Thank you for setting Kavoom as the default browser! This is actually already available, it's just not turned on by default.</p>
    </body></html>
    """

    @Test func aChineseTitleNamingAnEnglishProductIsTranslated() async throws {
        let (webView, loading) = await page(Self.chineseIssue)
        defer { _ = loading }
        let text = await PageTranslator.text(in: webView)
        let title = try #require(text.pieces.firstIndex(of: "类似Little Arc功能"))
        let groups = PageTranslator.plan(text, page: Self.english, into: Self.english)
        #expect(groups.count == 1)
        #expect(groups.first?.pieces.contains(title) == true)
        // From Simplified, never a Traditional download just for the title (#231).
        #expect(groups.first?.source.minimalIdentifier == Self.chinese.minimalIdentifier)
        // Into Chinese, the title is skipped; the English is translated.
        let intoChinese = PageTranslator.plan(text, page: Self.english, into: Self.chinese)
        #expect(!intoChinese.flatMap(\.pieces).contains(title))
        #expect(texts(text, intoChinese.first).contains("What you're trying to do"))
    }

    @Test func textMostlyInAnotherScriptIsInALanguageWrittenInIt() {
        // Low-confidence English; the ideographs say Chinese.
        #expect(PageTranslator.blockLanguage("类似Little Arc功能", page: Self.english)?.languageCode == .chinese)
        #expect(PageTranslator.blockLanguage("功能", page: Self.english)?.languageCode == .chinese)
        // On a page in that script it's the page's language and script.
        #expect(PageTranslator.blockLanguage("类似Little Arc功能", page: Self.chinese) == Self.chinese)
        #expect(PageTranslator.blockLanguage("東京", page: Locale.Language(identifier: "ja"))?.languageCode == .japanese)
        // On an English page with Chinese, it matches that Chinese.
        #expect(PageTranslator.blockLanguage("功能", page: Self.english, onPage: [Self.english, Self.chinese]) == Self.chinese)
        // English quoting a Chinese name is English.
        #expect(PageTranslator.blockLanguage("An interview with 张艺谋 about his new film and the city he grew up in", page: Self.english)?.languageCode == .english)
    }

    @Test func scriptsAreToldByTheLanguagesWrittenInThem() {
        let han = Array("功能".unicodeScalars), kana = Array("ニュース".unicodeScalars), cyrillic = Array("Новости".unicodeScalars)
        #expect(PageTranslator.writes(Self.chinese, han) && PageTranslator.writes(Self.traditional, han))
        #expect(PageTranslator.writes(Locale.Language(identifier: "ja"), han + kana))
        #expect(!PageTranslator.writes(Self.chinese, kana) && !PageTranslator.writes(Self.english, han))
        #expect(PageTranslator.writes(Locale.Language(identifier: "ru"), cyrillic))
    }

    private func groups(_ codes: [String]) -> [PageTranslator.Group] {
        codes.enumerated().map { PageTranslator.Group(source: Locale.Language(identifier: $0.element), pieces: [$0.offset]) }
    }

    /// Only the page's own language may trigger a download when asked; language-name menus never do.
    @Test func onlyThePagesOwnLanguageAskedForMayDownload() {
        let planned = groups(["zh-Hans", "nl", "ja", "la"])
        let asked = PageTranslator.runnable(planned, status: [.supported, .supported, .installed, .unsupported], asked: true)
        #expect(asked.groups.map(\.source.minimalIdentifier) == ["zh", "ja"])
        #expect(asked.unsupported.map(\.minimalIdentifier) == ["la"])
        #expect(!asked.offer)
    }

    /// Auto-translation offers missing languages, never downloads them.
    @Test func translatingOnItsOwnNeverDownloads() {
        let planned = groups(["zh-Hant", "ja"])
        let missing = PageTranslator.runnable(planned, status: [.supported, .installed], asked: false)
        #expect(missing.groups.isEmpty && missing.offer)
        let here = PageTranslator.runnable(planned, status: [.installed, .supported], asked: false)
        #expect(here.groups.map(\.source) == [Self.traditional])
        #expect(!here.offer)
    }

    /// A language Apple can't translate is skipped for the next group.
    @Test func anUnsupportedFirstGroupPassesToTheNext() {
        let result = PageTranslator.runnable(groups(["la", "zh-Hans"]), status: [.unsupported, .supported], asked: true)
        #expect(result.groups.map(\.source.minimalIdentifier) == ["zh"])
    }

    // MARK: Pages detection missed (#218)

    /// A Spanish page marked lang="en", under a long English menu that fills the start of its text.
    static let spanishUnderAnEnglishMenu = """
    <html lang="en"><body>
    <nav>\((1...40).map { "<a href=\"/\($0)\">Section number \($0) of the site menu</a>" }.joined(separator: " "))</nav>
    <h1>Un paseo por el casco antiguo de la ciudad</h1>
    <p>Pasamos toda la semana caminando por las calles estrechas del centro, probando la comida de los mercados y
    hablando con la gente del barrio. Cada tarde el sol se ponía detrás de la catedral y las plazas se llenaban de música.</p>
    <p>La próxima vez queremos quedarnos más tiempo y visitar los pueblos de la costa, que todos nos recomendaron.</p>
    <p>Inicio</p><p>Contacto</p>
    </body></html>
    """

    @Test func aPageIsToldByItsParagraphsNotItsMenuOrLangAttribute() async throws {
        let (webView, loading) = await page(Self.spanishUnderAnEnglishMenu)
        defer { _ = loading }
        #expect(await PageTranslator.pageLanguage(of: webView)?.languageCode == .spanish)
    }

    @Test func blocksAreWeighedByHowMuchTheySay() {
        // A Chinese page under a few lines of English: the Chinese, a word a character, says more.
        let blocks = ["Sign in to your account to keep reading this article",
                      "上海是一座充满活力的城市，外滩的夜景非常美丽。我们每天晚上都在江边散步，品尝当地的小吃。",
                      "这座城市有很多博物馆和公园，周末的时候人们喜欢去那里放松。"]
        #expect(PageTranslator.dominantLanguage(ofBlocks: blocks)?.languageCode == .chinese)
        // Too little to tell by.
        #expect(PageTranslator.dominantLanguage(ofBlocks: ["Home", "News"]) == nil)
    }

    @Test func askedForTranslationAPageSeenAsYoursIsReadAgain() {
        // Seen as English (its menu, as it loaded), the page is mostly Spanish: its short words go with it too.
        let page = text([
            ["Inicio"], ["Contacto"],
            ["Pasamos toda la semana caminando por las calles estrechas del centro, probando la comida de los mercados."],
            ["La próxima vez queremos quedarnos más tiempo y visitar los pueblos de la costa, que todos nos recomendaron."],
        ])
        let source = PageTranslator.sourceLanguage(seen: Self.english, text: page, into: Self.english)
        #expect(source?.languageCode == .spanish)
        let groups = PageTranslator.plan(page, page: source, into: Self.english)
        #expect(groups.count == 1 && groups.first?.pieces == [0, 1, 2, 3])
        // Not known at all, the same.
        #expect(PageTranslator.sourceLanguage(seen: nil, text: page, into: Self.english)?.languageCode == .spanish)
        // A language seen as someone else's stands as it is.
        #expect(PageTranslator.sourceLanguage(seen: Self.chinese, text: page, into: Self.english)?.languageCode == .chinese)
    }

    @Test func aPageMostlyInYourLanguageStaysSoWhenForced() {
        // An English page with one Chinese paragraph: just that is translated, its menu left alone (#197).
        let page = text([
            ["Home"],
            ["We spent most of the week walking along the river and eating far too many dumplings in the old town."],
            ["Next time we want to take the train out to the water towns, which everyone told us not to miss at all."],
            ["上海是一座充满活力的城市。"],
        ])
        let source = PageTranslator.sourceLanguage(seen: Self.english, text: page, into: Self.english)
        #expect(source?.languageCode == .english)
        let groups = PageTranslator.plan(page, page: source, into: Self.english)
        #expect(groups.map { $0.source.languageCode } == [.chinese])
        #expect(groups.first?.pieces == [3])
    }

    // MARK: Translate in the menus (#218)

    @Test func theMenuItemSaysTranslateThenShowOriginal() {
        let into = PageTranslator.name(of: PageTranslator.readerLanguage)
        #expect(PageTranslator.menuTitle(translated: false) == String(localized: "Translate to \(into)", comment: "Item in a page's right-click menu and a tab's in the sidebar: translates the page, whatever language it seemed to be in. The language is the one you read, by name, like English."))
        #expect(PageTranslator.menuTitle(translated: true) == String(localized: "Show Original", comment: "Tooltip of the Original action in the site panel."))
    }

    @Test func aTabsMenuTranslatesItsLoadedPage() throws {
        let tab = Tab(url: URL(string: "http://127.0.0.1:1/a.html"), spaceID: UUID())
        // Not loaded: there's no text yet, so it's there, dimmed.
        let unloaded = try #require(SidebarMenus.translateItem(for: tab) {})
        #expect(!unloaded.isEnabled && unloaded.title == PageTranslator.menuTitle(translated: false))
        _ = tab.ensureWebView()
        var asked = 0
        let item = try #require(SidebarMenus.translateItem(for: tab) { asked += 1 })
        #expect(item.isEnabled && item.title == PageTranslator.menuTitle(translated: false))
        NSApp.sendAction(try #require(item.action), to: item.target, from: item)
        #expect(asked == 1)
        tab.isTranslated = true
        #expect(SidebarMenus.translateItem(for: tab) {}?.title == PageTranslator.menuTitle(translated: true))
        // Kavoom's own pages have nothing to translate.
        let own = Tab(url: URL(string: "kavoom://history"), spaceID: UUID())
        #expect(SidebarMenus.translateItem(for: own) {} == nil)
    }

    @Test func thePagesMenuHasTranslateUnderReload() throws {
        let tab = Tab(url: URL(string: "https://example.com/"), spaceID: UUID())
        func menu(_ identifiers: [String]) -> NSMenu {
            let menu = NSMenu()
            for id in identifiers {
                let item = NSMenuItem(title: id, action: nil, keyEquivalent: "")
                item.identifier = NSUserInterfaceItemIdentifier(id)
                menu.addItem(item)
            }
            return menu
        }
        let page = menu(["WKMenuItemIdentifierGoBack", "WKMenuItemIdentifierGoForward", "WKMenuItemIdentifierReload", "WKMenuItemIdentifierInspectElement"])
        BrowserWebView.addTranslate(to: page, for: tab, target: nil, action: #selector(NSText.copy(_:)))
        let index = try #require(page.items.firstIndex { $0.identifier?.rawValue == BrowserWebView.translateItemIdentifier })
        #expect(page.items[index - 1].identifier?.rawValue == "WKMenuItemIdentifierReload")
        #expect(page.items[index].title == PageTranslator.menuTitle(translated: false))
        tab.isTranslated = true
        let translated = menu(["WKMenuItemIdentifierReload"])
        BrowserWebView.addTranslate(to: translated, for: tab, target: nil, action: #selector(NSText.copy(_:)))
        #expect(translated.items.last?.title == PageTranslator.menuTitle(translated: true))
        // A link's or a selection's menu isn't about the page: no Translate there.
        let link = menu(["WKMenuItemIdentifierOpenLink", "WKMenuItemIdentifierCopyLink"])
        BrowserWebView.addTranslate(to: link, for: tab, target: nil, action: #selector(NSText.copy(_:)))
        #expect(link.items.count == 2)
    }

    @Test func theDominantLanguageNeedsEnoughText() {
        #expect(PageTranslator.dominantLanguage(of: "Bonjour") == nil)
        let french = String(repeating: "Nous avons passé la semaine à marcher le long de la rivière. ", count: 3)
        #expect(PageTranslator.dominantLanguage(of: french)?.languageCode == .french)
    }

    private final class Run {}

    /// Each tab translates on its own: asking for a second tab's never makes the first's stale, and asking again
    /// for one already translating doesn't start another.
    @Test func eachTabsTranslationRunsOnItsOwn() {
        var runs = TranslationRuns<Int, Run>()
        let first = Run(), second = Run(), again = Run()
        let step1 = runs.begin(first, for: 1)
        #expect(step1)
        let step2 = runs.begin(second, for: 2)
        #expect(step2)
        #expect(runs.isCurrent(first, for: 1) && runs.isCurrent(second, for: 2))
        let step3 = runs.begin(again, for: 1)
        #expect(!step3)
        #expect(runs.run(for: 1) === first)
        // The second finishing leaves the first running.
        let step4 = runs.end(second, for: 2)
        #expect(step4)
        #expect(runs.isCurrent(first, for: 1))
        // Ended once only; a late answer from it changes nothing.
        let step5 = runs.end(second, for: 2)
        #expect(!step5)
        #expect(!runs.isCurrent(second, for: 2))
        let step6 = runs.end(first, for: 1)
        #expect(step6)
        #expect(runs.all.isEmpty)
    }

    /// A translation's toasts show only while its page is in view: the peeked page while Peek is open, otherwise
    /// the tab you're on.
    @Test func toastsFollowThePageInView() {
        let tab = Run(), other = Run(), peeked = Run()
        #expect(PageTranslator.isInView(tab, selected: tab, peeked: nil))
        #expect(!PageTranslator.isInView(tab, selected: other, peeked: nil))
        #expect(!PageTranslator.isInView(tab, selected: tab, peeked: peeked))
        #expect(PageTranslator.isInView(peeked, selected: tab, peeked: peeked))
    }

    // MARK: Translations kept

    private static let article = URL(string: "https://zh.wikipedia.org/wiki/Shanghai")!

    private func kept(_ pieces: [String], _ translations: [Int: String], groups: [PageTranslator.Group], complete: Bool = true,
                      url: URL = PageTranslatorTests.article, into target: Locale.Language = PageTranslatorTests.english) throws -> TranslatedPage {
        let key = try #require(TranslatedPage.Key(url, article: false, into: target))
        return TranslatedPage(key: key, pieces: pieces, translations: translations, groups: groups, complete: complete)
    }

    /// Show Original and Translate again: the page reads just as it did, so all of it goes back at once, in place.
    @Test func aPageShownAsItWasGetsItsTranslationBackAtOnce() async throws {
        let (webView, loading) = await page(Self.englishWithChineseAndJapanese)
        defer { _ = loading }
        let text = await PageTranslator.text(in: webView)
        let groups = PageTranslator.plan(text, page: Self.english, into: Self.english)
        let zh = try #require(groups.first?.pieces.first)
        await PageTranslator.apply([zh: "Shanghai is a lively city."], in: webView)
        let translated = try kept(text.pieces, [zh: "Shanghai is a lively city."], groups: groups)
        PageTranslator.restore(in: webView)
        // Read again after Show Original, it's the text as the site wrote it, piece for piece.
        let again = await PageTranslator.text(in: webView)
        let all = try #require(translated.translations(for: again.pieces))
        PageTranslator.putBack(all, in: webView)
        try await Task.sleep(for: .milliseconds(100))
        #expect(try await webView.evaluateJavaScript("document.getElementById('zh').textContent") as? String == "Shanghai is a lively city.")
        // The same page loaded again reads the same too.
        let (reloaded, reloading) = await page(Self.englishWithChineseAndJapanese)
        defer { _ = reloading }
        let reread = await PageTranslator.text(in: reloaded)
        #expect(translated.translations(for: reread.pieces) == all)
    }

    @Test func onlyAPageReadingExactlyAsBeforeGetsAllOfItBack() throws {
        let groups = [PageTranslator.Group(source: Self.chinese, pieces: [0, 2])]
        let pieces = ["上海是一座城市", "Shanghai", "外滩的夜景"]
        let translations = [0: "Shanghai is a city", 2: "The Bund at night"]
        #expect(try kept(pieces, translations, groups: groups).translations(for: pieces) == translations)
        // A piece changed, one more or one fewer: the places may not match, so not all at once.
        #expect(try kept(pieces, translations, groups: groups).translations(for: ["上海是一座城市", "Shanghai", "陆家嘴"]) == nil)
        #expect(try kept(pieces, translations, groups: groups).translations(for: pieces + ["新的"]) == nil)
        #expect(try kept(pieces, translations, groups: groups).translations(for: Array(pieces.dropLast())) == nil)
        // Stopped half way: what it did is there to reuse, but it isn't the whole page.
        #expect(try kept(pieces, translations, groups: groups, complete: false).translations(for: pieces) == nil)
    }

    /// Reloaded with something new: the pieces translated before from the same words in the same language go back
    /// wherever they are now, and only the rest is translated.
    @Test func aChangedPageGetsBackThePiecesItStillHas() throws {
        let chinese = Self.chinese, japanese = Locale.Language(identifier: "ja")
        let before = try kept(["上海", "Home", "外滩", "東京"], [0: "Shanghai", 2: "The Bund", 3: "Tokyo"],
                              groups: [PageTranslator.Group(source: chinese, pieces: [0, 2]), PageTranslator.Group(source: japanese, pieces: [3])],
                              complete: false)
        // A new headline first, so everything moved down a place; "東京" is now taken as Chinese.
        let now = ["新闻", "上海", "Home", "外滩", "東京"]
        let planned = [PageTranslator.Group(source: chinese, pieces: [0, 1, 3, 4], quick: true)]
        let (remembered, left) = before.reuse(planned, pieces: now)
        #expect(remembered == [1: "Shanghai", 3: "The Bund"])
        // Translated from Japanese before, from Chinese now: translated again, as Chinese.
        #expect(left == [PageTranslator.Group(source: chinese, pieces: [0, 4], quick: true)])
        // A group with nothing left isn't translated at all.
        let (all, none) = before.reuse([PageTranslator.Group(source: chinese, pieces: [1, 3])], pieces: now)
        #expect(all == [1: "Shanghai", 3: "The Bund"] && none.isEmpty)
    }

    @Test func translationsAreKeptForTheirPageReadingAndLanguage() {
        let page = Self.article
        let key = TranslatedPage.Key(page, article: false, into: Self.english)
        // A jump within the page is the same page.
        #expect(TranslatedPage.Key(URL(string: page.absoluteString + "#History")!, article: false, into: Self.english) == key)
        #expect(TranslatedPage.Key(URL(string: "https://zh.wikipedia.org/wiki/Beijing")!, article: false, into: Self.english) != key)
        // Reader's article of it, or another language, is kept apart.
        #expect(TranslatedPage.Key(page, article: true, into: Self.english) != key)
        #expect(TranslatedPage.Key(page, article: false, into: Locale.Language(identifier: "de")) != key)
        #expect(TranslatedPage.Key(nil, article: false, into: Self.english) == nil)
    }

    /// A few pages a tab, a size for all of it, the one used longest ago going first; a closed tab's pages go.
    @Test func memoryKeepsAFewPagesForEachTab() throws {
        let pages = try (0...7).map { number in
            try kept([number == 6 ? String(repeating: "上海", count: 100) : "上海"], number == 7 ? [:] : [0: "Shanghai"],
                     groups: [PageTranslator.Group(source: Self.chinese, pieces: [0])], url: URL(string: "https://example.cn/\(number)")!)
        }
        let size = pages[0].size
        var memory = TranslationMemory(pagesPerTab: 2, capacity: size * 3)
        let tab = UUID(), other = UUID()
        let mine = memory.generation(for: tab), others = memory.generation(for: other)
        memory.remember(pages[1], in: tab, since: mine)
        memory.remember(pages[2], in: tab, since: mine)
        // Used again, the first is kept over the second when a third comes.
        #expect(memory.page(pages[1].key, in: tab) != nil)
        memory.remember(pages[3], in: tab, since: mine)
        #expect(memory.count(for: tab) == 2)
        #expect(memory.page(pages[2].key, in: tab) == nil)
        #expect(memory.page(pages[1].key, in: tab) != nil && memory.page(pages[3].key, in: tab) != nil)
        // Each tab's are its own.
        #expect(memory.page(pages[1].key, in: other) == nil)
        // Translated again, a page takes the place of what was kept for it.
        memory.remember(pages[3], in: tab, since: mine)
        #expect(memory.count(for: tab) == 2 && memory.size == size * 2)
        // Past the size, whichever was used longest ago goes, in any tab.
        memory.remember(pages[4], in: other, since: others)
        memory.remember(pages[5], in: other, since: others)
        #expect(memory.size <= size * 3)
        #expect(memory.page(pages[1].key, in: tab) == nil && memory.page(pages[5].key, in: other) != nil)
        // Bigger than all of it: not kept.
        #expect(pages[6].size > size * 3)
        memory.remember(pages[6], in: other, since: others)
        #expect(memory.page(pages[6].key, in: other) == nil)
        // The tab closed: its pages go, the other's stay.
        memory.forget(other, closed: true)
        #expect(memory.count(for: other) == 0 && memory.count(for: tab) == 1)
        #expect(memory.size == size)
        // Nothing translated is nothing to keep.
        memory.remember(pages[7], in: tab, since: mine)
        #expect(memory.count(for: tab) == 1)
    }

    /// A translation still on its way when its tab's pages are forgotten (its page's process ended for memory, or the
    /// tab closed) keeps nothing when it ends: memory was short, or the tab is gone.
    @Test func aTranslationOnItsWayWhenItsTabsPagesGoKeepsNothing() throws {
        let page = try kept(["上海"], [0: "Shanghai"], groups: [PageTranslator.Group(source: Self.chinese, pieces: [0])])
        var memory = TranslationMemory()
        let tab = UUID(), other = UUID()
        let started = memory.generation(for: tab), elsewhere = memory.generation(for: other)
        memory.forget(tab, closed: false)
        memory.remember(page, in: tab, since: started)
        #expect(memory.count(for: tab) == 0)
        // Another tab's goes on as it was.
        memory.remember(page, in: other, since: elsewhere)
        #expect(memory.count(for: other) == 1)
        // One started after it keeps what it does.
        let next = memory.generation(for: tab)
        #expect(next != started)
        memory.remember(page, in: tab, since: next)
        #expect(memory.count(for: tab) == 1)
        // Closed: its pages go, and one still on its way keeps nothing.
        let last = memory.generation(for: tab)
        memory.forget(tab, closed: true)
        memory.remember(page, in: tab, since: last)
        #expect(memory.count(for: tab) == 0)
        // Forgotten for memory before any translation started in it: the first one keeps what it does.
        let fresh = UUID()
        memory.forget(fresh, closed: false)
        let first = memory.generation(for: fresh)
        memory.remember(page, in: fresh, since: first)
        #expect(memory.count(for: fresh) == 1)
    }

    @Test func closingATabForgetsItsTranslations() throws {
        let tab = Tab(url: Self.article, spaceID: UUID())
        let page = try kept(["上海"], [0: "Shanghai"], groups: [PageTranslator.Group(source: Self.chinese, pieces: [0])])
        let generation = TranslationMemory.shared.generation(for: tab.id)
        TranslationMemory.shared.remember(page, in: tab.id, since: generation)
        #expect(TranslationMemory.shared.count(for: tab.id) == 1)
        tab.close()
        #expect(TranslationMemory.shared.count(for: tab.id) == 0)
        // A translation that was on its way in it keeps nothing.
        TranslationMemory.shared.remember(page, in: tab.id, since: generation)
        #expect(TranslationMemory.shared.count(for: tab.id) == 0)
    }
}

/// Page language from its text and declared lang, and which page an offer belongs to.
struct PageLanguageChoiceTests {
    /// An English article about Shanghai with an infobox of short Chinese names.
    static let englishWithChineseNames = [
        "Shanghai is a direct-administered municipality and the most populous urban area in China.",
        "上海市，简称沪，是中华人民共和国直辖市之一",
        "上海直辖市人民政府位于黄浦区人民大道",
        "沪申海上上海滩外滩陆家嘴浦东新区",
        "The city is located on the southern estuary of the Yangtze River.",
    ]

    @Test func anEnglishPageQuotingChineseStaysEnglish() {
        // By character weight alone the Chinese names dominate.
        #expect(PageTranslator.pageLanguage(blocks: Self.englishWithChineseNames, declared: nil)?.languageCode == .chinese)
        // Declared English with enough English text: English.
        #expect(PageTranslator.pageLanguage(blocks: Self.englishWithChineseNames, declared: "en")?.languageCode == .english)
        #expect(PageTranslator.pageLanguage(blocks: Self.englishWithChineseNames, declared: "en-GB")?.languageCode == .english)
    }

    @Test func textClearlyInAnotherLanguageOverridesWhatThePageSays() {
        // #218: a Spanish page whose template says lang="en".
        let spanish = ["Pasamos toda la semana caminando por las calles estrechas del centro, probando la comida de los mercados.",
                       "La próxima vez queremos quedarnos más tiempo y visitar los pueblos de la costa, que todos nos recomendaron."]
        #expect(PageTranslator.pageLanguage(blocks: spanish, declared: "en")?.languageCode == .spanish)
        #expect(PageTranslator.pageLanguage(blocks: spanish, declared: "es")?.languageCode == .spanish)
        // Too little text: nil regardless of lang, so it's checked again after drawing.
        #expect(PageTranslator.pageLanguage(blocks: ["Inicio", "Contacto"], declared: "es") == nil)
    }

    @Test func aLangThatNamesNoLanguageIsIgnored() {
        #expect(PageTranslator.language(declared: "zh-Hans-CN")?.languageCode == .chinese)
        #expect(PageTranslator.language(declared: " EN_us ")?.languageCode == .english)
        for none in ["", "und", "mul", "zxx", "x-klingon", "1234", "english"] {
            #expect(PageTranslator.language(declared: none) == nil, "\(none)")
        }
    }

    /// Legacy codes (iw, in, ji, no) map to the recognizer's codes so lang agrees with the text.
    @Test func anOldLanguageCodeReadsAsTheNewOne() {
        #expect(PageTranslator.language(declared: "iw")?.languageCode?.identifier == "he")
        #expect(PageTranslator.language(declared: "iw-IL")?.region?.identifier == "IL")
        #expect(PageTranslator.language(declared: "in")?.languageCode?.identifier == "id")
        #expect(PageTranslator.language(declared: "JI")?.languageCode?.identifier == "yi")
        #expect(PageTranslator.language(declared: "no_NO")?.languageCode?.identifier == "nb")
        #expect(PageTranslator.language(declared: "nn")?.languageCode?.identifier == "nn")
        // Hebrew marked "iw" with enough Hebrew text reads as Hebrew, like "he".
        let hebrew = Array(repeating: "שלום לכולם, זהו עמוד בעברית שמספר על מזג האוויר ועל החדשות של היום בעיר.", count: 2)
        let english = Array(repeating: "Hello everyone, this page tells you about the weather and the news of the day in town.", count: 3)
        #expect(PageTranslator.pageLanguage(blocks: hebrew + english, declared: "he")?.languageCode?.identifier == "he")
        #expect(PageTranslator.pageLanguage(blocks: hebrew + english, declared: "iw")?.languageCode?.identifier == "he")
    }

    @Test func anOfferIsForItsOwnPage() {
        let page = URL(string: "https://zh.wikipedia.org/wiki/%E4%B8%8A%E6%B5%B7%E5%B8%82")!
        #expect(PageTranslator.offerStands(offeredFor: page, now: page, foreign: true, translated: false))
        // A fragment jump is the same page.
        #expect(PageTranslator.offerStands(offeredFor: page, now: URL(string: page.absoluteString + "#history")!, foreign: true, translated: false))
        // Another page, one detected as your language, or one translated: the offer goes.
        #expect(!PageTranslator.offerStands(offeredFor: page, now: URL(string: "https://en.wikipedia.org/wiki/Shanghai")!, foreign: true, translated: false))
        #expect(!PageTranslator.offerStands(offeredFor: page, now: page, foreign: false, translated: false))
        #expect(!PageTranslator.offerStands(offeredFor: page, now: page, foreign: true, translated: true))
        #expect(!PageTranslator.offerStands(offeredFor: nil, now: page, foreign: true, translated: false))
    }

    @Test func onlyASitesPageIsReadForItsLanguage() {
        #expect(PageTranslator.readsLanguage(of: URL(string: "https://en.wikipedia.org/wiki/Shanghai"), errorPage: false))
        #expect(PageTranslator.readsLanguage(of: URL(fileURLWithPath: "/tmp/notes.html"), errorPage: false))
        // Kavoom pages (History, Settings) are never offered.
        #expect(!PageTranslator.readsLanguage(of: URL(string: "kavoom://history"), errorPage: false))
        #expect(!PageTranslator.readsLanguage(of: URL(string: "kavoom://settings/general"), errorPage: false))
        #expect(!PageTranslator.readsLanguage(of: URL(string: "about:blank"), errorPage: false))
        #expect(!PageTranslator.readsLanguage(of: nil, errorPage: false))
        // Error pages are in your language.
        #expect(!PageTranslator.readsLanguage(of: URL(string: "https://expired.badssl.com"), errorPage: true))
    }

    @Test func aLanguageNotDownloadedIsNamedWhenTranslatingFails() {
        // The download sheet closed without downloading French: say so, not "try again".
        let french = Locale.Language(identifier: "fr")
        let missing = PageTranslator.failureMessage(notDownloaded: french)
        #expect(missing.contains(PageTranslator.name(of: french)))
        #expect(missing != PageTranslator.failureMessage(notDownloaded: nil))
        #expect(PageTranslator.failureMessage(notDownloaded: nil) == String(localized: "Couldn’t translate this page. Try again in a moment.", comment: "Toast when translating a page fails."))
    }

    @Test func aPageIsSentInSmallBatchesInPageOrder() {
        let pieces = (0..<10).map { "piece \($0)" }
        let batches = PageTranslator.batches(of: [0, 2, 3, 5, 6, 7, 9], in: pieces, count: 3, characters: 1000)
        #expect(batches == [[0, 2, 3], [5, 6, 7], [9]])
    }

    @Test func longTextMakesABatchSmaller() {
        let pieces = [String(repeating: "a", count: 40), "short", String(repeating: "b", count: 30), "x"]
        #expect(PageTranslator.batches(of: [0, 1, 2, 3], in: pieces, count: 10, characters: 50) == [[0, 1], [2, 3]])
    }

    @Test func aPieceLongerThanABatchStillGoesOnItsOwn() {
        let pieces = ["a", String(repeating: "z", count: 500), "b"]
        #expect(PageTranslator.batches(of: [0, 1, 2], in: pieces, count: 10, characters: 100) == [[0], [1], [2]])
        // Pieces no longer on the page are left out.
        #expect(PageTranslator.batches(of: [0, 7], in: pieces, count: 10, characters: 100) == [[0]])
    }
}
