import AppKit
import Testing
@testable import Kavoom

/// The mini player's sound and Repeat: Repeat in the card's bottom left, the speaker in its bottom right with the
/// volume rising out of it, the time line between them.
@MainActor
struct MiniPlayerSoundTests {
    private func card(_ size: NSSize = NSSize(width: 480, height: 270)) -> MiniPlayerView {
        let card = MiniPlayerView(frame: NSRect(origin: .zero, size: size))
        card.layoutSubtreeIfNeeded()
        return card
    }

    private func video(volume: Double = 1, muted: Bool = false, loops: Bool = false, duration: Double? = 60) -> PageVideo {
        PageVideo(index: 0, rect: CGRect(x: 0, y: 0, width: 640, height: 360), natural: CGSize(width: 1280, height: 720), isPlaying: true,
                  isMuted: muted, volume: volume, loops: loops, duration: duration)
    }

    private func frame(_ key: String, of card: MiniPlayerView) throws -> NSRect {
        NSRectFromString(try #require(card.debugBottomRow[key] as? String))
    }

    @Test func thePageSaysItsVolume() {
        #expect(PageVideo(["i": 0, "vol": 0.4] as [String: Any])?.volume == 0.4)
        // Before the page has said it: as loud as it goes.
        #expect(PageVideo(["i": 0])?.volume == 1)
        #expect(PageVideo(["i": 0, "vol": 3] as [String: Any])?.volume == 1)
    }

    @Test func repeatAtTheLeftTheSpeakerAtTheRightTheTimeLineBetween() throws {
        let card = card()
        card.update(video())
        card.layoutSubtreeIfNeeded()
        let pad = MiniPlayerView.controlsInset, side = MiniPlayerView.topSide
        let repeatFrame = try frame("repeatFrame", of: card), volume = try frame("volumeFrame", of: card), line = try frame("lineFrame", of: card)
        #expect(repeatFrame == NSRect(x: pad, y: 270 - pad - side, width: side, height: side))
        // The volume's view rises from the speaker in the right corner, as tall as the open pill.
        #expect(volume.maxX == 480 - pad && volume.maxY == 270 - pad && volume.width == side)
        #expect(volume.height == MiniPlayerVolume.openHeight)
        #expect(line.minX == repeatFrame.maxX + Tokens.Space.x1 && line.maxX == volume.minX - Tokens.Space.x1)
        #expect(abs(line.midY - repeatFrame.midY) <= 0.5)
    }

    /// On a short card it rises only as far as the top row.
    @Test func theVolumeKeepsUnderTheTopRow() throws {
        let card = card(NSSize(width: 285, height: 119))
        card.update(video())
        card.layoutSubtreeIfNeeded()
        let volume = try frame("volumeFrame", of: card)
        #expect(volume.minY >= MiniPlayerView.controlsInset + MiniPlayerView.topSide + Tokens.Space.x2)
        #expect(volume.maxY == 119 - MiniPlayerView.controlsInset)
        #expect(volume.height < MiniPlayerVolume.openHeight)
    }

    @Test func theVolumeRisesOutOfTheSpeaker() {
        let side = MiniPlayerView.topSide, height = MiniPlayerVolume.openHeight
        let volume = MiniPlayerVolume(frame: NSRect(x: 0, y: 0, width: side, height: height))
        // In the card's controls, whose y runs down: where a press is given in.
        let controls = Flipped(frame: volume.frame)
        controls.addSubview(volume)
        volume.layoutSubtreeIfNeeded()
        // Closed, only the speaker, at its foot.
        #expect(volume.speaker.frame == NSRect(x: 0, y: height - side, width: side, height: side))
        #expect(volume.shownRect == volume.speaker.frame)
        #expect(volume.line.alphaValue == 0)
        #expect(volume.line.isVertical)
        let above = NSPoint(x: side / 2, y: 20)
        #expect(volume.hitTest(above) !== volume.line)
        volume.setOpen(true, animated: false)
        #expect(volume.shownRect == volume.bounds)
        #expect(volume.line.alphaValue == 1)
        // A press anywhere over the speaker is on the line; the speaker stays where it was.
        #expect(volume.hitTest(above) === volume.line)
        #expect(volume.speaker.frame == NSRect(x: 0, y: height - side, width: side, height: side))
        volume.setOpen(false, animated: false)
        #expect(volume.hitTest(above) !== volume.line)
    }

    @Test func aLiveStreamHasNoRepeat() {
        let card = card()
        card.update(video(duration: nil))
        #expect(card.debugBottomRow["repeatShown"] as? Bool == false)
        card.update(video(loops: true))
        #expect(card.debugBottomRow["repeatShown"] as? Bool == true)
        #expect(card.debugBottomRow["repeat"] as? Bool == true)
    }

    @Test func repeatShowsAtOnce() {
        let card = card()
        card.update(video())
        var asked: [Bool] = []
        card.onRepeat = { asked.append($0) }
        card.debugPress("repeat")
        #expect(card.debugBottomRow["repeat"] as? Bool == true)
        card.debugPress("repeat")
        #expect(card.debugBottomRow["repeat"] as? Bool == false)
        #expect(asked == [true, false])
    }

    @Test func theSpeakerShowsWhatsHeard() {
        let card = card()
        card.update(video(volume: 0.5))
        #expect(!card.isSilent)
        #expect(card.debugBottomRow["volume"] as? Double == 0.5)
        #expect(card.debugBottomRow["speaker"] as? String == MiniPlayerVolume.muteName)
        // The tab muted: nothing heard, the line at none.
        card.soundMuted = true
        #expect(card.isSilent)
        #expect(card.debugBottomRow["volume"] as? Double == 0)
        #expect(card.debugBottomRow["speaker"] as? String == MiniPlayerVolume.unmuteName)
        card.soundMuted = false
        #expect(card.debugBottomRow["volume"] as? Double == 0.5)
        // The video muted itself, or turned all the way down.
        card.update(video(volume: 0.5, muted: true))
        #expect(card.isSilent)
        card.update(video(volume: 0))
        #expect(card.isSilent)
    }

    @Test func theArrowsStepTheVolumeAndOpenIt() {
        let card = card()
        card.update(video(volume: 0.5))
        var asked: [(level: Double, done: Bool)] = []
        card.onVolume = { asked.append(($0, $1)) }
        card.debugPress("volup")
        #expect(card.isVolumeOpen)
        card.debugPress("voldown")
        card.debugPress("voldown")
        #expect(asked.map { ($0.level * 10).rounded() / 10 } == [0.6, 0.5, 0.4])
        #expect(asked.allSatisfy { $0.done })
        // Never past none or all of it.
        for _ in 0..<8 { card.debugPress("voldown") }
        #expect(asked.last?.level == 0)
        #expect(card.isSilent)
    }

    /// Dragged, it's heard as it goes; let go, it's sent once more, done.
    @Test func theVolumeLineIsHeardAsItsDragged() {
        let card = card()
        card.update(video(volume: 0.5))
        var asked: [(level: Double, done: Bool)] = []
        card.onVolume = { asked.append(($0, $1)) }
        card.debugVolume("0.2")
        #expect(asked.map { $0.done } == [false, true])
        #expect(asked.last?.level == 0.2)
        #expect(card.debugBottomRow["volume"] as? Double == 0.2)
    }

    private final class Flipped: NSView {
        override var isFlipped: Bool { true }
    }

    /// A switch over the video that's on keeps its plate, stronger under the pointer.
    @Test func aSwitchThatsOnKeepsItsPlate() {
        let button = MiniPlayerView.overlayButton("repeat", side: 28, glyph: 13, tip: MiniPlayerView.repeatName)
        #expect(button.layer?.backgroundColor == nil)
        button.isSelected = true
        #expect(button.layer?.backgroundColor == Tokens.Color.mediaOn.cgColor)
        button.isHovered = true
        #expect(button.layer?.backgroundColor == Tokens.Color.mediaOnHover.cgColor)
        button.isSelected = false
        #expect(button.layer?.backgroundColor == Tokens.Color.mediaHover.cgColor)
    }
}

/// A pinch on the mini player is its own wherever AppKit sent it: AppKit sends one only to the key window of the app in
/// front, where the card's panel often isn't (Kavoom behind another app, the card come under a pointer that hadn't moved).
struct MiniPlayerPinchTests {
    private let panel = 41, catcher = 42, elsewhere = 7

    @Test func aPinchOnTheCardIsItsOwnWhereverItWasSent() {
        #expect(MiniPlayerView.takesPinch(phase: .began, pinching: false, under: panel, panel: panel, catcher: nil))
        // Arriving already under way (its start went elsewhere): still the card's.
        #expect(MiniPlayerView.takesPinch(phase: .changed, pinching: false, under: panel, panel: panel, catcher: nil))
        // Over another window, it's that window's.
        #expect(!MiniPlayerView.takesPinch(phase: .began, pinching: false, under: elsewhere, panel: panel, catcher: nil))
        #expect(!MiniPlayerView.takesPinch(phase: .changed, pinching: false, under: elsewhere, panel: panel, catcher: nil))
    }

    /// Two fingers carrying it: the catcher left under the pointer passes the pinch on.
    @Test func byWayOfTheCatcherCarryingIt() {
        #expect(MiniPlayerView.takesPinch(phase: .began, pinching: false, under: catcher, panel: panel, catcher: catcher))
        #expect(!MiniPlayerView.takesPinch(phase: .began, pinching: false, under: catcher, panel: panel, catcher: nil))
    }

    /// Once it's the card's, it stays the card's to its end, wherever the pointer has gone; a new one starts afresh.
    @Test func itStaysTheCardsToItsEnd() {
        #expect(MiniPlayerView.takesPinch(phase: .changed, pinching: true, under: elsewhere, panel: panel, catcher: nil))
        #expect(MiniPlayerView.takesPinch(phase: .ended, pinching: true, under: elsewhere, panel: panel, catcher: nil))
        #expect(!MiniPlayerView.takesPinch(phase: .began, pinching: true, under: elsewhere, panel: panel, catcher: nil))
        // The end of one that was never the card's isn't.
        #expect(!MiniPlayerView.takesPinch(phase: .ended, pinching: false, under: panel, panel: panel, catcher: nil))
        #expect(!MiniPlayerView.takesPinch(phase: .cancelled, pinching: false, under: panel, panel: panel, catcher: nil))
    }
}

/// With Kavoom behind another app, a pinch reaches no event of Kavoom's: two fingers on the trackpad itself are read as one.
struct TrackpadPinchTests {
    private func frame(_ fingers: Int, spread: CGFloat = 30, middle: CGPoint = CGPoint(x: 50, y: 40), device: Int = 1) -> TrackpadTouches.Frame {
        TrackpadTouches.Frame(device: device, fingers: fingers, spread: fingers == 2 ? spread : 0, middle: fingers == 2 ? middle : .zero)
    }

    @Test func fingersSpreadingAreAPinchTheCardFollows() {
        var pinch = TrackpadPinch()
        #expect(pinch.read(frame(2, spread: 30), may: true) == nil)
        // A little spread is nothing yet.
        #expect(pinch.read(frame(2, spread: 31), may: true) == nil)
        #expect(pinch.read(frame(2, spread: 33), may: true) == .began(1.1))
        #expect(pinch.isPinching)
        #expect(pinch.read(frame(2, spread: 45), may: true) == .changed(1.5))
        // Closing, it shrinks; a finger lifted ends it.
        #expect(pinch.read(frame(2, spread: 15), may: true) == .changed(0.5))
        #expect(pinch.read(frame(1), may: true) == .ended)
        #expect(!pinch.isPinching)
    }

    /// Two fingers going along together move the card (a scroll): never read as a pinch, even if they spread later.
    @Test func fingersMovingTogetherAreNoPinch() {
        var pinch = TrackpadPinch()
        _ = pinch.read(frame(2, spread: 30, middle: CGPoint(x: 50, y: 40)), may: true)
        #expect(pinch.read(frame(2, spread: 30, middle: CGPoint(x: 70, y: 40)), may: true) == nil)
        #expect(pinch.read(frame(2, spread: 40, middle: CGPoint(x: 72, y: 40)), may: true) == nil)
        #expect(pinch.read(frame(0), may: true) == nil)
    }

    /// Not over the card (or Kavoom in front) as it would begin: it's someone else's to the end.
    @Test func notTheCardsWhenItWouldBegin() {
        var pinch = TrackpadPinch()
        _ = pinch.read(frame(2, spread: 30), may: false)
        #expect(pinch.read(frame(2, spread: 36), may: false) == nil)
        #expect(pinch.read(frame(2, spread: 45), may: true) == nil)
        // The next two fingers start afresh.
        _ = pinch.read(frame(0), may: true)
        _ = pinch.read(frame(2, spread: 30), may: true)
        #expect(pinch.read(frame(2, spread: 36), may: true) == .began(1.2))
    }

    @Test func onlyTheTrackpadTheFingersAreOn() {
        var pinch = TrackpadPinch()
        _ = pinch.read(frame(2, spread: 30, device: 1), may: true)
        #expect(pinch.read(frame(0, device: 2), may: true) == nil)
        #expect(pinch.read(frame(2, spread: 36, device: 1), may: true) == .began(1.2))
        #expect(pinch.read(frame(0, device: 2), may: true) == nil)
        #expect(pinch.isPinching)
    }

    /// Touches as MultitouchSupport lays them out: only those touching count, measured in millimetres.
    @Test func touchesAreReadAsMultitouchSupportLaysThemOut() {
        var bytes = [UInt8](repeating: 0, count: 96 * 3)
        func put<T>(_ value: T, at offset: Int) { withUnsafeBytes(of: value) { bytes.replaceSubrange(offset..<offset + MemoryLayout<T>.size, with: $0) } }
        for (index, (state, mm)) in [(Int32(4), CGPoint(x: 10, y: 20)), (Int32(3), CGPoint(x: 0, y: 0)), (Int32(4), CGPoint(x: 40, y: 60))].enumerated() {
            let touch = index * 96
            put(state, at: touch + 20)
            put(Float(0.5), at: touch + 32)
            put(Float(0.5), at: touch + 36)
            put(Float(mm.x), at: touch + 68)
            put(Float(mm.y), at: touch + 72)
        }
        let frame = bytes.withUnsafeBytes { TrackpadTouches.read(device: 7, touches: $0.baseAddress, count: 3) }
        #expect(frame.device == 7 && frame.fingers == 2)
        #expect(frame.spread == 50)
        #expect(frame.middle == CGPoint(x: 25, y: 40))
        #expect(TrackpadTouches.read(device: 7, touches: nil, count: 0).fingers == 0)
    }
}
