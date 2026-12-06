## Native frames and native presentation for Kavoom Smooth video

Test machine: M1 Pro, macOS 27.2, Xcode SDK on this Mac. Every test ran headless: no windows, audio muted, no Kavoom launch. Nothing in the repo was changed.

### 1. Bottom line

The paths differ on one question: can the interpolator get frame N+1 before its display time, without depending on the page's main thread?

- **WebKit SPI:** no. The UI process never sees frames.
- **ScreenCaptureKit (SCK):** no. It captures pixels at or after display time.
- **Native AVPlayer:** yes. This is the only path where it was measured: `AVPlayerItemVideoOutput` returned 4K frames up to about 118 ms ahead of the player clock.

So only a native player removes the "picture one frame behind the sound" lag, the freezes caused by YouTube's main thread, and the 60 Hz rAF limit.

None of these paths makes interpolation cheaper or removes the edge ghosts (the snake against bokeh). Those come from the motion and occlusion model and would carry over to a Metal port unchanged. The native player also adds cost: a second download and decode unless the page's own stream is paused or forced to its lowest quality.

Drawing at 120 Hz instead of 60 Hz doubles the cost per drawn frame: 1–4 ms × 120 is roughly 12–48% GPU time (inference). Note that 24 and 30 fps already divide evenly into 120 Hz.

### 2. Measured on this Mac this session

**Apple's machine-learning interpolators (VTFrameProcessor).** Synthetic NV12 input, one run of about 20 timed calls each. Source: `research/native-bench/bench.m`.

- **Low-latency frame interpolation, size limits.** `isSupported` = 1. For temporal-only use, `maximumDimension(1)` = 1920 and `maximumPixelCount(1)` = 2,073,600, so the cap is 1920×1080. With 2× spatial upscaling the cap is 640×360. These are macOS 27 APIs, and the cap alone rules this out for 2K/4K.
- **Low-latency frame interpolation, timing:**
  - 720p, 1 in-between frame: about 6.7 ms on average (worst 12.7 ms).
  - 720p, 3 in-between frames: 19.3 ms.
  - 1080p, 1 in-between frame: 103 ms. Single run, synthetic input.
- **Frame-rate conversion (quality "normal", 64-bit RGBA half-float input), per source frame:**
  - 1080p, 1 in-between frame: 60 ms (worst 83 ms).
  - 1080p, 4 in-between frames: 76 ms.
  - 4K, 1 in-between frame: 180 ms.
  - The 24p budget is 41.7 ms, so it is not real-time on the M1 Pro.
- **Hardware motion search (`VTMotionEstimationSession`, macOS 26+).** Round-trip time per frame pair:
  - 720p: 1.45 ms
  - 1080p: 4.6 ms (worst 6.7 ms)
  - 4K: 6.7 ms
  - Output is one vector per 16×16 block, as two half-float channels.
  - Which hardware unit runs it was not determined. It could take the block search off the GPU, but only in a native pipeline.

**Codecs.** Source: `research/native-bench/codecs.m`.

- Hardware decode reported: H.264 1, HEVC 1, VP9 1 (only after `VTRegisterSupplementalVideoDecoderIfAvailable`), AV1 0.
- AVFoundation cannot open WebM (no tracks).
- VP9 in MP4 decodes: 48 of 48 frames.
- AV1 in MP4 fails with "Cannot Decode" (-11833 / -12906, decoder not found). There is no AV1 path at all on the M1 Pro.

**yt-dlp 2026.11.23 with `-F` on one public 4K60 YouTube video:**

- It took 2.85 s, with Deno present.
- Alongside the DASH formats (WebM VP9 itag 315, MP4 AV1 itag 701) it listed HLS formats with VP9 in MP4 up to 3840×2160 at 60 fps (itag 628, `vp09.00.51.08`, about 28 Mbps), plus HLS AAC audio groups 233 and 234.
- The URLs carry an expiry (about 6 h at test time) and the client's IP address.

**AVPlayer playing YouTube HLS.** Headless, muted, frames pulled through `AVPlayerItemVideoOutput`. Sources: `research/native-bench/hls.m`, `hls2.m`, `hls3.m`.

- **Stock master playlist:** stayed on the first listed variant (VP9 256×144 at 15 fps) for the whole ~11 s run and never switched up, even with about 5.8 Mbps measured throughput.
- **4K media playlist on its own:** 3840×2160 VP9 at 60.2 fps, first frame after 0.58 s.
- **Pinned master** (the 4K variant plus the AAC group, served from localhost):
  - Video and audio tracks both loaded.
  - First frame after 0.66–0.73 s; AVPlayer reported 0 dropped frames.
  - In the first 2 s there was a 113–225 ms stall at startup.
  - After 2 s: largest gap between new frames 21–23 ms (with 4 ms polling), and no skipped timestamps.
- **The same pinned playlist from a `file://` URL:** the item never became ready.
- **Lookahead** (asking `itemTimeForHostTime(now + X)`): frame timestamps ran ahead of the player's current time by 47.7 ms (minimum 40) for X = 50 ms, 97.7 ms (minimum 91) for X = 100, and 117.6 ms (minimum 110.6) for X = 120. Nothing beyond 120 ms was tested.

### 3. Path A: WebKit SPI and private API

Not feasible without shipping your own WebKit. These findings are from WebKit's GitHub `main`, which may differ from the 27.2 system build.

- **UI process side.** For video it holds only a `WKLayerHostView`, whose layer is a `CALayerHost` given a `contextID` from the GPU process (`VideoPresentationManagerProxy.mm`, `createLayerHostViewWithID`). Reading pixels back from a `CALayerHost` through private render-server calls was not investigated. So "only a context ID", not "proven impossible".
- **Media SPI.** Everything in `WKWebViewPrivate.h` is control or state: `_togglePictureInPicture`, `_enterFullscreen`, `_closeAllMediaPresentations`, `_nowPlayingMediaTitleAndArtist`, `_playPredominantOrNowPlayingMediaSession`, `_mediaPlaybackControlsView`, `_setPageMuted`, and similar. The snapshot SPIs (`_snapshotRect…`, `_takeSnapshotOfNode` on macOS 26.4) are asynchronous image snapshots, not usable per frame.
- **Why the page always gets frames late.** This explains the measured late frames:
  - In the GPU process, `VideoMediaSampleRenderer` decodes ahead into `m_decodedSampleQueue`.
  - It calls `notifyHasAvailableVideoFrame` only from `maybeQueueFrameForDisplay`, once a frame is displayed (presentation time at or before current time).
  - From there: GPU-process main thread → `checkNewVideoFrameMetadata` / `updateLastVideoFrame` → IPC to the web content process → rVFC at the page's next rendering update.
  - Decoded future frames never leave the GPU process.
- **Clock only.** The UI process does receive media timing: `PlaybackSessionInterfaceMac::currentTimeChanged(currentTime, anchorTime)` sets `WebPlaybackControlsManager.timing` (an `AVValueTiming` with anchor value, anchor timestamp and rate). That is a possible clock, not frames, and it is reachable only through private objects. Kavoom's JS `currentTime` sampler is the practical clock.
- **Patching WebKit.** Lookahead inside WebKit would mean patching `VideoMediaSampleRenderer` in a custom WebKit build with its own GPU process. Very high effort, and not recommended.

### 4. Path B: ScreenCaptureKit capturing Kavoom's own window

A lateral move; not recommended unless main-thread freezes are the dominant complaint.

- **Permission:** documented but not exercised here. `+[SCShareableContent getCurrentProcessShareableContent…]` (macOS 14.4+) is described in the header as content "available to capture by current process without user consent via TCC". An Apple forum thread (849969, macOS 27) has DTS saying capture outside your own content needs Screen Recording consent.
  - Test that would settle it: a Dev build with Screen Recording denied calls `SCShareableContent.currentProcess`, streams its own window with `SCContentFilter(desktopIndependentWindow:)`, and checks three things: the playing `<video>` is present in the frames, no prompt appears, and whether the menu-bar recording indicator shows.
- **Pixels:**
  - Frames are post-composite, at window resolution, with YouTube's controls, captions and ads baked in.
  - Frames carry no media timestamps, so new video frames must be detected by content or timing.
  - The overlay must be a separate window kept out of the capture.
  - DRM video presumably captures black (not verified).
  - WebKit bug 331092: video in a captured `WKWebView` window goes blank when the window is on another Space (occlusion).
- **Frame rate:** not the blocker. WWDC22 session 10155 says single-window capture can reach 120 fps. The project's own notes measured 60–75 fps on the 5K. Either is enough for 24–30 fps sources.
- **Latency:** no data from this session.
- **Lookahead:** none. The interpolator still has to wait for frame N+1, so the picture lags by at least one source frame interval plus capture latency. The A/V lag stays, while drawing becomes independent of YouTube's main thread and native 120 Hz output becomes possible.
- **Cost:** an extra window-server composite and copy per frame (not measured).
- **Effort:** about 1–2 weeks to prototype.

### 5. Path C: native playback (yt-dlp → AVPlayer → Metal interpolator)

This is the only path with lookahead.

**What is verified:**
- YouTube 4K60 VP9 plays from HLS (VP9 in MP4) with AAC audio in AVPlayer, with VP9 decoded in hardware.
- Frames arrive up to about 118 ms ahead of display, so interpolation adds no lag.
- A/V sync is handled inside AVPlayer.

**Inference, never measured — the whole page-to-native sync design:**
- Reuse PageVideos, which already reports video state and drives play, pause, seek and volume for the mini player, to mirror the page.
- Keep the page's video paused, or muted at its lowest quality.
- Align with `AVPlayer setRate:time:atHostTime:`.
- Present with `CAMetalLayer` and `NSView.displayLink` (macOS 14+) on a background run loop. Alternatively, enqueue 1/120-spaced frames into `AVSampleBufferDisplayLayer` or `AVSampleBufferVideoRenderer` (macOS 14+) under an `AVSampleBufferRenderSynchronizer`, so the render server times them regardless of app-thread stalls. 120 fps on that path is untested.

**Blockers:**
1. **Compositing order.** A native view cannot slot between DOM layers, so it covers YouTube's controls, captions, ads and end screens. The options:
   - A "smooth player" mode with its own controls (simplest).
   - Hole-punching: a native layer under transparent page regions (fragile).
   - With either, scrolling is asynchronous in the UI process, so the overlay lags during scroll. Fall back to the page's video while scrolling (inference).
2. **Start-up delay and Deno.** About 2.85 s for yt-dlp plus 0.6–0.7 s to first frame; resolve when the page loads. yt-dlp has needed a JS runtime for YouTube since 2025.11.12, and Kavoom uses the user's Deno rather than installing one.
3. **URL life.** Signed URLs expire (about 6 h) and are tied to the IP address, so they must be resolved again on expiry or network change.
4. **Restricted videos.** Login-only, age-gated and members-only videos need cookies; live streams and premieres are untested.
5. **YouTube client churn.** HLS formats depend on yt-dlp's client choice. The yt-dlp wiki (July 2026) says `web_safari` HLS formats "do not require PO Token for GVS at this time", and that `web` offers only SABR formats.
6. **Codec coverage.** On the M1 Pro only H.264, HEVC and VP9 inside MP4 or HLS work. AV1 has no decoder and WebM cannot be demuxed. A video without HLS VP9 variants is limited to 1080p H.264 unless Kavoom adds its own WebM demuxer.
7. **ABR.** The stock master playlist stuck at 144p, so Kavoom needs a pinned master playlist and its own quality switching. Localhost serving worked; an `AVAssetResourceLoader` custom scheme is untested.
8. **DRM sites** (Netflix, Disney+, Prime, Apple TV) are impossible on every path.
9. **Double download** if the page keeps streaming.

**Other sites:**
- Progressive MP4: hand `currentSrc` to AVPlayer, with cookies and Referer added.
- HLS sites (Twitch, Vimeo): through yt-dlp.
- DASH-only sites: need a DASH→HLS shim.

**Effort:**
- Opt-in "smooth player" for YouTube and MP4, with its own controls and a Metal port of the existing engine: about 3–5 weeks.
- Seamless in-page takeover (puppet sync, captions, ads, scrolling, fullscreen, PiP, ABR): another 6–10 weeks or more, plus ongoing upkeep as YouTube changes.

### 6. Path D: intercepting the page's MSE bytes

All inference, not tested.

- How it would work: hook `SourceBuffer.prototype.appendBuffer` in the page's world, pass the bytes to native code, then demux, decode with VideoToolbox, interpolate, and present synced to the page's clock.
- Advantages: no yt-dlp, no second download, and it covers any MSE site except DRM.
- Problems:
  - Needs a WebM demuxer, since YouTube gives WebKit VP9 in WebM.
  - The documented `WKScriptMessage` body types are NSNumber, NSString, NSDate, NSArray, NSDictionary and NSNull, with no binary. Bytes would need base64 or a POST to a custom scheme (untested).
  - The page still decodes too (double decode).
- Effort: about 6–10 weeks.

### 7. Lip sync

The current in-page picture lag is 60–90 ms. That is audio leading video by 60–90 ms, which is past the roughly 45 ms audio-lead detectability threshold of ITU-R BT.1359 (as summarised on Wikipedia; sources disagree on the sign convention). Only Path C removes that lag.

### 8. Recommendation within this angle

- If anything native is built, make it an opt-in "native smooth player" (Path C) for YouTube and MP4: yt-dlp HLS → AVPlayer → Metal port of the current engine, optionally using `VTMotionEstimationSession`, with its own controls.
- Do not attempt a seamless in-page replacement first.
- Drop WebKit SPI (Path A) and ScreenCaptureKit (Path B).
- Do not use Apple's frame-rate conversion or low-latency interpolation for 2K/4K on the M1 Pro.

### Sources

- WebKit (GitHub `main`):
  - https://github.com/WebKit/WebKit/blob/main/Source/WebKit/UIProcess/Cocoa/VideoPresentationManagerProxy.mm
  - https://github.com/WebKit/WebKit/blob/main/Source/WebKit/UIProcess/API/Cocoa/WKWebViewPrivate.h
  - https://github.com/WebKit/WebKit/blob/main/Source/WebCore/platform/graphics/cocoa/VideoMediaSampleRenderer.mm
  - https://github.com/WebKit/WebKit/blob/main/Source/WebCore/platform/graphics/avfoundation/objc/MediaPlayerPrivateMediaSourceAVFObjC.mm
  - https://github.com/WebKit/WebKit/blob/main/Source/WebCore/platform/mac/PlaybackSessionInterfaceMac.mm
  - https://github.com/WebKit/WebKit/blob/main/Source/WebKit/UIProcess/API/Cocoa/WKScriptMessage.h
- WebKit commit notice on rVFC metadata (Dec 2024): https://lists.webkit.org/pipermail/webkit-changes/2024-December/310647.html
- WebKit bug 331092: https://bugs.webkit.org/show_bug.cgi?id=331092
- WWDC25 session 300 (VTFrameProcessor): https://developer.apple.com/videos/play/wwdc2025/300/
- Apple forum thread on low-latency interpolation size limits: https://developer.apple.com/forums/thread/805338
- https://developer.apple.com/documentation/videotoolbox/vtlowlatencyframeinterpolationconfiguration
- https://developer.apple.com/documentation/screencapturekit/scshareablecontent
- Apple forum thread 849969 (ScreenCaptureKit consent): https://developer.apple.com/forums/thread/849969
- WWDC22 session 10155 (ScreenCaptureKit): https://developer.apple.com/videos/play/wwdc2022/10155/
- yt-dlp PO Token Guide: https://github.com/yt-dlp/yt-dlp/wiki/PO-Token-Guide
- yt-dlp JS runtime requirement: https://github.com/yt-dlp/yt-dlp/issues/15012
- Lip-sync thresholds: https://en.wikipedia.org/wiki/Audio-to-video_synchronization and https://www.itu.int/dms_pubrec/itu-r/rec/bt/R-REC-BT.1359-1-199811-I!!PDF-E.pdf
- macOS 27 SDK headers (local): `VTFrameProcessor_LowLatencyFrameInterpolation.h`, `VTFrameProcessor_FrameRateConversion.h` (maximum 8192×4320 on macOS), `VTMotionEstimationSession.h`, `SCShareableContent.h`, `AVPlayer.h` (`setRate:time:atHostTime:`), `AVPlayerItemOutput.h`, `AVSampleBufferVideoRenderer.h`, `NSView.h` (`displayLinkWithTarget:`)

### Files

Only the test sources are kept, in `research/native-bench`. The signed URLs (which contain the user's IP), playlists, test clips and binaries were deleted.

- `research/native-bench/bench.m`
- `research/native-bench/codecs.m`
- `research/native-bench/hls.m`
- `research/native-bench/hls2.m`
- `research/native-bench/hls3.m`