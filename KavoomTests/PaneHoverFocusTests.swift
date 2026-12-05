import Foundation
import Testing
@testable import Kavoom

/// In split view the pane the pointer comes into and rests on becomes the one you're in, as a click on it would make
/// it; a pointer crossing a pane on its way somewhere else changes nothing, nor does one wandering about a pane.
struct PaneHoverFocusTests {
    let left = UUID(), right = UUID()
    let delay = PaneHoverFocus.delay
    /// Points a second well under the rest speed, and well over it.
    let slow = PaneHoverFocus.restSpeed / 4, fast = PaneHoverFocus.restSpeed * 4

    /// The pointer moved along x at `speed` for `seconds` from `start`, over the pane the closure says, in steps of a
    /// sixtieth of a second, as moved events come.
    private func sweep(_ hover: inout PaneHoverFocus, from start: (x: CGFloat, time: TimeInterval), speed: CGFloat,
                       for seconds: TimeInterval, current: UUID, allowed: Bool = true, over pane: (CGFloat) -> UUID?) -> (x: CGFloat, time: TimeInterval) {
        var x = start.x, time = start.time
        let step = 1.0 / 60
        for _ in 0..<Int((seconds / step).rounded()) {
            time += step
            x += speed * CGFloat(step)
            hover.moved(to: CGPoint(x: x, y: 300), over: pane(x), current: current, allowed: allowed, at: time)
        }
        return (x, time)
    }

    @Test func comingToRestInAnotherPaneMakesItTheOneYoureIn() {
        var hover = PaneHoverFocus()
        hover.moved(to: CGPoint(x: 100, y: 300), over: left, current: left, allowed: true, at: 10)
        // Into the right pane, slowing as it arrives.
        hover.moved(to: CGPoint(x: 610, y: 300), over: right, current: left, allowed: true, at: 10.1)
        #expect(hover.waiting?.pane == right)
        #expect(hover.due(at: 10.1 + delay / 2) == nil)
        #expect(hover.due(at: 10.1 + delay) == right)
        #expect(hover.deadline == 10.1 + delay)
    }

    @Test func crossingAPaneOnTheWaySomewhereElseChangesNothing() {
        // Three panes side by side, 400 wide: from the right one, across the middle one, out to the sidebar.
        let middle = UUID()
        var hover = PaneHoverFocus()
        let panes: (CGFloat) -> UUID? = { x in x < 0 ? nil : x < 400 ? self.left : x < 800 ? middle : self.right }
        hover.moved(to: CGPoint(x: 1000, y: 300), over: right, current: right, allowed: true, at: 0)
        // Leftward quickly: the middle pane takes a fifth of a second to cross, longer than the wait.
        var end = (x: CGFloat(1000), time: TimeInterval(0))
        var focused: [UUID] = []
        let step = 1.0 / 60
        while end.x > -100 {
            end = (end.x - fast * CGFloat(step), end.time + step)
            hover.moved(to: CGPoint(x: end.x, y: 300), over: panes(end.x), current: right, allowed: true, at: end.time)
            if let due = hover.due(at: end.time) { focused.append(due) }
        }
        #expect(focused.isEmpty)
        // Out over the sidebar: nothing waits.
        #expect(hover.waiting == nil)
    }

    @Test func movingSlowlyInThePaneCountsAsResting() {
        var hover = PaneHoverFocus()
        hover.moved(to: CGPoint(x: 100, y: 300), over: left, current: left, allowed: true, at: 0)
        hover.moved(to: CGPoint(x: 610, y: 300), over: right, current: left, allowed: true, at: 0.05)
        let end = sweep(&hover, from: (610, 0.05), speed: slow, for: delay + 0.05, current: left) { _ in self.right }
        #expect(hover.due(at: end.time) == right)
    }

    @Test func aQuickMoveInsideStartsTheWaitAgain() {
        var hover = PaneHoverFocus()
        hover.moved(to: CGPoint(x: 100, y: 300), over: left, current: left, allowed: true, at: 0)
        hover.moved(to: CGPoint(x: 610, y: 300), over: right, current: left, allowed: true, at: 0.05)
        let end = sweep(&hover, from: (610, 0.05), speed: fast, for: delay * 2, current: left) { _ in self.right }
        // Still crossing quickly: it waits from the last of it.
        #expect(hover.due(at: end.time) == nil)
        #expect(hover.due(at: end.time + delay) == right)
    }

    @Test func wanderingAboutAPaneNeverTakesTheFocusBack() {
        // The pointer rests over the right pane while the left one was chosen another way (a click, a key): moving
        // about inside the right pane doesn't take it, only coming into a pane does.
        var hover = PaneHoverFocus()
        hover.settle(over: right)
        let end = sweep(&hover, from: (700, 0), speed: slow, for: delay * 3, current: left) { _ in self.right }
        #expect(hover.waiting == nil && hover.due(at: end.time + delay) == nil)
        // Out of it and back in, it does.
        hover.moved(to: CGPoint(x: 595, y: 300), over: nil, current: left, allowed: true, at: end.time + 0.1)
        hover.moved(to: CGPoint(x: 610, y: 300), over: right, current: left, allowed: true, at: end.time + 0.2)
        #expect(hover.due(at: end.time + 0.2 + delay) == right)
    }

    @Test func comingIntoThePaneYoureInWaitsForNothing() {
        var hover = PaneHoverFocus()
        hover.moved(to: CGPoint(x: 610, y: 300), over: right, current: left, allowed: true, at: 0)
        hover.moved(to: CGPoint(x: 100, y: 300), over: left, current: left, allowed: true, at: 0.05)
        #expect(hover.waiting == nil && hover.deadline == nil)
    }

    @Test func whatKeepsTheFocusKeepsItFromWaiting() {
        var hover = PaneHoverFocus()
        hover.moved(to: CGPoint(x: 100, y: 300), over: left, current: left, allowed: true, at: 0)
        // A menu open, a button held, typing in a field: coming into the right pane then doesn't count.
        hover.moved(to: CGPoint(x: 610, y: 300), over: right, current: left, allowed: false, at: 0.05)
        #expect(hover.waiting == nil)
        // Once nothing keeps it, moving inside the pane it's already in still doesn't.
        let end = sweep(&hover, from: (610, 0.05), speed: slow, for: delay * 2, current: left) { _ in self.right }
        #expect(hover.due(at: end.time) == nil)
        // And whatever starts keeping it mid-wait calls the wait off.
        hover.moved(to: CGPoint(x: 100, y: 300), over: left, current: left, allowed: true, at: 1)
        hover.moved(to: CGPoint(x: 610, y: 300), over: right, current: left, allowed: true, at: 1.05)
        hover.moved(to: CGPoint(x: 611, y: 300), over: right, current: left, allowed: false, at: 1.06)
        #expect(hover.due(at: 2) == nil)
    }

    @Test func aPressOrAKeyCallsTheWaitOff() {
        var hover = PaneHoverFocus()
        hover.moved(to: CGPoint(x: 100, y: 300), over: left, current: left, allowed: true, at: 0)
        hover.moved(to: CGPoint(x: 610, y: 300), over: right, current: left, allowed: true, at: 0.05)
        hover.cancel()
        #expect(hover.due(at: 1) == nil)
        // Typing goes on in the pane you're in: the pointer nudged inside the other doesn't take it.
        hover.moved(to: CGPoint(x: 612, y: 300), over: right, current: left, allowed: true, at: 1.1)
        #expect(hover.due(at: 2) == nil)
    }

    @Test func panesChangingUnderARestingPointerDontCountAsComingIntoOne() {
        var hover = PaneHoverFocus()
        hover.moved(to: CGPoint(x: 610, y: 300), over: right, current: right, allowed: true, at: 0)
        // The panes swap under it: the pane now under it is the left page, not the one you're in.
        hover.settle(over: left)
        hover.moved(to: CGPoint(x: 611, y: 300), over: left, current: right, allowed: true, at: 0.5)
        #expect(hover.waiting == nil && hover.due(at: 1) == nil)
    }

    @Test func itWaitsTheMotionTokensTime() {
        #expect(PaneHoverFocus.delay == Tokens.Motion.paneFocusDelay)
        #expect(Tokens.Motion.paneFocusDelay > 0 && Tokens.Motion.paneFocusDelay < Tokens.Motion.large)
    }
}
