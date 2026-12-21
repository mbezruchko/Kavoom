import AppKit

/// The curated set of space tints. One color per space colors the whole window frame.
/// Light values are pale enough for dark text, dark values deep enough for light text.
enum SpaceColor: String, nonisolated Codable, CaseIterable {
    case snow, graphite, ink, sky, sage, sand, rose, lavender, mint, peach

    /// The color a new space or profile gets: the first with a hue that none has yet, else, once all are taken,
    /// the next of `fallback` in turn.
    static func next(unused used: [SpaceColor], fallback: [SpaceColor] = allCases) -> SpaceColor {
        let taken = Set(used)
        return allCases.first { !$0.isNeutral && !taken.contains($0) } ?? fallback[used.count % fallback.count]
    }

    /// Without a hue: pure white, gray and black. A gradient or a hue doesn't apply to them.
    var isNeutral: Bool { self == .snow || self == .graphite || self == .ink }

    /// A colour this version doesn't know (saved by a newer one) reads as graphite, rather than making the whole
    /// library unreadable.
    nonisolated init(from decoder: Decoder) throws {
        self = SpaceColor(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .graphite
    }

    var name: String {
        switch self {
        case .snow: String(localized: "White", comment: "Name of a curated space color, in the space editor.")
        case .graphite: String(localized: "Graphite", comment: "Name of a curated space color, in the space editor.")
        case .ink: String(localized: "Black", comment: "Name of a curated space color, in the space editor.")
        case .sky: String(localized: "Sky", comment: "Name of a curated space color, in the space editor.")
        case .sage: String(localized: "Sage", comment: "Name of a curated space color, in the space editor.")
        case .sand: String(localized: "Sand", comment: "Name of a curated space color, in the space editor.")
        case .rose: String(localized: "Rose", comment: "Name of a curated space color, in the space editor.")
        case .lavender: String(localized: "Lavender", comment: "Name of a curated space color, in the space editor.")
        case .mint: String(localized: "Mint", comment: "Name of a curated space color, in the space editor.")
        case .peach: String(localized: "Peach", comment: "Name of a curated space color, in the space editor.")
        }
    }

    /// Where each curated color sits on the wheel (red at 0). Chosen so the set reads as a family: neighbors far
    /// enough apart to tell at a glance, none of them loud.
    private var wheelHue: Double? {
        switch self {
        case .snow, .graphite, .ink: nil
        case .sky: 0.585
        case .sage: 0.29
        case .sand: 0.11
        case .rose: 0.935
        case .lavender: 0.765
        case .mint: 0.46
        case .peach: 0.055
        }
    }

    /// The window frame color: for the hues, one soft lightness and one gentle chroma in OKLCH (`Tokens.Frame`), so
    /// every curated color weighs the same and any two of them sit well side by side; a deep, quiet tint of the same
    /// hue at night.
    var background: NSColor {
        switch self {
        // White and black are pure, day and night alike: the two you can count on to be exactly that.
        case .snow: return Tokens.Color.hex(0xFFFFFF)
        case .graphite: return Tokens.Color.dynamic(light: Tokens.Color.hex(0xE4E4E2), dark: Tokens.Color.hex(0x1F1F21))
        case .ink: return Tokens.Color.hex(0x000000)
        default:
            let h = wheelHue ?? 0.6
            // Blue reads louder than the others at the same chroma on a screen: sky is a step dustier.
            let k = self == .sky ? 0.78 : 1
            return Tokens.Color.dynamic(light: Self.tone(hue: h, lightness: Tokens.Frame.lightness, chroma: Tokens.Frame.chroma * k),
                                        dark: Self.tone(hue: h, lightness: Tokens.Frame.darkLightness, chroma: Tokens.Frame.darkChroma * k))
        }
    }

    /// A wheel hue at an OKLCH lightness and chroma, eased off where a screen can't show that much color.
    static func tone(hue: Double, lightness: Double, chroma: Double) -> NSColor {
        let angle = okHue(hue)
        var c = chroma
        var rgb = OKLab.rgb(l: lightness, a: c * cos(angle), b: c * sin(angle))
        while !OKLab.inGamut(rgb), c > 0.002 {
            c *= 0.94
            rgb = OKLab.rgb(l: lightness, a: c * cos(angle), b: c * sin(angle))
        }
        let e = rgb.map { OKLab.encode(min(max($0, 0), 1)) }
        return NSColor(srgbRed: e[0], green: e[1], blue: e[2], alpha: 1)
    }

    /// Any hue, at the same tuned lightness as the curated tints, so every choice looks right in both modes.
    static let defaultIntensity = 0.4

    static func background(hue: Double, intensity: Double = defaultIntensity) -> NSColor {
        let t = min(max(intensity, 0), 1)
        // At the default strength, exactly a curated color's softness; stronger or fainter around it.
        let k = 0.4 + 1.5 * t
        return Tokens.Color.dynamic(light: tone(hue: hue, lightness: Tokens.Frame.lightness, chroma: Tokens.Frame.chroma * k),
                                    dark: tone(hue: hue, lightness: Tokens.Frame.darkLightness, chroma: Tokens.Frame.darkChroma * k))
    }

    /// A space's color: `hue` (red at 0, as on any color wheel), `depth` from near white (0) to deep (1), and `tint`,
    /// how much of the hue it has, from none (white, a gray or black at that depth) to all of it. Mixed in OKLCH, so
    /// every hue at one depth is equally light: a yellow and a blue at the same depth weigh the same, and the window's
    /// mode can follow depth alone.
    static func paint(hue: Double, depth: Double, tint: Double = 1) -> NSColor {
        let d = min(max(depth, 0), 1)
        // Soft through the middle; the very ends of the range run out to pure white and true black, so the lightest
        // and darkest a space can be are exactly that.
        let lightness: Double
        if d < 0.04 { lightness = 1 - (1 - 0.94740) * d / 0.04 }
        else if d > 0.9 { lightness = 0.354 * (1 - d) / 0.1 }
        else { lightness = 0.975 - 0.69 * d }
        // A whisper of color when pale, richest around halfway, a little quieter again in the deep.
        let rise = min(d / 0.5, 1)
        let most = 0.02 + 0.13 * rise * rise * (3 - 2 * rise) - 0.03 * max(0, d - 0.65) / 0.35
        // The color fades out into true black at the very end, as it does into white at the other.
        var chroma = most * min(max(tint, 0), 1) * min(1, lightness / 0.12) * min(1, (1 - lightness) / 0.04)
        let angle = okHue(hue)
        // Some hues can't be that rich at that lightness on a screen: back off until it fits.
        var rgb = OKLab.rgb(l: lightness, a: chroma * cos(angle), b: chroma * sin(angle))
        while !OKLab.inGamut(rgb), chroma > 0.002 {
            chroma *= 0.94
            rgb = OKLab.rgb(l: lightness, a: chroma * cos(angle), b: chroma * sin(angle))
        }
        let c = rgb.map { OKLab.encode(min(max($0, 0), 1)) }
        return NSColor(srgbRed: c[0], green: c[1], blue: c[2], alpha: 1)
    }

    /// The depth whose gray is this white (0 black, 1 white), as near as depths reach: how see-through spaces from
    /// before 0.4, washed in plain white to black, keep their shade.
    static func depth(ofWhite white: Double) -> Double {
        let lightness = cbrt(OKLab.decode(CGFloat(min(max(white, 0), 1))))
        // `paint`'s lightness, run backward, ends and all.
        if lightness > 0.9474 { return min(max(0.04 * (1 - lightness) / (1 - 0.9474), 0), 0.04) }
        if lightness < 0.354 { return min(max(1 - 0.1 * lightness / 0.354, 0.9), 1) }
        return min(max((0.975 - lightness) / 0.69, 0), 1)
    }

    /// A shade of a wheel hue with WCAG relative luminance `luminance`, for accents made from a space's color. Mixed
    /// in OKLCH like the window itself, so the hue you see stays put as it gets lighter or darker: shading by HSB
    /// numbers instead drifts it (deep blues go lavender and read as purple, oranges go brown). `chroma` is as
    /// colorful as it gets, eased off where the screen can't show that much at the lightness needed.
    static func shade(hue: Double, luminance target: Double, chroma: Double) -> NSColor {
        let angle = okHue(hue)
        var low = 0.0, high = 1.0
        var rgb = [0.0, 0.0, 0.0]
        for _ in 0..<28 {
            let lightness = (low + high) / 2
            var c = chroma
            rgb = OKLab.rgb(l: lightness, a: c * cos(angle), b: c * sin(angle))
            while !OKLab.inGamut(rgb), c > 0.002 {
                c *= 0.94
                rgb = OKLab.rgb(l: lightness, a: c * cos(angle), b: c * sin(angle))
            }
            let y = 0.2126 * rgb[0] + 0.7152 * rgb[1] + 0.0722 * rgb[2]
            if y < target { low = lightness } else { high = lightness }
        }
        let c = rgb.map { OKLab.encode(min(max($0, 0), 1)) }
        return NSColor(srgbRed: c[0], green: c[1], blue: c[2], alpha: 1)
    }

    /// The OKLCH hue angle of a wheel hue, so the wheel keeps its familiar order: red, orange, yellow, green, blue.
    static func okHue(_ hue: Double) -> Double {
        let pure = NSColor(hue: CGFloat(hue.truncatingRemainder(dividingBy: 1) + (hue < 0 ? 1 : 0)), saturation: 1, brightness: 1, alpha: 1)
            .usingColorSpace(.sRGB) ?? .red
        let lab = OKLab.lab(r: OKLab.decode(pure.redComponent), g: OKLab.decode(pure.greenComponent), b: OKLab.decode(pure.blueComponent))
        return atan2(lab.b, lab.a)
    }

    static func swatch(hue: Double) -> NSColor {
        Tokens.Color.dynamic(light: NSColor(hue: hue, saturation: 0.5, brightness: 0.8, alpha: 1),
                             dark: NSColor(hue: hue, saturation: 0.45, brightness: 0.85, alpha: 1))
    }

    /// The hue of this tint, for placing it on the slider.
    var hue: Double {
        if let wheelHue { return wheelHue }
        let c = (swatch.usingColorSpace(.sRGB) ?? swatch)
        return Double(c.hueComponent)
    }

    /// A stronger version of the color, for small swatches and the space dot: the same hue, deeper and richer.
    var swatch: NSColor {
        switch self {
        case .snow: return Tokens.Color.dynamic(light: Tokens.Color.hex(0xFFFFFF), dark: Tokens.Color.hex(0xF2F2F7))
        case .graphite: return Tokens.Color.dynamic(light: Tokens.Color.hex(0x8E8E93), dark: Tokens.Color.hex(0x98989D))
        case .ink: return Tokens.Color.dynamic(light: Tokens.Color.hex(0x1C1C1E), dark: Tokens.Color.hex(0x000000))
        default:
            let h = wheelHue ?? 0.6
            return Tokens.Color.dynamic(light: Self.tone(hue: h, lightness: 0.7, chroma: 0.105),
                                        dark: Self.tone(hue: h, lightness: 0.76, chroma: 0.095))
        }
    }
}

/// A folder's or a tab group's color, as the dots in its menu offer it: one of seven presets, or one of your own from
/// the wheel beside the last dot (a hue, and how much of it). Kept as a string (`BookmarkFolder.color`,
/// `TabGroup.color`): a preset's name, or "custom:<hue>,<amount>". Every color sits at one OKLCH lightness and
/// chroma, as the space colors do, so any of them looks right on any space: the area is a tinted glass over the space,
/// a quiet tone of the hue about half see-through, so the space shows through it as through a filter; the folder's
/// name and stack in a muted shade of the hue, deep by day (3:1 on its glass and up, for a bold name) and pale at night.
struct FolderColor: Hashable {
    enum Preset: String, CaseIterable {
        case red, orange, yellow, green, blue, purple, pink

        /// Where it sits on the wheel (red at 0).
        var hue: Double {
            switch self {
            case .red: 0
            case .orange: 0.07
            case .yellow: 0.13
            case .green: 0.38
            case .blue: 0.6
            case .purple: 0.75
            case .pink: 0.92
            }
        }

        var title: String {
            switch self {
            case .red: String(localized: "Red", comment: "Name of a folder's or a group's color, the tooltip of its dot in the folder's menu.")
            case .orange: String(localized: "Orange", comment: "Name of a folder's or a group's color, the tooltip of its dot in the folder's menu.")
            case .yellow: String(localized: "Yellow", comment: "Name of a folder's or a group's color, the tooltip of its dot in the folder's menu.")
            case .green: String(localized: "Green", comment: "Name of a folder's or a group's color, the tooltip of its dot in the folder's menu.")
            case .blue: String(localized: "Blue", comment: "Name of a folder's or a group's color, the tooltip of its dot in the folder's menu.")
            case .purple: String(localized: "Purple", comment: "Name of a folder's or a group's color, the tooltip of its dot in the folder's menu.")
            case .pink: String(localized: "Pink", comment: "Name of a folder's or a group's color, the tooltip of its dot in the folder's menu.")
            }
        }
    }

    /// The preset, nil for a color of your own.
    let preset: Preset?
    /// Where it sits on the wheel (red at 0).
    let hue: Double
    /// How much of the hue, from none (a gray) to a preset's fullness (1).
    let amount: Double

    init(_ preset: Preset) {
        self.preset = preset
        hue = preset.hue
        amount = 1
    }

    /// A color of your own, from the wheel.
    init(hue: Double, amount: Double) {
        preset = nil
        self.hue = (hue.truncatingRemainder(dividingBy: 1) + 1).truncatingRemainder(dividingBy: 1)
        self.amount = min(max(amount, 0), 1)
    }

    /// The color kept as `id`; nil for none, and for one this version can't read (a newer one's).
    init?(id: String?) {
        guard let id else { return nil }
        if let preset = Preset(rawValue: id) { self.init(preset); return }
        guard id.hasPrefix(Self.customPrefix) else { return nil }
        let parts = id.dropFirst(Self.customPrefix.count).split(separator: ",").compactMap { Double($0) }
        guard parts.count == 2, parts.allSatisfy(\.isFinite) else { return nil }
        self.init(hue: parts[0], amount: parts[1])
    }

    static let presets = Preset.allCases.map { FolderColor($0) }
    private static let customPrefix = "custom:"

    /// How it's kept.
    var id: String { preset?.rawValue ?? Self.customPrefix + String(format: "%.4f,%.3f", hue, amount) }
    var isCustom: Bool { preset == nil }
    /// Its name, for its dot's tooltip.
    var title: String { preset?.title ?? Self.customTitle }
    static var customTitle: String { String(localized: "Custom", comment: "Tooltip of the last dot at the top of a folder's or a group's context menu: shows a color wheel for a color of your own.") }

    /// Its dot in the menu: the hue at its fullest that still sits with the rest.
    var swatch: NSColor { made.swatch }
    /// The area behind the folder's rows.
    var fill: NSColor { made.fill }
    /// The hairline round the area.
    var edge: NSColor { made.edge }
    /// The folder's name and its stack.
    var ink: NSColor { made.ink }

    private struct Made { let swatch, fill, edge, ink: NSColor }
    /// Worked out once each, as rows ask for them on every configure; a wheel's drag makes many, so it's let go
    /// once it holds more than a few dozen.
    private static var made: [FolderColor: Made] = [:]
    private var made: Made {
        if let known = Self.made[self] { return known }
        let h = hue, k = amount
        func tone(_ l: Double, _ c: Double, _ alpha: CGFloat = 1) -> NSColor { SpaceColor.tone(hue: h, lightness: l, chroma: c * k).withAlphaComponent(alpha) }
        func shade(_ y: Double, _ c: Double) -> NSColor { SpaceColor.shade(hue: h, luminance: y, chroma: c * k) }
        // The dots, the area and its name all a step brighter and more colorful than they were, together, so the area
        // reads as the dot it was picked with, without shouting.
        let made = Made(swatch: Tokens.Color.dynamic(light: tone(0.7, 0.18), dark: tone(0.75, 0.17)),
                        fill: Tokens.Color.dynamic(light: tone(0.8, 0.1, 0.45), dark: tone(0.55, 0.09, 0.42)),
                        edge: Tokens.Color.dynamic(light: tone(0.62, 0.1, 0.26), dark: tone(0.7, 0.075, 0.24), highLight: tone(0.55, 0.1), highDark: tone(0.72, 0.08)),
                        ink: Tokens.Color.dynamic(light: shade(0.15, 0.16), dark: shade(0.45, 0.13), highLight: shade(0.08, 0.12), highDark: shade(0.55, 0.09)))
        if Self.made.count > 64 { Self.made = [:] }
        Self.made[self] = made
        return made
    }
}

/// Björn Ottosson's OKLab, the perceptual space behind `SpaceColor.paint` and `SpaceColor.shade`.
enum OKLab {
    static func rgb(l: Double, a: Double, b: Double) -> [Double] {
        let l1 = pow(l + 0.3963377774 * a + 0.2158037573 * b, 3)
        let m1 = pow(l - 0.1055613458 * a - 0.0638541728 * b, 3)
        let s1 = pow(l - 0.0894841775 * a - 1.2914855480 * b, 3)
        return [4.0767416621 * l1 - 3.3077115913 * m1 + 0.2309699292 * s1,
                -1.2684380046 * l1 + 2.6097574011 * m1 - 0.3413193965 * s1,
                -0.0041960863 * l1 - 0.7034186147 * m1 + 1.7076147010 * s1]
    }

    static func lab(r: Double, g: Double, b: Double) -> (l: Double, a: Double, b: Double) {
        let l1 = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m1 = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s1 = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        return (0.2104542553 * l1 + 0.7936177850 * m1 - 0.0040720468 * s1,
                1.9779984951 * l1 - 2.4285922050 * m1 + 0.4505937099 * s1,
                0.0259040371 * l1 + 0.7827717662 * m1 - 0.8086757660 * s1)
    }

    static func inGamut(_ rgb: [Double]) -> Bool { rgb.allSatisfy { $0 >= -0.0005 && $0 <= 1.0005 } }

    /// Linear light to sRGB, and back.
    static func encode(_ x: Double) -> Double { x <= 0.0031308 ? 12.92 * x : 1.055 * pow(x, 1 / 2.4) - 0.055 }
    static func decode(_ x: CGFloat) -> Double { let x = Double(x); return x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
}

/// How much of its space's color the glass over the page takes (Tint in the space editor): the chroma of the color it's
/// washed with, in OKLCH, its lightness and alpha kept, so the glass is no more or less see-through for it.
enum GlassTint {
    /// The middle of the slider: the color as it is, as glass was before Tint.
    static let standard = 0.5
    /// The chroma the far end reaches, where the color's lightness can show that much.
    nonisolated(unsafe) static var vivid = 0.13

    /// `color` at `tint`: 0 neutral, `standard` (or nil) as it is, 1 vivid. `hue` (a wheel hue) gives the way to go
    /// for a color with too little of its own to tell.
    static func tinted(_ color: NSColor, by tint: Double?, hue: Double? = nil) -> NSColor {
        let t = min(max(tint ?? standard, 0), 1)
        guard abs(t - standard) > 0.001 else { return color }
        return NSColor(name: nil) { appearance in
            var result = color
            appearance.performAsCurrentDrawingAppearance {
                guard let resolved = color.usingColorSpace(.sRGB) else { return }
                result = shifted(resolved, to: t, hue: hue)
            }
            return result
        }
    }

    /// A resolved sRGB color with its chroma moved for `t`.
    static func shifted(_ color: NSColor, to t: Double, hue: Double?) -> NSColor {
        let lab = OKLab.lab(r: OKLab.decode(color.redComponent), g: OKLab.decode(color.greenComponent), b: OKLab.decode(color.blueComponent))
        let chroma = (lab.a * lab.a + lab.b * lab.b).squareRoot()
        let own = chroma > 0.004 ? atan2(lab.b, lab.a) : nil
        // A gray with no hue to go toward stays gray.
        guard let angle = own ?? hue.map(SpaceColor.okHue) ?? (t < standard ? 0 : nil) else { return color }
        var c = t < standard ? chroma * t / standard : chroma + (max(chroma, vivid) - chroma) * (t - standard) / (1 - standard)
        var rgb = OKLab.rgb(l: lab.l, a: c * cos(angle), b: c * sin(angle))
        while !OKLab.inGamut(rgb), c > 0.002 {
            c *= 0.94
            rgb = OKLab.rgb(l: lab.l, a: c * cos(angle), b: c * sin(angle))
        }
        let e = rgb.map { OKLab.encode(min(max($0, 0), 1)) }
        return NSColor(srgbRed: e[0], green: e[1], blue: e[2], alpha: color.alphaComponent)
    }
}
