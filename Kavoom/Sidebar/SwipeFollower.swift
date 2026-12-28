import AppKit
import os

/// Keeps the sidebar's lists under the fingers while the main thread is busy.
///
/// A swipe between spaces follows the trackpad's scroll events, which only the main thread gets: a page's own work
/// landing there, or anything else, held the lists still under moving fingers for as long as it took. This reads the
/// fingers off the trackpad itself, on the trackpad's own thread (`TrackpadTouches`), and only while the main thread
/// is late does it move the lists: from where the last event had them, by as far as the fingers have gone since. The
/// main thread takes over again from where the lists are.
///
/// The trackpad speaks of millimetres and the events of points, sped up as the Mac has it: how many points a millimetre
/// makes now is read off the swipe's own last events (`gain`), so the two agree.
nonisolated final class SwipeFollower: @unchecked Sendable {
    /// One thing the swipe moves: its layer, and how far from the list it's drawn (a neighbor's, a sidebar's width).
    struct Piece {
        let layer: CALayer
        let shift: CGFloat
    }

    /// The room the lists move in, for `SpaceSwipe.offset`.
    struct Room: Equatable {
        var width: CGFloat = 0
        var hasLeft = false
        var hasRight = false

        func offset(forTravel travel: CGFloat) -> CGFloat {
            SpaceSwipe.offset(forTravel: travel, width: width, hasLeft: hasLeft, hasRight: hasRight)
        }
        func travel(toOffset offset: CGFloat) -> CGFloat {
            SpaceSwipe.travel(toOffset: offset, width: width, hasLeft: hasLeft, hasRight: hasRight)
        }
    }

    /// What's known of the swipe under way, and where that puts the lists: apart from the layers and the threads, so
    /// it can be checked on its own.
    struct Track {
        /// The fingers' middle across the trackpad, frame by frame, in its own measure.
        private(set) var touches: [(time: TimeInterval, x: CGFloat)] = []
        /// How far the events have brought the swipe, each with when it was made.
        private(set) var steps: [(time: TimeInterval, travel: CGFloat)] = []
        /// How much of both is kept, and looked at for `gain`.
        static let memory: TimeInterval = 0.25
        static let gainWindow: TimeInterval = 0.12
        /// The least travel, in points, that says how many a millimetre makes.
        static let enoughTravel: CGFloat = 8

        mutating func touched(at time: TimeInterval, x: CGFloat) {
            touches.append((time, x))
            touches.removeAll { time - $0.time > Self.memory }
        }

        mutating func stepped(at time: TimeInterval, travel: CGFloat) {
            // Two of one moment (a swipe's first: where it starts, then what the fingers had gone while its way was being
            // decided) are one: between them the fingers went nowhere.
            if let last = steps.last, time - last.time < 0.001 { steps.removeLast() }
            steps.append((time, travel))
            steps.removeAll { time - $0.time > Self.memory }
        }

        /// How far the events had brought the swipe at `time`, between those either side of it.
        func travelled(at time: TimeInterval) -> CGFloat {
            guard let after = steps.firstIndex(where: { $0.time >= time }) else { return steps.last?.travel ?? 0 }
            guard after > 0 else { return steps[0].travel }
            let a = steps[after - 1], b = steps[after]
            return b.time > a.time ? a.travel + (b.travel - a.travel) * CGFloat((time - a.time) / (b.time - a.time)) : b.travel
        }

        /// The travel counted from somewhere else, by `shift`: what's between the steps stays the fingers'.
        mutating func recount(by shift: CGFloat) {
            for i in steps.indices { steps[i].travel += shift }
        }

        /// Where the fingers were at `time`, between the frames either side of it.
        func x(at time: TimeInterval) -> CGFloat? {
            guard let first = touches.first, let last = touches.last else { return nil }
            // A frame's worth either side: an event and the frame it came of aren't stamped quite alike.
            if time <= first.time { return first.time - time < 0.02 ? first.x : nil }
            if time >= last.time { return last.x }
            guard let after = touches.firstIndex(where: { $0.time >= time }), after > 0 else { return first.x }
            let a = touches[after - 1], b = touches[after]
            return b.time > a.time ? a.x + (b.x - a.x) * CGFloat((time - a.time) / (b.time - a.time)) : b.x
        }

        /// Points of travel the trackpad's measure makes now: over the swipe's last moment, or `known` where that has
        /// too little movement to tell. Nil: not known, and nothing is moved on a guess.
        func gain(known: CGFloat?) -> CGFloat? {
            guard let last = steps.last else { return known }
            guard let first = steps.first(where: { last.time - $0.time <= Self.gainWindow }),
                  let from = x(at: first.time), let to = x(at: last.time),
                  abs(last.travel - first.travel) >= Self.enoughTravel, abs(to - from) > 0.0001 else { return known }
            let gain = (last.travel - first.travel) / (to - from)
            guard gain.isFinite, let known else { return gain.isFinite ? gain : nil }
            // The other way about, or far off what it was: fingers rolling, not moving. What was known is nearer.
            return gain / known > 0.25 && gain / known < 4 ? gain : known
        }

        /// How far the fingers have brought the swipe by now, past the last event the main thread has seen.
        func travel(known: CGFloat?) -> CGFloat? {
            guard let last = steps.last, let gain = gain(known: known), let then = x(at: last.time), let now = touches.last?.x else { return nil }
            return last.travel + (now - then) * gain
        }

        /// The fingers' speed now in points a second.
        func velocity(known: CGFloat?) -> CGFloat {
            guard let gain = gain(known: known), let last = touches.last,
                  let first = touches.first(where: { last.time - $0.time <= SpaceSwipe.velocityWindow }), last.time > first.time else { return 0 }
            return (last.x - first.x) * gain / CGFloat(last.time - first.time)
        }
    }

    private struct State {
        var track = Track()
        var pieces: [Piece] = []
        var room = Room()
        /// The lists are the fingers' (`begin` to `end`).
        var follows = false
        var device: Int?
        /// The points a millimetre made in the last swipe.
        var gain: CGFloat?
        /// Asked the main thread whether it's there, and when; nil once it has answered.
        var askedAt: TimeInterval?
        /// Where this put the lists on its own, until the main thread has caught up with the fingers.
        var ahead: (offset: CGFloat, touch: TimeInterval)?
        /// The fingers lifted with the main thread still busy: the lists coast.
        var coasting = false
        /// When two fingers came down on the trackpad, while they're there, and who's told.
        var down: TimeInterval?
        var told: (@MainActor () -> Void)?

        /// Where the lists are drawn, as far as is known here.
        var drawn: CGFloat { ahead?.offset ?? room.offset(forTravel: track.steps.last?.travel ?? 0) }

        /// `offset`, on the side of home the lists are on: over on the other there's nothing beside the list yet.
        func onItsSide(_ offset: CGFloat) -> CGFloat {
            let now = drawn
            return now > 0 ? min(room.width, max(0, offset)) : now < 0 ? max(-room.width, min(0, offset)) : 0
        }
    }
    /// Layers are changed, or let go of, only by a thread that has Core Animation's own lock, taken before this one
    /// (`withLayers`): the main thread has that one through parts of its commits, and the two taken the other way round on
    /// the trackpad's thread would leave each waiting for the other.
    private let state = OSAllocatedUnfairLock(uncheckedState: State())

    private func withLayers<T>(_ body: (inout State) -> T) -> T {
        CATransaction.lock()
        defer { CATransaction.unlock() }
        return state.withLockUnchecked { body(&$0) }
    }

    /// The main thread is late once it hasn't answered for this long: about one frame of the trackpad's.
    static let late: TimeInterval = 0.007
    /// Fingers lifted while the main thread is busy: how long the lists go on, slowing down, till it says where they land.
    static let coasts: TimeInterval = 0.18

    #if DEBUG
    /// Debug (`swipesteps`): every place the lists were given, whoever gave it, and when that went to the window server; and
    /// the fingers' own events, when they were made and when handled.
    struct Placed { var time: TimeInterval; var offset: CGFloat; var here: Bool }
    struct Handled { var made: TimeInterval; var at: TimeInterval; var dx: CGFloat }
    @MainActor static var logsSteps = false {
        didSet {
            guard logsSteps, !oldValue else { return }
            // After Core Animation's own commit at the end of the run loop's turn.
            let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity([.beforeWaiting, .exit]).rawValue, true, 2_000_001) { _, _ in
                let now = ProcessInfo.processInfo.systemUptime
                placed.withLock { all in for i in all.indices.reversed() { guard all[i].time == 0 else { break }; all[i].time = now } }
            }
            CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        }
    }
    static let placed = OSAllocatedUnfairLock(initialState: [Placed]())
    static let handled = OSAllocatedUnfairLock(initialState: [Handled]())
    /// Debug: each time the lists were moved from here: when the frame came, when it had gone to the window server, where to.
    private let log = OSAllocatedUnfairLock(initialState: [(touched: TimeInterval, sent: TimeInterval, offset: CGFloat)]())
    func takeLog() -> [(touched: TimeInterval, sent: TimeInterval, offset: CGFloat)] {
        log.withLock { entries in defer { entries = [] }; return entries }
    }
    #endif

    // MARK: From the main thread

    /// `told` hears, on the main thread, that two fingers have come down on the trackpad: a few of its frames before
    /// they've moved far enough for a scroll event.
    func whenFingersComeDown(_ told: @escaping @MainActor () -> Void) {
        state.withLockUnchecked { $0.told = told }
    }

    /// Two fingers came down on the trackpad less than `time` ago: a swipe may be about to start.
    func fingersCameDown(within time: TimeInterval) -> Bool {
        state.withLockUnchecked { state in state.down.map { ProcessInfo.processInfo.systemUptime - $0 < time } ?? false }
    }

    /// The lists follow the fingers from here on.
    @MainActor
    func begin() {
        state.withLockUnchecked { state in
            state.follows = true
            state.track = Track.following(state.track, steps: [])
            state.askedAt = nil
            state.ahead = nil
            state.coasting = false
        }
    }

    /// An event has brought the swipe to `travel`; `time` is when it was made. The lists are drawn where that puts them;
    /// for an event from while the main thread was busy they stay as they are, further on with the fingers, rather than
    /// going back there for a moment.
    ///
    /// Caught up, the swipe goes on from where the lists are, not from where the events alone would have them: how many
    /// points a millimetre makes changes with the fingers' speed, so the two are some points apart, more as a swipe sets off
    /// slowly after a quick one, and that was a jerk back. Returns the travel to go on from.
    @MainActor @discardableResult
    func step(at time: TimeInterval, travel: CGFloat, pieces: [Piece], room: Room) -> CGFloat {
        withLayers { state in
            state.track.stepped(at: time, travel: travel)
            state.pieces = pieces
            state.room = room
            // Caught up: as far as the fingers were when the lists were last moved from here, give or take a frame.
            if let ahead = state.ahead, ahead.touch - time > 0.012 { return travel }
            var travel = travel
            if let ahead = state.ahead, !state.coasting {
                let here = room.travel(toOffset: ahead.offset) + travel - state.track.travelled(at: ahead.touch)
                state.track.recount(by: here - travel)
                travel = here
            }
            state.ahead = nil
            state.coasting = false
            for piece in pieces { piece.layer.add(Self.hold(at: room.offset(forTravel: travel) + piece.shift), forKey: Self.key) }
            #if DEBUG
            if Self.logsSteps {
                let step = Placed(time: 0, offset: room.offset(forTravel: travel), here: false)
                Self.placed.withLock { $0.append(step) }
            }
            #endif
            return travel
        }
    }

    /// The fingers let go, or the swipe is over some other way: the lists are the main thread's again, and nothing here
    /// moves them after this returns. Where they were put from here, if the main thread has yet to catch up with that.
    @MainActor
    func end() -> (offset: CGFloat, coasting: Bool)? {
        withLayers { state in
            defer {
                state.follows = false
                state.pieces = []
                state.ahead = nil
                state.coasting = false
                state.gain = state.track.gain(known: state.gain)
                state.track = Track()
            }
            return state.ahead.map { ($0.offset, state.coasting) }
        }
    }

    // MARK: From the trackpad's thread

    /// A frame of touches: how many fingers are down, and for two, `x`, their middle across the trackpad.
    func touched(device: Int, fingers: Int, x: CGFloat, at time: TimeInterval) {
        enum Next { case nothing, ask, move, lifted, down }
        let next: Next = state.withLockUnchecked { state in
            if let known = state.device, known != device { return .nothing }
            guard fingers == 2 else {
                state.device = nil
                state.down = nil
                // Another finger down: where the middle is has jumped, and it's measured from here on.
                if fingers > 2 || !state.follows { state.track = Track.following(Track(), steps: state.track.steps); return .nothing }
                return .lifted
            }
            state.device = device
            state.track.touched(at: time, x: x)
            let comeDown = state.down == nil
            if comeDown { state.down = time }
            guard state.follows, !state.coasting else { return comeDown ? .down : .nothing }
            guard let asked = state.askedAt else { state.askedAt = time; return .ask }
            return time - asked >= Self.late ? .move : .nothing
        }
        switch next {
        case .nothing: break
        case .ask: ask()
        case .move: move(touched: time)
        case .down:
            DispatchQueue.main.async { [weak self] in
                let told = self?.state.withLockUnchecked { $0.told }
                MainActor.assumeIsolated { told?() }
            }
        case .lifted:
            // Let go: the main thread takes it from here, in a moment (`end`). Busy, the lists go on without it.
            state.withLockUnchecked { if $0.askedAt == nil { $0.askedAt = time } }
            ask()
            DispatchQueue.global(qos: .userInteractive).asyncAfter(deadline: .now() + Self.late * 1.5) { [weak self] in self?.coast(from: time) }
        }
    }

    private func ask() {
        DispatchQueue.main.async { [weak self] in self?.state.withLockUnchecked { $0.askedAt = nil } }
    }

    /// The lists go where the fingers are now, from this thread.
    private func move(touched time: TimeInterval) {
        send(touched: time) { state in
            // The main thread may have caught up while this waited for the layers.
            guard state.follows, !state.coasting, state.askedAt != nil, !state.pieces.isEmpty,
                  let travel = state.track.travel(known: state.gain) else { return nil }
            let offset = state.onItsSide(state.room.offset(forTravel: travel))
            // Resting fingers tremble; the events leave that out, and so does this.
            guard abs(offset - state.drawn) >= 1 else { return nil }
            state.ahead = (offset, time)
            for piece in state.pieces { piece.layer.add(Self.hold(at: offset + piece.shift), forKey: Self.key) }
            return offset
        }
    }

    /// What `change` does to the layers, none of it after `end`, goes to the window server from this thread. Nil: nothing.
    private func send(touched time: TimeInterval, _ change: (inout State) -> CGFloat?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let offset = withLayers(change)
        CATransaction.commit()
        guard let offset else { return }
        CATransaction.flush()
        #if DEBUG
        log.withLock { $0.append((time, ProcessInfo.processInfo.systemUptime, offset)) }
        Self.placed.withLock { $0.append(Placed(time: ProcessInfo.processInfo.systemUptime, offset: offset, here: true)) }
        #endif
    }

    /// The fingers lifted and the main thread hasn't said where the lists land: they go on at the fingers' speed, slowing
    /// down to a stop, never past the next space's place.
    private func coast(from time: TimeInterval) {
        send(touched: time) { state in
            guard state.follows, state.askedAt != nil, !state.coasting, state.device == nil, !state.pieces.isEmpty else { return nil }
            let from = state.drawn, velocity = state.track.velocity(known: state.gain)
            // An ease-out sets off at about twice its mean speed.
            let end = state.onItsSide(from + velocity * CGFloat(Self.coasts) / 2)
            guard abs(end - from) >= 1 else { return nil }
            state.coasting = true
            state.ahead = (end, time)
            for piece in state.pieces {
                let glide = Self.hold(at: end + piece.shift)
                glide.fromValue = from + piece.shift
                glide.duration = Self.coasts
                glide.timingFunction = CAMediaTimingFunction(name: .easeOut)
                piece.layer.add(glide, forKey: Self.key)
            }
            return end
        }
    }

    /// What holds a list where the fingers have it (`SidebarView.holdLists`).
    static let key = "swipe"
    static let path = "transform.translation.x"

    static func hold(at offset: CGFloat) -> CABasicAnimation {
        let hold = CABasicAnimation(keyPath: path)
        hold.fromValue = offset
        hold.toValue = offset
        // Over at once, and kept as it ended: one still running, even one that changes nothing, had the window server
        // draw the window again on every frame while the fingers rested, a good part of the 5K's time.
        hold.duration = 0.001
        hold.fillMode = .both
        hold.isRemovedOnCompletion = false
        return hold
    }
}

nonisolated extension SwipeFollower.Track {
    /// A swipe's track from where its gesture began: the fingers so far in `before`, and the steps to go with them.
    static func following(_ before: Self, steps: [(time: TimeInterval, travel: CGFloat)]) -> Self {
        var track = Self()
        for touch in before.touches { track.touched(at: touch.time, x: touch.x) }
        for step in steps { track.stepped(at: step.time, travel: step.travel) }
        return track
    }
}
