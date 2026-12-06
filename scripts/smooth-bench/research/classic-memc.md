# Cutting ghosts and jerks in Kavoom's frame interpolator: what established interpolators do and what to change

**Snapshot.** `Kavoom/Resources/video-motion.js` is untracked and was edited while I worked. I read it at about 20:42 and again at about 20:55 (file mtime 20:52). Code is quoted by expression, not by line number.

Between the two reads these were added: `power: 0.75` ("like a TV's de-judder level"), `nearBias`, `baseWidth`, and the `flow0`/`flow1` path. That path draws one blended vector `vbar` wherever the 4 block vectors agree.

Tags: **[V]** means I read it in a primary source or the code. **[I]** means my inference.

---

## 1. Short answer

1. **[I] No cheaper technology among the in-page options I surveyed would be cleaner on an M1 Pro.**
   - RIFE-class networks don't fit the budget (§2.7).
   - NVIDIA's hardware-optical-flow interpolator still costs 4.4–12 ms per 1080p frame on RTX cards (§2.4).
   - mpv's temporal blending costs almost nothing and has no halos, but it adds no motion samples (§2.2).
   - The cheapest clean path is the classic TV/MVTools recipe, which Kavoom already half has: block vectors at reduced resolution, vector post-processing, one vector per pixel, the occlusion source chosen by cover/uncover, and a frame-level fallback.
   - Not evaluated: VideoToolbox low-latency interpolation, IFRNet, DIS on GPU (§6).
2. **[I, from the code] The faint ghosts at moving edges match three spots in the default `obmc` path.** All three are fixable at equal or lower GPU cost (§3, §4 R1–R4).
   - Occluded pixels take the *nearer* frame's end.
   - Different vectors' colours are blended at motion boundaries, judged by a 1/6-resolution luma.
   - Vector precision is coarse at 4K.
3. **[I] Jerks.** Two candidates were present before `power` existed:
   - the per-pair `strength`, computed from that pair's stats alone, with no temporal smoothing;
   - the per-pixel phase squeeze `squeezed(whole, 1 - distrust)` in low-trust areas such as water.

   The new `power: 0.75` does not explain the complaint, because it was added afterwards. It does add a built-in residual judder (see the table in §3).

---

## 2. What established interpolators do (verified)

### 2.1 SVP / SVPflow / MVTools

**SVPflow defaults** ([Manual:SVPflow](https://www.svp-team.com/wiki/Manual:SVPflow)) [V]:
- **Blocks:** `block.w` 16 by default ("Larger blocks are less noise-sensitive and faster but less accurate"). `block.overlap` 2 on a 0–3 scale, where 3 is half a block.
- **Precision:** `pel` 2 (half-pixel at full resolution). The super clip's upsampling uses a Wiener filter.
- **Penalties:** `penalty.lambda` 10 (coherence), `pzero` **100** (the zero vector), `pnbour` 50, `pglobal` 50 (a global-motion predictor).
- **Refinement:** `refine` splits blocks by 4 only where SAD > `thsad` (200).
- **Coarse levels:** use SATD, which helps with luma flicker and fades.

**SVPflow rendering modes (`algo`)** [V]:
- **13:** "dynamic median … minimum artifacts but noticeable halos".
- **21:** "11th plus additional cover/uncover masking to minimize halos and improve frame edges".
- **23:** 21 plus extra vectors from adjacent frames.

**Masks** [V]:
- `mask.cover` defaults to 100 (recommended 50–100).
- `mask.area` defaults to 0. It is recommended at 100 but "can dramatically reduce smoothness effect".
- The developer, on what masking does: "More masking => more parts of interpolated frame is blended/replaced with source => less smoothness" ([forum](https://svp-team.com/forum/viewtopic.php?pid=19652)).

**Partial interpolation by frame pattern** [V]:
- `scene.mode` values: 0 uniform, 1 "1m", 2 "2m", 3 adaptive (switches by vector-field quality). Scene changes repeat the last frame unless `scene.blend` is set.
- Developer-given patterns for 24→60: uniform `1mmmm`, 1m `1mm1m`, 2m `1m11m` ([forum](https://svp-team.com/forum/viewtopic.php?pid=20336)). Here 1 is an original frame and m an interpolated one.
- So SVP lowers artefacts by showing originals instead of the interpolated frames nearest to them.

**MVTools 2** ([docs](https://raw.githubusercontent.com/pinterf/mvtools/mvtools-pfmod/Documentation/mvtools2.html); source `MaskFun.hpp`/`MaskFun.cpp` in the same repo) [V]:
- **Per-pixel vectors:** MFlowFps upsamples block vectors to one vector per pixel and fetches **once per direction**.
- **Occlusion mask (kind 2):** "bad blocks due to rupture, tensile… normalized sum of positive blocks motion differences".
  - It is computed from vector-field divergence alone: where the right or bottom neighbour's component is smaller than the block's own, the difference is painted across the time-scaled span. There is no image access.
- **Masked zones:** fall back to the other frame's zero-vector pixel.
- **`mask=2`:** "extra vectors from adjacent frames for decreasing objects halo". In masked zones the output is `Median3(min(F,B), extraVectorFetch, max(F,B))`.
- The extra vectors come from **both** neighbouring pairs. Here the next pair would cost one more source frame of lag, so only the previous pair is free.

### 2.2 mpv

- `--interpolation` "Reduce[s] stuttering caused by mismatches in the video fps and display refresh rate… by convoluting the video along the temporal axis". It requires `--video-sync=display-*`. Default `tscale=oversample` (sharpest/least smooth); the others run linear → catmull_rom → … → bicubic (blurriest) ([options.rst](https://raw.githubusercontent.com/mpv-player/mpv/master/DOCS/man/options.rst)) [V].
- On 60 Hz it shows 24p as `A A A+B B B C C C+D …` and blends only the refresh that straddles a frame boundary. There is no motion estimation ([wiki](https://github.com/mpv-player/mpv/wiki/Interpolation)) [V].
- What this means:
  - [V] No halos, negligible cost.
  - [I] It fixes cadence only; 24p keeps its 24 Hz judder.
  - [I] On a 120 Hz display with 24p (exactly 5 refreshes per frame) oversample would blend nothing.
- Lesson for Kavoom [I]: as a fallback for a low-confidence pair at 60 Hz, blending only the boundary refresh is more even than nearest-frame (3:2).

### 2.3 TV MEMC (Philips/NXP lineage) and judder control

**3DRS** [V]:
- de Haan et al., IEEE TCSVT 3(5):368–379, 1993 ([dblp](https://dblp1.uni-trier.de/rec/journals/tcsv/HaanBHO93.html)): a few spatial, temporal and update candidates per block.
- Adding a candidate from a **parametric global-motion model** gives "a subpixel accurate, true-motion estimator … with a very low operations count" (de Haan & Biezen 1998, [TU/e](https://research.tue.nl/en/publications/an-efficient-true-motion-estimator-using-candidate-vectors-from-a/)).

**Block erosion** ([US5148269](https://patents.google.com/patent/US5148269)) [V]:
- Each block splits into 4 sub-blocks.
- Each sub-block vector is the per-component median of its own block's vector and its 2 neighbours on that quadrant's side, falling back to its own vector if the median matches none of the three.
- It is applied twice (8→4→2 px blocks).
- Result: a sharp per-pixel field from block vectors, with no image access and no colour blending.

**Robust median** ([US6385245](https://patents.google.com/patent/US6385245B1/en)) [V]:
- Output is `med(mcl, av, mcr)`: the motion-compensated previous-frame pixel, the non-compensated average, and the motion-compensated next-frame pixel.
- Or `med(l, mcav, r)`, which is more robust.
- The choice between them is switched by the expected vector quality.

**Occlusion at the intermediate moment** ([US7010039](https://patents.google.com/patent/US7010039)) [V]:
- In covering/uncovering, "Block matchers… will always find large match errors even for the correct vector", and minimisation "randomly selects a certain candidate", which produces halos.
- Fix:
  - detect covering vs uncovering from the sign of the velocity difference across a velocity edge;
  - take the background vector from the previous field (covering) or the next field (uncovering);
  - set α=1 for covering and α=0 for uncovering.
- [US9148622](https://patents.google.com/patent/US9148622): covered regions are built from the **prior** frame and uncovered regions from the **next** one [V].

**Judder control** ([Dolby US10368031](https://patents.google.com/patent/US10368031)) [V]:
- For 2x conversion: interpolation position 0 or 1 keeps the original judder, 0.5 removes it, and values in between control it.
- A per-pixel interpolation map is derived from motion speed and Gaussian-smoothed.
- The slope of the time mapping serves as a "Judder Control Rate".

Not sourced: how TV de-judder sliders map to interpolation, and TV cadence (film-mode) detection. Any mapping I imply is [I].

### 2.4 NVIDIA Optical Flow FRUC

[V] ([guide](https://docs.nvidia.com/video-technologies/optical-flow-sdk/nvfruc-programming-guide/index.html), [app note](https://docs.nvidia.com/video-technologies/optical-flow-sdk/nvofa-application-note)):
- **Pipeline:** forward and backward flow → forward-backward consistency check (failures rejected, leaving a sparse field) → infill to dense → interpolate → image-domain hole filling.
- **Fallback:** if the result fails "a certain quality bar" it returns the **previous frame** and sets `bHasFrameRepetitionOccurred`. This is frame-level.
- **Cost at 1080p**, with the optical-flow hardware: 4.41 ms (RTX 4090), 9.23 ms (3090 Ti), 12.01 ms (2080 Ti) per interpolated frame.

### 2.5 AMD FSR3 frame interpolation / FidelityFX Optical Flow / AFMF

**FidelityFX Optical Flow** ([doc](https://gpuopen.com/manuals/fidelityfx_sdk/techniques/optical-flow/)) [V]:
- 8×8 blocks, SAD on luma, exhaustive search over a 24×24 area.
- 7 iterations of search → **3×3 median filter** → 2x upscale, with 4-candidate selection.
- Scene change from histograms of 9 regions. Maximum motion 512 px.

**FSR3 frame interpolation** ([doc](https://gpuopen.com/manuals/fidelityfx_sdk/techniques/frame-interpolation/)) [V]:
- Vectors are **written into the interpolated frame's grid with atomics and a priority**: depth for game vectors; magnitude plus colour similarity for optical-flow vectors.
- Two disocclusion masks can **discard one reprojection direction**.
- Game-vector and optical-flow colours are blended by colour similarity.
- Holes are inpainted from a mip pyramid that ignores holes.

**AFMF (driver-level)** [V, partial]:
- The ADLX API exposes Search Mode (auto/standard/high), Performance Mode, Algorithm, and **Fast Motion Response: `AFMF_RESP_REPEAT_FRAMES` or `AFMF_RESP_BLENDED_FRAMES`** ([ADLX enums](https://gpuopen.com/manuals/adlx/adlx-sdk-references/adlx-types/enumerations/)). That is a frame-level fallback.
- The claim that frame generation turns off in fast motion comes only from a release-note search snippet that I did not read in full.

### 2.6 DIS optical flow

[V]:
- The abstract claims "300Hz up to 600Hz on a single CPU core" and gives no resolution ([arXiv 1603.03590](https://arxiv.org/abs/1603.03590)).
- OpenCV presets ULTRAFAST/FAST: finest scale 2 (1/4 resolution), patch 8, stride 4 ([dis_flow.cpp](https://raw.githubusercontent.com/opencv/opencv/4.x/modules/video/src/dis_flow.cpp)).
- Densification **averages vectors, not colours**, with per-patch weights `1/max(1,|I1(x+u)−I0(x)|)`.
- No GPU or Apple figure found.

### 2.7 Neural models and Apple's native interpolator

**RIFE** ([SVP wiki](https://www.svp-team.com/wiki/RIFE_AI_interpolation); "Estimated", ncnn/Vulkan) [V]:

| Real-time target | Minimum GPU listed |
|---|---|
| 720p @ 48 fps | RTX 2060, M1 Max, M4 |
| 1080p @ 48 fps | RTX 3070 |
| 4K @ 48 fps | RTX 4090 |

- The M1 Pro sits below the lowest Apple entry, and Apple M1 is noted as accepting only 1 GPU thread.
- IFRNet: not researched.

**Apple VideoToolbox** ([doc](https://developer.apple.com/documentation/videotoolbox/vtlowlatencyframeinterpolationconfiguration.md)) [V]:
- `VTLowLatencyFrameInterpolationConfiguration` is available on macOS 26.0+.
- It is ML-based, needs the previous and the source frame, and produces N uniformly spaced frames.
- Model loading "may take longer than a frame time".
- Cost, quality, and reachability from WKWebView pages are not evaluated here. It is native-only.

---

## 3. Diagnosis of the current engine (all [I], from reading the code)

**Analysis scale.** `scale = round(W/640)`, so one 8×8 block at the base level is:

| Source width | Block size in source px | Quarter-pel step in source px |
|---|---|---|
| 3840 | 48 | 1.5 |
| 2560 | 32 | 1.0 |
| 1920 | 24 | 0.75 |

SVP's default is 16 px blocks at full resolution, with 0.5 px precision. Lowering the internal resolution is therefore not a saving; the engine is already at the low end.

**G1 – wrong side in occlusions.**
- `predict()` picks `select(cb, ca, t < 0.5)`, the **nearer** frame's end, wherever the colours differ ("apart").
- The references choose by cover/uncover instead: covered from the previous frame, uncovered from the next.
- So nearer-frame is wrong in about half the occlusion cases: uncovered background at t<0.5 shows A's object edge, and covered background at t>0.5 shows B's. That puts a faint copy of the edge beside the moving object.
- In `obmc` the occlusion masks `occ` are used only as `min(h.x,h.y)` (hidden on both sides) and are sampled at `p`, not at the fetch positions.

**G2 – colour blending of different vectors at motion boundaries.**
- Where the 4 block vectors spread more than `flow1` (2 base px, which is 12 px at 4K), up to 4 predictions are colour-blended with weights `exp(-e/σ)` on base-level luma.
- In flat bokeh, both the snake's vector and the background's match well, so both contribute and the snake edge is dragged into the bokeh.
- Block erosion and MVTools instead pick **one** vector per pixel.

**G3 – per-pixel phase squeeze.**
- `t = squeezed(whole, 1 - distrust)` draws low-trust rims at a different moment from the object's interior.
- The interior then runs ahead of its rim by Δt·|v|. Example: 0.375 × 12 px/frame ≈ 4.5 px at 4K.
- Rule of thumb: keep |∇t|·|v| ≲ 0.25 per pixel. Otherwise the result reads as a lagging edge or ghost.
- Dolby's per-pixel map is speed-derived and Gaussian-smoothed, not error-driven at edges.

**G4 – vector precision.**
- At 4K the per-moment vectors are quantised to 1.5 source px.
- At t≈0.5 the A and B ends are mixed (`toB` is a smoothstep from 0.25 to 0.75), so any misalignment becomes a faint double edge.

**J1 – per-pair strength switching.**
- `strength()` uses only this pair's `stats` (cut, bad and lost fractions).
- In non-rigid scenes (waves) it can change from pair to pair, so the motion speed changes from interval to interval.

**J2 – local phase squeeze in low-trust regions.**
- Water or sand with `distrust`>0 moves with an uneven step pattern while the rest moves evenly.

**J3 – no global-motion candidate; zero vector not penalised.**
- The search candidates are zero (no penalty), neighbours, coarse-level vectors, the previous pass, and the previous pair.
- On a dolly over low-texture areas this can bias vectors toward zero or neighbours (under-estimating motion, then catching up at each original frame).
- SVP penalises zero (`pzero` 100 vs `pnbour` 50) and offers a global predictor.

**Cost of `power` (the new setting).** For 24p at 60 Hz the ideal phases are 0, .4, .8, 1.2, 1.6. With `squeezed(t,s)` the steps per refresh are:

| s | Steps per refresh (frame units) | Farthest moment from a source frame | Residual 24 Hz judder |
|---|---|---|---|
| 1 | .4 .4 .4 .4 .4 | 0.5 | 0 |
| 0.75 | .30 .55 .30 .55 .30 | 0.375 | 25% |
| 0.5 | .20 .70 .20 .70 .20 | 0.25 | 50% |
| 0 | 3:2-like repeat | 0 | full |

Artefact amplitude scales roughly with the farthest moment drawn. A dolly shot, with large uniform motion, shows the residual judder most.

---

## 4. Recommendations, ranked

**R1 (ghosts, cheapest): choose the occlusion side by cover/uncover, not by nearness.**
- In `predict()`, weight A's end by (1 − occ.x at pa = p − t·v) and B's end by (1 − occ.y at pb = p + (1−t)·v), then normalise. Use the nearer frame only where both are hidden.
- `warp` mode already does this.
- Cost: about +2 bilinear taps per pixel.
- Sources: US9148622, US7010039, MVTools FlowInter.

**R2 (ghosts): one vector per pixel at motion boundaries.**
- Replace the 4-way colour blend (the spread > `flow1` branch) with:
  - block erosion on the `mid` grid (3-vector component median per quadrant, two steps: 48→24→12 px at 4K);
  - then a per-pixel **argmin** between the eroded vector and its own block's vector, using a full-resolution 3×3 colour cost;
  - on near-ties, prefer the background/global vector.
- Then fetch A and B once each.
- Keep `vbar` blending where the vectors agree; that is DIS-like and fine.
- Cost: equal or lower. Boundary pixels go from up to 8 five-tap Catmull-Rom fetches to 2.
- Sources: US5148269, MVTools MFlow, DIS densification, FidelityFX median.

**R3 (halos): background vector in occlusion blocks.**
- Where cover/uncover is detected, stop trusting the bilateral SAD.
- Cheap detector: divergence of the vector field (as in MVTools `MakeVectorOcclusionMaskTime`) or the sign test from US7010039.
- Take the background vector from the **previous pair's** field, which is free because it is already bound as `temporal`. Do not use the next pair: it adds a frame of lag on top of the one-interval-plus-margin delay.
- Optionally, inside the mask, output `Median3(min(A,B), extra, max(A,B))` with `extra` fetched by that vector (MVTools `mask=2`/`algo 23`).

**R4 (precision, sources of 1440p and above): refine the per-moment vectors on a 2x finer luma.**
- Use about 1280 px wide for 4K, where quarter-pel is 0.75 px. Search ±1 px, then half- and quarter-pel.
- Do it only for high-SAD or boundary blocks, after SVP's `refine`/`thsad` idea.
- Alternative: one Lucas–Kanade step per block, as DIS does.
- Cost: one more luma level per source frame plus a small dispatch.

**R5 (jerks): frame-level fallback, smoothed over time.**
- Keep cut detection instant.
- Otherwise rate-limit the per-pair strength, e.g. a change of at most about 0.1 per source frame up or down (the value is mine [I]). NVIDIA FRUC and AFMF fall back per frame (repeat or blend) [V]; they don't document per-pixel phase squeezing.
- For the low-confidence picture at 60 Hz, consider mpv/AFMF-style blending of the boundary refresh instead of nearest-frame.
- If the per-pixel phase map stays, smooth it so that |∇t|·|v| ≲ 0.25, using a blur radius of about 2·Δt·|v| or more.

**R6 (jerks on pans): stabilise the search.**
- Add a parametric global candidate, computed once per pair as a median or affine least-squares fit over trusted blocks (de Haan & Biezen 1998; SVP `pglobal`).
- Add a small zero-vector penalty (SVP's ratio is `pzero` 100 to `pnbour` 50).
- Add a 3×3 vector median after each level (FidelityFX).
- Cost: negligible.

**R7 (setting): offer de-judder as an explicit user choice.**
- Show the cost table above alongside it.
- Aim for s=1 by default once R1–R4 bring the artefacts down; keep s<1 as a "cinema" option.
- SVP's 1m/2m are the discrete version of the same trade.

---

## 5. Cheap tests to confirm the diagnosis

1. **A/B `mode:'warp'` vs `'obmc'` on the snake clip.**
   - `Motion.create(device, W, H)` in `video-upscale.js` passes no options, so this needs a one-line change in `defaults` or in that call.
   - If ghosts drop under `warp`, G1/G2 are confirmed.
2. **Debug view (`ob.view`)** around the snake: red = SAD, green = fields disagree, blue = hidden on both sides. Add 60 fps frame captures at phases 0.4 and 0.6.
3. **Beach clip:** log the per-pair `strength` (from stats[0..5]) next to `window.__mnUpscaleTrace`, and compare `power` 1 vs 0.75. Variation from pair to pair would confirm J1.
4. **Vector bias:** per pair, compare the median block vector with a global pan estimate. Systematic under-estimation would confirm J3.

---

## 6. Gaps and what was not evaluated

- TV slider mapping and TV cadence/film-mode detection: not sourced.
- The AFMF fast-motion disable: snippet only.
- IFRNet: not researched.
- DIS GPU cost: unknown.
- VideoToolbox low-latency interpolation: cost, quality and WKWebView reachability unevaluated.
- RIFE figures: SVP's own estimates for ncnn/Vulkan only.
- NVIDIA timings: RTX only.
- All GPU cost deltas in §4 are estimates, not measurements.

I modified no repo files. The third-party sources I read (MVTools, mpv, OpenCV, SVP) are linked above and were not kept.