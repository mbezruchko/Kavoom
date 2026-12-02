import Foundation

/// Dia's data export: one Markdown file listing each of its spaces with the space's Favorites and its pinned tabs, in
/// their folders:
///
///     # Work
///     ## Favorites
///     - https://mail.example.com/
///     ## Tabs
///     ### Reading
///     - https://example.com/article
///
/// It comes over as Arc's sidebar does (`ArcImporter.importSidebar`): each space as a space here, its tabs pinned in
/// their folders, and its Favorites as favorites. Dia's spaces are its profiles, each with its own sign-ins and
/// Favorites, so each comes over on a profile of its own, as Arc's profiles do: Dia's first into the profile chosen,
/// every other one into the profile with its name, made if there's none. Importing it again merges, as Arc's does.
/// It holds only links, so a page is named for its site until it's opened. Read off the main thread; nothing leaves
/// the Mac.
enum DiaExport {
    /// What an export lists, before any of it is made into spaces here.
    nonisolated struct Export: Sendable, Equatable {
        struct Page: Sendable, Equatable {
            var url: URL
            var title: String
            /// Its folder, an index in its space's `folders`; nil: pinned on its own.
            var folder: Int? = nil
        }
        struct Folder: Sendable, Equatable {
            var name: String
            /// The folder it's inside, an index in the same `folders`; nil: among the space's pinned tabs.
            var parent: Int? = nil
        }
        struct Space: Sendable, Equatable {
            var name: String
            var pages: [Page] = []
            var folders: [Folder] = []
            /// Its own Favorites: in Dia each space (each profile) has its own.
            var favorites: [Page] = []
        }
        var spaces: [Space] = []
        /// Every space's Favorites, the first space's first.
        var favorites: [Page] { spaces.flatMap(\.favorites) }
    }

    /// Whether a chosen file is read as one: a Markdown file.
    nonisolated static func reads(_ url: URL) -> Bool { ["md", "markdown"].contains(url.pathExtension.lowercased()) }

    /// The export in a file, or nil when it can't be read or lists no pages.
    nonisolated static func read(_ url: URL) -> Export? {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return parse(text, name: url.deletingPathExtension().lastPathComponent)
    }

    /// A `#` heading starts a space, `## Favorites` its Favorites, any other `##` (Dia's `## Tabs`) its pinned tabs, and
    /// deeper headings the folders those are in, nested by level. Each list item's link is a page: a bare link, `<link>`,
    /// `[name](link)`, or a name before the link. Pages before any space's heading make a space called `name`. Nil when
    /// it lists no pages.
    nonisolated static func parse(_ text: String, name: String) -> Export? {
        var export = Export()
        var inFavorites = false
        // The folders open at the current line, outermost first: their heading's level and index in the space.
        var open: [(level: Int, index: Int)] = []
        func space() -> Int {
            if export.spaces.isEmpty { export.spaces.append(Export.Space(name: name)) }
            return export.spaces.count - 1
        }
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if let (level, title) = heading(line) {
                switch level {
                case 1:
                    export.spaces.append(Export.Space(name: title.isEmpty ? name : title))
                    inFavorites = false
                    open = []
                case 2:
                    inFavorites = title.lowercased() == "favorites"
                    open = []
                default:
                    // A heading among the Favorites names nothing here: they come over as one list.
                    guard !inFavorites else { continue }
                    let s = space()
                    open.removeAll { $0.level >= level }
                    export.spaces[s].folders.append(Export.Folder(name: title.isEmpty ? String(localized: "Folder", comment: "Name of an imported folder that had none.") : title,
                                                                  parent: open.last?.index))
                    open.append((level, export.spaces[s].folders.count - 1))
                }
                continue
            }
            guard let (url, title) = link(line) else { continue }
            let s = space()
            if inFavorites {
                export.spaces[s].favorites.append(Export.Page(url: url, title: title))
            } else {
                export.spaces[s].pages.append(Export.Page(url: url, title: title, folder: open.last?.index))
            }
        }
        guard !export.favorites.isEmpty || export.spaces.contains(where: { !$0.pages.isEmpty }) else { return nil }
        return export
    }

    /// A Markdown heading's level and text: `## Tabs` is (2, "Tabs").
    nonisolated static func heading(_ line: String) -> (Int, String)? {
        let level = line.prefix { $0 == "#" }.count
        guard (1...6).contains(level) else { return nil }
        let rest = line.dropFirst(level)
        guard rest.isEmpty || rest.first == " " else { return nil }
        // A closing run of #s isn't part of it.
        let text = rest.trimmingCharacters(in: .whitespaces)
        let closed = text.reversed().prefix { $0 == "#" }.count
        let name = closed > 0 && (closed == text.count || text.dropLast(closed).last == " ") ? String(text.dropLast(closed)) : text
        return (level, name.trimmingCharacters(in: .whitespaces))
    }

    /// A list item's web page and its name: the one it's given, or its site's.
    nonisolated static func link(_ line: String) -> (URL, String)? {
        var item = Substring(line)
        // The list marker: -, * or +, or a number and a stop ("1." or "1)").
        if let first = item.first, "-*+".contains(first), item.dropFirst().first == " " {
            item = item.dropFirst(2)
        } else if let stop = item.firstIndex(where: { $0 == "." || $0 == ")" }), stop > item.startIndex,
                  item[..<stop].allSatisfy(\.isNumber), item[item.index(after: stop)...].first == " " {
            item = item[item.index(stop, offsetBy: 2)...]
        }
        let text = item.trimmingCharacters(in: .whitespaces)
        var name = "", target = text
        if text.hasPrefix("["), let close = text.range(of: "]("), text.hasSuffix(")") {
            // [name](link "title")
            name = String(text[text.index(after: text.startIndex)..<close.lowerBound])
            target = String(text[close.upperBound..<text.index(before: text.endIndex)]).split(separator: " ").first.map(String.init) ?? ""
        } else if text.hasPrefix("<"), text.hasSuffix(">") {
            target = String(text.dropFirst().dropLast())
        } else if let start = text.range(of: "https://", options: .caseInsensitive)?.lowerBound ?? text.range(of: "http://", options: .caseInsensitive)?.lowerBound {
            // A name before the link: "Inbox — https://…".
            name = String(text[..<start]).trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "-–—:|")))
            target = String(text[start...].prefix { !$0.isWhitespace })
        }
        guard let url = URL(string: target), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host(), !host.isEmpty else { return nil }
        name = name.trimmingCharacters(in: .whitespaces)
        return (url, name.isEmpty ? host : name)
    }

    /// The export as a sidebar to import: each space given a color not taken yet (by `used`, or one before it), with
    /// its own Favorites. Every space but Dia's first is marked as a profile of its own, named after it, so it and its
    /// Favorites come over on the profile with that name. Dia's first is `first`, the space with that name (Dia's
    /// "Default" profile, when Dia is on this Mac), else the export's first space.
    static func sidebar(_ export: Export, colors used: [SpaceColor] = [], first: String? = nil) -> ArcImporter.Sidebar {
        var taken = used
        let spaces = export.spaces.map { space in
            let color = SpaceColor.next(unused: taken)
            taken.append(color)
            var info = SpaceInfo(name: space.name, color: color)
            var folders = space.folders.map { folder in
                var made = BookmarkFolder(name: folder.name)
                made.isOpen = false
                return made
            }
            for (i, folder) in space.folders.enumerated() {
                let parent = folder.parent.map { folders[$0].id }
                folders[i].parentID = parent
            }
            for page in space.pages {
                let bookmark = Bookmark(url: page.url, title: TabManager.bookmarkTitle(page.title, url: page.url))
                info.bookmarks.append(bookmark)
                if let folder = page.folder { folders[folder].bookmarkIDs.append(bookmark.id) }
            }
            // A folder with no pages anywhere inside it doesn't come over, as Arc's don't.
            folders = folders.filter { !folders.pages(in: $0.id).isEmpty }
            if !folders.isEmpty { info.folders = folders }
            return info
        }
        var sidebar = ArcImporter.Sidebar(spaces: spaces)
        let main = first.flatMap { name in export.spaces.firstIndex { $0.name.caseInsensitiveCompare(name) == .orderedSame } } ?? 0
        var names: [String: String] = [:]
        for (i, space) in export.spaces.enumerated() {
            let favorites = space.favorites.map { Bookmark(url: $0.url, title: TabManager.bookmarkTitle($0.title, url: $0.url)) }
            sidebar.favorites += favorites
            // Its profile is known by its name: importing again finds the profile made for it then.
            guard i != main else { continue }
            names[space.name] = space.name
            sidebar.profiles[spaces[i].id] = space.name
            for favorite in favorites { sidebar.profiles[favorite.id] = space.name }
        }
        sidebar.names = names
        return sidebar
    }
}
