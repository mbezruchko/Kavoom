import AppKit

protocol SidebarDelegate: SidebarListDelegate {
    func sidebarOpenCommandBar()
    func sidebarSwitchSpace(_ id: UUID)
    /// The + at the end of the bar at the bottom: what it can add.
    func sidebarAddMenu() -> [MenuPanel.Entry]
    /// Right-click on the sidebar where there's no row or button of its own.
    func sidebarBlankMenu() -> [MenuPanel.Entry]
    /// A double-click on the empty space among the tabs (`SidebarView.doubleClickOpensNewTab`).
    func sidebarDoubleClickedBlank()
    func sidebarShowDownloads(from view: NSView)
    func sidebarSpaceMenu(for id: UUID) -> NSMenu?
    /// What a space's favorites show: its profile's tiles, the chosen one and their tabs.
    func sidebarFavorites(of space: UUID) -> SidebarFavorites?
}

extension SidebarDelegate {
    func sidebarFavorites(of space: UUID) -> SidebarFavorites? { nil }
}

/// A space's favorites as the grid shows them (`FavoritesView.reload`).
struct SidebarFavorites {
    var favorites: [(Bookmark, partners: [Bookmark])]
    var selectedID: UUID?
    var tabs: [UUID: Tab]
}

/// The address at the top of the sidebar. Shows only the domain; clicking opens the command bar.
final class AddressView: InteractiveView {
    /// In the bar above the page, on the page's own color: a page's neutral field rather than the frame's wash.
    var isOnPage = false { didSet { if isOnPage != oldValue { stateDidChange(animated: false) } } }
    private let label = Label("", font: Tokens.Font.sidebarAddress(), color: Tokens.Color.textSecondary)
    private let lock = NSImageView()
    /// Shows while the page uses the camera or microphone; click for options.
    /// Buttons inside the field: the same size, the same gap all round, corners that follow the field's.
    static var buttonSide: CGFloat { Tokens.Sidebar.addressButton }
    static var buttonInset: CGFloat { (Tokens.Sidebar.addressHeight - buttonSide) / 2 }
    static func button(_ symbol: String, toolTip: String) -> IconButton {
        IconButton(symbol: symbol, size: buttonSide, symbolSize: Tokens.Sidebar.addressGlyph, toolTip: toolTip)
    }
    let captureButton = AddressView.button("video.fill", toolTip: String(localized: "Camera and Microphone", comment: "Tooltip of the address bar's button that shows while a page uses the camera or microphone."))
    /// Shown on articles: opens Reader.
    let readerButton = AddressView.button("doc.plaintext", toolTip: String(localized: "Show Reader", comment: "Tooltip of the address bar's Reader button."))
    /// Shown on a page in another language: translates it, and once translated shows it as it was.
    let translateButton = AddressView.button("translate", toolTip: "")
    /// Shown on a page with a video or sound yt-dlp can download: opens the choices (`MediaPanel`).
    let mediaButton = AddressView.button("arrow.down.to.line", toolTip: MediaPanel.buttonTitle)

    func setMedia(available: Bool) {
        guard available != wantsMedia else { return }
        wantsMedia = available
        reflow(animated: true)
    }

    func setTranslate(available: Bool, translated: Bool) {
        wantsTranslate = available || translated
        translateButton.isSelected = translated
        translateButton.toolTip = PageTranslator.menuTitle(translated: translated)
        reflow(animated: true)
    }

    func setCapture(camera: Bool, microphone: Bool) {
        wantsCapture = camera || microphone
        captureButton.symbol = camera ? "video.fill" : "mic.fill"
        captureButton.tint = .systemOrange
        captureButton.toolTip = camera && microphone ? String(localized: "Using your camera and microphone", comment: "Tooltip of the address bar's capture button: the page uses both.")
            : camera ? String(localized: "Using your camera", comment: "Tooltip of the address bar's capture button: the page uses the camera.") : String(localized: "Using your microphone", comment: "Tooltip of the address bar's capture button: the page uses the microphone.")
        reflow(animated: true)
    }

    /// Everything about this page, at the field's right end: always there, even on a new tab.
    let siteControlsButton = AddressView.button("slider.horizontal.3", toolTip: String(localized: "Site Controls", comment: "Name of the button by the address that opens the site panel: its tooltip and VoiceOver name."))
    private var siteControlsBadge: BadgeView?

    /// The dot on Site Controls while an extension can't work until you do something.
    func setSiteControls(needsAttention: Bool) {
        guard needsAttention != (siteControlsBadge != nil) else { return }
        siteControlsBadge?.removeFromSuperview()
        siteControlsBadge = nil
        guard needsAttention else { return }
        let badge = BadgeView(text: "!", attention: true)
        siteControlsButton.addSubview(badge)
        siteControlsBadge = badge
    }

    /// An extension pinned to the address, as its button should look now.
    struct Pin {
        let id: String
        var image: NSImage?
        var label: String
        /// A short count or word in the corner.
        var badge = ""
        var needsAttention = false
        /// Its popup is open in this window.
        var isActive = false
        var action: (IconButton) -> Void
        var menu: () -> NSMenu?
    }

    /// A pin's button lives as long as the pin: updates change it in place, so nothing flickers and a popup opened
    /// from it stays where it is.
    private final class PinEntry {
        let button: IconButton
        var badge: BadgeView?
        var pin: Pin
        init(pin: Pin, button: IconButton) {
            self.pin = pin
            self.button = button
        }
    }
    private var pinEntries: [PinEntry] = []
    /// The pins showing now, left to right. Those that don't fit wait in Site Controls.
    private(set) var visiblePinIDs: [String] = []

    /// The pinned extensions' buttons, just after the field rather than in it, as Zen and Chrome keep them. Whoever
    /// holds the field puts this beside it: the sidebar through `place(in:)`, the bar above the page at its own place.
    let shelf = PinShelf()
    /// From the field's end to the first pin.
    static let shelfGap = Tokens.Space.x1
    /// The row the field shares with its pins in the sidebar (`place(in:)`).
    private var row: NSRect?

    /// Lays the field and its pins out in `row`: the pins take what the site's name and the field's buttons leave,
    /// as many as fit, and the field ends where they begin.
    func place(in row: NSRect) {
        self.row = row
        reflow(animated: false)
    }

    /// The shelf took a new size from the bar.
    fileprivate func shelfResized() { if buttonsOnly { reflow(animated: false) } }

    /// How far in from a field's ends its content's ink sits: Site Controls' glyph at the trailing end, its button
    /// concentric with the field, and the host (or the not-secure mark) as far in at the leading end. Every address
    /// field, in the sidebar or across the bar above the page, keeps it.
    static func contentInset(height: CGFloat) -> CGFloat {
        let ink = Tokens.Symbol.inkSize("slider.horizontal.3", size: Tokens.Sidebar.addressGlyph).width
        return (height - buttonSide) / 2 + (buttonSide - ink) / 2
    }

    /// Width of `count` pins side by side.
    static func shelfWidth(pins count: Int) -> CGFloat { count > 0 ? CGFloat(count) * pinStep - 2 : 0 }

    /// Width of every pin side by side, for a holder that sets the shelf's place itself (`buttonsOnly`).
    var shelfWidth: CGFloat { Self.shelfWidth(pins: pinEntries.count) }

    /// Pinned buttons moved, or some started or stopped showing.
    var onPinsMoved: (() -> Void)?

    func pinButton(for id: String) -> IconButton? { pinEntries.first { $0.pin.id == id }?.button }

    /// The pins as they are now, left to right.
    func setPins(_ pins: [Pin], animated: Bool) {
        // Mid-drag, what a button says still changes at once; which buttons there are waits for the drop.
        if pinDrag != nil {
            for pin in pins { if let entry = pinEntries.first(where: { $0.pin.id == pin.id }) { update(entry, to: pin) } }
            pendingPins = (pins, animated)
            return
        }
        let kept = Set(pins.map(\.id))
        // Landing with a switch, the last page's pins simply go: the next page's come with what ends the bar.
        for gone in pinEntries where !kept.contains(gone.pin.id) { takeAway(gone.button, animated: animated && !changesAtOnce, removing: true) }
        let existing = Dictionary(uniqueKeysWithValues: pinEntries.map { ($0.pin.id, $0) })
        pinEntries = pins.map { pin in
            let entry = existing[pin.id] ?? makeEntry(pin)
            update(entry, to: pin)
            return entry
        }
        reflow(animated: animated)
    }

    private func makeEntry(_ pin: Pin) -> PinEntry {
        let button = AddressView.button("puzzlepiece.extension", toolTip: pin.label)
        button.isHidden = true
        let entry = PinEntry(pin: pin, button: button)
        button.onClick = { [weak entry, weak button] _ in if let entry, let button { entry.pin.action(button) } }
        button.onRightClick = { [weak entry] _ in entry?.pin.menu() }
        button.dragsHorizontally = true
        // A site's icon's size, in the middle, so it reads as big as Reader's and Site Controls' glyphs beside it.
        button.imageSide = Tokens.Sidebar.addressIcon
        shelf.addSubview(button)
        return entry
    }

    private func update(_ entry: PinEntry, to pin: Pin) {
        entry.pin = pin
        let button = entry.button
        button.image = pin.image
        button.isSelected = pin.isActive
        button.toolTip = pin.needsAttention ? String(localized: "\(pin.label): needs attention", comment: "Tooltip of an extension's button in the site panel when the extension asks for attention. The name is the extension's.") : pin.label
        // VoiceOver reads the extension's name, then what its badge says.
        button.setAccessibilityLabel(pin.label)
        button.setAccessibilityValue(pin.needsAttention ? String(localized: "Needs attention", comment: "VoiceOver value of an extension's button in the site panel when the extension asks for attention.") : pin.badge.isEmpty ? nil : pin.badge)
        let text = pin.needsAttention ? "!" : pin.badge
        if text.isEmpty {
            entry.badge?.removeFromSuperview()
            entry.badge = nil
        } else if let badge = entry.badge {
            badge.update(text: text, attention: pin.needsAttention)
        } else {
            // The count in the button's bottom-right corner, over the icon's, inside the button.
            let badge = BadgeView(text: text, attention: pin.needsAttention)
            button.addSubview(badge)
            entry.badge = badge
        }
    }

    /// How many of `count` pins can show when `otherButtons` share the end of a field with `room` for text and
    /// buttons: the site's name keeps its minimum, and every button takes its width and a gap.
    /// `text`: full width of the site name or prompt; pins hide before it truncates. Nil for buttons alone (`buttonsOnly`).
    static func pinsThatFit(count: Int, otherButtons: Int, room: CGFloat, text: CGFloat? = 0) -> Int {
        let site = text.map { max(Tokens.Sidebar.addressMinText, ceil($0)) } ?? 0
        let spare = room - site - CGFloat(otherButtons) * pinStep
        return max(0, min(count, Int(floor(spare / pinStep))))
    }

    /// From one button in the field to the next.
    private static let pinStep = buttonSide + 2

    // MARK: Reordering pins

    /// The showing pins in the order they were dropped in.
    var onPinsReordered: (([String]) -> Void)?
    /// A pinned button was picked up.
    var onPinDragBegan: (() -> Void)?

    /// A pin being carried along the field: the showing pins when it was picked up, its copy (none outside a window),
    /// and the gap it would drop into (nil: off the field).
    private struct PinDrag {
        let entry: PinEntry
        let order: [PinEntry]
        let from: Int
        let copy: CarriedCopy?
        var slot: Int?
        /// Each place in the row as it was when the pin was picked up, left to right: where the pins make room within,
        /// and the middles a gap is found between, so the row moving under the pointer never changes where it is.
        let places: [NSRect]
    }
    private var pinDrag: PinDrag?
    private var pendingPins: (pins: [Pin], animated: Bool)?
    /// Where a carried pin would go, between two others: the space icons' line, at the field's buttons' size.
    private let pinDropLine: ColorView = {
        let line = ColorView(color: Tokens.Color.accent)
        line.wantsLayer = true
        line.layer?.cornerRadius = 1
        line.isHidden = true
        return line
    }()

    private var showingEntries: [PinEntry] { Array(pinEntries.prefix(visiblePinIDs.count)) }

    /// Picks a pin up, as a space icon is: it stays in its place, faint, a see-through copy follows the pointer, and a
    /// line between two pins shows where it would go. Let go on the field, it moves there; off it, or with Esc, it
    /// goes back.
    private func dragPin(_ entry: PinEntry, event: NSEvent) -> Bool {
        guard let window, beginPinDrag(entry.pin.id, at: event.locationInWindow) else { return false }
        let released = CarriedCopy.track(in: window) { self.movePinDrag(to: $0.locationInWindow) }
        endPinDrag(drop: released != nil)
        return true
    }

    /// Picks up a showing pin, the pointer at `point` in the window.
    @discardableResult
    func beginPinDrag(_ id: String, at point: NSPoint) -> Bool {
        let order = showingEntries
        guard pinDrag == nil, order.count > 1, let from = order.firstIndex(where: { $0.pin.id == id }) else { return false }
        let entry = order[from]
        onPinDragBegan?()
        let button = entry.button
        var copy: CarriedCopy?
        if let window {
            copy = CarriedCopy(of: button, picture: CarriedCopy.picture(of: button), grabbedAt: window.convertPoint(toScreen: point),
                               ground: Tokens.Color.panelBackground, radius: button.radius)
        }
        button.isPressed = false
        button.isHovered = false
        button.alphaValue = CarriedCopy.faint
        copy?.lift()
        pinDrag = PinDrag(entry: entry, order: order, from: from, copy: copy, slot: nil, places: order.map(\.button.frame))
        return true
    }

    /// Whether a pointer at this window point is on the field or its pins: anywhere along them, a little above and
    /// below too; past either end of the pins is the first or last place.
    private func isOnField(_ point: NSPoint) -> Bool {
        let field = buttonsOnly ? 0 : bounds.width + Self.shelfGap
        return NSRect(x: -field, y: 0, width: field + shelf.bounds.width, height: shelf.bounds.height)
            .insetBy(dx: 0, dy: -Tokens.Space.x2).contains(shelf.convert(point, from: nil))
    }

    /// The copy follows the pointer, and the other pins make room for it as it goes, as the favorites do: its own faint
    /// place moves to where it would drop, the rest glide aside. Off the field, they're back where they were.
    func movePinDrag(to point: NSPoint) {
        guard var drag = pinDrag else { return }
        if let window { drag.copy?.follow(window.convertPoint(toScreen: point)) }
        drag.slot = isOnField(point) ? SpaceReorder.slot(at: shelf.convert(point, from: nil).x, middles: drag.places.map(\.midX)) : nil
        let changed = drag.slot != pinDrag?.slot
        pinDrag = drag
        guard changed else { return }
        var order = drag.order
        if let to = pinDropDestination {
            order.remove(at: drag.from)
            order.insert(drag.entry, at: to)
        }
        for (entry, place) in zip(order, drag.places) where entry.button.frame != place {
            Tokens.Motion.glide(entry.button, to: place)
        }
    }

    /// Where the drag would drop the pin now; nil where it would stay.
    var pinDropDestination: Int? {
        guard let drag = pinDrag, let slot = drag.slot else { return nil }
        return SpaceReorder.destination(slot: slot, from: drag.from)
    }

    /// The line in the gap before pin `slot` (after the last for the end); nil hides it.
    private func placePinDropLine(_ slot: Int?, among order: [PinEntry]) {
        guard let slot, let first = order.first?.button, let last = order.last?.button else { pinDropLine.isHidden = true; return }
        // The middle of the gap between two buttons.
        let x = slot < order.count ? order[slot].button.frame.minX - 1 : last.frame.maxX + 1
        let width: CGFloat = 2, height = max(Tokens.Space.x2, first.frame.height - 12)
        if pinDropLine.superview == nil { shelf.addSubview(pinDropLine) }
        Tokens.Motion.withoutAnimation {
            pinDropLine.frame = NSRect(x: x - width / 2, y: first.frame.midY - height / 2, width: width, height: height)
        }
        pinDropLine.isHidden = false
    }

    /// Lets go: dropped on the field (`drop`) the pin moves to the gap the line showed and the copy lands in its new
    /// place; called off, it lands back where it was.
    func endPinDrag(drop: Bool) {
        guard let drag = pinDrag else { return }
        let to = drop ? pinDropDestination : nil
        pinDrag = nil
        placePinDropLine(nil, among: [])
        var order = drag.order
        if let to {
            order.remove(at: drag.from)
            order.insert(drag.entry, at: to)
            pinEntries = order + pinEntries.dropFirst(order.count)
        }
        let dropped = order.map(\.pin.id)
        // What waited for the drop lands now, in the dropped order, whatever the store goes on to say.
        if let pending = pendingPins {
            pendingPins = nil
            let ids = ExtensionPins(ids: pending.pins.map(\.id)).reordered(visible: dropped).ids
            setPins(ids.compactMap { id in pending.pins.first { $0.id == id } }, animated: pending.animated)
        }
        if to != nil { onPinsReordered?(dropped) }
        reflow(animated: true)
        let button = drag.entry.button
        button.alphaValue = 1
        if let copy = drag.copy {
            copy.land(on: button.superview === shelf && !button.isHidden ? button : nil)
        }
    }

    #if DEBUG
    /// pindump <path>: every view in the field, one a line, to check that each pin has one button and nothing is left over.
    func debugDump(to path: String) {
        let pins = Dictionary(uniqueKeysWithValues: pinEntries.map { (ObjectIdentifier($0.button), $0.pin.id) })
        var lines = ["visible \(visiblePinIDs.joined(separator: ",")) entries \(pinEntries.count) dragging \(pinDrag != nil) shelf=\(shelf.frame)"]
        for view in subviews + shelf.subviews {
            let name = pins[ObjectIdentifier(view)].map { "pin \($0)" } ?? String(describing: type(of: view))
            lines.append("\(name) frame=\(view.frame) hidden=\(view.isHidden) alpha=\(view.alphaValue) opacity=\(view.layer?.opacity ?? -1) anims=\(view.layer?.animationKeys() ?? [])")
        }
        try? lines.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
    }

    /// pindrag begin <id> | move <x> [y] (window points, top-left; y defaults to the field's middle) | drop | cancel:
    /// the drag a pointer would make, through the same steps.
    func debugPinDrag(_ arg: String) {
        guard let window else { return }
        let f = arg.split(separator: " ").map(String.init)
        let middle = convert(NSPoint(x: 0, y: bounds.midY), to: nil).y
        switch f.first {
        case "begin":
            guard f.count >= 2, let button = pinButton(for: f[1]) else { return }
            _ = beginPinDrag(f[1], at: button.convert(NSPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil))
        case "move":
            guard f.count >= 2, let x = Double(f[1]) else { return }
            let y = f.count >= 3 ? Double(f[2]).map { window.frame.height - $0 } ?? middle : middle
            movePinDrag(to: NSPoint(x: x, y: y))
        case "drop": endPinDrag(drop: true)
        case "cancel": endPinDrag(drop: false)
        default: break
        }
    }
    #endif

    /// Moves a showing pin one place, as a drag does: Move Left and Move Right, by menu or VoiceOver.
    func movePin(_ id: String, by offset: Int) {
        var order = visiblePinIDs
        guard let from = order.firstIndex(of: id), order.indices.contains(from + offset) else { return }
        order.swapAt(from, from + offset)
        onPinsReordered?(order)
    }

    /// Named for VoiceOver, as the space dots are.
    private func updatePinControls(_ showing: [PinEntry]) {
        for entry in pinEntries { entry.button.onDragStart = nil; entry.button.setAccessibilityCustomActions(nil) }
        guard showing.count > 1 else { return }
        for (index, entry) in showing.enumerated() {
            entry.button.onDragStart = { [weak self, weak entry] event in
                guard let self, let entry else { return false }
                return self.dragPin(entry, event: event)
            }
            let id = entry.pin.id
            var actions: [NSAccessibilityCustomAction] = []
            if index > 0 { actions.append(moveAction(id, by: -1)) }
            if index < showing.count - 1 { actions.append(moveAction(id, by: 1)) }
            entry.button.setAccessibilityCustomActions(actions)
        }
    }

    private func moveAction(_ id: String, by offset: Int) -> NSAccessibilityCustomAction {
        NSAccessibilityCustomAction(name: offset < 0 ? Self.moveLeftTitle : Self.moveRightTitle) { [weak self] in
            MainActor.assumeIsolated { self?.movePin(id, by: offset) }
            return true
        }
    }

    /// The same words as the space icons' actions.
    static let moveLeftTitle = String(localized: "Move Left", comment: "Item in the menu of an extension pinned to the address bar, and VoiceOver action on its button there: moves it one place to the left.")
    static let moveRightTitle = String(localized: "Move Right", comment: "Item in the menu of an extension pinned to the address bar, and VoiceOver action on its button there: moves it one place to the right.")

    override init(frame: NSRect) {
        super.init(frame: frame)
        layer?.cornerRadius = Tokens.Sidebar.addressRadius
        layer?.cornerCurve = .continuous
        // Keyboard focus: the accent ring, as a field's.
        lock.imageScaling = .scaleNone
        lock.contentTintColor = Tokens.Color.textTertiary
        addSubview(lock)
        // Set with each name (`lineBreak(forName:)`): a long host never loses the end that says whose site it is.
        label.lineBreakMode = .byTruncatingHead
        addSubview(label)
        captureButton.isHidden = true
        addSubview(captureButton)
        readerButton.isHidden = true
        addSubview(readerButton)
        translateButton.isHidden = true
        addSubview(translateButton)
        mediaButton.isHidden = true
        addSubview(mediaButton)
        addSubview(siteControlsButton)
        shelf.owner = self
        _ = drop
        setAccessibilityRole(.button)
        setAccessibilityHelp(String(localized: "Opens the command bar", comment: "Accessibility help of the address in the sidebar."))
        // Named before its first page loads: the new tab title.
        setAccessibilityLabel(String(localized: "Search or enter address", comment: "Placeholder of the address in the sidebar, on a new tab."))
    }

    required init?(coder: NSCoder) { fatalError() }


    // MARK: Dropping a link or words (#182)

    /// Where a link, an address or words dropped on the field go (`AddressDrop`).
    private(set) lazy var drop = AddressDrop(self)
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { drop.entered(sender) }
    override func draggingExited(_ sender: NSDraggingInfo?) { drop.exited() }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { drop.perform(sender) }

    func setReader(available: Bool, active: Bool) {
        wantsReader = available || active
        readerButton.isSelected = active
        readerButton.toolTip = Shortcuts.tooltip(active ? String(localized: "Hide Reader", comment: "Tooltip of the address bar's Reader button while Reader is on.")
                                                         : String(localized: "Show Reader", comment: "Tooltip of the address bar's Reader button."),
                                                  for: #selector(BrowserWindowController.toggleReader(_:)))
        reflow(animated: true)
    }

    /// The site's name as the address shows it: without "www.", with a port that isn't the usual one, so
    /// "accounts.google.com:81" never reads as Google's own.
    private static func site(_ host: String, port: Int?, scheme: String?) -> String {
        let name = host.withoutWWW
        let usual = scheme == "https" ? 443 : scheme == "http" ? 80 : nil
        guard let port, port != usual else { return name }
        return "\(name):\(port)"
    }

    /// The page's name as the address shows it: its site, or what a page with no site is (History, an extension's
    /// own page, a file). Empty for a blank page.
    static func name(of url: URL?) -> String {
        if #available(macOS 15.4, *), let ext = ExtensionCenter.webExtension(ofPage: url) {
            // An extension's own page (its settings) is named after the extension, not its random address.
            return ext.displayName ?? String(localized: "Extension", comment: "The address bar's name for an extension's own page, when the extension has no name.")
        } else if HistoryPage.isHistory(url) {
            return String(localized: "History", comment: "The address bar's name for Kavoom's History page.")
        } else if ArchivePage.isArchive(url) {
            return ArchivePage.title
        } else if SettingsPage.isSettings(url) {
            return String(localized: "Settings", comment: "The address bar's name for Kavoom's Settings page.")
        } else if let url, let host = url.host() {
            return site(host, port: url.port, scheme: url.scheme)
        } else if let url, url.isFileURL {
            return url.lastPathComponent
        } else if let url, url.scheme == "blob", let inner = URL(string: url.path), let host = inner.host() {
            // A page made by a site's own script: named for the site that made it.
            return site(host, port: inner.port, scheme: inner.scheme)
        } else if let url, let scheme = url.scheme, scheme != "about" || url.absoluteString != "about:blank" {
            // A page with no site (data:): said so, never left looking like an empty address bar.
            return scheme == "about" ? url.absoluteString : String(localized: "\(scheme): page", comment: "The address bar's name for a page with no site, like a data: page. The placeholder is the address's scheme, like “data”.")
        }
        return ""
    }

    /// How a site's name too long for its room is shortened. Its subdomains go first, from the start, so the domain
    /// that says whose site it is stays whole ("…mail.google.com"). A domain that alone is too long keeps its start and
    /// its end ("physicsandm…tutor.com"), so it reads as itself and its ending still shows.
    /// Hosts with no known domain (a port, an unlisted "xn--" label) still truncate at the start, never the end:
    /// "accounts.google.com.…evil.example" must not read as "accounts.google.com…".
    static func lineBreak(forName name: String) -> NSLineBreakMode {
        guard name.contains("."), !name.contains(" ") else { return .byTruncatingTail }
        let parts = HostText.parts(of: name.lowercased())
        guard parts.subdomain.isEmpty, HostText.registrableDomain(of: parts.domain) != nil else { return .byTruncatingHead }
        return .byTruncatingMiddle
    }

    /// In the top bar (#275) the site shows in the bar's center pill (`TopBarView.pill`), and the field keeps only its
    /// buttons at the bar's end, unframed: Reader, camera and Site Controls, and its pinned extensions after them.
    var buttonsOnly = false {
        didSet {
            guard buttonsOnly != oldValue else { return }
            label.isHidden = buttonsOnly
            lock.isHidden = buttonsOnly || lock.image == nil
            setAccessibilityElement(!buttonsOnly)
            stateDidChange(animated: false)
            needsLayout = true
        }
    }

    /// Width of the unframed buttons, the pins aside (`buttonsOnly`, `shelfWidth`).
    var buttonsWidth: CGFloat {
        let count = (wantsTranslate ? 1 : 0) + (wantsReader ? 1 : 0) + (wantsMedia ? 1 : 0) + (wantsCapture ? 1 : 0) + 1
        return CGFloat(count) * Self.pinStep - 2
    }

    func show(url: URL?, notSecure: Bool) {
        label.stringValue = Self.name(of: url)
        label.lineBreakMode = Self.lineBreak(forName: label.stringValue)
        // The host crisp, in the text's own color; the prompt quiet.
        label.textColor = label.stringValue.isEmpty ? Tokens.Color.textTertiary : Tokens.Color.textPrimary
        if label.stringValue.isEmpty { label.stringValue = String(localized: "Search or enter address", comment: "Placeholder of the address in the sidebar, on a new tab.") }
        // Only a page that isn't secure marks itself, with the not-secure symbol before the host: plain http, or a
        // certificate let through on the warning page, for as long as it's in use.
        let insecure = notSecure && url != nil
        lock.image = insecure ? Tokens.Symbol.image(SitePanel.notSecureSymbol, size: Tokens.Symbol.inline) : nil
        lock.isHidden = !insecure || buttonsOnly
        lock.toolTip = insecure ? SitePanel.notSecure : nil
        let spoken = label.stringValue
        setAccessibilityLabel(insecure ? String(localized: "\(spoken), \(SitePanel.notSecure)", comment: "Accessibility label of the address in the sidebar on a plain http page: the site, then that it's not secure.") : spoken)
        reflow(animated: true)
    }

    override func layout() {
        super.layout()
        // A resize follows the pointer, so nothing here animates; changes of what's showing go through `reflow`.
        reflow(animated: false)
    }

    private var wantsTranslate = false
    private var wantsReader = false
    private var wantsMedia = false
    private var wantsCapture = false
    /// The buttons drawn in the field, those leaving aside.
    private var drawn = Set<ObjectIdentifier>()

    /// Works out what fits and puts everything in its place. The one place the field is laid out, so a button and the
    /// text beside it never disagree; when nothing changed it does nothing, as it runs throughout a page load.
    /// A switch between spaces is landing: what the next page wants here (its Reader and Translate buttons, its
    /// extensions' pins) takes its place at once, under what ends the bar coming in with the pages
    /// (`TopBarView.crossfadeTrailingWithSwitch`), rather than gliding there or fading off somewhere it no longer is.
    var changesAtOnce = false

    private func reflow(animated requested: Bool) {
        // Buttons alone: the bar sets their width and the shelf's, which change as buttons come and go.
        if buttonsOnly, abs(buttonsWidth - bounds.width) > 0.5 || abs(shelfWidth - shelf.bounds.width) > 0.5 { superview?.needsLayout = true }
        // While a pin is carried the places are held still; the drop catches up.
        guard pinDrag == nil else { return }
        if !buttonsOnly, row == nil, frame.width > 0 { row = frame }
        let width = buttonsOnly ? bounds.width : row?.width ?? 0
        guard width > 0 else { return }
        let animated = requested && window != nil && !Tokens.Motion.isFromKey && !changesAtOnce
        let height = buttonsOnly ? bounds.height : row?.height ?? 0
        let side = AddressView.buttonSide, inset = (height - side) / 2
        // Unframed, the buttons reach the ends, like the bar's other buttons.
        let end = buttonsOnly ? 0 : inset
        // The host starts as far in from the field's left end as Site Controls' ink ends from its right, so both ends
        // match. After the not-secure mark when there is one.
        var x = buttonsOnly ? Tokens.Space.x3 : floor(Self.contentInset(height: height))
        let lockFrame = NSRect(x: x, y: 0, width: Tokens.Space.x3, height: bounds.height)
        if !lock.isHidden { x = lockFrame.maxX + Tokens.Space.x1 }

        var others: [IconButton] = []
        for (button, wanted) in [(translateButton, wantsTranslate), (readerButton, wantsReader), (mediaButton, wantsMedia), (captureButton, wantsCapture)] {
            if wanted { others.append(button) } else { takeAway(button, animated: animated, removing: false) }
        }
        // Pins make room for the site: in the sidebar they take what the name and the field's buttons leave of the row;
        // in the bar, the shelf's width it was given, including a gap after the last.
        let text = (label.stringValue as NSString).size(withAttributes: [.font: label.font ?? Tokens.Font.sidebarAddress()]).width
        let fit = buttonsOnly
            ? Self.pinsThatFit(count: pinEntries.count, otherButtons: 0, room: shelf.bounds.width + 2, text: nil)
            : Self.pinsThatFit(count: pinEntries.count, otherButtons: others.count + 1, room: width - x - inset * 2 - Tokens.Space.x1 - Self.shelfGap + 2, text: text)
        let shelfBefore = shelf.frame
        if !buttonsOnly, let row {
            // The last pin ends as far in from the row's end as Site Controls does from the field's.
            let pins = Self.shelfWidth(pins: fit)
            let field = NSRect(x: row.minX, y: row.minY, width: row.width - (fit > 0 ? pins + inset + Self.shelfGap : 0), height: row.height)
            let shelfFrame = NSRect(x: row.maxX - inset - pins, y: row.minY, width: pins, height: row.height)
            if frame != field { frame = field }
            if shelf.frame != shelfFrame { shelf.frame = shelfFrame }
        }
        // The one furthest from the field gives way first.
        let showing = pinEntries.prefix(fit)
        for entry in pinEntries.dropFirst(fit) { takeAway(entry.button, animated: animated, removing: false) }
        let showingChanged = visiblePinIDs != showing.map(\.pin.id)
        visiblePinIDs = showing.map(\.pin.id)
        let pinFramesBefore = showing.map(\.button.frame)
        if showingChanged { updatePinControls(Array(showing)) }
        for (index, entry) in showing.enumerated() {
            let button = entry.button
            // Round in the bar, as every button standing on its own; inside the field, its own corners.
            if buttonsOnly { button.isRound = true } else { button.radius = Tokens.Radius.control }
            // The row's height above and below it presses it too, and half the gap to a neighbor.
            button.pressOutset = NSEdgeInsets(top: end, left: 1, bottom: end, right: 1)
            place(button, at: NSRect(x: CGFloat(index) * Self.pinStep, y: inset, width: side, height: side), animated: animated)
        }

        let trailing = others + [siteControlsButton]
        var right = bounds.width - end
        for (index, button) in trailing.enumerated().reversed() {
            let frame = NSRect(x: right - side, y: inset, width: side, height: side)
            // Concentric with the field's corners; unframed, the button's own radius.
            if buttonsOnly { button.isRound = true } else { button.radius = Tokens.Sidebar.addressRadius - inset }
            // The field's rim around it presses it too: top to bottom, out to the field's end, half the gap to a
            // neighbor.
            button.pressOutset = NSEdgeInsets(top: end, left: 1, bottom: end, right: index == trailing.count - 1 ? end : 1)
            place(button, at: frame, animated: animated)
            right = frame.minX - 2
        }
        if showingChanged || shelf.frame != shelfBefore || pinFramesBefore != showing.map(\.button.frame) { onPinsMoved?() }

        let h = label.lineHeight
        let labelFrame = NSRect(x: x - Label.inset, y: label.centeredY(in: bounds.height), width: max(0, right - Tokens.Space.x1 - x + Label.inset * 2), height: h)
        // A mark appearing starts in its place rather than flying in from the corner.
        if lock.frame.width == 0 { lock.frame = lockFrame }
        guard label.frame != labelFrame || lock.frame != lockFrame else { return }
        if animated && label.frame.width > 0 {
            Tokens.Motion.animate(Tokens.Motion.snappy, moves: true) {
                self.label.animator().frame = labelFrame
                self.lock.animator().frame = lockFrame
            }
        } else {
            label.frame = labelFrame
            lock.frame = lockFrame
        }
    }

    private func place(_ button: IconButton, at frame: NSRect, animated: Bool) {
        guard drawn.insert(ObjectIdentifier(button)).inserted else {
            guard button.frame != frame else { return }
            if animated {
                Tokens.Motion.glide(button, to: frame)
            } else {
                Tokens.Motion.withoutAnimation { button.frame = frame }
            }
            return
        }
        button.isHidden = false
        Tokens.Motion.withoutAnimation { button.frame = frame }
        // Shows up the shared way, out of its own middle; or, all at once, takes away what a going left on it.
        if animated { Tokens.Motion.present(button, from: Self.buttonOrigin, entering: true) } else { Tokens.Motion.settle(button) }
    }

    private static let buttonOrigin = Tokens.Motion.Origin.point(CGPoint(x: 0.5, y: 0.5))

    /// Takes a button out of the field, if it's in it. `removing`: its pin is gone for good, so the button goes
    /// whether or not it was showing.
    private func takeAway(_ button: IconButton, animated: Bool, removing: Bool) {
        let wasDrawn = drawn.remove(ObjectIdentifier(button)) != nil
        guard wasDrawn || removing else { return }
        button.isPressed = false
        button.isHovered = false
        let finish = { [weak self, weak button] in
            // Back in the field meanwhile: it stays.
            guard let self, let button, !self.drawn.contains(ObjectIdentifier(button)) else { return }
            button.isHidden = true
            Tokens.Motion.settle(button)
            if removing { button.removeFromSuperview() }
        }
        guard wasDrawn, animated else { finish(); return }
        // A pin taken away in the bar goes off where it was: the bar closes its shelf at once, and the button, left in
        // it, would go off past the shelf's end, over the page's edge and whatever is beside it.
        if removing, buttonsOnly, button.superview === shelf, let bar = shelf.superview {
            // Out of sight with its shelf (a switch holding what ends the bar until it's the next page's), it simply
            // goes: moved out of the shelf, it would show, whole, as it went.
            guard ((shelf.layer?.presentation() ?? shelf.layer)?.opacity ?? 1) > 0.5 else { finish(); return }
            let place = bar.convert(button.frame, from: shelf)
            bar.addSubview(button)
            button.frame = place
        }
        Tokens.Motion.present(button, from: Self.buttonOrigin, entering: false, completion: finish)
    }

    /// The field's trailing end belongs to its buttons (`pressOutset`): a press on the rim around one presses it
    /// rather than opening the command bar.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        for button in [translateButton, readerButton, mediaButton, captureButton, siteControlsButton] where !button.isHidden {
            if button.pressArea.contains(button.convert(local, from: self)) { return button }
        }
        // Buttons alone: the gaps belong to the bar and drag the window.
        return buttonsOnly ? nil : super.hitTest(point)
    }

    override func stateDidChange(animated: Bool) {
        // The space's tinted field, lighter on hover and press. In the top bar, a neutral field that also shows on white.
        // None for buttons alone.
        let fill = buttonsOnly ? NSColor.clear : isOnPage ? (isPressed ? Tokens.Color.pressedFill : isHovered ? Tokens.Color.highlight : Tokens.Color.fieldFill)
            : isPressed ? Tokens.Chrome.fieldPressed : isHovered ? Tokens.Chrome.fieldHover : Tokens.Chrome.field
        layer?.set(backgroundColor: cgColor(fill), animated: animated && !isHovered)
        Tokens.Motion.withoutAnimation {
            layer?.borderWidth = 0
        }
    }
}

/// The address field's pinned extensions, in a row of their own just after it (`AddressView.shelf`). Only the buttons
/// take clicks: the gaps belong to what's under them.
final class PinShelf: NSView {
    fileprivate weak var owner: AddressView?

    nonisolated override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        owner?.shelfResized()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        for case let button as IconButton in subviews where !button.isHidden {
            if button.pressArea.contains(button.convert(local, from: self)) { return button }
        }
        return nil
    }
}

/// One dot per space at the bottom of the sidebar.
final class SpaceDotView: InteractiveView {
    let spaceID: UUID
    private let dot = CALayer()
    /// A space with an icon shows it here instead of a dot, quiet until it's the space you're in.
    private let iconView = NSImageView()
    var icon: String? {
        didSet {
            guard icon != oldValue else { return }
            iconSize = 0
            stateDidChange(animated: false)
        }
    }
    /// The side the icon's image was drawn for: drawn again only when its key's room changes it.
    private var iconSize: CGFloat = 0
    var color: NSColor = .gray { didSet { stateDidChange(animated: false) } }
    var isDropTarget = false { didSet { stateDidChange(animated: true) } }
    /// While a swipe pulls toward or away from this space: how much it looks like the space you're in, 0 to 1,
    /// following the fingers. Nil the rest of the time; clearing it eases back to what's really selected.
    var swipeShare: CGFloat? {
        didSet {
            guard oldValue != swipeShare else { return }
            settlesFromSwipe = swipeShare == nil
            stateDidChange(animated: false)
        }
    }
    private var settlesFromSwipe = false
    /// While ⌃ is held: the number that goes to this space with ⌃. The sidebar shows it just above the icon
    /// (`SidebarView.refreshSpaceNumbers`), outside this row, which clips; the icon stays in sight, since it's what
    /// says which space is which as you choose.
    var hint: Int? { didSet { if oldValue != hint { stateDidChange(animated: false) } } }

    init(spaceID: UUID) {
        self.spaceID = spaceID
        super.init(frame: NSRect(x: 0, y: 0, width: Tokens.Sidebar.button, height: Tokens.Sidebar.button))
        pressSinks = true
        // Round, as every button standing on its own.
        layer?.cornerRadius = Tokens.Sidebar.button / 2
        layer?.addSublayer(dot)
        // Every icon fit to the same square and centered in it, whatever its drawing's own width (a book is wider
        // than a flame), so the row reads as evenly spaced marks.
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.imageAlignment = .alignCenter
        iconView.isHidden = true
        addSubview(iconView)
        setAccessibilityRole(.button)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        stateDidChange(animated: false)
    }

    /// Each space is a small key with its number, set in tabular figures like a dial marking. The space you're in
    /// is pressed in: a lighter, lit face of the frame's color;
    /// the others are quiet keys, their numbers faint. A space with an icon shows the icon in place of its number.
    var number = 0 { didSet { if oldValue != number { numberLayer.string = "\(number)"; stateDidChange(animated: false) } } }
    private lazy var numberLayer: CATextLayer = {
        let text = CATextLayer()
        text.alignmentMode = .center
        text.contentsScale = pixelScale
        text.font = Tokens.Font.figures(10, weight: .regular)
        text.fontSize = 10
        layer?.addSublayer(text)
        return text
    }()
    private let tick = CALayer()
    private var wasSelected: Bool?

    override func stateDidChange(animated: Bool) {
        // VoiceOver says which space you're in.
        setAccessibilityValue(isSelected ? String(localized: "current space", comment: "Spoken by VoiceOver after a space's button at the bottom of the sidebar: it's the space you're in.") : nil)
        setAccessibilitySelected(isSelected)
        let side = Tokens.Sidebar.spaceKey
        let share = swipeShare ?? (isSelected ? 1 : 0)
        let ink = Tokens.Color.textPrimary
        let resting: CGFloat = isHovered ? 0.55 : 0.36
        let tint = ink.withAlphaComponent(resting + (0.86 - resting) * share)
        let changed = (wasSelected != nil && wasSelected != isSelected && swipeShare == nil) || settlesFromSwipe
        wasSelected = isSelected
        settlesFromSwipe = false
        // A quiet dot per space; the one you're in stretches into a short pill in full ink. No boxes, no numbers:
        // the dot's tooltip names the space and its ⌃ key.
        // A space with an icon shows the icon, small, in place of its dot; the one you're in is simply the brightest.
        _ = side
        // Never larger than its key leaves room for.
        let iconSide = min(Tokens.Sidebar.spaceIcon, max(10, min(bounds.width, bounds.height) - Tokens.Sidebar.spaceIconRoom))
        if let icon, iconSize != iconSide {
            iconSize = iconSide
            // A symbol's glyph sits a little inside its square, as the 12pt one did in the 14pt square.
            iconView.image = IconChoice.image(icon, size: IconChoice.isSymbol(icon) ? round(iconSide * 6 / 7) : iconSide)
        } else if icon == nil {
            iconView.image = nil
        }
        // At the bottom bar's larger size: a 7pt dot, the one you're in a pill 12pt longer.
        let dotSide: CGFloat = icon == nil ? 7 : 2
        let width = icon == nil ? dotSide + 12 * share : 0
        let dotY = icon == nil ? bounds.midY - dotSide / 2
            : (isFlipped ? bounds.midY + iconSide / 2 + 3 : bounds.midY - iconSide / 2 - 3 - dotSide)
        let key = CGRect(x: bounds.midX - width / 2, y: dotY, width: width, height: dotSide)
        let dotFill = ink.withAlphaComponent((isPressed ? 0.6 : 1) * (resting * 0.8 + (0.86 - resting * 0.8) * share))
        let apply = {
            self.dot.frame = key
            self.dot.cornerRadius = dotSide / 2
            self.dot.cornerCurve = .continuous
            self.dot.backgroundColor = self.cgColor(dotFill)
            self.dot.borderWidth = 0
            self.dot.shadowOpacity = 0
            self.dot.opacity = 1
            self.numberLayer.isHidden = true
            self.tick.opacity = 0
        }
        if tick.superlayer == nil { layer?.addSublayer(tick) }
        numberLayer.isHidden = true
        numberLayer.contentsScale = pixelScale
        iconView.frame = NSRect(x: bounds.midX - iconSide / 2, y: bounds.midY - iconSide / 2, width: iconSide, height: iconSide)
        iconView.isHidden = icon == nil
        iconView.contentTintColor = tint
        // An emoji keeps its colors, so it says which space is yours by how strongly it shows.
        iconView.alphaValue = icon.map(IconChoice.isSymbol) == false ? 0.45 + 0.55 * share : 1
        if changed && !Tokens.Motion.reduceMotion {
            CATransaction.begin()
            CATransaction.setAnimationDuration(Tokens.Motion.state)
            CATransaction.setAnimationTimingFunction(Tokens.Motion.easeOut)
            apply()
            CATransaction.commit()
        } else {
            Tokens.Motion.withoutAnimation(apply)
        }
        // The key itself answers the pointer, a wash over its whole square under it, so you can see which space you're
        // on before you click; a drop over it lights it as the drop target.
        let fill: NSColor? = isDropTarget || isPressed ? Tokens.Chrome.pressed : isHovered ? Tokens.Chrome.hover : nil
        layer?.set(backgroundColor: fill.map { cgColor($0) }, animated: animated && !isHovered)
    }
}

/// The sidebar: navigation, address, bookmarks, tabs and spaces. Drawn entirely by us.
final class SidebarView: NSView {
    weak var delegate: SidebarDelegate? {
        didSet { allLists.forEach { $0.delegate = delegate } }
    }

    /// The top row's and bottom bar's buttons: 26pt, 14pt glyphs, every glyph's ink on the traffic lights' line.
    static let toolbarButton: CGFloat = Tokens.Sidebar.button
    /// The sidebar toggle's glyph: the panel drawn on the side the sidebar is on.
    static func toggleSymbol(onRight: Bool) -> String { onRight ? "sidebar.right" : "sidebar.left" }

    static func chromeButton(_ symbol: String, toolTip: String) -> IconButton {
        let button = IconButton(symbol: symbol, size: toolbarButton, symbolSize: Tokens.Sidebar.glyph, toolTip: toolTip)
        button.isChrome = true
        return button
    }

    /// The bottom bar's buttons, a step larger than the toolbar's (`Sidebar.bottomButton`).
    static func bottomButton(_ symbol: String, toolTip: String) -> IconButton {
        let button = IconButton(symbol: symbol, size: Tokens.Sidebar.bottomButton, symbolSize: Tokens.Sidebar.bottomGlyph, toolTip: toolTip)
        button.isChrome = true
        return button
    }
    // The four top controls are one set: Apple's own symbols, drawn at one size and weight, so they match and line up.
    let backButton = SidebarView.chromeButton("chevron.left", toolTip: String(localized: "Back", comment: "Tooltip of the sidebar's back button."))
    let forwardButton = SidebarView.chromeButton("chevron.right", toolTip: String(localized: "Forward", comment: "Tooltip of the sidebar's forward button."))
    let reloadButton = SidebarView.chromeButton("arrow.clockwise", toolTip: String(localized: "Reload", comment: "Tooltip of the sidebar's reload button."))
    /// ⋯ at the top row's end, with the address in the sidebar: Kavoom's own menu (`BrowserMenu`), as the bar above the
    /// page has it at its end (`TopBarView.menuButton`).
    let menuButton = SidebarView.chromeButton("ellipsis", toolTip: String(localized: "More", comment: "Tooltip of the ⋯ at the end of the bar above the page: opens Kavoom's menu, with new tabs and windows, History, Downloads, Settings and Help."))
    /// Stand-in for the traffic lights while the sidebar slides.
    private let trafficLightsPicture = NSImageView()
    let sidebarButton = SidebarView.chromeButton(SidebarView.toggleSymbol(onRight: false), toolTip: String(localized: "Hide Sidebar", comment: "Tooltip of the sidebar button while the sidebar shows."))
    let address = AddressView()
    let favorites = FavoritesView()
    /// The current space's list. A switch hands it the pane's list that brought the space in (`trade`), so it's a
    /// different view after one: look it up each time, never keep it.
    private(set) var list = SidebarListView()
    /// The list's scroll view: like the list, a pane's after a switch (`trade`).
    private(set) var scrollView = SidebarScrollView()
    /// Tabs running on below the bottom of the list fade out there, rather than being sliced off by the footer.
    private let bottomFade = CAGradientLayer()
    /// The spaces either side, each in a list of its own: the one a swipe pulls in beside the current list, and the
    /// one a switch slides in. Made ahead of time, so a swipe never waits for a list to be built.
    private var panes = (left: SpacePane(), right: SpacePane())
    private func pane(_ side: CGFloat) -> SpacePane { side < 0 ? panes.left : panes.right }

    private let bottomBar = NSView()
    /// The dots, between Settings and the +. Too many to fit at a size you can click, they scroll sideways, keeping
    /// the space you're in in view, with their ends faded.
    private let dotStrip = DotStrip()
    /// Now Playing cards, newest first, one per background tab playing (`NowPlayingChoice`), including fading ones.
    /// Several make one deck: the newest in front, nearest the dots, the rest behind it with their edges showing above
    /// it (`nowPlayingEdges`). Under the pointer the deck opens upward, a card for each, the tabs' list giving them room,
    /// and closes again a moment after the pointer leaves (`nowPlayingExpanded`).
    private(set) var nowPlayingCards: [NowPlayingView] = []
    /// The deck open, every card showing.
    private(set) var nowPlayingExpanded = false
    /// Closing, or a new card coming to the front: the cards behind still show until it's done.
    private var nowPlayingSettling = false
    private var nowPlayingCollapse: DispatchWorkItem?
    /// The edges of the cards behind the front one while the deck is closed, the nearer first.
    private let nowPlayingEdges = [NowPlayingEdge(depth: 1), NowPlayingEdge(depth: 2)]
    /// Card title, play button or Play, and close or Hide; with the card's tab.
    var onNowPlayingShow: ((Tab) -> Void)?
    var onNowPlayingToggle: ((Tab) -> Void)?
    var onNowPlayingHide: ((Tab) -> Void)?
    /// A card's right-click menu.
    var onNowPlayingMenu: ((Tab) -> NSMenu?)?
    /// Ready update above the dots; Restart installs it.
    let updateCard = UpdateCard()

    /// Settings, at the start of the bar at the bottom; while Settings shows, its back arrow stands in the same place.
    let settingsButton = SidebarView.bottomButton("gearshape", toolTip: String(localized: "Settings", comment: "Tooltip of the sidebar's Settings button."))
    var onOpenSettings: (() -> Void)?
    /// A circle with an arrow, drawn in code so the progress ring lies exactly on the circle: one center, one size.
    /// It stands at the end of the space name's line (`placePlus`).
    let downloadsButton: IconButton = {
        // The bottom bar's size, as Settings' gear: the circle reads as large as the gear across the sidebar.
        let button = SidebarView.bottomButton("arrow.down.circle", toolTip: String(localized: "Downloads", comment: "Tooltip of the sidebar's downloads button."))
        button.glyph = DownloadGlyph.image(.arrow, glyph: DownloadGlyph.downloadsGlyph)
        return button
    }()
    /// The +: a tab, a folder or a space. It stands at the end of the bar at the bottom, Settings' mirror image
    /// (`layoutBottomBar`).
    let newSpaceButton: IconButton = {
        let button = SidebarView.bottomButton("plus", toolTip: SidebarView.addTip)
        // VoiceOver: a button that opens a menu.
        button.setAccessibilityRole(.menuButton)
        // Grown with the bar's other glyphs, from the 16pt plus drawn beside 14pt ones.
        button.glyph = LineGlyph.plus(side: (LineGlyph.side * Tokens.Sidebar.bottomGlyph / Tokens.Sidebar.glyph).rounded())
        return button
    }()
    private var dots: [SpaceDotView] = []
    /// While ⌃ is held: each space shows the number ⌃ goes to it with. Spaces added, removed or moved meanwhile
    /// follow.
    var showsSpaceNumbers = false { didSet { if oldValue != showsSpaceNumbers { refreshSpaceNumbers() } } }
    private var spaceHints: [NumberHintView] = []
    private func refreshSpaceNumbers() {
        if showsSpaceNumbers { showSpaceName(over: nil) }
        let old = spaceHints
        spaceHints = []
        old.forEach { $0.show(false) }
        DispatchQueue.main.asyncAfter(deadline: .now() + Tokens.Motion.exit) { old.forEach { $0.removeFromSuperview() } }
        for (dot, label) in zip(dots, SpaceNumbers.labels(count: dots.count)) {
            dot.hint = showsSpaceNumbers ? label : nil
            guard showsSpaceNumbers, let label else { continue }
            let view = NumberHintView()
            view.showsCommand = false
            view.number = label
            addSubview(view)
            spaceHints.append(view)
            view.show(true)
        }
        layoutSpaceHints()
    }
    /// Each number just above its space's icon, centered on it.
    private func layoutSpaceHints() {
        let numbered = dots.filter { $0.hint != nil }
        for (dot, view) in zip(numbered, spaceHints) {
            let key = dot.convert(dot.bounds, to: self), height = NumberHintView.height, gap: CGFloat = 2
            view.frame = NSRect(x: key.midX - view.width / 2, y: isFlipped ? key.minY - height - gap : key.maxY + gap,
                                width: view.width, height: height).integral
        }
    }
    // MARK: A space's name over its key

    /// The name of the space under the pointer, just over its key, in place of a tooltip: you see which space each
    /// key is as you move along them.
    private let spaceNameBubble = SpaceNameBubble()
    private var spaceNameWork: DispatchWorkItem?

    /// The pointer came onto a key or left one. The first name comes after a moment, so a pointer passing over the bar
    /// on its way elsewhere says nothing; once one shows, the next key's name takes its place at once, as the Dock's
    /// do. Off the keys, it goes after a moment's grace, so crossing the gap between two keys keeps it.
    private func spaceKeyHovered(_ dot: SpaceDotView, _ hovered: Bool) {
        spaceNameWork?.cancel()
        spaceNameWork = nil
        if hovered, spaceNameBubble.isShown {
            showSpaceName(over: dot)
            return
        }
        let work = DispatchWorkItem { [weak self, weak dot] in
            guard let self else { return }
            self.spaceNameWork = nil
            self.showSpaceName(over: hovered ? dot : self.dots.first { $0.isHovered })
        }
        spaceNameWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (hovered ? Self.spaceNameDelay : Self.spaceNameGrace), execute: work)
    }
    private static let spaceNameDelay: TimeInterval = 0.25
    private static let spaceNameGrace: TimeInterval = 0.1

    /// Shows the name of `dot`'s space over it, or (nil) puts it away. Never while the ⌃ numbers, Settings, a swipe or
    /// a drag have the keys, nor over one that's pressed or out of sight.
    func showSpaceName(over dot: SpaceDotView?) {
        if dot == nil { spaceNameWork?.cancel(); spaceNameWork = nil }
        guard let dot, dot.isHovered || debugShowsSpaceName, dot.window != nil, !dot.isHiddenOrHasHiddenAncestor, !dot.isPressed,
              !showsSpaceNumbers, !showsSettings, spaceDrag == nil, swipeOffset == 0, dot.swipeShare == nil,
              let space = Library.shared.space(dot.spaceID), let index = dots.firstIndex(where: { $0 === dot }) else {
            spaceNameBubble.show(false)
            return
        }
        if spaceNameBubble.superview !== self || subviews.last !== spaceNameBubble { addSubview(spaceNameBubble) }
        // The first nine have ⌃1 to ⌃9 (fixed keys, not in Settings › Shortcuts).
        spaceNameBubble.set(name: space.name, shortcut: index < 9 ? "⌃\(index + 1)" : nil)
        spaceNameSpace = space.id
        let key = dot.convert(dot.bounds, to: self)
        let size = spaceNameBubble.size
        // Centered over the key, kept inside the sidebar: the end keys' names lean in rather than spill over its edge.
        let edge = Tokens.Sidebar.edge
        let x = min(max(edge, round(key.midX - size.width / 2)), bounds.width - edge - size.width)
        let y = isFlipped ? key.minY - Self.spaceNameGap - size.height : key.maxY + Self.spaceNameGap
        spaceNameBubble.place(NSRect(x: x, y: round(y), width: size.width, height: size.height))
        spaceNameBubble.show(true)
    }
    private static let spaceNameGap: CGFloat = 2
    /// The space whose name shows.
    private var spaceNameSpace: UUID?
    /// `spacename <index>|off` (debug): shows a key's name as the pointer would, the pointer elsewhere.
    private(set) var debugShowsSpaceName = false

    /// The pointer's own path: the key lit as under the pointer, its name coming after the usual moment.
    func debugShowSpaceName(_ index: Int?) {
        debugShowsSpaceName = index != nil
        for (i, dot) in dots.enumerated() { dot.isHovered = i == index }
    }

    /// Whether the space keys are there to show numbers on: more than one space, in a window that switches them.
    var hasSpaceKeys: Bool { !isPrivate && dots.count > 1 }
    /// A private window keeps to one space and makes none: no dots to switch, no button to add one.
    var isPrivate = false {
        didSet {
            newSpaceButton.isHidden = isPrivate
            dots.forEach { $0.isHidden = isPrivate }
        }
    }
    /// Hairline under the space name while the list is scrolled, like a Mac scroll edge.
    private let topSeparator = ColorView(color: Tokens.Color.separator)
    /// Width reserved on the left of the top row for the traffic lights.
    var trafficLightsWidth: CGFloat = 52 { didSet { if trafficLightsWidth != oldValue { needsLayout = true } } }
    /// The sidebar is on the window's right: its toggle's glyph shows that, and while the bar above the page holds the
    /// address and the traffic lights its top row is the left one's mirror image (`topRowFrames`).
    var isOnRight = false {
        didSet {
            guard isOnRight != oldValue else { return }
            sidebarButton.symbol = Self.toggleSymbol(onRight: isOnRight)
            needsLayout = true
        }
    }
    /// Back, forward, reload and the address are here, under the traffic lights; false while they're in the bar above
    /// the page (`TopBarView`), and the favorites and tabs move up into the address's place.
    var holdsAddress = true {
        didSet {
            guard holdsAddress != oldValue else { return }
            for list in allLists { list.headerInTopRow = !holdsAddress }
            // The name back over the list: faded out with the top row while Settings show, it comes back with the list,
            // which they hide anyway, and not when they close (it's no longer the top row's).
            if holdsAddress { allLists.forEach { $0.headerView?.alphaValue = 1 } }
            // Leaving the top bar: back to the field with the site, shown as it is here (the bar fades what it holds).
            if holdsAddress { address.buttonsOnly = false; addressViews.forEach { addSubview($0); $0.alphaValue = 1 } }
            // Moved while Settings cover the sidebar (chosen in Settings › Appearance): what goes to the bar above
            // the page goes as it is there, shown; what comes back is covered with the rest until they close.
            if !holdsAddress { addressViews.forEach { $0.isHidden = false; $0.alphaValue = 1 } }
            if holdsAddress, settingsSettled { addressViews.forEach { $0.isHidden = true } }
            needsLayout = true
        }
    }
    /// Where the favorites start while the address is above the page: the page's top, so the two line up under the
    /// top row (set by the window as it lays out the page).
    var contentTop: CGFloat = TopBarView.height { didSet { if contentTop != oldValue { needsLayout = true } } }
    /// What moves to the bar above the page: the three buttons in order, then the address.
    var addressButtons: [IconButton] { [backButton, forwardButton, reloadButton] }
    /// The address and what goes with it in the sidebar: its row's buttons and ⋯, the field and its pins.
    private var addressViews: [NSView] { addressButtons + [menuButton, address, address.shelf] }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true

        for button in [sidebarButton, backButton, forwardButton, reloadButton] { addSubview(button) }
        list.placeHeaderInTopRow = { [weak self] header in self?.placeNameInTopRow(header) }
        // A pane's list during a swipe or a switch names its space in the top row too (`showTitle`), not its own.
        for pane in [panes.left, panes.right] { pane.list.placeHeaderInTopRow = { $0.isHidden = true } }
        for list in allLists { list.headerInTopRow = !holdsAddress }
        incomingTitle.isHidden = true
        incomingTitle.setAccessibilityElement(false)
        addSubview(incomingTitle)
        trafficLightsPicture.imageScaling = .scaleNone
        trafficLightsPicture.isHidden = true
        addSubview(trafficLightsPicture)
        addSubview(address)
        addSubview(address.shelf)
        addSubview(favorites)
        favorites.onHeightChange = { [weak self] in self?.needsLayout = true }

        Self.setUpScroll(scrollView)
        scrollView.documentView = list
        // Like Arc, the sidebar scrolls without showing a scroll bar.
        scrollView.hasVerticalScroller = false
        addSubview(scrollView)
        scrollView.wantsLayer = true
        scrollView.layer?.mask = bottomFade
        addSubview(panes.left.scroll)
        addSubview(panes.right.scroll)
        addSubview(panes.left.favoritesHolder)
        addSubview(panes.right.favoritesHolder)
        topSeparator.alphaValue = 0
        addSubview(topSeparator)
        NotificationCenter.default.addObserver(self, selector: #selector(listScrolled), name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
        // Tabs opened or closed: the fade at the list's foot shows only while some run on under it.
        list.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(listScrolled), name: NSView.frameDidChangeNotification, object: list)

        updateCard.isHidden = true
        addSubview(updateCard)
        for edge in nowPlayingEdges {
            addSubview(edge, positioned: .below, relativeTo: updateCard)
            edge.hoverChanged = { [weak self] _ in self?.nowPlayingHoverChanged() }
            edge.onClick = { [weak self] _ in self?.setNowPlayingExpanded(true) }
        }

        bottomBar.addSubview(dotStrip)
        bottomBar.addSubview(settingsButton)
        bottomBar.addSubview(newSpaceButton)
        addSubview(menuButton)
        addSubview(downloadsButton)
        settingsBackButton.alphaValue = 0
        settingsBackButton.isHidden = true
        // It only ever closes them: a quick second press after it closed them (a double-click's) does nothing more.
        settingsBackButton.onClick = { [weak self] _ in if self?.showsSettings == true { self?.onCloseSettings?() } }
        addSubview(bottomBar)
        settingsTitle.alphaValue = 0
        settingsTitle.isHidden = true
        // A space's name, to VoiceOver, is a button that folds its pinned tabs: this one only names what's below.
        settingsTitle.setAccessibilityElement(false)
        settingsTitle.name = String(localized: "Settings", comment: "Over Settings' sections in the sidebar, where the space's name is.")
        addSubview(settingsTitle)
        // Over the title, at the end of its line.
        addSubview(settingsBackButton)
        // Settings › Appearance › Large space names, chosen with Settings in the sidebar: their title takes it too.
        nameStyleToken = NotificationCenter.default.addObserver(forName: SpaceHeaderView.styleChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.settingsTitle.refreshInk()
                self?.settingsTitle.needsLayout = true
                self?.needsLayout = true
            }
        }
        downloadsButton.onClick = { [weak self] _ in
            guard let self else { return }
            self.delegate?.sidebarShowDownloads(from: self.downloadsButton)
        }
        settingsButton.onClick = { [weak self] _ in self?.settingsSpotPressed() }
        // A menu, as Arc's + is: a tab, a folder or a space, which a single space has no other button for.
        newSpaceButton.onClick = { [weak self] _ in self?.showAddMenu() }
        address.onClick = { [weak self] _ in self?.delegate?.sidebarOpenCommandBar() }
        themeToken = Brand.themeChanged.observe { [weak self] in
            self?.tintDownloadsRing()
            self?.settingsTitle.refreshInk()
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    nonisolated override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { true }

    /// What the + says it does, for its tooltip and VoiceOver.
    static var addTip: String {
        String(localized: "New Tab, Folder or Space", comment: "Tooltip of the + button at the end of the bar at the bottom of the sidebar: opens a menu to add a tab, a folder or a space.")
    }

    /// Opens over the + at the sidebar's foot, in the sidebar, its trailing edge at the button's, rising from it as a
    /// menu from a bar at the bottom does. Clicked again while it's open, the + closes it.
    func showAddMenu() {
        if let open = MenuPanel.current, open.anchor === newSpaceButton { open.close(); return }
        guard let entries = delegate?.sidebarAddMenu(), !entries.isEmpty else { return }
        let button = newSpaceButton
        button.isSelected = true
        MenuPanel.show(entries, from: button, placement: .above) { [weak button] in button?.isSelected = false }
    }

    /// Right-click where no row or button has a menu of its own (below the tabs, between the favorites, the bar at
    /// the bottom): what you'd make here, in the same menu as the +. Not on the address or the buttons above it,
    /// which belong to the page. On the + itself, its own menu, unless Settings have put it away.
    func showBlankMenu(for event: NSEvent) -> Bool {
        let point = convert(event.locationInWindow, from: nil)
        if !newSpaceButton.isHidden, !showsSettings, newSpaceButton.bounds.contains(newSpaceButton.convert(event.locationInWindow, from: nil)) {
            showAddMenu()
            return true
        }
        guard point.y >= (holdsAddress ? address.frame.maxY : contentTop) else { return false }
        guard let entries = delegate?.sidebarBlankMenu(), !entries.isEmpty else { return false }
        MenuPanel.show(entries, from: self, placement: .at(event.locationInWindow))
        return true
    }

    override func rightMouseDown(with event: NSEvent) {
        if !showBlankMenu(for: event) { super.rightMouseDown(with: event) }
    }

    /// The sidebar acts as the title bar: drag to move, double-click to zoom (or the system setting). Control-click is a
    /// right-click. Double-click in empty tab space opens a new tab, as in Arc (#262), unless turned off.
    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control), showBlankMenu(for: event) { return }
        if event.clickCount == 2, Self.doubleClickOpensNewTab, isInList(event) {
            delegate?.sidebarDoubleClickedBlank()
            return
        }
        window?.titleBarMouseDown(event)
    }

    /// Settings › Appearance › Double-click the sidebar for a new tab. On by default.
    static var doubleClickOpensNewTab: Bool {
        get { UserDefaults.standard.object(forKey: "sidebarDoubleClickNewTab") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "sidebarDoubleClickNewTab") }
    }

    /// A press in empty tab list space (rows would have taken it). Not the top row, address or bottom bar, which stay
    /// title bar.
    private func isInList(_ event: NSEvent) -> Bool {
        !scrollView.isHidden && scrollView.frame.contains(convert(event.locationInWindow, from: nil))
    }

    @objc private func listScrolled() {
        // Scrolled, it's drawn live: a picture of it left by a slide would be drawn again on every step of the scroll.
        if !rasterized.isEmpty, handOff == nil, swipeState != .tracking { endRasterizing() }
        list.pinHeader()
        updateBottomFade()
        updateTopSeparator()
    }

    private func updateTopSeparator() {
        // Below the pinned space name.
        let pad = Tokens.Sidebar.edge
        let y = scrollView.frame.minY + list.headerHeight
        if topSeparator.frame.minY != y || topSeparator.frame.width != bounds.width - pad * 4 {
            topSeparator.frame = NSRect(x: pad * 2, y: y, width: bounds.width - pad * 4, height: Tokens.Metric.hairline)
        }
        let shows = scrollView.contentView.bounds.minY > 1
        if (topSeparator.alphaValue > 0) != shows {
            Tokens.Motion.animate(Tokens.Motion.feedback) { self.topSeparator.animator().alphaValue = shows ? 1 : 0 }
        }
    }

    // MARK: Layout

    /// The top row across the sidebar's width, x only: the toggle, and back, forward and reload, in that order.
    /// The toggle sits right after the traffic lights, where Arc and Safari put it, its glyph `Sidebar.lightsGap`
    /// after them (the button's own padding inside that); without them (full screen) it starts the row,
    /// `Sidebar.edge` in. Back, forward and reload are at the trailing end, their glyphs a button apart, reload centered
    /// over the last button of the address's row: Site Controls, or the last extension pinned after the field. A
    /// sidebar on the right has the same row, the
    /// lights at its left end, as Arc's has (#166).
    /// `mirrored` (on the right, with the bar above the page holding the address and the lights): the mirror image,
    /// the toggle at the sidebar's outer (right) end, where the bar keeps it while the sidebar is hidden, and back
    /// (when they're there) where reload is on the left, mirrored.
    /// `menu`: ⋯ after reload, where reload would be, the three a button further in (`menuButton`).
    static func topRowFrames(width: CGFloat, trafficLightsWidth: CGFloat, onRight: Bool, mirrored: Bool = false,
                             menu: Bool = false) -> (toggle: NSRect, buttons: [NSRect]) {
        let b = toolbarButton, pad = Tokens.Sidebar.edge
        func at(_ x: CGFloat) -> NSRect { NSRect(x: x, y: 0, width: b, height: b) }
        // Reload stands right over the last button at the address row's end, centered on it, as the lights stand over
        // the lock at its start.
        let controlsMid = width - pad - AddressView.buttonInset - AddressView.buttonSide / 2
        let x = round(controlsMid - b / 2)
        if mirrored {
            // Back where reload is on the left, mirrored.
            let back = width - (x + b)
            return (at(width - pad - b), (0..<3).map { at(back + CGFloat($0) * b) })
        }
        let glyph = Tokens.Symbol.inkSize(toggleSymbol(onRight: onRight), size: Tokens.Sidebar.glyph).width
        let lead = trafficLightsWidth > 0 ? round(trafficLightsX + trafficLightsWidth + Tokens.Sidebar.lightsGap - (b - glyph) / 2) : pad
        let count = menu ? 4 : 3
        return (at(lead), (0..<count).map { at(x - CGFloat(count - 1 - $0) * b) })
    }

    #if DEBUG
    var debugToggleFrame: NSRect { sidebarButton.frame }
    #endif

    /// Where the traffic lights start, from the sidebar's left edge.
    static let trafficLightsX = Tokens.Sidebar.lightsX

    /// The y position (from the top) where the traffic lights should be centered.
    var trafficLightCenterY: CGFloat { Tokens.Sidebar.lightsCenter + topRowDrop }
    /// How far the top row sits below its usual line: framed, the bar above the page starts the frame's inset down,
    /// and the lights and the sidebar's toggle stay on its middle line with its buttons (set by the window).
    var topRowDrop: CGFloat = 0 { didSet { if topRowDrop != oldValue { needsLayout = true } } }

    override func layout() {
        super.layout()
        defer { if showsSpaceNumbers { layoutSpaceHints() } }
        let pad = Tokens.Sidebar.edge
        let width = bounds.width
        // On the window's lights, wherever they stand off the row's usual line (docked, as far in as on the floating
        // sidebar), as the space's name and Downloads are.
        let rowCenter = trafficLightCenterY + lightsShift.dy
        placeTrafficLightsPicture()
        let button = Self.toolbarButton
        let row = Self.topRowFrames(width: width, trafficLightsWidth: trafficLightsWidth, onRight: isOnRight, mirrored: isOnRight && !holdsAddress,
                                    menu: holdsAddress)
        func onLine(_ rect: NSRect) -> NSRect { NSRect(x: rect.minX, y: rowCenter - button / 2, width: button, height: button) }
        for (b, rect) in zip([backButton, forwardButton, reloadButton, menuButton], row.buttons) where holdsAddress { b.frame = onLine(rect) }
        menuButton.isHidden = !holdsAddress
        // After the lights as far as they're shifted, so the gap between them stays.
        sidebarButton.frame = onLine(row.toggle).offsetBy(dx: trafficLightsWidth > 0 ? lightsShift.dx : 0, dy: 0)
        if list.headerInTopRow, let header = list.headerView { placeNameInTopRow(header) }
        if holdsAddress {
            address.place(in: NSRect(x: pad, y: Tokens.Sidebar.addressTop, width: width - pad * 2, height: Tokens.Sidebar.addressHeight))
        }
        // With the address above the page, the favorites (or the tabs, without any) start where the page does.
        let topEdge = holdsAddress ? address.frame.maxY + Tokens.Space.x2 : contentTop

        let bottomHeight = Tokens.Sidebar.bottomBarHeight
        // Its buttons sit as far from the bottom edge as from the side, and a little more (`bottomLift`), so the bar
        // stands clear of the window's rounded foot.
        let buttonInset = (bottomHeight - Tokens.Sidebar.bottomButton) / 2
        bottomBar.frame = NSRect(x: 0, y: bounds.height - bottomHeight + buttonInset - pad - Tokens.Sidebar.bottomLift, width: width, height: bottomHeight)
        let favoritesHeight = favorites.preferredHeight(for: width - pad * 2)
        favorites.isHidden = favoritesHeight == 0 || settingsSettled
        favoritesTop = topEdge
        // Home: mid-swipe it's drawn moved with the tabs (`holdLists`).
        favorites.frame = NSRect(x: pad, y: topEdge, width: width - pad * 2, height: favoritesHeight)
        let listTop = listTop(belowFavorites: favoritesHeight)
        let frames = bottomFrames()
        placeNowPlaying(frames)
        updateCard.frame = frames.update
        let listBottom = frames.listBottom
        scrollView.frame = NSRect(x: pad, y: listTop, width: width - pad * 2, height: listBottom - listTop)
        updateTopSeparator()
        if list.frame.width != scrollView.contentSize.width {
            list.setFrameSize(NSSize(width: scrollView.contentSize.width, height: max(list.frame.height, scrollView.contentSize.height)))
        }
        layoutBottomBar()
        placePanes()
        placePlus()
        updateBottomFade()
        layoutSettings()
    }

    /// Where the favorites start, under the address or the top row.
    private var favoritesTop: CGFloat = 0

    /// Where a space's list starts under favorites `height` tall: a gap below them, or where they'd be without any.
    private func listTop(belowFavorites height: CGFloat) -> CGFloat {
        height > 0 ? favoritesTop + height + Tokens.Sidebar.sectionGap
            : holdsAddress ? favoritesTop - Tokens.Space.x2 + Tokens.Sidebar.sectionGap : favoritesTop
    }

    /// The favorites of the space in front, from the window. While a switch is under way they keep the space being left,
    /// sliding out with its list, and take these once the new space is home (`endHandOff`).
    func showFavorites(_ shown: SidebarFavorites, animated: Bool = true) {
        if handOff != nil, favoritesHeld { heldFavorites = shown; return }
        favorites.reload(favorites: shown.favorites, selectedID: shown.selectedID, tabs: shown.tabs, animated: animated)
        needsLayout = true
    }
    /// The favorites keep the space being left while it slides out.
    private var favoritesHeld = false
    /// What came for them meanwhile.
    private var heldFavorites: SidebarFavorites?

    /// Fills a pane's favorites with its space's.
    private func fillFavorites(_ pane: SpacePane, space: UUID) {
        guard let shown = delegate?.sidebarFavorites(of: space) else { return }
        pane.useFavorites(forProfile: Library.shared.profileID(ofSpace: space))
        pane.favorites.reload(favorites: shown.favorites, selectedID: shown.selectedID, tabs: shown.tabs, animated: false)
    }

    /// Where Downloads stands: at the end of the space name's line, as far in from the sidebar's edge as the + is at
    /// the bottom. On the top row beside the window's buttons (left of the sidebar's toggle, when that's at this end),
    /// or over the list's own name, pinned at its top, where the address holds the top row.
    private var plusX: CGFloat {
        let button = Tokens.Sidebar.bottomButton
        let inset = round(Tokens.Sidebar.iconColumn + Tokens.Sidebar.favicon / 2 - button / 2)
        var x = bounds.width - inset - button
        if list.headerInTopRow, !sidebarButton.isHidden, sidebarButton.frame.maxX > x - Tokens.Space.x1 {
            x = sidebarButton.frame.minX - Tokens.Space.x1 - button
        }
        return x
    }

    /// The room a space's name leaves at the end of its line for Downloads.
    private var plusRoom: CGFloat { bounds.width - plusX + Tokens.Space.x1 }

    private func placePlus() {
        let button = Tokens.Sidebar.bottomButton
        let middle: CGFloat
        if list.headerInTopRow {
            middle = trafficLightCenterY + lightsShift.dy
        } else {
            // Mid-switch, at the name of the space coming in, as the top row already says it, gliding there with it.
            middle = (handOff?.pane.scroll.frame.minY ?? scrollView.frame.minY) + list.headerHeight / 2
        }
        let frame = NSRect(x: plusX, y: round(middle - button / 2), width: button, height: button)
        if handOff != nil, window != nil, abs(downloadsButton.frame.minY - frame.minY) > 0.5, !Tokens.Motion.reduceMotion {
            Tokens.Motion.glide(downloadsButton, to: frame)
        } else {
            downloadsButton.frame = frame
        }
        // A name in the list runs under it otherwise; one on the top row is set short of it (`topRowNameFrame`).
        let room = list.headerInTopRow ? 0 : max(0, plusRoom - (bounds.width - scrollView.frame.maxX))
        for list in allLists { (list.headerView as? SpaceHeaderView)?.trailingRoom = room }
        updatePlusRide()
    }

    /// The picture each space's name carries while the lists slide; made as they start.
    private var plusRidePicture: NSImage?

    /// Over the list's own name, Downloads goes with the lists while they slide (a swipe, its settling, a switch coming
    /// in): each name carries a picture of it, and the button steps out until they're still again. Settings keep it
    /// put away while they show.
    private func updatePlusRide() {
        let rides = !list.headerInTopRow && !downloadsButton.isHidden
            && (swipeOffset != 0 || handOff != nil || !panes.left.scroll.isHidden || !panes.right.scroll.isHidden)
        if rides, plusRidePicture == nil { plusRidePicture = plusPicture() }
        if !rides { plusRidePicture = nil }
        let picture = plusRidePicture
        Tokens.Motion.withoutAnimation { downloadsButton.alphaValue = picture == nil && !showsSettings ? 1 : 0 }
        let button = Tokens.Sidebar.bottomButton
        for header in allLists.compactMap({ $0.headerView as? SpaceHeaderView }) {
            guard let picture, let scroll = header.enclosingScrollView, let holder = header.superview else {
                header.showPlusMark(nil, at: .zero)
                continue
            }
            // Where the button stands over the list at rest, in the name's own place.
            let x = plusX - Tokens.Sidebar.edge - holder.convert(header.frame, to: scroll).minX
            header.showPlusMark(picture, at: NSRect(x: x, y: round((header.bounds.height - button) / 2), width: button, height: button))
        }
    }

    /// Downloads as it looks now, its ring too.
    private func plusPicture() -> NSImage? {
        let bounds = downloadsButton.bounds
        let scale = downloadsButton.pixelScale
        guard bounds.width > 0, bounds.height > 0, let layer = downloadsButton.layer,
              let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(bounds.width * scale), pixelsHigh: Int(bounds.height * scale),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        context.cgContext.scaleBy(x: scale, y: scale)
        if downloadsButton.isFlipped {
            context.cgContext.translateBy(x: 0, y: bounds.height)
            context.cgContext.scaleBy(x: 1, y: -1)
        }
        layer.render(in: context.cgContext)
        rep.size = bounds.size
        let picture = NSImage(size: bounds.size)
        picture.addRepresentation(rep)
        return picture
    }

    private func updateBottomFade() {
        Self.fade(bottomFade, for: scrollView, list: list)
    }

    /// Fade tabs at the bottom of a list only; the top has the pinned space name and its hairline.
    static func fade(_ mask: CAGradientLayer, for scrollView: NSScrollView, list: NSView) {
        let bounds = scrollView.bounds
        let clip = scrollView.contentView.bounds
        let moreBelow = list.frame.height - clip.maxY > 1
        let fade = bounds.height > 0 ? min(Tokens.Space.x6 / bounds.height, 0.5) : 0
        let clear = NSColor.clear.cgColor, solid = NSColor.black.cgColor
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // On the clip view while the list moves as a picture (`bakeFade`): the same place, in the clip view's terms.
        if let inner = scrollView.contentView.layer, inner.mask === mask, let outer = scrollView.layer {
            mask.frame = inner.convert(outer.bounds, from: outer)
        } else {
            mask.frame = bounds
        }
        // Drawn top to bottom in the list's own terms; the gradient's y runs the other way in an unflipped layer.
        mask.colors = [solid, solid, moreBelow ? clear : solid]
        mask.locations = [0, NSNumber(value: Double(1 - fade)), 1]
        let flipped = scrollView.layer?.isGeometryFlipped == true || scrollView.isFlipped
        mask.startPoint = CGPoint(x: 0.5, y: flipped ? 0 : 1)
        mask.endPoint = CGPoint(x: 0.5, y: flipped ? 1 : 0)
        CATransaction.commit()
    }

    private func layoutBottomBar() {
        let button = Tokens.Sidebar.bottomButton
        // Settings' glyph centered on the icon column, Downloads mirrored at the other end.
        let pad = round(Tokens.Sidebar.iconColumn + Tokens.Sidebar.favicon / 2 - button / 2)
        let h = bottomBar.bounds.height
        settingsButton.frame = NSRect(x: pad, y: (h - button) / 2, width: button, height: button)
        newSpaceButton.frame = NSRect(x: bottomBar.bounds.width - pad - button, y: (h - button) / 2, width: button, height: button)
        let available = newSpaceButton.frame.minX - settingsButton.frame.maxX - Tokens.Space.x2
        dotStrip.frame = NSRect(x: settingsButton.frame.maxX + Tokens.Space.x1, y: 0, width: max(0, available), height: h)
        // Never smaller than a comfortable target; past that, the row scrolls.
        let dotSize = Tokens.Sidebar.spaceKeyWidth(available: available, count: dots.count, hasIcons: dots.contains { $0.icon != nil },
                                                   smallest: DotStrip.smallest)
        let total = CGFloat(dots.count) * dotSize
        dotStrip.contentWidth = total
        var x = max(0, (available - total) / 2)
        for dot in dots {
            let frame = NSRect(x: x, y: (h - dotSize) / 2, width: dotSize, height: dotSize)
            if glidesDots, dot.frame.size == frame.size { Tokens.Motion.glide(dot, to: frame) } else { dot.frame = frame }
            x += dotSize
        }
        if let current = dots.first(where: \.isSelected) { dotStrip.reveal(current.frame) }
        // A name showing stays over its key as the keys move, and goes once none is under the pointer.
        if spaceNameBubble.isShown { showSpaceName(over: dots.first { $0.isHovered || debugShowsSpaceName && $0.spaceID == spaceNameSpace }) }
    }

    /// The space's name on the top row's line, after the window's buttons (or the sidebar's toggle, when it's here).
    private func placeNameInTopRow(_ header: NSView) {
        if header.superview !== self { addSubview(header) }
        header.frame = topRowNameFrame()
        incomingTitle.frame = header.frame
        // The list has caught up with the space switched to: its own name is the one showing.
        if let shown = (header as? SpaceHeaderView)?.spaceID, shown == incomingTitle.spaceID { showTitle(of: nil, share: 0, animated: false) }
    }

    /// Where a name goes on the top row's line: the space's, or Settings' while it shows.
    private func topRowNameFrame() -> NSRect {
        let pad = Tokens.Sidebar.edge
        let lead: CGFloat
        if !sidebarButton.isHidden {
            lead = sidebarButton.frame.maxX + Tokens.Space.x2
        } else if trafficLightsWidth > 0 {
            lead = Self.trafficLightsX + lightsShift.dx + trafficLightsWidth + Tokens.Sidebar.lightsGap
        } else {
            lead = pad + SidebarRowView.inset
        }
        // The header sets its name in from its own edge as a list row does: back out by as much.
        let inset = SidebarRowView.inset - Label.inset - (SpaceHeaderView.isLarge ? Tokens.Sidebar.spaceNameBearing : 0)
        let height = SpaceHeaderView.rowHeight
        let center = trafficLightCenterY + lightsShift.dy
        let x = round(lead - inset)
        // Short of Downloads at the line's end.
        return NSRect(x: x, y: round(center - height / 2), width: max(0, plusX - Tokens.Space.x1 - x), height: height)
    }

    /// The name of the space a swipe pulls in, or a switch brings, over the top row's own while it changes.
    private let incomingTitle = SpaceHeaderView()

    /// The top row's name from this space's toward `space`'s, `share` of the way.
    private func showTitle(of space: UUID?, share: CGFloat, animated: Bool) {
        guard list.headerInTopRow, let header = list.headerView else { return }
        let share = space == nil ? 0 : min(max(share, 0), 1)
        if let space, incomingTitle.spaceID != space {
            incomingTitle.spaceID = space
            incomingTitle.name = list.privateLabel ? (header as? SpaceHeaderView)?.name ?? "" : Library.shared.space(space)?.name ?? ""
            incomingTitle.icon = list.privateLabel ? nil : Library.shared.space(space)?.icon
            incomingTitle.refreshInk()
        }
        if space == nil { incomingTitle.spaceID = nil }
        incomingTitle.frame = header.frame
        incomingTitle.isHidden = share == 0
        func apply() {
            header.animator().alphaValue = 1 - share
            incomingTitle.animator().alphaValue = share
        }
        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = Tokens.Motion.state
                ctx.timingFunction = Tokens.Motion.easeOut
                apply()
            }
        } else {
            Tokens.Motion.withoutAnimation {
                // Over any fade still running on them (`passTitle`), so what's set is what's drawn.
                for view in [header, incomingTitle] { view.layer?.removeAnimation(forKey: "opacity") }
                header.alphaValue = 1 - share
                incomingTitle.alphaValue = share
            }
        }
    }

    /// A switch cutting into another, once the list stands for the space in between: the top row goes on from what
    /// it draws. That space's name, now the list's own, leaves from as strongly as it showed, and the new space's comes
    /// in over it from as strongly as it showed (not at all, unless it's the space being left): never more than the
    /// two, and they end on the new space's alone.
    private func passTitle(from shown: (leaving: CGFloat, coming: CGFloat)) {
        guard list.headerInTopRow, let new = currentSpaceID, let header = list.headerView as? SpaceHeaderView, header.spaceID != new else { return }
        showTitle(of: new, share: 1, animated: false)
        Self.fadeTitle(header, from: shown.leaving, to: 0)
        Self.fadeTitle(incomingTitle, from: shown.coming, to: 1)
    }

    /// How strongly the top row draws two spaces' names now, as the list's own name or the one coming in over it:
    /// `leaving`, the space the switch cut short was bringing in, and `coming`, the one it goes to instead. Nothing
    /// for a name that isn't there.
    static func titlesShown(list: (space: UUID?, shown: CGFloat), incoming: (space: UUID?, shown: CGFloat),
                            leaving: UUID?, coming: UUID?) -> (leaving: CGFloat, coming: CGFloat) {
        func shown(_ space: UUID?) -> CGFloat {
            guard let space else { return 0 }
            if incoming.space == space { return incoming.shown }
            return list.space == space ? list.shown : 0
        }
        return (shown(leaving), shown(coming))
    }

    /// How strongly a view is drawn this moment, partway through a fade or not; not at all while hidden.
    private static func shownOpacity(_ view: NSView?) -> CGFloat {
        guard let view, !view.isHidden else { return 0 }
        return CGFloat(view.layer?.presentation()?.opacity ?? Float(view.alphaValue))
    }

    /// From `from` to `to`, already set, over what's left of the way.
    private static func fadeTitle(_ view: NSView, from: CGFloat, to: CGFloat) {
        let time = Tokens.Motion.remainingDuration(Tokens.Motion.state, shownOpacity: Float(from), entering: to > from)
        guard let layer = view.layer, time > 0 else { return }
        let fade = Tokens.Motion.easeAnimation(keyPath: "opacity", duration: time)
        fade.fromValue = Float(from)
        fade.toValue = Float(to)
        layer.add(fade, forKey: "opacity")
    }

    #if DEBUG
    /// Each name the top row draws this moment and how strongly (`titlelog`): the space's, one coming in over it,
    /// Settings' or History's while they show.
    var debugTitlesShown: String {
        subviews.compactMap { $0 as? SpaceHeaderView }.compactMap { view -> String? in
            let shown = Self.shownOpacity(view)
            return shown > 0.01 ? view.name + "@" + String(format: "%.2f", shown) : nil
        }.joined(separator: " ")
    }
    #endif

    func showTrafficLightsPicture(_ image: NSImage?) {
        if trafficLightsPicture.image !== image { trafficLightsPicture.image = image }
        if trafficLightsPicture.isHidden != (image == nil) { trafficLightsPicture.isHidden = image == nil }
        placeTrafficLightsPicture()
    }

    /// How far the window's lights sit off the top row's usual place: docked, as far in as on the floating sidebar.
    var lightsShift: CGVector = .zero {
        didSet {
            guard lightsShift != oldValue else { return }
            placeTrafficLightsPicture()
            needsLayout = true
        }
    }

    /// On the top row's line, which can still drop to the bar's while the sidebar slides out.
    private func placeTrafficLightsPicture() {
        guard let image = trafficLightsPicture.image, !trafficLightsPicture.isHidden else { return }
        trafficLightsPicture.frame = NSRect(x: Self.trafficLightsX + lightsShift.dx, y: trafficLightCenterY + lightsShift.dy - image.size.height / 2,
                                            width: image.size.width, height: image.size.height)
    }

    // MARK: Updating

    func update(tab: Tab?) {
        backButton.isEnabled = tab?.canGoBackOrReturn ?? false
        forwardButton.isEnabled = tab?.canGoForward ?? false
        reloadButton.isEnabled = tab.map { !$0.isBlank || $0.isLoading } ?? false
        reloadButton.symbol = (tab?.isLoading ?? false) ? "xmark" : "arrow.clockwise"
        reloadButton.toolTip = Self.reloadTip(loading: tab?.isLoading ?? false)
        address.show(url: tab?.url, notSecure: tab?.isNotSecure ?? false)
    }

    /// "Reload (⌘R)", or "Stop (⌘.)" while the page loads: what the button does now, with its shortcut.
    static func reloadTip(loading: Bool) -> String {
        loading ? Shortcuts.tooltip(String(localized: "Stop", comment: "Tooltip of the sidebar's reload button while the page loads: stops loading."),
                                    for: #selector(BrowserWindowController.stopLoading(_:)))
                : Shortcuts.tooltip(String(localized: "Reload", comment: "Tooltip of the sidebar's reload button."),
                                    for: #selector(BrowserWindowController.reloadPage(_:)))
    }

    /// What each space's dot was last set up from (`reloadSpaces`): its space's look and name, its place, the window's
    /// privacy.
    private var dotsShown: [DotShown] = []
    private struct DotShown: Equatable {
        var space: SpaceInfo
        var index: Int
        var count: Int
        var isPrivate: Bool
    }

    func reloadSpaces(current: UUID) {
        let spaces = Library.shared.spaces
        var shownBefore = dotsShown
        if dots.map(\.spaceID) != spaces.map(\.id) {
            shownBefore = []
            // The same spaces in a new order (a drag, its undo) keep their dots, which glide to their new places.
            var kept = Dictionary(dots.map { ($0.spaceID, $0) }, uniquingKeysWith: { first, _ in first })
            glidesDots = Set(kept.keys) == Set(spaces.map(\.id)) && window != nil
            for dot in dots where !spaces.contains(where: { $0.id == dot.spaceID }) {
                dot.removeFromSuperview()
                kept[dot.spaceID] = nil
            }
            dots = spaces.map { space in
                if let dot = kept[space.id] { return dot }
                let dot = SpaceDotView(spaceID: space.id)
                dot.hoverChanged = { [weak self, weak dot] hovered in
                    if let self, let dot { self.spaceKeyHovered(dot, hovered) }
                }
                dot.onClick = { [weak self, weak dot] _ in
                    guard let self, let dot else { return }
                    self.showSpaceName(over: nil)
                    // Clicking the space you're in edits it; clicking another switches to it.
                    if dot.isSelected { self.onEditSpace?(space.id) } else { self.delegate?.sidebarSwitchSpace(space.id) }
                }
                dot.onDoubleClick = { [weak self] in self?.onEditSpace?(space.id) }
                dot.onRightClick = { [weak self] _ in self?.delegate?.sidebarSpaceMenu(for: space.id) }
                dot.onDragStart = { [weak self, weak dot] event in
                    guard let self, let dot else { return false }
                    return self.dragSpace(dot, event: event)
                }
                dotStrip.addSubview(dot)
                return dot
            }
        }
        var shownNow: [DotShown] = []
        defer { dotsShown = shownNow }
        for (i, dot) in dots.enumerated() {
            guard let space = Library.shared.space(dot.spaceID) else { continue }
            dot.isSelected = space.id == current
            // Set up again only when what it shows changed: a switch changes which one you're in, nothing more.
            var look = space
            look.bookmarks = []
            look.folders = nil
            look.pinnedSplits = nil
            look.routedSites = nil
            let shown = DotShown(space: look, index: i, count: dots.count, isPrivate: isPrivate)
            shownNow.append(shown)
            if shownBefore.indices.contains(i), shownBefore[i] == shown { continue }
            dot.number = i + 1
            dot.color = space.swatch
            dot.icon = space.icon
            // Its name shows over it under the pointer (`showSpaceName`), with the ⌃ key the first nine have, in place
            // of a tooltip, which would come late and twice.
            dot.toolTip = nil
            dot.setAccessibilityLabel(String(localized: "Space \(space.name)", comment: "Accessibility label of a space's button at the bottom of the sidebar. The placeholder is the space's name."))
            // VoiceOver moves a space as a drag does, one place at a time.
            let id = space.id, count = dots.count
            var actions: [NSAccessibilityCustomAction] = []
            if i > 0 {
                actions.append(NSAccessibilityCustomAction(name: String(localized: "Move Left", comment: "VoiceOver action on a space's button at the bottom of the sidebar: moves the space one place to the left.")) { [weak self] in
                    MainActor.assumeIsolated { self?.onMoveSpace?(id, i - 1) }
                    return true
                })
            }
            if i < count - 1 {
                actions.append(NSAccessibilityCustomAction(name: String(localized: "Move Right", comment: "VoiceOver action on a space's button at the bottom of the sidebar: moves the space one place to the right.")) { [weak self] in
                    MainActor.assumeIsolated { self?.onMoveSpace?(id, i + 1) }
                    return true
                })
            }
            dot.setAccessibilityCustomActions(isPrivate ? nil : actions)
        }
        // A single space needs no switcher, and a private window switches nothing.
        dots.forEach { $0.isHidden = isPrivate || dots.count < 2 }
        refreshSpaceNumbers()
        layoutBottomBar()
        glidesDots = false
    }

    // MARK: Reordering spaces

    /// A space dropped in a new place along the row: its id and new index. The window makes the move, undoably.
    var onMoveSpace: ((UUID, Int) -> Void)?
    /// While the order of the dots changes, those already in place glide to their new places.
    private var glidesDots = false
    /// A dot being carried along the row: where it started, its copy, and the gap it would drop into (nil: off the row).
    private struct SpaceDrag {
        let dot: SpaceDotView
        let from: Int
        let copy: CarriedCopy
        var slot: Int?
        /// Where the pointer is, on screen.
        var point: NSPoint
        /// Scrolls the row while the pointer rests near either end of a row too long to show at once.
        var edgeTimer: Timer?
    }
    private var spaceDrag: SpaceDrag?
    /// Where a carried dot would go, between two others: the favorites' bar, at the dots' size.
    private let spaceDropBar: ColorView = {
        let bar = ColorView(color: Tokens.Color.accent)
        bar.wantsLayer = true
        bar.layer?.cornerRadius = 1
        bar.isHidden = true
        return bar
    }()

    /// Picks a dot up, as a favorite is: it stays in its place, faint, a see-through copy follows the pointer, and a
    /// bar between two dots shows where it would go. Let go on the row, it moves there; off it, or with Esc, it goes back.
    private func dragSpace(_ dot: SpaceDotView, event: NSEvent) -> Bool {
        guard let window, beginSpaceDrag(dot, at: window.convertPoint(toScreen: event.locationInWindow)) else { return false }
        let released = CarriedCopy.track(in: window) { event in
            self.moveSpaceDrag(to: window.convertPoint(toScreen: event.locationInWindow))
        }
        endSpaceDrag(drop: released != nil)
        return true
    }

    private func beginSpaceDrag(_ dot: SpaceDotView, at screenPoint: NSPoint) -> Bool {
        guard spaceDrag == nil, !isPrivate, dots.count > 1, let from = dots.firstIndex(where: { $0 === dot }) else { return false }
        showSpaceName(over: nil)
        let copy = CarriedCopy(of: dot, picture: CarriedCopy.picture(of: dot), grabbedAt: screenPoint,
                               ground: Tokens.Color.panelBackground, radius: Tokens.Radius.control)
        dot.isHovered = false
        dot.alphaValue = CarriedCopy.faint
        copy.lift()
        var drag = SpaceDrag(dot: dot, from: from, copy: copy, slot: nil, point: screenPoint)
        if dotStrip.scrolls {
            // In the tracking loop's mode too, so it runs while the button is held.
            let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.carrySpaceDragToEdge() }
            }
            RunLoop.main.add(timer, forMode: .common)
            drag.edgeTimer = timer
        }
        spaceDrag = drag
        return true
    }

    /// Whether a pointer at this window point is on the row: anywhere along the bar, a little above and below it
    /// too; past its ends is the first or last place.
    private func isOnSpaceRow(_ point: NSPoint) -> Bool {
        bottomBar.bounds.insetBy(dx: 0, dy: -Tokens.Space.x2).contains(bottomBar.convert(point, from: nil))
    }

    private func carrySpaceDragToEdge() {
        guard let drag = spaceDrag, let window else { return }
        let point = window.convertPoint(fromScreen: drag.point)
        guard isOnSpaceRow(point), dotStrip.carry(at: dotStrip.convert(point, from: nil).x) else { return }
        moveSpaceDrag(to: drag.point)
    }

    private func moveSpaceDrag(to screenPoint: NSPoint) {
        guard var drag = spaceDrag, let window else { return }
        drag.copy.follow(screenPoint)
        drag.point = screenPoint
        let point = window.convertPoint(fromScreen: screenPoint)
        if isOnSpaceRow(point) {
            let x = drag.dot.superview?.convert(point, from: nil).x ?? 0
            drag.slot = SpaceReorder.slot(at: x, middles: dots.map(\.frame.midX))
        } else {
            drag.slot = nil
        }
        spaceDrag = drag
        let from = drag.from
        placeSpaceDropBar(drag.slot.flatMap { SpaceReorder.destination(slot: $0, from: from) == nil ? nil : $0 })
    }

    /// Lets go: dropped on the row (`drop`) the space moves to the gap the bar showed and the copy lands in its new
    /// place; called off, it lands back where it was.
    private func endSpaceDrag(drop: Bool) {
        guard let drag = spaceDrag else { return }
        spaceDrag = nil
        drag.edgeTimer?.invalidate()
        placeSpaceDropBar(nil)
        if drop, let slot = drag.slot, let to = SpaceReorder.destination(slot: slot, from: drag.from) {
            onMoveSpace?(drag.dot.spaceID, to)
        }
        drag.dot.alphaValue = 1
        drag.copy.land(on: drag.dot)
    }

    /// The bar in the gap before dot `slot` (after the last for the end); nil hides it.
    private func placeSpaceDropBar(_ slot: Int?) {
        guard let slot, let first = dots.first, let last = dots.last else { spaceDropBar.isHidden = true; return }
        let size = first.frame.height
        let x = slot < dots.count ? dots[slot].frame.minX : last.frame.maxX
        let width: CGFloat = 2, height = max(Tokens.Space.x2, size - 12)
        if spaceDropBar.superview == nil { dotStrip.addSubview(spaceDropBar) }
        let room = spaceDropBar.superview?.bounds.width ?? x
        Tokens.Motion.withoutAnimation {
            spaceDropBar.frame = NSRect(x: min(max(x - width / 2, 0), room - width), y: first.frame.midY - height / 2, width: width, height: height)
        }
        spaceDropBar.isHidden = false
    }

    #if DEBUG
    /// spacedrag begin <i> | move <x> [y] (window points, top-left; y defaults to the bar's middle) | drop | cancel:
    /// the drag a pointer would make, through the same steps.
    func debugSpaceDrag(_ arg: String) {
        guard let window else { return }
        let f = arg.split(separator: " ").map(String.init)
        let barMiddle = bottomBar.convert(NSPoint(x: 0, y: bottomBar.bounds.midY), to: nil).y
        switch f.first {
        case "begin":
            guard let i = f.dropFirst().first.flatMap({ Int($0) }), dots.indices.contains(i) else { return }
            let dot = dots[i]
            _ = beginSpaceDrag(dot, at: window.convertPoint(toScreen: dot.convert(NSPoint(x: dot.bounds.midX, y: dot.bounds.midY), to: nil)))
        case "move":
            guard f.count >= 2, let x = Double(f[1]) else { return }
            let y = f.count >= 3 ? Double(f[2]).map { window.frame.height - $0 } ?? barMiddle : barMiddle
            moveSpaceDrag(to: window.convertPoint(toScreen: NSPoint(x: x, y: y)))
        case "drop": endSpaceDrag(drop: true)
        case "cancel": endSpaceDrag(drop: false)
        default: break
        }
    }
    #endif

    func dot(for spaceID: UUID) -> NSView? { dots.first { $0.spaceID == spaceID } }

    #if DEBUG
    func debugDots() -> [(String, NSRect)] {
        guard let window else { return [] }
        return dots.filter { !$0.isHidden }.map { ("dot:" + (Library.shared.space($0.spaceID)?.name ?? ""), $0.convert($0.bounds, to: nil).flippedIn(window)) }
    }
    #endif

    /// The row of space dots.
    var dotsAnchor: NSView { bottomBar }
    /// The first space's dot, or the row when there's only one.
    var firstDotAnchor: NSView { dots.count > 1 ? dots[0] : bottomBar }
    /// The newest space's dot, or the row when there's only one.
    var lastDotAnchor: NSView { dots.count > 1 ? dots[dots.count - 1] : bottomBar }
    /// The + that makes a space.
    var newSpaceAnchor: NSView { newSpaceButton }
    var onEditSpace: ((UUID) -> Void)?

    /// Bottom stack: the update card right above the dots, then the Now Playing deck above it, newest nearest the dots:
    /// closed, every card in the front one's place and the edges of those behind above it; open, each in its own place
    /// going up.
    private func bottomFrames() -> (nowPlaying: [NSRect], edges: [NSRect], update: NSRect, listBottom: CGFloat) {
        let pad = Tokens.Sidebar.edge, gap = Tokens.Space.x1
        var bottom = bottomBar.frame.minY
        let updateHeight = UpdateCard.height(for: updateCard.state)
        let update = NSRect(x: pad, y: bottom - (updateCard.isHidden ? 0 : updateHeight), width: bounds.width - pad * 2, height: updateHeight)
        if !updateCard.isHidden { bottom = update.minY - gap }
        let playingHeight = Tokens.Sidebar.nowPlayingHeight
        guard !nowPlayingCards.isEmpty else { return ([], [], update, bottom) }
        let front = NSRect(x: pad, y: bottom - playingHeight, width: bounds.width - pad * 2, height: playingHeight)
        if nowPlayingExpanded {
            let playing = nowPlayingCards.indices.map { front.offsetBy(dx: 0, dy: -CGFloat($0) * (playingHeight + gap)) }
            return (playing, [], update, (playing.last?.minY ?? front.minY) - gap)
        }
        let behind = min(nowPlayingCards.dropFirst().filter { !$0.isLeaving }.count, nowPlayingEdges.count)
        let edges = (0..<behind).map { NowPlayingEdge.frame(depth: $0 + 1, over: front) }
        return (nowPlayingCards.map { _ in front }, edges, update, (edges.last?.minY ?? front.minY) - gap)
    }

    // MARK: The Now Playing deck

    /// Under the pointer, the deck opens; a moment after the pointer has left it (across the gaps between its cards
    /// too), it closes, unless a menu from one of them is open.
    private func nowPlayingHoverChanged() {
        let hovered = nowPlayingCards.contains { $0.isHovered && !$0.isHidden } || nowPlayingEdges.contains { $0.isHovered && !$0.isHidden }
        if hovered {
            nowPlayingCollapse?.cancel()
            nowPlayingCollapse = nil
            setNowPlayingExpanded(true)
            return
        }
        guard nowPlayingExpanded, nowPlayingCollapse == nil else { return }
        scheduleNowPlayingCollapse()
    }

    private func scheduleNowPlayingCollapse() {
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.nowPlayingCollapse = nil
            // A card's menu open: it stays open under it, and closes once the menu has and the pointer is elsewhere.
            if MenuPanel.current?.window === self.window, MenuPanel.current != nil { self.scheduleNowPlayingCollapse(); return }
            guard !self.nowPlayingCards.contains(where: { $0.isHovered }) else { return }
            self.setNowPlayingExpanded(false)
        }
        nowPlayingCollapse = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    /// Opens the deck, each card gliding up from behind the front one to its place and the tabs' list giving way, or
    /// closes it the same way back. Only with more than one card.
    func setNowPlayingExpanded(_ open: Bool) {
        guard open != nowPlayingExpanded, !open || nowPlayingCards.filter({ !$0.isLeaving }).count > 1 else { return }
        nowPlayingExpanded = open
        nowPlayingSettling = true
        let behind = Array(nowPlayingCards.dropFirst())
        if open {
            for card in behind where card.isHidden {
                card.alphaValue = 0
                card.isHidden = false
            }
        }
        let frames = bottomFrames()
        var list = scrollView.frame
        list.size.height = max(0, frames.listBottom - list.minY)
        // Closing, the edges wait in their places, unseen, and only show once the cards have gone in behind the front
        // one: moved inside the slide, they flew in from wherever they last were, a stray card falling in.
        if !open {
            Tokens.Motion.withoutAnimation {
                for (index, edge) in nowPlayingEdges.enumerated() {
                    let frame = index < frames.edges.count ? frames.edges[index] : .zero
                    edge.alphaValue = 0
                    edge.frame = frame
                    edge.isHidden = frame.isEmpty
                    edge.layoutSubtreeIfNeeded()
                }
            }
        }
        // Closing, the cards going in are gone in the first half of the way, before they reach the front one: its fill is
        // see-through, and their names showed through it.
        if !open {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = Tokens.Motion.isFromKey ? 0 : Tokens.Motion.snappy.duration * Tokens.Motion.debugSlowdown / 2
                context.timingFunction = Tokens.Motion.easeOut
                for card in behind where !card.isLeaving { card.animator().alphaValue = 0 }
            }
        }
        Tokens.Motion.animate(Tokens.Motion.snappy, moves: true, {
            for (card, frame) in zip(self.nowPlayingCards, frames.nowPlaying) { card.animator().frame = frame }
            if open { for card in behind where !card.isLeaving { card.animator().alphaValue = 1 } }
            // Opening, the edges go where they are as the cards come out from behind.
            if open { for edge in self.nowPlayingEdges { edge.animator().alphaValue = 0 } }
            self.scrollView.animator().frame = list
        }, completion: { [weak self] in
            guard let self, self.nowPlayingExpanded == open else { return }
            self.nowPlayingSettling = false
            if !open {
                let shown = self.nowPlayingEdges.filter { !$0.isHidden }
                Tokens.Motion.animate(Tokens.Motion.change) { shown.forEach { $0.animator().alphaValue = 1 } }
            }
            self.needsLayout = true
        })
        needsLayout = true
    }

    /// Where each card and edge is now, which cards show, and the order they lie in: the front card over the rest.
    private func placeNowPlaying(_ frames: (nowPlaying: [NSRect], edges: [NSRect], update: NSRect, listBottom: CGFloat)) {
        for (index, (card, frame)) in zip(nowPlayingCards, frames.nowPlaying).enumerated() {
            card.frame = frame
            // Closed, only the front card shows; the rest wait behind it.
            let shows = index == 0 || nowPlayingExpanded || nowPlayingSettling
            if card.isHidden == shows { card.isHidden = !shows }
            if index > 0, !shows { card.alphaValue = 0 }
            if index > 0, nowPlayingExpanded, !nowPlayingSettling, !card.isLeaving { card.alphaValue = 1 }
            // Come to the front from behind (the one before it went): it fades in where that one was.
            if index == 0, !card.isLeaving, card.alphaValue < 1 {
                Tokens.Motion.animate(Tokens.Motion.change) { card.animator().alphaValue = 1 }
            }
        }
        for (index, edge) in nowPlayingEdges.enumerated() {
            let frame = index < frames.edges.count ? frames.edges[index] : .zero
            edge.frame = frame
            if !nowPlayingSettling {
                edge.isHidden = frame.isEmpty
                edge.alphaValue = frame.isEmpty ? 0 : 1
            }
        }
        // The front card on top of the others, so it's the one drawn and clicked where they lie together.
        let order = nowPlayingCards.compactMap { subviews.firstIndex(of: $0) }
        if order != order.sorted(by: >) {
            for card in nowPlayingCards.reversed() { addSubview(card, positioned: .below, relativeTo: updateCard) }
        }
    }

    /// Shows the update card or hides it (nil); `hiding`: closed by you, so it animates out like a Now Playing card.
    /// Already shown, it resizes in place for the new state.
    func setUpdateCard(_ state: UpdateCardState?, hiding: Bool = false) {
        let oldHeight = UpdateCard.height(for: updateCard.state)
        if let state { updateCard.show(state) }
        let show = state != nil
        if show, !updateCard.isHidden, !updateCardFadingOut, UpdateCard.height(for: state) != oldHeight {
            needsLayout = true
            let target = bottomFrames().update
            Tokens.Motion.animate(Tokens.Motion.snappy, moves: true) { self.updateCard.animator().frame = target }
        }
        guard show == (updateCard.isHidden || updateCardFadingOut) else { return }
        updateCardFadingOut = false
        if show {
            Tokens.Motion.settle(updateCard)
            updateCard.isHidden = false
            needsLayout = true
            layoutSubtreeIfNeeded()
            // Scale up slightly while fading in (fade only with Reduce Motion).
            Tokens.Motion.present(updateCard, from: .point(CGPoint(x: 0.5, y: 0.5)), entering: true)
            return
        }
        updateCardFadingOut = true
        let done: @MainActor () -> Void = {
            guard self.updateCardFadingOut else { return }
            self.updateCardFadingOut = false
            self.updateCard.isHidden = true
            self.updateCard.isHovered = false
            Tokens.Motion.settle(self.updateCard)
            self.updateCard.alphaValue = 1
            self.needsLayout = true
        }
        if hiding {
            if Tokens.Motion.isFromKey { done(); return }
            Tokens.Motion.present(updateCard, from: .point(CGPoint(x: 0.5, y: 0.5)), entering: false) { MainActor.assumeIsolated { done() } }
            return
        }
        Tokens.Motion.animate(Tokens.Motion.leaving, { self.updateCard.animator().alphaValue = 0 }, completion: done)
    }

    private var updateCardFadingOut = false

    /// Shows a Now Playing card per tab, with paused state, above the dots; removes cards for gone tabs. `hiding`: you hid
    /// it, so it shrinks slightly while fading (fade only with Reduce Motion, instant from a key).
    func setNowPlaying(_ playing: [(tab: Tab, paused: Bool)], hiding: UUID? = nil) {
        var live: [NowPlayingView] = []
        for (tab, paused) in playing {
            let existing = nowPlayingCards.first { $0.tab === tab }
            let card = existing ?? makeNowPlayingCard()
            card.isPaused = paused
            card.show(tab)
            live.append(card)
            guard existing == nil || card.isLeaving else { continue }
            // New, or playing again mid-fade: clear leftover hide state and fade in.
            card.isLeaving = false
            Tokens.Motion.settle(card)
            card.alphaValue = 0
            Tokens.Motion.animate(Tokens.Motion.change) { card.animator().alphaValue = 1 }
        }
        // Fade out in place first, then reclaim the room, so nothing vanishes abruptly.
        var cards = live
        for (index, card) in nowPlayingCards.enumerated() where !live.contains(where: { $0 === card }) {
            cards.insert(card, at: min(index, cards.count))
            if !card.isLeaving { dismissNowPlaying(card, hiding: hiding != nil && card.tab?.id == hiding) }
        }
        // A card coming to the front: the one it covers stays drawn until it has faded in.
        if let front = cards.first, front !== nowPlayingCards.first, nowPlayingCards.count > 0, !nowPlayingExpanded {
            nowPlayingSettling = true
            DispatchQueue.main.asyncAfter(deadline: .now() + Tokens.Motion.change.duration) { [weak self] in
                guard let self, !self.nowPlayingExpanded else { return }
                self.nowPlayingSettling = false
                self.needsLayout = true
            }
        }
        nowPlayingCards = cards
        // One left playing: the deck has nothing to open.
        if nowPlayingExpanded, cards.filter({ !$0.isLeaving }).count < 2 { nowPlayingExpanded = false }
        needsLayout = true
    }

    private func makeNowPlayingCard() -> NowPlayingView {
        let card = NowPlayingView()
        card.hoverChanged = { [weak self] _ in self?.nowPlayingHoverChanged() }
        card.onClick = { [weak self, weak card] _ in
            if let tab = card?.tab { self?.onNowPlayingShow?(tab) }
        }
        card.playButton.onClick = { [weak self, weak card] _ in
            if let tab = card?.tab { self?.onNowPlayingToggle?(tab) }
        }
        card.muteButton.onClick = { [weak card] _ in
            if let tab = card?.tab { tab.setMuted(!tab.isMuted) }
        }
        card.onHide = { [weak self, weak card] in
            if let tab = card?.tab { self?.onNowPlayingHide?(tab) }
        }
        card.onRightClick = { [weak self, weak card] _ in
            guard let tab = card?.tab else { return nil }
            return self?.onNowPlayingMenu?(tab)
        }
        addSubview(card, positioned: .below, relativeTo: updateCard)
        return card
    }

    /// Fades a card out, removes it, and gives its room back.
    private func dismissNowPlaying(_ card: NowPlayingView, hiding: Bool) {
        card.isLeaving = true
        card.leaves += 1
        let leave = card.leaves
        let done: @MainActor () -> Void = { [weak self, weak card] in
            // Playing again mid-fade: keep it.
            guard let self, let card, card.isLeaving, card.leaves == leave else { return }
            card.removeFromSuperview()
            self.nowPlayingCards.removeAll { $0 === card }
            self.needsLayout = true
        }
        if hiding {
            if Tokens.Motion.isFromKey { done(); return }
            Tokens.Motion.present(card, from: .point(CGPoint(x: 0.5, y: 0.5)), entering: false) { MainActor.assumeIsolated { done() } }
            return
        }
        Tokens.Motion.animate(Tokens.Motion.leaving, { card.animator().alphaValue = 0 }, completion: done)
    }

    func previewDotColor(_ color: NSColor, for spaceID: UUID) {
        dots.first { $0.spaceID == spaceID }?.color = color
    }

    /// The accent drawn over the icon's own circle as downloads run, exactly on it, so nothing changes size as one
    /// starts or ends; a check in the same circle for a moment when they're done.
    private let downloadsRing = CAShapeLayer()
    private var wasDownloading = false
    private var themeToken: SignalToken?

    /// `landed`: a download has just finished (not paused, cancelled or failed), which the button says.
    func updateDownloads(active: Int, hasAny: Bool, progress: Double = 1, landed: Bool = false) {
        // Always there, in the same place at the end of the space's name; with nothing downloaded, its panel says so.
        downloadsButton.isHidden = false
        let downloading = active > 0
        if downloadsRing.superlayer == nil, let host = downloadsButton.layer {
            downloadsRing.fillColor = nil
            // A hair heavier than the glyph's line, so the accent covers it cleanly.
            downloadsRing.lineWidth = DownloadGlyph.line * DownloadGlyph.circle(glyph: DownloadGlyph.downloadsGlyph) / DownloadGlyph.circle + 0.3
            downloadsRing.lineCap = .round
            downloadsRing.strokeEnd = 0
            downloadsRing.opacity = 0
            host.addSublayer(downloadsRing)
        }
        let b = downloadsButton.bounds
        // The glyph's own circle: the button centers the glyph, so the ring is centered the same way, at its size.
        let d = DownloadGlyph.circle(glyph: DownloadGlyph.downloadsGlyph)
        let rect = CGRect(x: (b.width - d) / 2, y: (b.height - d) / 2, width: d, height: d)
        // Shape, place and color are set as they are: animating them on every progress tick restarted a fade a few
        // times a second, which is what made the ring jump.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if downloadsRing.frame != b {
            // Starts at the top and runs clockwise, like the system's own progress rings. The button's layer counts y
            // downward, so the top is -90° and growing angles turn clockwise on screen.
            let ring = CGMutablePath()
            ring.addArc(center: CGPoint(x: rect.midX, y: rect.midY), radius: d / 2, startAngle: -.pi / 2, endAngle: 1.5 * .pi, clockwise: false)
            downloadsRing.path = ring
            downloadsRing.frame = b
        }
        tintDownloadsRing()
        CATransaction.commit()
        // The fill only moves forward while a download runs, easing from wherever it is on screen to the new amount.
        let target = downloading ? CGFloat(max(0.04, min(progress, 1))) : (wasDownloading ? 1 : 0)
        let shown = downloadsRing.presentation()?.strokeEnd ?? downloadsRing.strokeEnd
        let to = downloading && wasDownloading ? max(target, downloadsRing.strokeEnd) : target
        if to != downloadsRing.strokeEnd {
            let ease = CABasicAnimation(keyPath: "strokeEnd")
            ease.fromValue = shown
            ease.toValue = to
            ease.duration = downloading ? 0.35 : 0.2
            ease.timingFunction = CAMediaTimingFunction(name: downloading ? .linear : .easeOut)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            downloadsRing.strokeEnd = to
            CATransaction.commit()
            downloadsRing.add(ease, forKey: "progress")
        }
        // Comes and goes with a short fade, never in a single frame.
        let opacity: Float = downloading ? 1 : 0
        if downloadsRing.opacity != opacity {
            for layer in [downloadsRing] {
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = layer.presentation()?.opacity ?? layer.opacity
                fade.toValue = opacity
                fade.duration = Tokens.Motion.selection
                fade.timingFunction = Tokens.Motion.easeOut
                Tokens.Motion.withoutAnimation { layer.opacity = opacity }
                layer.add(fade, forKey: "fade")
            }
        }
        // Done: the button says so itself, the arrow dropping in and a check drawing in its place (`DownloadDone`).
        if landed, window != nil {
            DownloadDone.play(on: downloadsButton, glyph: DownloadGlyph.downloadsGlyph)
        }
        wasDownloading = downloading
    }

    /// The ring is in this window's space accent, resolved for light or dark; set again when either changes.
    private func tintDownloadsRing() {
        downloadsRing.strokeColor = cgColor(Brand.Theme.for(self).accent)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        tintDownloadsRing()
    }

    var downloadsAnchor: NSView { downloadsButton }

    /// Highlights the space dot under a window point during a drag, returning its space.
    func spaceDot(at windowPoint: NSPoint) -> UUID? {
        var found: UUID?
        for dot in dots where !dot.isHidden {
            let inside = dot.bounds.contains(dot.convert(windowPoint, from: nil))
            dot.isDropTarget = inside
            if inside { found = dot.spaceID }
        }
        return found
    }

    func clearDropTargets() { dots.forEach { $0.isDropTarget = false } }

    // MARK: Space transition

    /// Slides the old list out and the new one in, in the direction of travel. Both are real lists, not pictures of
    /// them: the new space comes in on the pane beside the list (already there mid-swipe, so it carries on from the
    /// fingers), and the list keeps showing the space you left until it's out of sight. Then the list takes the new
    /// space and the pane goes, a swap that doesn't show, made once nothing is moving. `snapshot`, a picture of the old
    /// list, is only for a switch in the middle of a drag, when the list itself has to change at once.
    /// The curve the last switch's lists slid on, for the page to change in step (`PageCardView.SpaceSwitch`). Nil when
    /// nothing slid.
    private(set) var lastSlide: Tokens.Motion.Curve?

    func transitionList(direction: CGFloat, from old: UUID?, snapshot: NSImage? = nil) {
        #if DEBUG
        var marks: [(String, CFTimeInterval)] = [("start", CACurrentMediaTime())]
        func mark(_ name: String) { marks.append((name, CACurrentMediaTime())) }
        defer {
            debugLog("transitionlist " + zip(marks.dropFirst(), marks).map { "\($0.0.0)=\(String(format: "%.1f", ($0.0.1 - $0.1.1) * 1000))" }.joined(separator: " "))
        }
        #else
        func mark(_ name: String) {}
        #endif
        let width = bounds.width
        lastSlide = nil
        let home = Tokens.Sidebar.edge
        // Where the list on screen is now: as the fingers left it, or partway through the last switch.
        var from = scrollView.frame.minX - home + Self.shownSlide(scrollView) + heldShift
        if let pending = handOff {
            // A switch on top of a switch: the space coming in is the one on screen, and it leaves from where it is.
            from = pending.pane.scroll.frame.minX - home + Self.shownSlide(pending.pane.scroll)
            // Its name too, from as strongly as the top row draws it now (`passTitle`).
            let header = list.headerView as? SpaceHeaderView
            let names = Self.titlesShown(list: (header?.spaceID, Self.shownOpacity(header)), incoming: (incomingTitle.spaceID, Self.shownOpacity(incomingTitle)),
                                         leaving: old, coming: currentSpaceID)
            endHandOff(showing: old)
            passTitle(from: names)
        }
        mark("endprev")
        swipeGhost?.removeFromSuperview()
        let landing = landingVelocity
        landingVelocity = nil
        // Set off already (`setOffLanding`), it goes on as it is.
        let underWay = self.landing
        self.landing = nil
        if let underWay { from = underWay.from }
        if swipeState == .tracking { swipeState = .finished; endFollowing() }
        swipeEndWork?.cancel()
        swipeOffset = 0
        clearSwipeDots()
        releaseLists()
        scrollView.layer?.removeAnimation(forKey: "slide")
        favorites.layer?.removeAnimation(forKey: "slide")
        favorites.layer?.removeAnimation(forKey: "fade")
        Tokens.Motion.withoutAnimation {
            scrollView.frame.origin.x = home
            favorites.frame.origin.x = home
        }
        let side: CGFloat = direction < 0 ? -1 : 1
        let incoming = pane(side)
        hidePane(pane(-side))
        mark("hide")

        // In the middle of a drag the list itself takes the new space at once, so the drag carries on in it.
        if list.isDragging {
            hidePane(incoming)
            list.refreshDuringDrag()
            if let snapshot, direction != 0 { slideGhost(snapshot, direction: direction, from: from) }
            return
        }
        guard direction != 0, let old, let target = currentSpaceID, width > 0 else {
            hidePane(incoming)
            list.reload(animated: false)
            restoreListScroll()
            updateBottomFade()
            scheduleNeighbors()
            return
        }

        // The new space beside the list, where the fingers had it, or a width away.
        // A pane made for the space while things were still (`prepareLists`) comes in as it is, when its pages are
        // the same ones: each row has kept up with its own page meanwhile, and the rest (which one you're on, its
        // favorites) is brought up to date once it's home (`endHandOff`), not before the slide sets off.
        let prepared = incoming.space == target && incoming.list.showsCurrentItems
        if !prepared { load(incoming, space: target) }
        mark(prepared ? "prepared" : "load")
        incoming.scroll.isHidden = false
        incoming.scroll.layer?.removeAnimation(forKey: "slide")
        incoming.scroll.layer?.removeAnimation(forKey: "fade")
        Tokens.Motion.withoutAnimation { incoming.scroll.frame = scrollView.frame }
        // The list holds on to the space you left while it goes, and so do the favorites; the new space's come in over
        // its list.
        list.spaceOverride = old
        let work = DispatchWorkItem { [weak self] in self?.endHandOff(showing: nil) }
        handOff = (incoming, work)
        // A scroll started while they slide goes to the list coming in, the one staying.
        hitRoles()
        favoritesHeld = true
        heldFavorites = nil
        Tokens.Motion.withoutAnimation {
            if let leaving = delegate?.sidebarFavorites(of: old) {
                favorites.reload(favorites: leaving.favorites, selectedID: leaving.selectedID, tabs: leaving.tabs, animated: false)
            }
            mark("favorites")
            needsLayout = true
            layoutSubtreeIfNeeded()
            mark("layout")
            placePanes()
        }
        placePlus()
        mark("place")

        // Each list going or coming, and its favorites, drawn once as a picture of itself until it's home: sliding
        // and fading, their rows, text and bottom-fade masks were otherwise drawn again by the window server on every
        // frame of the switch (on the 5K, with the sidebar out over the page, a third of the frames ran past their
        // refresh).
        rasterizeForSlide([incoming.scroll, incoming.favoritesHolder, scrollView, favorites])
        if Tokens.Motion.reduceMotion {
            // Nothing slides: the two lists cross-fade where they stand, the old going as the new comes, so their
            // rows never show on top of each other.
            Self.fadeIn(incoming.scroll, duration: Tokens.Motion.crossfade)
            Self.fadeIn(incoming.favoritesHolder, duration: Tokens.Motion.crossfade)
            Self.fadeOut(scrollView, duration: Tokens.Motion.exit)
            Self.fadeOut(favorites, duration: Tokens.Motion.exit)
            DispatchQueue.main.asyncAfter(deadline: .now() + Tokens.Motion.crossfade + 0.02, execute: work)
            return
        }
        // After a swipe: at the fingers' speed, but never faster than the sidebar goes in a switch of its own
        // (`Tokens.Motion.landingTopSpeed`); the page and the bar follow the same curve (`lastSlide`).
        let thrown = landing.map { Tokens.Motion.landing(fromOffsetX: side * width + from, velocity: $0, width: width) }
        let curve = thrown?.curve ?? Tokens.Motion.spaceSwitch
        let velocity = thrown?.velocity ?? 0
        lastSlide = curve
        // The new list arrives from beside the old, at the fingers' speed after a swipe.
        let duration = Tokens.Motion.slide(incoming.scroll, fromOffsetX: side * width + from, curve: curve, fromKeyboard: true, velocity: velocity, began: underWay?.began)
        Tokens.Motion.slide(incoming.favoritesHolder, fromOffsetX: side * width + from, curve: curve, fromKeyboard: true, velocity: velocity, began: underWay?.began)
        // The old one leaves the other way, a width over, side by side with it, its favorites with it.
        Self.slideOut(scrollView, from: from, to: -side * width, like: incoming.scroll)
        Self.slideOut(favorites, from: from, to: -side * width, like: incoming.scroll)
        // A swipe keeps both lists solid, as the fingers had them; otherwise the one leaving fades, so the two never
        // compete.
        if landing == nil {
            Self.fadeOut(scrollView, duration: Tokens.Motion.drawerOut)
            Self.fadeOut(favorites, duration: Tokens.Motion.drawerOut)
        }
        // One that landed before the switch has only the end of its slide left.
        let left = underWay.map { max(0, $0.began + duration - CACurrentMediaTime()) } ?? duration
        DispatchQueue.main.asyncAfter(deadline: .now() + max(left, landing == nil ? Tokens.Motion.drawerOut : 0) + 0.02, execute: work)
    }

    /// A switch in progress: the pane bringing the new space in, and the swap to make once it's home.
    private var handOff: (pane: SpacePane, work: DispatchWorkItem)?

    /// A switch's lists are still sliding: the list is the one going, the new space's comes in over it.
    var isHandingOff: Bool { handOff != nil }

    /// Whether the lists a switch moves are drawn as pictures of themselves while they move (`rasterizeForSlide`).
    static var rasterizesSlides = true
    /// The views drawn so for the switch under way.
    private var rasterized: [NSView] = []

    /// `views` are each drawn once, as one picture at the screen's resolution, and moved and faded as that until
    /// `endRasterizing`: nothing in them changes while they slide, and a row that does is simply drawn again.
    private func rasterizeForSlide(_ views: [NSView]) {
        guard Self.rasterizesSlides else { return }
        for view in views where !rasterized.contains(where: { $0 === view }) {
            // Not one with something animating inside (a row's loading ribbon): its picture would be drawn again on
            // every frame, dearer than drawing it as it is.
            guard let layer = view.layer, !Self.animates(inside: layer) else { continue }
            // At the pixels the view is drawn at: the screen's, times the interface size (`InterfaceScale`).
            layer.rasterizationScale = view.pixelScale
            layer.shouldRasterize = true
            rasterized.append(view)
            bakeFade(of: view)
        }
    }

    /// A list's bottom fade, while it moves as a picture: on its clip view, inside the picture, rather than on the
    /// list's own layer, where the window server laid it over the whole list again on every frame of a slide or a
    /// swipe (half of what each frame cost it). Where it shows doesn't change: the list doesn't scroll while it moves.
    private func bakeFade(of view: NSView) {
        guard let scroll = view as? NSScrollView, let outer = scroll.layer, let fade = outer.mask,
              let inner = scroll.contentView.layer else { return }
        Tokens.Motion.withoutAnimation {
            outer.mask = nil
            // The same place on screen, in the clip view's terms (its bounds move with the scroll).
            fade.frame = inner.convert(outer.bounds, from: outer)
            inner.mask = fade
        }
        bakedFades.append(scroll)
    }

    /// The lists whose fades are on their clip views for now (`bakeFade`).
    private var bakedFades: [NSScrollView] = []

    /// Each fade back on its list's own layer, where it stays put as the list scrolls.
    private func unbakeFades() {
        Tokens.Motion.withoutAnimation {
            for scroll in bakedFades {
                guard let inner = scroll.contentView.layer, let fade = inner.mask, let outer = scroll.layer else { continue }
                inner.mask = nil
                fade.frame = outer.bounds
                outer.mask = fade
            }
        }
        bakedFades = []
    }

    /// Whether any layer under `layer` (not `layer` itself, which a slide moves) has an animation that goes on for a
    /// while (a loading ribbon's loop, anything repeating or longer than a slide): a short one (a hover's fade, the
    /// scroller fading) only has the picture drawn again for its few frames.
    private static func animates(inside layer: CALayer) -> Bool {
        var stack = layer.sublayers ?? []
        while let next = stack.popLast() {
            for key in next.animationKeys() ?? [] {
                guard let animation = next.animation(forKey: key) else { continue }
                if animation.repeatCount > 1 || animation.repeatDuration > 0 || animation.duration > 1 {
                    #if DEBUG
                    debugLog("rasterize skipped: \(type(of: next)) \(key) repeat=\(animation.repeatCount) duration=\(animation.duration)")
                    #endif
                    return true
                }
            }
            stack += next.sublayers ?? []
        }
        return false
    }

    private func endRasterizing() {
        for view in rasterized { view.layer?.shouldRasterize = false }
        rasterized = []
        unbakeFades()
    }

    /// The docked sidebar fading as the page slides over it or off it (`BrowserRootView.setSidebarVisible`): the list
    /// on screen and its favorites drawn as pictures of themselves until `endFadeRasterizing`. Faded as they were,
    /// with their bottom-fade masks, they had the window server draw every row again on every frame of the slide
    /// (on the 5K, most of the slide's frames ran past their refresh).
    func rasterizeWhileFading() { rasterizeForSlide([scrollView, favorites]) }

    /// The fade is over. A switch under way keeps its own pictures until it lands (`endHandOff`).
    func endFadeRasterizing() {
        guard handOff == nil else { return }
        endRasterizing()
    }

    /// The swap: the list takes the space the pane brought in (or `showing`, when another switch is already on its
    /// way and the list has to stand in for the space on screen), in the same place and scrolled the same, and the pane
    /// goes.
    private func endHandOff(showing space: UUID?) {
        guard let pending = handOff else { return }
        perfMark("endHandOff")
        handOff = nil
        pending.work.cancel()
        endRasterizing()
        defer { hitRoles() }
        let shown = pending.pane.scroll.contentView.bounds.origin.y
        scrollView.layer?.removeAnimation(forKey: "slide")
        scrollView.layer?.removeAnimation(forKey: "fade")
        favorites.layer?.removeAnimation(forKey: "slide")
        favorites.layer?.removeAnimation(forKey: "fade")
        // The favorites take the space now on screen: the one come in, or the one the list stands in for.
        favoritesHeld = false
        let held = heldFavorites
        heldFavorites = nil
        if let showing = space == nil ? held ?? currentSpaceID.flatMap({ delegate?.sidebarFavorites(of: $0) }) : delegate?.sidebarFavorites(of: space!) {
            Tokens.Motion.withoutAnimation {
                favorites.reload(favorites: showing.favorites, selectedID: showing.selectedID, tabs: showing.tabs, animated: false)
            }
        }
        needsLayout = true
        Tokens.Motion.withoutAnimation {
            scrollView.frame.origin.x = Tokens.Sidebar.edge
            favorites.frame.origin.x = Tokens.Sidebar.edge
            if pending.pane.space == (space ?? currentSpaceID), canTrade { trade(with: pending.pane) }
            list.spaceOverride = space == currentSpaceID ? nil : space
            list.reload(animated: false)
            list.layoutSubtreeIfNeeded()
            let maxY = max(0, list.frame.height - scrollView.contentView.bounds.height)
            scrollView.contentView.scroll(to: NSPoint(x: 0, y: min(shown, maxY)))
            scrollView.reflectScrolledClipView(scrollView.contentView)
            updateBottomFade()
            hidePane(pending.pane)
        }
        if space == nil { scheduleNeighbors() }
    }

    /// Which lists take clicks and scrolls: the list, unless a switch is bringing a pane in over it, then that pane.
    /// The other panes stand where the list is, drawn beside it, and never do (`SidebarScrollView.letsHitsThrough`).
    private func hitRoles() {
        scrollView.letsHitsThrough = handOff != nil
        for pane in [panes.left, panes.right] { pane.scroll.letsHitsThrough = handOff?.pane !== pane }
        for kept in keptLists.values { kept.scroll.letsHitsThrough = true }
    }

    /// Whether the list can go into a pane now: not while a row's being dragged or renamed in it, nor while Settings
    /// cover it.
    private var canTrade: Bool {
        guard !list.isDragging, !settingsSettled, settingsColumn == nil else { return false }
        return !((window?.firstResponder as? NSView)?.isDescendant(of: list) ?? false)
    }

    /// Every list's scroll view alike, so any can be the list's (`trade`).
    fileprivate static func setUpScroll(_ scroll: NSScrollView) {
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = false
        scroll.hasVerticalScroller = false
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        scroll.verticalScrollElasticity = .allowed
        scroll.horizontalScrollElasticity = .none
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentView.postsBoundsChangedNotifications = true
    }

    /// The pane, already showing the space the list is to show, becomes the list's, and the list's goes in the pane
    /// on the other side: going on a space, the one left is the space back. Scroll views and all trade places, none
    /// moves (moving a list out of its scroll view takes each row out of the window and back, tens of milliseconds),
    /// so a switch builds no list of its own (tens of milliseconds each with many pinned tabs, two or three of them a
    /// switch), only the space beyond, later (`prepareNeighbors`). The list is brought up to date after, its rows all
    /// there already.
    private func trade(with pane: SpacePane) {
        let coming = (list: pane.list, scroll: pane.scroll), going = (list: list, scroll: scrollView)
        let center = NotificationCenter.default
        center.removeObserver(self, name: NSView.boundsDidChangeNotification, object: going.scroll.contentView)
        center.removeObserver(self, name: NSView.frameDidChangeNotification, object: going.list)
        going.list.postsFrameChangedNotifications = false
        coming.scroll.layer?.removeAnimation(forKey: "slide")
        coming.scroll.layer?.removeAnimation(forKey: "fade")
        going.scroll.layer?.mask = pane.fade
        coming.scroll.layer?.mask = bottomFade
        list = coming.list
        scrollView = coming.scroll
        pane.list = going.list
        pane.scroll = going.scroll
        coming.list.zoomedTabID = going.list.zoomedTabID
        going.list.clearMarks()
        going.list.placeHeaderInTopRow = { $0.isHidden = true }
        going.list.pinHeader()
        // Its name faded out for the one coming in the top row (`showTitle`), for whenever it's the list again.
        going.list.headerView?.alphaValue = 1
        coming.list.placeHeaderInTopRow = { [weak self] header in self?.placeNameInTopRow(header) }
        coming.list.headerView?.isHidden = false
        coming.list.postsFrameChangedNotifications = true
        center.addObserver(self, selector: #selector(listScrolled), name: NSView.boundsDidChangeNotification, object: coming.scroll.contentView)
        center.addObserver(self, selector: #selector(listScrolled), name: NSView.frameDidChangeNotification, object: coming.list)
        panes = pane === panes.right ? (left: pane, right: panes.left) : (left: panes.right, right: pane)
        Self.fade(pane.fade, for: going.scroll, list: going.list)
    }

    /// How far a view is drawn from its frame by a slide still running.
    private static func shownSlide(_ view: NSView) -> CGFloat {
        guard let layer = view.layer, layer.animation(forKey: "slide") != nil else { return 0 }
        return layer.presentation()?.value(forKeyPath: "transform.translation.x") as? CGFloat ?? 0
    }

    /// Moves a view from `from` to `to` (offsets from where it stands) on the same curve and in the same time as
    /// `partner`'s slide, staying there until the swap takes it back.
    private static func slideOut(_ view: NSView, from: CGFloat, to: CGFloat, like partner: NSView) {
        guard let layer = view.layer else { return }
        let animation: CABasicAnimation
        if let lead = partner.layer?.animation(forKey: "slide") as? CABasicAnimation, let copy = lead.copy() as? CABasicAnimation {
            animation = copy
        } else {
            animation = CABasicAnimation()
            animation.duration = Tokens.Motion.spaceSwitch.duration
            animation.timingFunction = Tokens.Motion.spaceSwitch.timing
        }
        animation.keyPath = "transform.translation.x"
        animation.fromValue = from
        animation.toValue = to
        animation.fillMode = .both
        animation.isRemovedOnCompletion = false
        layer.add(animation, forKey: "slide")
    }

    private static func fadeOut(_ view: NSView, duration: TimeInterval) {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        fade.duration = duration
        fade.timingFunction = Tokens.Motion.easeOut
        fade.fillMode = .forwards
        fade.isRemovedOnCompletion = false
        view.layer?.add(fade, forKey: "fade")
    }

    private static func fadeIn(_ view: NSView, duration: TimeInterval) {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = duration
        fade.timingFunction = Tokens.Motion.easeOut
        fade.fillMode = .backwards
        view.layer?.add(fade, forKey: "fade")
    }

    /// Mid-drag only: a picture of the old list slides out and fades, and the list, already the new space's, comes in.
    private func slideGhost(_ snapshot: NSImage, direction: CGFloat, from: CGFloat) {
        let width = bounds.width
        var end = scrollView.frame
        end.origin.x -= direction * width
        let ghost = NSImageView(frame: end)
        ghost.image = snapshot
        ghost.imageScaling = .scaleNone
        ghost.imageAlignment = .alignTopLeft
        ghost.wantsLayer = true
        addSubview(ghost)
        swipeGhost = ghost
        guard !Tokens.Motion.reduceMotion else { ghost.removeFromSuperview(); return }
        let duration = Tokens.Motion.slide(ghost, fromOffsetX: direction * width + from, curve: Tokens.Motion.spaceSwitch, fromKeyboard: true)
        Tokens.Motion.slide(scrollView, fromOffsetX: direction * width + from, curve: Tokens.Motion.spaceSwitch, fromKeyboard: true)
        Self.fadeOut(ghost, duration: Tokens.Motion.drawerOut)
        DispatchQueue.main.asyncAfter(deadline: .now() + max(duration, Tokens.Motion.drawerOut) + 0.02) { ghost.removeFromSuperview() }
    }

    /// Fills a pane with a space's list, scrolled where you left that space.
    private func load(_ pane: SpacePane, space: UUID) {
        if pane.space != space { keep(pane, bringing: space) }
        Tokens.Motion.withoutAnimation {
            // A list kept for the space with the same pages comes as it is: its rows kept up with their pages and are
            // in its colors; the rest is brought up to date once it's home (`endHandOff`).
            if pane.list.spaceOverride == space, pane.list.showsCurrentItems {
                // Where it is, if put in its place ahead (`prepareLists`): only its width follows the list's.
                if pane.scroll.frame.width != scrollView.frame.width { pane.scroll.frame = scrollView.frame }
            } else {
                fill(pane.list, in: pane.scroll, space: space)
            }
            Self.fade(pane.fade, for: pane.scroll, list: pane.list)
            fillFavorites(pane, space: space)
        }
    }

    /// Brings a list up to date with a space, in the list's place and scrolled where you left that space.
    private func fill(_ shown: SidebarListView, in scroll: NSScrollView, space: UUID) {
        shown.privateLabel = list.privateLabel
        scroll.frame = scrollView.frame
        shown.spaceOverride = space
        shown.setFrameSize(NSSize(width: scroll.contentSize.width, height: max(shown.frame.height, scroll.contentSize.height)))
        shown.reload(animated: false)
        shown.layoutSubtreeIfNeeded()
        let maxY = max(0, shown.frame.height - scroll.contentView.bounds.height)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: min(listScroll[space] ?? 0, maxY)))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    /// Lists of spaces out of sight, as they were last built, with their scroll views (hidden, in the sidebar): a
    /// space's list is built once, then only brought up to date as it comes back (tens of milliseconds a list with
    /// many pinned tabs, against a few).
    private var keptLists: [UUID: (list: SidebarListView, scroll: SidebarScrollView)] = [:]
    /// Every list, in sight or not, for what they all follow.
    private var allLists: [SidebarListView] { [list, panes.left.list, panes.right.list] + keptLists.values.map(\.list) }

    /// The pane's list goes aside for its space, and the pane takes the one kept for `space`, or a new one.
    private func keep(_ pane: SpacePane, bringing space: UUID) {
        pane.scroll.layer?.removeAllAnimations()
        pane.scroll.isHidden = true
        pane.scroll.layer?.mask = nil
        if let shown = pane.space { keptLists[shown] = (pane.list, pane.scroll) }
        let spaces = Set(Library.shared.spaces.map(\.id))
        for (id, gone) in keptLists where !spaces.contains(id) {
            gone.scroll.removeFromSuperview()
            keptLists[id] = nil
        }
        let kept = keptLists.removeValue(forKey: space) ?? makeList()
        pane.list = kept.list
        pane.scroll = kept.scroll
        pane.scroll.layer?.mask = pane.fade
        hitRoles()
    }

    /// A list of its own for a space out of sight, empty, in a hidden scroll view in the sidebar.
    private func makeList() -> (list: SidebarListView, scroll: SidebarScrollView) {
        let made = SidebarListView()
        made.delegate = delegate
        made.headerInTopRow = !holdsAddress
        made.placeHeaderInTopRow = { $0.isHidden = true }
        let scroll = SidebarScrollView()
        Self.setUpScroll(scroll)
        scroll.documentView = made
        scroll.isHidden = true
        scroll.wantsLayer = true
        addSubview(scroll, positioned: .above, relativeTo: panes.right.scroll)
        return (made, scroll)
    }

    /// A pane's rows drawn now, while nothing moves, though it stays hidden: a swipe bringing it out drew a screenful
    /// of rows in its first frame (a few milliseconds each). Shown for the moment it takes and hidden again in the same
    /// transaction, so nothing of it reaches the screen. (Not made see-through meanwhile: AppKit took text drawn at no
    /// opacity as drawn, and the pane's names stayed blank.)
    private func drawAhead(_ pane: SpacePane) {
        guard pane.scroll.isHidden, window != nil else { return }
        Tokens.Motion.withoutAnimation {
            pane.scroll.isHidden = false
            pane.scroll.displayIfNeeded()
            pane.scroll.isHidden = true
        }
    }

    private func hidePane(_ pane: SpacePane) {
        for layer in [pane.scroll.layer, pane.favoritesHolder.layer] {
            layer?.removeAnimation(forKey: "slide")
            layer?.removeAnimation(forKey: "fade")
            layer?.removeAnimation(forKey: "swipe")
        }
        pane.scroll.isHidden = true
        pane.favoritesHolder.isHidden = true
        updatePlusRide()
    }

    private var neighborWork: DispatchWorkItem?

    /// After a switch, once things are still, the spaces either side are put in their panes, out of sight, so the next
    /// swipe finds them made and only has to bring them up to date; then every other space's list is made and kept.
    private func scheduleNeighbors(after wait: TimeInterval = SidebarView.neighborsWait) {
        neighborWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.prepareLists(step: 0) }
        neighborWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: work)
    }

    /// How long after a switch the neighbors are made: past the page's shade lifting and its coming in over its picture
    /// (`PageCardView.cover`). Made sooner, their lists' tens of milliseconds held up those last frames, a stutter as
    /// the switch ended.
    private static let neighborsWait: TimeInterval = 0.9
    /// How long after the window first shows a space the lists are made: past launch's own work, the pages restoring.
    private static let launchWait: TimeInterval = 2
    /// How long nothing is typed, clicked or scrolled before a list is made, and the wait to look again when something was.
    private static let quietWait: TimeInterval = 0.5

    /// One list per turn, and only once nothing has been typed, clicked or scrolled for a moment, so none holds up a
    /// key or a scroll: the spaces either side first, in their panes, then each other space's, nearest first, kept
    /// (`keptLists`). Made only as you first went to a space, a list with many pinned tabs took tens of milliseconds
    /// as the switch began.
    private func prepareLists(step: Int) {
        guard handOff == nil, swipeState != .tracking, !list.isDragging, let current = currentSpaceID else { return }
        guard window != nil, bounds.width > 0 else { return prepareLater(step, after: Self.launchWait) }
        let spaces = Library.shared.spaces
        guard let at = spaces.firstIndex(where: { $0.id == current }) else { return }
        // Typing or scrolling in another app holds up nothing here.
        guard !NSApp.isActive || Self.sinceInput >= Self.quietWait else { return prepareLater(step, after: Self.quietWait) }
        if step < 2 {
            let side: CGFloat = step == 0 ? 1 : -1
            let neighbor = at + Int(side)
            let pane = pane(side)
            if pane.scroll.isHidden, spaces.indices.contains(neighbor), pane.space != spaces[neighbor].id || pane.list.subviews.isEmpty {
                load(pane, space: spaces[neighbor].id)
                drawAhead(pane)
                // In its place already: a frame moving as a swipe brings it out has AppKit walk every view in the
                // window again (`holdLists`).
                place(pane)
            }
            return prepareLater(step + 1, after: 0)
        }
        let made = Set([current, panes.left.space, panes.right.space].compactMap { $0 }).union(keptLists.keys)
        guard let nearest = spaces.indices.filter({ !made.contains(spaces[$0].id) }).min(by: { abs($0 - at) < abs($1 - at) }) else { return }
        let kept = makeList()
        Tokens.Motion.withoutAnimation { fill(kept.list, in: kept.scroll, space: spaces[nearest].id) }
        keptLists[spaces[nearest].id] = kept
        prepareLater(step + 1, after: 0.1)
    }

    private func prepareLater(_ step: Int, after wait: TimeInterval) {
        let work = DispatchWorkItem { [weak self] in self?.prepareLists(step: step) }
        neighborWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: work)
    }

    /// Seconds since the last key, click or scroll anywhere; the pointer only moving doesn't count.
    private static var sinceInput: TimeInterval {
        let kinds: [CGEventType] = [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .leftMouseDragged, .scrollWheel]
        return kinds.map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min() ?? .infinity
    }

    func listSnapshot() -> NSImage? {
        let rect = scrollView.bounds
        guard let rep = scrollView.bitmapImageRepForCachingDisplay(in: rect) else { return nil }
        scrollView.cacheDisplay(in: rect, to: rep)
        let image = NSImage(size: rect.size)
        image.addRepresentation(rep)
        return image
    }

    // MARK: Settings

    /// Settings' sections, or History's days, in the space's rows' place while the window shows them
    /// (`BrowserWindowController.showSettings`, `showHistory`). Esc, the back arrow in the gear's place or a swipe back
    /// puts the space's rows back.
    private(set) var settingsColumn: NSView?
    var showsSettings: Bool { settingsColumn != nil }
    /// "Settings" or "History" over them, where the space's name is: on the top row's line, or in the address's place.
    private let settingsTitle = SpaceHeaderView()
    private var nameStyleToken: NSObjectProtocol?
    /// Back to the tabs, in Downloads' place at the end of the title's line: the same circle, its arrow turned back
    /// (`turnDownloads`), so navigation sits with the title, as a window's back button does.
    let settingsBackButton: IconButton = {
        let button = SidebarView.bottomButton("arrow.backward.circle", toolTip: String(localized: "Back to Tabs", comment: "Tooltip of the sidebar's button that closes Settings, in the place of the Downloads button while Settings shows."))
        button.glyph = DownloadGlyph.image(.back, glyph: Tokens.Sidebar.bottomGlyph)
        return button
    }()
    /// The back arrow, Esc or a swipe back asks for the space's rows again.
    var onCloseSettings: (() -> Void)?
    /// Settings have come in: what they cover is hidden outright, not only faded, so VoiceOver and the keyboard
    /// pass it by too.
    private var settingsSettled = false {
        didSet {
            guard settingsSettled != oldValue else { return }
            scrollView.isHidden = settingsSettled
            if holdsAddress { addressViews.forEach { $0.isHidden = settingsSettled } }
            needsLayout = true
        }
    }

    /// What moves aside for Settings' sections: the space's pages.
    private var spaceContent: [NSView] { [favorites, scrollView, updateCard] + nowPlayingCards + nowPlayingEdges }
    /// What fades for Settings' title and back arrow: the space's name and Downloads, the address, the spaces, the gear
    /// and the +. The back arrow alone closes Settings (and History), so the gear that opened them goes while they show.
    private var spaceChrome: [NSView] {
        var views: [NSView] = [dotStrip, downloadsButton, newSpaceButton, settingsButton, topSeparator]
        if holdsAddress { views += addressViews }
        // Mid-switch the space's name is the one coming in over the list's own (`showTitle`): that one gives way to
        // Settings' title and comes back for it, the list's own staying out of sight.
        if list.headerInTopRow, let header = list.headerView { views.append(incomingTitle.isHidden ? header : incomingTitle) }
        return views
    }

    /// Counts the sections' comings and goings, so one that ends late leaves a later one be.
    private var settingsTurn = 0

    /// Shows Settings' sections in place of the space's, or (nil) the space's again. They slide in as the next space's
    /// rows do, a whole width from the right as the space's go off to the left, on the space switch's curve, and back
    /// out the same way; the title and the back arrow fade in for the space's name and the gear. With Reduce Motion
    /// they only fade. From the keyboard too it moves: the sidebar changing what it holds is the window's layout
    /// changing, as a split is. Turned mid-way (the back arrow pressed as they come in, the gear as they go, a swipe
    /// back let go), everything carries on from where it's drawn rather than from where it would have come to rest.
    func showSettings(_ column: NSView?, named title: String? = nil, animated: Bool) {
        guard column !== settingsColumn else { return }
        if column != nil {
            settingsTitle.name = title ?? String(localized: "Settings", comment: "Over Settings' sections in the sidebar, where the space's name is.")
        }
        let old = settingsColumn
        // Where the sections (or days) in the sidebar are drawn now: in place, partway in or out, or where a swipe back
        // let go of them. The space's rows go with them, a width to their left; with none in the sidebar, they're home.
        let shown = old ?? subviews.first { $0 is SidebarModeColumn }
        let shownX = shown.map(Self.drawnSlide)
        // And how far each fade has got.
        var drawnAlphas: [ObjectIdentifier: CGFloat] = [:]
        for view in spaceChrome + [settingsTitle, settingsBackButton] + spaceContent + [shown].compactMap({ $0 }) {
            drawnAlphas[ObjectIdentifier(view)] = Self.drawnAlpha(view)
        }
        /// New to the sidebar, the sections aren't drawn at all.
        func drawn(_ view: NSView) -> CGFloat { drawnAlphas[ObjectIdentifier(view)] ?? 0 }
        settingsTurn += 1
        let turn = settingsTurn
        settingsColumn = column
        resetSettingsSwipe()
        let entering = column != nil
        if let column {
            // Sections still going from Settings closed a moment ago go now, rather than linger unseen over the rows.
            subviews.filter { $0 is SidebarModeColumn && $0 !== column }.forEach { $0.removeFromSuperview() }
            if column.superview !== self { addSubview(column) }
            (column as? SidebarModeColumn)?.isLeaving = false
        }
        // Going, they take no more clicks: the rows coming back under them do.
        (old as? SidebarModeColumn)?.isLeaving = true
        settingsTitle.isHidden = false
        settingsBackButton.isHidden = false
        settingsTitle.refreshInk()
        settingsSettled = false
        Tokens.Motion.withoutAnimation {
            // Whatever moves them now gives way to what follows from where they're drawn (`shownX`), so no slide still
            // under way is added onto it.
            for view in spaceContent + [column, old].compactMap({ $0 }) {
                view.layer?.removeAnimation(forKey: "settings.slide")
                view.layer?.removeAnimation(forKey: "slide")
                view.layer?.transform = CATransform3DIdentity
            }
        }
        needsLayout = true
        layoutSubtreeIfNeeded()
        let finish = { [weak self] in
            // Turned again since, or caught on the way in by a swipe back, which settles them itself
            // (`settleSettings`): not this one's to end.
            guard let self, self.settingsTurn == turn, !(entering && self.settingsSwipe.state == .tracking) else { return }
            for view in self.spaceContent { view.layer?.removeAnimation(forKey: "settings.slide") }
            if entering {
                self.spaceContent.forEach { $0.alphaValue = 0 }
                self.settingsSettled = true
            } else {
                old?.removeFromSuperview()
                self.settingsTitle.isHidden = true
                self.settingsBackButton.isHidden = true
            }
        }
        let chromeAway: [NSView] = entering ? spaceChrome : [settingsTitle, settingsBackButton]
        let chromeBack: [NSView] = entering ? [settingsTitle, settingsBackButton] : spaceChrome
        for view in chromeAway { view.alphaValue = 0 }
        for view in chromeBack { view.alphaValue = 1 }
        if !entering { topSeparator.alphaValue = 0; updateTopSeparator() }
        // Side by side while they slide, the rows and the sections both drawn.
        for view in spaceContent { view.alphaValue = 1 }
        column?.alphaValue = 1
        guard animated, window != nil else { finish(); return }
        let reduce = Tokens.Motion.reduceMotion
        let curve = Tokens.Motion.spaceSwitch
        let duration = reduce ? Tokens.Motion.crossfade : curve.duration * Tokens.Motion.debugSlowdown
        func fade(_ view: NSView, from: CGFloat, to: CGFloat, share: Double) {
            guard let layer = view.layer else { return }
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = from
            fade.toValue = to
            fade.duration = duration * share
            fade.beginTime = CACurrentMediaTime() + (to > from ? duration * (1 - share) * 0.5 : 0)
            fade.fillMode = .backwards
            fade.timingFunction = Tokens.Motion.easeOut
            layer.add(fade, forKey: "settings.opacity")
        }
        for view in chromeAway { fade(view, from: drawn(view), to: 0, share: reduce ? 1 : 0.6) }
        for view in chromeBack where view !== topSeparator { fade(view, from: drawn(view), to: 1, share: reduce ? 1 : 0.8) }
        // Only between the space and Settings (or History): from one to the other the arrow is back already.
        if !reduce, entering != (old != nil) { turnDownloads(toBack: entering, duration: duration, timing: curve.timing) }
        if reduce {
            // Nothing slides: the rows and the sections cross-fade where they stand.
            let going: [NSView] = entering ? spaceContent : [old].compactMap { $0 }
            let coming: [NSView] = entering ? [column].compactMap { $0 } : spaceContent
            for view in going { view.alphaValue = 0; fade(view, from: drawn(view), to: 0, share: 1) }
            for view in coming { fade(view, from: drawn(view), to: 1, share: 1) }
        } else {
            let width = bounds.width
            if entering {
                // New to the sidebar, the sections come a whole width from the right; still going, from where they got to.
                if let column { Tokens.Motion.slide(column, fromOffsetX: column === shown ? shownX ?? width : width, curve: curve, fromKeyboard: true) }
                for view in spaceContent { Self.slideAside(view, from: (shownX ?? width) - width, to: -width, curve: curve) }
            } else {
                let from = shownX ?? 0
                if let old { Self.slideAside(old, from: from, to: width, curve: curve) }
                for view in spaceContent { Tokens.Motion.slide(view, fromOffsetX: from - width, curve: curve, fromKeyboard: true) }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: finish)
    }

    /// How far across the sidebar `view` is drawn: partway through a slide of Settings' sections or the rows beside
    /// them, where a swipe holds it, or home (0).
    private static func drawnSlide(_ view: NSView) -> CGFloat {
        guard let layer = view.layer else { return 0 }
        if layer.animation(forKey: "slide") != nil || layer.animation(forKey: "settings.slide") != nil,
           let shown = layer.presentation()?.value(forKeyPath: "transform.translation.x") as? CGFloat {
            return shown
        }
        return layer.transform.m41
    }

    /// How opaque `view` is drawn: partway through a fade for Settings coming or going, or as it rests.
    private static func drawnAlpha(_ view: NSView) -> CGFloat {
        guard !view.isHidden else { return 0 }
        if let layer = view.layer, layer.animation(forKey: "settings.opacity") != nil, let shown = layer.presentation() {
            return CGFloat(shown.opacity)
        }
        return view.alphaValue
    }

    #if DEBUG
    /// sidebaranims <path>: Settings' sections and the space's rows, with what's animating on them and where they're drawn.
    func debugSettingsAnimations(to path: String) {
        let views: [(String, NSView?)] = [("column", settingsColumn), ("scroll", scrollView), ("favorites", favorites), ("title", settingsTitle)]
        let lines = views.map { name, view in
            let layer = view?.layer
            let shown = layer?.presentation()?.value(forKeyPath: "transform.translation.x") as? CGFloat
            return "\(name) frame=\(view?.frame ?? .zero) alpha=\(view?.alphaValue ?? -1) hidden=\(view?.isHidden ?? true) anims=\(layer?.animationKeys() ?? []) shownX=\(shown ?? -999) opacity=\(layer?.presentation()?.opacity ?? -1)"
        }
        try? lines.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
    }
    #endif

    /// Slides `view` off a whole width and holds it there until it's put away (`finish` above).
    private static func slideAside(_ view: NSView, from: CGFloat, to: CGFloat, curve: Tokens.Motion.Curve) {
        guard let layer = view.layer else { return }
        let slide = CABasicAnimation(keyPath: "transform.translation.x")
        slide.fromValue = from
        slide.toValue = to
        slide.duration = curve.duration * Tokens.Motion.debugSlowdown
        slide.timingFunction = curve.timing
        slide.fillMode = .both
        slide.isRemovedOnCompletion = false
        layer.add(slide, forKey: "settings.slide")
    }

    /// Where the back arrow stands: in Downloads' place when that's on the title's line (the top row), else at the end
    /// of the title's own line, where Downloads would be.
    private var settingsBackFrame: NSRect {
        let place = downloadsButton.frame
        guard !list.headerInTopRow else { return place }
        return NSRect(x: place.minX, y: round(settingsTitle.frame.midY - place.height / 2), width: place.width, height: place.height)
    }

    /// Downloads' circle and the back arrow's are one: coming to Settings, its arrow turns from down to back (a quarter
    /// turn, clockwise) as the one fades into the other, and leaving, back to down. The circle stays put; only the arrow
    /// seems to move.
    private func turnDownloads(toBack: Bool, duration: TimeInterval, timing: CAMediaTimingFunction) {
        let quarter = CGFloat.pi / 2
        // Down to back, each drawn turned as the other is: Downloads ends a quarter turn on, the arrow starts a quarter
        // turn short of back.
        turn(downloadsButton, from: toBack ? 0 : quarter, to: toBack ? quarter : 0, duration: duration, timing: timing)
        turn(settingsBackButton, from: toBack ? -quarter : 0, to: toBack ? 0 : -quarter, duration: duration, timing: timing)
    }

    /// Turns `view` about its middle from `from` to `to` (radians, clockwise on screen), from where it's drawn if it's
    /// turning already, and leaves it unturned.
    ///
    /// Drawn as many small steps, not as one animation from the start's transform to the end's: Core Animation
    /// interpolates a transform's translation and rotation apart, and the translation that keeps a turn about the
    /// middle (the middle less the middle turned) is not a straight line between the two ends, so the glyph slid off
    /// toward a corner as it turned. Each step has its own translation, the ease taken here, so it stays put.
    private func turn(_ view: NSView, from: CGFloat, to: CGFloat, duration: TimeInterval, timing: CAMediaTimingFunction) {
        guard let layer = view.layer else { return }
        let middle = CGPoint(x: (0.5 - layer.anchorPoint.x) * layer.bounds.width, y: (0.5 - layer.anchorPoint.y) * layer.bounds.height)
        // Clockwise on screen: the layer's y runs up unless its geometry is flipped.
        let sign: CGFloat = layer.contentsAreFlipped() ? 1 : -1
        func turned(_ angle: CGFloat) -> CATransform3D {
            CATransform3DConcat(CATransform3DConcat(CATransform3DMakeTranslation(-middle.x, -middle.y, 0),
                                                    CATransform3DMakeRotation(sign * angle, 0, 0, 1)),
                                CATransform3DMakeTranslation(middle.x, middle.y, 0))
        }
        var start = from
        if layer.animation(forKey: "settings.turn") != nil, let shown = layer.presentation()?.transform {
            start = atan2(shown.m12, shown.m11) * sign
        }
        let steps = 40
        let animation = CAKeyframeAnimation(keyPath: "transform")
        animation.values = (0...steps).map { step in
            let progress = Self.eased(Double(step) / Double(steps), by: timing)
            return NSValue(caTransform3D: turned(start + (to - start) * CGFloat(progress)))
        }
        animation.calculationMode = .linear
        animation.duration = duration
        Tokens.Motion.withoutAnimation { layer.transform = CATransform3DIdentity }
        layer.add(animation, forKey: "settings.turn")
    }

    /// How far along a timing function is at `time` (0 to 1), by solving its cubic Bézier for x.
    private static func eased(_ time: Double, by timing: CAMediaTimingFunction) -> Double {
        var first: [Float] = [0, 0], second: [Float] = [0, 0]
        timing.getControlPoint(at: 1, values: &first)
        timing.getControlPoint(at: 2, values: &second)
        func coordinate(_ u: Double, _ a: Float, _ b: Float) -> Double {
            let v = 1 - u
            return 3 * v * v * u * Double(a) + 3 * v * u * u * Double(b) + u * u * u
        }
        var low = 0.0, high = 1.0
        for _ in 0..<30 {
            let mid = (low + high) / 2
            if coordinate(mid, first[0], second[0]) < time { low = mid } else { high = mid }
        }
        return coordinate((low + high) / 2, first[1], second[1])
    }

    /// Settings' title and sections where the space's name and rows are, and the back arrow in Downloads' place.
    private func layoutSettings() {
        guard let column = settingsColumn ?? (settingsTitle.isHidden ? nil : subviews.first { $0 is SidebarModeColumn }) else { return }
        let pad = Tokens.Sidebar.edge
        let top: CGFloat
        if list.headerInTopRow {
            settingsTitle.frame = topRowNameFrame()
            top = contentTop
        } else {
            // In the address's place, standing on its line, as the space's name stands over its pinned tabs.
            let height = SpaceHeaderView.rowHeight
            settingsTitle.frame = NSRect(x: pad, y: Tokens.Sidebar.addressTop + Tokens.Sidebar.addressHeight - height,
                                         width: max(0, bounds.width - pad * 2), height: height)
            // Its words stop short of the back arrow at the line's end.
            settingsTitle.trailingRoom = max(0, settingsTitle.frame.maxX - downloadsButton.frame.minX)
            top = settingsTitle.frame.maxY + Tokens.Sidebar.sectionGap
        }
        let bottom = bottomBar.frame.minY - Tokens.Space.x1
        column.frame = NSRect(x: pad, y: top, width: max(0, bounds.width - pad * 2), height: max(0, bottom - top))
        settingsBackButton.frame = settingsBackFrame
        if showsSettings { spaceChrome.forEach { $0.alphaValue = 0 } }
        if settingsSettled { spaceContent.forEach { $0.alphaValue = 0 } }
    }

    /// The gear opens Settings; while they (or History) show it's gone, and the back arrow, in Downloads' place, closes
    /// them. Both come here, which does what the one showing offers.
    private func settingsSpotPressed() {
        if showsSettings { onCloseSettings?() } else { onOpenSettings?() }
    }

    /// While Settings shows, only its sections, the back arrow and the sidebar's own toggle take the pointer;
    /// anywhere else in the sidebar moves the window, as its empty room does. The back arrow takes it from the moment it
    /// starts to show.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        guard showsSettings, let hit else { return hit }
        let live = [settingsColumn, settingsBackButton, sidebarButton].compactMap { $0 }
        return live.contains { hit === $0 || hit.isDescendant(of: $0) } ? hit : self
    }

    // MARK: Swiping back out of Settings

    /// Two fingers sideways over Settings' sections: they follow toward where the space's rows are, and letting go
    /// far enough (or with a flick) that way closes Settings. Up and down scrolls them. Returns whether it took the event.
    private var settingsSwipe: (state: SwipeState, x: CGFloat, y: CGFloat, samples: [(time: TimeInterval, dx: CGFloat)]) = (.idle, 0, 0, [])
    /// How far the fingers have the sections toward the right, for letting go to close them or spring them back from.
    private var settingsSwipeOffset: CGFloat = 0
    private var settingsUndecided = SpaceSwipe.Undecided()

    private func resetSettingsSwipe() {
        settingsSwipe = (.idle, 0, 0, [])
        settingsSwipeOffset = 0
    }

    private func handleSettingsSwipe(_ event: NSEvent, now: TimeInterval) -> Bool {
        guard let column = settingsColumn else { return false }
        if event.phase == .began || event.phase == .mayBegin {
            settingsSwipe = (.deciding, 0, 0, [])
            settingsUndecided = SpaceSwipe.Undecided()
        }
        switch settingsSwipe.state {
        case .idle:
            if event.momentumPhase != [] { return false }
            settingsSwipe = (.deciding, 0, 0, [])
            settingsUndecided = SpaceSwipe.Undecided()
        case .scrolling:
            if event.phase == .ended || event.phase == .cancelled { settingsSwipe.state = .idle }
            return false
        case .finished:
            if event.momentumPhase == .ended || event.momentumPhase == .cancelled { settingsSwipe.state = .idle }
            return true
        case .deciding, .tracking:
            break
        }
        if event.momentumPhase != [] { return true }
        if settingsSwipe.state == .deciding {
            // As over a space's list (`handleSwipe`): nothing reaches the sections until the gesture's way is decided.
            if event.phase == .ended || event.phase == .cancelled { settingsSwipe.state = .idle; return true }
            settingsUndecided.add(event)
            switch settingsUndecided.axis {
            case nil:
                return true
            case .upDown:
                settingsSwipe.state = .scrolling
                handToList(settingsUndecided)
                return true
            case .sideways:
                break
            }
            // Caught still sliding in, or springing back from the last swipe, the sections are picked up where they're drawn.
            settingsSwipe.x = SpaceSwipe.travel(toOffset: Self.drawnSlide(column), width: column.bounds.width, hasLeft: true, hasRight: false)
                + settingsUndecided.x / pointScale
            settingsSwipe.y = settingsUndecided.y
            settingsSwipe.state = .tracking
        } else if event.phase == .ended || event.phase == .cancelled {
            settingsSwipe.samples.append((now, 0))
            let velocity = event.phase == .ended ? SpaceSwipe.velocity(settingsSwipe.samples, at: now) : 0
            settingsSwipe.state = .finished
            let width = max(column.bounds.width, 1)
            let closes = event.phase == .ended && settingsSwipeOffset > 0
                && (velocity >= SpaceSwipe.flickSpeed || (settingsSwipeOffset >= width * SpaceSwipe.landingShare && velocity > -SpaceSwipe.flickSpeed))
            if closes { onCloseSettings?(); return true }
            settleSettings()
            return true
        } else {
            // The fingers' travel in the sidebar's points, so what follows them keeps up at any interface size.
            settingsSwipe.x += event.scrollingDeltaX / pointScale
        }
        // Their speed in the same points, so letting go carries on as fast as the fingers went, not faster or slower.
        settingsSwipe.samples.append((now, event.scrollingDeltaX / pointScale))
        settingsSwipe.samples.removeAll { now - $0.time > SpaceSwipe.velocityWindow }
        // Toward the space's rows one to one; the other way, held back: there's nothing further in.
        let travel = settingsSwipe.x
        settingsSwipeOffset = SpaceSwipe.offset(forTravel: travel, width: column.bounds.width, hasLeft: true, hasRight: false)
        guard !Tokens.Motion.reduceMotion else { return true }
        // The space's rows come in beside the sections from the left, where they'll be, as a neighbor space's do.
        settingsSettled = false
        let width = bounds.width
        Tokens.Motion.withoutAnimation {
            column.layer?.removeAnimation(forKey: "slide")
            column.layer?.removeAnimation(forKey: "settings.slide")
            column.layer?.transform = CATransform3DMakeTranslation(settingsSwipeOffset, 0, 0)
            for view in spaceContent {
                view.alphaValue = 1
                view.layer?.removeAnimation(forKey: "settings.slide")
                view.layer?.transform = CATransform3DMakeTranslation(settingsSwipeOffset - width, 0, 0)
            }
        }
        return true
    }

    /// Let go short of closing: the sections spring back to their place, and the space's rows back off to the left.
    private func settleSettings() {
        guard let column = settingsColumn else { return }
        let offset = settingsSwipeOffset
        settingsSwipeOffset = 0
        let turn = settingsTurn
        let width = bounds.width, curve = Tokens.Motion.spaceSwitch
        Tokens.Motion.withoutAnimation {
            column.layer?.transform = CATransform3DIdentity
            spaceContent.forEach { $0.layer?.transform = CATransform3DIdentity }
        }
        if offset != 0 {
            Tokens.Motion.slide(column, fromOffsetX: offset, curve: curve, fromKeyboard: true)
            for view in spaceContent { Self.slideAside(view, from: offset - width, to: -width, curve: curve) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + (offset == 0 ? 0 : curve.duration * Tokens.Motion.debugSlowdown)) { [weak self] in
            // Closed and opened again meanwhile: the rows are that turn's to put away.
            guard let self, self.settingsTurn == turn, self.settingsColumn === column, self.settingsSwipe.state != .tracking else { return }
            for view in self.spaceContent {
                view.layer?.removeAnimation(forKey: "settings.slide")
                view.alphaValue = 0
            }
            self.settingsSettled = true
        }
    }

    // MARK: Two-finger swipe between spaces

    var onSwipeSpace: ((Int) -> Bool)?
    /// Mid-swipe: the space coming in and how far, 0 to 1; nil and 0 once the list springs home.
    var onSwipeLook: ((UUID?, CGFloat) -> Void)?

    /// Where a gesture over the sidebar is: not yet known to be sideways or up and down, following the fingers
    /// sideways, scrolling the list, or let go (its momentum still to swallow).
    private enum SwipeState { case idle, deciding, tracking, scrolling, finished }
    private var swipeState = SwipeState.idle

    /// Called by the window for every scroll over the sidebar. From the first sideways movement the list follows
    /// the fingers, with the next space sliding in beside it, so you can move a little and come back. Letting go
    /// lands on whichever space is nearer, or the next one after a flick that way; otherwise the list springs home.
    /// Up and down scrolls the list as usual: the first few points decide which way a gesture goes, for all of it.
    /// Returns true when it handled the event.
    func handleSwipe(_ event: NSEvent) -> Bool {
        if handingToList { return false }
        let now = event.timestamp > 0 ? event.timestamp : ProcessInfo.processInfo.systemUptime
        let gap = now - lastSwipeEventTime
        lastSwipeEventTime = now
        #if DEBUG
        if SwipeFollower.logsSteps {
            let step = SwipeFollower.Handled(made: now, at: ProcessInfo.processInfo.systemUptime, dx: event.scrollingDeltaX)
            SwipeFollower.handled.withLock { $0.append(step) }
        }
        #endif
        if showsSettings, event.hasPreciseScrollingDeltas, event.phase != [] || event.momentumPhase != [] { return handleSettingsSwipe(event, now: now) }

        // A mouse: a notched wheel tilted sideways or turned with Shift, or one that scrolls smoothly (Logi Options+,
        // Mos) and so sends fine steps with no gesture phases. A tiny nudge sideways switches straight away.
        let momentum = event.momentumPhase != []
        if !event.hasPreciseScrollingDeltas || (event.phase == [] && !momentum) {
            return handleWheel(event, now: now, gap: gap)
        }

        // A new gesture starts on its first phase.
        if event.phase == .began || event.phase == .mayBegin {
            // The last one's end never came: it lets go where it is before this one starts.
            if swipeState == .tracking { finishSwipe(velocity: 0) }
            beginSwipe()
        }

        switch swipeState {
        case .idle:
            // Momentum from a scroll that's over, or a gesture that started before the pointer came over the sidebar.
            if momentum { return false }
            beginSwipe()
        case .scrolling:
            // Its momentum, if any, scrolls the list too (idle lets it through).
            if event.phase == .ended || event.phase == .cancelled { swipeState = .idle }
            return false
        case .finished:
            // The rest of a sideways gesture is part of it, momentum included, so the list never drifts after it.
            if event.momentumPhase == .ended || event.momentumPhase == .cancelled { swipeState = .idle; return true }
            // Fingers still down after the end went missing: pick the list back up.
            guard event.phase == .changed else { return true }
            // It may have landed on another space meanwhile: its neighbors are the ones now.
            completeLanding()
            swipeGeneration += 1
            findNeighbors()
            startTracking()
        case .deciding, .tracking:
            break
        }
        if momentum { return true }

        if swipeState == .deciding {
            // Let go before it was clear which way: it moves nothing.
            if event.phase == .ended || event.phase == .cancelled { swipeState = .idle; unreadySwipe(); return true }
            // Nothing of it reaches the list until its way is decided (`SpaceSwipe.Undecided`).
            undecided.add(event)
            switch undecided.axis {
            case nil:
                readySwipe()
                return true
            case .upDown:
                swipeState = .scrolling
                unreadySwipe()
                handToList(undecided)
                return true
            case .sideways:
                break
            }
            startTracking()
            // The lists set off with this step, not with all that was held back till now: those few points at once were a
            // jerk as the swipe began, and a trackpad's fingers aren't on the list to be caught up with.
            swipeTravel += event.scrollingDeltaX / pointScale
            swipeSamples.append((now, undecided.x / pointScale))
            moveSwipe()
            scheduleSwipeEnd()
            return true
        }

        // Following the fingers.
        if event.phase == .ended || event.phase == .cancelled {
            swipeSamples.append((now, 0))
            finishSwipe(velocity: event.phase == .ended ? SpaceSwipe.velocity(swipeSamples, at: now) : 0, cancelled: event.phase == .cancelled)
            return true
        }
        // The fingers' travel in the sidebar's points, so the rows keep up with them at any interface size, and their
        // speed in the same points, so the rows carry on as fast as the fingers went once they let go.
        swipeTravel += event.scrollingDeltaX / pointScale
        swipeSamples.append((now, event.scrollingDeltaX / pointScale))
        swipeSamples.removeAll { now - $0.time > SpaceSwipe.velocityWindow }
        moveSwipe()
        scheduleSwipeEnd()
        return true
    }

    /// One turn of the wheel, however many notches or fine steps it sends, moves one space: steps closer together
    /// than a moment belong to the same turn, so a free spinning wheel never races through every space.
    private func handleWheel(_ event: NSEvent, now: TimeInterval, gap: TimeInterval) -> Bool {
        completeLanding()
        if gap > SpaceSwipe.wheelTurnGap {
            wheelAccumX = 0
            wheelAccumY = 0
            wheelTurnSwitched = false
        }
        wheelAccumX += event.scrollingDeltaX
        wheelAccumY += event.scrollingDeltaY
        // Up and down scrolls the list as usual.
        guard abs(wheelAccumX) > abs(wheelAccumY) else { return false }
        // A notch is enough; fine steps need the same few points that tell a trackpad gesture is sideways.
        if !wheelTurnSwitched, abs(wheelAccumX) > (event.hasPreciseScrollingDeltas ? SpaceSwipe.axisLock : 0) {
            wheelTurnSwitched = true
            // Over Settings, a turn back closes them; on, it does nothing. The rest of the turn moves no space.
            if showsSettings {
                if wheelAccumX > 0 { onCloseSettings?() }
            } else {
                _ = onSwipeSpace?(wheelAccumX > 0 ? -1 : 1)
            }
        }
        return true
    }

    /// When the last scroll over the sidebar came (a swipe between spaces, its momentum, the list scrolled), in
    /// seconds since the Mac started, as events have it.
    private(set) var lastSwipeEventTime: TimeInterval = 0
    /// Fingers on a swipe between spaces, or still deciding whether they are.
    var isSwipingSpaces: Bool { swipeState == .deciding || swipeState == .tracking }
    #if DEBUG
    var debugSwipeState: String { "\(swipeState)" }
    /// Which of the sidebar's lists a view is in (`hit`): the one in front, a pane's, or one kept aside, and whether it
    /// shows and is sliding.
    func debugListRole(of view: NSView?) -> String {
        guard let view else { return "none" }
        let roles: [(String, NSScrollView)] = [("list", scrollView), ("leftpane", panes.left.scroll), ("rightpane", panes.right.scroll)]
            + keptLists.values.map { ("kept", $0.scroll) }
        guard let (role, scroll) = roles.first(where: { view.isDescendant(of: $0.1) }) else { return "outside" }
        let sliding = scroll.layer?.animation(forKey: "slide") != nil
        return "\(role) hidden=\(scroll.isHidden) sliding=\(sliding) handoff=\(handOff?.pane.scroll === scroll ? "in" : handOff != nil && scroll === scrollView ? "out" : "-")"
    }
    #endif
    private var wheelAccumX: CGFloat = 0
    private var wheelAccumY: CGFloat = 0
    private var wheelTurnSwitched = false
    /// The gesture while its way isn't decided yet.
    private var undecided = SpaceSwipe.Undecided()
    /// Set while the list is handed a gesture's start (`handToList`): that event is the list's, not a new gesture.
    private var handingToList = false
    /// How far the fingers have moved sideways since the list started following them.
    private var swipeTravel: CGFloat = 0
    /// Where that puts the list: the travel, held back past the first and last space.
    private var swipeTarget: CGFloat = 0
    /// How far the list is drawn from home right now (stays 0 with Reduce Motion, where nothing moves until it lands).
    private var swipeOffset: CGFloat = 0
    private var swipeSamples: [(time: TimeInterval, dx: CGFloat)] = []
    /// When the trackpad taps, as the fingers bring the list far enough to land.
    private var swipeTap = SpaceSwipe.Tap()
    /// The spaces on either side of the one this gesture started in.
    private var swipeNeighbors: (left: UUID?, right: UUID?) = (nil, nil)
    /// Set while a swipe lands, so the new list carries on at the fingers' speed.
    private var landingVelocity: CGFloat?
    private weak var swipeGhost: NSView?
    private var swipeEndWork: DispatchWorkItem?
    /// Counts gestures, so a spring-back finishing late doesn't hide the neighbor a newer gesture is showing.
    private var swipeGeneration = 0

    private func beginSwipe() {
        completeLanding()
        showSpaceName(over: nil)
        swipeGeneration += 1
        swipeState = .deciding
        undecided = SpaceSwipe.Undecided()
        swipeEndWork?.cancel()
        watchFingers()
        findNeighbors()
        isReady = false
    }

    /// The fingers lean sideways, their way not decided yet: the swipe takes its first step in its place, with nothing
    /// seen to move. The next space's list and page come out, and everything is drawn once as it will be moved; done as the
    /// swipe set off, that took its first frames. Up and down, nothing is done, and nothing of it is felt.
    private func readySwipe() {
        guard !isReady, undecided.leansSideways else { return }
        guard handOff == nil, swipeOffset == 0, !Tokens.Motion.reduceMotion, bounds.width > 0,
              let neighbor = undecided.x > 0 ? swipeNeighbors.left : swipeNeighbors.right,
              scrollView.layer?.animation(forKey: "slide") == nil else { return }
        isReady = true
        swipeOffset = undecided.x > 0 ? Self.unseenStep : -Self.unseenStep
        // The lists are put where the travel says (`holdLists`), and this one still had the last swipe's.
        swipeTravel = swipeOffset
        Tokens.Motion.withoutAnimation {
            showNeighbor()
            holdLists(at: swipeOffset)
        }
        onSwipeLook?(neighbor, Self.unseenStep / bounds.width)
        perfMark("ready")
    }
    private var isReady = false
    #if DEBUG
    var debugIsReady: Bool { isReady }
    /// Tests: whatever slides home is there at once.
    func debugStill() {
        releaseLists()
        swipeOffset = 0
        for view in [scrollView, favorites] as [NSView] { view.layer?.removeAllAnimations() }
        swipeState = .idle
    }
    #endif
    /// Far too little to see, in points.
    private static let unseenStep: CGFloat = 0.02

    /// No swipe came of it.
    private func unreadySwipe() {
        guard isReady else { return }
        settleHome(velocity: 0)
    }

    /// A gesture decided up and down goes to whatever scrolls under it (the list, the settings): its start, carrying
    /// all the movement held back, goes through the window as the trackpad's own would, and the rest of it follows.
    private func handToList(_ gesture: SpaceSwipe.Undecided) {
        guard let start = gesture.startForList, let window else { return }
        handingToList = true
        defer { handingToList = false }
        window.sendEvent(start)
    }

    /// The spaces either side of the one in front now.
    private func findNeighbors() {
        let spaces = Library.shared.spaces
        let index = spaces.firstIndex { $0.id == currentSpaceID }
        swipeNeighbors = (index.flatMap { $0 > 0 ? spaces[$0 - 1].id : nil },
                          index.flatMap { $0 + 1 < spaces.count ? spaces[$0 + 1].id : nil })
    }

    /// The gesture is sideways: from here the list follows the fingers. Caught while still settling from the last
    /// swipe, it's picked up from where it is on screen.
    #if DEBUG
    /// Testing builds: how evenly the frames come through a swipe between spaces and its landing (debug.log).
    private let swipeMeter = DeskMeter("swipe")
    #endif

    private func startTracking() {
        perfMark("startTracking")
        #if DEBUG
        swipeMeter.begin("track", in: self)
        #endif
        swipeState = .tracking
        follower.begin()
        swipeSamples = []
        var shown = Self.shownSlide(scrollView)
        if let pending = handOff {
            // Still sliding in from the last switch: the space coming in is the one picked up, from where it is.
            shown = pending.pane.scroll.frame.minX - Tokens.Sidebar.edge + Self.shownSlide(pending.pane.scroll) - swipeOffset
            endHandOff(showing: nil)
        }
        scrollView.layer?.removeAnimation(forKey: "slide")
        favorites.layer?.removeAnimation(forKey: "slide")
        for pane in [panes.left, panes.right] {
            pane.scroll.layer?.removeAnimation(forKey: "slide")
            pane.favoritesHolder.layer?.removeAnimation(forKey: "slide")
        }
        swipeGhost?.removeFromSuperview()
        swipeTravel = SpaceSwipe.travel(toOffset: swipeOffset + shown, width: bounds.width,
                                        hasLeft: swipeNeighbors.left != nil, hasRight: swipeNeighbors.right != nil)
        // Picked up already past the mark, still sliding in from the last switch: the fingers didn't bring it there.
        swipeTap = SpaceSwipe.Tap()
        _ = swipeReachesNext()
        moveSwipe()
    }

    /// The fingers have just brought the list to where letting go lands on the space beside it.
    private func swipeReachesNext() -> Bool {
        let offset = SpaceSwipe.offset(forTravel: swipeTravel, width: bounds.width,
                                       hasLeft: swipeNeighbors.left != nil, hasRight: swipeNeighbors.right != nil)
        return swipeTap.moved(to: offset, width: bounds.width, hasNext: (offset > 0 ? swipeNeighbors.left : swipeNeighbors.right) != nil)
    }

    private func moveSwipe() {
        swipeTarget = SpaceSwipe.offset(forTravel: swipeTravel, width: bounds.width,
                                        hasLeft: swipeNeighbors.left != nil, hasRight: swipeNeighbors.right != nil)
        if swipeReachesNext() {
            #if DEBUG
            let began = CACurrentMediaTime()
            defer { debugLog(String(format: "swipe tap at %.2f, %.2f ms", swipeTarget / max(bounds.width, 1), (CACurrentMediaTime() - began) * 1000)) }
            #endif
            Haptics.spaceSwipe()
        }
        // With Reduce Motion nothing slides: the gesture still decides, and the space changes in place.
        guard !Tokens.Motion.reduceMotion else { return }
        swipeOffset = swipeTarget
        Tokens.Motion.withoutAnimation {
            showNeighbor()
            holdLists(at: swipeOffset)
            updatePlusRide()
        }
        showSwipe(at: swipeOffset)
    }

    /// All that goes with the lists, for them at `offset`.
    private func showSwipe(at offset: CGFloat) {
        // The dots follow too: the pill shrinks on this space and grows on the one coming in.
        let width = bounds.width
        let share = width > 0 ? min(abs(offset) / width, 1) : 0
        let incoming = offset > 0 ? swipeNeighbors.left : offset < 0 ? swipeNeighbors.right : nil
        for dot in dots {
            dot.swipeShare = dot.spaceID == currentSpaceID ? 1 - share : dot.spaceID == incoming ? share : nil
        }
        // And the window's color, from this space's toward the one coming in, and its name in the top row.
        onSwipeLook?(incoming, share)
        showTitle(of: incoming, share: share, animated: false)
    }

    /// The dots go back to showing only the space you're in.
    private func clearSwipeDots() { dots.forEach { $0.swipeShare = nil } }

    #if DEBUG
    /// spacehold <share -1...1> | off | land: the list held part of the way toward the space on that side (positive:
    /// the one on the left), as fingers resting there would; off lets it go home, land lets go where it is.
    func debugHoldSwipe(_ arg: String) {
        switch arg {
        case "off": finishSwipe(velocity: 0, cancelled: true)
        case "land": finishSwipe(velocity: 0)
        default:
            guard let share = Double(arg) else { return }
            if swipeState != .tracking {
                beginSwipe()
                startTracking()
            }
            swipeTravel = CGFloat(share) * bounds.width
            moveSwipe()
        }
    }
    #endif

    /// Puts the space the fingers are pulling in one sidebar width beside the current list. Its pane was filled ahead
    /// of time; here it's only brought up to date, a row at a time where anything changed.
    private func showNeighbor() {
        let side: CGFloat = swipeOffset > 0 ? -1 : 1
        if !pane(-side).scroll.isHidden { hidePane(pane(-side)) }
        let shown = pane(side)
        guard swipeOffset != 0, let neighbor = side < 0 ? swipeNeighbors.left : swipeNeighbors.right else {
            if !shown.scroll.isHidden { hidePane(shown) }
            return
        }
        if shown.scroll.isHidden {
            load(shown, space: neighbor)
            shown.scroll.isHidden = false
        } else if shown.space != neighbor {
            load(shown, space: neighbor)
        } else {
            return
        }
        placePanes()
    }

    /// How far the lists are drawn from home by the swipe's hold (`holdLists`); 0 without one.
    private var heldShift: CGFloat = 0

    /// Mid-swipe the list, its favorites and the neighbor beside them are drawn where the fingers have them by an
    /// animation that holds them there, their frames staying home (a pane's where the list is). Moving a frame had
    /// AppKit lay the views out, rebuild every row's tracking area and walk every view in the window again for where it
    /// can be dragged from (it moves by its background), on each step of the fingers: tens of milliseconds a step with
    /// a long list. A layer's own transform won't do: AppKit puts it back whenever the frame changes. Letting go, a
    /// slide or a switch carries on from the hold (`settleHome`, `transitionList`).
    private func holdLists(at offset: CGFloat) {
        heldShift = offset
        let room = SwipeFollower.Room(width: bounds.width, hasLeft: swipeNeighbors.left != nil, hasRight: swipeNeighbors.right != nil)
        var views: [(NSView, CGFloat)] = [(scrollView, offset), (favorites, offset)]
        for (side, pane) in [(CGFloat(-1), panes.left), (1, panes.right)] where !pane.scroll.isHidden {
            views += [(pane.scroll, offset + side * bounds.width), (pane.favoritesHolder, offset + side * bounds.width)]
        }
        // As pictures of themselves while the fingers move them, as in a switch (`rasterizeForSlide`).
        rasterizeForSlide(views.map(\.0))
        // The follower puts them there, and goes on moving them with the fingers should the main thread be held up.
        let travel = follower.step(at: lastSwipeEventTime, travel: swipeTravel, pieces: views.compactMap { view, place in
            view.layer.map { SwipeFollower.Piece(layer: $0, shift: place - offset) }
        }, room: room)
        // It had them a little elsewhere: from there, then.
        guard travel != swipeTravel else { return }
        swipeTravel = travel
        swipeTarget = room.offset(forTravel: travel)
        swipeOffset = swipeTarget
        heldShift = swipeTarget
    }

    /// Moves the lists with the fingers while the main thread is busy.
    let follower = SwipeFollower()
    /// The trackpad, read for it from a swipe's start until a while after the last one.
    private var fingers: TrackpadTouches.Watch?
    private var fingersEnd: DispatchWorkItem?
    private static let fingersLinger: TimeInterval = 20

    private func watchFingers() {
        fingersEnd?.cancel()
        let end = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if self.isSwipingSpaces { self.watchFingers() } else { self.fingers = nil }
        }
        fingersEnd = end
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.fingersLinger, execute: end)
        guard fingers == nil else { return }
        // The next swipe begins before the last one is home, one after another: the switch is made as the fingers come
        // down, rather than under its first steps.
        follower.whenFingersComeDown { [weak self] in self?.completeLanding() }
        fingers = TrackpadTouches.shared.watchDirectly { [follower] frame, time in
            follower.touched(device: frame.device, fingers: frame.fingers, x: frame.middle.x, at: time)
        }
    }

    /// The lists are no longer the fingers': where the follower had them, if the main thread was behind it.
    private func endFollowing() {
        guard let ahead = follower.end() else { return }
        let drawn = scrollView.layer?.presentation()?.value(forKeyPath: SwipeFollower.path) as? CGFloat
        heldShift = ahead.coasting ? drawn ?? ahead.offset : ahead.offset
        swipeOffset = heldShift
    }

    /// The lists drawn home again, with nothing holding them.
    private func releaseLists() {
        heldShift = 0
        if handOff == nil { endRasterizing() }
        for view in [scrollView, favorites, panes.left.scroll, panes.left.favoritesHolder, panes.right.scroll, panes.right.favoritesHolder] as [NSView] {
            view.layer?.removeAnimation(forKey: "swipe")
        }
    }

    /// The panes out, in their places (`place`).
    private func placePanes() {
        for pane in [panes.left, panes.right] where !pane.scroll.isHidden { place(pane) }
    }

    /// A pane in its place: where the list is, under its own favorites. Mid-swipe it's drawn a sidebar width beside the
    /// list, on its side (`holdLists`): a frame out there, past the sidebar's edge, was out of sight to AppKit, which
    /// then never drew its names.
    private func place(_ pane: SpacePane) {
        var frame = scrollView.frame
        // Its own favorites above it, its list under them, however tall they are.
        let height = pane.favorites.preferredHeight(for: frame.width)
        let top = listTop(belowFavorites: height)
        frame.size.height = max(0, frame.maxY - top)
        frame.origin.y = top
        pane.scroll.frame = frame
        pane.favoritesHolder.frame = NSRect(x: frame.minX, y: favoritesTop, width: frame.width, height: height)
        pane.favorites.frame = pane.favoritesHolder.bounds
        pane.favoritesHolder.isHidden = pane.scroll.isHidden || height == 0 || settingsSettled
    }

    /// A safety net for an end that never arrives (macOS sometimes drops it): resting fingers send nothing, so it
    /// waits long, and then only springs home, never switching space under fingers that may still be down.
    private func scheduleSwipeEnd() {
        swipeEndWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.swipeState == .tracking else { return }
            self.finishSwipe(velocity: 0, cancelled: true)
        }
        swipeEndWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
    }

    /// Letting go: lands on the next space or springs home, carrying on at the fingers' speed either way.
    private func finishSwipe(velocity: CGFloat, cancelled: Bool = false) {
        perfMark("finishSwipe cancelled=\(cancelled)")
        swipeEndWork?.cancel()
        guard swipeState == .tracking else { return }
        swipeState = .finished
        endFollowing()
        let direction = cancelled ? 0 : SpaceSwipe.landing(offset: swipeTarget, velocity: velocity, width: bounds.width)
        let neighbor = direction < 0 ? swipeNeighbors.left : direction > 0 ? swipeNeighbors.right : nil
        if neighbor != nil {
            #if DEBUG
            swipeMeter.mark("land")
            #endif
            if let landing = setOffLanding(direction, velocity: velocity) {
                self.landing = landing
                if landsBeforeSwitch?() == true { followLanding() } else { makeSwitch(landing) }
                return
            }
            // The switch slides the new list in from where the neighbor is now (transitionList).
            landingVelocity = velocity
            if onSwipeSpace?(direction) == true { return }
            landingVelocity = nil
        }
        settleHome(velocity: velocity)
    }

    // MARK: Landing

    /// A swipe let go of, on its way to the next space.
    ///
    /// The window server slides the lists by itself, a frame every refresh whatever the app does; what cost it frames was
    /// the switch, made in the middle of that: another page in the card, other lists, everything about the window that is
    /// the space's (measured 2026-12-27: none lost with the main thread asleep through the slide, two or three a landing
    /// with the switch in it). So the lists set off first, the page and the window's color go on after them as they did
    /// after the fingers, and the switch is made once all of it is home, where nothing moves. Anything you do meanwhile
    /// (a key, a click, a scroll, another swipe) makes it at once (`completeLanding`): it's meant for the space you see.
    struct Landing {
        let direction: Int
        /// The fingers' speed as they let go.
        let velocity: CGFloat
        /// How far the lists were from where they'd been, and from where they're going.
        let from: CGFloat
        let away: CGFloat
        let began: CFTimeInterval
        /// The slide's spring, critically damped: how fast it is, and its speed as it set off, in points a second.
        let omega: Double
        let speed: Double
        /// What the lists slide on.
        let spring: CASpringAnimation

        init?(from: CGFloat, away: CGFloat, velocity: CGFloat, width: CGFloat, direction: Int, began: CFTimeInterval) {
            let (curve, carried) = Tokens.Motion.landing(fromOffsetX: away, velocity: velocity, width: width)
            guard let spring = Tokens.Motion.sliding(fromOffsetX: away, curve: curve, velocity: carried) as? CASpringAnimation else { return nil }
            self.direction = direction
            self.velocity = velocity
            self.from = from
            self.away = away
            self.began = began
            self.spring = spring
            omega = Double((spring.stiffness / spring.mass).squareRoot())
            speed = -Double(spring.initialVelocity) * Double(away)
        }

        /// How far the lists are from home at `time`, as the window server has them.
        func left(at time: CFTimeInterval) -> CGFloat {
            let t = max(0, time - began), x = Double(away)
            return CGFloat((x + (speed + omega * x) * t) * exp(-omega * t))
        }
    }
    private var landing: Landing?
    private var landingLink: CADisplayLink?
    private var landingMonitor: Any?
    /// So near home that the rest of the way is less than a pixel a frame, in points.
    private static let nearlyHome: CGFloat = 1

    /// A swipe let go of is still landing, the space not switched yet.
    var isLanding: Bool { landingLink != nil }

    /// A swipe on its way, or one that may be about to start: what can wait does.
    var isBusyWithSwipes: Bool { isSwipingSpaces || isLanding || follower.fingersCameDown(within: 0.4) }

    /// Whether everything that changes with the space is following the swipe, so all of it can land before the switch;
    /// the window's own to say.
    var landsBeforeSwitch: (() -> Bool)?

    /// The lists set off for the next space, on the window server's own clock.
    private func setOffLanding(_ direction: Int, velocity: CGFloat) -> Landing? {
        let width = bounds.width, side: CGFloat = direction < 0 ? -1 : 1, incoming = pane(side)
        guard width > 0, handOff == nil, !Tokens.Motion.reduceMotion, !list.isDragging, !incoming.scroll.isHidden else { return nil }
        let from = heldShift, away = side * width + from
        // The fingers took them all the way: nothing's left to land.
        guard abs(away) > Self.nearlyHome else { return nil }
        let now = CACurrentMediaTime()
        guard let landing = Landing(from: from, away: away, velocity: velocity, width: width, direction: direction, began: now) else { return nil }
        Tokens.Motion.withoutAnimation {
            for (view, start, end) in [(scrollView, from, -side * width), (favorites, from, -side * width),
                                       (incoming.scroll, away, 0), (incoming.favoritesHolder, away, 0)] as [(NSView, CGFloat, CGFloat)] {
                guard let layer = view.layer, let slide = landing.spring.copy() as? CASpringAnimation else { continue }
                slide.fromValue = start
                slide.toValue = end
                slide.beginTime = layer.convertTime(now, from: nil)
                slide.fillMode = .both
                slide.isRemovedOnCompletion = false
                layer.add(slide, forKey: SwipeFollower.key)
            }
        }
        CATransaction.flush()
        return landing
    }

    /// The page and the rest go home with the lists, and then the space is switched.
    private func followLanding() {
        landingLink?.invalidate()
        let link = displayLink(target: self, selector: #selector(stepLanding(_:)))
        link.add(to: .main, forMode: .common)
        landingLink = link
        landingMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel, .magnify, .swipe]) { [weak self] event in
            // The rest of the swipe's own gesture, dying away.
            if event.type == .scrollWheel, event.momentumPhase != [] || event.phase == .ended || event.phase == .cancelled { return event }
            self?.completeLanding()
            return event
        }
        for name in [NSWindow.didResignKeyNotification, NSWindow.willCloseNotification, NSWindow.willMiniaturizeNotification, NSWindow.didResizeNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(completeLanding), name: name, object: window)
        }
    }

    @objc private func stepLanding(_ link: CADisplayLink) {
        guard let landing else { endFollowingLanding(); return }
        let left = landing.left(at: link.targetTimestamp)
        // Said so that anything but a distance ends it too.
        guard abs(left) > Self.nearlyHome else { completeLanding(); return }
        // As the fingers would have it there.
        showSwipe(at: landing.from + left - landing.away)
    }

    private func endFollowingLanding() {
        landingLink?.invalidate()
        landingLink = nil
        if let landingMonitor { NSEvent.removeMonitor(landingMonitor) }
        landingMonitor = nil
        for name in [NSWindow.didResignKeyNotification, NSWindow.willCloseNotification, NSWindow.willMiniaturizeNotification, NSWindow.didResizeNotification] {
            NotificationCenter.default.removeObserver(self, name: name, object: window)
        }
    }

    /// The switch a landing swipe was for, now: the lists are home, or something won't wait for them. Those still on
    /// their way go on as they are (`transitionList`).
    @objc func completeLanding() {
        guard isLanding, let landing else { return }
        endFollowingLanding()
        perfMark("landed")
        makeSwitch(landing)
    }

    private func makeSwitch(_ landing: Landing) {
        landingVelocity = landing.velocity
        self.landing = landing
        if onSwipeSpace?(landing.direction) == true { return }
        // There's no such space any more: home it goes.
        landingVelocity = nil
        self.landing = nil
        settleHome(velocity: 0)
    }

    private func settleHome(velocity: CGFloat) {
        let offset = swipeOffset
        swipeOffset = 0
        swipeTarget = 0
        isReady = false
        clearSwipeDots()
        onSwipeLook?(nil, 0)
        showTitle(of: nil, share: 0, animated: true)
        let out = [panes.left, panes.right].filter { !$0.scroll.isHidden }
        guard offset != 0 else { releaseLists(); out.forEach(hidePane); return }
        releaseLists()
        // Home at the fingers' speed, within the top speed of a landing.
        let (curve, carried) = Tokens.Motion.landing(fromOffsetX: offset, velocity: velocity, width: bounds.width)
        Tokens.Motion.slide(scrollView, fromOffsetX: offset, curve: curve, velocity: carried)
        Tokens.Motion.slide(favorites, fromOffsetX: offset, curve: curve, velocity: carried)
        guard let pane = out.first else { return }
        // It stands where the list is: drawn a width beside it, going back there with the list.
        let beside = (pane === panes.left ? -1 : 1) * bounds.width
        let duration = scrollView.layer?.animation(forKey: "slide")?.duration ?? 0
        Self.slideOut(pane.scroll, from: beside + offset, to: beside, like: scrollView)
        Self.slideOut(pane.favoritesHolder, from: beside + offset, to: beside, like: scrollView)
        // Hidden once home, unless a new swipe has it out again; it stays filled, and is brought up to date when it
        // next shows.
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self, weak pane] in
            guard let self, let pane, self.swipeState != .tracking, self.handOff?.pane !== pane else { return }
            self.hidePane(pane)
        }
    }

    /// The space this sidebar shows; set by the window. Leaving one remembers how far down its list was scrolled.
    var currentSpaceID: UUID? {
        didSet {
            if oldValue == nil, currentSpaceID != nil { scheduleNeighbors(after: Self.launchWait) }
            guard let old = oldValue, old != currentSpaceID else { return }
            // Switched by something else before a swipe's landing was over: that's the switch now.
            if isLanding { endFollowingLanding(); landing = nil }
            // The new space's name at once, whatever the list still shows while it slides in. Cutting into a switch
            // still on its way, the switch hands the names on itself, from what's drawn (`passTitle`).
            if handOff == nil, let new = currentSpaceID, (list.headerView as? SpaceHeaderView)?.spaceID != new { showTitle(of: new, share: 1, animated: true) }
            // Mid-switch the space on screen is the one in the pane coming in.
            if let pending = handOff, pending.pane.space == old {
                listScroll[old] = pending.pane.scroll.contentView.bounds.origin.y
            } else {
                listScroll[old] = scrollView.contentView.bounds.origin.y
            }
        }
    }
    /// How far down each space's list was, so coming back to a space finds it where you left it.
    private var listScroll: [UUID: CGFloat] = [:]

    /// The list where it was when you last left this space, or at the top for one you haven't scrolled.
    #if DEBUG
    /// listscroll <y>: the list scrolled to y, or with no number, how far it's scrolled (in debug.log).
    func debugListScroll(_ y: CGFloat?) {
        if let y { scrollView.contentView.scroll(to: NSPoint(x: 0, y: y)); scrollView.reflectScrolledClipView(scrollView.contentView) }
        debugLog(String(format: "listscroll %.0f of %.0f; since last: %d rows made, fillNear %.1f ms", scrollView.contentView.bounds.origin.y,
                        list.frame.height, SidebarListView.debugRowsMade, SidebarListView.debugFillTime * 1000))
        SidebarListView.debugRowsMade = 0
        SidebarListView.debugFillTime = 0
    }
    #endif

    private func restoreListScroll() {
        list.layoutSubtreeIfNeeded()
        let saved = currentSpaceID.flatMap { listScroll[$0] } ?? 0
        let maxY = max(0, list.frame.height - scrollView.contentView.bounds.height)
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: min(saved, maxY)))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

}

/// The rules of a swipe between spaces, apart from the views so they can be checked on their own. Offsets and
/// velocities are in points, positive when the list moves right (which brings in the space on the left).
nonisolated enum SpaceSwipe {
    /// How far a mouse's smooth steps (no gesture phases) go sideways before they count as a turn of the wheel.
    static let axisLock: CGFloat = 4

    enum Axis { case sideways, upDown }

    /// How far the fingers move, all told, before a gesture's way is decided, for the rest of it: a touch's first
    /// step often wobbles (two points down for one or two across), and taken alone it sent a sideways swipe to
    /// the list. Two or three of a trackpad's steps, some 20 ms.
    static let decideDistance: CGFloat = 6
    /// Sideways while the movement rises no more steeply than this (about 50° from level). Swipes between spaces stay
    /// within 40°, scrolls of the list go well past 60°: the list gets less of the doubt than the swipe.
    static let steepestSideways: CGFloat = 1.2

    /// The way the fingers' movement so far goes, or nil while there's too little of it to tell.
    static func axis(x: CGFloat, y: CGFloat) -> Axis? {
        guard hypot(x, y) >= decideDistance else { return nil }
        return abs(y) <= abs(x) * steepestSideways ? .sideways : .upDown
    }

    /// A gesture over the sidebar whose way isn't decided yet, held back from the list meanwhile. A scroll view
    /// given any part of a gesture takes the rest of it for itself (AppKit's responsive scrolling: from then on its
    /// events never come through the window), so a swipe whose first step went to the list was lost to it, all of
    /// it. Decided up and down, the list is handed the gesture's start carrying all the movement held, and takes
    /// the rest from there.
    struct Undecided {
        private(set) var x: CGFloat = 0
        private(set) var y: CGFloat = 0
        private var start: NSEvent?

        mutating func add(_ event: NSEvent) {
            if start == nil || event.phase == .began { start = event }
            x += event.scrollingDeltaX
            y += event.scrollingDeltaY
        }

        var axis: Axis? { SpaceSwipe.axis(x: x, y: y) }

        /// Sideways, as far as can be told from the first point or two.
        var leansSideways: Bool { abs(x) >= 1 && abs(x) >= 2 * abs(y) }

        /// The gesture's first event with all the movement so far, for the list to start scrolling from.
        var startForList: NSEvent? {
            guard let start, start.phase == .began, let copy = start.cgEvent?.copy() else { return nil }
            copy.setDoubleValueField(.scrollWheelEventPointDeltaAxis1, value: Double(y))
            copy.setDoubleValueField(.scrollWheelEventPointDeltaAxis2, value: Double(x))
            copy.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: Double(y))
            copy.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: Double(x))
            return NSEvent(cgEvent: copy)
        }
    }

    /// Letting go past this share of the width lands on the next space: a third of the way is enough to mean it.
    static let landingShare: CGFloat = 0.35
    /// A flick at least this fast (points per second) lands, however short: an easy flick, not a hard one.
    static let flickSpeed: CGFloat = 300
    /// How much recent movement counts toward the speed at letting go.
    static let velocityWindow: TimeInterval = 0.08
    /// A mouse wheel going quiet this long ends one turn of it; the next turn can move another space.
    static let wheelTurnGap: TimeInterval = 0.25
    /// Past the first or last space the list gives less the further it's pulled, up to this share of the width.
    static let edgeGive: CGFloat = 0.5
    private static let edgeStiffness: CGFloat = 0.55

    /// Where the fingers' travel puts the list: one to one toward a neighbor (at most a full width), held back
    /// like a rubber band where there's none.
    static func offset(forTravel travel: CGFloat, width: CGFloat, hasLeft: Bool, hasRight: Bool) -> CGFloat {
        guard width > 0 else { return 0 }
        if travel > 0 ? hasLeft : hasRight { return max(-width, min(width, travel)) }
        let limit = width * edgeGive
        let pulled = (1 - 1 / (abs(travel) * edgeStiffness / limit + 1)) * limit
        return travel < 0 ? -pulled : pulled
    }

    /// The travel that puts the list at `offset`: the reverse of `offset(forTravel:)`, to pick a moving list up.
    static func travel(toOffset offset: CGFloat, width: CGFloat, hasLeft: Bool, hasRight: Bool) -> CGFloat {
        guard width > 0 else { return 0 }
        if offset > 0 ? hasLeft : hasRight { return offset }
        let limit = width * edgeGive
        let share = min(abs(offset) / limit, 0.95)
        let travel = (1 / (1 - share) - 1) * limit / edgeStiffness
        return offset < 0 ? -travel : travel
    }

    /// Which way letting go goes: -1 to the space on the left, 1 to the right, 0 back home. A flick decides on its
    /// own (the way the list is already pulled lands; back toward home doesn't); otherwise it's how far it went.
    static func landing(offset: CGFloat, velocity: CGFloat, width: CGFloat) -> Int {
        guard offset != 0 else { return 0 }
        let toward = offset > 0 ? -1 : 1
        if abs(velocity) >= flickSpeed { return (velocity > 0) == (offset > 0) ? toward : 0 }
        return abs(offset) >= width * landingShare ? toward : 0
    }

    /// When the trackpad taps in a swipe followed by the fingers: as they bring the list to where letting go lands on
    /// the next space (`landingShare`), so it's felt before they lift. Once each time there: brought back and over
    /// again, it taps again. Nothing on the way back, nor at the ends, where there's no space to land on.
    struct Tap {
        /// How far back under the mark, as a share of the width, before going over it taps again: fingers resting on it
        /// tremble a little either side.
        static let slack: CGFloat = 0.05
        /// The side the list is past the mark on (-1: the space on the left comes, 1: on the right), 0 for neither.
        private var side = 0

        /// The list is at `offset` now. True when the trackpad taps.
        mutating func moved(to offset: CGFloat, width: CGFloat, hasNext: Bool) -> Bool {
            let toward = offset > 0 ? -1 : 1
            if side != 0, toward != side || abs(offset) < width * (landingShare - Self.slack) { side = 0 }
            guard hasNext, side == 0, landing(offset: offset, velocity: 0, width: width) != 0 else { return false }
            side = toward
            return true
        }
    }

    /// The fingers' speed at `now`, in points per second, from the movement in the last moment.
    static func velocity(_ samples: [(time: TimeInterval, dx: CGFloat)], at now: TimeInterval) -> CGFloat {
        let recent = samples.filter { now - $0.time <= velocityWindow }
        guard let first = recent.first, recent.count > 1, now > first.time else { return 0 }
        // The first sample's movement happened before its time, so it's the start of the span, not part of it.
        return recent.dropFirst().reduce(0) { $0 + $1.dx } / CGFloat(now - first.time)
    }
}

/// The count on an extension's button, the same in the address and in Site Controls: a small dark pill with white
/// figures in the button's bottom-right corner, over the icon's corner and inside the button, as Chrome and Safari
/// draw it. "!" when the extension needs you is a small dot in the top-right corner instead.
final class BadgeView: NSView {
    private(set) var text: String
    private var attention: Bool
    /// From the button's bottom and right edges to the pill (top and right to the dot).
    var inset: CGFloat = BadgeView.buttonInset { didSet { needsLayout = true } }

    /// The pill: 12pt tall, 9pt semibold figures, 3pt either side, never narrower than it's tall.
    static let height: CGFloat = 12
    static let padding: CGFloat = 3
    static let dot: CGFloat = 7
    /// In an address button: a point in from its edges, inside its rounded corner.
    static let buttonInset: CGFloat = 1
    /// At most this many characters, as Chrome shows.
    static let maxLength = 4
    static var font: NSFont { .systemFont(ofSize: Tokens.TypeSize.badge, weight: .semibold) }

    /// The pill's size for `text`, no wider than `limit`.
    static func size(for text: String, limit: CGFloat = .greatestFiniteMagnitude) -> NSSize {
        let ink = ceil((text as NSString).size(withAttributes: [.font: font]).width)
        return NSSize(width: min(limit, max(height, ink + padding * 2)), height: height)
    }

    /// Where the pill for `text` sits in a button of `bounds` (top-left origin): its bottom-right corner, `inset` in.
    static func frame(for text: String, in bounds: NSRect, inset: CGFloat) -> NSRect {
        let size = size(for: text, limit: bounds.width - inset * 2)
        return NSRect(x: bounds.maxX - inset - size.width, y: bounds.maxY - inset - size.height, width: size.width, height: size.height)
    }

    /// Where the attention dot sits: the top-right corner, `inset` in.
    static func dotFrame(in bounds: NSRect, inset: CGFloat) -> NSRect {
        NSRect(x: bounds.maxX - inset - dot, y: bounds.minY + inset, width: dot, height: dot)
    }

    init(text: String, attention: Bool) {
        self.text = String(text.prefix(Self.maxLength))
        self.attention = attention
        super.init(frame: .zero)
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// What it says now, in place.
    func update(text: String, attention: Bool) {
        self.text = String(text.prefix(Self.maxLength))
        self.attention = attention
        needsLayout = true
        needsDisplay = true
    }

    nonisolated override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        needsLayout = true
    }

    /// Places itself in its button, so whoever holds it never has to.
    override func layout() {
        super.layout()
        guard let superview else { return }
        // In the button's own top-left terms, whichever way it counts.
        var rect = attention ? Self.dotFrame(in: superview.bounds, inset: inset) : Self.frame(for: text, in: superview.bounds, inset: inset)
        if !superview.isFlipped { rect.origin.y = superview.bounds.height - rect.maxY }
        if frame != rect { frame = rect; needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        (attention ? NSColor.systemOrange : Tokens.Color.badge).setFill()
        NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2).fill()
        guard !attention, !text.isEmpty else { return }
        let font = Self.font
        let string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.white])
        let width = string.size().width
        // The figures' cap height centered in the pill, not the line box, so they sit in its optical middle.
        let baseline = ((rect.height + font.capHeight) / 2).rounded()
        string.draw(at: NSPoint(x: (rect.width - width) / 2, y: baseline - font.ascender))
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

/// The download button's picture, drawn to match the sidebar's 13pt symbols in size and weight: a circle, and an
/// arrow or (for a moment, when downloads finish) a check in it.
enum DownloadGlyph {
    /// `empty`: the circle alone, while what's in it is drawn moving (`DownloadDone`).
    enum Mark { case arrow, check, back, empty }
    /// Drawn to the size of the toolbar's symbols (`Sidebar.glyph`), Downloads standing among them at the end of the
    /// space's name: the circle's diameter through the middle of its line, and the line, as SF's arrow.down.circle has
    /// them. The arrow and the check were drawn for a 13.6pt circle; they grow with it.
    static let circle: CGFloat = circle(glyph: Tokens.Sidebar.glyph)
    static let line: CGFloat = LineGlyph.stroke
    /// The circle beside symbols `glyph` large.
    static func circle(glyph: CGFloat) -> CGFloat { (glyph * 1.046 * 10).rounded() / 10 }
    /// Downloads' own size, at the end of the space's name: the bottom bar's, as large as Settings' gear.
    static let downloadsGlyph = Tokens.Sidebar.bottomGlyph

    /// `glyph`: the size of the symbols beside it, the bottom bar's larger ones (`Sidebar.bottomGlyph`) for Settings'
    /// back arrow.
    static func image(_ mark: Mark, glyph: CGFloat = Tokens.Sidebar.glyph) -> NSImage {
        let circle = Self.circle(glyph: glyph)
        let line = Self.line * circle / Self.circle, k = circle / 13.6
        let side = circle + line
        let image = NSImage(size: NSSize(width: side, height: side), flipped: true) { rect in
            NSColor.black.setStroke()
            let c = NSPoint(x: rect.midX, y: rect.midY)
            let ring = NSBezierPath(ovalIn: rect.insetBy(dx: line / 2, dy: line / 2))
            ring.lineWidth = line
            ring.stroke()
            let path = NSBezierPath()
            path.lineWidth = line
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            func p(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: c.x + x * k, y: c.y + y * k) }
            switch mark {
            case .arrow:
                path.move(to: p(0, -3.6))
                path.line(to: p(0, 3.4))
                path.move(to: p(-2.9, 0.6))
                path.line(to: p(0, 3.5))
                path.line(to: p(2.9, 0.6))
            case .check:
                path.move(to: p(-3.1, 0.2))
                path.line(to: p(-0.9, 2.5))
                path.line(to: p(3.3, -2.4))
            case .empty:
                break
            case .back:
                // The arrow turned to point back, as the circle's arrow.backward.circle has it.
                path.move(to: p(3.6, 0))
                path.line(to: p(-3.4, 0))
                path.move(to: p(-0.6, -2.9))
                path.line(to: p(-3.5, 0))
                path.line(to: p(-0.6, 2.9))
            }
            path.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }
}

/// The scroll view of a space's list, the sidebar's own or a pane's.
final class SidebarScrollView: NSScrollView {
    /// Clicks and scrolls pass through it to what's under it: a pane's (it stands where the list is, drawn beside it),
    /// and the list's while it slides out for the space coming in. Those stay where they stand, only drawn moving, and
    /// could sit over the list you're looking at: a scroll started in a switch went to the list leaving, out of sight
    /// and soon put away, and AppKit kept the next gestures for it until the pointer moved (`hitRoles`).
    var letsHitsThrough = false

    override func hitTest(_ point: NSPoint) -> NSView? { letsHitsThrough ? nil : super.hitTest(point) }
}

/// A space's list, beside the sidebar's own: where a swipe shows the space it's pulling in, and where a switch slides
/// the next space in from.
@MainActor
private final class SpacePane {
    var list = SidebarListView()
    var scroll = SidebarScrollView()
    let fade = CAGradientLayer()
    /// The favorites of the space it shows, over its list, so they move with its tabs. For show only: no clicks, and
    /// VoiceOver passes them by (the sidebar's own favorites are the ones to use).
    let favoritesHolder = InertView()
    /// The favorites shown now: one grid per profile, kept (`favorites(forProfile:)`). Spaces either side in different
    /// profiles had one grid rebuilt for each on every swipe toward them (its tiles set aside and brought back, each
    /// following its tabs again), a stall just as the fingers started.
    private(set) var favorites = FavoritesView()
    private var favoritesByProfile: [UUID: FavoritesView] = [:]

    /// The grid for a profile's favorites in the holder, made the first time.
    func useFavorites(forProfile profile: UUID) {
        if favoritesByProfile.isEmpty { favoritesByProfile[profile] = favorites }
        let grid = favoritesByProfile[profile] ?? {
            let made = FavoritesView()
            favoritesByProfile[profile] = made
            return made
        }()
        guard grid !== favorites else { return }
        grid.frame = favorites.frame
        favorites.removeFromSuperview()
        favoritesHolder.addSubview(grid)
        favorites = grid
    }

    init() {
        SidebarView.setUpScroll(scroll)
        scroll.documentView = list
        scroll.letsHitsThrough = true
        scroll.isHidden = true
        scroll.wantsLayer = true
        scroll.layer?.mask = fade
        favoritesHolder.wantsLayer = true
        favoritesHolder.isHidden = true
        favoritesHolder.addSubview(favorites)
    }

    /// The space it shows, once loaded.
    var space: UUID? { list.spaceOverride }
}

/// A view that's only seen: it takes no clicks, and VoiceOver doesn't read what's in it.
private final class InertView: NSView {
    nonisolated override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func isAccessibilityElement() -> Bool { false }
    override func accessibilityChildren() -> [Any]? { [] }
}

/// The space dots' row: it clips them, and scrolls sideways (a trackpad swipe or the wheel) when there are more than
/// fit, its ends fading so you can tell there's more.
private final class DotStrip: NSView {
    /// The smallest a dot's target gets before the row scrolls instead.
    static let smallest = Tokens.Space.x4
    private let content = NSView()
    private let fade = CAGradientLayer()
    var contentWidth: CGFloat = 0 { didSet { scroll(to: offset, animated: false) } }
    private var offset: CGFloat = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        super.addSubview(content)
        fade.startPoint = CGPoint(x: 0, y: 0.5)
        fade.endPoint = CGPoint(x: 1, y: 0.5)
    }

    required init?(coder: NSCoder) { fatalError() }

    nonisolated override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { true }
    override func addSubview(_ view: NSView) { content.addSubview(view) }

    override func layout() {
        super.layout()
        scroll(to: offset, animated: false)
    }

    /// Brings a dot (in the row's own terms) into view, as little as it takes.
    func reveal(_ rect: NSRect) {
        var target = offset
        if rect.minX < target { target = rect.minX - Self.smallest / 2 }
        if rect.maxX > target + bounds.width { target = rect.maxX - bounds.width + Self.smallest / 2 }
        scroll(to: target, animated: window != nil)
    }

    override func scrollWheel(with event: NSEvent) {
        guard contentWidth > bounds.width else { super.scrollWheel(with: event); return }
        // Sideways or up and down, both move along the row.
        let delta = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) ? event.scrollingDeltaX : event.scrollingDeltaY
        // Fingers in the row's points, so it keeps up with them at any interface size; a wheel's notch a step of it.
        scroll(to: offset - (event.hasPreciseScrollingDeltas ? delta / pointScale : delta * Tokens.Space.x4), animated: false)
    }

    /// More dots than fit: the row scrolls.
    var scrolls: Bool { contentWidth > bounds.width }

    /// A dot held near either end (`x` in the row's own terms) scrolls the row on toward it, a step a frame, faster
    /// the closer it is. Returns whether it moved.
    func carry(at x: CGFloat) -> Bool {
        guard scrolls else { return false }
        let edge = Tokens.Space.x6
        let depth = x < edge ? x - edge : x > bounds.width - edge ? x - (bounds.width - edge) : 0
        guard depth != 0 else { return false }
        let before = offset
        let step = min(abs(depth), edge) / edge * 4 + 1
        scroll(to: offset + (depth < 0 ? -step : step), animated: false)
        return offset != before
    }

    private func scroll(to target: CGFloat, animated: Bool) {
        offset = min(max(0, target), max(0, contentWidth - bounds.width))
        let frame = NSRect(x: -offset, y: 0, width: max(contentWidth, bounds.width), height: bounds.height)
        if animated, !Tokens.Motion.reduceMotion {
            Tokens.Motion.animate(Tokens.Motion.snappy) { self.content.animator().frame = frame }
        } else {
            content.frame = frame
        }
        // A soft edge only where more dots wait past it.
        guard contentWidth > bounds.width, bounds.width > 0 else { layer?.mask = nil; return }
        let edge = min(Self.smallest / bounds.width, 0.3)
        let start = offset > 0.5 ? 0.0 : 1.0, end = offset < contentWidth - bounds.width - 0.5 ? 0.0 : 1.0
        let opaque = NSColor.black.cgColor
        fade.colors = [NSColor.black.withAlphaComponent(start).cgColor, opaque, opaque, NSColor.black.withAlphaComponent(end).cgColor]
        fade.locations = [0, NSNumber(value: edge), NSNumber(value: 1 - edge), 1]
        Tokens.Motion.withoutAnimation { fade.frame = bounds }
        layer?.mask = fade
    }
}

/// Where a space's dot carried along the row lands.
enum SpaceReorder {
    /// The gap a pointer at `x` is over, among dots whose middles are `middles`, left to right: 0 before the first,
    /// `middles.count` after the last. The carried dot's own middle counts, as it still holds its place.
    static func slot(at x: CGFloat, middles: [CGFloat]) -> Int { middles.filter { $0 < x }.count }

    /// The index the space carried from `from` ends up at when dropped in `slot`; nil where it wouldn't move (the
    /// gaps either side of it).
    static func destination(slot: Int, from: Int) -> Int? {
        let to = slot > from ? slot - 1 : slot
        return to == from ? nil : to
    }
}

/// What takes the space's rows' place in the sidebar while the window shows Settings or History
/// (`SidebarView.showSettings`): their sections or days, fading at the foot while more run on below, as the rows do.
/// Subclasses lay out what's in it (`layoutContent`).
class SidebarModeColumn: NSView {
    /// On its way out of the sidebar: the pointer goes to what's under it.
    var isLeaving = false
    private let fade = CAGradientLayer()
    private var scrollToken: NSObjectProtocol?

    init() {
        super.init(frame: .zero)
        // Its own layer from the start: it slides in the moment it's put in the sidebar, before AppKit would make one.
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError() }

    isolated deinit { scrollToken.map(NotificationCenter.default.removeObserver) }

    nonisolated override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { isLeaving ? nil : super.hitTest(point) }

    override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        guard let scroll = subview as? NSScrollView else { return }
        scroll.wantsLayer = true
        scroll.layer?.mask = fade
        scroll.contentView.postsBoundsChangedNotifications = true
        scrollToken = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshFade() }
        }
    }

    func refreshFade() {
        guard let scroll = subviews.first(where: { $0 is NSScrollView }) as? NSScrollView, let content = scroll.documentView else { return }
        SidebarView.fade(fade, for: scroll, list: content)
    }

    override func layout() {
        super.layout()
        layoutContent(in: bounds.size)
        refreshFade()
    }

    /// Lays out what's in it for the room the sidebar gives it.
    func layoutContent(in size: NSSize) {}
}

/// The edge of a Now Playing card behind the front one, above it while the deck is closed (`SidebarView
/// .nowPlayingCards`): the card's top, rounded as the card is, the rest of it out of sight behind. The deeper, the
/// narrower and fainter, as a deck's cards lie. Under the pointer, or clicked, the deck opens.
final class NowPlayingEdge: InteractiveView {
    let depth: Int
    private let card = ColorView(color: Tokens.Chrome.field)
    /// How much of each card behind shows above the one in front of it, and how much narrower it is at each side.
    static let peek: CGFloat = 4
    static let inset: CGFloat = 6

    /// The edge `depth` cards behind the one at `front`.
    static func frame(depth: Int, over front: NSRect) -> NSRect {
        let d = CGFloat(depth)
        return NSRect(x: front.minX + inset * d, y: front.minY - peek * d, width: max(0, front.width - inset * d * 2), height: peek)
    }

    init(depth: Int) {
        self.depth = depth
        super.init(frame: .zero)
        layer?.masksToBounds = true
        card.layer?.cornerRadius = Tokens.Sidebar.rowRadius
        card.layer?.cornerCurve = .continuous
        card.alphaValue = depth == 1 ? 0.8 : 0.5
        addSubview(card)
        isHidden = true
        alphaValue = 0
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError() }

    nonisolated override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        // The card's whole height from the edge's top: only its top shows.
        card.frame = NSRect(x: 0, y: 0, width: bounds.width, height: Tokens.Sidebar.nowPlayingHeight)
    }
}

/// A space's name over its key in the sidebar's bottom bar while the pointer is on it (`SidebarView.showSpaceName`): a
/// small floating label, the panels' face, edge and shadow, the name in the row's ink and the ⌃ key after it quieter, as
/// a menu writes a shortcut. Never takes clicks.
final class SpaceNameBubble: NSView {
    private let nameLabel = Label("", font: Tokens.Font.small(.medium), color: Tokens.Color.textPrimary)
    private let keyLabel = Label("", font: Tokens.Font.figures(Tokens.TypeSize.small), color: Tokens.Color.textTertiary)
    private(set) var isShown = false
    static let height: CGFloat = 22
    private static let pad = Tokens.Space.x2
    private static let gap = Tokens.Space.x1 + 2

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = Tokens.Radius.control
        layer?.cornerCurve = .continuous
        layer?.borderWidth = Tokens.Metric.hairline
        layer?.shadowOpacity = 1
        layer?.shadowRadius = 6
        nameLabel.lineBreakMode = .byTruncatingTail
        [nameLabel, keyLabel].forEach(addSubview)
        setAccessibilityElement(false)
        alphaValue = 0
        isHidden = true
        refreshColors()
    }

    required init?(coder: NSCoder) { fatalError() }
    nonisolated override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func set(name: String, shortcut: String?) {
        nameLabel.stringValue = name
        keyLabel.stringValue = shortcut ?? ""
        keyLabel.isHidden = shortcut == nil
        needsLayout = true
    }

    /// As wide as the name and its key, never wider than a short name's worth.
    var size: NSSize {
        let name = min(ceil(nameLabel.inkWidth), Self.widest)
        let key = keyLabel.isHidden ? 0 : Self.gap + ceil(keyLabel.inkWidth)
        return NSSize(width: Self.pad * 2 + name + key, height: Self.height)
    }
    private static let widest: CGFloat = 180

    /// `frame` in its superview; the shadow falls straight down from it.
    func place(_ frame: NSRect) {
        Tokens.Motion.withoutAnimation {
            self.frame = frame
            layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: Tokens.Radius.control, cornerHeight: Tokens.Radius.control, transform: nil)
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let keyWidth = keyLabel.isHidden ? 0 : ceil(keyLabel.inkWidth)
        let nameWidth = max(0, bounds.width - Self.pad * 2 - (keyLabel.isHidden ? 0 : Self.gap + keyWidth))
        nameLabel.frame = NSRect(x: Self.pad - Label.inset, y: nameLabel.centeredY(in: bounds.height), width: nameWidth + Label.inset * 2, height: nameLabel.lineHeight)
        keyLabel.frame = NSRect(x: bounds.width - Self.pad - keyWidth - Label.inset, y: keyLabel.centeredY(in: bounds.height),
                                width: keyWidth + Label.inset * 2, height: keyLabel.lineHeight)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshColors()
    }

    private func refreshColors() {
        Tokens.Motion.withoutAnimation {
            layer?.backgroundColor = cgColor(Tokens.Color.panelBackground)
            layer?.borderColor = cgColor(Tokens.Color.panelEdge)
            layer?.shadowColor = cgColor(Tokens.Color.panelShadow)
            layer?.shadowOffset = CGSize(width: 0, height: isFlipped ? 2 : -2)
        }
    }

    /// In with a quick fade, out quicker, as a panel shows and goes (`Motion.enter`, `exit`); at once with Reduce
    /// Motion.
    func show(_ shown: Bool) {
        guard shown != isShown else { return }
        isShown = shown
        if shown { isHidden = false; refreshColors() }
        guard !Tokens.Motion.reduceMotion, window != nil else {
            alphaValue = shown ? 1 : 0
            isHidden = !shown
            return
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = shown ? Tokens.Motion.enter : Tokens.Motion.exit
            context.timingFunction = Tokens.Motion.easeOut
            animator().alphaValue = shown ? 1 : 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.isShown else { return }
                self.isHidden = true
            }
        })
    }
}
