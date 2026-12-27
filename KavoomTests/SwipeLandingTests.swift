import AppKit
import Testing
@testable import Kavoom

/// A swipe between spaces let go of lands first, and the space is switched once it's home, or as soon as something won't
/// wait for that (`SidebarView.Landing`).
@MainActor
struct SwipeLandingTests {
    private func scroll(_ dx: Double, _ dy: Double = 0, phase: Int64) throws -> NSEvent {
        let cg = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: Int32(dy), wheel2: Int32(dx), wheel3: 0))
        cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        cg.setDoubleValueField(.scrollWheelEventPointDeltaAxis1, value: dy)
        cg.setDoubleValueField(.scrollWheelEventPointDeltaAxis2, value: dx)
        cg.timestamp = CGEventTimestamp(DispatchTime.now().uptimeNanoseconds)
        return try #require(NSEvent(cgEvent: cg))
    }

    /// A sidebar on the space before the last, and what it asked of its window. `body` gets both.
    private func withSidebar(landsFirst: Bool, _ body: (SidebarView, Asked) throws -> Void) throws {
        let added = Library.shared.addSpace(name: "Landing test")
        defer { Library.shared.removeSpace(added.id) }
        let spaces = Library.shared.spaces
        let here = try #require(spaces.firstIndex { $0.id == added.id }).advanced(by: -1)
        let sidebar = SidebarView(frame: NSRect(x: 0, y: 0, width: 260, height: 700))
        sidebar.currentSpaceID = spaces[here].id
        let asked = Asked()
        sidebar.landsBeforeSwitch = { landsFirst }
        sidebar.onSwipeSpace = { asked.switches.append($0); return true }
        sidebar.onSwipeLook = { asked.looks.append(($0, $1)) }
        try body(sidebar, asked)
        withExtendedLifetime(sidebar) {}
    }
    private final class Asked {
        var switches: [Int] = []
        var looks: [(UUID?, CGFloat)] = []
    }

    /// Past the middle to the left, and let go: the next space's.
    private func swipeOn(_ sidebar: SidebarView) throws {
        for (dx, phase) in [(0.0, Int64(1)), (-20, 2), (-60, 2), (-80, 2)] { _ = sidebar.handleSwipe(try scroll(dx, phase: phase)) }
        _ = sidebar.handleSwipe(try scroll(0, phase: 4))
    }

    @Test func theSwitchWaitsForTheListsAndIsMadeOnce() throws {
        guard !Tokens.Motion.reduceMotion else { return }
        try withSidebar(landsFirst: true) { sidebar, asked in
            try swipeOn(sidebar)
            #expect(sidebar.isLanding && sidebar.isBusyWithSwipes)
            #expect(asked.switches.isEmpty)
            // The page is still the swipe's: nothing has called it off.
            #expect(asked.looks.last?.0 != nil)
            sidebar.completeLanding()
            #expect(asked.switches == [1])
            #expect(!sidebar.isLanding)
            sidebar.completeLanding()
            #expect(asked.switches == [1])
        }
    }

    @Test func theNextSwipeDoesntWaitForIt() throws {
        guard !Tokens.Motion.reduceMotion else { return }
        try withSidebar(landsFirst: true) { sidebar, asked in
            try swipeOn(sidebar)
            #expect(asked.switches.isEmpty)
            _ = sidebar.handleSwipe(try scroll(0, phase: 1))
            #expect(asked.switches == [1])
        }
    }

    /// A key or a click is for the space you see: it's switched before either gets anywhere. What's left of the swipe's own
    /// gesture, its momentum, changes nothing.
    @Test func aClickMakesTheSwitchFirst() throws {
        guard !Tokens.Motion.reduceMotion else { return }
        try withSidebar(landsFirst: true) { sidebar, asked in
            try swipeOn(sidebar)
            let momentum = try #require(scroll(-9, phase: 0).cgEvent)
            momentum.setIntegerValueField(.scrollWheelEventMomentumPhase, value: 2)
            NSApp.sendEvent(try #require(NSEvent(cgEvent: momentum)))
            #expect(asked.switches.isEmpty && sidebar.isLanding)
            NSApp.sendEvent(try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                            windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
            #expect(asked.switches == [1] && !sidebar.isLanding)
        }
    }

    @Test func anotherSwitchMeanwhileTakesItsPlace() throws {
        guard !Tokens.Motion.reduceMotion else { return }
        try withSidebar(landsFirst: true) { sidebar, asked in
            try swipeOn(sidebar)
            sidebar.currentSpaceID = UUID()
            #expect(!sidebar.isLanding)
            sidebar.completeLanding()
            #expect(asked.switches.isEmpty)
        }
    }

    @Test func whatDoesntFollowTheSwipeIsSwitchedAtOnce() throws {
        guard !Tokens.Motion.reduceMotion else { return }
        try withSidebar(landsFirst: false) { sidebar, asked in
            try swipeOn(sidebar)
            #expect(asked.switches == [1])
            #expect(!sidebar.isLanding)
        }
    }

    /// The first point or two sideways take the swipe's first step out of sight; up and down after all, it's undone.
    @Test func aLeanSidewaysReadiesTheSwipeAndAScrollUndoesIt() throws {
        guard !Tokens.Motion.reduceMotion else { return }
        try withSidebar(landsFirst: true) { sidebar, asked in
            _ = sidebar.handleSwipe(try scroll(0, phase: 1))
            _ = sidebar.handleSwipe(try scroll(-2, phase: 2))
            let readied = try #require(asked.looks.last)
            #expect(readied.0 != nil && readied.1 > 0 && readied.1 < 0.001)
            _ = sidebar.handleSwipe(try scroll(0, -30, phase: 2))
            #expect(asked.looks.last?.0 == nil)
            #expect(!sidebar.isSwipingSpaces)
            #expect(asked.switches.isEmpty)
        }
        try withSidebar(landsFirst: true) { sidebar, asked in
            _ = sidebar.handleSwipe(try scroll(0, phase: 1))
            _ = sidebar.handleSwipe(try scroll(0, -2, phase: 2))
            #expect(asked.looks.isEmpty)
        }
    }

    /// Where the page is taken to be is where the window server has the lists: the same spring, from the fingers' speed.
    @Test func theLandingFollowsTheListsOwnSpring() throws {
        let away: CGFloat = 150
        let (curve, speed) = Tokens.Motion.landing(fromOffsetX: away, velocity: -900, width: 260)
        let spring = try #require(Tokens.Motion.sliding(fromOffsetX: away, curve: curve, velocity: speed) as? CASpringAnimation)
        let landing = SidebarView.Landing(direction: 1, velocity: -900, from: -110, away: away, began: 10,
                                          omega: Double((spring.stiffness / spring.mass).squareRoot()), speed: -Double(spring.initialVelocity) * Double(away))
        #expect(landing.left(at: 10) == away)
        #expect(landing.left(at: 9) == away)
        // It sets off at the speed it was given, and only ever comes nearer.
        #expect(abs((landing.left(at: 10.0001) - away) / 0.0001 - speed) < 20)
        let way = stride(from: 10.0, through: 11, by: 1 / 120).map { landing.left(at: $0) }
        #expect(zip(way, way.dropFirst()).allSatisfy { $0 >= $1 && $1 >= 0 })
        #expect(way.last! < 0.01)
        // Critically damped, as `left` takes it to be.
        #expect(abs(spring.damping - 2 * (spring.stiffness * spring.mass).squareRoot()) < 0.01 * spring.damping)
    }
}
