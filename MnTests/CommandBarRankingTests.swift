import Foundation
import Testing
@testable import Mn

/// The command bar's rows say each thing once (#135, #136): no open Settings tab under the Settings command, no grey
/// line repeating the title, and Mn Mini's recent list without pages that only failed to load.
struct CommandBarRankingTests {
    private final class FakeTab {
        let name: String
        let failed: Bool
        init(_ name: String, failed: Bool = false) { self.name = name; self.failed = failed }
    }

    @Test func settingsTabGivesWayToTheSettingsCommand() {
        let settings = URL(string: "mn://settings")!
        let history = URL(string: "mn://history")!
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
}
