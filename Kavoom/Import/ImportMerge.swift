import AppKit

/// Several browsers imported at once: what each one's sidebar would bring, read before anything is written, and the
/// one sidebar they make together. By default that's all of them merged: spaces of the same name on the same profile
/// become one, a page that's in several comes over once. From there you take out pages, a whole browser, or keep one
/// browser only, and move pages into Favorites, another folder or another space (`State`). Nothing is written until
/// `apply`.
enum ImportMerge {
    // MARK: What a browser brings

    /// A page as it comes over: pinned in `folder` (its path, outermost first; empty: outside folders), or a favorite.
    struct Page: Equatable {
        var url: URL
        var title: String
        var folder: [String] = []
    }

    /// One of a browser's spaces, with its pinned pages. `profile`: the profile here it goes to, by name; nil, the one
    /// the import is going into. `importedFrom`: the browser profile it was made for (`SpaceInfo.importedFrom`).
    struct Space {
        var name: String
        var color: SpaceColor
        var profile: String? = nil
        var importedFrom: String? = nil
        var pages: [Page] = []
    }

    /// A browser, read. Its Favorites belong to a profile, not a space (as Kavoom's do): every space on that profile
    /// shows them. `arc`: Arc's sidebar as read, for its open tabs once the spaces are made.
    struct Source: Identifiable {
        let id: String
        let name: String
        var icon: NSImage? = nil
        var spaces: [Space] = []
        var favorites: [Favorites] = []
        var arc: ArcImporter.Sidebar? = nil

        struct Favorites {
            var profile: String?
            var pages: [Page]
        }

        func favorites(of profile: String?) -> [Page] { favorites.first { $0.profile == profile }?.pages ?? [] }
        var pageCount: Int { spaces.map(\.pages.count).reduce(0, +) + favorites.map(\.pages.count).reduce(0, +) }
    }

    // MARK: Choices

    /// One page of one browser: a favorite of a profile (`space` -1) or a pinned page of a space, by its place in the
    /// list read.
    struct Key: Hashable {
        let source: String
        let space: Int
        let profile: String?
        let index: Int
        var isFavorite: Bool { space < 0 }

        static func favorite(_ source: String, profile: String?, _ index: Int) -> Key { Key(source: source, space: -1, profile: profile, index: index) }
        static func pinned(_ source: String, space: Int, _ index: Int) -> Key { Key(source: source, space: space, profile: nil, index: index) }
    }

    /// A space in the result: its name on its profile.
    struct SpaceID: Hashable {
        var profile: String?
        var name: String
    }

    /// One of a browser's spaces, by its place in the list read.
    struct SpaceRef: Hashable {
        let source: String
        let space: Int
    }

    /// Where a page was moved to.
    enum Place: Equatable {
        case favorite(profile: String?)
        case pinned(SpaceID, folder: [String])
    }

    /// What was chosen on top of merging everything.
    struct State: Equatable {
        /// Pages taken out.
        var off: Set<Key> = []
        /// Browsers left out whole.
        var sourcesOff: Set<String> = []
        /// One browser only, the others left out while it's set.
        var only: String? = nil
        /// Pages moved somewhere else than they were.
        var placed: [Key: Place] = [:]
        /// Browsers' spaces put into another space of yours than the one of their own name: two spaces made one.
        var linked: [SpaceRef: SpaceID] = [:]
        /// Your spaces left out whole: they stay listed, with nothing coming over.
        var spacesOff: Set<SpaceID> = []
        /// Profiles an import would make that come into yours instead: their spaces and Favorites go to the profile
        /// the import is going into.
        var profilesIn: Set<String> = []
        /// Your spaces put in an order of your own by dragging: their pages' addresses (`address`), in order. A
        /// folder sits where its first page is, as in the sidebar. Pages not listed follow, folders first.
        var arranged: [SpaceID: [String]] = [:]

        /// The profile something goes to, once profiles brought into yours are: nil for yours.
        func profile(_ name: String?) -> String? { name.flatMap { profilesIn.contains($0) ? nil : $0 } }

        /// A space of yours, on the profile it ends up on.
        func space(_ id: SpaceID) -> SpaceID { SpaceID(profile: profile(id.profile), name: id.name) }

        var isPlain: Bool { self == State() }

        func uses(_ source: String) -> Bool { !sourcesOff.contains(source) && (only == nil || only == source) }
        func keeps(_ key: Key) -> Bool { uses(key.source) && !off.contains(key) }

        /// A page clicked in its browser's column: out if it's in, else in, its browser with it.
        mutating func toggle(_ key: Key) {
            if keeps(key) { off.insert(key) } else { bringIn([key]) }
        }

        mutating func takeOut(_ keys: [Key]) { off.formUnion(keys) }

        /// Pages all in your sidebar, or all out: a folder's at once.
        mutating func setPages(_ keys: [Key], on: Bool) {
            if on { bringIn(keys) } else { off.formUnion(keys) }
        }

        /// A browser's whole space in or out of your sidebar: each of its `pages` pinned pages. Its Favorites stay,
        /// as they're its profile's, not the space's. Pages of it can still be brought back one by one.
        mutating func setSpace(_ source: String, space: Int, pages: Int, on: Bool) {
            let keys = (0..<pages).map { Key.pinned(source, space: space, $0) }
            if on { bringIn(keys) } else { off.formUnion(keys) }
        }

        /// Pages put somewhere by a drag: in the result, there, with their browser if it was left out.
        mutating func put(_ keys: [Key], at place: Place) {
            bringIn(keys)
            for key in keys { placed[key] = place }
        }

        mutating func setSource(_ id: String, on: Bool) {
            if on {
                sourcesOff.remove(id)
                if only != nil, only != id { only = nil }
            } else {
                sourcesOff.insert(id)
                if only == id { only = nil }
            }
        }

        /// One browser only, or, chosen again, all of them back.
        mutating func useOnly(_ id: String) {
            only = only == id ? nil : id
            sourcesOff = []
        }

        private mutating func bringIn(_ keys: [Key]) {
            for key in keys {
                off.remove(key)
                sourcesOff.remove(key.source)
                if let only, only != key.source { self.only = nil }
            }
        }
    }

    // MARK: The result

    struct ResultPage: Equatable {
        var url: URL
        var title: String
        var folder: [String] = []
        /// Every browser's copy of it: removing it here removes them all.
        var keys: [Key] = []
        /// The browsers it came from, in order.
        var sources: [String] = []
    }

    struct ResultSpace {
        var id: SpaceID
        var color: SpaceColor
        var importedFrom: String?
        var pages: [ResultPage] = []
        var sources: [String] = []
        /// Every browser's space that goes into it, in order, whatever of it is kept.
        var parts: [SpaceRef] = []
        /// Left out whole (`State.spacesOff`).
        var isOff = false
    }

    struct Result {
        var spaces: [ResultSpace] = []
        var favorites: [(profile: String?, pages: [ResultPage])] = []

        func favorites(of profile: String?) -> [ResultPage] { favorites.first { $0.profile == profile }?.pages ?? [] }
        var pageCount: Int { spaces.map(\.pages.count).reduce(0, +) + favorites.map(\.pages.count).reduce(0, +) }
        /// The profiles of the result's spaces and favorites, in order.
        var profiles: [String?] {
            var all: [String?] = []
            for profile in spaces.map(\.id.profile) + favorites.map(\.profile) where !all.contains(profile) { all.append(profile) }
            return all
        }
    }

    /// Query items that only say how a page was reached (a campaign, a click, Google's `pli`), not which page it is:
    /// two addresses that differ only by these are one page.
    nonisolated static let trackingItems: Set<String> = ["pli", "utm_source", "utm_medium", "utm_campaign", "utm_term", "utm_content",
                                                          "utm_id", "gclid", "fbclid", "msclkid", "mc_cid", "mc_eid", "ref_src", "si"]

    /// The address pages are merged by: `TabManager.normalize`'s, without `trackingItems`, so Arc's
    /// `mail.google.com/mail/u/0/?pli=1#inbox` and Dia's `mail.google.com/mail/u/0/#inbox` come over once.
    static func address(_ url: URL) -> String {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false), let items = components.queryItems else {
            return TabManager.normalize(url)
        }
        let kept = items.filter { !trackingItems.contains($0.name.lowercased()) }
        components.queryItems = kept.isEmpty ? nil : kept
        return components.url.map(TabManager.normalize) ?? TabManager.normalize(url)
    }

    /// Everything kept, together: in the browsers' order, a page in a space (or among a profile's Favorites) once,
    /// spaces of one name on one profile as one.
    static func merge(_ sources: [Source], _ state: State) -> Result {
        var result = Result()
        var spaceAt: [SpaceID: Int] = [:]
        // Pages per space (or per profile's Favorites) by address, so thousands find theirs without a search each.
        var pageAt: [SpaceID: [String: Int]] = [:]
        var favoriteAt: [String?: (group: Int, pages: [String: Int])] = [:]

        func space(_ id: SpaceID, color: SpaceColor, importedFrom: String?) -> Int {
            self.space(id, color: color, importedFrom: importedFrom, &result, &spaceAt)
        }
        func add(_ page: Page, _ key: Key, source: Source, to place: Place, color: SpaceColor, importedFrom: String?) {
            let address = Self.address(page.url)
            switch place {
            case .favorite(let named):
                let profile = state.profile(named)
                var entry = favoriteAt[profile] ?? {
                    result.favorites.append((profile, []))
                    return (result.favorites.count - 1, [:])
                }()
                if let at = entry.pages[address] {
                    join(&result.favorites[entry.group].pages[at], key, source.id)
                } else {
                    result.favorites[entry.group].pages.append(ResultPage(url: page.url, title: page.title, keys: [key], sources: [source.id]))
                    entry.pages[address] = result.favorites[entry.group].pages.count - 1
                }
                favoriteAt[profile] = entry
            case .pinned(let placedIn, let folder):
                let id = state.space(placedIn)
                guard !state.spacesOff.contains(id) else { return }
                let s = space(id, color: color, importedFrom: importedFrom)
                if !result.spaces[s].sources.contains(source.id) { result.spaces[s].sources.append(source.id) }
                if let at = pageAt[id]?[address] {
                    join(&result.spaces[s].pages[at], key, source.id)
                } else {
                    result.spaces[s].pages.append(ResultPage(url: page.url, title: page.title, folder: folder, keys: [key], sources: [source.id]))
                    pageAt[id, default: [:]][address] = result.spaces[s].pages.count - 1
                }
            }
        }
        func join(_ page: inout ResultPage, _ key: Key, _ source: String) {
            page.keys.append(key)
            if !page.sources.contains(source) { page.sources.append(source) }
        }

        // Spaces in the order they first come in any browser in use, so one doesn't jump when one browser's copy of
        // it is taken out.
        var rank: [SpaceID: Int] = [:]
        for source in sources where state.uses(source.id) {
            for (s, space) in source.spaces.enumerated() {
                let id = state.space(state.linked[SpaceRef(source: source.id, space: s)] ?? SpaceID(profile: space.profile, name: space.name))
                if rank[id] == nil { rank[id] = rank.count }
            }
        }
        // Every browser's space, as a part of the space it goes into, so a space shows even with nothing of it kept.
        for source in sources where state.uses(source.id) {
            for (s, space) in source.spaces.enumerated() {
                let ref = SpaceRef(source: source.id, space: s)
                let id = state.space(state.linked[ref] ?? SpaceID(profile: space.profile, name: space.name))
                let at = self.space(id, color: space.color, importedFrom: space.importedFrom, &result, &spaceAt)
                result.spaces[at].parts.append(ref)
                result.spaces[at].isOff = state.spacesOff.contains(id)
            }
        }
        for source in sources where state.uses(source.id) {
            // A browser's spaces first, so a space keeps its place even when a page dragged into it comes earlier.
            for (s, space) in source.spaces.enumerated() {
                let id = state.space(state.linked[SpaceRef(source: source.id, space: s)] ?? SpaceID(profile: space.profile, name: space.name))
                for (i, page) in space.pages.enumerated() where !state.spacesOff.contains(id) {
                    let key = Key.pinned(source.id, space: s, i)
                    guard state.keeps(key) else { continue }
                    add(page, key, source: source, to: state.placed[key] ?? .pinned(id, folder: page.folder), color: space.color, importedFrom: space.importedFrom)
                }
            }
            for group in source.favorites {
                for (i, page) in group.pages.enumerated() {
                    let key = Key.favorite(source.id, profile: group.profile, i)
                    guard state.keeps(key) else { continue }
                    let color = source.spaces.first { $0.profile == group.profile }?.color ?? .sky
                    add(page, key, source: source, to: state.placed[key] ?? .favorite(profile: state.profile(group.profile)), color: color, importedFrom: nil)
                }
            }
        }
        let order = result.spaces.enumerated().map { ($0.offset, $0.element) }
        result.spaces = order.sorted { (rank[$0.1.id] ?? Int.max, $0.0) < (rank[$1.1.id] ?? Int.max, $1.0) }.map(\.1)
        // Each space's pages in your order where you set one; the rest folders first, as a sidebar keeps its folders
        // at the top, each otherwise in the browsers' order.
        for s in result.spaces.indices {
            let arranged = state.arranged[result.spaces[s].id] ?? []
            let at = Dictionary(arranged.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
            let pages = result.spaces[s].pages.enumerated().map { (i, page) in
                (key: (at[address(page.url)] ?? Int.max, page.folder.isEmpty ? 1 : 0, i), page: page)
            }
            result.spaces[s].pages = pages.sorted { $0.key < $1.key }.map(\.page)
        }
        return result
    }

    private static func space(_ id: SpaceID, color: SpaceColor, importedFrom: String?, _ result: inout Result, _ spaceAt: inout [SpaceID: Int]) -> Int {
        if let at = spaceAt[id] { return at }
        result.spaces.append(ResultSpace(id: id, color: color, importedFrom: importedFrom))
        spaceAt[id] = result.spaces.count - 1
        return result.spaces.count - 1
    }

    /// What tells apart pages of one name: the port (`localhost:5173`), the account (`u/2`), or the first part of the
    /// path (`claude.ai` · `artifact`). Nil with nothing to tell.
    static func hint(for url: URL) -> String? {
        if let port = url.port { return ":\(port)" }
        let parts = url.pathComponents.filter { $0 != "/" }
        if let u = parts.firstIndex(of: "u"), u + 1 < parts.count, Int(parts[u + 1]) != nil { return "u/\(parts[u + 1])" }
        return parts.first.map { $0.count > 24 ? String($0.prefix(24)) + "…" : $0 }
    }

    /// A longer `hint`, for pages whose short ones are the same too: the first two parts of the path, the second cut
    /// short (`artifact/XwDmgzFb`).
    static func longHint(for url: URL) -> String? {
        let parts = url.pathComponents.filter { $0 != "/" }
        guard parts.count > 1 else { return hint(for: url) }
        let first = url.port.map { ":\($0)/" } ?? ""
        return first + parts[0] + "/" + String(parts[1].prefix(8))
    }

    /// Names for pages in one list: a page's own, with `hint` after it where several share the name, and
    /// `longHint` where they share that too.
    static func shownTitles(_ pages: [(url: URL, title: String)]) -> [String] {
        var count: [String: Int] = [:]
        for page in pages { count[page.title, default: 0] += 1 }
        let short = pages.map { page -> String in
            guard count[page.title, default: 0] > 1, let hint = hint(for: page.url) else { return page.title }
            return "\(page.title) · \(hint)"
        }
        var again: [String: Int] = [:]
        for name in short { again[name, default: 0] += 1 }
        return zip(pages, short).map { page, name in
            guard name != page.title, again[name, default: 0] > 1, let hint = longHint(for: page.url) else { return name }
            return "\(page.title) · \(hint)"
        }
    }

    /// One of your spaces apart again: each browser's space put into it goes back to its own.
    static func split(_ id: SpaceID, _ state: inout State) {
        for (ref, to) in state.linked where to == id { state.linked[ref] = nil }
    }

    // MARK: Spaces made one

    /// The space of yours a browser's space goes into: one it was put into, else the one of its own name.
    static func target(of ref: SpaceRef, in sources: [Source], _ state: State) -> SpaceID? {
        guard let source = sources.first(where: { $0.id == ref.source }), source.spaces.indices.contains(ref.space) else { return nil }
        let space = source.spaces[ref.space]
        return state.space(state.linked[ref] ?? SpaceID(profile: space.profile, name: space.name))
    }

    /// A browser's space into one of yours (its own: apart again).
    static func link(_ ref: SpaceRef, to id: SpaceID, in sources: [Source], _ state: inout State) {
        guard let source = sources.first(where: { $0.id == ref.source }), source.spaces.indices.contains(ref.space) else { return }
        let own = state.space(SpaceID(profile: source.spaces[ref.space].profile, name: source.spaces[ref.space].name))
        state.linked[ref] = id == own ? nil : id
    }

    /// One of your spaces into another, whole: every browser's space that went into it, and every page dragged there.
    static func join(_ from: SpaceID, into to: SpaceID, in sources: [Source], _ state: inout State) {
        guard from != to else { return }
        for source in sources {
            for s in source.spaces.indices {
                let ref = SpaceRef(source: source.id, space: s)
                if target(of: ref, in: sources, state) == from { link(ref, to: to, in: sources, &state) }
            }
        }
        for (key, place) in state.placed {
            if case .pinned(let id, let folder) = place, id == from { state.placed[key] = .pinned(to, folder: folder) }
        }
    }

    // MARK: Rows

    /// One line of a sidebar list: a folder (its path; shut, with how many pages are in it) or a page (its index in
    /// the list given), each with how deep it sits.
    enum Row: Equatable {
        case folder(path: [String], depth: Int, open: Bool, count: Int)
        case page(index: Int, depth: Int)
    }

    /// Pages in folders as a sidebar lists them (`Library.tidied`): at each level pages and folders in the order
    /// they first appear, a folder where its first page is, with everything inside it, folders inside it too.
    /// `isOpen` says which folders show their pages.
    static func rows(_ folders: [[String]], isOpen: ([String]) -> Bool) -> [Row] {
        var rows: [Row] = []
        func walk(_ path: [String]) {
            let depth = path.count
            var seen: Set<String> = []
            for (i, folder) in folders.enumerated() {
                if folder == path {
                    rows.append(.page(index: i, depth: depth))
                } else if folder.count > depth, Array(folder.prefix(depth)) == path, seen.insert(folder[depth]).inserted {
                    let child = path + [folder[depth]]
                    let open = isOpen(child)
                    let count = folders.filter { $0.count >= child.count && Array($0.prefix(child.count)) == child }.count
                    rows.append(.folder(path: child, depth: depth, open: open, count: count))
                    if open { walk(child) }
                }
            }
        }
        walk([])
        return rows
    }

    // MARK: Reading

    /// Each page's folder path in a space read from Arc's sidebar.
    static func pages(of space: SpaceInfo) -> [Page] {
        let folders = space.folders ?? []
        var folderOf: [UUID: BookmarkFolder] = [:]
        for folder in folders { for id in folder.bookmarkIDs { folderOf[id] = folder } }
        return space.bookmarks.map { bookmark in
            var path: [String] = []
            var folder = folderOf[bookmark.id]
            while let current = folder, path.count < Library.folderDepthLimit {
                path.insert(current.name, at: 0)
                folder = current.parentID.flatMap { parent in folders.first { $0.id == parent } }
            }
            return Page(url: bookmark.url, title: bookmark.title, folder: path)
        }
    }

    /// Arc's sidebar as a source: its spaces with their pinned pages in folders, and its Favorites. With several Arc
    /// profiles, each space and favorite names the profile it goes to, as `ArcImporter.importSidebar` makes them.
    /// A browser's icon when its app isn't there to take it from (an export brought from elsewhere): Arc's, which
    /// came with Kavoom.
    static func fallbackIcon(_ name: String) -> NSImage? {
        name.hasPrefix("Arc") ? NSImage(named: "BrowserArc") : nil
    }

    static func source(arc sidebar: ArcImporter.Sidebar, id: String, name: String, icon: NSImage?) -> Source {
        let inUse = sidebar.profilesInUse
        let names = sidebar.names ?? {
            let arc = ChromiumImporter.browsers.first { $0.name == "Arc" }
            return arc.map { Dictionary(ChromiumImporter.profileNames(of: $0).map { ($0.folder, $0.name) }, uniquingKeysWith: { a, _ in a }) } ?? [:]
        }()
        func profile(_ id: UUID) -> String? { sidebar.profile(of: id, inUse: inUse).map { ArcImporter.profileName($0, names: names) } }
        var source = Source(id: id, name: name, icon: icon ?? fallbackIcon(name), arc: sidebar)
        source.spaces = sidebar.spaces.map { space in
            Space(name: space.name, color: space.color, profile: profile(space.id), pages: pages(of: space))
        }
        // Each page once: an export lists a profile's Favorites under every one of its spaces.
        source.favorites = sidebar.favoriteGroups.map { group in
            var seen = Set<String>()
            return Source.Favorites(profile: group.profile.map { ArcImporter.profileName($0, names: names) },
                                    pages: group.favorites.filter { seen.insert(address($0.url)).inserted }.map { Page(url: $0.url, title: $0.title) })
        }
        return source
    }

    /// A browser's bookmarks as a source: one space per browser profile, named as an import names it ("Work", or
    /// "From Chrome" for a browser of one profile), its bookmarks pinned in their folders. `profiles`: browser profile
    /// folders that go to a profile of their own here, by its name (Dia's).
    static func source(bookmarks: [ImportBatch.Bookmark], id: String, name: String, icon: NSImage?,
                       existing: [SpaceInfo], on target: UUID, profiles: [String: String] = [:],
                       profileOf: (UUID) -> UUID) -> Source {
        var source = Source(id: id, name: name, icon: icon ?? fallbackIcon(name))
        let plan = ImportCoordinator.plan(bookmarks, source: name, in: existing, on: target, profileOf: profileOf)
        var all: [ImportBatch.BrowserProfile?: [ImportBatch.Bookmark]] = [:]
        for bookmark in bookmarks { all[bookmark.from, default: []].append(bookmark) }
        for part in plan {
            let pages = (all[part.from] ?? []).map { Page(url: $0.url, title: TabManager.bookmarkTitle($0.title, url: $0.url), folder: $0.folders) }
            guard !pages.isEmpty else { continue }
            source.spaces.append(Space(name: part.space?.name ?? part.name, color: part.space?.color ?? .sky,
                                       profile: part.from.flatMap { profiles[$0.folder] }, importedFrom: part.from?.key, pages: pages))
        }
        return source
    }

    /// Gives every space a color of its own, in order, as an import does: Arc's keep theirs, the rest take the next
    /// one not used yet.
    static func colored(_ sources: [Source], used: [SpaceColor]) -> [Source] {
        var taken = used + sources.filter { $0.arc != nil }.flatMap { $0.spaces.map(\.color) }
        return sources.map { source in
            guard source.arc == nil else { return source }
            var source = source
            for i in source.spaces.indices {
                let color = SpaceColor.next(unused: taken)
                source.spaces[i].color = color
                taken.append(color)
            }
            return source
        }
    }

    // MARK: Writing

    /// Writes the result: each profile it names found by name or made; each space added to the one of that name on its
    /// profile, or made; Favorites added to their profile's; Arc's open tabs in the spaces they belong to. `into`
    /// is the profile for everything that names none. Returns how many pages and spaces came over.
    @discardableResult
    static func apply(_ result: Result, sources: [Source], state: State, into profile: UUID) -> (pages: Int, spaces: Int, profiles: [String: UUID]) {
        let library = Library.shared
        var targets: [String: UUID] = [:]
        func target(_ name: String?) -> UUID {
            guard let name else { return profile }
            if let id = targets[name] { return id }
            let id = ArcImporter.profile(named: name, in: library.profiles)?.id
                ?? library.addProfile(name: name, color: SpaceColor.next(unused: library.profiles.map { library.color(of: $0) })).id
            targets[name] = id
            return id
        }
        let pristine = ImportCoordinator.pristineStarter()
        var pages = 0, made = 0
        for group in result.favorites where !group.pages.isEmpty {
            let favorites = group.pages.map { Bookmark(url: $0.url, title: $0.title) }
            pages += library.appendFavorites(favorites, in: target(group.profile))
            for favorite in favorites { FaviconStore.shared.prefetch(for: favorite.url) }
        }
        for space in result.spaces where !space.pages.isEmpty {
            let profileID = target(space.id.profile)
            let here: SpaceInfo
            if let existing = library.spaces(in: profileID).first(where: { $0.name == space.id.name }) {
                here = existing
            } else {
                here = library.addSpace(name: space.id.name, color: space.color, profile: profileID)
                if let key = space.importedFrom { library.setImportedFrom(key, forSpace: here.id) }
                made += 1
            }
            let known = Set(here.bookmarks.map { address($0.url) })
            let new = space.pages.filter { !known.contains(address($0.url)) }
            let added = library.appendBookmarks(new.map { ($0.url, $0.title) }, to: here.id, folders: new.map(\.folder))
            pages += added.count
            for bookmark in added.prefix(40) { FaviconStore.shared.prefetch(for: bookmark.url) }
        }
        if made > 0 { for space in pristine where library.spaces.count > 1 { library.removeSpace(space.id) } }
        // Arc's open tabs, into the spaces made from Arc's of their name.
        for source in sources where state.uses(source.id) {
            guard let sidebar = source.arc else { continue }
            let kept = Set(result.spaces.map(\.id.name))
            var open = sidebar
            open.openTabs = open.openTabs.filter { id, _ in open.spaces.first { $0.id == id }.map { kept.contains($0.name) } ?? false }
            ArcImporter.importSidebar(open, into: profile, parts: [.openTabs], from: "Arc (merged)")
        }
        return (pages, made, targets)
    }
}
