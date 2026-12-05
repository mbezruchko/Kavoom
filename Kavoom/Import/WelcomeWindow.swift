import AppKit

/// First launch, as its own moment: the onboarding in a clean window. The browser appears when it's done.
final class WelcomeWindowController: NSWindowController, NSWindowDelegate {
    static var shared: WelcomeWindowController?
    private var onFinish: (() -> Void)?

    static func show(onFinish: @escaping () -> Void) {
        if let shared { shared.window?.makeKeyAndOrderFront(nil); return }
        let size = NSSize(width: 1000, height: 660)
        let window = makeWindow(size: size)
        let view = OnboardingView(frame: NSRect(origin: .zero, size: size))
        view.autoresizingMask = [.width, .height]
        window.contentView = view
        let controller = WelcomeWindowController(window: window)
        controller.onFinish = onFinish
        view.onFinish = { [weak controller] in controller?.finish() }
        window.delegate = controller
        window.center()
        shared = controller
        controller.showWindow(nil)
    }

    /// The welcome's window, empty: no title bar to see, moved by its background. Whether it's solid or glass is up
    /// to what's in it (`WelcomeBackdrop`).
    static func makeWindow(size: NSSize) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .fullSizeContentView],
                              backing: .buffered, defer: true)
        window.title = String(localized: "Welcome to Kavoom", comment: "Title of the welcome window shown on first launch.")
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.backgroundColor = WelcomeBackdrop.solidBackground
        return window
    }

    /// Onboarding counts as done only when you finish it or close it yourself; quitting midway brings it back
    /// next time, where you left the start.
    private func finish() {
        UserDefaults.standard.set(true, forKey: "ImportOfferDismissed")
        window?.close()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        UserDefaults.standard.set(true, forKey: "ImportOfferDismissed")
        return true
    }

    func windowWillClose(_ notification: Notification) {
        Self.shared = nil
        let done = onFinish
        onFinish = nil
        done?()
    }
}

/// What the welcome stands on, every page of it: the icon's green with its roaming lights and grain
/// (`BrandSurface`), over frosted glass, the slid-out sidebar's own frosting, so the desktop shows through it soft and
/// blurred and the green lies over it as a wash. Solid as before glass with Reduce Transparency, Increase Contrast or
/// Low Power Mode.
final class WelcomeBackdrop: NSView {
    let surface = BrandSurface()
    /// The frosted glass under the green, made the first time the welcome can show it.
    private(set) var glass: NSView?
    /// Whether the window shows the desktop through the glass now.
    private(set) var showsGlass = false
    /// Asked each time the backdrop is drawn: `wantsGlass()`, the Mac's settings of the moment.
    private let glassAllowed: () -> Bool
    private var powerToken: NSObjectProtocol?

    /// The window's own color while it's solid, as it always was: hidden under the green, but for a resize's first frame.
    static let solidBackground = Tokens.Color.formBackground

    init(glassAllowed: @escaping () -> Bool = { WelcomeBackdrop.wantsGlass() }) {
        self.glassAllowed = glassAllowed
        super.init(frame: .zero)
        wantsLayer = true
        surface.cornerRadius = 0
        surface.layer?.borderWidth = 0
        surface.showsWatermark = false
        surface.fixedTheme = Brand.Theme.icon
        surface.litLikeIcon = true
        addSubview(surface)
        // Low Power Mode turned on or off while the welcome is up: the glass goes, or comes back. Reduce Transparency
        // and Increase Contrast reach it as a change of appearance (`Tokens.Contrast.redraw`).
        powerToken = NotificationCenter.default.addObserver(forName: Notification.Name.NSProcessInfoPowerStateDidChange, object: nil,
                                                            queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    isolated deinit { powerToken.map(NotificationCenter.default.removeObserver) }

    /// Glass unless something asks for solid: Reduce Transparency or Increase Contrast (`Tokens.Contrast.isOpaque`), or
    /// Low Power Mode, which the slid-out sidebar gives its glass up for too.
    static func wantsGlass(isOpaque: Bool = Tokens.Contrast.isOpaque, lowPower: Bool = ProcessInfo.processInfo.isLowPowerModeEnabled) -> Bool {
        !isOpaque && !lowPower
    }

    /// How thick the green lies over the glass. The desktop behind can be anything, so it's set for the worst, a white
    /// one: there the mint words, in the middle of the green where they sit, still read at the app's 5:1
    /// (`ClearGlass`), and the quietest line, the slogan at 60%, at 3:1. That takes a little under four fifths of the
    /// green (0.78); any thinner and the words wash out over a light desktop. A fifth of the desktop still comes
    /// through, its colors softened by the frost, so the welcome reads as glass; over a dark desktop it looks almost as
    /// it did solid.
    static func cover(in appearance: NSAppearance) -> CGFloat {
        ClearGlass.cover(of: Brand.iconTile[1], over: nil, ink: Brand.mint, least: ClearGlass.least, in: appearance)
    }

    /// Glass or solid, as the Mac's settings are now, the window with it: see-through only over glass.
    private func refresh() {
        let on = glassAllowed()
        showsGlass = on
        if on {
            let view = glass ?? {
                // The slid-out sidebar's frosting (`SidebarContainer`), of the desktop behind the window: it shows
                // through blurred, as soft color, and the green over it does the rest. Always frosted, as the window
                // is the welcome's while it's up. The window rounds its own corners.
                let made = NSVisualEffectView()
                made.material = .sidebar
                made.blendingMode = .behindWindow
                made.state = .active
                addSubview(made, positioned: .below, relativeTo: surface)
                glass = made
                return made
            }()
            view.isHidden = false
            view.frame = bounds
        } else {
            glass?.isHidden = true
        }
        surface.cover = on ? Self.cover(in: effectiveAppearance) : 1
        window?.isOpaque = !on
        window?.backgroundColor = on ? .clear : Self.solidBackground
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        refresh()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refresh()
    }

    override func layout() {
        super.layout()
        surface.frame = bounds
        glass?.frame = bounds
    }
}
