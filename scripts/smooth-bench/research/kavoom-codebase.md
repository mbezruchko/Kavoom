KAVOOM CODEBASE REPORT: native smooth-playback reuse map and suspects for the ghosts and jerks in the smooth-video presenter. Read-only. Nothing in the repo was changed, nothing was launched, and mnctl was not run.

Evidence tiers. Every claim is labelled with one of these:
- [code]: read in the repo, cited as file:line.
- [WebKit-main]: from a summarising WebFetch of upstream WebKit main. It is not verbatim, and it is not necessarily the WebKit that ships in macOS 27.
- [unverified]: recall or inference.

Line numbers in video-upscale.js and video-motion.js refer to the uncommitted working tree on branch smooth-video. video-motion.js is untracked and video-upscale.js is modified. The lateness and stall figures come from the task text; I did not measure them. For every suspect below, the code mechanism is certain from reading. Whether it actually fires on the snake or beach clips is unconfirmed.

======================================================================
0. RANKED VERDICT
======================================================================

Ghosts, most likely first:
- G1. The OBMC drawing path has no one-sided occlusion handling.
- G2. Occlusion and consistency checks are switched off on low-texture backgrounds such as bokeh.
- G3. The motion grid is coarse: 32 px blocks at 1440p and 48 px at 4K, with blurred-luma weights.
- G4. 40–60% of refreshes are two-ended blends, and every refresh is resampled.

Jerks, most likely first:
- J1. When a frame is late, the picture carries forward 0.35 of a frame, then snaps back to hold.
- J2. The pair-wide "strength" squeeze, and the per-pixel distrust squeeze, produce uneven per-refresh steps (0.2/0.7 frame instead of a steady 0.4) and a jump at t=0.5. Nothing smooths this from one pair to the next.
- J3. The canvas is drawn on the page's rAF, so page stalls freeze it, and switching between canvas and video jumps 50–90 ms.
- J4. Every 500 ms a forced style and layout read runs inside rAF.

On the native side: nothing in Kavoom touches AVPlayer, AVKit, VideoToolbox or CoreVideo for video. The page plumbing is extensive and reusable: detection, commands, geometry, the mini player's hosting, fullscreen, the yt-dlp probe and cookies, and an off-main-thread Metal plus CAMetalDisplayLink loop. The media source is the hard missing piece. MSE (blob:) pages cannot hand frames to native code, so a native player needs a second, AVFoundation-playable stream (direct src, HLS, or yt-dlp) that stays locked to the page's clock.

======================================================================
1. HOW VIDEO ON A PAGE IS DETECTED AND CONTROLLED FROM SWIFT TODAY [code]
======================================================================

Detection: Kavoom/Web/PageVideos.swift
- The script is at :13–233. It runs in every frame, in the .defaultClient world, wired in Kavoom/Web/WebKitSetup.swift:105–106.
- `describe()` (:34–43) reports, per video:
  - its index;
  - its rect from getBoundingClientRect, in CSS px of the frame's viewport;
  - videoWidth/videoHeight;
  - playing, ended, muted, volume, loop, autoplay, controls;
  - user-started, in-link, disablePictureInPicture;
  - object-fit;
  - currentTime and duration.
  It does not report currentSrc, mediaKeys/DRM, or caption state.
- `report()` (:44–54) posts only when a key changes (:50). The key does not include `t`, so time reaches Swift only through `watch`.
- Events (:56–65): play, playing, pause, ended, emptied, loadedmetadata, resize, volumechange, PiP and presentation-mode changes, page resize and fullscreenchange. They are debounced by 150 ms (`soon`, :55). Scrolling reports only while a video plays.
- There are no seeking, seeked, ratechange, waiting or timeupdate hooks.
- `watch(on)` (:147) reports every 250 ms. Only the mini player uses it.

Swift side:
- `userContentController` (:281–304) stores a `Frame` per frame id per webView (:236–245) and fires the `reported` Signal (:253).
- `playing(in:)` and `followed(in:)` (:262–273) pick the watched video using MiniPlayerLayout.
- `isPresentingItself` (:276–279) is true for PiP or fullscreen.
- The PageVideo model is at Kavoom/Window/MiniPlayerLayout.swift:7–33.

Commands: PageVideos.run and send (:311–327) use callAsyncJavaScript in the frame:
- toggle, pause, seek, seekTo, volume, unmute, loop;
- reveal and restore (scroll into view and back);
- isolate, isolateFrame, unisolate: hide everything except the video through `data-mn-mini` marks (:69–144), with no reflow;
- frames (iframe rects, used for origins);
- watch and report.

Geometry, from CSS to web-view points:
- MiniPlayer.pictureRect(in:) at Kavoom/Window/MiniPlayer.swift:887–897. Scale is webView.bounds.width divided by the main frame's viewport width. It is clipped to the visible part.
- MiniPlayerLayout.pictureRect (:153–162) handles object-fit letterboxing.
- PageVideos.origin (:330–345) handles videos inside iframes.

Mini player (MiniPlayer.swift):
- `start` (:420–510) moves the tab's live PageHolder, and the web view in it, into MiniPlayerView inside a floating MiniPlayerPanel. It wires the card buttons to `command()` (:773–780), reveals the video, turns `watch` on and isolates (:753–770).
- MiniPlayerView.adopt, shown and release are at :1408–1436.
- `show`/`layout` (:1439–1462) set host.bounds so that only the video's rect fills the card.
- MiniPlayerPage (:2765) never takes the pointer.
- `pageReported` (:836–885) follows the video and handles a lost video after 2 s.
- Auto-move on leaving the app is in Kavoom/Web/AutoPictureInPicture.swift: `take` at :104–126.

Fullscreen:
- Kavoom/Web/PageFullScreen.swift and Kavoom/Resources/page-fullscreen.js.
- Page-fill mode overrides requestFullscreen and webkitEnterFullscreen (js:236, :256). `enter` (:162) fixes the element over the viewport (:72), and `leave` is at :182.
- The page posts `mnFullScreen`, which Messages (swift:255–263) turns into Tab.isInPageFullScreen (Kavoom/Tabs/Tab.swift:238).
- `exit` and `expand` are at swift:241 and :249.
- WebKit's own full-screen window is watched through KVO in Kavoom/Web/PageHolder.swift:102.

PiP: private `_togglePictureInPicture`, `_isPictureInPictureActive` and `_canToggle…`, in Kavoom/Web/BrowserWebView.swift:827–848. PictureInPicture.floatSoon is at :850+.

Native control over a live page region: PageHolder's expand button (PageHolder.swift:230–290, revealExpand at ~:243) reuses MiniPlayerView.overlayButton. This is the closest precedent for a native overlay in the page card.

Smooth-video wiring:
- Kavoom/Web/VideoUpscale.swift. Settings are at :15–30. The world is `mn-upscale` (:32). The script is video-motion.js followed by video-upscale.js (:36–49), attached per tab at Tab.swift:1040.
- The `mn-upscale` world has no WKScriptMessageHandler, so the page cannot push anything to Swift. Stats can only be pulled.
- Debug command `upscale on|off|smooth on|off|stats|js <body>`: Kavoom/App/DebugBridge.swift:3927–3935. It runs in the same world.

======================================================================
2. REUSABLE PIECES FOR A NATIVE PATH [code]
======================================================================

A. Off-main-thread Metal presenter: Kavoom/Window/LoadingGlow.swift
- CAMetalLayer setup at :43–66 (bgra8, framebufferOnly, presentsWithTransaction=false, actions disabled).
- GlowRenderer (device and queue, async library compile) at :449+.
- GlowDrawer (CAMetalDisplayLinkDelegate) at :579–700. It creates the link at :643 with preferredFrameLatency=1. `metalDisplayLink(_:needsUpdate:)` at :662 uses update.targetPresentationTimestamp, the exact vsync to pick t for.
- GlowThread (its own run loop, .userInteractive) at :728–753.
- This is the right skeleton for a native interpolator loop that runs at 120 Hz independently of the page's main thread.

B. yt-dlp:
- Kavoom/Web/MediaTools.swift: `locate` at :32, `environment` at :48, the weekly self-update at :67–86.
- Kavoom/Web/MediaDownload.swift:
  - MediaArguments.probe (`-J --flat-playlist --ignore-no-formats-error`) at :322.
  - MediaProbe.run at :870, with a 60 s ceiling at ~:894.
  - MediaCookies.file at :598 writes the tab's site cookies from its WKWebsiteDataStore to a Netscape file.
  - MediaInfo.parse at :87.
- MediaPanel.look (Kavoom/Window/MediaPanel.swift:386–410) caches 30 probes.
- Gap: MediaFormat.init (MediaDownload.swift:30–48) throws away `url`, `vcodec`, `fps`, `protocol`, `http_headers` and full width/height. A native player needs those.
- Gap: yt-dlp may not be installed. MediaInstall fetches Kavoom's own copy only on demand.

C. Audio: AVFoundation appears only as AVAudioEngine in Kavoom/Extensions/NativeAudioOut.swift and a Core Audio process tap on WebKit's GPU process in SystemAudioTap.swift. Neither is needed if the page keeps its own audio.

D. Per-tab WebKit preferences:
- Each tab gets a fresh WKWebViewConfiguration (WebKitSetup.makeConfiguration at :22). Opened pages get their preferences copied (separatePreferences at :32, called at Tab.swift:976).
- FeatureFlags/WebKitFeatures (Kavoom/Developer/FeatureFlags.swift) set flags through the private `_setEnabled:forFeature:` call.
- Limits:
  - `applyToOpenPages` (:142–145) and the overrides (:130–137) are gated on DeveloperTools.isOn, so no per-tab call exists today.
  - :139–140 notes that many flags apply only on reload.
  - :68–70 records why PreferPageRenderingUpdatesNear60FPS stays on: pages drawn at 120 starved scrolling on the 5K.

E. Measurement:
- PerfProbe (Kavoom/App/PerfProbe.swift:20+) logs display ticks, main-thread busy spans and marks on the CACurrentMediaTime clock.
- ScrollBench's webView CADisplayLink ticker is at DebugBridge.swift:~4550–4640.

F. No video code exists for AVPlayer, AVPlayerLayer, AVSampleBufferDisplayLayer, AVPlayerItemVideoOutput, VideoToolbox or CVMetalTextureCache (grep over Kavoom/*.swift). No code makes a WKWebView transparent (no drawsBackground=false on web views).

======================================================================
3. WHAT A NATIVE OVERLAY (AVPlayer, or VideoToolbox plus Metal, synced to the page's <video>) WOULD NEED
======================================================================

1. A source the native side can open. [code] plus [unverified]
   - Add `currentSrc`, a mediaKeys flag and a captions flag to `describe()`.
   - A blob: src means MSE, which native code cannot read.
   - For a plain https MP4 or HLS src: AVURLAsset with cookies from MediaCookies or the store.
   - For YouTube and other MSE sites: extend MediaFormat to keep url, codec, fps and headers, then choose an AVFoundation-playable rendition. [unverified] AVPlayer handles HLS and progressive MP4 (H.264/HEVC). DASH with separate video and audio, and VP9/AV1 in WebM, are generally not playable. M1 Pro has no AV1 hardware decode. Other agents should verify this.
   - Stream URLs expire, so the probe must be refreshed.

2. A clock bridge. [code] gap
   - Today `t` arrives at 4 Hz at best.
   - Needed: page events for seeking, seeked, ratechange, waiting, pause and play, plus periodic (mediaTime, performance.now) samples from rVFC. Map them to host time and drive the native player: AVPlayer.setRate(_:time:atHostTime:) or a synchronizer, with frames pulled per CAMetalDisplayLink targetPresentationTimestamp.
   - [unverified] WebKit's performance.now and CACurrentMediaTime may share the mach clock; this needs checking.
   - Keep the page's <video> as the master for audio and for the site UI.

3. Geometry at display rate.
   - Rects arrive debounced by 150 ms, so an overlay over a scrolling page would lag.
   - [inference] Swift effectively owns a stable rect only in three places: the mini-player card (MiniPlayerView.show/layout), page-fill fullscreen (fixed over the viewport, page-fullscreen.js:72), and WebKit's full-screen window. Those are the natural first targets. Inline overlay would need a per-frame rect channel or hiding while scrolling.

4. Z-order and UI.
   - A layer above the web view covers the site's controls and its DOM captions. [inference] YouTube's captions are DOM elements, not textTracks.
   - Option 1: own controls. MiniPlayerView already has play/pause, ±15 s, progress, volume and repeat, plus the PageHolder expand-button pattern.
   - Option 2: punch-through. Make the page transparent over the player and set the video's opacity to 0 with isolate-style marks. This is new and fragile.
   - The existing gating applies unchanged: step aside for DRM, PiP and captions (video-upscale.js:262–275).

5. Cost. [inference] Every frame is decoded twice: by the page, which keeps playing hidden for audio and clock, and by the native player. Hardware decode makes this cheap, but not free.

6. Interpolation natively. The WGSL in video-motion.js is already GPU code, so a port to MSL fed by AVPlayerItemVideoOutput and a CVMetalTextureCache is mechanical. A system frame-rate-conversion API is another option; other agents cover it.
   - What native gains [inference]: no page main-thread stalls; no CSP or Trusted Types limits on workers; 120 Hz output; explicit presentation timestamps; and possibly access to the next frame before its display time, which would remove the one-interval lag. That last point is unverified.

Cheap lead short of going native (needs verifying):
- [WebKit-main] Page::preferredRenderingUpdateFramesPerSecond passes settings().preferPageRenderingUpdatesNear60FPSEnabled() to preferredFramesPerSecond(...).
- With IncludeAnimationsFrameRate, it raises the rate to the DocumentTimeline maximumAnimationFrameRate. GPU canvases registered through addGPUCanvasRequestingRenderingUpdatePacing can lower it.
- In the portion fetched, scheduler->adjustRenderingUpdateFrequency() is called from timeline max-rate changes, visual idle, low power and thermal changes. No settings-change hook was seen, so flipping the preference on a live page may do nothing until reload. [unverified]
- Even if it works, 120 Hz doubles the per-drawn-frame cost, which is the opposite of what the user asked for. Its gain is cadence: 120/24 = 5 identical phases per frame, instead of 2.5 at 60 Hz.

======================================================================
4. SUSPECTS IN THE CURRENT PRESENTER (code reading; firing unconfirmed)
======================================================================

Cadence arithmetic. Nothing in tick() locks the drawn moment to source frames. moment = clock − (interval + margin) (video-upscale.js:669), and the margin keeps adapting (:663–666), so the phase φ drifts.
- 24p→60 Hz: phases are {φ, φ+.2, φ+.4, φ+.6, φ+.8} mod 1.
- 25p: 12 phases spaced 1/12.
- 30p: {φ, φ+.5}.
- Consequences:
  - Practically no refresh shows an unmodified source frame. The plain-frame early-outs need t ≤ 0.001 or t ≥ 0.999 (motion.js:632–634, 659–660). Every other refresh is resampled through Catmull-Rom.
  - 40–60% of refreshes have toB strictly between 0 and 1. These are two-ended blends (motion.js:662, 686); toB = smoothstep(0.25, 0.75, t). For 30p, exactly every other refresh is a blend; at φ≈0 or 0.5, the second phase sits at t≈0.5, a 50/50 blend.
  - The share of blends, and when a phase crosses t=0.5, change as φ drifts. Artefacts can therefore come and go with no change in the content.

GHOSTS

G1. [code] OBMC ignores one-sided occlusion.
- obmc reads the occlusion texture only as `unsure = …smoothstep(0.4, 0.8, min(h.x, h.y))` (motion.js:652). That needs both directions to be occluded.
- Ordinary covered or uncovered regions at a moving object's edge are one-sided. There both ends are blended at toB.
- When colours differ by more than col0/col1 = 0.12/0.28 (:684–686; defaults at :851), only the nearer end is taken. That flips content at t=0.5 (`select(cb, ca, t < 0.5)`).
- Low-contrast edges, such as a snake against bokeh, fall under 0.12 and become semi-transparent double images.
- The older `warp` mode does handle one-sided occlusion (:752–771).
- Cost: in obmc mode the per-pair densify and occlusion passes (:1009–1020, :1032–1042) feed only this min() term and the debug view.

G2. [code] Detail gating switches off the occlusion and consistency checks on smooth backgrounds.
- conf judges consistency only if detail > tex0 = 0.012 (:379–381).
- occlusion is multiplied by step(tex0, detail) (:434).
- [inference] Bokeh around the snake will be below threshold. The band right next to the moving edge is then fully trusted.

G3. [code] Coarse motion.
- scale = round(W/640) (:857), giving 640-px-wide luma (:858–865). Blocks are 8 px there: 32 source px at 2560 and 48 at 3840.
- The OBMC grid is the bilateral grid with midStride 8 (:851, :890), weighted bilinearly over 4 blocks (:635–646).
- Vectors are refined to 0.25 px at the base level: 1 px at 1440p, 1.5 px at 4K.
- Per-pixel block weights use |LA−LB| sampled from that blurred luma (:664–671). They cannot separate the object from the background at the edge.
- A neighbouring background block's vector leaks up to one block (48 px at 4K) into the object at partial weight.

G4. [code] The two-ended blend rate (see cadence above). Misalignment of 0.5–1.5 px (G3) between A and B shows up as faint doubled edges on 40–60% of refreshes, and grain is softer on the blended refreshes. This is periodic with the cadence. sharp() Catmull-Rom is at :608–627.

G5. [code] The bilateral search reruns for every drawn moment.
- midKey = pair.serial + t (:1088–1112). The search is :517–567, with 16 candidates and 3 refinement rounds.
- [inference] Ambiguous low-texture blocks can choose a different vector at each t. Through the OBMC window this shimmers the neighbouring object edge from refresh to refresh.
- It is also the per-drawn-frame GPU cost.

G6. [code] Output resolution and cost. Smoothing alone renders at the frame's own size, shrunk only when the frame is more than 1.5× display pixels per axis (video-upscale.js:376–378). Up to 3840×2160 shader invocations per drawn frame (maxPixels, :34).

JERKS

J1. [code] Carry, then a backward snap. Past the newest frame, the motion is extrapolated up to maxCarry = 0.35 of the pair span (video-upscale.js:67, :680–690). After that it holds the newest frame as is (:691–696).
- On screen: position b+0.35, then b. That is a backward jump of about 15 ms of motion at 24p, followed by a forward jump when the late frame arrives.
- It fires when lateness exceeds margin + 0.35·interval. margin is p95 + 3 ms, clamped to [8, 50] ms (:55–57, :663–666). The 33–66 ms stalls and 43 ms local lateness from the task text are in range.
- Instruments: stats().holds and .carried. `__mnUpscale.trace(n)` puts t = −1 for holds into window.__mnUpscaleTrace, so a pattern like t≈1.3 → −1 → 0.4 would confirm it.

J2. [code] Squeeze makes the steps uneven.
- squeezed(t, s) = t<0.5 ? t·s : 1−(1−t)·s (motion.js:449). It is applied pair-wide through strength() (:444–448; used at :523 and :631), and again per pixel with s = 1−distrust (:650–658).
- For s<1 there is a jump of (1−s) frame at t=0.5. Example: 24→60 with φ=0.1 and s=0.5 gives steps of 0.70, 0.20, 0.20, 0.70, 0.20 frame instead of a steady 0.4.
- s comes from GPU stats per pair: cut, hard (more than 0.2–0.4 of blocks with SAD > 0.06), lost (0.12–0.3 untrusted). Nothing smooths it from pair to pair.
- [inference] A beach dolly with water may sit inside those bands. The steps would then go irregular from pair to pair, which reads as small jerks, and the per-pixel version makes local juddering patches.
- No instrument exists. stats() and trace record only the raw t, and pair.stats is never read back.

J3. [code] Drawing follows the page.
- The loop is page rAF (video-upscale.js:597–620), so a main-thread stall freezes the canvas and then jumps.
- More than 5 stalls in 2 s sends the video back to its own picture for 15 s (:61–63, :630–644), and stepping aside also happens on pause, release or place() failure (:606–612). Each switch between the canvas (interval + margin, about 50–90 ms behind) and the live video is a 50–90 ms time jump: forward on leaving, backward on re-entering.
- Start-up: before `interval` is known, the newest frame is drawn undelayed (:701–704), then the delay jumps in.

J4. [code] Periodic forced layout.
- Every `recheck` = 500 ms (:36), tick and take call place() (:653, :513), which runs drawable() and pictureBox(): getComputedStyle, offsetParent, offsetLeft, clientWidth, textTracks (:240–275).
- On a heavy page that is a 2 Hz forced style and layout inside rAF. Instrument: stats().longestMs.

J5. [code] plus [WebKit-main] Frame labelling.
- take() labels `new VideoFrame(video)` (:427) with meta.mediaTime (:534, :555).
- WebKit builds that VideoFrame from player()->videoFrameForCurrentTime() and stamps it with that frame's own presentationTime. Comparing grabbed.frame.timestamp/1e6 with meta.mediaTime is therefore a cheap check, and a better label.

J6. [code] Skipped frames are invisible in smooth mode. presentedFrames is compared only in the non-smooth branch (:494–497). In the smooth branch it is stored (:486) and never checked. Pairs spanning up to 3.5 intervals are still interpolated (:52, :543).

J7. [code] GPU ordering. When moment ≥ the newest shot, the pending search is flushed before this refresh's render (:671). The render then queues behind a 3–5 ms or longer search. Timestamp queries exist in the engine (motion.js:962–964, :1097, :1124), but the presenter never passes querySet (Motion.create at video-upscale.js:524), and the device is requested without features (:202).

J8. [code] plus [unverified] Clock.
- offset = currentTime − at, smoothed by 5% per tick, with a hard re-snap above 40 ms (:659–662).
- `at` is the snapped rAF timestamp (:587–595). currentTime is read when the callback runs.
- Whether WebKit's currentTime extrapolates from "now" or stays stable within a task is unverified. A stall near 40 ms could cause hard re-snaps.

======================================================================
5. A/B TESTS WITHOUT CODE CHANGES [code]
======================================================================

- `MNSmoothEngine.defaults` is exported (motion.js:1168) and spread into each create() (:855; strengthParams at :888).
- Through `upscale js <body>` (DebugBridge.swift:3927–3935, same world), the caller can set for example:
  - `MNSmoothEngine.defaults.mode='warp'` to test G1;
  - `lost0=lost1=hard0=hard1=cutLo=cutHi=99` to disable the pair squeeze (J2);
  - `col0=0` and/or `midStride=4`.
- Then force a new engine with `__mnUpscale.set(false,false)` followed by `set(sharp,true)`.
- The OBMC debug view exists (red = SAD, green = untrusted, blue = both-sided occlusion; motion.js:654–657), but the presenter hard-codes debugView=false (video-upscale.js:726).

======================================================================
SOURCES
======================================================================
- WebKit WebCodecsVideoFrame.cpp (main, summarised fetch): https://raw.githubusercontent.com/WebKit/WebKit/main/Source/WebCore/Modules/webcodecs/WebCodecsVideoFrame.cpp
- WebKit Page.cpp (main, summarised fetch of chars 100k–200k: preferredRenderingUpdateFramesPerSecond, add/removeGPUCanvasRequestingRenderingUpdatePacing, adjustRenderingUpdateFrequency callers): https://raw.githubusercontent.com/WebKit/WebKit/main/Source/WebCore/page/Page.cpp
- Flag rename history (Force…At60FPS → PreferPageRenderingUpdatesNear60FPS): https://bugs.webkit.org/show_bug.cgi?id=222580
- Report that the flag does not affect PWAs: https://bugs.webkit.org/show_bug.cgi?id=272226

Key files (absolute paths):
- Kavoom/Resources/video-upscale.js
- Kavoom/Resources/video-motion.js
- Kavoom/Web/VideoUpscale.swift
- Kavoom/Web/PageVideos.swift
- Kavoom/Window/MiniPlayer.swift
- Kavoom/Window/MiniPlayerLayout.swift
- Kavoom/Web/AutoPictureInPicture.swift
- Kavoom/Web/PageFullScreen.swift
- Kavoom/Resources/page-fullscreen.js
- Kavoom/Web/PageHolder.swift
- Kavoom/Web/BrowserWebView.swift
- Kavoom/Web/MediaDownload.swift
- Kavoom/Web/MediaTools.swift
- Kavoom/Window/MediaPanel.swift
- Kavoom/Window/LoadingGlow.swift
- Kavoom/Developer/FeatureFlags.swift
- Kavoom/Web/WebKitSetup.swift
- Kavoom/App/DebugBridge.swift
- Kavoom/App/PerfProbe.swift