// Test bench: interpolated frames against the real ones of a 60 fps clip.
let gpu = null;
async function device() {
  if (gpu) return gpu;
  const adapter = await navigator.gpu.requestAdapter();
  gpu = await adapter.requestDevice({requiredFeatures: adapter.features.has('timestamp-query') ? ['timestamp-query'] : []});
  window.gpuErrors = [];
  gpu.addEventListener('uncapturederror', (e) => { if (window.gpuErrors.length < 10) window.gpuErrors.push(e.error.message.slice(0, 600)); });
  return gpu;
}

const cache = new Map();
async function bitmap(seg, i) {
  const key = seg + '/' + i;
  if (!cache.has(key)) {
    const res = await fetch(`frames/${seg}/${String(i + 1).padStart(3, '0')}.png`);
    cache.set(key, await createImageBitmap(await res.blob(), {colorSpaceConversion: 'none', premultiplyAlpha: 'none'}));
  }
  return cache.get(key);
}

async function readback(dev, tex, W, H) {
  const buf = dev.createBuffer({size: W * H * 4, usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ});
  const enc = dev.createCommandEncoder();
  enc.copyTextureToBuffer({texture: tex}, {buffer: buf, bytesPerRow: W * 4}, [W, H]);
  dev.queue.submit([enc.finish()]);
  await buf.mapAsync(GPUMapMode.READ);
  const data = new Uint8Array(buf.getMappedRange()).slice();
  buf.unmap();
  buf.destroy();
  return data;
}

function psnr(a, b) {
  let se = 0, n = 0;
  for (let i = 0; i < a.length; i += 4) {
    for (let c = 0; c < 3; c++) { const d = a[i + c] - b[i + c]; se += d * d; }
    n += 3;
  }
  const mse = se / n;
  return mse === 0 ? 99 : 10 * Math.log10(255 * 255 / mse);
}

// Mean of the worst 1% of 16x16 tiles' errors: where artefacts (halos, tears) show even if the average is fine.
function worstTiles(a, b, W, H) {
  const errs = [];
  for (let ty = 0; ty + 16 <= H; ty += 16) {
    for (let tx = 0; tx + 16 <= W; tx += 16) {
      let s = 0;
      for (let y = ty; y < ty + 16; y++) for (let x = tx; x < tx + 16; x++) {
        const i = (y * W + x) * 4;
        s += Math.abs(a[i] - b[i]) + Math.abs(a[i + 1] - b[i + 1]) + Math.abs(a[i + 2] - b[i + 2]);
      }
      errs.push(s / (16 * 16 * 3));
    }
  }
  errs.sort((x, y) => y - x);
  const k = Math.max(1, Math.floor(errs.length * 0.01));
  return errs.slice(0, k).reduce((x, y) => x + y, 0) / k;
}

async function save(name, data, W, H) {
  const canvas = new OffscreenCanvas(W, H);
  const ctx = canvas.getContext('2d');
  ctx.putImageData(new ImageData(new Uint8ClampedArray(data), W, H), 0, 0);
  const blob = await canvas.convertToBlob({type: 'image/png'});
  await fetch('/save/' + name, {method: 'PUT', body: blob});
}

// step: source frames apart (2 = 30 fps from 60, 4 = 15 fps). Returns PSNR of interpolated, blended and nearest frames.
async function runTest({segs = ['rise'], step = 2, frames = 25, options = {}, saveAt = [], view = false} = {}) {
  const dev = await device();
  const results = {};
  for (const seg of segs) {
    const first = await bitmap(seg, 0);
    const W = first.width, H = first.height;
    const engine = MNSmoothEngine.create(dev, W, H, options);
    const out = dev.createTexture({size: [W, H], format: 'rgba8unorm', usage: GPUTextureUsage.RENDER_ATTACHMENT | GPUTextureUsage.COPY_SRC});
    const gtTex = dev.createTexture({size: [W, H], format: 'rgba8unorm', usage: GPUTextureUsage.COPY_DST | GPUTextureUsage.COPY_SRC | GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.RENDER_ATTACHMENT});
    const sums = {interp: [], blend: [], nearest: [], worstInterp: [], worstBlend: [], worstNearest: []};
    let prev = null, prevData = null;
    const timing = [];
    for (let i = 0; i < frames; i += step) {
      const frame = engine.nextFrame();
      dev.queue.copyExternalImageToTexture({source: await bitmap(seg, i)}, {texture: frame.rgb}, [W, H]);
      const t0 = performance.now();
      const pair = engine.push(frame, i / 60);
      await dev.queue.onSubmittedWorkDone();
      timing.push(performance.now() - t0);
      const data = await readback(dev, frame.rgb, W, H);
      if (pair && prevData) {
        for (let j = 1; j < step; j++) {
          const t = j / step;
          const enc = dev.createCommandEncoder();
          engine.render(enc, out.createView(), 'rgba8unorm', pair, t, false, view);
          dev.queue.submit([enc.finish()]);
          const got = await readback(dev, out, W, H);
          dev.queue.copyExternalImageToTexture({source: await bitmap(seg, i - step + j)}, {texture: gtTex}, [W, H]);
          const gt = await readback(dev, gtTex, W, H);
          const blend = new Uint8Array(gt.length), nearest = t < 0.5 ? prevData : data;
          for (let k = 0; k < gt.length; k++) blend[k] = Math.round(prevData[k] * (1 - t) + data[k] * t);
          sums.interp.push(psnr(got, gt));
          sums.blend.push(psnr(blend, gt));
          sums.nearest.push(psnr(nearest, gt));
          sums.worstInterp.push(worstTiles(got, gt, W, H));
          sums.worstBlend.push(worstTiles(blend, gt, W, H));
          sums.worstNearest.push(worstTiles(nearest, gt, W, H));
          const tag = `${seg}-${i - step + j}`;
          if (saveAt.includes(i - step + j)) {
            await save(`${tag}-interp${view ? '-view' : ''}.png`, got, W, H);
            if (!view) await save(`${tag}-gt.png`, gt, W, H);
          }
        }
      }
      prev = frame;
      prevData = data;
    }
    const avg = (xs) => +(xs.reduce((x, y) => x + y, 0) / Math.max(1, xs.length)).toFixed(2);
    results[seg] = Object.fromEntries(Object.entries(sums).map(([k, v]) => [k, avg(v)]));
    results[seg].perFrame = sums.interp.map((x) => +x.toFixed(1));
    results[seg].pushMs = avg(timing.slice(1));
    engine.destroy();
    out.destroy();
    gtTex.destroy();
  }
  return results;
}

// GPU time of the work done per pair and per frame shown, at a given size.
async function bench({seg = 'rise', W: forceW, H: forceH, pushes = 30, renders = 120} = {}) {
  const dev = await device();
  const first = await bitmap(seg, 0);
  const W = forceW ?? first.width, H = forceH ?? first.height;
  const engine = MNSmoothEngine.create(dev, W, H);
  const out = dev.createTexture({size: [W, H], format: 'rgba8unorm', usage: GPUTextureUsage.RENDER_ATTACHMENT});
  let pair = null;
  const pushTimes = [];
  for (let i = 0; i < pushes; i++) {
    const frame = engine.nextFrame();
    const bm = await bitmap(seg, (i * 2) % 24);
    if (bm.width === W) dev.queue.copyExternalImageToTexture({source: bm}, {texture: frame.rgb}, [W, H]);
    await dev.queue.onSubmittedWorkDone();
    const t0 = performance.now();
    pair = engine.push(frame, i / 30) ?? pair;
    await dev.queue.onSubmittedWorkDone();
    pushTimes.push(performance.now() - t0);
  }
  const t0 = performance.now();
  for (let i = 0; i < renders; i++) {
    const enc = dev.createCommandEncoder();
    engine.render(enc, out.createView(), 'rgba8unorm', pair, (i % 10 + 0.5) / 10);
    dev.queue.submit([enc.finish()]);
    await dev.queue.onSubmittedWorkDone();
  }
  const renderMs = (performance.now() - t0) / renders;
  engine.destroy();
  out.destroy();
  pushTimes.sort((a, b) => a - b);
  return {W, H, levels: engine.levels.map((l) => [l.w, l.h]), scale: engine.scale, pushMedianMs: pushTimes[pushTimes.length >> 1], renderMs: +renderMs.toFixed(2)};
}
window.runTest = runTest;
window.bench = bench;

function half(h) {
  const s = (h & 0x8000) ? -1 : 1, e = (h >> 10) & 0x1f, f = h & 0x3ff;
  if (e === 0) return s * Math.pow(2, -14) * (f / 1024);
  if (e === 31) return f ? NaN : s * Infinity;
  return s * Math.pow(2, e - 15) * (1 + f / 1024);
}
// The dense field of the pair (a, b): mean vectors and a coarse map of forward vectors.
async function fieldDump({seg = 'big', a = 8, b = 12} = {}) {
  const dev = await device();
  const first = await bitmap(seg, 0);
  const W = first.width, H = first.height;
  const engine = MNSmoothEngine.create(dev, W, H);
  let pair = null;
  for (const i of [a, b]) {
    const frame = engine.nextFrame();
    dev.queue.copyExternalImageToTexture({source: await bitmap(seg, i)}, {texture: frame.rgb}, [W, H]);
    pair = engine.push(frame, i / 60) ?? pair;
  }
  const w = engine.levels[0].w, h = engine.levels[0].h;
  const bpr = Math.ceil(w * 8 / 256) * 256;
  const buf = dev.createBuffer({size: bpr * h, usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ});
  const enc = dev.createCommandEncoder();
  enc.copyTextureToBuffer({texture: pair.dense}, {buffer: buf, bytesPerRow: bpr}, [w, h]);
  const sb = dev.createBuffer({size: 16, usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ});
  enc.copyBufferToBuffer(pair.stats, 0, sb, 0, 16);
  dev.queue.submit([enc.finish()]);
  await buf.mapAsync(GPUMapMode.READ);
  await sb.mapAsync(GPUMapMode.READ);
  const stats = [...new Uint32Array(sb.getMappedRange())];
  const u16 = new Uint16Array(buf.getMappedRange());
  const grid = [];
  let mf = [0, 0], mb = [0, 0];
  for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) {
    const i = (y * bpr) / 2 + x * 4;
    const v = [half(u16[i]), half(u16[i + 1]), half(u16[i + 2]), half(u16[i + 3])];
    mf[0] += v[0]; mf[1] += v[1]; mb[0] += v[2]; mb[1] += v[3];
  }
  for (let gy = 0; gy < 6; gy++) {
    const row = [];
    for (let gx = 0; gx < 8; gx++) {
      const x = Math.floor((gx + 0.5) * w / 8), y = Math.floor((gy + 0.5) * h / 6);
      const i = (y * bpr) / 2 + x * 4;
      row.push([half(u16[i]).toFixed(1), half(u16[i + 1]).toFixed(1), half(u16[i + 2]).toFixed(1), half(u16[i + 3]).toFixed(1)].join(','));
    }
    grid.push(row.join(' | '));
  }
  buf.unmap();
  const n = w * h;
  return {errors: window.gpuErrors, stats, meanErr: stats[0] / 4096 / stats[2], meanStill: stats[1] / 4096 / stats[2], meanF: mf.map((x) => +(x / n).toFixed(2)), meanB: mb.map((x) => +(x / n).toFixed(2)), grid};
}
window.fieldDump = fieldDump;

// GPU time of each pass of a pair's search (levels coarse to fine, then the dense field), and of a frame's warp.
async function timed({seg = 'beach', W: forceW, H: forceH, pushes = 12, options = {}} = {}) {
  const dev = await device();
  const first = await bitmap(seg, 0);
  const W = forceW ?? first.width, H = forceH ?? first.height;
  const querySet = dev.createQuerySet({type: 'timestamp', count: 16});
  const engine = MNSmoothEngine.create(dev, W, H, {...options, querySet});
  const resolve = dev.createBuffer({size: 16 * 8, usage: GPUBufferUsage.QUERY_RESOLVE | GPUBufferUsage.COPY_SRC});
  const read = dev.createBuffer({size: 16 * 8, usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ});
  const rows = [];
  let pair = null;
  for (let i = 0; i < pushes; i++) {
    const frame = engine.nextFrame();
    const bm = await bitmap(seg, (i * 2) % 24);
    if (bm.width === W) dev.queue.copyExternalImageToTexture({source: bm}, {texture: frame.rgb}, [W, H]);
    pair = engine.push(frame, i / 30) ?? pair;
    if (i === 0) continue;
    const enc = dev.createCommandEncoder();
    enc.resolveQuerySet(querySet, 0, (engine.levels.length + 1) * 2, resolve, 0);
    enc.copyBufferToBuffer(resolve, 0, read, 0, 16 * 8);
    dev.queue.submit([enc.finish()]);
    await read.mapAsync(GPUMapMode.READ);
    const t = new BigUint64Array(read.getMappedRange().slice(0));
    read.unmap();
    const passes = [];
    for (let k = 0; k < engine.levels.length + 1; k++) passes.push(Number(t[2 * k + 1] - t[2 * k]) / 1e6);
    rows.push(passes);
  }
  const med = rows[0].map((_, k) => { const v = rows.map((r) => r[k]).sort((a, b) => a - b); return +v[v.length >> 1].toFixed(3); });
  engine.destroy();
  return {W, H, levels: engine.levels.map((l) => [l.w, l.h]), passMs: med, totalMs: +med.reduce((a, b) => a + b, 0).toFixed(2)};
}
window.timed = timed;

// Sustained cost: pushes and renders submitted back to back (the GPU's clocks up), wall time per item.
async function throughput({seg = 'beach1080', pushes = 40, renders = 120, options = {}} = {}) {
  const dev = await device();
  const first = await bitmap(seg, 0);
  const W = first.width, H = first.height;
  const querySet = dev.createQuerySet({type: 'timestamp', count: 16});
  const engine = MNSmoothEngine.create(dev, W, H, {...options, querySet});
  const out = dev.createTexture({size: [W, H], format: 'rgba8unorm', usage: GPUTextureUsage.RENDER_ATTACHMENT});
  const frames = [];
  for (let i = 0; i < 4; i++) {
    const f = engine.nextFrame();
    dev.queue.copyExternalImageToTexture({source: await bitmap(seg, i * 4)}, {texture: f.rgb}, [W, H]);
    engine.push(f, i);
    frames.push(f);
  }
  await dev.queue.onSubmittedWorkDone();
  // warm up
  let pair = null;
  for (let i = 0; i < 10; i++) pair = engine.push(engine.nextFrame(), 10 + i) ?? pair;
  await dev.queue.onSubmittedWorkDone();
  let t0 = performance.now();
  for (let i = 0; i < pushes; i++) pair = engine.push(engine.nextFrame(), 100 + i) ?? pair;
  await dev.queue.onSubmittedWorkDone();
  const pushMs = (performance.now() - t0) / pushes;
  const resolve = dev.createBuffer({size: 128, usage: GPUBufferUsage.QUERY_RESOLVE | GPUBufferUsage.COPY_SRC});
  const read = dev.createBuffer({size: 128, usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ});
  const qe = dev.createCommandEncoder();
  qe.resolveQuerySet(querySet, 0, (engine.levels.length + 1) * 2, resolve, 0);
  qe.copyBufferToBuffer(resolve, 0, read, 0, 128);
  dev.queue.submit([qe.finish()]);
  await read.mapAsync(GPUMapMode.READ);
  const ts = new BigUint64Array(read.getMappedRange().slice(0));
  read.unmap();
  const passMs = [];
  for (let k = 0; k < engine.levels.length + 1; k++) passMs.push(+(Number(ts[2 * k + 1] - ts[2 * k]) / 1e6).toFixed(2));
  const spanMs = +(Number(ts[engine.levels.length * 2 + 1] - ts[0]) / 1e6).toFixed(2);
  t0 = performance.now();
  for (let i = 0; i < renders; i++) {
    const enc = dev.createCommandEncoder();
    engine.render(enc, out.createView(), 'rgba8unorm', pair, (i % 10 + 0.5) / 10);
    dev.queue.submit([enc.finish()]);
  }
  await dev.queue.onSubmittedWorkDone();
  const renderMs = (performance.now() - t0) / renders;
  const qe2 = dev.createCommandEncoder();
  qe2.resolveQuerySet(querySet, 12, 4, resolve, 0);
  qe2.copyBufferToBuffer(resolve, 0, read, 0, 32);
  dev.queue.submit([qe2.finish()]);
  await read.mapAsync(GPUMapMode.READ);
  const ts2 = new BigUint64Array(read.getMappedRange().slice(0, 32));
  read.unmap();
  const gpuRender = [+(Number(ts2[1] - ts2[0]) / 1e6).toFixed(2), +(Number(ts2[3] - ts2[2]) / 1e6).toFixed(2)];
  engine.destroy();
  out.destroy();
  return {W, H, pushMs: +pushMs.toFixed(2), renderMs: +renderMs.toFixed(2), passMs, spanMs, gpuRender};
}
window.throughput = throughput;

// Moments between consecutive frames (no truth to compare with): saved as pictures, with the debug view beside.
async function runMid({seg = 's_close', from = 0, to = 24, ts = [0.4], saveAt = [], options = {}} = {}) {
  const dev = await device();
  const first = await bitmap(seg, 0);
  const W = first.width, H = first.height;
  const engine = MNSmoothEngine.create(dev, W, H, options);
  const out = dev.createTexture({size: [W, H], format: 'rgba8unorm', usage: GPUTextureUsage.RENDER_ATTACHMENT | GPUTextureUsage.COPY_SRC});
  const stats = [];
  for (let i = from; i <= to; i++) {
    const frame = engine.nextFrame();
    dev.queue.copyExternalImageToTexture({source: await bitmap(seg, i)}, {texture: frame.rgb}, [W, H]);
    const pair = engine.push(frame, i / 24);
    if (!pair || !saveAt.includes(i - 1)) continue;
    for (const t of ts) {
      for (const view of [false, true]) {
        const enc = dev.createCommandEncoder();
        engine.render(enc, out.createView(), 'rgba8unorm', pair, t, false, view);
        dev.queue.submit([enc.finish()]);
        await save(`${seg}-${i - 1}-${t}${view ? '-view' : ''}.png`, await readback(dev, out, W, H), W, H);
      }
    }
    const sb = dev.createBuffer({size: 32, usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ});
    const enc = dev.createCommandEncoder();
    enc.copyBufferToBuffer(pair.stats, 0, sb, 0, 32);
    dev.queue.submit([enc.finish()]);
    await sb.mapAsync(GPUMapMode.READ);
    const s = new Uint32Array(sb.getMappedRange());
    stats.push([i - 1, +(s[0] / 4096 / s[2]).toFixed(4), +(s[3] / s[2]).toFixed(3), +(s[4] / s[5]).toFixed(3)]);
    sb.unmap();
  }
  engine.destroy();
  out.destroy();
  return {stats};
}
window.runMid = runMid;

// How sharp each moment between a pair is, in a box (mean gradient of luma), next to the frames' own: the picture
// "breathing" with the cadence shows as interpolated moments softer than the frames.
async function sharpSeq({seg = 'b4kall', i = 0, ts = [0.2, 0.4, 0.6, 0.8], box = [2500, 100, 700, 600], options = {}} = {}) {
  const dev = await device();
  const first = await bitmap(seg, 0);
  const W = first.width, H = first.height;
  const engine = MNSmoothEngine.create(dev, W, H, options);
  const out = dev.createTexture({size: [W, H], format: 'rgba8unorm', usage: GPUTextureUsage.RENDER_ATTACHMENT | GPUTextureUsage.COPY_SRC});
  let pair = null;
  const datas = [];
  for (const k of [i, i + 1]) {
    const frame = engine.nextFrame();
    dev.queue.copyExternalImageToTexture({source: await bitmap(seg, k)}, {texture: frame.rgb}, [W, H]);
    pair = engine.push(frame, k / 24) ?? pair;
    datas.push(await readback(dev, frame.rgb, W, H));
  }
  const grad = (d) => {
    const [x0, y0, bw, bh] = box;
    let s = 0, n = 0;
    const L = (x, y) => { const j = (y * W + x) * 4; return 0.2126 * d[j] + 0.7152 * d[j + 1] + 0.0722 * d[j + 2]; };
    for (let y = y0; y < y0 + bh; y++) for (let x = x0; x < x0 + bw; x++) { s += Math.abs(L(x + 1, y) - L(x, y)) + Math.abs(L(x, y + 1) - L(x, y)); n++; }
    return +(s / n).toFixed(3);
  };
  const r = {A: grad(datas[0]), B: grad(datas[1])};
  for (const t of ts) {
    const enc = dev.createCommandEncoder();
    engine.render(enc, out.createView(), 'rgba8unorm', pair, t);
    dev.queue.submit([enc.finish()]);
    const d = await readback(dev, out, W, H);
    r['t' + t] = grad(d);
    if (options.save) await save(`seq-${seg}-${i}-${t}.png`, d, W, H);
  }
  engine.destroy();
  out.destroy();
  return r;
}
window.sharpSeq = sharpSeq;

// The pictures shown at the page's refresh for a stretch of 24 fps frames: moments 0, .4, .8, .2, .6, ... as drawn
// live, each saved cropped (x, y, w, h).
async function renderSeq({seg = 'bseq', frames = 8, rate = 24, refresh = 60, crop = [0, 1500, 1600, 660], options = {}} = {}) {
  const dev = await device();
  const first = await bitmap(seg, 0);
  const W = first.width, H = first.height;
  const engine = MNSmoothEngine.create(dev, W, H, options);
  const out = dev.createTexture({size: [W, H], format: 'rgba8unorm', usage: GPUTextureUsage.RENDER_ATTACHMENT | GPUTextureUsage.COPY_SRC});
  const pairs = [];
  for (let k = 0; k < frames; k++) {
    const frame = engine.nextFrame();
    dev.queue.copyExternalImageToTexture({source: await bitmap(seg, k)}, {texture: frame.rgb}, [W, H]);
    const pair = engine.push(frame, k / rate);
    // Render the refreshes that fall in the previous interval now, while its pair is held.
    if (pair) {
      for (let n = Math.ceil((k - 1) * refresh / rate - 1e-9); n < k * refresh / rate - 1e-9; n++) {
        const t = n * rate / refresh - (k - 1);
        const enc = dev.createCommandEncoder();
        engine.render(enc, out.createView(), 'rgba8unorm', pair, t);
        dev.queue.submit([enc.finish()]);
        const d = await readback(dev, out, W, H);
        const [x0, y0, cw, ch] = crop;
        const c = new Uint8Array(cw * ch * 4);
        for (let y = 0; y < ch; y++) c.set(d.subarray(((y0 + y) * W + x0) * 4, ((y0 + y) * W + x0 + cw) * 4), y * cw * 4);
        await save(`seq-${String(n).padStart(3, '0')}-t${t.toFixed(2)}.png`, c, cw, ch);
        pairs.push([n, +t.toFixed(2)]);
      }
    }
  }
  engine.destroy();
  out.destroy();
  return pairs;
}
window.renderSeq = renderSeq;

// How far patches of consecutive saved pictures moved (luma SAD search, subpixel by parabola): an even motion moves the
// same each refresh; jerks show as uneven steps.
async function motionSeq({names, patches = [[200, 300], [600, 300], [1000, 300], [1400, 300], [400, 520], [800, 520], [1200, 520]], size = 48, radius = 40} = {}) {
  const lumas = [];
  let W = 0, H = 0;
  for (const name of names) {
    const bm = await createImageBitmap(await (await fetch('out/' + name)).blob());
    W = bm.width; H = bm.height;
    const c = new OffscreenCanvas(W, H).getContext('2d');
    c.drawImage(bm, 0, 0);
    const d = c.getImageData(0, 0, W, H).data;
    const l = new Float32Array(W * H);
    for (let i = 0; i < W * H; i++) l[i] = 0.2126 * d[i * 4] + 0.7152 * d[i * 4 + 1] + 0.0722 * d[i * 4 + 2];
    lumas.push(l);
  }
  const sad = (a, b, x, y, dx, dy) => {
    let s = 0;
    for (let j = 0; j < size; j += 2) for (let i = 0; i < size; i += 2) {
      const xa = x + i, ya = y + j, xb = xa + dx, yb = ya + dy;
      if (xb < 0 || yb < 0 || xb >= W || yb >= H) { s += 255; continue; }
      s += Math.abs(a[ya * W + xa] - b[yb * W + xb]);
    }
    return s;
  };
  const result = patches.map(() => []);
  for (let k = 0; k + 1 < lumas.length; k++) {
    patches.forEach(([x, y], pi) => {
      let best = [0, 0], bestS = Infinity;
      for (let dy = -radius; dy <= radius; dy += 4) for (let dx = -radius; dx <= radius; dx += 4) {
        const s = sad(lumas[k], lumas[k + 1], x, y, dx, dy); if (s < bestS) { bestS = s; best = [dx, dy]; }
      }
      const [cx, cy] = best;
      for (let dy = cy - 4; dy <= cy + 4; dy++) for (let dx = cx - 4; dx <= cx + 4; dx++) {
        const s = sad(lumas[k], lumas[k + 1], x, y, dx, dy); if (s < bestS) { bestS = s; best = [dx, dy]; }
      }
      // parabola subpixel
      const [bx, by] = best;
      const sx = [sad(lumas[k], lumas[k + 1], x, y, bx - 1, by), bestS, sad(lumas[k], lumas[k + 1], x, y, bx + 1, by)];
      const sy = [sad(lumas[k], lumas[k + 1], x, y, bx, by - 1), bestS, sad(lumas[k], lumas[k + 1], x, y, bx, by + 1)];
      const fx = (sx[0] - sx[2]) / (2 * (sx[0] - 2 * sx[1] + sx[2]) || 1), fy = (sy[0] - sy[2]) / (2 * (sy[0] - 2 * sy[1] + sy[2]) || 1);
      result[pi].push([+(bx + fx).toFixed(2), +(by + fy).toFixed(2)]);
    });
  }
  return result;
}
window.motionSeq = motionSeq;
