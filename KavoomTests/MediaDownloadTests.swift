import Foundation
import Testing
@testable import Kavoom

/// A page's video or audio through yt-dlp: yt-dlp's Python patterns read as ICU, which pages get the button, the
/// choices made of what yt-dlp finds, the arguments each runs with, what its output and its errors mean, the
/// installer's checksum, and a download in the list driven end to end by a stand-in yt-dlp. Nothing here reaches the
/// network or runs the yt-dlp on this Mac: the stand-ins are small scripts in a test folder.
struct PythonRegexTests {
    private func matches(_ python: String, _ text: String) throws -> Bool {
        let regex = try #require(PythonRegex.compile(python), "\(python) → \(PythonRegex.icu(python))")
        return regex.firstMatch(in: text, options: .anchored, range: NSRange(text.startIndex..., in: text)) != nil
    }

    @Test func namedGroupsBecomeICUNames() throws {
        #expect(PythonRegex.icu(#"(?P<video_id>\d+)/(?P=video_id)"#) == #"(?<g0>\d+)/\k<g0>"#)
        #expect(try matches(#"(?P<video_id>\d+)/(?P=video_id)$"#, "12/12"))
        #expect(try !matches(#"(?P<video_id>\d+)/(?P=video_id)$"#, "12/13"))
    }

    @Test func aBackReferenceInARealPatternMatchesAsInPython() throws {
        let allstar = #"https?://(?:www\.)?allstar\.gg/(?P<type>(?:clip|montage))\?(?P=type)=(?P<id>[^/?#&]+)"#
        #expect(try matches(allstar, "https://allstar.gg/clip?clip=abc123"))
        #expect(try !matches(allstar, "https://allstar.gg/clip?montage=abc123"))
    }

    @Test func verbosePatternsDropCommentsAndKeepSpacesInSets() throws {
        let python = "(?x)\n  https?://example\\.com/   # the site\n  (?P<name>[a b]+)   # letters and a space\n  $"
        #expect(try matches(python, "https://example.com/a b"))
        #expect(try !matches(python, "https://example.com/a-b"))
    }

    @Test func aScopedVerboseGroupIsReadAsVerbose() throws {
        #expect(try matches("(?x:\n  https?://v\\.example/  # one\n  \\d+\n)", "https://v.example/42"))
    }

    @Test func conditionalsMatchEitherBranch() throws {
        #expect(try matches(#"(?P<a>x)?(?(a)y|z)$"#, "xy"))
        #expect(try matches(#"(?P<a>x)?(?(a)y|z)$"#, "z"))
        // With no "no" branch, nothing at all.
        #expect(try matches(#"(?P<a>x)(?(a)y)$"#, "x"))
        #expect(try matches(#"(?P<a>x)(?(1).+)?$"#, "x"))
    }

    @Test func bracketsAndAmpersandsInSetsAreCharacters() throws {
        #expect(try matches(#"a[[]b"#, "a[b"))
        #expect(try matches(#"a[&]b"#, "a&b"))
        #expect(try matches(#"a[]x]b"#, "a]b"))
    }

    @Test func pythonsEndOfTextIsICUsAbsoluteEnd() {
        #expect(PythonRegex.icu(#"abc\Z"#) == #"abc\z"#)
    }

    @Test func patternsThatDontCompileOrMatchEverythingAreLeftOut() {
        #expect(MediaSites.compile(["(?P<broken>", #"https?://ok\.example/v/\d+"#]).count == 1)
        #expect(MediaSites.compile([#"https?://.+"#, #"https?://[^/]+/?"#]).isEmpty)
    }
}

struct MediaDetectionTests {
    private static let builtIn = MediaSites.compile(MediaSites.builtIn)

    private func offered(_ address: String) -> Bool {
        MediaSites.matches(URL(string: address)!, in: Self.builtIn)
    }

    @Test func theBestKnownVideoSitesAreThereWithoutYtDlp() {
        #expect(Self.builtIn.count == MediaSites.builtIn.count)
        for address in ["https://www.youtube.com/watch?v=jNQXAC9IVRw", "https://youtu.be/jNQXAC9IVRw", "https://www.youtube.com/shorts/abcdefghijk",
                        "https://vimeo.com/76979871", "https://www.twitch.tv/videos/123456", "https://www.twitch.tv/someone/clip/SomeClip-abc",
                        "https://x.com/user/status/12345", "https://twitter.com/user/status/12345", "https://www.instagram.com/reel/Cabc123/",
                        "https://www.tiktok.com/@someone/video/7123456789", "https://www.reddit.com/r/videos/comments/abc123/title/",
                        "https://soundcloud.com/artist/track", "https://artist.bandcamp.com/track/song", "https://vk.com/video-123_456",
                        "https://vkvideo.ru/video-123_456", "https://rutube.ru/video/0123456789abcdef0123456789abcdef/",
                        "https://dzen.ru/video/watch/64f1a2b3c4d5e6f7a8b9c0d1", "https://www.dailymotion.com/video/x8abc12", "https://dai.ly/x8abc12"] {
            #expect(offered(address), "\(address)")
        }
    }

    @Test func pagesWithoutAVideoAreNotOffered() {
        for address in ["https://en.wikipedia.org/wiki/Main_Page", "https://www.reddit.com/", "https://www.google.com/search?q=video",
                        "https://github.com/yt-dlp/yt-dlp", "https://vimeo.com/about"] {
            #expect(!offered(address), "\(address)")
        }
    }

    @Test func aSitesFrontPageIsNeverOneVideosPage() {
        #expect(MediaSites.isFrontPage(URL(string: "https://www.youtube.com/")!))
        #expect(MediaSites.isFrontPage(URL(string: "https://www.youtube.com")!))
        #expect(MediaSites.isFrontPage(URL(string: "https://www.youtube.com/?app=desktop")!))
        #expect(!MediaSites.isFrontPage(URL(string: "https://www.youtube.com/watch?v=jNQXAC9IVRw")!))
    }

    @Test func onlyWebPagesGetTheButton() {
        #expect(MediaDetection.isOffered(URL(string: "https://www.youtube.com/watch?v=x")))
        #expect(MediaDetection.isOffered(URL(string: "http://localhost:8000/clip")))
        #expect(!MediaDetection.isOffered(URL(string: "about:blank")))
        #expect(!MediaDetection.isOffered(URL(string: "file:///Users/me/Movies/clip.mp4")))
        #expect(!MediaDetection.isOffered(URL(string: "\(HistoryPage.scheme)://history")))
        #expect(!MediaDetection.isOffered(URL(string: "blob:https://example.com/1234")))
        #expect(!MediaDetection.isOffered(nil))
    }

    private func video(duration: Double?, inLink: Bool = false) -> PageVideo {
        PageVideo(index: 0, rect: CGRect(x: 0, y: 0, width: 640, height: 360), natural: CGSize(width: 1280, height: 720), isPlaying: true,
                  isInLink: inLink, duration: duration)
    }

    @Test func aPageWithAVideoOfTenSecondsOrMoreGetsTheButton() {
        #expect(MediaDetection.hasLongMedia([video(duration: 10)]))
        #expect(MediaDetection.hasLongMedia([video(duration: 4), video(duration: 3600)]))
    }

    @Test func shortClipsLiveStreamsAndPreviewsDoNot() {
        #expect(!MediaDetection.hasLongMedia([]))
        #expect(!MediaDetection.hasLongMedia([video(duration: 9.5)]))
        #expect(!MediaDetection.hasLongMedia([video(duration: nil)]))
        #expect(!MediaDetection.hasLongMedia([video(duration: 120, inLink: true)]))
    }

    @Test func pageVideosReportsTheLengthAsTheScriptSaysIt() throws {
        let reported = try #require(PageVideo(["i": 0, "d": 754.5, "link": false] as [String: Any]))
        #expect(MediaDetection.hasLongMedia([reported]))
        let live = try #require(PageVideo(["i": 0, "d": -1] as [String: Any]))
        #expect(!MediaDetection.hasLongMedia([live]))
    }
}

struct MediaChoicesTests {
    private static let page = URL(string: "https://www.youtube.com/watch?v=jNQXAC9IVRw")!

    /// yt-dlp's JSON for a video, cut to the fields Kavoom reads, from a real one (2026-12-05) with larger formats added.
    private static func youtube(_ extra: [[String: Any]] = []) -> Data {
        let formats: [[String: Any]] = [
            ["format_id": "sb0", "ext": "mhtml", "vcodec": "none", "acodec": "none"],
            ["format_id": "233", "ext": "mp4", "vcodec": "none", "audio_ext": "mp4", "protocol": "m3u8_native"],
            ["format_id": "139", "ext": "m4a", "vcodec": "none", "acodec": "mp4a.40.5", "filesize": 117526, "tbr": 49.14],
            ["format_id": "140", "ext": "m4a", "vcodec": "none", "acodec": "mp4a.40.2", "filesize": 3_000_000, "tbr": 129.8],
            ["format_id": "251", "ext": "webm", "vcodec": "none", "acodec": "opus", "filesize": 2_500_000, "tbr": 106.1],
            ["format_id": "18", "ext": "mp4", "vcodec": "avc1.42001E", "acodec": "mp4a.40.2", "width": 640, "height": 360, "filesize_approx": 9_000_000, "tbr": 500],
            ["format_id": "137", "ext": "mp4", "vcodec": "avc1.640028", "acodec": "none", "width": 1920, "height": 1080, "filesize": 80_000_000, "tbr": 4000],
            ["format_id": "136", "ext": "mp4", "vcodec": "avc1.4d401f", "acodec": "none", "width": 1280, "height": 720, "filesize": 40_000_000, "tbr": 2000],
            ["format_id": "135", "ext": "mp4", "vcodec": "avc1.4d401e", "acodec": "none", "width": 854, "height": 480, "filesize": 20_000_000, "tbr": 1000],
            ["format_id": "313", "ext": "webm", "vcodec": "vp9", "acodec": "none", "width": 3840, "height": 2160, "filesize": 400_000_000, "tbr": 18000],
        ] + extra
        let json: [String: Any] = ["_type": "video", "id": "jNQXAC9IVRw", "title": "Me at the zoo", "duration": 19, "is_live": false,
                                   "live_status": "not_live", "formats": formats]
        return try! JSONSerialization.data(withJSONObject: json)
    }

    @Test func aVideoWithFFmpegOffersTheBestAndSmallerSizesAndTheSound() throws {
        let info = try #require(MediaInfo.parse(Self.youtube(), page: Self.page))
        #expect(info.title == "Me at the zoo")
        #expect(info.duration == 19)
        #expect(!info.isPlaylist && !info.isLive && !info.hasDRM)
        // The storyboard is neither picture nor sound.
        #expect(!info.formats.contains { $0.id == "sb0" })
        let options = MediaOption.options(for: info, hasFFmpeg: true)
        #expect(options.map(\.choice) == [.best, .resolution(1080), .resolution(720), .resolution(480), .audio, .mp3])
        #expect(options[0].detail.hasPrefix("2160p"))
        // The picture alone and the best M4A sound, added up.
        #expect(options[1].estimate == 83_000_000)
        #expect(options.first { $0.choice == .audio }?.ext == "m4a")
        #expect(options.allSatisfy { $0.choice.isAudio || $0.ext == "mp4" })
    }

    @Test func withoutFFmpegOnlyWhatComesAsOneFileIsOffered() throws {
        let info = try #require(MediaInfo.parse(Self.youtube(), page: Self.page))
        let options = MediaOption.options(for: info, hasFFmpeg: false)
        #expect(options.map(\.choice) == [.best, .audio])
        #expect(options[0].detail.hasPrefix("360p"))
        #expect(options[0].estimate == 9_000_000)
        #expect(options[1].ext == "m4a")
    }

    @Test func aShortStandingUpIsNamedByItsSmallerSide() throws {
        let short = [["format_id": "299", "ext": "mp4", "vcodec": "avc1", "acodec": "none", "width": 1080, "height": 1920] as [String: Any]]
        let json: [String: Any] = ["title": "A short", "formats": short + [["format_id": "140", "ext": "m4a", "vcodec": "none", "acodec": "mp4a.40.2"]]]
        let info = try #require(MediaInfo.parse(try JSONSerialization.data(withJSONObject: json), page: Self.page))
        #expect(info.formats.first?.resolution == 1080)
        #expect(MediaOption.options(for: info, hasFFmpeg: true).first?.detail == "1080p")
    }

    @Test func soundAloneOffersAudioAndMP3() throws {
        let json: [String: Any] = ["title": "A track", "duration": 200, "formats": [
            ["format_id": "hls_opus", "ext": "opus", "vcodec": "none", "acodec": "opus"],
            ["format_id": "http_mp3", "ext": "mp3", "vcodec": "none", "acodec": "mp3", "filesize": 4_000_000],
        ]]
        let info = try #require(MediaInfo.parse(try JSONSerialization.data(withJSONObject: json), page: URL(string: "https://soundcloud.com/a/b")!))
        #expect(MediaOption.options(for: info, hasFFmpeg: true).map(\.choice) == [.audio, .mp3])
        let plain = MediaOption.options(for: info, hasFFmpeg: false)
        #expect(plain.map(\.choice) == [.audio])
        #expect(plain[0].ext != "m4a")
    }

    @Test func aPlaylistOffersTheWholeList() throws {
        let json: [String: Any] = ["_type": "playlist", "title": "Mix", "entries": [["id": "a"], ["id": "b"]]]
        let info = try #require(MediaInfo.parse(try JSONSerialization.data(withJSONObject: json), page: URL(string: "https://www.youtube.com/playlist?list=PL1")!))
        #expect(info.isPlaylist)
        #expect(MediaOption.options(for: info, hasFFmpeg: true).map(\.choice) == [.playlist, .playlistAudio])
    }

    @Test func aVideoInAListAlsoOffersTheWholeList() throws {
        let page = URL(string: "https://www.youtube.com/watch?v=jNQXAC9IVRw&list=PL1234")!
        let info = try #require(MediaInfo.parse(Self.youtube(), page: page))
        #expect(info.inPlaylist)
        #expect(MediaOption.options(for: info, hasFFmpeg: true).last?.choice == .playlist)
    }

    @Test func protectedVideosOfferNothing() throws {
        let locked: [String: Any] = ["title": "Locked", "formats": [["format_id": "dash", "ext": "mp4", "vcodec": "avc1", "acodec": "aac", "has_drm": true]]]
        let lockedInfo = try #require(MediaInfo.parse(try JSONSerialization.data(withJSONObject: locked), page: Self.page))
        #expect(lockedInfo.hasDRM)
        #expect(MediaOption.options(for: lockedInfo, hasFFmpeg: true).isEmpty)
    }

    @Test func whatYtDlpPrintsWhenItFailsIsNoPage() {
        #expect(MediaInfo.parse(Data("null".utf8), page: Self.page) == nil)
        #expect(MediaInfo.parse(Data(), page: Self.page) == nil)
    }

    @MainActor @Test func theLengthReadsAsAClock() {
        #expect(MediaPanel.clock(19) == "0:19")
        #expect(MediaClock.text(245.4) == "4:05")
        #expect(MediaClock.text(3723) == "1:02:03")
    }
}

struct MediaLiveChoicesTests {
    private static let page = URL(string: "https://www.youtube.com/watch?v=jfKfPfyJRdk")!
    private static let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func info(_ status: String, extractor: String = "Youtube", started: Date? = nil, formats: [[String: Any]]? = nil) throws -> MediaInfo {
        var json: [String: Any] = ["title": "lofi hip hop radio", "live_status": status, "extractor_key": extractor,
                                   "formats": formats ?? [["format_id": "301", "ext": "mp4", "vcodec": "avc1", "acodec": "mp4a", "width": 1920, "height": 1080,
                                                            "protocol": "m3u8_native"]]]
        if let started { json["release_timestamp"] = started.timeIntervalSince1970 }
        return try #require(MediaInfo.parse(try JSONSerialization.data(withJSONObject: json), page: Self.page))
    }

    @Test func aStreamThatBeganLatelyCanBeRecordedFromNowOrFromItsStart() throws {
        let live = try info("is_live", started: Self.now.addingTimeInterval(-3600))
        #expect(live.isLive && !live.isUpcoming)
        let options = MediaOption.options(for: live, hasFFmpeg: true, now: Self.now)
        #expect(options.map(\.choice) == [.record, .recordFromStart, .recordAudio])
        #expect(options[0].detail == "1080p")
        #expect(options[1].detail.contains("1:00:00"))
        #expect(options.allSatisfy { $0.choice.isRecording })
    }

    @Test func aStreamOnForDaysIsOnlyRecordedFromNow() throws {
        let radio = try info("is_live", started: Self.now.addingTimeInterval(-3 * 86400))
        #expect(MediaOption.options(for: radio, hasFFmpeg: true, now: Self.now).map(\.choice) == [.record, .recordAudio])
        // Nor when the site can't go back, or doesn't say when it began.
        let elsewhere = try info("is_live", extractor: "Generic", started: Self.now.addingTimeInterval(-600))
        #expect(MediaOption.options(for: elsewhere, hasFFmpeg: true, now: Self.now).map(\.choice) == [.record, .recordAudio])
        let unknown = try info("is_live")
        #expect(MediaOption.options(for: unknown, hasFFmpeg: true, now: Self.now).map(\.choice) == [.record, .recordAudio])
    }

    @Test func aStreamStillToComeIsDownloadedWhenItStarts() throws {
        let premiere = try info("is_upcoming", started: Self.now.addingTimeInterval(7200), formats: [])
        #expect(premiere.isUpcoming && !premiere.isLive)
        let options = MediaOption.options(for: premiere, hasFFmpeg: true, now: Self.now)
        #expect(options.map(\.choice) == [.whenItStarts(fromStart: true)])
        #expect(options[0].detail == MediaClock.when(Self.now.addingTimeInterval(7200)))
        let elsewhere = try info("is_upcoming", extractor: "Generic", formats: [])
        #expect(MediaOption.options(for: elsewhere, hasFFmpeg: true, now: Self.now).map(\.choice) == [.whenItStarts(fromStart: false)])
    }

    @Test func recordingNeedsFFmpeg() throws {
        #expect(MediaOption.options(for: try info("is_live"), hasFFmpeg: false, now: Self.now).isEmpty)
        #expect(MediaOption.options(for: try info("is_upcoming", formats: []), hasFFmpeg: false, now: Self.now).isEmpty)
    }

    @Test func aStreamThatHasEndedDownloadsAsAnyVideo() throws {
        for status in ["was_live", "post_live"] {
            let ended = try info(status)
            #expect(!ended.isLive && !ended.isUpcoming)
            #expect(MediaOption.options(for: ended, hasFFmpeg: true, now: Self.now).first?.choice == .best)
        }
    }
}

struct MediaArgumentsTests {
    private static let page = URL(string: "https://www.youtube.com/watch?v=jNQXAC9IVRw&t=5")!
    private static let folder = URL(fileURLWithPath: "/Users/me/Downloads", isDirectory: true)
    private static let work = URL(fileURLWithPath: "/private/tmp/work", isDirectory: true)
    private static let ffmpeg = URL(fileURLWithPath: "/opt/homebrew/bin/ffmpeg")
    private static let cookies = URL(fileURLWithPath: "/private/tmp/KavoomHandoff-1/cookies.txt")

    private func arguments(_ choice: MediaChoice, ffmpeg: URL? = ffmpeg, cookies: URL? = nil) -> [String] {
        let request = MediaRequest(page: Self.page, choice: choice, title: "Me at the zoo", ext: "mp4", workFolder: Self.work)
        return MediaArguments.download(request, folder: Self.folder, ffmpeg: ffmpeg, cookies: cookies)
    }

    /// The value after `option`.
    private func value(_ option: String, in arguments: [String]) -> String? {
        arguments.firstIndex(of: option).flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
    }

    @Test func everyRunIgnoresYourConfigAndEndsWithTheAddressAfterTwoDashes() {
        for choice in [MediaChoice.best, .resolution(720), .audio, .mp3, .playlist, .playlistAudio] {
            for ffmpeg in [Self.ffmpeg, nil] {
                let run = arguments(choice, ffmpeg: ffmpeg, cookies: Self.cookies)
                #expect(run.first == "--ignore-config")
                #expect(Array(run.suffix(2)) == ["--", Self.page.absoluteString])
                #expect(value("-N", in: run) == "16")
                #expect(value("--cookies", in: run) == Self.cookies.path)
                #expect(!run.contains { $0.hasPrefix("--exec") || $0 == "--batch-file" || $0 == "-a" })
                #expect(value("--ffmpeg-location", in: run) == ffmpeg?.path)
            }
        }
    }

    @Test func theBestVideoIsMergedIntoOneMP4WithFFmpeg() {
        let run = arguments(.best)
        #expect(run.contains("--no-playlist"))
        #expect(value("-f", in: run) == "bv*+ba/b")
        #expect(value("-S", in: run) == "res,ext:mp4:m4a")
        #expect(value("--merge-output-format", in: run) == "mp4")
        #expect(run.contains("home:/Users/me/Downloads"))
        #expect(run.contains("temp:/private/tmp/work"))
        #expect(value("-o", in: run) == "%(title).200B [%(id)s].%(ext)s")
        #expect(run.contains("--no-mtime"))
    }

    @Test func aSmallerSizeSortsUpToItsLines() {
        #expect(value("-S", in: arguments(.resolution(720))) == "res:720,ext:mp4:m4a")
        #expect(value("-f", in: arguments(.resolution(720), ffmpeg: nil)) == "b")
    }

    @Test func withoutFFmpegOnlyOneFileIsAskedFor() {
        let run = arguments(.best, ffmpeg: nil)
        #expect(value("-f", in: run) == "b")
        #expect(!run.contains("--merge-output-format"))
        #expect(!run.contains("--extract-audio"))
    }

    @Test func soundAloneIsM4AAndMP3IsMadeWithFFmpeg() {
        let audio = arguments(.audio)
        #expect(value("-f", in: audio) == "ba[ext=m4a]/ba/b")
        #expect(value("--audio-format", in: audio) == "m4a")
        #expect(value("-f", in: arguments(.audio, ffmpeg: nil)) == "ba[ext=m4a]/ba")
        #expect(!arguments(.audio, ffmpeg: nil).contains("--extract-audio"))
        let mp3 = arguments(.mp3)
        #expect(mp3.contains("--extract-audio"))
        #expect(value("--audio-format", in: mp3) == "mp3")
    }

    @Test func aPlaylistGoesIntoAFolderOfItsName() {
        let run = arguments(.playlist)
        #expect(run.contains("--yes-playlist"))
        #expect(!run.contains("--no-playlist"))
        #expect(value("-o", in: run)?.hasPrefix("%(playlist_title,playlist_id|Playlist).150B/") == true)
    }

    @Test func progressAndTheFinishedPathComeAsKavoomsOwnLines() {
        let run = arguments(.best)
        #expect(run.contains("--newline") && run.contains("--progress") && run.contains("--no-simulate"))
        #expect(value("--progress-template", in: run)?.hasPrefix("download:KAVOOM-PROGRESS ") == true)
        #expect(run.contains("after_move:KAVOOM-FILE %(filepath)s"))
    }

    @Test func aLiveStreamIsRecordedFromNowOrFromItsStart() {
        let now = arguments(.record)
        #expect(value("-f", in: now) == "bv*+ba/b")
        #expect(value("--merge-output-format", in: now) == "mp4")
        #expect(now.contains("--no-live-from-start") && !now.contains("--live-from-start"))
        #expect(!now.contains("--wait-for-video"))
        let start = arguments(.recordFromStart)
        #expect(start.contains("--live-from-start") && !start.contains("--no-live-from-start"))
        let audio = arguments(.recordAudio)
        #expect(value("-f", in: audio) == "ba/b")
        #expect(value("--audio-format", in: audio) == "m4a")
        #expect(audio.contains("--no-live-from-start"))
        for run in [now, start, audio] {
            #expect(run.contains("--no-playlist"))
            #expect(value("--ffmpeg-location", in: run) == Self.ffmpeg.path)
            #expect(Array(run.suffix(2)) == ["--", Self.page.absoluteString])
        }
    }

    @Test func aStreamStillToComeIsWaitedForAMinuteAtATime() {
        let fromStart = arguments(.whenItStarts(fromStart: true))
        #expect(value("--wait-for-video", in: fromStart) == "60")
        #expect(fromStart.contains("--live-from-start"))
        let fromNow = arguments(.whenItStarts(fromStart: false))
        #expect(value("--wait-for-video", in: fromNow) == "60")
        #expect(fromNow.contains("--no-live-from-start"))
    }

    @Test func theProbeOnlyReadsThePage() {
        #expect(MediaArguments.probe(page: Self.page, cookies: Self.cookies)
                == ["--ignore-config", "--no-playlist", "--flat-playlist", "-J", "--ignore-no-formats-error", "--cookies", Self.cookies.path, "--", Self.page.absoluteString])
        #expect(MediaArguments.probe(page: Self.page, cookies: nil).suffix(2) == ["--", Self.page.absoluteString])
    }
}

struct MediaOutputTests {
    /// Lines yt-dlp 2026.11.23 printed with Kavoom's templates, fetching a test clip from a server on this Mac.
    static let progress = #"KAVOOM-PROGRESS 0 0 {"status": "downloading", "downloaded_bytes": 1024, "total_bytes": 168964, "tmpfilename": "/var/folders/T/tmp/clip [clip].mp4.part", "filename": "/var/folders/T/tmp/clip [clip].mp4", "eta": 3, "speed": 43245.03655970277, "elapsed": 0.025, "ctx_id": null, "_percent": 0.6}"#
    static let finished = #"KAVOOM-PROGRESS 0 0 {"downloaded_bytes": 168964, "total_bytes": 168964, "filename": "/var/folders/T/tmp/clip [clip].mp4", "status": "finished", "elapsed": 3.3, "ctx_id": null, "speed": 50969.4}"#
    static let item = "KAVOOM-ITEM 0 0 475961"
    static let file = "KAVOOM-FILE /Users/me/Downloads/clip [clip].mp4"

    @Test func aProgressLineSaysHowMuchOfWhichFile() throws {
        guard case .progress(let step) = try #require(MediaOutput.parse(Self.progress)) else { Issue.record("not progress"); return }
        #expect(step.downloaded == 1024)
        #expect(step.total == 168964)
        #expect(Int(step.speed ?? 0) == 43245)
        #expect(step.file == "/var/folders/T/tmp/clip [clip].mp4")
        #expect(!step.isFinished)
        guard case .progress(let done) = try #require(MediaOutput.parse(Self.finished)) else { Issue.record("not progress"); return }
        #expect(done.isFinished)
    }

    @Test func aFragmentedDownloadUsesYtDlpsEstimate() throws {
        let line = #"KAVOOM-PROGRESS 2 5 {"status": "downloading", "downloaded_bytes": 500, "total_bytes_estimate": 2000.0, "fragment_index": 3, "fragment_count": 12, "filename": "/tmp/a.mp4"}"#
        guard case .progress(let step) = try #require(MediaOutput.parse(line)) else { Issue.record("not progress"); return }
        #expect(step.total == 2000)
        #expect(step.index == 2 && step.count == 5)
    }

    @Test func theItemAndFinishedFileLinesAreRead() {
        #expect(MediaOutput.parse(Self.item) == .item(index: 0, count: 0, size: 475961))
        #expect(MediaOutput.parse(Self.file) == .file("/Users/me/Downloads/clip [clip].mp4"))
        #expect(MediaOutput.parse(Self.file + "\n") == .file("/Users/me/Downloads/clip [clip].mp4"))
    }

    @Test func anythingElseYtDlpPrintsIsLeftAlone() {
        #expect(MediaOutput.parse("[download] Destination: clip.mp4") == nil)
        #expect(MediaOutput.parse("WARNING: [youtube] Falling back") == nil)
        #expect(MediaOutput.parse("KAVOOM-PROGRESS 0 0 {not json") == nil)
        #expect(MediaOutput.parse("") == nil)
    }

    private func step(_ file: String, _ done: Int64, of total: Int64, finished: Bool = false, index: Int = 0, count: Int = 0) -> MediaOutput.Line {
        .progress(MediaProgress(index: index, count: count, isFinished: finished, downloaded: done, total: total, speed: 100, file: file))
    }

    @Test func aMergedVideoAddsUpItsPictureAndItsSound() {
        var tally = MediaTally()
        tally.take(.item(index: 0, count: 0, size: 1000))
        tally.take(step("/w/v.f137.mp4", 300, of: 800))
        // Its first file guessed from what yt-dlp added up before it started.
        #expect(tally.total == 1000)
        #expect(tally.fraction == 0.3)
        tally.take(step("/w/v.f137.mp4", 800, of: 800, finished: true))
        tally.take(step("/w/v.f140.m4a", 100, of: 200))
        #expect(tally.completed == 900)
        #expect(tally.total == 1000)
        #expect(tally.fraction == 0.9)
        tally.take(.file("/Downloads/v.mp4"))
        #expect(tally.files == ["/Downloads/v.mp4"])
    }

    @Test func aListCountsItsVideos() {
        var tally = MediaTally()
        tally.take(.item(index: 1, count: 3, size: 100))
        tally.take(step("/w/a.mp4", 100, of: 100, finished: true, index: 1, count: 3))
        tally.take(.file("/Downloads/List/001 a.mp4"))
        tally.take(.item(index: 2, count: 3, size: 200))
        tally.take(step("/w/b.mp4", 100, of: 200, index: 2, count: 3))
        #expect(tally.completed == 200)
        // Later videos' sizes aren't known yet.
        #expect(tally.total == 0)
        #expect(tally.fraction == 0.5)
    }
}

struct MediaFailureTests {
    @Test func ytDlpsErrorsReadInPlainWords() {
        let cases: [(String, MediaFailure)] = [
            ("ERROR: Unsupported URL: https://en.wikipedia.org/wiki/Main_Page", .unsupported),
            ("ERROR: [vimeo] 76979871: The web client only works when logged-in. Use --cookies, --cookies-from-browser, --username and --password, --netrc-cmd, or --netrc (vimeo) to provide account credentials", .signIn),
            ("ERROR: [youtube] abc: Sign in to confirm you’re not a bot. Use --cookies-from-browser or --cookies for the authentication.", .signIn),
            ("ERROR: [youtube] abc: Private video. Sign in if you've been granted access to this video", .signIn),
            ("ERROR: [generic] x: This video is DRM protected", .drm),
            ("ERROR: [generic] x: Unable to download webpage: HTTPConnection(host='127.0.0.1', port=9): Failed to establish a new connection: [Errno 61] Connection refused (caused by TransportError(...))", .network),
            ("ERROR: [generic] missing: Unable to download webpage: HTTP Error 404: File not found (caused by <HTTPError 404: File not found>)", .unavailable),
            ("ERROR: [youtube] abc: Video unavailable. This video has been removed by the uploader", .unavailable),
            ("ERROR: [youtube] abc: This video is no longer available because the YouTube account associated with this video has been terminated.", .unavailable),
            ("ERROR: [youtube] abc: The uploader has not made this video available in your country", .region),
            ("ERROR: [youtube] abc: This live event will begin in 3 hours.", .live),
            ("ERROR: [generic] clip: Requested format is not available. Use --list-formats for a list of available formats", .format),
            ("ERROR: unable to download video data: HTTP Error 429: Too Many Requests", .busy),
            ("ERROR: You have requested merging of multiple formats but ffmpeg is not installed. Aborting due to --abort-on-error", .ffmpeg),
            ("ERROR: unable to write data: [Errno 28] No space left on device", .noSpace),
            ("ERROR: unable to open for writing: [Errno 13] Permission denied: '/Users/me/Downloads/a.mp4.part'", .folder),
            ("ERROR: [youtube] abc: nsig extraction failed", .other),
        ]
        for (said, failure) in cases {
            #expect(MediaFailure.from(errors: said) == failure, "\(said)")
        }
    }

    @Test func aChannelThatIsntStreamingSaysSo() {
        #expect(MediaFailure.from(errors: "ERROR: [twitch:stream] someone: The channel is not currently live") == .live)
        #expect(MediaFailure.from(errors: "ERROR: [youtube] abc: This live event will begin in 3 hours.") == .live)
    }

    @Test func withNoErrorAKnownWarningSaysWhy() {
        let said = """
        WARNING: [youtube] Falling back to generic n function search
        WARNING: [youtube] abc: Sign in to confirm your age. This video may be inappropriate for some users.
        WARNING: [youtube] abc: Some formats may be missing
        """
        #expect(MediaFailure.from(errors: said) == .signIn)
        #expect(MediaFailure.from(errors: "WARNING: [youtube] abc: Some formats may be missing") == .other)
    }

    @Test func theLastErrorDecidesNotTheWarningsBeforeIt() {
        let said = """
        WARNING: [youtube] Sign in to see more formats
        ERROR: Unsupported URL: https://example.com/page
        """
        #expect(MediaFailure.from(errors: said) == .unsupported)
    }

    @Test func everyFailureSaysSomething() {
        for failure in [MediaFailure.unsupported, .signIn, .drm, .unavailable, .region, .live, .network, .busy, .format, .ffmpeg, .noSpace,
                        .folder, .stopped, .quit, .other, .unfinished, .recordNeedsFFmpeg] {
            #expect(!failure.reason.isEmpty)
        }
    }
}

struct MediaCookiesTests {
    @Test func onlyThePagesSiteAndItsSubdomainsGoToYtDlp() {
        let now = Date()
        let cookies = [
            HandoffCookie(name: "SID", value: "1", domain: ".youtube.com", isSecure: true, isHTTPOnly: true),
            HandoffCookie(name: "PREF", value: "2", domain: "youtube.com"),
            HandoffCookie(name: "LOGIN", value: "3", domain: "accounts.youtube.com"),
            HandoffCookie(name: "OLD", value: "4", domain: ".youtube.com", expires: now.addingTimeInterval(-60)),
            HandoffCookie(name: "GOOGLE", value: "5", domain: ".google.com"),
            HandoffCookie(name: "LOOKALIKE", value: "6", domain: "notyoutube.com"),
        ]
        let sent = MediaCookies.forSite(cookies, of: URL(string: "https://www.youtube.com/watch?v=x")!, now: now)
        #expect(Set(sent.map(\.name)) == ["SID", "PREF", "LOGIN"])
    }

    @Test func anAddressByNumberSendsOnlyItsOwnCookies() {
        let cookies = [HandoffCookie(name: "a", value: "1", domain: "127.0.0.1"), HandoffCookie(name: "b", value: "2", domain: "10.0.0.1")]
        #expect(MediaCookies.forSite(cookies, of: URL(string: "http://127.0.0.1:8080/clip")!).map(\.name) == ["a"])
    }
}

struct MediaInstallTests {
    /// A release's SHA2-256SUMS, as yt-dlp publishes it; the binary's line is for the bytes "hello".
    static let sums = """
    9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08  yt-dlp
    2CF24DBA5FB0A30E26E83B2AC5B9E29E1B161E5C1FA7425E73043362938B9824  yt-dlp_macos
    e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855 *yt-dlp_macos.zip
    """

    @Test func theChecksumIsReadForTheMacBuild() {
        #expect(MediaInstall.checksum(in: Self.sums, for: "yt-dlp_macos") == "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824")
        #expect(MediaInstall.checksum(in: Self.sums, for: "yt-dlp_macos.zip") == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        #expect(MediaInstall.checksum(in: Self.sums, for: "yt-dlp_linux") == nil)
    }

    @Test func onlyTheFileTheListNamesIsAccepted() {
        #expect(MediaInstall.verify(Data("hello".utf8), sums: Self.sums))
        #expect(!MediaInstall.verify(Data("hellO".utf8), sums: Self.sums))
        #expect(!MediaInstall.verify(Data("hello".utf8), sums: "not a list"))
        #expect(!MediaInstall.verify(Data("hello".utf8), sums: Self.sums, name: "yt-dlp_linux"))
    }

    @Test func theCopyIsPutInPlaceExecutable() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("MediaInstallTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let destination = folder.appendingPathComponent("Tools/yt-dlp")
        try MediaInstall.place(Data("#!/bin/sh\necho one\n".utf8), at: destination)
        try MediaInstall.place(Data("#!/bin/sh\necho two\n".utf8), at: destination)
        #expect(FileManager.default.isExecutableFile(atPath: destination.path))
        #expect(try String(contentsOf: destination, encoding: .utf8).contains("two"))
        // Nothing staged is left beside it.
        #expect(try FileManager.default.contentsOfDirectory(atPath: destination.deletingLastPathComponent().path) == ["yt-dlp"])
    }
}

struct MediaToolsTests {
    private static let home = URL(fileURLWithPath: "/Users/me", isDirectory: true)
    private static let copy = URL(fileURLWithPath: "/Users/me/Library/Application Support/Kavoom/Tools/yt-dlp")

    @Test func yourOwnYtDlpComesBeforeKavoomsCopy() {
        let found = MediaTools.locate(home: Self.home, kavoomCopy: Self.copy) { ["/opt/homebrew/bin/yt-dlp", Self.copy.path, "/usr/local/bin/ffmpeg"].contains($0) }
        #expect(found.ytdlp?.path == "/opt/homebrew/bin/yt-dlp")
        #expect(!found.isKavoomsCopy)
        #expect(found.ffmpeg?.path == "/usr/local/bin/ffmpeg")
    }

    @Test func kavoomsCopyIsUsedWhenThereIsNoOther() {
        let found = MediaTools.locate(home: Self.home, kavoomCopy: Self.copy) { $0 == Self.copy.path }
        #expect(found.ytdlp == Self.copy)
        #expect(found.isKavoomsCopy)
        #expect(found.ffmpeg == nil)
        let pipx = MediaTools.locate(home: Self.home, kavoomCopy: Self.copy) { $0 == "/Users/me/.local/bin/yt-dlp" }
        #expect(pipx.ytdlp?.path == "/Users/me/.local/bin/yt-dlp")
        #expect(MediaTools.locate(home: Self.home, kavoomCopy: Self.copy) { _ in false }.ytdlp == nil)
    }

    @Test func ytDlpFindsHomebrewsToolsWhenKavoomIsOpenedFromFinder() throws {
        let found = MediaTools.Found(ytdlp: URL(fileURLWithPath: "/opt/homebrew/bin/yt-dlp"), ffmpeg: URL(fileURLWithPath: "/opt/local/bin/ffmpeg"))
        let environment = MediaTools.environment(found, base: ["PATH": "/usr/bin:/bin", "HOME": "/Users/me"], home: Self.home)
        let path = try #require(environment["PATH"]).split(separator: ":").map(String.init)
        #expect(path.first == "/opt/homebrew/bin")
        #expect(path.contains("/opt/local/bin") && path.contains("/Users/me/.local/bin"))
        #expect(Array(path.suffix(2)) == ["/usr/bin", "/bin"])
        #expect(environment["HOME"] == "/Users/me")
        #expect(environment["YTDLP_NO_PLUGINS"] == "1")
    }

    @Test func onlyKavoomsCopyIsUpdatedAndAtMostWeekly() {
        let now = Date()
        let homebrew = MediaTools.Found(ytdlp: URL(fileURLWithPath: "/opt/homebrew/bin/yt-dlp"))
        let mine = MediaTools.Found(ytdlp: Self.copy, isKavoomsCopy: true)
        #expect(!MediaTools.updateIsDue(homebrew, last: nil, now: now))
        #expect(MediaTools.updateIsDue(mine, last: nil, now: now))
        #expect(!MediaTools.updateIsDue(mine, last: now.addingTimeInterval(-3 * 86400), now: now))
        #expect(MediaTools.updateIsDue(mine, last: now.addingTimeInterval(-8 * 86400), now: now))
    }
}

/// Stand-ins for yt-dlp: shell scripts in a test folder that print what yt-dlp would.
private struct FakeYtDlp {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("FakeYtDlp-\(UUID().uuidString)", isDirectory: true)

    init() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    /// A script that runs `body` with `$KAVOOM_TEST` set to the test folder.
    func script(_ body: String, name: String = "yt-dlp") throws -> URL {
        let url = folder.appendingPathComponent(name)
        try Data("#!/bin/sh\nKAVOOM_TEST='\(folder.path)'\n\(body)\n".utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    func remove() { try? FileManager.default.removeItem(at: folder) }
}

struct MediaSiteListTests {
    @Test func theExportersOutputIsReadAfterItsMark() throws {
        let output = Data(#"some noise KAVOOM-SITES {"version": "2026.11.23", "patterns": ["https?://v\\.example/\\d+"]}"#.utf8)
        let read = try #require(MediaSiteList.parse(output))
        #expect(read.version == "2026.11.23")
        #expect(read.patterns == [#"https?://v\.example/\d+"#])
        #expect(MediaSiteList.parse(Data("ERROR: no such option: --plugin-dirs".utf8)) == nil)
    }

    @Test func theKeptListIsUsedOnlyForTheSameYtDlp() throws {
        let fake = FakeYtDlp()
        defer { fake.remove() }
        let ytdlp = try fake.script("echo 1")
        let file = fake.folder.appendingPathComponent("yt-dlp-sites.json")
        let print = try #require(MediaSiteList.fingerprint(of: ytdlp))
        MediaSiteList(version: "1", executable: print.path, size: print.size, modified: print.modified, patterns: ["https?://a\\.example/"]).save(to: file)
        #expect(MediaSiteList.load(for: ytdlp, from: file)?.patterns == ["https?://a\\.example/"])
        // A new version is a new file.
        _ = try fake.script("echo 2; echo updated")
        #expect(MediaSiteList.load(for: ytdlp, from: file) == nil)
    }

    @Test func thePatternsAreReadFromYtDlpThroughKavoomsPlugin() async throws {
        let fake = FakeYtDlp()
        defer { fake.remove() }
        // Prints the list only when it was given Kavoom's plugin, and no other.
        let ytdlp = try fake.script("""
        [ "$1" = "--ignore-config" ] && [ "$2" = "--no-plugin-dirs" ] && [ "$3" = "--plugin-dirs" ] || exit 2
        [ -f "$4/kavoom/yt_dlp_plugins/postprocessor/kavoom_sites.py" ] || exit 3
        printf 'KAVOOM-SITES {"version": "9.9", "patterns": ["https?://v[.]example/[0-9]+"]}'
        """)
        let list: MediaSiteList? = await withCheckedContinuation { done in
            MediaSiteList.export(with: ytdlp, environment: ProcessInfo.processInfo.environment) { done.resume(returning: $0) }
        }
        let read = try #require(list)
        #expect(read.version == "9.9")
        #expect(MediaSites.matches(URL(string: "https://v.example/42")!, in: MediaSites.compile(read.patterns)))
    }
}

struct MediaProbeTests {
    @Test func whatYtDlpFindsComesBackAsInfo() async throws {
        let fake = FakeYtDlp()
        defer { fake.remove() }
        let ytdlp = try fake.script(#"printf '{"_type": "video", "title": "Clip", "duration": 12, "formats": [{"format_id": "18", "ext": "mp4", "vcodec": "avc1", "acodec": "mp4a", "height": 360, "width": 640}]}'"#)
        let result = await MediaProbe.run(page: URL(string: "https://v.example/1")!, executable: ytdlp, environment: [:], cookies: nil)
        let info = try result.get()
        #expect(info.title == "Clip")
        #expect(info.formats.first?.resolution == 360)
    }

    @Test func aFailureComesBackInPlainWords() async {
        let fake = FakeYtDlp()
        defer { fake.remove() }
        let ytdlp = try! fake.script("echo null; echo 'ERROR: Unsupported URL: https://v.example/1' >&2; exit 1")
        let result = await MediaProbe.run(page: URL(string: "https://v.example/1")!, executable: ytdlp, environment: [:], cookies: nil)
        #expect(throws: MediaFailure.unsupported) { try result.get() }
    }

    @Test func aPageWithNoFormatsSaysWhyFromItsWarnings() async {
        let fake = FakeYtDlp()
        defer { fake.remove() }
        let ytdlp = try! fake.script(#"""
        echo "WARNING: [youtube] abc: Sign in to confirm your age. This video may be inappropriate for some users." >&2
        printf '{"title": "Restricted", "live_status": "not_live", "formats": []}'
        """#)
        let result = await MediaProbe.run(page: URL(string: "https://v.example/1")!, executable: ytdlp, environment: [:], cookies: nil)
        #expect(throws: MediaFailure.signIn) { try result.get() }
    }

    @Test func aStreamStillToComeIsReadThoughItHasNoFormats() async throws {
        let fake = FakeYtDlp()
        defer { fake.remove() }
        let ytdlp = try fake.script(#"""
        echo "WARNING: [youtube] abc: This live event will begin in 2 hours." >&2
        printf '{"title": "Premiere", "live_status": "is_upcoming", "release_timestamp": 1800007200, "formats": []}'
        """#)
        let info = try await MediaProbe.run(page: URL(string: "https://v.example/1")!, executable: ytdlp, environment: [:], cookies: nil).get()
        #expect(info.isUpcoming)
        #expect(info.startsAt == Date(timeIntervalSince1970: 1_800_007_200))
    }

    @Test func theCookiesFileGoesOnceYtDlpIsDone() async throws {
        let fake = FakeYtDlp()
        defer { fake.remove() }
        let cookies = try HandoffCookies.writeFile([HandoffCookie(name: "a", value: "1", domain: ".v.example")])
        let ytdlp = try fake.script(#"[ -f "$7" ] && printf '{"title": "Signed in", "formats": []}'"#)
        let result = await MediaProbe.run(page: URL(string: "https://v.example/1")!, executable: ytdlp, environment: [:], cookies: cookies)
        #expect(try result.get().title == "Signed in")
        #expect(!FileManager.default.fileExists(atPath: cookies.path))
        #expect(!FileManager.default.fileExists(atPath: cookies.deletingLastPathComponent().path))
    }
}

/// A download in the list, run by a stand-in yt-dlp: under way with its progress, then finished with its file, failed
/// with why, or canceled with everything it started gone.
@MainActor
struct MediaDownloadItemTests {
    private func request(_ fake: FakeYtDlp, choice: MediaChoice = .best) -> MediaRequest {
        let work = fake.folder.appendingPathComponent("work", isDirectory: true)
        try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        return MediaRequest(page: URL(string: "https://v.example/watch?v=abc")!, choice: choice, title: "Clip", ext: "mp4", workFolder: work, estimate: 1000)
    }

    private func manager(_ ytdlp: URL, list: URL? = nil) -> DownloadManager {
        let manager = DownloadManager(listFile: list)
        manager.mediaTools = { MediaTools.Found(ytdlp: ytdlp, ffmpeg: nil) }
        return manager
    }

    private func wait(until done: () -> Bool, seconds: Double = 10) async throws {
        let deadline = Date().addingTimeInterval(seconds)
        while !done(), Date() < deadline { try await Task.sleep(for: .milliseconds(20)) }
    }

    @Test func aDownloadShowsItsProgressThenItsFile() async throws {
        let fake = FakeYtDlp()
        defer { fake.remove() }
        let ytdlp = try fake.script("""
        echo "$@" > "$KAVOOM_TEST/arguments"
        echo 'KAVOOM-ITEM 0 0 1000'
        echo 'KAVOOM-PROGRESS 0 0 {"status": "downloading", "downloaded_bytes": 400, "total_bytes": 1000, "filename": "/w/clip.mp4", "speed": 200.0}'
        sleep 0.4
        echo 'KAVOOM-PROGRESS 0 0 {"status": "finished", "downloaded_bytes": 1000, "total_bytes": 1000, "filename": "/w/clip.mp4"}'
        printf 'abc' > "$KAVOOM_TEST/Clip [abc].mp4"
        echo "KAVOOM-FILE $KAVOOM_TEST/Clip [abc].mp4"
        """)
        let manager = manager(ytdlp)
        var seen: [Int64] = []
        let token = manager.changed.observe { item in if let item, item.state == .downloading { seen.append(item.completedBytes) } }
        let item = manager.startMedia(request(fake), store: nil, isPrivate: false, profile: Profile.defaultID, window: nil)
        #expect(item.state == .downloading)
        #expect(item.filename == "Clip.mp4")
        #expect(!manager.canPause(item))
        try await wait { item.state != .downloading }
        token.cancel()
        #expect(item.state == .finished)
        #expect(seen.contains(400))
        #expect(item.destination?.lastPathComponent == "Clip [abc].mp4")
        #expect(item.filename == "Clip [abc].mp4")
        #expect(item.totalBytes == 3)
        // What it ran with: Kavoom's own arguments, the address last.
        let arguments = try String(contentsOf: fake.folder.appendingPathComponent("arguments"), encoding: .utf8)
        #expect(arguments.hasPrefix("--ignore-config --no-playlist -N 16"))
        #expect(arguments.trimmingCharacters(in: .newlines).hasSuffix("-- https://v.example/watch?v=abc"))
        // Its parts' folder goes once it's done.
        #expect(!FileManager.default.fileExists(atPath: fake.folder.appendingPathComponent("work").path))
    }

    @Test func aFailedDownloadSaysWhyAndTryAgainRunsItAgain() async throws {
        let fake = FakeYtDlp()
        defer { fake.remove() }
        // Fails the first time, then works.
        let ytdlp = try fake.script("""
        if [ ! -f "$KAVOOM_TEST/tried" ]; then
          touch "$KAVOOM_TEST/tried"
          echo 'ERROR: [vimeo] 1: The web client only works when logged-in. Use --cookies to provide account credentials' >&2
          exit 1
        fi
        printf 'abc' > "$KAVOOM_TEST/Clip.mp4"
        echo "KAVOOM-FILE $KAVOOM_TEST/Clip.mp4"
        """)
        let manager = manager(ytdlp)
        let item = manager.startMedia(request(fake), store: nil, isPrivate: false, profile: Profile.defaultID, window: nil)
        try await wait { item.state != .downloading }
        #expect(item.state == .failed)
        #expect(item.failure == MediaFailure.signIn.reason)
        #expect(manager.canRetry(item))
        #expect(manager.retry(item))
        #expect(item.state == .downloading)
        try await wait { item.state != .downloading }
        #expect(item.state == .finished)
        #expect(item.destination?.lastPathComponent == "Clip.mp4")
    }

    @Test func cancelStopsYtDlpAndWhatItStartedAndRemovesItsParts() async throws {
        let fake = FakeYtDlp()
        defer { fake.remove() }
        let ytdlp = try fake.script("""
        echo $$ > "$KAVOOM_TEST/pid"
        sleep 30 &
        echo $! > "$KAVOOM_TEST/child"
        echo 'KAVOOM-PROGRESS 0 0 {"status": "downloading", "downloaded_bytes": 10, "total_bytes": 1000, "filename": "/w/a.mp4"}'
        wait
        """)
        let manager = manager(ytdlp)
        let request = request(fake)
        try Data("part".utf8).write(to: request.workFolder.appendingPathComponent("Clip.mp4.part"))
        let item = manager.startMedia(request, store: nil, isPrivate: false, profile: Profile.defaultID, window: nil)
        let child = fake.folder.appendingPathComponent("child")
        try await wait { item.completedBytes == 10 && FileManager.default.fileExists(atPath: child.path) }
        let pids = try [child, fake.folder.appendingPathComponent("pid")].map {
            try #require(Int32(String(contentsOf: $0, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)))
        }
        manager.cancel(item)
        #expect(item.state == .cancelled)
        #expect(!FileManager.default.fileExists(atPath: request.workFolder.path))
        try await wait { pids.allSatisfy { kill($0, 0) != 0 } }
        #expect(pids.allSatisfy { kill($0, 0) != 0 })
    }

    @Test func aDownloadKavoomQuitInTheMiddleOfIsListedAsStoppedAfterTheNextLaunch() async throws {
        let fake = FakeYtDlp()
        defer { fake.remove() }
        let ytdlp = try fake.script("""
        echo 'KAVOOM-PROGRESS 0 0 {"status": "downloading", "downloaded_bytes": 10, "total_bytes": 1000, "filename": "/w/a.mp4"}'
        sleep 30
        """)
        let list = fake.folder.appendingPathComponent("Downloads.json")
        let first = manager(ytdlp, list: list)
        let item = first.startMedia(request(fake), store: nil, isPrivate: false, profile: Profile.defaultID, window: nil)
        try await wait { item.completedBytes == 10 }
        await withCheckedContinuation { done in first.pauseAllForQuit { done.resume() } }
        #expect(item.state == .failed)
        #expect(item.failure == MediaFailure.quit.reason)
        let next = manager(ytdlp, list: list)
        let listed = try #require(next.items.first)
        #expect(listed.state == .failed)
        #expect(listed.failure == MediaFailure.quit.reason)
        #expect(listed.media?.page == item.media?.page)
        #expect(next.canRetry(listed))
        next.remove(listed)
        // Removing it takes its parts' folder too.
        #expect(!FileManager.default.fileExists(atPath: fake.folder.appendingPathComponent("work").path))
    }

    /// A stand-in that records until it's interrupted, then finishes its file the way yt-dlp does on a live stream.
    private func recorder(_ fake: FakeYtDlp, waits: Bool = false) throws -> URL {
        try fake.script("""
        trap 'printf live > "$KAVOOM_TEST/Live.mp4"; echo "KAVOOM-FILE $KAVOOM_TEST/Live.mp4"; exit 0' INT
        \(waits ? "while [ ! -f \"$KAVOOM_TEST/on\" ]; do sleep 0.1; done" : "")
        echo 'KAVOOM-ITEM 0 0 0'
        printf 'recorded' > "$KAVOOM_TEST/work/Live.mp4.part"
        while true; do sleep 0.1; done
        """)
    }

    @Test func stoppingARecordingKeepsWhatItHas() async throws {
        let fake = FakeYtDlp()
        defer { fake.remove() }
        let manager = manager(try recorder(fake))
        let item = manager.startMedia(request(fake, choice: .record), store: nil, isPrivate: false, profile: Profile.defaultID, window: nil)
        #expect(item.isRecording && !item.isWaitingToStart)
        #expect(!manager.canPause(item))
        // What's here so far comes from its folder: ffmpeg says nothing until it's done.
        try await wait { item.completedBytes == 8 }
        #expect(item.completedBytes == 8)
        #expect(manager.canStopRecording(item))
        manager.stopRecording(item)
        #expect(item.isStopping)
        #expect(!manager.canStopRecording(item))
        try await wait { item.state != .downloading }
        #expect(item.state == .finished)
        #expect(item.destination?.lastPathComponent == "Live.mp4")
        #expect(!item.isStopping)
    }

    @Test func aRecordingThatDoesntFinishInTimeIsStoppedAndSaysSo() async throws {
        let fake = FakeYtDlp()
        defer { fake.remove() }
        let ytdlp = try fake.script("""
        trap '' INT
        echo 'KAVOOM-ITEM 0 0 0'
        while true; do sleep 0.1; done
        """)
        let manager = manager(ytdlp)
        let item = manager.startMedia(request(fake, choice: .recordAudio), store: nil, isPrivate: false, profile: Profile.defaultID, window: nil)
        try await Task.sleep(for: .milliseconds(300))
        manager.stopRecording(item, within: 0.5)
        try await wait { item.state != .downloading }
        #expect(item.state == .failed)
        #expect(item.failure == MediaFailure.unfinished.reason)
    }

    @Test func aStreamStillToComeWaitsThenRecords() async throws {
        let fake = FakeYtDlp()
        defer { fake.remove() }
        let manager = manager(try recorder(fake, waits: true))
        var waiting = request(fake, choice: .whenItStarts(fromStart: true))
        waiting.startsAt = Date().addingTimeInterval(3600)
        let item = manager.startMedia(waiting, store: nil, isPrivate: false, profile: Profile.defaultID, window: nil)
        try await Task.sleep(for: .milliseconds(300))
        #expect(item.isWaitingToStart)
        // Waiting, there's nothing to keep: only Cancel.
        #expect(!manager.canStopRecording(item))
        try Data().write(to: fake.folder.appendingPathComponent("on"))
        try await wait { !item.isWaitingToStart }
        #expect(item.recordingSince != nil)
        try await wait { manager.canStopRecording(item) }
        manager.stopRecording(item)
        try await wait { item.state != .downloading }
        #expect(item.state == .finished)
    }

    @Test func quittingFinishesARecordingFirst() async throws {
        let fake = FakeYtDlp()
        defer { fake.remove() }
        let list = fake.folder.appendingPathComponent("Downloads.json")
        let manager = manager(try recorder(fake), list: list)
        let item = manager.startMedia(request(fake, choice: .record), store: nil, isPrivate: false, profile: Profile.defaultID, window: nil)
        try await wait { manager.canStopRecording(item) && item.completedBytes > 0 }
        await withCheckedContinuation { done in manager.pauseAllForQuit { done.resume() } }
        #expect(item.state == .finished)
        #expect(self.manager(try recorder(fake), list: list).items.first?.state == .finished)
    }

    @Test func aPrivateWindowsDownloadIsNeverKept() async throws {
        let fake = FakeYtDlp()
        defer { fake.remove() }
        let ytdlp = try fake.script("sleep 30")
        let list = fake.folder.appendingPathComponent("Downloads.json")
        let first = manager(ytdlp, list: list)
        let request = request(fake)
        _ = first.startMedia(request, store: nil, isPrivate: true, profile: Profile.defaultID, window: nil)
        try await Task.sleep(for: .milliseconds(200))
        await withCheckedContinuation { done in first.pauseAllForQuit { done.resume() } }
        #expect(manager(ytdlp, list: list).items.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: request.workFolder.path))
    }
}
