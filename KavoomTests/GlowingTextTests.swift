import AppKit
import Testing
@testable import Kavoom

/// Text lighting up as it arrives (`GlowingTextLayout`): the AI's reply, and a word put right in the chat's field.
struct GlowingTextTests {
    /// A character comes up from nothing to its brightest in the rise, then dims into the text's color, and is plain
    /// text after: as measured on the effect the user showed.
    @Test func aCharacterIgnitesThenSettles() {
        let start = GlowingTextLayout.look(at: 0)!
        #expect(start.shown == 0 && start.heat == 1)
        let early = GlowingTextLayout.look(at: GlowingTextLayout.rise * 0.3)!
        #expect(early.shown > 0.3 && early.shown < 0.6 && early.heat == 1)
        let peak = GlowingTextLayout.look(at: GlowingTextLayout.rise)!
        #expect(peak.shown == 1 && peak.heat == 1)
        let half = GlowingTextLayout.look(at: GlowingTextLayout.rise + GlowingTextLayout.settle / 2)!
        #expect(half.shown == 1 && abs(half.heat - 0.5) < 0.01)
        #expect(GlowingTextLayout.look(at: GlowingTextLayout.rise + GlowingTextLayout.settle) == nil)
        // Not let in yet: not shown.
        #expect(GlowingTextLayout.look(at: -0.1)!.shown == 0)
    }

    /// A piece's characters come in one after another over the time the next piece takes, after the ones still
    /// waiting, so the text keeps up with the stream rather than dropping in blocks or falling behind.
    @Test func aPieceComesInOneCharacterAtATime() {
        let first = GlowingTextLayout.births(count: 4, now: 10, after: 0, interval: 0.2)
        #expect(first.births == [10, 10.05, 10.1, 10.15])
        #expect(abs(first.next - 10.2) < 1e-9)
        // The next piece arrives before the last one is all in: it starts where that one ends, in what's left.
        let second = GlowingTextLayout.births(count: 2, now: 10.1, after: first.next, interval: 0.2)
        #expect(abs(second.births[0] - 10.2) < 1e-9 && abs(second.births[1] - 10.25) < 1e-9)
        #expect(abs(second.next - 10.3) < 1e-9)
        // Far behind: all at once, never later and later.
        let behind = GlowingTextLayout.births(count: 3, now: 10, after: 10.5, interval: 0.2)
        #expect(behind.births == [10.5, 10.5, 10.5])
    }

    /// Lit characters keep to their characters as the text before them changes; the ones an edit replaces go.
    @Test func sparksFollowTheText() {
        let sparks = [GlowingTextLayout.Spark(range: NSRange(location: 2, length: 1), born: 1),
                      GlowingTextLayout.Spark(range: NSRange(location: 8, length: 2), born: 2)]
        // Three characters put in at 5: the one after moves along.
        let inserted = GlowingTextLayout.shift(sparks, edited: NSRange(location: 5, length: 3), delta: 3)
        #expect(inserted.map(\.range.location) == [2, 11])
        // "ab" at 1 replaced by "xyz": the one inside is gone, the one after moves one along.
        let replaced = GlowingTextLayout.shift(sparks, edited: NSRange(location: 1, length: 3), delta: 1)
        #expect(replaced.map(\.range.location) == [9])
    }

    /// A word put right as the space after it is typed lights up; what's typed itself, or typed over a selection,
    /// doesn't.
    @Test func aCorrectionIsTold() {
        // "recieve" put right as " " is typed: 7 characters replaced by "receive".
        #expect(GlowingTextLayout.isCorrection(edited: NSRange(location: 0, length: 7), delta: 0, text: "receive ", typing: " ", checking: false))
        // The space itself, put in.
        #expect(!GlowingTextLayout.isCorrection(edited: NSRange(location: 7, length: 1), delta: 1, text: "receive ", typing: " ", checking: false))
        // A letter typed over a selected word.
        #expect(!GlowingTextLayout.isCorrection(edited: NSRange(location: 0, length: 1), delta: -3, text: "a ", typing: "a", checking: false))
        // Nothing being typed: a paste or an undo.
        #expect(!GlowingTextLayout.isCorrection(edited: NSRange(location: 0, length: 7), delta: 0, text: "receive ", typing: nil, checking: false))
        // Made while the text view checks its text.
        #expect(GlowingTextLayout.isCorrection(edited: NSRange(location: 0, length: 7), delta: 0, text: "receive ", typing: nil, checking: true))
        // A whole paragraph from a text replacement isn't lit.
        let long = String(repeating: "x", count: 200)
        #expect(!GlowingTextLayout.isCorrection(edited: NSRange(location: 0, length: 200), delta: 190, text: long, typing: " ", checking: false))
    }

    /// In a window, what arrives is lit until it settles, and a correction made as a space is typed lights the word.
    @Test @MainActor func lightingInATextView() {
        let storage = NSTextStorage(string: "Hello")
        let layout = GlowingTextLayout()
        storage.addLayoutManager(layout)
        storage.delegate = layout
        let container = NSTextContainer(size: NSSize(width: 300, height: 100))
        layout.addTextContainer(container)
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 100), textContainer: container)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 100), styleMask: [.titled], backing: .buffered, defer: true)
        window.contentView?.addSubview(view)
        // Off: nothing lights.
        layout.light(NSRange(location: 0, length: 5))
        #expect(layout.sparks.isEmpty)
        layout.isOn = true
        storage.append(NSAttributedString(string: " world"))
        layout.light(NSRange(location: 5, length: 6))
        #expect(layout.sparks.count == 6)
        #expect(layout.sparks.map(\.born) == layout.sparks.map(\.born).sorted())
        // Text put in before them: they keep to their characters.
        storage.insert(NSAttributedString(string: ">> "), at: 0)
        #expect(layout.sparks.first?.range.location == 8)
        layout.isOn = false
        #expect(layout.sparks.isEmpty)
    }
}
