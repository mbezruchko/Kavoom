import AppKit
import QuartzCore
import os

/// Marks a moment worth lining up with frames (a slide starting, a switch landing). Debug builds only, and only while
/// `PerfProbe` runs; a points-of-interest signpost too, for Instruments.
@inline(__always)
func perfMark(_ name: @autoclosure () -> String) {
    #if DEBUG
    guard PerfProbe.current != nil else { return }
    PerfProbe.current?.mark(name())
    #endif
}

#if DEBUG
/// Debug timing over a whole scenario: every display refresh the main thread saw (and the one it aimed at), every
/// stretch the main thread was busy, and the marks the code made, all on `CACurrentMediaTime`'s clock (the same as
/// ScreenCaptureKit's display times), written as JSON when it stops.
@MainActor
final class PerfProbe: NSObject {
    static var current: PerfProbe?
    private static let signposter = OSSignposter(subsystem: "com.mbezruchko.kavoom.perf", category: .pointsOfInterest)

    private let path: String
    private let wall = Date().timeIntervalSince1970
    private let media = CACurrentMediaTime()
    private var ticks: [(Double, Double)] = []
    private var busy: [(Double, Double)] = []
    private var marks: [(Double, String)] = []
    private var awake: Double?
    private var link: CADisplayLink?
    private var observer: CFRunLoopObserver?

    init(path: String) { self.path = path }

    static func start(_ path: String, in view: NSView) {
        current?.stop()
        let probe = PerfProbe(path: path)
        current = probe
        probe.begin(in: view)
    }

    private func begin(in view: NSView) {
        let link = view.displayLink(target: self, selector: #selector(tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 120, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
        let activities = CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeWaiting.rawValue
        let observer = CFRunLoopObserverCreateWithHandler(nil, activities, true, CFIndex.max) { [weak self] _, activity in
            MainActor.assumeIsolated {
                guard let self else { return }
                let now = CACurrentMediaTime()
                if activity == .afterWaiting {
                    self.awake = now
                } else if let awake = self.awake {
                    if now - awake > 0.002 { self.busy.append((awake, now)) }
                    self.awake = nil
                }
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        self.observer = observer
    }

    /// A 60 ms busy spin on the main thread, marked: a stretch any profiler sees, to line its clock up with this one.
    func pulse() {
        mark("pulse")
        let start = CACurrentMediaTime()
        var x = 0.0
        while CACurrentMediaTime() - start < 0.06 { x += sin(x + 1) }
        if x == .infinity { mark("never") }
    }

    func mark(_ name: String) {
        marks.append((CACurrentMediaTime(), name))
        Self.signposter.emitEvent("mark", "\(name, privacy: .public)")
    }

    @objc private func tick(_ link: CADisplayLink) {
        ticks.append((CACurrentMediaTime(), link.targetTimestamp))
    }

    func stop() {
        link?.invalidate()
        link = nil
        if let observer { CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes) }
        observer = nil
        if Self.current === self { Self.current = nil }
        let json: [String: Any] = [
            "wall": wall, "media": media,
            "ticks": ticks.map { [$0.0, $0.1] },
            "busy": busy.map { [$0.0, $0.1] },
            "marks": marks.map { ["t": $0.0, "name": $0.1] },
        ]
        if let data = try? JSONSerialization.data(withJSONObject: json) { try? data.write(to: URL(fileURLWithPath: path)) }
    }
}
#endif
