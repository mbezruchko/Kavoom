import AppKit

/// The welcome's step after importing from several browsers: on the left, the sidebar you'll have (all of them
/// merged, to start with), on the right, each browser's own. Spaces switch by their dots or a two-finger swipe, as in
/// the sidebar; folders open and shut; a page clicked in a browser's column comes out of your sidebar or goes back
/// in; a page dragged anywhere goes there (Favorites, a folder, or another space by its dot). Import writes it
/// (`ImportMerge.apply`). The window grows for it (`OnboardingView`), so each column is a sidebar's height.
final class MergePicker: StepContent {
    private let sources: [ImportMerge.Source]
    private(set) var state = ImportMerge.State()
    private(set) var result = ImportMerge.Result()
    /// Written once Import is pressed: how many pages came over.
    var onApplied: ((Int) -> Void)?

    private let resultColumn = MergeColumn(isResult: true)
    private var columns: [MergeColumn] = []
    private let strip = NSScrollView()
    private let stripContent = FlippedView()
    private let mergeAgain = TextButton(title: String(localized: "Merge All Again", comment: "Button under your sidebar in the welcome window’s merge step: undoes every change, back to all browsers merged."),
                                        font: Tokens.Font.small(.medium))
    /// Folders open, per column and space, by their path.
    private var open: Set<String> = []
    private var iconToken: Any?

    init(sources: [ImportMerge.Source]) {
        self.sources = sources
        super.init(frame: .zero)
        strip.drawsBackground = false
        strip.hasHorizontalScroller = true
        strip.hasVerticalScroller = false
        strip.autohidesScrollers = true
        strip.horizontalScrollElasticity = .allowed
        strip.verticalScrollElasticity = .none
        strip.useSlimScroller()
        strip.contentView = FlippedClipView()
        strip.contentView.drawsBackground = false
        strip.documentView = stripContent
        mergeAgain.textColor = Brand.mint.withAlphaComponent(0.8)
        mergeAgain.onClick = { [weak self] _ in
            guard let self else { return }
            self.state = ImportMerge.State()
            self.refresh()
        }
        resultColumn.footer = mergeAgain
        resultColumn.space = { [weak self] index in self?.resultSpace(index) ?? MergeColumn.Space() }
        // Only yours goes between spaces; each browser's shows its own of the space yours shows.
        resultColumn.onCurrent = { [weak self] _ in self?.showSources() }
        [resultColumn, strip].forEach { addSubview($0) }
        for (i, source) in sources.enumerated() {
            let column = MergeColumn(isResult: false)
            column.browserColor = MergeColumn.browserColor(i)
            column.browserIcon = source.icon
            column.space = { [weak self] _ in self?.sourceSpaceForYours(i) ?? MergeColumn.Space() }
            let toggle = MergeToggle(String(localized: "In Kavoom", comment: "Toggle over a browser’s column in the welcome window’s merge step: whether its pages are in your sidebar."))
            toggle.onChange = { [weak self] on in
                self?.state.setSource(source.id, on: on)
                self?.refresh()
            }
            column.accessory = toggle
            let only = TextButton(title: "", font: Tokens.Font.small(.medium))
            only.textColor = Brand.mint.withAlphaComponent(0.8)
            only.onClick = { [weak self] _ in
                self?.state.useOnly(source.id)
                self?.refresh()
            }
            column.footer = only
            stripContent.addSubview(column)
            columns.append(column)
        }
        for column in [resultColumn] + columns {
            column.onDrag = { [weak self] keys, view, event in self?.drag(.pages(keys), from: view, event: event) }
            column.onDragFolder = { [weak self] path, keys, view, event in self?.drag(.folder(path, keys), from: view, event: event) }
            column.onDragSpace = { [weak self] space, view, event in self?.drag(.space(space), from: view, event: event) }
        }
        iconToken = FaviconStore.shared.updated.observe { [weak self] _ in self?.refreshIcons() }
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var primaryTitle: String { String(localized: "Import", comment: "Main button in the Import window.") }
    override var primaryEnabled: Bool { result.pageCount > 0 }
    override var drawsCard: Bool { false }
    /// As wide as the window lets it be.
    override var cardWidth: CGFloat? { 4000 }
    override func preferredHeight(for width: CGFloat) -> CGFloat { 4000 }

    override func commit(_ done: @escaping () -> Void) {
        let written = ImportMerge.apply(result, sources: sources, state: state, into: Profiles.shared.default.id)
        onApplied?(written.pages)
        done()
    }

    // MARK: Showing

    private func refresh() {
        result = ImportMerge.merge(sources, state)
        var header = MergeColumn.Header()
        header.title = String(localized: "Your Kavoom", comment: "Over your sidebar in the welcome window’s merge step: what the import will make.")
        header.detail = [String(localized: "\(result.spaces.count) spaces", comment: "Item in the list of what came over, in the Import window."),
                         String(localized: "\(result.pageCount) bookmarks", comment: "Item in a list of what a browser holds or what came over, in the Import window.")]
            .joined(separator: " · ")
        header.names = result.spaces.map(\.id.name)
        resultColumn.reload(header)
        for (i, column) in columns.enumerated() {
            let source = sources[i]
            var header = MergeColumn.Header()
            header.title = source.name
            var kept = 0, all = 0
            for (s, space) in source.spaces.enumerated() {
                for p in space.pages.indices { all += 1; if state.keeps(.pinned(source.id, space: s, p)) { kept += 1 } }
            }
            for group in source.favorites {
                for p in group.pages.indices { all += 1; if state.keeps(.favorite(source.id, profile: group.profile, p)) { kept += 1 } }
            }
            header.detail = String(localized: "\(kept) of \(all)", comment: "Find bar count: the match you're on, and how many there are, like 3 of 12.")
            // No dots, no swipe: it follows yours.
            header.names = []
            header.isOn = state.uses(source.id)
            header.footer = state.only == source.id
                ? String(localized: "Merge the Others Back", comment: "Button under a browser’s column in the welcome window’s merge step, while only that browser is used: brings the other browsers back in.")
                : String(localized: "Use Only \(source.name)", comment: "Button under a browser’s column in the welcome window’s merge step: your sidebar from this browser alone. The placeholder is the browser’s name.")
            sourceHeaders[i] = header
            column.reload(header)
        }
        mergeAgain.isHidden = state.isPlain
        onChange?()
    }

    /// Each browser's column, as it was last told, for showing another space without working the rest out again.
    private var sourceHeaders: [Int: MergeColumn.Header] = [:]

    #if DEBUG
    func debugGo(_ index: Int) { resultColumn.go(to: index) }
    #endif

    /// The browsers' columns again, for the space yours shows now.
    private func showSources() {
        for (i, column) in columns.enumerated() { column.reload(sourceHeaders[i] ?? MergeColumn.Header()) }
    }

    /// What browser `i` shows beside your space: its own space that goes into it, or a word that it has none.
    private func sourceSpaceForYours(_ i: Int) -> MergeColumn.Space {
        let index = resultColumn.current
        guard result.spaces.indices.contains(index) else { return MergeColumn.Space() }
        let space = result.spaces[index]
        if let part = space.parts.first(where: { $0.source == sources[i].id }) { return sourceSpace(i, part.space) }
        var empty = MergeColumn.Space()
        empty.color = NSColor.black.withAlphaComponent(0.16)
        empty.name = space.id.name
        empty.empty = String(localized: "Nothing from \(sources[i].name) in \(space.id.name).", comment: "In a browser’s column in the welcome window’s merge step, when none of its spaces goes into the space picked. The placeholders are the browser’s and the space’s names.")
        return empty
    }

    private func refreshIcons() {
        ([resultColumn] + columns).forEach { $0.refreshIcons() }
    }

    /// Where a page came from, as its marks show it: the browser's icon, its color while there's none.
    private func color(of source: String) -> MergeOrigin {
        let index = sources.firstIndex { $0.id == source } ?? 0
        return MergeOrigin(color: MergeColumn.browserColor(index), icon: sources.indices.contains(index) ? sources[index].icon : nil)
    }

    private func folderKey(_ column: String, _ space: String, _ path: [String]) -> String {
        ([column, space] + path).joined(separator: "\u{1F}")
    }

    private func flip(_ key: String) {
        if open.contains(key) { open.remove(key) } else { open.insert(key) }
        refresh()
    }

    /// The result's space at `index`: its name, the browsers it came from, its profile's Favorites and its pages.
    private func resultSpace(_ index: Int) -> MergeColumn.Space {
        let space = result.spaces.indices.contains(index) ? result.spaces[index] : nil
        var model = MergeColumn.Space()
        model.color = (space?.color ?? .sage).background
        model.name = space?.id.name ?? String(localized: "Favorites", comment: "Name shown in the welcome window’s merge step when only Favorites are left, no space.")
        model.chips = (space?.sources ?? []).map { id in (sources.first { $0.id == id }?.name ?? id, color(of: id)) }
        let profile = space?.id.profile ?? result.favorites.first?.profile
        model.tiles = result.favorites(of: profile).map { page in
            MergeColumn.Tile(url: page.url, title: page.title, mark: nil, colors: page.sources.map(color(of:)), keys: page.keys,
                             remove: { [weak self] in self?.state.takeOut(page.keys); self?.refresh() })
        }
        if let space {
            let id = space.id.name + "\u{1F}" + (space.id.profile ?? "")
            model.rows = ImportMerge.rows(space.pages.map(\.folder)) { self.open.contains(self.folderKey("result", id, $0)) }.map { row in
                switch row {
                case .folder(let path, let depth, let isOpen, let count):
                    let key = folderKey("result", id, path)
                    var row = MergeColumn.Row(kind: .folder(path: path, open: isOpen, count: count), depth: depth,
                                              click: { [weak self] in self?.flip(key) })
                    // The browsers of the pages in it, folders inside it too, in the browsers' order.
                    let inside = space.pages.filter { $0.folder.starts(with: path) }
                    row.keys = inside.flatMap(\.keys)
                    let from = Set(inside.flatMap(\.sources))
                    row.origins = sources.map(\.id).filter(from.contains).map(color(of:))
                    return row
                case .page(let i, let depth):
                    let page = space.pages[i]
                    return MergeColumn.Row(kind: .page(url: page.url, title: page.title, mark: nil, colors: page.sources.map(color(of:))),
                                           depth: depth, keys: page.keys,
                                           remove: { [weak self] in self?.state.takeOut(page.keys); self?.refresh() })
                }
            }
        }
        model.empty = space == nil || space?.pages.isEmpty == true && model.tiles.isEmpty
            ? String(localized: "Nothing here yet. Drag pages in from the browsers on the right.", comment: "In your sidebar in the welcome window’s merge step, when a space has nothing in it.") : nil
        return model
    }

    /// A browser's space at `index`, each page marked by whether it's in your sidebar.
    private func sourceSpace(_ i: Int, _ index: Int) -> MergeColumn.Space {
        let source = sources[i]
        let space = source.spaces.indices.contains(index) ? source.spaces[index] : nil
        var model = MergeColumn.Space()
        model.color = (space?.color ?? .sage).background
        model.name = space?.name ?? String(localized: "Favorites", comment: "Name shown in the welcome window’s merge step when only Favorites are left, no space.")
        let profile = space?.profile ?? source.favorites.first?.profile
        model.tiles = source.favorites(of: profile).enumerated().map { p, page in
            let key = ImportMerge.Key.favorite(source.id, profile: profile, p)
            return MergeColumn.Tile(url: page.url, title: page.title, mark: state.keeps(key), colors: [], keys: [key],
                                    click: { [weak self] in self?.state.toggle(key); self?.refresh() })
        }
        if let space {
            let ref = ImportMerge.SpaceRef(source: source.id, space: index)
            let target = ImportMerge.target(of: ref, in: sources, state)
            model.ref = ref
            model.isLinked = target != ImportMerge.SpaceID(profile: space.profile, name: space.name)
            model.linkMenu = { [weak self] in self?.linkMenu(for: ref, own: ImportMerge.SpaceID(profile: space.profile, name: space.name)) ?? NSMenu() }
            if !space.pages.isEmpty {
                let included = space.pages.indices.contains { state.keeps(.pinned(source.id, space: index, $0)) }
                model.included = included
                model.toggle = { [weak self] in
                    self?.state.setSpace(source.id, space: index, pages: space.pages.count, on: !included)
                    self?.refresh()
                }
            }
            model.rows = ImportMerge.rows(space.pages.map(\.folder)) { self.open.contains(self.folderKey(source.id, String(index), $0)) }.map { row in
                switch row {
                case .folder(let path, let depth, let isOpen, let count):
                    let key = folderKey(source.id, String(index), path)
                    // Its pages, those in folders inside it too: all in, all out, or some.
                    let keys = space.pages.indices.filter { space.pages[$0].folder.starts(with: path) }.map { ImportMerge.Key.pinned(source.id, space: index, $0) }
                    let kept = keys.filter { state.keeps($0) }.count
                    let mark: Bool? = kept == keys.count ? true : kept == 0 ? false : nil
                    var row = MergeColumn.Row(kind: .folder(path: path, open: isOpen, count: count), depth: depth,
                                              click: { [weak self] in self?.flip(key) })
                    row.folderMark = .some(mark)
                    row.folderToggle = { [weak self] in
                        self?.state.setPages(keys, on: mark != true)
                        self?.refresh()
                    }
                    return row
                case .page(let p, let depth):
                    let page = space.pages[p]
                    let key = ImportMerge.Key.pinned(source.id, space: index, p)
                    return MergeColumn.Row(kind: .page(url: page.url, title: page.title, mark: state.keeps(key), colors: []),
                                           depth: depth, keys: [key], click: { [weak self] in self?.state.toggle(key); self?.refresh() })
                }
            }
        }
        return model
    }

    /// The chain's menu for a browser's space: apart, under its own name, or into one of your spaces.
    private func linkMenu(for ref: ImportMerge.SpaceRef, own: ImportMerge.SpaceID) -> NSMenu {
        let menu = NSMenu()
        let current = ImportMerge.target(of: ref, in: sources, state)
        let apart = SidebarMenus.Item(String(localized: "Keep as Its Own Space", comment: "Menu item of the chain button beside a browser’s space in the welcome window’s merge step: the space stays a space of its own.")) { [weak self] in
            guard let self else { return }
            ImportMerge.link(ref, to: own, in: self.sources, &self.state)
            self.refresh()
        }
        apart.state = current == own ? .on : .off
        menu.addItem(apart)
        let others = result.spaces.map(\.id).filter { $0 != own }
        if !others.isEmpty {
            menu.addItem(.separator())
            menu.addItem(.sectionHeader(title: String(localized: "Merge Into", comment: "Heading in the menu of the chain button beside a browser’s space in the welcome window’s merge step, over the names of your spaces it can go into.")))
            for id in others {
                let item = SidebarMenus.Item(id.name) { [weak self] in
                    guard let self else { return }
                    ImportMerge.link(ref, to: id, in: self.sources, &self.state)
                    self.refresh()
                }
                item.state = current == id ? .on : .off
                menu.addItem(item)
            }
        }
        return menu
    }

    // MARK: Dragging

    /// What's being dragged: pages, or a whole space.
    private enum Dragged {
        case pages([ImportMerge.Key])
        /// A folder of your sidebar, by its path, with every page in it.
        case folder([String], [ImportMerge.Key])
        case space(MergeColumn.DraggedSpace)
    }

    /// Drags pages over your sidebar until let go: dropped on Favorites, a folder, the list or a space's dot, they go
    /// there. Held over another space's dot a moment, that space opens, so a page can go into one of its folders.
    private func drag(_ dragged: Dragged, from view: NSView, event: NSEvent) {
        guard let window else { return }
        if case .pages(let keys) = dragged, keys.isEmpty { return }
        let ghost = NSImageView()
        if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: rep)
            let image = NSImage(size: view.bounds.size)
            image.addRepresentation(rep)
            ghost.image = image
        }
        ghost.wantsLayer = true
        ghost.alphaValue = 0.92
        ghost.shadow = { let s = NSShadow(); s.shadowColor = NSColor.black.withAlphaComponent(0.3); s.shadowBlurRadius = 12; s.shadowOffset = NSSize(width: 0, height: -4); return s }()
        let start = convert(event.locationInWindow, from: nil)
        let origin = convert(view.bounds, from: view).origin
        ghost.frame = NSRect(origin: origin, size: view.bounds.size)
        addSubview(ghost)
        resultColumn.isDropping = true
        var target: MergeColumn.Target?
        var hoverSince: (index: Int, at: Date)?
        window.trackEvents(matching: [.leftMouseDragged, .leftMouseUp], timeout: .infinity, mode: .eventTracking) { [weak self] e, stop in
            guard let self, let e else { stop.pointee = true; return }
            let point = self.convert(e.locationInWindow, from: nil)
            ghost.frame.origin = NSPoint(x: origin.x + point.x - start.x, y: origin.y + point.y - start.y)
            target = self.resultColumn.target(at: self.resultColumn.convert(point, from: self))
            // A space goes into a space: anywhere on your sidebar is the one shown; its own dot is nowhere.
            if case .space(let space) = dragged {
                if case .dot? = target {} else if target != nil { target = .list }
                if case .result(let from) = space, case .dot(let to)? = target, from == to { target = nil }
            }
            // A folder goes among pages and folders, not into Favorites, nor into itself.
            if case .folder(let path, _) = dragged {
                if target == .favorites { target = nil }
                if case .folder(let into)? = target, into.starts(with: path) { target = nil }
            }
            self.resultColumn.highlight(target)
            if case .pages = dragged, case .dot(let index)? = target, index != self.resultColumn.current {
                if let since = hoverSince, since.index == index {
                    if Date().timeIntervalSince(since.at) > Tokens.Motion.holdDelay * 2 {
                        self.resultColumn.go(to: index)
                        hoverSince = nil
                    }
                } else { hoverSince = (index, Date()) }
            } else { hoverSince = nil }
            if e.type == .leftMouseUp { stop.pointee = true }
        }
        ghost.removeFromSuperview()
        resultColumn.highlight(nil)
        resultColumn.isDropping = false
        guard let target else { refresh(); return }
        switch dragged {
        case .pages(let keys):
            if case .before(let row) = target { arrange(keys, from: nil, before: row); break }
            guard let place = place(for: target) else { break }
            state.put(keys, at: place)
        case .folder(let path, let keys):
            switch target {
            case .before(let row): arrange(keys, from: path, before: row)
            case .folder(let into): move(keys, from: path, to: into, in: resultColumn.current)
            case .list: move(keys, from: path, to: [], in: resultColumn.current)
            case .dot(let i): move(keys, from: path, to: [], in: i)
            case .favorites: break
            }
        case .space(let space):
            let index: Int
            switch target {
            case .dot(let i): index = i
            default: index = resultColumn.current
            }
            guard result.spaces.indices.contains(index) else { break }
            let into = result.spaces[index].id
            switch space {
            case .source(let ref): ImportMerge.link(ref, to: into, in: sources, &state)
            case .result(let from):
                if result.spaces.indices.contains(from) { ImportMerge.join(result.spaces[from].id, into: into, in: sources, &state) }
            }
        }
        refresh()
    }

    private func place(for target: MergeColumn.Target) -> ImportMerge.Place? {
        let index = resultColumn.current
        let space = result.spaces.indices.contains(index) ? result.spaces[index] : nil
        switch target {
        case .favorites: return .favorite(profile: space?.id.profile ?? result.favorites.first?.profile)
        case .list: return space.map { .pinned($0.id, folder: []) }
        case .folder(let path): return space.map { .pinned($0.id, folder: path) }
        case .dot(let i): return result.spaces.indices.contains(i) ? .pinned(result.spaces[i].id, folder: []) : nil
        case .before: return space.map { .pinned($0.id, folder: []) }
        }
    }

    /// The folder a page in your space is in now, by one of its keys.
    private func folder(of key: ImportMerge.Key, in space: ImportMerge.ResultSpace) -> [String]? {
        space.pages.first { $0.keys.contains(key) }?.folder
    }

    /// A folder's pages into another folder (`to`, [] for none) of the space at `index`, the folder kept around them.
    private func move(_ keys: [ImportMerge.Key], from path: [String], to: [String], in index: Int) {
        let current = resultColumn.current
        guard result.spaces.indices.contains(index), result.spaces.indices.contains(current), let name = path.last else { return }
        let here = result.spaces[current]
        for key in keys {
            let inner = (folder(of: key, in: here) ?? path).dropFirst(path.count)
            state.put([key], at: .pinned(result.spaces[index].id, folder: to + [name] + inner))
        }
    }

    /// Pages (or a folder's, `from` its path) put in your space's list before its row at `row`: into that row's
    /// folder, and your order from then on with them there.
    private func arrange(_ keys: [ImportMerge.Key], from path: [String]?, before row: Int) {
        let index = resultColumn.current
        guard result.spaces.indices.contains(index) else { return }
        let space = result.spaces[index]
        let id = space.id.name + "\u{1F}" + (space.id.profile ?? "")
        let rows = ImportMerge.rows(space.pages.map(\.folder)) { self.open.contains(self.folderKey("result", id, $0)) }
        // What the row is: a page, before which they go, in its folder; or a folder, before its first page, beside it.
        var before: Int? = nil
        var folder: [String] = []
        if rows.indices.contains(row) {
            switch rows[row] {
            case .page(let p, _):
                before = p
                folder = space.pages[p].folder
            case .folder(let p, _, _, _):
                before = space.pages.firstIndex { $0.folder.starts(with: p) }
                folder = Array(p.dropLast())
            }
        }
        if let path, folder.starts(with: path) { return }
        for key in keys {
            var to = folder
            if let path, let name = path.last { to += [name] + (self.folder(of: key, in: space) ?? path).dropFirst(path.count) }
            state.put([key], at: .pinned(space.id, folder: to))
        }
        // The order: as it is, the pages moved taken out and put back before the first one that wasn't moved.
        let moved = Set(keys)
        let pages = ImportMerge.merge(sources, state).spaces.first { $0.id == space.id }?.pages ?? []
        let isMoved = { (page: ImportMerge.ResultPage) in page.keys.contains { moved.contains($0) } }
        let anchor = before.flatMap { b in space.pages[b...].first { !isMoved($0) } }.map { ImportMerge.address($0.url) }
        var order = pages.filter { !isMoved($0) }.map { ImportMerge.address($0.url) }
        let at = anchor.flatMap { order.firstIndex(of: $0) } ?? order.count
        order.insert(contentsOf: pages.filter(isMoved).map { ImportMerge.address($0.url) }, at: at)
        state.arranged[space.id] = order
    }

    // MARK: Layout

    /// A sidebar's width, as in the window: wide enough for page names, narrow enough for several side by side.
    static let columnWidth: CGFloat = 270
    static let gap: CGFloat = 28
    static let spacing: CGFloat = 16

    /// How wide the columns are all together: yours, then each browser's, a sidebar's width each.
    static func width(sources count: Int) -> CGFloat {
        let n = CGFloat(count)
        return columnWidth + gap + n * columnWidth + max(0, n - 1) * spacing
    }

    override func layout() {
        super.layout()
        // Each a sidebar's width, the lot in the middle; past what fits, the browsers' strip scrolls sideways.
        let total = Self.width(sources: columns.count)
        let left = max(0, floor((bounds.width - total) / 2))
        resultColumn.frame = NSRect(x: left, y: 0, width: Self.columnWidth, height: bounds.height)
        let stripX = resultColumn.frame.maxX + Self.gap
        strip.frame = NSRect(x: stripX, y: 0, width: bounds.width - stripX, height: bounds.height)
        var x: CGFloat = 0
        for column in columns {
            column.frame = NSRect(x: x, y: 0, width: Self.columnWidth, height: bounds.height)
            x += Self.columnWidth + Self.spacing
        }
        stripContent.frame = NSRect(x: 0, y: 0, width: max(strip.frame.width, x - Self.spacing), height: bounds.height)
    }
}

/// One sidebar in the merge step: a header over it, the card in the space's color with that space's page (`SpacePage`)
/// and the space dots, a button under it. A dot, or a two-finger swipe as in the sidebar (`SpaceSwipe`), goes to
/// another space: the next one's page comes in beside, following the fingers one to one, held back past the first
/// and last; letting go lands on the nearer one, or the next after a flick, at the fingers' speed.
final class MergeColumn: NSView {
    struct Tile {
        var url: URL
        var title: String
        /// In a browser's column: whether it's in your sidebar. Nil in yours.
        var mark: Bool?
        var colors: [MergeOrigin]
        var keys: [ImportMerge.Key]
        var click: (() -> Void)? = nil
        var remove: (() -> Void)? = nil
    }

    struct Row {
        enum Kind {
            case page(url: URL, title: String, mark: Bool?, colors: [MergeOrigin])
            case folder(path: [String], open: Bool, count: Int)
        }
        var kind: Kind
        var depth: Int
        var keys: [ImportMerge.Key] = []
        var click: (() -> Void)? = nil
        var remove: (() -> Void)? = nil
        /// A folder in a browser's column: how much of it is in your sidebar (true all, false none, nil some), and
        /// what brings all of it in or takes all of it out.
        var folderMark: Bool?? = nil
        var folderToggle: (() -> Void)? = nil
        /// A folder in your sidebar: the browsers its pages came from.
        var origins: [MergeOrigin] = []
    }

    /// One space as its page shows it.
    struct Space {
        var color: NSColor = SpaceColor.sage.background
        var name = ""
        var chips: [(String, MergeOrigin)] = []
        var tiles: [Tile] = []
        var rows: [Row] = []
        var empty: String? = nil
        /// In a browser's column: whether any of the space's pinned pages is in your sidebar, and what turns all of
        /// them in or out. Nil in yours.
        var included: Bool? = nil
        var toggle: (() -> Void)? = nil
        /// In a browser's column: the space, to drag onto one of yours, and the menu that puts it into one.
        var ref: ImportMerge.SpaceRef? = nil
        var linkMenu: (() -> NSMenu)? = nil
        /// It goes into a space of yours of another name.
        var isLinked = false
    }

    /// A whole space being dragged: a browser's, or one of yours by its dot.
    enum DraggedSpace {
        case source(ImportMerge.SpaceRef)
        case result(Int)
    }

    /// What's around the pages: the column's name and count, its spaces' names (one dot each), and the button under it.
    struct Header {
        var title = ""
        var detail = ""
        var names: [String] = []
        var isOn = true
        var footer: String? = nil
    }

    /// Where a page dragged over your sidebar would go.
    enum Target: Equatable {
        case favorites, list, folder([String]), dot(Int)
        /// Between rows of your sidebar's list: before the row at this index (past the last: after it).
        case before(Int)
    }

    /// The colors the browsers are told apart by, in their order: on your sidebar's pages and over each column.
    static func browserColor(_ index: Int) -> NSColor {
        let colors: [UInt32] = [0xD9604C, 0xD9A21B, 0x2F7DE1, 0x8E6BD8, 0x3FA46A, 0xC2569B]
        return Tokens.Color.hex(colors[index % colors.count])
    }

    let isResult: Bool
    var browserColor: NSColor? { didSet { marker.color = browserColor; marker.isHidden = browserColor == nil || browserIcon != nil } }
    var browserIcon: NSImage? {
        didSet {
            iconMarker.image = browserIcon
            iconMarker.isHidden = browserIcon == nil
            marker.isHidden = browserColor == nil || browserIcon != nil
        }
    }
    private let iconMarker = NSImageView()
    /// The space at an index, as its page shows it.
    var space: ((Int) -> Space)?
    var onDrag: (([ImportMerge.Key], NSView, NSEvent) -> Void)?
    /// A folder of your sidebar picked up: its path and every page in it.
    var onDragFolder: (([String], [ImportMerge.Key], NSView, NSEvent) -> Void)?
    var onDragSpace: ((DraggedSpace, NSView, NSEvent) -> Void)?
    /// Another space came to be shown (a dot, a swipe, `go`).
    var onCurrent: ((Int) -> Void)?
    var accessory: MergeToggle? { didSet { oldValue?.removeFromSuperview(); accessory.map { addSubview($0) } } }
    var footer: TextButton? { didSet { oldValue?.removeFromSuperview(); footer.map { addSubview($0) } } }
    var isDropping = false { didSet { center.isDropping = isDropping } }
    /// The space shown.
    private(set) var current = 0

    private let marker = ColorView(color: nil)
    private let titleLabel = Label("", font: Tokens.Font.body(.semibold), color: Brand.mint)
    private let detailLabel = Label("", font: Tokens.Font.small(), color: Brand.mint.withAlphaComponent(0.7))
    private let card = ColorView(color: SpaceColor.sage.background)
    private var center: SpacePage
    /// The neighbor shown beside mid-swipe, and which space it is.
    private var beside: (page: SpacePage, index: Int)?
    private let dotsArea = FlippedView()
    private var dots: [MergeDot] = []
    private var header = Header()

    init(isResult: Bool) {
        self.isResult = isResult
        center = SpacePage(isResult: isResult)
        super.init(frame: .zero)
        wantsLayer = true
        marker.wantsLayer = true
        marker.layer?.cornerRadius = 4.5
        marker.isHidden = true
        card.wantsLayer = true
        card.layer?.cornerRadius = Tokens.Radius.tile
        card.layer?.cornerCurve = .continuous
        card.layer?.masksToBounds = true
        iconMarker.isHidden = true
        iconMarker.imageScaling = .scaleProportionallyUpOrDown
        [marker, iconMarker, titleLabel, detailLabel, card].forEach { addSubview($0) }
        [center, dotsArea].forEach { card.addSubview($0) }
        hook(center)
    }

    required init?(coder: NSCoder) { fatalError() }
    nonisolated override var isFlipped: Bool { true }

    private func hook(_ page: SpacePage) {
        page.column = self
        page.onDrag = { [weak self] keys, view, event in self?.onDrag?(keys, view, event) }
        page.onDragFolder = { [weak self] path, keys, view, event in self?.onDragFolder?(path, keys, view, event) }
        page.onDragSpace = { [weak self] ref, view, event in self?.onDragSpace?(.source(ref), view, event) }
    }

    // MARK: Showing

    /// The header as given, and the space shown drawn again (it stays on the same space, or the last there is).
    func reload(_ header: Header) {
        self.header = header
        titleLabel.stringValue = header.title
        detailLabel.stringValue = header.detail
        accessory?.isOn = header.isOn
        if let text = header.footer { footer?.title = text }
        alphaValue = header.isOn ? 1 : 0.6
        current = min(current, max(0, header.names.count - 1))
        dots.forEach { $0.removeFromSuperview() }
        dots = header.names.enumerated().map { i, name in
            let dot = MergeDot(name: name, current: i == current)
            dot.onClick = { [weak self] _ in self?.go(to: i) }
            if isResult {
                // One of your spaces dragged by its dot onto another's: the two made one.
                dot.onDragStart = { [weak self, weak dot] event in
                    guard let self, let dot else { return false }
                    self.onDragSpace?(.result(i), dot, event)
                    return true
                }
            }
            dotsArea.addSubview(dot)
            return dot
        }
        let space = self.space?(current) ?? Space()
        center.apply(space)
        card.color = space.color
        if let beside, swipeState != .tracking {
            beside.page.removeFromSuperview()
            self.beside = nil
        }
        needsLayout = true
    }

    func refreshIcons() {
        center.refreshIcons()
        beside?.page.refreshIcons()
    }

    /// Another space, sliding in from its side as a switch in the sidebar does.
    func go(to index: Int) {
        guard index != current, header.names.indices.contains(index), card.bounds.width > 0 else { return }
        let side: CGFloat = index > current ? 1 : -1
        let page = neighbor(index, side: side)
        land(on: page, index: index, side: side, offset: 0, velocity: 0)
    }

    // MARK: Swiping

    private enum SwipeState { case idle, deciding, tracking, scrolling, finished }
    private var swipeState = SwipeState.idle
    private var undecided = SpaceSwipe.Undecided()
    private var travel: CGFloat = 0
    private var offset: CGFloat = 0
    private var samples: [(time: TimeInterval, dx: CGFloat)] = []
    private var wheelX: CGFloat = 0
    private var wheelY: CGFloat = 0
    private var wheelTurned = false
    private var lastWheel: TimeInterval = 0

    /// What a scroll over the column comes to.
    enum Scroll {
        /// Taken by the swipe.
        case taken
        /// For the list, as it comes.
        case list
        /// For the list, starting from this event: the gesture's start with all the movement held back meanwhile.
        case listFrom(NSEvent)
    }

    override func scrollWheel(with event: NSEvent) {
        if case .taken = scroll(event) { return }
        super.scrollWheel(with: event)
    }

    /// Every scroll over the column, its list's too: sideways moves between spaces, as the sidebar's swipe does
    /// (`SidebarView.handleSwipe`); up and down scrolls the list. Its first few points decide which, for all of it.
    func scroll(_ event: NSEvent) -> Scroll {
        guard header.names.count > 1 else { return .list }
        let now = event.timestamp > 0 ? event.timestamp : ProcessInfo.processInfo.systemUptime
        let momentum = event.momentumPhase != []
        // A mouse: one turn of the wheel sideways moves one space.
        if !event.hasPreciseScrollingDeltas || (event.phase == [] && !momentum) {
            if now - lastWheel > SpaceSwipe.wheelTurnGap { wheelX = 0; wheelY = 0; wheelTurned = false }
            lastWheel = now
            wheelX += event.scrollingDeltaX
            wheelY += event.scrollingDeltaY
            guard abs(wheelX) > abs(wheelY) else { return .list }
            if !wheelTurned, abs(wheelX) > (event.hasPreciseScrollingDeltas ? SpaceSwipe.axisLock : 0) {
                wheelTurned = true
                go(to: current + (wheelX > 0 ? -1 : 1))
            }
            return .taken
        }
        if event.phase == .began || event.phase == .mayBegin {
            if swipeState == .tracking { finish(velocity: 0) }
            swipeState = .deciding
            undecided = SpaceSwipe.Undecided()
        }
        switch swipeState {
        case .idle:
            if momentum { return .list }
            swipeState = .deciding
            undecided = SpaceSwipe.Undecided()
        case .scrolling:
            if event.phase == .ended || event.phase == .cancelled { swipeState = .idle }
            return .list
        case .finished:
            // The rest of a sideways gesture is part of it, momentum included, so the list never drifts after it.
            if event.momentumPhase == .ended || event.momentumPhase == .cancelled { swipeState = .idle }
            return .taken
        case .deciding, .tracking:
            break
        }
        if momentum { return .taken }
        if swipeState == .deciding {
            if event.phase == .ended || event.phase == .cancelled { swipeState = .idle; return .taken }
            undecided.add(event)
            switch undecided.axis {
            case nil:
                return .taken
            case .upDown:
                swipeState = .scrolling
                return undecided.startForList.map(Scroll.listFrom) ?? .list
            case .sideways:
                startTracking()
                travel = undecided.x
                samples = [(now, undecided.x)]
                follow()
                return .taken
            }
        }
        if event.phase == .ended || event.phase == .cancelled {
            samples.append((now, 0))
            finish(velocity: event.phase == .ended ? SpaceSwipe.velocity(samples, at: now) : 0)
            return .taken
        }
        travel += event.scrollingDeltaX
        samples.append((now, event.scrollingDeltaX))
        samples.removeAll { now - $0.time > SpaceSwipe.velocityWindow }
        follow()
        return .taken
    }

    private var width: CGFloat { card.bounds.width }

    /// The fingers are on: whatever was still sliding stops where it is and is picked up from there.
    private func startTracking() {
        swipeState = .tracking
        let shown = (center.layer?.presentation()?.value(forKeyPath: "transform.translation.x") as? CGFloat) ?? 0
        center.layer?.removeAnimation(forKey: "slide")
        beside?.page.layer?.removeAnimation(forKey: "slide")
        offset = center.frame.minX + shown
    }

    /// The page where the fingers have it, its neighbor a width beside it, the dots and the card's color between them.
    private func follow() {
        offset = SpaceSwipe.offset(forTravel: travel, width: width, hasLeft: current > 0, hasRight: current + 1 < header.names.count)
        guard !Tokens.Motion.reduceMotion else { return }
        let side: CGFloat = offset > 0 ? -1 : 1
        let index = current + Int(side)
        Tokens.Motion.withoutAnimation {
            center.frame.origin.x = offset
            if offset != 0, header.names.indices.contains(index) {
                let page = neighbor(index, side: side)
                page.frame.origin.x = offset + side * width
            } else if let beside {
                beside.page.isHidden = true
            }
        }
        let share = width > 0 ? min(abs(offset) / width, 1) : 0
        let incoming = offset == 0 ? nil : index
        for (i, dot) in dots.enumerated() { dot.share = i == current ? 1 - share : i == incoming ? share : nil }
        if let incoming, header.names.indices.contains(incoming), let next = beside?.page.color {
            card.color = center.color.blended(withFraction: share, of: next) ?? center.color
        } else {
            card.color = center.color
        }
        needsLayout = true
    }

    /// The page for space `index`, a width to the `side`, made or brought up to date.
    private func neighbor(_ index: Int, side: CGFloat) -> SpacePage {
        let page: SpacePage
        if let beside, beside.index == index {
            page = beside.page
        } else {
            page = beside?.page ?? {
                let made = SpacePage(isResult: isResult)
                hook(made)
                card.addSubview(made, positioned: .below, relativeTo: dotsArea)
                return made
            }()
            page.apply(space?(index) ?? Space())
            beside = (page, index)
        }
        page.isHidden = false
        page.frame = NSRect(x: side * width, y: 0, width: width, height: center.frame.height)
        page.layoutSubtreeIfNeeded()
        return page
    }

    /// Letting go: lands on the next space or springs home, carrying on at the fingers' speed either way.
    private func finish(velocity: CGFloat) {
        guard swipeState == .tracking else { return }
        swipeState = .finished
        let direction = SpaceSwipe.landing(offset: offset, velocity: velocity, width: width)
        let index = current + direction
        if direction != 0, header.names.indices.contains(index), let beside, beside.index == index {
            land(on: beside.page, index: index, side: CGFloat(direction), offset: offset, velocity: velocity)
            return
        }
        // Home again.
        let from = offset
        offset = 0
        Tokens.Motion.withoutAnimation { center.frame.origin.x = 0 }
        dots.forEach { $0.share = nil }
        card.color = center.color
        guard from != 0 else { beside?.page.isHidden = true; return }
        let (curve, carried) = Tokens.Motion.landing(fromOffsetX: from, velocity: velocity, width: width)
        let duration = Tokens.Motion.slide(center, fromOffsetX: from, curve: curve, velocity: carried)
        if let page = beside?.page, !page.isHidden {
            let home = page.frame.minX - from
            Tokens.Motion.withoutAnimation { page.frame.origin.x = home }
            Tokens.Motion.slide(page, fromOffsetX: from, curve: curve, velocity: carried)
            DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self, weak page] in
                guard let self, self.swipeState != .tracking else { return }
                page?.isHidden = true
            }
        }
    }

    /// The page coming in takes the middle, the one going out a width aside, both sliding the rest of the way.
    private func land(on page: SpacePage, index: Int, side: CGFloat, offset from: CGFloat, velocity: CGFloat) {
        let old = center
        let distance = from + side * width
        Tokens.Motion.withoutAnimation {
            page.frame.origin.x = 0
            old.frame.origin.x = -side * width
        }
        center = page
        beside = (old, current)
        current = index
        offset = 0
        for (i, dot) in dots.enumerated() {
            dot.share = nil
            dot.current = i == index
        }
        card.color = page.color
        let (curve, carried) = Tokens.Motion.landing(fromOffsetX: distance, velocity: velocity, width: width)
        let duration = Tokens.Motion.slide(page, fromOffsetX: distance, curve: curve, velocity: carried)
        Tokens.Motion.slide(old, fromOffsetX: distance, curve: curve, velocity: carried)
        center.isDropping = isDropping
        old.isDropping = false
        DispatchQueue.main.asyncAfter(deadline: .now() + max(duration, 0)) { [weak self, weak old] in
            guard let self, let old, self.center !== old, self.swipeState != .tracking else { return }
            old.isHidden = true
        }
        needsLayout = true
        onCurrent?(index)
    }

    // MARK: Dropping

    /// What's under a point (in this view's terms) a page could be dropped on.
    func target(at point: NSPoint) -> Target? {
        guard isResult else { return nil }
        let inDots = dotsArea.convert(point, from: self)
        for (i, dot) in dots.enumerated() where dot.frame.insetBy(dx: -6, dy: -8).contains(inDots) { return .dot(i) }
        guard card.frame.contains(point) else { return nil }
        let target = center.target(at: center.convert(point, from: self)) ?? .list
        // With no space left, only Favorites take a page.
        return header.names.isEmpty && target != .favorites ? nil : target
    }

    func highlight(_ target: Target?) {
        if case .dot? = target { center.highlight(nil) } else { center.highlight(target) }
        for (i, dot) in dots.enumerated() { dot.isTargeted = target == .dot(i) }
        needsLayout = true
    }

    // MARK: Layout

    override func layout() {
        super.layout()
        let headerHeight: CGFloat = 22
        let footerHeight: CGFloat = 28
        var x: CGFloat = 0
        if !marker.isHidden {
            marker.frame = NSRect(x: 0, y: (headerHeight - 9) / 2, width: 9, height: 9)
            x = 9 + Tokens.Space.x2
        }
        if !iconMarker.isHidden {
            iconMarker.frame = NSRect(x: -2, y: (headerHeight - 20) / 2, width: 20, height: 20)
            x = 18 + Tokens.Space.x2
        }
        let accessoryWidth = accessory?.fittingWidth ?? 0
        accessory?.frame = NSRect(x: bounds.width - accessoryWidth, y: 0, width: accessoryWidth, height: headerHeight)
        let titleWidth = min(titleLabel.inkWidth + Label.inset * 2, bounds.width - x - accessoryWidth - 40)
        titleLabel.frame = NSRect(x: x - Label.inset, y: titleLabel.centeredY(in: headerHeight), width: titleWidth, height: titleLabel.lineHeight)
        let dx = titleLabel.frame.maxX + Tokens.Space.x1
        detailLabel.frame = NSRect(x: dx, y: detailLabel.centeredY(in: headerHeight), width: max(0, bounds.width - accessoryWidth - dx - 4), height: detailLabel.lineHeight)
        let cardTop = headerHeight + Tokens.Space.x2
        card.frame = NSRect(x: 0, y: cardTop, width: bounds.width, height: bounds.height - cardTop - footerHeight - Tokens.Space.x2)
        if let footer {
            let w = footer.fittingWidth
            footer.frame = NSRect(x: isResult ? 0 : (bounds.width - w) / 2, y: card.frame.maxY + Tokens.Space.x1, width: w, height: footerHeight)
        }
        let dotsHeight: CGFloat = 34
        dotsArea.frame = NSRect(x: 0, y: card.bounds.height - dotsHeight, width: card.bounds.width, height: dotsHeight)
        let widths = dots.map(\.width)
        let total = widths.reduce(0, +) + CGFloat(max(0, dots.count - 1)) * 6
        var dotX = max(8, (card.bounds.width - total) / 2)
        for (dot, w) in zip(dots, widths) {
            dot.frame = NSRect(x: dotX, y: (dotsHeight - 14) / 2, width: w, height: 14)
            dotX += w + 6
        }
        let pageHeight = card.bounds.height - dotsHeight
        Tokens.Motion.withoutAnimation {
            center.frame = NSRect(x: center.frame.minX, y: 0, width: card.bounds.width, height: pageHeight)
            if let beside { beside.page.frame = NSRect(x: beside.page.frame.minX, y: 0, width: card.bounds.width, height: pageHeight) }
        }
    }
}

/// One space's page in a merge column: its name (in yours, the browsers it came from beside it), its Favorites and its
/// pinned pages in folders, in a list that scrolls up and down; sideways goes to the column.
final class SpacePage: NSView {
    let isResult: Bool
    weak var column: MergeColumn?
    var onDrag: (([ImportMerge.Key], NSView, NSEvent) -> Void)?
    var onDragFolder: (([String], [ImportMerge.Key], NSView, NSEvent) -> Void)?
    var onDragSpace: ((ImportMerge.SpaceRef, NSView, NSEvent) -> Void)?
    var isDropping = false { didSet { if oldValue != isDropping { layoutList() } } }
    private(set) var color: NSColor = SpaceColor.sage.background
    var hasTiles: Bool { !tiles.isEmpty }

    private let nameLabel = Label("", font: Tokens.Font.body(.semibold))
    private var chipViews: [NSView] = []
    private let spaceCheck = MergeSpaceCheck()
    /// The space's name, to pick it up by: dropped on one of your spaces, it goes into it.
    private let nameGrip = InteractiveView()
    private let linkButton = MergeLinkButton()
    private let list = MergeScrollView()
    private let listContent = FlippedView()
    private let tilesArea = FlippedView()
    private var tiles: [MergeTileView] = []
    private var rows: [MergeRowView] = []
    private let emptyLabel = NSTextField(wrappingLabelWithString: "")
    private let favoritesHint = ColorView(color: nil)
    private let highlightView = ColorView(color: nil)

    init(isResult: Bool) {
        self.isResult = isResult
        super.init(frame: .zero)
        wantsLayer = true
        list.drawsBackground = false
        list.hasVerticalScroller = true
        list.autohidesScrollers = true
        list.horizontalScrollElasticity = .none
        list.useSlimScroller()
        list.contentView = FlippedClipView()
        list.contentView.drawsBackground = false
        list.documentView = listContent
        list.page = self
        emptyLabel.isSelectable = false
        emptyLabel.font = Tokens.Font.small()
        emptyLabel.textColor = Tokens.Color.textSecondary
        emptyLabel.alignment = .center
        favoritesHint.wantsLayer = true
        favoritesHint.layer?.cornerRadius = 9
        favoritesHint.layer?.borderWidth = 1
        favoritesHint.isHidden = true
        highlightView.wantsLayer = true
        highlightView.layer?.cornerRadius = 9
        highlightView.layer?.borderWidth = 2
        highlightView.isHidden = true
        [nameLabel, nameGrip, spaceCheck, linkButton, list, highlightView].forEach { addSubview($0) }
        [favoritesHint, tilesArea, emptyLabel].forEach { listContent.addSubview($0) }
    }

    required init?(coder: NSCoder) { fatalError() }
    nonisolated override var isFlipped: Bool { true }

    override func scrollWheel(with event: NSEvent) {
        if let column { column.scrollWheel(with: event) } else { super.scrollWheel(with: event) }
    }

    func apply(_ space: MergeColumn.Space) {
        color = space.color
        nameLabel.stringValue = space.name
        spaceCheck.isHidden = space.included == nil
        spaceCheck.set(on: space.included ?? false, name: space.name)
        spaceCheck.onClick = space.toggle.map { toggle in { _ in toggle() } }
        nameLabel.alphaValue = space.included == false ? 0.5 : 1
        linkButton.isHidden = space.linkMenu == nil
        linkButton.isLinked = space.isLinked
        linkButton.onClick = space.linkMenu.map { make in { [weak self] _ in
            guard let self else { return }
            make().popUp(positioning: nil, at: NSPoint(x: 0, y: self.linkButton.bounds.maxY + 4), in: self.linkButton)
        } }
        nameGrip.isHidden = space.ref == nil
        nameGrip.onDragStart = space.ref.map { ref in { [weak self] event in
            guard let self else { return false }
            self.onDragSpace?(ref, self.nameLabel, event)
            return true
        } }
        chipViews.forEach { $0.removeFromSuperview() }
        chipViews = space.chips.map { name, origin in
            let chip = MergeChip(name: name, origin: origin)
            addSubview(chip)
            return chip
        }
        tiles.forEach { $0.removeFromSuperview() }
        tiles = space.tiles.map { tile in
            let view = MergeTileView(tile)
            view.onDragStart = { [weak self, weak view] event in
                guard let self, let view else { return false }
                self.onDrag?(tile.keys, view, event)
                return true
            }
            tilesArea.addSubview(view)
            return view
        }
        rows.forEach { $0.removeFromSuperview() }
        rows = space.rows.map { row in
            let view = MergeRowView(row)
            if !row.keys.isEmpty {
                view.onDragStart = { [weak self, weak view] event in
                    guard let self, let view else { return false }
                    if case .folder(let path, _, _) = row.kind { self.onDragFolder?(path, row.keys, view, event) } else { self.onDrag?(row.keys, view, event) }
                    return true
                }
            }
            listContent.addSubview(view)
            return view
        }
        emptyLabel.stringValue = space.empty ?? ""
        emptyLabel.isHidden = space.empty == nil
        needsLayout = true
    }

    func refreshIcons() {
        tiles.forEach { $0.refreshIcon() }
        rows.forEach { $0.refreshIcon() }
    }

    func target(at point: NSPoint) -> MergeColumn.Target? {
        let inList = listContent.convert(point, from: self)
        guard list.frame.contains(point) else { return nil }
        if tilesArea.frame.union(favoritesHint.isHidden ? .zero : favoritesHint.frame).insetBy(dx: 0, dy: -4).contains(inList) { return .favorites }
        // Over a row: into a folder by its middle, else between rows, above or below the one under the pointer.
        for (i, row) in rows.enumerated() where row.frame.contains(inList) {
            let y = (inList.y - row.frame.minY) / row.frame.height
            if case .folder(let path, _, _) = row.row.kind, y > 0.25, y < 0.75 { return .folder(path) }
            return .before(y < 0.5 ? i : i + 1)
        }
        if let last = rows.last, inList.y >= last.frame.maxY { return .before(rows.count) }
        return .list
    }

    func highlight(_ target: MergeColumn.Target?) {
        let frame: NSRect?
        switch target {
        case .favorites?: frame = listContent.convert(tilesArea.frame.union(favoritesHint.isHidden ? .zero : favoritesHint.frame), to: self)
        case .folder(let path)?:
            frame = rows.first { if case .folder(let p, _, _) = $0.row.kind { p == path } else { false } }.map { listContent.convert($0.frame, to: self) }
        case .list?: frame = list.frame.insetBy(dx: 4, dy: 0)
        default: frame = nil
        }
        // Between rows: a line where they'd go.
        if case .before(let i)? = target, !rows.isEmpty {
            let y = i < rows.count ? rows[i].frame.minY : rows[rows.count - 1].frame.maxY
            let line = listContent.convert(NSRect(x: 10, y: y - 1, width: listContent.bounds.width - 20, height: 2), to: self)
            highlightView.isHidden = false
            highlightView.frame = line
            highlightView.layer?.borderWidth = 0
            highlightView.layer?.cornerRadius = 1
            highlightView.layer?.backgroundColor = highlightView.cgColor(Tokens.Color.textPrimary.withAlphaComponent(0.8))
            return
        }
        highlightView.layer?.borderWidth = 2
        highlightView.layer?.cornerRadius = 9
        highlightView.isHidden = frame == nil
        if let frame {
            highlightView.frame = frame.insetBy(dx: -2, dy: -2).intersection(bounds.insetBy(dx: 2, dy: 2))
            highlightView.layer?.borderColor = highlightView.cgColor(Tokens.Color.textPrimary.withAlphaComponent(0.55))
            highlightView.layer?.backgroundColor = highlightView.cgColor(Tokens.Color.textPrimary.withAlphaComponent(0.05))
        }
    }

    static let tileHeight: CGFloat = 36
    static let rowHeight: CGFloat = 30

    override func layout() {
        super.layout()
        let pad = Tokens.Space.x3
        var chipsWidth = chipViews.map { $0.fittingSize.width }.reduce(0, +) + CGFloat(max(0, chipViews.count - 1)) * 4
        if !spaceCheck.isHidden {
            spaceCheck.frame = NSRect(x: bounds.width - pad - 22 + 3, y: pad - 2, width: 22, height: 22)
            chipsWidth = 22
        }
        if !linkButton.isHidden {
            linkButton.frame = NSRect(x: bounds.width - pad - chipsWidth - 4 - 22 + 3, y: pad - 2, width: 22, height: 22)
            chipsWidth += 26
        }
        var chipX = bounds.width - pad - chipsWidth
        for chip in chipViews {
            let w = chip.fittingSize.width
            chip.frame = NSRect(x: chipX, y: pad, width: w, height: 18)
            chipX += w + 4
        }
        nameLabel.frame = NSRect(x: pad - Label.inset, y: pad + nameLabel.centeredY(in: 18), width: max(0, bounds.width - pad * 2 - chipsWidth - 6), height: nameLabel.lineHeight)
        nameGrip.frame = NSRect(x: pad - 4, y: pad - 4, width: min(nameLabel.inkWidth + 8, nameLabel.frame.width + 8), height: 26)
        let listTop = pad + 18 + Tokens.Space.x2
        list.frame = NSRect(x: 0, y: listTop, width: bounds.width, height: max(0, bounds.height - listTop))
        layoutList()
    }

    private func layoutList() {
        let width = list.bounds.width
        let side: CGFloat = 8
        let columns = 4
        let gap: CGFloat = 6
        let tileWidth = floor((width - side * 2 - gap * CGFloat(columns - 1)) / CGFloat(columns))
        for (i, tile) in tiles.enumerated() {
            tile.frame = NSRect(x: side + CGFloat(i % columns) * (tileWidth + gap), y: CGFloat(i / columns) * (Self.tileHeight + gap),
                                width: tileWidth, height: Self.tileHeight)
        }
        let tileRows = (tiles.count + columns - 1) / columns
        let tilesHeight = tileRows == 0 ? 0 : CGFloat(tileRows) * (Self.tileHeight + gap) - gap
        tilesArea.frame = NSRect(x: 0, y: 0, width: width, height: tilesHeight)
        // While a page is dragged and there are no Favorites, a place for them shows, to drop it on.
        favoritesHint.isHidden = !(isResult && isDropping && tiles.isEmpty)
        var y: CGFloat
        if !favoritesHint.isHidden {
            favoritesHint.frame = NSRect(x: side, y: 0, width: width - side * 2, height: Self.tileHeight)
            favoritesHint.layer?.borderColor = favoritesHint.cgColor(Tokens.Color.textPrimary.withAlphaComponent(0.25))
            y = Self.tileHeight + Tokens.Space.x2
        } else {
            y = tilesHeight + (tilesHeight > 0 ? Tokens.Space.x3 : 0)
        }
        for row in rows {
            row.frame = NSRect(x: 4, y: y, width: width - 8, height: Self.rowHeight)
            y += Self.rowHeight
        }
        if !emptyLabel.isHidden {
            let h = ceil(emptyLabel.sizeThatFits(NSSize(width: width - 32, height: 200)).height)
            emptyLabel.frame = NSRect(x: 16, y: y + Tokens.Space.x4, width: width - 32, height: h)
            y = emptyLabel.frame.maxY
        }
        listContent.frame = NSRect(x: 0, y: 0, width: width, height: max(y + Tokens.Space.x2, list.contentSize.height))
    }
}

/// The list in a space's page: every scroll goes to its column first, which keeps sideways for itself (a swipe
/// between spaces) and hands up and down back, from the gesture's start (`MergeColumn.scroll`).
final class MergeScrollView: NSScrollView {
    weak var page: SpacePage?
    override func scrollWheel(with event: NSEvent) {
        guard let column = page?.column else { super.scrollWheel(with: event); return }
        switch column.scroll(event) {
        case .taken: return
        case .list: super.scrollWheel(with: event)
        case .listFrom(let start): super.scrollWheel(with: start)
        }
    }
}

/// "In Kavoom": a check and a word, light on the green, over a browser's column.
final class MergeToggle: InteractiveView {
    var isOn = true { didSet { refresh() } }
    var onChange: ((Bool) -> Void)?
    private let check = NSImageView()
    private let label: Label

    init(_ title: String) {
        label = Label(title, font: Tokens.Font.small(.medium), color: Brand.mint)
        super.init(frame: .zero)
        layer?.cornerRadius = Tokens.Radius.control
        layer?.cornerCurve = .continuous
        check.image = Tokens.Symbol.image("checkmark", size: Tokens.Symbol.inline - 2)
        [check, label].forEach { addSubview($0) }
        onClick = { [weak self] _ in
            guard let self else { return }
            self.isOn.toggle()
            self.onChange?(self.isOn)
        }
        setAccessibilityRole(.checkBox)
        setAccessibilityLabel(title)
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }
    override func accessibilityValue() -> Any? { isOn ? 1 : 0 }
    var fittingWidth: CGFloat { ceil(Tokens.Space.x2 + 10 + Tokens.Space.x1 + label.inkWidth + Tokens.Space.x2) }

    private func refresh() {
        layer?.backgroundColor = cgColor(Brand.mint.withAlphaComponent(isOn ? 0.16 : isHovered ? 0.08 : 0))
        layer?.borderWidth = 1
        layer?.borderColor = cgColor(Brand.mint.withAlphaComponent(isOn ? 0 : 0.3))
        label.textColor = Brand.mint.withAlphaComponent(isOn ? 1 : 0.7)
        check.contentTintColor = Brand.mint
        check.alphaValue = isOn ? 1 : 0
    }

    override func stateDidChange(animated: Bool) { refresh() }

    override func layout() {
        super.layout()
        let x = Tokens.Space.x2
        check.frame = NSRect(x: x, y: (bounds.height - 10) / 2, width: 10, height: 10)
        label.frame = NSRect(x: check.frame.maxX + Tokens.Space.x1 - Label.inset, y: label.centeredY(in: bounds.height),
                             width: label.inkWidth + Label.inset * 2, height: label.lineHeight)
    }
}


/// A browser's name and color on your sidebar's card: where the space you're looking at came from.
private final class MergeChip: NSView {
    private let dot: MergeOriginMark
    private let label: Label

    init(name: String, origin: MergeOrigin) {
        label = Label(name, font: Tokens.Font.small(.medium), color: Tokens.Color.textSecondary)
        dot = MergeOriginMark(origin)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 9
        [dot, label].forEach { addSubview($0) }
    }

    required init?(coder: NSCoder) { fatalError() }
    nonisolated override var isFlipped: Bool { true }
    override var fittingSize: NSSize { NSSize(width: ceil(6 + dot.side + 4 + label.inkWidth + 8), height: 18) }

    override func layout() {
        super.layout()
        layer?.backgroundColor = cgColor(Tokens.Color.textPrimary.withAlphaComponent(0.07))
        dot.frame = NSRect(x: dot.hasIcon ? 4 : 8, y: (bounds.height - dot.side) / 2, width: dot.side, height: dot.side)
        label.frame = NSRect(x: dot.frame.maxX + 4 - Label.inset, y: label.centeredY(in: bounds.height), width: label.inkWidth + Label.inset * 2, height: label.lineHeight)
    }
}

/// A space's dot under your sidebar: the one shown is a short pill, as in the sidebar; mid-swipe the pill passes
/// from it to the one coming in (`share`). A page held over a dot grows it.
private final class MergeDot: InteractiveView {
    var current: Bool { didSet { if oldValue != current { changed() } } }
    /// Mid-swipe: how much of the pill this dot has, 0 to 1; nil, as `current` says.
    var share: CGFloat? { didSet { if oldValue != share { changed() } } }
    var isTargeted = false { didSet { if oldValue != isTargeted { changed() } } }
    private var amount: CGFloat { share ?? (current ? 1 : 0) }
    var width: CGFloat { isTargeted ? 26 : 7 + 11 * amount }

    init(name: String, current: Bool) {
        self.current = current
        super.init(frame: .zero)
        toolTip = name
        setAccessibilityRole(.button)
        setAccessibilityLabel(name)
        setAccessibilitySelected(current)
    }

    required init?(coder: NSCoder) { fatalError() }
    override var wantsUpdateLayer: Bool { false }

    private func changed() {
        setAccessibilitySelected(current)
        needsDisplay = true
        superview?.superview?.needsLayout = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let h: CGFloat = isTargeted ? 10 : 7
        let rect = NSRect(x: 0, y: (bounds.height - h) / 2, width: bounds.width, height: h)
        let alpha: CGFloat = isTargeted ? 0.85 : 0.25 + 0.6 * amount + (isHovered && amount < 1 ? 0.15 : 0)
        Tokens.Color.textPrimary.withAlphaComponent(alpha).setFill()
        NSBezierPath(roundedRect: rect, xRadius: h / 2, yRadius: h / 2).fill()
    }

    override func stateDidChange(animated: Bool) { needsDisplay = true }
}

/// A page's icon in the merge step: its site's, once known, else its first letter on a color of its own.
private enum MergeIcon {
    static func image(for url: URL, title: String, size: CGFloat) -> NSImage {
        if let icon = FaviconStore.shared.cachedIcon(for: url) { return icon }
        FaviconStore.shared.prefetch(for: url)
        let letter = String((title.first { $0.isLetter || $0.isNumber } ?? url.host()?.first ?? "•")).uppercased()
        let hues: [UInt32] = [0x5E6AD2, 0x3B78E7, 0xD44638, 0x1FA463, 0xD9A21B, 0x8E6BD8, 0x24292F]
        let color = Tokens.Color.hex(hues[(url.host() ?? title).unicodeScalars.reduce(0) { $0 + Int($1.value) } % hues.count])
        return NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            color.setFill()
            NSBezierPath(roundedRect: rect, xRadius: size * 0.25, yRadius: size * 0.25).fill()
            let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size * 0.58, weight: .bold), .foregroundColor: NSColor.white]
            let text = NSAttributedString(string: letter, attributes: attributes)
            let s = text.size()
            text.draw(at: NSPoint(x: (rect.width - s.width) / 2, y: (rect.height - s.height) / 2))
            return true
        }
    }
}

/// A favorite in a merge column: its icon on a tile. In your sidebar, the browsers it came from as dots and a
/// remove button on hover; in a browser's, a check while it's in your sidebar, faded while it isn't.
private final class MergeTileView: InteractiveView {
    let tile: MergeColumn.Tile
    private let icon = NSImageView()
    private let mark = NSImageView()
    private var dotViews: [MergeOriginMark] = []
    private let remove = MergeRemoveButton()

    init(_ tile: MergeColumn.Tile) {
        self.tile = tile
        super.init(frame: .zero)
        layer?.cornerRadius = 8
        layer?.cornerCurve = .continuous
        toolTip = tile.title
        [icon, mark].forEach { addSubview($0) }
        dotViews = tile.colors.map { origin in
            let dot = MergeOriginMark(origin, small: true)
            addSubview(dot)
            return dot
        }
        mark.image = Tokens.Symbol.image(tile.mark == true ? "checkmark.circle.fill" : "plus.circle", size: 10)
        mark.isHidden = tile.mark == nil
        alphaValue = tile.mark == false ? 0.45 : 1
        if let removeAction = tile.remove {
            remove.onClick = { _ in removeAction() }
            remove.setAccessibilityLabel(String(localized: "Remove \(tile.title)", comment: "VoiceOver name of the Remove button on a row in Settings › Developer: a site, like localhost, or a page size, like iPhone."))
            addSubview(remove)
        }
        remove.isHidden = true
        if let click = tile.click { onClick = { _ in click() } }
        setAccessibilityRole(tile.mark == nil ? .group : .checkBox)
        setAccessibilityLabel(tile.title)
        refreshIcon()
        stateDidChange(animated: false)
    }

    required init?(coder: NSCoder) { fatalError() }
    override func accessibilityValue() -> Any? { tile.mark.map { $0 ? 1 : 0 } }

    func refreshIcon() { icon.image = MergeIcon.image(for: tile.url, title: tile.title, size: 16) }

    override func stateDidChange(animated: Bool) {
        layer?.backgroundColor = cgColor(Tokens.Color.textPrimary.withAlphaComponent(isHovered ? 0.13 : 0.07))
        mark.contentTintColor = Tokens.Color.textPrimary.withAlphaComponent(0.7)
        remove.isHidden = !(isHovered && tile.remove != nil)
    }

    override func layout() {
        super.layout()
        icon.frame = NSRect(x: (bounds.width - 16) / 2, y: (bounds.height - 16) / 2, width: 16, height: 16)
        mark.frame = NSRect(x: bounds.width - 13, y: 3, width: 10, height: 10)
        // The browsers' icons in the corner, overlapping a little when there are several.
        for (i, dot) in dotViews.enumerated() {
            let side = dot.side
            dot.frame = NSRect(x: 4 + CGFloat(i) * (side - 3), y: bounds.height - side - 3, width: side, height: side)
        }
        remove.frame = NSRect(x: bounds.width - 16, y: 0, width: 16, height: 16)
    }
}

/// The small × that takes a page out of your sidebar.
private final class MergeRemoveButton: InteractiveView {
    private let glyph = NSImageView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        layer?.cornerRadius = 8
        glyph.image = Tokens.Symbol.image("xmark", size: 8)
        addSubview(glyph)
        setAccessibilityRole(.button)
        stateDidChange(animated: false)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func stateDidChange(animated: Bool) {
        layer?.backgroundColor = cgColor(Tokens.Color.textPrimary.withAlphaComponent(isHovered ? 0.2 : 0.1))
        glyph.contentTintColor = Tokens.Color.textPrimary
    }

    override func layout() {
        super.layout()
        glyph.frame = NSRect(x: (bounds.width - 8) / 2, y: (bounds.height - 8) / 2, width: 8, height: 8)
    }
}

/// A line in a merge column's list: a folder that opens and shuts, or a page with its icon and name. In your
/// sidebar a page shows the browsers it came from and a remove button on hover; in a browser's, a check while it's in
/// your sidebar, struck through while it isn't.
private final class MergeRowView: InteractiveView {
    let row: MergeColumn.Row
    private let icon = NSImageView()
    private let chevron = NSImageView()
    private let label = Label("", font: Tokens.Font.body())
    private let count = Label("", font: Tokens.Font.small(), color: Tokens.Color.textSecondary)
    private let mark = NSImageView()
    private var dotViews: [MergeOriginMark] = []
    private let remove = MergeRemoveButton()
    /// A folder's check: all of it in or out at once, apart from the row's own click, which opens and shuts it.
    private var folderCheck: MergeFolderCheck?

    init(_ row: MergeColumn.Row) {
        self.row = row
        super.init(frame: .zero)
        layer?.cornerRadius = 7
        layer?.cornerCurve = .continuous
        [chevron, icon, label, count, mark].forEach { addSubview($0) }
        switch row.kind {
        case .folder(let path, let open, let n):
            chevron.image = Tokens.Symbol.image(open ? "chevron.down" : "chevron.right", size: 9)
            icon.image = Tokens.Symbol.image("folder", size: 13)
            label.stringValue = path.last ?? ""
            label.font = Tokens.Font.body(.medium)
            count.stringValue = open ? "" : String(n)
            mark.isHidden = true
            dotViews = row.origins.map { origin in
                let dot = MergeOriginMark(origin)
                addSubview(dot)
                return dot
            }
            if case .some(let state) = row.folderMark, let toggle = row.folderToggle {
                let check = MergeFolderCheck(state: state, name: path.last ?? "")
                check.onClick = { _ in toggle() }
                addSubview(check)
                folderCheck = check
                if state == false {
                    label.textColor = Tokens.Color.textSecondary
                    icon.alphaValue = 0.45
                }
            }
            setAccessibilityRole(.disclosureTriangle)
            setAccessibilityLabel(path.last)
            setAccessibilityExpanded(open)
        case .page(_, let title, let on, let colors):
            label.stringValue = title
            chevron.isHidden = true
            count.isHidden = true
            mark.image = Tokens.Symbol.image(on == true ? "checkmark.circle.fill" : "plus.circle", size: 13)
            mark.isHidden = on == nil
            dotViews = colors.map { origin in
                let dot = MergeOriginMark(origin)
                addSubview(dot)
                return dot
            }
            if on == false {
                label.attributedStringValue = NSAttributedString(string: title, attributes: [.strikethroughStyle: NSUnderlineStyle.single.rawValue,
                                                                                            .font: Tokens.Font.body(), .foregroundColor: Tokens.Color.textSecondary])
                icon.alphaValue = 0.45
            }
            if let removeAction = row.remove {
                remove.onClick = { _ in removeAction() }
                remove.setAccessibilityLabel(String(localized: "Remove \(title)", comment: "VoiceOver name of the Remove button on a row in Settings › Developer: a site, like localhost, or a page size, like iPhone."))
                addSubview(remove)
            }
            setAccessibilityRole(on == nil ? .group : .checkBox)
            setAccessibilityLabel(title)
        }
        remove.isHidden = true
        if let click = row.click { onClick = { _ in click() } }
        refreshIcon()
        stateDidChange(animated: false)
    }

    required init?(coder: NSCoder) { fatalError() }
    override func accessibilityValue() -> Any? {
        if case .page(_, _, let on?, _) = row.kind { return on ? 1 : 0 }
        return nil
    }

    func refreshIcon() {
        if case .page(let url, let title, _, _) = row.kind { icon.image = MergeIcon.image(for: url, title: title, size: 16) }
    }

    override func stateDidChange(animated: Bool) {
        layer?.backgroundColor = cgColor(Tokens.Color.textPrimary.withAlphaComponent(isHovered ? 0.07 : 0))
        [chevron, icon].forEach { $0.contentTintColor = Tokens.Color.textSecondary }
        mark.contentTintColor = Tokens.Color.textPrimary.withAlphaComponent(0.7)
        remove.isHidden = !(isHovered && row.remove != nil)
        // The remove button takes the place of the browsers' dots while it shows.
        dotViews.forEach { $0.isHidden = !remove.isHidden }
    }

    override func layout() {
        super.layout()
        let indent = 8 + CGFloat(row.depth) * 14
        let mid = bounds.height / 2
        var x = indent
        if case .folder = row.kind {
            chevron.frame = NSRect(x: x, y: mid - 5, width: 10, height: 10)
            x += 14
        }
        icon.frame = NSRect(x: x, y: mid - 8, width: 16, height: 16)
        x += 16 + Tokens.Space.x2
        var right = bounds.width - 6
        if let folderCheck {
            folderCheck.frame = NSRect(x: right - 18, y: mid - 9, width: 18, height: 18)
            right -= 22
        }
        if !remove.isHidden || row.remove != nil {
            remove.frame = NSRect(x: right - 18, y: mid - 9, width: 18, height: 18)
        }
        if !mark.isHidden {
            mark.frame = NSRect(x: right - 14, y: mid - 7, width: 14, height: 14)
            right -= 18
        }
        if !dotViews.isEmpty {
            let side = dotViews[0].side
            let step = side + 2
            let w = CGFloat(dotViews.count) * step
            for (i, dot) in dotViews.enumerated() { dot.frame = NSRect(x: right - w + CGFloat(i) * step + 1, y: mid - side / 2, width: side, height: side) }
            right -= w + 4
        }
        if !count.isHidden, !count.stringValue.isEmpty {
            let w = count.inkWidth + Label.inset * 2
            count.frame = NSRect(x: right - w, y: count.centeredY(in: bounds.height), width: w, height: count.lineHeight)
            right -= w + 4
        }
        label.frame = NSRect(x: x - Label.inset, y: label.centeredY(in: bounds.height), width: max(0, right - x), height: label.lineHeight)
    }
}

/// The check beside a browser's space's name: all of its pinned pages in your sidebar, or none of them.
private final class MergeSpaceCheck: InteractiveView {
    private let glyph = NSImageView()
    private var on = true

    override init(frame: NSRect) {
        super.init(frame: frame)
        layer?.cornerRadius = 11
        addSubview(glyph)
        setAccessibilityRole(.checkBox)
    }

    required init?(coder: NSCoder) { fatalError() }
    override func accessibilityValue() -> Any? { on ? 1 : 0 }

    func set(on: Bool, name: String) {
        self.on = on
        setAccessibilityLabel(name)
        glyph.image = Tokens.Symbol.image(on ? "checkmark.circle.fill" : "circle", size: 15)
        toolTip = name
        stateDidChange(animated: false)
    }

    override func stateDidChange(animated: Bool) {
        layer?.backgroundColor = cgColor(Tokens.Color.textPrimary.withAlphaComponent(isHovered ? 0.08 : 0))
        glyph.contentTintColor = Tokens.Color.textPrimary.withAlphaComponent(on ? 0.75 : 0.45)
    }

    override func layout() {
        super.layout()
        glyph.frame = NSRect(x: (bounds.width - 15) / 2, y: (bounds.height - 15) / 2, width: 15, height: 15)
    }
}

/// The chain beside a browser's space's name: a menu that puts the space into one of yours, or keeps it apart.
private final class MergeLinkButton: InteractiveView {
    private let glyph = NSImageView()
    var isLinked = false { didSet { stateDidChange(animated: false) } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        layer?.cornerRadius = 11
        glyph.image = Tokens.Symbol.image("link", size: 13)
        addSubview(glyph)
        setAccessibilityRole(.menuButton)
        let title = String(localized: "Merge with Another Space", comment: "Tooltip of the chain button beside a browser’s space in the welcome window’s merge step: puts the space into another of yours.")
        setAccessibilityLabel(title)
        toolTip = title
    }

    required init?(coder: NSCoder) { fatalError() }

    override func stateDidChange(animated: Bool) {
        layer?.backgroundColor = cgColor(Tokens.Color.textPrimary.withAlphaComponent(isLinked ? 0.14 : isHovered ? 0.08 : 0))
        glyph.contentTintColor = Tokens.Color.textPrimary.withAlphaComponent(isLinked ? 0.85 : 0.5)
    }

    override func layout() {
        super.layout()
        glyph.frame = NSRect(x: (bounds.width - 13) / 2, y: (bounds.height - 13) / 2, width: 13, height: 13)
    }
}

/// The check by a folder in a browser's column: filled when all its pages are in your sidebar, a + when none are, a −
/// when some are. A click brings all of them in, or, all in, takes them all out.
private final class MergeFolderCheck: InteractiveView {
    private let glyph = NSImageView()
    private let state: Bool?

    init(state: Bool?, name: String) {
        self.state = state
        super.init(frame: .zero)
        layer?.cornerRadius = 9
        glyph.image = Tokens.Symbol.image(state == true ? "checkmark.circle.fill" : state == false ? "plus.circle" : "minus.circle.fill", size: 13)
        addSubview(glyph)
        setAccessibilityRole(.checkBox)
        setAccessibilityLabel(name)
        toolTip = name
        stateDidChange(animated: false)
    }

    required init?(coder: NSCoder) { fatalError() }
    override func accessibilityValue() -> Any? { state == true ? 1 : state == false ? 0 : 2 }

    override func stateDidChange(animated: Bool) {
        layer?.backgroundColor = cgColor(Tokens.Color.textPrimary.withAlphaComponent(isHovered ? 0.1 : 0))
        glyph.contentTintColor = Tokens.Color.textPrimary.withAlphaComponent(0.7)
    }

    override func layout() {
        super.layout()
        glyph.frame = NSRect(x: (bounds.width - 14) / 2, y: (bounds.height - 14) / 2, width: 14, height: 14)
    }
}

/// Where a page in your sidebar came from: the browser's color, and its app icon when there is one.
struct MergeOrigin {
    var color: NSColor
    var icon: NSImage?
}

/// A browser's mark by a page: its app icon, small, so it's plain at a glance where the page is from; a colored dot
/// when there's no icon to show.
private final class MergeOriginMark: NSView {
    private let image = NSImageView()
    private let dot = ColorView(color: nil)
    let hasIcon: Bool
    let side: CGFloat

    init(_ origin: MergeOrigin, small: Bool = false) {
        hasIcon = origin.icon != nil
        side = hasIcon ? (small ? 13 : 14) : (small ? 5 : 6)
        super.init(frame: .zero)
        if let icon = origin.icon {
            image.image = icon
            image.imageScaling = .scaleProportionallyUpOrDown
            addSubview(image)
        } else {
            dot.color = origin.color
            dot.wantsLayer = true
            dot.layer?.cornerRadius = side / 2
            addSubview(dot)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        image.frame = bounds
        dot.frame = bounds
    }
}
