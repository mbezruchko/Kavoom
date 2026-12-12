import AppKit
import UniformTypeIdentifiers

/// Dia's data export, or Arc's: one Markdown file listing each of its spaces with the space's Favorites and its pinned
/// tabs, in their folders. Dia's:
///
///     # Work
///     ## Favorites
///     - https://mail.example.com/
///     ## Tabs
///     ### Reading
///     - https://example.com/article
///
/// Arc's (Settings › Advanced › Export Data, "Arc Data Export.md") has no `## Tabs`: its `## Favorites` lists the
/// space's Favorites, then its pinned tabs outside folders, then its Today tabs, one run with nothing between them, and
/// each pinned folder is a `##` of its own, its subfolders deeper:
///
///     # Work
///     ## Favorites
///     - https://mail.example.com/
///     - https://docs.example.com/
///     ## Projects
///     - https://example.com/board
///     ### Specs
///     - https://example.com/spec
///
/// Arc's Favorites belong to its profile, so every space on one lists the same ones first: what a space's list starts
/// with in common with another space's are its Favorites, the rest of it its pinned tabs. Arc's spaces aren't its
/// profiles, and the file doesn't say which profile each was on, so they all come over on the profile chosen.
///
/// Kavoom's own (Settings › General › Export) is laid out as Dia's, marked `<!-- Kavoom Data Export -->` at the top, each
/// space followed by `<!-- profile: Name -->` when there's more than one profile (`markdown`). Read back, each space goes
/// to the profile with that name, made if there's none, with its profile's Favorites; without the marks, all to the
/// profile chosen.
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
            /// The profile it was on, by name, in Kavoom's export with several; nil otherwise.
            var profile: String? = nil
        }
        /// Whose export it is.
        enum Kind: Sendable { case dia, arc, kavoom }
        var spaces: [Space] = []
        var kind = Kind.dia
        /// Arc's export: its spaces share the profile chosen.
        var isArc: Bool { kind == .arc }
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

    /// A `#` heading starts a space, `## Favorites` its Favorites, Dia's `## Tabs` its pinned tabs, any other `##` (Arc's)
    /// a pinned folder, and deeper headings the folders inside, nested by level. It's Kavoom's when marked (`marker`) or
    /// named so; else Arc's when it's named so, or, named neither, has no `## Tabs` (`arcFavorites`). Each list item's link is a page: a bare link, `<link>`,
    /// `[name](link)`, or a name before the link. Pages before any space's heading make a space called `name`. Nil when
    /// it lists no pages.
    nonisolated static func parse(_ text: String, name: String) -> Export? {
        var export = Export()
        var inFavorites = false, sawTabs = false, marked = false
        // The folders open at the current line, outermost first: their heading's level and index in the space.
        var open: [(level: Int, index: Int)] = []
        func space() -> Int {
            if export.spaces.isEmpty { export.spaces.append(Export.Space(name: name)) }
            return export.spaces.count - 1
        }
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line == marker { marked = true; continue }
            if line.hasPrefix(profilePrefix), line.hasSuffix(" -->") {
                let profile = line.dropFirst(profilePrefix.count).dropLast(4).trimmingCharacters(in: .whitespaces)
                if !profile.isEmpty { export.spaces[space()].profile = profile }
                continue
            }
            if let (level, title) = heading(line) {
                switch level {
                case 1:
                    export.spaces.append(Export.Space(name: title.isEmpty ? name : title))
                    inFavorites = false
                    open = []
                case 2 where ["favorites", "tabs"].contains(title.lowercased()):
                    inFavorites = title.lowercased() == "favorites"
                    sawTabs = sawTabs || !inFavorites
                    open = []
                default:
                    // A heading among the Favorites names nothing here: they come over as one list.
                    if level == 2 { inFavorites = false }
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
        let named = name.lowercased()
        export.kind = marked || named.hasPrefix("kavoom") ? .kavoom
            : named.hasPrefix("arc") || (!named.hasPrefix("dia") && !sawTabs) ? .arc : .dia
        if export.isArc { export = arcFavorites(export) }
        return export
    }

    /// Arc's `## Favorites` lists are its Favorites and then the space's pinned and Today tabs: what each starts with
    /// in common with another space's (every space on an Arc profile lists that profile's Favorites first) stays a
    /// Favorite, and the rest is pinned in the space, outside its folders, ahead of the folders' pages. A space alone on
    /// its profile shares nothing, so all of its are pinned: pinned, nothing is lost or put in the wrong place.
    nonisolated static func arcFavorites(_ export: Export) -> Export {
        var export = export
        let lists = export.spaces.map { $0.favorites.map(\.url.absoluteString) }
        for (i, list) in lists.enumerated() {
            let shared = lists.indices.filter { $0 != i }
                .map { zip(list, lists[$0]).prefix { $0 == $1 }.count }
                .max() ?? 0
            let pinned = export.spaces[i].favorites.dropFirst(shared).map { Export.Page(url: $0.url, title: $0.title) }
            export.spaces[i].favorites.removeLast(export.spaces[i].favorites.count - shared)
            export.spaces[i].pages.insert(contentsOf: pinned, at: 0)
        }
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
    /// "Default" profile, when Dia is on this Mac), else the export's first space. Arc's spaces all go to the profile
    /// chosen, with every space's Favorites; Kavoom's each to the profile it names, or, naming none, the one chosen.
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
            let profile: String? = switch export.kind {
            case .dia: i == main ? nil : space.name
            case .arc: nil
            case .kavoom: space.profile
            }
            guard let profile else { continue }
            names[profile] = profile
            sidebar.profiles[spaces[i].id] = profile
            for favorite in favorites { sidebar.profiles[favorite.id] = profile }
        }
        sidebar.names = export.isArc ? nil : names
        return sidebar
    }

    // MARK: Kavoom's own export

    /// The first line of Kavoom's export, so it's read as Kavoom's whatever the file is called.
    nonisolated static let marker = "<!-- Kavoom Data Export -->"
    /// Starts the line after a space's heading naming its profile: `<!-- profile: Work -->`.
    nonisolated static let profilePrefix = "<!-- profile:"
    /// The file name the export is offered under, as Arc's and Dia's are.
    nonisolated static let fileName = "Kavoom Data Export.md"

    /// One space as the export writes it: `profile` names its profile when there's more than one (nil: one), and
    /// `favorites` are that profile's.
    struct Written {
        var space: SpaceInfo
        var profile: String? = nil
        var favorites: [Bookmark] = []
    }

    /// The export: each space with its profile's Favorites under `## Favorites`, its pinned pages outside folders under
    /// `## Tabs` (always there, so the folders after it aren't read as Favorites), then its folders as `###` headings,
    /// each one's pages before the folders inside it, nested a level deeper down to `######`, below which they stay at
    /// that level. Every page is `[name](address)`.
    static func markdown(_ spaces: [Written]) -> String {
        var lines = [marker]
        func item(_ page: Bookmark) -> String {
            let name = page.title.components(separatedBy: .newlines).joined(separator: " ")
                .replacingOccurrences(of: "](", with: "] (").trimmingCharacters(in: .whitespaces)
            return name.isEmpty ? "- <\(page.url.absoluteString)>" : "- [\(name)](\(page.url.absoluteString))"
        }
        func oneLine(_ text: String) -> String { text.components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces) }
        for (i, written) in spaces.enumerated() {
            let space = written.space
            let name = oneLine(space.name)
            lines += ["", "# \(name.isEmpty ? "Space \(i + 1)" : name)"]
            if let profile = written.profile.map(oneLine), !profile.isEmpty {
                lines.append("\(profilePrefix) \(profile.replacingOccurrences(of: "-->", with: "->")) -->")
            }
            lines += ["", "## Favorites"] + written.favorites.map(item)
            let folders = space.folders ?? []
            let filed = Set(folders.flatMap(\.bookmarkIDs))
            let byID = Dictionary(space.bookmarks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            lines += ["", "## Tabs"] + space.bookmarks.filter { !filed.contains($0.id) }.map(item)
            func write(_ parent: UUID?, depth: Int) {
                guard depth < 16 else { return }
                for folder in folders.children(of: parent) {
                    let title = oneLine(folder.name)
                    lines += ["", String(repeating: "#", count: min(3 + depth, 6)) + " " + (title.isEmpty ? "Folder" : title)]
                    lines += folder.bookmarkIDs.compactMap { byID[$0] }.map(item)
                    write(folder.id, depth: depth + 1)
                }
            }
            write(nil, depth: 0)
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Everything in the library as the export: every space, in order, with its profile named when there's more than
    /// one.
    @MainActor static func libraryExport() -> String {
        let library = Library.shared
        let several = Set(library.spaces.map { library.profileID(ofSpace: $0.id) }).count > 1
        let names = Dictionary(library.profiles.map { ($0.id, $0.displayName) }, uniquingKeysWith: { a, _ in a })
        return markdown(library.spaces.map { space in
            let profile = library.profileID(ofSpace: space.id)
            return Written(space: space, profile: several ? names[profile] : nil, favorites: library.favorites(in: profile))
        })
    }

    /// Asks where to save the export, then writes it: from Settings › General.
    @MainActor static func saveExport(from view: NSView) {
        guard let window = view.window else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = fileName
        panel.allowedContentTypes = [UTType(filenameExtension: "md")].compactMap { $0 }
        panel.message = String(localized: "Your spaces, Favorites and pinned tabs, in their folders, as a list of links. Import it to bring them back.",
                               comment: "Message of the save panel from Export… in Settings › General.")
        let text = libraryExport()
        Task { @MainActor in
            guard await panel.beginSheetModal(for: window) == .OK, let url = panel.url else { return }
            let written = await Task.detached { () -> Bool in (try? text.write(to: url, atomically: true, encoding: .utf8)) != nil }.value
            Toast.show(written ? String(localized: "Exported your spaces", comment: "Toast in Settings after Export… wrote the file.")
                               : String(localized: "Couldn’t write the file. Choose another folder and try again.", comment: "Toast in the Passwords window when the export file couldn't be written."),
                       symbol: written ? "square.and.arrow.up" : "exclamationmark.triangle", duration: written ? 2 : 3, over: view, area: view.bounds)
        }
    }
}
