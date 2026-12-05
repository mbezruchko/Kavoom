import Foundation

// yt-dlp and ffmpeg on this Mac, and which pages yt-dlp can download from: the tools found where Homebrew, MacPorts
// or pipx put them (an app opened from Finder doesn't get the shell's PATH), or Kavoom's own copy of yt-dlp; and the
// address patterns of yt-dlp's site extractors, read once from the installed yt-dlp and kept, so whether a page gets
// the button is decided without running anything.

// MARK: - The tools

nonisolated enum MediaTools {
    struct Found: Equatable, Sendable {
        var ytdlp: URL?
        var ffmpeg: URL?
        /// `ytdlp` is the copy Kavoom installed (and keeps up to date), not one of yours.
        var isKavoomsCopy = false
    }

    /// Unit tests run inside the app: nothing there runs the yt-dlp installed on the Mac.
    static let isTestHost = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    /// Where Kavoom keeps its own copy of yt-dlp, and what it knows about it.
    static var folder: URL { Paths.support.appendingPathComponent("Tools", isDirectory: true) }
    static var kavoomCopy: URL { folder.appendingPathComponent("yt-dlp") }

    /// Where a Mac's package managers put command-line tools, in the order they're looked in.
    static func places(home: URL) -> [URL] {
        ["/opt/homebrew/bin", "/usr/local/bin", "/opt/local/bin"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            + [home.appendingPathComponent(".local/bin", isDirectory: true)]
    }

    /// yt-dlp and ffmpeg as found now: yours first, else Kavoom's copy of yt-dlp. ffmpeg is never Kavoom's to install.
    static func locate(home: URL = FileManager.default.homeDirectoryForCurrentUser, kavoomCopy: URL = kavoomCopy,
                       isExecutable: (String) -> Bool = FileManager.default.isExecutableFile(atPath:)) -> Found {
        let places = places(home: home)
        func find(_ name: String) -> URL? {
            places.map { $0.appendingPathComponent(name) }.first { isExecutable($0.path) }
        }
        var found = Found(ytdlp: find("yt-dlp"), ffmpeg: find("ffmpeg"))
        if found.ytdlp == nil, isExecutable(kavoomCopy.path) {
            found.ytdlp = kavoomCopy
            found.isKavoomsCopy = true
        }
        return found
    }

    /// The environment yt-dlp runs in: the app's, with the package managers' folders on PATH, so it finds what it
    /// looks for itself (Deno, which YouTube needs, and ffprobe beside ffmpeg).
    static func environment(_ found: Found, base: [String: String] = ProcessInfo.processInfo.environment,
                            home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [String: String] {
        var environment = base
        var path = places(home: home).map(\.path)
        if let ffmpeg = found.ffmpeg?.deletingLastPathComponent().path, !path.contains(ffmpeg) { path.insert(ffmpeg, at: 0) }
        environment["PATH"] = (path + [base["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"]).joined(separator: ":")
        // Never its own plugins: Kavoom's runs are what Kavoom asked for, nothing more.
        environment["YTDLP_NO_PLUGINS"] = "1"
        return environment
    }

    // MARK: Keeping Kavoom's copy up to date

    private static let updatedKey = "MediaToolsUpdated"
    /// How often Kavoom's copy asks yt-dlp's releases for a newer one.
    static let updateEvery: TimeInterval = 7 * 24 * 60 * 60

    /// Whether it's time to look for a newer yt-dlp: only for Kavoom's own copy (a Homebrew one is Homebrew's to
    /// update), and at most once a week.
    static func updateIsDue(_ found: Found, last: Date?, now: Date = Date()) -> Bool {
        guard found.isKavoomsCopy else { return false }
        guard let last else { return true }
        return now.timeIntervalSince(last) >= updateEvery
    }

    /// Updates Kavoom's copy with yt-dlp's own `-U`, in the background, when it's due. yt-dlp checks what it downloads
    /// against the release's checksums itself.
    static func updateIfDue(_ found: Found) {
        let defaults = UserDefaults.standard
        guard !isTestHost, updateIsDue(found, last: defaults.object(forKey: updatedKey) as? Date), let ytdlp = found.ytdlp else { return }
        defaults.set(Date(), forKey: updatedKey)
        let process = MediaProcess(executable: ytdlp, arguments: ["--ignore-config", "-U"], environment: environment(found)) { ended in
            guard ended.status == 0 else { return }
            // A new version may know other sites.
            MediaSites.shared.reload()
        }
        try? process.start()
    }

    /// The copy was just installed: it's new, so the week starts now.
    static func installed() {
        UserDefaults.standard.set(Date(), forKey: updatedKey)
        MediaSites.shared.reload()
    }
}

// MARK: - Python patterns in ICU

/// yt-dlp's address patterns are Python `re` patterns; NSRegularExpression speaks ICU. Mostly the same language: what
/// differs is named groups (`(?P<name>…)`, `(?P=name)`, and ICU names allow no `_`), `[` and `&` inside a set (ICU
/// reads those as set operations), whitespace inside a set in a verbose pattern (Python keeps it, ICU drops it),
/// `\Z`, and conditionals (`(?(name)yes|no)`), which ICU has none of. A conditional becomes "either branch": the
/// pattern then matches a little more than yt-dlp's, which is fine for whether to offer the button.
nonisolated enum PythonRegex {
    static func icu(_ python: String) -> String {
        let s = Array(python)
        var out = ""
        var i = 0
        var names: [String: String] = [:]
        func name(_ python: String) -> String {
            if let made = names[python] { return made }
            let made = "g\(names.count)"
            names[python] = made
            return made
        }
        // Each open group: whether it's a conditional, and whether a `|` has been met at its own level.
        var groups: [(conditional: Bool, branches: Bool)] = []
        var verbose = false
        var inSet = false
        var setStart = false
        while i < s.count {
            let c = s[i]
            if inSet {
                if c == "\\", i + 1 < s.count {
                    out.append(c); out.append(s[i + 1]); i += 2; setStart = false; continue
                }
                if c == "]" {
                    // A `]` first in a set is the character itself.
                    out += setStart ? "\\]" : "]"
                    inSet = setStart
                    setStart = false
                    i += 1
                    continue
                }
                setStart = false
                if c == "[" || c == "&" || c == "#" || (c == "-" && i + 1 < s.count && s[i + 1] == "-") {
                    out += "\\" + String(c)
                } else if verbose, c == " " {
                    out += "\\x20"
                } else if verbose, c == "\n" {
                    out += "\\n"
                } else if verbose, c == "\t" {
                    out += "\\t"
                } else {
                    out.append(c)
                }
                i += 1
                continue
            }
            if c == "\\", i + 1 < s.count {
                out += s[i + 1] == "Z" ? "\\z" : String([c, s[i + 1]])
                i += 2
                continue
            }
            if verbose, c == "#" {
                while i < s.count, s[i] != "\n" { i += 1 }
                continue
            }
            if c == "[" {
                out.append(c)
                i += 1
                if i < s.count, s[i] == "^" { out.append("^"); i += 1 }
                inSet = true
                setStart = true
                continue
            }
            if c == "(" {
                let ahead = String(s[i..<min(i + 4, s.count)])
                if ahead == "(?P<", let close = s[(i + 4)...].firstIndex(of: ">") {
                    out += "(?<\(name(String(s[(i + 4)..<close])))>"
                    groups.append((false, false))
                    i = close + 1
                    continue
                }
                if ahead == "(?P=", let close = s[(i + 4)...].firstIndex(of: ")") {
                    out += "\\k<\(name(String(s[(i + 4)..<close])))>"
                    i = close + 1
                    continue
                }
                if ahead.hasPrefix("(?("), let close = s[(i + 3)...].firstIndex(of: ")") {
                    out += "(?:"
                    groups.append((true, false))
                    i = close + 1
                    continue
                }
                // Flags: `(?x)` for the whole pattern, `(?x:…)` for a part; either way the rest is read as verbose.
                if ahead.hasPrefix("(?") {
                    var j = i + 2
                    var flags = ""
                    while j < s.count, s[j].isLetter { flags.append(s[j]); j += 1 }
                    if flags.contains("x") { verbose = true }
                }
                groups.append((false, false))
                out.append(c)
                i += 1
                continue
            }
            if c == "|", !groups.isEmpty { groups[groups.count - 1].branches = true }
            if c == ")", let group = groups.popLast(), group.conditional, !group.branches {
                // `(?(name)yes)`: yes, or nothing.
                out += "|)"
                i += 1
                continue
            }
            out.append(c)
            i += 1
        }
        return out
    }

    /// The pattern compiled as ICU, or nil when it doesn't compile there.
    static func compile(_ python: String) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: icu(python))
    }
}

// MARK: - Which pages

/// Whether yt-dlp has a site extractor for an address. Its patterns are read from the yt-dlp installed, once per
/// version, and kept in Kavoom's Tools folder; until they are (or with no yt-dlp yet) a short list of the best-known
/// video sites stands in. Matching runs on a queue of its own, with every pattern compiled once.
nonisolated final class MediaSites: @unchecked Sendable {
    static let shared = MediaSites()

    /// The best-known sites, always there: what's offered before yt-dlp's own list is read, and after, should a
    /// pattern of these not survive the move to ICU.
    static let builtIn: [String] = [
        #"https?://(?:(?:www|m|music)\.)?youtube\.com/(?:watch\?|shorts/|live/|embed/|playlist\?)"#,
        #"https?://youtu\.be/[\w-]{11}"#,
        #"https?://(?:(?:www|player)\.)?vimeo\.com/(?:video/|(?:channels|groups|album)/[^/?#]+/(?:videos/)?)?\d+"#,
        #"https?://(?:(?:www|m)\.)?twitch\.tv/(?:videos/\d+|[^/?#]+/clip/[^/?#]+)"#,
        #"https?://clips\.twitch\.tv/[^/?#]+"#,
        #"https?://(?:(?:www|mobile)\.)?(?:twitter|x)\.com/[^/?#]+/status/\d+"#,
        #"https?://(?:www\.)?instagram\.com/(?:[^/?#]+/)?(?:p|reels?|tv)/[^/?#]+"#,
        #"https?://(?:(?:www|m)\.)?tiktok\.com/@[^/?#]+/video/\d+"#,
        #"https?://(?:vm|vt)\.tiktok\.com/\w+"#,
        #"https?://(?:\w+\.)?reddit\.com/r/[^/?#]+/comments/\w+"#,
        #"https?://(?:(?:www|m)\.)?soundcloud\.com/[^/?#]+/[^/?#]+"#,
        #"https?://[^/?#]+\.bandcamp\.com/(?:track|album)/[^/?#]+"#,
        #"https?://(?:(?:www|m)\.)?(?:vk\.com|vk\.ru|vkvideo\.ru)/(?:video|clip)-?\d+_\d+"#,
        #"https?://rutube\.ru/(?:video|shorts)/[0-9a-f]{32}"#,
        #"https?://dzen\.ru/(?:video/watch/|shorts/)[0-9a-f]+"#,
        #"https?://(?:www\.)?dailymotion\.com/video/[^/?#]+"#,
        #"https?://dai\.ly/\w+"#,
    ]

    /// Addresses no page about one video ever has: a pattern that matches these matches everything.
    static let anyPage = ["https://example.com/", "https://example.com/index.html", "https://example.com/a/b/c?d=e#f"]

    private let queue = DispatchQueue(label: "app.kavoom.media-sites", qos: .userInitiated)
    // On `queue` only.
    private var patterns: [NSRegularExpression] = []
    private var loaded = false
    private var reading = false
    /// The last answers, by address, so a tab you come back to has its button at once. Never a private page's.
    private let lock = NSLock()
    private var answers: [String: Bool] = [:]
    private var answerOrder: [String] = []

    /// Every pattern, compiled; those that don't compile in ICU, or match any page at all, are left out.
    static func compile(_ python: [String]) -> [NSRegularExpression] {
        python.compactMap { pattern in
            guard let regex = PythonRegex.compile(pattern) else { return nil }
            let general = anyPage.contains { page in
                regex.firstMatch(in: page, options: .anchored, range: NSRange(page.startIndex..., in: page)) != nil
            }
            return general ? nil : regex
        }
    }

    /// Whether any of `patterns` matches the address from its start, as yt-dlp's `re.match` does.
    static func matches(_ url: URL, in patterns: [NSRegularExpression]) -> Bool {
        let address = url.absoluteString
        let range = NSRange(address.startIndex..., in: address)
        return patterns.contains { $0.firstMatch(in: address, options: .anchored, range: range) != nil }
    }

    /// The front page of a site is never one video's page, though a site's feed pattern may match it (YouTube's
    /// home page is its recommended videos).
    static func isFrontPage(_ url: URL) -> Bool {
        url.path.isEmpty || url.path == "/"
    }

    /// A known answer for this address, at once.
    func known(_ url: URL) -> Bool? {
        lock.withLock { answers[url.absoluteString] }
    }

    /// Whether yt-dlp has an extractor for this address, answered on `queue`. A private page's answer isn't kept.
    func check(_ url: URL, isPrivate: Bool, answer: @escaping @Sendable (Bool) -> Void) {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""), !Self.isFrontPage(url) else { answer(false); return }
        queue.async { [self] in
            loadIfNeeded()
            let matched = Self.matches(url, in: patterns)
            if !isPrivate { remember(url.absoluteString, matched) }
            answer(matched)
        }
    }

    private func remember(_ address: String, _ matched: Bool) {
        lock.withLock {
            if answers.updateValue(matched, forKey: address) == nil { answerOrder.append(address) }
            if answerOrder.count > 200 { answers[answerOrder.removeFirst()] = nil }
        }
    }

    /// yt-dlp changed (installed, updated): its patterns are read again.
    func reload() {
        queue.async { [self] in
            loaded = false
            reading = false
            lock.withLock { answers = [:]; answerOrder = [] }
        }
    }

    /// The built-in list at once, and yt-dlp's own from what's kept or, for a version not seen yet, from yt-dlp itself
    /// in the background.
    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        let found = MediaTools.locate()
        var python = Self.builtIn
        // Tests run inside the app, and never run the yt-dlp on this Mac.
        if let ytdlp = found.ytdlp, !MediaTools.isTestHost {
            if let kept = MediaSiteList.load(for: ytdlp) {
                python += kept.patterns
            } else if !reading {
                reading = true
                MediaSiteList.export(with: ytdlp, environment: MediaTools.environment(found)) { [weak self] list in
                    guard let self else { return }
                    self.queue.async {
                        self.reading = false
                        guard let list else { return }
                        list.save()
                        self.patterns = Self.compile(Self.builtIn + list.patterns)
                        self.lock.withLock { self.answers = [:]; self.answerOrder = [] }
                    }
                }
            }
            MediaTools.updateIfDue(found)
        }
        patterns = Self.compile(python)
    }

    #if DEBUG
    /// For tests: how many patterns are in use.
    var debugCount: Int { queue.sync { patterns.count } }
    #endif
}

/// yt-dlp's site patterns as read from one yt-dlp, kept in Tools beside Kavoom's copy. Which yt-dlp it was is told by
/// its file (the real file a link leads to, its size and its date), so a new version is noticed without running it.
nonisolated struct MediaSiteList: Codable, Equatable, Sendable {
    var version: String
    var executable: String
    var size: Int64
    var modified: Double
    var patterns: [String]

    static var file: URL { MediaTools.folder.appendingPathComponent("yt-dlp-sites.json") }

    /// What tells this yt-dlp apart from another: the file a Homebrew link leads to has its version in its path.
    static func fingerprint(of executable: URL) -> (path: String, size: Int64, modified: Double)? {
        let real = executable.resolvingSymlinksInPath()
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: real.path),
              let size = attributes[.size] as? Int64, let date = attributes[.modificationDate] as? Date else { return nil }
        return (real.path, size, date.timeIntervalSince1970)
    }

    /// The kept list, if it's this yt-dlp's.
    static func load(for executable: URL, from file: URL = file) -> MediaSiteList? {
        guard let print = fingerprint(of: executable), let data = try? Data(contentsOf: file),
              let list = try? JSONDecoder().decode(MediaSiteList.self, from: data) else { return nil }
        return list.executable == print.path && list.size == print.size && list.modified == print.modified ? list : nil
    }

    func save(to file: URL = Self.file) {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(self) { try? data.write(to: file, options: .atomic) }
    }

    /// The few lines of Python, run inside yt-dlp as a plugin of Kavoom's own (the only way into a yt-dlp built as one
    /// file, which has no Python to run): every extractor's `_VALID_URL` but the generic one's, those that no longer
    /// work and search pages', printed as JSON after a mark, and then it's done, before yt-dlp does anything else.
    static let exporter = """
    import json, os, sys

    def _kavoom_sites():
        from yt_dlp.extractor import gen_extractor_classes
        from yt_dlp.version import __version__
        patterns = []
        for ie in gen_extractor_classes():
            name = str(ie.IE_NAME).lower()
            if ie.ie_key() == 'Generic' or not ie.working() or 'search' in name:
                continue
            found = getattr(ie, '_VALID_URL', None)
            for pattern in ([found] if isinstance(found, str) else list(found or ())):
                if isinstance(pattern, str) and ('http' in pattern or '//' in pattern):
                    patterns.append(pattern)
        sys.stdout.write('\(mark)' + json.dumps({'version': __version__, 'patterns': patterns}))
        sys.stdout.flush()
        os._exit(0)

    _kavoom_sites()
    """
    static let mark = "KAVOOM-SITES "

    /// What the exporter printed, or nil.
    static func parse(_ output: Data) -> (version: String, patterns: [String])? {
        let text = String(decoding: output, as: UTF8.self)
        guard let start = text.range(of: mark),
              let object = (try? JSONSerialization.jsonObject(with: Data(text[start.upperBound...].utf8))) as? [String: Any],
              let version = object["version"] as? String, let patterns = object["patterns"] as? [String], !patterns.isEmpty else { return nil }
        return (version, patterns)
    }

    /// Runs the exporter in `executable` (with no plugins but this one) and calls back with the list, or nil.
    static func export(with executable: URL, environment: [String: String], done: @escaping @Sendable (MediaSiteList?) -> Void) {
        guard let print = fingerprint(of: executable) else { done(nil); return }
        let fileManager = FileManager.default
        let folder = fileManager.temporaryDirectory.appendingPathComponent("KavoomSites-\(UUID().uuidString)", isDirectory: true)
        let package = folder.appendingPathComponent("kavoom/yt_dlp_plugins/postprocessor", isDirectory: true)
        do {
            try fileManager.createDirectory(at: package, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try Data(exporter.utf8).write(to: package.appendingPathComponent("kavoom_sites.py"))
        } catch {
            try? fileManager.removeItem(at: folder)
            done(nil)
            return
        }
        var environment = environment
        environment["YTDLP_NO_PLUGINS"] = nil
        let process = MediaProcess(executable: executable, arguments: ["--ignore-config", "--no-plugin-dirs", "--plugin-dirs", folder.path],
                                   environment: environment) { ended in
            try? FileManager.default.removeItem(at: folder)
            guard let read = parse(ended.output) else { done(nil); return }
            done(MediaSiteList(version: read.version, executable: print.path, size: print.size, modified: print.modified, patterns: read.patterns))
        }
        do {
            try process.start()
        } catch {
            try? fileManager.removeItem(at: folder)
            done(nil)
            return
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 60) { process.stop() }
    }
}

// MARK: - The page in front

nonisolated enum MediaDetection {
    /// How long a video or a sound must be for the page to count as having one, rather than a moving background.
    static let shortest: Double = 10

    /// Only web pages: never Kavoom's own, a file, or a page made in the browser.
    static func isOffered(_ url: URL?) -> Bool {
        guard let url, let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme), url.host() != nil else { return false }
        return true
    }

    /// A video of 10 seconds or more on the page, as its own script reported it (`PageVideos`): not a card's preview
    /// of another page, and not a live stream, which has no length.
    static func hasLongMedia(_ videos: [PageVideo]) -> Bool {
        videos.contains { video in
            guard let duration = video.duration, duration.isFinite else { return false }
            return duration >= shortest && !video.isInLink
        }
    }
}
