# Smooth video: bench and research (experimental, parked)

Smooth video makes frames between a page's own video frames (motion-compensated interpolation in WebGPU), drawn on the
Upscale videos canvas over the `<video>`. Code: `Kavoom/Resources/video-motion.js` (the engine) and
`Kavoom/Resources/video-upscale.js` (the presenter: capture, playback clock, pacing, drawing), setting `SmoothsVideos`
in `Kavoom/Web/VideoUpscale.swift`, Settings › AI Features › Smooth video. Parked on this branch on 2026-12-06: it
works, but in-page drawing has limits that only a native player would lift (see `research/synthesis.md`).

## State when parked

- 24/25/30 fps video plays at the page's 60 fps (WebKit keeps pages near 60 Hz). On the 4K 24p test clip the moment
  advances exactly 0.4 frame per refresh; 299 of 300 refreshes land on time.
- Quality on 60 fps clips with every other frame dropped (PSNR of made frames against the real ones):
  - rise 58.4 dB
  - big 34.9 dB
  - frog 34.9 dB
  - beach 41.2 dB
  - Sintel sword fight 25.9 dB
  Plain blending scores 2–10 dB lower.
- Known limits:
  - The picture runs about one frame interval plus 8–50 ms behind the sound.
  - The page's own main-thread stalls (YouTube: 33–66 ms) freeze the canvas.
  - Output stops at 60 fps.
  - A fast blurred limb (about 150 px per frame at 4K) still tears a little.
  - At 4K, drawing costs about 8–13 ms of GPU per refresh on a busy GPU, so bicubic resampling is used only up to 2560 px.
- Apple's own interpolators can't stand in, measured on an M1 Pro:
  - VTLowLatencyFrameInterpolation runs in real time only up to 720p.
  - VTFrameRateConversion takes 54–270 ms per pair.
  - Both need native frames, which WKWebView doesn't give.

## Running the bench

1. Build Debug: `xcodebuild build -project Kavoom.xcodeproj -scheme Kavoom -configuration Debug -derivedDataPath build.noindex`.
2. `swiftc -O post.swift -o post`.
3. Start the server and the bench copy:
   - `python3 -I server.py 8765 &`
   - `./launch.sh`
   - `./post app.mn.debug.bench open http://127.0.0.1:8765/harness.html`

   Debug commands go through distributed notifications, which the Bash sandbox drops: run them outside it.
4. `./run.sh <name> "<expression>"`, for example:
   - `./run.sh q "runTest({segs: ['rise', 'big'], step: 2})"`: made frames against the real dropped ones. Reports PSNR and the worst 1% of 16×16 tiles, next to plain blending and the nearer frame.
   - `./run.sh m "runMid({seg: 'b4kall', saveAt: [2], ts: [0.4, 0.6]})"`: in-betweens of 24p frames, saved to `out/` with a debug view. The view shows red where blocks match badly, green where the fields disagree, and blue where only one frame shows something.
   - `./run.sh t "throughput({seg: 'beach1080'})"`: sustained cost per searched pair and per drawn frame, with GPU timestamps per search pass.
   - `sharpSeq`: sharpness of each moment against the frames' own, which shows the picture "breathing".
   - `renderSeq` and `motionSeq`: the pictures shown refresh by refresh, and the patch motion between them.

   Engine options can be passed as `options: {...}` (see `defaults` in `video-motion.js`), for example `{power: 0.75}`
   (TV-like de-judder), `{mode: 'warp'}` (the first, per-pixel engine) or `{baseWidth: 960}`.
5. Live pacing in a copy that plays video (Dev, or a copy on its own channel):
   - `upscale smooth on`, then `upscale stats`;
   - `upscale js "return window.__mnUpscale.trace(600)"` records the next refreshes' moment and t;
   - read it back with `upscale js "return JSON.stringify(window.__mnUpscaleTrace)"`.

## Clips (not committed; regenerate)

Frames are PNG sequences in `frames/<name>/001.png…`. The 60 fps sources came from YouTube with yt-dlp (short
sections), and the 24p ones from Blender's open movies:

```sh
mkdir -p media frames
yt-dlp -f "bv*[height<=1080][fps>50]" --download-sections "*60-72" -o "media/bbb60.%(ext)s" https://www.youtube.com/watch?v=aqz-KE-bpKQ
yt-dlp -f "bv*[height<=1080][fps>50][dynamic_range=SDR]" --download-sections "*40-52" -o "media/costa60.%(ext)s" https://www.youtube.com/watch?v=LXb3EKWsInQ
yt-dlp -f "bv*[height<=1080]" --download-sections "*30-75" -o "media/sintel.%(ext)s" https://www.youtube.com/watch?v=eRsGyueVLvQ
yt-dlp -f "bv*[height=2160][dynamic_range=SDR]" --download-sections "*40-52" -o "media/costa4k.%(ext)s" https://www.youtube.com/watch?v=LXb3EKWsInQ
seg() { mkdir -p frames/$1; ffmpeg -y -ss $3 -i media/$2 -frames:v 25 -vf scale=1280:720 frames/$1/%03d.png; }
seg rise bbb60.mp4 1.0; seg flowers bbb60.mp4 8.5; seg big bbb60.mp4 10.6; seg cutb bbb60.mp4 4.75
seg frog costa60.mp4 0.3; seg beach costa60.mp4 7.5
mkdir -p frames/beach1080 && ffmpeg -y -ss 7.5 -i media/costa60.mp4 -frames:v 25 frames/beach1080/%03d.png
for s in s_jump:11.9 s_close:13.0 s_dark:15.0 s_sword:19.5 s_fall:24.0; do mkdir -p frames/${s%%:*}; ffmpeg -y -ss ${s##*:} -i media/sintel.mp4 -frames:v 25 frames/${s%%:*}/%03d.png; done
ffmpeg -y -i media/costa4k.* -vf "fps=24,format=yuv420p" -c:v libx264 -crf 18 -movflags +faststart -an media/beach4k24.mp4
```

`frames/b4kall` holds 12 pairs of consecutive 4K 24p frames from `beach4k24.mp4` at frames 6, 30, 54, … 270 (frog,
snake, beach).

## Research

- `research/synthesis.md`: options ranked, with the recommendation.
- `research/apple-native.md`: VideoToolbox, MetalFX, Vision, AVFoundation, with measurements.
- `research/native-frames.md`: getting frames natively; a native player through yt-dlp/AVPlayer.
- `research/classic-memc.md`: SVP, MVTools, TV patents, NVIDIA and AMD frame generation; what to change in the engine.
- `research/webkit-presentation.md`: off-main-thread canvas, 120 Hz pages, rVFC timing.
- `research/kavoom-codebase.md`: reusable pieces, and the presenter's suspects for ghosts and jerks.
- `research/native-bench/*.m`: the probes behind these reports (VideoToolbox, codecs, AVPlayer on YouTube HLS).
- `vtprobe.m` is the first VideoToolbox probe: `clang -fobjc-arc vtprobe.m -framework Foundation -framework VideoToolbox -framework CoreVideo -framework CoreMedia -o vtprobe`.
