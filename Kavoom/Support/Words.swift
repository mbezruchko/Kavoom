import Foundation

/// Words put together in the language Kavoom speaks, which can differ from the Mac's region: someone in the US may
/// run Kavoom in Chinese.
enum Words {
    /// The locale of the language Kavoom is showing. The Mac's own locale when they share a language, so its
    /// conventions (the comma before "and" in American English, say) stay as they are.
    nonisolated static let locale: Locale = {
        let language = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en").language
        return Locale.current.language.languageCode == language.languageCode ? .current : Locale(identifier: language.minimalIdentifier)
    }()

    /// The locale dates are written in: the language's own, with American English kept as Kavoom always wrote
    /// it ("Sunday afternoon, October 18"), whatever the Mac's region.
    nonisolated static var dates: Locale {
        locale.language.languageCode == .english ? Locale(identifier: "en_US") : locale
    }

    /// Lowercases a feature name following another in an English list; other languages keep their case. Ideographs are
    /// checked explicitly since a short Chinese string with an English brand can look English.
    static func lowercasedForList(_ text: String) -> String {
        guard NSLinguisticTagger.dominantLanguage(for: text) == "en",
              !text.unicodeScalars.contains(where: { $0.properties.isIdeographic }) else { return text }
        return text.prefix(1).lowercased() + text.dropFirst()
    }

    /// Joins two sentences with this language's spacing (none after a full-width stop). Either may be empty.
    nonisolated static func sentences(_ first: String, _ second: String?) -> String {
        guard let second, !second.isEmpty else { return first }
        guard !first.isEmpty else { return second }
        // Full-width stops carry their own space. A closing quote counts only after one (“好。”), since English uses it
        // too (“…”).
        var marks = first.reversed().makeIterator()
        var last = marks.next()
        if last == "”" { last = marks.next() }
        if let last, fullWidthStops.contains(last) { return first + second }
        return String(localized: "\(first) \(second)", comment: "Joins two sentences, one after the other. Leave out the space if your language doesn't put one between sentences.")
    }

    /// Full-width sentence-ending marks in Chinese and Japanese.
    nonisolated private static let fullWidthStops: Set<Character> = ["。", "！", "？", "；", "：", "」", "』", "）", "．"]

    /// A count in each form the language gives it, for a page's script to pick from with the same rules
    /// (`Intl.PluralRules`): "1 page", "2 pages" in English; "1 страница", "2 страницы", "5 страниц" in Russian. Each
    /// form comes with a number of its own (1, 2, 5, 21, a million, and one no translation holds), the count in its
    /// text written {n}.
    static func countedForms(_ text: (Int) -> String) -> [[String: Any]] {
        [1, 2, 5, 21, 1_000_000, 1_000_000_007].map { n in
            // As written in the sentence, with the language's digit grouping ("1,000,000"), or plain where it has none.
            ["n": n, "text": text(n).replacingOccurrences(of: String.localizedStringWithFormat("%lld", n), with: "{n}")
                .replacingOccurrences(of: String(n), with: "{n}")]
        }
    }

    /// The language Kavoom shows, for a page's script to count in (`countedForms`).
    nonisolated static var language: String { Bundle.main.preferredLocalizations.first ?? "en" }

    /// "Chrome, Arc and Safari": a list joined the way this language joins one ("Chrome、Arc 和 Safari").
    static func list(_ items: [String]) -> String {
        let formatter = ListFormatter()
        formatter.locale = locale
        return formatter.string(from: items) ?? items.joined(separator: ", ")
    }
}
