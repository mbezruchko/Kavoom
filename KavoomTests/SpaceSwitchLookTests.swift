import AppKit
import Testing
@testable import Kavoom

/// Switching spaces: the window takes the new space's color as the switch happens, before its page comes in, and
/// mid-swipe the color follows the fingers from one space's to the next.
@MainActor
struct SpaceSwitchLookTests {
    private func rgba(_ color: NSColor, in appearance: NSAppearance) -> [CGFloat] {
        var c = color
        appearance.performAsCurrentDrawingAppearance { c = color.usingColorSpace(.sRGB) ?? color }
        return [c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent]
    }

    private func rgba(_ color: CGColor?) -> [CGFloat] {
        let c = color.flatMap { NSColor(cgColor: $0)?.usingColorSpace(.sRGB) } ?? .clear
        return [c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent]
    }

    private func close(_ a: [CGFloat], _ b: [CGFloat]) -> Bool { zip(a, b).allSatisfy { abs($0 - $1) < 0.01 } }

    /// A page's picture stands in for it (in a swipe, as a switch lands) only if it was taken at the shape the page has
    /// there: one from before the chat opened or closed beside it, or the sidebar or window changed, would show it
    /// stretched and then jumping to the page as it's really drawn. Its size alone doesn't matter: it's taken smaller.
    @Test func aPicturesShapeHasToBeThePagesThere() {
        let wide = NSImage(size: NSSize(width: 1280, height: 909))
        #expect(PageCardView.picture(wide, fits: NSSize(width: 1452, height: 1032)))
        #expect(!PageCardView.picture(wide, fits: NSSize(width: 1064, height: 1032)))
        #expect(!PageCardView.picture(NSImage(size: .zero), fits: NSSize(width: 1064, height: 1032)))
    }

    @Test func mixGoesPartWayInLightAndDark() {
        let red = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        let blue = NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 0.5)
        let mixed = SpaceInfo.mix(red, blue, by: 0.25)
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            #expect(close(rgba(mixed, in: NSAppearance(named: name)!), [0.75, 0, 0.25, 0.875]))
        }
        #expect(SpaceInfo.mix(red, blue, by: 0) === red)
        #expect(SpaceInfo.mix(red, blue, by: 1.5) === blue)
    }

    @Test func theWindowsOwnGlassDullsTheSpacesColor() {
        var space = SpaceInfo(name: "Glass", color: .sky)
        space.translucency = 0.45
        var dulled = space
        dulled.dulled = 0.45
        func spread(_ c: [CGFloat]) -> CGFloat { c.prefix(3).max()! - c.prefix(3).min()! }
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            let appearance = NSAppearance(named: name)!
            let plain = rgba(space.frameColor, in: appearance), dull = rgba(dulled.frameColor, in: appearance)
            #expect(spread(dull) < spread(plain))
            #expect(abs(dull[3] - plain[3]) < 0.001)
        }
        // A space that chose how see-through it is keeps its own glass.
        #expect(space.asShown.dulled == nil)
    }

    @Test func aSolidWindowDullsTheSpacesColorToo() {
        var space = SpaceInfo(name: "Solid", color: .sky)
        space.translucency = 0
        var dulled = space
        dulled.dulled = 0.45
        func spread(_ c: [CGFloat]) -> CGFloat { c.prefix(3).max()! - c.prefix(3).min()! }
        let appearance = NSAppearance(named: .aqua)!
        let plain = rgba(space.frameColor, in: appearance), dull = rgba(dulled.frameColor, in: appearance)
        #expect(!dulled.isSeeThrough)
        #expect(spread(dull) < spread(plain))
        #expect(dull[3] == 1)
    }

    @Test func aSwitchSaysTheSpaceBeforeThePage() {
        let first = Library.shared.spaces[0].id
        let added = Library.shared.addSpace(name: "Look test")
        defer { Library.shared.removeSpace(added.id) }
        let manager = TabManager(spaceID: first)
        let tab = manager.newTab(url: nil, spaceID: added.id, select: false)
        defer { tab.close(); manager.invalidate() }
        // The window paints the space's look on `.space` and shows the page on `.selection`.
        var seen: [(TabManager.Change, UUID)] = []
        let token = manager.changed.observe { seen.append(($0, manager.currentSpaceID)) }
        manager.switchToSpace(added.id)
        _ = token
        let space = seen.firstIndex { $0.0 == .space }
        let page = seen.firstIndex { $0.0 == .selection }
        #expect(space != nil)
        #expect(page != nil)
        if let space, let page { #expect(space < page) }
        // The look painted is the new space's.
        #expect(space.map { seen[$0].1 } == added.id)
    }

    @Test func theFrameBlendsTowardTheSpaceComingIn() {
        var a = SpaceInfo(name: "A", color: .sky), b = SpaceInfo(name: "B", color: .sage, grain: 1)
        a.translucency = 0
        b.translucency = 0
        let frame = SpaceFrameView()
        frame.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        frame.paint(a, isPrivate: false, animated: false)
        let appearance = frame.effectiveAppearance
        #expect(close(rgba(frame.layer?.backgroundColor), rgba(a.frameColor, in: appearance)))
        for share in [0.25, 0.5, 0.9] as [CGFloat] {
            let (color, _) = frame.paint(a, toward: b, share: share)
            let expected = rgba(SpaceInfo.mix(a.frameColor, b.frameColor, by: share), in: appearance)
            #expect(close(rgba(frame.layer?.backgroundColor), expected), "at \(share)")
            #expect(close(rgba(color, in: appearance), expected))
        }
        // None of the way is the space's own.
        frame.paint(a, toward: b, share: 0)
        #expect(close(rgba(frame.layer?.backgroundColor), rgba(a.frameColor, in: appearance)))
    }

    private func scroll(_ dx: Double, phase: Int64) -> NSEvent? {
        guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: Int32(dx), wheel3: 0) else { return nil }
        cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        cg.setDoubleValueField(.scrollWheelEventPointDeltaAxis2, value: dx)
        cg.timestamp = CGEventTimestamp(DispatchTime.now().uptimeNanoseconds)
        return NSEvent(cgEvent: cg)
    }

    @Test func aSwipeBlendsWithTheFingersAndCallingItOffGoesBack() throws {
        guard !Tokens.Motion.reduceMotion else { return }
        let added = Library.shared.addSpace(name: "Swipe test")
        defer { Library.shared.removeSpace(added.id) }
        let spaces = Library.shared.spaces
        let here = try #require(spaces.firstIndex { $0.id == added.id }).advanced(by: -1)
        let sidebar = SidebarView(frame: NSRect(x: 0, y: 0, width: 260, height: 700))
        sidebar.currentSpaceID = spaces[here].id
        sidebar.onSwipeSpace = { _ in false }
        var looks: [(UUID?, CGFloat)] = []
        sidebar.onSwipeLook = { looks.append(($0, $1)) }
        for (dx, phase) in [(0.0, Int64(1)), (-20, 2), (-40, 2)] {
            _ = sidebar.handleSwipe(try #require(scroll(dx, phase: phase)))
        }
        // Fingers moving left pull in the next space, the color as far along as the list.
        let pulled = try #require(looks.last)
        #expect(pulled.0 == added.id)
        #expect(abs(pulled.1 - 60 / sidebar.bounds.width) < 0.01)
        #expect(looks.map(\.1) == looks.map(\.1).sorted())
        _ = sidebar.handleSwipe(try #require(scroll(0, phase: 8)))
        let back = try #require(looks.last)
        #expect(back.0 == nil)
        #expect(back.1 == 0)
    }

    @Test func theDebugFlickSpeedsUpLiftsAndCoasts() {
        let steps = DebugBridge.flick(width: 260, seconds: 0.4)
        #expect(steps.first?.phase == 1)
        #expect(abs((steps.last?.time ?? 0) - 0.4) < 0.03)
        let fingers = steps.filter { $0.phase == 2 }
        // Ease-in: each step at least as far as the one before.
        #expect(zip(fingers, fingers.dropFirst()).allSatisfy { $1.dx >= $0.dx })
        #expect(abs(fingers.map(\.dx).reduce(0, +) - 260 * 0.42) < 0.5)
        #expect(steps.contains { $0.phase == 4 })
        let coast = steps.filter { $0.momentum != 0 }
        #expect(coast.first?.momentum == 1 && coast.last?.momentum == 3)
        #expect(zip(coast, coast.dropFirst()).allSatisfy { $1.dx <= $0.dx })
    }

    @Test func thePageLeavingOnlyFadesBothWays() {
        typealias Peek = PageCardView.SpacePeek
        for t in [0, 0.1, 0.25, 0.5, 0.8, 1] as [CGFloat] {
            // Never larger or smaller: drawn larger it read as the page swelling; smaller, its top sank below the bar.
            #expect(Peek.look(at: t, onward: false).leaving.scale == 1, "at \(t)")
            #expect(Peek.look(at: t, onward: true).leaving.scale == 1, "at \(t)")
            #expect(Peek.look(at: t, onward: true).coming.scale == 1, "at \(t)")
        }
        // It still goes, the same way both ways.
        #expect(Peek.look(at: 0.25, onward: false).leaving.opacity == Peek.look(at: 0.25, onward: true).leaving.opacity)
    }

    /// A turn of the main run loop, after whatever was queued on it before.
    private func nextTurn() async {
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
    }

    /// Work kept out of a switch's motion (the mini player taking the video of the page you leave) waits until no switch
    /// is coming or on screen, and even with none, runs on a later turn rather than in the middle of the change.
    @Test func workAfterASwitchWaitsForItToLand() async {
        let card = PageCardView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        var ran = 0
        card.afterSwitch { ran += 1 }
        #expect(ran == 0)
        await nextTurn()
        #expect(ran == 1)

        card.spaceSwitch = PageCardView.SpaceSwitch(direction: 1, curve: Tokens.Motion.spaceSwitch)
        #expect(card.isSwitchingSpaces)
        card.afterSwitch { ran += 1 }
        await nextTurn()
        #expect(ran == 1)
        // The switch kept its page (nothing slid): it's over.
        card.spaceSwitch = nil
        await nextTurn()
        #expect(ran == 2)
        #expect(!card.isSwitchingSpaces)
    }

    /// The mini player's steps each name the tab they're for, so one still waiting for its switch to land can be told
    /// apart.
    @Test func miniPlayerStepsNameTheirTab() {
        let id = UUID()
        #expect([MiniPlayerModel.Step.show(id), .pause(id), .end(id), .hide(id)].allSatisfy { $0.tab == id })
    }

    /// A page's picture stands in for it only when taken at the shape the page has here now: one taken while the card
    /// was another width (the sidebar came or went since) is drawn otherwise than the page, and the two ghost.
    @Test func onlyAPictureOfThePagesShapeStandsInForIt() {
        let card = PageCardView(frame: NSRect(x: 0, y: 0, width: 1272, height: 1358))
        card.layoutSubtreeIfNeeded()
        #expect(card.pictureFits(NSImage(size: NSSize(width: 1272, height: 1358))))
        // Taken at most 1280 wide, smaller in proportion.
        #expect(card.pictureFits(NSImage(size: NSSize(width: 636, height: 679))))
        // Taken while the pane was narrower.
        #expect(!card.pictureFits(NSImage(size: NSSize(width: 1138, height: 1358))))
        #expect(!card.pictureFits(NSImage(size: .zero)))
    }

    /// The page leaving only softens the cut: it's gone well inside the switch, whatever the two pages' colors, so a dark
    /// page never hangs over a light one as a shade.
    @Test func thePageLeavingFadesQuickly() {
        #expect(Tokens.Motion.spaceFade < Tokens.Motion.large)
        #expect(PageCardView.leavingFade(whole: Tokens.Motion.large) == Tokens.Motion.spaceFade)
        #expect(PageCardView.leavingFade(whole: 0.1) == 0.1)
    }

    // MARK: The empty page in a switch

    /// A card with the space's empty page under it, shown, in `ground`.
    private func emptyCard(_ ground: NSColor) -> (card: PageCardView, empty: EmptyPageBackdrop) {
        let card = PageCardView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700))
        let empty = EmptyPageBackdrop()
        card.setBackdrop(empty)
        empty.show(ground: ground, picture: nil, animated: false)
        card.layoutSubtreeIfNeeded()
        return (card, empty)
    }

    /// What lies over the empty page on the card's face, bottom to top.
    private func above(_ empty: EmptyPageBackdrop) -> [NSView] {
        Array(empty.superview?.subviews.drop { $0 !== empty }.dropFirst() ?? [])
    }

    /// A still of the empty page: a view with the wordmark's picture on it.
    private func isStill(_ view: NSView) -> Bool {
        view.subviews.contains { $0 is NSImageView && $0.frame.size == EmptySpaceMark.size }
    }

    /// The wordmark is part of the empty page, in the middle of what's below the bar, so the two come and go as one
    /// page: on the window over the card, it faded on its own over the page a switch brought.
    @Test func theWordmarkIsOnTheEmptyPage() {
        let (card, empty) = emptyCard(.systemPink)
        empty.top = 40
        empty.layoutSubtreeIfNeeded()
        #expect(empty.mark.superview === empty)
        #expect(empty.mark.frame == EmptySpaceMark.frame(in: NSRect(x: 0, y: 40, width: 1000, height: 660), flipped: true))
        _ = card
    }

    /// Leaving the empty page for a page, the empty page goes off it as a page you leave does: a still of it as it was
    /// as the switch began (its color, its wordmark), fading over the page, while the live one is free to change.
    @Test func theEmptyPageGoesOffThePageASwitchBrings() throws {
        let (card, empty) = emptyCard(.systemPink)
        card.spaceSwitch = PageCardView.SpaceSwitch(direction: 1, curve: Tokens.Motion.spaceSwitch)
        card.emptyPageLeaves()
        // The next space's look reaches the empty page, which the window then hides under the page.
        empty.show(ground: .systemTeal, picture: nil, animated: false)
        empty.alphaValue = 0
        let tab = Tab(url: nil, spaceID: UUID())
        defer { tab.close() }
        card.show(tab.ensureWebView())
        let going = try #require(above(empty).first { $0.subviews.contains(where: isStill) })
        #expect(rgba(going.layer?.backgroundColor) == rgba(NSColor.systemPink.cgColor))
        #expect(going.layer?.animation(forKey: "space.opacity") != nil)
        card.landSwitch()
        #expect(!above(empty).contains { $0.subviews.contains(where: isStill) })
    }

    /// Leaving a page for the empty page, the page goes off it as it would off another page, rather than at once:
    /// the empty page is there whole under it from the start.
    @Test func aPageGoesOffTheEmptyPageASwitchBrings() throws {
        let (card, empty) = emptyCard(.systemPink)
        let tab = Tab(url: nil, spaceID: UUID())
        defer { tab.close() }
        card.show(tab.ensureWebView())
        let holder = try #require(tab.pageHolder)
        card.spaceSwitch = PageCardView.SpaceSwitch(direction: -1, curve: Tokens.Motion.spaceSwitch)
        card.show(nil)
        let going = try #require(holder.superview)
        #expect(above(empty).contains { $0 === going })
        #expect(going.layer?.animation(forKey: "space.opacity") != nil)
        card.landSwitch()
        #expect(holder.superview == nil)
    }

    /// Mid-swipe from the empty page, it goes off the other space's page as far as the fingers have come, as a page
    /// would; called off, it's itself again, nothing left over it.
    @Test func aSwipeTakesTheEmptyPageOffAsAPage() throws {
        let (card, empty) = emptyCard(.systemPink)
        card.peekSpace(direction: 1, share: 0.25, picture: nil, ground: .systemTeal)
        let still = try #require(above(empty).first(where: isStill))
        #expect(still.layer?.opacity == PageCardView.SpacePeek.look(at: 0.25, onward: true).leaving.opacity)
        // Over the other space's picture.
        let peek = try #require(above(empty).firstIndex { $0 is PageCardView.PeekPicture })
        #expect(above(empty).firstIndex(of: still).map { $0 > peek } == true)
        card.endPeek(animated: false)
        #expect(!above(empty).contains(where: isStill))
    }

    /// The band under the bar comes in the bar's color with that page (a dark header over a white page), which the bar's ink
    /// is for, not the page's own.
    @Test func aSwipeFromTheEmptyPageBringsThePagesBarColor() throws {
        let (card, _) = emptyCard(.white)
        card.peekSpace(direction: 1, share: 0.6, picture: nil, ground: .white, barColor: .black)
        let peek = try #require(card.firstSubview(of: PageCardView.PeekPicture.self))
        #expect(close(rgba(peek.bar), [0, 0, 0, 1]))
        #expect(close(rgba(peek.layer?.backgroundColor), [1, 1, 1, 1]))
        #expect(card.peekInk.map(PageBar.isDark) == true)
        card.endPeek(animated: false)
        #expect(card.peekInk == nil)
    }

    /// Mid-swipe toward a space with no page, its empty page comes with its wordmark on it, as it will be.
    @Test func aSwipeTowardAnEmptySpaceShowsItsWordmark() throws {
        let card = PageCardView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700))
        card.peekSpace(direction: 1, share: 0.25, picture: nil, ground: .systemTeal, comesEmpty: true)
        let peek = try #require(card.firstSubview(of: PageCardView.PeekPicture.self))
        #expect(peek.mark != nil)
        card.endPeek(animated: false)
    }

    // MARK: The page itself, a moment after the switch

    /// A card in a window with a page in it, swiped on to `next`'s space with that page's picture: as the switch leaves it.
    private func swiped(from first: Tab, to next: Tab, picture: NSImage? = nil) -> (window: NSWindow, card: PageCardView) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let card = PageCardView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700))
        window.contentView?.addSubview(card)
        card.show(first.ensureWebView())
        card.layoutSubtreeIfNeeded()
        swipe(card, to: next, picture: picture)
        return (window, card)
    }

    private static let drawn = NSImage(size: NSSize(width: 1000, height: 700), flipped: false) { NSColor.red.setFill(); $0.fill(); return true }

    private func swipe(_ card: PageCardView, to next: Tab, picture: NSImage? = nil) {
        card.landSwitch()
        card.peekSpace(direction: 1, share: 0.6, picture: picture ?? Self.drawn, ground: .white)
        card.spaceSwitch = PageCardView.SpaceSwitch(direction: 1, curve: Tokens.Motion.spaceSwitch)
        card.show(next.ensureWebView())
    }

    /// The page a switch brings comes in once the switch has landed, and what needs it there (the keyboard) waits for that.
    @Test func thePageComesInAfterTheLandingAndThenTakesTheKeyboard() async throws {
        let first = Tab(url: nil, spaceID: UUID()), next = Tab(url: nil, spaceID: UUID())
        defer { first.close(); next.close() }
        let (window, card) = swiped(from: first, to: next)
        defer { window.close() }
        let page = try #require(next.webView)
        #expect(!page.isDescendant(of: card))
        #expect(card.firstSubview(of: PageCardView.PeekPicture.self) != nil)
        var took: Bool?
        card.whenPageIsIn { took = window.makeFirstResponder(page) }
        await nextTurn()
        await nextTurn()
        #expect(took == nil && !page.isDescendant(of: card))
        card.landSwitch()
        for _ in 0..<4 { await nextTurn() }
        #expect(page.isDescendant(of: card))
        #expect(took == true)
        // In already: at once.
        var ran = false
        card.whenPageIsIn { ran = true }
        #expect(ran)
    }

    /// Into a split, the panes left go off its cards as one, their color with them: the band under the bar is the next
    /// page's at once. On one card it goes from one page's color to the next with the pages.
    @Test func aSplitsBandDoesNotFadeUnderThePanesLeft() {
        guard !Tokens.Motion.reduceMotion else { return }
        for panesLeave in [true, false] {
            let first = Tab(url: nil, spaceID: UUID()), next = Tab(url: nil, spaceID: UUID())
            defer { first.close(); next.close() }
            first.ensureWebView().underPageBackgroundColor = .white
            next.ensureWebView().underPageBackgroundColor = .black
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 700), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            let card = PageCardView(frame: window.contentView?.bounds ?? .zero)
            card.band = 40
            window.contentView?.addSubview(card)
            card.show(first.ensureWebView())
            card.layoutSubtreeIfNeeded()
            if panesLeave { card.heldBySwitch = true } else {
                card.spaceSwitch = PageCardView.SpaceSwitch(direction: 1, curve: Tokens.Motion.spaceSwitch)
            }
            card.show(next.ensureWebView())
            #expect(card.debugBandFades == !panesLeave)
        }
    }

    /// With no picture of it to stand in its place, it doesn't wait for the landing.
    @Test func aPageWithNoPictureComesInAtOnce() async throws {
        let first = Tab(url: nil, spaceID: UUID()), next = Tab(url: nil, spaceID: UUID())
        defer { first.close(); next.close() }
        let (window, card) = swiped(from: first, to: next, picture: NSImage(size: NSSize(width: 1000, height: 700)))
        defer { window.close() }
        await nextTurn()
        #expect(try #require(next.webView).isDescendant(of: card))
    }

    /// Fingers on the next swipe already aren't held up by it; a key or a click meant for the page is let through at once.
    @Test func thePageWaitsForFingersButNotForAKey() async throws {
        let first = Tab(url: nil, spaceID: UUID()), next = Tab(url: nil, spaceID: UUID())
        defer { first.close(); next.close() }
        let (window, card) = swiped(from: first, to: next)
        defer { window.close() }
        card.isSwiping = { true }
        let page = try #require(next.webView)
        await nextTurn()
        await nextTurn()
        #expect(!page.isDescendant(of: card))
        card.bringPageIn()
        #expect(page.isDescendant(of: card))
    }

    /// Swiped on before it came in, its picture goes as the page would have, and the page stays where it was.
    @Test func aPageSwipedPastNeverComesIn() async throws {
        let tabs = (0..<3).map { _ in Tab(url: nil, spaceID: UUID()) }
        defer { tabs.forEach { $0.close() } }
        let (window, card) = swiped(from: tabs[0], to: tabs[1])
        defer { window.close() }
        swipe(card, to: tabs[2])
        card.landSwitch()
        for _ in 0..<4 { await nextTurn() }
        let passed = try #require(tabs[1].webView), page = try #require(tabs[2].webView)
        #expect(!passed.isDescendant(of: card))
        #expect(page.isDescendant(of: card))
    }
}

private extension NSView {
    func firstSubview<T: NSView>(of type: T.Type) -> T? {
        for view in subviews {
            if let match = view as? T { return match }
            if let match = view.firstSubview(of: type) { return match }
        }
        return nil
    }
}
