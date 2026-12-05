import AppKit
import QuickLookThumbnailing
import UniformTypeIdentifiers

/// One download, a row in the panel's list: the file's icon or a picture of it, its name, progress or size in quiet
/// text, and its buttons at the trailing end. Rows take the one row look (`applyRowStyle`).
final class DownloadRowView: InteractiveView, NSDraggingSource {
    private let icon = NSImageView()
    private let name = Label("", font: Tokens.Font.body(), color: Tokens.Color.textPrimary)
    private let status = Label("", font: Tokens.Font.small(), color: Tokens.Color.textSecondary)
    private let bar = ColorView(color: Tokens.Color.fieldFill)
    private let fill = ColorView(color: Tokens.Color.accent)
    let actionButton = IconButton(symbol: "magnifyingglass", size: .compact, toolTip: String(localized: "Show in Finder", comment: "Tooltip of a download's button in the downloads panel: shows the file in Finder."))
    /// Pause or resume, beside Cancel, while a download is under way or paused.
    let pauseButton = IconButton(symbol: "pause", size: .compact, toolTip: String(localized: "Pause", comment: "Tooltip of a download's button in the downloads panel: pauses the download."))
    /// What the trailing button does for this download: Show in Finder, Cancel, Try Again…
    var onAction: (() -> Void)?
    private(set) var item: DownloadItem?
    /// The newest download, finished in the last few minutes: the one you're looking for. Its status says so, in
    /// the space's accent; nothing else about the row changes.
    var isNewest = false
    private var isFresh: Bool {
        guard isNewest, let item, item.state == .finished, !item.fileIsMissing else { return false }
        return Date().timeIntervalSince(item.started) < 5 * 60
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        layer?.cornerRadius = Tokens.Radius.row
        layer?.cornerCurve = .continuous
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.wantsLayer = true
        icon.layer?.cornerRadius = Tokens.Radius.small
        icon.layer?.cornerCurve = .continuous
        icon.layer?.masksToBounds = true
        name.lineBreakMode = .byTruncatingMiddle
        bar.wantsLayer = true
        bar.layer?.cornerRadius = Self.barHeight / 2
        fill.wantsLayer = true
        fill.layer?.cornerRadius = Self.barHeight / 2
        bar.addSubview(fill)
        content.wantsLayer = true
        [icon, name, status, bar, actionButton, pauseButton].forEach { content.addSubview($0) }
        deleteButton.isHidden = true
        deleteButton.onClick = { [weak self] _ in self?.remove() }
        addSubview(deleteButton)
        addSubview(content)
        // Tabbing onto the row brings its button out, so the keyboard reaches it as the pointer does.
        keyboardFocusChanged = { [weak self] _ in self?.refreshAction() }
        actionButton.onClick = { [weak self] _ in self?.onAction?() }
        actionButton.keyboardFocusChanged = { [weak self] _ in self?.refreshAction() }
        // A finished file drags out of the list, into Finder, Mail or any app, like a file in Finder.
        onDragStart = { [weak self] event in
            guard let self, let item = self.item, item.state == .finished, let url = item.destination,
                  FileManager.default.fileExists(atPath: url.path) else { return false }
            let dragItem = NSDraggingItem(pasteboardWriter: url as NSURL)
            let image = NSWorkspace.shared.icon(forFile: url.path)
            dragItem.setDraggingFrame(self.icon.frame, contents: image)
            self.beginDraggingSession(with: [dragItem], event: event, source: self)
            return true
        }
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? [.copy, .link, .generic] : []
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Previews made for finished files, by path, so reopening the panel doesn't make them again.
    private static var thumbnails: [String: NSImage] = [:]

    /// "3.7 of 9 MB": the unit once when both share it, so it fits beside the buttons.
    static func progress(_ done: Int64, of total: Int64, _ formatter: ByteCountFormatter) -> String {
        let a = formatter.string(fromByteCount: done), b = formatter.string(fromByteCount: total)
        let unitA = a.split(separator: " ").last, unitB = b.split(separator: " ").last
        guard unitA == unitB, let number = a.split(separator: " ").first else {
            return String(localized: "\(a) of \(b)", comment: "Under a download's name in the downloads panel: how much has come of how much, like 3.7 MB of 9 MB.")
        }
        return String(localized: "\(number) of \(b)", comment: "Under a download's name in the downloads panel: how much has come of how much, the unit said once, like 3.7 of 9 MB.")
    }

    private static func timeLeft(_ seconds: Double) -> String {
        if seconds < 5 { return String(localized: "a few seconds left", comment: "Under a download's name in the downloads panel: time left, after the amount and a comma.") }
        if seconds < 60 {
            let seconds = Int(seconds.rounded())
            return String(localized: "\(seconds) seconds left", comment: "Under a download's name in the downloads panel: time left, after the amount and a comma.")
        }
        let minutes = Int((seconds / 60).rounded())
        if minutes < 60 {
            return minutes == 1 ? String(localized: "a minute left", comment: "Under a download's name in the downloads panel: time left, after the amount and a comma.")
                                : String(localized: "\(minutes) minutes left", comment: "Under a download's name in the downloads panel: time left, after the amount and a comma.")
        }
        let hours = Int((seconds / 3600).rounded())
        return hours == 1 ? String(localized: "about an hour left", comment: "Under a download's name in the downloads panel: time left, after the amount and a comma.")
                          : String(localized: "about \(hours) hours left", comment: "Under a download's name in the downloads panel: time left, after the amount and a comma.")
    }

    /// The file's own icon, as Finder shows it (a disk image looks like one); a picture of it for images, PDFs and
    /// videos once they're here.
    private func showIcon(for item: DownloadItem) {
        let path = item.destination?.path ?? item.filename
        let type = UTType(filenameExtension: (path as NSString).pathExtension) ?? .data
        icon.image = NSWorkspace.shared.icon(for: type)
        guard item.state == .finished, let url = item.destination, FileManager.default.fileExists(atPath: url.path) else { return }
        icon.image = NSWorkspace.shared.icon(forFile: url.path)
        guard type.conforms(to: .image) || type.conforms(to: .pdf) || type.conforms(to: .movie) else { return }
        if let cached = Self.thumbnails[url.path] { icon.image = cached; return }
        let scale = pixelScale
        let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 64, height: 64), scale: scale, representationTypes: .thumbnail)
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { [weak self] thumbnail, _ in
            guard let image = thumbnail?.nsImage else { return }
            DispatchQueue.main.async {
                Self.thumbnails[url.path] = image
                if self?.item === item { self?.icon.image = image }
            }
        }
    }

    func configure(_ item: DownloadItem) {
        // The row shows another download now (one above it went): it comes back closed.
        if self.item !== item { setSwipe(0, animated: false) }
        self.item = item
        name.stringValue = item.filename
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        switch item.state {
        case .downloading where item.isWaitingToStart:
            // A stream still to come: when it's to start, if the site said; Cancel stops waiting.
            let waiting = String(localized: "Waiting for it to start", comment: "Under a download's name in the downloads panel: a live stream or premiere that hasn't started; it's recorded once it does.")
            status.stringValue = ([waiting] + [item.media?.startsAt.map(MediaClock.when)].compactMap { $0 }).joined(separator: " · ")
            actionButton.symbol = "xmark"
            actionButton.toolTip = String(localized: "Cancel", comment: "Tooltip of a download's button in the downloads panel: stops the download.")
        case .downloading where item.isRecording:
            // A recording has no end to count down to: how much is here and for how long. Stop keeps it.
            let recorded = formatter.string(fromByteCount: item.completedBytes)
            let length = MediaClock.text(Date().timeIntervalSince(item.recordingSince ?? Date()))
            status.stringValue = item.isStopping
                ? String(localized: "Finishing the recording…", comment: "Under a download's name in the downloads panel: a live recording you stopped, its file being put together.")
                : [String(localized: "Recording", comment: "Under a download's name in the downloads panel, before how much has been recorded and for how long: a live stream being recorded."), recorded, length].joined(separator: " · ")
            actionButton.symbol = "stop.fill"
            actionButton.toolTip = String(localized: "Stop Recording", comment: "Tooltip of a live recording's button in the downloads panel: stops it and keeps what was recorded.")
        case .downloading:
            let done = formatter.string(fromByteCount: item.completedBytes)
            let amount = item.totalBytes > 0 ? Self.progress(item.completedBytes, of: item.totalBytes, formatter) : done
            status.stringValue = item.secondsLeft.map {
                let left = Self.timeLeft($0)
                return String(localized: "\(amount), \(left)", comment: "Under a download's name in the downloads panel: how much has come, then the time left, like 3.7 of 9 MB, a minute left.")
            } ?? amount
            actionButton.symbol = "xmark"
            actionButton.toolTip = String(localized: "Cancel", comment: "Tooltip of a download's button in the downloads panel: stops the download.")
            pauseButton.symbol = "pause"
            pauseButton.toolTip = String(localized: "Pause", comment: "Tooltip of a download's button in the downloads panel: pauses the download.")
        case .paused:
            let done = formatter.string(fromByteCount: item.completedBytes)
            let total = formatter.string(fromByteCount: item.totalBytes)
            status.stringValue = item.totalBytes > 0 ? String(localized: "Paused, \(done) of \(total)", comment: "Under a download's name in the downloads panel: a paused download, and how much of it has come, like 3.7 MB of 9 MB.")
                                                     : String(localized: "Paused", comment: "Under a download's name in the downloads panel: the download is paused.")
            actionButton.symbol = "xmark"
            actionButton.toolTip = String(localized: "Cancel", comment: "Tooltip of a download's button in the downloads panel: stops the download.")
            pauseButton.symbol = "play"
            pauseButton.toolTip = String(localized: "Resume", comment: "Tooltip of a download's button in the downloads panel: carries on with a paused download.")
        case .finished where item.fileIsMissing:
            // Deleted or moved since: say so, and offer to fetch it again when that's possible.
            let canFetch = ["http", "https"].contains(item.sourceURL?.scheme?.lowercased() ?? "")
            status.stringValue = String(localized: "Moved or deleted", comment: "Under a download's name in the downloads panel: the downloaded file is no longer where it was saved.")
            actionButton.symbol = canFetch ? "arrow.down" : "xmark"
            actionButton.toolTip = canFetch ? String(localized: "Download Again", comment: "Tooltip of a download's button in the downloads panel: downloads the missing file again.") : String(localized: "Remove", comment: "Tooltip of a download's button in the downloads panel: takes the download off the list.")
        case .finished:
            let size = formatter.string(fromByteCount: max(item.totalBytes, item.completedBytes))
            let site = item.sourceURL.flatMap { ["http", "https"].contains($0.scheme ?? "") ? $0.host() : nil }
                .map { $0.withoutWWW }
            status.stringValue = isFresh ? String(localized: "Just downloaded", comment: "Under a download's name in the downloads panel: the file has just finished downloading.")
                : site.map { String(localized: "\(size) from \($0)", comment: "Under a download's name in the downloads panel: the file's size and the site it came from, like 9 MB from example.com.") } ?? size
            actionButton.symbol = "magnifyingglass"
            actionButton.toolTip = String(localized: "Show in Finder", comment: "Tooltip of a download's button in the downloads panel: shows the file in Finder.")
        case .failed, .cancelled:
            // Say what happened, and offer to try again rather than only to remove it.
            let canRetry = DownloadManager.shared.canRetry(item)
            status.stringValue = item.state == .failed
                ? (item.failure.map { String(localized: "Didn’t finish. \($0).", comment: "Under a download's name in the downloads panel: the download failed, then why, like Not enough space on your Mac.") }
                   ?? String(localized: "Didn’t finish", comment: "Under a download's name in the downloads panel: the download failed."))
                : String(localized: "Canceled", comment: "Under a download's name in the downloads panel: the download was stopped.")
            actionButton.symbol = canRetry ? "arrow.clockwise" : "xmark"
            actionButton.toolTip = canRetry ? String(localized: "Try Again", comment: "Tooltip of a download's button in the downloads panel: downloads the file again.") : String(localized: "Remove", comment: "Tooltip of a download's button in the downloads panel: takes the download off the list.")
        }
        // A recording has no share done to show.
        bar.isHidden = (item.state != .downloading && item.state != .paused) || item.isRecording
        stateDidChange(animated: false)
        pauseButton.isHidden = !(item.state == .paused || DownloadManager.shared.canPause(item))
        // A paused bar is quiet, so it reads as stopped.
        fill.color = item.state == .paused ? Tokens.Color.textTertiary : Tokens.Color.accent
        showIcon(for: item)
        isEnabled = true
        let missing = item.fileIsMissing
        // Something that needs you reads in the caution color; what's simply gone is quieter.
        status.textColor = item.state == .failed ? Tokens.Color.caution : isFresh ? Brand.Theme.for(self).accent : Tokens.Color.textSecondary
        alphaValue = (item.state == .cancelled || missing) ? 0.6 : 1
        setAccessibilityRole(.button)
        setAccessibilityLabel(String(localized: "\(item.filename), \(status.stringValue)", comment: "VoiceOver name of a download in the downloads panel: the file's name, then what's under it."))
        // VoiceOver offers the row's button as an action, hidden or not, and Delete where a swipe would.
        let title = actionButton.toolTip ?? ""
        var actions = title.isEmpty ? [] : [NSAccessibilityCustomAction(name: title) { [weak self] in
            MainActor.assumeIsolated { self?.onAction?() }
            return true
        }]
        if canSwipe {
            actions.append(NSAccessibilityCustomAction(name: SwipeDeleteButton.title) { [weak self] in
                MainActor.assumeIsolated { self?.onRemove?() }
                return true
            })
        }
        setAccessibilityCustomActions(actions.isEmpty ? nil : actions)
        needsLayout = true
    }

    // MARK: Swipe to delete

    /// A download whose file is gone (moved or deleted) comes off the list as a row in an iOS list does: two fingers to
    /// the left bring Delete out from behind it, following them; let go past half of it and it stays out, far
    /// enough and the row goes at once. A click elsewhere or a swipe back puts it away.
    var onRemove: (() -> Void)?
    /// It was swiped aside: the panel closes the others, and a click on the row puts it back.
    var onSwipeBegan: (() -> Void)?
    /// Everything the row shows, laid out top-down as the row is, so it moves aside as one.
    private let content = FlippedView()
    private let deleteButton = SwipeDeleteButton()
    /// How far the row is pushed aside, ≤ 0.
    private var swipeX: CGFloat = 0
    private enum Swipe { case deciding(CGVector), tracking }
    private var swipe: Swipe?
    /// The momentum after a swipe belongs to it, so nothing else scrolls with it.
    private var ownsMomentum = false
    /// Where the row was lately under the fingers, for how fast they were going as they lifted.
    private var samples: [(time: TimeInterval, x: CGFloat)] = []

    var canSwipe: Bool { item?.state == .finished && item?.fileIsMissing == true }
    var isSwipedOpen: Bool { swipeX < 0 }

    /// Out of the way it opens to: Delete and a gap either side of it.
    private var openX: CGFloat { -(deleteButton.fittingWidth + Tokens.Space.x2 * 2) }

    /// Delete fills what the row leaves, a gap from its moved edge and from the row's end, never narrower than a
    /// capsule.
    private func deleteFrame(for x: CGFloat) -> NSRect {
        let gap = Tokens.Space.x2, height = SwipeDeleteButton.height
        let width = max(height, -x - gap * 2)
        return NSRect(x: bounds.width - gap - width, y: (bounds.height - height) / 2, width: width, height: height)
    }

    override func scrollWheel(with event: NSEvent) {
        guard event.hasPreciseScrollingDeltas, canSwipe || isSwipedOpen else { super.scrollWheel(with: event); return }
        if event.momentumPhase != [] {
            if !ownsMomentum { super.scrollWheel(with: event) }
            return
        }
        switch event.phase {
        case .began, .mayBegin:
            swipe = .deciding(.zero)
            ownsMomentum = false
        case .changed:
            switch swipe {
            case .deciding(var sum):
                sum.dx += event.scrollingDeltaX
                sum.dy += event.scrollingDeltaY
                // Up or down first: a scroll, not a swipe.
                if abs(sum.dy) >= Self.axisLock, abs(sum.dy) > abs(sum.dx) {
                    swipe = nil
                    super.scrollWheel(with: event)
                    return
                }
                guard abs(sum.dx) >= Self.axisLock, abs(sum.dx) > abs(sum.dy) else { swipe = .deciding(sum); return }
                swipe = .tracking
                isHovered = false
                deleteButton.isHidden = false
                onSwipeBegan?()
                // The fingers' travel in the row's points, so it stays under them at any interface size; its speed
                // (`samples`, of where it is) is in the same points.
                setSwipe(swipeX + sum.dx / pointScale, animated: false)
            case .tracking:
                setSwipe(swipeX + event.scrollingDeltaX / pointScale, animated: false)
            case nil:
                super.scrollWheel(with: event)
            }
            if case .tracking = swipe { samples = (samples + [(event.timestamp, swipeX)]).filter { event.timestamp - $0.time <= SpaceSwipe.velocityWindow } }
        case .ended, .cancelled:
            guard case .tracking = swipe else { swipe = nil; super.scrollWheel(with: event); return }
            swipe = nil
            ownsMomentum = true
            // A flick decides on its own, as between spaces: quick to the left opens it, quick back puts it away.
            var speed: CGFloat = 0
            if let first = samples.first, let last = samples.last, last.time > first.time { speed = (last.x - first.x) / (last.time - first.time) }
            samples = []
            if -swipeX > bounds.width * Self.deleteShare {
                remove()
            } else if abs(speed) >= SpaceSwipe.flickSpeed {
                setSwipe(speed < 0 ? openX : 0, animated: true)
            } else {
                setSwipe(-swipeX > -openX / 2 ? openX : 0, animated: true)
            }
        default:
            super.scrollWheel(with: event)
        }
    }

    /// Sideways this far before it's a swipe rather than a scroll, as between spaces.
    private static let axisLock: CGFloat = 6
    /// Past this much of its width, letting go deletes it.
    private static let deleteShare: CGFloat = 0.6

    func closeSwipe() { setSwipe(0, animated: true) }

    /// Moves the row aside to `x`, at once under the fingers or settling on its own.
    private func setSwipe(_ x: CGFloat, animated: Bool) {
        // Never past its own width; going the other way, it stops where it started.
        let x = min(0, max(-bounds.width, x))
        swipeX = x
        let contentFrame = NSRect(x: x, y: 0, width: bounds.width, height: bounds.height), delete = deleteFrame(for: x)
        guard animated else {
            Tokens.Motion.withoutAnimation {
                content.frame = contentFrame
                deleteButton.frame = delete
            }
            if x == 0 { deleteButton.isHidden = true }
            return
        }
        Tokens.Motion.animate(Tokens.Motion.snap, moves: true, {
            self.content.animator().frame = contentFrame
            self.deleteButton.animator().frame = delete
        }, completion: { [weak self] in if self?.swipeX == 0 { self?.deleteButton.isHidden = true } })
    }

    /// Off the list: the row slides the rest of the way out, then the download goes.
    private func remove() {
        guard onRemove != nil else { return }
        Tokens.Motion.animate(Tokens.Motion.snap, moves: true, {
            self.content.animator().frame.origin.x = -self.bounds.width
            self.deleteButton.animator().frame = self.deleteFrame(for: -self.bounds.width)
        }, completion: { [weak self] in self?.onRemove?() })
    }

    /// The progress line under a download that's under way.
    private static let barHeight: CGFloat = 3

    /// File icon column from the row edge; the folder row centers its glyph in it so names and title align.
    static let iconColumn: (x: CGFloat, width: CGFloat) = (CardRow.inset - 2, Tokens.Space.x8)

    override func layout() {
        super.layout()
        content.frame = NSRect(x: swipeX, y: 0, width: bounds.width, height: bounds.height)
        deleteButton.frame = deleteFrame(for: swipeX)
        // The icon sits as far from the row's edge as a sidebar row's does; the buttons as far from the other end.
        let pad = Self.iconColumn.x
        let iconSize = Self.iconColumn.width
        icon.frame = NSRect(x: pad, y: (bounds.height - iconSize) / 2, width: iconSize, height: iconSize)
        let b = actionButton.frame.size
        actionButton.frame.origin = NSPoint(x: bounds.width - pad - b.width, y: (bounds.height - b.height) / 2)
        pauseButton.frame.origin = NSPoint(x: actionButton.frame.minX - pauseButton.frame.width, y: actionButton.frame.minY)
        let x = icon.frame.maxX + CardRow.inset - Label.inset
        // A finished file's button shows on hover, but its space is reserved so the name doesn't shorten.
        let right = !pauseButton.isHidden ? pauseButton.frame.minX : actionButton.frame.minX
        let width = max(0, right - Tokens.Space.x2 - x)
        let nameH = name.lineHeight, statusH = status.lineHeight
        let top = (bounds.height - nameH - statusH - 2) / 2
        name.frame = NSRect(x: x, y: top, width: width, height: nameH)
        status.frame = NSRect(x: x, y: name.frame.maxY + 2, width: width, height: statusH)
        // Tooltip with the full name when truncated.
        toolTip = name.inkWidth > width - Label.inset * 2 ? name.stringValue : nil
        if !bar.isHidden {
            // Under the text, lined up with it, as long as the name may run.
            bar.frame = NSRect(x: x + Label.inset, y: bounds.height - Tokens.Space.x2 + 1, width: max(0, width - Label.inset * 2), height: Self.barHeight)
            fill.frame = NSRect(x: 0, y: 0, width: bar.bounds.width * CGFloat(item?.fractionCompleted ?? 0), height: Self.barHeight)
        }
    }

    /// A finished file's Show in Finder waits for the pointer, so a list of downloads reads as files, not buttons.
    /// Anything that needs you (under way, paused, failed, missing) keeps its button in view.
    private func refreshAction() {
        let quiet = item?.state == .finished && item?.fileIsMissing == false
        actionButton.isHidden = quiet && !isHovered && !hasKeyboardFocus && !actionButton.hasKeyboardFocus
    }

    override func stateDidChange(animated: Bool) {
        applyRowStyle(animated: animated)
        refreshAction()
        needsLayout = true
    }
}

/// Delete behind a download swiped aside, as in an iOS list: a red capsule, the trash and the word in white; too
/// narrow for both while it's coming out, the trash alone.
final class SwipeDeleteButton: InteractiveView {
    static let title = String(localized: "Delete", comment: "Button behind a download swiped aside in the downloads panel, and its VoiceOver action: takes the download off the list.")
    static let height: CGFloat = Tokens.Space.x8 + Tokens.Space.x1
    private let glyph = NSImageView()
    private let label = Label(SwipeDeleteButton.title, font: Tokens.Font.body(.semibold), color: .white)
    private let pad = Tokens.Space.x4, gap: CGFloat = 6

    override init(frame: NSRect) {
        super.init(frame: frame)
        pressScales = true
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        glyph.image = Tokens.Symbol.image("trash", size: Tokens.Sidebar.glyph)
        glyph.imageScaling = .scaleNone
        glyph.contentTintColor = .white
        [glyph, label].forEach { addSubview($0) }
        setAccessibilityRole(.button)
        setAccessibilityLabel(Self.title)
        stateDidChange(animated: false)
    }

    required init?(coder: NSCoder) { fatalError() }

    private var textWidth: CGFloat { ceil((label.stringValue as NSString).size(withAttributes: [.font: label.font ?? Tokens.Font.body()]).width) }
    private var glyphWidth: CGFloat { glyph.image?.size.width ?? 0 }
    /// The trash and the word side by side, with room either side.
    var fittingWidth: CGFloat { pad * 2 + glyphWidth + gap + textWidth }

    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.height / 2
        let showsWord = bounds.width >= fittingWidth - 0.5
        label.isHidden = !showsWord
        let group = glyphWidth + (showsWord ? gap + textWidth : 0)
        let x = round((bounds.width - group) / 2)
        glyph.frame = NSRect(x: x, y: 0, width: glyphWidth, height: bounds.height)
        label.frame = NSRect(x: x + glyphWidth + gap - Label.inset, y: label.centeredY(in: bounds.height), width: textWidth + Label.inset * 2, height: label.lineHeight)
    }

    override func stateDidChange(animated: Bool) {
        let red = Tokens.Color.destructive
        layer?.backgroundColor = cgColor(isPressed ? red.blended(withFraction: 0.18, of: .black) ?? red : red)
    }
}

/// Downloads, shown above the sidebar's download button. Closes when you click anywhere else.
enum DownloadsPanel {
    private static weak var current: DownloadsPanelView?
    static var isOpen: Bool { current?.superview != nil }
    static func isOpen(in window: NSWindow?) -> Bool { isOpen && current?.window === window }
    static func closeCurrent() { current?.close() }

    #if DEBUG
    /// The open panel's first download row.
    static var debugFirstRow: DownloadRowView? {
        var queue = current.map { [$0 as NSView] } ?? []
        while !queue.isEmpty {
            let view = queue.removeFirst()
            if let row = view as? DownloadRowView { return row }
            queue += view.subviews
        }
        return nil
    }
    #endif

    /// Opened by a download landing in the button: it goes away by itself a while after that download is done,
    /// unless you're using it; a click elsewhere closes it sooner, as always.
    static func reveal(from anchor: NSView, in controller: BrowserWindowController, closingAfter item: DownloadItem) {
        // Already open: it shows this one too, at the top, marked as new.
        if let current {
            // Showing just one download: the newest takes its place.
            if current.focused != nil { current.focused = item }
            current.reload()
            return
        }
        controller.closeFloatingPanels()
        let panel = DownloadsPanelView(controller: controller)
        panel.focused = item
        current = panel
        panel.show(from: anchor, arrival: .burst)
        panel.closeWhenDone(item)
    }

    static func show(from anchor: NSView, in controller: BrowserWindowController, arrival: FloatingPanelView.Arrival = .pop) {
        // Open here: the click closes it. Left open in another window, it goes, and this window's opens.
        if let current {
            let here = current.window === controller.window
            current.close()
            if here { return }
        }
        controller.closeFloatingPanels()
        let panel = DownloadsPanelView(controller: controller)
        current = panel
        panel.show(from: anchor, arrival: arrival)
    }
}

final class DownloadsPanelView: FloatingPanelView {
    override var replacesExtensionPopup: Bool { true }
    private weak var controller: BrowserWindowController?
    private var rows: [DownloadRowView] = []
    /// Opened by a download landing: just that one (and any others still coming), not the whole list.
    fileprivate var focused: DownloadItem?
    /// How many it lists when you open it yourself; the rest are in the folder.
    private static let recentCount = 5
    private let title: Label = {
        let label = Label("", font: Tokens.Font.voice(), color: Tokens.Color.textPrimary)
        label.attributedStringValue = Tokens.Font.voiceText(String(localized: "Downloads", comment: "Title of the downloads panel."))
        return label
    }()
    private let clearButton = PillButton(title: String(localized: "Clear", comment: "Button in the downloads panel: takes finished downloads off the list."), style: .quiet)
    /// The last row: the folder, or the whole list when the panel opened on one download.
    private let folderButton = CardRow(title: String(localized: "Open Downloads Folder", comment: "Last row of the downloads panel: opens the folder downloads are saved to."), symbol: "folder", font: Tokens.Font.body())
    /// The folder button shows the rest of the list here, rather than opening the folder.
    private var offersAll = false
    /// Nothing downloaded yet: an arrow and a line, so the panel says what it's for.
    private let emptyIcon = NSImageView(image: Tokens.Symbol.image("arrow.down.circle", size: Tokens.TypeSize.display))
    private let emptyNote = Label(String(localized: "Nothing downloaded yet", comment: "The downloads panel when nothing was downloaded yet."), font: Tokens.Font.body(), color: Tokens.Color.textTertiary)
    /// More: where new downloads are saved (the same choice as in Settings), in a menu rather than on the panel.
    private let more = IconButton(symbol: "ellipsis", toolTip: String(localized: "More", comment: "Tooltip of the … button in the downloads panel."))
    private var token: SignalToken?
    private var monitor: Any?
    private weak var anchor: NSView?
    private let rowHeight = Tokens.Space.x12 + Tokens.Space.x2
    private let rowGap = Tokens.Metric.rowGap
    /// The title's strip, the rows inset `Space.x1` from the panel's sides so their corners run with its corners.
    private let header = Tokens.Space.x10 + Tokens.Space.x1
    private let inset = Tokens.Space.x1
    private var footer: CGFloat { Tokens.Space.x1 + Tokens.Metric.rowHeight + inset }
    private let emptyHeight = Tokens.Space.x10
    init(controller: BrowserWindowController) {
        self.controller = controller
        super.init(frame: .zero)
        folderButton.iconColumn = DownloadRowView.iconColumn
        [title, clearButton, more, folderButton, emptyIcon, emptyNote].forEach { addSubview($0) }
        more.onClick = { [weak self] _ in self?.showMoreMenu() }
        emptyIcon.contentTintColor = Tokens.Color.textTertiary
        emptyNote.alignment = .left
        clearButton.onClick = { [weak self] _ in DownloadManager.shared.clearFinished(isPrivate: self?.isPrivate ?? false) }
        folderButton.onClick = { [weak self] _ in
            guard let self else { return }
            if self.focused != nil, self.offersAll {
                self.focused = nil
                self.touched = true
                self.reload()
                return
            }
            NSWorkspace.shared.open(DownloadManager.folder)
            self.close()
        }
        token = DownloadManager.shared.changed.observe { [weak self] _ in
            self?.reload()
            self?.checkWatched()
        }
        onLayout = { [weak self] in self?.layoutContent() }
    }

    required init?(coder: NSCoder) { fatalError() }

    private var isPrivate: Bool { controller?.tabManager.isPrivate ?? false }

    /// One short menu, like the sidebar's: a "Save Downloads To" heading over the folder, Ask Each Time and
    /// Choose Folder…, the one in use checked.
    private func showMoreMenu() {
        let folder = DownloadManager.folder
        let asks = DownloadManager.asksWhereToSave
        let all = DownloadManager.shared.items(isPrivate: isPrivate)
        let clearable = all.contains { ![.downloading, .paused].contains($0.state) }
        MenuPanel.show([
            // Clear lives here rather than beside the title, so the title always has its room.
            .item(.init(title: String(localized: "Clear Finished Downloads", comment: "Item in the downloads panel's … menu."), isEnabled: clearable) { [weak self] in
                DownloadManager.shared.clearFinished(isPrivate: self?.isPrivate ?? false)
            }),
            .separator,
            .header(String(localized: "Save Downloads To", comment: "Heading in the downloads panel's … menu, over the folder choices.")),
            .item(.init(title: FileManager.default.displayName(atPath: folder.path), isChecked: !asks) { DownloadPlace.pick(0) }),
            .item(.init(title: String(localized: "Ask Each Time", comment: "Item in the downloads panel's … menu: asks where to save each download."), isChecked: asks) { DownloadPlace.pick(1) }),
            .item(.init(title: String(localized: "Choose Folder…", comment: "Item in the downloads panel's … menu: picks the folder downloads are saved to.")) { DownloadPlace.pick(2) }),
        ], from: more)
    }

    func show(from anchor: NSView, arrival: Arrival = .pop) {
        guard let controller else { return }
        self.anchor = anchor
        controller.root.overlay.addSubview(self)
        reload()
        let standIn = !(controller.root.sidebarVisible || controller.root.isSidebarFloatingVisible)
        let right = controller.root.sidebarOnRight
        // Above the stand-in, out of its corner; beside the sidebar, out of the sidebar's side of it, as a space's
        // editor grows.
        growsFrom = standIn ? CGPoint(x: right ? 0.9 : 0.1, y: 1) : CGPoint(x: right ? 1 : 0, y: opensDown ? 0.1 : 0.9)
        present(arrival: arrival)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
            // Only its own window: keys and clicks in Settings or another window are theirs. A menu open over it
            // takes Esc and the click that closes it.
            guard let self, event.window === self.window, MenuPanel.current == nil else { return event }
            if event.type == .keyDown {
                if event.keyCode == 53 { self.close(); return nil }
                return event
            }
            let point = self.convert(event.locationInWindow, from: nil)
            if self.bounds.contains(point) { self.touched = true }
            // A click anywhere but on a row swiped aside puts it back.
            for row in self.rows where row.isSwipedOpen && !row.frame.contains(point) { row.closeSwipe() }
            let onAnchor = self.anchor.map { $0.bounds.contains($0.convert(event.locationInWindow, from: nil)) } ?? false
            if !self.bounds.contains(point) && !onAnchor { self.close() }
            return event
        }
    }

    private weak var watched: DownloadItem?
    /// Clicked inside: it's being used, so it stays until you click away.
    private var touched = false

    fileprivate func closeWhenDone(_ item: DownloadItem) {
        watched = item
        checkWatched()
    }

    private func checkWatched() {
        guard let item = watched, item.state != .downloading else { return }
        watched = nil
        // Done: it tidies itself away. Paused or failed: it stays, so you see what happened.
        if item.state == .finished { closeLater() }
    }

    /// Six seconds after the download is done, if nobody has reached for it; with the pointer on it, it waits.
    private func closeLater() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            guard let self, self.superview != nil, !self.touched else { return }
            if self.isPointerInside { self.closeLater() } else { self.close() }
        }
    }

    private var isPointerInside: Bool {
        guard let window else { return false }
        return bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))
    }

    func close() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        dismiss()
        // With the sidebar hidden, the Downloads button that stood in for it goes with the panel.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak controller] in controller?.hideFloatingDownloads() }
    }

    fileprivate func reload() {
        let all = DownloadManager.shared.items(isPrivate: isPrivate)
        let items: [DownloadItem]
        if let focused {
            items = all.filter { $0 === focused || $0.state == .downloading || $0.state == .paused }
        } else {
            items = Array(all.prefix(Self.recentCount))
        }
        // Focused with more to see: the button shows the rest here; otherwise it opens the folder.
        let more = focused != nil && all.count > items.count
        offersAll = more
        folderButton.title.stringValue = more ? String(localized: "Show All Downloads", comment: "Last row of the downloads panel, opened on one download: shows the rest of the list.")
                                               : String(localized: "Open Downloads Folder", comment: "Last row of the downloads panel: opens the folder downloads are saved to.")
        folderButton.symbol = more ? "list.bullet" : "folder"
        folderButton.setAccessibilityLabel(folderButton.title.stringValue)
        while rows.count < items.count {
            let row = DownloadRowView()
            row.onClick = { [weak row] _ in
                guard let row, let item = row.item else { return }
                // Swiped aside: a click puts it back, as a tap on an iOS row does.
                if row.isSwipedOpen { row.closeSwipe() } else { DownloadManager.shared.open(item) }
            }
            row.onRemove = { [weak row] in if let item = row?.item { DownloadManager.shared.remove(item) } }
            row.onSwipeBegan = { [weak self, weak row] in
                self?.rows.filter { $0 !== row && $0.isSwipedOpen }.forEach { $0.closeSwipe() }
            }
            row.onAction = { [weak row] in
                guard let item = row?.item else { return }
                switch item.state {
                // A recording stops and keeps what it has; finishing, it waits for that.
                case .downloading where item.isRecording && !item.isWaitingToStart:
                    if DownloadManager.shared.canStopRecording(item) { DownloadManager.shared.stopRecording(item) }
                case .downloading, .paused: DownloadManager.shared.cancel(item)
                case .finished where item.fileIsMissing:
                    if !DownloadManager.shared.downloadAgain(item) { DownloadManager.shared.remove(item) }
                case .finished: DownloadManager.shared.reveal(item)
                default:
                    // Fetched on the download's own data store, so a private one never uses your cookies.
                    if !DownloadManager.shared.retry(item) { DownloadManager.shared.remove(item) }
                }
            }
            row.pauseButton.onClick = { [weak row] _ in
                guard let item = row?.item else { return }
                if item.state == .paused { DownloadManager.shared.resume(item) } else { DownloadManager.shared.pause(item) }
            }
            rows.append(row)
            addSubview(row)
        }
        while rows.count > items.count { rows.removeLast().removeFromSuperview() }
        let newest = all.first { $0.state == .finished }
        for (row, item) in zip(rows, items) {
            row.isNewest = item === newest
            row.configure(item)
        }
        clearButton.isEnabled = all.contains { ![.downloading, .paused].contains($0.state) }
        clearButton.isHidden = true
        emptyNote.isHidden = !items.isEmpty
        emptyIcon.isHidden = true
        reposition()
        needsLayout = true
    }

    private func reposition() {
        guard let controller, let anchor else { return }
        let body = rows.isEmpty ? emptyHeight : CGFloat(rows.count) * (rowHeight + rowGap) - rowGap
        let height = header + body + footer
        // Sidebar hidden: above the stand-in Downloads button in the same corner, at the sidebar's usual width.
        guard controller.root.sidebarVisible || controller.root.isSidebarFloatingVisible else {
            let button = anchor.convert(anchor.bounds, to: controller.root.overlay)
            let width = controller.root.sidebarWidth - Tokens.Metric.sidebarPadding * 2
            // Its edge in line with the button's outer edge: the left one, or the right one for a sidebar on the right.
            let x = controller.root.sidebarOnRight ? button.maxX - width : button.minX
            frame = NSRect(x: x, y: button.minY - Tokens.Space.x2 - height, width: width, height: height)
            return
        }
        // Beside the sidebar, over the page, as a space's editor opens: right of it, or left of a sidebar on the right,
        // so it covers none of the tabs. Out of Downloads at the sidebar's foot it rises, its foot by the button's and
        // kept off the window's bottom edge; out of a button near the top it opens downward, level with the space's
        // name.
        let overlay = controller.root.overlay
        let anchorFrame = anchor.convert(anchor.bounds, to: overlay)
        var top = anchorFrame.maxY - height
        if opensDown {
            top = controller.root.cardFrame.minY + Tokens.Space.x2
            if let header = controller.sidebar.list.headerView, header.window != nil {
                top = header.convert(header.bounds, to: overlay).minY - Tokens.Space.x2
            }
        }
        top = max(Tokens.Space.x2, min(top, overlay.bounds.height - height - Tokens.Space.x4))
        let x = min(max(Tokens.Space.x2, controller.root.besideSidebar(width: Self.width)), overlay.bounds.width - Self.width - Tokens.Space.x2)
        frame = NSRect(x: x, y: top, width: Self.width, height: height)
    }

    /// As wide as a space's editor and the site panel beside the sidebar.
    static let width: CGFloat = 300

    /// Whether its button is in the window's top half, so it opens downward from it. The sidebar's Downloads is at its
    /// foot, so the panel rises from there.
    private var opensDown: Bool {
        guard let controller, let anchor, controller.root.sidebarVisible || controller.root.isSidebarFloatingVisible else { return false }
        let overlay = controller.root.overlay
        let middle = anchor.convert(anchor.bounds, to: overlay).midY
        return overlay.isFlipped ? middle < overlay.bounds.midY : middle > overlay.bounds.midY
    }

    private func layoutContent() {
        let control = Tokens.Page.controlHeight, b = Tokens.Metric.iconButton
        // More sits as far from the top as from the side, so its corner runs with the panel's.
        let edge = Tokens.Space.x2
        more.frame = NSRect(x: bounds.width - edge - b, y: edge, width: b, height: b)
        let cw = clearButton.fittingWidth
        clearButton.frame = NSRect(x: more.frame.minX - Tokens.Space.x1 - cw, y: more.frame.midY - control / 2, width: cw, height: control)
        // The title lines up with the rows' icons below it.
        let h = title.lineHeight
        let x = inset + CardRow.inset - 2 - Label.inset
        let end = clearButton.isHidden ? more.frame.minX : clearButton.frame.minX
        // Caps aligned with More's dots.
        title.frame = NSRect(x: x, y: more.frame.minY + title.centeredY(in: more.frame.height), width: max(0, end - x - Tokens.Space.x2), height: h)
        var y = header
        if rows.isEmpty {
            let icon = Tokens.Space.x8
            emptyIcon.frame = NSRect(x: (bounds.width - icon) / 2, y: y + Tokens.Space.x2, width: icon, height: icon)
            // One quiet line, no picture.
            emptyNote.frame = NSRect(x: x, y: y + emptyNote.centeredY(in: emptyHeight), width: bounds.width - x - Tokens.Space.x3, height: emptyNote.lineHeight)
            y += emptyHeight
        }
        for row in rows {
            row.frame = NSRect(x: inset, y: y, width: bounds.width - inset * 2, height: rowHeight)
            y += rowHeight + rowGap
        }
        if !rows.isEmpty { y -= rowGap }
        folderButton.frame = NSRect(x: inset, y: y + Tokens.Space.x1, width: bounds.width - inset * 2, height: Tokens.Metric.rowHeight)
    }
}
