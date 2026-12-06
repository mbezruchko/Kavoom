WebKit presentation and timing for in-page video smoothing (WKWebView, macOS 27). Report from the WebKit presentation/timing angle.

How this was checked: the installed system WebKit is 22625.2.8.11.9, which matches the tag WebKit-7625.2.8.11.9. I read the source at that tag. Every link below is B + path, where B = https://github.com/WebKit/WebKit/blob/WebKit-7625.2.8.11.9/
Nothing was executed. Claims marked VERIFIED are from reading the source, not from a run. INFERENCE marks my reasoning. Each item ends with a one-line runtime test that would settle it. No repo files were modified. The temporary source downloads I made under the job tmp dir have been deleted.

== Short answers ==
1. A worker with OffscreenCanvas and WebGPU: the engine supports it, and on macOS a worker's frames reach the screen without the page's main thread. It is not shown usable on YouTube, because Trusted Types is still enforced from Kavoom's isolated world. It is also not cheaper: each presented frame costs about 3 sync IPCs and about 3 full-frame copies, versus zero copies for today's main-thread WebGPU canvas.
2. PreferPageRenderingUpdatesNear60FPSEnabled is per web view, but flipping it at runtime does nothing until WebKit recomputes the rate. A per-page alternative that turns on and off from script: the flag WebAnimationsCustomFrameRateEnabled plus an animation with `frameRate = "highest"`. By source reading this raises rendering updates, rAF and rVFC servicing to the display rate while the animation runs.
3. rVFC: on MSE (YouTube) `presentationTime`/`expectedDisplayTime` are wrong because of a unit mismatch. Callbacks only fire at rendering updates and keep only the latest frame (coalesced). No API gives a frame before its display time.
4. WebKit does no frame-rate conversion and no display refresh matching for video.
5. WebKit has no "smooth motion" or interpolation feature.

== (1) Worker + OffscreenCanvas + WebGPU ==
VERIFIED, availability:
- `GPU` is `Exposed=(Window,Worker)`: Source/WebCore/Modules/WebGPU/GPU.idl
- `WorkerNavigator includes NavigatorGPU`: Source/WebCore/page/WorkerNavigator.idl
- OffscreenCanvas accepts the `"webgpu"` context type: Source/WebCore/html/OffscreenCanvas.idl
- Defaults: OffscreenCanvasInWorkersEnabled is stable and on (Source/WTF/Scripts/Preferences/UnifiedWebPreferences.yaml#L6078). WebGPU is on by default on macOS 26+ (Source/WTF/wtf/PlatformEnable.h#L646-L648).
- Worker rAF exists: DedicatedWorkerGlobalScope.idl includes AnimationFrameProvider.
- VideoFrame is `Exposed=(Window,DedicatedWorker)` (Source/WebCore/Modules/webcodecs/WebCodecsVideoFrame.idl). It can be transferred (Source/WebCore/bindings/js/SerializedScriptValue.cpp#L5201). It is accepted as an external-texture source (Source/WebCore/Modules/WebGPU/GPUExternalTextureDescriptor.idl). The external texture is IOSurface-backed, so zero-copy (Source/WebGPU/WebGPU/ExternalTexture.mm#L108).

VERIFIED, presentation without the WebContent main thread:
- macOS WKWebView uses the RemoteLayerTree drawing area when the Mac has at least 4 physical cores: Source/WebKit/UIProcess/mac/WebViewImpl.mm#L1394-L1410 and Source/WTF/wtf/PlatformEnableCocoa.h#L813-L815.
- The chain on the worker thread: `getCurrentTexture` calls markCanvasChanged, which calls `didDraw`, which posts a commit task (Source/WebCore/html/canvas/GPUBasedCanvasRenderingContext.cpp#L47-L51 and Source/WebCore/html/OffscreenCanvas.cpp#L398-L422). That calls `PlaceholderRenderingContextSource::setPlaceholderBuffer` (Source/WebCore/html/canvas/PlaceholderRenderingContext.cpp), which calls `tryCopyToLayer`.
- On RemoteLayerTree, `tryCopyToLayer` sends `AsyncSetLayerContents` straight from the worker thread to the UI process (Source/WebKit/WebProcess/WebPage/RemoteLayerTree/GraphicsLayerCARemote.mm#L141-L174 and #L212-L228). The UI process applies it immediately on its main thread (Source/WebKit/UIProcess/RemoteLayerTree/RemoteLayerTreeHost.mm#L260-L267).
- So YouTube's main-thread stalls would not freeze already-captured frames. Kavoom's own UI main thread is still in the path.

VERIFIED, costs and limits:
- Per commit: `prepareForDisplay` is a sync IPC, then `surfaceBufferToImageBuffer` does another prepareForDisplay sync IPC plus a `PaintCompositedResultsToCanvas` sync IPC. That function also creates a new Accelerated BGRA8 sRGB ImageBuffer each commit, because prepareForDisplay nulls it. See Source/WebCore/html/canvas/GPUCanvasContextCocoa.mm#L353-L389 and #L615-L633, and Source/WebKit/WebProcess/GPU/graphics/WebGPU/RemoteCompositorIntegrationProxy.cpp#L69-L83.
- On top of that, `setPlaceholderBuffer` clones the buffer twice (once for the layer, once for the main-thread placeholder).
- By contrast, the main-thread canvas hands the IOSurface render buffer to the layer with `setDisplayBuffer`, with no copy (GPUCanvasContextCocoa.mm#L615-L633).
- INFERENCE: at a 4K backing (33 MB per frame) that is about 100 MB of copies per presented frame. At a 5K-window backing (5120x2880, 59 MB) it is worse.
- I could not rule out from reading that the second prepare/paint uses an already-advanced frame index and shows a stale buffer. Test it. Bug 269704 is an open "OffscreenCanvas flickers" report; I know it from a search result title only.
- Worker rAF is a plain one-shot 15 ms timer (about 66.7 Hz), not tied to the display: Source/WebCore/workers/WorkerAnimationController.cpp#L113-L122 and Source/WebCore/dom/RequestAnimationFrameCallback.h#L58. A worker presenter would need its own vsync-phase estimate.
- Capturing frames (rVFC plus `new VideoFrame(video)`) stays on the page's main thread. So riding through a stall only covers frames already handed to the worker.

VERIFIED, the YouTube blocker:
- worker-src CSP IS bypassed for isolated worlds. `Worker::create` uses `DoNotEnforce` when `Document::shouldBypassMainWorldContentSecurityPolicy()` is true, which it is for any non-normal world (Source/WebCore/workers/Worker.cpp#L103-L136 and Source/WebCore/dom/Document.cpp#L3806-L3812). Kavoom injects into `WKContentWorld "mn-upscale"` (Kavoom/Web/VideoUpscale.swift).
- Trusted Types is NOT bypassed. `trustedTypeCompliantString` checks `document->requiresTrustedTypes()` regardless of world (Source/WebCore/dom/TrustedType.cpp#L157-L195). Policy names are checked against the page CSP (Source/WebCore/dom/TrustedTypePolicyFactory.cpp#L63).
- Ways out:
  - Find a policy name YouTube's `trusted-types` directive allows (read its header at runtime).
  - Turn off TrustedTypesEnabled for that web view (Source/WTF/Scripts/Preferences/UnifiedWebPreferences.yaml#L8668). It is a stable feature settable with `_setEnabled:forFeature:`, but it removes YouTube's XSS defense-in-depth.
  - Content rule lists cannot strip CSP: WebKit parses `modify-headers` response-headers but only applies request headers (Source/WebCore/contentextensions/ContentExtensionActions.cpp#L163).

Tests:
- In the mn-upscale world on YouTube, `new Worker(URL.createObjectURL(new Blob([''])))` should throw a TypeError.
- On a test page: keep the main thread busy for 100 ms while the worker draws a moving bar, and frame-capture the screen. Check that the bar keeps moving and that no frames are stale or flicker.

== (2) Page rendering rate ==
VERIFIED:
- The preference is stable and on by default except on visionOS. It has no change hook: Source/WTF/Scripts/Preferences/UnifiedWebPreferences.yaml#L6521-L6535. `Page::settingsDidChange` only touches WebRTC: Source/WebCore/page/Page.cpp#L811-L819.
- The value is read live in `preferredRenderingUpdateFramesPerSecond`/`Interval` (Page.cpp#L2758-L2794, using AnimationFrameRate.cpp `framesPerSecondNearestFullSpeed`: 120 Hz becomes 60).
- The rate is only pushed to the scheduler and the UI-side DisplayLink when something recomputes it. My grep over WebCore and WebKit found only these triggers: screen change (Page.cpp#L1809-L1837), a change in the page's maximum animation frame rate (#L2750-L2756), visually-idle, low-power and thermal changes (#L2797-L2838), and scheduler construction (RenderingUpdateScheduler.cpp#L59).
- Path to the display link: RemoteLayerTreeDrawingArea.mm#L587-L597, then RemoteLayerTreeDrawingAreaProxyMac.mm#L545-L560.
- So flipping the flag on a live WKWebView should only take effect at the next trigger (for example moving the window to another screen) or in a new web view. Kavoom gives each web view its own WKPreferences (FeatureFlags.swift `applyToOpenPages`), so per-view control is possible.

VERIFIED, the per-page script switch:
- `Animation.frameRate` is gated by WebAnimationsCustomFrameRateEnabled (testable, off by default): WebAnimation.idl#L60 and UnifiedWebPreferences.yaml#L9418.
- `"highest"` maps to the display's nominal rate: WebAnimation.cpp#L745-L767 and DocumentTimeline.cpp#L524-L529.
- That rate raises the page rendering rate through AnimationTimelinesController.cpp#L104-L206 and FrameRateAligner.cpp#L137-L145. The default options of `preferredRenderingUpdateFramesPerSecond` include the animation frame rate (Page.h).
- rAF's own throttle compares two intervals that both leave out animation rates, so it does not throttle, and rAF follows the rendering updates (ScriptedAnimationController.cpp#L80-L110). rVFC is serviced every rendering update (Document.cpp#L8876-L8897).
- INFERENCE: this gives 120 Hz rAF and rVFC on this page only while the animation runs. Other default-rate CSS animations stay aligned to 60.
- WebKit's own explainer proposes frameRate on the timeline instead (https://github.com/WebKit/explainers/tree/main/animation-frame-rate). This tag implements it on Animation.
- Test: with the flag on, run `const a=el.animate({marginLeft:['0px','0px']},{duration:1e9}); a.frameRate='highest'` and log rAF deltas. Expect about 8.3 ms on the 120 Hz screen, and back to 16.7 ms after `a.cancel()`.

Cost (INFERENCE plus sources):
- All of YouTube's rAF and paint work runs at 120 Hz, and the per-drawn-frame GPU cost doubles.
- Apple's stated reasons for the 60 Hz cap are power use and pages that break: https://bugs.webkit.org/show_bug.cgi?id=173434
- A comment on https://bugs.webkit.org/show_bug.cgi?id=294338 (comment 17, 2026-07-21) reports WKWebView reaching 120 fps with the preference off.
- Benefit: rVFC delay rounding drops from about 16.7 ms to 8.3 ms. That would shrink the lag margin by roughly 8 ms; the one-frame interpolation delay is unchanged.

== (3) requestVideoFrameCallback timing ==
VERIFIED, MSE path (YouTube):
- Requesting rVFC makes the renderer prefer WebKit's own VTDecompressionSession (AudioVideoRendererAVFObjC.mm#L1503-L1540). On arm64 that is already the default (Source/WebKit/Shared/WebPreferencesDefaultValues.cpp#L161-L168). The fallback, without it, is a 1/60 s periodic observer.
- The notification fires only when the timebase reaches the frame's PTS. `maybeQueueFrameForDisplay` returns TooEarly before that (VideoMediaSampleRenderer.mm#L734-L768), and `copyDisplayedPixelBuffer` refuses future frames (#L1069-L1110). Decoded future frames exist inside the renderer but no API exposes them.
- Delivery: GPU-process main thread (MediaPlayerPrivateMediaSourceAVFObjC.mm#L1401-L1445), then IPC with an IOSurface frame (RemoteMediaPlayerProxyCocoa.mm#L93-L97). WebContent overwrites the stored metadata and frame on each push (MediaPlayerPrivateRemoteCocoa.mm#L52-L59), so frames are coalesced. Callbacks fire only in the next rendering update (Document.cpp#L8876-L8897 and HTMLVideoElement.cpp#L816-L866).
- So latency = hops + main-thread availability + up to one rendering interval. That is consistent with the measured p95 of about 19 ms (INFERENCE). Frames shown between two updates, or during stalls, are never delivered; detect them by gaps in `presentedFrames`.
- Why the timestamps are wrong: `presentationTime = expectedDisplayTime = displayTime`, where displayTime is `(MonotonicTime::now() - m_startupTime).seconds()`, i.e. seconds since the renderer was created (VideoMediaSampleRenderer.mm#L765; AudioVideoRendererAVFObjC.mm#L117). HTMLVideoElement then treats that value as an absolute monotonic time and subtracts timeOrigin (HTMLVideoElement.cpp#L806-L814). Predicted result: a large negative number, roughly minus the uptime at navigation, in ms.
  Test: `v.requestVideoFrameCallback((n,m)=>console.log(n,m.presentationTime,m.expectedDisplayTime,m.mediaTime))`

VERIFIED, AVPlayer path (progressive MP4, HLS):
- QueuedVideoOutput drains AVPlayerItemVideoOutput on a 1/60 s periodic observer. A boundary observer at the next PTS triggers the callback (QueuedVideoOutput.mm#L65-L90, #L186-L196, #L290-L312).
- `presentationTime = now - (currentTime - framePTS)` and `expectedDisplayTime = presentationTime` (MediaPlayerPrivateAVFoundationObjC.mm#L2766-L2797). That is a plausible past time, never a future vsync.
- INFERENCE: the 1/60 polling plus hops plausibly explains the local 4K delay of up to 43 ms.

VERIFIED, other details:
- With rVFC active, `new VideoFrame(video)` returns the frame pushed with the metadata, with no sync IPC (WebCodecsVideoFrame.cpp#L208).
- Without rVFC it does a sync IPC that returns the frame current at call time (MediaPlayerPrivateRemote.cpp#L1178-L1200; MediaPlayerPrivateMediaSourceAVFObjC.mm#L934). Polling that in rAF is an untested way to skip one hop. Expected gain is a few ms; cost is one sync IPC per update.
- rVFC's `now` is the rendering update's frozen timestamp, not a vsync time. The engine's grid-snapping is the right approach.
- Both rVFC timing bugs I opened are NEW with no engineer comments: https://bugs.webkit.org/show_bug.cgi?id=283448 and https://bugs.webkit.org/show_bug.cgi?id=284039
- Compensating A/V lag by delaying audio in Web Audio is not available for MSE: MediaPlayerPrivateMediaSourceAVFObjC has no audioSourceProvider (the base class returns 0; RemoteMediaPlayerProxy.cpp#L1228-L1251).

== (4) and (5) Frame-rate conversion and smooth motion ==
VERIFIED:
- Native inline video is a GPU-process CAContext (Source/WebKit/Platform/cocoa/LayerHostingContextManager.mm#L77). The render server times its frames, independent of the WebContent and UI main threads.
- No display-criteria or refresh-rate matching for video. `preferredFrameRateRange` appears only in the iOS display link, iOS keyboard scrolling, and CA animations (80-120 Hz: Source/WebKit/WebProcess/WebPage/RemoteLayerTree/PlatformCAAnimationRemote.mm#L609-L613).
- No VTFrameProcessor, FrameRateConversion, MetalFX, super-resolution or motion-blur usage anywhere in a grep over WebCore (including PAL, platform, Modules, page, dom, animation, rendering, workers, html, loader, bindings/js), WebKit (UIProcess, WebProcess, GPUProcess, Platform, Shared) and WebGPU.
- No "smooth/interpolation" preference exists.

INFERENCE: on a fixed 120 Hz panel, native 24p and 30p already have even cadence (5:5 and 4:4). 25p shows a 5-5-5-5-4 pattern. The remaining choppiness is the low frame rate itself.

== What this means for the reported jerks (INFERENCE, ranked) ==
1. Missed page rendering updates repeat a canvas frame. Causes: YouTube main-thread stalls, Kavoom's own UI main thread (every page frame passes through it: DisplayLink, then `RunLoop::main` dispatch, then DisplayDidRefresh — RemoteLayerTreeDrawingAreaProxyMac.mm#L92-L120), commit backpressure (RemoteLayerTreeDrawingAreaProxy.mm#L799-L834), and GPU-process backpressure (WebPage.cpp#L5450-L5463). The per-frame sync prepareForDisplay also blocks the main thread until queued WebGPU work is scheduled.
2. Source frames lost to rVFC coalescing during stalls.
3. 60 Hz commits landing on a 120 Hz display at a varying vsync. Native video is immune to this.

A cheap mitigation to test: restart a compositor-run opacity animation each update so the canvas fades to the native video if updates stop. Caveat: the canvas lags native, so the handover jumps in time.

Settle which of these it is with Kavoom's Animation Hitches + PerfProbe frame measurement before changing the engine. Keep the canvas backing at or below the video's native resolution.