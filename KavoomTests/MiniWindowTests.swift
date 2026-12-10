import AppKit
import Foundation
import Testing
@testable import Kavoom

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
    @Test func everyLinkFromAnotherAppGoesToKavoomMiniWhenOn() {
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
        // Kavoom, extension and script URLs: nothing opens.
        #expect(viaAppleEvent("kavoom://settings") == nil)
        #expect(viaAppleEvent("javascript:alert(1)") == nil)
        #expect(viaDocument(URL(string: "kavoom://history")!) == nil)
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

    /// A strip showing a page with a long address, laid out at `width`, its address too.
    private func strip(showing url: String = "https://www.a-site-with-a-rather-long-name-for-its-host.example/some/page?x=1",
                       open: String = "Open in Personal") -> MiniStripView {
        let strip = MiniStripView()
        strip.trafficLightsWidth = 52
        strip.openButton.show(open, keys: "⌘O")
        strip.show(Tab(url: URL(string: url), spaceID: UUID()))
        return strip
    }

    private func lay(_ strip: MiniStripView, width: CGFloat) {
        strip.frame = NSRect(x: 0, y: 0, width: width, height: Tokens.Metric.miniStripHeight)
        strip.layout()
        strip.address.layout()
    }

    @Test func nothingOverlapsAtAnyWidth() {
        let strip = strip(open: "Open in A Space With a Long Name")
        let minimum = Tokens.Metric.miniWindowMinSize.width
        for width in stride(from: minimum, through: 1400, by: 20) {
            lay(strip, width: width)
            // The link and Site Controls lie inside the address's field; everything else stands apart.
            let inField = !strip.address.isHidden && strip.address.frame.width > 0
            let row = ([strip.backButton, strip.forwardButton, strip.reloadButton, strip.address] + (inField ? [] : [strip.siteButton])
                       + [strip.pinButton, strip.openButton]).filter { !$0.isHidden }.map(\.frame).filter { $0.width > 0 }
            for (a, b) in zip(row, row.dropFirst()) { #expect(a.maxX <= b.minX + 0.5, "at \(width)") }
            if inField {
                #expect(strip.address.frame.contains(strip.address.leadingMark.frame), "at \(width)")
                #expect(strip.address.frame.contains(strip.siteButton.frame), "at \(width)")
            }
            #expect(strip.reloadButton.frame.minX > strip.trafficLightsWidth)
            #expect(strip.openButton.frame.maxX <= width)
        }
    }

    /// Open in alone names the space: the strip has no chip of its own for it, and VoiceOver goes through what's left
    /// in the order it's seen, left to right. The guard under the address is no element, and there's no Copy Link
    /// button beside a second link: the one before the address says what it is, and ⇧⌘C copies it.
    @Test func theStripReadsLeftToRightWithoutASpaceChip() {
        let strip = strip()
        for width in [Tokens.Metric.miniWindowMinSize.width, Tokens.Metric.miniWindowSize.width] {
            lay(strip, width: width)
            // Seen left to right: the link inside the field's start, the site in its middle, Site Controls inside its end.
            let shown = strip.subviews.filter { !$0.isHidden && $0 !== strip.addressGuard && $0 !== strip.anchor }
                .sorted { $0.frame.midX < $1.frame.midX }.map(ObjectIdentifier.init)
            let order: [NSView] = [strip.backButton, strip.forwardButton, strip.reloadButton, strip.address.leadingMark, strip.address,
                                   strip.siteButton, strip.pinButton, strip.openButton]
            #expect(shown == order.filter { !$0.isHidden }.map(ObjectIdentifier.init), "at \(width)")
        }
        // One link: the address's, which copies it.
        #expect(strip.subviews.filter { ($0 as? IconButton)?.symbol == "link" }.map(ObjectIdentifier.init) == [ObjectIdentifier(strip.address.leadingMark)])
    }

    /// The address is the one above a browser window's page: the same plain view, named as that bar names it (the
    /// site alone, never the path), in the same type and padding, with the link before it outside its field.
    @Test func theAddressIsTheBarAboveThePagesOwn() {
        let url = URL(string: "https://github.com/MehdiSekoba/Metaball")
        let strip = strip(showing: url!.absoluteString)
        #expect(strip.address.isCapsule && !strip.address.hasSiteControls)
        #expect(strip.address.text == TopBarView.addressText(for: url) && strip.address.text == "github.com")
        #expect(!strip.address.notSecure)
        let bar = TopBarView()
        bar.pill.text = strip.address.text
        #expect(bar.pill.fittingWidth == strip.address.fittingWidth)
        // A plain http page says so before its site, as the bar does.
        strip.show(Tab(url: URL(string: "http://example.com/a"), spaceID: UUID()))
        #expect(strip.address.notSecure && strip.address.text == "example.com")
    }

    /// The strip is the bar above a browser window's page at its size: its buttons and the address's height, the
    /// link and the address in the window's middle between reload and Site Controls, the link outside the address's
    /// field. Narrow, Open in's shortcut gives way first, then the address steps aside.
    @Test func theAddressSitsInTheMiddleAndTheShortcutGoesFirst() {
        let strip = strip()
        #expect(Tokens.Metric.miniStripHeight == TopBarView.height)
        #expect(strip.backButton.frame.size == NSSize(width: Tokens.Sidebar.button, height: Tokens.Sidebar.button))
        for width in stride(from: Tokens.Metric.miniWindowMinSize.width, through: 1400, by: 10) {
            lay(strip, width: width)
            let address = strip.address.frame, mark = strip.address.leadingMark.frame
            guard !strip.address.isHidden else { continue }
            #expect(address.height == MiniStripView.openHeight && address.midY == strip.bounds.midY, "at \(width)")
            // A field, as the bar above a browser window's page has it: the link inside its start, Site Controls inside
            // its end, between reload and Keep on Top.
            #expect(address.contains(mark) && mark.minX - address.minX < Tokens.Space.x2, "at \(width)")
            #expect(address.contains(strip.siteButton.frame) && address.maxX - strip.siteButton.frame.maxX < Tokens.Space.x2, "at \(width)")
            #expect(address.minX >= strip.reloadButton.frame.maxX && address.maxX <= strip.pinButton.frame.minX, "at \(width)")
        }
        // At the size it opens at there's room for all of it, the link and a site centered on the window.
        let short = self.strip(showing: "https://github.com/MehdiSekoba/Metaball")
        lay(short, width: Tokens.Metric.miniWindowSize.width)
        // Over the window's middle at its widest; short of that, it fills the room between reload and Keep on Top.
        #expect(short.openButton.showsKeys)
        #expect(abs(short.address.frame.midX - short.bounds.midX) <= 1 || short.address.frame.width < TopBarView.capsuleMaxWidth)
        lay(short, width: 1400)
        #expect(short.address.frame.width == TopBarView.capsuleMaxWidth && abs(short.address.frame.midX - short.bounds.midX) <= 1)
        lay(strip, width: Tokens.Metric.miniWindowMinSize.width)
        #expect(!strip.openButton.showsKeys)
    }

    /// Site Controls (#225) is there at every width, right before Keep on Top, as it ends the bar above a browser
    /// window's page. Editing the address opens over its room in place, and Open in stays as far in from the right edge
    /// as from the top, concentric with the window's corner.
    @Test func siteControlsAreThereAtAnyWidth() {
        let strip = strip()
        for width in stride(from: Tokens.Metric.miniWindowMinSize.width, through: 1400, by: 20) {
            lay(strip, width: width)
            #expect(!strip.siteButton.isHidden && strip.siteControlsButton === strip.siteButton, "at \(width)")
            // Inside the address's field's end, or with no room for the field, right before Keep on Top.
            if strip.address.isHidden || strip.address.frame.width == 0 {
                #expect(strip.siteButton.frame.maxX == strip.pinButton.frame.minX, "at \(width)")
            } else {
                #expect(strip.address.frame.contains(strip.siteButton.frame), "at \(width)")
            }
            // Editing the address always opens a field wide enough to use, over the address.
            #expect(strip.anchor.frame.width >= MiniStripView.narrowestField, "at \(width)")
            if !strip.address.isHidden { #expect(strip.anchor.frame.contains(strip.address.frame), "at \(width)") }
            // Concentric with the window's corner: as far in from the right as from the top.
            #expect(strip.openButton.frame.maxX == width - strip.openButton.frame.minY, "at \(width)")
        }
    }

    /// With the command bar open over it, the address is out of sight, and back once the bar has gone.
    @Test func theAddressHidesUnderTheCommandBar() {
        let strip = strip()
        lay(strip, width: Tokens.Metric.miniWindowSize.width)
        #expect(!strip.address.isHidden)
        strip.isAddressCovered = true
        lay(strip, width: Tokens.Metric.miniWindowSize.width)
        #expect(strip.address.isHidden)
        // The bar still opens over the address.
        #expect(strip.anchor.frame.contains(strip.address.frame))
        strip.isAddressCovered = false
        lay(strip, width: Tokens.Metric.miniWindowSize.width)
        #expect(!strip.address.isHidden)
    }

    /// The strip is the window's only title bar and the address takes most of it. A guard lies under the address,
    /// wherever it is and only while it shows, so the window server doesn't move the window off a press on it in the
    /// title bar's band and leave its release to count as a click; the press still goes to the address. A press on it
    /// that moves off is the window's drag, not a click; out of a window there's no window to move, and it stays one.
    @Test func aDragFromTheAddressMovesTheWindow() {
        let strip = strip()
        let under = strip.subviews.firstIndex(of: strip.addressGuard), over = strip.subviews.firstIndex(of: strip.address)
        #expect(under != nil && over != nil && under! < over!)
        for width in stride(from: Tokens.Metric.miniWindowMinSize.width, through: 1400, by: 20) {
            lay(strip, width: width)
            #expect(strip.addressGuard.frame == strip.address.frame, "at \(width)")
            #expect(strip.addressGuard.isHidden == strip.address.isHidden, "at \(width)")
        }
        lay(strip, width: Tokens.Metric.miniWindowSize.width)
        let middle = NSPoint(x: strip.address.frame.midX, y: strip.address.frame.midY)
        #expect(strip.hitTest(middle) === strip.address)
        strip.isAddressCovered = true
        lay(strip, width: Tokens.Metric.miniWindowSize.width)
        #expect(strip.addressGuard.isHidden)
        let press = NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                       context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
        // From its Site Controls too, which lies over the guard with it.
        for view in [strip.address, strip.address.siteControls] as [InteractiveView] {
            #expect(press.flatMap { view.onDragStart?($0) } == false)
        }
    }

    /// Up where a title bar would be, the window server starts moving the window on a press before the app sees it.
    /// Over the address it leaves the press to the address, which moves the window itself on a drag; the strip beside
    /// it still moves the window as before, and so does the address's place while it's out of sight.
    @Test func theWindowServerLeavesThePressOnTheAddressToIt() {
        let height: CGFloat = 500
        let window = BrowserWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: height))
        // Out of sight: unseen, and off every screen once it's in.
        window.alphaValue = 0
        let content = MiniMovesWindowView(frame: NSRect(x: 0, y: 0, width: 900, height: height))
        window.contentView = content
        let strip = strip()
        strip.frame = NSRect(x: 0, y: height - Tokens.Metric.miniStripHeight, width: 900, height: Tokens.Metric.miniStripHeight)
        content.addSubview(strip)
        strip.layoutSubtreeIfNeeded()
        window.orderFrontRegardless()
        window.setFrameOrigin(NSPoint(x: -6000, y: 200))
        defer { window.orderOut(nil); window.close() }
        func moves(_ x: CGFloat) -> Bool? {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            return DebugBridge.windowServerMoves(window, at: NSPoint(x: x, y: height - Tokens.Metric.miniStripHeight / 2))
        }
        // AppKit's own region, unpublished: where it can't be read, nothing to check.
        guard moves(strip.reloadButton.frame.maxX + TopBarView.fieldInset / 2) != nil else { return }
        let address = strip.address.frame
        #expect(!strip.address.isHidden && address.width > 0)
        #expect(moves(strip.reloadButton.frame.maxX + TopBarView.fieldInset / 2) == true)
        for x in [address.minX + 2, address.midX, address.maxX - 2] { #expect(moves(x) == false, "x \(x)") }
        strip.isAddressCovered = true
        strip.layoutSubtreeIfNeeded()
        #expect(moves(address.midX) == true)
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
            case .view: "[view]"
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

/// A window's background, as Kavoom Mini's is: a press on it moves the window.
private final class MiniMovesWindowView: NSView {
    override var mouseDownCanMoveWindow: Bool { true }
}
