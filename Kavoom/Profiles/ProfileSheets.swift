import AppKit

extension ProfileInfo {
    /// Its name as shown. The first profile is "Default" until it's given a name of its own.
    var displayName: String {
        name ?? String(localized: "Default", comment: "The name of the first profile, which holds what Kavoom kept before there were profiles, until it's renamed.")
    }
}

extension Library {
    /// A profile's color: the one chosen for it, else the one its place in the list gives it.
    func color(of profile: ProfileInfo) -> SpaceColor {
        if let color = profile.color { return color }
        let colors = SpaceColor.allCases.filter { !$0.isNeutral }
        return colors[(profiles.firstIndex { $0.id == profile.id } ?? 0) % colors.count]
    }

    /// A profile's colors as a space's, so its tile is painted as a space's is: its look, else its color alone. A
    /// profile saved before looks is its color alone, just as it was.
    func look(of profile: ProfileInfo) -> SpaceInfo {
        var space = SpaceInfo(name: profile.displayName, color: color(of: profile))
        profile.look?.apply(to: &space)
        return space
    }
}

extension ProfileLook {
    /// The colors a space has, as the space editor leaves them.
    init(_ space: SpaceInfo) {
        self.init(color: space.color, hue: space.hue, tint: space.tint, brightness: space.brightness, hue2: space.hue2,
                  tint2: space.tint2, brightness2: space.brightness2, angle: space.angle, translucency: space.translucency,
                  grain: space.grain, followsMac: space.followsMac, lightDepth: space.lightDepth, lightDepth2: space.lightDepth2)
    }

    func apply(to space: inout SpaceInfo) {
        space.color = color
        space.hue = hue
        space.intensity = nil
        space.tint = tint
        space.brightness = brightness
        space.hue2 = hue2
        space.intensity2 = nil
        space.tint2 = tint2
        space.brightness2 = brightness2
        space.followsMac = followsMac
        space.lightDepth = lightDepth
        space.lightDepth2 = lightDepth2
        space.angle = angle
        space.translucency = translucency
        space.grain = grain
    }
}

/// A profile's picture: a small copy of the one chosen, in a folder of its own, kept as a space's background is
/// (`SpaceBackground`). Its tile shows it in place of its color and letter.
nonisolated enum ProfilePicture {
    /// Not made until a picture is kept in it.
    static var folder: URL { Paths.support.appendingPathComponent("ProfilePictures", isDirectory: true) }
    /// Copies `source` in, its shorter side `side` pixels (never enlarged), so it fills a square. Returns the stored
    /// name; nil if it can't be read as a picture.
    static func store(_ source: URL, in folder: URL = folder) -> String? {
        SpaceBackground.store(source, for: UUID(), screen: CGSize(width: side, height: side), in: folder)
    }

    /// The shorter side of a picture kept: a tile, or the swatch that chooses it, on a Retina screen, with room to spare.
    static let side: CGFloat = 256

    static func isKept(_ name: String, in folder: URL = folder) -> Bool { SpaceBackground.isKept(name, in: folder) }
    static func remove(_ name: String?, in folder: URL = folder) { SpaceBackground.remove(name, in: folder) }
    static func prune(keeping names: Set<String>) { SpaceBackground.prune(keeping: names, in: folder) }

    /// The picture at `side` pixels, for the swatch that chooses it.
    static func thumbnail(_ name: String?, side: Int, in folder: URL = folder) -> CGImage? {
        guard let name, isKept(name, in: folder) else { return nil }
        return SpaceBackground.thumbnail(name, side: side, in: folder)
    }

    /// Read once for every tile: a new picture always has a new name.
    @MainActor private static var tiles: [String: CGImage] = [:]

    /// The picture at a tile's size, or nil for a profile without one (or whose file is gone).
    @MainActor static func tileImage(_ name: String?) -> CGImage? {
        guard let name, isKept(name) else { return nil }
        if let known = tiles[name] { return known }
        let image = thumbnail(name, side: 64)
        tiles[name] = image
        return image
    }
}

/// Edits one profile in a popover from its Edit… button in Settings › Profiles, as a space is edited
/// (`SpaceEditorPanel`): its name, with its tile where a space shows its icon, and its colors with the space editor's
/// own swatches and wheel (`SpaceLookEditor`), so a profile's color is chosen just as a space's is. Where a space has
/// its background, a profile has its picture, shown on its tile. Effects are left out: a gradient's direction,
/// see-through and grain shape a window's frame and glass, and a profile has only its tile. Everything is kept as you
/// go; Return, Esc or a click outside closes it, and one ⌘Z puts back what it changed.
final class ProfileEditorPanel: FloatingPanelView, NSTextFieldDelegate {
    override var replacesExtensionPopup: Bool { true }
    let profileID: UUID
    /// Made a moment ago with New Profile: it chooses which extensions it starts with, and Esc before anything's
    /// changed takes it away again, since making a profile can't be undone.
    private let isNew: Bool
    /// The name in the app's voice, on a soft field, as a space's editor has it.
    private let nameField = PlainTextField(font: Tokens.Font.voice(20), placeholder: String(localized: "Name this profile", comment: "Placeholder of the name field in a profile's editor."))
    private let nameBackground = ColorView(color: Tokens.Color.fieldFill)
    /// The profile's tile at the start of its name, where a space's editor has its icon: it shows the colors and the
    /// picture as they're chosen.
    private let tile = NSImageView()
    let editor: SpaceLookEditor
    /// What Default goes back to: the profile's own color.
    private let defaultColor: SpaceColor
    /// A new profile's extensions, under a hairline as a space's Profile is: none, or the ones another profile has.
    private let startLine = ColorView(color: Tokens.Color.separator)
    private let startLabel = SpaceLookEditor.rowLabel(String(localized: "Extensions", comment: "Label in the editor of a profile just made with New Profile: which extensions it starts with."))
    private let startButton = DropdownButton()
    /// The profiles a new one can take its extensions from, as its menu lists them after Start Empty.
    private let seeds: [UUID]
    /// The profile as it was when the editor opened, for ⌘Z.
    private let before: ProfileInfo
    private var edited = false
    /// While the panel that picks a picture is up, clicks and keys are that panel's: the editor stays as it is under it.
    private var isAsking = false
    private var cancelled = false
    private var isClosed = false
    private var monitor: Any?
    /// True when it hangs down from the button that opened it; false when there was no room and it rises from it.
    private var hangsBelow = true
    static let width = SpaceEditorPanel.width

    /// `dark`: whether the window looks dark right now, for where colors that follow the Mac show on the wheel.
    init(profileID: UUID, isNew: Bool = false, dark: Bool) {
        let library = Library.shared
        let profile = library.directory.profile(profileID) ?? ProfileInfo(id: profileID)
        self.profileID = profileID
        self.isNew = isNew
        before = profile
        defaultColor = library.color(of: profile)
        editor = Self.lookEditor(for: profile, defaultColor: defaultColor, dark: dark)
        // Only profiles with extensions to give: Same as one with none would be Start Empty again.
        seeds = isNew ? library.profiles.filter { $0.id != profileID && !Profiles.shared.profile($0.id).installs.installedIDs.isEmpty }.map(\.id) : []
        super.init(frame: .zero)
        radius = Tokens.Radius.panel
        nameField.stringValue = profile.displayName
        nameField.delegate = self
        nameBackground.wantsLayer = true
        nameBackground.layer?.cornerCurve = .continuous
        nameBackground.layer?.cornerRadius = Tokens.Radius.row
        tile.imageScaling = .scaleProportionallyUpOrDown
        // It only shows what the name and the swatches say.
        tile.setAccessibilityElement(false)
        [nameBackground, tile, nameField, editor].forEach { addSubview($0) }
        if !seeds.isEmpty {
            startButton.options = [DropdownButton.Option(title: String(localized: "Start Empty", comment: "Choice in the editor of a profile just made with New Profile: it starts with no extensions."))]
                + seeds.map { id in
                    let name = library.directory.profile(id)?.displayName ?? ""
                    return DropdownButton.Option(title: String(localized: "Same as \(name)", comment: "Choice in the editor of a profile just made with New Profile: it starts with the extensions another profile has. The placeholder is that profile's name."))
                }
            startButton.selectedIndex = 0
            startButton.onSelect = { [weak self] _ in self?.edited = true }
            // What starting with another's extensions brings, said where it's chosen, as a space's Profile says what
            // sharing one means.
            let note = String(localized: "Extensions are added fresh. Nothing they’ve stored in another profile comes along.", comment: "Tooltip of the Extensions row in the editor of a profile just made with New Profile, where it chooses which extensions it starts with.")
            startLabel.toolTip = note
            startButton.toolTip = note
            startButton.setAccessibilityLabel(startLabel.stringValue)
            [startLine, startLabel, startButton].forEach { addSubview($0) }
        }
        let swatch = editor.backgroundSwatch
        swatch.onClick = { [weak self, weak swatch] event in
            guard let self else { return }
            if swatch?.hitsBadge(event) == true { self.removePicture() } else { self.choosePicture() }
        }
        swatch.onRemove = { [weak self] in self?.removePicture() }
        editor.onPreview = { [weak self] look in self?.refreshTile(showing: look) }
        editor.onCommit = { [weak self] look in self?.save(look) }
        editor.onResize = { [weak self] in
            self?.layoutContent()
            self?.resizeToFit()
        }
        onLayout = { [weak self] in self?.layoutContent() }
        refreshPicture()
        refreshTile()
    }

    required init?(coder: NSCoder) { fatalError() }

    /// The space editor's swatches and wheel for a profile's colors, without Effects; its picture takes the
    /// background's swatch.
    static func lookEditor(for profile: ProfileInfo, defaultColor: SpaceColor, dark: Bool) -> SpaceLookEditor {
        let editor = SpaceLookEditor(space: Library.shared.look(of: profile), defaultColor: defaultColor, dark: dark, effects: false)
        editor.setAccessibilityElement(true)
        editor.setAccessibilityRole(.group)
        editor.setAccessibilityLabel(String(localized: "Color", comment: "Label of the row of colors in a profile's editor."))
        editor.backgroundSwatch.title = String(localized: "Picture", comment: "Tooltip and accessibility label of the last swatch in a profile's editor: chooses a picture its tile shows in place of its color.")
        return editor
    }

    /// The colors as they're saved: no look of its own while they're the Default's.
    static func savedLook(_ shown: SpaceInfo, defaultColor: SpaceColor) -> ProfileLook? {
        shown.hasDefaultColors(defaultColor) ? nil : ProfileLook(shown)
    }

    /// What typing `typed` renames `profile` to, or nil when its name stays as it is. Nothing typed, or the name it
    /// has now, keeps it, as a space's does; a new name another profile goes by (`taken`) gets a number after it, so
    /// two never read alike; and the first profile, opened with the name it's shown by (`opened`) and left with it,
    /// keeps following your language.
    static func renamed(_ profile: ProfileInfo, to typed: String, taken: [String], opened: ProfileInfo? = nil) -> ProfileInfo? {
        let trimmed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        // Its own name left as it was is no change, even where another profile shares it (two restored ones, or
        // names the old sheet let alike): opening and closing the editor never renumbers it.
        guard !trimmed.isEmpty, trimmed != profile.displayName else { return nil }
        let name = ProfileDirectory.freshName(trimmed, taken: taken)
        let opened = opened ?? profile
        var renamed = profile
        renamed.name = opened.name == nil && name == opened.displayName ? nil : name
        return renamed == profile ? nil : renamed
    }

    // MARK: Layout

    /// A panel's padding, and its name a row tall, as in a space's editor.
    private let pad = Tokens.Space.x3
    private let nameHeight = Tokens.Metric.rowHeight

    /// The line over Extensions and the row itself, with the space around the line: only for a new profile, and only
    /// while another has extensions to start with.
    private var startRowHeight: CGFloat {
        seeds.isEmpty ? 0 : Tokens.Space.x3 + Tokens.Metric.hairline + Tokens.Space.x3 + Tokens.Page.controlHeight
    }

    var contentHeight: CGFloat {
        pad + nameHeight + Tokens.Space.x3 + editor.preferredHeight - editor.trailingAir + startRowHeight + pad
    }

    private func layoutContent() {
        let width = bounds.width - pad * 2
        nameBackground.frame = NSRect(x: pad, y: pad, width: width, height: nameHeight)
        let side = Tokens.Metric.favicon
        tile.frame = NSRect(x: pad + (nameHeight - side) / 2, y: pad + (nameHeight - side) / 2, width: side, height: side)
        let fh = ceil(nameField.intrinsicContentSize.height)
        let textX = pad + nameHeight
        nameField.frame = NSRect(x: textX, y: pad + (nameHeight - fh) / 2, width: pad + width - textX - Tokens.Space.x2, height: fh)
        let below = pad + nameHeight + Tokens.Space.x3
        editor.frame = NSRect(x: pad, y: below, width: width, height: editor.preferredHeight)
        guard !seeds.isEmpty else { return }
        let lineY = below + editor.preferredHeight - editor.trailingAir + Tokens.Space.x3
        startLine.frame = NSRect(x: pad, y: lineY, width: width, height: Tokens.Metric.hairline)
        let rowY = lineY + Tokens.Metric.hairline + Tokens.Space.x3, rowH = Tokens.Page.controlHeight
        let labelWidth = startLabel.textWidth
        startLabel.frame = NSRect(x: pad, y: rowY + startLabel.centeredY(in: rowH), width: labelWidth, height: startLabel.lineHeight)
        let menuWidth = min(startButton.intrinsicContentSize.width, width - labelWidth)
        startButton.frame = NSRect(x: pad + width - menuWidth, y: rowY, width: menuWidth, height: rowH)
    }

    /// The panel grows or shrinks as Custom opens and folds, keeping the edge nearest the button that opened it.
    private func resizeToFit() { resize(toHeight: contentHeight, hangsBelow: hangsBelow) }

    /// Dropping from the Edit… button that opened it, its right edge on the button's, as a space's editor does in
    /// Settings.
    func show(in host: NSView, below anchor: NSView) {
        hangsBelow = drop(from: anchor, in: host, size: NSSize(width: Self.width, height: contentHeight))
        present(arrival: .instant)
        window?.makeFirstResponder(nameField)
        // The caret at the end: you came to change the color as often as the name. The name a new one was given is
        // selected instead, so typing replaces it.
        if let text = nameField.currentEditor() {
            let length = nameField.stringValue.utf16.count
            text.selectedRange = isNew ? NSRange(location: 0, length: length) : NSRange(location: length, length: 0)
        }
        startMonitoring()
    }

    private func startMonitoring() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
            guard let self else { return event }
            // The Extensions menu, and the panel that picks a picture, sit outside the editor: a click or key there is
            // theirs.
            if MenuPanel.current != nil || self.isAsking { return event }
            if event.type == .keyDown {
                // Esc in another window is that window's; mid-word in a Chinese or Japanese input method, it belongs
                // to the input method.
                if event.keyCode == 53, event.window === self.window,
                   (self.window?.firstResponder as? NSTextView)?.hasMarkedText() != true {
                    self.cancel()
                    return nil
                }
                return event
            }
            if event.window === self.window, !self.bounds.contains(self.convert(event.locationInWindow, from: nil)) {
                // A press on the profile's Edit… begins a click that would open it again: remembered, so that click
                // leaves it closed (`toggle`).
                ProfileEditorPanel.closedByPress = (profileID: self.profileID, press: event.timestamp)
                self.close()
            }
            return event
        }
    }

    // MARK: Changing it

    /// The name as it's typed, kept at once, as a space's is.
    private func commitName() {
        let library = Library.shared
        guard let profile = library.directory.profile(profileID),
              let renamed = Self.renamed(profile, to: nameField.stringValue, taken: library.profiles.filter { $0.id != profileID }.map(\.displayName), opened: before)
        else { return }
        library.updateProfile(profileID, name: renamed.name, color: renamed.color, look: renamed.look, picture: renamed.picture)
        edited = true
        refreshTile()
    }

    /// Colors picked or let go of, kept at once with the name and picture the profile has now: another window may
    /// have changed those meanwhile.
    private func save(_ shown: SpaceInfo) {
        let library = Library.shared
        let look = Self.savedLook(shown, defaultColor: defaultColor)
        guard let profile = library.directory.profile(profileID), look != profile.look else { refreshTile(); return }
        library.updateProfile(profileID, name: profile.name, color: defaultColor, look: look, picture: profile.picture)
        edited = true
        refreshTile()
    }

    /// Its tile as the profile has it, or with `look` while the colors are dragged; a picture shows whatever the colors.
    private func refreshTile(showing look: SpaceInfo? = nil) {
        var profile = Library.shared.directory.profile(profileID) ?? before
        if let look {
            profile.color = defaultColor
            profile.look = Self.savedLook(look, defaultColor: defaultColor)
        }
        tile.image = ProfileSheets.tile(for: profile)
    }

    private func refreshPicture() {
        let picture = (Library.shared.directory.profile(profileID) ?? before).picture
        editor.backgroundSwatch.image = ProfilePicture.thumbnail(picture, side: 96)
    }

    /// Gives profile `id` the picture `name` (nil: none), with what else it has now. The one it replaces stays on
    /// disk for ⌘Z until Kavoom next starts (`Library.updateProfile`).
    private static func setPicture(_ name: String?, of id: UUID) {
        let profile = Library.shared.directory.profile(id)
        Library.shared.updateProfile(id, name: profile?.name, color: profile?.color, look: profile?.look, picture: name)
    }

    private func pictureChanged() {
        edited = true
        refreshPicture()
        refreshTile()
    }

    private func removePicture() {
        guard Library.shared.directory.profile(profileID)?.picture != nil else { return }
        Self.setPicture(nil, of: profileID)
        pictureChanged()
    }

    /// Any picture, copied in small, as a space's background is chosen, and shown at once.
    private func choosePicture() {
        guard !isAsking, let window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = String(localized: "Choose", comment: "Button of the panel that picks a picture for a space's empty page.")
        panel.message = String(localized: "Choose a picture for this profile.", comment: "Message of the panel that picks a picture for a profile, from the last swatch in its editor.")
        isAsking = true
        let id = profileID
        panel.beginSheetModal(for: window) { [weak self] response in
            self?.isAsking = false
            guard response == .OK, let url = panel.url else { return }
            DispatchQueue.global(qos: .userInitiated).async {
                let name = ProfilePicture.store(url)
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        // Not a picture after all: the profile stays as it was.
                        guard let name else { NSSound.beep(); return }
                        // Kept even if the editor closed meanwhile: it was chosen for the profile.
                        ProfileEditorPanel.setPicture(name, of: id)
                        self?.pictureChanged()
                    }
                }
            }
        }
    }

    /// A new profile gets the extensions another has: on or off as there, allowed what they are there and on the same
    /// sites, with nothing they stored.
    private static func copyExtensions(from source: UUID, to target: UUID) {
        let from = Profiles.shared.profile(source).installs, to = Profiles.shared.profile(target).installs
        for id in from.installedIDs {
            guard let state = from.state(id) else { continue }
            to.save(state.carried(enabled: state.enabled), for: id)
        }
    }

    /// Settled as the editor closes, so changing your mind in the menu never leaves another profile's extensions behind.
    private func startWithChosenExtensions() {
        let index = startButton.selectedIndex - 1
        guard isNew, seeds.indices.contains(index), Library.shared.directory.profile(profileID) != nil else { return }
        Self.copyExtensions(from: seeds[index], to: profileID)
    }

    // MARK: Closing

    /// Esc: closes. A profile just made goes away again, unless you've already named it, colored it or chosen its
    /// extensions: that work is kept, as Return or a click outside keeps it.
    func cancel() {
        guard isNew, !edited else { close(); return }
        cancelled = true
        close()
        // Nothing is in it yet, and making a profile can't be undone.
        let id = profileID
        Task { await Profiles.shared.remove(id) }
    }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if !cancelled {
            commitName()
            startWithChosenExtensions()
        }
        // One ⌘Z for everything changed, as a space's editor registers. Making a profile isn't undone, so neither is
        // what was chosen for it while it was new.
        if edited, !cancelled, !isNew, let after = Library.shared.directory.profile(profileID), after != before {
            BrowserWindowController.undoTarget?.recordProfileUndo(String(localized: "Edit Profile", comment: "Undo action name, shown in Edit › Undo."), restoring: before, redo: after)
        }
        window?.makeFirstResponder(nil)
        dismiss(instantly: true)
        if Self.current === self { Self.current = nil }
    }

    func controlTextDidChange(_ obj: Notification) { commitName() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.insertNewline(_:)) {
            close()
            return true
        }
        if selector == #selector(NSResponder.cancelOperation(_:)) {
            cancel()
            return true
        }
        return false
    }

    static weak var current: ProfileEditorPanel?

    /// The profile whose editor a press away from it closed last, and when that press began.
    private static var closedByPress: (profileID: UUID, press: TimeInterval)?

    /// A profile's Edit…: opens its editor under the button, or closes it when it's open, as a space's Edit… does. The
    /// click whose press just closed this profile's editor leaves it closed.
    static func toggle(_ id: UUID, below anchor: InteractiveView, in host: NSView, isNew: Bool = false) {
        if let current {
            let same = current.profileID == id
            current.close()
            if same { return }
        } else if let closed = closedByPress, closed.profileID == id, closed.press == anchor.currentPress?.timestamp {
            return
        }
        SpaceEditorPanel.current?.close()
        let panel = ProfileEditorPanel(profileID: id, isNew: isNew, dark: host.effectiveAppearance.isDark)
        current = panel
        panel.show(in: host, below: anchor)
    }

    /// New Profile: one made at once, as New Space makes a space, called by its number and in the next color no
    /// profile has. Its editor then opens under its row (`isNew`), to name it.
    @discardableResult
    static func makeProfile() -> ProfileInfo {
        let library = Library.shared
        let taken = Set(library.profiles.map { $0.displayName.lowercased() })
        let numbered = { (n: Int) in String(localized: "Profile \(n)", comment: "The name of a profile just made with New Profile in Settings › Profiles: its number. People rename it in the editor that opens with it.") }
        var n = library.profiles.count + 1
        while taken.contains(numbered(n).lowercased()) { n += 1 }
        let color = SpaceColor.next(unused: library.profiles.map { library.color(of: $0) }, fallback: SpaceColor.allCases.filter { !$0.isNeutral })
        return library.addProfile(name: numbered(n), color: color)
    }

    #if DEBUG
    /// For the debug bridge: Custom, as a click on its swatch; a name typed; a picture as if chosen, or taken away; a
    /// new profile's choice of extensions.
    func debugToggleCustom() { editor.toggleCustom() }
    func debugType(_ name: String) {
        nameField.stringValue = name
        commitName()
    }
    func debugUsePicture(_ url: URL) {
        guard let name = ProfilePicture.store(url) else { return }
        Self.setPicture(name, of: profileID)
        pictureChanged()
    }
    func debugRemovePicture() { removePicture() }
    func debugStart(_ index: Int) {
        guard startButton.options.indices.contains(index) else { return }
        startButton.selectedIndex = index
        edited = true
    }
    #endif
}

/// The profiles as a dropdown's choices, wherever one is chosen: Settings, a space's editor, Import,
/// adding an extension.
enum ProfileChoice {
    /// Fills a dropdown with the profiles, each with its tile, and selects one. Returns their IDs in the order
    /// shown: the choice is read back from these, not from the list as it is later, which may have changed while
    /// the menu was open.
    @discardableResult
    static func fill(_ button: DropdownButton, selected: UUID) -> [UUID] {
        let profiles = Library.shared.profiles
        button.options = options(profiles)
        button.selectedIndex = profiles.firstIndex { $0.id == selected } ?? 0
        return profiles.map(\.id)
    }

    static func options(_ profiles: [ProfileInfo] = Library.shared.profiles) -> [DropdownButton.Option] {
        profiles.map { DropdownButton.Option(title: $0.displayName, image: ProfileSheets.tile(for: $0)) }
    }

    /// What a profile's dropdown is called, for VoiceOver, where no label stands beside it.
    static var label: String { String(localized: "Profile", comment: "What VoiceOver calls a menu that chooses a profile, and the label before that choice in a space's editor.") }

    /// What being on a profile means, in a line under a space's choice of one: enough to choose without a trip to
    /// Settings. Spaces aren't Chrome's profiles: a sign-in in one space is there in the others on its profile (#201).
    static var spaceNote: String {
        String(localized: "Spaces on the same profile share sign-ins, history and extensions. Use another profile to keep them apart.",
               comment: "Tooltip of the Profile row in a space's editor, which also opens for a new space: what being on the same profile means.")
    }

    /// The item at the end of a space's Profile menu: a profile of its own for the space, named after it, in one step.
    static var newForSpace: String {
        String(localized: "New Profile", comment: "Item at the end of the Profile menu in a space's editor: makes a profile named after the space and puts the space on it, in one step.")
    }
}

extension ProfileDirectory {
    /// The profile's name beside a space where spaces are listed (the sidebar's header, the space switcher, a
    /// space's menu): only once there's more than one profile. With one, nothing speaks of profiles. Nor when it's
    /// called what the space is (`spaceName`), as one New Profile made for it is: "Work … Work" says nothing more.
    func shownName(ofSpace id: UUID, spaceName: String) -> String? {
        guard all.count > 1, let name = profile(profileID(ofSpace: id))?.displayName else { return nil }
        let trimmed = { (s: String) in s.trimmingCharacters(in: .whitespacesAndNewlines) }
        return trimmed(name).caseInsensitiveCompare(trimmed(spaceName)) == .orderedSame ? nil : name
    }
}

/// A profile's tile, and the sheets that remove a profile or ask before pages change profile, wherever they're asked
/// for. Its name and colors change in its editor (`ProfileEditorPanel`).
enum ProfileSheets {
    /// The profile's color with its first letter, the size of the picture on a row.
    /// Its picture, if it has one; else its look, painted as a space's tile is.
    static func tile(for profile: ProfileInfo) -> NSImage {
        if let picture = ProfilePicture.tileImage(profile.picture) { return tile(picture: picture) }
        return SpaceSettingsRow.tile(name: profile.displayName, swatch: Library.shared.look(of: profile).swatch, icon: nil)
    }

    /// A picture filling the tile's rounded square, edged as a color's tile is.
    private static func tile(picture: CGImage) -> NSImage {
        let side = Tokens.Metric.favicon
        return NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            let radius = Tokens.Radius.control
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).addClip()
            // Filling the square, its middle kept.
            let scale = max(rect.width / CGFloat(picture.width), rect.height / CGFloat(picture.height))
            let size = CGSize(width: CGFloat(picture.width) * scale, height: CGFloat(picture.height) * scale)
            NSGraphicsContext.current?.cgContext.draw(picture, in: CGRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2,
                                                                          width: size.width, height: size.height))
            NSGraphicsContext.restoreGraphicsState()
            Tokens.Color.keyCapEdge.setStroke()
            let half = Tokens.Metric.hairline / 4
            let edge = NSBezierPath(roundedRect: rect.insetBy(dx: half, dy: half), xRadius: radius - half, yRadius: radius - half)
            edge.lineWidth = Tokens.Metric.hairline / 2
            edge.stroke()
            return true
        }
    }

    /// With more than one profile, added to what a sheet says before clearing one profile's cache or cookies: whose
    /// they are.
    static func onlyNote(_ profile: UUID?) -> String? {
        guard let profile, Library.shared.hasManyProfiles, let info = Library.shared.directory.profile(profile) else { return nil }
        return String(localized: "Only in \(info.displayName); other profiles aren’t changed.", comment: "Added to the message of a sheet that asks before clearing the cache or cookies, when there's more than one profile. The placeholder is the profile's name.")
    }

    /// Whether a page that moves to a space on `target` is rebuilt there, losing what it held that wasn't saved:
    /// one that's loaded, in another profile. A private page keeps its window's own store wherever it goes, and
    /// one that isn't loaded has nothing to lose.
    static func isRebuilt(isPrivate: Bool, isLoaded: Bool, in profile: UUID, movingTo target: UUID) -> Bool {
        !isPrivate && isLoaded && profile != target
    }

    /// Asks, over `host`, before pages that are loaded move to a space on another profile, where they're rebuilt
    /// with that profile's sign-ins and extensions. `move` runs at once when none of them would change profile.
    static func confirmCrossing(_ tabs: [Tab], to spaceID: UUID, in host: NSView, cancelled: @escaping () -> Void = {}, then move: @escaping () -> Void) {
        let target = Library.shared.profileID(ofSpace: spaceID)
        let crossing = tabs.filter { isRebuilt(isPrivate: $0.isPrivate, isLoaded: $0.webView != nil, in: $0.profile.id, movingTo: target) }
        guard !crossing.isEmpty, let space = Library.shared.space(spaceID), let profile = Library.shared.directory.profile(target) else { move(); return }
        let one = crossing.count == 1
        ConfirmSheet.show(in: host,
                          title: one ? String(localized: "Move this tab to \(space.name)?", comment: "Title of the sheet that asks before a tab moves to a space on another profile. The placeholder is the space's name.")
                                     : String(localized: "Move these tabs to \(space.name)?", comment: "Title of the sheet that asks before several tabs move to a space on another profile. The placeholder is the space's name."),
                          message: one ? String(localized: "\(space.name) is on \(profile.displayName), a profile with its own sign-ins and extensions. The page reloads there and keeps its back and forward history.", comment: "Message of the sheet that asks before a tab moves to a space on another profile. First the space's name, then the profile's.")
                                       : String(localized: "\(space.name) is on \(profile.displayName), a profile with its own sign-ins and extensions. The pages reload there and keep their back and forward history.", comment: "Message of the sheet that asks before several tabs move to a space on another profile. First the space's name, then the profile's."),
                          confirmTitle: String(localized: "Move and Reload", comment: "Button of the sheet that asks before tabs move to a space on another profile.")) { confirmed in
            if confirmed { move() } else { cancelled() }
        }
    }

    /// Removing a profile deletes wallets and sign-ins for good, so it asks you to type its name: a click alone
    /// can't do it.
    static func confirmDelete(_ id: UUID, in host: NSView) {
        let library = Library.shared
        guard let profile = library.directory.profile(id), !profile.isDefault else { return }
        let name = profile.displayName
        // Not while something is still being brought into it (an import, an extension): that would be erased half
        // written.
        let tellInUse = { [weak host] in
            guard let host else { return }
            ConfirmSheet.notice(in: host, title: String(localized: "\(name) can’t be deleted yet", comment: "Title of the sheet shown instead of the one that deletes a profile, while an import or an extension is still going into that profile. The placeholder is the profile's name."),
                                message: String(localized: "Something is still being added to it, such as an import or an extension. Try again when that’s done.", comment: "Message of the sheet shown instead of the one that deletes a profile, while an import or an extension is still going into that profile."))
        }
        if Profiles.shared.removalBlock(id) == .inUse { tellInUse(); return }
        let typed = FilledField(placeholder: name)
        // What goes, what moves, what stays, and last that it's for good.
        var message = String(localized: "Its sign-ins, history, favorites and extensions are deleted, with everything the extensions hold, wallets included.",
                             comment: "Message of the sheet that deletes a profile. More sentences may follow.")
        if !library.spaces(in: id).isEmpty {
            let first = library.profiles[0].displayName
            message = Words.sentences(message, String(localized: "Its spaces move to \(first).", comment: "Added to the message of the sheet that deletes a profile, when the profile has spaces. The placeholder is the first profile's name."))
        }
        message = Words.sentences(message, String(localized: "Saved passwords stay.", comment: "Added to the message of the sheet that deletes a profile: the passwords Kavoom saved, which every profile shares, aren't deleted with it."))
        message = Words.sentences(message, String(localized: "Write down any recovery phrases first. This can’t be undone.", comment: "Ends the message of the sheet that deletes a profile: a wallet extension's recovery phrase is the only way back to it."))
        let rows = [
            FormSheet.Row.note(String(localized: "Type \(name) to confirm", comment: "Over the field in the sheet that deletes a profile. The placeholder is the profile's name."),
                               selectable: true),
            FormSheet.Row(label: nil, view: typed),
        ]
        let sheet = FormSheet.show(in: host, title: String(localized: "Delete \(name)?", comment: "Title of the sheet that deletes a profile. The placeholder is the profile's name."),
                       symbol: "exclamationmark.triangle", message: message, rows: rows,
                       confirmTitle: String(localized: "Delete Profile", comment: "Button of the sheet that deletes a profile, and tooltip of the trash button on a profile's row in Settings › Profiles."),
                       destructive: true,
                       canConfirm: { [weak typed] in typed?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(name) == .orderedSame }) { confirmed in
            guard confirmed else { return }
            Task {
                // An import begun while the question was open: nothing is removed, and it says so.
                if await !Profiles.shared.remove(id), Profiles.shared.removalBlock(id) == .inUse { tellInUse() }
            }
        }
        sheet.isTitleSelectable = true
    }
}
