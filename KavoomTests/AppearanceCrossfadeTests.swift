import AppKit
import Testing
@testable import Kavoom

/// The window going from light to dark or back (`AppearanceCrossfade`): its picture holds until the change is made
/// and its pages have drawn it, never longer than it may, and a switch coming over it keeps or replaces it.
struct AppearanceCrossfadeTests {
    typealias Hold = AppearanceCrossfade.Hold

    /// Two pages, kept for as long as the test runs so they're told apart.
    private let pages = (NSObject(), NSObject())
    private var page: ObjectIdentifier { ObjectIdentifier(pages.0) }
    private var other: ObjectIdentifier { ObjectIdentifier(pages.1) }

    @Test func itHoldsUntilTheChangeIsMadeAndItsPagesHaveDrawnIt() {
        var hold = Hold(started: 0)
        // Laid over the window, before the change: nothing to fade to yet.
        #expect(!hold.fades(at: 0.01))
        hold.pending.insert(page)
        hold.awaitsChange = false
        // Made, but dark pages haven't told the page yet.
        #expect(!hold.fades(at: 0.02))
        hold.took(page)
        #expect(hold.pending.isEmpty && hold.drawing[page] == 1)
        #expect(!hold.fades(at: 0.03))
        hold.drew(page)
        #expect(hold.fades(at: 0.04))
    }

    @Test func aPageDrawingTwiceIsWaitedForTwice() {
        var hold = Hold(started: 0)
        hold.awaitsChange = false
        hold.draws(page)
        hold.took(page)
        hold.draws(other)
        hold.drew(page)
        #expect(!hold.fades(at: 0.01))
        hold.drew(other)
        #expect(!hold.fades(at: 0.01))
        hold.drew(page)
        #expect(hold.drawing.isEmpty && hold.fades(at: 0.01))
        // A page done more often than it was waited for doesn't count against another.
        hold.draws(other)
        hold.drew(page)
        #expect(hold.drawing[other] == 1)
    }

    @Test func itNeverHoldsLongerThanItMay() {
        var hold = Hold(started: 10)
        hold.pending.insert(page)
        #expect(!hold.fades(at: 10 + Tokens.Motion.appearanceHold / 2))
        #expect(hold.fades(at: 10 + Tokens.Motion.appearanceHold))
        // Not so long the window seems stuck, nor so short a page restyling is seen.
        #expect(Tokens.Motion.appearanceHold >= 0.2 && Tokens.Motion.appearanceHold <= 0.4)
    }

    @Test func aFadingPictureIsReplacedAndAHoldingOneKept() {
        var hold = Hold(started: 0)
        #expect(!Hold.keepsPicture(nil))
        #expect(Hold.keepsPicture(hold))
        hold.phase = .fading
        #expect(!Hold.keepsPicture(hold))
        // Fading already, it isn't faded again.
        hold.awaitsChange = false
        #expect(!hold.fades(at: 100))
    }

    @Test func itFadesAsTheWholeWindowChangingDoes() {
        let fade = Tokens.Motion.appearanceFade
        #expect(fade.duration == (Tokens.Motion.reduceMotion ? Tokens.Motion.crossfade : Tokens.Motion.large))
        #expect(fade.timing === Tokens.Motion.easeOut)
        #expect(fade.bounce == nil)
        #if DEBUG
        let was = Tokens.Motion.debugReduceMotion
        Tokens.Motion.debugReduceMotion = true
        #expect(Tokens.Motion.appearanceFade.duration == Tokens.Motion.crossfade)
        Tokens.Motion.debugReduceMotion = was
        #endif
    }
}
