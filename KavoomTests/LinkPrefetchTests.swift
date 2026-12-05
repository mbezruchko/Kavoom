import Foundation
import Testing
@testable import Kavoom

/// Which links' pages are fetched ahead while the pointer rests on them (`LinkPrefetch`).
struct LinkPrefetchTests {
    @Test func onlyAnotherPageOfTheSameSiteIsFetchedAhead() throws {
        let page = try #require(URL(string: "https://news.example.co.uk/world"))
        func fetches(_ address: String) throws -> Bool { LinkPrefetch.fetches(try #require(URL(string: address)), from: page) }
        #expect(try fetches("https://news.example.co.uk/world/story-1"))
        // A query is where a link's doing goes: never fetched ahead.
        #expect(try !fetches("https://news.example.co.uk/world?page=2"))
        #expect(try !fetches("https://news.example.co.uk/vote?id=46&how=up&auth=0f3c&goto=news"))
        // The same site, by its registrable domain.
        #expect(try fetches("https://www.example.co.uk/sport"))
        // Another site would hear what you're about to read.
        #expect(try !fetches("https://other.co.uk/story"))
        #expect(try !fetches("http://news.example.co.uk/world/story-1"))
        #expect(try !fetches("mailto:news@example.co.uk"))
        // This page again, at another spot on it.
        #expect(try !fetches("https://news.example.co.uk/world#latest"))
        // What sounds like it does something.
        #expect(try !fetches("https://news.example.co.uk/account/logout"))
        #expect(try !fetches("https://news.example.co.uk/item/3/delete"))
        #expect(try !fetches("https://news.example.co.uk/newsletter/unsubscribe"))
        #expect(!LinkPrefetch.fetches(try #require(URL(string: "https://news.example.co.uk/a")), from: nil))
    }
}
