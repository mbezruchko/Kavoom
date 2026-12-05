import Foundation
import Testing
@testable import Kavoom

/// The command bar's rows say each thing once (#135, #136): no open Settings tab under the Settings command, no grey
/// line repeating the title, and Kavoom Mini's recent list without pages that only failed to load.
struct CommandBarRankingTests {
    private final class FakeTab {
        let name: String
        let failed: Bool
        init(_ name: String, failed: Bool = false) { self.name = name; self.failed = failed }
    }

    @Test func settingsTabGivesWayToTheSettingsCommand() {
        let settings = URL(string: "kavoom://settings")!
        let history = URL(string: "kavoom://history")!
        #expect(CommandRanker.repeatsCommand(settings, offered: ["settings", "import"]))
        #expect(CommandRanker.repeatsCommand(history, offered: ["history"]))
        // Without the command among the rows, the open tab is the only way there: it stays.
        #expect(!CommandRanker.repeatsCommand(settings, offered: ["import"]))
        #expect(!CommandRanker.repeatsCommand(URL(string: "https://example.com/settings")!, offered: ["settings"]))
        #expect(!CommandRanker.repeatsCommand(nil, offered: ["settings"]))
    }

    @Test func detailThatRepeatsTheTitleIsLeftOut() {
        #expect(CommandRanker.detail("nosuchsite.example", under: "nosuchsite.example") == "")
        #expect(CommandRanker.detail("example.com", under: "www.example.com") == "")
        #expect(CommandRanker.detail("Example.com", under: "example.com") == "")
        #expect(CommandRanker.detail("example.com/news", under: "Example News") == "example.com/news")
        #expect(CommandRanker.detail("example.com/news", under: "example.com") == "example.com/news")
    }

    @Test func miniLeavesOutPagesThatFailedToLoad() {
        let tabs = [FakeTab("on"), FakeTab("a"), FakeTab("bad", failed: true), FakeTab("b"), FakeTab("cert", failed: true)]
        let mini = CommandRanker.recentChoices(tabs, selected: tabs[0], failed: \.failed, leavingOutFailed: true)
        #expect(mini.map(\.name) == ["a", "b"])
        let bar = CommandRanker.recentChoices(tabs, selected: tabs[0], failed: \.failed, leavingOutFailed: false)
        #expect(bar.map(\.name) == ["a", "bad", "b", "cert"])
    }

    @Test func recentListStaysAtSix() {
        let tabs = (0..<10).map { FakeTab("\($0)") }
        #expect(CommandRanker.recentChoices(tabs, selected: nil, failed: \.failed, leavingOutFailed: true).count == 6)
        // The one you're on is left out of the six, as before.
        #expect(CommandRanker.recentChoices(tabs, selected: tabs[2], failed: \.failed, leavingOutFailed: false).map(\.name)
                == ["0", "1", "3", "4", "5"])
    }

    @MainActor @Test func openTabsAreNotOffered() {
        let space = Library.shared.spaces[0].id
        let manager = TabManager(spaceID: space)
        defer { manager.invalidate() }
        let profile = Profiles.shared.profile(forSpace: space)
        manager.newTab(url: URL(string: "https://zqswitch.example/one")!, spaceID: space, select: false, title: "zqswitch one")
        manager.newTab(url: URL(string: "https://zqswitch.example/two")!, spaceID: space, title: "zqswitch two")
        func results(_ text: String) -> [CommandResult] {
            CommandRanker.results(for: text, manager: manager, profile: profile, suggestions: [], history: [], editingCurrent: false, historyOnly: false)
        }
        #expect(results("").isEmpty)
        let typed = results("zqswitch")
        #expect(!typed.isEmpty)
        #expect(!typed.contains { if case .switchTo = $0.kind { true } else { false } })
    }

    /// A page from History that's open in another tab, in any space: its row stays a History row, and Return goes to
    /// that tab. Not the page on screen, and not one closed or never open.
    @MainActor @Test func historyPageOpenInATabGoesToThatTab() {
        let spaces = Library.shared.spaces
        let space = spaces[0].id
        let manager = TabManager(spaceID: space)
        defer { manager.invalidate() }
        let profile = Profiles.shared.profile(forSpace: space)
        let elsewhere = URL(string: "https://zqopen.example/elsewhere")!
        let here = URL(string: "https://zqopen.example/here")!
        let never = URL(string: "https://zqopen.example/never")!
        let other = spaces.first { $0.id != space && Profiles.shared.profile(forSpace: $0.id) === profile }?.id ?? space
        let away = manager.newTab(url: elsewhere, spaceID: other, select: false, title: "zqopen elsewhere")
        manager.newTab(url: here, spaceID: space, title: "zqopen here")
        let history = [elsewhere, here, never].map { HistoryEntry(url: $0, title: "zqopen \($0.lastPathComponent)", visitCount: 1, lastVisit: Date()) }
        let results = CommandRanker.results(for: "zqopen", manager: manager, profile: profile, suggestions: [], history: history,
                                            editingCurrent: false, historyOnly: false)
        func row(_ url: URL) -> CommandResult? { results.first { $0.kind == .history(url) } }
        #expect(row(elsewhere)?.openTab == away.id)
        #expect(row(elsewhere)?.actionLabel == CommandResult(kind: .switchTo(away.id), title: "", detail: "").actionLabel)
        #expect(row(here)?.openTab == nil)
        #expect(row(never)?.openTab == nil)
        #expect(!results.contains { if case .switchTo = $0.kind { true } else { false } })
    }

    /// What was typed read in another keyboard layout ("ghbdtn" as "привет"): right under what you typed when it's
    /// only real words, first when it matches something you have, never when it's neither.
    @MainActor @Test func theOtherLayoutsReadingIsOfferedBesideWhatWasTyped() {
        let profile = Profiles.shared.profile(forSpace: Library.shared.spaces[0].id)
        func results(_ text: String, _ other: CommandRanker.OtherLayout?, historyOnly: Bool = false) -> [CommandResult] {
            CommandRanker.results(for: text, manager: nil, profile: profile, suggestions: ["привет"], history: [], editingCurrent: false,
                                  historyOnly: historyOnly, otherLayout: other)
        }
        // Only words: under what you typed, which Return still searches. The engine's own suggestion of it isn't
        // listed a second time.
        let words = results("ghbdtn", .init(text: "привет", readsFine: true))
        #expect(words.first?.kind == .search("ghbdtn"))
        #expect(words.dropFirst().first?.kind == .search("привет"))
        #expect(words.dropFirst().first?.detail == CommandRanker.otherLayoutDetail)
        #expect(!words.contains { $0.kind == .suggestion("привет") })
        // Neither words nor anything you have: not offered.
        #expect(!results("xjqz", .init(text: "чощя")).contains { $0.detail == CommandRanker.otherLayoutDetail })
        // Pages in History: what you meant comes first, then what you typed, and its pages follow.
        let page = HistoryEntry(url: URL(string: "https://zqlayout.example/tbank")!, title: "zqlayout tbank", visitCount: 3, lastVisit: Date())
        let had = results("еифтл", .init(text: "tbank", history: [page]))
        #expect(had.first?.kind == .search("tbank"))
        #expect(had.dropFirst().first?.kind == .search("еифтл"))
        #expect(had.contains { $0.kind == .history(page.url) })
        // A site it completes to: that site, first.
        let site = InlineCompletion.Match(text: "zqlayout.example", url: URL(string: "https://zqlayout.example")!)
        let completed = results("ячдфнщ", .init(text: "zqlayo", completion: site))
        #expect(completed.first?.kind == .open(site.url))
        #expect(completed.first?.title == "zqlayout.example")
        #expect(completed.first?.detail == CommandRanker.otherLayoutDetail)
        // An address: opened, not searched.
        #expect(results("нщгегиуюсщь", .init(text: "youtube.com", readsFine: true)).dropFirst().first?.kind
                == .open(URL(string: "https://youtube.com")!, httpFallback: true))
        // Searching history: the other layout's pages, and no web search for it.
        let other = HistoryEntry(url: URL(string: "https://zqlayout.example/other")!, title: "привет zqlayout", visitCount: 1, lastVisit: Date())
        #expect(results("ghbdtn", .init(text: "привет", readsFine: true, history: [other]), historyOnly: true).map(\.kind) == [.history(other.url)])
    }
}
