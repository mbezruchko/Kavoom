import AppKit
import Metal
import QuartzCore

/// Page loading, as light running round the edge of the field that shows the page's address, in place of the line along
/// the page's top (`PageCardView.loadingField`). A soft white light with the space's color ahead of it, deeper at its
/// lead-in, sweeps round the rim, round the ends, holds at the top and laps again, and fades once the page is in.
///
/// The motion is `GlowMotion`'s, stretched to the field: on a field ten times as long the lights are ten times as long
/// and move ten times as fast, so the sidebar's field and the one across the bar above the page read alike.
///
/// Metal draws it frame by frame on a thread of its own (`GlowDrawer`): nothing the main thread does while a page loads
/// holds the light up.
///
/// The chat's field wears the same light while you type in it (`MultilineField.glowsWhileFocused`).
@MainActor
final class LoadingGlow {
    /// The glow on `field`, made the first time it's asked for; it lives as long as the field.
    static func on(_ field: NSView) -> LoadingGlow {
        if let glow = glows.object(forKey: field) { return glow }
        let glow = LoadingGlow(field: field)
        glows.setObject(glow, forKey: field)
        return glow
    }
    private static let glows = NSMapTable<NSView, LoadingGlow>.weakToStrongObjects()

    /// Whether `field` can show a load now: Metal is there, and the field is in sight in a window, not hidden, faded
    /// out or slid off it (a sidebar put away).
    static func shows(on field: NSView) -> Bool {
        guard GlowRenderer.shared != nil, let window = field.window, window.isVisible, !field.isHiddenOrHasHiddenAncestor,
              field.bounds.width >= 40, field.bounds.height >= 12 else { return false }
        var view: NSView? = field
        while let shown = view {
            if shown.alphaValue < 0.05 { return false }
            view = shown.superview
        }
        guard let content = window.contentView else { return false }
        let rect = field.convert(field.bounds, to: nil)
        return content.convert(content.bounds, to: nil).insetBy(dx: 1, dy: 1).contains(NSPoint(x: rect.midX, y: rect.midY))
    }

    private weak var field: NSView?
    private let metal = CAMetalLayer()
    private let drawer: GlowDrawer?
    private(set) var isGlowing = false
    private var settling: DispatchWorkItem?
    private var watchers: [NSObjectProtocol] = []
    private var appearanceWatch: NSKeyValueObservation?
    private var themeWatch: SignalToken?

    private init(field: NSView) {
        self.field = field
        let layer = metal
        drawer = GlowRenderer.shared.map { GlowDrawer(layer: layer, renderer: $0) }
        metal.device = GlowRenderer.shared?.device
        metal.pixelFormat = .bgra8Unorm
        metal.framebufferOnly = true
        metal.isOpaque = false
        metal.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        metal.presentsWithTransaction = false
        metal.opacity = 0
        // Over the field's own content: light on its edge, as on the button it comes from.
        metal.zPosition = 10
        metal.actions = ["bounds": NSNull(), "position": NSNull(), "frame": NSNull(), "opacity": NSNull(), "contents": NSNull(),
                         "contentsScale": NSNull(), "hidden": NSNull()]
    }

    /// The display link lives on the glow thread's run loop until it's let go.
    deinit { drawer?.invalidate() }

    /// The page started loading, or goes on: the light comes in, from the start of its loop, or keeps running.
    /// `fadeIn`: how long it takes to come in, when not the load's. `sweep`: instead of the loop, the light runs once
    /// round the field in that many seconds (`GlowMotion.sweep`), for a moment's light rather than a wait's.
    func start(fadeIn: TimeInterval? = nil, sweep: TimeInterval? = nil) {
        guard let drawer, field != nil else { return }
        settling?.cancel()
        settling = nil
        place()
        guard !isGlowing else { return }
        isGlowing = true
        watch()
        drawer.run(from: GlowMotion.hoverStart, at: CACurrentMediaTime(), still: Tokens.Motion.reduceMotion,
                   sweep: sweep.map { $0 * Tokens.Motion.debugSlowdown },
                   pace: 1 / Tokens.Motion.debugSlowdown, keepsGoing: metal.presentation().map { $0.opacity > 0.01 } ?? false)
        fade(to: 1, duration: (fadeIn ?? Self.fadeIn) * Tokens.Motion.debugSlowdown)
    }

    /// The page is in (or another page took the field): the light fades where it is, then stops drawing.
    /// `fadeOut`: how long it takes to go, when not the load's.
    func stop(animated: Bool, fadeOut: TimeInterval? = nil) {
        guard isGlowing else { return }
        isGlowing = false
        let length = animated ? (fadeOut ?? Self.fadeOut) * Tokens.Motion.debugSlowdown : 0
        fade(to: 0, duration: length)
        let settle = DispatchWorkItem { [weak self] in
            guard let self, !self.isGlowing else { return }
            self.drawer?.pause()
            self.unwatch()
        }
        settling = settle
        DispatchQueue.main.asyncAfter(deadline: .now() + length + 0.05, execute: settle)
    }

    /// Coming in slowly from nothing and going as slowly: the light should be noticed, not switched on and off.
    private static let fadeIn: TimeInterval = 0.7
    private static let fadeOut: TimeInterval = 1.0
    private static let fadeInCurve = CAMediaTimingFunction(controlPoints: 0.42, 0, 0.58, 1)
    private static let fadeOutCurve = CAMediaTimingFunction(controlPoints: 0.3, 0, 0.2, 1)

    private func fade(to opacity: Float, duration: TimeInterval) {
        let from = metal.presentation()?.opacity ?? metal.opacity
        metal.removeAnimation(forKey: "glow.fade")
        metal.opacity = opacity
        guard duration > 0, from != opacity else { return }
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = from
        animation.toValue = opacity
        animation.duration = duration
        animation.timingFunction = opacity > 0 ? Self.fadeInCurve : Self.fadeOutCurve
        metal.add(animation, forKey: "glow.fade")
    }

    // MARK: Where it draws

    /// How far the light's haze reaches past the field's edge, for a field `height` tall.
    nonisolated static func margin(height: CGFloat) -> CGFloat {
        let ring = ringWidth(height: height)
        return ceil(ring * 0.25 + ring * GlowMotion.hazeBlur * 3 + 1)
    }

    /// The bright line along the edge: as thick on the field as on the button it comes from, for its height.
    nonisolated static func ringWidth(height: CGFloat) -> CGFloat { max(1, height * 0.036) }

    /// Over the field, a margin past its edge for the haze, at the pixels the field takes on screen (the interface's
    /// own size taken in), and what the light is drawn round: the field's rounded edge.
    private func place() {
        guard let field, let host = field.layer, let drawer else { return }
        if metal.superlayer !== host { host.addSublayer(metal) }
        let size = field.bounds.size
        let margin = Self.margin(height: size.height)
        let frame = field.bounds.insetBy(dx: -margin, dy: -margin)
        let backing = field.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        let onScreen = field.convert(field.bounds, to: nil).width
        let perPoint = backing * (size.width > 0 && onScreen > 0 ? onScreen / size.width : 1)
        Tokens.Motion.withoutAnimation {
            metal.frame = frame
            metal.contentsScale = perPoint
        }
        let pixels = CGSize(width: max(1, ceil(frame.width * perPoint)), height: max(1, ceil(frame.height * perPoint)))
        if metal.drawableSize != pixels { metal.drawableSize = pixels }
        let radius = min(host.cornerRadius, size.width / 2, size.height / 2)
        let appearance = field.effectiveAppearance
        let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        // The space's own color, as its accent shows on this field's ground.
        var accent = SIMD3<Float>(0.3, 0.45, 1)
        appearance.performAsCurrentDrawingAppearance {
            if let color = Brand.Theme.for(field).accent.usingColorSpace(.sRGB) {
                accent = SIMD3(Float(color.redComponent), Float(color.greenComponent), Float(color.blueComponent))
            }
        }
        drawer.set(GlowDrawer.Shape(width: Float(size.width * perPoint), height: Float(size.height * perPoint),
                                    radius: Float(radius * perPoint), ring: Float(Self.ringWidth(height: size.height) * perPoint),
                                    drawable: SIMD2(Float(pixels.width), Float(pixels.height))),
                   palette: GlowPalette.of(accent: accent, dark: dark))
    }

    /// While it glows: kept on the field as it moves or resizes, the window's screen or the page's ink changes, and
    /// not drawn while the window is out of sight.
    private func watch() {
        guard watchers.isEmpty, let field else { return }
        field.postsFrameChangedNotifications = true
        let center = NotificationCenter.default
        watchers.append(center.addObserver(forName: NSView.frameDidChangeNotification, object: field, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if self?.isGlowing == true { self?.place() } }
        })
        watchers.append(center.addObserver(forName: NSWindow.didChangeBackingPropertiesNotification, object: nil, queue: .main) { [weak self] note in
            let window = Self.sender(note)
            MainActor.assumeIsolated {
                guard let self, self.isGlowing, let shown = self.field?.window, window == ObjectIdentifier(shown) else { return }
                self.place()
            }
        })
        watchers.append(center.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: nil, queue: .main) { [weak self] note in
            let window = Self.sender(note)
            MainActor.assumeIsolated {
                guard let self, self.isGlowing, let shown = self.field?.window, window == ObjectIdentifier(shown) else { return }
                if shown.occlusionState.contains(.visible) { self.drawer?.resume() } else { self.drawer?.pause() }
            }
        })
        // A window closed mid-load: nothing will stop the light later.
        watchers.append(center.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { [weak self] note in
            let window = Self.sender(note)
            MainActor.assumeIsolated {
                guard let self, let shown = self.field?.window, window == ObjectIdentifier(shown) else { return }
                self.stop(animated: false)
            }
        })
        // The space's color changed, or another space came in front.
        themeWatch = Brand.themeChanged.observe { [weak self] in if self?.isGlowing == true { self?.place() } }
        appearanceWatch = field.observe(\.effectiveAppearance) { [weak self] _, _ in
            MainActor.assumeIsolated { if self?.isGlowing == true { self?.place() } }
        }
    }

    /// Which window a notification is about.
    nonisolated private static func sender(_ note: Notification) -> ObjectIdentifier? {
        (note.object as AnyObject?).map(ObjectIdentifier.init)
    }

    private func unwatch() {
        watchers.forEach(NotificationCenter.default.removeObserver)
        watchers = []
        appearanceWatch = nil
        themeWatch = nil
    }

    #if DEBUG
    /// `glow state`: whether it glows, what it draws in, and the frames drawn so far.
    var debugState: String {
        "glowing=\(isGlowing) opacity=\(metal.presentation()?.opacity ?? metal.opacity) frame=\(metal.frame) drawable=\(metal.drawableSize) drawn=\(drawer?.drawn ?? -1)"
    }
    #endif
}

/// The motion of the light, frame by frame: the "Glow Button" by Louis Studios (studios.lou15.com), measured from its
/// reference at 30 fps, 163 frames a loop, played here at not much more than half its speed, its jerks smoothed out
/// and evenly round the field, so it drifts rather than races. On the button each light sat at a conic angle round
/// its middle and whipped round its ends; here a turn of that angle is once round the field's edge (0° the top's
/// middle, clockwise).
nonisolated enum GlowMotion {
    static let frames: Double = 163
    /// Seconds a loop takes: two laps of the rim, a hold at the top and a split (5.4 on the button).
    static let loop: TimeInterval = 9
    /// Where a loop starts when the light comes in: the colored light just starting to move.
    static let hoverStart: Double = 8
    /// The button the motion was measured on: its width in heights.
    static let aspect: Double = 4.4
    /// The bloom's and the haze's blur, in ring widths, and how strong the haze is.
    static let bloomBlur: CGFloat = 0.76
    static let hazeBlur: CGFloat = 1.53
    static let hazeOpacity: Float = 0.45

    // White light: rests at the top, eases into a lap, whips over the top corner, lingers, laps again, settles.
    static let white: [(Double, Double)] = [(0, 10), (12, 15), (20, 33), (30, 87), (40, 166), (48, 206), (56, 274), (62, 351), (66, 363),
                                            (70, 381), (80, 513), (88, 567), (96, 630), (104, 689), (110, 707), (124, 716), (140, 722), (152, 727)]
    // How far the colored light runs ahead of the white one, in degrees.
    static let lead: [(Double, Double)] = [(0, 89), (16, 91), (24, 88), (32, 76), (40, 64), (48, 60), (56, 56), (64, 49), (72, 47), (80, 46),
                                           (88, 38), (96, 26), (110, 30), (140, 42), (148, 46), (152, 62), (156, 80), (160, 90)]
    // Colored light fades into the white one for the hold, then splits off again.
    static let tint: [(Double, Double)] = [(0, 1), (30, 1), (50, 0.85), (54, 0.7), (57, 0.9), (62, 0.5), (68, 0.45), (76, 0.7), (84, 0.22),
                                           (94, 0.1), (100, 0), (142, 0), (148, 0.3), (154, 0.75), (160, 1)]
    // White light lengthens and picks up pink fringes once it gets going, and keeps them through the hold.
    static let bright: [(Double, Double)] = [(0, 0), (14, 0.05), (24, 0.5), (36, 1), (140, 1), (150, 0.6), (158, 0.15), (162, 0)]

    /// Monotone cubic (Fritsch–Carlson) through a track's points over one periodic loop: smooth, no overshoot, no seam.
    /// `lap`: what the value has gained by the loop's end (720° for two laps).
    struct Track {
        private let x: [Double], y: [Double], h: [Double], m: [Double]

        init(_ points: [(Double, Double)], lap: Double = 0) {
            let all = points.suffix(2).map { ($0.0 - frames, $0.1 - lap) } + points + points.prefix(2).map { ($0.0 + frames, $0.1 + lap) }
            let x = all.map(\.0), y = all.map(\.1)
            self.x = x
            self.y = y
            let n = all.count
            let h = (0..<(n - 1)).map { x[$0 + 1] - x[$0] }
            let d = (0..<(n - 1)).map { (y[$0 + 1] - y[$0]) / h[$0] }
            self.h = h
            m = (0..<n).map { i in
                if i == 0 { return d[0] }
                if i == n - 1 { return d[n - 2] }
                if d[i - 1] * d[i] <= 0 { return 0 }
                return 3 * (h[i - 1] + h[i]) / ((2 * h[i] + h[i - 1]) / d[i - 1] + (h[i] + 2 * h[i - 1]) / d[i])
            }
        }

        func callAsFunction(_ at: Double) -> Double {
            var i = 0
            while i < x.count - 2 && x[i + 1] <= at { i += 1 }
            let t = (at - x[i]) / h[i], t2 = t * t, t3 = t2 * t
            return (2 * t3 - 3 * t2 + 1) * y[i] + (t3 - 2 * t2 + t) * h[i] * m[i]
                + (-2 * t3 + 3 * t2) * y[i + 1] + (t3 - t2) * h[i] * m[i + 1]
        }
    }

    static let whiteTrack = Track(white, lap: 720)
    static let leadTrack = Track(lead)
    static let tintTrack = Track(tint)
    static let brightTrack = Track(bright)

    /// The measured button's rim, a pill `aspect` heights wide and one tall: the lights' lengths are in its heights.
    static let perimeter = 2 * (aspect - 1) + Double.pi

    /// Samples a frame of the smoothed tracks.
    static let perFrame = 4
    /// The white light's angle and the colored one's lead, each smoothed over about half a second of the loop
    /// (`smoothed`): the measured tracks speed up and stop short within a few frames, which reads as jerks on a long
    /// field.
    static let whiteSamples = smoothed(whiteTrack, lap: 720, sigma: 8)
    static let leadSamples = smoothed(leadTrack, lap: 0, sigma: 8)

    /// A track sampled `perFrame` times a frame over one loop, its steady climb (`lap` a loop) taken out, the rest
    /// smoothed with a Gaussian `sigma` frames wide, round the loop, and the climb put back.
    static func smoothed(_ track: Track, lap: Double, sigma: Double) -> [Double] {
        let n = Int(frames) * perFrame, per = Double(perFrame), climb = lap / frames
        let raw = (0..<n).map { i in track(Double(i) / per) - climb * Double(i) / per }
        let reach = Int(3 * sigma * per)
        let weights = (-reach...reach).map { exp(-pow(Double($0) / per / sigma, 2) / 2) }
        let total = weights.reduce(0, +)
        return (0..<n).map { i in
            var sum = 0.0
            for (k, weight) in weights.enumerated() { sum += raw[((i + k - reach) % n + n) % n] * weight }
            return sum / total + climb * Double(i) / per
        }
    }

    /// Where on the field the loop is turned to: a load comes in with the white light at the field's leading end, and
    /// runs along the top from there, as the line along the page did. From the top's middle, as the button has it,
    /// the light and its colored lead spent a short load on the field's right half.
    static let startTurn: Double = {
        let start = value(whiteSamples, lap: 720, at: hoverStart) / 360
        return 0.75 - (start - start.rounded(.down))
    }()

    /// A smoothed track at any frame, loops before or after included.
    static func value(_ samples: [Double], lap: Double, at frame: Double) -> Double {
        let n = samples.count, x = frame * Double(perFrame)
        let loops = (x / Double(n)).rounded(.down)
        let local = x - loops * Double(n)
        let i = min(Int(local), n - 1), t = local - Double(i)
        let next = i + 1 < n ? samples[i + 1] : samples[0] + lap
        return samples[i] + (next - samples[i]) * t + loops * lap
    }

    /// One light at a moment: where it is, as a share of the way round from the top's middle, how long it is, as a
    /// share of the rim per height of the measured button, and how strong.
    struct Light: Equatable {
        var at: Double
        var unit: Double
        var gain: Double
    }

    /// Everything the light is at `frame` of the loop: the white one, at rest or bright, and the colored one ahead of it.
    struct Look: Equatable {
        var white: Light
        var colored: Light
        /// How much of the white light is the bright, long one with pink fringes rather than the one at rest.
        var bright: Double
        /// How much of the colored light shows.
        var tint: Double
    }

    /// The light run once round the field, `progress` of the way (0 to 1): a moment's light, as typing comes to the
    /// chat's field (`MultilineField.glowsOnFocus`). In from the field's leading end and along its top, as a load's,
    /// gathering speed and easing off again, so it neither starts nor stops with a jerk; long and bright, with its
    /// color a little ahead, paling as it goes round.
    static func sweep(at progress: Double) -> Look {
        let p = min(1, max(0, progress))
        // Smootherstep: no jerk at either end. Its speed is at most 1.875 laps a sweep, halfway.
        let travelled = p * p * p * (p * (p * 6 - 15) + 10)
        let speed = 30 * p * p * (p - 1) * (p - 1) / 1.875
        let place = 0.75 + travelled
        // A share of the rim per unit of the light tables: longer as it speeds up, as the loop's light streaks.
        let unit = 0.075 * (1 + 0.5 * speed)
        func light(_ at: Double) -> Light { Light(at: at - at.rounded(.down), unit: unit, gain: 1 - 0.12 * speed) }
        return Look(white: light(place), colored: light(place + 0.06), bright: 1, tint: 0.9 - 0.45 * p)
    }

    static func look(at frame: Double) -> Look {
        let f = frame.truncatingRemainder(dividingBy: frames) + (frame < 0 ? frames : 0)
        func clamp(_ v: Double) -> Double { min(1, max(0, v)) }
        // A turn of the angle is once round the field, evenly: no whip round its ends. Arcs run a little shorter
        // there, and stretch and dim a little as they speed up.
        func light(colored: Bool) -> Light {
            func degrees(_ t: Double) -> Double { value(whiteSamples, lap: 720, at: t) + (colored ? value(leadSamples, lap: 0, at: t) : 0) }
            let a = degrees(f)
            let speed = abs(degrees(f + 0.5) - degrees(f - 0.5)) / 360 * perimeter
            let ends = 0.8 + 0.2 * abs(cos(a * .pi / 180))
            let place = a / 360 + startTurn
            return Light(at: place - place.rounded(.down), unit: ends * (1 + 0.8 * speed) / perimeter,
                         gain: 1 / (1 + pow(speed / 0.9, 2)))
        }
        return Look(white: light(colored: false), colored: light(colored: true), bright: clamp(brightTrack(f)), tint: clamp(tintTrack(f)))
    }
}

/// The colors the light is made of, for a field on a dark or a light ground.
nonisolated struct GlowPalette: Sendable, Equatable {
    var core: SIMD3<Float>
    var blue: SIMD3<Float>
    var magenta: SIMD3<Float>
    /// 0: light, as on the button's black, nearly adding to what's under it; 1: painted over, as a light field needs.
    var cover: Float
    var strength: Float
    /// How much of the bloom and haze round the sharp line shows: painted on a light field they'd smudge.
    var halo: Float

    static let blue = SIMD3<Float>(0x3b, 0x2c, 0xff) / 255
    static let magenta = SIMD3<Float>(0xf0, 0x50, 0xff) / 255
    static let onDark = GlowPalette(core: SIMD3(1, 1, 1), blue: blue, magenta: magenta, cover: 0, strength: 1, halo: 1)
    /// White light would vanish on a light field: its core is a deep indigo there.
    static let onLight = GlowPalette(core: SIMD3<Float>(0.22, 0.16, 0.78), blue: blue, magenta: magenta, cover: 1, strength: 0.9, halo: 0.5)

    /// The light in a space's color (`accent`, sRGB): the colored light's core in the space's hue, vivid, and its
    /// lead-in a little round the wheel and deeper, as the button's blue runs ahead of its magenta. On a light field
    /// the white core is a deep shade of the same hue. A gray space's light stays near white.
    static func of(accent: SIMD3<Float>, dark: Bool) -> GlowPalette {
        let (hue, saturation) = hueAndSaturation(accent)
        // The two colors a little further apart round the wheel, as light split at a glass's edge is.
        let vivid = rgb(hue: hue + 0.02, saturation: saturation * 0.95, brightness: dark ? 0.9 : 0.85)
        let lead = rgb(hue: hue - 0.07, saturation: saturation * 1.05, brightness: dark ? 0.78 : 0.72)
        // Not a white lamp: the core is the edge of a glass catching the light, a pale shade of the space's color, and
        // the bloom and haze round it are faint, so it reads as the rim bending what's behind it more than as a glow.
        if dark {
            let rim = (SIMD3<Float>(1, 1, 1) * 0.55 + vivid * 0.45) * 0.62
            return GlowPalette(core: rim, blue: lead, magenta: vivid, cover: 0, strength: 0.8, halo: 0.38)
        }
        let core = rgb(hue: hue, saturation: max(saturation, 0.15) * 1.2, brightness: 0.45)
        return GlowPalette(core: core, blue: lead, magenta: vivid, cover: 1, strength: 0.62, halo: 0.3)
    }

    /// Hue (0–1) and saturation of an sRGB color, as HSB has them.
    static func hueAndSaturation(_ c: SIMD3<Float>) -> (Float, Float) {
        let high = max(c.x, c.y, c.z), low = min(c.x, c.y, c.z), span = high - low
        guard high > 0, span > 0.0001 else { return (0, 0) }
        var hue: Float
        if high == c.x { hue = (c.y - c.z) / span } else if high == c.y { hue = 2 + (c.z - c.x) / span } else { hue = 4 + (c.x - c.y) / span }
        hue /= 6
        if hue < 0 { hue += 1 }
        return (hue, span / high)
    }

    static func rgb(hue: Float, saturation: Float, brightness: Float) -> SIMD3<Float> {
        let h = (hue - hue.rounded(.down)) * 6, s = min(1, max(0, saturation)), v = min(1, max(0, brightness))
        let sector = Int(h) % 6, f = h - h.rounded(.down)
        let p = v * (1 - s), q = v * (1 - s * f), t = v * (1 - s * (1 - f))
        switch sector {
        case 0: return SIMD3(v, t, p)
        case 1: return SIMD3(q, v, p)
        case 2: return SIMD3(p, v, t)
        case 3: return SIMD3(p, q, v)
        case 4: return SIMD3(t, p, v)
        default: return SIMD3(v, p, q)
        }
    }
}

/// The Metal device, queue and the pipeline that draws the light; nil where there's no Metal.
nonisolated final class GlowRenderer: @unchecked Sendable {
    static let shared: GlowRenderer? = GlowRenderer()

    let device: MTLDevice
    let queue: MTLCommandQueue
    private let lock = NSLock()
    private var compiled: MTLRenderPipelineState?

    /// Nil until the shader has compiled, a moment after the first glow is asked for.
    var pipeline: MTLRenderPipelineState? { lock.withLock { compiled } }

    private init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        self.device = device
        self.queue = queue
        device.makeLibrary(source: Self.source, options: nil) { [weak self] library, error in
            guard let self, let library else {
                if let error { NSLog("Kavoom loading glow: \(error.localizedDescription)") }
                return
            }
            let description = MTLRenderPipelineDescriptor()
            description.vertexFunction = library.makeFunction(name: "glowVertex")
            description.fragmentFunction = library.makeFunction(name: "glowFragment")
            description.colorAttachments[0].pixelFormat = .bgra8Unorm
            let state = try? device.makeRenderPipelineState(descriptor: description)
            self.lock.withLock { self.compiled = state }
        }
    }

    /// One triangle over the whole drawable; each pixel finds the nearest point of the field's rounded edge, how far
    /// along the edge that is and how far in, and adds up the lights there: the sharp ring just inside the edge, its
    /// bloom and its haze (`GlowMotion`'s tables, in heights of the measured button).
    static let source = #"""
    #include <metal_stdlib>
    using namespace metal;

    constant float4 REST[15] = {
        float4(0, 1, 0, 0), float4(0.165, 1, 0, 0), float4(0.22, 0.8, 0.15, 0), float4(0.27, 0.62, 0.18, 0),
        float4(0.32, 0.48, 0.15, 0.05), float4(0.37, 0.38, 0.15, 0.07), float4(0.42, 0.28, 0.2, 0.1),
        float4(0.47, 0.2, 0.2, 0.1), float4(0.52, 0.15, 0.2, 0.08), float4(0.62, 0.1, 0.2, 0.05),
        float4(0.72, 0.07, 0.17, 0.03), float4(0.87, 0.03, 0.15, 0.02), float4(1.03, 0, 0.14, 0.01),
        float4(1.2, 0, 0.08, 0), float4(1.32, 0, 0, 0) };
    constant float4 BRIGHT[15] = {
        float4(0, 1.2, 0, 0), float4(0.31, 1.2, 0, 0), float4(0.37, 0.85, 0.05, 0.2), float4(0.42, 0.55, 0.05, 0.45),
        float4(0.47, 0.32, 0.15, 0.5), float4(0.52, 0.18, 0.3, 0.45), float4(0.57, 0.1, 0.4, 0.35),
        float4(0.62, 0.06, 0.55, 0.2), float4(0.67, 0.05, 0.45, 0.12), float4(0.72, 0.06, 0.25, 0.08),
        float4(0.77, 0.08, 0.1, 0.03), float4(0.82, 0.06, 0.07, 0.02), float4(0.88, 0.04, 0.05, 0),
        float4(0.99, 0.015, 0.01, 0), float4(1.07, 0, 0, 0) };
    constant float4 TINT[23] = {
        float4(-1.1, 0, 0, 0), float4(-0.96, 0, 0.27, 0), float4(-0.83, 0, 0.6, 0), float4(-0.69, 0, 0.95, 0),
        float4(-0.56, 0, 1, 0), float4(-0.43, 0, 1, 0.12), float4(-0.36, 0, 0.9, 0.3), float4(-0.3, 0, 0.5, 0.6),
        float4(-0.23, 0, 0.3, 0.8), float4(-0.165, 0.03, 0.05, 1), float4(0.23, 0.03, 0.05, 1), float4(0.3, 0, 0.15, 0.8),
        float4(0.36, 0, 0.3, 0.6), float4(0.43, 0, 0.45, 0.35), float4(0.5, 0, 0.55, 0.22), float4(0.56, 0, 0.45, 0.18),
        float4(0.69, 0, 0.37, 0.17), float4(0.83, 0, 0.33, 0.15), float4(0.96, 0, 0.17, 0.15), float4(1.09, 0, 0.17, 0.1),
        float4(1.36, 0, 0.12, 0.07), float4(1.62, 0, 0.07, 0.04), float4(2.15, 0, 0, 0) };

    static float3 light(constant float4 *table, int count, float d) {
        if (d <= table[0].x || d >= table[count - 1].x) return float3(0);
        int i = 1;
        while (table[i].x < d) i++;
        float4 a = table[i - 1], b = table[i];
        return mix(a.yzw, b.yzw, (d - a.x) / (b.x - a.x));
    }

    // Winitzki's approximation, within 1e-3.
    static float erfa(float x) {
        float x2 = x * x;
        float t = x2 * (1.2732395 + 0.147 * x2) / (1.0 + 0.147 * x2);
        return sign(x) * sqrt(1.0 - exp(-t));
    }

    // A band from `lo` to `hi` (distance in from the edge), blurred by `sigma`.
    static float band(float e, float lo, float hi, float sigma) {
        float k = 0.70710678 / max(sigma, 0.001);
        return 0.5 * (erfa((hi - e) * k) - erfa((lo - e) * k));
    }

    // Length along the edge of a rounded rectangle (straight halves a, b, corner radius r, y down) from the top's
    // middle, clockwise, to the point nearest p.
    static float along(float2 p, float a, float b, float r) {
        float arc = M_PI_F * r * 0.5;
        float2 q = abs(p) - float2(a, b);
        if (q.x > 0 && q.y > 0) {
            if (p.x > 0 && p.y < 0) { float2 v = float2(p.x - a, p.y + b); return a + r * atan2(v.x, -v.y); }
            if (p.x > 0) { float2 v = float2(p.x - a, p.y - b); return a + arc + 2 * b + r * atan2(v.y, v.x); }
            if (p.y > 0) { float2 v = float2(p.x + a, p.y - b); return 3 * a + 2 * arc + 2 * b + r * atan2(-v.x, v.y); }
            float2 v = float2(p.x + a, p.y + b);
            return 3 * a + 3 * arc + 4 * b + r * atan2(-v.y, -v.x);
        }
        if (q.x > q.y) return p.x > 0 ? a + arc + (p.y + b) : 3 * a + 3 * arc + 2 * b + (b - p.y);
        if (p.y < 0) return p.x >= 0 ? p.x : 4 * a + 4 * arc + 4 * b + p.x;
        return a + 2 * arc + 2 * b + (a - p.x);
    }

    static float around(float d, float perimeter) { return d - perimeter * floor(d / perimeter + 0.5); }

    vertex float4 glowVertex(uint id [[vertex_id]]) {
        float2 p = float2((id << 1) & 2, id & 2);
        return float4(p * 2.0 - 1.0, 0.0, 1.0);
    }

    // u: 0 size.xy, 2 a, 3 b, 4 radius, 5 perimeter, 6 ring, 7 bloom sigma, 8 haze sigma, 9 haze opacity,
    // 10 white at, 11 white unit, 12 rest, 13 bright, 14 colored at, 15 colored unit, 16 tint,
    // 17 core rgb, 20 blue rgb, 23 magenta rgb, 26 cover, 27 strength, 28 halo
    fragment float4 glowFragment(float4 position [[position]], constant float *u [[buffer(0)]]) {
        float2 p = position.xy - float2(u[0], u[1]) * 0.5;
        float a = u[2], b = u[3], r = u[4], perimeter = u[5], ring = u[6];
        float2 q = abs(p) - float2(a, b);
        float e = -(length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r);
        float reach = 3.0 * u[8];
        if (e < -0.25 * ring - reach || e > 1.25 * ring + reach) return float4(0);
        float s = along(p, a, b, r);
        float3 c = float3(0);
        float dw = fabs(around(s - u[10], perimeter)) / u[11];
        c += u[12] * light(REST, 15, dw) + u[13] * light(BRIGHT, 15, dw);
        c += u[16] * light(TINT, 23, around(s - u[14], perimeter) / u[15]);
        float sharp = saturate(e + 0.5) - saturate(e - ring + 0.5);
        float w = sharp + u[28] * (band(e, -0.25 * ring, 1.25 * ring, u[7]) + u[9] * band(e, -0.25 * ring, 1.25 * ring, u[8]));
        float3 core = float3(u[17], u[18], u[19]), blue = float3(u[20], u[21], u[22]), magenta = float3(u[23], u[24], u[25]);
        float3 color = saturate((core * c.x + blue * c.y + magenta * c.z) * w) * u[27];
        // Light: as much cover as its brightest channel, so over a dark field it adds up nearly as light does. Painted:
        // as much as there is light, so a deep color shows on a light field.
        float alpha = u[26] > 0 ? saturate((c.x + c.y + c.z) * w) * u[27] : max(color.r, max(color.g, color.b));
        return float4(min(color, float3(alpha)), alpha);
    }
    """#
}

/// Draws one field's light on the glow thread, one frame each time the display asks, from what the main thread last
/// told it (`set`, `run`, `pause`).
nonisolated final class GlowDrawer: NSObject, CAMetalDisplayLinkDelegate, @unchecked Sendable {
    /// The field's edge, in the drawable's pixels.
    struct Shape: Equatable {
        var width: Float
        var height: Float
        var radius: Float
        var ring: Float
        var drawable: SIMD2<Float>
    }

    private struct Scene {
        var shape = Shape(width: 0, height: 0, radius: 0, ring: 1, drawable: .zero)
        var palette = GlowPalette.onDark
        /// The loop's frame at `start`, and whether it stands still at rest (Reduce Motion).
        var from: Double = 0
        var start: CFTimeInterval = 0
        var still = false
        /// Once round in this many seconds from `start`, in place of the loop.
        var sweep: TimeInterval?
        /// 1, or slower for checking the motion (`Tokens.Motion.debugSlowdown`).
        var pace: Double = 1
    }

    private let layer: CAMetalLayer
    private let renderer: GlowRenderer
    private let lock = NSLock()
    private var scene = Scene()
    /// Glow thread only.
    private var link: CAMetalDisplayLink?
    private var drewStill = false
    private var frameAt: (frame: Double, time: CFTimeInterval)?
    private(set) var drawn = 0

    init(layer: CAMetalLayer, renderer: GlowRenderer) {
        self.layer = layer
        self.renderer = renderer
    }

    func set(_ shape: Shape, palette: GlowPalette) {
        lock.withLock {
            scene.shape = shape
            scene.palette = palette
        }
        GlowThread.shared.perform { [self] in if lock.withLock({ scene.still }) { drewStill = false; link?.isPaused = false } }
    }

    /// Starts drawing from `frame` of the loop at `time`, or, while the light is still fading out (`keepsGoing`), goes
    /// on from where it is.
    func run(from frame: Double, at time: CFTimeInterval, still: Bool, sweep: TimeInterval? = nil, pace: Double, keepsGoing: Bool) {
        GlowThread.shared.perform { [self] in
            lock.withLock {
                if !keepsGoing || scene.still != still || sweep != nil {
                    scene.from = still ? 0 : frame
                    scene.start = time
                } else if let last = frameAt {
                    scene.from = last.frame
                    scene.start = last.time
                }
                scene.still = still
                scene.sweep = sweep
                scene.pace = pace
            }
            drewStill = false
            if link == nil {
                let link = CAMetalDisplayLink(metalLayer: layer)
                link.delegate = self
                link.preferredFrameLatency = 1
                link.add(to: .current, forMode: .default)
                self.link = link
            }
            link?.isPaused = false
        }
    }

    func pause() { GlowThread.shared.perform { [self] in link?.isPaused = true } }
    func invalidate() {
        GlowThread.shared.perform { [self] in
            link?.invalidate()
            link = nil
        }
    }
    func resume() { GlowThread.shared.perform { [self] in drewStill = false; link?.isPaused = false } }

    func metalDisplayLink(_ link: CAMetalDisplayLink, needsUpdate update: CAMetalDisplayLink.Update) {
        let scene = lock.withLock { self.scene }
        guard let pipeline = renderer.pipeline, scene.shape.width > 0 else { return }
        let time = update.targetPresentationTimestamp
        let frame = scene.still ? 0 : scene.from + (time - scene.start) * GlowMotion.frames / GlowMotion.loop * scene.pace
        let look = !scene.still && scene.sweep != nil ? GlowMotion.sweep(at: (time - scene.start) / max(scene.sweep ?? 1, 0.01)) : GlowMotion.look(at: frame)
        frameAt = (frame, time)
        let drawable = update.drawable
        let texture = drawable.texture
        // The drawable a moment behind a resize: what's drawn keeps to the size it has.
        let fit = scene.shape.drawable.x > 0 ? Float(texture.width) / scene.shape.drawable.x : 1
        var u = Self.uniforms(scene.shape, scene.palette, look, scale: fit)
        u[0] = Float(texture.width)
        u[1] = Float(texture.height)
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        guard let buffer = renderer.queue.makeCommandBuffer(), let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.setRenderPipelineState(pipeline)
        u.withUnsafeBytes { encoder.setFragmentBytes($0.baseAddress!, length: $0.count, index: 0) }
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        buffer.present(drawable)
        buffer.commit()
        drawn += 1
        // At rest it needs drawing once.
        if scene.still {
            if drewStill { link.isPaused = true }
            drewStill = true
        }
    }

    /// What the shader is told for one frame (its `u`).
    static func uniforms(_ shape: Shape, _ palette: GlowPalette, _ look: GlowMotion.Look, scale: Float = 1) -> [Float] {
        let w = shape.width * scale, h = shape.height * scale
        let r = min(shape.radius * scale, w / 2, h / 2), ring = shape.ring * scale
        let a = w / 2 - r, b = h / 2 - r
        let perimeter = 4 * a + 4 * b + 2 * .pi * r
        let unit = Double(perimeter)
        var u = [Float](repeating: 0, count: 29)
        u[0] = shape.drawable.x * scale
        u[1] = shape.drawable.y * scale
        u[2] = a; u[3] = b; u[4] = r; u[5] = perimeter; u[6] = ring
        u[7] = ring * Float(GlowMotion.bloomBlur)
        u[8] = ring * Float(GlowMotion.hazeBlur)
        u[9] = GlowMotion.hazeOpacity
        u[10] = Float(look.white.at * unit)
        u[11] = Float(max(look.white.unit * unit, 0.001))
        u[12] = Float((1 - look.bright) * look.white.gain)
        u[13] = Float(look.bright * look.white.gain)
        u[14] = Float(look.colored.at * unit)
        u[15] = Float(max(look.colored.unit * unit, 0.001))
        u[16] = Float(look.tint * look.colored.gain)
        u[17] = palette.core.x; u[18] = palette.core.y; u[19] = palette.core.z
        u[20] = palette.blue.x; u[21] = palette.blue.y; u[22] = palette.blue.z
        u[23] = palette.magenta.x; u[24] = palette.magenta.y; u[25] = palette.magenta.z
        u[26] = palette.cover
        u[27] = palette.strength
        u[28] = palette.halo
        return u
    }
}

/// The thread the glows draw on: a run loop of its own, so the display's frames come whatever the main thread is doing.
nonisolated final class GlowThread: Thread, @unchecked Sendable {
    static let shared: GlowThread = {
        let thread = GlowThread()
        thread.name = "Kavoom loading glow"
        thread.qualityOfService = .userInteractive
        thread.start()
        thread.ready.wait()
        return thread
    }()

    private let ready = DispatchSemaphore(value: 0)
    private var loop: CFRunLoop?

    override func main() {
        loop = CFRunLoopGetCurrent()
        // A port, so the run loop has something to wait on and never returns at once.
        RunLoop.current.add(NSMachPort(), forMode: .default)
        ready.signal()
        while true { _ = RunLoop.current.run(mode: .default, before: .distantFuture) }
    }

    func perform(_ block: @escaping @Sendable () -> Void) {
        CFRunLoopPerformBlock(loop, CFRunLoopMode.defaultMode.rawValue, block)
        CFRunLoopWakeUp(loop)
    }
}
