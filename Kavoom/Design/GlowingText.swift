import AppKit

/// Text that lights up as it arrives (the AI's reply in the chat beside the page). Each character comes up out of
/// nothing to its brightest, with a halo round it, in about a quarter of a second, then dims into the text's own color
/// in about as long again. On a dark ground the light is white; on a light one it's the space's accent, ink that glows.
///
/// Text comes in pieces (a reply streams a few words at a time), so a piece's characters are let in one after another
/// over the time until the next piece is due (`light`): it reads as typed, not dropped in blocks.
///
/// The text view's layout manager draws it. Characters still lit are drawn on their own, the rest as always, frame by
/// frame while any is lit; a character not yet let in isn't drawn. Its text storage tells it of every edit, so the
/// lit ones keep to their characters as text before them changes.
///
/// TextKit calls it on the main thread only, where the text view is edited and drawn: what touches the view is the
/// main actor's.
nonisolated final class GlowingTextLayout: NSLayoutManager, NSTextStorageDelegate {
    /// Whether arriving text lights up (off: `light` does nothing, and what's lit goes plain).
    var isOn = false {
        didSet {
            nonisolated(unsafe) let layout = self
            if !isOn { MainActor.assumeIsolated { layout.stop() } }
        }
    }

    /// Set while the text view makes a correction (a misspelling put right, a text replacement): what goes in lights up,
    /// as text arriving does.
    var lightsEdits = false

    /// What's being typed, while the text view puts it in (`insertText`). A correction is made as the space or the
    /// stop after a word is typed: an edit then that replaces text with something other than what was typed is it.
    var typing: String?

    /// One character arriving: where it is in the text now, and when it's let in.
    struct Spark: Equatable {
        var range: NSRange
        var born: CFTimeInterval
    }
    private(set) var sparks: [Spark] = []
    private var link: CADisplayLink?
    /// When the character after the last one waiting would come, and when the last piece arrived.
    private var lastBirth: CFTimeInterval = 0
    private var lastPiece: CFTimeInterval?
    /// How long pieces take to come, one to the next, smoothed.
    private var pieceInterval: CFTimeInterval = 1.0 / 15

    // MARK: How a character lights

    /// Up out of nothing to its brightest, then down into the text's color (measured on the effect the user showed:
    /// 0.27 s up, 0.25–0.3 s down).
    static let rise: CFTimeInterval = 0.27
    static let settle: CFTimeInterval = 0.3

    /// A lit character at one moment.
    struct Look: Equatable {
        /// How much of it shows, halo and all.
        var shown: CGFloat
        /// How much of it is the light's color rather than the text's, and how strong its halo.
        var heat: CGFloat
    }

    /// A character `age` seconds after it was let in (not yet in when negative: not shown); nil once it's plain text.
    static func look(at age: CFTimeInterval) -> Look? {
        if age < rise {
            // Comes up a little faster at first: it shows the moment it's in, and keeps brightening.
            let x = max(0, age) / rise
            return Look(shown: 1 - pow(1 - x, 1.4), heat: 1)
        }
        let x = (age - rise) / settle
        guard x < 1 else { return nil }
        return Look(shown: 1, heat: 1 - x * x * (3 - 2 * x))
    }

    /// When each of `count` characters of a piece arriving `now` is let in: one after another from where the last
    /// piece's left off (`after`), spread over the time the next piece takes (`interval`), so they're all in by then
    /// and the text never falls further behind. Also when the character after them would come.
    static func births(count: Int, now: CFTimeInterval, after: CFTimeInterval, interval: CFTimeInterval)
        -> (births: [CFTimeInterval], next: CFTimeInterval) {
        let start = max(now, after)
        guard count > 0 else { return ([], start) }
        let step = max(0, interval - (start - now)) / Double(count)
        return ((0..<count).map { start + Double($0) * step }, start + Double(count) * step)
    }

    #if DEBUG
    /// `aichat glowat <ms>`: every lit character held at that age, for pictures of the effect.
    @MainActor static var heldAge: CFTimeInterval?
    /// `aichat glowperf`: drawing passes with lit characters, their time and the most lit at once, since last asked.
    @MainActor static var perf = (draws: 0, total: 0.0, worst: 0.0, mostLit: 0, ticks: 0, tickTotal: 0.0)
    /// `aichat glowoff on`: nothing lights, to measure the rest.
    @MainActor static var debugOff = false
    #endif

    @MainActor private func age(_ spark: Spark, at now: CFTimeInterval) -> CFTimeInterval {
        #if DEBUG
        if let held = Self.heldAge { return held }
        #endif
        return (now - spark.born) / Tokens.Motion.debugSlowdown
    }

    // MARK: Following the text

    /// The characters in `range` just arrived: they light up as they come in, one after another over `over` seconds,
    /// or, for a piece of a stream, over the time pieces take to come.
    @MainActor func light(_ range: NSRange, over: TimeInterval? = nil) {
        guard isOn, range.length > 0, !Tokens.Motion.reduceMotion, let storage = textStorage, NSMaxRange(range) <= storage.length else { return }
        #if DEBUG
        if Self.debugOff { return }
        #endif
        let now = CACurrentMediaTime()
        if over == nil, let lastPiece {
            // How long pieces take, smoothed, held to what reads as typing.
            pieceInterval = min(0.25, max(1.0 / 60, pieceInterval * 0.7 + (now - lastPiece) * 0.3))
        }
        if over == nil { lastPiece = now }
        var characters: [NSRange] = []
        (storage.string as NSString).enumerateSubstrings(in: range, options: [.byComposedCharacterSequences, .substringNotRequired]) { _, range, _, _ in
            characters.append(range)
        }
        let timing = Self.births(count: characters.count, now: now, after: lastBirth, interval: (over ?? pieceInterval) * Tokens.Motion.debugSlowdown)
        lastBirth = timing.next
        sparks += zip(characters, timing.births).map { Spark(range: $0, born: $1) }
        run()
    }

    func textStorage(_ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions, range editedRange: NSRange,
                     changeInLength delta: Int) {
        guard editedMask.contains(.editedCharacters) else { return }
        nonisolated(unsafe) let layout = self
        // Only a field that corrects as you type needs the text (a reply coming in never does).
        let text = lightsEdits || typing != nil ? textStorage.string : ""
        MainActor.assumeIsolated {
            layout.sparks = Self.shift(layout.sparks, edited: editedRange, delta: delta)
            // A correction: the word put right comes in lit, quickly, after the edit is done.
            if Self.isCorrection(edited: editedRange, delta: delta, text: text, typing: layout.typing, checking: layout.lightsEdits) {
                DispatchQueue.main.async { layout.light(editedRange, over: Self.correctionSpread) }
            }
        }
    }

    /// Whether an edit (`edited`, in `text` as it is now, `delta` longer than before) is a correction: made while the
    /// text view checks its text (`checking`), or while `typing` goes in, replacing text with something other than it.
    /// Typing over a selection replaces text too, with just what's typed.
    static func isCorrection(edited: NSRange, delta: Int, text: String, typing: String?, checking: Bool) -> Bool {
        guard edited.length > 0, edited.length <= mostCorrected, NSMaxRange(edited) <= (text as NSString).length else { return false }
        if checking { return true }
        guard let typing, edited.length - delta > 0 else { return false }
        return (text as NSString).substring(with: edited) != typing
    }

    /// A correction longer than this isn't lit (a text replacement can put in a paragraph).
    static let mostCorrected = 80
    /// A corrected word's characters come in over this long, one after another.
    static let correctionSpread: TimeInterval = 0.12

    /// Sparks after an edit (`edited`, in the text as it is now, `delta` longer than before): the ones after it moved
    /// along, the ones it replaced gone.
    static func shift(_ sparks: [Spark], edited: NSRange, delta: Int) -> [Spark] {
        let replacedEnd = NSMaxRange(edited) - delta
        return sparks.compactMap { spark in
            if spark.range.location >= replacedEnd {
                return Spark(range: NSRange(location: spark.range.location + delta, length: spark.range.length), born: spark.born)
            }
            return NSMaxRange(spark.range) <= edited.location ? spark : nil
        }
    }

    // MARK: The clock

    @MainActor private func run() {
        if let link {
            link.isPaused = false
            return
        }
        guard let view = firstTextView, view.window != nil else { sparks = []; return }
        let link = view.displayLink(target: self, selector: #selector(tick(_:)))
        // A fade, not a motion: sixty frames a second is all it needs, and half the drawing of a ProMotion display's.
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    /// Every character lit or waiting to come in drawn again, and the ones done once more, plain.
    @MainActor @objc private func tick(_ link: CADisplayLink) {
        guard let view = firstTextView, view.window != nil else { stop(); return }
        #if DEBUG
        let started = CACurrentMediaTime()
        defer { Self.perf.ticks += 1; Self.perf.tickTotal += CACurrentMediaTime() - started }
        #endif
        let now = CACurrentMediaTime()
        var dirty = NSRect.null
        for spark in sparks { if let rect = rect(of: spark, in: view) { dirty = dirty.union(rect) } }
        if !dirty.isNull { view.setNeedsDisplay(dirty) }
        sparks.removeAll { age($0, at: now) >= Self.rise + Self.settle }
        if sparks.isEmpty { stop() }
    }

    /// Nothing lit any more: the text left its window, or the effect was turned off.
    @MainActor func stop() {
        link?.invalidate()
        link = nil
        lastPiece = nil
        guard !sparks.isEmpty else { return }
        let lit = sparks
        sparks = []
        if let view = firstTextView { lit.forEach { if let rect = rect(of: $0, in: view) { view.setNeedsDisplay(rect) } } }
    }

    /// Where a lit character and its halo are drawn, in the text view.
    @MainActor private func rect(of spark: Spark, in view: NSTextView) -> NSRect? {
        guard let container = textContainers.first, NSMaxRange(spark.range) <= (textStorage?.length ?? 0) else { return nil }
        let glyphs = glyphRange(forCharacterRange: spark.range, actualCharacterRange: nil)
        guard glyphs.length > 0 else { return nil }
        let reach = ceil(Self.haloBlur(for: font(at: spark.range.location)) * 2.5) + 2
        return boundingRect(forGlyphRange: glyphs, in: container)
            .offsetBy(dx: view.textContainerOrigin.x, dy: view.textContainerOrigin.y)
            .insetBy(dx: -reach, dy: -reach)
    }

    @MainActor private func font(at location: Int) -> NSFont? {
        guard let storage = textStorage, location < storage.length else { return nil }
        return storage.attribute(.font, at: location, effectiveRange: nil) as? NSFont
    }

    // MARK: Drawing

    /// The wide halo's blur for the text's size; the tight one is a third of it.
    private static func haloBlur(for font: NSFont?) -> CGFloat { (font?.pointSize ?? 13) * 0.42 }

    override func drawGlyphs(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        nonisolated(unsafe) let layout = self
        MainActor.assumeIsolated {
            #if DEBUG
            let start = CACurrentMediaTime(), lit = layout.sparks.count
            layout.drawLighting(glyphsToShow, at: origin)
            if lit > 0 {
                let spent = CACurrentMediaTime() - start
                Self.perf.draws += 1; Self.perf.total += spent; Self.perf.worst = max(Self.perf.worst, spent)
                Self.perf.mostLit = max(Self.perf.mostLit, lit)
            }
            #else
            layout.drawLighting(glyphsToShow, at: origin)
            #endif
        }
    }

    /// The text in `glyphsToShow`, the characters still lit drawn lit and those not yet in left out.
    ///
    /// Characters of about the same age (in `steps` of their half second) are drawn lit together, in one layer with
    /// one halo: a reply coming fast has hundreds lit at once, and a halo each, every frame, left the main thread
    /// waiting on the drawing for a tenth of a second at a time. Characters of one age are next to each other, so a
    /// step's layer is a run of text.
    @MainActor private func drawLighting(_ glyphsToShow: NSRange, at origin: NSPoint) {
        guard !sparks.isEmpty, let view = firstTextView, let container = textContainers.first else {
            return super.drawGlyphs(forGlyphRange: glyphsToShow, at: origin)
        }
        let now = CACurrentMediaTime(), length = textStorage?.length ?? 0, life = Self.rise + Self.settle
        let step = life / Double(Self.steps)
        var claimed = IndexSet()
        var byStep: [Int: IndexSet] = [:]
        var fonts: [Int: NSFont] = [:]
        for spark in sparks.reversed() where NSMaxRange(spark.range) <= length {
            let age = age(spark, at: now)
            guard age < life else { continue }
            let glyphs = NSIntersectionRange(glyphRange(forCharacterRange: spark.range, actualCharacterRange: nil), glyphsToShow)
            guard glyphs.length > 0, let span = Range(glyphs), !claimed.intersects(integersIn: span) else { continue }
            claimed.insert(integersIn: span)
            // Not in yet: left out of the plain text, and not drawn lit either.
            guard age >= 0 else { continue }
            let index = min(Self.steps - 1, Int(age / step))
            byStep[index, default: IndexSet()].insert(integersIn: span)
            if fonts[index] == nil { fonts[index] = font(at: spark.range.location) }
        }
        guard !claimed.isEmpty else { return super.drawGlyphs(forGlyphRange: glyphsToShow, at: origin) }
        // The plain text between them first, so a halo lies over its neighbours as light would.
        var from = glyphsToShow.location
        for run in claimed.rangeView {
            if run.lowerBound > from { super.drawGlyphs(forGlyphRange: NSRange(location: from, length: run.lowerBound - from), at: origin) }
            from = max(from, run.upperBound)
        }
        if from < NSMaxRange(glyphsToShow) {
            super.drawGlyphs(forGlyphRange: NSRange(location: from, length: NSMaxRange(glyphsToShow) - from), at: origin)
        }
        guard let context = NSGraphicsContext.current else { return }
        let dark = view.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let hot = dark ? NSColor.white : Brand.Theme.for(view).accent
        for (index, glyphs) in byStep {
            guard let look = Self.look(at: (Double(index) + 0.5) * step), look.shown > 0.001 else { continue }
            let runs = glyphs.rangeView.map { NSRange(location: $0.lowerBound, length: $0.count) }
            let bounds = runs.reduce(NSRect.null) { $0.union(boundingRect(forGlyphRange: $1, in: container)) }.offsetBy(dx: origin.x, dy: origin.y)
            drawLit(runs, look, bounds: bounds, at: origin, hot: hot, dark: dark, blur: Self.haloBlur(for: fonts[index]), in: context)
        }
    }

    /// How many looks a character goes through, start to end, as drawn: the groups drawn lit together.
    static let steps = 18

    /// Characters lit alike: in the light's color as much as they're hot, a tight bright halo and a wide soft one round
    /// them, all as much as they show yet.
    @MainActor private func drawLit(_ runs: [NSRange], _ look: Look, bounds: NSRect, at origin: NSPoint, hot: NSColor, dark: Bool,
                                    blur: CGFloat, in context: NSGraphicsContext) {
        let cg = context.cgContext
        context.saveGraphicsState()
        cg.setAlpha(look.shown)
        let wide = NSShadow(), tight = NSShadow()
        wide.shadowBlurRadius = blur
        wide.shadowColor = hot.withAlphaComponent(look.heat * (dark ? 0.55 : 0.3))
        tight.shadowBlurRadius = blur / 3
        tight.shadowColor = hot.withAlphaComponent(look.heat * (dark ? 0.9 : 0.45))
        // Each layer only as big as the characters and their halo.
        if look.heat > 0.001 { wide.set() }
        cg.beginTransparencyLayer(in: bounds.insetBy(dx: -ceil(blur * 2.5 + 2), dy: -ceil(blur * 2.5 + 2)), auxiliaryInfo: nil)
        if look.heat > 0.001 { tight.set() }
        cg.beginTransparencyLayer(in: bounds.insetBy(dx: -ceil(blur + 2), dy: -ceil(blur + 2)), auxiliaryInfo: nil)
        runs.forEach { super.drawGlyphs(forGlyphRange: $0, at: origin) }
        if look.heat > 0.001 {
            cg.setBlendMode(.sourceAtop)
            cg.setFillColor(hot.withAlphaComponent(look.heat).cgColor)
            cg.fill(bounds.insetBy(dx: -2, dy: -2))
        }
        cg.endTransparencyLayer()
        cg.endTransparencyLayer()
        context.restoreGraphicsState()
    }
}
