import Foundation
import Testing
@testable import Kavoom

/// The bundled lists' hiding for named sites, which Kavoom puts on each site's pages itself (scripts/split_site_hiding.py).
struct SiteHidingTests {
    private let hiding = SiteHiding(selectors: [".a", ".b", ".c", ".x {top:0}", "@import url(https://evil.example/a.css)"],
                                    sites: ["*example.com": [0, 3, 4], "*www.example.com": [1, 0], "*other.com": [2]])

    /// A site's hiding is on its pages and on those of the sites under it, once each; not on a site whose name only
    /// ends the same.
    @Test func aSitesHidingCoversItAndTheSitesUnderIt() {
        let www = hiding.css(for: "WWW.Example.com.")
        #expect(www.contains(".a {") && www.contains(".b {") && !www.contains(".c {"))
        #expect(www.components(separatedBy: ".a {").count == 2)
        #expect(hiding.css(for: "example.com") == ".a { display: none !important; }")
        #expect(hiding.css(for: "notexample.com").isEmpty)
        #expect(hiding.css(for: "").isEmpty)
    }

    /// Only hiding goes on a page: a filter that writes a style of its own is left out, as the ad engine leaves it out.
    @Test func aSelectorThatWritesStyleIsLeftOut() {
        #expect(SiteHiding.rule(".ad") == ".ad { display: none !important; }")
        #expect(SiteHiding.rule(".x {top:0}") == nil)
        #expect(SiteHiding.rule("@import url(https://evil.example/a.css)") == nil)
        #expect(SiteHiding.rule("a;b") == nil)
        #expect(!hiding.css(for: "example.com").contains("top"))
        #expect(!hiding.css(for: "example.com").contains("@import"))
    }

    /// The map in the app reads, and has the hiding its lists name for a big site.
    @Test func theBundledMapIsReadAndNamesSites() async throws {
        let bundled = try #require(await SiteHiding.bundled.value)
        #expect(bundled.sites.count > 10_000)
        #expect(!bundled.css(for: "www.youtube.com").isEmpty)
        #expect(bundled.selectors.allSatisfy { SiteHiding.rule($0) != nil })
    }
}
