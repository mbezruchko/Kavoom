import AppKit

/// Favorites: a grid of icon tiles under the address, the same in every space.
final class FavoritesView: NSView {
    var onOpen: ((Bookmark) -> Void)?
    var onMenu: ((Bookmark) -> NSMenu?)?
    /// The × on an open favorite: unloads its page, the favorite stays.
    var onClose: ((Bookmark) -> Void)?
    private var tiles: [FavoriteTile] = []
    /// Whether there's a favorite to show (the grid also shows, empty, while something is carried over it).
    var hasTiles: Bool { !tiles.isEmpty }
    /// Tiles of favorites that went (another profile's, as a pane goes from a space on one to a space on another), kept
    /// out of sight to come back as they were: making a tile takes milliseconds, and a pane in the sidebar goes back
    /// and forth between profiles as you switch spaces.
    private var spare: [[UUID?]: FavoriteTile] = [:]
    private static let spareKept = 48
    #if DEBUG
    func debugTiles() -> [(String, NSRect)] {
        guard let window else { return [] }
        return tiles.map { tile in
            ("fav:" + ([tile.bookmark?.title] + tile.partners.map(\.title)).compactMap { $0 }.joined(separator: "|"),
             tile.convert(tile.bounds, to: nil).flippedIn(window))
        }
    }
    #endif

    /// An empty tile where a favorite carried in will be: the first in the empty grid, or among the others in the room
    /// they make for it.
    private let dropTile = FavoriteTile(bookmark: nil)
    /// While a tab or pinned page is carried in over the grid. The tiles make room for it as they do for a favorite of
    /// their own (`aimRoom`), an empty tile standing where it would go, and the middle of a tile offers to open the two
    /// side by side as one favorite. Off the grid they close up.
    var isDropTarget = false {
        didSet {
            guard oldValue != isDropTarget else { return }
            if !isDropTarget {
                dropIndex = nil
                showSplit(nil)
                if incoming != nil {
                    let before = preferredHeight
                    incoming = nil
                    dropTile.isHidden = true
                    relayout(gliding: true, from: before)
                    return
                }
            }
            dropTile.isHidden = !(isDropTarget && tiles.isEmpty)
            if tiles.isEmpty {
                onHeightChange?()
                relayout(gliding: false)
            }
        }
    }
    /// Where the room for something carried in stands among the tiles; nil while there's none.
    private var incoming: Int?

    /// Let go over the grid: the room made for it goes at once, for the favorite it becomes to take its place there.
    /// Nothing taken there after all (it opened beside a favorite), the grid closes up just after.
    func takeDrop() {
        guard incoming != nil else { isDropTarget = false; return }
        incoming = nil
        dropTile.isHidden = true
        isDropTarget = false
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let before = self.bounds.height
            self.relayout(gliding: true, from: before)
        }
    }
    /// Where among the tiles it would land; nil: at the end.
    private(set) var dropIndex: Int?
    /// The favorite whose middle it's over, and on which side it would open.
    private(set) var splitTarget: (id: UUID, onRight: Bool)?

    /// Carried over the grid at this point (in window coordinates). `carrying`: what's carried, as one side of a
    /// split (nil: it can't open beside a favorite).
    func hoverDrop(at windowPoint: NSPoint, carrying: TabManager.SplitSide?) {
        aim(at: convert(windowPoint, from: nil), carried: carrying)
    }

    /// Where something carried in over the grid would go (a tab, a pinned page), from a point in this view: beside a
    /// favorite as a split, or among them, in the room they make for it. Coming in, the room opens between the tiles
    /// the pointer is between; from there it moves as for a favorite of the grid's own (`aimRoom`).
    private func aim(at point: NSPoint, carried: TabManager.SplitSide?) {
        guard !tiles.isEmpty else { dropIndex = 0; return }
        if incoming != nil {
            aimRoom(at: point, carried: carried, mover: dropTile)
            dropIndex = incoming
            return
        }
        // Most of a tile, away from its edges, is for a split.
        let middle = tiles.first { tile in
            guard let carried, tile.frame.insetBy(dx: tile.frame.width * 0.2, dy: tile.frame.height * 0.2).contains(point) else { return false }
            return TabManager.canSplit(carried, onto: TabManager.SplitSide(kind: .favorite, inSplit: !tile.partners.isEmpty))
        }
        if let middle, let id = middle.bookmark?.id {
            showSplit((id, point.x > middle.frame.midX))
            return
        }
        showSplit(nil)
        // The row of tiles at the pointer's height, and the slot in it by which tiles' middles it's past.
        let row = tiles.filter { point.y >= $0.frame.minY - Tokens.Space.x2 / 2 }.last.map { $0.frame.minY }
        let rowStart = tiles.firstIndex { $0.frame.minY == row } ?? 0
        let index = rowStart + tiles[rowStart...].prefix { $0.frame.minY == row && $0.frame.midX < point.x }.count
        place(dropTile, at: index)
        dropIndex = index
    }

    /// A favorite of this grid being moved, and the place its faint stand-in stands in meanwhile.
    private weak var moving: FavoriteTile?
    private var slot: Int?
    /// The favorite being moved as the row it would be in the tab list, while it's carried.
    private(set) var carriedRowPicture: NSImage?

    /// The grid makes room for what's carried (`mover`: a favorite of its own, faint, or the empty tile standing for
    /// something carried in), as the tab list does: it goes into the place of the favorite the pointer has gone past
    /// (out its far side, as the middle is for opening the two side by side; past its middle where they can't be), that
    /// one and the rest flowing round it. In its own place, or resting on a middle, nothing moves.
    private func aimRoom(at point: NSPoint, carried: TabManager.SplitSide?, mover: FavoriteTile) {
        let moving = mover
        let order = shownOrder
        let cells = cellFrames(count: order.count)
        // The place under the pointer, or the nearest one in the gaps between them.
        func away(_ cell: NSRect) -> CGFloat {
            hypot(max(cell.minX - point.x, 0, point.x - cell.maxX), max(cell.minY - point.y, 0, point.y - cell.maxY))
        }
        guard let c = cells.indices.min(by: { away(cells[$0]) < away(cells[$1]) }) else { return }
        let occupant = order[c], cell = cells[c]
        guard occupant !== moving, let id = occupant.bookmark?.id else { showSplit(nil); return }
        let joins = carried.map { TabManager.canSplit($0, onto: TabManager.SplitSide(kind: .favorite, inSplit: !occupant.partners.isEmpty)) } ?? false
        if joins, cell.insetBy(dx: cell.width * 0.2, dy: cell.height * 0.2).contains(point) {
            showSplit((id, point.x > cell.midX))
            return
        }
        showSplit(nil)
        let now = order.firstIndex { $0 === moving } ?? c
        let share: CGFloat = joins ? 0.8 : 0.5
        let past = now < c
            ? point.x > cell.minX + cell.width * share || point.y > cell.minY + cell.height * share
            : point.x < cell.maxX - cell.width * share || point.y < cell.maxY - cell.height * share
        if past { place(mover, at: c) }
    }

    /// What's carried stands in place `index`, the tiles gliding round it: a favorite of the grid's own, faint, or the
    /// empty tile for something carried in. A room that takes another row grows the grid, the list below moving down
    /// with it.
    private func place(_ mover: FavoriteTile, at index: Int) {
        if mover === dropTile {
            guard index != incoming else { return }
            let before = preferredHeight
            incoming = index
            dropTile.isHidden = false
            relayout(gliding: true, from: before)
        } else {
            guard index != slot else { return }
            slot = index
            relayout(gliding: true)
        }
    }

    private func clearAim() {
        dropIndex = nil
        showSplit(nil)
    }

    /// The room made for a copy goes, the grid closing up (and the sidebar with it, if it took a row).
    private func clearIncoming() {
        guard incoming != nil else { return }
        let before = preferredHeight
        incoming = nil
        dropTile.isHidden = true
        relayout(gliding: true, from: before)
    }

    /// ⌥ pressed or let go on the way: the favorite comes back whole to its place and a copy is carried, the tiles
    /// making room for it, faint, where it would go (`aim`); or the favorite itself is carried again.
    private func showCopy(_ on: Bool, of tile: FavoriteTile, from: Int, picture: NSImage?) {
        if on {
            moving = nil
            slot = nil
            tile.alphaValue = 1
            dropTile.standIn = picture
        } else {
            clearIncoming()
            dropTile.standIn = nil
            moving = tile
            slot = from
            tile.alphaValue = CarriedCopy.faint
            CarriedCopy.showCopyPointer(false)
        }
        relayout(gliding: true)
    }

    private func showSplit(_ target: (id: UUID, onRight: Bool)?) {
        splitTarget = target
        for tile in tiles { tile.splitSide = tile.bookmark?.id == target?.id ? (target?.onRight == true ? 1 : 0) : nil }
    }


    var onHeightChange: (() -> Void)?
    /// A tile is being carried: where the pointer is, in screen points. Returns true while it's over the tab list,
    /// where it would become a tab again.
    var onDragMove: ((Bookmark, NSPoint) -> Bool)?
    /// Dropped somewhere outside the grid (`copying`: ⌥ held, a copy of it goes there): whether that did something, and
    /// the row it became, to land on.
    var onDrop: ((Bookmark, NSPoint, _ copying: Bool) -> (handled: Bool, landing: NSView?))?
    /// ⌥ held as it lands among the tiles: a copy of it at that tile's place, the favorite staying. Returns the copy.
    var onCopy: ((Bookmark, _ slot: Int) -> UUID?)?
    /// Whether a copy carried with ⌥ would land at this point on screen outside the grid (this window's tab list).
    var copyLands: ((NSPoint) -> Bool)?
    /// The drag is over, dropped or called off with Esc (true).
    var onDragEnd: ((Bool) -> Void)?
    var onReorder: ((Bookmark, Int) -> Void)?
    /// A favorite dropped on another's middle: the two become one, side by side (`onRight`: the carried one right).
    var onJoin: ((Bookmark, UUID, Bool) -> Void)?

    static var tileHeight: CGFloat { Tokens.Sidebar.favoriteHeight }

    /// How many favorites to a row, a setting: 0 for as many as fit (`Sidebar.favoriteMinWidth`), or 2, 3 or 4.
    static var perRow: Int {
        get { UserDefaults.standard.integer(forKey: "FavoritesPerRow") }
        set {
            UserDefaults.standard.set(newValue, forKey: "FavoritesPerRow")
            NotificationCenter.default.post(name: perRowChanged, object: nil)
        }
    }
    static let perRowChanged = Notification.Name("FavoritesPerRowChanged")
    static let perRowChoices = [0, 2, 3, 4]

    /// The columns a grid this wide has for this many favorites: the chosen count, or, on Automatic, rows that look
    /// whole. As few columns as fill every row, so tiles stay large; failing that, a last row of at least two, never
    /// one tile left on its own. Tiles may narrow from their comfortable width to their tightest for that: four at the
    /// usual width sit in one row rather than three and a lone one.
    static func columns(for width: CGFloat, count: Int) -> Int {
        if perRow > 0 { return perRow }
        let gap = Tokens.Sidebar.favoriteGap
        func fitting(_ tile: CGFloat) -> Int { min(max(Int((width + gap) / (tile + gap)), 2), Tokens.Sidebar.favoriteMaxColumns) }
        let roomy = fitting(Tokens.Sidebar.favoriteMinWidth), tight = max(roomy, fitting(Tokens.Sidebar.favoriteTightWidth))
        guard count > roomy else { return roomy }
        if let whole = (roomy...tight).first(where: { count % $0 == 0 }) { return whole }
        // Then fewer, larger columns; when every count leaves one over (13 does), the roomy one.
        return (roomy...tight).first { count % $0 != 1 } ?? (2..<roomy).reversed().first { count % $0 != 1 } ?? roomy
    }

    /// The setting changing: the tiles glide to their new rows and widths, and the sidebar makes room.
    private var perRowObserver: NSObjectProtocol?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        dropTile.isHidden = true
        dropTile.isPlaceholder = true
        addSubview(dropTile)
        perRowObserver = NotificationCenter.default.addObserver(forName: Self.perRowChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.onHeightChange?()
                self.relayout(gliding: true)
            }
        }
        // Settings › Appearance › Sidebar size: the tiles take their new height and icons at once.
        sizeObserver = NotificationCenter.default.addObserver(forName: Tokens.Sidebar.sizeChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.onHeightChange?()
                self.relayout(gliding: false)
                self.tiles.forEach { $0.needsLayout = true }
            }
        }
    }
    private var sizeObserver: NSObjectProtocol?

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    private var tileCount: Int { shownOrder.count }

    /// How tall the grid is at its own width.
    var preferredHeight: CGFloat { preferredHeight(for: bounds.width) }

    /// How tall the grid is at a width: its rows of tiles and the gaps between them.
    func preferredHeight(for width: CGFloat) -> CGFloat {
        guard tileCount > 0 else { return 0 }
        let columns = Self.columns(for: width, count: tileCount)
        let rows = (tileCount + columns - 1) / columns
        return CGFloat(rows) * Self.tileHeight + CGFloat(rows - 1) * Tokens.Sidebar.favoriteGap
    }

    /// One tile per favorite; a split favorite's two pages, or a tile group's three or four (#203), share one, each
    /// part opening its own page (and the rest with it).
    /// `tabs`: the favorites' tabs, by favorite; a tile is open only while one of its pages is loaded (#205).
    /// `animated` false: the tiles change at once, for a grid that moves as a whole (a space's favorites coming in).
    func reload(favorites: [(Bookmark, partners: [Bookmark])], selectedID: UUID?, tabs: [UUID: Tab] = [:], animated: Bool = true) {
        if tiles.map({ [$0.bookmark?.id] + $0.partners.map(\.id) }) != favorites.map({ [$0.0.id] + $0.partners.map(\.id) }) {
            // The tiles that stay are the same tiles, gliding to their new places; a new one fades in where it lands
            // and one that's gone fades out where it was.
            let animated = animated && window != nil && !tiles.isEmpty && !Tokens.Motion.isFromKey
            var kept: [[UUID?]: FavoriteTile] = [:]
            for tile in tiles { kept[[tile.bookmark?.id] + tile.partners.map(\.id)] = tile }
            let wanted = Set(favorites.map { [$0.0.id] + $0.partners.map(\.id) as [UUID?] })
            for (key, tile) in kept where !wanted.contains(key) {
                kept[key] = nil
                guard animated else { setAside(tile, key: key); continue }
                Tokens.Motion.animate(Tokens.Motion.feedback, { tile.animator().alphaValue = 0 }, completion: { tile.removeFromSuperview() })
            }
            tiles = favorites.map { favorite, partners in
                let key = [favorite.id] + partners.map(\.id) as [UUID?]
                if let tile = kept[key] { return tile }
                if let tile = spare.removeValue(forKey: key) {
                    tile.isHidden = false
                    tile.alphaValue = 1
                    return tile
                }
                let tile = FavoriteTile(bookmark: favorite, partners: partners)
                // Each reads the tile's favorite when it happens, never the one it was made with.
                tile.onClick = { [weak self, weak tile] event in
                    guard let self, let tile, let favorite = tile.bookmark else { return }
                    self.onOpen?(tile.page(at: tile.convert(event.locationInWindow, from: nil)) ?? favorite)
                }
                tile.onRightClick = { [weak self, weak tile] _ in tile?.bookmark.flatMap { self?.onMenu?($0) } }
                tile.onClose = { [weak self, weak tile] in if let favorite = tile?.bookmark { self?.onClose?(favorite) } }
                tile.onMiddleClick = tile.onClose
                tile.onDragStart = { [weak self, weak tile] event in
                    guard let self, let tile, let favorite = tile.bookmark else { return false }
                    self.drag(tile, favorite: favorite, event: event)
                    return true
                }
                addSubview(tile)
                if animated {
                    tile.alphaValue = 0
                    DispatchQueue.main.async { Tokens.Motion.animate(Tokens.Motion.feedback) { tile.animator().alphaValue = 1 } }
                }
                return tile
            }
            relayout(gliding: animated)
        }
        for (tile, favorite) in zip(tiles, favorites) {
            tile.update(favorite.0, partners: favorite.partners, regions: Library.shared.pinnedSplit(containing: favorite.0.id)?.regions)
        }
        for tile in tiles {
            guard let id = tile.bookmark?.id else { continue }
            let ids = [id] + tile.partners.map(\.id)
            tile.isSelected = selectedID.map(ids.contains) ?? false
            tile.track(tabs[id], partners: tile.partners.map { tabs[$0.id] })
            tile.refreshIcon()
        }
    }

    /// A tile whose favorite went, out of sight to come back (`spare`), or gone when enough wait already.
    private func setAside(_ tile: FavoriteTile, key: [UUID?]) {
        guard spare.count < Self.spareKept else { return tile.removeFromSuperview() }
        tile.isHidden = true
        spare[key] = tile
    }

    /// While ⌘ is held: each tile's number, by its favorite (the left page's, for a split one). Empty: none.
    func showNumbers(_ numbers: [UUID: Int]) {
        for tile in tiles { tile.number = tile.bookmark.flatMap { numbers[$0.id] } }
    }

    /// The tile showing a favorite (any page of a split or group one).
    func tile(for bookmarkID: UUID) -> NSView? { tiles.first { $0.bookmark?.id == bookmarkID || $0.partners.contains { $0.id == bookmarkID } } }

    /// Picks the tile up, as a row in the tab list is: it goes faint, and a see-through copy follows the pointer. Over
    /// the grid the tiles make room for it where it would go, its faint stand-in moving there (`aimRoom`), and the
    /// middle of another favorite offers to open the two side by side as one. Off the grid (the tab list, a space's
    /// dot) it stands back in its own place and is handed on; over the tab list the copy turns into the row it would
    /// be there.
    private func drag(_ tile: FavoriteTile, favorite: Bookmark, event: NSEvent) {
        guard let window, let from = tiles.firstIndex(where: { $0 === tile }) else { return }
        let start = window.convertPoint(toScreen: event.locationInWindow)
        let picture = CarriedCopy.picture(of: tile)
        let row = CarriedRow(favorite, icon: tile.iconImage, partners: tile.partners, partnerIcons: tile.partnerIconImages)
        let rowSize = NSSize(width: bounds.width, height: Tokens.Sidebar.rowHeight)
        // As a row it's held just past its icon, as if it had been picked up there.
        let rowGrab = NSPoint(x: Tokens.Sidebar.rowInset + Tokens.Sidebar.favicon + Tokens.Space.x1, y: rowSize.height / 2)
        let copy = CarriedCopy(of: tile, picture: picture, grabbedAt: start, ground: Tokens.Color.panelBackground,
                               radius: Tokens.Sidebar.favoriteRadius, alternate: (row, rowSize, rowGrab, Tokens.Sidebar.rowRadius))
        tile.alphaValue = CarriedCopy.faint
        moving = tile
        slot = from
        // The row it would be in the tab list, drawn at the row's size (the copy's own row only takes it over the
        // list), for the room the list makes for it there.
        carriedRowPicture = CarriedRow(favorite, icon: tile.iconImage, partners: tile.partners, partnerIcons: tile.partnerIconImages)
            .picture(size: rowSize, appearance: effectiveAppearance)
        // ⌥ held from the start: a copy comes out, the favorite staying.
        var copying = event.modifierFlags.contains(.option) && onCopy != nil
        if copying { showCopy(true, of: tile, from: from, picture: picture) }
        copy.lift()
        let carried = TabManager.SplitSide(kind: .favorite, inSplit: !tile.partners.isEmpty)
        var last = start
        var inside = true
        let released = CarriedCopy.track(in: window) { event in
            last = window.convertPoint(toScreen: event.locationInWindow)
            copy.follow(last)
            let local = self.convert(window.convertPoint(fromScreen: last), from: nil)
            inside = self.bounds.insetBy(dx: 0, dy: -Tokens.Space.x2).contains(local)
            // ⌥ held over the grid or this window's tab list: a copy is carried, the favorite staying where it is.
            // Anywhere else a drop does what it always does there, so the favorite itself is carried.
            let copyHere = event.modifierFlags.contains(.option) && self.onCopy != nil && (inside || self.copyLands?(last) == true)
            if copyHere != copying {
                copying = copyHere
                self.showCopy(copying, of: tile, from: from, picture: picture)
            }
            if inside {
                // A copy goes in among the tiles, never onto one's middle to open beside it; over the favorite it's of,
                // just after it, so that one never moves aside for it.
                if copying, tile.frame.contains(local) {
                    self.showSplit(nil)
                    self.place(self.dropTile, at: from + 1)
                    self.dropIndex = from + 1
                } else if copying {
                    self.aim(at: local, carried: nil)
                } else {
                    self.aimRoom(at: local, carried: carried, mover: tile)
                }
            } else {
                self.clearAim()
                if copying { self.clearIncoming() } else { self.place(tile, at: from) }
            }
            if copying { CarriedCopy.showCopyPointer(true) }
            copy.showsAlternate = self.onDragMove?(favorite, last) ?? false
        }
        let split = splitTarget, index = slot ?? from
        clearAim()
        var landing: NSView? = tile
        if copying { CarriedCopy.showCopyPointer(false) }
        if released == nil {
            copy.showsAlternate = false
        } else if copying, inside {
            // The copy takes the room made for it, at once.
            let at = incoming ?? from
            incoming = nil
            dropTile.isHidden = true
            if let made = onCopy?(favorite, at) {
                layoutSubtreeIfNeeded()
                landing = self.tile(for: made)
            }
            copy.showsAlternate = false
        } else if inside {
            // Where its stand-in stands is where it goes: the reorder lays the grid out as it already is.
            if let split { onJoin?(favorite, split.id, split.onRight) } else if index != from { onReorder?(favorite, index) }
            copy.showsAlternate = false
            layoutSubtreeIfNeeded()
            landing = self.tile(for: favorite.id)
        } else if let dropped = onDrop?(favorite, last, copying), dropped.handled {
            landing = dropped.landing
        } else {
            copy.showsAlternate = false
        }
        // Called off, or gone somewhere else: the tiles close up in the grid's own order.
        if copying {
            clearIncoming()
            dropTile.standIn = nil
        }
        moving = nil
        slot = nil
        carriedRowPicture = nil
        relayout(gliding: true)
        onDragEnd?(released == nil)
        tile.alphaValue = 1
        copy.land(on: landing)
    }

    #if DEBUG
    /// The debug bridge's `rowdrag`: the favorite whose title has `title`, picked up by a press in its middle (`event`
    /// makes it, at that point in the window) as a real one would be.
    func debugDrag(title: String, event: (NSPoint) -> NSEvent) -> Bool {
        guard let tile = tiles.first(where: { $0.bookmark?.title.contains(title) == true }), let favorite = tile.bookmark else { return false }
        drag(tile, favorite: favorite, event: event(tile.convert(NSPoint(x: tile.bounds.midX, y: tile.bounds.midY), to: nil)))
        return true
    }
    #endif

    /// While true, tiles already in place slide to their new places instead of jumping there.
    private var glides = false

    private func relayout(gliding: Bool) {
        glides = gliding && window != nil
        needsLayout = true
        layoutSubtreeIfNeeded()
        glides = false
    }

    /// The same, for a grid that was `before` tall: grown or shrunk by a row, the sidebar makes room for it at the
    /// same pace, the list below moving with it rather than jumping.
    private func relayout(gliding: Bool, from before: CGFloat) {
        relayout(gliding: gliding)
        guard abs(preferredHeight - before) > 0.5 else { return }
        Tokens.Motion.animate(Tokens.Motion.snappy, evenFromKeyboard: true, moves: true) {
            self.onHeightChange?()
            self.superview?.layoutSubtreeIfNeeded()
        }
    }

    /// Where `count` tiles go, in order: as many columns as fit or were chosen, every tile one size, a shorter last row
    /// from the left. A lone favorite is never wider than two would be: half the row, not a long bar round a small icon.
    private func cellFrames(count: Int) -> [NSRect] {
        let gap = Tokens.Sidebar.favoriteGap
        let columns = max(2, min(Self.columns(for: bounds.width, count: count), count))
        let width = (bounds.width - gap * CGFloat(columns - 1)) / CGFloat(columns)
        return (0..<count).map { i in
            NSRect(x: (width + gap) * CGFloat(i % columns), y: (Self.tileHeight + gap) * CGFloat(i / columns),
                   width: width, height: Self.tileHeight).integral
        }
    }

    /// The tiles in the order they show: a favorite being moved stands faint in the place it would go, the rest
    /// flowing round it.
    private var shownOrder: [FavoriteTile] {
        var all = tiles
        if let moving, let slot, let from = all.firstIndex(where: { $0 === moving }) {
            all.remove(at: from)
            all.insert(moving, at: min(max(slot, 0), all.count))
        }
        if let incoming {
            all.insert(dropTile, at: min(max(incoming, 0), all.count))
        } else if isDropTarget, tiles.isEmpty {
            all.append(dropTile)
        }
        return all
    }

    override func layout() {
        super.layout()
        let all = shownOrder
        for (tile, frame) in zip(all, cellFrames(count: all.count)) {
            if glides, tile !== dropTile, tile.frame.width > 0, tile.frame.size == frame.size {
                Tokens.Motion.glide(tile, to: frame)
            } else if glides, tile !== dropTile, tile.frame.width > 0, !Tokens.Motion.reduceMotion {
                // A row gaining or losing a column: the tiles change width as they move, in the same stride.
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = Tokens.Motion.standard
                    context.timingFunction = Tokens.Motion.drawer
                    tile.animator().frame = frame
                }
            } else {
                tile.frame = frame
            }
        }
    }
}

/// A favorite: a soft gray tile with the site's icon, a split's two icons side by side, or a tile group's three or
/// four small icons placed as its pages are on screen (#203).
final class FavoriteTile: InteractiveView {
    /// The favorite as it is now: renamed or moved to another address, the same tile shows and opens the new one.
    private(set) var bookmark: Bookmark?
    /// A split favorite's other page, or a tile group's other pages, in order, shown with the first in the same tile.
    private(set) var partners: [Bookmark] = []
    /// A tile group's places, in its pages' order; nil for a favorite of one page or a split of two.
    private var regions: [TileRegion]?
    private let icon = FaviconView()
    private let partnerIcon = FaviconView()
    /// A tile group's third and fourth pages' icons.
    private var extraIcons: [FaviconView] = []
    /// Every page's icon view, in order.
    var pageIcons: [FaviconView] { [icon, partnerIcon] + extraIcons }
    /// While a tab is held over this tile's middle: the half it would open in, as a tab row shows it.
    private let dropHalf = ColorView()
    /// 0: would open on the left, 1: on the right, nil: not a split target.
    var splitSide: Int? {
        didSet {
            guard oldValue != splitSide else { return }
            needsLayout = true
            dropHalf.isHidden = splitSide == nil
        }
    }
    /// Page loaded in the background: shown with a fine edge. Not for sleeping pages or ones not loaded since relaunch,
    /// which look unopened (#205).
    private(set) var isOpen = false { didSet { if oldValue != isOpen { stateDidChange(animated: false) } } }

    /// Tile style in tab row terms: the current one gets the selected card, a loaded one the open edge, others neither.
    /// Icons stay full strength; faded ones looked washed out rather than closed.
    enum Look: Equatable { case closed, open, selected }

    static func look(selected: Bool, loaded: [Bool]) -> Look {
        selected ? .selected : TabRowView.showsOpenEdge(pinned: true, loaded: loaded) ? .open : .closed
    }

    /// How strong a tile's icons are drawn.
    static func iconAlpha(_ look: Look, hovered: Bool) -> CGFloat {
        1
    }

    /// Whether the open page has left its saved URL (`TabManager.isAway`, as pinned rows): neither the saved URL nor where
    /// it redirects.
    static func isAway(current: URL?, saved: URL, landing: URL?) -> Bool {
        guard let current else { return false }
        let here = TabManager.normalize(current)
        return here != TabManager.normalize(saved) && here != landing.map(TabManager.normalize)
    }

    /// Tooltip: the name, plus the current page while away, like a pinned row's "Original / Current page".
    static func pageName(saved: String, away current: String?) -> String {
        guard let current, !current.isEmpty else { return saved }
        return String(localized: "\(saved) — \(current)", comment: "Tooltip of a favorite whose page moved on from the one it was saved with: the favorite's name, then the page it shows now.")
    }

    /// Which pages, in order, have left their saved URL.
    private(set) var awayParts: [Bool] = []

    /// Each page's open tab, in order (nil when not open).
    private var livePages: [Tab?] { [tab] + partners.indices.map { partnerTabs.indices.contains($0) ? partnerTabs[$0].tab : nil } }
    override var pressSinks: Bool { get { true } set {} }
    var iconImage: NSImage? { icon.image }
    var partnerIconImages: [NSImage?] { Array(pageIcons.dropFirst().prefix(partners.count).map(\.image)) }

    /// The page a click at `point` opens: the part of the tile it's in, as the pages share the page area; the first
    /// page for a favorite of one.
    func page(at point: NSPoint) -> Bookmark? {
        guard let bookmark, !partners.isEmpty else { return bookmark }
        let pages = [bookmark] + partners
        if let regions, regions.count == pages.count {
            let column = point.x > bounds.midX ? 1 : 0
            let row = (point.y > bounds.midY) == isFlipped ? 1 : 0
            let cell: UInt8 = 1 << (row * 2 + column)
            return regions.firstIndex { $0.cells & cell != 0 }.map { pages[$0] } ?? bookmark
        }
        return point.x > bounds.midX ? partners[0] : bookmark
    }
    var onClose: (() -> Void)?
    /// Shown under the pointer on every favorite that's open, the one you're on too, as a tab's is: a small ×
    /// tucked into the tile's top-right corner, clear of the icon even four to a row, and never past the tile's edge.
    private static let closeSide = Tokens.Sidebar.favoriteClose
    /// From the tile's top and right edges to the button: inside the tile's rounded corner, not on it.
    private static let closeInset = Tokens.Sidebar.favoriteCloseInset
    private lazy var closeButton: IconButton = {
        let button = IconButton(symbol: "xmark", size: Self.closeSide, symbolSize: Tokens.Sidebar.favoriteCloseGlyph, toolTip: String(localized: "Unload Page", comment: "Tooltip of a favorite's close button: unloads its page; the favorite stays."))
        button.tint = Tokens.Color.textSecondary
        button.wantsLayer = true
        button.radius = Self.closeSide / 2
        // A small solid chip with a hairline, so the mark reads cleanly on any icon or tile behind it.
        button.showsFillAtRest = true
        button.layer?.borderWidth = Tokens.Metric.hairline
        button.layer?.borderColor = cgColor(Tokens.Color.controlEdge)
        button.onClick = { [weak self] _ in self?.onClose?() }
        button.isHidden = true
        addSubview(button)
        return button
    }()
    /// While its page plays sound, or is muted: a speaker in the top-left corner, the chip the × is, as a tab's row
    /// has one beside its title. Clicking it mutes the page, or unmutes it.
    private lazy var audioButton: IconButton = {
        let button = IconButton(symbol: "speaker.wave.2", size: Self.closeSide, symbolSize: Tokens.Sidebar.favoriteCloseGlyph,
                                toolTip: String(localized: "Mute Tab", comment: "Tooltip of the speaker on a favorite whose page plays sound."))
        button.tint = Tokens.Color.textSecondary
        button.wantsLayer = true
        button.radius = Self.closeSide / 2
        button.showsFillAtRest = true
        button.layer?.borderWidth = Tokens.Metric.hairline
        button.layer?.borderColor = cgColor(Tokens.Color.controlEdge)
        button.onClick = { [weak self] _ in
            guard let tab = self?.tab else { return }
            tab.setMuted(!tab.isMuted)
        }
        button.isHidden = true
        addSubview(button)
        return button
    }()

    /// Developer Mode (#141): the icon of a favorite whose open page is in it has the chip a tab's row has
    /// (`FaviconView.developerBadge`), and its tooltip says so, with the host.
    private var inDeveloperMode: Bool { tab?.isDevelopment == true && !isPlaceholder }

    private func refreshDeveloperMode() {
        if inDeveloperMode { _ = themeToken }
        refreshLoading()
        stateDidChange(animated: false)
    }

    private func refreshAudio() {
        let shows = tab.map { $0.isPlayingAudio || $0.isMuted } ?? false
        guard shows || !audioButton.isHidden else { return }
        audioButton.isHidden = !shows
        let muted = tab?.isMuted == true
        audioButton.symbol = muted ? "speaker.slash" : "speaker.wave.2"
        audioButton.toolTip = muted ? String(localized: "Unmute Tab", comment: "Tooltip of the speaker on a favorite whose page is muted.")
            : String(localized: "Mute Tab", comment: "Tooltip of the speaker on a favorite whose page plays sound.")
        needsLayout = true
    }

    /// While ⌘ is held: the number that opens it with ⌘, in the corner its × uses (the × steps aside meanwhile).
    var number: Int? {
        didSet {
            guard oldValue != number else { return }
            if let number {
                let hint = numberHint ?? NumberHintView()
                if numberHint == nil { numberHint = hint; addSubview(hint) }
                hint.number = number
                layoutNumber()
                hint.show(true)
            } else {
                numberHint?.show(false)
            }
            stateDidChange(animated: false)
        }
    }
    private var numberHint: NumberHintView?
    private weak var tab: Tab?
    private var tabToken: SignalToken?
    /// A split or group favorite's other pages, while open.
    private struct WeakTab { weak var tab: Tab? }
    private var partnerTabs: [WeakTab] = []
    private var partnerTokens: [SignalToken] = []
    /// The Developer Mode chip follows the space's color as it changes, or another space is shown.
    private lazy var themeToken: SignalToken = Brand.themeChanged.observe { [weak self] in
        guard let self, self.inDeveloperMode else { return }
        self.icon.developerBadge = Brand.Theme.for(self).badge
    }
    /// An icon that arrives later (fetched, or saved by a visit) shows at once, not only after a relaunch.
    private var iconToken: SignalToken?
    var isPlaceholder = false { didSet { icon.isHidden = isPlaceholder; stateDidChange(animated: false) } }
    /// On the empty tile: a picture of the favorite being copied with ⌥, faint, where the copy would go, instead of the
    /// drop target's look.
    var standIn: NSImage? {
        didSet {
            guard standIn !== oldValue else { return }
            standView.image = standIn
            standView.frame = bounds
            standView.isHidden = standIn == nil
            stateDidChange(animated: false)
        }
    }
    private lazy var standView: NSImageView = {
        let view = NSImageView()
        view.imageScaling = .scaleAxesIndependently
        view.alphaValue = CarriedCopy.faint
        view.autoresizingMask = [.width, .height]
        view.isHidden = true
        addSubview(view)
        return view
    }()

    init(bookmark: Bookmark?, partners: [Bookmark] = []) {
        self.bookmark = bookmark
        self.partners = partners
        super.init(frame: .zero)
        layer?.cornerRadius = Tokens.Sidebar.favoriteRadius
        layer?.cornerCurve = .continuous
        addSubview(icon)
        partnerIcon.isHidden = partners.isEmpty
        addSubview(partnerIcon)
        makeExtraIcons()
        dropHalf.wantsLayer = true
        dropHalf.layer?.cornerRadius = Tokens.Sidebar.favoriteRadius - Tokens.Metric.dropInset
        dropHalf.layer?.cornerCurve = .continuous
        dropHalf.layer?.borderWidth = Tokens.Metric.dropEdge
        dropHalf.isHidden = true
        addSubview(dropHalf, positioned: .below, relativeTo: icon)
        setAccessibilityRole(.button)
        describe()
    }

    required init?(coder: NSCoder) { fatalError() }

    /// The same favorite, changed (renamed, another address, its group laid out anew): its name and icons follow.
    func update(_ bookmark: Bookmark, partners: [Bookmark], regions: [TileRegion]? = nil) {
        let changed = bookmark != self.bookmark || partners != self.partners
        let placed = partners.count > 1 ? regions : nil
        if placed != self.regions { self.regions = placed; needsLayout = true }
        self.bookmark = bookmark
        self.partners = partners
        makeExtraIcons()
        if changed { describe() }
    }

    /// One icon view for each of a group's third and fourth pages.
    private func makeExtraIcons() {
        while extraIcons.count < partners.count - 1 {
            let view = FaviconView()
            addSubview(view, positioned: .above, relativeTo: partnerIcon)
            extraIcons.append(view)
        }
        partnerIcon.isHidden = partners.isEmpty
        for (i, view) in extraIcons.enumerated() { view.isHidden = i >= partners.count - 1 }
    }

    /// Page names in order; an away page with its current page.
    private var name: String {
        guard let bookmark else { return "" }
        let live = livePages
        return Words.list(([bookmark] + partners).enumerated().map { i, page in
            let away = awayParts.indices.contains(i) && awayParts[i]
            return Self.pageName(saved: page.title, away: away ? live[i]?.displayTitle : nil)
        })
    }

    private func refreshAway() {
        guard let bookmark else { awayParts = []; return }
        let live = livePages
        let away = ([bookmark] + partners).enumerated().map { i, page in
            live[i].map { Self.isAway(current: $0.url, saved: page.url, landing: $0.pinnedLanding) } ?? false
        }
        guard away != awayParts else { return }
        awayParts = away
        setAccessibilityLabel(name)
        refreshIcon()
    }

    private func describe() {
        let name = self.name
        toolTip = name
        setAccessibilityLabel(name)
        refreshIcon()
        // Only its own sites' icons arriving redraw it.
        let keys = Set(([bookmark] + partners.map { Optional($0) }).compactMap { $0.flatMap { FaviconStore.shared.iconKey(for: $0.url) } })
        iconToken = FaviconStore.shared.updated.observe { [weak self] key in
            guard let self, keys.contains(key), self.tab?.favicon == nil || self.tab?.isLoading != true else { return }
            self.refreshIcon()
        }
    }

    /// Follows the favorite's page (and a split or group favorite's other pages), so the tile shows the loading ribbon
    /// while it loads, like a tab does, and its open edge only while one of them is loaded.
    func track(_ tab: Tab?, partners: [Tab?] = []) {
        if partners.map({ $0.map(ObjectIdentifier.init) }) != partnerTabs.map({ $0.tab.map(ObjectIdentifier.init) }) {
            partnerTabs = partners.map { WeakTab(tab: $0) }
            partnerTokens = partners.compactMap { $0 }.map { page in
                page.changed.observe { [weak self] change in
                    if change == .webView || change == .url || change == .title || change == .favicon || change == .loading { self?.refreshLoading() }
                }
            }
        }
        guard tab !== self.tab else { refreshLoading(); return }
        self.tab = tab
        tabToken = tab?.changed.observe { [weak self] change in
            if change == .loading || change == .favicon || change == .webView || change == .url || change == .title { self?.refreshLoading() }
            if change == .audio || change == .webView { self?.refreshAudio() }
            if change == .developer { self?.refreshDeveloperMode() }
        }
        refreshLoading()
        refreshAudio()
        refreshDeveloperMode()
    }

    private func refreshLoading() {
        let live = livePages
        for (page, view) in zip(live, pageIcons) { view.isLoading = (page?.isLoading ?? false) && !(page?.isSuspended ?? true) }
        isOpen = TabRowView.showsOpenEdge(pinned: true, loaded: live.compactMap { $0?.isLoaded })
        refreshAway()
        let name = self.name
        // Favorites have no hover card, so the tooltip explains an unloaded page (asleep and memory freed, or not loaded since
        // relaunch). Shown without an edge, like an unopened favorite.
        let notes = [inDeveloperMode ? TabRowView.developerTip(for: tab?.url) : nil, tab?.notLoadedNote].compactMap { $0 }
        toolTip = ([name].filter { !$0.isEmpty } + notes).joined(separator: "\n")
        if awayParts.first != true, let image = tab?.displayIcon, !(tab?.isLoading ?? false) { icon.image = image; needsLayout = true }
        refreshAwayIcons()
    }

    func refreshIcon() {
        guard let bookmark else { return }
        for (i, (partner, view)) in zip(partners, pageIcons.dropFirst()).enumerated() where !isAway(part: i + 1) {
            if let image = partner.displayIcon {
                view.image = image
            } else {
                // Back to its site's icon, not fetched yet: the one you chose doesn't stay meanwhile.
                if view.image.map(IconChoice.isPageIcon) == true { view.image = nil }
                FaviconStore.shared.prefetch(for: partner.url)
            }
        }
        if isAway(part: 0) {
            // Current page's icon: `refreshAwayIcons`.
        } else if let image = bookmark.displayIcon {
            icon.image = image
            needsLayout = true
        } else {
            if icon.image.map(IconChoice.isPageIcon) == true { icon.image = nil; needsLayout = true }
            FaviconStore.shared.prefetch(for: bookmark.url)
        }
        refreshAwayIcons()
    }

    private func isAway(part: Int) -> Bool { awayParts.indices.contains(part) && awayParts[part] }

    /// An away page shows its current page's icon with the saved icon as a small corner badge, so the tile is still
    /// recognizable. Tooltip names both; the menu goes back. Only once that icon is known (`awayIcon`); until then the
    /// saved icon, no badge.
    private func refreshAwayIcons() {
        guard let bookmark else { return }
        let live = livePages
        for (i, (page, view)) in zip([bookmark] + partners, pageIcons).enumerated() {
            let now = Self.awayIcon(away: isAway(part: i), current: live[i]?.favicon)
            view.originalIcon = now == nil ? nil : page.displayIcon ?? FaviconView.globeIcon
            if let now {
                if view.image !== now { view.image = now; needsLayout = true }
            } else if isAway(part: i) {
                guard let own = page.displayIcon else { FaviconStore.shared.prefetch(for: page.url); continue }
                if view.image !== own { view.image = own; needsLayout = true }
            }
        }
    }

    /// Icon for an away page: the current page's once known; nil draws the saved icon with no badge.
    static func awayIcon(away: Bool, current: NSImage?) -> NSImage? { away ? current : nil }

    override func layout() {
        super.layout()
        refreshCardShadowPath()
        // Big enough to read at a glance when the site gives a sharp icon; a small one stays at a tab's 16pt rather
        // than being stretched and blurred.
        let inset = Tokens.Metric.dropInset
        dropHalf.frame = NSRect(x: splitSide == 1 ? bounds.midX : inset, y: inset, width: bounds.width / 2 - inset, height: bounds.height - inset * 2)
        dropHalf.color = Tokens.Color.accent.withAlphaComponent(Tokens.Color.dropAlpha)
        dropHalf.layer?.borderColor = cgColor(Tokens.Color.accent.withAlphaComponent(Tokens.Color.dropEdgeAlpha))
        if let regions, regions.count == partners.count + 1, partners.count > 1 {
            // A tile group: a small icon for each page, placed as the pages share the page area, in a grid of two
            // columns and two rows; a half sits across the two cells it covers.
            let rowGap: CGFloat = 2, columnGap = Tokens.Space.x1
            let size = min(Tokens.Sidebar.favicon, floor((bounds.height - Tokens.Space.x1 * 2 - rowGap) / 2),
                           floor((bounds.width - inset * 2 - columnGap) / 2))
            let columns = [bounds.midX - (size + columnGap) / 2, bounds.midX + (size + columnGap) / 2]
            let top = bounds.midY + (isFlipped ? -1 : 1) * (size + rowGap) / 2, bottom = bounds.midY + (isFlipped ? 1 : -1) * (size + rowGap) / 2
            let rows = [top, bottom]
            for (region, view) in zip(regions, pageIcons) {
                let x = region.columns.map { columns[$0] }.reduce(0, +) / CGFloat(region.columns.count)
                let y = region.rows.map { rows[$0] }.reduce(0, +) / CGFloat(region.rows.count)
                view.frame = NSRect(x: x - size / 2, y: y - size / 2, width: size, height: size).integral
            }
        } else if !partners.isEmpty {
            // A split: both pages' icons side by side, at a tab's size. In the narrowest tiles they move closer, then
            // shrink, so the two always fit inside it.
            let room = bounds.width - inset * 2
            let gap = max(2, min(Tokens.Space.x1, room - Tokens.Sidebar.favicon * 2))
            let size = min(Tokens.Sidebar.favicon, floor((room - gap) / 2))
            let x = (bounds.width - size * 2 - gap) / 2, y = (bounds.height - size) / 2
            icon.frame = NSRect(x: x, y: y, width: size, height: size).integral
            partnerIcon.frame = NSRect(x: x + size + gap, y: y, width: size, height: size).integral
        } else {
            // Every favorite at one size: a site's own 32px icon is drawn up to it with the best filtering, only a
            // 16px one stays at a tab's size rather than blur.
            // An icon you chose is drawn, never blurred: always the larger size.
            let size = icon.image.map { IconChoice.isPageIcon($0) || FaviconStore.sharpSide(of: $0) >= Self.iconSide } == true ? Self.iconSide : Tokens.Sidebar.favicon
            icon.frame = NSRect(x: (bounds.width - size) / 2, y: (bounds.height - size) / 2, width: size, height: size).integral
        }
        let side = Self.closeSide, edge = Self.closeInset
        closeButton.frame = NSRect(x: bounds.width - side - edge, y: isFlipped ? edge : bounds.height - side - edge, width: side, height: side)
        if !audioButton.isHidden { audioButton.frame = NSRect(x: edge, y: isFlipped ? edge : bounds.height - side - edge, width: side, height: side) }
        layoutNumber()
    }

    /// The number tucked into the top-right corner, as far in as the ×: the digit alone, as the × is one mark, so it
    /// stays clear of the icon however narrow the tile.
    private func layoutNumber() {
        guard let hint = numberHint, number != nil else { return }
        let edge = Self.closeInset, height = NumberHintView.height
        hint.showsCommand = false
        hint.frame = NSRect(x: bounds.width - edge - hint.width, y: isFlipped ? edge : bounds.height - height - edge, width: hint.width, height: height)
    }

    override func stateDidChange(animated: Bool) {
        // VoiceOver says which favorite you're on and which are open, as it does for tab rows.
        let state = isSelected ? String(localized: "current tab", comment: "Spoken by VoiceOver after a tab row's name: it's the tab you're on.") : isOpen ? String(localized: "open", comment: "Spoken by VoiceOver after a favorite's name: its page is loaded.") : nil
        let mode = inDeveloperMode ? DeveloperTool.modeName : nil
        let value = [state, mode].compactMap { $0 }.joined(separator: String(localized: "accessibility.state-separator", defaultValue: ", ", comment: "Separates the states VoiceOver reads after a tab row's name, like “current tab, playing audio”."))
        setAccessibilityValue(value.isEmpty ? nil : value)
        setAccessibilitySelected(isSelected)
        // In the space's color, so it follows the space as the tile's own fill does.
        icon.developerBadge = inDeveloperMode ? Brand.Theme.for(self).badge : nil
        if isPlaceholder {
            // Where the first favorite will land: the drop target's look. Where a copy will, the favorite, faint.
            let copy = standIn != nil
            layer?.backgroundColor = copy ? nil : cgColor(Tokens.Color.accent.withAlphaComponent(Tokens.Color.dropAlpha))
            layer?.borderColor = copy ? nil : cgColor(Tokens.Color.accent.withAlphaComponent(Tokens.Color.dropEdgeAlpha))
            layer?.borderWidth = copy ? 0 : Tokens.Metric.dropEdge
            return
        }
        closeButton.isHidden = !(isOpen && isHovered) || number != nil
        let alpha = Self.iconAlpha(Self.look(selected: isSelected, loaded: [isOpen]), hovered: isHovered)
        for view in pageIcons where view.alphaValue != alpha { view.alphaValue = alpha }
        // Space-tinted tile, lighter on hover; brighter with a fine edge while loaded. The current one uses the selected card.
        let fill = isSelected ? (isHovered ? Tokens.Chrome.cardHover : Tokens.Chrome.card)
            : isPressed ? Tokens.Chrome.fieldPressed
            : isOpen ? (isHovered ? Tokens.Chrome.openTileHover : Tokens.Chrome.openTile)
            : isHovered ? Tokens.Chrome.fieldHover : Tokens.Chrome.field
        layer?.set(backgroundColor: cgColor(fill), animated: animated && !isHovered, duration: Tokens.Motion.selection)
        Tokens.Motion.withoutAnimation {
            layer?.borderWidth = isSelected || isOpen ? Tokens.Metric.hairline : 0
            layer?.borderColor = cgColor(isSelected ? Tokens.Chrome.cardEdge : Tokens.Chrome.openEdge)
            setCardShadow(isSelected)
        }
        setCardRim(isSelected)
    }

    private static var iconSide: CGFloat { Tokens.Sidebar.favoriteIcon }
}

/// The row a carried favorite turns into over the tab list: its page, or a split's or tile group's pages side by side
/// with a hairline between each, as the row will look there. Also a page pulled out of its row on its own.
final class CarriedRow: NSView {
    private let parts: [SidebarRowView]
    private let dividers: [ColorView]

    convenience init(_ favorite: Bookmark, icon: NSImage?, partners: [Bookmark], partnerIcons: [NSImage?]) {
        self.init(titles: ([favorite] + partners).map(\.title), icons: [icon] + partnerIcons)
    }

    /// A row of pages with these names and icons, in order.
    init(titles: [String], icons: [NSImage?]) {
        parts = titles.map { _ in SidebarRowView() }
        dividers = titles.dropFirst().map { _ in ColorView(color: Tokens.Color.separator) }
        super.init(frame: .zero)
        for (i, part) in parts.enumerated() {
            // Three or four parts are too narrow for names: their icons alone, as the row shows them.
            part.title.stringValue = parts.count > 2 ? "" : titles[i]
            part.icon.image = icons.indices.contains(i) ? icons[i] : nil
            addSubview(part)
        }
        dividers.forEach(addSubview)
    }

    /// The row drawn at `size`, as it would look in `appearance`: the faint stand-in the list makes room for.
    func picture(size: NSSize, appearance: NSAppearance) -> NSImage? {
        self.appearance = appearance
        frame = NSRect(origin: .zero, size: size)
        layoutSubtreeIfNeeded()
        guard let rep = bitmapImageRepForCachingDisplay(in: bounds) else { return nil }
        cacheDisplay(in: bounds, to: rep)
        let image = NSImage(size: size)
        image.addRepresentation(rep)
        return image
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let width = bounds.width / CGFloat(parts.count)
        for (i, part) in parts.enumerated() {
            let x = floor(width * CGFloat(i))
            part.frame = NSRect(x: x, y: 0, width: floor(width * CGFloat(i + 1)) - x, height: bounds.height)
            if i > 0 { dividers[i - 1].frame = NSRect(x: x, y: Tokens.Space.x2, width: Tokens.Metric.hairline, height: bounds.height - Tokens.Space.x4) }
        }
    }
}
