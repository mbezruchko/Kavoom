import AppKit
import Testing
import WebKit
@testable import Kavoom

/// Settings › Appearance › Interface size: the whole window drawn larger or smaller by its content view's bounds,
/// pages held at the screen's own points inside it.
@MainActor
struct InterfaceScaleTests {
    private final class Flipped: NSView {
        override var isFlipped: Bool { true }
    }

    /// An offscreen window whose content is drawn at `scale`.
    private func window(scale: CGFloat, size: NSSize = NSSize(width: 800, height: 600)) -> (NSWindow, NSView) {
        let window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: size.width, height: size.height),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let content = Flipped(frame: NSRect(origin: .zero, size: size))
        content.wantsLayer = true
        window.contentView = content
        InterfaceScale.fit(content, scale: scale)
        return (window, content)
    }

    @Test func theSizesRunFromSmallerToLargerWithTheUsualAmongThem() {
        #expect(InterfaceScale.steps.contains(1))
        #expect(InterfaceScale.steps == InterfaceScale.steps.sorted())
        #expect(InterfaceScale.nearestStep(to: 1.3) == 1.25)
        #expect(InterfaceScale.nearestStep(to: 0.5) == InterfaceScale.steps.first)
        #expect(InterfaceScale.percent(1.25) == "125%")
    }

    /// The old Settings › Appearance › Sidebar size becomes the nearest whole interface size, once.
    @Test func theSidebarSizeCarriesOver() throws {
        let name = "InterfaceScaleTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(InterfaceScale.load(from: defaults) == 1)
        defaults.set("large", forKey: "SidebarSize")
        #expect(InterfaceScale.load(from: defaults) == 1.1)
        #expect(defaults.string(forKey: "SidebarSize") == nil)
        #expect(InterfaceScale.load(from: defaults) == 1.1)
        defaults.removeObject(forKey: "InterfaceScale")
        defaults.set("small", forKey: "SidebarSize")
        #expect(InterfaceScale.load(from: defaults) == 0.9)
        defaults.removeObject(forKey: "InterfaceScale")
        defaults.set("medium", forKey: "SidebarSize")
        #expect(InterfaceScale.load(from: defaults) == 1)
        #expect(defaults.object(forKey: "InterfaceScale") == nil)
        defaults.set(1.3, forKey: "InterfaceScale")
        #expect(InterfaceScale.load(from: defaults) == 1.25)
    }

    /// Done by hand inside scaled bounds, autoresizing comes out as AppKit's own in a view that isn't scaled.
    @Test func subviewsMoveAsAppKitWouldMoveThem() {
        let masks: [NSView.AutoresizingMask] = [[.width, .height], [.minXMargin], [.maxXMargin, .minYMargin], [.width, .minXMargin, .maxXMargin],
                                                [.minXMargin, .maxXMargin, .minYMargin, .maxYMargin], [.height, .maxYMargin], []]
        for mask in masks {
            let parent = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
            let child = NSView(frame: NSRect(x: 20, y: 30, width: 100, height: 60))
            child.autoresizingMask = mask
            parent.addSubview(child)
            let start = child.frame
            parent.setFrameSize(NSSize(width: 420, height: 150))
            let mine = InterfaceScale.autoresized(start, mask: mask, from: NSSize(width: 300, height: 200), to: NSSize(width: 420, height: 150))
            #expect(abs(mine.minX - child.frame.minX) < 0.01 && abs(mine.minY - child.frame.minY) < 0.01, "\(mask)")
            #expect(abs(mine.width - child.frame.width) < 0.01 && abs(mine.height - child.frame.height) < 0.01, "\(mask)")
        }
    }

    /// The content lays out in its usual points, as many as fit the window at the size, and keeps the size as the
    /// window resizes, its subviews following their masks.
    @Test func aWindowsContentIsDrawnAtTheSize() {
        let (window, content) = window(scale: 1.25)
        defer { window.close() }
        #expect(content.frame.size == NSSize(width: 800, height: 600))
        #expect(content.bounds.size == NSSize(width: 640, height: 480))
        #expect(content.pointScale == 1.25)
        let sheet = NSView(frame: content.bounds)
        sheet.autoresizingMask = [.width, .height]
        content.addSubview(sheet)
        let old = content.bounds.size
        window.setContentSize(NSSize(width: 1000, height: 700))
        InterfaceScale.fit(content, from: old, scale: 1.25)
        #expect(content.bounds.size == NSSize(width: 800, height: 560))
        #expect(sheet.frame.size == content.bounds.size)
    }

    /// A page's holder undoes the size: what's in it is laid out in the screen's points, so WebKit draws it as at
    /// 100%; it follows its frame as it changes, and its (0, 0) sits on a whole pixel, where a page drawn from it
    /// stays sharp.
    @Test func aPageStaysAtTheScreensPoints() {
        let (window, content) = window(scale: 1.1)
        defer { window.close() }
        let holder = ActualSizeView(frame: NSRect(x: 13, y: 7, width: 300, height: 200))
        let page = NSView(frame: holder.room)
        page.autoresizingMask = [.width, .height]
        holder.addSubview(page)
        content.addSubview(holder)
        #expect(abs(holder.undoneScale - 1.1) < 0.0001)
        #expect(abs(holder.bounds.width - 330) < 0.001 && abs(holder.bounds.height - 220) < 0.001)
        #expect(abs(page.pointScale - 1) < 0.0001)
        #expect(abs(page.frame.width - 330) < 0.001 && abs(page.frame.height - 220) < 0.001)
        holder.frame = NSRect(x: 41, y: 9, width: 500, height: 300)
        #expect(abs(holder.bounds.width - 550) < 0.001 && abs(holder.bounds.height - 330) < 0.001)
        #expect(abs(page.frame.width - 550) < 0.001 && abs(page.frame.height - 330) < 0.001)
        let backing = window.backingScaleFactor
        let zero = holder.convert(NSPoint.zero, to: nil)
        #expect(abs(zero.x * backing - (zero.x * backing).rounded()) < 0.001)
        #expect(abs(zero.y * backing - (zero.y * backing).rounded()) < 0.001)
        // Into a window that isn't drawn larger, at the frame that keeps what's in it the same size: never resized on
        // the way.
        let (plain, plainContent) = self.window(scale: 1)
        defer { plain.close() }
        var sizes: [NSSize] = []
        page.postsFrameChangedNotifications = true
        let watch = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: page, queue: nil) { _ in
            MainActor.assumeIsolated { sizes.append(page.frame.size) }
        }
        defer { NotificationCenter.default.removeObserver(watch) }
        holder.move(into: plainContent, at: NSRect(origin: .zero, size: holder.frameSize(keepingItsPointsIn: plainContent)))
        #expect(holder.undoneScale == 1)
        #expect(abs(page.frame.width - 550) < 0.001 && abs(page.frame.height - 330) < 0.001)
        #expect(sizes.allSatisfy { abs($0.width - 550) < 0.001 && abs($0.height - 330) < 0.001 })
    }

    /// ⇧⌘+ and ⇧⌘− go a step at a time, and stop at the smallest and largest.
    @Test func theShortcutsStepThroughTheSizes() {
        #expect(InterfaceScale.step(from: 1, by: 1) == 1.1)
        #expect(InterfaceScale.step(from: 1.1, by: 1) == 1.25)
        #expect(InterfaceScale.step(from: 1, by: -1) == 0.9)
        #expect(InterfaceScale.step(from: 1.5, by: 1) == 1.5)
        #expect(InterfaceScale.step(from: 0.8, by: -1) == 0.8)
        // From a size between steps, the nearest one's neighbour.
        #expect(InterfaceScale.step(from: 1.12, by: 1) == 1.25)
    }

    private final class Loading: NSObject, WKNavigationDelegate {
        var done: CheckedContinuation<Void, Never>?
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { done?.resume(); done = nil }
    }

    /// A real page through changes of the interface size: it fills its holder's points, and WebKit's own views in it
    /// fill it. AppKit's layout measured a mask's "as wide as the holder" against the holder's frame, a tenth less at
    /// 110%, and WebKit laid its drawing out by that: the page drew clipped, and more so with every change.
    @Test func aPagesOwnViewsFillItThroughEveryChange() async throws {
        let (window, content) = window(scale: 1)
        defer { window.close() }
        // AppKit's constraint-based layout on in the window, as views with constraints in Kavoom's put it.
        let pinned = NSView()
        pinned.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(pinned)
        NSLayoutConstraint.activate([pinned.leadingAnchor.constraint(equalTo: content.leadingAnchor), pinned.topAnchor.constraint(equalTo: content.topAnchor),
                                     pinned.widthAnchor.constraint(equalToConstant: 10), pinned.heightAnchor.constraint(equalToConstant: 10)])
        let holder = ActualSizeView(frame: NSRect(x: 20, y: 10, width: 600, height: 400))
        holder.autoresizingMask = [.width, .height]
        content.addSubview(holder)
        let web = WKWebView(frame: holder.room, configuration: WKWebViewConfiguration())
        web.autoresizingMask = [.width, .height]
        holder.addSubview(web)
        let loading = Loading()
        web.navigationDelegate = loading
        await withCheckedContinuation { done in
            loading.done = done
            web.loadHTMLString("<html><body style='margin:0;background:#00f'></body></html>", baseURL: nil)
        }
        func check(_ scale: CGFloat) {
            InterfaceScale.fit(content, scale: scale)
            content.layoutSubtreeIfNeeded()
            holder.refit()
            content.layoutSubtreeIfNeeded()
            #expect(abs(holder.undoneScale - scale) < 0.0001)
            #expect(InterfaceScale.same(web.frame.size, holder.bounds.size), "\(scale): page \(web.frame.size) in \(holder.bounds.size)")
            // Within a pixel: WebKit puts its own view on whole pixels.
            let pixel = 1 / window.backingScaleFactor + 0.001
            for inner in web.subviews where inner.autoresizingMask.contains([.width, .height]) {
                #expect(abs(inner.frame.width - web.bounds.width) <= pixel && abs(inner.frame.height - web.bounds.height) <= pixel,
                        "\(scale): \(type(of: inner)) \(inner.frame.size) in \(web.bounds.size)")
            }
        }
        #expect(web.subviews.contains { $0.autoresizingMask.contains([.width, .height]) }, "WebKit's own view fills the page")
        for scale: CGFloat in [1.1, 1.25, 0.9, 1, 1.1] { check(scale) }
        // Out of the holder it has its own mask back, for wherever it goes next.
        web.removeFromSuperview()
        #expect(web.autoresizingMask == [.width, .height])
    }

    /// The window's own parts follow its content: the traffic lights go where the content's points say, and say
    /// their size in them; the window's smallest size keeps the same room for the content.
    @Test func theTrafficLightsAndTheSmallestSizeFollowTheContent() throws {
        let window = BrowserWindow(contentRect: NSRect(x: -20000, y: -20000, width: 1000, height: 700))
        defer { window.close() }
        let content = Flipped(frame: NSRect(x: 0, y: 0, width: 1000, height: 700))
        window.contentView = content
        InterfaceScale.fit(content, scale: 1.25)
        window.interfaceScaleChanged()
        #expect(window.contentScale == 1.25)
        #expect(window.minSize == NSSize(width: 700, height: 500))
        let close = try #require(window.standardWindowButton(.closeButton))
        let height = close.frame.height
        #expect(abs(window.trafficLightHeight - height / 1.25) < 0.001)
        window.trafficLightOrigin = NSPoint(x: 12, y: 10)
        let shown = close.convert(close.bounds, to: nil)
        #expect(shown.minX == 15)
        #expect(abs((window.frame.height - shown.maxY) - 12.5) < 0.01)
        let real = try #require(window.standardWindowButton(.zoomButton)).frame.maxX - close.frame.minX
        #expect(abs(window.trafficLightsWidth * 1.25 - real) < 2)
    }

    /// At a size that isn't a whole number of pixels to a point, the traffic lights still land on whole pixels, and
    /// so does the title bar they're in: between them, Core Animation would draw them resampled, soft.
    @Test func theTrafficLightsStayOnWholePixels() throws {
        for scale in InterfaceScale.steps {
            let window = BrowserWindow(contentRect: NSRect(x: -20000, y: -20000, width: 1000, height: 700))
            defer { window.close() }
            let content = Flipped(frame: NSRect(x: 0, y: 0, width: 1000, height: 700))
            window.contentView = content
            InterfaceScale.fit(content, scale: scale)
            window.interfaceScaleChanged()
            window.trafficLightOrigin = NSPoint(x: 18, y: 9.3)
            let close = try #require(window.standardWindowButton(.closeButton))
            let backing = window.backingScaleFactor
            func onPixel(_ value: CGFloat) -> Bool { abs(value * backing - (value * backing).rounded()) < 0.001 }
            let shown = close.convert(close.bounds, to: nil)
            #expect(onPixel(shown.minX) && onPixel(shown.minY), "\(scale): \(shown)")
            let container = try #require(close.superview?.superview)
            #expect(onPixel(container.frame.minY) && onPixel(container.frame.height), "\(scale): \(container.frame)")
            // Within half a pixel of where the content's points put them.
            #expect(abs(shown.minX - 18 * scale) <= 0.5 / backing + 0.001)
            #expect(abs((window.frame.height - shown.maxY) - 9.3 * scale) <= 0.5 / backing + 0.001)
        }
    }

    /// Only the interface size is undone: a view drawing a page larger or smaller on purpose (a swipe's picture with
    /// the mini player's page live in it, the mini player showing its video's part) has the page drawn so, never laid
    /// out at another size.
    @Test func aPageDrawnScaledOnPurposeKeepsItsSize() {
        let (window, content) = window(scale: 1.25)
        defer { window.close() }
        let holder = ActualSizeView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let page = NSView(frame: holder.room)
        page.autoresizingMask = [.width, .height]
        holder.addSubview(page)
        content.addSubview(holder)
        #expect(abs(page.frame.width - 500) < 0.001 && abs(page.frame.height - 375) < 0.001)
        // Into a host drawing what's in it at a quarter of its size, put together out of the window and then shown,
        // as `PageCardView.hostVideo` does.
        let host = NSView(frame: NSRect(x: 20, y: 20, width: 100, height: 75))
        host.autoresizesSubviews = false
        let size = holder.frame.size
        holder.removeFromSuperview()
        holder.autoresizingMask = []
        host.addSubview(holder)
        holder.frame = NSRect(origin: .zero, size: size)
        host.bounds = host.convert(page.bounds, from: page)
        content.addSubview(host)
        #expect(abs(host.pointScale - 0.3125) < 0.0001)
        #expect(abs(holder.undoneScale - 1.25) < 0.0001)
        #expect(abs(page.frame.width - 500) < 0.001 && abs(page.frame.height - 375) < 0.001)
        // A host taking its size again, the page as before.
        host.frame = NSRect(x: 20, y: 20, width: 160, height: 120)
        holder.needsLayout = true
        content.layoutSubtreeIfNeeded()
        #expect(abs(page.frame.width - 500) < 0.001 && abs(page.frame.height - 375) < 0.001)
        // In a window that isn't drawn at the interface size, sized to keep its points, the same.
        let (plain, plainContent) = self.window(scale: 1)
        defer { plain.close() }
        let zoomed = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 150))
        zoomed.autoresizesSubviews = false
        plainContent.addSubview(zoomed)
        zoomed.bounds = NSRect(x: 0, y: 0, width: 100, height: 75)
        holder.move(into: zoomed, at: NSRect(origin: .zero, size: holder.frameSize(keepingItsPointsIn: zoomed)))
        #expect(holder.undoneScale == 1)
        #expect(abs(holder.frame.width - 500) < 0.001 && abs(holder.frame.height - 375) < 0.001)
        #expect(abs(page.frame.width - 500) < 0.001 && abs(page.frame.height - 375) < 0.001)
    }

    /// A layer drawn by hand lands on whole pixels, as many across as down, where a point isn't whole pixels; where
    /// it is, it's left exactly where it was.
    @Test func handDrawnPicturesLandOnWholePixels() {
        for scale in InterfaceScale.steps {
            let (window, content) = window(scale: scale)
            defer { window.close() }
            let row = NSView(frame: NSRect(x: 13, y: 7, width: 200, height: 30))
            content.addSubview(row)
            let icon = NSView(frame: NSRect(x: 9, y: 6, width: 18, height: 18))
            row.addSubview(icon)
            let rect = icon.onWholePixels(icon.bounds)
            let backing = window.backingScaleFactor
            let pixels = backing * scale
            if abs(pixels - pixels.rounded()) < 0.001 {
                #expect(rect == icon.bounds, "\(scale)")
                continue
            }
            let shown = icon.convert(rect, to: nil)
            func onPixel(_ value: CGFloat) -> Bool { abs(value * backing - (value * backing).rounded()) < 0.001 }
            #expect(onPixel(shown.minX) && onPixel(shown.minY) && onPixel(shown.width) && onPixel(shown.height), "\(scale): \(shown)")
            #expect(abs(shown.width - shown.height) < 0.001)
            #expect(abs(shown.width * backing - (18 * pixels).rounded()) < 0.001, "\(scale): \(shown)")
        }
    }

    /// A page's holder looked at in a switch or a swipe (`PageCardView.scaledAboutMiddle`) keeps the transform AppKit
    /// gives its layer for the scaled bounds: set to identity, the page leaving a switch drew a quarter larger at 125%.
    @Test func aHolderInASwitchStaysAtTheScreensPoints() throws {
        let (window, content) = window(scale: 1.25)
        defer { window.close() }
        let holder = ActualSizeView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        holder.wantsLayer = true
        content.addSubview(holder)
        let layer = try #require(holder.layer)
        layer.transform = PageCardView.scaledAboutMiddle(holder, 1)
        // The layer is drawn its frame's size, not its bounds' (500 × 250 points of page).
        #expect(abs(layer.frame.width - 400) < 0.01 && abs(layer.frame.height - 200) < 0.01)
        // At another scale (a look in depth) it's that much of the frame, about the middle.
        layer.transform = PageCardView.scaledAboutMiddle(holder, 0.5)
        #expect(abs(layer.frame.width - 200) < 0.01 && abs(layer.frame.midX - 200) < 0.01)
        // At 100% it's what it always was.
        let (plain, plainContent) = self.window(scale: 1)
        defer { plain.close() }
        let other = ActualSizeView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        plainContent.addSubview(other)
        #expect(CATransform3DIsIdentity(PageCardView.scaledAboutMiddle(other, 1)))
    }

    /// At 100% nothing moves: a holder's bounds are its frame.
    @Test func atTheUsualSizeAHolderIsItsFrame() {
        let (window, content) = window(scale: 1)
        defer { window.close() }
        let holder = ActualSizeView(frame: NSRect(x: 12, y: 8, width: 300, height: 200))
        content.addSubview(holder)
        #expect(holder.bounds == NSRect(x: 0, y: 0, width: 300, height: 200))
        #expect(holder.undoneScale == 1)
    }
}
