/* mn video upscale */
// Sharper video: a page's <video>, shown larger than it was encoded, is drawn again over itself through AMD FidelityFX
// Super Resolution 1 (EASU to scale, RCAS to sharpen) in WebGPU, on a canvas laid exactly over the picture. The frame
// is read where WebKit decoded it (an external texture, no copy through the page), and the video stays underneath, so
// taking the canvas away is always the fallback. Pictures the page can't read (DRM, another site's video without
// CORS), HDR and videos with the browser's own controls are left alone.
//
// FSR 1 shaders adapted from ffx_fsr1.h, FidelityFX Super Resolution 1.0:
// Copyright (c) 2021 Advanced Micro Devices, Inc. All rights reserved.
// Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated
// documentation files (the "Software"), to deal in the Software without restriction, including without limitation the
// rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to
// permit persons to whom the Software is furnished to do so, subject to the following conditions: The above copyright
// notice and this permission notice shall be included in all copies or substantial portions of the Software.
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE
// WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR
// COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR
// OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
(() => {
  if (window.__mnUpscale || !navigator.gpu || typeof VideoFrame !== 'function') return;
  const config = window.__mnUpscaleConfig || {on: true};
  let on = !!config.on;

  // Below this much larger than the source, scaling adds little the compositor doesn't.
  const minGain = 1.15;
  const sharpness = 0.2;
  // Past about 4K the GPU's cost grows faster than what shows: the compositor takes the last step.
  const maxPixels = 3840 * 2160;
  // How often the canvas's place is looked at again when nothing said it moved, in milliseconds.
  const recheck = 500;
  // More frames missed than this within `missWindow` milliseconds while drawing frame after frame, and the video is left
  // to itself. A page that's busy every frame (YouTube) misses some whatever is done in them: a picture drawn over the
  // video from the page stutters there, where the video's own, which the page doesn't draw, plays smoothly.
  const maxMisses = 3;
  const missWindow = 2000;
  // Callbacks further apart than this aren't frame after frame (the tab out of sight, the video paused): a gap
  // across them isn't a miss.
  const steady = 100;
  // A video just starting (its first frames, still settling) isn't judged for this long.
  const settle = 1000;

  const shaders = `
// origin and span: the part of the frame shown, in its pixels (all of it, but for object-fit: cover).
struct Params { srcSize: vec2f, outSize: vec2f, origin: vec2f, span: vec2f, sharp: f32, videoGamma: f32 };
@group(0) @binding(0) var<uniform> params: Params;
@group(0) @binding(1) var frame: texture_external;
@group(0) @binding(2) var src: texture_2d<f32>;
@group(0) @binding(3) var mid: texture_2d<f32>;

@vertex fn full(@builtin(vertex_index) i: u32) -> @builtin(position) vec4f {
  let p = vec2f(f32((i << 1u) & 2u), f32(i & 2u));
  return vec4f(p * 2.0 - 1.0, 0.0, 1.0);
}

// The decoded frame, once, as plain colour: EASU reads each source pixel a dozen times.
@fragment fn convert(@builtin(position) pos: vec4f) -> @location(0) vec4f {
  return vec4f(textureLoad(frame, vec2u(pos.xy)).rgb, 1.0);
}

fn tap(p: vec2i) -> vec3f { return textureLoad(src, clamp(p, vec2i(0), vec2i(params.srcSize) - 1), 0).rgb; }
fn luma(c: vec3f) -> f32 { return c.g + 0.5 * (c.r + c.b); }

fn edge(w: f32, lA: f32, lB: f32, lC: f32, lD: f32, lE: f32) -> vec3f {
  let dirX = lD - lB;
  let lenX = clamp(abs(dirX) / max(max(abs(lD - lC), abs(lC - lB)), 1.0 / 65536.0), 0.0, 1.0);
  let dirY = lE - lA;
  let lenY = clamp(abs(dirY) / max(max(abs(lE - lC), abs(lC - lA)), 1.0 / 65536.0), 0.0, 1.0);
  return vec3f(dirX * w, dirY * w, (lenX * lenX + lenY * lenY) * w);
}

fn lanczos(off: vec2f, dir: vec2f, len: vec2f, lob: f32, clp: f32) -> f32 {
  let v = vec2f(dot(off, dir), dot(off, vec2f(-dir.y, dir.x))) * len;
  let d2 = min(dot(v, v), clp);
  var wB = 0.4 * d2 - 1.0;
  var wA = lob * d2 - 1.0;
  wB = wB * wB;
  wA = wA * wA;
  return (1.5625 * wB - 0.5625) * wA;
}

@fragment fn easu(@builtin(position) pos: vec4f) -> @location(0) vec4f {
  var pp = params.origin + pos.xy * (params.span / params.outSize) - 0.5;
  let fp = floor(pp);
  pp -= fp;
  let f0 = vec2i(fp);
  //    b c
  //  e f g h
  //  i j k l
  //    n o
  let bC = tap(f0 + vec2i(0, -1)); let cC = tap(f0 + vec2i(1, -1));
  let eC = tap(f0 + vec2i(-1, 0)); let fC = tap(f0); let gC = tap(f0 + vec2i(1, 0)); let hC = tap(f0 + vec2i(2, 0));
  let iC = tap(f0 + vec2i(-1, 1)); let jC = tap(f0 + vec2i(0, 1)); let kC = tap(f0 + vec2i(1, 1)); let lC = tap(f0 + vec2i(2, 1));
  let nC = tap(f0 + vec2i(0, 2)); let oC = tap(f0 + vec2i(1, 2));
  let bL = luma(bC); let cL = luma(cC); let eL = luma(eC); let fL = luma(fC); let gL = luma(gC); let hL = luma(hC);
  let iL = luma(iC); let jL = luma(jC); let kL = luma(kC); let lL = luma(lC); let nL = luma(nC); let oL = luma(oC);

  let acc = edge((1.0 - pp.x) * (1.0 - pp.y), bL, eL, fL, gL, jL) + edge(pp.x * (1.0 - pp.y), cL, fL, gL, hL, kL)
    + edge((1.0 - pp.x) * pp.y, fL, iL, jL, kL, nL) + edge(pp.x * pp.y, gL, jL, kL, lL, oL);
  var dir = acc.xy;
  let dirR = dot(dir, dir);
  if (dirR < 1.0 / 32768.0) { dir = vec2f(1.0, 0.0); } else { dir = dir * inverseSqrt(dirR); }
  var len = acc.z * 0.5;
  len = len * len;
  let stretch = dot(dir, dir) / max(abs(dir.x), abs(dir.y));
  let len2 = vec2f(1.0 + (stretch - 1.0) * len, 1.0 - 0.5 * len);
  let lob = 0.5 - 0.29 * len;
  let clp = 1.0 / lob;

  var aC = vec3f(0.0);
  var aW = 0.0;
  var w = 0.0;
  w = lanczos(vec2f(0.0, -1.0) - pp, dir, len2, lob, clp); aC += bC * w; aW += w;
  w = lanczos(vec2f(1.0, -1.0) - pp, dir, len2, lob, clp); aC += cC * w; aW += w;
  w = lanczos(vec2f(-1.0, 1.0) - pp, dir, len2, lob, clp); aC += iC * w; aW += w;
  w = lanczos(vec2f(0.0, 1.0) - pp, dir, len2, lob, clp); aC += jC * w; aW += w;
  w = lanczos(vec2f(0.0, 0.0) - pp, dir, len2, lob, clp); aC += fC * w; aW += w;
  w = lanczos(vec2f(-1.0, 0.0) - pp, dir, len2, lob, clp); aC += eC * w; aW += w;
  w = lanczos(vec2f(1.0, 1.0) - pp, dir, len2, lob, clp); aC += kC * w; aW += w;
  w = lanczos(vec2f(2.0, 1.0) - pp, dir, len2, lob, clp); aC += lC * w; aW += w;
  w = lanczos(vec2f(2.0, 0.0) - pp, dir, len2, lob, clp); aC += hC * w; aW += w;
  w = lanczos(vec2f(1.0, 0.0) - pp, dir, len2, lob, clp); aC += gC * w; aW += w;
  w = lanczos(vec2f(1.0, 2.0) - pp, dir, len2, lob, clp); aC += oC * w; aW += w;
  w = lanczos(vec2f(0.0, 2.0) - pp, dir, len2, lob, clp); aC += nC * w; aW += w;

  let lo = min(min(fC, gC), min(jC, kC));
  let hi = max(max(fC, gC), max(jC, kC));
  return vec4f(min(hi, max(lo, aC / aW)), 1.0);
}

fn at(p: vec2i) -> vec3f { return textureLoad(mid, clamp(p, vec2i(0), vec2i(textureDimensions(mid)) - 1), 0).rgb; }
fn encode(l: vec3f) -> vec3f { return select(1.055 * pow(l, vec3f(1.0 / 2.4)) - 0.055, l * 12.92, l < vec3f(0.0031308)); }

@fragment fn rcas(@builtin(position) pos: vec4f) -> @location(0) vec4f {
  let p = vec2i(pos.xy);
  //    b
  //  d e f
  //    h
  let b = at(p + vec2i(0, -1)); let d = at(p + vec2i(-1, 0)); let e = at(p); let f = at(p + vec2i(1, 0)); let h = at(p + vec2i(0, 1));
  let bL = luma(b); let dL = luma(d); let eL = luma(e); let fL = luma(f); let hL = luma(h);
  // Less sharpening where it would only bring out noise.
  let range = max(max(max(bL, dL), max(fL, hL)), eL) - min(min(min(bL, dL), min(fL, hL)), eL);
  let nz = 1.0 - 0.5 * clamp(abs(0.25 * (bL + dL + fL + hL) - eL) / max(range, 1.0 / 65536.0), 0.0, 1.0);
  let mn4 = min(min(b, d), min(f, h));
  let mx4 = max(max(b, d), max(f, h));
  let hitMin = min(mn4, e) / max(4.0 * mx4, vec3f(1.0 / 65536.0));
  let hitMax = (1.0 - max(mx4, e)) / min(4.0 * mn4 - 4.0, vec3f(-1.0 / 65536.0));
  let lobeRGB = max(-hitMin, hitMax);
  let lobe = max(-0.1875, min(max(lobeRGB.r, max(lobeRGB.g, lobeRGB.b)), 0.0)) * params.sharp * nz;
  var c = clamp((lobe * (b + d + f + h) + e) / (4.0 * lobe + 1.0), vec3f(0.0), vec3f(1.0));
  // macOS shows BT.709 video as gamma 1.961 on an sRGB display; a canvas shows its values as they are.
  if (params.videoGamma > 0.5) { c = encode(pow(c, vec3f(1.961))); }
  return vec4f(c, 1.0);
}`;

  const failed = new WeakSet();
  // Videos it couldn't keep up with (`follow`): their own picture from then on.
  const slow = new WeakSet();
  let active = null;
  // Why the last video was left alone, for stats().
  let problem = null;
  let gpu = null;

  // One device for the page, made on first use; a lost one is made again next time.
  function setUp() {
    if (gpu) return gpu;
    const ready = (async () => {
      const adapter = await navigator.gpu.requestAdapter();
      if (!adapter) throw new Error('no adapter');
      const device = await adapter.requestDevice();
      const format = navigator.gpu.getPreferredCanvasFormat();
      const module = device.createShaderModule({code: shaders});
      const pipeline = (entryPoint, target) => device.createRenderPipeline({
        layout: 'auto', vertex: {module, entryPoint: 'full'},
        fragment: {module, entryPoint, targets: [{format: target}]}, primitive: {topology: 'triangle-list'},
      });
      device.lost.then(() => { if (gpu === ready) gpu = null; release(); });
      return {device, format, convert: pipeline('convert', 'rgba8unorm'), easu: pipeline('easu', 'rgba8unorm'), rcas: pipeline('rcas', format)};
    })();
    gpu = ready;
    ready.catch(() => { if (gpu === ready) gpu = null; });
    return ready;
  }

  // How the video's frames are encoded, from WebCodecs: HDR can't be drawn on an SDR canvas, and BT.709's transfer
  // takes the system's video gamma. Asked again when the source changes.
  const transfers = new WeakMap();
  function transfer(video) {
    const key = video.currentSrc + ' ' + video.videoWidth + 'x' + video.videoHeight;
    const known = transfers.get(video);
    if (known?.key === key) return known.value;
    try {
      const frame = new VideoFrame(video);
      const value = frame.colorSpace?.transfer ?? 'bt709';
      frame.close();
      transfers.set(video, {key, value});
      return value;
    } catch (error) {
      return 'bt709';
    }
  }
  const isHDR = (video) => ['pq', 'hlg', 'smpte2084', 'arib-std-b67'].includes(transfer(video));
  const takesVideoGamma = (video) => ['bt709', 'smpte170m', 'bt470bg', 'bt2020-10', 'bt2020-12'].includes(transfer(video));

  // Where the picture shows inside the element, in its offset parent's terms (the video's letterboxing left out), and
  // the part of the frame shown there, in the frame's pixels (cropped by object-fit: cover).
  function pictureBox(video, style) {
    const padX = parseFloat(style.paddingLeft) || 0, padY = parseFloat(style.paddingTop) || 0;
    const boxW = video.clientWidth - padX - (parseFloat(style.paddingRight) || 0);
    const boxH = video.clientHeight - padY - (parseFloat(style.paddingBottom) || 0);
    const srcW = video.videoWidth, srcH = video.videoHeight;
    let w = boxW, h = boxH, crop = {x: 0, y: 0, w: srcW, h: srcH};
    if (style.objectFit === 'contain') {
      const scale = Math.min(boxW / srcW, boxH / srcH);
      w = srcW * scale;
      h = srcH * scale;
    } else if (style.objectFit === 'cover') {
      const scale = Math.max(boxW / srcW, boxH / srcH);
      const [px, py] = (style.objectPosition || '50% 50%').split(' ').map((part) => part.endsWith('%') ? parseFloat(part) / 100 : 0.5);
      crop = {w: boxW / scale, h: boxH / scale};
      crop.x = (srcW - crop.w) * (px ?? 0.5);
      crop.y = (srcH - crop.h) * (py ?? 0.5);
    }
    return {x: video.offsetLeft + video.clientLeft + padX + (boxW - w) / 2, y: video.offsetTop + video.clientTop + padY + (boxH - h) / 2, w, h, crop};
  }

  // Whether this video is one to draw now: shown inline, in the page's reach, and shown larger than encoded.
  function wanted(video) {
    if (!on || failed.has(video) || slow.has(video) || !video.isConnected || video.hasAttribute('controls')) return false;
    if (video.mediaKeys || video.webkitKeys) return false;
    if (video.webkitPresentationMode && video.webkitPresentationMode !== 'inline') return false;
    if (document.pictureInPictureElement === video) return false;
    if (video.readyState < HTMLMediaElement.HAVE_CURRENT_DATA || !video.videoWidth || !video.videoHeight || !video.offsetParent) return false;
    if (isHDR(video)) return false;
    // The browser draws a track's captions inside the video, where the canvas would hide them.
    if ([...(video.textTracks ?? [])].some((track) => track.mode === 'showing')) return false;
    const style = getComputedStyle(video);
    if (style.visibility === 'hidden' || (style.transform && style.transform !== 'none')) return false;
    if (!['contain', 'fill', 'cover'].includes(style.objectFit)) return false;
    const box = pictureBox(video, style);
    const ratio = window.devicePixelRatio || 1;
    return box.w * ratio > box.crop.w * minGain || box.h * ratio > box.crop.h * minGain;
  }

  // One video drawn over itself until it's let go.
  class Upscaler {
    constructor(video, gpu) {
      this.video = video;
      this.gpu = gpu;
      this.canvas = document.createElement('canvas');
      this.canvas.setAttribute('aria-hidden', 'true');
      this.canvas.dataset.mnUpscale = '';
      Object.assign(this.canvas.style, {
        position: 'absolute', pointerEvents: 'none', margin: '0', padding: '0', border: '0', display: 'block',
        maxWidth: 'none', maxHeight: 'none', minWidth: '0', minHeight: '0',
      });
      this.context = this.canvas.getContext('webgpu');
      if (!this.context) throw new Error('no webgpu canvas');
      this.context.configure({device: gpu.device, format: gpu.format, alphaMode: 'opaque'});
      this.params = gpu.device.createBuffer({size: 48, usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST});
      this.frames = 0;
      this.box = null;
      this.stale = true;
      this.misses = [];
      video.after(this.canvas);
      this.resize = new ResizeObserver(() => { this.stale = true; if (active === this) this.frame(); });
      this.resize.observe(video);
    }

    // Draws the frame showing now, the canvas laid over the picture again first when something may have moved it; false
    // once it no longer should draw. The page's styles and layout are read only then (a resize, the page's own events,
    // and every `recheck`): read every frame, a busy page (YouTube) styled itself again for them, and frames went missing.
    frame() {
      const video = this.video;
      if (this.stale || performance.now() - this.placed > recheck) {
        if (!this.place()) { release(); return false; }
      } else if (!video.isConnected || this.canvas.previousElementSibling !== video || video.readyState < HTMLMediaElement.HAVE_CURRENT_DATA) {
        release();
        return false;
      }
      return this.draw(this.out.w, this.out.h, this.out.crop);
    }

    // Lays the canvas over the picture; false once it no longer should draw.
    place() {
      const video = this.video;
      if (!wanted(video) || this.canvas.previousElementSibling !== video) return false;
      const style = getComputedStyle(video);
      const box = pictureBox(video, style);
      const ratio = window.devicePixelRatio || 1;
      let outW = Math.max(1, Math.round(box.w * ratio)), outH = Math.max(1, Math.round(box.h * ratio));
      if (outW * outH > maxPixels) {
        const fit = Math.sqrt(maxPixels / (outW * outH));
        outW = Math.round(outW * fit);
        outH = Math.round(outH * fit);
      }
      const canvas = this.canvas;
      if (!this.box || this.box.x !== box.x || this.box.y !== box.y || this.box.w !== box.w || this.box.h !== box.h) {
        Object.assign(canvas.style, {left: box.x + 'px', top: box.y + 'px', width: box.w + 'px', height: box.h + 'px',
          zIndex: style.zIndex === 'auto' ? '' : style.zIndex, borderRadius: style.borderRadius});
        this.box = box;
      }
      if (canvas.width !== outW || canvas.height !== outH) { canvas.width = outW; canvas.height = outH; }
      this.out = {w: outW, h: outH, crop: box.crop};
      this.placed = performance.now();
      this.stale = false;
      return true;
    }

    // Keeps a texture of this size under `key`, made again when the size changes.
    texture(key, width, height) {
      const kept = this[key];
      if (kept && kept.width === width && kept.height === height) return kept;
      kept?.destroy();
      this[key] = this.gpu.device.createTexture({size: [width, height], format: 'rgba8unorm',
        usage: GPUTextureUsage.RENDER_ATTACHMENT | GPUTextureUsage.TEXTURE_BINDING});
      return this[key];
    }

    draw(outW, outH, crop) {
      const {device, convert, easu, rcas} = this.gpu, video = this.video;
      const srcW = video.videoWidth, srcH = video.videoHeight;
      // Through a VideoFrame: WebKit imports a Media Source video's own frames as black.
      let frame, external;
      try {
        frame = new VideoFrame(video);
        external = device.importExternalTexture({source: frame});
      } catch (error) {
        problem = String(error);
        frame?.close();
        // Another site's picture without its permission: never readable, so never tried again. Anything else (no
        // frame yet) waits for the next one.
        if (error?.name !== 'SecurityError') return true;
        failed.add(video);
        release();
        return false;
      }
      const source = this.texture('source', srcW, srcH), middle = this.texture('middle', outW, outH);
      // What stays from frame to frame is made once: the sizes, and what each pass reads.
      const gamma = takesVideoGamma(video) ? 1 : 0;
      const sizes = [srcW, srcH, outW, outH, crop.x, crop.y, crop.w, crop.h, gamma].join();
      if (sizes !== this.sizes) {
        device.queue.writeBuffer(this.params, 0, new Float32Array([srcW, srcH, outW, outH, crop.x, crop.y, crop.w, crop.h,
          Math.pow(2, -sharpness), gamma, 0, 0]));
        this.sizes = sizes;
      }
      if (this.reads?.source !== source || this.reads?.middle !== middle) {
        this.reads = {source, middle, sourceView: source.createView(), middleView: middle.createView(),
          easu: device.createBindGroup({layout: easu.getBindGroupLayout(0), entries: [{binding: 0, resource: {buffer: this.params}}, {binding: 2, resource: source.createView()}]}),
          rcas: device.createBindGroup({layout: rcas.getBindGroupLayout(0), entries: [{binding: 0, resource: {buffer: this.params}}, {binding: 3, resource: middle.createView()}]})};
      }
      const reads = this.reads;
      const encoder = device.createCommandEncoder();
      const pass = (view, pipeline, group) => {
        const render = encoder.beginRenderPass({colorAttachments: [{view, loadOp: 'clear', storeOp: 'store', clearValue: [0, 0, 0, 1]}]});
        render.setPipeline(pipeline);
        render.setBindGroup(0, group);
        render.draw(3);
        render.end();
      };
      pass(reads.sourceView, convert, device.createBindGroup({layout: convert.getBindGroupLayout(0), entries: [{binding: 1, resource: external}]}));
      pass(reads.middleView, easu, reads.easu);
      pass(this.context.getCurrentTexture().createView(), rcas, reads.rcas);
      device.queue.submit([encoder.finish()]);
      frame.close();
      this.frames += 1;
      return true;
    }

    // Every frame the video presents, drawn as it's presented.
    follow() {
      if (this.following || !this.video.requestVideoFrameCallback) return;
      this.following = true;
      this.followed = performance.now();
      const next = () => {
        this.callback = this.video.requestVideoFrameCallback((now, meta) => {
          if (active !== this) return;
          // A frame the video showed that this didn't draw over: its last one stood there twice, a stutter. Several in
          // a short while and it steps aside, the video's own picture smooth rather than a sharper one that stutters.
          if (this.presented != null && meta.presentedFrames - this.presented > 1 && now - this.last < steady
              && now - this.followed > settle) this.misses.push(now);
          this.presented = meta.presentedFrames;
          this.last = now;
          this.misses = this.misses.filter((time) => now - time < missWindow);
          if (this.misses.length > maxMisses) { slow.add(this.video); problem = 'too slow'; release(); return; }
          if (this.frame()) next();
        });
      };
      next();
    }

    stop() {
      if (this.callback != null) this.video.cancelVideoFrameCallback?.(this.callback);
      this.resize.disconnect();
      this.canvas.remove();
      this.context.unconfigure?.();
      this.source?.destroy();
      this.middle?.destroy();
      this.params.destroy();
    }
  }

  function release() {
    const was = active;
    active = null;
    was?.stop();
  }

  // Captions turned on or off: looked at again.
  const watched = new WeakSet();
  function watchTracks(video) {
    if (watched.has(video) || !video.textTracks) return;
    watched.add(video);
    video.textTracks.addEventListener('change', () => consider(video));
  }

  // A video started, changed or moved: drawn over if it's the one to, the one before let go.
  let pending = null;
  function consider(video) {
    if (!(video instanceof HTMLVideoElement)) return;
    watchTracks(video);
    if (active?.video === video) { active.stale = true; if (active.frame()) active.follow(); return; }
    if (!wanted(video) || pending === video) return;
    if (active && !active.video.paused && video.paused) return;
    pending = video;
    setUp().then((ready) => {
      if (pending !== video) return;
      pending = null;
      if (!wanted(video) || active?.video === video) return;
      release();
      try {
        active = new Upscaler(video, ready);
        if (active.frame()) active.follow();
      } catch (error) {
        problem = String(error);
        failed.add(video);
        release();
      }
    }, (error) => {
      problem = String(error);
      if (pending === video) pending = null;
    });
  }

  for (const type of ['playing', 'loadeddata', 'resize', 'seeked']) {
    document.addEventListener(type, (event) => consider(event.target), true);
  }
  for (const type of ['webkitpresentationmodechanged', 'enterpictureinpicture', 'leavepictureinpicture', 'emptied']) {
    document.addEventListener(type, (event) => {
      if (active?.video === event.target) release();
      // Back in its page from the mini player or full screen: drawn over again.
      if (type !== 'emptied' && event.target.webkitPresentationMode === 'inline') consider(event.target);
    }, true);
  }
  document.addEventListener('encrypted', (event) => {
    failed.add(event.target);
    if (active?.video === event.target) release();
  }, true);

  function scan() {
    const videos = [...document.querySelectorAll('video')];
    const playing = videos.find((video) => !video.paused && wanted(video));
    const chosen = playing ?? videos.find(wanted);
    if (chosen) consider(chosen);
  }

  window.__mnUpscale = {
    set(value) {
      on = !!value;
      if (on) scan(); else { pending = null; release(); }
    },
    stats() {
      if (!active) return {active: false, problem};
      const video = active.video;
      return {active: true, source: [video.videoWidth, video.videoHeight], output: [active.canvas.width, active.canvas.height],
        frames: active.frames, transfer: transfer(video)};
    },
  };
  if (on) {
    if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', scan, {once: true});
    else scan();
  }
})();
