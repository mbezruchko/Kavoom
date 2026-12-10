import AppKit

/// A window that isn't a browser window but wears a space all the same (Kavoom Mini, its quick open): what's drawn
/// in it takes that space's accent and inks.
@MainActor protocol SpaceTinted: AnyObject {
    var tintSpace: SpaceInfo? { get }
}

/// Kavoom's brand: navy and a pale tint, each space's own accent, the mark (`WordmarkView`, the icon's dome) and the
/// rounded frame that writes itself while something loads (`RibbonView`). It appears in key moments (banners, first
/// launch, import finished, the active tab, loading); controls stay native.
enum Brand {
    // MARK: Color

    static let navy = Tokens.Color.hex(0x1E3A5F)
    /// Relative luminance targets for the accent: about 5:1 against white text in light mode, and about 6.5:1
    /// against deep text in dark mode.
    static let accentLuminance = (light: 0.16, dark: 0.36)

    /// A color of `hue` and `saturation` whose WCAG relative luminance is `luminance`, found by solving brightness.
    static func color(hue: Double, saturation: Double, luminance target: Double) -> NSColor {
        var low = 0.0, high = 1.0
        for _ in 0..<24 {
            let mid = (low + high) / 2
            if relativeLuminance(NSColor(hue: hue, saturation: saturation, brightness: mid, alpha: 1)) < target { low = mid } else { high = mid }
        }
        // Past full brightness the hue can't get any lighter at this saturation; ease off the saturation instead.
        if high >= 0.999, relativeLuminance(NSColor(hue: hue, saturation: saturation, brightness: 1, alpha: 1)) < target {
            return color(hue: hue, saturation: saturation * 0.8, luminance: target)
        }
        return NSColor(hue: hue, saturation: saturation, brightness: (low + high) / 2, alpha: 1)
    }

    /// WCAG 2 relative luminance of an sRGB color.
    static func relativeLuminance(_ color: NSColor) -> Double {
        guard let c = color.usingColorSpace(.sRGB) else { return 0 }
        func linear(_ v: CGFloat) -> Double { let v = Double(v); return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(c.redComponent) + 0.7152 * linear(c.greenComponent) + 0.0722 * linear(c.blueComponent)
    }

    /// WCAG 2 contrast ratio between two colors.
    static func contrast(_ a: NSColor, _ b: NSColor) -> Double {
        let (la, lb) = (relativeLuminance(a), relativeLuminance(b))
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    /// White or a deep ink of the fill's hue, whichever contrasts better in the current appearance. Accents are pale in
    /// dark mode, so white would fail; same logic as `Theme.onAccent`.
    static func ink(on fill: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            var ink = NSColor.white
            appearance.performAsCurrentDrawingAppearance {
                guard let f = fill.usingColorSpace(.sRGB) else { return }
                let deep = color(hue: Double(f.hueComponent), saturation: f.saturationComponent < 0.05 ? 0 : 0.7, luminance: 0.012)
                if contrast(deep, f) > contrast(.white, f) { ink = deep }
            }
            return ink
        }
    }

    static let navyHue: Double = 213.0 / 360
    static let ribbon = Tokens.Color.hex(0xDAE5F2)
    /// Banners are navy in both appearances; a touch deeper in dark so they sit in a dark window.
    static let bannerFill = Tokens.Color.dynamic(light: navy, dark: Tokens.Color.hex(0x18304F))
    /// The ribbon on ordinary surfaces: navy in light, the pale ribbon in dark.
    static let mark = Tokens.Color.dynamic(light: navy, dark: ribbon)

    /// The icon's own colors, muted for a surface (about half their chroma, their lightness kept): its deep green
    /// tile lit by green, coral and a breath of sky, and the pale mint of its dome's band for what's drawn on it. The
    /// welcome wears them; everything else keeps navy and its spaces' colors.
    static let iconHue: Double = 150.0 / 360
    static let iconGreen = Tokens.Color.hex(0x8CC1A1)
    static let iconCoral = Tokens.Color.hex(0xBD7070)
    static let iconSky = Tokens.Color.hex(0xBDE1EC)
    static let iconDeepGreen = Tokens.Color.hex(0x5F8A6B)
    /// The tile, from its lit top left to its deep bottom right.
    static let iconTile = [Tokens.Color.hex(0x374D41), Tokens.Color.hex(0x283930), Tokens.Color.hex(0x0E1511)]
    static let mint = Tokens.Color.hex(0xE2F3D6)
    /// Deep green, for words on the mint.
    static let mintInk = Tokens.Color.hex(0x0F2A1D)

    // MARK: Theme

    /// Brand moments take the color of the space you're in: a deep shade of its hue for banners, and a pale one
    /// for the ribbon on it. The Sky space gives exactly the icon's navy; Graphite falls back to navy too.
    /// Its accent is the space's own hue, brighter: one color family per space, never a second competing hue.
    struct Theme: Equatable {
        let hue: Double?

        var deep: NSColor {
            guard let hue else { return Brand.bannerFill }
            return Tokens.Color.dynamic(light: NSColor(hue: hue, saturation: 0.64, brightness: 0.38, alpha: 1),
                                        dark: NSColor(hue: hue, saturation: 0.58, brightness: 0.27, alpha: 1))
        }

        /// The ribbon on a banner.
        var tint: NSColor {
            guard let hue else { return Brand.ribbon }
            return SpaceColor.shade(hue: hue, luminance: 0.84, chroma: 0.035)
        }

        /// The ribbon on an ordinary surface.
        var mark: NSColor {
            guard let hue else { return Brand.mark }
            return Tokens.Color.dynamic(light: NSColor(hue: hue, saturation: 0.64, brightness: 0.38, alpha: 1), dark: tint)
        }

        /// The one accent, from the space's own hue: the primary action, selection, the active tab, progress.
        /// Its lightness is solved per hue so text on it always passes WCAG AA (4.5:1): white on a deep accent in
        /// light mode, deep text on a light accent in dark mode. Yellow spaces get a deeper gold, blue ones stay vivid.
        var accent: NSColor {
            let h = hue ?? Brand.navyHue
            if let made = Self.accents.object(forKey: h as NSNumber) { return made }
            let accent = Tokens.Color.dynamic(light: SpaceColor.shade(hue: h, luminance: Brand.accentLuminance.light, chroma: 0.16),
                                              dark: SpaceColor.shade(hue: h, luminance: Brand.accentLuminance.dark, chroma: 0.14))
            Self.accents.setObject(accent, forKey: h as NSNumber)
            return accent
        }
        /// Each hue's accent, solved once: a sidebar row asks for it several times as it's made. NSCache is safe from
        /// any thread.
        nonisolated(unsafe) private static let accents = NSCache<NSNumber, NSColor>()

        /// Text on the accent.
        var onAccent: NSColor {
            Tokens.Color.dynamic(light: .white, dark: Brand.color(hue: hue ?? Brand.navyHue, saturation: 0.7, luminance: 0.012))
        }

        /// The hue a floating panel's surface leans toward: the space's own, nil for white, grays and black.
        var surfaceHue: Double? = nil
        /// The frame's colors (both ends of a gradient), for judging the inks against. Empty for see-through, where
        /// what's under the frame can't be known.
        var inkGrounds: [NSColor] = []
        /// The space's See-through and Glass, which floating panels follow: none keeps them solid.
        var seeThrough: Double = 0
        var clearGlass = true
        /// The space's Tint: how much of its color that glass takes (`GlassTint`).
        var glassTint: Double? = nil

        /// A row's title on the frame: a deep ink of the space's hue by day, a pale one at night (on the curated
        /// colors at least 11.7:1 by day and 7.5:1 at night, under the hover and card washes too).
        var rowInk: NSColor { inked(day: (0.27, 0.035), night: (0.94, 0.015), highDay: (0.2, 0.03), highNight: (0.97, 0.01), plain: Tokens.Color.textPrimary) }

        /// A quiet word on the frame ("tabs", "new tab", "clear"): on the curated colors 5.2:1 by day, 4.8:1 at night.
        /// With Increase Contrast, both inks are a step deeper by day and paler at night (`highDay`, `highNight`).
        var quietInk: NSColor { inked(day: (0.47, 0.04), night: (0.8, 0.025), highDay: (0.36, 0.035), highNight: (0.88, 0.02), plain: Tokens.Color.textSecondary) }

        /// A small solid mark on the frame that has to read at a glance (Developer Mode's chip on a tab's icon): the
        /// space's accent wherever it holds 3:1, the least a graphic needs, against this space's own frame, bare and
        /// under the hover and card washes; the row's ink, which always reads there, in a mode where it wouldn't (a
        /// mid-tone custom color the accent sits too close to). On a see-through frame, whose ground can't be known, the
        /// row's ink, as the titles beside it.
        var badge: NSColor {
            let accent = self.accent, ink = rowInk, grounds = inkGrounds
            return NSColor(name: nil) { appearance in
                var shown = accent
                appearance.performAsCurrentDrawingAppearance {
                    let mark = accent.usingColorSpace(.sRGB) ?? accent
                    shown = !grounds.isEmpty && Self.washed(grounds).allSatisfy { Brand.contrast(mark, $0) >= 3 } ? mark : (ink.usingColorSpace(.sRGB) ?? ink)
                }
                return shown
            }
        }

        /// The frame's colors bare and under the hover and card washes, in the current drawing appearance.
        private static func washed(_ grounds: [NSColor]) -> [NSColor] {
            let washes = [Tokens.Chrome.hover, Tokens.Chrome.card].map { $0.usingColorSpace(.sRGB)?.alphaComponent ?? 0 } + [0]
            return grounds.compactMap { $0.usingColorSpace(.sRGB) }.flatMap { c in
                washes.map { w in
                    NSColor(srgbRed: c.redComponent + (1 - c.redComponent) * w, green: c.greenComponent + (1 - c.greenComponent) * w,
                            blue: c.blueComponent + (1 - c.blueComponent) * w, alpha: 1)
                }
            }
        }

        /// The space's ink at an OKLCH lightness and chroma, checked against this space's own frame in each mode,
        /// bare and under the hover and card washes: wherever it would fall under AA (4.5:1), that mode takes the plain
        /// text color instead. Computed per color, so a mid-scale custom shade keeps its ink in whichever mode it can.
        private func inked(day: (Double, Double), night: (Double, Double), highDay: (Double, Double), highNight: (Double, Double),
                           plain: NSColor) -> NSColor {
            guard let h = surfaceHue, !inkGrounds.isEmpty else { return plain }
            let grounds = inkGrounds
            // The same ink for the same frame, as one color: a new one each time told every row's title its color
            // had changed, so each refresh of a list (every switch's landing) set and drew all its titles again.
            let key = InkKey(hue: h, day: [day.0, day.1, night.0, night.1, highDay.0, highDay.1, highNight.0, highNight.1])
            Self.inkLock.lock()
            defer { Self.inkLock.unlock() }
            if let made = Self.inks[key]?.first(where: { $0.plain === plain && $0.grounds.count == grounds.count
                && zip($0.grounds, grounds).allSatisfy { $0 === $1 } }) {
                return made.color
            }
            let color = makeInk(hue: h, grounds: grounds, day: day, night: night, highDay: highDay, highNight: highNight, plain: plain)
            // A few frames at most (each space's, both ends of a gradient); a long session's color edits don't pile up.
            var list = Self.inks[key] ?? []
            if list.count >= 16 { list.removeFirst() }
            list.append((grounds, plain, color))
            Self.inks[key] = list
            return color
        }

        private struct InkKey: Hashable { let hue: Double; let day: [Double] }
        nonisolated(unsafe) private static var inks: [InkKey: [(grounds: [NSColor], plain: NSColor, color: NSColor)]] = [:]
        private static let inkLock = NSLock()

        private func makeInk(hue h: Double, grounds: [NSColor], day: (Double, Double), night: (Double, Double), highDay: (Double, Double),
                             highNight: (Double, Double), plain: NSColor) -> NSColor {
            let dayInk = SpaceColor.tone(hue: h, lightness: day.0, chroma: day.1)
            let nightInk = SpaceColor.tone(hue: h, lightness: night.0, chroma: night.1)
            let highDayInk = SpaceColor.tone(hue: h, lightness: highDay.0, chroma: highDay.1)
            let highNightInk = SpaceColor.tone(hue: h, lightness: highNight.0, chroma: highNight.1)
            return NSColor(name: nil) { appearance in
                let high = Tokens.Contrast.isHigh(appearance)
                let ink = appearance.isDark ? (high ? highNightInk : nightInk) : (high ? highDayInk : dayInk)
                var passes = true
                var fallback = plain
                appearance.performAsCurrentDrawingAppearance {
                    fallback = plain.usingColorSpace(.sRGB) ?? plain
                    let washes = [Tokens.Chrome.hover, Tokens.Chrome.card].map { $0.usingColorSpace(.sRGB)?.alphaComponent ?? 0 } + [0]
                    for ground in grounds {
                        guard let c = ground.usingColorSpace(.sRGB) else { continue }
                        for w in washes {
                            let mixed = NSColor(srgbRed: c.redComponent + (1 - c.redComponent) * w,
                                                green: c.greenComponent + (1 - c.greenComponent) * w,
                                                blue: c.blueComponent + (1 - c.blueComponent) * w, alpha: 1)
                            if Brand.contrast(ink, mixed) < 4.5 { passes = false }
                        }
                    }
                }
                return passes ? ink : fallback
            }
        }

        /// The color the space lays on its window's frame, under the sidebar (`SpaceFrameView`).
        var frame: NSColor?

        /// A floating panel's surface (the command bar, menus, find, downloads, Peek, a space's editor): the frame's own
        /// color, so a panel opened from the sidebar is the sidebar's color and belongs to the window it's in. Outside a
        /// space, nearly white by day and a deep gray at night, leaning just perceptibly toward the hue.
        var panel: NSColor {
            if let frame { return frame }
            guard let h = surfaceHue else { return Tokens.Color.panelBackground }
            return Tokens.Color.dynamic(light: SpaceColor.tone(hue: h, lightness: Tokens.Frame.panelLightness, chroma: Tokens.Frame.panelChroma),
                                        dark: SpaceColor.tone(hue: h, lightness: Tokens.Frame.panelDarkLightness, chroma: Tokens.Frame.panelDarkChroma))
        }

        /// A page's quiet column or header (Settings, History, Passwords): a light tint of the space, between the
        /// frame and the white page.
        var wash: NSColor {
            guard let h = surfaceHue else { return Tokens.Color.formBackground }
            return Tokens.Color.dynamic(light: SpaceColor.tone(hue: h, lightness: Tokens.Frame.washLightness, chroma: Tokens.Frame.washChroma),
                                        dark: SpaceColor.tone(hue: h, lightness: Tokens.Frame.washDarkLightness, chroma: Tokens.Frame.washDarkChroma))
        }

        /// The space's own deep ink, for its name: a dark of its hue by day and a pale one at night, well past AA on
        /// the frame. White, grays and black keep the plain text color.
        var ink: NSColor {
            guard let h = surfaceHue else { return Tokens.Color.textPrimary }
            return Tokens.Color.dynamic(light: SpaceColor.tone(hue: h, lightness: 0.3, chroma: 0.045),
                                        dark: SpaceColor.tone(hue: h, lightness: 0.95, chroma: 0.018))
        }

        static let navy = Theme(hue: nil)

        static func of(_ space: SpaceInfo?) -> Theme {
            var theme = colors(of: space)
            if let space {
                theme.seeThrough = max(space.seeThrough, space.asShown.seeThrough)
                theme.clearGlass = space.usesClearGlass
                theme.glassTint = space.glassTint
                // Whole: see-through, the frame's color is a thin wash over the desktop, and what takes it (a panel,
                // the back arrow's fill) lays it as thick as it means to.
                theme.frame = space.asShown.frameColor.withAlphaComponent(1)
            }
            return theme
        }

        private static func colors(of space: SpaceInfo?) -> Theme {
            // Drawn mostly toward the wheel's middle, a space reads as gray: its hue would be a color it doesn't show.
            guard let space, !space.isNeutral, space.tintAmount >= 0.3 else { return .navy }
            var theme = Theme.navy
            if let hue = space.hue { theme = Theme(hue: hue) } else if !(space.color.isNeutral || space.color == .sky) { theme = Theme(hue: space.color.hue) }
            theme.surfaceHue = space.baseHue
            theme.inkGrounds = space.asShown.isSeeThrough ? [] : [space.background] + (space.background2.map { [$0] } ?? [])
            return theme
        }

        /// Kavoom's own blue, for windows that belong to the app rather than a space (see `Tokens.Color.accent`).
        static let brand = Theme(hue: Brand.navyHue)
        /// The icon's green, for the welcome.
        static let icon = Theme(hue: Brand.iconHue)

        /// A space's theme as last worked out (many color sums, asked for by every row and panel as it draws, every
        /// row of a space switched to among them), kept while nothing it's worked out from has changed: the space's
        /// look, and how the window shows a space (its glass, Reduce Transparency, Low Power Mode).
        @MainActor private static var known: [UUID: (key: Inputs, theme: Theme)] = [:]
        private struct Inputs: Equatable {
            var look: SpaceInfo
            var glassOff, reduceTransparency, powerSaving: Bool
            var windowGlass, windowGlassDulling, solidDulling, glassOffFrost: Double
        }

        @MainActor static func kept(_ space: SpaceInfo?) -> Theme {
            guard let space else { return of(nil) }
            // Its pages and name aren't its look.
            var look = space
            look.bookmarks = []
            look.folders = nil
            look.pinnedSplits = nil
            look.name = ""
            look.routedSites = nil
            let inputs = Inputs(look: look, glassOff: SpaceInfo.glassOff,
                                reduceTransparency: NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency, powerSaving: PowerSaving.isOn,
                                windowGlass: SpaceInfo.windowGlass, windowGlassDulling: SpaceInfo.windowGlassDulling,
                                solidDulling: SpaceInfo.solidDulling, glassOffFrost: SpaceInfo.glassOffFrost)
            if let known = known[space.id], known.key == inputs { return known.theme }
            let theme = of(space)
            known[space.id] = (inputs, theme)
            return theme
        }

        /// The theme for a view: its browser window's space (or the space of a window that wears one, like Kavoom
        /// Mini), or the brand blue in any other window.
        /// A view not in a window yet gets the brand; views refresh when they join one.
        @MainActor static func `for`(_ view: NSView?) -> Theme {
            guard let view, let window = view.window else { return brand }
            if let owner = window.windowController as? SpaceTinted { return of(owner.tintSpace) }
            guard let controller = WindowManager.shared.controller(for: window) else { return brand }
            // A sidebar list showing another space than the window's (sliding in or out, or made ahead for a switch):
            // that space's, so its rows come in already in their space's colors.
            let shown = SidebarListView.spaceShown(by: view).flatMap { Library.shared.space($0) }
            var theme = kept(shown ?? controller.tabManager.currentSpace)
            // A private window's frame is graphite whatever space it borrows.
            if controller.tabManager.isPrivate { theme.frame = SpaceColor.graphite.background }
            return theme
        }

        /// The space in front: the key browser window's, or the first one's.
        @MainActor static var current: Theme {
            let controller = WindowManager.shared.keyController ?? WindowManager.shared.controllers.first
            return kept(controller?.tabManager.currentSpace)
        }
    }

    /// Sent when the space in front changes, or its color does.
    @MainActor static let themeChanged = Signal<Void>()

    /// A change to the library (a space's color among them) says `themeChanged` once, however many windows heard of
    /// it: each window said it again, and every view following the theme drew again for each (#89). Said at the next
    /// turn of the run loop, once every window has caught up with the change.
    @MainActor static func libraryChanged() { libraryChanges.schedule { themeChanged.send(()) } }
    @MainActor private static let libraryChanges = Coalescer()

    // MARK: Name

    /// The browser's name and its line, as they're written in every language: a name, not words to translate.
    nonisolated static let name = "Kavoom"
    nonisolated static let slogan = "Web goes boom"
    /// Both together, as a sentence: "Kavoom. Web goes boom".
    nonisolated static var tagline: String { "\(name). \(slogan)" }
    /// The years in the copyright line (About, Acknowledgments): the year the code was written, and a release in a
    /// later year adds its own ("2026–2027"). Never the clock's year, which would date every copy to when it runs.
    nonisolated static let copyrightYears = "2026"

    // MARK: Type

    /// Display type for brand moments: the app's voice (light and tight).
    /// `wraps` lets a heading run onto more lines instead of ending in "…"; use it wherever the text is a
    /// sentence or a name of unknown length.
    /// The display face on its own, for labels that set their own text.
    static func displayFont(_ size: CGFloat) -> NSFont { Tokens.Font.voice(size) }

    static func display(_ text: String, size: CGFloat, color: NSColor, alignment: NSTextAlignment = .natural, wraps: Bool = false) -> NSAttributedString {
        // The app's voice (`Tokens.Font.voiceText`): light, tracked by its size.
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = alignment
        paragraph.lineBreakMode = wraps ? .byWordWrapping : .byTruncatingTail
        return Tokens.Font.voiceText(text, size: size, color: color, paragraph: paragraph)
    }

    // MARK: The frame

    /// A rounded square on a 100 × 100 grid (y up), left from the old mark (a periodic-table cell): what `RibbonView`
    /// draws. `points` is the square's centerline as one closed run, starting at the middle of the top edge, so a
    /// stroke can draw it in or travel around it.
    static let points: [CGPoint] = {
        let r: CGFloat = 0.2, steps = 8
        // Corner centers in y-down unit space, walked clockwise from the top right.
        let corners: [(CGPoint, CGFloat)] = [(CGPoint(x: 1 - r, y: r), -.pi / 2), (CGPoint(x: 1 - r, y: 1 - r), 0),
                                             (CGPoint(x: r, y: 1 - r), .pi / 2), (CGPoint(x: r, y: r), .pi)]
        var run = [CGPoint(x: 0.5, y: 0)]
        for (center, start) in corners {
            for i in 0...steps {
                let a = start + .pi / 2 * CGFloat(i) / CGFloat(steps)
                run.append(CGPoint(x: center.x + cos(a) * r, y: center.y + sin(a) * r))
            }
        }
        run.append(CGPoint(x: 0.5, y: 0))
        return run
    }()
    static let aspect: CGFloat = 1
    /// The frame's stroke as a share of the cell's width.
    static let weight: CGFloat = 0.06

    /// The frame's centerline in `rect` (y-up coordinates). `unfold` scales it toward the middle line: 0 is flat,
    /// 1 the whole square.
    static func centerline(in rect: CGRect, unfold: CGFloat = 1) -> [CGPoint] {
        points.map { p in
            let y = rect.maxY - p.y * rect.height
            return CGPoint(x: rect.minX + p.x * rect.width, y: rect.midY + (y - rect.midY) * unfold)
        }
    }

    static func path(_ points: [CGPoint], segments: [Int]? = nil) -> CGPath {
        let path = CGMutablePath()
        if let segments {
            for i in segments { path.move(to: points[i]); path.addLine(to: points[i + 1]) }
        } else {
            path.addLines(between: points)
        }
        return path
    }

    /// The rect a frame of `width` takes, centered in `bounds`.
    static func ribbonRect(width: CGFloat, in bounds: CGRect) -> CGRect {
        let height = width * aspect
        return CGRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2, width: width, height: height)
    }

    // MARK: Motion

    static let drawDuration: CFTimeInterval = Tokens.Motion.Ambient.draw

    /// The one entrance: a fade while rising 8pt, in `Motion.enter` on the house ease-out, each view a beat after
    /// the last. Used for everything that arrives; the ribbon's writing is the only other motion.
    @MainActor static func enter(_ views: [NSView], delay: CFTimeInterval = 0, stagger: CFTimeInterval = 0.04) {
        let now = CACurrentMediaTime()
        for (i, view) in views.enumerated() {
            view.wantsLayer = true
            guard let layer = view.layer else { continue }
            let begin = now + delay + stagger * Double(i)
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = Tokens.Motion.Role.present.duration()
            fade.beginTime = begin
            fade.fillMode = .backwards
            fade.timingFunction = Tokens.Motion.easeOut
            layer.add(fade, forKey: "enter.fade")
            // With Reduce Motion, it only fades in, in place.
            guard !Tokens.Motion.reduceMotion else { continue }
            let rise = Tokens.Motion.easeAnimation(keyPath: "transform.translation.y", duration: Tokens.Motion.enter)
            rise.fromValue = view.isFlipped || view.superview?.isFlipped == true ? 8 : -8
            rise.toValue = 0
            rise.beginTime = begin
            rise.fillMode = .backwards
            layer.add(rise, forKey: "enter.rise")
        }
    }

    static func ease(_ t: CGFloat) -> CGFloat { t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2 }
}

/// The rounded frame (`Brand.points`). At rest it's one stroke with round joins. Its motion is writing: it draws itself in
/// along its path when it appears, and while something loads a stretch of it travels around, like a pen that
/// never stops.
class RibbonView: NSView {
    var color: NSColor = Brand.mark { didSet { refreshColors() } }
    /// The stroke width as a share of the ribbon's width; the icon's own by default.
    var weight: CGFloat = Brand.weight { didSet { needsLayout = true } }
    /// The ribbon's width inside the view; nil fits the view, leaving room for the round ends.
    var ribbonWidth: CGFloat? { didSet { needsLayout = true } }

    private let stroke = CAShapeLayer()
    private(set) var isLooping = false
    /// How long to keep flowing before resting as the whole ribbon, for loads that may never end; nil flows on.
    var loopLimit: TimeInterval?
    /// True while the flow is actually running: only while it can be seen, and not past its limit.
    private var isFlowing = false
    private var limitReached = false
    private var limitWork: DispatchWorkItem?
    private var occlusionToken: NSObjectProtocol?

    /// Decelerating, like a pen landing: quick to start, long gentle finish.
    static let writing = CAMediaTimingFunction(controlPoints: 0.22, 0.7, 0.18, 1)

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        stroke.fillColor = nil
        stroke.lineCap = .round
        stroke.lineJoin = .round
        layer?.addSublayer(stroke)
        refreshColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    isolated deinit {
        limitWork?.cancel()
        if let occlusionToken { NotificationCenter.default.removeObserver(occlusionToken) }
    }

    nonisolated override var isFlipped: Bool { false }

    private var rect: CGRect {
        let width = ribbonWidth ?? min(bounds.width, bounds.height / Brand.aspect) / (1 + Brand.weight * 1.05)
        return Brand.ribbonRect(width: width, in: bounds)
    }

    override func layout() {
        super.layout()
        Tokens.Motion.withoutAnimation {
            stroke.frame = bounds
            stroke.lineWidth = rect.width * weight
            stroke.path = isFlowing ? loopPath : Brand.path(Brand.centerline(in: rect))
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        watchWindow()
        refreshLoop()
    }

    override func viewDidHide() {
        super.viewDidHide()
        refreshLoop()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        refreshLoop()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshColors()
    }

    private func refreshColors() {
        Tokens.Motion.withoutAnimation { stroke.strokeColor = cgColor(color) }
    }

    /// Writes the ribbon in along its path, once.
    func drawIn(delay: CFTimeInterval = 0, duration: CFTimeInterval = Brand.drawDuration) {
        layoutSubtreeIfNeeded()
        resetStroke()
        // With Reduce Motion, the whole ribbon fades in rather than being written.
        if Tokens.Motion.reduceMotion {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = Tokens.Motion.crossfade
            fade.beginTime = CACurrentMediaTime() + delay
            fade.fillMode = .backwards
            stroke.add(fade, forKey: "fade")
            return
        }
        let draw = CABasicAnimation(keyPath: "strokeEnd")
        draw.fromValue = 0
        draw.toValue = 1
        draw.duration = duration
        draw.beginTime = CACurrentMediaTime() + delay
        draw.fillMode = .backwards
        draw.timingFunction = Self.writing
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = duration * 0.3
        fade.beginTime = draw.beginTime
        fade.fillMode = .backwards
        stroke.add(draw, forKey: "draw")
        stroke.add(fade, forKey: "fade")
    }

    /// The ribbon twice over, end to end: a stretch of stroke can run off the end of one and straight into
    /// the start of the next, so the loop never restarts.
    private var loopPath: CGPath {
        let single = Brand.path(Brand.centerline(in: rect))
        let doubled = CGMutablePath()
        doubled.addPath(single)
        doubled.addPath(single)
        return doubled
    }

    /// A stretch of stroke flows along the ribbon at an even pace for as long as something loads: as it leaves
    /// the end it is already coming back in at the start, so there's no pause, no restart and no easing seam.
    func startLooping() {
        // A new load before the last one's fade finished: the time limit starts over, and it moves again.
        if isLooping { limitWork?.cancel(); limitReached = false }
        isLooping = true
        if let loopLimit {
            let work = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    self?.limitReached = true
                    self?.refreshLoop()
                }
            }
            limitWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + loopLimit, execute: work)
        }
        watchWindow()
        refreshLoop()
    }

    /// Stops and goes back to the whole ribbon. Callers fade it out first, while it's still moving.
    func stopLooping() {
        guard isLooping else { return }
        isLooping = false
        limitReached = false
        limitWork?.cancel()
        limitWork = nil
        watchWindow()
        refreshLoop()
    }

    /// A flow nobody can see (no window, hidden, the window covered or in the Dock) still costs a frame
    /// every refresh, so it only runs while it shows, and picks up again when it does.
    private func refreshLoop() {
        let visible = window?.occlusionState.contains(.visible) ?? false
        let flow = isLooping && !limitReached && visible && !isHiddenOrHasHiddenAncestor
        guard flow != isFlowing else { return }
        isFlowing = flow
        flow ? beginFlow() : endFlow()
    }

    /// Only a looping ribbon listens for its window being covered or minimized.
    private func watchWindow() {
        if let occlusionToken { NotificationCenter.default.removeObserver(occlusionToken) }
        occlusionToken = nil
        guard isLooping, let window else { return }
        occlusionToken = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshLoop() }
        }
    }

    private func beginFlow() {
        layoutSubtreeIfNeeded()
        stroke.removeAllAnimations()
        // With Reduce Motion, nothing travels: the whole ribbon breathes, softly, while it waits.
        if Tokens.Motion.reduceMotion {
            let breathe = CABasicAnimation(keyPath: "opacity")
            breathe.fromValue = 1
            breathe.toValue = 0.45
            breathe.duration = Tokens.Motion.Ambient.breathe
            breathe.autoreverses = true
            breathe.repeatCount = .infinity
            breathe.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            stroke.add(breathe, forKey: "loop")
            return
        }
        Tokens.Motion.withoutAnimation { stroke.path = loopPath }
        let cycle: CFTimeInterval = Tokens.Motion.Ambient.markCycle, length: CGFloat = 0.2
        let start = CABasicAnimation(keyPath: "strokeStart")
        start.fromValue = 0
        start.toValue = 0.5
        let end = CABasicAnimation(keyPath: "strokeEnd")
        end.fromValue = length
        end.toValue = 0.5 + length
        let group = CAAnimationGroup()
        group.animations = [start, end]
        group.duration = cycle
        group.repeatCount = .infinity
        group.timingFunction = CAMediaTimingFunction(name: .linear)
        stroke.add(group, forKey: "loop")
    }

    private func endFlow() {
        stroke.removeAnimation(forKey: "loop")
        Tokens.Motion.withoutAnimation { stroke.path = Brand.path(Brand.centerline(in: rect)) }
        resetStroke()
    }

    /// Back to the whole ribbon at rest.
    private func resetStroke() {
        Tokens.Motion.withoutAnimation {
            stroke.strokeStart = 0
            stroke.strokeEnd = 1
        }
    }
}

/// Kavoom's spinner: the cell's frame, flowing, in place of the system's. Hidden while stopped.
final class Spinner: RibbonView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        weight = 0.16
        color = Tokens.Color.textSecondary
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError() }

    func startAnimation(_ sender: Any?) {
        isHidden = false
        startLooping()
    }

    func stopAnimation(_ sender: Any?) {
        stopLooping()
        isHidden = true
    }
}

/// The surface for Kavoom's big moments (first launch, import finished): deep in its window's hue, lit from one
/// corner by its accent, with fine grain and a hairline edge, and one large cell drawn in at its right, tone on tone.
final class BrandSurface: NSView {
    private let base = CAGradientLayer()
    private let glow = CAGradientLayer()
    private let grain = CALayer()
    let watermark = WordmarkView()
    private var themeToken: SignalToken?
    var fixedTheme: Brand.Theme? { didSet { applyTheme() } }
    private(set) var theme = Brand.Theme.navy
    var cornerRadius: CGFloat = 18 { didSet { layer?.cornerRadius = cornerRadius } }
    /// One mark per screen: off where the cell already shows.
    var showsWatermark = true { didSet { watermark.isHidden = !showsWatermark } }
    /// Lit as the icon is instead of by the theme's accent: its green, sky, coral and deep green, roaming slowly.
    var litLikeIcon = false { didSet { applyTheme(); needsLayout = true } }
    /// How thick its color lies: whole, or less over glass, so what's behind shows through it. The lights and the
    /// grain stay as they are, on top.
    var cover: CGFloat = 1 { didSet { if cover != oldValue { applyTheme() } } }
    /// One of the icon's lights: its color and strength, where it rests (shares of the width and height, y up), its
    /// radius against the longer side, and the loop it travels from there while the surface is on screen: `reach`
    /// (shares of the width and height: twice that across, that much up and down) along an ellipse or a figure eight,
    /// back to where it began, in `loop` seconds at an even pace, breathing in size and brightness on beats of its own.
    /// No two periods are multiples of each other, so the lights never fall into step.
    private struct IconLight {
        let color: NSColor
        let strength: CGFloat
        let rest: CGPoint
        let radius: CGFloat
        let reach: CGSize
        let figureEight: Bool
        let loop: CFTimeInterval
        let breath: CFTimeInterval
        let pulse: CFTimeInterval
    }
    /// Green and sky roam the top and the right side; deep green the lower left; the coral keeps to the bottom right,
    /// clear of the words in the middle.
    private static let iconLighting = [
        IconLight(color: Brand.iconGreen, strength: 0.16, rest: CGPoint(x: 0.1, y: 0.86), radius: 0.55,
                  reach: CGSize(width: 0.32, height: -0.12), figureEight: false, loop: 14, breath: 5.3, pulse: 4.6),
        IconLight(color: Brand.iconSky, strength: 0.08, rest: CGPoint(x: 0.88, y: 0.9), radius: 0.42,
                  reach: CGSize(width: -0.1, height: -0.3), figureEight: true, loop: 11, breath: 4.1, pulse: 3.7),
        IconLight(color: Brand.iconCoral, strength: 0.16, rest: CGPoint(x: 0.9, y: 0.06), radius: 0.5,
                  reach: CGSize(width: -0.17, height: 0.1), figureEight: false, loop: 16, breath: 6.7, pulse: 5.5),
        IconLight(color: Brand.iconDeepGreen, strength: 0.24, rest: CGPoint(x: 0.1, y: 0.12), radius: 0.6,
                  reach: CGSize(width: 0.14, height: 0.22), figureEight: true, loop: 12.5, breath: 5.9, pulse: 4.9),
    ]
    private let iconLights = BrandSurface.iconLighting.map { _ in CAGradientLayer() }
    private var driftSize: CGSize?
    private var occlusionToken: NSObjectProtocol?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = cornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 1
        base.startPoint = CGPoint(x: 0, y: 1)
        base.endPoint = CGPoint(x: 1, y: 0)
        glow.type = .radial
        glow.startPoint = CGPoint(x: 0.5, y: 0.5)
        glow.endPoint = CGPoint(x: 1, y: 1)
        grain.backgroundColor = NSColor(patternImage: Self.noise).cgColor
        grain.opacity = 0.05
        grain.compositingFilter = "overlayBlendMode"
        layer?.addSublayer(base)
        layer?.addSublayer(glow)
        for light in iconLights {
            light.type = .radial
            light.startPoint = CGPoint(x: 0.5, y: 0.5)
            light.endPoint = CGPoint(x: 1, y: 1)
            light.locations = [0, 0.4, 1]
            light.isHidden = true
            layer?.addSublayer(light)
        }
        addSubview(watermark)
        layer?.addSublayer(grain)
        themeToken = Brand.themeChanged.observe { [weak self] in self?.applyTheme() }
        applyTheme()
    }

    required init?(coder: NSCoder) { fatalError() }
    nonisolated override var isFlipped: Bool { false }

    /// Fine monochrome grain, made once. Also the texture a space can have.
    static let noise: NSImage = {
        let size = 96
        var bytes = [UInt8](repeating: 0, count: size * size * 4)
        var seed: UInt32 = 0x9E3779B9
        for i in stride(from: 0, to: bytes.count, by: 4) {
            seed ^= seed << 13; seed ^= seed >> 17; seed ^= seed << 5
            let v = UInt8(truncatingIfNeeded: seed)
            bytes[i] = v; bytes[i + 1] = v; bytes[i + 2] = v; bytes[i + 3] = 255
        }
        let image = NSImage(size: NSSize(width: size, height: size))
        if let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4,
                                      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: size * 4, bitsPerPixel: 32) {
            _ = bytes.withUnsafeBufferPointer { memcpy(rep.bitmapData!, $0.baseAddress!, bytes.count) }
            image.addRepresentation(rep)
        }
        return image
    }()

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let occlusionToken { NotificationCenter.default.removeObserver(occlusionToken) }
        occlusionToken = window.map {
            NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: $0, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateDrift() }
            }
        }
        applyTheme()
    }

    isolated deinit { occlusionToken.map(NotificationCenter.default.removeObserver) }

    /// The lights roam only where someone can see them: lit like the icon, in a window on screen, motion allowed.
    private func updateDrift() {
        #if DEBUG
        let onScreen = window?.occlusionState.contains(.visible) == true || ((Self.framesFolder != nil || debugOnScreen) && window != nil)
        #else
        let onScreen = window?.occlusionState.contains(.visible) == true
        #endif
        let wanted = litLikeIcon && !Tokens.Motion.reduceMotion && onScreen && bounds.width > 0 && bounds.height > 0
        if wanted, driftSize != bounds.size {
            startDrift()
        } else if !wanted, driftSize != nil {
            stopDrift()
        }
    }

    private func startDrift() {
        stopDrift()
        driftSize = bounds.size
        func sway(_ keyPath: String, _ from: Any, _ to: Any, _ half: CFTimeInterval) -> CABasicAnimation {
            let animation = CABasicAnimation(keyPath: keyPath)
            animation.fromValue = from
            animation.toValue = to
            animation.duration = half
            animation.autoreverses = true
            animation.repeatCount = .infinity
            animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            return animation
        }
        for (light, lit) in zip(iconLights, Self.iconLighting) {
            let travel = CAKeyframeAnimation(keyPath: "position")
            travel.path = loopPath(of: lit)
            travel.calculationMode = .paced
            travel.duration = lit.loop
            travel.repeatCount = .infinity
            light.add(travel, forKey: "drift.travel")
            light.add(sway("transform.scale", 1, 1.14, lit.breath), forKey: "drift.breath")
            light.add(sway("opacity", 1, 0.7, lit.pulse), forKey: "drift.pulse")
        }
        base.add(sway("startPoint", CGPoint(x: 0, y: 1), CGPoint(x: 0.35, y: 1), 9.5), forKey: "drift.start")
        base.add(sway("endPoint", CGPoint(x: 1, y: 0), CGPoint(x: 0.65, y: 0), 9.5), forKey: "drift.end")
        #if DEBUG
        recordFrames()
        #endif
    }

    /// The closed loop `lit` travels, in this surface's coordinates, starting and ending where it rests.
    private func loopPath(of lit: IconLight) -> CGPath {
        let rest = CGPoint(x: bounds.width * lit.rest.x, y: bounds.height * lit.rest.y)
        let reach = CGSize(width: bounds.width * lit.reach.width, height: bounds.height * lit.reach.height)
        let path = CGMutablePath()
        let steps = 96
        for step in 0...steps {
            let angle = 2 * CGFloat.pi * CGFloat(step) / CGFloat(steps)
            let point = CGPoint(x: rest.x + reach.width * (1 - cos(angle)),
                                y: rest.y + reach.height * (lit.figureEight ? sin(2 * angle) : sin(angle)))
            step == 0 ? path.move(to: point) : path.addLine(to: point)
        }
        return path
    }

    private func stopDrift() {
        driftSize = nil
        for light in iconLights { ["drift.travel", "drift.breath", "drift.pulse"].forEach { light.removeAnimation(forKey: $0) } }
        ["drift.start", "drift.end"].forEach { base.removeAnimation(forKey: $0) }
    }

    #if DEBUG
    /// Debug builds: KAVOOM_WELCOME_FRAMES=<folder> keeps the lights roaming in a covered window and writes the surface as
    /// it is drawn every 2 s for 16 s: `bg-<t>.png` alone, `full-<t>.png` with what sits on it.
    private static let framesFolder = ProcessInfo.processInfo.environment["KAVOOM_WELCOME_FRAMES"]
    private var recordedFrames = false
    /// For tests: counts the surface as on screen once it's in a window, so its lights roam as they would in front.
    var debugOnScreen = false { didSet { updateDrift() } }
    /// For tests: the color's gradient, the icon's lights and the grain, as they're drawn now.
    var debugLayers: (base: CAGradientLayer, lights: [CAGradientLayer], grain: CALayer) { (base, iconLights, grain) }

    private func recordFrames() {
        guard let folder = Self.framesFolder, !recordedFrames else { return }
        recordedFrames = true
        for t in stride(from: 0, through: 16, by: 2) {
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(t * 1000 + 50)) { [weak self] in
                guard let self else { return }
                self.writeFrame(to: URL(fileURLWithPath: folder).appendingPathComponent(String(format: "bg-%02d.png", t)), withPage: false)
                self.writeFrame(to: URL(fileURLWithPath: folder).appendingPathComponent(String(format: "full-%02d.png", t)), withPage: true)
            }
        }
    }

    private func writeFrame(to url: URL, withPage: Bool) {
        let width = Int(bounds.width), height = Int(bounds.height)
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let surface = layer?.presentation() ?? layer else { return }
        surface.render(in: context)
        if withPage, let superview {
            for view in superview.subviews where view !== self && !view.isHidden {
                guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
                view.cacheDisplay(in: view.bounds, to: rep)
                guard let shown = rep.cgImage else { continue }
                context.draw(shown, in: convert(view.frame, from: superview))
            }
        }
        guard let image = context.makeImage(),
              let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)
    }
    #endif

    private func applyTheme() {
        theme = fixedTheme ?? Brand.Theme.for(self)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let deep = (theme.deep.usingColorSpace(.sRGB) ?? theme.deep)
            let lit = deep.blended(withFraction: 0.12, of: .white) ?? deep
            let shade = deep.blended(withFraction: 0.28, of: .black) ?? deep
            Tokens.Motion.withoutAnimation {
                base.colors = (litLikeIcon ? Brand.iconTile : [lit, deep, shade]).map { $0.withAlphaComponent($0.alphaComponent * cover).cgColor }
                base.locations = [0, 0.45, 1]
                glow.colors = [theme.accent.withAlphaComponent(0.42).cgColor, theme.accent.withAlphaComponent(0).cgColor]
                glow.isHidden = litLikeIcon
                for (light, lit) in zip(iconLights, Self.iconLighting) {
                    light.isHidden = !litLikeIcon
                    light.colors = [lit.color.withAlphaComponent(lit.strength), lit.color.withAlphaComponent(lit.strength * 0.45),
                                    lit.color.withAlphaComponent(0)].map(\.cgColor)
                }
                layer?.borderColor = NSColor.white.withAlphaComponent(0.09).cgColor
            }
        }
        watermark.color = theme.tint.withAlphaComponent(0.13)
        updateDrift()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyTheme()
    }

    override func layout() {
        super.layout()
        Tokens.Motion.withoutAnimation {
            base.frame = bounds
            grain.frame = bounds
            // The light comes from the top right, beyond the edge.
            let g = max(bounds.width, bounds.height) * 1.1
            glow.frame = CGRect(x: bounds.maxX - g * 0.62, y: bounds.maxY - g * 0.6, width: g, height: g)
            let longer = max(bounds.width, bounds.height)
            for (light, lit) in zip(iconLights, Self.iconLighting) {
                let r = longer * lit.radius
                light.frame = CGRect(x: bounds.width * lit.rest.x - r, y: bounds.height * lit.rest.y - r, width: r * 2, height: r * 2)
            }
        }
        updateDrift()
        // One big cell at the right, a sliver of it past the edge. On a tall surface it's sized by the width and
        // sits in the lower part, clear of the text above.
        let tall = bounds.height > bounds.width * 1.2
        let side = tall ? bounds.width * 0.7 : bounds.height * 0.8
        let y = tall ? bounds.height * 0.2 : bounds.midY - side / 2
        watermark.frame = NSRect(x: bounds.maxX - side * 0.92, y: y, width: side, height: side)
    }
}

/// Kavoom's mark, in one color: the icon's burst as a dome on its base, an arc around a half disc with the white band
/// between them left open. It comes in from its base: the core first, then the arc around it.
final class WordmarkView: NSView {
    var color: NSColor = Brand.mark { didSet { refreshColors() } }
    private let arc = CAShapeLayer()
    private let core = CAShapeLayer()

    /// Width over height, for sizing: a half circle.
    static let aspect: CGFloat = 2

    /// The icon's radii over its outer one (392, 326 and 284 of 1024): the arc runs from `outer` in to `band`, the
    /// core from `core` in.
    private static let outer: CGFloat = 1, band: CGFloat = 326 / 392, coreRadius: CGFloat = 284 / 392

    /// The dome `rect` holds, centered: its base's middle and its outer radius.
    private static func dome(in rect: CGRect) -> (base: CGPoint, radius: CGFloat) {
        let radius = min(rect.width / 2, rect.height)
        return (CGPoint(x: rect.midX, y: rect.midY - radius / 2), radius)
    }

    /// A half ring from `inner` to `outer` (shares of `radius`) on `base`, y up; a half disc when `inner` is 0.
    private static func halfRing(base: CGPoint, radius: CGFloat, outer: CGFloat, inner: CGFloat) -> CGPath {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: base.x - radius * outer, y: base.y))
        path.addArc(center: base, radius: radius * outer, startAngle: .pi, endAngle: 0, clockwise: true)
        if inner > 0 {
            path.addLine(to: CGPoint(x: base.x + radius * inner, y: base.y))
            path.addArc(center: base, radius: radius * inner, startAngle: 0, endAngle: .pi, clockwise: false)
        }
        path.closeSubpath()
        return path
    }

    private static func arcPath(in rect: CGRect) -> CGPath {
        let d = dome(in: rect)
        return halfRing(base: d.base, radius: d.radius, outer: outer, inner: band)
    }

    private static func corePath(in rect: CGRect) -> CGPath {
        let d = dome(in: rect)
        return halfRing(base: d.base, radius: d.radius, outer: coreRadius, inner: 0)
    }

    /// The same drawing as SVG, for Kavoom's HTML pages, in `currentColor`. Made from the same geometry as the view,
    /// so the page and the app can never differ.
    static func svg(class name: String, label: String? = "Kavoom") -> String {
        let n = Self.svgNumber
        let r = 50.0, b = 50.0
        func ring(_ outer: CGFloat, _ inner: CGFloat) -> String {
            let o = r * outer, i = r * inner
            var d = "M\(n(r - o)),\(n(b)) A\(n(o)),\(n(o)) 0 0 1 \(n(r + o)),\(n(b))"
            if inner > 0 { d += " L\(n(r + i)),\(n(b)) A\(n(i)),\(n(i)) 0 0 0 \(n(r - i)),\(n(b))" }
            return d + "Z"
        }
        let a11y = label.map { "role=\"img\" aria-label=\"\($0)\"" } ?? "aria-hidden=\"true\""
        return "<svg class=\"\(name)\" viewBox=\"0 0 100 50\" \(a11y)><path fill=\"currentColor\" d=\"\(ring(outer, band)) \(ring(coreRadius, 0))\"/></svg>"
    }

    private nonisolated static func svgNumber(_ v: CGFloat) -> String { String(format: "%.2f", v) }

    /// The mark's ink as one filled outline, fit and centered in `rect` (y up): for drawing it as a material, with a
    /// gradient, a bevel and a shadow of its own (`EmbossedWordmark`).
    static func outline(in rect: CGRect) -> CGPath {
        let path = CGMutablePath()
        path.addPath(arcPath(in: rect))
        path.addPath(corePath(in: rect))
        return path
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(arc)
        layer?.addSublayer(core)
        refreshColors()
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(Brand.name)
    }

    required init?(coder: NSCoder) { fatalError() }
    nonisolated override var isFlipped: Bool { false }

    override func layout() {
        super.layout()
        let base = Self.dome(in: bounds).base
        Tokens.Motion.withoutAnimation {
            for (shape, path) in [(arc, Self.arcPath(in: bounds)), (core, Self.corePath(in: bounds))] {
                // Grows from the base's middle.
                shape.anchorPoint = CGPoint(x: bounds.width > 0 ? base.x / bounds.width : 0.5, y: bounds.height > 0 ? base.y / bounds.height : 0)
                shape.frame = bounds
                shape.path = path
            }
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshColors()
    }

    private func refreshColors() {
        Tokens.Motion.withoutAnimation {
            arc.fillColor = cgColor(color)
            core.fillColor = cgColor(color)
        }
    }

    /// Brings the mark in from its base: the core rises and swells, the arc a beat after it.
    func drawIn(delay: CFTimeInterval = 0, total: CFTimeInterval = Tokens.Motion.Ambient.wordmark) {
        layoutSubtreeIfNeeded()
        let begin = CACurrentMediaTime() + delay
        if Tokens.Motion.reduceMotion {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = Tokens.Motion.crossfade
            fade.beginTime = begin
            fade.fillMode = .backwards
            layer?.add(fade, forKey: "fade")
            return
        }
        for (shape, start, from) in [(core, 0.0, 0.35), (arc, 0.22, 0.7)] as [(CAShapeLayer, Double, CGFloat)] {
            let grow = CABasicAnimation(keyPath: "transform.scale")
            grow.fromValue = from
            grow.toValue = 1
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            let both = CAAnimationGroup()
            both.animations = [grow, fade]
            both.duration = total * 0.6
            both.beginTime = begin + total * start
            both.fillMode = .backwards
            both.timingFunction = Tokens.Motion.easeOut
            shape.add(both, forKey: "drawIn")
        }
    }
}

/// The top of a branded window (Settings, Passwords, Import): a soft wash of the brand accent that fades into the
/// window, big display type, and the ribbon, whole, at the right, written in when it appears. No band, no hard edge. Leaves the top-left free for the traffic lights.
final class BrandBanner: NSView {
    private let wash = CAGradientLayer()
    let ribbonMark = WordmarkView()
    private let titleLabel = Label("", font: Tokens.Font.title(.semibold), color: Tokens.Color.textPrimary)
    private let subtitleLabel: NSTextField = {
        let label = NSTextField(wrappingLabelWithString: "")
        label.font = Tokens.Font.body()
        label.textColor = Tokens.Color.textSecondary
        label.isSelectable = false
        label.maximumNumberOfLines = 2
        return label
    }()
    private var themeToken: SignalToken?
    var fixedTheme: Brand.Theme? { didSet { applyTheme() } }
    private(set) var theme = Brand.Theme.navy

    var title: String = "" { didSet { applyTheme(); needsLayout = true } }
    var subtitle: String = "" { didSet { subtitleLabel.stringValue = subtitle; subtitleLabel.isHidden = subtitle.isEmpty; needsLayout = true } }
    var titleSize: CGFloat = 28 { didSet { applyTheme() } }
    /// How far below the banner the wash keeps fading, so it melts into the window.
    var washOverhang: CGFloat = 60
    /// Where the title starts, so it lines up with the content below.
    var contentInset: CGFloat = Tokens.Space.x8 { didSet { needsLayout = true } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        wash.startPoint = CGPoint(x: 0.5, y: 1)
        wash.endPoint = CGPoint(x: 0.5, y: 0)
        layer?.addSublayer(wash)
        subtitleLabel.isHidden = true
        [ribbonMark, titleLabel, subtitleLabel].forEach { addSubview($0) }
        themeToken = Brand.themeChanged.observe { [weak self] in self?.applyTheme() }
        applyTheme()
    }

    required init?(coder: NSCoder) { fatalError() }
    nonisolated override var isFlipped: Bool { true }

    private func applyTheme() {
        theme = fixedTheme ?? Brand.Theme.for(self)
        let dark = effectiveAppearance.isDark
        effectiveAppearance.performAsCurrentDrawingAppearance {
            Tokens.Motion.withoutAnimation {
                wash.colors = [theme.accent.withAlphaComponent(dark ? 0.22 : 0.16).cgColor, theme.accent.withAlphaComponent(dark ? 0.07 : 0.05).cgColor,
                               theme.accent.withAlphaComponent(0).cgColor]
                wash.locations = [0, 0.55, 1]
            }
        }
        ribbonMark.color = theme.accent.withAlphaComponent(dark ? 0.34 : 0.26)
        titleLabel.attributedStringValue = Brand.display(title, size: titleSize, color: Tokens.Color.textPrimary)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyTheme()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyTheme()
    }

    override func layout() {
        super.layout()
        Tokens.Motion.withoutAnimation {
            // The layer is flipped: the wash starts at the top and runs past the bottom edge.
            wash.frame = CGRect(x: 0, y: 0, width: bounds.width, height: bounds.height + washOverhang)
            wash.startPoint = CGPoint(x: 0.5, y: 0)
            wash.endPoint = CGPoint(x: 0.5, y: 1)
        }
        // The cell, whole: a mark at the right, level with the title, never cropped.
        let markHeight = min(bounds.height * 0.5, 56)
        let markWidth = markHeight * WordmarkView.aspect
        ribbonMark.frame = NSRect(x: bounds.width - contentInset - markWidth, y: bounds.height - Tokens.Space.x4 - markHeight - 2,
                                  width: markWidth, height: markHeight)
        let x = contentInset
        // Text stops short of the ribbon, so the two never overlap.
        let textWidth = ribbonMark.frame.minX - Tokens.Space.x5 - x
        let titleHeight = ceil(titleLabel.intrinsicContentSize.height)
        let subtitleHeight = subtitleLabel.isHidden ? 0 : ceil(subtitleLabel.sizeThatFits(NSSize(width: textWidth, height: 200)).height)
        let bottom = bounds.height - Tokens.Space.x4
        subtitleLabel.frame = NSRect(x: x, y: bottom - subtitleHeight, width: textWidth, height: subtitleHeight)
        titleLabel.frame = NSRect(x: x - 1, y: subtitleLabel.frame.minY - titleHeight - (subtitleHeight > 0 ? 2 : 0), width: textWidth, height: titleHeight)
    }
}
