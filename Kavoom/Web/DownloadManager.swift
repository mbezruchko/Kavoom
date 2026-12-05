import AppKit
import WebKit
import os

final class DownloadItem {
    enum State: Equatable { case downloading, paused, finished, failed, cancelled }

    let id = UUID()
    fileprivate(set) var filename: String
    fileprivate(set) var destination: URL?
    fileprivate(set) var state: State = .downloading
    fileprivate(set) var fractionCompleted: Double = 0
    fileprivate(set) var totalBytes: Int64 = 0
    fileprivate(set) var completedBytes: Int64 = 0
    var started = Date()
    fileprivate weak var download: WKDownload?
    fileprivate var progressObservation: NSKeyValueObservation?
    fileprivate var resumeData: Data?
    /// The file this download replaces once it's done; until then it goes to a hidden file beside it, so a failed
    /// or canceled download never costs you the one you had.
    fileprivate var replaces: URL?
    /// Set by a rule's Open: hand the finished file to its default app. Not saved with the item.
    fileprivate var opensWhenFinished = false
    /// Fetched by Kavoom itself over several connections, in place of WebKit (`SplitDownload`).
    fileprivate var split: SplitDownload?
    /// The name a split download takes once it's all here; until then it comes into a hidden file beside it.
    fileprivate var movesTo: URL?
    /// The page it was downloaded from, for the file's Where From.
    fileprivate var page: URL?
    /// The user agent its page sent, for fetching it in parts: by then a tab opened just for the file is gone.
    fileprivate var userAgent: String?
    /// How many connections a split download is coming over.
    fileprivate(set) var connections = 0
    /// Where a split download had got to, with that much on disk: kept while it's coming, so it can go on even after
    /// Kavoom quit unexpectedly.
    fileprivate var checkpoint: SplitDownload.Saved?
    /// A page's video or audio, fetched by yt-dlp rather than WebKit: what Try Again runs again.
    fileprivate(set) var media: MediaRequest?
    /// yt-dlp running for it now.
    fileprivate var mediaRun: MediaRun?
    /// It was still coming when Kavoom quit: listed after the next launch, to go on with.
    fileprivate var stoppedByQuit = false
    /// A live stream being recorded: since when. Nil while it waits for its stream to start.
    fileprivate(set) var recordingSince: Date?
    /// A recording you stopped, its file being finished.
    fileprivate(set) var isStopping = false
    /// A live stream, recorded until it's stopped or ends (`MediaChoice.isRecording`).
    var isRecording: Bool { media?.choice.isRecording == true }
    /// A recording still waiting for its stream to start.
    var isWaitingToStart: Bool { isRecording && recordingSince == nil && state == .downloading }
    let sourceURL: URL?
    /// Bytes a second, smoothed over the last few seconds, for "time left".
    fileprivate(set) var speed: Double = 0
    fileprivate var lastSample: (at: Date, bytes: Int64)?

    /// Why it stopped, in a few plain words, when it failed ("the connection dropped").
    fileprivate(set) var failure: String?

    /// Finished, but the file isn't where it was saved any more (deleted, or moved in Finder).
    var fileIsMissing: Bool {
        state == .finished && !(destination.map { FileManager.default.fileExists(atPath: $0.path) } ?? false)
    }

    /// Seconds until done at the current speed, once there's enough to tell.
    var secondsLeft: Double? {
        guard state == .downloading, speed > 1, totalBytes > completedBytes else { return nil }
        return Double(totalBytes - completedBytes) / speed
    }
    /// The data store it came from, so a paused download resumes with the same cookies (a private one's own).
    fileprivate weak var dataStore: WKWebsiteDataStore?
    /// From a private window: listed only in private windows, and forgotten when the last one closes.
    let isPrivate: Bool
    /// The profile it was downloaded in: only that profile's extensions see it (BridgeDownloads).
    let profile: UUID

    init(filename: String, sourceURL: URL?, isPrivate: Bool, profile: UUID = Profile.defaultID) {
        self.filename = filename
        self.sourceURL = sourceURL
        self.isPrivate = isPrivate
        self.profile = profile
    }

    #if DEBUG
    /// A download finished into `destination`, there or not, for tests.
    static func debugFinished(_ filename: String, at destination: URL, from source: URL? = nil) -> DownloadItem {
        let item = DownloadItem(filename: filename, sourceURL: source, isPrivate: false)
        item.destination = destination
        item.state = .finished
        return item
    }
    #endif
}

/// Files downloaded from pages. Saved straight to ~/Downloads, no questions asked.
final class DownloadManager: NSObject {
    static let shared = DownloadManager()

    private(set) var items: [DownloadItem] = []
    let changed = Signal<DownloadItem?>()

    /// Finished downloads are remembered between launches (never private ones), the newest 50, while the file is there.
    /// Paused ones too, with what WebKit needs to go on from where they stopped.
    private struct Saved: Codable {
        var filename: String
        var destination: URL
        var sourceURL: URL?
        var started: Date
        var totalBytes: Int64
        var completedBytes: Int64?
        var paused: Bool?
        var resumeData: Data?
        /// A paused download that replaces a file goes on into a hidden one beside it; this is the file it takes the
        /// place of once done. Missing in lists saved before it was kept.
        var replaces: URL?
        /// The profile it was downloaded in, when that isn't the first: a paused one goes on with that profile's
        /// sign-ins, and only that profile's extensions see it. Missing in lists saved before there were profiles.
        var profile: UUID?
        /// A paused download Kavoom was fetching in parts: what's still to come, and where it goes once done.
        var split: SplitDownload.Saved?
        var movesTo: URL?
        /// A video yt-dlp was fetching when Kavoom quit; `destination` is then the folder of its unfinished parts.
        var media: MediaRequest?
    }

    /// Where the list is kept between launches; nil keeps it in memory only (tests).
    private let listFile: URL?

    override convenience init() { self.init(listFile: Paths.downloads) }

    init(listFile: URL?) {
        self.listFile = listFile
        super.init()
        let saved = listFile.flatMap { JSONStore.load([Saved].self, from: $0) } ?? []
        items = saved.filter { FileManager.default.fileExists(atPath: $0.destination.path) }.map { entry in
            // One whose profile is gone is the first's, as its spaces are.
            let profile = entry.profile.flatMap { Library.shared.directory.profile($0) != nil ? $0 : nil } ?? Profile.defaultID
            let item = DownloadItem(filename: entry.filename, sourceURL: entry.sourceURL, isPrivate: false, profile: profile)
            item.destination = entry.destination
            item.totalBytes = entry.totalBytes
            item.started = entry.started
            if let media = entry.media {
                // Stopped by quitting: listed as stopped, Try Again goes on from the parts in its folder.
                item.destination = nil
                item.media = media
                item.page = media.page
                item.state = .failed
                item.stoppedByQuit = true
                item.failure = MediaFailure.quit.reason
                item.dataStore = Profiles.shared.profile(profile).store
                item.completedBytes = entry.completedBytes ?? 0
                return item
            }
            if entry.paused == true {
                item.state = .paused
                item.resumeData = entry.resumeData
                item.replaces = entry.replaces
                item.movesTo = entry.movesTo
                if let split = entry.split { item.split = makeSplit(split, for: item) }
                // One paused before there were profiles, or in the first, goes on in the first: never in whichever
                // profile's page happens to be in front.
                item.dataStore = Profiles.shared.profile(profile).store
                item.completedBytes = entry.completedBytes ?? 0
                item.fractionCompleted = entry.totalBytes > 0 ? Double(item.completedBytes) / Double(entry.totalBytes) : 0
            } else {
                item.state = .finished
                item.fractionCompleted = 1
                item.completedBytes = entry.totalBytes
            }
            return item
        }
        // Written when a download finishes or the list is cleared, not on every progress tick.
        token = changed.observe { [weak self] item in
            if item == nil || item?.state != .downloading { self?.save() }
        }
    }

    private var token: SignalToken?

    private func save() {
        // One Kavoom is fetching in parts is kept as paused, from its last checkpoint, and so is one that failed: if
        // Kavoom quits, unexpectedly or not, it's listed again to go on with, and its hidden file isn't left unseen.
        func splitToKeep(_ item: DownloadItem) -> SplitDownload.Saved? {
            switch item.state {
            case .paused, .failed: item.split?.snapshot
            case .downloading: item.split != nil ? item.checkpoint : nil
            case .finished, .cancelled: nil
            }
        }
        // A video yt-dlp was fetching when Kavoom quit is kept by the folder of its parts, to go on from there.
        func mediaToKeep(_ item: DownloadItem) -> MediaRequest? {
            item.stoppedByQuit && item.state == .failed ? item.media : nil
        }
        let kept = items.filter { !$0.isPrivate }
            .compactMap { item -> (DownloadItem, SplitDownload.Saved?)? in
                let split = splitToKeep(item)
                return [.finished, .paused].contains(item.state) || split != nil || mediaToKeep(item) != nil ? (item, split) : nil
            }
            .prefix(50).compactMap { item, split -> Saved? in
                let paused = item.state != .finished
                let media = mediaToKeep(item)
                return (media?.workFolder ?? item.destination).map {
                    Saved(filename: item.filename, destination: $0, sourceURL: item.sourceURL, started: item.started, totalBytes: item.totalBytes,
                          completedBytes: split?.plan.written ?? item.completedBytes, paused: paused ? true : nil, resumeData: paused ? item.resumeData : nil,
                          replaces: paused ? item.replaces : nil,
                          profile: item.profile == Profile.defaultID ? nil : item.profile,
                          split: split, movesTo: paused ? item.movesTo : nil, media: media)
                }
            }
        guard let listFile else { return }
        JSONStore.save(Array(kept), to: listFile)
    }

    var activeCount: Int { items.filter { $0.state == .downloading }.count }

    /// What a window lists: a private window its own downloads, a normal window everything else.
    func items(isPrivate: Bool) -> [DownloadItem] { items.filter { $0.isPrivate == isPrivate } }

    /// The last private window closed: its finished downloads leave the list (the files stay in Downloads).
    func forgetPrivate() {
        let before = items.count
        items.filter { $0.isPrivate && $0.state != .downloading && ($0.state == .paused || $0.split != nil || ($0.media != nil && $0.state != .finished)) }
            .forEach(discardPartial)
        items.removeAll { $0.isPrivate && $0.state != .downloading }
        if items.count != before { changed.send(nil) }
    }
    var overallProgress: Double {
        let active = items.filter { $0.state == .downloading }
        guard !active.isEmpty else { return 1 }
        return active.map(\.fractionCompleted).reduce(0, +) / Double(active.count)
    }

    /// Where downloads go: Downloads unless you picked another folder in Settings (and it's still there).
    static var folder: URL {
        get {
            if let path = UserDefaults.standard.string(forKey: "DownloadFolder"), FileManager.default.fileExists(atPath: path) {
                return URL(fileURLWithPath: path, isDirectory: true)
            }
            return FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        }
        set {
            let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
            UserDefaults.standard.set(newValue.standardizedFileURL == downloads.standardizedFileURL ? nil : newValue.path, forKey: "DownloadFolder")
        }
    }

    /// Ask with a save sheet each time instead of saving straight to Downloads.
    static var asksWhereToSave: Bool {
        get { UserDefaults.standard.bool(forKey: "DownloadsAskWhere") }
        set { UserDefaults.standard.set(newValue, forKey: "DownloadsAskWhere") }
    }

    /// Large files come over several connections when that's faster (`SplitDownload`). On unless turned off.
    static var splitsLargeFiles: Bool {
        get { UserDefaults.standard.object(forKey: "DownloadsSplitLargeFiles") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "DownloadsSplitLargeFiles") }
    }

    /// A download got its file and is under way: the window it came from shows it leaving for Downloads.
    let started = Signal<(DownloadItem, NSWindow?)>()
    private var windows: [ObjectIdentifier: NSWindow] = [:]
    /// The origin at download start; the tab may have navigated by the time the destination is decided, and it
    /// decides whether cookies may go along.
    private var origins: [ObjectIdentifier: String] = [:]
    /// The folder the last save sheet was pointed at, to start there next time.
    private var lastFolder: URL?

    /// Where a download was already told to go (Save Page As picked the place), so it isn't asked again.
    private var chosenDestinations: [ObjectIdentifier: URL] = [:]
    /// Downloads from a page a rule opened; that rule mustn't take the file too.
    private var ruleOpenedDownloads: Set<ObjectIdentifier> = []
    /// Downloads whose handoff question was put off; don't ask the same rule again.
    private var ruleDeclinedDownloads: Set<ObjectIdentifier> = []

    private static func isPrivate(_ download: WKDownload) -> Bool {
        !(download.webView?.configuration.websiteDataStore.isPersistent ?? false)
    }

@discardableResult
    func track(_ download: WKDownload, window: NSWindow?, saveTo destination: URL? = nil,
               openedByRule: Bool = false, rulesAlreadyDeclined: Bool = false) -> DownloadItem {
        let identifier = ObjectIdentifier(download)
        if openedByRule { ruleOpenedDownloads.insert(identifier) } else { ruleOpenedDownloads.remove(identifier) }
        if rulesAlreadyDeclined { ruleDeclinedDownloads.insert(identifier) } else { ruleDeclinedDownloads.remove(identifier) }
        if let destination { chosenDestinations[ObjectIdentifier(download)] = destination }
        download.delegate = self
        if let window { windows[ObjectIdentifier(download)] = window }
        let referrer = download.originalRequest?.value(forHTTPHeaderField: "Referer").flatMap { URL(string: $0) }
        origins[ObjectIdentifier(download)] = SiteOrigin.of(referrer) ?? SiteOrigin.of(download.webView?.url)
        let isPrivate = download.webView.map { !$0.configuration.websiteDataStore.isPersistent } ?? false
        let item = DownloadItem(filename: download.originalRequest?.url?.lastPathComponent ?? "Download", sourceURL: download.originalRequest?.url,
                                isPrivate: isPrivate, profile: Profiles.shared.profile(ofPage: download.webView).id)
        item.dataStore = download.webView?.configuration.websiteDataStore
        item.page = download.originalRequest?.mainDocumentURL
        item.userAgent = download.webView?.sentUserAgent
        attach(download, to: item)
        items.insert(item, at: 0)
        changed.send(item)
        return item
    }

    /// Follows a download's progress on its row: the first attempt, or the same row after a resume.
    private func attach(_ download: WKDownload, to item: DownloadItem) {
        item.download = download
        // A fast download reports hundreds of times a second; the row, the Dock and every window hear of it four
        // times a second, which is as often as anyone can read it.
        let lastSent = OSAllocatedUnfairLock(initialState: Date.distantPast)
        item.progressObservation = download.progress.observe(\.fractionCompleted) { [weak self, weak item] progress, _ in
            let fraction = progress.fractionCompleted
            let completed = progress.completedUnitCount
            let total = progress.totalUnitCount
            let due = lastSent.withLock { last -> Bool in
                let now = Date()
                guard fraction >= 1 || now.timeIntervalSince(last) >= 0.25 else { return false }
                last = now
                return true
            }
            guard due else { return }
            DispatchQueue.main.async {
                guard let item else { return }
                self?.report(item, fraction: fraction, completed: completed, total: total)
            }
        }
    }

    /// Progress on a download's row, with its speed smoothed over the last few seconds.
    private func report(_ item: DownloadItem, fraction: Double, completed: Int64, total: Int64) {
        let now = Date()
        if let last = item.lastSample {
            let elapsed = now.timeIntervalSince(last.at)
            if elapsed >= 0.5 {
                let instant = Double(max(0, completed - last.bytes)) / elapsed
                item.speed = item.speed == 0 ? instant : item.speed * 0.75 + instant * 0.25
                item.lastSample = (now, completed)
            }
        } else {
            item.lastSample = (now, completed)
        }
        item.fractionCompleted = fraction
        item.completedBytes = completed
        item.totalBytes = total
        changed.send(item)
    }

    private func item(for download: WKDownload) -> DownloadItem? {
        items.first { $0.download === download }
    }

    /// A paused download given up on: the part already downloaded goes too.
    private func discardPartial(_ item: DownloadItem) {
        // yt-dlp's parts are all in a folder of their own; whatever it finished is yours, and stays.
        if let media = item.media {
            item.mediaRun?.stop()
            item.mediaRun = nil
            item.stoppedByQuit = false
            try? FileManager.default.removeItem(at: media.workFolder)
            return
        }
        item.resumeData = nil
        item.split?.stop()
        item.split = nil
        if let destination = item.destination { try? FileManager.default.removeItem(at: destination) }
    }

    func cancel(_ item: DownloadItem) {
        if item.state == .paused {
            discardPartial(item)
            item.state = .cancelled
            changed.send(item)
            return
        }
        // Kavoom's own parts stop at once, and what's arrived goes: canceled is given up on, and Try Again starts over.
        // yt-dlp stops with whatever it started, and its unfinished parts go.
        if item.split != nil || item.media != nil {
            discardPartial(item)
            item.state = .cancelled
            item.speed = 0
            item.lastSample = nil
            changed.send(item)
            return
        }
        item.download?.cancel { [weak self] data in
            MainActor.assumeIsolated {
                item.resumeData = data
                item.state = .cancelled
                self?.changed.send(item)
            }
        }
    }

    /// Whether a download can stop for now and go on later: one fetched from a web address. A file the page made
    /// itself (blob:, data:) can only be canceled.
    func canPause(_ item: DownloadItem) -> Bool {
        // yt-dlp can't be paused, only stopped, and Try Again then goes on from its parts.
        item.state == .downloading && item.media == nil && ["http", "https"].contains(item.sourceURL?.scheme?.lowercased() ?? "")
    }

    /// Stops a download where it is, keeping what's arrived so far when the server lets it go on from there.
    func pause(_ item: DownloadItem) {
        if canPause(item), let split = item.split {
            split.stop()
            item.state = .paused
            item.speed = 0
            item.lastSample = nil
            changed.send(item)
            return
        }
        guard canPause(item), let download = item.download else { return }
        item.state = .paused
        item.progressObservation = nil
        item.speed = 0
        item.lastSample = nil
        changed.send(item)
        download.cancel { [weak self] data in
            MainActor.assumeIsolated {
                item.resumeData = data
                self?.changed.send(item)
            }
        }
    }

    /// Quitting: every download still coming in pauses where it is, and is written down with what's needed to go on
    /// after the next launch. `done` runs once they've all stopped, or after two seconds at most.
    func pauseAllForQuit(then done: @escaping () -> Void) {
        final class Countdown { var left = 0; var finished = false }
        let countdown = Countdown()
        let finish = { [weak self] in
            guard !countdown.finished else { return }
            countdown.finished = true
            // A recording still putting its file together by now stops as any other yt-dlp does.
            for item in self?.items ?? [] where !item.isPrivate && item.state == .downloading && item.media != nil {
                item.mediaRun?.stop()
                item.mediaRun = nil
                item.state = .failed
                item.stoppedByQuit = true
                item.failure = MediaFailure.quit.reason
            }
            self?.save()
            done()
        }
        // A private window's parts go: nothing of it is kept for the next launch.
        for item in items where item.isPrivate && item.state == .downloading && (item.split != nil || item.media != nil) { discardPartial(item) }
        // A recording finishes its file, as Stop does, and quitting waits for it a little (`finish` below).
        let recordings = items.filter { !$0.isPrivate && canStopRecording($0) }
        for item in recordings {
            countdown.left += 1
            mediaEnded[item.id] = { [weak item] in
                // It couldn't finish its file in time: listed after the next launch as stopped by quitting.
                if let item, item.state == .failed {
                    item.stoppedByQuit = true
                    item.failure = MediaFailure.quit.reason
                }
                countdown.left -= 1
                if countdown.left == 0 { finish() }
            }
            stopRecording(item, within: Self.quitWait)
        }
        // Any other yt-dlp stops, its parts kept, and the download is listed after the next launch as stopped, to go
        // on with.
        for item in items where !item.isPrivate && item.state == .downloading && item.media != nil && !recordings.contains(where: { $0 === item }) {
            item.mediaRun?.stop()
            item.mediaRun = nil
            item.state = .failed
            item.stoppedByQuit = true
            item.failure = MediaFailure.quit.reason
        }
        for item in items where !item.isPrivate && canPause(item) {
            if let split = item.split {
                split.stop()
                item.state = .paused
                continue
            }
            guard let download = item.download else { continue }
            countdown.left += 1
            item.state = .paused
            item.progressObservation = nil
            download.cancel { data in
                MainActor.assumeIsolated {
                    item.resumeData = data
                    countdown.left -= 1
                    if countdown.left == 0 { finish() }
                }
            }
        }
        if countdown.left == 0 { finish(); return }
        // Recordings get a little longer to put their files together.
        DispatchQueue.main.asyncAfter(deadline: .now() + (recordings.isEmpty ? 2 : Self.quitWait + 1)) { finish() }
    }

    /// How long quitting waits for a recording to finish its file.
    static let quitWait: TimeInterval = 10

    /// Goes on with a paused download in the same row: from where it stopped, or from the start when the server
    /// doesn't allow picking up partway.
    func resume(_ item: DownloadItem) {
        if item.state == .paused, item.split != nil {
            goOnSplit(item)
            return
        }
        guard item.state == .paused, let webView = webView(for: item) else { return }
        item.state = .downloading
        changed.send(item)
        let attach: @MainActor (WKDownload) -> Void = { [weak self] download in
            MainActor.assumeIsolated {
                download.delegate = self
                self?.attach(download, to: item)
                self?.changed.send(item)
            }
        }
        if let data = item.resumeData {
            item.resumeData = nil
            webView.resumeDownload(fromResumeData: data, completionHandler: attach)
        } else if let url = item.sourceURL {
            // Starting over: the new copy goes to the same file.
            if let destination = item.destination { restarts[url] = destination }
            item.completedBytes = 0
            item.fractionCompleted = 0
            webView.startDownload(using: URLRequest(url: url), completionHandler: attach)
        }
    }

    /// Downloads started over after a pause, by address, and the file each one already had.
    private var restarts: [URL: URL] = [:]

    /// A web view to resume in: one from a window of the same kind, else a hidden one on the download's own data
    /// store, kept until the download ends.
    /// A page to fetch it with on its own data store: an open tab of the same kind, else a hidden one, so a private
    /// download never uses another session's cookies.
    func webView(for item: DownloadItem) -> WKWebView? {
        guard let store = Self.store(for: item.dataStore, isPrivate: item.isPrivate, profile: item.profile) else { return nil }
        if let open = WindowManager.shared.controllers.first(where: { $0.tabManager.isPrivate == item.isPrivate })?.selectedWebView,
           open.configuration.websiteDataStore === store {
            return open
        }
        if let helper = helpers[item.id] { return helper }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = store
        let hidden = WKWebView(frame: .zero, configuration: configuration)
        helpers[item.id] = hidden
        return hidden
    }

    private var helpers: [UUID: WKWebView] = [:]

    /// The store a download is fetched again in: the one it was made in while that's still here, else its profile's
    /// (a download listed from before Kavoom started), never the store of whichever page is in front, which may be
    /// another profile's sign-ins. None for a private window's that's gone, or a profile that's been removed.
    static func store(for made: WKWebsiteDataStore?, isPrivate: Bool, profile: UUID) -> WKWebsiteDataStore? {
        if let made { return made }
        guard !isPrivate else { return nil }
        return Profiles.shared.listed(profile)?.store
    }

    // MARK: Kavoom's own parts

    /// The engine for a download Kavoom fetches in parts; what it says lands on the item's row.
    private func makeSplit(_ saved: SplitDownload.Saved, for item: DownloadItem) -> SplitDownload {
        SplitDownload(saved) { [weak self, weak item] split, event in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    // One stopped and replaced (paused, given up) may still have said something on its way out.
                    guard let self, let item, item.split === split else { return }
                    self.handle(event, for: item)
                }
            }
        }
    }

    private func handle(_ event: SplitDownload.Event, for item: DownloadItem) {
        switch event {
        case .progress(let written, let total):
            guard item.state == .downloading else { return }
            report(item, fraction: total > 0 ? Double(written) / Double(total) : 0, completed: written, total: total)
        case .connections(let count):
            item.connections = count
            debugLog("split download \(item.id.uuidString.prefix(8)): \(count) connection(s)")
        case .noted(let line):
            debugLog("split download \(item.id.uuidString.prefix(8)): \(line)")
        case .checkpoint(let saved):
            guard item.state == .downloading, !item.isPrivate else { return }
            item.checkpoint = saved
            save()
        case .finished:
            guard item.state == .downloading else { return }
            item.split = nil
            placeFinishedFile(item)
            complete(item)
        case .failed(let error, let changed):
            guard item.state == .downloading else { return }
            // The file on the server changed: what's here is of no use, and Try Again starts over in WebKit. The
            // row keeps naming the hidden file, now gone, never the name it was to take: removing the row removes
            // what it names, and that may be a file of yours it was to replace.
            if changed { discardPartial(item) }
            fail(item, error: error)
        }
    }

    /// Goes on with a download fetched in parts, from where it stopped, with its profile's sign-ins. False when its
    /// private window or profile is gone.
    @discardableResult
    private func goOnSplit(_ item: DownloadItem) -> Bool {
        guard let split = item.split, let store = Self.store(for: item.dataStore, isPrivate: item.isPrivate, profile: item.profile) else { return false }
        item.state = .downloading
        item.failure = nil
        item.speed = 0
        item.lastSample = nil
        changed.send(item)
        Task {
            let configuration = await Self.sessionConfiguration(for: store)
            guard item.split === split, item.state == .downloading else { return }
            split.start(configuration: configuration)
        }
        return true
    }

    /// Tries fetching a download in parts instead of WebKit: true once Kavoom's first part request came back as the
    /// same file and the download is under way here, so WebKit's copy is to be cancelled. False leaves it to WebKit.
    private func takeOver(_ download: WKDownload, item: DownloadItem, response: URLResponse, destination: URL, replacing: URL?) async -> Bool {
        // The page's own store, kept from when the download started: a tab opened just for the file has closed by
        // now, taking its web view.
        guard Self.splitsLargeFiles, let request = download.originalRequest, SplitDownload.mayTake(request: request, response: response),
              let http = response as? HTTPURLResponse, let address = http.url, let source = request.url,
              let store = Self.store(for: item.dataStore, isPrivate: item.isPrivate, profile: item.profile) else { return false }
        // A file being replaced already comes into a hidden one; otherwise a hidden one beside where it goes.
        let file = replacing != nil ? destination
            : destination.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString)-\(destination.lastPathComponent).download")
        let saved = SplitDownload.Saved(source: source, address: address, plan: SplitPlan(total: http.expectedContentLength),
                                        validators: SplitValidators(http),
                                        headers: SplitDownload.carriedHeaders(request, userAgent: item.userAgent ?? WebKitSetup.userAgent),
                                        file: file)
        // Not the item's until it's taken: paused or canceled while asking, WebKit's download is the one that stops.
        let split = makeSplit(saved, for: item)
        let configuration = await Self.sessionConfiguration(for: store)
        let taken = await split.begin(configuration: configuration)
        guard taken, item.state == .downloading, items.contains(where: { $0 === item }) else {
            if taken {
                split.stop()
                try? FileManager.default.removeItem(at: file)
            } else {
                Diagnostics.note("Download not split", site: address.host(), "the server didn't send the same file in parts", isPrivate: item.isPrivate)
            }
            return false
        }
        item.split = split
        item.connections = 1
        item.download = nil
        item.progressObservation = nil
        if replacing == nil {
            item.movesTo = destination
            item.destination = file
        }
        // Marked as from the web from the start, as WebKit's files are: the mark goes with it to its name.
        Self.markDownloaded(file, from: source, page: item.page, isPrivate: item.isPrivate)
        // Kept from the start, so its hidden file is never left unlisted.
        if !item.isPrivate {
            item.checkpoint = saved
            save()
        }
        return true
    }

    /// A session for fetching parts as the profile's pages would: its cookies (not "Strict" ones, which a link from
    /// another site wouldn't carry either) and its proxies, never another profile's or the Mac's shared ones.
    static func sessionConfiguration(for store: WKWebsiteDataStore) async -> URLSessionConfiguration {
        let cookies = await store.httpCookieStore.allCookies().filter { $0.sameSitePolicy != .sameSiteStrict }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 7 * 24 * 60 * 60
        configuration.httpMaximumConnectionsPerHost = 1
        configuration.proxyConfigurations = store.proxyConfigurations
        // Its own jar, holding the profile's cookies; what the file's server sets isn't kept (set before closing it,
        // since a closed jar takes nothing).
        let jar = configuration.httpCookieStorage
        cookies.forEach { jar?.setCookie($0) }
        jar?.cookieAcceptPolicy = .never
        return configuration
    }

    // MARK: A page's video or audio, through yt-dlp

    /// yt-dlp and ffmpeg as the next run finds them; tests put a stand-in here.
    var mediaTools: () -> MediaTools.Found = { MediaTools.locate() }

    /// A page's video or audio fetched by yt-dlp into the downloads folder (`MediaArguments`), listed as any download
    /// is: with its progress, Cancel, why it failed, and the file once it's here. `store` is the page's own, for its
    /// site's cookies; a private window's keeps its own.
    @discardableResult
    func startMedia(_ request: MediaRequest, store: WKWebsiteDataStore?, isPrivate: Bool, profile: UUID, window: NSWindow?) -> DownloadItem {
        let item = DownloadItem(filename: request.shownName, sourceURL: request.page, isPrivate: isPrivate, profile: profile)
        item.media = request
        item.page = request.page
        item.dataStore = store
        item.totalBytes = request.estimate ?? 0
        // A stream on now is recorded from here; one still to come once it starts.
        if request.choice.isRecording, !request.choice.waitsForStart { item.recordingSince = Date() }
        items.insert(item, at: 0)
        changed.send(item)
        started.send((item, window))
        runMedia(item)
        return item
    }

    /// Runs a stopped, failed or finished-but-moved video download again, in its row: yt-dlp goes on from the parts
    /// still in its folder. False when there's no yt-dlp to run.
    private func runMediaAgain(_ item: DownloadItem) -> Bool {
        guard item.media != nil, mediaTools().ytdlp != nil else { return false }
        item.mediaRun?.stop()
        item.mediaRun = nil
        item.state = .downloading
        item.failure = nil
        item.stoppedByQuit = false
        item.speed = 0
        item.lastSample = nil
        item.fractionCompleted = 0
        item.completedBytes = 0
        item.destination = nil
        item.isStopping = false
        item.recordingSince = item.isRecording && !(item.media?.choice.waitsForStart ?? false) ? Date() : nil
        changed.send(item)
        runMedia(item)
        return true
    }

    private func runMedia(_ item: DownloadItem) {
        guard let request = item.media else { return }
        let tools = mediaTools()
        guard let ytdlp = tools.ytdlp else {
            failMedia(item, .other)
            return
        }
        try? FileManager.default.createDirectory(at: request.workFolder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let folder = Self.folder
        Task {
            let cookies = await MediaCookies.file(from: item.dataStore, for: request.page)
            // Canceled or removed while the cookies were read.
            guard item.state == .downloading, item.media == request, items.contains(where: { $0 === item }) else {
                if let cookies { HandoffCookies.removeFile(cookies) }
                return
            }
            let arguments = MediaArguments.download(request, folder: folder, ffmpeg: tools.ffmpeg, cookies: cookies)
            let run = makeMediaRun(ytdlp, arguments: arguments, tools: tools, cookies: cookies, for: item)
            item.mediaRun = run
            if item.recordingSince != nil { watchRecordings() }
            do {
                try run.start()
            } catch {
                if let cookies { HandoffCookies.removeFile(cookies) }
                item.mediaRun = nil
                failMedia(item, .other)
            }
        }
    }

    /// yt-dlp for one download; what it says lands on the download's row.
    private func makeMediaRun(_ ytdlp: URL, arguments: [String], tools: MediaTools.Found, cookies: URL?, for item: DownloadItem) -> MediaRun {
        MediaRun(executable: ytdlp, arguments: arguments, environment: MediaTools.environment(tools), cookies: cookies) { [weak self, weak item] event in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, let item else { return }
                    self.handle(event, for: item)
                }
            }
        }
    }

    private func handle(_ event: MediaRun.Event, for item: DownloadItem) {
        guard item.state == .downloading, item.mediaRun != nil else { return }
        defer { if item.state != .downloading { mediaEnded[item.id]?(); mediaEnded[item.id] = nil } }
        switch event {
        case .progress(let tally) where item.isRecording:
            // A recording has no end to measure against: what's here so far, and for how long (`tickRecordings`).
            if item.recordingSince == nil {
                item.recordingSince = Date()
                watchRecordings()
            }
            item.completedBytes = max(item.completedBytes, tally.completed)
            item.totalBytes = 0
            item.fractionCompleted = 0
            item.speed = 0
            changed.send(item)
        case .progress(let tally):
            item.completedBytes = tally.completed
            item.totalBytes = tally.total
            item.fractionCompleted = tally.fraction
            item.speed = tally.speed
            changed.send(item)
        case .finished(let files):
            item.mediaRun = nil
            item.isStopping = false
            finishMedia(item, files: files.filter { FileManager.default.fileExists(atPath: $0.path) })
        case .failed(let failure) where item.isStopping && failure != .unfinished:
            // Stopped before yt-dlp had anything to keep: as if canceled.
            item.isStopping = false
            discardPartial(item)
            item.state = .cancelled
            changed.send(item)
        case .failed(let failure):
            item.mediaRun = nil
            item.isStopping = false
            failMedia(item, failure)
        }
    }

    // MARK: Recording a live stream

    /// Whether a recording can be stopped and keep what it has: once it's recording, and not already finishing.
    func canStopRecording(_ item: DownloadItem) -> Bool {
        item.state == .downloading && item.isRecording && item.recordingSince != nil && !item.isStopping && item.mediaRun != nil
    }

    /// Stops a recording the way Ctrl-C would: yt-dlp has ffmpeg finish the file with what it has and puts it in place,
    /// and the row then shows it. If that takes longer than `timeout` (by default a minute, and more for a long one,
    /// which takes longer to put together), it's stopped outright and says it couldn't finish.
    func stopRecording(_ item: DownloadItem, within timeout: TimeInterval? = nil) {
        guard canStopRecording(item), let run = item.mediaRun else { return }
        item.isStopping = true
        changed.send(item)
        run.finish(within: timeout ?? Self.finishingTime(for: item.completedBytes))
    }

    /// Long enough for ffmpeg to put a recording of this size together: a minute, and a second more for each 100 MB.
    static func finishingTime(for bytes: Int64) -> TimeInterval { 60 + Double(max(0, bytes)) / 100_000_000 }

    /// Called once a download that was coming ends, whichever way: quitting waits on recordings with these.
    private var mediaEnded: [UUID: () -> Void] = [:]
    private var recordingClock: Timer?

    /// Once a second while something records: how much is here (the files in its folder: ffmpeg says nothing until it's
    /// done) and for how long, on its row.
    private func watchRecordings() {
        guard recordingClock == nil else { return }
        recordingClock = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tickRecordings() }
        }
    }

    private func tickRecordings() {
        let recording = items.filter { $0.state == .downloading && $0.isRecording && $0.recordingSince != nil }
        guard !recording.isEmpty else {
            recordingClock?.invalidate()
            recordingClock = nil
            return
        }
        for item in recording {
            if !item.isStopping, let folder = item.media?.workFolder { item.completedBytes = max(item.completedBytes, Self.size(of: folder)) }
            changed.send(item)
        }
    }

    /// All the files in a folder, in bytes.
    static func size(of folder: URL) -> Int64 {
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey])
        var total: Int64 = 0
        while let file = files?.nextObject() as? URL {
            let values = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            if values?.isRegularFile == true { total += Int64(values?.fileSize ?? 0) }
        }
        return total
    }

    /// All here: the row names the file (or, for a list, the folder its files went into), its size, and Where From.
    private func finishMedia(_ item: DownloadItem, files: [URL]) {
        guard let first = files.first, let request = item.media else { failMedia(item, .stopped); return }
        let folder = first.deletingLastPathComponent()
        let destination = files.count == 1 && !request.choice.isPlaylist ? first : folder
        let size = files.compactMap { (try? FileManager.default.attributesOfItem(atPath: $0.path))?[.size] as? Int64 }.reduce(0, +)
        for file in files {
            Self.markDownloaded(file, from: request.page, page: request.page, isPrivate: item.isPrivate)
            DistributedNotificationCenter.default().post(name: .init("com.apple.DownloadFileFinished"), object: file.path)
        }
        try? FileManager.default.removeItem(at: request.workFolder)
        item.destination = destination
        item.filename = destination.lastPathComponent
        item.state = .finished
        item.fractionCompleted = 1
        item.speed = 0
        item.totalBytes = size
        item.completedBytes = size
        changed.send(item)
    }

    /// It stopped short, saying why. Its parts stay in their folder for Try Again.
    private func failMedia(_ item: DownloadItem, _ failure: MediaFailure) {
        item.state = .failed
        item.failure = failure.reason
        item.speed = 0
        item.lastSample = nil
        Diagnostics.note("Video download failed", site: item.sourceURL?.host(), failure.rawValue, isPrivate: item.isPrivate)
        changed.send(item)
    }

    func reveal(_ item: DownloadItem) {
        guard let url = item.destination else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func open(_ item: DownloadItem) {
        guard let url = item.destination, item.state == .finished else { return }
        NSWorkspace.shared.open(url)
    }

    /// Fetches a finished file again after it was deleted or moved, in the same place in the list.
    /// False when it can't be fetched again (not from the web, or a private window that's gone).
    @discardableResult
    func downloadAgain(_ item: DownloadItem) -> Bool {
        if item.media != nil { return runMediaAgain(item) }
        guard let url = item.sourceURL, ["http", "https"].contains(url.scheme?.lowercased() ?? ""), let webView = webView(for: item) else { return false }
        webView.startDownload(using: URLRequest(url: url), completionHandler: replace(item, from: webView))
        return true
    }

    /// Starts a failed or cancelled download again: from where it stopped when the server allows, in the same row
    /// and into the same file (WebKit doesn't ask where to save a resumed download), else from the start, the new
    /// attempt taking the old row's place.
    @discardableResult
    func retry(_ item: DownloadItem) -> Bool {
        if [.failed, .cancelled].contains(item.state), item.split != nil { return goOnSplit(item) }
        if [.failed, .cancelled].contains(item.state), item.media != nil { return runMediaAgain(item) }
        guard canRetry(item), let webView = webView(for: item) else { return false }
        if let data = item.resumeData {
            item.resumeData = nil
            item.failure = nil
            item.state = .downloading
            changed.send(item)
            webView.resumeDownload(fromResumeData: data) { [weak self] download in
                MainActor.assumeIsolated {
                    download.delegate = self
                    self?.attach(download, to: item)
                    self?.changed.send(item)
                }
            }
        } else if let url = item.sourceURL {
            webView.startDownload(using: URLRequest(url: url), completionHandler: replace(item, from: webView))
        }
        return true
    }

    /// The new attempt takes the old row's place, keeping the hidden page it runs on (if any) until it's done.
    private func replace(_ item: DownloadItem, from webView: WKWebView) -> @MainActor (WKDownload) -> Void {
        { [weak self] download in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.items.removeAll { $0 === item }
                let new = self.track(download, window: webView.window)
                if let helper = self.helpers.removeValue(forKey: item.id) { self.helpers[new.id] = helper }
            }
        }
    }

    /// What went wrong, the way you'd say it.
    static func reason(for error: Error) -> String? {
        let error = error as NSError
        if error.domain == NSURLErrorDomain {
            switch error.code {
            case NSURLErrorNotConnectedToInternet: return String(localized: "You’re offline", comment: "Why a download failed, under its name in the downloads panel.")
            case NSURLErrorNetworkConnectionLost, NSURLErrorTimedOut, NSURLErrorCannotConnectToHost: return String(localized: "The connection dropped", comment: "Why a download failed, under its name in the downloads panel.")
            case NSURLErrorCannotCreateFile, NSURLErrorCannotWriteToFile, NSURLErrorCannotOpenFile:
                return String(localized: "Couldn’t save it in that folder", comment: "Why a download failed, under its name in the downloads panel.")
            case NSURLErrorBadServerResponse, NSURLErrorResourceUnavailable, NSURLErrorFileDoesNotExist: return String(localized: "The site couldn’t send it", comment: "Why a download failed, under its name in the downloads panel.")
            case NSURLErrorUserAuthenticationRequired, NSURLErrorNoPermissionsToReadFile: return String(localized: "The site refused it", comment: "Why a download failed, under its name in the downloads panel.")
            default: break
            }
        }
        if (error.domain == NSPOSIXErrorDomain && error.code == Int(ENOSPC)) || (error.domain == NSCocoaErrorDomain && error.code == NSFileWriteOutOfSpaceError) {
            return String(localized: "Not enough space on your Mac", comment: "Why a download failed, under its name in the downloads panel.")
        }
        return nil
    }

    /// A file the page made itself (blob:, data:) can't be fetched again.
    var canRetry: (DownloadItem) -> Bool {
        { $0.split != nil || $0.media != nil || $0.resumeData != nil || ["http", "https"].contains($0.sourceURL?.scheme?.lowercased() ?? "") }
    }

    #if DEBUG
    /// gonedownload: a made-up download at the top of the list.
    func debugAdd(_ item: DownloadItem) {
        items.insert(item, at: 0)
        changed.send(nil)
    }
    #endif

    func remove(_ item: DownloadItem) {
        if item.state == .downloading { cancel(item) }
        if [.paused, .cancelled, .failed].contains(item.state) { discardPartial(item) }
        items.removeAll { $0 === item }
        changed.send(nil)
    }

    func clearFinished(isPrivate: Bool) {
        // Paused downloads stay, like ones still running: Clear never throws away a half-finished file. One that was
        // canceled or failed is given up for good, and the part it left behind goes with it.
        let cleared = items.filter { ![.downloading, .paused].contains($0.state) && $0.isPrivate == isPrivate }
        for item in cleared where [.cancelled, .failed].contains(item.state) { discardPartial(item) }
        items.removeAll { item in cleared.contains { $0 === item } }
        changed.send(nil)
    }

    /// Makes a site's filename safe: no "/" or ":", no control characters, and no invisible characters that reorder
    /// or hide text (a right-to-left override makes "invoice\u{202E}fdp.exe" read as "invoiceexe.pdf"; zero-width
    /// spaces hide between letters). Never a leading dot, never empty.
    nonisolated static func safeFilename(_ filename: String) -> String {
        let name = DownloadTokens.safeName(filename)
        return name.isEmpty ? "Download" : name
    }

    /// A free name in Downloads, also avoiding names given to downloads still in progress (their files don't
    /// exist yet), so two "report.pdf"s started together don't collide.
    static func uniqueDestination(for filename: String, avoiding taken: Set<String> = []) -> URL {
        uniqueDestination(for: filename, in: Self.folder, avoiding: taken)
    }

    /// Same, in the rule's folder.
    static func uniqueDestination(for filename: String, in folder: URL, avoiding taken: Set<String> = []) -> URL {
        let safe = safeFilename(filename)
        let base = (safe as NSString).deletingPathExtension
        let ext = (safe as NSString).pathExtension
        var candidate = folder.appendingPathComponent(safe)
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path) || taken.contains(candidate.path) {
            let name = ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)"
            candidate = folder.appendingPathComponent(name)
            n += 1
        }
        return candidate
    }

    /// A destination rule's save location: its folder, de-duplicated, or the normal location for an Open rule (saved,
    /// then opened). Nil when no folder is named or it's gone, so the setting decides as if no rule matched.
    /// `canOpen` is false in a private window for a rule not allowed there: still saved, never opened.
    static func place(for destination: DownloadDestination, folder: String, filename: String,
                      avoiding taken: Set<String> = [], canOpen: Bool = true) -> (destination: URL, openWhenFinished: Bool)? {
        switch destination {
        case .folder:
            let path = (folder as NSString).expandingTildeInPath
            guard !path.isEmpty else { return nil }
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isFolder), isFolder.boolValue else { return nil }
            return (uniqueDestination(for: filename, in: URL(fileURLWithPath: path, isDirectory: true), avoiding: taken), false)
        case .open:
            // Final check: apps, scripts, installers and archives are saved, never opened.
            let mayOpen = canOpen && !DownloadOpening.isRefused((filename as NSString).pathExtension)
            return (uniqueDestination(for: filename, avoiding: taken), mayOpen)
        }
    }

    /// The first destination rule for this file. Tokens in its folder are filled from this download before `place`
    /// decides.
    private static func rulePlace(url: URL, filename: String, response: URLResponse, download: WKDownload,
                                  avoiding taken: Set<String>) -> (destination: URL, openWhenFinished: Bool)? {
        guard let (rule, wanted) = DownloadRulesStore.shared.destination(for: url, filename: filename) else { return nil }
        let owner = (download.webView as? BrowserWebView)?.owner
        let values = HandoffValues(link: url,
                                   referrer: download.originalRequest?.value(forHTTPHeaderField: "Referer").flatMap { URL(string: $0) },
                                   filename: filename, mime: response.mimeType ?? "",
                                   space: owner.flatMap { Library.shared.space($0.spaceID)?.name } ?? "")
        return place(for: wanted, folder: DownloadTokens.expand(rule.action.folderPath, with: values), filename: filename,
                     avoiding: taken, canOpen: !isPrivate(download) || rule.runsInPrivateWindows)
    }

    /// Opens in the default app, as a Finder double-click would. Without one, the file stays in the downloads list.
    private func openWhenFinished(_ item: DownloadItem) {
        item.opensWhenFinished = false
        guard let url = item.destination, !DownloadOpening.isRefused(url.pathExtension) else { return }
        NSWorkspace.shared.open(url)
    }
}

extension DownloadManager: WKDownloadDelegate {
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String) async -> URL? {
        // Names taken by downloads still coming: their files, and the names they take once done.
        let inProgress = Set(items.filter { [.downloading, .paused].contains($0.state) }
            .flatMap { [$0.destination, $0.movesTo, $0.replaces].compactMap { $0?.path } })
        let name = suggestedFilename.isEmpty ? "Download" : suggestedFilename
        var destination = Self.uniqueDestination(for: name, avoiding: inProgress)
        let window = windows.removeValue(forKey: ObjectIdentifier(download))
        let startedAt = origins.removeValue(forKey: ObjectIdentifier(download))
        if let url = download.originalRequest?.url, let earlier = restarts.removeValue(forKey: url) {
            // A paused download started over: it replaces its own partial file.
            try? FileManager.default.removeItem(at: earlier)
            return earlier
        }
        // Download rules for downloads the navigation never saw: context-menu Download Linked File, or a page's
        // startDownload. Save Page As already chose its file. Handing off cancels WebKit's copy and removes its row.
        // Only page downloads can be handed off; pop-ups and extensions have no page to answer, so theirs stay in
        // Kavoom. A rule-opened page's download and a just-put-off one aren't offered again, or a rule that matches
        // its own file would loop.
        let identifier = ObjectIdentifier(download)
        defer {
            ruleOpenedDownloads.remove(identifier)
            ruleDeclinedDownloads.remove(identifier)
        }
        let ruleMayAsk = !ruleOpenedDownloads.contains(identifier) && !ruleDeclinedDownloads.contains(identifier)
        let owner = (download.webView as? BrowserWebView)?.owner
        if ruleMayAsk, let owner, chosenDestinations[ObjectIdentifier(download)] == nil,
           let url = download.originalRequest?.url,
           let rule = DownloadHandoff.firstMatch(url, appliesToLinks: false, filename: name,
                                                 isPrivate: !(download.webView?.configuration.websiteDataStore.isPersistent ?? false)) {
            var handoff = DownloadHandoff.Request(url: url, referrer: download.originalRequest?.value(forHTTPHeaderField: "Referer").flatMap { URL(string: $0) },
                                                  pageOrigin: startedAt ?? SiteOrigin.of(owner.url ?? download.webView?.url),
                                                  filename: DownloadTokens.filename(for: url, suggested: name),
                                                  space: Library.shared.space(owner.spaceID)?.name ?? "",
                                                  dataStore: download.webView?.configuration.websiteDataStore,
                                                  isPrivate: Self.isPrivate(download),
                                                  window: window, tab: owner)
            let decision = await DownloadHandoff.decide(rule, request: handoff, tab: owner, forDownload: true)
            handoff.place = decision.place
            switch decision.gate {
            case .handOff:
                let outcome = await DownloadHandoff.perform(rule, request: handoff)
                if outcome == .handedOff {
                    items.removeAll { $0.download === download }
                    changed.send(nil)
                    download.cancel { _ in }
                    return nil
                }
                if case .failed = outcome { DownloadHandoff.report(outcome, rule: rule, request: handoff) }
                // Matched but not taken: saved as usual.
            case .browser:
                break
            case .cancel:
                // Don't Allow: nothing saved, row removed.
                items.removeAll { $0.download === download }
                changed.send(nil)
                download.cancel { _ in }
                return nil
            }
        }
        var replacing: URL?
        var opensWhenFinished = false
        if let chosen = chosenDestinations.removeValue(forKey: ObjectIdentifier(download)) {
            destination = chosen
            // A name chosen ahead (an extension's download with "overwrite") only ever replaces a plain file there,
            // never a folder or a link: anything else there keeps its place and the download takes a new name.
            if FileManager.default.fileExists(atPath: chosen.path) {
                if Self.isPlainFile(chosen) { replacing = chosen } else {
                    destination = Self.uniqueDestination(for: chosen.lastPathComponent, avoiding: inProgress)
                }
            }
        } else if let url = download.originalRequest?.url,
                  let place = Self.rulePlace(url: url, filename: name, response: response, download: download, avoiding: inProgress) {
            // A file-type rule decides the location: its folder, or the normal one for an Open rule. Destinations
            // never stop the download.
            destination = place.destination
            opensWhenFinished = place.openWhenFinished
        } else if Self.asksWhereToSave {
            guard let chosen = await askWhere(name: destination.lastPathComponent, in: window) else {
                // Cancelled in the sheet: no download, and nothing left in the list.
                items.removeAll { $0.download === download }
                changed.send(nil)
                return nil
            }
            destination = chosen
            // The sheet already asked about replacing a file of the same name; it's replaced when this one is done.
            if FileManager.default.fileExists(atPath: chosen.path) { replacing = chosen }
        }
        let shownName = destination.lastPathComponent
        if let replacing {
            destination = replacing.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString)-\(replacing.lastPathComponent).download")
        }
        if let item = item(for: download) {
            item.filename = shownName
            item.replaces = replacing
            item.destination = destination
            item.opensWhenFinished = opensWhenFinished
            changed.send(item)
            started.send((item, window))
            // A large file from a server that sends parts may come faster over several connections, fetched by
            // Kavoom; WebKit's own copy is then canceled.
            if await takeOver(download, item: item, response: response, destination: destination, replacing: replacing) {
                changed.send(item)
                return nil
            }
        }
        return destination
    }

    /// A file Kavoom already has in hand (the PDF viewer's), saved as any download is: into Downloads, or where you
    /// choose with that setting on; marked as downloaded; listed; and flown into the Downloads button. Nil when you
    /// cancel the save sheet.
    @discardableResult
    func save(_ data: Data, named name: String, from source: URL?, isPrivate: Bool, profile: UUID = Profile.defaultID, window: NSWindow?) async throws -> DownloadItem? {
        var destination = Self.uniqueDestination(for: name)
        if Self.asksWhereToSave {
            guard let chosen = await askWhere(name: destination.lastPathComponent, in: window) else { return nil }
            destination = chosen
        }
        try data.write(to: destination, options: .atomic)
        Self.markDownloaded(destination, from: source, page: source, isPrivate: isPrivate)
        let item = DownloadItem(filename: destination.lastPathComponent, sourceURL: source, isPrivate: isPrivate, profile: profile)
        item.destination = destination
        item.state = .finished
        item.fractionCompleted = 1
        item.totalBytes = Int64(data.count)
        item.completedBytes = item.totalBytes
        items.insert(item, at: 0)
        started.send((item, window))
        changed.send(item)
        DistributedNotificationCenter.default().post(name: .init("com.apple.DownloadFileFinished"), object: destination.path)
        return item
    }

    /// The standard save sheet, on the window the download came from.
    private func askWhere(name: String, in window: NSWindow?) async -> URL? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.directoryURL = lastFolder ?? Self.folder
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        let response: NSApplication.ModalResponse
        if let window, window.isVisible, window.attachedSheet == nil {
            response = await panel.beginSheetModal(for: window)
        } else {
            response = panel.runModal()
        }
        guard response == .OK, let url = panel.url else { return nil }
        lastFolder = url.deletingLastPathComponent()
        return url
    }

    /// A regular file, not a folder, a package or a link (looked at without following it).
    static func isPlainFile(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .isPackageKey]) else { return false }
        return values.isRegularFile == true && values.isSymbolicLink != true && values.isPackage != true
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let item = item(for: download) else { return }
        helpers[item.id] = nil
        item.progressObservation = nil
        if item.page == nil { item.page = download.originalRequest?.mainDocumentURL }
        placeFinishedFile(item)
        complete(item)
    }

    /// Done, so the file takes its name: the place of the file it replaces, or the name it was coming in under.
    private func placeFinishedFile(_ item: DownloadItem) {
        let fileManager = FileManager.default
        if let target = item.replaces, let temporary = item.destination {
            // Rechecked, since the folder may have changed during the download. A replaced file goes to the Trash;
            // anything else in the way gets a unique name beside it instead of keeping the hidden temp name.
            if Self.isPlainFile(target), (try? fileManager.trashItem(at: target, resultingItemURL: nil)) != nil,
               (try? fileManager.moveItem(at: temporary, to: target)) != nil {
                item.destination = target
            } else {
                let beside = Self.uniqueDestination(for: target.lastPathComponent, in: target.deletingLastPathComponent())
                if (try? fileManager.moveItem(at: temporary, to: beside)) != nil { item.destination = beside }
            }
            item.replaces = nil
        } else if let target = item.movesTo, let temporary = item.destination {
            // Nothing is replaced: a file that turned up at its name meanwhile keeps it, and this one goes beside it.
            let place = fileManager.fileExists(atPath: target.path)
                ? Self.uniqueDestination(for: target.lastPathComponent, in: target.deletingLastPathComponent()) : target
            if (try? fileManager.moveItem(at: temporary, to: place)) != nil { item.destination = place }
            item.movesTo = nil
        }
    }

    /// A download that's all here: listed as done at its real size, marked as from the web, and opened if a rule
    /// says so.
    private func complete(_ item: DownloadItem) {
        item.state = .finished
        item.fractionCompleted = 1
        item.speed = 0
        // The file's real size: a download that had to start over after a pause counts its first bytes twice.
        if let path = item.destination?.path, let size = (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? Int64 {
            item.totalBytes = size
            item.completedBytes = size
        }
        if let destination = item.destination {
            Self.markDownloaded(destination, from: item.sourceURL, page: item.page, isPrivate: item.isPrivate)
            // Bounce the Downloads stack in the Dock, like every Mac browser.
            DistributedNotificationCenter.default().post(name: .init("com.apple.DownloadFileFinished"), object: destination.path)
        }
        changed.send(item)
        if item.opensWhenFinished { openWhenFinished(item) }
    }

    /// Marks a finished file as downloaded from the web by Kavoom, as Safari does. WebKit marks it as from the
    /// internet but names no app, so opening it asked about a file "created by the app (null)". A private window's
    /// download names no addresses.
    static func markDownloaded(_ file: URL, from source: URL?, page: URL?, isPrivate: Bool) {
        var properties: [String: Any] = [
            kLSQuarantineTypeKey as String: kLSQuarantineTypeWebDownload as String,
            kLSQuarantineAgentNameKey as String: Brand.name,
            kLSQuarantineAgentBundleIdentifierKey as String: Bundle.main.bundleIdentifier ?? "app.mn",
            kLSQuarantineTimeStampKey as String: Date(),
        ]
        if !isPrivate {
            if let source { properties[kLSQuarantineDataURLKey as String] = source }
            if let page { properties[kLSQuarantineOriginURLKey as String] = page }
        }
        var url = file
        var values = URLResourceValues()
        values.quarantineProperties = properties
        try? url.setResourceValues(values)
        // Where it came from, as Safari and Chrome note it: Finder's Get Info shows it under Where From. macOS keeps
        // no addresses in the quarantine note above, so this is where they're kept.
        if !isPrivate {
            let froms = [source, page].compactMap { $0?.absoluteString }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            if !froms.isEmpty, let plist = try? PropertyListSerialization.data(fromPropertyList: froms, format: .binary, options: 0) {
                _ = plist.withUnsafeBytes { setxattr(file.path, "com.apple.metadata:kMDItemWhereFroms", $0.baseAddress, plist.count, 0, 0) }
            }
        }
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        // A failed or cancelled download never reaches the destination decision; clear its state here.
        origins.removeValue(forKey: ObjectIdentifier(download))
        windows.removeValue(forKey: ObjectIdentifier(download))
        chosenDestinations.removeValue(forKey: ObjectIdentifier(download))
        guard let item = item(for: download) else { return }
        // Pausing cancels the transfer underneath; the row stays paused, with what's needed to go on.
        if item.state == .paused { return }
        item.resumeData = resumeData
        // Gave up (not paused): the hidden file goes, and the file it would have replaced stays as it was.
        if item.replaces != nil, resumeData == nil, let temporary = item.destination {
            try? FileManager.default.removeItem(at: temporary)
        }
        fail(item, error: error)
    }

    /// It stopped short: failed, saying why in a few words, unless you canceled it.
    private func fail(_ item: DownloadItem, error: Error) {
        helpers[item.id] = nil
        item.progressObservation = nil
        item.speed = 0
        item.lastSample = nil
        if item.state != .cancelled {
            item.state = .failed
            item.failure = Self.reason(for: error)
            Diagnostics.note("Download failed", site: item.sourceURL?.host(), Diagnostics.describe(error as NSError), isPrivate: item.isPrivate)
        }
        changed.send(item)
    }
}
