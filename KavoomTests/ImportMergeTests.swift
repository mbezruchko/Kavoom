import Foundation
import Testing
@testable import Kavoom

/// Several browsers' sidebars put together on the welcome's merge step.
@MainActor
struct ImportMergeTests {
    typealias M = ImportMerge

    static func page(_ host: String, _ folder: [String] = []) -> M.Page {
        M.Page(url: URL(string: "https://\(host)/")!, title: host, folder: folder)
    }

    /// Arc with Work (two loose pages, two in Projects) and Personal, and its Favorites; Chrome with Work (GitHub
    /// again, and Jira in Team) and Shopping.
    static func sources() -> [M.Source] {
        var arc = M.Source(id: "arc", name: "Arc")
        arc.spaces = [M.Space(name: "Work", color: .sky, pages: [page("github.com"), page("figma.com"), page("notion.so", ["Projects"]), page("vercel.com", ["Projects"])]),
                      M.Space(name: "Personal", color: .rose, pages: [page("reddit.com")])]
        arc.favorites = [M.Source.Favorites(profile: nil, pages: [page("mail.google.com"), page("linear.app")])]
        var chrome = M.Source(id: "chrome", name: "Chrome")
        chrome.spaces = [M.Space(name: "Work", color: .sage, pages: [page("github.com"), page("atlassian.net", ["Team"])]),
                         M.Space(name: "Shopping", color: .sand, pages: [page("ikea.com")])]
        chrome.favorites = [M.Source.Favorites(profile: nil, pages: [page("mail.google.com")])]
        return [arc, chrome]
    }

    /// By default everything: spaces of one name as one, a page in both once, with both its browsers.
    @Test func mergesEverything() {
        let result = M.merge(Self.sources(), M.State())
        #expect(result.spaces.map(\.id.name) == ["Work", "Personal", "Shopping"])
        let work = result.spaces[0]
        // Folders first, as a sidebar keeps them.
        #expect(work.pages.map { $0.url.host() } == ["notion.so", "vercel.com", "atlassian.net", "github.com", "figma.com"])
        let github = work.pages.first { $0.url.host() == "github.com" }
        #expect(github?.sources == ["arc", "chrome"])
        #expect(github?.keys.count == 2)
        #expect(work.sources == ["arc", "chrome"])
        #expect(work.color == .sky)
        #expect(result.favorites(of: nil).map { $0.url.host() } == ["mail.google.com", "linear.app"])
        #expect(result.pageCount == 9)
    }

    /// Taking a page out of your sidebar takes every browser's copy; clicking it in its browser brings it back.
    @Test func takingOutAndBack() {
        var state = M.State()
        let sources = Self.sources()
        let github = M.merge(sources, state).spaces[0].pages.first { $0.url.host() == "github.com" }!
        state.takeOut(github.keys)
        #expect(!M.merge(sources, state).spaces[0].pages.contains { $0.url.host() == "github.com" })
        state.toggle(.pinned("chrome", space: 0, 0))
        let back = M.merge(sources, state).spaces[0].pages.first { $0.url.host() == "github.com" }
        #expect(back?.sources == ["chrome"])
        state = M.State()
        state.toggle(.pinned("arc", space: 1, 0))
        // A space with nothing left in it stays listed, empty: nothing of it is written.
        #expect(M.merge(sources, state).spaces.first { $0.id.name == "Personal" }?.pages.isEmpty == true)
    }

    /// A browser left out, one browser only, and any of its pages dragged in bring it back.
    @Test func browsersInAndOut() {
        let sources = Self.sources()
        var state = M.State()
        state.setSource("chrome", on: false)
        #expect(M.merge(sources, state).spaces.map(\.id.name) == ["Work", "Personal"])
        state.useOnly("chrome")
        #expect(state.sourcesOff.isEmpty)
        #expect(M.merge(sources, state).spaces.map(\.id.name) == ["Work", "Shopping"])
        // Dragging one of Arc's pages in: Arc joins again, so "only Chrome" is over.
        state.put([.pinned("arc", space: 1, 0)], at: .pinned(M.SpaceID(profile: nil, name: "Shopping"), folder: []))
        #expect(state.only == nil)
        let result = M.merge(sources, state)
        #expect(result.spaces.first { $0.id.name == "Shopping" }?.pages.map { $0.url.host() } == ["reddit.com", "ikea.com"])
        #expect(result.spaces.first { $0.id.name == "Personal" }?.pages.isEmpty == true)
        state.useOnly("chrome")
        state.useOnly("chrome")
        #expect(state.only == nil)
    }

    /// Pages dragged into Favorites or a folder go there.
    @Test func dragging() {
        let sources = Self.sources()
        var state = M.State()
        state.put([.pinned("arc", space: 0, 1)], at: .favorite(profile: nil))
        state.put([.pinned("chrome", space: 1, 0)], at: .pinned(M.SpaceID(profile: nil, name: "Work"), folder: ["Projects"]))
        state.put([.favorite("arc", profile: nil, 1)], at: .pinned(M.SpaceID(profile: nil, name: "Work"), folder: ["Team"]))
        let result = M.merge(sources, state)
        #expect(result.favorites(of: nil).map { $0.url.host() } == ["figma.com", "mail.google.com"])
        let work = result.spaces[0]
        #expect(work.pages.first { $0.url.host() == "ikea.com" }?.folder == ["Projects"])
        #expect(work.pages.first { $0.url.host() == "linear.app" }?.folder == ["Team"])
        #expect(result.spaces.first { $0.id.name == "Shopping" }?.pages.isEmpty == true)
        #expect(!state.isPlain)
    }

    /// Addresses that differ only by how the page was reached are one page: Arc's Gmail with Google's `pli`, Dia's
    /// without. What picks the page (an account, a video) still tells them apart.
    @Test func trackingItemsDontMakeTwoPages() {
        let url = { (s: String) in URL(string: s)! }
        #expect(M.address(url("https://mail.google.com/mail/u/0/?pli=1#inbox")) == M.address(url("https://mail.google.com/mail/u/0/#inbox")))
        #expect(M.address(url("https://calendar.google.com/calendar/u/0/r?pli=1")) == M.address(url("https://calendar.google.com/calendar/u/0/r")))
        #expect(M.address(url("https://example.com/?utm_source=x&id=3")) == M.address(url("https://example.com/?id=3")))
        #expect(M.address(url("https://mail.google.com/mail/u/0/")) != M.address(url("https://mail.google.com/mail/u/2/")))
        #expect(M.address(url("https://youtube.com/watch?v=a")) != M.address(url("https://youtube.com/watch?v=b")))
        var arc = M.Source(id: "arc", name: "Arc")
        arc.favorites = [M.Source.Favorites(profile: nil, pages: [M.Page(url: url("https://mail.google.com/mail/u/0/?pli=1#inbox"), title: "Gmail")])]
        var dia = M.Source(id: "dia", name: "Dia")
        dia.favorites = [M.Source.Favorites(profile: nil, pages: [M.Page(url: url("https://mail.google.com/mail/u/0/#inbox"), title: "Gmail")])]
        let favorites = M.merge([arc, dia], M.State()).favorites(of: nil)
        #expect(favorites.count == 1)
        #expect(favorites.first?.sources == ["arc", "dia"])
    }

    /// A browser's whole space out, its Favorites staying; one of its pages back in by itself.
    @Test func wholeSpaceOut() {
        let sources = Self.sources()
        var state = M.State()
        state.setSpace("arc", space: 0, pages: 4, on: false)
        func work(_ result: M.Result) -> M.ResultSpace? { result.spaces.first { $0.id.name == "Work" } }
        var result = M.merge(sources, state)
        // Chrome's Work is still there, and still first.
        #expect(result.spaces.map(\.id.name) == ["Work", "Personal", "Shopping"])
        #expect(work(result)?.pages.map { $0.url.host() } == ["atlassian.net", "github.com"])
        #expect(work(result)?.pages.last?.sources == ["chrome"])
        #expect(result.favorites(of: nil).count == 2)
        state.toggle(.pinned("arc", space: 0, 2))
        result = M.merge(sources, state)
        #expect(work(result)?.pages.map { $0.url.host() } == ["notion.so", "atlassian.net", "github.com"])
        state.setSpace("arc", space: 0, pages: 4, on: true)
        #expect(M.merge(sources, state).spaces[0].pages.count == 5)
    }

    /// Two spaces of different names made one: a browser's space put into one of yours, or one of yours into another,
    /// pages dragged there going along; and apart again.
    @Test func linkingSpaces() {
        let sources = Self.sources()
        var state = M.State()
        let work = M.SpaceID(profile: nil, name: "Work"), shopping = M.SpaceID(profile: nil, name: "Shopping")
        M.link(M.SpaceRef(source: "chrome", space: 1), to: work, in: sources, &state)
        var result = M.merge(sources, state)
        #expect(result.spaces.map(\.id.name) == ["Work", "Personal"])
        #expect(result.spaces[0].pages.last?.url.host() == "ikea.com")
        #expect(M.target(of: M.SpaceRef(source: "chrome", space: 1), in: sources, state) == work)
        // Apart again.
        M.link(M.SpaceRef(source: "chrome", space: 1), to: shopping, in: sources, &state)
        #expect(state.linked.isEmpty)
        // Personal, with a page dragged into it, into Work whole.
        state.put([.pinned("chrome", space: 1, 0)], at: .pinned(M.SpaceID(profile: nil, name: "Personal"), folder: ["Home"]))
        M.join(M.SpaceID(profile: nil, name: "Personal"), into: work, in: sources, &state)
        result = M.merge(sources, state)
        // Shopping, its one page now in Work, stays listed with nothing in it.
        #expect(result.spaces.map(\.id.name) == ["Work", "Shopping"])
        #expect(result.spaces[1].pages.isEmpty)
        #expect(result.spaces[0].pages.first { $0.url.host() == "ikea.com" }?.folder == ["Home"])
        #expect(result.spaces[0].pages.contains { $0.url.host() == "reddit.com" })
    }

    /// A space left out whole stays listed with its parts and nothing kept; splitting one apart puts each browser's
    /// space back under its own name.
    @Test func spacesOutAndSplit() {
        let sources = Self.sources()
        var state = M.State()
        let work = M.SpaceID(profile: nil, name: "Work")
        state.spacesOff.insert(work)
        var result = M.merge(sources, state)
        let off = result.spaces.first { $0.id == work }
        #expect(off?.isOff == true)
        #expect(off?.pages.isEmpty == true)
        #expect(off?.parts == [M.SpaceRef(source: "arc", space: 0), M.SpaceRef(source: "chrome", space: 0)])
        #expect(result.pageCount == 4)
        state.spacesOff = []
        M.link(M.SpaceRef(source: "chrome", space: 1), to: work, in: sources, &state)
        M.split(work, &state)
        #expect(state.linked.isEmpty)
        result = M.merge(sources, state)
        #expect(result.spaces.map(\.id.name) == ["Work", "Personal", "Shopping"])
    }

    /// A profile the import would make brought into yours: its spaces and Favorites go there, a space of the same
    /// name there becoming one with it; and apart again.
    @Test func profileIntoYours() {
        var sources = Self.sources()
        var dia = M.Source(id: "dia", name: "Dia")
        dia.spaces = [M.Space(name: "Work", color: .mint, profile: "Family", pages: [Self.page("school.example")])]
        dia.favorites = [M.Source.Favorites(profile: "Family", pages: [Self.page("icloud.com")])]
        sources.append(dia)
        var state = M.State()
        var result = M.merge(sources, state)
        #expect(result.profiles == [nil, "Family"])
        #expect(result.spaces.map(\.id.name) == ["Work", "Personal", "Shopping", "Work"])
        state.profilesIn.insert("Family")
        result = M.merge(sources, state)
        #expect(result.profiles == [nil])
        #expect(result.spaces.map(\.id.name) == ["Work", "Personal", "Shopping"])
        #expect(result.spaces[0].pages.last?.url.host() == "school.example")
        #expect(result.favorites(of: nil).map { $0.url.host() } == ["mail.google.com", "linear.app", "icloud.com"])
        state.profilesIn.remove("Family")
        #expect(M.merge(sources, state).profiles == [nil, "Family"])
    }

    /// A folder's pages all out at once, and back, its browser with them.
    @Test func wholeFolder() {
        let sources = Self.sources()
        var state = M.State()
        let projects = [M.Key.pinned("arc", space: 0, 2), .pinned("arc", space: 0, 3)]
        state.setPages(projects, on: false)
        #expect(!M.merge(sources, state).spaces[0].pages.contains { $0.folder == ["Projects"] })
        state.setSource("arc", on: false)
        state.setPages(projects, on: true)
        #expect(state.uses("arc"))
        #expect(M.merge(sources, state).spaces[0].pages.filter { $0.folder == ["Projects"] }.count == 2)
    }

    /// Pages of one name told apart by their port, account or the start of their path.
    @Test func titlesOfOneName() {
        let url = { (s: String) in URL(string: s)! }
        let names = M.shownTitles([(url("http://localhost:5173/home"), "localhost"), (url("http://localhost:9060/editor"), "localhost"),
                                   (url("https://mail.google.com/mail/u/2/#inbox"), "Gmail"), (url("https://mail.google.com/mail/u/0/"), "Gmail"),
                                   (url("https://claude.ai/artifact/X"), "Claude"), (url("https://claude.ai/chat/Y"), "Claude"),
                                   (url("https://claude.ai/artifact/XwDmgzFbgYJ6"), "Claude"),
                                   (url("https://github.com/"), "GitHub")])
        // The two artifacts share their short hint, so each says more of its address.
        #expect(names == ["localhost · :5173", "localhost · :9060", "Gmail · u/2", "Gmail · u/0", "Claude · artifact/X", "Claude · chat",
                          "Claude · artifact/XwDmgzFb", "GitHub"])
    }

    /// Rows as a sidebar lists them: pages outside folders, then each folder with its own pages before the folders in
    /// it; a shut folder hides what's inside and says how many.
    @Test func rows() {
        let folders: [[String]] = [["A"], [], ["A", "B"], ["C"], ["A"]]
        let open = M.rows(folders) { _ in true }
        #expect(open == [.folder(path: ["A"], depth: 0, open: true, count: 3), .page(index: 0, depth: 1),
                         .folder(path: ["A", "B"], depth: 1, open: true, count: 1), .page(index: 2, depth: 2), .page(index: 4, depth: 1),
                         .page(index: 1, depth: 0), .folder(path: ["C"], depth: 0, open: true, count: 1), .page(index: 3, depth: 1)])
        let shut = M.rows(folders) { $0 != ["A"] }
        #expect(shut == [.folder(path: ["A"], depth: 0, open: false, count: 3), .page(index: 1, depth: 0),
                         .folder(path: ["C"], depth: 0, open: true, count: 1), .page(index: 3, depth: 1)])
    }

    /// Your sidebar keeps folders at the top, and an order of your own once you set one.
    @Test func foldersFirstAndArranged() {
        let sources = Self.sources()
        var state = M.State()
        let work = M.merge(sources, state).spaces[0]
        #expect(work.pages.firstIndex { $0.folder.isEmpty }! > work.pages.lastIndex { !$0.folder.isEmpty }!)
        let reversed = work.pages.map { M.address($0.url) }.reversed()
        state.arranged[work.id] = Array(reversed)
        #expect(M.merge(sources, state).spaces[0].pages.map { M.address($0.url) } == Array(reversed))
    }

    /// Arc's sidebar comes over with its folder paths; profiles' spaces keep their profile apart.
    @Test func readsArcSidebar() throws {
        let export = try #require(DiaExport.parse(DiaExportTests.arcSample, name: "Arc Data Export"))
        let source = M.source(arc: DiaExport.sidebar(export), id: "arc", name: "Arc", icon: nil)
        #expect(source.spaces.map(\.name) == ["Work", "Home", "Code"])
        #expect(source.spaces[0].pages.map(\.folder) == [[], [], ["Projects"], ["Projects", "Specs"], ["Projects", "Specs", "Drafts"]])
        // Listed under Work and Home both, each favorite comes once.
        #expect(source.favorites.map(\.pages.count) == [2])
        #expect(source.spaces.allSatisfy { $0.profile == nil })
    }
}
