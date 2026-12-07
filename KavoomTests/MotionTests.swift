import AppKit
import Testing
@testable import Kavoom

/// How things show up and go (`Tokens.Motion.present`): how long, from where, and how a quick turn around carries on
/// from what's on screen.
struct MotionTests {
    typealias Motion = Tokens.Motion

    /// Where a point of a layer (0 to 1 from its top left, in a flipped superview) lands under `t`.
    private func land(_ point: CGPoint, of size: CGSize, anchor: CGPoint, under t: CATransform3D) -> CGPoint {
        let p = CGPoint(x: (point.x - anchor.x) * size.width, y: (point.y - anchor.y) * size.height)
        return CGPoint(x: p.x * t.m11 + p.y * t.m21 + t.m41, y: p.x * t.m12 + p.y * t.m22 + t.m42)
    }

    @Test func exitsAreQuickerThanEntrances() {
        for origin: Motion.Origin in [.point(.zero), .offstage(.minY, 80), .inPlace] {
            let enter = Motion.presenceDuration(origin, entering: true, reduceMotion: false)
            let exit = Motion.presenceDuration(origin, entering: false, reduceMotion: false)
            #expect(exit < enter)
            // Two thirds to three quarters, and nothing past the ceiling for UI.
            #expect(exit / enter > 0.6 && exit / enter < 0.8)
            #expect(enter <= Motion.large)
        }
        #expect(Motion.presenceDuration(.point(.zero), entering: true, reduceMotion: false) == Motion.enter)
        // What hangs from an edge (a toast, the find bar) lifts back at the pace it dropped in.
        #expect(Motion.presenceDuration(.edge(.minY), entering: false, reduceMotion: false) == Motion.presenceDuration(.edge(.minY), entering: true, reduceMotion: false))
        #expect(Motion.presenceDuration(.offstage(.minY, 80), entering: true, reduceMotion: false) == Motion.noticeIn)
    }

    /// The five roles every animation plays (DESIGN.md › Motion).
    @Test func everyRoleHasItsPlaceAndPace() {
        #expect(Motion.Role.allCases == [.feedback, .state, .present, .drawer, .large])
        let feedback = Motion.Role.feedback.duration(entering: true, reduceMotion: false)
        let state = Motion.Role.state.duration(reduceMotion: false)
        let enter = Motion.Role.present.duration(entering: true, reduceMotion: false)
        let exit = Motion.Role.present.duration(entering: false, reduceMotion: false)
        let drawerIn = Motion.Role.drawer.duration(entering: true, reduceMotion: false)
        let drawerOut = Motion.Role.drawer.duration(entering: false, reduceMotion: false)
        let large = Motion.Role.large.duration(reduceMotion: false)
        // Hover and press: about a tenth of a second; a small change a touch longer; panels longer again.
        #expect(feedback >= 0.08 && feedback <= 0.12)
        #expect(Motion.Role.feedback.duration(entering: false, reduceMotion: false) <= 0.12)
        #expect(state >= 0.15 && state <= 0.18)
        #expect(enter >= 0.18 && enter <= 0.2)
        #expect(exit >= 0.12 && exit <= 0.15)
        #expect(drawerIn == 0.26 && drawerOut == 0.2)
        // Under 300ms, the ceiling for every role.
        #expect(large >= 0.25 && large < 0.3)
        for role in Motion.Role.allCases {
            #expect(role.duration(entering: true, reduceMotion: false) <= large)
            #expect(role.duration(entering: false, reduceMotion: false) <= large)
        }
        // What shows up leaves quicker than it came. (A press lets go a touch slower than it went down, to settle.)
        #expect(exit < enter && drawerOut < drawerIn)
        // One family of curves: the ease-out for what answers or appears, the drawer's for what travels.
        #expect(Motion.Role.feedback.timing === Motion.easeOut)
        #expect(Motion.Role.state.timing === Motion.easeOut)
        #expect(Motion.Role.present.timing === Motion.easeOut)
        #expect(Motion.Role.drawer.timing === Motion.drawer)
        #expect(Motion.Role.large.timing === Motion.drawer)
        // The names the app uses are the roles.
        #expect(Motion.quick == feedback && Motion.pressIn == feedback)
        #expect(Motion.selection == state && Motion.highlightGlide == state && Motion.hoverFade == state)
        #expect(Motion.standard == drawerOut && Motion.zoom == large)
        #expect(Motion.edgeSlide.duration == drawerIn && Motion.edgeTuck.duration == drawerOut)
        #expect(Motion.spaceSwitch.duration == large && Motion.gentle.duration == large)
        #expect(Motion.noticeIn == drawerIn && Motion.noticeOut == drawerOut)
        // No role springs: only what's already moving does, a swipe let go mid-move or a glide turned mid-way.
        for curve in [Motion.feedback, Motion.change, Motion.snappy, Motion.edgeSlide, Motion.edgeTuck, Motion.snap,
                      Motion.spaceSwitch, Motion.gentle, Motion.entering, Motion.leaving, Motion.crossfading] {
            #expect(curve.bounce == nil)
        }
        #expect(Motion.swipeSettle.bounce == 0)
    }

    @Test func reduceMotionMakesEveryRoleInstantOrACrossfade() {
        #expect(Motion.crossfade > 0 && Motion.crossfade <= 0.15)
        for role in Motion.Role.allCases {
            for entering in [true, false] {
                let reduced = role.duration(entering: entering, reduceMotion: true)
                #expect(reduced == 0 || reduced == Motion.crossfade)
            }
        }
        // A press doesn't move at all; whatever else showed movement only crossfades.
        #expect(Motion.Role.feedback.duration(reduceMotion: true) == 0)
        #expect(Motion.Role.drawer.duration(reduceMotion: true) == Motion.crossfade)
        #expect(Motion.Role.large.duration(reduceMotion: true) == Motion.crossfade)
    }

    @Test func reduceMotionOnlyCrossfades() {
        for origin: Motion.Origin in [.point(.zero), .edge(.minY), .offstage(.minY, 80)] {
            #expect(Motion.presenceDuration(origin, entering: true, reduceMotion: true) == Motion.crossfade)
            #expect(Motion.presenceDuration(origin, entering: false, reduceMotion: true) == Motion.crossfade)
        }
    }

    @Test func growsAroundTheControlThatOpenedIt() {
        let size = CGSize(width: 200, height: 120)
        for anchor in [CGPoint.zero, CGPoint(x: 0.5, y: 0.5)] {
            for point in [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0), CGPoint(x: 0.3, y: 1), CGPoint(x: 0.5, y: 0.7)] {
                let t = Motion.hiddenTransform(.point(point), entering: true, size: size, anchor: anchor, flipped: true)
                #expect(abs(t.m11 - Motion.enterScale) < 0.0001)
                // The control's point stays put; everything else draws in toward it.
                let at = land(point, of: size, anchor: anchor, under: t)
                let expected = CGPoint(x: (point.x - anchor.x) * size.width, y: (point.y - anchor.y) * size.height)
                #expect(abs(at.x - expected.x) < 0.001 && abs(at.y - expected.y) < 0.001)
            }
        }
        // Leaving, it shrinks less than it grew.
        let out = Motion.hiddenTransform(.point(.zero), entering: false, size: size, anchor: .zero, flipped: true)
        #expect(abs(out.m11 - Motion.exitScale) < 0.0001)
        #expect(Motion.exitScale > Motion.enterScale && Motion.enterScale >= 0.96)
    }

    @Test func slidesFromTheEdgeItHangsFrom() {
        let size = CGSize(width: 300, height: 36)
        // The top as you look at it: up in a flipped superview (y runs down), down the axis in an unflipped one.
        let flipped = Motion.hiddenTransform(.edge(.minY), entering: true, size: size, anchor: .zero, flipped: true)
        #expect(flipped.m42 == -Motion.edgeOffset && flipped.m41 == 0 && flipped.m11 == 1)
        let unflipped = Motion.hiddenTransform(.edge(.minY), entering: true, size: size, anchor: .zero, flipped: false)
        #expect(unflipped.m42 == Motion.edgeOffset)
        let bottom = Motion.hiddenTransform(.edge(.maxY), entering: true, size: size, anchor: .zero, flipped: true)
        #expect(bottom.m42 == Motion.edgeOffset)
        // It leaves back the way it came, as far as it dropped.
        let leaving = Motion.hiddenTransform(.edge(.minY), entering: false, size: size, anchor: .zero, flipped: true)
        #expect(leaving.m42 == -Motion.edgeOffset)
        #expect(Motion.edgeOffset >= 4 && Motion.edgeOffset <= 8)
        // A notice goes all the way back out past the window's edge.
        let notice = Motion.hiddenTransform(.offstage(.minY, 90), entering: false, size: size, anchor: .zero, flipped: true)
        #expect(notice.m42 == -90)
        #expect(CATransform3DIsIdentity(Motion.hiddenTransform(.inPlace, entering: true, size: size, anchor: .zero, flipped: true)))
    }

    @Test func turningAroundTakesOnlyWhatsLeft() {
        let full = Motion.enter
        // Closed when it had just begun to show: reopening takes nearly the whole way; nearly shown, almost nothing.
        #expect(abs(Motion.remainingDuration(full, shownOpacity: 0.1, entering: true) - full * 0.9) < 0.0001)
        #expect(abs(Motion.remainingDuration(full, shownOpacity: 0.75, entering: true) - full * 0.25) < 0.0001)
        // Leaving while half shown: half the exit.
        #expect(abs(Motion.remainingDuration(Motion.exit, shownOpacity: 0.5, entering: false) - Motion.exit * 0.5) < 0.0001)
        // Already there: nothing left to animate.
        #expect(Motion.remainingDuration(full, shownOpacity: 1, entering: true) == 0)
        #expect(Motion.remainingDuration(Motion.exit, shownOpacity: 0, entering: false) == 0)
        // A sliver left still moves for a frame or two instead of snapping.
        #expect(Motion.remainingDuration(full, shownOpacity: 0.95, entering: true) >= 0.04)
        // Never longer than the full change.
        #expect(Motion.remainingDuration(full, shownOpacity: -1, entering: true) <= full)
    }

    @MainActor @Test func aPanelOpenedTwiceFastTurnsAroundFromWhereItIs() {
        let host = FlippedView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        host.wantsLayer = true
        let panel = FloatingPanelView(frame: NSRect(x: 20, y: 20, width: 200, height: 40))
        host.addSubview(panel)
        panel.attachedEdge = .minY
        panel.present()
        #expect(panel.layer?.animation(forKey: "presence.opacity") != nil)
        #expect(panel.layer?.opacity == 1)
        panel.dismiss()
        #expect(panel.dismissing)
        #expect(panel.layer?.opacity == 0)
        // Shown again before the exit finished: it stays, and is on its way back in.
        panel.present()
        #expect(!panel.dismissing)
        #expect(panel.superview === host)
        #expect(panel.layer?.opacity == 1)
        // Shown at once: nothing left moving.
        panel.present(arrival: .instant)
        #expect(panel.layer?.animation(forKey: "presence.opacity") == nil)
        #expect(panel.layer?.animation(forKey: "presence.transform") == nil)
        // Sent off at once: gone.
        panel.dismiss(instantly: true)
        #expect(panel.superview == nil)
        #expect(panel.layer?.opacity == 1)
    }

    @MainActor @Test func aLeavingPanelLetsClicksThrough() {
        let host = FlippedView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        host.wantsLayer = true
        let panel = FloatingPanelView(frame: NSRect(x: 20, y: 20, width: 200, height: 40))
        host.addSubview(panel)
        let inside = NSPoint(x: 40, y: 30)
        panel.present()
        #expect(panel.hitTest(inside) != nil)
        // While dismissing it's still drawn but clicks pass through.
        panel.dismiss()
        #expect(panel.superview === host)
        #expect(panel.hitTest(inside) == nil)
        // Shown again while leaving: takes clicks again.
        panel.present()
        #expect(panel.hitTest(inside) != nil)
    }

    @MainActor @Test func aScrimGoingLetsClicksThroughAndTurnsAround() {
        let host = FlippedView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        host.wantsLayer = true
        let scrim = ScrimView()
        scrim.frame = host.bounds
        host.addSubview(scrim)
        let inside = NSPoint(x: 100, y: 100)
        scrim.show(evenFromKeyboard: true)
        #expect(scrim.hitTest(inside) != nil)
        scrim.hide(evenFromKeyboard: true)
        #expect(scrim.hitTest(inside) == nil)
        // Shown again mid-fade: fully visible, taking clicks.
        scrim.show(animated: false)
        #expect(scrim.alphaValue == 1)
        #expect(scrim.hitTest(inside) != nil)
    }

    @MainActor @Test func aFieldsMenuGrowsOutOfItsField() {
        let host = FlippedView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let field = NSRect(x: 40, y: 40, width: 120, height: 24)
        // Below the field: arrow out of its top, centered on the field.
        let below = FloatingPanelView(frame: NSRect(x: 40, y: 68, width: 240, height: 100))
        host.addSubview(below)
        below.grow(from: field)
        #expect(below.growsFrom == CGPoint(x: 0.25, y: 0))
        // No room below, so above: arrow out of its bottom.
        let above = FloatingPanelView(frame: NSRect(x: 40, y: -64, width: 240, height: 100))
        host.addSubview(above)
        above.grow(from: field)
        #expect(above.growsFrom.y == 1)
    }

    /// The house curves' speed, read where they are: the ease-out opens at about four times its average speed and
    /// comes to rest; halfway through its time it's well under average.
    @Test func aCurvesSpeedIsReadWhereItIs() {
        let (x1, y1, _, _) = Motion.controlPoints(Motion.easeOut)
        #expect(abs(Double(Motion.slope(of: Motion.easeOut, at: 0)) - y1 / x1) < 0.01)
        #expect(Motion.slope(of: Motion.easeOut, at: 1) < 0.01)
        #expect(Motion.slope(of: Motion.easeOut, at: 0.5) < 1)
        #expect(abs(Motion.slope(of: CAMediaTimingFunction(name: .linear), at: 0.37) - 1) < 0.001)
        // Speed through the way, per second: the curve's slope over its time; nothing once it's done or before it starts.
        let glide = CABasicAnimation(keyPath: "transform.translation.x")
        glide.duration = 0.2
        glide.timingFunction = Motion.easeOut
        #expect(abs(Motion.progressRate(of: glide, at: 0.05) - Motion.slope(of: Motion.easeOut, at: 0.25) / 0.2) < 0.001)
        #expect(Motion.progressRate(of: glide, at: 0.2) == 0)
        #expect(Motion.progressRate(of: glide, at: 0) == 0)
    }

    /// A spring let go from rest and one already moving: their speed through the way matches what they're known to do.
    @Test func aSpringsSpeedIsReadWhereItIs() {
        let spring = CASpringAnimation(perceptualDuration: 0.3, bounce: 0)
        // At its start it goes at the speed it was given, and comes to rest as it settles.
        let given: CGFloat = 4
        let start = Motion.springRate(mass: spring.mass, stiffness: spring.stiffness, damping: spring.damping, initialVelocity: given, at: 1e-6)
        #expect(abs(start - given) < 0.01)
        let late = Motion.springRate(mass: spring.mass, stiffness: spring.stiffness, damping: spring.damping, initialVelocity: 0, at: spring.settlingDuration)
        #expect(abs(late) < 0.05)
        // From rest it speeds up first: faster a little way in than at the start.
        let early = Motion.springRate(mass: spring.mass, stiffness: spring.stiffness, damping: spring.damping, initialVelocity: 0, at: 0.03)
        #expect(early > 0.5)
        // A bouncy one goes back the other way for a moment as it swings past.
        let bouncy = CASpringAnimation(perceptualDuration: 0.3, bounce: 0.4)
        let rates = stride(from: 0.0, to: bouncy.settlingDuration, by: 0.005).map {
            Motion.springRate(mass: bouncy.mass, stiffness: bouncy.stiffness, damping: bouncy.damping, initialVelocity: 0, at: $0)
        }
        #expect(rates.contains { $0 < -0.1 })
        // An overdamped one never does.
        let rates2 = stride(from: 0.0, to: 1.0, by: 0.005).map {
            Motion.springRate(mass: 1, stiffness: 100, damping: 40, initialVelocity: 0, at: $0)
        }
        #expect(rates2.allSatisfy { $0 >= -1e-6 })
    }

    /// From rest a glide is its role's curve and lands on time. Turned mid-way, it's a spring with no bounce set off at
    /// the speed it had, whichever way that was, and never faster toward its place than the spring's own pace, so it
    /// can't run past it.
    @Test func aTurnedMoveCarriesOnAtItsSpeed() {
        let duration = 0.16
        let still = Motion.carryingOn("transform.translation.x", from: CGFloat(40), distance: 40, velocity: 0,
                                      duration: duration, timing: Motion.easeOut)
        #expect(!(still is CASpringAnimation) && still.timingFunction === Motion.easeOut && still.duration == duration)
        #expect(still.keyPath == "transform.translation.x")
        // Heading on at 250 pt/s with 40 pt to go: 6.25 ways a second, whichever side the offset is on.
        for (offset, speed) in [(CGFloat(40), CGFloat(-250)), (-40, 250)] {
            let on = Motion.carryingOn("transform.translation.x", from: offset, distance: offset, velocity: speed,
                                       duration: duration, timing: Motion.easeOut)
            guard let spring = on as? CASpringAnimation else { Issue.record("not a spring"); continue }
            #expect(abs(spring.initialVelocity - 6.25) < 0.001)
            #expect(spring.duration == spring.settlingDuration)
        }
        // Barely moving, near the end of its last move: still a spring, which gets going at the curve's pace rather
        // than creeping off.
        let slow = Motion.carryingOn("transform.translation.x", from: CGFloat(40), distance: 40, velocity: -1,
                                     duration: duration, timing: Motion.easeOut)
        #expect(slow is CASpringAnimation)
        // Far faster than that: held to the spring's own pace, so it can't run past its place.
        let fast = Motion.carryingOn("transform.translation.x", from: CGFloat(40), distance: 40, velocity: -10_000,
                                     duration: duration, timing: Motion.easeOut)
        if let spring = fast as? CASpringAnimation {
            #expect(abs(spring.initialVelocity - (spring.stiffness / spring.mass).squareRoot()) < 0.001)
        } else {
            Issue.record("not a spring")
        }
    }

    /// Heading away, Core Animation's curves would hold it still at its start; the spring, set off the way it was
    /// going, carries it on a little and comes round without passing its place.
    @Test func aMoveTurnedRoundComesRoundOnASpring() {
        let duration = 0.16
        let round = Motion.carryingOn("transform.translation.x", from: CGFloat(40), distance: 40, velocity: 1_000,
                                      duration: duration, timing: Motion.easeOut)
        guard let spring = round as? CASpringAnimation else { Issue.record("not a spring"); return }
        // Set off the way it was going (away: negative, in whole ways per second), and critically damped.
        #expect(abs(spring.initialVelocity + 25) < 0.001)
        #expect(abs(spring.damping - 2 * (spring.stiffness * spring.mass).squareRoot()) < 0.01)
        // It goes on a little, turns, and never passes its place on the way in: what's left of the way stays above 0.
        var left = 1.0, furthest = 1.0
        for step in 0..<Int(spring.settlingDuration / 0.001) {
            // Each millisecond's speed read at its middle, so the sum follows the spring rather than drifting off it.
            let rate = Motion.springRate(mass: spring.mass, stiffness: spring.stiffness, damping: spring.damping,
                                         initialVelocity: spring.initialVelocity, at: (Double(step) + 0.5) * 0.001)
            left -= Double(rate) * 0.001
            furthest = max(furthest, left)
            #expect(left > -0.005)
        }
        #expect(furthest > 1 && furthest < 1.25)
    }

    /// The spring that turns a move round gets nine tenths of the way at about the moment the house ease-out does
    /// over the same role, so a turned move doesn't trail behind one that wasn't.
    @Test func theTurningSpringKeepsPaceWithTheCurve() {
        let duration = Motion.selection
        let (x1, y1, x2, y2) = Motion.controlPoints(Motion.easeOut)
        func bezier(_ s: Double, _ a: Double, _ b: Double) -> Double { 3 * (1 - s) * (1 - s) * s * a + 3 * (1 - s) * s * s * b + s * s * s }
        // The ease-out's time at nine tenths: the parameter where its value is 0.9, then its time there.
        var low = 0.0, high = 1.0
        for _ in 0..<50 { let s = (low + high) / 2; if bezier(s, y1, y2) < 0.9 { low = s } else { high = s } }
        let curveTime = bezier(low, x1, x2) * duration
        let spring = CASpringAnimation(perceptualDuration: duration * Motion.springShare, bounce: 0)
        let omega = Double((spring.stiffness / spring.mass).squareRoot())
        // From rest, critically damped: what's left is (1 + ωt)e^(−ωt); a tenth is left at ωt ≈ 3.89.
        var t = 0.0
        while (1 + omega * t) * exp(-omega * t) > 0.1 { t += 0.0005 }
        #expect(abs(t - curveTime) / curveTime < 0.1)
        // And at the last hundredth.
        low = 0; high = 1
        for _ in 0..<50 { let s = (low + high) / 2; if bezier(s, y1, y2) < 0.99 { low = s } else { high = s } }
        let curveEnd = bezier(low, x1, x2) * duration
        t = 0
        while (1 + omega * t) * exp(-omega * t) > 0.01 { t += 0.0005 }
        #expect(abs(t - curveEnd) / curveEnd < 0.1)
        // And it answers as quickly: after one frame at 60 Hz it's most of as far along as the curve.
        let frame = 1.0 / 60
        low = 0; high = 1
        for _ in 0..<50 { let s = (low + high) / 2; if bezier(s, x1, x2) < frame / duration { low = s } else { high = s } }
        let curveFirst = bezier(low, y1, y2)
        let springFirst = 1 - (1 + omega * frame) * exp(-omega * frame)
        #expect(springFirst > curveFirst * 0.75)
    }

    // MARK: The command bar's list resizing (`FloatingPanelView.resize`)

    /// A panel in a window off to the side of the screen, so what it draws is committed and can be read back as drawn.
    @MainActor private func panelOnScreen(_ frame: NSRect) -> (FloatingPanelView, NSWindow) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.setFrameOrigin(NSPoint(x: -6000, y: 200))
        let host = FlippedView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        host.wantsLayer = true
        window.contentView = host
        let panel = FloatingPanelView(frame: frame)
        host.addSubview(panel)
        window.orderFrontRegardless()
        panel.layoutSubtreeIfNeeded()
        return (panel, window)
    }

    /// Pastemind's spring for a response: critically damped, ω = 2π / response.
    private func pastemind(_ response: Double) -> (stiffness: CGFloat, damping: CGFloat) {
        let omega = 2 * Double.pi / response
        return (CGFloat(omega * omega), CGFloat(2 * omega))
    }

    /// The list growing to fit what's found: the frame is there at once, for layout and clicks, and the edges go there
    /// on Pastemind's growing spring from where they're drawn. Turned back mid-way to fewer rows, they carry on from where
    /// they're drawn on its shrinking spring, at the speed they had, and once there nothing is left moving or held.
    @MainActor @Test func aListResizesOnPastemindsSpringsFromWhereItsDrawn() async throws {
        let (panel, window) = panelOnScreen(NSRect(x: 80, y: 60, width: 640, height: 56))
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(50))
        let surface = try #require(panel.subviews.first { $0.layer?.zPosition == 1 })
        let material = try #require(panel.subviews.first { $0 is NSVisualEffectView })
        let tall = NSRect(x: 80, y: 60, width: 640, height: 400)
        panel.resize(to: tall)
        #expect(panel.frame == tall && surface.frame.size == tall.size)
        let grow = try #require(surface.layer?.animation(forKey: "resize.size") as? CASpringAnimation)
        #expect((grow.fromValue as? NSValue)?.sizeValue == NSSize(width: 640, height: 56))
        #expect((grow.toValue as? NSValue)?.sizeValue == tall.size)
        #expect(grow.mass == 1 && abs(grow.stiffness - pastemind(0.2).stiffness) < 0.01 && abs(grow.damping - pastemind(0.2).damping) < 0.01)
        #expect(grow.initialVelocity == 0 && grow.duration == grow.settlingDuration)
        #expect(grow.preferredFrameRateRange.preferred == 120)
        // The material clips with it, and the shadow follows; what's under the edges is laid out for the whole way.
        #expect(material.layer?.animation(forKey: "resize.size") != nil)
        #expect(panel.layer?.animation(forKey: "resize.shadow") != nil)
        #expect(material.frame.size == tall.size)
        // Partway: drawn between where it set off and where it's going.
        try await Task.sleep(for: .milliseconds(80))
        let drawn = panel.debugDrawnSize.height
        #expect(drawn > 56 && drawn < 400)
        let short = NSRect(x: 80, y: 60, width: 640, height: 56)
        panel.resize(to: short)
        #expect(panel.frame == short)
        let shrink = try #require(surface.layer?.animation(forKey: "resize.size") as? CASpringAnimation)
        let from = try #require((shrink.fromValue as? NSValue)?.sizeValue.height)
        #expect(abs(from - drawn) < 8)
        #expect(abs(shrink.stiffness - pastemind(0.22).stiffness) < 0.01)
        // Still growing as it turned: it carries on a little the way it was going before it comes round.
        #expect(shrink.initialVelocity < 0)
        // The material stays laid out taller than it's drawn, as far as the edge carries on before it comes round, so
        // the edge never finds it short.
        #expect(material.frame.height > from)
        try await Task.sleep(for: .milliseconds(900))
        #expect(surface.layer?.animation(forKey: "resize.size") == nil)
        #expect(material.layer?.animation(forKey: "resize.size") == nil)
        #expect(material.frame == panel.bounds)
        #expect(abs(panel.debugDrawnSize.height - 56) < 0.5)
    }

    /// Opening from a field into a wider list, its left edge moving too (the address on the window's right): the
    /// rounded edges, corners and shadow set off from where the field was drawn and go together.
    @MainActor @Test func aFieldOpensIntoItsListFromWhereItWas() async throws {
        let (panel, window) = panelOnScreen(NSRect(x: 300, y: 60, width: 200, height: 30))
        defer { window.close() }
        // A capsule while it's a field, the panel's corners with its list.
        panel.onLayout = { [weak panel] in
            guard let panel else { return }
            panel.radius = panel.bounds.height > 30 ? Tokens.Radius.panel : 15
        }
        panel.needsLayout = true
        panel.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(50))
        let surface = try #require(panel.subviews.first { $0.layer?.zPosition == 1 })
        let open = NSRect(x: 200, y: 60, width: 448, height: 300)
        panel.resize(to: open)
        #expect(panel.frame == open)
        let move = try #require(surface.layer?.animation(forKey: "resize.offset") as? CASpringAnimation)
        #expect(move.isAdditive && (move.fromValue as? NSValue)?.pointValue == NSPoint(x: 100, y: 0))
        let corners = try #require(surface.layer?.animation(forKey: "resize.radius") as? CASpringAnimation)
        #expect(corners.fromValue as? CGFloat == 15 && corners.toValue as? CGFloat == Tokens.Radius.panel)
        let shadow = try #require(panel.layer?.animation(forKey: "resize.shadow") as? CASpringAnimation)
        #expect((shadow.fromValue as! CGPath).boundingBoxOfPath == CGRect(x: 100, y: 0, width: 200, height: 30))
        #expect((shadow.toValue as! CGPath).boundingBoxOfPath == CGRect(x: 0, y: 0, width: 448, height: 300))
        // Every part on the same spring, so they stay together.
        for key in ["resize.size", "resize.offset", "resize.radius"] {
            let part = try #require(surface.layer?.animation(forKey: key) as? CASpringAnimation)
            #expect(part.stiffness == shadow.stiffness && part.initialVelocity == shadow.initialVelocity)
        }
    }

    /// Sized again by something else mid-resize (the window got smaller), it's simply that size: nothing left moving,
    /// nothing laid out larger than it.
    @MainActor @Test func aResizeGivesWayToAFrameSetOutright() async throws {
        let (panel, window) = panelOnScreen(NSRect(x: 80, y: 60, width: 640, height: 56))
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(50))
        let surface = try #require(panel.subviews.first { $0.layer?.zPosition == 1 })
        let material = try #require(panel.subviews.first { $0 is NSVisualEffectView })
        panel.resize(to: NSRect(x: 80, y: 60, width: 640, height: 400))
        panel.frame = NSRect(x: 80, y: 60, width: 640, height: 200)
        panel.layoutSubtreeIfNeeded()
        #expect(surface.layer?.animation(forKey: "resize.size") == nil)
        #expect(material.layer?.animation(forKey: "resize.size") == nil)
        #expect(panel.layer?.animation(forKey: "resize.shadow") == nil)
        #expect(material.frame == panel.bounds)
    }

    /// Asked again to go where it's going (a letter that finds as many rows): nothing is laid out again, and a resize
    /// under way carries on untouched rather than setting off afresh.
    @MainActor @Test func aListAskedForTheSameSizeCarriesOn() async throws {
        let (panel, window) = panelOnScreen(NSRect(x: 80, y: 60, width: 640, height: 56))
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(50))
        let surface = try #require(panel.subviews.first { $0.layer?.zPosition == 1 })
        panel.resize(to: panel.frame)
        #expect(!panel.needsLayout)
        #expect(surface.layer?.animation(forKey: "resize.size") == nil)
        let tall = NSRect(x: 80, y: 60, width: 640, height: 400)
        panel.resize(to: tall)
        CATransaction.flush()
        try await Task.sleep(for: .milliseconds(40))
        let running = try #require(surface.layer?.animation(forKey: "resize.size") as? CASpringAnimation)
        panel.resize(to: tall)
        #expect(!panel.needsLayout)
        let after = try #require(surface.layer?.animation(forKey: "resize.size") as? CASpringAnimation)
        #expect(after.beginTime == running.beginTime && after.fromValue as? NSValue == running.fromValue as? NSValue)
    }

    // MARK: The Desk's cards reflowing as you search (`DeskController.glide`)

    /// A card in a window off to the side of the screen, laid out at `frame` in a flipped canvas, as the Desk's are.
    @MainActor private func cardOnScreen(_ frame: NSRect) -> (NSView, NSWindow) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.setFrameOrigin(NSPoint(x: -6000, y: 200))
        let canvas = FlippedView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        canvas.wantsLayer = true
        window.contentView = canvas
        let card = NSView(frame: frame)
        card.wantsLayer = true
        canvas.addSubview(card)
        window.orderFrontRegardless()
        return (card, window)
    }

    /// Fewer tabs match and a card grows into its new place: laid out there at once, drawn going there from where it
    /// was on Pastemind's results spring, its edges, width and height each on their own spring set off together, so
    /// partway it's drawn scaled from its corner and moved as one rectangle.
    @MainActor @Test func aDeskCardGrowsIntoItsPlaceOnPastemindsSpring() async throws {
        let small = NSRect(x: 100, y: 100, width: 200, height: 150), big = NSRect(x: 40, y: 60, width: 300, height: 225)
        let (card, window) = cardOnScreen(small)
        defer { window.close() }
        let layer = try #require(card.layer)
        card.frame = big
        DeskController.glide(layer, over: big, from: small, to: big, speed: [0, 0, 0, 0], response: Motion.resultsGrow)
        let parts: [(String, CGFloat, CGFloat)] = [("transform.translation.x", 60, 0), ("transform.translation.y", 40, 0),
                                                   ("transform.scale.x", 200.0 / 300, 1), ("transform.scale.y", 150.0 / 225, 1)]
        for (i, (key, from, to)) in parts.enumerated() {
            let spring = try #require(layer.animation(forKey: "reflow.\(i)") as? CASpringAnimation)
            #expect(spring.keyPath == key)
            #expect(abs((spring.fromValue as? CGFloat ?? .nan) - from) < 0.0001 && spring.toValue as? CGFloat == to)
            #expect(spring.mass == 1 && abs(spring.stiffness - pastemind(0.2).stiffness) < 0.01 && abs(spring.damping - pastemind(0.2).damping) < 0.01)
            #expect(spring.initialVelocity == 0 && spring.duration == spring.settlingDuration)
            #expect(spring.preferredFrameRateRange.preferred == 120)
        }
        try await Task.sleep(for: .milliseconds(60))
        let drawn = try #require(layer.presentation()?.frame)
        let progress = [(drawn.minX - small.minX) / (big.minX - small.minX), (drawn.minY - small.minY) / (big.minY - small.minY),
                        (drawn.width - small.width) / (big.width - small.width), (drawn.height - small.height) / (big.height - small.height)]
        #expect(progress.allSatisfy { $0 > 0.05 && $0 < 0.995 })
        #expect(progress.allSatisfy { abs($0 - progress[0]) < 0.01 })
        try await Task.sleep(for: .milliseconds(500))
        #expect((0..<4).allSatisfy { layer.animation(forKey: "reflow.\($0)") == nil })
        #expect(layer.presentation()?.frame == big)
    }

    /// The next letter turns a card mid-way (more match again, it heads back smaller): it sets off from where it's
    /// drawn at the speed each edge has, so it carries on a little the way it was going before it comes round, never
    /// jumping or stopping dead; once there, nothing is left moving.
    @MainActor @Test func aDeskCardTurnedMidwayCarriesItsSpeed() async throws {
        let small = NSRect(x: 100, y: 100, width: 200, height: 150), big = NSRect(x: 40, y: 60, width: 300, height: 225)
        let (card, window) = cardOnScreen(small)
        defer { window.close() }
        let layer = try #require(card.layer)
        card.frame = big
        DeskController.glide(layer, over: big, from: small, to: big, speed: [0, 0, 0, 0], response: Motion.resultsGrow)
        CATransaction.flush()
        try await Task.sleep(for: .milliseconds(50))
        let shown = try #require(layer.presentation()?.frame), turned = CACurrentMediaTime()
        let speed = DeskController.reflowSpeed(of: layer, over: big)
        // Mid-way it's moving left and up, and getting wider and taller.
        #expect(speed[0] < -50 && speed[1] < -50 && speed[2] > 50 && speed[3] > 50)
        card.frame = small
        DeskController.glide(layer, over: small, from: shown, to: small, speed: speed, response: Motion.resultsShrink)
        let edges = [shown.minX, shown.minY, shown.width, shown.height], back = [small.minX, small.minY, small.width, small.height]
        let units: [CGFloat] = [1, 1, small.width, small.height]
        for i in 0..<4 {
            let spring = try #require(layer.animation(forKey: "reflow.\(i)") as? CASpringAnimation)
            #expect(abs(spring.stiffness - pastemind(0.22).stiffness) < 0.01)
            // From where it's drawn, at the speed it has, still heading away from where it now goes.
            let from = try #require(spring.fromValue as? CGFloat)
            let base: CGFloat = i < 2 ? (i == 0 ? small.minX : small.minY) : 0
            #expect(abs(from * units[i] + base - edges[i]) < 0.01)
            #expect(spring.initialVelocity < 0)
            #expect(abs(spring.initialVelocity * (back[i] - edges[i]) - speed[i]) < 0.01)
        }
        // Read back once it's under way, the speed is the one it had.
        CATransaction.flush()
        let carried = DeskController.reflowSpeed(of: layer, over: small)
        #expect(zip(carried, speed).allSatisfy { abs($0 - $1) < max(30, abs($1) * 0.15) })
        // A frame on, it's moved on from where it was drawn no further than its speed took it: no jump.
        try await Task.sleep(for: .milliseconds(8))
        let next = try #require(layer.presentation()?.frame), since = CACurrentMediaTime() - turned
        #expect(abs(next.minX - shown.minX) <= abs(speed[0]) * since + 1)
        #expect(abs(next.width - shown.width) <= abs(speed[2]) * since + 1)
        try await Task.sleep(for: .milliseconds(700))
        #expect((0..<4).allSatisfy { layer.animation(forKey: "reflow.\($0)") == nil })
        #expect(layer.presentation()?.frame == small)
    }

    /// A space's heading only moves: its count changes its width as you type, and stretched to fit, its words smeared.
    @MainActor @Test func aDeskHeadingMovesWithoutStretching() async throws {
        let (heading, window) = cardOnScreen(NSRect(x: 40, y: 200, width: 120, height: 32))
        defer { window.close() }
        let layer = try #require(heading.layer)
        let to = NSRect(x: 40, y: 80, width: 160, height: 32)
        heading.frame = to
        DeskController.glide(layer, over: to, from: NSRect(x: 40, y: 200, width: 120, height: 32), to: to, speed: [0, 0, 0, 0],
                             response: Motion.resultsGrow, scales: false)
        #expect(layer.animation(forKey: "reflow.1") != nil)
        #expect(layer.animation(forKey: "reflow.0") == nil && layer.animation(forKey: "reflow.2") == nil && layer.animation(forKey: "reflow.3") == nil)
    }

    // MARK: A landing after a swipe

    /// How fast the slide goes at its quickest, in points a second, for what `Motion.landing` hands the slide.
    @MainActor private func quickest(_ offset: CGFloat, _ velocity: CGFloat, width: CGFloat) -> (peak: Double, duration: TimeInterval) {
        let (curve, carried) = Motion.landing(fromOffsetX: offset, velocity: velocity, width: width)
        let spring = CASpringAnimation(perceptualDuration: curve.duration, bounce: 0)
        let omega = (spring.stiffness / spring.mass).squareRoot()
        let toward = min(Double(-carried / offset), omega)
        return (Motion.springPeak(omega: omega, toward: toward) * Double(abs(offset)), curve.duration)
    }

    @MainActor @Test func aHardFlickAcrossTheWholeWidthLandsNoFasterThanTheTopSpeed() {
        let width: CGFloat = 325
        let top = Double(Motion.landingTopSpeed * width)
        for velocity: CGFloat in [-300, -1500, -6000, -30000] {
            let (peak, duration) = quickest(width, velocity, width: width)
            #expect(peak <= top * 1.001, "flick \(velocity): \(peak) > \(top)")
            // Across the whole width it takes about as long as a switch of its own, not 0.16 s.
            #expect(duration > Motion.swipeSettle.duration * 1.5)
        }
        // Either way, the same way home: the one to the right, the other to the left.
        let (peak, _) = quickest(-width, 30000, width: width)
        #expect(peak <= top * 1.001)
    }

    @MainActor @Test func aShortLandingKeepsItsCurveAndTheFingersSpeedWithinTheTopSpeed() {
        let width: CGFloat = 325
        // 60 points to go at 500 a second: well within the top speed, so nothing changes.
        let (curve, carried) = Motion.landing(fromOffsetX: 60, velocity: -500, width: width)
        #expect(curve.duration == Motion.swipeSettle.duration && abs(carried + 500) < 0.01)
        // The same distance thrown hard: the speed is held to the top, the curve as it was.
        let (hardCurve, hard) = Motion.landing(fromOffsetX: 60, velocity: -20000, width: width)
        #expect(hardCurve.duration == Motion.swipeSettle.duration)
        #expect(abs(Double(hard)) <= Double(Motion.landingTopSpeed * width) + 1 && hard < 0)
        let (peak, _) = quickest(60, -20000, width: width)
        #expect(peak <= Double(Motion.landingTopSpeed * width) * 1.001)
    }

    @MainActor @Test func aLandingKeepsAnyWayAwaySpeedAndNeverMovesFasterThanTheTopSpeedAtAnyDistance() {
        let width: CGFloat = 325
        let top = Double(Motion.landingTopSpeed * width)
        for distance: CGFloat in [20, 60, 120, 200, 260, 325] {
            for velocity: CGFloat in [0, -400, -3000, -50000] {
                let (peak, _) = quickest(distance, velocity, width: width)
                #expect(peak <= top * 1.001, "\(distance) at \(velocity)")
            }
        }
        // Moving away from home when let go: nothing carried toward it beyond what the spring starts at.
        let (_, away) = Motion.landing(fromOffsetX: 100, velocity: 400, width: width)
        #expect(abs(away - 400) < 0.01)
    }

    @Test func aSpringsQuickestMomentIsWhereItsFormulaSaysItIs() {
        // From rest, a critically damped spring goes fastest at omega / e; thrown past half of omega, at the start.
        #expect(abs(Motion.springPeak(omega: 20, toward: 0) - 20 / M_E) < 1e-9)
        #expect(Motion.springPeak(omega: 20, toward: 15) == 15)
        #expect(Motion.springPeak(omega: 20, toward: 10) == 10)
    }
}
