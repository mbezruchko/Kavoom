import CryptoKit
import Foundation
import WebKit

// A page's video or audio, downloaded with yt-dlp: what it found on the page (`MediaInfo`), the few plain choices
// made of that (`MediaOption`), the arguments each one runs with (`MediaArguments`), what yt-dlp says as it goes
// (`MediaOutput`, `MediaTally`), what it means when it stops short (`MediaFailure`), and the run itself
// (`MediaProcess`, `MediaRun`). yt-dlp only ever runs from an argument list, never a shell line, with
// `--ignore-config` so your own config can't add `--exec` or anything else that runs commands.

// MARK: - What yt-dlp found

/// One format yt-dlp can fetch, as far as the choices need it.
nonisolated struct MediaFormat: Equatable, Sendable {
    var id: String
    var ext: String
    var hasVideo: Bool
    var hasAudio: Bool
    /// The picture's smaller side, as yt-dlp's `res` sorts by and sites name it ("1080p" for a 1080×1920 short).
    var resolution: Int?
    var size: Int64?
    var bitrate: Double?

    var isAudioOnly: Bool { hasAudio && !hasVideo }
    var isVideoOnly: Bool { hasVideo && !hasAudio }
    var isWhole: Bool { hasVideo && hasAudio }

    /// From one of `formats` in yt-dlp's JSON. Nil for what's neither picture nor sound (storyboards) and for what's
    /// locked behind DRM, which yt-dlp can't fetch.
    init?(_ value: Any) {
        guard let o = value as? [String: Any], let id = o["format_id"] as? String else { return nil }
        if o["has_drm"] as? Bool == true { return nil }
        func number(_ key: String) -> Double? { (o[key] as? NSNumber)?.doubleValue }
        let vcodec = o["vcodec"] as? String, acodec = o["acodec"] as? String
        // "none" says there's none; a missing codec only that yt-dlp doesn't know which, so it counts, unless the
        // format's extension for that part says there's none.
        let video = vcodec.map { $0 != "none" } ?? (o["video_ext"] as? String != "none" && o["resolution"] as? String != "audio only")
        let audio = acodec.map { $0 != "none" } ?? (o["audio_ext"] as? String != "none")
        guard video || audio else { return nil }
        let width = number("width").map(Int.init), height = number("height").map(Int.init)
        let side: Int? = switch (width, height) {
        case let (w?, h?) where w > 0 && h > 0: min(w, h)
        case let (_, h?) where h > 0: h
        default: nil
        }
        self.init(id: id, ext: o["ext"] as? String ?? "", hasVideo: video, hasAudio: audio, resolution: side,
                  size: (number("filesize") ?? number("filesize_approx")).map { Int64($0) }, bitrate: number("tbr"))
    }

    init(id: String, ext: String, hasVideo: Bool, hasAudio: Bool, resolution: Int? = nil, size: Int64? = nil, bitrate: Double? = nil) {
        self.id = id
        self.ext = ext
        self.hasVideo = hasVideo
        self.hasAudio = hasAudio
        self.resolution = resolution
        self.size = size
        self.bitrate = bitrate
    }
}

/// What `yt-dlp -J` said about a page.
nonisolated struct MediaInfo: Equatable, Sendable {
    var title: String
    /// Seconds, when yt-dlp knows.
    var duration: Double?
    /// The page is a list (a playlist, a channel's videos, an album) rather than one video.
    var isPlaylist: Bool
    /// One video of a list, with the list in its address (YouTube's `list=`): the whole list can be had too.
    var inPlaylist: Bool
    var formats: [MediaFormat]
    /// A live stream, on now.
    var isLive: Bool
    /// A live stream or premiere that hasn't started yet.
    var isUpcoming: Bool
    /// When a live stream started, or when an upcoming one is to start.
    var startsAt: Date?
    /// Which of yt-dlp's extractors read it ("Youtube").
    var extractor: String
    /// Everything it has is locked behind DRM.
    var hasDRM: Bool

    /// The extractors that can record a live stream from its start (`--live-from-start`), as yt-dlp's help lists them.
    static let recordsFromStart: Set<String> = ["Youtube", "TwitchStream", "TVer", "OpenRec"]
    var canRecordFromStart: Bool { Self.recordsFromStart.contains(extractor) }

    /// From yt-dlp's JSON for `page`. Nil when it isn't JSON of a page (`null`, which yt-dlp prints when it fails).
    static func parse(_ data: Data, page: URL) -> MediaInfo? {
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        let raw = o["formats"] as? [Any] ?? []
        var formats = raw.compactMap(MediaFormat.init)
        // A page with one format has it at the top level rather than in a list (a file linked straight).
        if raw.isEmpty, o["format_id"] != nil, o["url"] != nil, let one = MediaFormat(o) { formats = [one] }
        let drm = o["_has_drm"] as? Bool == true || (!raw.isEmpty && formats.isEmpty && raw.contains { ($0 as? [String: Any])?["has_drm"] as? Bool == true })
        // `was_live` and `post_live` are recordings now, downloaded as any video is.
        let status = o["live_status"] as? String
        let live = status == "is_live" || (status == nil && o["is_live"] as? Bool == true)
        let time = (o["release_timestamp"] as? NSNumber) ?? (o["timestamp"] as? NSNumber)
        let isPlaylist = (o["_type"] as? String) == "playlist"
        let title = (o["title"] as? String).flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
            ?? (o["id"] as? String) ?? page.host() ?? ""
        return MediaInfo(title: title, duration: (o["duration"] as? NSNumber)?.doubleValue, isPlaylist: isPlaylist,
                         inPlaylist: !isPlaylist && Self.namesList(page), formats: formats, isLive: live, isUpcoming: status == "is_upcoming",
                         startsAt: time.map { Date(timeIntervalSince1970: $0.doubleValue) }, extractor: o["extractor_key"] as? String ?? "", hasDRM: drm)
    }

    /// An address that names a list as well as the video in it: `watch?v=…&list=…`.
    static func namesList(_ page: URL) -> Bool {
        let items = URLComponents(url: page, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return items.contains { $0.name == "list" && !($0.value ?? "").isEmpty }
    }
}

// MARK: - The choices

/// What you can pick in the panel. Saved with a download, so Try Again runs the same choice.
nonisolated enum MediaChoice: Codable, Equatable, Hashable, Sendable {
    /// The best picture and sound there are: merged into one MP4 with ffmpeg, or the best that comes as one file.
    case best
    /// The best up to this many lines (the picture's smaller side).
    case resolution(Int)
    /// The best sound, as M4A when there is one (or ffmpeg can make one).
    case audio
    /// The best sound as MP3, which needs ffmpeg.
    case mp3
    /// Every video of the list, each as `best`.
    case playlist
    /// Every item of the list as sound only.
    case playlistAudio
    /// A live stream, from now until you stop it or it ends.
    case record
    /// A live stream from its start (`--live-from-start`), then on as `record`.
    case recordFromStart
    /// A live stream's sound alone, from now.
    case recordAudio
    /// A stream or premiere that hasn't started: yt-dlp waits for it, then records it, from its start where it can.
    case whenItStarts(fromStart: Bool)

    var isPlaylist: Bool { self == .playlist || self == .playlistAudio }
    var isAudio: Bool { self == .audio || self == .mp3 || self == .playlistAudio || self == .recordAudio }
    /// A live stream, recorded for as long as it's on: stopped, it keeps what it has.
    var isRecording: Bool {
        switch self {
        case .record, .recordFromStart, .recordAudio, .whenItStarts: true
        default: false
        }
    }
    var waitsForStart: Bool { if case .whenItStarts = self { true } else { false } }
}

/// One row of the panel: what it gets, a few quiet words about it, and roughly how big it is.
nonisolated struct MediaOption: Equatable, Sendable {
    var choice: MediaChoice
    var title: String
    var detail: String
    /// Bytes, as yt-dlp's numbers add up for what this choice would fetch; nil when they don't say.
    var estimate: Int64?
    /// The file's extension, for the download's name until yt-dlp names it.
    var ext: String

    /// The rows for what yt-dlp found. Without ffmpeg, only what comes as one file: no merged picture and sound, no
    /// MP3. A live stream, or one locked behind DRM, offers nothing.
    static func options(for info: MediaInfo, hasFFmpeg: Bool, now: Date = Date()) -> [MediaOption] {
        guard !info.hasDRM else { return [] }
        // yt-dlp records a live stream through ffmpeg.
        if info.isLive || info.isUpcoming { return hasFFmpeg ? live(info, now: now) : [] }
        if info.isPlaylist {
            return [MediaOption(choice: .playlist, title: playlistTitle, detail: "", estimate: nil, ext: ""),
                    MediaOption(choice: .playlistAudio, title: playlistAudioTitle, detail: "", estimate: nil, ext: "")]
        }
        var options: [MediaOption] = []
        let formats = info.formats
        let audios = formats.filter(\.isAudioOnly)
        let bestAudio = Self.bestAudio(audios)
        // With ffmpeg, the best picture alone is merged with the best sound; without, only what has both.
        let pictures = hasFFmpeg ? formats.filter(\.hasVideo) : formats.filter(\.isWhole)
        let sides = Set(pictures.compactMap(\.resolution))
        if let top = sides.max() {
            func estimate(upTo side: Int) -> Int64? {
                let picture = pictures.filter { ($0.resolution ?? 0) <= side }.max { Self.ranks($0, below: $1) }
                guard let picture, let size = picture.size else { return nil }
                if picture.isWhole { return size }
                return bestAudio?.size.map { size + $0 }
            }
            options.append(MediaOption(choice: .best, title: bestTitle, detail: detail("\(top)p", estimate(upTo: top)),
                                       estimate: estimate(upTo: top), ext: hasFFmpeg ? "mp4" : extensionOf(pictures, upTo: top)))
            // A couple of smaller ones the page has, for a smaller file.
            for side in [1080, 720, 480] where side < top && sides.contains(side) {
                let size = estimate(upTo: side)
                options.append(MediaOption(choice: .resolution(side), title: "\(side)p", detail: detail("", size), estimate: size,
                                           ext: hasFFmpeg ? "mp4" : extensionOf(pictures, upTo: side)))
            }
        } else if !pictures.isEmpty {
            // Picture with no size given (a file linked straight): one choice, the best there is.
            options.append(MediaOption(choice: .best, title: bestTitle, detail: "", estimate: pictures.first?.size,
                                       ext: hasFFmpeg ? "mp4" : (pictures.first?.ext ?? "mp4")))
        }
        // Sound alone, M4A when the page has it; with ffmpeg it can be made from anything with sound.
        if !audios.isEmpty || (hasFFmpeg && formats.contains(where: \.hasAudio)) {
            let m4a = hasFFmpeg || audios.contains { $0.ext == "m4a" }
            let ext = m4a ? "m4a" : (bestAudio?.ext ?? "m4a")
            let size = bestAudio?.size
            options.append(MediaOption(choice: .audio, title: audioTitle, detail: detail(ext.uppercased(), size), estimate: size, ext: ext))
            if hasFFmpeg {
                options.append(MediaOption(choice: .mp3, title: mp3Title, detail: "MP3", estimate: nil, ext: "mp3"))
            }
        }
        if info.inPlaylist {
            options.append(MediaOption(choice: .playlist, title: playlistTitle, detail: "", estimate: nil, ext: ""))
        }
        return options
    }

    /// A live stream that started longer ago than this isn't offered from its start: hours of it would come at once.
    static let fromStartLongest: TimeInterval = 4 * 60 * 60

    /// A live stream: recorded from now, from its start when it began lately and its site can, or the sound alone. One
    /// still to come: recorded once it starts.
    private static func live(_ info: MediaInfo, now: Date) -> [MediaOption] {
        if info.isUpcoming {
            return [MediaOption(choice: .whenItStarts(fromStart: info.canRecordFromStart), title: whenItStartsTitle,
                                detail: info.startsAt.map(MediaClock.when) ?? "", estimate: nil, ext: "mp4")]
        }
        let top = info.formats.filter(\.hasVideo).compactMap(\.resolution).max()
        var options = [MediaOption(choice: .record, title: recordTitle, detail: top.map { "\($0)p" } ?? "", estimate: nil, ext: "mp4")]
        if info.canRecordFromStart, let started = info.startsAt, now >= started, now.timeIntervalSince(started) <= fromStartLongest {
            let length = MediaClock.text(now.timeIntervalSince(started))
            options.append(MediaOption(choice: .recordFromStart, title: recordFromStartTitle,
                                       detail: String(localized: "\(length) so far", comment: "Beside Record from the Start in the panel of the address bar's Download Video button: how long the live stream has been on, like 1:12:05."),
                                       estimate: nil, ext: "mp4"))
        }
        if info.formats.isEmpty || info.formats.contains(where: \.hasAudio) {
            options.append(MediaOption(choice: .recordAudio, title: recordAudioTitle, detail: "M4A", estimate: nil, ext: "m4a"))
        }
        return options
    }

    /// Bigger picture first, then the higher bit rate, as yt-dlp's own order mostly goes.
    private static func ranks(_ a: MediaFormat, below b: MediaFormat) -> Bool {
        ((a.resolution ?? 0), (a.bitrate ?? 0)) < ((b.resolution ?? 0), (b.bitrate ?? 0))
    }

    /// The sound `-f ba[ext=m4a]/ba` takes: the best M4A, else the best of any kind.
    private static func bestAudio(_ audios: [MediaFormat]) -> MediaFormat? {
        let m4a = audios.filter { $0.ext == "m4a" }
        return (m4a.isEmpty ? audios : m4a).max { ($0.bitrate ?? 0) < ($1.bitrate ?? 0) }
    }

    private static func extensionOf(_ pictures: [MediaFormat], upTo side: Int) -> String {
        pictures.filter { ($0.resolution ?? 0) <= side }.max { ranks($0, below: $1) }?.ext ?? "mp4"
    }

    /// "1080p · ≈ 245 MB", either part left out when there's nothing to say.
    private static func detail(_ kind: String, _ size: Int64?) -> String {
        let amount = size.map { "≈ " + ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }
        return [kind.isEmpty ? nil : kind, amount].compactMap { $0 }.joined(separator: " · ")
    }

    static var bestTitle: String { String(localized: "Best Quality", comment: "Choice in the panel of the address bar's Download Video button: the best picture and sound the page has.") }
    static var audioTitle: String { String(localized: "Audio Only", comment: "Choice in the panel of the address bar's Download Video button: just the sound, as M4A where the page has it.") }
    static var mp3Title: String { String(localized: "Audio as MP3", comment: "Choice in the panel of the address bar's Download Video button: just the sound, made into an MP3.") }
    static var playlistTitle: String { String(localized: "Whole Playlist", comment: "Choice in the panel of the address bar's Download Video button: every video of the playlist the page is in.") }
    static var recordTitle: String { String(localized: "Record from Now", comment: "Choice in the panel of the address bar's Download Video button, on a live stream: records it from this moment until you stop it or it ends.") }
    static var recordFromStartTitle: String { String(localized: "Record from the Start", comment: "Choice in the panel of the address bar's Download Video button, on a live stream that began lately: records it from its beginning.") }
    static var recordAudioTitle: String { String(localized: "Record Audio Only", comment: "Choice in the panel of the address bar's Download Video button, on a live stream: records just its sound, from now.") }
    static var whenItStartsTitle: String { String(localized: "Download When It Starts", comment: "Choice in the panel of the address bar's Download Video button, on a live stream or premiere still to come: waits for it, then records it.") }
    static var playlistAudioTitle: String { String(localized: "Whole Playlist as Audio", comment: "Choice in the panel of the address bar's Download Video button: the sound of every item of the playlist.") }
}

// MARK: - The arguments

/// Everything one download needs to run again: what you picked, on which page, and where its unfinished parts wait.
/// Kept with the download, so Try Again (and a download Kavoom quit in the middle of) picks up from there.
nonisolated struct MediaRequest: Codable, Equatable, Sendable {
    var page: URL
    var choice: MediaChoice
    /// The video's or list's title, for the download's name until yt-dlp has named the file.
    var title: String
    /// The file's extension, for that name.
    var ext: String
    /// Where yt-dlp keeps the parts still coming (`-P temp:`), apart from the downloads folder: given up, the folder
    /// goes and none of its `.part` files are left behind in Downloads.
    var workFolder: URL
    /// Bytes, as yt-dlp's numbers added up when you picked it.
    var estimate: Int64?
    /// When a stream still to come is to start, for its row while it waits.
    var startsAt: Date?

    /// The name the download shows until it's done.
    var shownName: String {
        let name = DownloadManager.safeFilename(title)
        return ext.isEmpty ? name : "\(name).\(ext)"
    }

    /// A private folder for one download's parts, on the same disk as the downloads folder where macOS has one, so the
    /// finished file only moves.
    static func makeWorkFolder(beside folder: URL) -> URL {
        let fileManager = FileManager.default
        // A new folder of its own each time.
        let work = (try? fileManager.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: folder, create: true))
            ?? fileManager.temporaryDirectory.appendingPathComponent("KavoomMedia-\(UUID().uuidString)", isDirectory: true)
        try? fileManager.createDirectory(at: work, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        chmod(work.path, 0o700)
        return work
    }
}

nonisolated enum MediaArguments {
    /// The marks Kavoom's own lines start with, so nothing else yt-dlp prints is read as one.
    static let progressMark = "KAVOOM-PROGRESS"
    static let itemMark = "KAVOOM-ITEM"
    static let fileMark = "KAVOOM-FILE"
    /// The fragments fetched at once (`-N`), for sites that send a video in many small pieces.
    static let fragments = 16

    /// One video's name: its title cut to 200 bytes, and its id, so two videos of one title don't collide.
    static let nameTemplate = "%(title).200B [%(id)s].%(ext)s"
    /// A list's videos go into a folder of the list's name, numbered in its order.
    static let playlistTemplate = "%(playlist_title,playlist_id|Playlist).150B/%(playlist_index|0)03d %(title).150B [%(id)s].%(ext)s"

    /// `yt-dlp -J` for the panel: what the page has, without fetching it. A list is only listed (`--flat-playlist`),
    /// so a channel of a thousand videos answers as quickly as one.
    static func probe(page: URL, cookies: URL?) -> [String] {
        // A stream still to come has no formats yet; without `--ignore-no-formats-error` yt-dlp would say only that,
        // not when it starts. Its warnings then say why a page has none (`MediaFailure.from`).
        var arguments = ["--ignore-config", "--no-playlist", "--flat-playlist", "-J", "--ignore-no-formats-error"]
        if let cookies { arguments += ["--cookies", cookies.path] }
        return arguments + ["--", page.absoluteString]
    }

    /// The download, as one list of arguments. `--print` alone would make yt-dlp quiet and only pretend to download,
    /// hence `--progress` and `--no-simulate`. `--no-mtime` leaves the file dated today, as any download is, rather
    /// than the day the video went up.
    static func download(_ request: MediaRequest, folder: URL, ffmpeg: URL?, cookies: URL?) -> [String] {
        let choice = request.choice
        var arguments = ["--ignore-config", choice.isPlaylist ? "--yes-playlist" : "--no-playlist",
                         "-N", String(fragments), "--newline", "--progress", "--no-simulate", "--no-mtime",
                         "--progress-template", "download:\(progressMark) %(info.playlist_index|0)s %(info.n_entries|0)s %(progress)j",
                         "--print", "video:\(itemMark) %(playlist_index|0)s %(n_entries|0)s %(filesize,filesize_approx|0)d",
                         "--print", "after_move:\(fileMark) %(filepath)s"]
        arguments += format(choice, hasFFmpeg: ffmpeg != nil)
        if let ffmpeg { arguments += ["--ffmpeg-location", ffmpeg.path] }
        arguments += ["-P", "home:\(folder.path)", "-P", "temp:\(request.workFolder.path)",
                      "-o", choice.isPlaylist ? playlistTemplate : nameTemplate]
        if let cookies { arguments += ["--cookies", cookies.path] }
        // Never read as an option, whatever the address holds.
        return arguments + ["--", request.page.absoluteString]
    }

    /// Which formats a choice takes, as yt-dlp's own selectors: they choose among what's there when it runs, so a
    /// format that's gone since the panel looked never matters. MP4 and M4A first, which play everywhere on a Mac.
    static func format(_ choice: MediaChoice, hasFFmpeg: Bool) -> [String] {
        let sorted = "ext:mp4:m4a"
        switch (choice, hasFFmpeg) {
        case (.best, true), (.playlist, true):
            return ["-f", "bv*+ba/b", "-S", "res,\(sorted)", "--merge-output-format", "mp4"]
        case (.best, false), (.playlist, false):
            return ["-f", "b", "-S", "res,\(sorted)"]
        case (.resolution(let side), true):
            return ["-f", "bv*+ba/b", "-S", "res:\(side),\(sorted)", "--merge-output-format", "mp4"]
        case (.resolution(let side), false):
            return ["-f", "b", "-S", "res:\(side),\(sorted)"]
        case (.audio, true), (.playlistAudio, true):
            // Made into M4A from whatever sound there is: copied as it is when it's AAC already.
            return ["-f", "ba[ext=m4a]/ba/b", "--extract-audio", "--audio-format", "m4a"]
        case (.audio, false), (.playlistAudio, false):
            return ["-f", "ba[ext=m4a]/ba"]
        case (.mp3, _):
            return ["-f", "ba/b", "--extract-audio", "--audio-format", "mp3", "--audio-quality", "0"]
        // A live stream: yt-dlp records it through ffmpeg until it ends or is interrupted, then finishes the file.
        case (.record, _):
            return ["-f", "bv*+ba/b", "-S", "res,\(sorted)", "--merge-output-format", "mp4", "--no-live-from-start"]
        case (.recordFromStart, _):
            return ["-f", "bv*+ba/b", "-S", "res,\(sorted)", "--merge-output-format", "mp4", "--live-from-start"]
        case (.recordAudio, _):
            return ["-f", "ba/b", "--extract-audio", "--audio-format", "m4a", "--no-live-from-start"]
        case (.whenItStarts(let fromStart), _):
            // Looks again every minute until it's on (sooner once its start time has come).
            return ["-f", "bv*+ba/b", "-S", "res,\(sorted)", "--merge-output-format", "mp4", "--wait-for-video", "60",
                    fromStart ? "--live-from-start" : "--no-live-from-start"]
        }
    }
}

// MARK: - What yt-dlp says as it goes

/// One step of one file coming, from yt-dlp's progress JSON.
nonisolated struct MediaProgress: Equatable, Sendable {
    /// Which video of a list it's on, from 1, and how many there are; 0 outside a list.
    var index = 0
    var count = 0
    var isFinished = false
    var downloaded: Int64 = 0
    /// The file's size, or yt-dlp's guess while it comes in pieces.
    var total: Int64?
    /// Bytes a second.
    var speed: Double?
    /// The file this is about: a video's picture and its sound come one after the other, each its own file.
    var file: String?
}

nonisolated enum MediaOutput {
    enum Line: Equatable, Sendable {
        /// A video is about to come: which of a list, and its size as yt-dlp's numbers add up (0 when unknown).
        case item(index: Int, count: Int, size: Int64)
        case progress(MediaProgress)
        /// A file is finished and in its place.
        case file(String)
    }

    /// One line of yt-dlp's output; nil for anything not of Kavoom's own marks.
    static func parse(_ line: some StringProtocol) -> Line? {
        let text = String(line).trimmingCharacters(in: .newlines)
        if let rest = text.after(MediaArguments.fileMark + " ") {
            return rest.isEmpty ? nil : .file(rest)
        }
        if let rest = text.after(MediaArguments.itemMark + " ") {
            let parts = rest.split(separator: " ")
            guard parts.count == 3 else { return nil }
            return .item(index: Int(parts[0]) ?? 0, count: Int(parts[1]) ?? 0, size: Int64(parts[2]) ?? 0)
        }
        if let rest = text.after(MediaArguments.progressMark + " ") {
            let parts = rest.split(separator: " ", maxSplits: 2)
            guard parts.count == 3, let data = String(parts[2]).data(using: .utf8),
                  let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
            func number(_ key: String) -> Double? { (o[key] as? NSNumber)?.doubleValue }
            let total = number("total_bytes") ?? number("total_bytes_estimate")
            return .progress(MediaProgress(index: Int(parts[0]) ?? 0, count: Int(parts[1]) ?? 0,
                                           isFinished: o["status"] as? String == "finished",
                                           downloaded: Int64(number("downloaded_bytes") ?? 0), total: total.map { Int64($0) },
                                           speed: number("speed"), file: o["filename"] as? String))
        }
        return nil
    }
}

private extension String {
    nonisolated func after(_ prefix: String) -> String? { hasPrefix(prefix) ? String(dropFirst(prefix.count)) : nil }
}

/// How far a download has come, added up from yt-dlp's lines: a video's picture and sound come one after the other,
/// and a list's videos one after another.
nonisolated struct MediaTally: Equatable, Sendable {
    /// The video's size as yt-dlp added it up before it started, for the bar while its first file comes.
    private(set) var expected: Int64?
    private(set) var index = 0
    private(set) var count = 0
    /// This video's files already here.
    private var earlier: Int64 = 0
    private var file: String?
    private var current: Int64 = 0
    private var currentTotal: Int64?
    /// The list's videos already here.
    private var before: Int64 = 0
    private(set) var speed: Double = 0
    /// The finished files, in their place.
    private(set) var files: [String] = []

    mutating func take(_ line: MediaOutput.Line) {
        switch line {
        case .item(let index, let count, let size):
            // The next video of a list: what came of the last one is done.
            if earlier + current > 0, index != self.index || file != nil {
                before += earlier + current
                earlier = 0
                current = 0
                currentTotal = nil
                file = nil
            }
            self.index = index
            self.count = count
            expected = size > 0 ? size : nil
        case .progress(let step):
            if step.file != file {
                // Its next file (the sound after the picture): the last one is all here.
                earlier += current
                current = 0
                file = step.file
            }
            current = step.downloaded
            currentTotal = step.total
            if step.count > 0 { count = step.count }
            if step.index > 0 { index = step.index }
            speed = step.isFinished ? speed : max(0, step.speed ?? speed)
        case .file(let path):
            files.append(path)
        }
    }

    /// Bytes here so far, for the whole download.
    var completed: Int64 { before + earlier + current }

    /// The whole download's size where it can be known: one video's (its first file guessed from what yt-dlp added
    /// up), none for a list, whose later videos aren't known yet.
    var total: Int64 {
        guard count == 0 else { return 0 }
        let known = earlier + (currentTotal ?? current)
        return earlier == 0 ? max(known, expected ?? 0) : known
    }

    var fraction: Double {
        let video: Double = {
            let total = earlier == 0 ? max(earlier + (currentTotal ?? current), expected ?? 0) : earlier + (currentTotal ?? current)
            return total > 0 ? min(1, Double(earlier + current) / Double(total)) : 0
        }()
        guard count > 0 else { return video }
        return min(1, (Double(max(index, 1) - 1) + video) / Double(count))
    }
}

// MARK: - When it stops short

/// Why yt-dlp couldn't, in the few plain words the panel and the downloads list say.
nonisolated enum MediaFailure: String, Codable, Equatable, Error, Sendable {
    case unsupported, signIn, drm, unavailable, region, live, network, busy, format, ffmpeg, noSpace, folder, stopped, quit, other
    /// A recording that didn't finish its file in time once stopped.
    case unfinished
    /// A live stream, with no ffmpeg to record it.
    case recordNeedsFFmpeg

    /// What yt-dlp's last error says, read for the few things it can be. With no error (a page that has no formats,
    /// read with `--ignore-no-formats-error`), the last warning that says something known.
    static func from(errors: String) -> MediaFailure {
        let lines = errors.split(whereSeparator: \.isNewline).map(String.init)
        if let error = lines.last(where: { $0.hasPrefix("ERROR:") }) { return of(error) }
        for warning in lines.reversed() where warning.hasPrefix("WARNING:") {
            let said = of(warning)
            if said != .other { return said }
        }
        return of(lines.last ?? "")
    }

    private static func of(_ line: String) -> MediaFailure {
        let said = line.lowercased()
        func has(_ words: String...) -> Bool { words.contains { said.contains($0) } }
        if has("no space left") { return .noSpace }
        if has("permission denied", "read-only file system") { return .folder }
        if has("drm") { return .drm }
        if has("unsupported url") { return .unsupported }
        if has("live event will begin", "premieres in", "this live event", "not currently live", "is offline", "is not live") { return .live }
        if has("sign in", "log in", "login", "logged in", "logged-in", "--cookies", "members-only", "private video", "registered users",
               "authentication") { return .signIn }
        if has("not available in your country", "geo restrict", "your location", "your country", "georestrict") { return .region }
        if has("http error 429", "too many requests", "rate-limit", "rate limit") { return .busy }
        if has("requested format is not available") { return .format }
        if has("ffmpeg", "ffprobe") { return .ffmpeg }
        if has("video unavailable", "has been removed", "is not available", "no longer available", "http error 404", "http error 410",
               "has been deleted", "does not exist", "terminated") { return .unavailable }
        if has("unable to download", "connection", "timed out", "network", "name resolution", "nodename nor servname", "ssl",
               "urlopen error", "remote end closed", "http error 5", "getaddrinfo", "unreachable") { return .network }
        return .other
    }

    /// For the panel, and under the download's name ("Didn't finish. …").
    var reason: String {
        switch self {
        case .unsupported: String(localized: "This page isn’t one yt-dlp can download from", comment: "Why a page's video can't be downloaded, in the panel of the address bar's Download Video button and under a download's name.")
        case .signIn: String(localized: "The site wants you signed in first", comment: "Why a page's video can't be downloaded: the site needs you signed in, in this tab. In the panel of the address bar's Download Video button and under a download's name.")
        case .drm: String(localized: "It’s protected against copying (DRM)", comment: "Why a page's video can't be downloaded: it's DRM-protected. In the panel of the address bar's Download Video button and under a download's name.")
        case .unavailable: String(localized: "The video isn’t available", comment: "Why a page's video can't be downloaded: removed, private or not found. In the panel of the address bar's Download Video button and under a download's name.")
        case .region: String(localized: "It isn’t available where you are", comment: "Why a page's video can't be downloaded: the site limits it to some countries. In the panel of the address bar's Download Video button and under a download's name.")
        case .live: String(localized: "The stream isn’t on now", comment: "Why a page's video can't be downloaded: a live stream that hasn't started, or a channel that isn't streaming. In the panel of the address bar's Download Video button and under a download's name.")
        case .unfinished: String(localized: "Couldn’t finish the recording", comment: "Why a live recording failed: once stopped, yt-dlp didn't finish its file in time. Under a download's name in the downloads panel.")
        case .recordNeedsFFmpeg: String(localized: "Recording a live stream needs ffmpeg", comment: "In the panel of the address bar's Download Video button, on a live stream, when ffmpeg isn't installed.")
        case .network: String(localized: "Couldn’t reach the site", comment: "Why a page's video can't be downloaded: a network problem. In the panel of the address bar's Download Video button and under a download's name.")
        case .busy: String(localized: "The site asked to slow down. Try again later", comment: "Why a page's video can't be downloaded: the site refuses for now (too many requests). In the panel of the address bar's Download Video button and under a download's name.")
        case .format: String(localized: "That quality isn’t there any more", comment: "Why a page's video can't be downloaded: the quality picked isn't offered now. Under a download's name in the downloads panel.")
        case .ffmpeg: String(localized: "It needs ffmpeg, which isn’t installed", comment: "Why a page's video can't be downloaded: putting picture and sound together needs the ffmpeg tool. Under a download's name in the downloads panel.")
        case .noSpace: String(localized: "Not enough space on your Mac", comment: "Why a download failed, under its name in the downloads panel.")
        case .folder: String(localized: "Couldn’t save it in that folder", comment: "Why a download failed, under its name in the downloads panel.")
        case .stopped: String(localized: "yt-dlp stopped without a file", comment: "Why a page's video wasn't downloaded: yt-dlp finished but saved nothing. Under a download's name in the downloads panel.")
        case .quit: String(localized: "Stopped when Kavoom quit", comment: "Under a download's name in the downloads panel: a video download that was still coming when Kavoom quit. Try Again goes on with it.")
        case .other: String(localized: "yt-dlp couldn’t download it", comment: "Why a page's video can't be downloaded, when yt-dlp's error is none Kavoom knows. In the panel of the address bar's Download Video button and under a download's name.")
        }
    }
}

// MARK: - Cookies

/// The page's own sign-in for yt-dlp: the cookies of its site (the registrable domain and its subdomains, so a video's
/// API on another subdomain is signed in too) from the tab's own store, never another profile's or another site's.
nonisolated enum MediaCookies {
    static func forSite(_ cookies: [HandoffCookie], of page: URL, now: Date = Date()) -> [HandoffCookie] {
        guard let host = page.host()?.lowercased() else { return [] }
        let site = PublicSuffix.registrableDomain(host)
        return cookies.filter { cookie in
            if let expires = cookie.expires, expires <= now { return false }
            let domain = cookie.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
            guard !domain.isEmpty else { return false }
            // Without a registrable domain (an address by number, `localhost`), the host's own cookies only.
            guard let site else { return domain == host }
            return domain == site || domain.hasSuffix("." + site)
        }
        .sorted { ($0.domain, $0.path, $0.name) < ($1.domain, $1.path, $1.name) }
    }

    /// A Netscape cookies file of the page's site's cookies, in a private folder only you can read; nil when the page
    /// has none. Removed with `HandoffCookies.removeFile` once yt-dlp is done with it.
    @MainActor static func file(from store: WKWebsiteDataStore?, for page: URL) async -> URL? {
        guard let store else { return nil }
        let all = await store.httpCookieStore.allCookies().map(HandoffCookie.init)
        let mine = forSite(all, of: page)
        guard !mine.isEmpty else { return nil }
        return try? HandoffCookies.writeFile(mine)
    }
}

// MARK: - Installing yt-dlp

/// yt-dlp's own build for the Mac, from its GitHub releases, checked against the release's SHA-256 list.
nonisolated enum MediaInstall {
    static let binaryName = "yt-dlp_macos"
    static let release = URL(string: "https://github.com/yt-dlp/yt-dlp/releases/latest/download/")!
    static var binaryURL: URL { release.appendingPathComponent(binaryName) }
    static var sumsURL: URL { release.appendingPathComponent("SHA2-256SUMS") }

    /// The checksum a `SHA2-256SUMS` file gives `name` ("<hex>  <name>", or "<hex> *<name>"), lowercased.
    static func checksum(in sums: String, for name: String) -> String? {
        for line in sums.split(whereSeparator: \.isNewline) {
            let parts = line.split(maxSplits: 1, whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count == 2 else { continue }
            let file = parts[1].trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "*"))
            let hex = parts[0].lowercased()
            if file == name, hex.count == 64, hex.allSatisfy(\.isHexDigit) { return hex }
        }
        return nil
    }

    static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Whether `data` is the file the list names.
    static func verify(_ data: Data, sums: String, name: String = binaryName) -> Bool {
        guard let expected = checksum(in: sums, for: name) else { return false }
        return sha256(data) == expected
    }

    enum Problem: Error, Equatable { case network, checksum, disk }

    /// Downloads yt-dlp and its checksums, checks one against the other, and puts it at `destination`, executable.
    /// Nothing is put there unless it checks out.
    static func install(to destination: URL, session: URLSession = URLSession(configuration: .ephemeral)) async throws(Problem) {
        let binary: Data, sums: Data
        do {
            async let fetchedBinary = fetch(binaryURL, in: session)
            async let fetchedSums = fetch(sumsURL, in: session)
            (binary, sums) = try await (fetchedBinary, fetchedSums)
        } catch {
            throw .network
        }
        guard verify(binary, sums: String(decoding: sums, as: UTF8.self)) else { throw .checksum }
        try place(binary, at: destination)
    }

    private static func fetch(_ url: URL, in session: URLSession) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = 60
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, !data.isEmpty else { throw URLError(.badServerResponse) }
        return data
    }

    /// Written beside its place first and moved into it whole, so a half-written copy never runs.
    static func place(_ data: Data, at destination: URL) throws(Problem) {
        let fileManager = FileManager.default
        do {
            try fileManager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            let staged = destination.deletingLastPathComponent().appendingPathComponent(".\(destination.lastPathComponent)-\(UUID().uuidString)")
            try data.write(to: staged)
            try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: staged.path)
            if fileManager.fileExists(atPath: destination.path) {
                _ = try fileManager.replaceItemAt(destination, withItemAt: staged)
            } else {
                try fileManager.moveItem(at: staged, to: destination)
            }
        } catch {
            throw .disk
        }
    }

    static func reason(_ problem: Problem) -> String {
        switch problem {
        case .network: String(localized: "Couldn’t reach GitHub", comment: "Why installing yt-dlp failed: the download from GitHub didn't come. In the panel of the address bar's Download Video button.")
        case .checksum: String(localized: "The download didn’t match yt-dlp’s checksum, so it wasn’t installed", comment: "Why installing yt-dlp failed: the downloaded file isn't the one its release lists. In the panel of the address bar's Download Video button.")
        case .disk: String(localized: "Couldn’t save it on your Mac", comment: "Why installing yt-dlp failed: writing it to Kavoom's folder failed. In the panel of the address bar's Download Video button.")
        }
    }
}

// MARK: - Running yt-dlp

/// One yt-dlp process: its output a line at a time (or whole, for `-J`), the end of what it said on stderr, and a way
/// to stop it together with whatever it started (ffmpeg): it runs in a process group of its own, as `Process` makes it.
nonisolated final class MediaProcess: @unchecked Sendable {
    struct Ended: Sendable {
        var status: Int32
        /// All of stdout, when it was kept whole.
        var output: Data
        /// The last few thousand bytes of stderr.
        var errors: String
        var wasStopped: Bool
        /// Interrupted, it didn't end in time and was stopped.
        var timedOut = false
    }

    private let process = Process()
    private let queue = DispatchQueue(label: "app.kavoom.media-process")
    private let keepsOutput: Bool
    private let onLine: (@Sendable (String) -> Void)?
    private let onEnd: @Sendable (Ended) -> Void
    // On `queue` only.
    private var pending = Data()
    private var output = Data()
    private var errors = Data()
    private var stopped = false
    private var timedOut = false
    private static let errorsKept = 8_000

    /// `onLine` gets each line of stdout as it comes; without it, stdout is kept whole for `onEnd`. Both are called on
    /// a queue of the process's own.
    init(executable: URL, arguments: [String], environment: [String: String], onLine: (@Sendable (String) -> Void)? = nil,
         onEnd: @escaping @Sendable (Ended) -> Void) {
        process.executableURL = executable
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        process.standardInput = FileHandle.nullDevice
        keepsOutput = onLine == nil
        self.onLine = onLine
        self.onEnd = onEnd
    }

    /// Starts it; throws when it can't (not there, not executable).
    func start() throws {
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        let done = DispatchGroup()
        done.enter(); done.enter(); done.enter()
        process.terminationHandler = { _ in done.leave() }
        try process.run()
        // Read until each pipe closes, which is once yt-dlp and everything it started are gone.
        read(out.fileHandleForReading, done: done) { [weak self] data in self?.took(output: data) }
        read(err.fileHandleForReading, done: done) { [weak self] data in self?.took(errors: data) }
        done.notify(queue: queue) { [self] in
            if !pending.isEmpty { line(pending); pending = Data() }
            onEnd(Ended(status: process.terminationStatus, output: output,
                        errors: String(decoding: errors, as: UTF8.self), wasStopped: stopped, timedOut: timedOut))
        }
    }

    private func read(_ handle: FileHandle, done: DispatchGroup, _ took: @escaping @Sendable (Data) -> Void) {
        let queue = queue
        DispatchQueue.global(qos: .utility).async {
            while true {
                let data = handle.availableData
                if data.isEmpty { break }
                queue.async { took(data) }
            }
            queue.async { done.leave() }
        }
    }

    private func took(output data: Data) {
        guard !keepsOutput else { output.append(data); return }
        pending.append(data)
        while let end = pending.firstIndex(of: 0x0A) {
            line(pending[pending.startIndex..<end])
            pending = Data(pending[(end + 1)...])
        }
    }

    private func line(_ data: Data) {
        onLine?(String(decoding: data, as: UTF8.self))
    }

    private func took(errors data: Data) {
        errors.append(data)
        if errors.count > Self.errorsKept { errors = Data(errors.suffix(Self.errorsKept)) }
    }

    /// Interrupts yt-dlp alone, as Ctrl-C would: on a live stream it takes that as the end, has ffmpeg finish the file
    /// and goes on to put it in place. Not ended within `timeout`, it's stopped with all it started.
    func interrupt(within timeout: TimeInterval) {
        queue.async { [self] in
            guard !stopped, process.isRunning else { return }
            let pid = process.processIdentifier
            kill(pid, SIGINT)
            queue.asyncAfter(deadline: .now() + timeout) { [self] in
                guard !stopped, process.isRunning else { return }
                timedOut = true
                killpg(pid, SIGTERM)
                queue.asyncAfter(deadline: .now() + 3) { [self] in
                    if process.isRunning { killpg(pid, SIGKILL) }
                }
            }
        }
    }

    /// Stops yt-dlp and whatever it started; if they haven't gone after a few seconds, they're killed.
    func stop() {
        queue.async { [self] in
            guard !stopped else { return }
            stopped = true
            let group = process.processIdentifier
            guard process.isRunning, group > 0 else { return }
            killpg(group, SIGTERM)
            queue.asyncAfter(deadline: .now() + 3) { [self] in
                if process.isRunning { killpg(group, SIGKILL) }
            }
        }
    }
}

/// One download through yt-dlp: runs it, adds up what it says, and tells its download how it's going (at most four
/// times a second), then how it ended. The cookies file goes once it has ended, whichever way.
nonisolated final class MediaRun: @unchecked Sendable {
    enum Event: Sendable {
        case progress(MediaTally)
        case finished([URL])
        case failed(MediaFailure)
    }

    private let process: MediaProcess
    private let lock = NSLock()
    private var tally = MediaTally()
    private var lastSent = Date.distantPast

    init(executable: URL, arguments: [String], environment: [String: String], cookies: URL?, onEvent: @escaping @Sendable (Event) -> Void) {
        let box = Box()
        process = MediaProcess(executable: executable, arguments: arguments, environment: environment, onLine: { line in
            box.run?.take(line, onEvent)
        }, onEnd: { ended in
            if let cookies { HandoffCookies.removeFile(cookies) }
            guard let run = box.run, !ended.wasStopped else { return }
            if ended.timedOut { onEvent(.failed(.unfinished)); return }
            let files = run.lock.withLock { run.tally.files }.map { URL(fileURLWithPath: $0) }
            if ended.status == 0, !files.isEmpty { onEvent(.finished(files)); return }
            onEvent(.failed(ended.status == 0 ? .stopped : MediaFailure.from(errors: ended.errors)))
        })
        box.run = self
    }

    /// Lets the process's callbacks reach the run that owns it.
    private final class Box: @unchecked Sendable { weak var run: MediaRun? }

    private func take(_ text: String, _ onEvent: @Sendable (Event) -> Void) {
        guard let line = MediaOutput.parse(text) else { return }
        let due: MediaTally? = lock.withLock {
            tally.take(line)
            let now = Date()
            // A video about to come is said at once: a recording that waited for its stream has started.
            if case .item = line { return tally }
            guard case .progress(let step) = line else { return nil }
            guard step.isFinished || now.timeIntervalSince(lastSent) >= 0.25 else { return nil }
            lastSent = now
            return tally
        }
        if let due { onEvent(.progress(due)) }
    }

    func start() throws { try process.start() }
    func stop() { process.stop() }
    /// A recording: yt-dlp finishes the file with what it has (`MediaProcess.interrupt`).
    func finish(within timeout: TimeInterval) { process.interrupt(within: timeout) }
}

/// `yt-dlp -J`, for the panel: what the page has, or why it couldn't say. Gives up after a minute.
nonisolated enum MediaProbe {
    static func run(page: URL, executable: URL, environment: [String: String], cookies: URL?) async -> Result<MediaInfo, MediaFailure> {
        await withCheckedContinuation { continuation in
            let answered = FirstAnswer()
            let process = MediaProcess(executable: executable, arguments: MediaArguments.probe(page: page, cookies: cookies),
                                       environment: environment) { ended in
                if let cookies { HandoffCookies.removeFile(cookies) }
                guard answered.first() else { return }
                if ended.wasStopped { continuation.resume(returning: .failure(.network)); return }
                if ended.status == 0, let info = MediaInfo.parse(ended.output, page: page) {
                    // Nothing to fetch and nothing to wait for: its warnings say why, when they say something known.
                    let why = info.formats.isEmpty && !info.isUpcoming && !info.isPlaylist ? MediaFailure.from(errors: ended.errors) : .other
                    continuation.resume(returning: why == .other ? .success(info) : .failure(why))
                } else {
                    continuation.resume(returning: .failure(MediaFailure.from(errors: ended.errors)))
                }
            }
            do {
                try process.start()
            } catch {
                if let cookies { HandoffCookies.removeFile(cookies) }
                if answered.first() { continuation.resume(returning: .failure(.other)) }
                return
            }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 60) { process.stop() }
        }
    }
}

/// True the first time it's asked, from any thread.
private nonisolated final class FirstAnswer: @unchecked Sendable {
    private let lock = NSLock()
    private var taken = false
    func first() -> Bool { lock.withLock { defer { taken = true }; return !taken } }
}

/// Lengths and times as the panel and the downloads list say them.
nonisolated enum MediaClock {
    /// "4:05", or "1:02:03".
    static func text(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        let hours = total / 3600, minutes = total % 3600 / 60, rest = total % 60
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%d:%02d", minutes, rest)
    }

    /// When something is to start, in the Mac's own words: "Today at 18:00", "Tomorrow at 9:30", or a date.
    static func when(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.doesRelativeDateFormatting = true
        return formatter.string(from: date)
    }
}
