import AppKit

/// Phosphor's icons (phosphoricons.com, MIT) in their regular weight, for spaces, folders and pages: a clean line
/// drawing, as an SF Symbol is. Kept as "ph.<name>" where an icon is chosen (a name is the same in every weight).
/// Drawn as templates, they take the ink around them as a symbol does. All of them come in one file
/// (`phosphor-regular.json`, made from the @phosphor-icons/core package): each icon's name, the words to find it by,
/// and its drawing.
enum PhosphorIcons {
    nonisolated static let prefix = "ph."

    struct Icon {
        let name: String
        /// Its tags and categories, to find it by.
        let words: [String]
        /// The SVG's insides; every icon has the same 256-point square around them.
        let paths: String
    }

    /// Every icon, in Phosphor's order, read the first time one is asked for.
    static let all: [Icon] = {
        guard let url = Bundle.main.url(forResource: "phosphor-regular", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let file = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let icons = file["icons"] as? [[String: Any]] else { return [] }
        return icons.compactMap { icon in
            guard let name = icon["n"] as? String, let paths = icon["p"] as? String else { return nil }
            return Icon(name: name, words: icon["t"] as? [String] ?? [], paths: paths)
        }
    }()

    private static let byName: [String: Icon] = Dictionary(all.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })

    nonisolated static func id(_ name: String) -> String { prefix + name }

    /// Whether `icon` names one of them.
    static func isIcon(_ icon: String) -> Bool { icon.hasPrefix(prefix) && byName[String(icon.dropFirst(prefix.count))] != nil }

    /// How much bigger than a symbol's point size its square is drawn: the drawing fills about four fifths of it, so
    /// it reads as big as a filled symbol of that size beside it.
    static let symbolScale: CGFloat = 1.3

    private static var images: [String: NSImage] = [:]

    /// The icon `side` points square, as a template.
    static func image(_ icon: String, side: CGFloat) -> NSImage? {
        let key = "\(icon) \(side)"
        if let made = images[key] { return made }
        guard icon.hasPrefix(prefix), let found = byName[String(icon.dropFirst(prefix.count))] else { return nil }
        let svg = #"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 256 256" fill="currentColor">"# + found.paths + "</svg>"
        guard let image = NSImage(data: Data(svg.utf8)) else { return nil }
        image.size = NSSize(width: side, height: side)
        image.isTemplate = true
        images[key] = image
        return image
    }

    /// Each icon as the emoji search takes it, so one search finds both (`IconGrid`).
    static let searchEntries: [EmojiSearch.Entry] = all.map {
        EmojiSearch.Entry(emoji: id($0.name), name: $0.name.replacingOccurrences(of: "-", with: " "), keywords: $0.words)
    }
}
