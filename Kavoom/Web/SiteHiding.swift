import Foundation

/// The hiding the bundled lists have for named sites (EasyList's `example.com##.ad`), which Kavoom puts on each site's
/// pages as a style sheet rather than leaving it in WebKit's rule lists: WebKit worked through all 24,000 of those rules
/// on every document, however few named the page's site, and held each page's first paint back by a third to half a
/// second (scripts/split_site_hiding.py). The map ships in the app (Blocklists/site-hiding.json.lzfse): every selector
/// once, and for each site, as WebKit names it (`*example.com`: the site and the sites under it), which of them apply.
nonisolated final class SiteHiding: Sendable {
    let selectors: [String]
    let sites: [String: [Int]]

    init(selectors: [String], sites: [String: [Int]]) {
        self.selectors = selectors
        self.sites = sites
    }

    convenience init?(json: Data) {
        guard let root = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let selectors = root["selectors"] as? [String], let sites = root["sites"] as? [String: [Int]] else { return nil }
        self.init(selectors: selectors, sites: sites)
    }

    /// The map in the app, read off the main thread the first time a page asks (a few tens of milliseconds).
    static let bundled = Task.detached(priority: .userInitiated) { () -> SiteHiding? in
        guard let url = Bundle.main.url(forResource: "site-hiding.json", withExtension: "lzfse"),
              let compressed = try? Data(contentsOf: url),
              let json = try? (compressed as NSData).decompressed(using: .lzfse) as Data else { return nil }
        return SiteHiding(json: json)
    }

    /// The style sheet for a document on `host`: the hiding for that site, and for each site it's under, named with
    /// `*` (www.example.com takes `*www.example.com` and `*example.com`), or the site as named alone. Empty if none.
    func css(for host: String) -> String {
        var host = host.lowercased()
        if host.hasSuffix(".") { host.removeLast() }
        guard !host.isEmpty else { return "" }
        var names = [host]
        var rest = Substring(host)
        while true {
            names.append("*" + rest)
            guard let dot = rest.firstIndex(of: ".") else { break }
            rest = rest[rest.index(after: dot)...]
        }
        var seen = Set<Int>()
        var rules: [String] = []
        for name in names {
            for index in sites[name] ?? [] where selectors.indices.contains(index) && seen.insert(index).inserted {
                if let rule = Self.rule(selectors[index]) { rules.append(rule) }
            }
        }
        return rules.joined(separator: "\n")
    }

    /// A rule of its own for each selector, so one WebKit can't read (a pseudo-class it doesn't have yet) leaves the
    /// others working. Only hiding: a selector that would write style of its own (braces, `@import`) is left out, as
    /// the ad engine leaves it out of the lists it reads.
    static func rule(_ selector: String) -> String? {
        guard !selector.isEmpty, !selector.contains(where: { "{};@".contains($0) }) else { return nil }
        return selector + " { display: none !important; }"
    }
}
