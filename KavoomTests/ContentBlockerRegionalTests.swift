import Foundation
import Testing
import WebKit
@testable import Kavoom

/// The regional ad lists' filters with a wildcard, on those regions' sites alone (`ContentBlocker.isRegional`).
@MainActor struct ContentBlockerRegionalTests {
    private func resource(_ name: String) throws -> Data {
        let url = try #require(Bundle.main.url(forResource: name, withExtension: "lzfse"))
        return try (Data(contentsOf: url) as NSData).decompressed(using: .lzfse) as Data
    }

    private func until(_ what: @MainActor () -> Bool) async throws {
        for _ in 0..<500 where !what() { try await Task.sleep(for: .milliseconds(20)) }
        try #require(what())
    }

    @Test func aRegionsDomainIsRegional() {
        for site in ["https://www.kinopoisk.ru/", "https://news.sina.com.cn/a", "https://www.spiegel.de/", "https://www.allocine.fr./"] {
            #expect(ContentBlocker.isRegional(URL(string: site)), "\(site)")
        }
        for site in ["https://www.apple.com/", "https://en.wikipedia.org/wiki/Russia", "http://localhost:3000/", "http://127.0.0.1:8080/", "http://192.168.1.1/", "about:blank"] {
            #expect(!ContentBlocker.isRegional(URL(string: site)), "\(site)")
        }
        #expect(!ContentBlocker.isRegional(nil))
    }

    @Test func soIsASiteTheListsNameAndWhatsUnderIt() async throws {
        if ContentBlocker.regionalSites.isEmpty { ContentBlocker.prepare() }
        try await until { !ContentBlocker.regionalSites.isEmpty }
        #expect(ContentBlocker.regionalSites == ContentBlocker.hashes(ofSites: String(decoding: try resource("regional-sites.txt"), as: UTF8.self)))
        for site in ["https://habr.com/ru/all/", "https://www.zhihu.com/", "https://v.qq.com/", "https://www.bilibili.com/"] {
            #expect(ContentBlocker.isRegional(URL(string: site)), "\(site)")
        }
        // Named by the regional lists, and by EasyList: every region's.
        for site in ["https://www.youtube.com/", "https://www.google.com/", "https://github.com/"] {
            #expect(!ContentBlocker.isRegional(URL(string: site)), "\(site)")
        }
    }

    /// An exception reaches only its own list: the regional list has all of them that come after its filters.
    @Test func theRegionalRulesKeepTheExceptions() throws {
        func rules(_ name: String) throws -> [[String: Any]] {
            try #require(try JSONSerialization.jsonObject(with: resource("blocklist-\(name).json")) as? [[String: Any]])
        }
        func kind(_ rule: [String: Any]) -> String { (rule["action"] as? [String: Any])?["type"] as? String ?? "" }
        func filter(_ rule: [String: Any]) -> String { (rule["trigger"] as? [String: Any])?["url-filter"] as? String ?? "" }
        let regional = try rules("regional")
        #expect(regional.first.map(kind) == "block")
        #expect(regional.allSatisfy { kind($0) == "ignore-previous-rules" || kind($0) == "block" && filter($0).contains(".*") })
        let kept = regional.filter { kind($0) == "ignore-previous-rules" }.map { $0 as NSDictionary }
        let all = try rules("ads").filter { kind($0) == "ignore-previous-rules" }.map { $0 as NSDictionary }
        #expect(!kept.isEmpty && Array(all.suffix(kept.count)) == kept)
    }

    @Test func theScriptSplitsByTheSameDomains() throws {
        let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("scripts/split_regional.py")
        let text = try String(contentsOf: script, encoding: .utf8)
        let list = try #require(text.components(separatedBy: "DOMAINS = set(\"\"\"").last?.components(separatedBy: "\"\"\"").first)
        #expect(Set(list.split(whereSeparator: \.isWhitespace).map(String.init)) == ContentBlocker.regionalDomains)
    }
}
