import AppKit
import Testing
@testable import Kavoom

/// Settings and History over the pages (`BrowserRootView.showSettings`) keep their place while the sidebar moves: they
/// move with the pages as the docked sidebar comes or goes, what's on them keeps beside the edge of the sidebar slid out
/// over them, and on their way out they fade where they were, whatever is laid out again meanwhile.
@MainActor
struct CoverPlaceTests {
    /// Stands in for Settings or History on the card.
    private final class Cover: NSView, CoverContent {
        var sideInsets: (leading: CGFloat, trailing: CGFloat) = (0, 0)
    }

    private func same(_ a: BrowserRootView.CoverRoom, _ b: BrowserRootView.CoverRoom) -> Bool {
        a.leading == b.leading && a.trailing == b.trailing
    }

    private func scene(shown: Bool = false) -> (window: BrowserWindow, root: BrowserRootView) {
        let window = BrowserWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 800))
        let root = BrowserRootView(sidebar: SidebarView())
        window.contentView = root
        if shown {
            // Out of sight: unseen, and off every screen, but shown, so the card goes as it does in a window.
            window.alphaValue = 0
            window.orderFrontRegardless()
            window.setFrameOrigin(NSPoint(x: -6000, y: 200))
        }
        root.layoutSubtreeIfNeeded()
        return (window, root)
    }

    @Test func theRoomBesideTheSlidOutSidebarIsWhatItCovers() {
        let card = NSRect(x: 8, y: 8, width: 1264, height: 784)
        let out = NSRect(x: 4, y: 4, width: 240, height: 792)
        #expect(same(BrowserRootView.coverRoom(card: card, sidebar: out, onRight: false), (236, 0)))
        let right = NSRect(x: 1036, y: 4, width: 240, height: 792)
        #expect(same(BrowserRootView.coverRoom(card: card, sidebar: right, onRight: true), (0, 236)))
        // Docked or out of sight, none.
        #expect(same(BrowserRootView.coverRoom(card: card, sidebar: nil, onRight: false), (0, 0)))
    }

    /// Docked from out over Settings, the sidebar slides the little way to the window's edge while the card shrinks from
    /// the whole page area to the room beside it: what's on the card keeps to the sidebar's edge on every step, rather
    /// than jumping to the card's edge as the slide starts and following it from there.
    @Test func dockingFromOutOverThemTheirContentKeepsToTheSidebarsEdge() {
        let bounds = NSRect(x: 0, y: 0, width: 1280, height: 800), width: CGFloat = 240
        func area(_ docked: Bool) -> NSRect {
            BrowserRootView.pageArea(in: bounds, sidebarVisible: docked, sidebarWidth: width, edgeToEdge: false, borderless: false, topBar: false)
        }
        let out = BrowserRootView.sidebarFrame(in: bounds, width: width, visible: false, revealed: true, onRight: false)
        let docked = BrowserRootView.sidebarFrame(in: bounds, width: width, visible: true, revealed: false, onRight: false)
        let from = BrowserRootView.coverRoom(card: area(false), sidebar: out, onRight: false)
        let to = BrowserRootView.coverRoom(card: area(true), sidebar: nil, onRight: false)
        for step in 0...10 {
            let share = CGFloat(step) / 10
            let cardEdge = round(area(false).minX + (area(true).minX - area(false).minX) * share)
            let room = BrowserRootView.coverRoom(from, to, at: share)
            let sidebarEdge = out.maxX + (docked.maxX - out.maxX) * share
            #expect(abs(cardEdge + room.leading - sidebarEdge) <= 1, "at \(share)")
        }
        // And it ends where it rests docked: beside the sidebar, nothing of the card under it.
        #expect(same(BrowserRootView.coverRoom(from, to, at: 1), (0, 0)))
    }

    /// The pages slide as the docked sidebar goes, and Settings' card with them: a layout partway, as a tab opened or
    /// closed then brings, leaves it to the slide instead of jumping it to where the slide ends, and that end is the
    /// page area's, where it rests.
    @Test func aLayoutPartwayLeavesTheCardToTheSlide() throws {
        guard !Tokens.Motion.reduceMotion else { return }
        let (window, root) = scene()
        defer { root.cardTween?.stop(); window.close() }
        root.setSidebarVisible(true, animated: false)
        root.showSettings(Cover(), animated: false)
        root.layoutSubtreeIfNeeded()
        let before = root.settingsCard.frame
        root.setSidebarVisible(false, animated: true)
        root.needsLayout = true
        root.layoutSubtreeIfNeeded()
        #expect(root.settingsCard.frame == before)
        let tween = try #require(root.cardTween)
        let end = BrowserRootView.pageArea(in: root.bounds, sidebarVisible: false, sidebarWidth: root.sidebarWidth, edgeToEdge: root.isEdgeToEdge,
                                           borderless: BrowserRootView.isBorderless, topBar: false, onRight: root.sidebarOnRight)
        #expect(tween.target(of: root.settingsCard) == end)
        #expect(tween.target(of: root.card) == end)
    }

    /// Docked from out over Settings (⌘S), the card and the room it leaves the sidebar ride the pages' slide: neither
    /// jumps as it starts, and they end where the page does, beside the docked sidebar, none of it under it.
    @Test func dockedFromOutOverThemTheyRideThePagesSlide() throws {
        guard !Tokens.Motion.reduceMotion else { return }
        let (window, root) = scene()
        defer { root.cardTween?.stop(); window.close() }
        root.setSidebarVisible(false, animated: false)
        root.reveal(true)
        let cover = Cover()
        root.showSettings(cover, animated: false)
        root.layoutSubtreeIfNeeded()
        let room = cover.sideInsets, frame = root.settingsCard.frame
        try #require(room.leading > 0 || room.trailing > 0)
        root.setSidebarVisible(true, animated: true)
        root.needsLayout = true
        root.layoutSubtreeIfNeeded()
        #expect(same(cover.sideInsets, room))
        #expect(root.settingsCard.frame == frame)
        let tween = try #require(root.cardTween), glide = try #require(root.coverRoomGlide)
        #expect(glide.tween === tween && same(glide.to, (0, 0)))
        #expect(tween.target(of: root.settingsCard) != nil && tween.target(of: root.settingsCard) == tween.target(of: root.card))
    }

    /// Closed as the sidebar docks from out over them (⌘S, then Esc or a page opened at once): the pages' slide carries
    /// the going card on, and what's on it keeps beside the sidebar's edge as it fades, rather than riding off with the
    /// card's edge by as much as the sidebar's width; a layout partway leaves both to the slide.
    @Test func closedAsTheSidebarDocksFromOutOverThemTheyKeepToItsEdge() throws {
        guard !Tokens.Motion.reduceMotion else { return }
        let (window, root) = scene(shown: true)
        defer { root.cardTween?.stop(); window.orderOut(nil); window.close() }
        root.setSidebarVisible(false, animated: false)
        root.reveal(true)
        let cover = Cover()
        root.showSettings(cover, animated: false)
        root.layoutSubtreeIfNeeded()
        let out = root.sidebarFrame
        try #require(cover.sideInsets.leading > 0 || cover.sideInsets.trailing > 0)
        root.setSidebarVisible(true, animated: true)
        let docked = root.sidebarFrame
        root.showSettings(nil, animated: true)
        let tween = try #require(root.cardTween)
        try #require(tween.target(of: root.settingsCard) != nil && !root.settingsCard.isHidden)
        /// Where what's on the card starts beside the sidebar, and where the sidebar's edge has got to.
        func edges() -> (content: CGFloat, sidebar: CGFloat) {
            let card = root.settingsCard.frame, room = cover.sideInsets, share = tween.fraction
            return root.sidebarOnRight
                ? (card.maxX - room.trailing, out.minX + (docked.minX - out.minX) * share)
                : (card.minX + room.leading, out.maxX + (docked.maxX - out.maxX) * share)
        }
        let start = CACurrentMediaTime()
        tween.step(at: start)
        tween.step(at: start + tween.duration / 2)
        try #require(tween.fraction > 0 && tween.fraction < 1)
        let partway = edges()
        #expect(abs(partway.content - partway.sidebar) <= 1)
        root.needsLayout = true
        root.layoutSubtreeIfNeeded()
        #expect(edges().content == partway.content)
        // And it ends beside the docked sidebar, none of the card under it.
        tween.step(at: start + tween.duration)
        #expect(!tween.isRunning)
        let end = edges()
        #expect(abs(end.content - end.sidebar) <= 1)
        #expect(same(cover.sideInsets, (0, 0)))
    }

    /// The sidebar coming out over Settings already showing (hidden with ⌘S while they showed, then brought out at the
    /// window's edge): what's on them starts where it was and moves aside with the sidebar, to the room beside it,
    /// rather than jumping aside as the slide starts.
    @Test func theSidebarComingOutOverThemTheirContentMovesAsideWithIt() throws {
        guard !Tokens.Motion.reduceMotion else { return }
        let (window, root) = scene()
        defer { root.coverRoomGlide?.tween.stop(); window.close() }
        root.setSidebarVisible(false, animated: false)
        let cover = Cover()
        root.showSettings(cover, animated: false)
        root.layoutSubtreeIfNeeded()
        try #require(same(cover.sideInsets, (0, 0)))
        root.reveal(true)
        root.needsLayout = true
        root.layoutSubtreeIfNeeded()
        #expect(same(cover.sideInsets, (0, 0)))
        let glide = try #require(root.coverRoomGlide)
        #expect(glide.tween.isRunning)
        let beside = BrowserRootView.coverRoom(card: root.settingsCard.frame, sidebar: root.sidebarFrame, onRight: root.sidebarOnRight)
        #expect(same(glide.to, beside))
        #expect(beside.leading > 0 || beside.trailing > 0)
    }

    /// Closed with the sidebar out over them (Esc, ⌘W, ⌘T), the sidebar tucks away as they go: they fade where they were,
    /// beside where it was, rather than jumping into the room it left; and a split coming forward with the next tab
    /// doesn't lift the going card over the bar.
    @Test func goingTheyFadeWhereTheyWere() async throws {
        let (window, root) = scene(shown: true)
        defer { window.orderOut(nil); window.close() }
        root.showsTopBar = true
        root.setSidebarVisible(false, animated: false)
        root.reveal(true)
        let cover = Cover()
        root.showSettings(cover, animated: false)
        root.layoutSubtreeIfNeeded()
        let room = cover.sideInsets, frame = root.settingsCard.frame
        try #require(room.leading > 0 || room.trailing > 0)
        let order = root.subviews.firstIndex(of: root.settingsCard)
        root.reveal(false)
        root.showSettings(nil, animated: true)
        root.splitRatio = 0.5
        root.needsLayout = true
        root.layoutSubtreeIfNeeded()
        #expect(same(cover.sideInsets, room))
        #expect(root.settingsCard.frame == frame)
        #expect(root.subviews.firstIndex(of: root.settingsCard) == order)
        #expect(!root.settingsCard.isHidden)
        // Gone once it has faded, and laid out afresh the next time it shows.
        try await Task.sleep(for: .seconds(Tokens.Motion.spaceSwitch.duration * Tokens.Motion.debugSlowdown + 0.3))
        #expect(root.settingsCard.isHidden && root.settingsCard.cover == nil)
        root.splitRatio = nil
        root.showSettings(cover, animated: false)
        root.layoutSubtreeIfNeeded()
        #expect(same(cover.sideInsets, (0, 0)))
    }
}
