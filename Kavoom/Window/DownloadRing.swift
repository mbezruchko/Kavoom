import AppKit

/// The space's accent drawn over a Downloads button's own circle as downloads run, exactly on it, so nothing changes
/// size as one starts or ends, and a check in the same circle for a moment when they're done: the bar's Downloads
/// (`TopBarView.downloadsButton`), as the sidebar's has it (`SidebarView.updateDownloads`).
@MainActor
final class DownloadRing {
    private weak var button: IconButton?
    /// The size of the symbols the button's circle stands among (`DownloadGlyph.circle(glyph:)`).
    private let glyph: CGFloat
    private let ring = CAShapeLayer()
    private var wasDownloading = false
    private var themeToken: SignalToken?

    init(button: IconButton, glyph: CGFloat) {
        self.button = button
        self.glyph = glyph
        ring.fillColor = nil
        // A hair heavier than the glyph's line, so the accent covers it cleanly.
        ring.lineWidth = DownloadGlyph.line * DownloadGlyph.circle(glyph: glyph) / DownloadGlyph.circle + 0.3
        ring.lineCap = .round
        ring.strokeEnd = 0
        ring.opacity = 0
        themeToken = Brand.themeChanged.observe { [weak self] in self?.tint() }
    }

    /// On the button's circle at its size now; call as the button is laid out.
    func layout() {
        guard let button, let host = button.layer else { return }
        if ring.superlayer !== host { host.addSublayer(ring) }
        let b = button.bounds
        guard ring.frame != b else { return }
        let d = DownloadGlyph.circle(glyph: glyph)
        let rect = CGRect(x: (b.width - d) / 2, y: (b.height - d) / 2, width: d, height: d)
        // Starts at the top and runs clockwise, as the system's own progress rings do: the button's layer counts y
        // downward, so the top is -90° and growing angles turn clockwise on screen.
        let path = CGMutablePath()
        path.addArc(center: CGPoint(x: rect.midX, y: rect.midY), radius: d / 2, startAngle: -.pi / 2, endAngle: 1.5 * .pi, clockwise: false)
        Tokens.Motion.withoutAnimation {
            ring.path = path
            ring.frame = b
        }
        tint()
    }

    /// `active` downloads coming, `progress` of the way together (0…1); `landed`: one has just finished.
    func update(active: Int, progress: Double, landed: Bool = false) {
        layout()
        let downloading = active > 0
        // The fill only moves forward while a download runs, easing from wherever it is on screen to the new amount.
        let target = downloading ? CGFloat(max(0.04, min(progress, 1))) : (wasDownloading ? 1 : 0)
        let to = downloading && wasDownloading ? max(target, ring.strokeEnd) : target
        if to != ring.strokeEnd {
            let ease = CABasicAnimation(keyPath: "strokeEnd")
            ease.fromValue = ring.presentation()?.strokeEnd ?? ring.strokeEnd
            ease.toValue = to
            ease.duration = downloading ? 0.35 : 0.2
            ease.timingFunction = CAMediaTimingFunction(name: downloading ? .linear : .easeOut)
            Tokens.Motion.withoutAnimation { ring.strokeEnd = to }
            ring.add(ease, forKey: "progress")
        }
        // Comes and goes with a short fade, never in a single frame.
        let opacity: Float = downloading ? 1 : 0
        if ring.opacity != opacity {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = ring.presentation()?.opacity ?? ring.opacity
            fade.toValue = opacity
            fade.duration = Tokens.Motion.selection
            fade.timingFunction = Tokens.Motion.easeOut
            Tokens.Motion.withoutAnimation { ring.opacity = opacity }
            ring.add(fade, forKey: "fade")
        }
        // Done: the button says so itself (`DownloadDone`), and says when it has; a download paused, cancelled or
        // failed doesn't.
        if landed, let button {
            isCelebrating = true
            DownloadDone.play(on: button, glyph: glyph) { [weak self] in
                self?.isCelebrating = false
                self?.onSettled?()
            }
        }
        wasDownloading = downloading
    }

    /// The button is saying a download's done (`DownloadDone`).
    private(set) var isCelebrating = false
    /// Its saying so is over: the button can go if nothing else keeps it.
    var onSettled: (() -> Void)?

    /// In this window's space accent, resolved for light or dark.
    func tint() {
        guard let button else { return }
        Tokens.Motion.withoutAnimation { ring.strokeColor = button.cgColor(Brand.Theme.for(button).accent) }
    }
}

/// A download done, said by its button: the arrow drops into the circle and goes, as the file has landed; a green check
/// draws itself in as the circle swells a touch and settles; a moment later the check goes and the
/// arrow comes back from above. Quiet and short, a hint rather than a show.
@MainActor
enum DownloadDone {
    /// How long the check stays before the arrow comes back.
    static let holds: TimeInterval = 1.3

    /// Buttons saying so now: a second download done meanwhile doesn't start it over on top.
    private static var playing: Set<ObjectIdentifier> = []

    static func play(on button: IconButton, glyph: CGFloat, completion: (() -> Void)? = nil) {
        let id = ObjectIdentifier(button)
        guard !playing.contains(id) else { return }
        playing.insert(id)
        let completion = { playing.remove(id); completion?() }
        let slow = Tokens.Motion.debugSlowdown
        guard let host = button.layer, button.bounds.width > 0, !Tokens.Motion.reduceMotion else {
            // Reduce Motion: the check for a moment, then the arrow, in place.
            button.glyph = DownloadGlyph.image(.check, glyph: glyph)
            DispatchQueue.main.asyncAfter(deadline: .now() + holds * slow) {
                button.glyph = DownloadGlyph.image(.arrow, glyph: glyph)
                completion()
            }
            return
        }
        let b = button.bounds
        let circle = DownloadGlyph.circle(glyph: glyph), k = circle / 13.6
        let width = DownloadGlyph.line * circle / DownloadGlyph.circle
        let c = CGPoint(x: b.midX, y: b.midY)
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: c.x + x * k, y: c.y + y * k) }
        func stroke(_ path: CGPath, _ color: NSColor) -> CAShapeLayer {
            let layer = CAShapeLayer()
            layer.frame = b
            layer.path = path
            layer.fillColor = nil
            layer.strokeColor = button.cgColor(color)
            layer.lineWidth = width
            layer.lineCap = .round
            layer.lineJoin = .round
            host.addSublayer(layer)
            return layer
        }
        // The button's layer counts y downward, as the glyph's drawing does.
        let arrowPath = CGMutablePath()
        arrowPath.move(to: p(0, -3.6)); arrowPath.addLine(to: p(0, 3.4))
        arrowPath.move(to: p(-2.9, 0.6)); arrowPath.addLine(to: p(0, 3.5)); arrowPath.addLine(to: p(2.9, 0.6))
        let checkPath = CGMutablePath()
        checkPath.move(to: p(-3.1, 0.2)); checkPath.addLine(to: p(-0.9, 2.5)); checkPath.addLine(to: p(3.3, -2.4))

        button.glyph = DownloadGlyph.image(.empty, glyph: glyph)
        // In the layers' own time, which runs slower when the window is slowed to be filmed.
        let now = host.convertTime(CACurrentMediaTime(), from: nil)
        func animate(_ layer: CALayer, _ keyPath: String, from: Any, to: Any, at delay: TimeInterval, for duration: TimeInterval,
                     timing: CAMediaTimingFunction = Tokens.Motion.easeOut, key: String) {
            let animation = CABasicAnimation(keyPath: keyPath)
            animation.fromValue = from
            animation.toValue = to
            animation.beginTime = now + delay * slow
            animation.duration = duration * slow
            animation.timingFunction = timing
            animation.fillMode = .both
            animation.isRemovedOnCompletion = false
            layer.add(animation, forKey: key)
        }
        // The arrow drops into the circle and goes.
        let leaving = stroke(arrowPath, button.tint)
        animate(leaving, "transform.translation.y", from: 0, to: 3 * k, at: 0, for: 0.22, timing: CAMediaTimingFunction(name: .easeIn), key: "drop")
        animate(leaving, "opacity", from: 1, to: 0, at: 0, for: 0.22, timing: CAMediaTimingFunction(name: .easeIn), key: "fade")
        // The check draws itself in, green: done and fine (the user's call).
        let check = stroke(checkPath, Tokens.Color.success)
        check.strokeEnd = 0
        animate(check, "strokeEnd", from: 0, to: 1, at: 0.14, for: 0.34, key: "draw")
        // The circle swells a touch as the check lands, and settles.
        let middle = CGPoint(x: (0.5 - host.anchorPoint.x) * b.width, y: (0.5 - host.anchorPoint.y) * b.height)
        func scaled(_ s: CGFloat) -> NSValue {
            NSValue(caTransform3D: CATransform3DConcat(CATransform3DConcat(CATransform3DMakeTranslation(-middle.x, -middle.y, 0),
                                                                           CATransform3DMakeScale(s, s, 1)),
                                                       CATransform3DMakeTranslation(middle.x, middle.y, 0)))
        }
        let pop = CAKeyframeAnimation(keyPath: "transform")
        pop.values = [scaled(1), scaled(1.14), scaled(0.98), scaled(1)]
        pop.keyTimes = [0, 0.4, 0.75, 1]
        pop.beginTime = now + 0.18 * slow
        pop.duration = 0.5 * slow
        pop.timingFunctions = [Tokens.Motion.easeOut, CAMediaTimingFunction(name: .easeInEaseOut), CAMediaTimingFunction(name: .easeInEaseOut)]
        host.add(pop, forKey: "done.pop")

        DispatchQueue.main.asyncAfter(deadline: .now() + (0.5 + holds) * slow) { MainActor.assumeIsolated {
            // The check goes; the arrow comes back from above.
            let back = stroke(arrowPath, button.tint)
            let at = host.convertTime(CACurrentMediaTime(), from: nil)
            @MainActor func come(_ layer: CALayer, _ keyPath: String, from: Any, to: Any, key: String) {
                let animation = CABasicAnimation(keyPath: keyPath)
                animation.fromValue = from
                animation.toValue = to
                animation.beginTime = at
                animation.duration = 0.3 * slow
                animation.timingFunction = Tokens.Motion.easeOut
                animation.fillMode = .both
                animation.isRemovedOnCompletion = false
                layer.add(animation, forKey: key)
            }
            come(check, "opacity", from: 1, to: 0, key: "fade")
            come(back, "transform.translation.y", from: -3 * k, to: 0, key: "drop")
            come(back, "opacity", from: 0, to: 1, key: "fade")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.32 * slow) { MainActor.assumeIsolated {
                button.glyph = DownloadGlyph.image(.arrow, glyph: glyph)
                [leaving, check, back].forEach { $0.removeFromSuperlayer() }
                completion()
            } }
        } }
    }
}
