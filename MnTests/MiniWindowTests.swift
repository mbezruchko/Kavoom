import AppKit
import Foundation
import Testing
@testable import Mn

/// Where a mini window opens, and which links from other apps go to one.
@MainActor
struct MiniWindowTests {
    let screen = NSRect(x: 0, y: 25, width: 1440, height: 875)
    let size = NSSize(width: 900, height: 640)

    @Test func firstOneIsCenteredOnTheScreen() {
        let frame = MiniWindowController.frame(size: size, in: screen, taken: [])
        #expect(frame.size == size)
        #expect(frame.midX == screen.midX)
        #expect(abs(frame.midY - screen.midY) <= 0.5)
    }

    @Test func nextOnesCascadeDownAndRight() {
        let first = MiniWindowController.frame(size: size, in: screen, taken: [])
        let second = MiniWindowController.frame(size: size, in: screen, taken: [first])
        let third = MiniWindowController.frame(size: size, in: screen, taken: [first, second])
        #expect(second.minX > first.minX && second.maxY < first.maxY)
        #expect(third.minX > second.minX && third.maxY < second.maxY)
        #expect(second.size == size)
    }

    @Test func aClosedOnesSpotIsUsedAgain() {
        // The first was closed: the second still sits a step down, and the next new one takes the middle again.
        let first = MiniWindowController.frame(size: size, in: screen, taken: [])
        let second = MiniWindowController.frame(size: size, in: screen, taken: [first])
        #expect(MiniWindowController.frame(size: size, in: screen, taken: [second]) == first)
    }

    @Test func smallScreenFitsAndStaysInsideIt() {
        let small = NSRect(x: 0, y: 0, width: 800, height: 500)
        let frame = MiniWindowController.frame(size: size, in: small, taken: [])
        #expect(small.contains(frame))
        #expect(frame.size == NSSize(width: 800, height: 500))
        // No room to cascade: back to the middle rather than off the screen.
        #expect(MiniWindowController.frame(size: size, in: small, taken: [frame]) == frame)
    }

    @Test func onlyWebLinksWithTheSettingOnAfterOnboarding() {
        let web = URL(string: "https://example.com/a")!
        #expect(MiniWindowController.takes(web, settingOn: true, needsOnboarding: false))
        #expect(MiniWindowController.takes(URL(string: "HTTP://example.com")!, settingOn: true, needsOnboarding: false))
        // Off by default, and links before onboarding keep opening in the first window.
        #expect(!MiniWindowController.takes(web, settingOn: false, needsOnboarding: false))
        #expect(!MiniWindowController.takes(web, settingOn: true, needsOnboarding: true))
        // Files opened from Finder stay tabs.
        #expect(!MiniWindowController.takes(URL(fileURLWithPath: "/tmp/page.html"), settingOn: true, needsOnboarding: false))
    }

    /// Every way another app hands over a page ends in `takes` (#246): Apple Event `open location` (Python webbrowser, most apps), document open (`open -a`, Finder), and Handoff.
    @Test func everyLinkFromAnotherAppGoesToMnMiniWhenOn() {
        func viaAppleEvent(_ string: String) -> Bool? {
            Scripting.webAddress(string).map { MiniWindowController.takes($0, settingOn: true, needsOnboarding: false) }
        }
        func viaDocument(_ url: URL) -> Bool? {
            AppDelegate.opensAsDocument(url) ? MiniWindowController.takes(url, settingOn: true, needsOnboarding: false) : nil
        }
        // A script's local plot server or another app's OAuth page: Mini.
        #expect(viaAppleEvent("http://127.0.0.1:54123/") == true)
        #expect(viaAppleEvent("https://github.com/login/oauth/authorize?client_id=x") == true)
        #expect(viaDocument(URL(string: "https://accounts.google.com/o/oauth2/auth")!) == true)
        // A file from Finder or `open page.html`: a tab.
        #expect(viaDocument(URL(fileURLWithPath: "/tmp/report.html")) == false)
        // Mn, extension and script URLs: nothing opens.
        #expect(viaAppleEvent("mn://settings") == nil)
        #expect(viaAppleEvent("javascript:alert(1)") == nil)
        #expect(viaDocument(URL(string: "mn://history")!) == nil)
    }

    // MARK: On by default

    @Test func takesLinksFromOtherAppsUnlessTurnedOff() throws {
        let suite = "mn-mini-links-test-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        // Unset: on, as in Little Arc.
        #expect(MiniWindowController.opensExternalLinks(in: defaults))
        // Turned off in Settings: stays off.
        defaults.set(false, forKey: "OpensExternalLinksInMini")
        #expect(!MiniWindowController.opensExternalLinks(in: defaults))
        defaults.set(true, forKey: "OpensExternalLinksInMini")
        #expect(MiniWindowController.opensExternalLinks(in: defaults))
    }

    @Test func gotItKeepsMiniAndEndsTheNote() throws {
        let suite = "mn-mini-links-test-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(MiniWindowController.needsLinksNote(in: defaults))
        MiniWindowController.answerLinksNote(useTabs: false, in: defaults)
        #expect(!MiniWindowController.needsLinksNote(in: defaults))
        #expect(MiniWindowController.opensExternalLinks(in: defaults))
    }

    @Test func useTabsInsteadTurnsMiniOffAndUndoTurnsItBack() throws {
        let suite = "mn-mini-links-test-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        MiniWindowController.answerLinksNote(useTabs: true, in: defaults)
        #expect(!MiniWindowController.needsLinksNote(in: defaults))
        #expect(!MiniWindowController.opensExternalLinks(in: defaults))
        MiniWindowController.undoUseTabs(in: defaults)
        #expect(MiniWindowController.opensExternalLinks(in: defaults))
        #expect(!MiniWindowController.needsLinksNote(in: defaults))
    }

    // MARK: Its size

    @Test func opensAtTheSizeLastLeftAt() {
        #expect(MiniWindowController.size(remembered: nil) == Tokens.Metric.miniWindowSize)
        #expect(MiniWindowController.size(remembered: NSSize(width: 700.4, height: 820)) == NSSize(width: 700, height: 820))
        // Never below the minimum size.
        #expect(MiniWindowController.size(remembered: NSSize(width: 100, height: 820)) == Tokens.Metric.miniWindowSize)
        #expect(MiniWindowController.size(remembered: .zero) == Tokens.Metric.miniWindowSize)
    }

    // MARK: A page that opens an app (#246)

    @Test func closesOnceItsPageHandedOffToAnApp() {
        // A sign-in page from another app that returns to that app: closes.
        #expect(MiniWindowController.closesAfterOpeningApp(hasPage: true, fromAnotherApp: true, isMainFrame: true, linkClick: false))
        // A link that went straight to an app leaves nothing to show.
        #expect(MiniWindowController.closesAfterOpeningApp(hasPage: false, fromAnotherApp: false, isMainFrame: true, linkClick: true))
        // A clicked mailto: or Open in App link leaves the page open.
        #expect(!MiniWindowController.closesAfterOpeningApp(hasPage: true, fromAnotherApp: true, isMainFrame: true, linkClick: true))
        // A subframe opening an app doesn't close it.
        #expect(!MiniWindowController.closesAfterOpeningApp(hasPage: true, fromAnotherApp: true, isMainFrame: false, linkClick: false))
        // One opened by you stays.
        #expect(!MiniWindowController.closesAfterOpeningApp(hasPage: true, fromAnotherApp: false, isMainFrame: true, linkClick: false))
    }

    // MARK: Back, forward and reload (#213)

    @Test func backAndForwardFollowTheHistory() {
        let strip = MiniStripView()
        strip.showNavigation(canGoBack: false, canGoForward: false, isLoading: false)
        #expect(!strip.backButton.isEnabled && !strip.forwardButton.isEnabled)
        strip.showNavigation(canGoBack: true, canGoForward: false, isLoading: false)
        #expect(strip.backButton.isEnabled && !strip.forwardButton.isEnabled)
        strip.showNavigation(canGoBack: true, canGoForward: true, isLoading: false)
        #expect(strip.backButton.isEnabled && strip.forwardButton.isEnabled)
        strip.showNavigation(canGoBack: false, canGoForward: true, isLoading: false)
        #expect(!strip.backButton.isEnabled && strip.forwardButton.isEnabled)
        // Forward stays in its place, dimmed, as in a browser window: nothing shifts as you go back and forth.
        #expect(!strip.forwardButton.isHidden)
    }

    @Test func reloadIsStopWhileLoading() {
        let strip = MiniStripView()
        strip.showNavigation(canGoBack: false, canGoForward: false, isLoading: true)
        #expect(strip.reloadButton.symbol == "xmark")
        #expect(strip.reloadButton.isEnabled)
        strip.showNavigation(canGoBack: false, canGoForward: false, isLoading: false)
        #expect(strip.reloadButton.symbol == "arrow.clockwise")
    }

    @Test func nothingOverlapsAtAnyWidth() {
        let strip = MiniStripView()
        strip.trafficLightsWidth = 52
        strip.openButton.show("Open in A Space With a Long Name", keys: "⌘O")
        let minimum = Tokens.Metric.miniWindowMinSize.width
        for width in stride(from: minimum, through: 1400, by: 20) {
            strip.frame = NSRect(x: 0, y: 0, width: width, height: Tokens.Metric.miniStripHeight)
            strip.layout()
            let row = [strip.backButton, strip.forwardButton, strip.reloadButton, strip.title,
                       strip.siteButton, strip.pinButton, strip.copyButton, strip.openButton].map(\.frame).filter { $0.width > 0 }
            for (a, b) in zip(row, row.dropFirst()) { #expect(a.maxX <= b.minX + 0.5, "at \(width)") }
            #expect(strip.reloadButton.frame.minX > strip.trafficLightsWidth)
            #expect(strip.openButton.frame.maxX <= width)
        }
    }

    /// Open in alone names the space: the strip has no chip of its own for it, and VoiceOver goes through what's left
    /// in the order it's seen, left to right.
    @Test func theStripReadsLeftToRightWithoutASpaceChip() {
        let strip = MiniStripView()
        let shown = strip.subviews.filter { !$0.isHidden }.map(ObjectIdentifier.init)
        let order: [NSView] = [strip.backButton, strip.forwardButton, strip.reloadButton, strip.title,
                               strip.siteButton, strip.pinButton, strip.copyButton, strip.openButton]
        #expect(shown == order.map(ObjectIdentifier.init))
    }

    /// The site keeps the middle of the window at every width, and, narrow, Open in's shortcut gives way before the
    /// site goes below the room a pane's address keeps.
    @Test func theSiteKeepsTheMiddleAndTheShortcutGoesFirst() {
        let strip = MiniStripView()
        strip.trafficLightsWidth = 52
        strip.openButton.show("Open in Personal", keys: "⌘O")
        let tab = Tab(url: URL(string: "https://www.a-site-with-a-rather-long-name-for-its-host.example/some/page?x=1"), spaceID: UUID())
        strip.title.show(tab)
        for width in stride(from: Tokens.Metric.miniWindowMinSize.width, through: 1400, by: 10) {
            strip.frame = NSRect(x: 0, y: 0, width: width, height: Tokens.Metric.miniStripHeight)
            strip.layout()
            let site = strip.title.frame
            if site.width > 0 { #expect(abs(site.midX - width / 2) <= 0.5, "at \(width)") }
            if strip.openButton.showsKeys { #expect(site.width >= Tokens.Pane.addressMinWidth, "at \(width)") }
        }
        // At the size it opens at there's room for both; at its narrowest the shortcut has gone.
        strip.frame = NSRect(x: 0, y: 0, width: Tokens.Metric.miniWindowSize.width, height: Tokens.Metric.miniStripHeight)
        strip.layout()
        #expect(strip.openButton.showsKeys && strip.title.frame.width >= Tokens.Pane.addressMinWidth)
        strip.frame = NSRect(x: 0, y: 0, width: Tokens.Metric.miniWindowMinSize.width, height: Tokens.Metric.miniStripHeight)
        strip.layout()
        #expect(!strip.openButton.showsKeys)
    }

    /// Site Controls (#225) ends the strip's room as it ends the address in a browser window: right before Keep on
    /// Top, with the address field and the site's name kept clear of it, and Open in still as far in from the right
    /// edge as from the top, concentric with the window's corner.
    @Test func siteControlsComeBeforeKeepOnTop() {
        let strip = MiniStripView()
        strip.trafficLightsWidth = 52
        strip.openButton.show("Open in Personal", keys: "⌘O")
        for width in [Tokens.Metric.miniWindowMinSize.width, 640, 900, 1400] {
            strip.frame = NSRect(x: 0, y: 0, width: width, height: Tokens.Metric.miniStripHeight)
            strip.layout()
            #expect(strip.siteButton.frame.width > 0, "at \(width)")
            #expect(strip.siteButton.frame.maxX == strip.pinButton.frame.minX, "at \(width)")
            // Editing the address always opens a field wide enough to use; where the strip has room, clear of the buttons.
            #expect(strip.anchor.frame.width >= MiniStripView.narrowestField, "at \(width)")
            if width >= 640 { #expect(strip.anchor.frame.maxX <= strip.siteButton.frame.minX - Tokens.Space.x2, "at \(width)") }
            #expect(strip.title.frame.width == 0 || strip.title.frame.maxX <= strip.siteButton.frame.minX + 0.5, "at \(width)")
            // Concentric with the window's corner: as far in from the right as from the top.
            #expect(strip.openButton.frame.maxX == width - strip.openButton.frame.minY, "at \(width)")
        }
    }

    // MARK: Open in another space

    /// The arrow keeps the pill's round right end at every width, the words and the shortcut give way before it.
    @Test func openInsArrowKeepsItsEndAtAnyWidth() {
        let button = MiniOpenButton()
        button.show("Open in A Space With a Long Name", keys: "⌘O")
        let h = Tokens.Pane.addressHeight
        for width in [MiniOpenButton.arrowWidth, 60, 120, 200, button.fittingWidth, 420] {
            button.frame = NSRect(x: 0, y: 0, width: width, height: h)
            button.layout()
            let arrow = button.arrow.frame
            #expect(arrow.maxX == width && arrow.width == min(MiniOpenButton.arrowWidth, width), "at \(width)")
            #expect(arrow.minY == 0 && arrow.height == h, "at \(width)")
            // The words and the shortcut, their ink inside their labels' inset, end before the arrow begins.
            for label in button.subviews.compactMap({ $0 as? Label }) where !label.isHidden && label.frame.width > 0 {
                #expect(label.frame.maxX - Label.inset <= arrow.minX, "at \(width)")
            }
        }
        // Its room comes on top of the words', with or without the shortcut.
        let withKeys = button.fittingWidth
        button.showsKeys = false
        #expect(button.fittingWidth < withKeys)
        #expect(button.fittingWidth > MiniOpenButton.arrowWidth + Tokens.Space.x3)
    }

    @Test func theStripsArrowStaysInsideTheWindow() {
        let strip = MiniStripView()
        strip.trafficLightsWidth = 52
        strip.openButton.show("Open in Personal", keys: "⌘O")
        for width in stride(from: Tokens.Metric.miniWindowMinSize.width, through: 1400, by: 40) {
            strip.frame = NSRect(x: 0, y: 0, width: width, height: Tokens.Metric.miniStripHeight)
            strip.layout()
            strip.openButton.layout()
            let arrow = strip.convert(strip.openButton.arrow.frame, from: strip.openButton)
            #expect(arrow.width == MiniOpenButton.arrowWidth, "at \(width)")
            #expect(arrow.maxX == strip.openButton.frame.maxX, "at \(width)")
        }
    }

    @Test func theArrowGoesDimWithTheButton() {
        let button = MiniOpenButton()
        button.isEnabled = false
        #expect(!button.arrow.isEnabled)
        button.isEnabled = true
        #expect(button.arrow.isEnabled)
    }

    @Test func theArrowAndItsMenuAreThereForVoiceOver() {
        let button = MiniOpenButton()
        #expect(button.arrow.accessibilityLabel() == MiniOpenArrow.name)
        #expect(button.arrow.toolTip == MiniOpenArrow.name)
        #expect(button.arrow.accessibilityRole() == .menuButton)
        #expect(!(button.arrow.accessibilityHelp() ?? "").isEmpty)
        // The words offer the same menu as a held press, for Show Menu, once there's one to show.
        #expect(!button.offersMenu)
        button.onHold = { nil }
        #expect(button.offersMenu)
    }

    private func items(_ entries: [MenuPanel.Entry]) -> [MenuPanel.Item] {
        entries.compactMap { entry -> MenuPanel.Item? in
            guard case .item(let item) = entry else { return nil }
            return item
        }
    }

    @Test func theMenuListsEverySpaceInOrderWithTheNamedOneChecked() {
        var personal = SpaceInfo(name: "Personal", color: .sky)
        personal.icon = "house"
        let work = SpaceInfo(name: "Work", color: .sage), play = SpaceInfo(name: "Play", color: .rose)
        var chosen: [UUID] = []
        let entries = MiniWindowController.spaceEntries([(nil, [personal, work, play])], checked: work.id) { chosen.append($0) }
        // One profile: no headings, only the spaces.
        #expect(entries.count == 3)
        let list = items(entries)
        #expect(list.map(\.title) == ["Personal", "Work", "Play"])
        #expect(list.map(\.isChecked) == [false, true, false])
        // Each with its icon as the sidebar has it: a symbol by name, none for a space without one.
        #expect(list[0].symbol == "house" && list[0].image == nil)
        #expect(list[1].symbol == nil && list[1].image == nil)
        // Choosing one opens the page in that space, the named one included.
        list[2].action()
        list[1].action()
        #expect(chosen == [play.id, work.id])
    }

    private func shape(_ entries: [MenuPanel.Entry]) -> [String] {
        entries.map { entry -> String in
            switch entry {
            case .header(let name): "# \(name)"
            case .item(let item): item.isChecked ? "\(item.title) ✓" : item.title
            case .separator: "—"
            }
        }
    }

    private func shape(_ spaces: [SpaceInfo], in directory: ProfileDirectory, checked: UUID) -> [String] {
        shape(MiniWindowController.spaceEntries(MiniWindowController.spaceGroups(spaces, in: directory), checked: checked) { _ in })
    }

    @Test func withManyProfilesEachHeadsItsSpaces() {
        let personal = SpaceInfo(name: "Personal", color: .sky), home = SpaceInfo(name: "Home", color: .sand)
        let work = SpaceInfo(name: "Work", color: .sage)
        var directory = ProfileDirectory()
        #expect(shape([personal, home, work], in: directory, checked: personal.id) == ["Personal ✓", "Home", "Work"])
        directory.update(Profile.defaultID, name: "Me", color: nil)
        let company = directory.add(name: "Company", color: .sage)
        directory.assign(space: work.id, to: company.id)
        #expect(shape([personal, home, work], in: directory, checked: personal.id) == ["# Me", "Personal ✓", "Home", "# Company", "Work"])
    }

    /// The user's own setup: each space on a profile of its own, named after it. Their names aren't said twice, and
    /// the spaces keep the sidebar's order, not the profiles'.
    @Test func aSpaceOnItsOwnProfileIsntNamedTwice() {
        let personal = SpaceInfo(name: "PERSONAL", color: .sky), seti = SpaceInfo(name: "SETI", color: .sage)
        let swift = SpaceInfo(name: "SWIFT", color: .rose), timaci = SpaceInfo(name: "Timaci", color: .sand)
        var directory = ProfileDirectory()
        directory.update(Profile.defaultID, name: "Me", color: nil)
        // Made in another order than the sidebar's.
        for space in [timaci, personal, seti] { directory.addOwn(for: space.id, named: space.name, taken: directory.all.map(\.displayName)) }
        #expect(shape([personal, seti, timaci, swift], in: directory, checked: seti.id) == ["PERSONAL", "SETI ✓", "Timaci", "# Me", "SWIFT"])
        // After a named group, a line, so the spaces after it don't read as that profile's.
        #expect(shape([swift, personal, seti, timaci], in: directory, checked: seti.id) == ["# Me", "SWIFT", "—", "PERSONAL", "SETI ✓", "Timaci"])
        // Spaces apart in the sidebar stay apart, each run under its profile's name.
        let home = SpaceInfo(name: "Home", color: .sky)
        #expect(shape([home, personal, swift], in: directory, checked: home.id) == ["# Me", "Home ✓", "—", "PERSONAL", "# Me", "SWIFT"])
    }

    /// The button and ⌘O go to the space the button names, or where a site's route sends the page (#286); a space
    /// picked from the arrow is where it goes, past any route, the named one too.
    @Test func aPickedSpaceGoesPastTheRoute() {
        let named = UUID(), routed = UUID(), picked = UUID()
        #expect(MiniWindowController.destination(picked: nil, named: named, routed: nil) == named)
        #expect(MiniWindowController.destination(picked: nil, named: named, routed: routed) == routed)
        #expect(MiniWindowController.destination(picked: picked, named: named, routed: routed) == picked)
        #expect(MiniWindowController.destination(picked: named, named: named, routed: routed) == named)
    }
}
