REPORT: Apple's native frame interpolation (VideoToolbox, MetalFX, Vision, AVFoundation, Core Image) for Kavoom on this Mac (M1 Pro, macOS 27.2, Xcode SDK 27.2)

## Bottom line
1. **No Apple API interpolates 2K/4K video in real time on this M1 Pro.**
   - VTLowLatencyFrameInterpolation (the real-time one) refuses anything above 1920x1080.
   - At 1080p it falls back to the CPU and takes about 91-103 ms per in-between frame. It only runs in real time at 720p or below.
   - VTFrameRateConversion (the high-quality one) took 56-90 ms per source pair at 1080p and 166-268 ms at 4K. It is an offline editing tool.
2. **The only Apple building block cheaper than our engine is VTMotionEstimationSession** (hardware block motion search). It takes about 5.7 ms per 4K pair with about 0.35 ms of CPU and gives vectors only.
3. **Everything here needs IOSurface-backed CVPixelBuffers in the app process.** It cannot be called from inside the page, where our engine runs. Whether WKWebView can hand decoded frames to the app is UNVERIFIED and is the gating dependency.
4. **No latency win.** Every Apple interpolator needs two decoded frames (previous+current, or current+next), so the picture still lags by one source interval plus processing time. This is inferred from the API shape.
5. **Nothing in AVFoundation, AVKit or Core Image smooths or interpolates motion.** "Match frame rate" (AVDisplayCriteria) is tvOS-only.

## How this was measured
- Small ObjC benchmark tools, built with clang outside the repo. The repo was not touched and Kavoom was not launched.
- **GPU contention caveat:** during all runs, IOAccelerator reported 84-99% "Device Utilization" from other apps (WindowServer, the TIDAL helper, WebKit GPU/WebContent, and a running Debug Kavoom).
  - The GPU-path numbers (FRC, VT optical flow, Vision) are therefore contended upper bounds.
  - The cpu/iter figures do not depend on GPU load.
  - The ANE-path numbers (LLFI) are much less affected.
- **720p vs 1080p:** FRC measured slower at 720p than at 1080p (70 vs 56 ms). Draw no scaling conclusions from that.
- **Content:** synthetic (a panned, textured, noisy scene plus a moving disc). That is enough for timing and API behaviour. Quality was NOT evaluated on real footage.
- **Where each one runs:** taken from `sample` stacks and loaded images, so this is inference.
  - LLFI runs on the ANE (Espresso ANERuntimeEngine).
  - At ≥ ~1.9 MP, LLFI spends its time in Espresso::resample_kernel_cpu.
  - FRC and optical flow run on the Metal GPU (AGX) plus the ANE.
  - VTMotionEstimationSession runs in AppleVideoEncoder (the media engine), with some MetalPerformanceShaders frames also present.

## Cost table (per source frame pair, p50)
Our current WebGPU engine: about 3-5 ms GPU per source frame plus 1-4 ms per drawn frame.

| Technology | 30→60 (1 phase) | 24→60 (2 phases/pair) | 24→120 (4 phases) | CPU/iter | Runs on |
|---|---|---|---|---|---|
| LLFI 1280x720 | 5.6 ms | 22.3 ms | 27.9 ms | 0.2-1.0 ms | ANE |
| LLFI 960x540 / 640x360 | 7.2 / 6.7 ms | – | – | 0.8 ms | ANE |
| LLFI 1920x1080 | 91-103 ms | 276 ms | – | 70-210 ms | ANE + CPU fallback |
| LLFI 1600x1200 | 87 ms | – | – | 64 ms | ANE + CPU fallback |
| LLFI > 2,073,600 px (1440p, 4K) | rejected | rejected | rejected | – | – |
| FRC 1080p, normal | 56 ms | 72 ms | 90 ms | 14-18 ms | GPU + ANE |
| FRC 1080p, quality | 82 ms | 90 ms | 118 ms | 19-27 ms | GPU + ANE |
| FRC 4K, normal | 166 ms | 205-224 ms | 268 ms | 35-48 ms | GPU + ANE |
| VTOpticalFlow 1080p / 4K | 27 / 70 ms | – | – | 7 / 13 ms | GPU + ANE |
| VTMotionEstimation 16x16, 1080p / 4K | 4.5 / 5.7 ms | – | – | 0.6 / 0.35 ms | media engine |
| VTMotionEstimation 4x4, 720p / 1080p / 4K | 9.7 / 25 ms / rejected (-12902) | – | – | 0.4-1.5 ms | media engine |
| Vision optical flow 1080p, rev1 (low→veryHigh) | 29-64 ms | – | – | – | not profiled |
| Vision optical flow 1080p, rev2 (low→veryHigh) | 35-85 ms | – | – | – | not profiled |

- The VTOpticalFlow and VTMotionEstimation rows are vectors or flow only, with no interpolated picture.
- Even FRC's CPU time alone at 4K (35-48 ms per pair) is about 10x our engine's whole GPU cost.

## Verdicts per technology

### 1. VTLowLatencyFrameInterpolationConfiguration
**Verdict:** NO for 2K/4K. Real-time only at ≤720p on M1 Pro, and 8-bit only.

**Availability**
- macOS 26.0+; the dimension queries are macOS 27.0+.
- Kavoom's deployment target is 15.4 (project.yml), so it needs an `@available` gate.

**Verified size limits**
- `maximumDimensionForSpatialScaleFactor:1` = 1920 and `maximumPixelCountForSpatialScaleFactor:1` = 2,073,600.
- For 2x mode (spatial 2x plus 1 in-between frame at 0.5): 640 and 230,400.
- 2560x1440 and 3840x2160 fail with -12910 "Input resolution … must not exceed 2073600". 4K is padded internally to 3840x2176.
- 1080p is accepted, but on M1 Pro it is not real time (91-103 ms, 70 ms CPU). This matches a forum report that "On my M1 Pro 16 GB, the maximum dimension is 720p".
- That the cause is an ANE limit, and that newer chips do better, is inference.

**Size whitelist (observed)**
- Work: 640x360, 960x540, 1024x576, 1280x720 (ANE, fast); 1600x1200 and 1920x1080 (CPU fallback).
- Fail with -12911 "Model initialization failed": 1920x1024, 1600x900, 1664x960, 1280x768, 1440x810, 1536x864, 1920x800, 1440x1080.
- Common letterboxed sizes such as 1920x800 therefore fail.
- The first start for an uncached size spends 1-2.6 s compiling. The header warns: "ML model loading may take longer than a frame time".

**API pitfalls (verified)**
- The configuration init returns non-nil for any size, including 8K.
- `startSession` returns YES but fills in the NSError, and `process` then fails with -19730. Check the error, not the BOOL.
- Buffers must come from pools built with the configuration's `sourcePixelBufferAttributes`/`destinationPixelBufferAttributes`. Plain CVPixelBuffers failed with -19740/-50 at 640x360, 960x540 and 1600x1200.

**Inputs**
- Only pixel format `'420v'` (8-bit 4:2:0 video range). No 10-bit or HDR.
- Needs the previous frame plus the source (current) frame.

**Phases (verified)**
- Output phases snap to a 1/8 grid: 0.2→0.25, 0.4→0.375, 0.6→0.625, 0.8→0.75. Outputs were byte-identical.
- Cost follows recursive bisection: 0.5 = 1 pass (5.6 ms), 0.25 = 2 passes (11.3 ms), 0.375 = 3 passes (16.9 ms).
- So 24→60 costs about 4 passes per source frame, and off-centre frames are interpolated from interpolated frames. A quality penalty for those is inference.
- Snapping introduces ±1-2 ms timing error at 24p.

**Positioning and background use**
- Apple: "upsamples the frame rate with real-time performance", aimed at video conferencing, with enhancement "performed on the receiving devices".
- A forum poster reports that LLFI keeps running while the app is in the background, but FRC does not (GPU).

### 2. VTFrameRateConversionConfiguration (FRC)
**Verdict:** NO for real time on M1 Pro at 1080p and above. It is a high-quality offline or editing tool.

- **Availability:** macOS 15.4+.
- **Size limit:** up to 8192x4320 on macOS (header).
- **Inputs:** only `'RGhA'` (64RGBAHalf). A 4K frame is 66 MB, and the conversion cost was not measured.
- **Frames needed:** source plus next.
- **Phases:** arbitrary float phases.
- **Options:** quality prioritization normal or quality; revision 1 only; submission modes sequential, random, and sequential-with-references-unchanged.
- **Metal integration:** `processWithCommandBuffer:`.
- **Positioning:** Apple: FRC, super resolution and motion blur "are designed for high quality video editing".
- **Background:** see the forum report under LLFI (it does not run in the background, because of the GPU).
- **Known bug:** 640x480 fails on iPhone 12 Pro, FB21243261 (forum).

### 3. VTOpticalFlowConfiguration
**Verdict:** NO. Not cheaper than our own motion search.

- macOS 15.4+, RGhA input.
- Output is half-float 2-channel flow at 1/8 resolution (240x135 for 1080p).
- Measured 27 ms at 1080p and 70 ms at 4K (contended GPU), against our 3-5 ms.
- It is meant for precomputing flow for FRC or MotionBlur, and Apple notes "Flow calculation can be expensive".

### 4. VTMotionBlurConfiguration
**Verdict:** not relevant and not measured.

- macOS 15.4+, same FRC-class GPU/ML pipeline.
- Needs previous and next frames.
- It synthesizes blur; it does not add frames.

### 5. VTMotionEstimationSession
**Verdict:** the only cheap Apple primitive, but it gives vectors only, needs native frames, and needs macOS 26.

**What the API offers (header)**
- C API, macOS 26.0+.
- Creation options: block size 4 or 16, `UseMultiPassSearch` ("true-motion … multiple passes"), and a hint that the current buffer will be the next reference.
- Accepts many formats, including 420v/420f, 10-bit x420/x422 and 4:4:4.
- Output is a 2C0h half-float vector field: 120x68 for 1080p at 16x16, 240x135 for 4K, 480x272 for 1080p at 4x4.

**Accuracy on the synthetic pan**
- 4x4 blocks matched the true 9 px (1080p) and 6 px (720p) motion.
- 16x16 vectors were quantized to multiples of 4 px, with outliers of ±100-180 px on the periodic texture.
- Real-footage accuracy and whether multipass changes the output are untested; multipass made no timing difference.
- It runs in AppleVideoEncoder, so it would compete with screen recording and other encodes. That it leaves GPU shader cores free is inference.

**Possible use**
- It could replace only our search stage, if frames ever lived natively. There is no WebCodecs or WebGPU route to it.

### 6. Vision VNGenerateOpticalFlowRequest
**Verdict:** NO.

- Revision 1 is macOS 11+; revision 2 is macOS 13+. Output is full-resolution 2-channel float flow.
- At 1080p: rev1 takes 29-64 ms and was accurate (-9.0 px for a 9 px pan); rev2 takes 35-85 ms.
- Rev2 returned about -2 px for the same pan. That is unresolved (units or scale), so treat it as unknown.
- Timings include per-request setup and contended GPU, so they are upper bounds.
- Too slow for 4K per-frame use.

### 7. MetalFX MTLFXFrameInterpolator
**Verdict:** NO for 24→60. At best a 2x doubler that needs our own vectors. It was NOT run; this verdict rests on the header and WWDC25 session 211.

**Verified**
- macOS 26.0+.
- `supportsDevice` and `supportsMetal4FX` both return YES on M1 Pro.
- Inputs: color, previous color, depth and motion textures, plus motion-vector scale, `deltaTime`, near/far planes, FOV and aspect ratio.
- macOS 27 adds optional view/projection matrices and `requiresPrevColorTexture`.
- There is no phase parameter: it generates "an additional frame in between your two rendered frames". Pacing is the app's job; Apple's sample presents at about 0.48 of the interval.
- Apple warns that occlusion areas get artifacts if depth or camera parameters are wrong, and recommends "at minimum 30 frames per second before interpolation".

**Inferred**
- Feeding it video would require estimated motion vectors (ours, or from VTMotionEstimationSession) and a fake flat depth. Its game-tuned occlusion logic would then lack real depth, so quality on video is unknown.
- It is native Metal only; WebGPU in the page cannot use it.

### 8. AVFoundation, AVPlayer, AVSampleBufferDisplayLayer, AVKit
**Verdict:** no interpolation and no programmatic "match frame rate" on macOS.

- A grep for "interpolat" across the AVFoundation, AVKit, CoreMedia and MediaToolbox headers (SDK 27.2) found only timebase, transform/opacity-ramp and magnification mentions.
- `AVDisplayCriteria`/`preferredDisplayCriteria` are tvOS-only (`API_UNAVAILABLE(macos)` in AVAsset.h and AVComposition.h).
- `AVPlayerItemTrack.currentVideoFrameRate` is read-only information.
- Apple's only macOS guidance is manual: set the display refresh rate so it "divides evenly into the frame rate of your content", for example 48 Hz for 24 fps (MacBook Pro, Studio Display XDR, Pro Display XDR).
- Whether native video layers present 24p with even cadence on the 120 Hz panels (5:5, unlike the 60 Hz canvas's 2.5 ratio) is an UNVERIFIED lead for whoever covers the WebKit/pacing angle.

### 9. Core Image
**Verdict:** none. CIFilterBuiltins has no flow or frame-interpolation filter; it only has CIMotionBlur and dissolve/blend.

### 10. Related VT processors (checked by probe)
- **Low-latency super resolution:** max input 1280x1280; scale factors 1.5/2/4 overall, with 1.5 at 720p and none at 1080p and above.
- **Super resolution:** video input max 1920x1080; models are downloaded on demand.
- **Temporal noise filter:** `isSupported` = NO on this M1 Pro.

## Implication for the user's question (inference)
- On this Mac, Apple's native stack offers no less resource-hungry way to make 2K/4K video smoother. Its ML interpolators are either capped at 720p for real time (LLFI) or about 10-50x more expensive than our engine (FRC).
- Both also add the same one-interval delay, need native CVPixelBuffers that WKWebView does not hand out (unverified), and need macOS 26 for the real-time path.
- The ghosting and jerks need fixing inside our pipeline: pacing, render cadence, and occlusion handling. Apple's black box would not fix them.
- Newer chips (M3/M4) may lift LLFI limits; Apple added the per-device dimension queries in OS 27 because limits vary. That is unverified here.

## Harness (outside the repo, reusable)
Directory: <job temp>
- Sources: src/probe.m, src/bench.m, src/vnflow.m, src/mfx.m. Binaries are in bin/.
- Build: `clang -fobjc-arc -O2 -mmacosx-version-min=27.0 src/bench.m -o bin/bench -framework Foundation -framework VideoToolbox -framework CoreVideo -framework CoreMedia`
- Commands:
  - `bin/probe` – support flags, limits and formats
  - `POOL=1 bin/bench llfi W H n` – always use POOL=1
  - `bin/bench llfi-custom W H n <phases…>`
  - `bin/bench llfi-phase W H n` – phase snapping check
  - `bin/bench frc W H q` – q is 1 or 2
  - `bin/bench of W H q`
  - `bin/bench me W H 16|4 0|1` – block size, multipass
  - `bin/vnflow W H`
  - `bin/mfx`
- I ran them outside the sandbox (LLFI also worked inside it).
- Rerun the GPU-path numbers when the GPU is idle. Check it with `ioreg -r -d 1 -c IOAccelerator | grep "Device Utilization"`.
- Sample dumps were deleted; no media was created.

## Sources
- WWDC25 session 300, "Enhance your app with machine-learning-based video effects": https://developer.apple.com/videos/play/wwdc2025/300/
- Frame processing (VideoToolbox): https://developer.apple.com/documentation/videotoolbox/frame-processing
- Sample code (page metadata says macOS 27 / Xcode 27): https://developer.apple.com/documentation/videotoolbox/enhancing-your-app-with-machine-learning-based-video-effects
- VTLowLatencyFrameInterpolationConfiguration: https://developer.apple.com/documentation/videotoolbox/vtlowlatencyframeinterpolationconfiguration
- maximumDimension(forSpatialScaleFactor:): https://developer.apple.com/documentation/videotoolbox/vtlowlatencyframeinterpolationconfiguration/maximumdimension(forspatialscalefactor:)
- VTFrameRateConversionConfiguration: https://developer.apple.com/documentation/videotoolbox/vtframerateconversionconfiguration
- Forum 805338 (LLFI dimensions; M1 Pro "maximum dimension is 720p"; LLFI runs in background, FRC doesn't; Apple reply about the OS 27 query APIs): https://developer.apple.com/forums/thread/805338
- Forum 808646 (FRC 640x480 failure on iPhone 12 Pro, FB21243261): https://developer.apple.com/forums/thread/808646
- WWDC25 session 211, "Go further with Metal 4 games" (MetalFX frame interpolation inputs, pacing, 30 fps minimum): https://developer.apple.com/videos/play/wwdc2025/211/
- MTLFXFrameInterpolator: https://developer.apple.com/documentation/metalfx/mtlfxframeinterpolator
- VNGenerateOpticalFlowRequest: https://developer.apple.com/documentation/vision/vngenerateopticalflowrequest
- Apple Support, refresh rate (align to content, 24 fps → 48 Hz): https://support.apple.com/en-us/102297
- SDK headers (primary source for availability, limits and formats), under /Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk/System/Library/Frameworks/:
  - VideoToolbox.framework/Headers/VTFrameProcessor*.h and VTMotionEstimationSession*.h
  - MetalFX.framework/Headers/MTLFXFrameInterpolator.h
  - AVFoundation.framework/Headers/AVAsset.h and AVComposition.h (AVDisplayCriteria is tvOS-only)
  - CoreImage.framework/Headers/CIFilterBuiltins.h