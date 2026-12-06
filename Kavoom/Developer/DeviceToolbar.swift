import AppKit

/// Chrome's device toolbar for a page at a size of its own (#141): a band along the top of the page's room. In the
/// middle, the page's look, its size (the device it's nearest, its name or Responsive, and its width and height to type
/// into; a click elsewhere on it opens Page Size) and Rotate; at the end, ⋯ with the rest of the developer tools,
/// which leave the bar above the page meanwhile (`DeveloperBarTools.isDevicePart`).
/// Its first row is as tall as the Web Inspector's tab bar and in its color, so with the inspector docked beside the
/// page the two make one band across the window, as in Chrome. Under it, the common widths (`WidthPresets`).
final class DeviceToolbar: NSView {
    /// The Web Inspector's tab bar's height (inspector-theme.css keeps it).
    static let rowHeight: CGFloat = 28
    static let height: CGFloat = rowHeight + WidthPresets.height
    /// The inspector's tab bar's color in Kavoom's theme for it (`--mn-toolbar`), light and dark.
    static let color = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0x3C / 255, green: 0x3C / 255, blue: 0x3C / 255, alpha: 1)
            : NSColor(srgbRed: 0xED / 255, green: 0xF2 / 255, blue: 0xFA / 255, alpha: 1)
    }

    static let responsive = String(localized: "Responsive", comment: "In the device toolbar above a page with a size of its own, in place of a device's name when the size is none of the listed ones (as Chrome's device toolbar says it).")

    private static let lookIndex = DeveloperBarTools.parts.firstIndex { $0.tools.contains(.appearanceFollowsMac) }
    private static let sizeIndex = DeveloperBarTools.parts.firstIndex { $0.tools.contains(.sizeFill) }

    private let lookButton: IconButton
    private let rotateButton = SidebarView.chromeButton(DeveloperTool.rotate.symbol, toolTip: DeveloperTool.rotate.title)
    private let more = SidebarView.chromeButton("ellipsis", toolTip: String(localized: "More Developer Tools", comment: "Tooltip of the ⋯ button among the developer tools above a development site's page: opens a menu with the rest of the tools."))
    private let readout = PageSizeReadout()
    private let presets = WidthPresets()
    private let ground = ColorView(color: DeviceToolbar.color)
    private let line = ColorView(color: Tokens.Color.separator)
    private var errorBadge: BadgeView?
    private weak var tab: Tab?
    private weak var controller: BrowserWindowController?
    private var token: SignalToken?

    /// The page's own area and the scale it's shown at, as the card laid it out: the size said is the one it is.
    var pageRoom = NSSize.zero { didSet { if pageRoom != oldValue { refresh() } } }
    var pageScale: CGFloat = 1 { didSet { if pageScale != oldValue { refresh() } } }

    override init(frame: NSRect) {
        let parts = DeveloperBarTools.parts
        func partButton(_ index: Int?, fallback: String) -> IconButton {
            SidebarView.chromeButton(index.map { parts[$0].symbol } ?? fallback, toolTip: index.flatMap { parts[$0].title } ?? "")
        }
        lookButton = partButton(Self.lookIndex, fallback: "circle.lefthalf.filled")
        super.init(frame: frame)
        [ground, presets, lookButton, readout, rotateButton, more, line].forEach(addSubview)
        lookButton.onClick = { [weak self] _ in self?.showMenu(Self.lookIndex, from: self?.lookButton) }
        rotateButton.onClick = { [weak self] _ in
            guard let self, let controller = self.controller,
                  DeveloperTool.rotate.isOffered(for: self.tab, isPrivate: controller.tabManager.isPrivate) else { return }
            DeveloperTool.rotate.run(in: controller)
        }
        more.onClick = { [weak self] _ in self?.showMore() }
        readout.onMenu = { [weak self] in self?.showMenu(Self.sizeIndex, from: self?.readout) }
        readout.onSize = { [weak self] size in self?.controller?.setPageSize(size) }
        presets.onWidth = { [weak self] width in
            guard let self, let size = self.tab?.developerInEffect.size else { return }
            self.controller?.setPageSize(CGSize(width: width, height: size.height))
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.toolbar)
        setAccessibilityLabel(String(localized: "Device toolbar", comment: "VoiceOver name of the band above a page with a size of its own, among the developer tools: the page's look and size, as Chrome's device toolbar."))
    }

    required init?(coder: NSCoder) { fatalError() }

    nonisolated override var isFlipped: Bool { true }

    /// The tab whose page it's above, and the window that runs its tools.
    func show(_ tab: Tab?, in controller: BrowserWindowController?) {
        self.controller = controller
        if tab !== self.tab || token == nil {
            self.tab = tab
            token = tab?.changed.observe { [weak self, weak tab] change in
                guard let self, let tab, tab === self.tab else { return }
                if change == .developer { self.refresh() }
                if change == .pageErrors { self.refreshErrors() }
            }
        }
        refresh()
        refreshErrors()
    }

    private func refresh() {
        let state = tab?.developerInEffect ?? DeveloperState()
        let parts = DeveloperBarTools.parts
        if let i = Self.lookIndex { lookButton.symbol = DeveloperBarTools.symbol(of: parts[i], in: state) }
        readout.symbol = Self.sizeIndex.map { DeveloperBarTools.symbol(of: parts[$0], in: state) }
        // A size that's none of the listed ones is Chrome's Responsive.
        let name = state.size.map { PageSizes.named($0)?.name ?? Self.responsive }
        readout.show(size: DeveloperBarTools.shownSize(chosen: state.size, room: pageRoom), name: name, scale: pageScale)
        presets.show(scale: pageScale)
        let hidden = DeveloperTool.hasChoiceInEffect(among: DeveloperBarTools.moreTools, in: state)
        let symbol = hidden ? "ellipsis.circle.fill" : "ellipsis"
        if more.symbol != symbol { more.symbol = symbol }
        needsLayout = true
    }

    /// The page's errors, counted on ⋯, where the console is.
    private func refreshErrors() {
        let count = tab?.pageErrorCount ?? 0
        let text = DeveloperTool.errorBadge(count)
        if text.isEmpty {
            errorBadge?.removeFromSuperview()
            errorBadge = nil
        } else {
            let badge = errorBadge ?? BadgeView(text: text, attention: false)
            badge.update(text: text, attention: false)
            if badge.superview !== more { more.addSubview(badge) }
            errorBadge = badge
        }
        more.setAccessibilityValue(DeveloperTool.errorValue(count))
    }

    private func showMenu(_ index: Int?, from anchor: NSView?) {
        guard let index, let anchor else { return }
        show(DeveloperBarTools.entries(of: DeveloperBarTools.parts[index], tab: tab, controller: controller), from: anchor)
    }

    /// The console, Inspect Element and reload's choices (the bar above the page has no tools while the page has a size
    /// of its own), then the tools that are always under ⋯.
    private func showMore() {
        let overflow = DeveloperBarTools.parts.filter { !DeveloperBarTools.isDevicePart($0) }
        show(DeveloperBarTools.moreEntries(overflow: overflow, tab: tab, controller: controller), from: more)
    }

    private func show(_ entries: [MenuPanel.Entry], from anchor: NSView) {
        if let open = MenuPanel.current, open.anchor === anchor { open.close(); return }
        (anchor as? IconButton)?.isSelected = true
        (anchor as? PageSizeReadout)?.isSelected = true
        MenuPanel.show(entries, from: anchor) { [weak anchor] in
            (anchor as? IconButton)?.isSelected = false
            (anchor as? PageSizeReadout)?.isSelected = false
        }
    }

    /// The look, the size and Rotate in the middle, as Chrome has its dimensions, ⋯ at the end; the widths under them;
    /// a hairline under the band.
    override func layout() {
        super.layout()
        let b = Tokens.Sidebar.button, y = round((Self.rowHeight - b) / 2), inset = Tokens.Space.x1
        more.frame = NSRect(x: bounds.width - inset - b, y: y, width: b, height: b)
        let room = more.frame.minX - 2 * inset
        let showsName = room >= 2 * b + readout.width(withName: true) + 2 * Tokens.Space.x4
        readout.showsName = showsName
        let words = readout.width(withName: showsName)
        // In the middle of the band, over the page, as long as that leaves ⋯ its room.
        var x = min(round((bounds.width - (2 * b + words)) / 2), room - (2 * b + words))
        x = max(inset, x)
        lookButton.frame = NSRect(x: x, y: y, width: b, height: b)
        readout.frame = NSRect(x: lookButton.frame.maxX, y: y, width: words, height: b)
        rotateButton.frame = NSRect(x: readout.frame.maxX, y: y, width: b, height: b)
        ground.frame = bounds
        presets.frame = NSRect(x: 0, y: Self.rowHeight, width: bounds.width, height: WidthPresets.height)
        line.frame = NSRect(x: 0, y: bounds.height - Tokens.Metric.hairline, width: bounds.width, height: Tokens.Metric.hairline)
    }
}

/// The common widths under the device toolbar, as Chrome's: one band each, the narrowest in the middle and each wider
/// one round it, at the page's scale, so a band's edges are where the page's would be at that width. Under the
/// pointer a band lights up whole and says its name and width in the middle; clicking it gives the page that width.
final class WidthPresets: NSView {
    static let height: CGFloat = 18
    /// Chrome's: phones small, medium and large, a tablet, laptops, and a 4K screen.
    static let widths: [(name: String, width: CGFloat)] = [
        (String(localized: "Mobile S", comment: "A width among the common widths under the device toolbar: a small phone, 320 points."), 320),
        (String(localized: "Mobile M", comment: "A width among the common widths under the device toolbar: a medium phone, 375 points."), 375),
        (String(localized: "Mobile L", comment: "A width among the common widths under the device toolbar: a large phone, 425 points."), 425),
        (String(localized: "Tablet", comment: "A width among the common widths under the device toolbar: a tablet, 768 points."), 768),
        (String(localized: "Laptop", comment: "A width among the common widths under the device toolbar: a laptop, 1024 points."), 1024),
        (String(localized: "Laptop L", comment: "A width among the common widths under the device toolbar: a large laptop, 1440 points."), 1440),
        (String(localized: "4K", comment: "A width among the common widths under the device toolbar: a 4K screen, 2560 points."), 2560),
    ]

    var onWidth: ((CGFloat) -> Void)?
    private var scale: CGFloat = 1
    private var hovered: Int? { didSet { if hovered != oldValue { needsDisplay = true } } }
    private var tracking: NSTrackingArea?

    nonisolated override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func show(scale: CGFloat) {
        guard scale != self.scale else { return }
        self.scale = scale
        needsDisplay = true
    }

    /// Each width's band, as far out from the middle as half the width at the page's scale. The widths too wide for
    /// the bar at that scale share what's left out to its edges, evenly, so every one of them can still be reached
    /// (and says its width): a narrow window, beside a docked Web Inspector, would leave only the phones and a tablet.
    static func bands(in bounds: NSRect, scale: CGFloat) -> [NSRect] {
        let room = floor(bounds.width / 2)
        var halves = widths.map { round($0.width * max(scale, 0.01) / 2) }
        let fitting = halves.lastIndex { $0 < room - minimumStep } ?? -1
        let over = halves.count - fitting - 1
        if over > 0 {
            let from = fitting >= 0 ? halves[fitting] : 0
            for (k, index) in ((fitting + 1)..<halves.count).enumerated() {
                halves[index] = round(from + (room - from) * CGFloat(k + 1) / CGFloat(over))
            }
        }
        return halves.map { NSRect(x: bounds.midX - $0, y: bounds.minY, width: 2 * $0, height: bounds.height).intersection(bounds) }
    }

    /// The least room a band gets on each side.
    static let minimumStep: CGFloat = 16

    /// The band under `point`: the narrowest that holds it.
    private func band(at point: NSPoint) -> Int? {
        Self.bands(in: bounds, scale: scale).firstIndex { $0.contains(point) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseMoved(with event: NSEvent) { hovered = band(at: convert(event.locationInWindow, from: nil)) }
    override func mouseExited(with event: NSEvent) { hovered = nil }
    override func mouseDown(with event: NSEvent) {
        guard let index = band(at: convert(event.locationInWindow, from: nil)) else { return }
        onWidth?(Self.widths[index].width)
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    /// A darker ground than the toolbar's, a hairline at each band's edges, and the band under the pointer lit whole,
    /// with its name and width in the middle.
    override func draw(_ dirtyRect: NSRect) {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        NSColor.black.withAlphaComponent(dark ? 0.3 : 0.04).setFill()
        bounds.fill()
        let bands = Self.bands(in: bounds, scale: scale)
        if let hovered, !bands[hovered].isEmpty {
            NSColor.labelColor.withAlphaComponent(dark ? 0.09 : 0.07).setFill()
            bands[hovered].fill()
        }
        NSColor.labelColor.withAlphaComponent(dark ? 0.16 : 0.18).setFill()
        for band in bands where !band.isEmpty {
            for x in [band.minX, band.maxX - 1] where x > bounds.minX && x < bounds.maxX - 1 {
                NSRect(x: x, y: bounds.minY, width: 1, height: bounds.height).fill()
            }
        }
        guard let hovered else { return }
        let preset = Self.widths[hovered]
        let text = NSAttributedString(string: "\(preset.name) – \(Int(preset.width))px", attributes: [
            .font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.labelColor.withAlphaComponent(0.85)])
        let size = text.size()
        text.draw(at: NSPoint(x: round(bounds.midX - size.width / 2), y: round(bounds.midY - size.height / 2)))
    }
}
