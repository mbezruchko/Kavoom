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
    /// After "Just downloaded": a green disc with a white check, the system's success green, drawn at the status
    /// line's size, so done reads at a glance.
    private let doneMark: NSImageView = {
        let mark = NSImageView()
        mark.imageScaling = .scaleNone
        let config = NSImage.SymbolConfiguration(pointSize: Tokens.TypeSize.small + 1, weight: .semibold)
            .applying(.init(paletteColors: [.white, Tokens.Color.success]))
        mark.image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil)?.withSymbolConfiguration(config)
        mark.isHidden = true
        mark.setAccessibilityElement(false)
        return mark
    }()
    /// In the note on a download just done (`DownloadsPanelView.isCompact`): "Just downloaded" however long it took
    /// to come, and whichever finished last.
    var isJustDone = false
    private var isFresh: Bool {
        guard let item, item.state == .finished, !item.fileIsMissing else { return false }
        if isJustDone { return true }
        guard isNewest else { return false }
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
        [icon, name, status, doneMark, bar, actionButton, pauseButton].forEach { content.addSubview($0) }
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
        doneMark.isHidden = !isFresh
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
        // Right after the status's last letter, on its line.
        if !doneMark.isHidden, let image = doneMark.image {
            let side = image.size
            let end = min(status.frame.maxX - Label.inset, status.frame.minX + Label.inset + status.inkWidth)
            doneMark.frame = NSRect(x: round(end + Tokens.Space.x1), y: round(status.frame.midY - side.height / 2), width: side.width, height: side.height)
        }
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
    /// Open as a panel you're using, not the page corner's note on a download coming or just done
    /// (`DownloadsPanelView.isCornerNote`), which other panels leave be.
    static func isPanelOpen(in window: NSWindow?) -> Bool { isOpen(in: window) && current?.isCornerNote != true }
    /// Another panel opening: this one closes, but the corner's note stays, folded to its button while its download
    /// is still coming, and done, for its moment.
    static func closeForOther() {
        guard let current else { return }
        if current.isCornerNote { current.stepAside() } else { current.close() }
    }
    /// The window's layout changed, or the sidebar set off sliding for `slide` seconds: the corner's note keeps out of
    /// the sidebar's way (`followSidebar`).
    static func followSidebar(in window: NSWindow?, slide: TimeInterval = 0) {
        guard isOpen(in: window) else { return }
        current?.followSidebar(slide: slide)
    }

    #if DEBUG
    /// Folds or opens the compact panel as the pointer or its timer would (`downloadsfold` debug command).
    static func debugFold(_ folded: Bool) { current?.setFolded(folded) }
    static var debugIsFolded: Bool { current?.isFolded ?? false }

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
    /// `background`: a download done while you were elsewhere. It comes by itself, as a toast would: it closes nothing
    /// you have open, and in the page's corner it comes in past the window's edge on the sidebar's side, as a
    /// notification does, rather than out of where a file just landed.
    static func reveal(from anchor: NSView, in controller: BrowserWindowController, closingAfter item: DownloadItem, background: Bool = false) {
        // Already open: it shows this one too, at the top, marked as new.
        if let current {
            // Showing just one download: the newest takes its place.
            if current.focused != nil { current.focused = item }
            current.reload()
            current.cameAgain()
            return
        }
        if !background { controller.closeFloatingPanels() }
        let panel = DownloadsPanelView(controller: controller)
        panel.focused = item
        current = panel
        let slides = background && anchor === controller.downloadsSpot
        panel.show(from: anchor, arrival: slides ? .pop : .burst, slides: slides)
        panel.closeWhenDone(item)
    }

    static func show(from anchor: NSView, in controller: BrowserWindowController, arrival: FloatingPanelView.Arrival = .pop) {
        // The corner's note open here: it opens into the whole list, where it is. Out of sight under the sidebar slid
        // out over it, it simply goes, and the list opens from the sidebar's Downloads.
        if let current, current.window === controller.window, current.isCornerNote {
            guard current.isAside else { current.openWhole(); return }
            current.closeNow()
            Self.current = nil
        }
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
    /// The note on a download (`isCompact`) comes by itself and leaves an extension's popup be, as a toast does.
    override var replacesExtensionPopup: Bool { !isCompact }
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
    private var footer: CGFloat { isCompact ? inset : Tokens.Space.x1 + Tokens.Metric.rowHeight + inset }
    /// The title's strip, or none when compact.
    private var top: CGFloat { isCompact ? inset : header }
    /// Opened by a download landing (`focused`): just its row (and any others still coming), with no title, More or
    /// last row, so it takes little room over the page; the Downloads button opens the whole panel.
    private var isCompact: Bool { focused != nil }
    private let emptyHeight = Tokens.Space.x10
    init(controller: BrowserWindowController) {
        self.controller = controller
        super.init(frame: .zero)
        folderButton.iconColumn = DownloadRowView.iconColumn
        [title, clearButton, more, folderButton, emptyIcon, emptyNote].forEach { addSubview($0) }
        dot.alphaValue = 0
        dot.isHidden = true
        addSubview(dot)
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

    func show(from anchor: NSView, arrival: Arrival = .pop, slides: Bool = false) {
        guard let controller else { return }
        self.anchor = anchor
        controller.root.overlay.addSubview(self)
        reload()
        let standIn = !(controller.root.sidebarVisible || controller.root.isSidebarFloatingVisible)
        let right = controller.root.sidebarOnRight
        // Under the stand-in, out of its corner; beside the sidebar, out of the sidebar's side of it, as a space's
        // editor grows.
        growsFrom = standIn ? CGPoint(x: right ? 0.9 : 0.1, y: 0) : CGPoint(x: right ? 1 : 0, y: opensDown ? 0.1 : 0.9)
        if slides, atSpot { slidesFromSide = right ? .maxX : .minX }
        present(arrival: arrival)
        scheduleFold(after: Self.foldDelay)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
            // Only its own window: keys and clicks in Settings or another window are theirs. A menu open over it
            // takes Esc and the click that closes it.
            guard let self, event.window === self.window, MenuPanel.current == nil else { return event }
            if event.type == .keyDown {
                // The note on a download, which came by itself, leaves Esc to the page (a video leaving full screen),
                // until you've used it; the panel you opened closes on it.
                if event.keyCode == 53, !self.isAside, !self.isCompact || self.touched { self.close(); return nil }
                return event
            }
            // Out of sight while the sidebar is out over it: clicks are the sidebar's.
            if self.isAside { return event }
            let point = self.convert(event.locationInWindow, from: nil)
            if self.bounds.contains(point) {
                self.touched = true
                // Folded, a click opens it, and it stays open as you're using it.
                if self.isFolded { self.setFolded(false) }
            }
            // A click anywhere but on a row swiped aside puts it back.
            for row in self.rows where row.isSwipedOpen && !row.frame.contains(point) { row.closeSwipe() }
            let onAnchor = self.anchor.map { $0.bounds.contains($0.convert(event.locationInWindow, from: nil)) } ?? false
            if !self.bounds.contains(point) && !onAnchor {
                // In the page's corner with a download still coming, a click elsewhere folds it back to its button rather
                // than closing it: that's where you see how far it's come.
                if self.isCompact, self.atSpot, self.isUnderWay {
                    self.touched = false
                    self.setFolded(true)
                } else {
                    self.close()
                }
            }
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
        // Nothing still coming (done, paused, failed): it opens to say what happened.
        if isFolded, !isUnderWay { setFolded(false) }
        guard let item = watched, item.state != .downloading else { return }
        watched = nil
        // Done: it tidies itself away. Paused or failed: it stays, so you see what happened.
        if item.state == .finished { closeLater() }
    }

    /// Six seconds after the download is done, if nobody has reached for it; with the pointer on it, it waits.
    private func closeLater() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            guard let self, self.superview != nil, !self.touched else { return }
            // Another one it shows still coming: it waits for that one, folding back to its button meanwhile.
            if let next = self.rows.compactMap(\.item).first(where: { $0.state == .downloading }) {
                self.watched = next
                self.scheduleFold(after: Self.refoldDelay)
                return
            }
            if self.isPointerInside { self.closeLater() } else { self.close() }
        }
    }

    private var isPointerInside: Bool {
        guard let window else { return false }
        return bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))
    }

    // MARK: Folded to its button

    /// In the page's corner with the sidebar hidden (`downloadsSpot`), a download still coming folds the panel to a
    /// round button there, its ring filling as the sidebar's Downloads' does, so it keeps out of the way of the page;
    /// the pointer over it opens it again, and done, it opens to say so.
    private(set) var isFolded = false
    private let dot = DownloadDotView()
    /// The downloads the dot's ring was last filled for.
    private var comingIDs: Set<UUID> = []
    private var foldWork: DispatchWorkItem?
    private var hoverArea: NSTrackingArea?
    /// Open this long after it comes, then folded, unless the pointer's on it or you've clicked in it.
    private static let foldDelay: TimeInterval = 2.5
    /// Opened by the pointer, folded again this long after it leaves.
    private static let refoldDelay: TimeInterval = 1

    /// Opened in the page's corner, the sidebar hidden, not beside it.
    fileprivate var atSpot: Bool { anchor != nil && anchor === controller?.downloadsSpot }
    /// Something it shows still coming.
    fileprivate var isUnderWay: Bool { rows.contains { $0.item?.state == .downloading } }
    private var canFold: Bool { isCompact && atSpot && !touched && isUnderWay && superview != nil && !dismissing && !Tokens.Motion.reduceMotion }

    /// In the page's corner on a download coming or just done, rather than opened to look through the list: a note
    /// other panels leave be (`DownloadsPanel.closeForOther`).
    fileprivate var isCornerNote: Bool { isCompact && atSpot }

    /// Another panel opened: still coming, it folds to its button out of the way; done, it stays for its moment.
    fileprivate func stepAside() {
        guard isUnderWay, !Tokens.Motion.reduceMotion else { return }
        touched = false
        setFolded(true)
    }

    /// From the note to the whole list, where it is (Downloads chosen while it's showing).
    fileprivate func openWhole() {
        foldWork?.cancel()
        slidesFromSide = nil
        touched = true
        focused = nil
        reload()
        if isFolded { setFolded(false) }
    }

    /// The sidebar came or went. Shown beside the page, its own Downloads has the ring, and the note goes; slid out
    /// over the page, the note steps out of its way until it's tucked away again, then comes back to its corner once
    /// the sidebar's slide (`slide` seconds) is over, never over it on its way.
    private var returnWork: DispatchWorkItem?
    /// Out of sight for the sidebar slid out over it.
    fileprivate private(set) var isAside = false
    fileprivate func followSidebar(slide: TimeInterval = 0) {
        guard let controller, isCornerNote, !dismissing else { return }
        if controller.root.sidebarVisible { close(); return }
        let out = controller.root.isSidebarFloatingVisible
        returnWork?.cancel()
        guard out != isAside else {
            // In its corner still: the corner moves with the window (its size, a sidebar on the right).
            if !out {
                controller.placeDownloadsSpot()
                reposition()
            }
            return
        }
        if !out, slide > 0 {
            let work = DispatchWorkItem { [weak self] in self?.followSidebar() }
            returnWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + slide, execute: work)
            return
        }
        isAside = out
        if out {
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = Tokens.Motion.exit * Tokens.Motion.debugSlowdown
                animator().alphaValue = 0
            }, completionHandler: { [weak self] in
                guard let self, self.isAside else { return }
                self.isHidden = true
            })
        } else {
            controller.placeDownloadsSpot()
            reposition()
            isHidden = false
            NSAnimationContext.runAnimationGroup { context in
                context.duration = Tokens.Motion.enter * Tokens.Motion.debugSlowdown
                animator().alphaValue = 1
            }
        }
    }

    private func scheduleFold(after delay: TimeInterval) {
        foldWork?.cancel()
        guard canFold, !isFolded else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.canFold, !self.isFolded, !self.isPointerInside, self.awaySwipe == nil else { return }
            self.setFolded(true)
        }
        foldWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay * Tokens.Motion.debugSlowdown, execute: work)
    }

    /// Another download came to it while it's open: folded, it opens to show it, and folds again a while after.
    fileprivate func cameAgain() {
        if isFolded { setFolded(false) }
        scheduleFold(after: Self.foldDelay)
    }

    /// Folds to the corner's button or opens from it: the rows go quickly first and the shape draws in on its spring,
    /// the button's arrow coming as it gets there; opening, the other way round.
    fileprivate func setFolded(_ folded: Bool) {
        guard folded != isFolded else { return }
        foldWork?.cancel()
        isFolded = folded
        let slow = Tokens.Motion.debugSlowdown
        let fade = { (views: [NSView], alpha: CGFloat, delay: TimeInterval, duration: TimeInterval, done: (() -> Void)?) in
            DispatchQueue.main.asyncAfter(deadline: .now() + delay * slow) {
                NSAnimationContext.runAnimationGroup({ context in
                    context.duration = duration * slow
                    context.timingFunction = Tokens.Motion.easeOut
                    for view in views { view.animator().alphaValue = alpha }
                }, completionHandler: done)
            }
        }
        if folded {
            fade(rows, 0, 0, Tokens.Motion.exit) { [weak self] in
                guard let self, self.isFolded else { return }
                self.rows.forEach { $0.isHidden = true }
            }
            radius = Tokens.Metric.floatingButton / 2
            if let place = placement { resize(to: place) }
            dot.isHidden = false
            fade([dot], 1, Tokens.Motion.exit, Tokens.Motion.enter, nil)
        } else {
            rows.forEach { $0.isHidden = false }
            radius = Tokens.Radius.panel
            if let place = placement { resize(to: place) }
            fade([dot], 0, 0, Tokens.Motion.exit) { [weak self] in
                guard let self, !self.isFolded else { return }
                self.dot.isHidden = true
            }
            fade(rows, 1, Tokens.Motion.exit, Tokens.Motion.enter, nil)
        }
        setAccessibilityLabel(folded ? String(localized: "Downloads", comment: "Tooltip of the floating downloads button, shown while the sidebar is hidden.") : nil)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        foldWork?.cancel()
        if isFolded { setFolded(false) }
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        scheduleFold(after: Self.refoldDelay)
    }

    // MARK: Swiped away

    /// Compact (a download that just landed), two fingers to the side send it off as a notification goes: it follows
    /// them toward the window's edge on the sidebar's side, fading as it goes, and let go far enough or quickly it slides
    /// out and closes; otherwise it springs back. Up and down stays a scroll.
    private var awaySwipe: (sum: CGVector, tracking: Bool)?
    private var awayX: CGFloat = 0
    private var awaySamples: [(time: TimeInterval, x: CGFloat)] = []
    /// The momentum after a swipe belongs to it, so nothing else scrolls with it.
    private var ownsAwayMomentum = false
    /// Which way it goes off: to the left, or to the right beside a sidebar on the right.
    private var awayDirection: CGFloat { controller?.root.sidebarOnRight == true ? 1 : -1 }

    override func scrollWheel(with event: NSEvent) {
        guard isCompact, event.hasPreciseScrollingDeltas else { super.scrollWheel(with: event); return }
        if event.momentumPhase != [] {
            if !ownsAwayMomentum { super.scrollWheel(with: event) }
            return
        }
        switch event.phase {
        case .began, .mayBegin:
            awaySwipe = (.zero, false)
            awaySamples = []
            ownsAwayMomentum = false
        case .changed:
            guard var swipe = awaySwipe else { super.scrollWheel(with: event); return }
            if swipe.tracking {
                moveAway(to: awayX + event.scrollingDeltaX / pointScale)
            } else {
                swipe.sum.dx += event.scrollingDeltaX
                swipe.sum.dy += event.scrollingDeltaY
                // Up or down first: a scroll, not a swipe.
                if abs(swipe.sum.dy) >= Self.axisLock, abs(swipe.sum.dy) > abs(swipe.sum.dx) {
                    awaySwipe = nil
                    super.scrollWheel(with: event)
                    return
                }
                guard abs(swipe.sum.dx) >= Self.axisLock, abs(swipe.sum.dx) > abs(swipe.sum.dy) else { awaySwipe = swipe; return }
                swipe.tracking = true
                // In hand: it doesn't tidy itself away under the fingers.
                touched = true
                moveAway(to: awayX + swipe.sum.dx / pointScale)
            }
            awaySwipe = swipe
            awaySamples = (awaySamples + [(event.timestamp, awayX)]).filter { event.timestamp - $0.time <= SpaceSwipe.velocityWindow }
        case .ended, .cancelled:
            guard let swipe = awaySwipe, swipe.tracking else { awaySwipe = nil; super.scrollWheel(with: event); return }
            awaySwipe = nil
            ownsAwayMomentum = true
            var speed: CGFloat = 0
            if let first = awaySamples.first, let last = awaySamples.last, last.time > first.time { speed = (last.x - first.x) / (last.time - first.time) }
            awaySamples = []
            let away = awayX * awayDirection
            if away > bounds.width * Self.awayShare || speed * awayDirection >= SpaceSwipe.flickSpeed {
                slideAway()
            } else {
                settleBack()
            }
        default:
            super.scrollWheel(with: event)
        }
    }

    /// Sideways this far before it's a swipe rather than a scroll, as a row's.
    private static let axisLock: CGFloat = 6
    /// Past this much of its width, letting go sends it off.
    private static let awayShare: CGFloat = 0.3

    /// Under the fingers: toward its edge freely, the other way only a little, held back.
    private func moveAway(to x: CGFloat) {
        let toward = x * awayDirection
        awayX = toward >= 0 ? x : awayDirection * -min(Tokens.Space.x3, -toward * 0.25)
        let share = max(0, awayX * awayDirection) / max(bounds.width, 1)
        Tokens.Motion.withoutAnimation {
            layer?.transform = CATransform3DMakeTranslation(awayX, 0, 0)
            layer?.opacity = Float(1 - min(0.6, share * 0.8))
        }
    }

    /// Off past its edge, fading, then gone.
    private func slideAway() {
        guard let layer else { closeNow(); return }
        let target = awayDirection * (bounds.width + Tokens.Space.x8)
        let curve = Tokens.Motion.edgeTuck
        let move = CABasicAnimation(keyPath: "transform.translation.x")
        move.fromValue = awayX
        move.toValue = target
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = layer.presentation()?.opacity ?? layer.opacity
        fade.toValue = 0
        let group = CAAnimationGroup()
        group.animations = [move, fade]
        group.duration = Tokens.Motion.reduceMotion ? 0 : curve.duration * Tokens.Motion.debugSlowdown
        group.timingFunction = curve.timing
        Tokens.Motion.withoutAnimation {
            layer.transform = CATransform3DMakeTranslation(target, 0, 0)
            layer.opacity = 0
        }
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in self?.closeNow() }
        layer.add(group, forKey: "away")
        CATransaction.commit()
    }

    /// Back where it was, as a let-go swipe springs back.
    private func settleBack() {
        guard let layer else { return }
        let curve = Tokens.Motion.swipeSettle
        let move = CABasicAnimation(keyPath: "transform.translation.x")
        move.fromValue = awayX
        move.toValue = 0
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = layer.opacity
        fade.toValue = 1
        let group = CAAnimationGroup()
        group.animations = [move, fade]
        group.duration = curve.duration * Tokens.Motion.debugSlowdown
        group.timingFunction = Tokens.Motion.easeOut
        awayX = 0
        Tokens.Motion.withoutAnimation {
            layer.transform = CATransform3DIdentity
            layer.opacity = 1
        }
        layer.add(group, forKey: "away")
    }

    /// Gone at once, already off past its edge.
    fileprivate func closeNow() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        foldWork?.cancel()
        dismiss(instantly: true)
        Tokens.Motion.withoutAnimation {
            layer?.transform = CATransform3DIdentity
            layer?.opacity = 1
        }
        awayX = 0
    }

    func close() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        foldWork?.cancel()
        // In the page's corner on just a download or two, it leaves past the window's edge on the sidebar's side, as it
        // came or as a notification goes.
        if isCompact, atSpot, let controller { slidesFromSide = controller.root.sidebarOnRight ? .maxX : .minX }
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
            // Folded, a row that comes waits out of sight with the rest.
            if isFolded {
                row.isHidden = true
                row.alphaValue = 0
            }
            rows.append(row)
            addSubview(row)
        }
        while rows.count > items.count { rows.removeLast().removeFromSuperview() }
        let newest = all.first { $0.state == .finished }
        for (row, item) in zip(rows, items) {
            row.isNewest = item === newest
            row.isJustDone = isCompact && item.state == .finished
            row.configure(item)
        }
        let coming = items.filter { $0.state == .downloading }
        if !coming.isEmpty {
            // Another one joining starts the ring again from where they are together, rather than holding it full.
            let ids = Set(coming.map(\.id))
            dot.setProgress(coming.map(\.fractionCompleted).reduce(0, +) / Double(coming.count), restart: ids != comingIDs)
            comingIDs = ids
        }
        clearButton.isEnabled = all.contains { ![.downloading, .paused].contains($0.state) }
        clearButton.isHidden = true
        emptyNote.isHidden = !items.isEmpty
        emptyIcon.isHidden = true
        reposition()
        needsLayout = true
    }

    private func reposition() {
        if let place = placement { frame = place }
    }

    /// The width it has in the page's corner, open: the sidebar's usual width.
    private var cornerWidth: CGFloat { (controller?.root.sidebarWidth ?? 0) - Tokens.Metric.sidebarPadding * 2 }

    /// Where it goes for what it shows now: folded, the corner's button itself.
    private var placement: NSRect? {
        guard let controller, let anchor else { return nil }
        if isFolded { return anchor.convert(anchor.bounds, to: controller.root.overlay) }
        let body = rows.isEmpty ? emptyHeight : CGFloat(rows.count) * (rowHeight + rowGap) - rowGap
        let height = top + body + footer
        // Sidebar hidden: under the stand-in Downloads button in the page's top corner, at the sidebar's usual width;
        // opened by a download landing there, in that corner itself, with no button over it (`downloadsSpot`).
        guard controller.root.sidebarVisible || controller.root.isSidebarFloatingVisible else {
            let button = anchor.convert(anchor.bounds, to: controller.root.overlay)
            let width = cornerWidth
            // Its edge in line with the button's outer edge: the left one, or the right one for a sidebar on the right.
            let x = controller.root.sidebarOnRight ? button.maxX - width : button.minX
            let y = anchor === controller.downloadsSpot ? button.minY : button.maxY + Tokens.Space.x2
            return NSRect(x: x, y: y, width: width, height: height)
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
        return NSRect(x: x, y: top, width: Self.width, height: height)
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
        // Compact, the rows alone.
        for view in [title, more, folderButton] as [NSView] { view.isHidden = isCompact }
        var y = top
        if rows.isEmpty {
            let icon = Tokens.Space.x8
            emptyIcon.frame = NSRect(x: (bounds.width - icon) / 2, y: y + Tokens.Space.x2, width: icon, height: icon)
            // One quiet line, no picture.
            emptyNote.frame = NSRect(x: x, y: y + emptyNote.centeredY(in: emptyHeight), width: bounds.width - x - Tokens.Space.x3, height: emptyNote.lineHeight)
            y += emptyHeight
        }
        // Folded, the rows keep their open width out of sight, so they don't squeeze on the way.
        let rowWidth = (isFolded ? cornerWidth : bounds.width) - inset * 2
        for row in rows {
            row.frame = NSRect(x: inset, y: y, width: rowWidth, height: rowHeight)
            y += rowHeight + rowGap
        }
        dot.frame = isFolded ? bounds : NSRect(x: 0, y: 0, width: Tokens.Metric.floatingButton, height: Tokens.Metric.floatingButton)
        if !rows.isEmpty { y -= rowGap }
        folderButton.frame = NSRect(x: inset, y: y + Tokens.Space.x1, width: bounds.width - inset * 2, height: Tokens.Metric.rowHeight)
    }
}

/// Downloads folded to a round button in the page's corner (`DownloadsPanelView.isFolded`): the arrow in its circle,
/// with the space's accent filling round it as the downloads come, as on the sidebar's Downloads.
final class DownloadDotView: NSView {
    private let glyph = NSImageView()
    private let ring = CAShapeLayer()
    /// The toolbar's symbol size, as the stand-in button's arrow was.
    private static let glyphSize = Tokens.Symbol.glyph
    private var progress: CGFloat = 0

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        glyph.image = DownloadGlyph.image(.arrow, glyph: Self.glyphSize)
        glyph.imageScaling = .scaleNone
        glyph.contentTintColor = Tokens.Color.textSecondary
        addSubview(glyph)
        ring.fillColor = nil
        // A hair heavier than the glyph's line, so the accent covers it cleanly.
        ring.lineWidth = DownloadGlyph.line * DownloadGlyph.circle(glyph: Self.glyphSize) / DownloadGlyph.circle + 0.3
        ring.lineCap = .round
        ring.strokeEnd = 0
        layer?.addSublayer(ring)
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// The panel's own surface under it takes the pointer and clicks.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        let side = glyph.image?.size ?? .zero
        glyph.frame = NSRect(x: round((bounds.width - side.width) / 2), y: round((bounds.height - side.height) / 2), width: side.width, height: side.height)
        // On the glyph's own circle, starting at the top and running clockwise (y counts downward here).
        let d = DownloadGlyph.circle(glyph: Self.glyphSize)
        let path = CGMutablePath()
        path.addArc(center: CGPoint(x: glyph.frame.midX, y: glyph.frame.midY), radius: d / 2, startAngle: -.pi / 2, endAngle: 1.5 * .pi, clockwise: false)
        Tokens.Motion.withoutAnimation {
            ring.frame = bounds
            ring.path = path
            ring.strokeColor = cgColor(Brand.Theme.for(self).accent)
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        Tokens.Motion.withoutAnimation { ring.strokeColor = cgColor(Brand.Theme.for(self).accent) }
    }

    /// How far the downloads have come, 0…1: the ring only moves forward, easing from where it's drawn, unless
    /// `restart` (another download joined, and they're counted together from where they are).
    func setProgress(_ value: Double, restart: Bool = false) {
        let target = CGFloat(max(0.04, min(value, 1)))
        let to = restart ? target : max(progress, target)
        guard to != progress else { return }
        progress = to
        let ease = CABasicAnimation(keyPath: "strokeEnd")
        ease.fromValue = ring.presentation()?.strokeEnd ?? ring.strokeEnd
        ease.toValue = to
        ease.duration = 0.35
        ease.timingFunction = CAMediaTimingFunction(name: .linear)
        Tokens.Motion.withoutAnimation { ring.strokeEnd = to }
        ring.add(ease, forKey: "progress")
    }
}
