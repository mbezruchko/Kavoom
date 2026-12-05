import CoreGraphics
import CryptoKit
import Foundation
import IOKit.ps
import WebKit

/// Settings › AI Features › Search history by meaning: the command bar finds a page you visited by what it was about, in
/// any language, not only by words in its title or address ("статья про акторы в Swift" finds an English article on
/// Swift actors). Each page you stay on is read where it's shown (`MeaningPages`), cut into pieces, and turned into
/// vectors by EmbeddingGemma 2 on llama.cpp (`MeaningWorker`), on this Mac only; the vectors go in the profile's
/// `MeaningIndex`. Apple silicon only.
///
/// Like Pastemind's, reading goes easy: all at once only while the Mac sits idle on power, a page now and then
/// otherwise, nothing in Low Power Mode, with the Mac hot or its battery low. The model loads when there's something
/// to do and goes after two minutes without.
@MainActor
enum MeaningSearch {
    static var defaults: UserDefaults = .standard
    private static let key = "MeaningSearch"
    nonisolated private static let isTestHost = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    /// This Mac can: Apple silicon, and not the test host.
    nonisolated static var isAvailable: Bool {
        #if arch(arm64)
        !isTestHost
        #else
        false
        #endif
    }

    /// Off until turned on in Settings › AI Features.
    static var isOn: Bool {
        get { defaults.object(forKey: key) as? Bool ?? false }
        set {
            defaults.set(newValue, forKey: key)
            refresh()
        }
    }

    /// Reading pages and answering queries now.
    static var isActive: Bool { isAvailable && isOn }

    enum ModelState: Equatable {
        case unknown, looking, downloading(Double), ready, failed
    }
    private(set) static var model = ModelState.unknown { didSet { if model != oldValue { changed.send() } } }
    /// The model, what's read, or the setting changed.
    static let changed = Signal<Void>()

    private static var download: MeaningModelDownload?

    /// At launch, and when the setting changes: finds the model (downloading it if it's on and missing).
    static func refresh() {
        guard isActive else {
            download?.cancel()
            download = nil
            MeaningWorker.shared.setModel(nil)
            if model != .unknown { model = .unknown }
            changed.send()
            return
        }
        guard model == .unknown || model == .failed else { return }
        model = .looking
        Task.detached(priority: .utility) {
            let found = MeaningModel.located()
            await MainActor.run {
                guard isActive else { return }
                if let found {
                    MeaningWorker.shared.setModel(found)
                    model = .ready
                } else {
                    startDownload()
                }
            }
        }
    }

    private static func startDownload() {
        guard download == nil else { return }
        model = .downloading(0)
        let made = MeaningModelDownload(onProgress: { fraction in
            if case .downloading = model { model = .downloading(fraction) }
        }, onFinish: { result in
            download = nil
            switch result {
            case .success(let url):
                MeaningWorker.shared.setModel(url)
                model = .ready
            case .failure(let error):
                debugLog("meaning: model download failed: \(error)")
                model = .failed
            }
        })
        download = made
        made.start()
    }

    // MARK: Indexes

    private static var indexes: [UUID: MeaningIndex] = [:]

    /// The profile's index, opened on first use: beside its History.
    static func index(of profile: UUID) -> MeaningIndex {
        if let index = indexes[profile] { return index }
        let folder = folder(of: profile)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let index = MeaningIndex(path: folder.appendingPathComponent(indexName).path)
        indexes[profile] = index
        return index
    }

    private static let indexName = "Meaning.sqlite"
    private static func folder(of profile: UUID) -> URL { profile == Profile.defaultID ? Paths.support : Profiles.folder(of: profile) }

    /// The profile has pages read, or may have: its index is open or on disk.
    static func hasIndex(of profile: UUID) -> Bool {
        indexes[profile] != nil || FileManager.default.fileExists(atPath: folder(of: profile).appendingPathComponent(indexName).path)
    }

    /// A page's text, read where it was shown: queued to be made into vectors unless it reads as it did.
    static func read(url: URL, title: String, text: String, profile: UUID) {
        guard isActive else { return }
        let address = url.absoluteString
        let digest = SHA256.hash(data: Data((title + "\n" + text).utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        let index = index(of: profile)
        Task.detached(priority: .utility) {
            guard index.digest(of: address) != digest else { return }
            MeaningWorker.shared.add(MeaningWorker.Page(index: index, url: address, title: title, text: text, digest: digest))
        }
    }

    /// Pages taken out of History go from here too; nil: all of them. Off, only from pages read while it was on: with
    /// none, no index is made for nothing.
    static func forget(_ urls: [URL]?, profile: UUID) {
        guard isAvailable, isOn || hasIndex(of: profile) else { return }
        let index = index(of: profile)
        if let urls { index.remove(urls.map(\.absoluteString)) } else { index.removeAll() }
        MeaningWorker.shared.dropQueued(urls?.map(\.absoluteString), in: index)
        MeaningWorker.shared.forgetQueries()
    }

    // MARK: Search

    /// The pages closest in meaning to `query`, the closest first; empty when none stands out or search isn't ready.
    static func search(_ query: String, profile: UUID) async -> [URL] {
        guard isActive, model == .ready else { return [] }
        let index = index(of: profile)
        guard let vector = await MeaningWorker.shared.embed(query: query) else { return [] }
        let found = await Task.detached(priority: .userInitiated) { index.search(vector) }.value
        // Its vectors stay in memory while search is in use, and go two minutes after.
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 125) { index.unloadIfIdle(after: 120) }
        return found.compactMap { URL(string: $0.url) }
    }

    /// What Settings says under the switch: the model coming, or how many pages it has read.
    static func status(profile: UUID) -> String {
        guard isActive else { return "" }
        switch model {
        case .unknown, .looking: return ""
        case .downloading(let fraction):
            let done = fraction.formatted(.percent.precision(.fractionLength(0)))
            return String(localized: "Downloading the model (250 MB): \(done)", comment: "Under “Search history by meaning” in Settings › AI Features, while its model downloads. The value is how much is done, like 42%.")
        case .failed:
            return String(localized: "The model couldn’t be downloaded. Kavoom tries again when you next open it.", comment: "Under “Search history by meaning” in Settings › AI Features, when its model failed to download.")
        case .ready:
            let count = index(of: profile).pageCount()
            return String(localized: "Pages read: \(count)", comment: "Under “Search history by meaning” in Settings › AI Features: how many pages it has read so far.")
        }
    }
}

/// The model and the reading, on a queue of their own: one thing at a time, a query always before the next piece of a
/// page.
nonisolated final class MeaningWorker: @unchecked Sendable {
    static let shared = MeaningWorker()

    struct Page {
        let index: MeaningIndex
        let url: String
        let title: String
        let text: String
        let digest: String
    }

    private let queue = DispatchQueue(label: "app.mn.meaning", qos: .utility)
    private let lock = NSLock()
    // Guarded by `lock`.
    private var modelURL: URL?
    private var pages: [Page] = []
    private var queries: [(text: String, done: @Sendable ([Float]?) -> Void)] = []
    private var cache: [String: [Float]] = [:]
    private var cacheOrder: [String] = []
    private var looping = false
    private var nextPageAt: TimeInterval = 0
    private var closed = false
    // Only touched on `queue`.
    private var embedder: LlamaEmbedderBox?
    private var lastUse: TimeInterval = 0

    /// Pages waiting at most: past it, the oldest go (they're read again when visited again).
    private static let maxQueued = 200
    /// The model goes after this long without anything to do.
    private static let idleUnload: TimeInterval = 120
    private static let cacheSize = 128

    func setModel(_ url: URL?) {
        lock.withLock {
            modelURL = url
            if url == nil { pages.removeAll() }
        }
        if url == nil { queue.async { self.unload() } } else { kick() }
    }

    /// Kavoom is quitting: the model goes now, once the text it's on is done, and never loads again. `exit` tears down
    /// llama.cpp's Metal device, which aborts if a model's buffers are still alive.
    func close() {
        lock.withLock {
            closed = true
            modelURL = nil
            pages.removeAll()
        }
        queue.sync { unload() }
    }

    func add(_ page: Page) {
        lock.withLock {
            pages.removeAll { $0.url == page.url && $0.index === page.index }
            pages.append(page)
            if pages.count > Self.maxQueued { pages.removeFirst(pages.count - Self.maxQueued) }
        }
        kick()
    }

    /// Pages waiting to be read that History no longer has; nil: all of the index's.
    func dropQueued(_ urls: [String]?, in index: MeaningIndex) {
        lock.withLock {
            if let urls {
                let gone = Set(urls)
                pages.removeAll { $0.index === index && gone.contains($0.url) }
            } else {
                pages.removeAll { $0.index === index }
            }
        }
    }

    /// History changed: queries answered before aren't kept.
    func forgetQueries() {
        lock.withLock {
            cache.removeAll()
            cacheOrder.removeAll()
        }
    }

    func embed(query text: String) async -> [Float]? {
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let cached = lock.withLock({ cache[key] }) { return cached }
        let vector: [Float]? = await withCheckedContinuation { done in
            lock.withLock { queries.append((key, { done.resume(returning: $0) })) }
            kick()
        }
        if let vector {
            lock.withLock {
                cache[key] = vector
                cacheOrder.append(key)
                if cacheOrder.count > Self.cacheSize { cache[cacheOrder.removeFirst()] = nil }
            }
        }
        return vector
    }

    // MARK: On the queue

    private func kick() {
        let start = lock.withLock { () -> Bool in
            guard !looping else { return false }
            looping = true
            return true
        }
        if start { queue.async { self.loop() } }
    }

    /// Answers the queries, then reads one page if it's time to, and again until there's nothing to do now. It stops
    /// only in the same breath as it sees no query waiting, so one asked for meanwhile is never left behind.
    private func loop() {
        while true {
            while let query = lock.withLock({ queries.isEmpty ? nil : queries.removeFirst() }) {
                let vector = (try? loadedEmbedder()?.embed([MeaningPrompts.query(query.text)]))?.first
                lastUse = ProcessInfo.processInfo.systemUptime
                query.done(vector)
            }
            let pace = Self.pace()
            let now = ProcessInfo.processInfo.systemUptime
            let (page, wait, stop) = lock.withLock { () -> (Page?, TimeInterval?, Bool) in
                if !queries.isEmpty { return (nil, nil, false) }
                guard modelURL != nil, !pages.isEmpty else { looping = false; return (nil, nil, true) }
                if pace == .paused { looping = false; return (nil, 30, true) }
                if now < nextPageAt { looping = false; return (nil, nextPageAt - now, true) }
                return (pages.removeFirst(), nil, false)
            }
            if stop {
                if let wait { queue.asyncAfter(deadline: .now() + wait) { self.kick() } }
                scheduleUnload()
                return
            }
            guard let page else { continue }
            let started = ProcessInfo.processInfo.systemUptime
            read(page)
            lastUse = ProcessInfo.processInfo.systemUptime
            // Paced, a page takes about a tenth of the time: the GPU stays the page's and the video's.
            let next = Self.pace() == .free ? 0 : lastUse + max(3, (lastUse - started) * 9)
            lock.withLock { nextPageAt = next }
        }
    }

    /// The page's pieces one at a time (a query waiting is answered between two), then stored together.
    private func read(_ page: Page) {
        guard let embedder = loadedEmbedder() else { return }
        let pieces = MeaningIndex.pieces(of: page.text)
        let inputs = pieces.isEmpty ? [page.title] : pieces
        var vectors: [[Float]] = []
        for piece in inputs {
            guard !lock.withLock({ closed }) else { return }
            while let query = lock.withLock({ queries.isEmpty ? nil : queries.removeFirst() }) {
                query.done((try? embedder.embed([MeaningPrompts.query(query.text)]))?.first)
            }
            guard let vector = (try? embedder.embed([MeaningPrompts.document(piece, title: page.title)]))?.first else { return }
            vectors.append(vector)
        }
        page.index.store(url: page.url, digest: page.digest, vectors: vectors)
        DispatchQueue.main.async { MainActor.assumeIsolated { MeaningSearch.changed.send() } }
    }

    private func loadedEmbedder() -> LlamaEmbedderBox? {
        let (closed, url) = lock.withLock { (self.closed, modelURL) }
        guard !closed else { return nil }
        if let embedder { return embedder }
        guard let url else { return nil }
        embedder = LlamaEmbedderBox(model: url)
        return embedder
    }

    private func scheduleUnload() {
        queue.asyncAfter(deadline: .now() + Self.idleUnload + 1) {
            guard ProcessInfo.processInfo.systemUptime - self.lastUse >= Self.idleUnload else { return }
            let busy = self.lock.withLock { self.looping || !self.queries.isEmpty }
            guard !busy else { return }
            self.unload()
        }
    }

    private func unload() {
        embedder?.close()
        embedder = nil
    }

    // MARK: Going easy

    enum Pace { case free, paced, paused }

    /// Free: idle a minute on power. Paused: Low Power Mode, the Mac hot, or its battery under 20%. Paced otherwise.
    static func pace() -> Pace {
        let info = ProcessInfo.processInfo
        if info.isLowPowerModeEnabled || info.thermalState == .serious || info.thermalState == .critical { return .paused }
        let (onBattery, level) = battery()
        if onBattery, let level, level < 0.2 { return .paused }
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        return !onBattery && idle > 60 ? .free : .paced
    }

    private static func battery() -> (onBattery: Bool, level: Double?) {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String? else { return (false, nil) }
        let onBattery = type == kIOPSBatteryPowerValue
        let sources = (IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]) ?? []
        for source in sources {
            guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  let current = description[kIOPSCurrentCapacityKey] as? Double,
                  let maximum = description[kIOPSMaxCapacityKey] as? Double, maximum > 0 else { continue }
            return (onBattery, current / maximum)
        }
        return (onBattery, nil)
    }
}

/// The embedder where llama.cpp is linked (Apple silicon); nothing elsewhere.
nonisolated final class LlamaEmbedderBox: @unchecked Sendable {
    #if arch(arm64)
    private var embedder: LlamaEmbedder?
    #endif

    init?(model url: URL) {
        #if arch(arm64)
        do {
            embedder = try LlamaEmbedder.best(model: url)
        } catch {
            let reason = "\(error)"
            DispatchQueue.main.async { MainActor.assumeIsolated { debugLog("meaning: model didn't load: \(reason)") } }
            return nil
        }
        #else
        return nil
        #endif
    }

    func embed(_ texts: [String]) throws -> [[Float]] {
        #if arch(arm64)
        guard let embedder else { throw EmbedderUnavailable() }
        return try embedder.embed(texts)
        #else
        throw EmbedderUnavailable()
        #endif
    }

    func close() {
        #if arch(arm64)
        embedder?.close()
        embedder = nil
        #endif
    }

    struct EmbedderUnavailable: Error {}
}

/// Reads a page you stayed on for its text, where it's shown: its main part (its one article, or its `main`), whitespace made
/// single spaces, about ten thousand characters. Not a private window's, not a page History doesn't keep, not a
/// search's results, and not a page asking for a password.
@MainActor
enum MeaningPages {
    /// How long a page has to stay before it's read: what you only passed through isn't, and its text is there by
    /// then even where its pictures are still coming.
    static let dwell: TimeInterval = 5

    private static let script = """
    if (document.querySelector('input[type=password]')) return null;
    // The page's main part, or the one article in it (a README, a story) without what's around it; a feed has many
    // articles, and the page is all of them.
    const main = document.querySelector('main, [role=main]');
    const articles = (main || document).querySelectorAll('article');
    const root = articles.length === 1 ? articles[0] : main || document.body;
    const text = (root ? root.innerText : '').replace(/\\s+/g, ' ').trim();
    const meta = document.querySelector('meta[name=description], meta[property="og:description"]');
    const description = (meta && meta.content || '').trim();
    return {text: (description && !text.startsWith(description) ? description + ' ' : '') + text.slice(0, 12000)};
    """

    static func committed(_ tab: Tab) {
        guard MeaningSearch.isActive, !tab.isPrivate, let url = tab.url, HistoryStore.shouldRecord(url),
              !tab.showsErrorPage, !HistoryPage.isInternal(url), !SearchFolding.isSearchResultsPage(url) else { return }
        let profile = tab.profile.id
        DispatchQueue.main.asyncAfter(deadline: .now() + dwell) { [weak tab] in
            guard let tab, tab.url == url, let webView = tab.webView, !tab.isPrivate, !tab.showsErrorPage else { return }
            webView.runOwnScript(script, asFunction: true) { [weak tab] result in
                guard let tab, tab.url == url, case .success(let value) = result,
                      let text = (value as? [String: Any])?["text"] as? String else { return }
                let title = tab.title.trimmingCharacters(in: .whitespacesAndNewlines)
                guard text.count >= 80 || !title.isEmpty else { return }
                MeaningSearch.read(url: url, title: title, text: text, profile: profile)
            }
        }
    }
}
