import AppKit
import Testing
@testable import Kavoom

/// Settings as a tab: its address names the section, and the section comes back from the address.
@MainActor
struct SettingsPageTests {
    @Test func eachSectionHasAnAddress() {
        #expect(SettingsPage.url(for: .general).absoluteString == "kavoom://settings")
        #expect(SettingsPage.url(for: .privacy).absoluteString == "kavoom://settings/privacy")
        for pane in SettingsPane.allCases {
            #expect(SettingsPage.pane(for: SettingsPage.url(for: pane)) == pane)
        }
    }

    @Test func readsTheAddressAPageLeaves() {
        // What history.replaceState leaves for General, and an address typed by hand.
        #expect(SettingsPage.pane(for: URL(string: "kavoom://settings/")) == .general)
        #expect(SettingsPage.pane(for: URL(string: "kavoom://settings/nothing")) == .general)
        #expect(SettingsPage.pane(for: URL(string: "kavoom://settings/shortcuts")) == .shortcuts)
    }

    @Test func addressesFromBeforeTheNewSectionsStillOpen() {
        // A Settings tab kept with the session names its section, so every name it may have saved still opens it.
        let saved: [String: SettingsPane] = ["general": .general, "spaces": .spaces, "passwords": .passwords, "privacy": .privacy,
                                             "translation": .translation, "extensions": .extensions, "shortcuts": .shortcuts]
        for (name, pane) in saved {
            #expect(SettingsPage.pane(for: URL(string: "kavoom://settings/\(name)")) == pane)
        }
    }

    @Test func theNewSectionsHaveTheirOwnAddresses() {
        #expect(SettingsPage.pane(for: URL(string: "kavoom://settings/appearance")) == .appearance)
        #expect(SettingsPage.pane(for: URL(string: "kavoom://settings/tabs")) == .tabs)
        #expect(SettingsPage.pane(for: URL(string: "kavoom://settings/search")) == .search)
        #expect(SettingsPage.pane(for: URL(string: "kavoom://settings/mini")) == .mini)
        #expect(SettingsPage.url(for: .mini).absoluteString == "kavoom://settings/mini")
        #expect(SettingsPage.pane(for: URL(string: "kavoom://settings/automation")) == .automation)
        #expect(SettingsPage.pane(for: URL(string: "kavoom://settings/developer")) == .developer)
        #expect(SettingsPage.url(for: .aiFeatures).absoluteString == "kavoom://settings/ai")
        #expect(SettingsPage.pane(for: URL(string: "kavoom://settings/ai")) == .aiFeatures)
    }

    @Test func theColumnKeepsItsOrder() {
        #expect(SettingsPane.allCases == [.general, .downloads, .appearance, .tabs, .spaces, .profiles, .search, .mini, .translation, .aiFeatures, .passwords,
                                          .privacy, .websiteData, .extensions, .shortcuts, .automation, .developer])
    }

    @Test func theColumnIsInGroups() {
        let groups = SettingsPane.columnGroups(manyProfiles: false)
        #expect(groups.shared == [[.general, .downloads, .appearance, .tabs, .spaces, .profiles], [.search, .mini, .translation, .aiFeatures],
                                  [.passwords, .privacy], [.extensions, .shortcuts, .automation, .developer]])
        #expect(groups.profile.isEmpty)
        // A gap before each group but the first.
        #expect(SettingsPane.groupStarts(manyProfiles: false) == [.search, .passwords, .extensions])
    }

    @Test func withMoreProfilesExtensionsLeavesItsGroup() {
        let groups = SettingsPane.columnGroups(manyProfiles: true)
        #expect(groups.shared == [[.general, .downloads, .appearance, .tabs, .spaces, .profiles], [.search, .mini, .translation, .aiFeatures],
                                  [.passwords, .privacy], [.shortcuts, .automation, .developer]])
        #expect(groups.profile == [.extensions, .websiteData])
        #expect(SettingsPane.groupStarts(manyProfiles: true) == [.search, .passwords, .shortcuts])
    }

    @Test func eachGroupHasAHeading() {
        #expect(SettingsPane.headed(manyProfiles: false) == [.general, .search, .passwords, .extensions])
        #expect(SettingsPane.headed(manyProfiles: true) == [.general, .search, .passwords, .shortcuts])
        #expect(SettingsPane.groupTitle(startingAt: .extensions) == SettingsPane.groupTitle(startingAt: .shortcuts))
        #expect(SettingsPane.groupTitle(startingAt: .tabs) == nil)
    }

    @Test func withOneProfileTheColumnIsAsItWasBeforeProfiles() {
        let column = SettingsPane.column(manyProfiles: false)
        #expect(column.shared == [.general, .downloads, .appearance, .tabs, .spaces, .profiles, .search, .mini, .translation, .aiFeatures, .passwords, .privacy,
                                  .extensions, .shortcuts, .automation, .developer])
        #expect(column.profile.isEmpty)
        // What websites keep is in Privacy, and an address that names Website Data opens it there.
        #expect(SettingsPane.websiteData(manyProfiles: false) == .privacy)
        #expect(SettingsPane.websiteData.shown(manyProfiles: false) == .privacy)
        #expect(SettingsPane.privacy.shown(manyProfiles: false) == .privacy)
    }

    @Test func withMoreProfilesTheSectionsAboutOneStandApart() {
        let column = SettingsPane.column(manyProfiles: true)
        #expect(column.profile == [.extensions, .websiteData])
        #expect(column.shared == [.general, .downloads, .appearance, .tabs, .spaces, .profiles, .search, .mini, .translation, .aiFeatures, .passwords, .privacy,
                                  .shortcuts, .automation, .developer])
        // Every section is listed once.
        #expect(Set(column.shared + column.profile) == Set(SettingsPane.allCases))
        #expect(SettingsPane.websiteData(manyProfiles: true) == .websiteData)
        #expect(SettingsPane.websiteData.shown(manyProfiles: true) == .websiteData)
        #expect(SettingsPage.url(for: .websiteData).absoluteString == "kavoom://settings/website-data")
    }

    @Test func onlyItsOwnAddressIsSettings() {
        #expect(SettingsPage.isSettings(URL(string: "kavoom://settings/spaces")))
        #expect(!SettingsPage.isSettings(URL(string: "kavoom://history")))
        #expect(!SettingsPage.isSettings(URL(string: "https://settings.example.com")))
        #expect(!HistoryPage.isHistory(URL(string: "kavoom://settings")))
        #expect(HistoryPage.isInternal(URL(string: "kavoom://settings")))
    }
}

/// A group whose rows are read a moment after they're asked for is filled again only when what it lists changes.
struct GroupListingTests {
    @Test func theSameRowsAreNeverReadTwice() {
        var listing = GroupListing<[String]>()
        let answer1 = listing.needs(["a", "b"])
        #expect(answer1)
        // Asked again while they're being read: nothing more to do.
        let answer2 = listing.needs(["a", "b"])
        #expect(!answer2)
        let answer3 = listing.arrived(["a", "b"])
        #expect(answer3)
        #expect(listing.shown == ["a", "b"])
        // Asked again once they show: they stay as they are.
        let answer4 = listing.needs(["a", "b"])
        #expect(!answer4)
        // Something else: read.
        let answer5 = listing.needs(["a"])
        #expect(answer5)
    }

    @Test func rowsReadForSomethingNoLongerWantedAreDropped() {
        var listing = GroupListing<[String]>()
        let answer6 = listing.needs(["a"])
        #expect(answer6)
        let answer7 = listing.needs(["b"])
        #expect(answer7)
        // The first answer comes in after the second was asked for.
        let answer8 = listing.arrived(["a"])
        #expect(!answer8)
        #expect(listing.shown == nil)
        let answer9 = listing.arrived(["b"])
        #expect(answer9)
        #expect(listing.shown == ["b"])
    }

    @Test func aGroupShownAtOnceOrEmptiedStartsOver() {
        var listing = GroupListing<[String]>()
        let answer10 = listing.needs(["a"])
        #expect(answer10)
        // Nothing to list after all: shown empty at once, and the answer still coming is dropped.
        listing.show([])
        let answer11 = listing.arrived(["a"])
        #expect(!answer11)
        #expect(listing.shown == [])
        let answer12 = listing.needs([])
        #expect(!answer12)
        // Its rows taken out (another profile is shown): the same list has to be read again.
        let answer13 = listing.needs(["a"])
        #expect(answer13)
        let answer14 = listing.arrived(["a"])
        #expect(answer14)
        listing.forget()
        let answer15 = listing.needs(["a"])
        #expect(answer15)
    }

}

/// Find a setting, in Settings' header.
@MainActor
struct SettingsSearchTests {
    /// Find a setting knows the words people look for, and leads to the nearest row where there's no such setting.
    @Test func findsCommonWords() {
        let settings = SettingsView(pane: .general)
        let expected = ["startup": "Ask before quitting", "launch": "Ask before quitting", "homepage": "New tabs open",
                        "home page": "New tabs open", "new tab": "New tabs open", "dark mode": "Dark pages",
                        "appearance": "Dark pages", "default app": "Default browser"]
        for (words, row) in expected {
            settings.debugFind(words)
            #expect(settings.debugFound.contains(row), "“\(words)” should find \(row)")
        }
    }

    /// Automation is found by the words people use for it, and its rows still are once they moved out of General.
    @Test func findsAutomation() {
        let settings = SettingsView(pane: .general)
        for words in ["mcp", "ai", "agent", "automation", "api"] {
            settings.debugFind(words)
            #expect(settings.debugFound.contains("Let AI apps use Kavoom"), "“\(words)” should find Let AI apps use Kavoom")
        }
        settings.debugFind("apple events")
        #expect(settings.debugFound.contains("Allow JavaScript from Apple Events"))
        settings.debugFind("applescript")
        #expect(settings.debugFound.contains("Allow JavaScript from Apple Events"))
        settings.debugFind("mcp guide")
        #expect(settings.debugFound.contains("How it works"))
    }

    /// A section's name over what a search found opens that section with the search emptied, as its place in the
    /// column does, and the tab's address follows; VoiceOver reads it as a button that says where it goes.
    @Test func aSectionsNameInTheResultsOpensIt() throws {
        let settings = SettingsView(pane: .general)
        settings.frame = NSRect(x: 0, y: 0, width: 1040, height: 776)
        settings.layoutSubtreeIfNeeded()
        var opened: SettingsPane?
        settings.onPaneChange = { opened = $0 }
        settings.debugFind("dark mode")
        let headings = settings.debugResultHeadings
        let pane = try #require(SettingsPane.allCases.first { $0 != .general && headings[$0] != nil })
        let heading = try #require(headings[pane])
        #expect(heading.accessibilityRole() == .button)
        let said = heading.accessibilityLabel() ?? ""
        #expect(said.contains(pane.title) && said != pane.title, "\(said)")
        #expect(heading.accessibilityPerformPress())
        #expect(settings.pane == pane)
        #expect(opened == pane)
        #expect(settings.debugSearchText.isEmpty)
        #expect(settings.debugResultHeadings.isEmpty)
    }

    /// A shortcut new in an update, on keys you gave another item before it, comes without them: yours stands.
    @Test func aNewShortcutYouGaveAwayStaysYours() {
        let shiftD = Shortcuts.Combo(key: "d", modifiers: NSEvent.ModifierFlags([.command, .shift]).rawValue)
        let pin = Shortcuts.Combo(key: "d", modifiers: NSEvent.ModifierFlags.command.rawValue)
        let items: [(id: String, combo: Shortcuts.Combo)] = [
            ("duplicateTab:#0", shiftD),   // yours, saved
            ("toggleBookmark:#0", pin),    // shipped, untouched
            ("toggleDarkPages:#0", shiftD), // shipped in this version
        ]
        #expect(Shortcuts.keysYouGaveAway(items, saved: ["duplicateTab:#0": shiftD]) == ["toggleDarkPages:#0"])
        // Nothing of yours on them: every shipped key stays.
        #expect(Shortcuts.keysYouGaveAway(items, saved: [:]).isEmpty)
        // Your own choice for the new item is kept as it is.
        #expect(Shortcuts.keysYouGaveAway(items, saved: ["duplicateTab:#0": shiftD, "toggleDarkPages:#0": shiftD]).isEmpty)
    }

    /// Globe key shortcuts (Enter Full Screen) show the Globe first.
    @Test func globeKeyShowsInAShortcut() {
        let fullScreen = Shortcuts.Combo(key: "f", modifiers: NSEvent.ModifierFlags.function.rawValue)
        #expect(Shortcuts.caps(fullScreen) == [Shortcuts.globe, "F"])
        let both = Shortcuts.Combo(key: "f", modifiers: NSEvent.ModifierFlags([.function, .control, .command]).rawValue)
        #expect(Shortcuts.caps(both) == [Shortcuts.globe, "⌃", "⌘", "F"])
    }

    /// ⌘, in the window in front: Settings it finds go, and come otherwise, in History's place too. Settings… chosen
    /// from the menu only ever opens them.
    @Test func commandCommaOpensOrClosesSettings() {
        typealias C = BrowserWindowController
        #expect(C.settingsKey(fromKey: true, showsSettings: false, showsHistory: false, pointerOnSidebar: false) == .open)
        #expect(C.settingsKey(fromKey: true, showsSettings: true, showsHistory: false, pointerOnSidebar: false) == .close)
        #expect(C.settingsKey(fromKey: true, showsSettings: false, showsHistory: true, pointerOnSidebar: false) == .open)
        #expect(C.settingsKey(fromKey: false, showsSettings: true, showsHistory: false, pointerOnSidebar: false) == .open)
        #expect(C.settingsKey(fromKey: false, showsSettings: false, showsHistory: true, pointerOnSidebar: true) == .open)
    }

    /// ⌘Y in the window in front: History it finds goes, and comes otherwise, in Settings' place too; with the pointer on
    /// the sidebar it goes back to the space's tabs there. Show History chosen from the menu only ever opens it.
    @Test func commandYOpensOrClosesHistory() {
        typealias C = BrowserWindowController
        #expect(C.historyKey(fromKey: true, showsHistory: false, pointerOnSidebar: false) == .open)
        #expect(C.historyKey(fromKey: true, showsHistory: true, pointerOnSidebar: false) == .close)
        #expect(C.historyKey(fromKey: true, showsHistory: true, pointerOnSidebar: true) == .backToTabs)
        // Nothing to close: History comes, wherever the pointer is.
        #expect(C.historyKey(fromKey: true, showsHistory: false, pointerOnSidebar: true) == .open)
        #expect(C.historyKey(fromKey: false, showsHistory: true, pointerOnSidebar: true) == .open)
    }

    /// With the pointer on the sidebar, ⌘, closes Settings back to the space's tabs; History there gives way to Settings,
    /// as Settings give way to History for ⌘Y.
    @Test func commandCommaOnTheSidebarGoesBackToTheTabs() {
        typealias C = BrowserWindowController
        #expect(C.settingsKey(fromKey: true, showsSettings: true, showsHistory: false, pointerOnSidebar: true) == .backToTabs)
        #expect(C.settingsKey(fromKey: true, showsSettings: false, showsHistory: true, pointerOnSidebar: true) == .open)
        // Nothing over the pages: Settings come, wherever the pointer is.
        #expect(C.settingsKey(fromKey: true, showsSettings: false, showsHistory: false, pointerOnSidebar: true) == .open)
    }
}
