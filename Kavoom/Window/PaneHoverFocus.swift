import Foundation

/// Focus follows the pointer in split view: the pane the pointer comes into and rests on becomes the one you're in,
/// as a click on it would make it (`BrowserWindowController.focusPane`). Times are seconds, on any one clock; points
/// are the window's.
///
/// Only coming into a pane counts, never moving about inside one: the pane you're in stays yours however the pointer
/// wanders over another, until it leaves that pane and comes into one again, as focus-follows-mouse goes in terminals
/// and window managers. So a pane chosen another way (a click, a key, its part of the row in the sidebar) isn't taken
/// back by the next nudge of a pointer resting elsewhere, and a pane coming in under a pointer that hasn't moved (a
/// swap, a split opening) doesn't count as the pointer coming into it.
///
/// Come into another pane, it waits a moment (`Motion.paneFocusDelay`) with the pointer slow there (`restSpeed`), so
/// a pointer on its way across that pane to somewhere else (the sidebar, the pane beyond, the bar) changes nothing on
/// the way and nothing flickers. Whatever is open over the page, a button held, or typing in one of Kavoom's own fields
/// keeps it from waiting (`allowed`); a press or a key while it waits calls it off (`cancel`): the click decides on its
/// own, and typing stays in the pane you're in.
struct PaneHoverFocus {
    /// The pane the pointer was last over, the one you're in included; nil between panes, outside them, or over what
    /// floats above them.
    private(set) var over: UUID?
    /// The pane the pointer came into, to be the one you're in once it has rested there from `since`.
    private(set) var waiting: Wait?
    /// Where and when the pointer was last seen, for how fast it's going.
    private var last: (point: CGPoint, time: TimeInterval)?

    struct Wait: Equatable {
        var pane: UUID
        var since: TimeInterval
    }

    /// Points a second: moving slower than this, the pointer is settling into the pane, not passing through it. Faster,
    /// the wait starts again. A pointer on its way across a pane goes several times faster; one arriving slows under
    /// this a few frames before it stops, so its pane is answered as it stops, not after (at 400, it waited for the
    /// last of the slowing down).
    static let restSpeed: CGFloat = 700
    /// How long it rests there before that pane is the one you're in.
    static let delay = Tokens.Motion.paneFocusDelay

    /// The pointer moved to `point` at `time`, now over `pane` (nil: over none); `current` is the pane you're in.
    /// `allowed`: nothing keeps the focus where it is.
    mutating func moved(to point: CGPoint, over pane: UUID?, current: UUID?, allowed: Bool, at time: TimeInterval) {
        let speed = last.map { last in
            let distance = hypot(point.x - last.point.x, point.y - last.point.y)
            // Two moves at one moment: quick, unless it didn't move at all.
            return time > last.time ? distance / CGFloat(time - last.time) : distance > 0 ? .infinity : 0
        } ?? 0
        last = (point, time)
        defer { over = pane }
        guard allowed else { waiting = nil; return }
        if pane != over {
            // Into another pane: wait for it. Into the one you're in, or out of every pane: nothing to wait for.
            waiting = pane.flatMap { $0 == current ? nil : Wait(pane: $0, since: time) }
        } else if speed > Self.restSpeed, var wait = waiting {
            // Still crossing it quickly: it waits from when the pointer slows.
            wait.since = time
            waiting = wait
        }
    }

    /// A press or a key: whatever it waited for is off, until the pointer comes into a pane again.
    mutating func cancel() { waiting = nil }

    /// The panes changed under a pointer that may not have moved (a swap, a pane zoomed, a split opened or closed):
    /// what it's over now is where it is, not somewhere it came into.
    mutating func settle(over pane: UUID?) {
        over = pane
        waiting = nil
    }

    /// When the wait ends, while it's waiting.
    var deadline: TimeInterval? { waiting.map { $0.since + Self.delay } }

    /// The pane to make the one you're in at `time`, once it has waited long enough.
    func due(at time: TimeInterval) -> UUID? {
        guard let waiting, time >= waiting.since + Self.delay else { return nil }
        return waiting.pane
    }
}
