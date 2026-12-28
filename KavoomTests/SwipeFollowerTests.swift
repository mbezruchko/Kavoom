import Foundation
import QuartzCore
import Testing
@testable import Kavoom

/// The lists kept under the fingers while the main thread is busy (`SwipeFollower`): where the fingers' own movement puts
/// them, against what the events said before.
struct SwipeFollowerTests {
    /// Fingers going at `speed` millimetres a second from `from`, a frame every 8 ms, and an event for each (`points` a
    /// millimetre) until `heldAt`, when the main thread stops hearing of them.
    private func track(speed: CGFloat, points: CGFloat, until end: TimeInterval, heldAt: TimeInterval) -> SwipeFollower.Track {
        var track = SwipeFollower.Track()
        for k in 0...Int((end / 0.008).rounded()) {
            let t = Double(k) * 0.008
            track.touched(at: 100 + t, x: 40 + speed * CGFloat(t))
            if t <= heldAt { track.stepped(at: 100 + t + 0.001, travel: speed * CGFloat(t) * points) }
        }
        return track
    }

    @Test func goesOnAsFarAsTheFingersDo() throws {
        let track = track(speed: -80, points: 5, until: 0.2, heldAt: 0.1)
        let travel = try #require(track.travel(known: nil))
        #expect(abs(travel - (-80 * 0.2 * 5)) < 3)
    }

    @Test func fingersThatStopStopTheLists() throws {
        var track = track(speed: 100, points: 4, until: 0.12, heldAt: 0.12)
        let there = try #require(track.travel(known: nil))
        for k in 1...10 { track.touched(at: 100.12 + Double(k) * 0.008, x: 52) }
        #expect(abs(try #require(track.travel(known: nil)) - there) < 2)
    }

    @Test func fingersThatTurnBackBringThemBack() throws {
        var track = track(speed: 100, points: 4, until: 0.12, heldAt: 0.12)
        for k in 1...10 { track.touched(at: 100.12 + Double(k) * 0.008, x: 52 - CGFloat(k) * 0.8) }
        #expect(abs(try #require(track.travel(known: nil)) - 16) < 2)
    }

    @Test func nothingMovesOnAGuess() {
        var track = SwipeFollower.Track()
        track.touched(at: 1, x: 40)
        track.stepped(at: 1, travel: 0)
        track.touched(at: 1.03, x: 44)
        #expect(track.travel(known: nil) == nil)
        // What the last swipe had is no guess.
        #expect(track.travel(known: 5) == 20)
    }

    /// A swipe's first two steps are of one moment: where it starts, and what the fingers had gone before its way was clear.
    @Test func whatWentBeforeTheWayWasClearIsNotSpeed() throws {
        var track = SwipeFollower.Track()
        for k in 0...10 { track.touched(at: 100 + Double(k) * 0.008, x: CGFloat(k)) }
        track.stepped(at: 100.016, travel: 0)
        track.stepped(at: 100.016, travel: 10)
        for k in 3...10 { track.stepped(at: 100 + Double(k) * 0.008, travel: CGFloat(k) * 5) }
        #expect(abs(try #require(track.gain(known: nil)) - 5) < 0.01)
    }

    /// Fingers rolling as they lift: the middle jumps the other way while the events go on. What was known stays.
    @Test func aWildReadingIsLeftOut() throws {
        var track = SwipeFollower.Track()
        for k in 0...10 {
            track.touched(at: 100 + Double(k) * 0.008, x: 40 - CGFloat(k) * 0.05)
            track.stepped(at: 100 + Double(k) * 0.008, travel: CGFloat(k) * 5)
        }
        #expect(track.gain(known: 4) == 4)
    }

    @MainActor @Test func theListsMoveWithTheMainThreadHeld() throws {
        let follower = SwipeFollower(), layer = CALayer(), beside = CALayer()
        let room = SwipeFollower.Room(width: 240, hasLeft: true, hasRight: true)
        let pieces = [SwipeFollower.Piece(layer: layer, shift: 0), .init(layer: beside, shift: 240)]
        func place(_ layer: CALayer) -> CGFloat? { (layer.animation(forKey: SwipeFollower.key) as? CABasicAnimation)?.toValue as? CGFloat }
        follower.begin()
        for k in 0...10 {
            let t = 100 + Double(k) * 0.008
            follower.touched(device: 1, fingers: 2, x: 60 - CGFloat(k), at: t)
            follower.step(at: t, travel: -CGFloat(k) * 5, pieces: pieces, room: room)
        }
        #expect(place(layer) == -50)
        #expect(place(beside) == 190)
        // This is the main thread, and it answers nothing from here on.
        for k in 11...16 { follower.touched(device: 1, fingers: 2, x: 60 - CGFloat(k), at: 100 + Double(k) * 0.008) }
        #expect(abs(try #require(place(layer)) + 80) < 1)
        #expect(abs(try #require(place(beside)) - 160) < 1)
        // An event from the middle of it doesn't take them back.
        follower.step(at: 100.096, travel: -60, pieces: pieces, room: room)
        #expect(abs(try #require(place(layer)) + 80) < 1)
        // The one for where the fingers are now is the main thread's word again, from where they are.
        let from = follower.step(at: 100.128, travel: -81, pieces: pieces, room: room)
        #expect(abs(try #require(place(layer)) + 80) < 1)
        #expect(place(layer) == from)
        follower.step(at: 100.136, travel: from - 5, pieces: pieces, room: room)
        #expect(place(layer) == from - 5)
        #expect(follower.end() == nil)
    }

    /// A swipe setting off slowly after a quick one, the main thread held up: the fingers' millimetres make fewer points now
    /// than was last known, so the lists are taken a little too far. They go on from there, never back.
    @MainActor @Test func theyGoOnFromWhereTheyAre() throws {
        let follower = SwipeFollower(), layer = CALayer(), pieces = [SwipeFollower.Piece(layer: layer, shift: 0)]
        let room = SwipeFollower.Room(width: 240, hasLeft: true, hasRight: true)
        func place() -> CGFloat { (layer.animation(forKey: SwipeFollower.key) as? CABasicAnimation)?.toValue as? CGFloat ?? 0 }
        // Eight points a millimetre.
        follower.begin()
        var travel: CGFloat = 0
        for k in 0...10 {
            follower.touched(device: 1, fingers: 2, x: 60 - CGFloat(k), at: 100 + Double(k) * 0.008)
            travel = follower.step(at: 100 + Double(k) * 0.008, travel: travel - (k > 0 ? 8 : 0), pieces: pieces, room: room)
        }
        _ = follower.end()
        follower.touched(device: 1, fingers: 0, x: 0, at: 100.1)
        // Four now, a quarter of a millimetre a frame.
        follower.begin()
        follower.touched(device: 1, fingers: 2, x: 60, at: 200)
        travel = follower.step(at: 200, travel: -1, pieces: pieces, room: room)
        var places: [CGFloat] = []
        for k in 1...8 { follower.touched(device: 1, fingers: 2, x: 60 - CGFloat(k) / 4, at: 200 + Double(k) * 0.008); places.append(place()) }
        let ahead = place()
        #expect(ahead < -12)
        for k in 1...14 {
            if k > 8 { follower.touched(device: 1, fingers: 2, x: 60 - CGFloat(k) / 4, at: 200 + Double(k) * 0.008) }
            travel = follower.step(at: 200 + Double(k) * 0.008, travel: travel - 1, pieces: pieces, room: room)
            places.append(place())
        }
        #expect(zip(places, places.dropFirst()).allSatisfy { $0 >= $1 && $0 - $1 < 2.5 }, "\(places)")
        #expect(places.last! < ahead - 3)
    }

    /// Let go with the main thread still held up: the next swipe's first step, taken before `begin`, is where it says, not
    /// where the last one was brought from the trackpad's thread.
    @MainActor @Test func theNextSwipeKnowsNothingOfTheLast() {
        let follower = SwipeFollower(), layer = CALayer(), pieces = [SwipeFollower.Piece(layer: layer, shift: 0)]
        let room = SwipeFollower.Room(width: 240, hasLeft: true, hasRight: true)
        func place() -> CGFloat { (layer.animation(forKey: SwipeFollower.key) as? CABasicAnimation)?.toValue as? CGFloat ?? 0 }
        follower.begin()
        for k in 0...10 {
            follower.touched(device: 1, fingers: 2, x: 60 - CGFloat(k), at: 100 + Double(k) * 0.008)
            follower.step(at: 100 + Double(k) * 0.008, travel: -CGFloat(k) * 5, pieces: pieces, room: room)
        }
        for k in 11...20 { follower.touched(device: 1, fingers: 2, x: 60 - CGFloat(k), at: 100 + Double(k) * 0.008) }
        #expect(place() < -80)
        #expect(follower.end() != nil)
        #expect(follower.step(at: 101, travel: -0.02, pieces: pieces, room: room) == -0.02)
        #expect(abs(place()) < 0.1)
    }

    /// Pulled as far as it goes where there's no space, the main thread held up: what it goes on from is a number, and the
    /// lists stay where they were.
    @MainActor @Test func pulledToTheEndTheyGoOnFromANumber() {
        for (hasLeft, way) in [(false, CGFloat(1)), (true, 1), (false, -1)] {
            let follower = SwipeFollower(), layer = CALayer(), pieces = [SwipeFollower.Piece(layer: layer, shift: 0)]
            let room = SwipeFollower.Room(width: 240, hasLeft: hasLeft, hasRight: false)
            func place() -> CGFloat { (layer.animation(forKey: SwipeFollower.key) as? CABasicAnimation)?.toValue as? CGFloat ?? 0 }
            follower.begin()
            for k in 0...10 {
                follower.touched(device: 1, fingers: 2, x: 60 + way * CGFloat(k), at: 100 + Double(k) * 0.008)
                follower.step(at: 100 + Double(k) * 0.008, travel: way * CGFloat(k) * 40, pieces: pieces, room: room)
            }
            for k in 11...25 { follower.touched(device: 1, fingers: 2, x: 60 + way * CGFloat(k), at: 100 + Double(k) * 0.008) }
            let ahead = place()
            let travel = follower.step(at: 100.2, travel: way * 1000, pieces: pieces, room: room)
            #expect(travel.isFinite)
            #expect(abs(place() - ahead) < 1, "\(ahead) \(place())")
        }
    }

    @MainActor @Test func nothingMovesOnceItIsOver() {
        let follower = SwipeFollower(), layer = CALayer()
        let room = SwipeFollower.Room(width: 240, hasLeft: true, hasRight: true)
        follower.begin()
        for k in 0...10 {
            let t = 100 + Double(k) * 0.008
            follower.touched(device: 1, fingers: 2, x: 60 - CGFloat(k), at: t)
            follower.step(at: t, travel: -CGFloat(k) * 5, pieces: [.init(layer: layer, shift: 0)], room: room)
        }
        _ = follower.end()
        layer.removeAllAnimations()
        for k in 11...20 { follower.touched(device: 1, fingers: 2, x: 60 - CGFloat(k), at: 100 + Double(k) * 0.008) }
        #expect(layer.animationKeys() == nil)
    }

    /// Where there's no space, the lists give way less and less, here as with the events.
    @MainActor @Test func theEndsHoldBack() throws {
        let follower = SwipeFollower(), layer = CALayer()
        let room = SwipeFollower.Room(width: 240, hasLeft: false, hasRight: true)
        follower.begin()
        for k in 0...10 {
            let t = 100 + Double(k) * 0.008
            follower.touched(device: 1, fingers: 2, x: 20 + CGFloat(k), at: t)
            follower.step(at: t, travel: CGFloat(k) * 5, pieces: [.init(layer: layer, shift: 0)], room: room)
        }
        for k in 11...40 { follower.touched(device: 1, fingers: 2, x: 20 + CGFloat(k), at: 100 + Double(k) * 0.008) }
        let place = try #require((layer.animation(forKey: SwipeFollower.key) as? CABasicAnimation)?.toValue as? CGFloat)
        #expect(place > 30 && place < 240 * SpaceSwipe.edgeGive)
    }
}
