import Foundation
import JavaScriptCore
import WebKit
import Testing
@testable import Kavoom

/// The rules behind fixes that people would only notice going wrong: what Try Again re-runs, which saved logins
/// may fill where, and old data from a newer version still reading.
@MainActor
struct ShipFixesTests {
    @Test func tryAgainRunsOnlyWhatFailed() {
        let all: ImportCoordinator.Choice = [.passwords, .bookmarks, .history]
        // Chrome's passwords stayed locked: only passwords again, never history (which would double the counts).
        let locked = ImportProblem(message: "", fix: .retry, retries: ImportCoordinator.Choice.passwords.rawValue)
        #expect(ImportCoordinator.Choice.retrying([locked], else: all) == .passwords)
        // A primary password is about passwords too.
        let primary = ImportProblem(message: "", fix: .primaryPassword)
        #expect(ImportCoordinator.Choice.retrying([primary], else: all) == .passwords)
        // A problem that doesn't say what failed: everything, as before.
        let unknown = ImportProblem(message: "", fix: .retry)
        #expect(ImportCoordinator.Choice.retrying([unknown], else: all) == all)
        // Nothing to retry: everything.
        #expect(ImportCoordinator.Choice.retrying([], else: all) == all)
    }

    /// #272: with the sidebar hidden, a background new tab shows a note; with it visible the new row does, and over the desk there's no page for it.
    @Test func newTabNoteOnlyWithTheSidebarOutOfSight() {
        #expect(NewTabNote.shows(sidebarVisible: false, sidebarFloating: false, deskVisible: false))
        #expect(!NewTabNote.shows(sidebarVisible: true, sidebarFloating: false, deskVisible: false))
        #expect(!NewTabNote.shows(sidebarVisible: false, sidebarFloating: true, deskVisible: false))
        #expect(!NewTabNote.shows(sidebarVisible: false, sidebarFloating: false, deskVisible: true))
    }

    /// #272: the note shows the site until the title loads.
    @Test func newTabNoteNamesTheSiteUntilTheTitleComes() {
        let site = URL(string: "https://www.example.com/a")!
        // WebKit's empty tab for Open Link in New Tab: the site it's about to load.
        let empty = Tab(url: nil, spaceID: UUID())
        #expect(NewTabNote.title(of: empty, site: site) == "example.com")
        let loading = Tab(url: site, spaceID: UUID())
        #expect(NewTabNote.title(of: loading, site: nil) == "example.com")
        let titled = Tab(url: site, title: "Example Domain", spaceID: UUID())
        #expect(NewTabNote.title(of: titled, site: site) == "Example Domain")
        #expect(NewTabNote.announcement(for: "Example Domain").contains("Example Domain"))
    }

    @Test func oldHTTPLoginsFillOnTheSecureSiteOnly() throws {
        let http = try #require(Origin(URL(string: "http://example.com/login")))
        let https = try #require(Origin(URL(string: "https://example.com/")))
        let other = try #require(Origin(URL(string: "https://example.org/")))
        let port = try #require(Origin(URL(string: "https://example.com:8443/")))
        #expect(https.fills(on: https))
        #expect(http.fills(on: https))       // upgraded to the secure page
        #expect(!https.fills(on: http))      // never the other way round
        #expect(!http.fills(on: other))      // never another site
        #expect(!http.fills(on: port))       // nor another port
    }

    @Test func unknownSpaceColourStillReads() throws {
        let json = Data(#"["sky", "ultraviolet", "mint"]"#.utf8)
        let colours = try JSONDecoder().decode([SpaceColor].self, from: json)
        #expect(colours == [.sky, .graphite, .mint])
    }

    @Test func aPageInFullScreenKeepsTheSizeWebKitGaveIt() {
        let card = PageCardView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        // The tab is kept for the whole test: the card shows a page in its tab's holder, and finds none without the tab.
        let tab = Tab(url: nil, spaceID: UUID(), configuration: WKWebViewConfiguration())
        let webView = tab.ensureWebView()
        card.show(webView)
        card.layoutSubtreeIfNeeded()
        #expect(webView.frame.size == NSSize(width: 800, height: 600))
        // A video goes full screen: WebKit takes the page into a window of its own, the size of the screen.
        let screen = NSView(frame: NSRect(x: 0, y: 0, width: 1512, height: 949))
        screen.addSubview(webView)
        webView.frame = screen.bounds
        // The card lays itself out meanwhile (the page shown changes, the window resizes): the page isn’t its to size.
        card.showsHeader = false
        card.setFrameSize(NSSize(width: 700, height: 500))
        card.layoutSubtreeIfNeeded()
        #expect(webView.frame == screen.bounds)
    }

    @Test func aPageBackFromFullScreenBehindAnotherLeavesTheCard() throws {
        let card = PageCardView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        let videoTab = Tab(url: nil, spaceID: UUID(), configuration: WKWebViewConfiguration())
        let otherTab = Tab(url: nil, spaceID: UUID(), configuration: WKWebViewConfiguration())
        let video = videoTab.ensureWebView(), other = otherTab.ensureWebView()
        card.show(video)
        let holder = try #require(videoTab.pageHolder), clip = try #require(holder.superview)
        // In full screen, in WebKit's window, while you switch to another tab in the browser window: its holder stays
        // in the card, under the page now shown, for WebKit to put it back in.
        let fullScreen = NSView()
        fullScreen.addSubview(video)
        card.show(other)
        clip.addSubview(holder, positioned: .below, relativeTo: otherTab.pageHolder)
        // Its full screen ends: WebKit puts it back where it was.
        holder.addSubview(video)
        #expect(video.isDescendant(of: card))
        card.pageLeftFullScreen(video)
        #expect(!video.isDescendant(of: card))
        #expect(holder.superview == nil)
        #expect(other.isDescendant(of: card))
        // The page shown is never taken out.
        card.pageLeftFullScreen(other)
        #expect(other.isDescendant(of: card))
    }
}

/// Passwords across one site's parts, never across sites, by the Public Suffix List.
struct SiteMatchingTests {
    @Test func findsTheRegistrableDomain() {
        #expect(PublicSuffix.registrableDomain("www.netflix.com") == "netflix.com")
        #expect(PublicSuffix.registrableDomain("news.bbc.co.uk") == "bbc.co.uk")
        #expect(PublicSuffix.registrableDomain("alice.github.io") == "alice.github.io")
        #expect(PublicSuffix.registrableDomain("co.uk") == nil)
        #expect(PublicSuffix.registrableDomain("github.io") == nil)
        #expect(PublicSuffix.registrableDomain("192.168.1.1") == nil)
        #expect(PublicSuffix.registrableDomain("localhost") == nil)
    }

    @Test func fillsAcrossOneSiteOnly() {
        func origin(_ s: String) -> Origin { Origin(URL(string: s))! }
        #expect(origin("https://www.netflix.com").fills(on: origin("https://netflix.com")))
        #expect(origin("https://m.facebook.com").fills(on: origin("https://www.facebook.com")))
        #expect(origin("http://www.example.com").fills(on: origin("https://login.example.com")))
        #expect(!origin("https://login.example.com").fills(on: origin("http://www.example.com")))   // never onto an insecure page
        #expect(!origin("https://alice.github.io").fills(on: origin("https://bob.github.io")))     // different owners
        #expect(!origin("https://bbc.co.uk").fills(on: origin("https://evil.co.uk")))
        #expect(!origin("https://example.com").fills(on: origin("https://example.com.evil.net")))
        #expect(!origin("https://example.com:8443").fills(on: origin("https://www.example.com")))
    }
}

/// Folders of pinned pages: kept together, in order, never holding pages that are gone.
struct BookmarkFolderTests {
    private func pages(_ names: String...) -> [Bookmark] { names.map { Bookmark(url: URL(string: "https://\($0).com")!, title: $0) } }

    @Test func gathersAFoldersPagesWhereTheFirstIs() {
        let b = pages("a", "b", "c", "d", "e")
        let folder = BookmarkFolder(name: "Work", bookmarkIDs: [b[3].id, b[1].id])
        let (list, folders) = Library.tidied(b, [folder])
        #expect(list.map(\.title) == ["a", "b", "d", "c", "e"])
        #expect(folders[0].bookmarkIDs == [b[1].id, b[3].id])   // the list's order
    }

    @Test func forgetsPagesThatAreGone() {
        let b = pages("a", "b")
        let gone = UUID()
        let (list, folders) = Library.tidied(b, [BookmarkFolder(name: "F", bookmarkIDs: [gone, b[1].id])])
        #expect(list.map(\.title) == ["a", "b"])
        #expect(folders[0].bookmarkIDs == [b[1].id])
    }

    @Test func leavesLoosePagesAndEmptyFoldersAlone() {
        let b = pages("a", "b", "c")
        let (list, folders) = Library.tidied(b, [BookmarkFolder(name: "Empty")])
        #expect(list.map(\.title) == ["a", "b", "c"])
        #expect(folders.count == 1 && folders[0].bookmarkIDs.isEmpty)
    }

    @Test func keepsTwoFoldersApart() {
        let b = pages("a", "b", "c", "d")
        let one = BookmarkFolder(name: "1", bookmarkIDs: [b[0].id, b[2].id])
        let two = BookmarkFolder(name: "2", bookmarkIDs: [b[1].id, b[3].id])
        let (list, _) = Library.tidied(b, [one, two])
        #expect(list.map(\.title) == ["a", "c", "b", "d"])
    }

    @Test func keepsASubfolderInsideItsParent() {
        let b = pages("a", "b", "c", "d", "e")
        let outer = BookmarkFolder(name: "Outer", bookmarkIDs: [b[1].id])
        var inner = BookmarkFolder(name: "Inner", bookmarkIDs: [b[4].id, b[3].id])
        inner.parentID = outer.id
        let (list, folders) = Library.tidied(b, [outer, inner])
        // Outer's own page, then Inner's pages, all together where Outer's first page was.
        #expect(list.map(\.title) == ["a", "b", "d", "e", "c"])
        #expect(folders.pages(in: outer.id) == Set([b[1].id, b[3].id, b[4].id]))
        #expect(folders.depth(of: inner.id) == 1)
    }

    @Test func aFolderNeverEndsUpInsideItself() {
        let b = pages("a", "b")
        var one = BookmarkFolder(name: "1", bookmarkIDs: [b[0].id])
        var two = BookmarkFolder(name: "2", bookmarkIDs: [b[1].id])
        one.parentID = two.id
        two.parentID = one.id
        let (list, folders) = Library.tidied(b, [one, two])
        #expect(list.count == 2)
        #expect(folders.contains { $0.parentID == nil })
    }

    @Test func anEmptySubfolderSitsAtTheTopOfItsParent() {
        let b = pages("a", "b")
        let outer = BookmarkFolder(name: "Outer", bookmarkIDs: [b[0].id, b[1].id])
        var empty = BookmarkFolder(name: "Empty")
        empty.parentID = outer.id
        let (list, folders) = Library.tidied(b, [outer, empty])
        #expect(list.map(\.title) == ["a", "b"])
        #expect(folders.children(of: outer.id).map(\.name) == ["Empty"])
    }

    @Test func olderLibrariesWithoutFoldersStillLoad() throws {
        let json = Data(#"{"id":"6B1E4C1E-0000-4000-8000-000000000002","name":"Home","color":"sky","bookmarks":[]}"#.utf8)
        let space = try JSONDecoder().decode(SpaceInfo.self, from: json)
        #expect(space.folders == nil)
    }

    // MARK: Swiping back and forward

    /// The swipe arrow comes in over the page from its edge, never over the sidebar, the next pane or the window edge.
    @Test func swipeArrowStaysInsideTheCard() {
        let page = NSRect(x: 300, y: 0, width: 800, height: 600)
        let margin = Tokens.Space.x2
        // Back: a margin in from the card's edge at first, further in as the fingers go.
        let start = SwipeArrowView.frame(in: page, slide: 0, back: true)
        #expect(start.minX == page.minX + margin)
        let along = SwipeArrowView.frame(in: page, slide: 20, back: true)
        #expect(along.minX == page.minX + margin + 20)
        // Forward: same from the right edge.
        let forward = SwipeArrowView.frame(in: page, slide: 0, back: false)
        #expect(forward.maxX == page.maxX - margin)
        // Vertically centered either way.
        #expect(along.midY == page.midY)
    }

    private func decide(dx: CGFloat, dy: CGFloat = 0, back: Bool = true, forward: Bool = false,
                        scrolls: (left: Bool, right: Bool)? = (false, false), page: SwipeDecision.Page = .left,
                        waited: TimeInterval = 0.02, overFrame: Bool = false) -> SwipeDecision {
        SwipeDecision.decide(dx: dx, dy: dy, canGoBack: back, canGoForward: forward, pageScrolls: scrolls, page: page,
                             waited: waited, overFrame: overFrame)
    }

    @Test func swipeGoesBackOnAPlainPage() {
        // A scroll toward the left edge goes back (fingers to the right, with natural scrolling), once it has gone
        // far enough to tell.
        #expect(decide(dx: 4) == .undecided)
        #expect(decide(dx: 14) == .track(-1))
        #expect(decide(dx: -14, forward: true) == .track(1))
        // Nowhere to go, or mostly down the page: a scroll.
        #expect(decide(dx: -14) == .ignore)
        #expect(decide(dx: 14, dy: 13) == .ignore)
        // A page that scrolls sideways that way keeps it.
        #expect(decide(dx: 14, scrolls: (true, false)) == .ignore)
        #expect(decide(dx: 14, scrolls: (false, true)) == .track(-1))
    }

    @Test func swipeFollowsTheMacsScrollingDirection() {
        // dx is the scroll, as macOS reports it after its scrolling direction setting: back is a scroll toward the
        // page's left edge, as in Safari. With natural scrolling that's fingers to the right; without it, fingers to
        // the left. Either way, a page with room on its left keeps a back swipe, and room on its right a forward one.
        #expect(decide(dx: 14, back: true, forward: true) == .track(-1))
        #expect(decide(dx: -14, back: true, forward: true) == .track(1))
        #expect(decide(dx: 14, back: true, forward: true, scrolls: (true, false)) == .ignore)
        #expect(decide(dx: 14, back: true, forward: true, scrolls: (false, true)) == .track(-1))
        #expect(decide(dx: -14, back: true, forward: true, scrolls: (false, true)) == .ignore)
        #expect(decide(dx: -14, back: true, forward: true, scrolls: (true, false)) == .track(1))
    }

    @Test func swipeLeavesPagesThatPanThemselves() {
        // Canva, Figma, Google Maps: the page cancelled the gesture's sideways scrolls, so it has the gesture, even
        // before the fingers have gone far.
        #expect(decide(dx: 4, page: .took) == .ignore)
        #expect(decide(dx: 40, page: .took) == .ignore)
        #expect(decide(dx: -40, forward: true, page: .took) == .ignore)
    }

    @Test func swipeWaitsBrieflyForThePagesAnswer() {
        // Not heard from the page yet: a moment's wait, with the page still getting the gesture, then on without it.
        #expect(decide(dx: 14, page: .unknown, waited: 0.01) == .undecided)
        #expect(decide(dx: 14, page: .unknown, waited: SwipeDecision.answerWait) == .track(-1))
        // An answer that it left them ends the wait at once.
        #expect(decide(dx: 14, page: .left, waited: 0.001) == .track(-1))
        // Nothing to wait for when the swipe couldn't go anyway.
        #expect(decide(dx: -14, page: .unknown, waited: 0.001) == .ignore)
    }

    @Test func swipeOverAFrameWaitsForTheFramesAnswer() {
        // Excel's sheet is in a frame the page around it can't see into: the frame's answer decides, and a busy
        // web app gets a little longer to give it than a plain page.
        #expect(decide(dx: 14, page: .unknown, waited: SwipeDecision.answerWait, overFrame: true) == .undecided)
        #expect(decide(dx: 14, page: .unknown, waited: SwipeDecision.frameWait, overFrame: true) == .track(-1))
        // The frame kept it (its sheet scrolls there, or it asked for no overscroll), or left it.
        #expect(decide(dx: 14, page: .took, waited: 0.001, overFrame: true) == .ignore)
        #expect(decide(dx: 14, page: .left, waited: 0.001, overFrame: true) == .track(-1))
        // Not yet known what's under the pointer: the longer wait too.
        #expect(decide(dx: 14, scrolls: nil, page: .unknown, waited: SwipeDecision.answerWait) == .undecided)
        #expect(decide(dx: 14, scrolls: nil, page: .left, waited: 0.001) == .track(-1))
    }

    /// A page pinched in pans sideways with two fingers until it's at its edge; only there do they go back or forward.
    /// WebKit's pinned edges (`_pinnedState`, a mask of `CGRectEdge`s) say which way it can still go.
    @Test func aPinchedInPageKeepsTheSwipeUntilItsEdge() {
        let left: UInt = 1 << UInt(CGRectEdge.minXEdge.rawValue), right: UInt = 1 << UInt(CGRectEdge.maxXEdge.rawValue)
        let top: UInt = 1 << UInt(CGRectEdge.minYEdge.rawValue)
        // In the middle: it pans either way, and the swipe back is the page's.
        let middle = SwipeDecision.room(pinned: 0)
        #expect(middle == (true, true))
        #expect(decide(dx: 14, scrolls: middle) == .ignore)
        // At its left edge (and its top): back goes back; forward, toward the right, still pans.
        let atLeft = SwipeDecision.room(pinned: left | top)
        #expect(atLeft == (false, true))
        #expect(decide(dx: 14, scrolls: atLeft) == .track(-1))
        #expect(decide(dx: -14, forward: true, scrolls: atLeft) == .ignore)
        // At its right edge: forward goes forward.
        let atRight = SwipeDecision.room(pinned: right)
        #expect(decide(dx: -14, forward: true, scrolls: atRight) == .track(1))
    }

    /// The progress values at which a swipe's moves tap, for moves given as (progress, flicking).
    private func taps(_ moves: [(CGFloat, Bool)]) -> [CGFloat] {
        var tap = SwipeTap()
        return moves.filter { tap.moved(progress: $0.0, flick: $0.1) }.map(\.0)
    }

    @Test func swipeTapsAsLettingGoWouldGo() {
        // A slow swipe taps at the mark.
        #expect(taps([(0.2, false), (0.6, false), (0.95, false), (1.05, false), (1.2, false)]) == [1.05])
        // A short flick taps as it gets fast, the fingers still on the pad, though it never reaches the mark.
        #expect(taps([(0.1, false), (0.2, false), (0.35, true), (0.5, true)]) == [0.35])
        // A fast swipe that flicks on its way to the mark taps once, slowing down before it or not.
        #expect(taps([(0.3, true), (0.7, true), (1.1, true)]) == [0.3])
        #expect(taps([(0.3, true), (0.6, false), (0.8, false), (1.1, false)]) == [0.3])
        // A fast swipe's jitter back under the mark doesn't tap again.
        #expect(taps([(0.4, true), (1.02, true), (0.98, true), (1.05, true)]) == [0.4])
        // Brought back under the mark and over it again: a tap each time, as before.
        #expect(taps([(1.05, false), (0.9, false), (1.05, false)]) == [1.05, 1.05])
        // A flick brought back to where it began, then flicked again: a tap each time.
        #expect(taps([(0.4, true), (0.6, false), (0.2, false), (0.4, true)]) == [0.4, 0.4])
    }

    @Test func swipeAnswersBelongToTheirGesture() {
        let began = 1_000_000.0
        // The first answer decides; one about the last gesture's momentum, answered late, doesn't count.
        #expect(SwipeDecision.page(.unknown, answered: true, at: began - 30, began: began) == .unknown)
        #expect(SwipeDecision.page(.unknown, answered: false, at: began + 8, began: began) == .left)
        #expect(SwipeDecision.page(.unknown, answered: true, at: began + 8, began: began) == .took)
        // Kept once, kept for the rest: a sheet that had room when the gesture started stays the page's after the
        // gesture scrolls it to its edge.
        #expect(SwipeDecision.page(.took, answered: false, at: began + 200, began: began) == .took)
        // Left at first, kept later (a page that cancels the scrolls after a few, or answers late while the arrow
        // shows): the page has it, and the arrow goes.
        #expect(SwipeDecision.page(.left, answered: true, at: began + 60, began: began) == .took)
    }

    /// Runs the swipe script's own decision in JavaScriptCore over made-up elements: `chain` from the one under the
    /// pointer outward, each a JavaScript object literal with its style.
    private func keeps(_ chain: [String], root: String = "null", ends: String = "[]", deltaX: Double,
                       prevented: Bool = false) throws -> Bool {
        let context = try #require(JSContext())
        let result = context.evaluateScript("""
        const chain = [\(chain.joined(separator: ", "))];
        chain.forEach((el, i) => { el.parentElement = chain[i + 1] || null; });
        const style = (el) => Object.assign({ overflowX: 'visible', overflowY: 'visible', overscrollBehaviorX: 'auto', direction: 'ltr' }, el.style);
        const room = (\(SwipeAnswers.sideways))(chain[0], style, \(root), \(ends));
        (\(SwipeAnswers.keeps))(room, \(deltaX), \(prevented))
        """)
        #expect(context.exception == nil)
        return try #require(result?.toBool() as Bool?)
    }

    private func grid(scrollLeft: Double, overscroll: String = "auto") -> String {
        "{ scrollWidth: 3000, clientWidth: 800, scrollHeight: 600, clientHeight: 600, scrollLeft: \(scrollLeft), style: { overflowX: 'auto', overscrollBehaviorX: '\(overscroll)' } }"
    }
    private let cell = "{ scrollWidth: 80, clientWidth: 80, style: {} }"

    @Test func swipeScriptKeepsWhatScrollsThatWay() throws {
        // Fingers to the right (back) move the content toward its left edge: the page's deltaX is negative, and the
        // sheet needs room on its left.
        #expect(try keeps([cell, grid(scrollLeft: 300)], deltaX: -12))
        #expect(try !keeps([cell, grid(scrollLeft: 0)], deltaX: -12))
        // At its left edge it still scrolls right, the other way.
        #expect(try keeps([cell, grid(scrollLeft: 0)], deltaX: 12))
        #expect(try !keeps([cell, grid(scrollLeft: 2200)], deltaX: 12))
        // Right to left, the start is at the right: scrollLeft runs from 0 down to minus the overflow.
        let rtl = "{ scrollWidth: 3000, clientWidth: 800, scrollLeft: 0, style: { overflowX: 'auto', direction: 'rtl' } }"
        #expect(try keeps([cell, rtl], deltaX: -12))
        #expect(try !keeps([cell, rtl], deltaX: 12))
        // A page a little too wide by accident doesn't count; a really wide one does.
        #expect(try !keeps([cell], root: "{ scrollWidth: 1040, clientWidth: 1000, scrollLeft: 20, style: {} }", deltaX: -12))
        #expect(try keeps([cell], root: "{ scrollWidth: 3000, clientWidth: 1000, scrollLeft: 20, style: {} }", deltaX: -12))
        // Nothing scrolls: a plain page leaves it to the swipe.
        #expect(try !keeps([cell, "{ scrollWidth: 1000, clientWidth: 1000, style: {} }"], deltaX: -12))
    }

    @Test func swipeScriptKeepsWhatAskedForNoOverscroll() throws {
        // A sheet at its edge that asked to keep its overscroll (Excel): no going back past it, either way.
        #expect(try keeps([cell, grid(scrollLeft: 0, overscroll: "none")], deltaX: -12))
        #expect(try keeps([cell, grid(scrollLeft: 0, overscroll: "contain")], deltaX: -12))
        // Only something that scrolls passes its overscroll on: the setting on a box that doesn't is nothing.
        #expect(try !keeps([cell, "{ scrollWidth: 800, clientWidth: 800, style: { overflowX: 'auto', overscrollBehaviorX: 'none' } }"], deltaX: -12))
        // The page's root or body asking for it turns off going back and forward there.
        #expect(try keeps([cell], ends: "[{ style: { overscrollBehaviorX: 'none' } }, null]", deltaX: -12))
        #expect(try keeps([cell], ends: "[{ style: {} }, { style: { overscrollBehaviorX: 'contain' } }]", deltaX: 12))
        #expect(try !keeps([cell], ends: "[{ style: {} }, { style: {} }]", deltaX: -12))
        // A page that cancels the scrolls itself (Canva) keeps them, whatever scrolls.
        #expect(try keeps([cell], deltaX: -12, prevented: true))
    }

    @Test func swipeScriptLooksPastShadowRoots() throws {
        // A sheet inside a web component: the cell's parent chain goes through the shadow root to its host.
        let context = try #require(JSContext())
        let result = context.evaluateScript("""
        const host = { scrollWidth: 3000, clientWidth: 800, scrollLeft: 300, style: { overflowX: 'auto' }, parentElement: null };
        const cell = { scrollWidth: 80, clientWidth: 80, style: {}, parentElement: null, parentNode: { host } };
        const style = (el) => Object.assign({ overflowX: 'visible', overflowY: 'visible', overscrollBehaviorX: 'auto' }, el.style);
        (\(SwipeAnswers.sideways))(cell, style, null, []).left
        """)
        #expect(context.exception == nil)
        #expect(result?.toBool() == true)
    }

    // MARK: Pulling to reload

    @Test func pullReloadsOnlyPastTheMark() {
        // A short pull, or most of the way, doesn't reload; the fingers at the mark do.
        #expect(!PullMark.reloads(pulled: 125))
        #expect(!PullMark.reloads(pulled: PullMark.reach - 1))
        #expect(PullMark.reloads(pulled: PullMark.reach))
        #expect(PullMark.reloads(pulled: PullMark.reach + 60))
        // The page comes all the way down, where it waits for its reload, at the mark and not before.
        let atMark = PullToRefresh.offset(for: PullMark.reach)
        #expect(abs(atMark - PullToRefresh.hold) < 0.001)
        #expect(PullToRefresh.offset(for: PullMark.reach - 10) < PullToRefresh.hold - 1)
        #expect(PullToRefresh.offset(for: PullMark.reach * 2) == atMark)
        // Behind the fingers all the way: it takes a pull that means it.
        #expect(PullToRefresh.offset(for: 20) < 12)
    }

    @Test func pullIsOnlyClearlyDown() {
        // Straight down, or near enough, is a pull.
        #expect(PullMark.isPull(down: 30, across: 0))
        #expect(PullMark.isPull(down: 30, across: -12))
        // A diagonal isn't, whichever way, nor a swipe sideways that drifted down.
        #expect(!PullMark.isPull(down: 30, across: 20))
        #expect(!PullMark.isPull(down: 30, across: -20))
        #expect(!PullMark.isPull(down: 10, across: 40))
        // Nor anything up.
        #expect(!PullMark.isPull(down: 0, across: 0))
        #expect(!PullMark.isPull(down: -10, across: 0))
        // Halfway between a pull and a swipe back, a diagonal is neither: it stays the page's.
        #expect(!PullMark.isPull(down: 12, across: 12))
        #expect(decide(dx: 12, dy: 12, back: true, forward: true) == .ignore)
    }

    @Test func pullSpinnerShowsItsLastTickOnlyArmed() {
        let ticks = PullSpinnerView.count
        let allButLast = CGFloat(ticks - 1) / CGFloat(ticks)
        // Coming down, it fills all but its last tick, however far.
        #expect(PullMark.fill(shown: 0, armed: false, ticks: ticks) == 0)
        #expect(PullMark.fill(shown: 0.5, armed: false, ticks: ticks) < 0.5)
        #expect(PullMark.fill(shown: 1, armed: false, ticks: ticks) == allButLast)
        #expect(PullMark.fill(shown: 1.4, armed: false, ticks: ticks) == allButLast)
        // Armed, all of them, though the page is still catching up with the fingers: letting go reloads.
        #expect(PullMark.fill(shown: 0.97, armed: true, ticks: ticks) == 1)
    }

    // MARK: Swiping between spaces

    @Test func swipeFollowsTheFingersAndComesBack() {
        // One to one toward a neighbor, so a small move and back leaves the list where it was.
        #expect(SpaceSwipe.offset(forTravel: 12, width: 300, hasLeft: true, hasRight: true) == 12)
        #expect(SpaceSwipe.offset(forTravel: -40, width: 300, hasLeft: true, hasRight: true) == -40)
        #expect(SpaceSwipe.landing(offset: 12, velocity: 0, width: 300) == 0)
        // Never more than a full width.
        #expect(SpaceSwipe.offset(forTravel: 900, width: 300, hasLeft: true, hasRight: true) == 300)
    }

    @Test func swipeLandsPastAThirdOrOnAFlick() {
        // Moving right brings in the space on the left.
        #expect(SpaceSwipe.landing(offset: 106, velocity: 0, width: 300) == -1)
        #expect(SpaceSwipe.landing(offset: -106, velocity: 0, width: 300) == 1)
        #expect(SpaceSwipe.landing(offset: 104, velocity: 0, width: 300) == 0)
        // A short flick that way lands; flicking back home doesn't, however far it went.
        #expect(SpaceSwipe.landing(offset: -30, velocity: -900, width: 300) == 1)
        #expect(SpaceSwipe.landing(offset: 200, velocity: -900, width: 300) == 0)
    }

    /// The offsets, of a width of 100, at which a swipe followed by the fingers taps.
    private func spaceTaps(_ offsets: [CGFloat], hasLeft: Bool = true, hasRight: Bool = true) -> [CGFloat] {
        var tap = SpaceSwipe.Tap()
        return offsets.filter { tap.moved(to: $0, width: 100, hasNext: $0 > 0 ? hasLeft : hasRight) }
    }

    @Test func swipeBetweenSpacesTapsWhereLettingGoLands() {
        // Once, as it comes far enough, either way; not on the way there nor further on.
        #expect(spaceTaps([5, 20, 34, 36, 60, 100]) == [36])
        #expect(spaceTaps([-5, -34, -35, -80]) == [-35])
        // Nothing on the way back; over the mark again, it taps again.
        #expect(spaceTaps([40, 20, 0]) == [40])
        #expect(spaceTaps([40, 20, 40]) == [40, 40])
        // Fingers trembling on the mark don't rattle.
        #expect(spaceTaps([34, 36, 33, 36, 34, 36]) == [36])
        // Through home to the space on the other side: that one taps too, even in one long step.
        #expect(spaceTaps([50, -50]) == [50, -50])
        // No space there: nothing to land on.
        #expect(spaceTaps([20, 40, 49], hasLeft: false).isEmpty)
        #expect(spaceTaps([-40], hasRight: false).isEmpty)
    }

    @Test func swipeHoldsBackAtTheEnds() {
        // No space on the left: the list gives less and less, and never past half the width.
        let small = SpaceSwipe.offset(forTravel: 30, width: 300, hasLeft: false, hasRight: true)
        let far = SpaceSwipe.offset(forTravel: 3000, width: 300, hasLeft: false, hasRight: true)
        #expect(small > 0 && small < 30)
        #expect(far > small && far < 150)
        #expect(SpaceSwipe.offset(forTravel: -30, width: 300, hasLeft: true, hasRight: false) == -small)
        // Picking a held-back list up again puts it where it was.
        let travel = SpaceSwipe.travel(toOffset: small, width: 300, hasLeft: false, hasRight: true)
        #expect(abs(travel - 30) < 0.001)
    }

    /// Starts of real swipes between spaces whose first step wobbled (recorded over the sidebar): taken alone, that
    /// step sent the whole swipe to the list. The way is decided only once the fingers have moved enough to tell.
    @Test func aSwipeWhoseTouchWobblesIsStillASwipe() {
        let starts: [[(CGFloat, CGFloat)]] = [
            [(2, -2), (11, -5), (22, -6)], [(1, -2), (4, -3), (5, -3)], [(-1, -1), (-10, -3), (-5, 0)],
            [(3, -3), (14, -7)], [(-2, 2), (-25, 8)], [(1, 1), (13, 4)], [(1, -2), (2, -2), (13, -6)],
        ]
        for steps in starts {
            var x: CGFloat = 0, y: CGFloat = 0
            var decided: SpaceSwipe.Axis?
            for (i, step) in steps.enumerated() {
                x += step.0
                y += step.1
                decided = SpaceSwipe.axis(x: x, y: y)
                // The first step alone never decides.
                if i == 0 { #expect(decided == nil) }
                if decided != nil { break }
            }
            #expect(decided == .sideways)
        }
    }

    @Test func upAndDownGoesToTheList() {
        #expect(SpaceSwipe.axis(x: 0, y: -9) == .upDown)
        #expect(SpaceSwipe.axis(x: 2, y: -9) == .upDown)
        // Well past the swipes' steepest (40°), short of a scroll's usual: 60° goes to the list.
        #expect(SpaceSwipe.axis(x: 4, y: -7) == .upDown)
        // The line between: about 50°.
        #expect(SpaceSwipe.axis(x: 5, y: 6) == .sideways)
        #expect(SpaceSwipe.axis(x: 5, y: 6.2) == .upDown)
        // Too little to tell, either way.
        #expect(SpaceSwipe.axis(x: 0, y: -5) == nil)
        #expect(SpaceSwipe.axis(x: 4, y: 0) == nil)
    }

    /// A switch cutting into another goes on from the names the top row draws: the one that was coming in leaves
    /// from as strongly as it showed, and the new one comes in from nothing, or, back to the space being left, from
    /// what was left of its own name.
    @Test func aSwitchCutShortGoesOnFromTheNamesDrawn() {
        let a = UUID(), b = UUID(), c = UUID()
        // A toward B, then on to C: B's name leaves from where it got to, C's comes in from nothing.
        let onward = SidebarView.titlesShown(list: (a, 0.4), incoming: (b, 0.6), leaving: b, coming: c)
        #expect(onward.leaving == 0.6)
        #expect(onward.coming == 0)
        // A toward B, then back to A: A's name comes back from what was left of it.
        let back = SidebarView.titlesShown(list: (a, 0.4), incoming: (b, 0.6), leaving: b, coming: a)
        #expect(back.leaving == 0.6)
        #expect(back.coming == 0.4)
        // The list already on B with nothing over it: B's name leaves whole.
        let settled = SidebarView.titlesShown(list: (b, 1), incoming: (nil, 0), leaving: b, coming: c)
        #expect(settled.leaving == 1)
        #expect(settled.coming == 0)
    }

    /// Decided up and down, the list gets the gesture's start carrying everything held back, so it scrolls as far
    /// as the fingers went.
    @Test func theListIsHandedTheStartWithAllTheMovementHeld() throws {
        func event(_ phase: Int64, _ dx: Double, _ dy: Double) throws -> NSEvent {
            let cg = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: Int32(dy), wheel2: Int32(dx), wheel3: 0))
            cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
            cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            cg.setDoubleValueField(.scrollWheelEventPointDeltaAxis1, value: dy)
            cg.setDoubleValueField(.scrollWheelEventPointDeltaAxis2, value: dx)
            return try #require(NSEvent(cgEvent: cg))
        }
        var gesture = SpaceSwipe.Undecided()
        gesture.add(try event(1, 1, -2))
        #expect(gesture.axis == nil)
        gesture.add(try event(2, 0, -5))
        #expect(gesture.axis == .upDown)
        let start = try #require(gesture.startForList)
        #expect(start.phase == .began)
        #expect(start.scrollingDeltaX == 1)
        #expect(start.scrollingDeltaY == -7)
    }

    /// A list sliding out of a switch, or a pane standing where the list is, lets a scroll pass to the list under it:
    /// one begun on the list leaving went to it as it was put away, and AppKit kept the next gestures for it until the
    /// pointer moved.
    @Test func aListLeavingLetsTheScrollThrough() {
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 300))
        let scroll = SidebarScrollView(frame: host.bounds)
        scroll.documentView = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 900))
        host.addSubview(scroll)
        let point = NSPoint(x: 100, y: 150)
        #expect(scroll.hitTest(point) != nil)
        scroll.letsHitsThrough = true
        #expect(scroll.hitTest(point) == nil)
    }

    @Test func swipeSpeedComesFromTheLastMoment() {
        let samples: [(time: TimeInterval, dx: CGFloat)] = [(0, 50), (0.95, 0), (0.96, 10), (0.97, 10), (0.98, 10)]
        #expect(abs(SpaceSwipe.velocity(samples, at: 0.98) - 1000) < 0.001)
        // Fingers that stopped before letting go aren't moving.
        #expect(SpaceSwipe.velocity(samples, at: 2) == 0)
    }

    @Test func errorPagesSayItPlainly() throws {
        let url = try #require(URL(string: "https://example.com:25/"))
        let errors = [NSError(domain: "WebKitErrorDomain", code: 103, userInfo: [NSLocalizedDescriptionKey: "Not allowed to use restricted network port"]),
                      NSError(domain: NSURLErrorDomain, code: NSURLErrorDNSLookupFailed),
                      NSError(domain: NSURLErrorDomain, code: -99999, userInfo: [NSLocalizedDescriptionKey: "raw system text"])]
        for error in errors {
            let (title, message) = ErrorPage.describe(error, url: url)
            #expect(!title.isEmpty)
            #expect(message.hasSuffix("."))
            #expect(message != error.localizedDescription)
        }
        // A lookup failure names both likely causes.
        let dns = ErrorPage.describe(NSError(domain: NSURLErrorDomain, code: NSURLErrorCannotFindHost), url: url).1
        #expect(dns.contains("internet") && dns.contains("typo"))
    }

    @Test func clearingTheLastHourKeepsOlderPDFPlaces() {
        let now = Date()
        let all: [String: Any] = [
            "old.pdf": [3, now.addingTimeInterval(-7200).timeIntervalSince1970],
            "new.pdf": [5, now.addingTimeInterval(-60).timeIntervalSince1970],
            "untimed.pdf": [7],
        ]
        let kept = PDFViewerView.places(all, readBefore: now.addingTimeInterval(-3600))
        #expect(Set(kept.keys) == ["old.pdf", "untimed.pdf"])
    }

    @Test func certificateProceedNeedsTheNonceAndTheWarnedHost() throws {
        let page = try #require(URL(string: "https://router.local:8443/admin?tab=1"))
        let link = try #require(CertificateExceptions.proceedLink(for: page, nonce: "abc"))
        #expect(link.scheme == CertificateExceptions.scheme)
        // The warning's own link goes back to the page it was for, nonce stripped.
        #expect(CertificateExceptions.destination(of: link, warnedHost: "router.local", nonce: "abc") == page)
        // A made-up link: no nonce, the wrong one, or a host the tab never warned about.
        let bare = try #require(URL(string: "mn-proceed://router.local:8443/admin"))
        #expect(CertificateExceptions.destination(of: bare, warnedHost: "router.local", nonce: "abc") == nil)
        #expect(CertificateExceptions.destination(of: link, warnedHost: "router.local", nonce: "xyz") == nil)
        #expect(CertificateExceptions.destination(of: link, warnedHost: "bank.com", nonce: "abc") == nil)
        #expect(CertificateExceptions.destination(of: link, warnedHost: nil, nonce: "abc") == nil)
        let plain = try #require(URL(string: "https://router.local/"))
        let plainLink = try #require(CertificateExceptions.proceedLink(for: plain, nonce: "abc"))
        #expect(CertificateExceptions.destination(of: plainLink, warnedHost: "router.local", nonce: "abc") == plain)
    }

    @Test func buttonNamesLeaveOutTheirShortcut() {
        #expect(IconButton.withoutShortcut("Back (⌘[)") == "Back")
        #expect(IconButton.withoutShortcut("Hide Sidebar (⌥⌘S)") == "Hide Sidebar")
        #expect(IconButton.withoutShortcut("Downloads") == "Downloads")
    }

    @Test func onlyFrontPagesReplaceASitesIcon() throws {
        let artifact = try #require(URL(string: "https://claude.ai/artifact/4TsSgQ42Jkne"))
        // An artifact wears its own icon; once Claude has one, the artifact's never replaces it.
        #expect(!FaviconStore.speaksForSite(artifact, hasIcon: true))
        // With no icon yet, any page's is better than a globe.
        #expect(FaviconStore.speaksForSite(artifact, hasIcon: false))
        // The front page (where claude.ai lands) and the bare host do replace it.
        #expect(FaviconStore.speaksForSite(try #require(URL(string: "https://claude.ai/new")), hasIcon: true))
        #expect(FaviconStore.speaksForSite(try #require(URL(string: "https://github.com")), hasIcon: true))
    }

    @Test func suggestionsStayOnTheMacWhenOff() throws {
        // On: a search is sent to the engine for suggestions.
        #expect(SuggestionFetcher.url(for: "shanghai metro", engine: .google, isOn: true) != nil)
        // Off: nothing is sent, for any engine.
        for engine in SearchEngine.allCases {
            #expect(SuggestionFetcher.url(for: "shanghai metro", engine: engine, isOn: false) == nil)
        }
        // Addresses and single letters never were.
        #expect(SuggestionFetcher.url(for: "github.com", engine: .google, isOn: true) == nil)
        #expect(SuggestionFetcher.url(for: "s", engine: .google, isOn: true) == nil)
    }

    @Test func linkStatusShowsTheWholeAddress() throws {
        let link = try #require(URL(string: "https://www.iana.org/domains/reserved/rfc6761?x=1"))
        #expect(LinkStatusController.describe(link) == "iana.org/domains/reserved/rfc6761?x=1")
        #expect(LinkStatusController.describe(try #require(URL(string: "https://example.com/")))  == "example.com")
        #expect(LinkStatusController.describe(try #require(URL(string: "mailto:a@example.com"))) == "Email a@example.com")
    }

    @Test func aCutOffSecureConnectionIsNotCalledAnImpostor() throws {
        let url = try #require(URL(string: "https://example.com/"))
        let cutOff = ErrorPage.describe(NSError(domain: NSURLErrorDomain, code: NSURLErrorSecureConnectionFailed), url: url)
        #expect(!cutOff.0.contains("private"))
        let forged = ErrorPage.describe(NSError(domain: NSURLErrorDomain, code: NSURLErrorServerCertificateUntrusted), url: url)
        #expect(forged.0 == "This connection isn’t private")
    }

    @Test func theEmojiFieldTakesEmojiOfEveryKind() {
        for emoji in ["😀", "❤️", "☀️", "✈️", "✌️", "1️⃣", "👍🏽", "🇯🇵"] {
            #expect(IconGrid.lastEmoji(in: emoji) == emoji)
        }
        // The last one typed.
        #expect(IconGrid.lastEmoji(in: "😀a🚀b") == "🚀")
        // A plain digit, "#" or "*" counts as emoji in Unicode, but isn't one to look at.
        for text in ["abc", "1", "#", "*", "©", ""] {
            #expect(IconGrid.lastEmoji(in: text) == nil)
        }
    }

    @Test func anImportSaysWhichPasswordsItKept() {
        var summary = ImportCoordinator.Summary(source: "Passwords.csv")
        summary.passwords = 2
        summary.keptPasswords = 3
        #expect(summary.sentence == "Imported 2 passwords from Passwords.csv. Kept 3 passwords already in Kavoom instead of the imported ones.")
        summary.passwords = 0
        summary.keptPasswords = 1
        #expect(summary.sentence == "Nothing new to bring over from Passwords.csv. Kept 1 password already in Kavoom instead of the imported one.")
    }
}

/// The backup made when a new version first runs, and the restore that puts one back: in a folder of their
/// own, never the real profile.
struct UpdateBackupTests {
    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mn-backup-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func read(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }

    @Test func backsUpOnceWhenTheBuildChanges() throws {
        let root = try makeRoot()
        let suite = "mn-backup-test-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { try? FileManager.default.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
        // A first run, with no profile yet: nothing to back up, only the build noted.
        UpdateBackup.backUpIfUpdated(build: "18", version: "0.4.0", defaults: defaults, root: root)
        #expect(UpdateBackup.all(in: root).isEmpty)
        try "spaces".write(to: root.appendingPathComponent("Library.json"), atomically: true, encoding: .utf8)
        // The same build again: still nothing.
        UpdateBackup.backUpIfUpdated(build: "18", version: "0.4.0", defaults: defaults, root: root)
        #expect(UpdateBackup.all(in: root).isEmpty)
        // A new build: one backup, named for the version it came from.
        UpdateBackup.backUpIfUpdated(build: "19", version: "0.5.0", defaults: defaults, root: root)
        let backups = UpdateBackup.updates(in: root)
        #expect(backups.count == 1)
        #expect(backups.first?.lastPathComponent.hasSuffix("Z 0.4.0") == true)
        #expect(backups.first.flatMap { read($0.appendingPathComponent("Library.json")) } == "spaces")
        UpdateBackup.backUpIfUpdated(build: "19", version: "0.5.0", defaults: defaults, root: root)
        #expect(UpdateBackup.all(in: root).count == 1)
    }

    /// An empty data folder makes no backup, even after another build ran, so General never offers an empty restore.
    @Test func freshDataIsNeverOfferedAsABackup() throws {
        let root = try makeRoot()
        let suite = "mn-backup-test-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { try? FileManager.default.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
        defaults.set("104", forKey: "LastRunBuild")
        defaults.set("0.9.1", forKey: "LastRunVersion")
        UpdateBackup.backUpIfUpdated(build: "105", version: "0.9.1", defaults: defaults, root: root)
        #expect(UpdateBackup.all(in: root).isEmpty)
        #expect(defaults.string(forKey: "LastRunBuild") == "105")
        // Nor empty backups from earlier versions.
        let folder = root.appendingPathComponent("Backups", isDirectory: true)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("2026-11-15T02-00-00Z 0.9.1"), withIntermediateDirectories: true)
        #expect(UpdateBackup.restorable(in: root) == nil)
        let real = folder.appendingPathComponent("2026-11-14T02-00-00Z 0.9.0")
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        try "spaces".write(to: real.appendingPathComponent("Library.json"), atomically: true, encoding: .utf8)
        #expect(UpdateBackup.restorable(in: root)?.lastPathComponent == real.lastPathComponent)
    }

    @Test func namesSortByTimeAcrossTheOldAndNewStamps() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("Backups", isDirectory: true)
        let names = ["2026-10-01T10-00-00 0.3.0", "2026-10-03T08-00-00Z 0.5.0 before restore", "2026-10-02T09-00-00Z 0.4.0"]
        for name in names { try FileManager.default.createDirectory(at: folder.appendingPathComponent(name), withIntermediateDirectories: true) }
        #expect(UpdateBackup.all(in: root).map(\.lastPathComponent) == [names[1], names[2], names[0]])
        // A restore puts back an update's backup, never the one made just before a restore.
        #expect(UpdateBackup.updates(in: root).map(\.lastPathComponent) == [names[2], names[0]])
        #expect(UpdateBackup.date(of: names[2]) == ISO8601DateFormatter().date(from: "2026-10-02T09:00:00Z"))
        #expect(UpdateBackup.date(of: "not a backup") == nil)
    }

    /// A backup from before there were profiles has no Profiles.json: putting it back leaves the one there is, so
    /// spaces stay on their profiles.
    /// The restore marker names a backup folder; paths escaping Backups are ignored.
    @Test func restoreRefusesAPathOutOfTheBackups() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try "now".write(to: root.appendingPathComponent("Library.json"), atomically: true, encoding: .utf8)
        let elsewhere = root.appendingPathComponent("Elsewhere", isDirectory: true)
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        try "planted".write(to: elsewhere.appendingPathComponent("Library.json"), atomically: true, encoding: .utf8)
        let folder = root.appendingPathComponent("Backups", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "../Elsewhere".write(to: folder.appendingPathComponent("Restore"), atomically: true, encoding: .utf8)

        UpdateBackup.restoreIfAsked(root: root)

        #expect(read(root.appendingPathComponent("Library.json")) == "now")
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("Restore").path))
        #expect(UpdateBackup.isBackupName("2026-10-02T09-00-00Z 0.4.0"))
        for name in ["", ".", "..", "../Elsewhere", "2026-10-02T09-00-00Z 0.4.0/../../x", "/tmp/x", ".hidden"] {
            #expect(!UpdateBackup.isBackupName(name))
        }
    }

    @Test func restoreLeavesProfilesWhenTheBackupHasNone() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try "now".write(to: root.appendingPathComponent("Library.json"), atomically: true, encoding: .utf8)
        try "profiles now".write(to: root.appendingPathComponent("Profiles.json"), atomically: true, encoding: .utf8)
        let folder = root.appendingPathComponent("Backups", isDirectory: true)
        let old = "2026-10-02T09-00-00Z 0.4.0"
        try FileManager.default.createDirectory(at: folder.appendingPathComponent(old), withIntermediateDirectories: true)
        try "then".write(to: folder.appendingPathComponent(old).appendingPathComponent("Library.json"), atomically: true, encoding: .utf8)
        try old.write(to: folder.appendingPathComponent("Restore"), atomically: true, encoding: .utf8)

        UpdateBackup.restoreIfAsked(root: root)

        #expect(read(root.appendingPathComponent("Library.json")) == "then")
        #expect(read(root.appendingPathComponent("Profiles.json")) == "profiles now")
    }

    @Test func restorePutsBackTheProfilesABackupHas() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try "now".write(to: root.appendingPathComponent("Library.json"), atomically: true, encoding: .utf8)
        try "profiles now".write(to: root.appendingPathComponent("Profiles.json"), atomically: true, encoding: .utf8)
        let folder = root.appendingPathComponent("Backups", isDirectory: true)
        let newer = "2026-11-02T09-00-00Z 0.8.0"
        try FileManager.default.createDirectory(at: folder.appendingPathComponent(newer), withIntermediateDirectories: true)
        try "later".write(to: folder.appendingPathComponent(newer).appendingPathComponent("Library.json"), atomically: true, encoding: .utf8)
        try "profiles then".write(to: folder.appendingPathComponent(newer).appendingPathComponent("Profiles.json"), atomically: true, encoding: .utf8)
        try newer.write(to: folder.appendingPathComponent("Restore"), atomically: true, encoding: .utf8)

        UpdateBackup.restoreIfAsked(root: root)

        #expect(read(root.appendingPathComponent("Profiles.json")) == "profiles then")
    }

    /// Each profile's history is backed up in its own folder, put back with the rest, and goes from the backups
    /// when its profile is removed.
    @Test func otherProfilesHistoriesAreBackedUpRestoredAndForgotten() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let manager = FileManager.default
        let kept = UUID(), made = UUID()
        func history(_ id: UUID, in base: URL) -> URL { base.appendingPathComponent("Profiles/\(id.uuidString)/History.sqlite") }
        try "library".write(to: root.appendingPathComponent("Library.json"), atomically: true, encoding: .utf8)
        try "profiles".write(to: root.appendingPathComponent("Profiles.json"), atomically: true, encoding: .utf8)
        try manager.createDirectory(at: history(kept, in: root).deletingLastPathComponent(), withIntermediateDirectories: true)
        try "then".write(to: history(kept, in: root), atomically: true, encoding: .utf8)

        let backup = try #require(UpdateBackup.make(from: "0.9.0", in: root))
        #expect(read(history(kept, in: backup)) == "then")

        // Since the backup: more history in that profile, and a profile the backup has never heard of.
        try "now".write(to: history(kept, in: root), atomically: true, encoding: .utf8)
        try manager.createDirectory(at: history(made, in: root).deletingLastPathComponent(), withIntermediateDirectories: true)
        try "new".write(to: history(made, in: root), atomically: true, encoding: .utf8)
        try backup.lastPathComponent.write(to: root.appendingPathComponent("Backups/Restore"), atomically: true, encoding: .utf8)
        UpdateBackup.restoreIfAsked(root: root)

        #expect(read(history(kept, in: root)) == "then")
        #expect(!manager.fileExists(atPath: history(made, in: root).path))
        let before = try #require(UpdateBackup.all(in: root).first { $0.lastPathComponent.hasSuffix("before restore") })
        #expect(read(history(kept, in: before)) == "now")
        #expect(read(history(made, in: before)) == "new")
        let leftovers = try manager.contentsOfDirectory(atPath: history(kept, in: root).deletingLastPathComponent().path).filter { $0.hasSuffix(".restoring") }
        #expect(leftovers.isEmpty)

        UpdateBackup.forget(profile: kept, in: root)
        #expect(!manager.fileExists(atPath: history(kept, in: backup).path))
        #expect(!manager.fileExists(atPath: history(kept, in: before).path))
        #expect(read(history(made, in: before)) == "new")
    }

    /// A removed profile is taken out of each backup's own lists too, with its favorites: a restore can't bring
    /// back what the removal said was gone.
    @Test func aRemovedProfileGoesFromABackupsLists() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        var directory = ProfileDirectory()
        let gone = directory.add(name: "Gone"), kept = directory.add(name: "Kept")
        let space = UUID(), keptSpace = UUID(), favorite = UUID(), keptFavorite = UUID(), firstFavorite = UUID()
        directory.assign(space: space, to: gone.id)
        directory.assign(space: keptSpace, to: kept.id)
        directory.assign(favorite: favorite, to: gone.id)
        directory.assign(favorite: keptFavorite, to: kept.id)
        try JSONEncoder().encode(directory).write(to: root.appendingPathComponent("Profiles.json"))
        let library: [String: Any] = ["spaces": [], "searchEngine": "google",
                                      "favorites": [favorite, keptFavorite, firstFavorite].map { ["id": $0.uuidString, "url": "https://example.com/", "title": ""] },
                                      "favoriteSplits": [["left": favorite.uuidString, "right": firstFavorite.uuidString]]]
        try JSONSerialization.data(withJSONObject: library).write(to: root.appendingPathComponent("Library.json"))
        let backup = try #require(UpdateBackup.make(from: "0.9.0", in: root))

        UpdateBackup.forget(profile: gone.id, in: root)

        let read = try JSONDecoder().decode(ProfileDirectory.self, from: Data(contentsOf: backup.appendingPathComponent("Profiles.json")))
        #expect(read.all.map(\.id) == [Profile.defaultID, kept.id])
        #expect(read.profileID(ofSpace: space) == Profile.defaultID && read.profileID(ofSpace: keptSpace) == kept.id)
        #expect(read.assignments.favorites == [keptFavorite.uuidString: kept.id])
        let after = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: backup.appendingPathComponent("Library.json"))) as? [String: Any])
        #expect((after["favorites"] as? [[String: Any]])?.compactMap { $0["id"] as? String } == [keptFavorite.uuidString, firstFavorite.uuidString])
        #expect((after["favoriteSplits"] as? [[String: Any]])?.isEmpty == true)
        // What's in use now is untouched.
        let live = try JSONDecoder().decode(ProfileDirectory.self, from: Data(contentsOf: root.appendingPathComponent("Profiles.json")))
        #expect(live == directory)
    }

    /// A backup from before profiles says nothing of the other profiles' histories: they stay.
    @Test func restoreLeavesOtherProfilesHistoriesWhenTheBackupHasNoProfiles() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID()
        let history = root.appendingPathComponent("Profiles/\(id.uuidString)/History.sqlite")
        try FileManager.default.createDirectory(at: history.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "kept".write(to: history, atomically: true, encoding: .utf8)
        try "now".write(to: root.appendingPathComponent("Library.json"), atomically: true, encoding: .utf8)
        let folder = root.appendingPathComponent("Backups", isDirectory: true)
        let old = "2026-10-02T09-00-00Z 0.4.0"
        try FileManager.default.createDirectory(at: folder.appendingPathComponent(old), withIntermediateDirectories: true)
        try "then".write(to: folder.appendingPathComponent(old).appendingPathComponent("Library.json"), atomically: true, encoding: .utf8)
        try old.write(to: folder.appendingPathComponent("Restore"), atomically: true, encoding: .utf8)

        UpdateBackup.restoreIfAsked(root: root)

        #expect(read(root.appendingPathComponent("Library.json")) == "then")
        #expect(read(history) == "kept")
    }

    @Test func restoreKeepsWhatWasThereAndSwapsWholeFiles() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try "now".write(to: root.appendingPathComponent("Library.json"), atomically: true, encoding: .utf8)
        try "journal".write(to: root.appendingPathComponent("History.sqlite-wal"), atomically: true, encoding: .utf8)
        let folder = root.appendingPathComponent("Backups", isDirectory: true)
        let name = "2026-10-02T09-00-00Z 0.4.0"
        try FileManager.default.createDirectory(at: folder.appendingPathComponent(name), withIntermediateDirectories: true)
        try "then".write(to: folder.appendingPathComponent(name).appendingPathComponent("Library.json"), atomically: true, encoding: .utf8)
        try name.write(to: folder.appendingPathComponent("Restore"), atomically: true, encoding: .utf8)

        UpdateBackup.restoreIfAsked(root: root)

        #expect(read(root.appendingPathComponent("Library.json")) == "then")
        // The journal didn't come with the backup, so it no longer belongs.
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("History.sqlite-wal").path))
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("Restore").path))
        // What was there is kept, so the restore can be undone.
        let before = try #require(UpdateBackup.all(in: root).first { $0.lastPathComponent.hasSuffix("before restore") })
        #expect(read(before.appendingPathComponent("Library.json")) == "now")
        #expect(read(before.appendingPathComponent("History.sqlite-wal")) == "journal")
        // Nothing staged is left lying around.
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasSuffix(".restoring") }
        #expect(leftovers.isEmpty)
    }

    /// release.sh replaces the beta feed only once the stable version has caught up with its betas.
    @Test func versionComparisonIsNumeric() throws {
        let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("scripts/version-at-least.sh")
        func atLeast(_ a: String, _ b: String) throws -> Bool {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/zsh")
            process.arguments = [script.path, a, b]
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0
        }
        #expect(try atLeast("0.5.0", "0.5.0"))
        #expect(try atLeast("0.10.0", "0.9.2"))
        #expect(try atLeast("0.5", "0.5.0"))
        #expect(try atLeast("1.0", "0.99.99"))
        #expect(try !atLeast("0.4.9", "0.5.0"))
        #expect(try !atLeast("0.5.0", "0.5.1"))
    }
}

/// A link Kavoom hands to macOS comes back as its own, so it opens in a tab rather than Kavoom Mini.
@MainActor
struct LinksFromKavoomTests {
    @Test func onlyKavoomsOwnLinksCountAsItsOwn() {
        #expect(AppDelegate.isKavoom(senderPID: ProcessInfo.processInfo.processIdentifier))
        #expect(!AppDelegate.isKavoom(senderPID: 1))
        #expect(!AppDelegate.isKavoom(senderPID: nil))
    }
}

/// A long site name keeps the end that says whose site it is, the same way in the address and Site Controls.
@MainActor
struct SiteNameShorteningTests {
    @Test func subdomainsGoFirstAndADomainKeepsItsEnds() {
        #expect(AddressView.lineBreak(forName: "physicsandmathstutor.com") == .byTruncatingMiddle)
        #expect(AddressView.lineBreak(forName: "www.physicsandmathstutor.com") == .byTruncatingHead)
        #expect(AddressView.lineBreak(forName: "paypal.com.secure-login.example.co.uk") == .byTruncatingHead)
        #expect(AddressView.lineBreak(forName: "example.co.uk") == .byTruncatingMiddle)
        #expect(AddressView.lineBreak(forName: "Settings") == .byTruncatingTail)
    }
}

/// ⌥⌘ and nothing else moves the window from the page, so ⌘-clicks and other shortcuts still reach it.
@MainActor
struct MoveWindowChordTests {
    @Test func onlyOptionCommandMovesTheWindow() {
        #expect(BrowserWindow.isMoveChord([.command, .option]))
        #expect(BrowserWindow.isMoveChord([.command, .option, .capsLock, .function]))
        #expect(!BrowserWindow.isMoveChord([.command]))
        #expect(!BrowserWindow.isMoveChord([.option]))
        #expect(!BrowserWindow.isMoveChord([.command, .option, .shift]))
        #expect(!BrowserWindow.isMoveChord([.command, .option, .control]))
    }
}

/// Text typed into a page stays as typed: `--` never becomes `—`, so GitHub's upload placeholders survive.
@MainActor
struct PageTextSubstitutionTests {
    @Test func dashesAndQuotesStayAsTyped() async throws {
        UserDefaults.standard.register(defaults: AppDelegate.pageTextDefaults)
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        let window = NSWindow(contentRect: webView.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = webView
        webView.loadHTMLString("<textarea id=t></textarea>", baseURL: URL(string: "https://example.com"))
        for _ in 0..<100 where webView.isLoading { try await Task.sleep(for: .milliseconds(20)) }
        try await Task.sleep(for: .milliseconds(100))
        window.makeFirstResponder(webView)
        let typed = #"<!-- Uploading "a.png"... --> and "quotes""#
        let value = try await webView.evaluateJavaScript("""
            (() => { const t = document.getElementById('t'); t.focus(); document.execCommand('insertText', false, \(String(reflecting: typed))); return t.value })()
            """) as? String
        #expect(value == typed)
    }

    @Test func yourOwnTextReplacementsStillApply() {
        #expect(AppDelegate.pageTextDefaults["WebAutomaticTextReplacementEnabled"] as? Bool == true)
    }
}

/// Spelling and substitution changes in one page apply to every open page (#296).
@MainActor
struct PageTextCheckingTests {
    private func page(_ site: String) async throws -> (WKWebView, NSWindow) {
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        let window = NSWindow(contentRect: webView.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = webView
        webView.loadHTMLString("<textarea id=t></textarea>", baseURL: URL(string: site))
        for _ in 0..<100 where webView.isLoading { try await Task.sleep(for: .milliseconds(20)) }
        try await Task.sleep(for: .milliseconds(100))
        return (webView, window)
    }

    private func type(_ text: String, in webView: WKWebView, window: NSWindow) async throws -> String? {
        window.makeFirstResponder(webView)
        return try await webView.evaluateJavaScript("""
            (() => { const t = document.getElementById('t'); t.value = ''; t.focus(); for (const c of \(String(reflecting: text))) document.execCommand('insertText', false, c); return t.value })()
            """) as? String
    }

    @Test func aChoiceInOnePageReachesTheOthers() async throws {
        UserDefaults.standard.register(defaults: AppDelegate.pageTextDefaults)
        let key = "WebAutomaticDashSubstitutionEnabled"
        let domain = Bundle.main.bundleIdentifier ?? ""
        let saved = UserDefaults.standard.persistentDomain(forName: domain)?[key]
        let (first, firstWindow) = try await page("https://example.com")
        let (second, secondWindow) = try await page("https://example.org")
        first.perform(#selector(NSTextView.toggleAutomaticDashSubstitution(_:)), with: nil)
        let on = UserDefaults.standard.bool(forKey: key)
        let expected = on ? "a — b" : "a -- b"
        let inFirst = try await type("a -- b", in: first, window: firstWindow)
        let inSecond = try await type("a -- b", in: second, window: secondWindow)
        first.perform(#selector(NSTextView.toggleAutomaticDashSubstitution(_:)), with: nil)
        if let saved { UserDefaults.standard.set(saved, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        #expect(inFirst == expected)
        #expect(inSecond == expected)
    }

    private func scratchDefaults() -> (UserDefaults, String) {
        let name = "PageTextCheckingTests-\(UUID().uuidString)"
        return (UserDefaults(suiteName: name)!, name)
    }

    /// Off until you turn it on, whatever the Mac's setting, in pages and in Kavoom's own fields alike.
    @Test func correctingIsOffUntilYouChoose() {
        let registered = UserDefaults.standard.volatileDomain(forName: UserDefaults.registrationDomain)
        #expect(registered[PageTextChecking.spellingCorrectionKey] as? Bool == false)
        let (defaults, name) = scratchDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let checking = PageTextChecking(defaults: defaults, center: NotificationCenter(), systemCorrects: { true })
        checking.start()
        #expect(!defaults.bool(forKey: PageTextChecking.spellingCorrectionKey))
        #expect(defaults.object(forKey: PageTextChecking.appKitCorrectionKey) as? Bool == false)
        // Your choice stands, and Kavoom's own fields follow it.
        defaults.set(true, forKey: PageTextChecking.spellingCorrectionKey)
        checking.followSystem()
        checking.mirror()
        #expect(defaults.bool(forKey: PageTextChecking.spellingCorrectionKey))
        #expect(defaults.object(forKey: PageTextChecking.appKitCorrectionKey) as? Bool == true)
    }

    @Test func aChangedChoiceIsSentToThePagesOnce() async throws {
        let (defaults, name) = scratchDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        // The notification UserDefaults posts on change.
        let center = NotificationCenter.default
        var posted = 0
        let watch = center.addObserver(forName: NSSpellChecker.didChangeAutomaticSpellingCorrectionNotification, object: nil, queue: nil) { _ in posted += 1 }
        defer { center.removeObserver(watch) }
        let checking = PageTextChecking(defaults: defaults, center: center, systemCorrects: { NSSpellChecker.isAutomaticSpellingCorrectionEnabled })
        checking.start()
        func settle() async throws { try await Task.sleep(for: .milliseconds(100)) }
        defaults.set(true, forKey: "WebAutomaticDashSubstitutionEnabled")
        try await settle()
        #expect(checking.sent == 1)
        #expect(posted >= 1)
        defaults.set(true, forKey: "WebAutomaticDashSubstitutionEnabled")
        defaults.set("x", forKey: "SomethingElse")
        try await settle()
        #expect(checking.sent == 1)
        defaults.set(false, forKey: "WebContinuousSpellCheckingEnabled")
        try await settle()
        // Off until chosen: turning it on is a change.
        defaults.set(true, forKey: PageTextChecking.spellingCorrectionKey)
        try await settle()
        #expect(checking.sent == 3)
        #expect(posted >= 3)
    }

    @Test func mnsOwnFieldsKeepTheirChoices() {
        let field = MultilineField(text: "")
        func textView(in view: NSView) -> NSTextView? {
            if let found = view as? NSTextView { return found }
            return view.subviews.lazy.compactMap { textView(in: $0) }.first
        }
        NotificationCenter.default.post(name: NSSpellChecker.didChangeAutomaticSpellingCorrectionNotification, object: nil)
        let view = textView(in: field)
        #expect(view != nil)
        #expect(view?.isAutomaticSpellingCorrectionEnabled == false)
        #expect(view?.isAutomaticQuoteSubstitutionEnabled == false)
    }
}

/// Every control's menu reaches the keyboard and VoiceOver, not only the mouse.
@MainActor
struct ControlMenuTests {
    private func rightClick() -> NSEvent {
        NSEvent.mouseEvent(with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                           context: nil, eventNumber: 0, clickCount: 1, pressure: 0)!
    }

    @Test func aSpaceRowInSettingsOffersItsMenuEverywhere() {
        let row = SpaceSettingsRow(space: SpaceInfo(name: "Work", color: .sky))
        #expect(row.offersMenu)
        #expect(row.isAccessibilitySelectorAllowed(#selector(NSView.accessibilityPerformShowMenu)))
        let edit = String(localized: "Edit Space…", comment: "Item in the menu of a space's row in Settings › Spaces.")
        // A right-click finds the same menu.
        #expect(row.menu(for: rightClick())?.items.first?.title == edit)
    }

    @Test func aControlWithoutAMenuOffersNone() {
        let button = IconButton(symbol: "trash", toolTip: "Delete")
        #expect(!button.offersMenu)
        #expect(!button.isAccessibilitySelectorAllowed(#selector(NSView.accessibilityPerformShowMenu)))
        #expect(button.menu(for: rightClick()) == nil)
    }
}

@MainActor
struct VideoUpscaleTests {
    /// The page script comes with the setting as it is, reaches every frame, and is told from a web view's others.
    @Test func scriptCarriesTheSetting() throws {
        let on = try #require(VideoUpscale.script(on: true))
        let off = try #require(VideoUpscale.script(on: false))
        #expect(VideoUpscale.isOurs(on) && VideoUpscale.isOurs(off))
        #expect(on.source.contains("window.__mnUpscaleConfig = {on: true}"))
        #expect(off.source.contains("window.__mnUpscaleConfig = {on: false}"))
        #expect(!on.isForMainFrameOnly)
        #expect(on.injectionTime == .atDocumentStart)
    }

    /// Off, a page gets none of it, not even a script waiting in every frame; turned on, pages open now get it, and
    /// lose it again turned off.
    @Test func offPagesGetNoScript() throws {
        let suite = "VideoUpscaleTests.\(UUID().uuidString)"
        let fresh = try #require(UserDefaults(suiteName: suite))
        defer { fresh.removePersistentDomain(forName: suite) }
        let saved = VideoUpscale.defaults
        defer { VideoUpscale.defaults = saved }
        VideoUpscale.defaults = fresh
        let webView = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        let controller = webView.configuration.userContentController
        VideoUpscale.attach(to: webView)
        #expect(!controller.userScripts.contains(where: VideoUpscale.isOurs))
        VideoUpscale.isOn = true
        #expect(controller.userScripts.filter(VideoUpscale.isOurs).count == 1)
        // A page opened while it was off gets the whole script at once.
        #expect(VideoUpscale.change(on: true).contains("window.__mnUpscaleConfig = {on: true}"))
        VideoUpscale.isOn = false
        #expect(!controller.userScripts.contains(where: VideoUpscale.isOurs))
        #expect(VideoUpscale.change(on: false) == "window.__mnUpscale?.set(false)")
    }

    /// The script parses, and leaves a page alone where WebGPU or WebCodecs aren't there to draw with.
    @Test func scriptParsesAndStaysOutWithoutWebGPU() throws {
        let script = try #require(VideoUpscale.script(on: true))
        let context = try #require(JSContext())
        context.evaluateScript("var window = this; var navigator = {};")
        context.evaluateScript(script.source)
        #expect(context.exception == nil)
        #expect(context.evaluateScript("typeof window.__mnUpscale").toString() == "undefined")
    }
}

/// Settings › AI Features: searching history by meaning and upscaling videos are both off until you turn them on.
@MainActor
struct AIFeaturesDefaultTests {
    @Test func offUntilTurnedOn() throws {
        let suite = "AIFeaturesDefaultTests.\(UUID().uuidString)"
        let fresh = try #require(UserDefaults(suiteName: suite))
        defer { fresh.removePersistentDomain(forName: suite) }
        let saved = (VideoUpscale.defaults, MeaningSearch.defaults)
        defer { VideoUpscale.defaults = saved.0; MeaningSearch.defaults = saved.1 }
        VideoUpscale.defaults = fresh
        MeaningSearch.defaults = fresh
        #expect(!VideoUpscale.isOn)
        #expect(!MeaningSearch.isOn)
        // Turned on, they stay on.
        fresh.set(true, forKey: "UpscalesVideos")
        fresh.set(true, forKey: "MeaningSearch")
        #expect(VideoUpscale.isOn)
        #expect(MeaningSearch.isOn)
    }
}
