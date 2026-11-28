import Foundation
import Testing
@testable import Mn

/// Which links' pages are loaded ahead while the pointer rests on them (`LinkPreload`): their scripts run, so only
/// what can't act.
struct LinkPreloadTests {
    @Test func onlyAPageOfTheSameSiteThatCantActIsLoadedAhead() throws {
        let page = try #require(URL(string: "https://news.google.com/home?hl=uk"))
        func loads(_ address: String) throws -> Bool { LinkPreload.loadsAhead(try #require(URL(string: address)), from: page) }
        #expect(try loads("https://news.google.com/read/CBMiogFBVV95cUxON3o"))
        // A page's language and campaign tags say nothing it does.
        #expect(try loads("https://news.google.com/read/CBMiogF?hl=uk&gl=UA&ceid=UA%3Auk"))
        #expect(try loads("https://news.google.com/stories/x?utm_source=feed&utm_medium=rss"))
        // Any other query might: Hacker News votes with one.
        #expect(try !loads("https://news.google.com/vote?id=46&how=up&auth=0f3c&goto=news"))
        #expect(try !loads("https://news.google.com/read/CBMi?hl=uk&action=save"))
        // The same site, by its registrable domain; never another.
        #expect(try loads("https://www.google.com/search/about"))
        #expect(try !loads("https://www.pravda.com.ua/news/2026/11/28/"))
        #expect(try !loads("http://news.google.com/read/CBMi"))
        // This page again, and what sounds like an action.
        #expect(try !loads("https://news.google.com/home?hl=uk"))
        #expect(try !loads("https://news.google.com/account/logout"))
        // A shop's link that fills a cart, by a word of its path; a word that only starts the same is fine.
        #expect(try !loads("https://news.google.com/cart/123:1"))
        #expect(try !loads("https://news.google.com/products/add-to-cart"))
        #expect(try !loads("https://news.google.com/story/like"))
        #expect(try loads("https://news.google.com/address-book"))
        #expect(!LinkPreload.loadsAhead(try #require(URL(string: "https://news.google.com/a")), from: nil))
    }

    @Test func aLinksTargetSaysWhereItOpens() {
        #expect(LinkPreload.opensNewTab("") == false)
        #expect(LinkPreload.opensNewTab("_self") == false)
        #expect(LinkPreload.opensNewTab("_top") == false)
        #expect(LinkPreload.opensNewTab("_blank") == true)
        #expect(LinkPreload.opensNewTab("_BLANK") == true)
        // A named window or frame isn't loaded ahead.
        #expect(LinkPreload.opensNewTab("checkout") == nil)
    }
}
