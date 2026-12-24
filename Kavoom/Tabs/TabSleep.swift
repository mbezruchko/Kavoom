import Foundation

/// When a background tab gives its memory back: it sleeps (its page is let go, its history and place kept) and loads
/// again where it was when you go back to it.
///
/// A reload is never quite free: a long page that builds itself (a forum thread far down, a feed) can come back
/// somewhere else, and a live one misses what came in. Safari never sleeps a tab on its own, and Edge waits two hours.
/// So a tab out of sight sleeps after an hour (Settings › Tabs chooses: a quarter of an hour to never), after a
/// quarter of an hour once more than 20 are awake, and after five minutes only while macOS says it's short of memory
/// (sooner Kavoom's choice of tab than macOS's choice of process), whatever the setting. Never while something you typed
/// is still in it.
///
/// Long before that, a few seconds out of sight with nothing going on, an ordinary tab is held still (`freezers`):
/// its page stops but stays, and goes on at once with no reload when you come back.
///
/// A favorite or pinned page sleeps as any tab does once unseen as long as the setting, but where tabs sleep to make room (many
/// awake, memory short) it goes last: only once no other tab is left to sleep, and on macOS's first memory warning,
/// which a Mac in everyday use gives often, one at a time. It's the page you keep coming back to.
///
/// A site you keep awake (its site controls, `KeepAwake`) never sleeps for being idle or one of many, favorite
/// or not. When memory is critically short it's the last to go: one at a time, and only once nothing else is left to
/// sleep, since a Mac that runs out ends a page itself, maybe the one you're looking at.
nonisolated enum TabSleep {
    struct Candidate: Sendable {
        let id: UUID
        /// How long since you last looked at it.
        let unseen: TimeInterval
        /// On screen, playing, in a call, or from a site that notifies.
        let mustStay: Bool
        let hasTypedText: Bool
        var isFavorite = false
        /// A pinned page's: sleeps as a favorite does.
        var isPinned = false
        /// From a site kept awake in its site controls.
        var keptAwake = false
        /// Loading: let it finish first (#305).
        var isLoading = false
        /// Held still already (`Tab.freeze`).
        var isFrozen = false
        /// In a window though not shown: drawn ahead, or kept playing out of sight.
        var inWindow = false
        /// Its page is still fetching something (a message on its way, a file going up, a draft being saved): held
        /// still only once that's done.
        var isBusy = false
    }

    /// Out of sight this long, an ordinary tab with nothing going on is held still (`Tab.freeze`): no processor time,
    /// back at once with no reload, long before it would sleep. Long enough for what a page does as you leave it (a
    /// draft saved a moment after the last key, a message sent), and a page still fetching waits on (`isBusy`).
    static let freezeIdle: TimeInterval = 10

    /// The tabs to hold still now. Not a favorite, a pinned page or a site kept awake: pages you expect to stay
    /// current (a mail's count, a chat), which only sleep, and late. Nor one that must stay, is loading or is in a
    /// window.
    static func freezers(_ tabs: [Candidate]) -> [UUID] {
        tabs.filter {
            !$0.mustStay && !$0.isLoading && !$0.isBusy && !$0.isFrozen && !$0.inWindow && !$0.isFavorite && !$0.isPinned && !$0.keptAwake
                && $0.unseen > freezeIdle
        }.map(\.id)
    }

    /// What macOS last said of memory, within `MemoryPressure.lasts`.
    enum Memory: Sendable {
        case normal
        /// Its warning: memory is getting short.
        case low
        /// Its critical level: it's about to take memory back by ending processes.
        case critical
    }

    /// Settings › Tabs: how long a tab out of sight stays awake. Never still lets tabs sleep while the Mac is short
    /// of memory.
    enum After: String, CaseIterable {
        case quarterHour, halfHour, hour, never

        var interval: TimeInterval? {
            switch self {
            case .quarterHour: 15 * 60
            case .halfHour: 30 * 60
            case .hour: 60 * 60
            case .never: nil
            }
        }

        var title: String {
            switch self {
            case .quarterHour: String(localized: "After 15 Minutes", comment: "A choice in Settings › Tabs for when tabs out of sight go to sleep.")
            case .halfHour: String(localized: "After 30 Minutes", comment: "A choice in Settings › Tabs for when tabs out of sight go to sleep.")
            case .hour: String(localized: "After an Hour", comment: "A choice in Settings › Tabs for when tabs out of sight go to sleep.")
            case .never: String(localized: "Only When Memory Is Short", comment: "A choice in Settings › Tabs for when tabs out of sight go to sleep: only when the Mac runs short of memory.")
            }
        }
    }

    static var after: After {
        get { After(rawValue: UserDefaults.standard.string(forKey: "SleepTabsAfter") ?? "") ?? .hour }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "SleepTabsAfter") }
    }

    /// How long out of sight before a tab sleeps, as chosen; nil only for memory.
    static var idle: TimeInterval? { after.interval }
    static let crowd = 20
    static let crowdedIdle: TimeInterval = 15 * 60
    static let lowOnMemoryIdle: TimeInterval = 5 * 60

    /// The tabs to sleep now, longest unseen first. `awake`: how many tabs have their page loaded, all told. `idle`:
    /// how long out of sight before one sleeps (`after`); with none, many tabs awake don't make one sleep either.
    static func sleepers(_ tabs: [Candidate], awake: Int, memory: Memory, idle: TimeInterval? = TabSleep.idle) -> [UUID] {
        let unseenTooLong = { (tab: Candidate) in idle.map { tab.unseen > $0 } ?? false }
        let crowded = { (tab: Candidate, awake: Int) in idle != nil && awake > crowd && tab.unseen > min(crowdedIdle, idle ?? crowdedIdle) }
        var awake = awake
        var out: [UUID] = []
        var keptAwake: UUID?
        let lowOnMemory = memory != .normal
        var kept: [Candidate] = []
        for tab in tabs.sorted(by: { $0.unseen > $1.unseen }) where !tab.mustStay && !tab.hasTypedText && !tab.isLoading {
            if tab.keptAwake {
                if memory == .critical, tab.unseen > lowOnMemoryIdle, keptAwake == nil { keptAwake = tab.id }
                continue
            }
            if tab.isFavorite || tab.isPinned {
                kept.append(tab)
                continue
            }
            guard unseenTooLong(tab) || (lowOnMemory && tab.unseen > lowOnMemoryIdle) || crowded(tab, awake) else { continue }
            out.append(tab.id)
            awake -= 1
        }
        // Favorites and pinned pages after every other tab, longest unseen first.
        let othersSleeping = !out.isEmpty
        var warnedOne = false
        for tab in kept {
            let warned = memory == .low && tab.unseen > lowOnMemoryIdle && !othersSleeping && !warnedOne
            guard unseenTooLong(tab) || (memory == .critical && tab.unseen > lowOnMemoryIdle) || warned
                    || crowded(tab, awake) else { continue }
            if warned { warnedOne = true }
            out.append(tab.id)
            awake -= 1
        }
        // A site kept awake gives way last: the longest unseen, one each time.
        if out.isEmpty, let keptAwake { out.append(keptAwake) }
        return out
    }
}

/// Sites whose tabs stay awake in the background, chosen in the site controls (Settings › Privacy › Sites lists
/// them). A site covers its subdomains, as the other choices for a site do. Not chosen in a private window, so a
/// private visit never ends up in the list; a private window's tabs still follow it.
enum KeepAwake {
    /// Where the list is kept; tests use their own.
    static var defaults: UserDefaults = .standard
    private static let key = "KeepAwakeSites"

    /// Hosts without "www.".
    static var sites: Set<String> {
        get { Set(defaults.stringArray(forKey: key) ?? []) }
        set { defaults.set(Array(newValue).sorted(), forKey: key) }
    }

    static func isOn(for url: URL?) -> Bool {
        guard let site = ContentBlocker.site(of: url) else { return false }
        return sites.contains { site == $0 || site.hasSuffix("." + $0) }
    }

    /// Whether the site controls offer the choice: for a web page, and not in a private window.
    static func isOffered(for url: URL?, isPrivate: Bool) -> Bool {
        !isPrivate && ["http", "https"].contains(url?.scheme?.lowercased() ?? "")
    }

    /// Off takes away whatever covered the site, its parent domain's choice included, so it's off here at once.
    static func set(_ on: Bool, for url: URL?) {
        guard let site = ContentBlocker.site(of: url) else { return }
        var kept = sites.filter { !(site == $0 || site.hasSuffix("." + $0)) }
        if on { kept.insert(site) }
        sites = kept
    }
}

/// Why a page's process ended. WebKit says (in its private `_WKProcessTerminationReason`) when it ended a page for
/// going over the memory or processor time it allows one; anything else looks like a crash to it, macOS taking the
/// memory back included, so a page that stops while the Mac is short of memory is put down to that.
nonisolated enum PageStop: Equatable, Sendable {
    case pageMemory, macMemory, processor, crash

    /// `lowOnMemoryAgo`: how long since macOS last said memory was short.
    init(webKitReason: Int?, lowOnMemoryAgo: TimeInterval?) {
        switch webKitReason {
        case 0: self = .pageMemory
        case 1: self = .processor
        default: self = (lowOnMemoryAgo ?? .infinity) < MemoryPressure.lasts ? .macMemory : .crash
        }
    }

    /// For Help › Report a Problem.
    var detail: String {
        switch self {
        case .pageMemory: "used too much memory"
        case .macMemory: "Mac low on memory"
        case .processor: "used too much CPU"
        case .crash: "crashed"
        }
    }

    /// Said over the page once it has loaded again, for the memory cases; a crash reload stays quiet, as before.
    var reloadedText: String? {
        switch self {
        case .pageMemory: String(localized: "This page was reloaded because it was using a lot of memory", comment: "Toast after a page loaded again because WebKit ended it for using too much memory.")
        case .macMemory: String(localized: "This page was reloaded because your Mac was low on memory", comment: "Toast after a page loaded again because macOS ended it while memory was short.")
        case .processor, .crash: nil
        }
    }
}

/// macOS saying memory is running short (before it starts ending processes): background tabs sleep sooner, and a
/// page that stops soon after is put down to it.
@MainActor
final class MemoryPressure {
    static let shared = MemoryPressure()
    /// How long after a warning the Mac counts as short of memory.
    nonisolated static let lasts: TimeInterval = 2 * 60

    private(set) var lastWarning: Date?
    /// The last time macOS said memory was critically short.
    private(set) var lastCritical: Date?
    private var source: DispatchSourceMemoryPressure?

    var isLow: Bool { lastWarning.map { Date().timeIntervalSince($0) < Self.lasts } ?? false }
    var isCritical: Bool { lastCritical.map { Date().timeIntervalSince($0) < Self.lasts } ?? false }
    var level: TabSleep.Memory { isCritical ? .critical : isLow ? .low : .normal }
    var warningAgo: TimeInterval? { lastWarning.map { Date().timeIntervalSince($0) } }

    func start() {
        guard source == nil else { return }
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak source] in
            let critical = source?.data.contains(.critical) == true
            MainActor.assumeIsolated { MemoryPressure.shared.warned(critical: critical) }
        }
        source.activate()
        self.source = source
    }

    func warned(critical: Bool) {
        let now = Date()
        // Noted once in a while: macOS can say it again and again. Going from its warning to critical is noted too.
        if !isLow || (critical && !isCritical) { Diagnostics.note("Mac low on memory", critical ? "critical" : "warning") }
        lastWarning = now
        if critical { lastCritical = now }
        SparePage.discard()
        guard TabSleep.looksAgain(at: now, lastLook: lastLook, lastLevel: lastLookLevel, level: level) else { return }
        lastLook = now
        lastLookLevel = level
        for controller in WindowManager.shared.controllers { controller.tabManager.sleepIdleTabs() }
    }

    /// When a warning last had every window look for tabs to sleep, and how short memory was then.
    private var lastLook: Date?
    private var lastLookLevel = TabSleep.Memory.normal
}

nonisolated extension TabSleep.Memory: Comparable {
    private var rank: Int {
        switch self {
        case .normal: 0
        case .low: 1
        case .critical: 2
        }
    }
    static func < (a: Self, b: Self) -> Bool { a.rank < b.rank }
}

nonisolated extension TabSleep {
    /// How long after one look for tabs to sleep, for memory, another warning brings no new one: macOS repeats its
    /// warning while memory stays short, and each look went through every tab again. Memory getting shorter (its
    /// warning turning critical) is looked at at once.
    static let warningRescan: TimeInterval = 30

    static func looksAgain(at now: Date, lastLook: Date?, lastLevel: Memory, level: Memory) -> Bool {
        guard let lastLook else { return true }
        return level > lastLevel || now.timeIntervalSince(lastLook) >= warningRescan
    }
}

/// Work that comes in a crowd, done a few at a time: macOS's memory warning, or a busy process shared by a site's
/// tabs, put dozens of tabs to sleep in one turn of the run loop, each taking its picture and taking down its page,
/// and Kavoom stopped answering for a second or more (#89). A key added again keeps its place and does the newer work.
@MainActor
final class StagedQueue<Key: Hashable> {
    private var order: [Key] = []
    private var work: [Key: () -> Void] = [:]
    private let perStep: Int
    private let interval: TimeInterval
    private var scheduled = false

    /// What's still waiting, first first.
    var pending: [Key] { order }

    init(perStep: Int = 2, interval: TimeInterval = 0.1) {
        self.perStep = perStep
        self.interval = interval
    }

    /// Done at the next turn of the run loop at the soonest, never inside the caller.
    func add(_ key: Key, _ run: @escaping () -> Void) {
        if work[key] == nil { order.append(key) }
        work[key] = run
        schedule(after: 0)
    }

    func remove(_ key: Key) {
        guard work.removeValue(forKey: key) != nil else { return }
        order.removeAll { $0 == key }
    }

    private func schedule(after delay: TimeInterval) {
        guard !scheduled else { return }
        scheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            MainActor.assumeIsolated {
                self?.scheduled = false
                self?.step()
            }
        }
    }

    private func step() {
        for _ in 0..<perStep {
            guard !order.isEmpty else { break }
            work.removeValue(forKey: order.removeFirst())?()
        }
        if !order.isEmpty { schedule(after: interval) }
    }
}

extension TabSleep {
    /// Every tab on its way to sleep, whichever window or watcher sent it: two at a time, a tenth of a second apart.
    @MainActor static let queue = StagedQueue<UUID>()
}

/// What a tab's page holds, or a sleeping one gave back, and how that's said where you point at it.
nonisolated enum SleepMemory {
    /// One tab's part of its page process's memory: WebKit runs a site's tabs in one process, so the tabs still awake
    /// in it share what it holds evenly. Nil when the process didn't say.
    static func share(footprint: UInt64?, tabsSharing: Int) -> UInt64? {
        guard let footprint, footprint > 0 else { return nil }
        return footprint / UInt64(max(1, tabsSharing))
    }

    /// "180 MB", "1.2 GB": rounded to a whole megabyte, or a tenth of a gigabyte, as it's only ever about that much.
    static func formatted(_ bytes: UInt64) -> String {
        let mb: UInt64 = 1 << 20, gb: UInt64 = 1 << 30
        let rounded = bytes < gb ? max(1, (bytes + mb / 2) / mb) * mb : (bytes * 10 + gb / 2) / gb * gb / 10
        let formatter = ByteCountFormatter()
        formatter.countStyle = .memory
        formatter.allowedUnits = [.useMB, .useGB]
        formatter.isAdaptive = false
        formatter.formattingContext = .middleOfSentence
        return formatter.string(fromByteCount: Int64(rounded))
    }

    /// Said of a running page in its hover card.
    static func inUseNote(_ bytes: UInt64) -> String {
        String(localized: "Using about \(formatted(bytes)) of memory.", comment: "Under a tab's title in its hover card while its page is running: about how much memory the page holds now, like 180 MB.")
    }

    /// Said of a tab Kavoom put to sleep: why, and about how much memory that gave back when it's known.
    static func note(forEnergy: Bool, freed: UInt64?) -> String {
        if let freed {
            let size = formatted(freed)
            return forEnergy
                ? String(localized: "Asleep to save energy. Freed about \(size).", comment: "Under a sleeping tab's title in its hover card, or its tooltip: Kavoom put it to sleep because it used a lot of energy in the background. The size is how much memory that gave back, like 180 MB.")
                : String(localized: "Asleep to save memory. Freed about \(size).", comment: "Under a sleeping tab's title in its hover card, or its tooltip: Kavoom put it to sleep because it wasn't used for a while or the Mac was low on memory. The size is how much memory that gave back, like 180 MB.")
        }
        return forEnergy
            ? String(localized: "Asleep to save energy.", comment: "Under a sleeping tab's title in its hover card, or its tooltip: Kavoom put it to sleep because it used a lot of energy in the background.")
            : String(localized: "Asleep to save memory.", comment: "Under a sleeping tab's title in its hover card, or its tooltip: Kavoom put it to sleep because it wasn't used for a while or the Mac was low on memory.")
    }
}

/// How often you come back to each site's tabs: every time one is shown counts, older returns weighing less (half as
/// much every `halfLife`), so a site you live in scores high and one you looked at once fades. Kept on this Mac
/// only, in "Tab Returns.json", never for a private window, and cleared with history. Measured for now, in the dev
/// build (`SleepStats`), to see whether sleep should go by it.
@MainActor
enum TabReturns {
    struct Entry: Codable, Equatable {
        var score: Double
        var at: Date
    }

    nonisolated static let halfLife: TimeInterval = 3 * 24 * 3600

    /// A site's score at `now`, from what it had at its last return.
    nonisolated static func decayed(_ entry: Entry, at now: Date) -> Double {
        entry.score * pow(0.5, max(0, now.timeIntervalSince(entry.at)) / halfLife)
    }

    /// One more return to a site, at `now`.
    nonisolated static func adding(to entry: Entry?, at now: Date) -> Entry {
        Entry(score: (entry.map { decayed($0, at: now) } ?? 0) + 1, at: now)
    }

    private static var entries: [String: Entry] = {
        guard let data = try? Data(contentsOf: file) else { return [:] }
        return (try? JSONDecoder().decode([String: Entry].self, from: data)) ?? [:]
    }()
    private static var file: URL { Paths.file("Tab Returns.json") }
    private static var saveWork: DispatchWorkItem?

    static func note(_ site: String, at now: Date = Date()) {
        entries[site] = adding(to: entries[site], at: now)
        scheduleSave()
    }

    static func score(of site: String?, at now: Date = Date()) -> Double {
        site.flatMap { entries[$0] }.map { decayed($0, at: now) } ?? 0
    }

    /// History cleared: which sites you come back to is history too.
    static func forget() {
        entries = [:]
        saveWork?.cancel()
        try? FileManager.default.removeItem(at: file)
    }

    private static func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem {
            MainActor.assumeIsolated {
                // Sites faded to nothing go: the file never grows past what you still come back to.
                let now = Date()
                entries = entries.filter { decayed($0.value, at: now) >= 0.05 }
                guard let data = try? JSONEncoder().encode(entries) else { return }
                let url = file
                DispatchQueue.global(qos: .utility).async {
                    try? data.write(to: url, options: .atomic)
                    Paths.makePrivate(url)
                }
            }
        }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: work)
    }
}

/// Measured in the dev build, to see whether sleep should go by how often you come back to a site (`TabReturns`):
/// how many tabs sleep and why, and how soon you come back to one, by how often its site is come back to. Counts
/// only, no sites, in "Sleep Stats.json".
@MainActor
enum SleepStats {
    /// How often a tab's site is come back to, by its `TabReturns` score as it slept.
    nonisolated enum Often: String { case rarely, sometimes, often }
    nonisolated static func often(_ score: Double) -> Often { score >= 5 ? .often : score >= 1 ? .sometimes : .rarely }

    /// How soon after it slept you came back to a tab.
    nonisolated enum Soon: String { case within5m, within30m, within2h, later }
    nonisolated static func soon(_ asleep: TimeInterval) -> Soon {
        asleep < 5 * 60 ? .within5m : asleep < 30 * 60 ? .within30m : asleep < 2 * 3600 ? .within2h : .later
    }

    /// Why it slept, from what `Tab.suspend` was told.
    nonisolated static func why(_ reason: String?) -> String {
        switch reason {
        case "unseen too long": "idle"
        case "more than \(TabSleep.crowd) tabs awake": "crowd"
        case "Mac low on memory": "memory"
        case EnergyWatch.sleepReason: "energy"
        default: "other"
        }
    }

    private static var counts: [String: Int] = {
        guard let data = try? Data(contentsOf: file) else { return [:] }
        return (try? JSONDecoder().decode([String: Int].self, from: data)) ?? [:]
    }()
    private static var file: URL { Paths.file("Sleep Stats.json") }
    private static var saveWork: DispatchWorkItem?

    static func slept(why: String, often: Often) { count("slept \(why) \(often.rawValue)") }

    static func cameBack(after asleep: TimeInterval, why: String, often: Often, wokeAhead: Bool) {
        count("back \(soon(asleep).rawValue) \(why) \(often.rawValue)")
        if wokeAhead { count("back ahead") }
    }

    private static func count(_ key: String) {
        counts[key, default: 0] += 1
        saveWork?.cancel()
        let work = DispatchWorkItem {
            MainActor.assumeIsolated {
                guard let data = try? JSONSerialization.data(withJSONObject: counts, options: [.prettyPrinted, .sortedKeys]) else { return }
                let url = file
                DispatchQueue.global(qos: .utility).async { try? data.write(to: url, options: .atomic) }
            }
        }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: work)
    }
}
