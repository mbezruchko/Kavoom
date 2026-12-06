/* mn video motion */
// The motion engine behind Smooth video (video-upscale.js), defined once per world as MNSmoothEngine.
// Motion-compensated frame interpolation in WebGPU: a frame between two of a video's, for any moment between them.
// Per pair of frames, once: a luma pyramid, block motion found coarse to fine in both directions (a full search at the
// coarsest level, then 3DRS-style candidates: the coarser level's vectors, the neighbours', the previous pair's, small
// random updates and a local refinement, subpixel at the finest), then a per-pixel field picked from the nearby blocks'
// vectors by how well each matches there. Per frame shown, only a warp: each pixel follows both fields back to where
// it came from (a fixed-point iteration), checks them against each other (forward against backward: where they
// disagree, something was covered or uncovered, and that pixel is taken from the one frame that has it), weighs the
// two by how well their ends match, and falls back to the nearer frame where nothing matches or the pair is a cut.
globalThis.MNSmoothEngine = globalThis.MNSmoothEngine || (() => {
  const common = `
@vertex fn full(@builtin(vertex_index) i: u32) -> @builtin(position) vec4f {
  let p = vec2f(f32((i << 1u) & 2u), f32(i & 2u));
  return vec4f(p * 2.0 - 1.0, 0.0, 1.0);
}`;

  // Luma, box-averaged down by scale: from the RGB frame for the finest level, from the level below for the rest.
  const lumaCode = common + `
struct LP { scale: u32, fromRGB: u32, _a: u32, _b: u32 };
@group(0) @binding(0) var<uniform> lp: LP;
@group(0) @binding(1) var src: texture_2d<f32>;
@fragment fn luma(@builtin(position) pos: vec4f) -> @location(0) vec4f {
  let s = i32(lp.scale);
  let o = vec2i(pos.xy) * s;
  let hi = vec2i(textureDimensions(src)) - 1;
  var acc = 0.0;
  for (var y = 0; y < s; y++) {
    for (var x = 0; x < s; x++) {
      let c = textureLoad(src, min(o + vec2i(x, y), hi), 0);
      acc += select(c.r, dot(c.rgb, vec3f(0.2126, 0.7152, 0.0722)), lp.fromRGB == 1u);
    }
  }
  return vec4f(acc / f32(s * s), 0.0, 0.0, 1.0);
}`;

  const searchCode = `
struct MP {
  size: vec2i, blocks: vec2i,
  coarseBlocks: vec2i, flags: u32, seed: u32,
  lambda: f32, radius: i32, tempPen: f32, updPen: f32,
  zeroPen: f32, _a: f32, _b: f32, _c: f32,
};
@group(0) @binding(0) var<uniform> mp: MP;
@group(0) @binding(1) var cur: texture_2d<f32>;
@group(0) @binding(2) var other: texture_2d<f32>;
@group(0) @binding(3) var<storage, read> coarse: array<vec4f>;
@group(0) @binding(4) var<storage, read> prev: array<vec4f>;
@group(0) @binding(5) var<storage, read> temporal: array<vec4f>;
@group(0) @binding(6) var<storage, read_write> outField: array<vec4f>;
@group(0) @binding(7) var lin: sampler;
@group(0) @binding(8) var<storage, read_write> stats: array<atomic<u32>, 4>;

const HAS_COARSE = 1u;
const HAS_PREV = 2u;
const HAS_TEMPORAL = 4u;
const FULL = 8u;
const SUBPEL = 16u;
const STATS = 32u;

// One workgroup per 8x8 block, 64 threads: each candidate's cost is summed by 8 threads, a row each, 8 candidates at a
// time. Kept small so many blocks run at once.
var<workgroup> wCur: array<f32, 64>;
var<workgroup> wCands: array<vec2f, 16>;
var<workgroup> wPen: array<f32, 16>;
var<workgroup> wPart: array<f32, 64>;
var<workgroup> wBest: vec2f;
var<workgroup> wBestCost: f32;
var<workgroup> wBestSad: f32;
var<workgroup> wStill: f32;
var<workgroup> wMean: vec2f;
var<private> origin: vec2i;

fn hash(x: u32) -> u32 {
  var h = x * 747796405u + 2891336453u;
  h = ((h >> ((h >> 28u) + 4u)) ^ h) * 277803737u;
  return (h >> 22u) ^ h;
}

fn rowSad(row: i32, v: vec2f) -> f32 {
  var s = 0.0;
  let r = round(v);
  if (all(r == v)) {
    let hi = mp.size - 1;
    let vi = vec2i(r);
    for (var x = 0; x < 8; x++) {
      let q = clamp(origin + vec2i(x, row) + vi, vec2i(0), hi);
      s += abs(wCur[row * 8 + x] - textureLoad(other, q, 0).r);
    }
  } else {
    let inv = 1.0 / vec2f(mp.size);
    for (var x = 0; x < 8; x++) {
      let uv = (vec2f(origin + vec2i(x, row)) + 0.5 + v) * inv;
      s += abs(wCur[row * 8 + x] - textureSampleLevel(other, lin, uv, 0.0).r);
    }
  }
  return s;
}

fn blockSad(v: vec2f) -> f32 {
  var s = 0.0;
  for (var row = 0; row < 8; row++) { s += rowSad(row, v); }
  return s * (1.0 / 64.0);
}

fn penalised(sad: f32, v: vec2f, pen: f32) -> f32 {
  let d = abs(v - wMean);
  return sad + mp.lambda * (d.x + d.y) + pen;
}

// Candidates 0..<n (n <= 16) costed, the best of them and of the best so far kept. The zero vector's plain cost is
// remembered when it is candidate 0 and first is set.
fn evaluate(lid: u32, n: u32, first: bool) {
  let c = lid / 8u;
  let row = i32(lid % 8u);
  let rounds = (n + 7u) / 8u;
  for (var r = 0u; r < rounds; r++) {
    let k = r * 8u + c;
    var s = 0.0;
    if (k < n) { s = rowSad(row, wCands[k]); }
    wPart[lid] = s;
    workgroupBarrier();
    if (lid == 0u) {
      for (var j = 0u; j < 8u; j++) {
        let kk = r * 8u + j;
        if (kk < n) {
          var total = 0.0;
          for (var i = 0u; i < 8u; i++) { total += wPart[j * 8u + i]; }
          let sad = total * (1.0 / 64.0);
          if (first && kk == 0u) { wStill = sad; }
          let cst = penalised(sad, wCands[kk], wPen[kk]);
          if (cst < wBestCost) { wBestCost = cst; wBest = wCands[kk]; wBestSad = sad; }
        }
      }
    }
    workgroupBarrier();
  }
}

fn prevAt(b: vec2i) -> vec2f {
  let c = clamp(b, vec2i(0), mp.blocks - 1);
  return prev[c.y * mp.blocks.x + c.x].xy;
}
fn temporalAt(b: vec2i) -> vec2f {
  let c = clamp(b, vec2i(0), mp.blocks - 1);
  return temporal[c.y * mp.blocks.x + c.x].xy;
}
fn coarseAt(b: vec2i) -> vec2f {
  let c = clamp(clamp(b, vec2i(0), mp.blocks - 1) / 2, vec2i(0), mp.coarseBlocks - 1);
  return coarse[c.y * mp.coarseBlocks.x + c.x].xy * 2.0;
}

@compute @workgroup_size(64) fn search(@builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_index) lid: u32) {
  let b = vec2i(wid.xy);
  origin = b * 8;
  let hi = mp.size - 1;
  wCur[lid] = textureLoad(cur, clamp(origin + vec2i(i32(lid % 8u), i32(lid / 8u)), vec2i(0), hi), 0).r;
  let hasPrev = (mp.flags & HAS_PREV) != 0u;
  let hasCoarse = (mp.flags & HAS_COARSE) != 0u;
  let hasTemporal = (mp.flags & HAS_TEMPORAL) != 0u;
  let subpel = (mp.flags & SUBPEL) != 0u;
  let offs = array<vec2i, 4>(vec2i(-1, 0), vec2i(1, 0), vec2i(0, -1), vec2i(0, 1));

  // The candidates, each read by a thread of its own: zero; the neighbours' (from the last pass, else the coarser
  // level); the coarser level's here and around; the last pass's here; the previous pair's here.
  // Slots: 0 zero, 1-4 neighbours, 5-9 coarse, 10 previous pass, 11 temporal.
  if (lid < 12u) {
    var v = vec2f(0.0);
    var ok = lid == 0u;
    if (lid >= 1u && lid <= 4u) {
      ok = hasPrev || hasCoarse;
      if (hasPrev) { v = prevAt(b + offs[lid - 1u]); } else if (hasCoarse) { v = coarseAt(b + offs[lid - 1u] * 2); }
    } else if (lid == 5u) {
      ok = hasCoarse;
      if (ok) { v = coarseAt(b); }
    } else if (lid >= 6u && lid <= 9u) {
      ok = hasCoarse;
      if (ok) { v = coarseAt(b + offs[lid - 6u] * 2); }
    } else if (lid == 10u) {
      ok = hasPrev;
      if (ok) { v = prevAt(b); }
    } else if (lid == 11u) {
      ok = hasTemporal;
      if (ok) { v = temporalAt(b); }
    }
    if (!subpel) { v = round(v); }
    // A missing candidate repeats zero: costed again, never better.
    wCands[lid] = select(vec2f(0.0), v, ok);
    // Standing still costs a little more than following the neighbours (SVP's pzero over pnbour): on plain ground
    // moving with the camera, zero matches as well and would hold it back.
    wPen[lid] = select(select(0.0, mp.tempPen, lid == 11u), mp.zeroPen, lid == 0u);
  }
  workgroupBarrier();
  if (lid == 0u) {
    wMean = (wCands[1] + wCands[2] + wCands[3] + wCands[4]) * 0.25;
    wBest = vec2f(0.0);
    wBestCost = 1e9;
    wBestSad = 1e9;
  }
  workgroupBarrier();
  evaluate(lid, 12u, true);

  // At the coarsest level, every vector within the radius: each thread its own few, then the best of all.
  if ((mp.flags & FULL) != 0u) {
    let r = mp.radius;
    let side = u32(2 * r + 1);
    let total = side * side;
    var myBest = vec2f(0.0);
    var myCost = 1e9;
    var mySad = 1e9;
    for (var k = lid; k < total; k += 64u) {
      let v = vec2f(f32(i32(k % side) - r), f32(i32(k / side) - r));
      let sad = blockSad(v);
      let cst = penalised(sad, v, 0.0);
      if (cst < myCost) { myCost = cst; myBest = v; mySad = sad; }
    }
    wPart[lid] = myCost;
    workgroupBarrier();
    if (lid == 0u) {
      var bi = 0u;
      for (var k = 1u; k < 64u; k++) { if (wPart[k] < wPart[bi]) { bi = k; } }
      wCands[0] = vec2f(f32(bi));
    }
    workgroupBarrier();
    if (lid == u32(wCands[0].x)) {
      if (myCost < wBestCost) { wBestCost = myCost; wBest = myBest; wBestSad = mySad; }
    }
    workgroupBarrier();
  }

  // Random updates a few pixels off the best, and its whole-pixel neighbours; then those neighbours once more.
  let ups = array<vec2f, 8>(vec2f(2.0, 0.0), vec2f(-2.0, 0.0), vec2f(0.0, 2.0), vec2f(0.0, -2.0),
                            vec2f(3.0, 1.0), vec2f(-3.0, -1.0), vec2f(1.0, -3.0), vec2f(-1.0, 3.0));
  for (var pass_ = 0; pass_ < 2; pass_++) {
    if (lid < 10u) {
      let centre = round(wBest);
      if (lid < 8u) {
        let k = lid + select(0u, 1u, lid >= 4u);
        wCands[lid] = centre + vec2f(f32(i32(k % 3u) - 1), f32(i32(k / 3u) - 1));
        wPen[lid] = 0.0;
      } else {
        let seed = hash(u32(b.x) * 7919u + u32(b.y) * 104729u + mp.seed + u32(pass_) * 31u);
        wCands[lid] = centre + ups[(seed >> ((lid - 8u) * 3u)) & 7u];
        wPen[lid] = mp.updPen;
      }
    }
    workgroupBarrier();
    evaluate(lid, select(8u, 10u, pass_ == 0), false);
  }
  if (subpel) {
    for (var k = 0; k < 2; k++) {
      let step = select(0.25, 0.5, k == 0);
      if (lid < 8u) {
        let j = lid + select(0u, 1u, lid >= 4u);
        wCands[lid] = wBest + vec2f(f32(i32(j % 3u) - 1), f32(i32(j / 3u) - 1)) * step;
        wPen[lid] = 0.0;
      }
      workgroupBarrier();
      evaluate(lid, 8u, false);
    }
  }

  if (lid == 0u) {
    outField[b.y * mp.blocks.x + b.x] = vec4f(wBest, wBestSad, wStill);
    if ((mp.flags & STATS) != 0u) {
      atomicAdd(&stats[0], u32(wBestSad * 4096.0));
      atomicAdd(&stats[1], u32(wStill * 4096.0));
      atomicAdd(&stats[2], 1u);
      if (wBestSad > 0.06) { atomicAdd(&stats[3], 1u); }
    }
  }
}`;

  // Per pixel of the finest level: of the vectors of the 3x3 blocks around it, the one that matches best on a 3x3
  // patch there, kept close to the blocks' smooth field. Both directions at once: forward on A's grid, backward on B's.
  const denseCode = `
struct DP { size: vec2i, blocks: vec2i, scale: f32, lambda: f32, _a: f32, _b: f32 };
@group(0) @binding(0) var<uniform> dp: DP;
@group(0) @binding(1) var lumA: texture_2d<f32>;
@group(0) @binding(2) var lumB: texture_2d<f32>;
@group(0) @binding(3) var<storage, read> fwd: array<vec4f>;
@group(0) @binding(4) var<storage, read> bwd: array<vec4f>;
@group(0) @binding(5) var dense: texture_storage_2d<rgba16float, write>;
@group(0) @binding(6) var lin: sampler;

fn fAt(b: vec2i) -> vec2f { let c = clamp(b, vec2i(0), dp.blocks - 1); return fwd[c.y * dp.blocks.x + c.x].xy; }
fn bAt(b: vec2i) -> vec2f { let c = clamp(b, vec2i(0), dp.blocks - 1); return bwd[c.y * dp.blocks.x + c.x].xy; }

fn patchCost(cur: texture_2d<f32>, other: texture_2d<f32>, p: vec2i, v: vec2f) -> f32 {
  let inv = 1.0 / vec2f(dp.size);
  let hi = dp.size - 1;
  var s = 0.0;
  for (var dy = -1; dy <= 1; dy++) {
    for (var dx = -1; dx <= 1; dx++) {
      let q = clamp(p + vec2i(dx, dy), vec2i(0), hi);
      let a = textureLoad(cur, q, 0).r;
      let r = textureSampleLevel(other, lin, (vec2f(q) + 0.5 + v) * inv, 0.0).r;
      s += abs(a - r);
    }
  }
  return s * (1.0 / 9.0);
}

@compute @workgroup_size(8, 8) fn densify(@builtin(global_invocation_id) id: vec3u) {
  let p = vec2i(id.xy);
  if (any(p >= dp.size)) { return; }
  // The blocks' field, bilinear between block centres.
  let g = (vec2f(p) + 0.5) / 8.0 - 0.5;
  let g0 = vec2i(floor(g));
  let f = g - floor(g);
  let sf = mix(mix(fAt(g0), fAt(g0 + vec2i(1, 0)), f.x), mix(fAt(g0 + vec2i(0, 1)), fAt(g0 + vec2i(1, 1)), f.x), f.y);
  let sb = mix(mix(bAt(g0), bAt(g0 + vec2i(1, 0)), f.x), mix(bAt(g0 + vec2i(0, 1)), bAt(g0 + vec2i(1, 1)), f.x), f.y);
  let b = p / 8;
  var bestF = sf;
  var costF = patchCost(lumA, lumB, p, sf);
  var bestB = sb;
  var costB = patchCost(lumB, lumA, p, sb);
  for (var dy = -1; dy <= 1; dy++) {
    for (var dx = -1; dx <= 1; dx++) {
      let vf = fAt(b + vec2i(dx, dy));
      let cf = patchCost(lumA, lumB, p, vf) + dp.lambda * length(vf - sf);
      if (cf < costF) { costF = cf; bestF = vf; }
      let vb = bAt(b + vec2i(dx, dy));
      let cb = patchCost(lumB, lumA, p, vb) + dp.lambda * length(vb - sb);
      if (cb < costB) { costB = cb; bestB = vb; }
    }
  }
  textureStore(dense, p, vec4f(bestF * dp.scale, bestB * dp.scale));
}`;

  // How far each block of the finest level can be trusted, both directions, smoothed over the blocks around it: a good
  // match, and a vector the other direction's field agrees with where it lands. Low where motion is too fast, blurred
  // or not rigid to follow; there the drawing shows the nearer frame instead, area by area rather than pixel by pixel.
  const confCode = `
struct CP { blocks: vec2i, sadLo: f32, sadHi: f32, conLo: f32, conHi: f32, tex0: f32, tex1: f32 };
@group(0) @binding(0) var<uniform> cp: CP;
@group(0) @binding(5) var lumA: texture_2d<f32>;
@group(0) @binding(6) var lumB: texture_2d<f32>;
@group(0) @binding(1) var<storage, read> fwd: array<vec4f>;
@group(0) @binding(2) var<storage, read> bwd: array<vec4f>;
@group(0) @binding(3) var conf: texture_storage_2d<rgba16float, write>;
@group(0) @binding(4) var<storage, read_write> counts: array<atomic<u32>, 8>;

fn fAt(b: vec2i) -> vec4f { let c = clamp(b, vec2i(0), cp.blocks - 1); return fwd[c.y * cp.blocks.x + c.x]; }
fn bAt(b: vec2i) -> vec4f { let c = clamp(b, vec2i(0), cp.blocks - 1); return bwd[c.y * cp.blocks.x + c.x]; }
fn landing(b: vec2i, v: vec2f) -> vec2i { return vec2i(floor((vec2f(b) * 8.0 + 4.0 + v) / 8.0)); }
// Whether a block's centre, moved by v, lands inside the frame (a block's width from its edges): leaving it, there's
// nothing on the other side to check against, and nothing doubtful either.
fn inside(b: vec2i, v: vec2f) -> bool {
  let x = vec2f(b) * 8.0 + 4.0 + v;
  return all(x >= vec2f(8.0)) && all(x < vec2f(cp.blocks) * 8.0 - 8.0);
}
// How much detail a block has (mean luma step between neighbours): on a plain surface (wet sand, sky) any vector
// near the truth draws the same, so its vectors disagreeing says nothing.
fn detail(lum: texture_2d<f32>, b: vec2i) -> f32 {
  let hi = vec2i(textureDimensions(lum)) - 2;
  var s = 0.0;
  for (var y = 0; y < 8; y += 2) {
    for (var x = 0; x < 8; x += 2) {
      let q = min(b * 8 + vec2i(x, y), hi);
      let c = textureLoad(lum, q, 0).r;
      s += abs(textureLoad(lum, q + vec2i(1, 0), 0).r - c) + abs(textureLoad(lum, q + vec2i(0, 1), 0).r - c);
    }
  }
  return s / 32.0;
}
fn trust(sad: f32, v: vec2f, back: vec2f, judged: bool) -> f32 {
  let len = length(v);
  let off = select(0.0, length(v + back), judged);
  return (1.0 - smoothstep(cp.sadLo, cp.sadHi, sad)) * (1.0 - smoothstep(cp.conLo + 0.1 * len, cp.conHi + 0.25 * len, off));
}

@compute @workgroup_size(8, 8) fn confidence(@builtin(global_invocation_id) id: vec3u) {
  let b = vec2i(id.xy);
  if (any(b >= cp.blocks)) { return; }
  var sf = 0.0;
  var sb = 0.0;
  for (var dy = -1; dy <= 1; dy++) {
    for (var dx = -1; dx <= 1; dx++) {
      let q = clamp(b + vec2i(dx, dy), vec2i(0), cp.blocks - 1);
      let f = fAt(q);
      sf += trust(f.z, f.xy, bAt(landing(q, f.xy)).xy, inside(q, f.xy) && detail(lumA, q) > cp.tex0);
      let k = bAt(q);
      sb += trust(k.z, k.xy, fAt(landing(q, k.xy)).xy, inside(q, k.xy) && detail(lumB, q) > cp.tex0);
    }
  }
  textureStore(conf, b, vec4f(sf / 9.0, sb / 9.0, 0.0, 1.0));
  // Blocks neither direction can be trusted in, for the pair's share of them.
  if (max(sf, sb) / 9.0 < 0.4) { atomicAdd(&counts[4], 1u); }
  atomicAdd(&counts[5], 1u);
}`;

  // What each frame shows that the other doesn't, per pixel of the finest level, softened over the pixels around: where
  // the forward field, followed into B, doesn't come back by B's backward field (and the other way round). Made once a
  // pair, so the drawing weighs its two directions smoothly instead of deciding pixel by pixel.
  const occCode = `
struct OP { size: vec2i, c0: f32, c1: f32 };
@group(0) @binding(0) var<uniform> op: OP;
@group(0) @binding(5) var lumA: texture_2d<f32>;
@group(0) @binding(6) var lumB: texture_2d<f32>;
@group(0) @binding(1) var dense: texture_2d<f32>;
@group(0) @binding(2) var lin: sampler;
@group(0) @binding(3) var occ: texture_storage_2d<rgba16float, write>;
@group(0) @binding(4) var<uniform> scale: vec4f;

fn field(q: vec2f) -> vec4f { return textureSampleLevel(dense, lin, q / vec2f(op.size), 0.0) / scale.x; }
fn hidden(off: f32, len: f32) -> f32 { return smoothstep(op.c0 + 0.1 * len, op.c1 + 0.2 * len, off); }
// Landing outside the frame (a few pixels from its edges): it left the picture, which isn't doubtful.
fn inside(q: vec2f) -> bool { return all(q >= vec2f(4.0)) && all(q < vec2f(op.size) - 4.0); }
// Detail around a pixel (mean luma step over a 5x5 patch): a plain surface hides nothing that shows.
fn detail(lum: texture_2d<f32>, p: vec2i) -> f32 {
  let hi = op.size - 2;
  var s = 0.0;
  for (var y = -2; y <= 2; y += 2) {
    for (var x = -2; x <= 2; x += 2) {
      let q = clamp(p + vec2i(x, y), vec2i(0), hi);
      let c = textureLoad(lum, q, 0).r;
      s += abs(textureLoad(lum, q + vec2i(1, 0), 0).r - c) + abs(textureLoad(lum, q + vec2i(0, 1), 0).r - c);
    }
  }
  return s / 18.0;
}

@compute @workgroup_size(8, 8) fn occlusion(@builtin(global_invocation_id) id: vec3u) {
  let p = vec2i(id.xy);
  if (any(p >= op.size)) { return; }
  var a = 0.0;
  var b = 0.0;
  for (var dy = -1; dy <= 1; dy++) {
    for (var dx = -1; dx <= 1; dx++) {
      let q = vec2f(clamp(p + vec2i(dx, dy), vec2i(0), op.size - 1)) + 0.5;
      let here = field(q);
      a += select(0.0, hidden(length(here.xy + field(q + here.xy).zw), length(here.xy)), inside(q + here.xy));
      b += select(0.0, hidden(length(here.zw + field(q + here.zw).xy), length(here.zw)), inside(q + here.zw));
    }
  }
  textureStore(occ, p, vec4f(a / 9.0, b / 9.0, 0.0, 1.0));
}`;

  // The motion of each block of the frame at moment t itself (bilateral: what A shows a t-share of the way back along it
  // matches what B shows the rest of the way on), picked from the pair's forward and backward vectors around and
  // refined to a quarter pixel. Made for each moment drawn: cheap, and what keeps edges whole.
  const strengthCode = `
// How much of the way between the two frames this pair is drawn at: all of it, less for a cut, a pair that mostly
// matches badly, or one with too much that can't be followed (fast, blurred, not rigid). Less, and moments near
// either frame are drawn as that frame, the rest squeezed toward it: still one whole picture, never two blended.
fn strength(st: Strength, n: f32, sumMatched: f32, bad: f32, lost: f32, blocks: f32) -> f32 {
  let k = max(max(smoothstep(st.cutLo, st.cutHi, sumMatched / 4096.0 / max(n, 1.0)), smoothstep(st.hard0, st.hard1, bad / max(n, 1.0))),
              smoothstep(st.lost0, st.lost1, lost / max(blocks, 1.0)));
  return 1.0 - k;
}
// Only a cut, at once (the rest of a pair's strength comes in smoothed from the page, frame to frame).
fn cutStrength(st: Strength, n: f32, sumMatched: f32) -> f32 {
  return 1.0 - smoothstep(st.cutLo, st.cutHi, sumMatched / 4096.0 / max(n, 1.0));
}
fn squeezed(t: f32, s: f32) -> f32 { return select(1.0 - (1.0 - t) * s, t * s, t < 0.5); }
struct Strength { cutLo: f32, cutHi: f32, hard0: f32, hard1: f32, lost0: f32, lost1: f32, _a: f32, _b: f32 };
`;

  const bilateralCode = strengthCode + `
struct BP { size: vec2i, blocks: vec2i, t: f32, lambda: f32, stride: i32, power: f32, grid: vec2i, _c: vec2i, st: Strength };
@group(0) @binding(0) var<uniform> bp: BP;
@group(0) @binding(1) var lumA: texture_2d<f32>;
@group(0) @binding(2) var lumB: texture_2d<f32>;
@group(0) @binding(3) var<storage, read> fwd: array<vec4f>;
@group(0) @binding(4) var<storage, read> bwd: array<vec4f>;
@group(0) @binding(5) var<storage, read_write> mid: array<vec4f>;
@group(0) @binding(6) var lin: sampler;
@group(0) @binding(7) var<storage, read> stats: array<u32, 8>;

var<workgroup> wCands: array<vec2f, 16>;
var<workgroup> wPart: array<f32, 64>;
var<workgroup> wBest: vec2f;
var<workgroup> wBestCost: f32;
var<workgroup> wBestSad: f32;
var<workgroup> wMean: vec2f;
var<private> origin: vec2i;
var<private> tt: f32;

// The search's fields, on its grid of 8-pixel blocks.
fn fAt(b: vec2i) -> vec2f { let c = clamp(b, vec2i(0), bp.blocks - 1); return fwd[c.y * bp.blocks.x + c.x].xy; }
fn bAt(b: vec2i) -> vec2f { let c = clamp(b, vec2i(0), bp.blocks - 1); return bwd[c.y * bp.blocks.x + c.x].xy; }

fn rowCost(row: i32, v: vec2f) -> f32 {
  let inv = 1.0 / vec2f(bp.size);
  var s = 0.0;
  for (var x = 0; x < 8; x++) {
    let c = vec2f(origin + vec2i(x, row)) + 0.5;
    let a = textureSampleLevel(lumA, lin, (c - tt * v) * inv, 0.0).r;
    let b = textureSampleLevel(lumB, lin, (c + (1.0 - tt) * v) * inv, 0.0).r;
    s += abs(a - b);
  }
  return s;
}

fn evaluate(lid: u32, n: u32) {
  let c = lid / 8u;
  let row = i32(lid % 8u);
  let rounds = (n + 7u) / 8u;
  for (var r = 0u; r < rounds; r++) {
    let k = r * 8u + c;
    var s = 0.0;
    if (k < n) { s = rowCost(row, wCands[k]); }
    wPart[lid] = s;
    workgroupBarrier();
    if (lid == 0u) {
      for (var j = 0u; j < 8u; j++) {
        let kk = r * 8u + j;
        if (kk < n) {
          var total = 0.0;
          for (var i = 0u; i < 8u; i++) { total += wPart[j * 8u + i]; }
          let sad = total * (1.0 / 64.0);
          let d = abs(wCands[kk] - wMean);
          let cst = sad + bp.lambda * (d.x + d.y);
          if (cst < wBestCost) { wBestCost = cst; wBest = wCands[kk]; wBestSad = sad; }
        }
      }
    }
    workgroupBarrier();
  }
}

// One 8x8 block every stride pixels (overlapping when the stride is less), on a grid of its own.
@compute @workgroup_size(64) fn bilateral(@builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_index) lid: u32) {
  let m = vec2i(wid.xy);
  let centre = m * bp.stride + bp.stride / 2;
  origin = centre - 4;
  // The search's block under this one's centre.
  let b = centre / 8;
  tt = squeezed(bp.t, bp.power * cutStrength(bp.st, f32(stats[2]), f32(stats[0])));
  let t = tt;
  let offs = array<vec2i, 5>(vec2i(0, 0), vec2i(-1, 0), vec2i(1, 0), vec2i(0, -1), vec2i(0, 1));
  if (lid < 16u) {
    var v = vec2f(0.0);
    if (lid < 5u) {
      v = fAt(b + offs[lid]);
    } else if (lid < 10u) {
      v = -bAt(b + offs[lid - 5u]);
    } else if (lid == 10u || lid == 12u) {
      // The block of A that reaches here by t, following the forward field back (once, twice).
      var u = fAt(b);
      u = fAt(b - vec2i(round(t * u / 8.0)));
      if (lid == 12u) { u = fAt(b - vec2i(round(t * u / 8.0))); }
      v = u;
    } else if (lid == 11u || lid == 13u) {
      // The block of B that reaches here back from 1, following the backward field.
      var w = bAt(b);
      w = bAt(b - vec2i(round((1.0 - t) * w / 8.0)));
      if (lid == 13u) { w = bAt(b - vec2i(round((1.0 - t) * w / 8.0))); }
      v = -w;
    } else if (lid == 15u) {
      v = (fAt(b) - bAt(b)) * 0.5;
    }
    wCands[lid] = v;
  }
  workgroupBarrier();
  if (lid == 0u) {
    wMean = (wCands[0] + wCands[5]) * 0.5;
    wBest = vec2f(0.0);
    wBestCost = 1e9;
    wBestSad = 1e9;
  }
  workgroupBarrier();
  evaluate(lid, 16u);
  for (var k = 0; k < 3; k++) {
    let step = select(select(0.25, 0.5, k == 1), 1.0, k == 0);
    if (lid < 8u) {
      let j = lid + select(0u, 1u, lid >= 4u);
      wCands[lid] = wBest + vec2f(f32(i32(j % 3u) - 1), f32(i32(j / 3u) - 1)) * step;
    }
    workgroupBarrier();
    evaluate(lid, 8u);
  }
  if (lid == 0u) { mid[m.y * bp.grid.x + m.x] = vec4f(wBest, wBestSad, 0.0); }
}`;

  // The frame for moment t drawn from those blocks' motion, overlapped (OBMC): each pixel the blend of what its four
  // nearest blocks' vectors show there, weighted by nearness and by how well each vector's two ends match. Smooth from
  // pixel to pixel, so edges never tear; where the blocks match badly, the nearer frame instead.
  const obmcCode = common + strengthCode + `
struct OB {
  size: vec2f, t: f32, gamma: f32,
  scale: f32, sadLo: f32, sadHi: f32, sigma: f32,
  out: vec2f, cutLo: f32, cutHi: f32,
  hard0: f32, hard1: f32, view: f32, stride: f32,
  blocks: vec2i, trust0: f32, trust1: f32,
  st: Strength,
  px0: f32, px1: f32, col0: f32, col1: f32,
  nearBias: f32, power: f32, flow0: f32, flow1: f32,
  reach: f32, lostSad0: f32, lostSad1: f32, cell: f32,
  bicubic: f32, _y: f32, _z: f32, _zz: f32,
};
@group(0) @binding(0) var<uniform> ob: OB;
@group(0) @binding(1) var frameA: texture_2d<f32>;
@group(0) @binding(2) var frameB: texture_2d<f32>;
@group(0) @binding(3) var lumA: texture_2d<f32>;
@group(0) @binding(4) var lumB: texture_2d<f32>;
@group(0) @binding(5) var lin: sampler;
@group(0) @binding(6) var<storage, read> mid: array<vec4f>;
@group(0) @binding(7) var<storage, read> stats: array<u32, 8>;
@group(0) @binding(8) var conf: texture_2d<f32>;
@group(0) @binding(9) var occ: texture_2d<f32>;
@group(0) @binding(10) var choice: texture_2d<f32>;

fn A(p: vec2f) -> vec3f { return textureSampleLevel(frameA, lin, p / ob.size, 0.0).rgb; }
fn B(p: vec2f) -> vec3f { return textureSampleLevel(frameB, lin, p / ob.size, 0.0).rgb; }
fn LA(p: vec2f) -> f32 { return textureSampleLevel(lumA, lin, p / ob.size, 0.0).r; }
fn LB(p: vec2f) -> f32 { return textureSampleLevel(lumB, lin, p / ob.size, 0.0).r; }
fn blockAt(b: vec2i) -> vec4f { let c = clamp(b, vec2i(0), ob.blocks - 1); return mid[c.y * ob.blocks.x + c.x]; }
fn encode(l: vec3f) -> vec3f { return select(1.055 * pow(l, vec3f(1.0 / 2.4)) - 0.055, l * 12.92, l < vec3f(0.0031308)); }
fn shown(c: vec3f) -> vec4f {
  if (ob.gamma > 0.5) { return vec4f(encode(pow(clamp(c, vec3f(0.0), vec3f(1.0)), vec3f(1.961))), 1.0); }
  return vec4f(c, 1.0);
}

// A frame's colour at p through Catmull-Rom, in five bilinear taps (its corners dropped): as sharp as the frame at any
// fraction of a pixel, where bilinear blurs by how far between pixels p falls and the picture breathes from frame to
// frame.
fn sharp(tex: texture_2d<f32>, p: vec2f) -> vec3f {
  let size = ob.size;
  if (ob.bicubic < 0.5) { return textureSampleLevel(tex, lin, p / size, 0.0).rgb; }
  let p1 = floor(p - 0.5) + 0.5;
  let f = p - p1;
  let w0 = f * (-0.5 + f * (1.0 - 0.5 * f));
  let w1 = 1.0 + f * f * (-2.5 + 1.5 * f);
  let w2 = f * (0.5 + f * (2.0 - 1.5 * f));
  let w3 = f * f * (-0.5 + 0.5 * f);
  let w12 = w1 + w2;
  let p12 = (p1 + w2 / w12) / size;
  let p0 = (p1 - 1.0) / size;
  let p3 = (p1 + 2.0) / size;
  let c = textureSampleLevel(tex, lin, vec2f(p12.x, p0.y), 0.0).rgb * (w12.x * w0.y)
        + textureSampleLevel(tex, lin, vec2f(p0.x, p12.y), 0.0).rgb * (w0.x * w12.y)
        + textureSampleLevel(tex, lin, p12, 0.0).rgb * (w12.x * w12.y)
        + textureSampleLevel(tex, lin, vec2f(p3.x, p12.y), 0.0).rgb * (w3.x * w12.y)
        + textureSampleLevel(tex, lin, vec2f(p12.x, p3.y), 0.0).rgb * (w12.x * w3.y);
  let total = w12.x * w0.y + w0.x * w12.y + w12.x * w12.y + w3.x * w12.y + w12.x * w3.y;
  return clamp(c / total, vec3f(0.0), vec3f(1.0));
}

// What one vector shows at p for moment t: the two frames' ends, mostly the nearer one's (toB), and only the nearer
// one's where their colours plainly differ (a part this vector doesn't carry, often one luma can't tell from what's
// around it), so nothing shows through at part strength.
fn predict(p: vec2f, v: vec2f, t: f32, toB: f32) -> vec3f {
  let pa = p - t * v;
  let pb = p + (1.0 - t) * v;
  let ca = sharp(frameA, pa);
  let cb = sharp(frameB, pb);
  // Covered and uncovered: A's end shows something B no longer has (it's being covered: only A has it), or B's end
  // something A didn't have yet (being uncovered: only B has it). The end the other frame lacks is the true one there.
  let onlyA = textureSampleLevel(occ, lin, pa / ob.size, 0.0).x;
  let onlyB = textureSampleLevel(occ, lin, pb / ob.size, 0.0).y;
  var wa = (1.0 - toB) * (1.0 - onlyB) + onlyA * (1.0 - onlyB);
  var wb = toB * (1.0 - onlyA) + onlyB * (1.0 - onlyA);
  let both = min(onlyA, onlyB);
  let near = select(cb, ca, t < 0.5);
  var c = (ca * wa + cb * wb) / max(wa + wb, 0.0001);
  c = mix(c, near, both);
  // Neither hidden yet colours plainly apart (a small part this vector doesn't carry, often one luma can't tell from
  // what's around it): the nearer frame's end alone, so nothing shows through at part strength.
  let dc = abs(ca - cb);
  let apart = smoothstep(ob.col0, ob.col1, max(dc.r, max(dc.g, dc.b))) * (1.0 - max(onlyA, onlyB));
  return mix(c, near, apart);
}

// How well one vector's two ends match around p, in colour at full size (a small cross): picks one vector per pixel
// where the blocks around disagree, so edges get one picture, not several laid over each other.
fn mismatch(p: vec2f, v: vec2f, t: f32) -> f32 {
  let pa = p - t * v;
  let pb = p + (1.0 - t) * v;
  // Wide enough that neighbouring pixels judge nearly the same patch and pick alike: no shredded edges.
  var s = 0.0;
  let offs = array<vec2f, 5>(vec2f(0.0), vec2f(4.0, 4.0), vec2f(-4.0, 4.0), vec2f(4.0, -4.0), vec2f(-4.0, -4.0));
  for (var i = 0; i < 5; i++) {
    let d = abs(A(pa + offs[i] * ob.reach) - B(pb + offs[i] * ob.reach));
    s += d.r + d.g + d.b;
  }
  return s / 15.0;
}

// What a spot of the picture needs: the pair's moment, the moment here (less of the way where no vector matches at all,
// a fast blurred limb), the four blocks' vectors blended by nearness and how much they agree.
struct Here { whole: f32, t: f32, vbar: vec2f, even: f32, sad: f32, g0: vec2i, f: vec2f };
fn here(p: vec2f) -> Here {
  var h: Here;
  // Both passes bind the same set (the drawing adds the edges' choice): touched here so each pipeline's layout has it.
  let bound = f32(textureDimensions(lumA).x + textureDimensions(lumB).x + textureDimensions(conf).x + textureDimensions(occ).x);
  // How much of the way between the frames is drawn: the setting's share (like a TV's de-judder level), smoothed from
  // pair to pair by the page, and none of it across a cut.
  h.whole = squeezed(ob.t, ob.power * cutStrength(ob.st, f32(stats[2]), f32(stats[0])));
  let g = p / ob.scale / ob.stride - 0.5;
  h.g0 = vec2i(floor(g));
  h.f = g - floor(g);
  var vectors: array<vec2f, 4>;
  var nears: array<f32, 4>;
  h.vbar = vec2f(0.0);
  h.sad = 0.0;
  for (var i = 0; i < 4; i++) {
    let o = vec2i(i & 1, i >> 1);
    let blk = blockAt(h.g0 + o);
    nears[i] = select(1.0 - h.f.x, h.f.x, o.x == 1) * select(1.0 - h.f.y, h.f.y, o.y == 1);
    vectors[i] = blk.xy;
    h.vbar += nears[i] * blk.xy;
    h.sad += nears[i] * blk.z;
  }
  var spread = 0.0;
  for (var i = 0; i < 4; i++) {
    if (nears[i] > 0.01) { spread = max(spread, length(vectors[i] - h.vbar)); }
  }
  h.even = 1.0 - smoothstep(ob.flow0, ob.flow1, spread);
  // One moment for the picture, but where no vector matches at all, less of the way there: edges that merely cover or
  // uncover something keep the picture's moment, so they don't lag behind their object.
  h.t = squeezed(h.whole, 1.0 - smoothstep(ob.lostSad0, ob.lostSad1, h.sad)) + 0.0 * bound;
  return h;
}

// Where the four blocks' vectors disagree (an edge between things moving apart), the one whose ends match best in
// full-size colour, a little in favour of the nearer blocks. Made on a coarser grid of its own (a few pixels a cell)
// in a pass before the drawing: it's the costly part, and neighbouring pixels pick alike anyway.
@fragment fn choose(@builtin(position) pos: vec4f) -> @location(0) vec4f {
  let p = (floor(pos.xy) + 0.5) * ob.cell;
  let h = here(p);
  if (h.even >= 0.999 || h.t <= 0.001 || (h.t >= 0.999 && h.t <= 1.001)) { return vec4f(h.vbar, 0.0, 1.0); }
  var best = h.vbar;
  var bestCost = mismatch(p, h.vbar * ob.scale, h.t) + 0.004;
  for (var i = 0; i < 4; i++) {
    let o = vec2i(i & 1, i >> 1);
    let near = select(1.0 - h.f.x, h.f.x, o.x == 1) * select(1.0 - h.f.y, h.f.y, o.y == 1);
    if (near < 0.01) { continue; }
    let v = blockAt(h.g0 + o).xy;
    // A block moving with the blend already costed adds nothing.
    if (length(v - h.vbar) < 0.25) { continue; }
    let cost = mismatch(p, v * ob.scale, h.t) + 0.01 * (1.0 - near);
    if (cost < bestCost) { bestCost = cost; best = v; }
  }
  return vec4f(best, 0.0, 1.0);
}

@fragment fn obmc(@builtin(position) pos: vec4f) -> @location(0) vec4f {
  let p = pos.xy * ob.out;
  let h = here(p);
  if (h.whole <= 0.001) { return shown(A(p)); }
  // Past 1: the next frame is late, and the motion goes on a little past B along the same vectors.
  if (h.whole >= 0.999 && h.whole <= 1.001) { return shown(B(p)); }
  if (ob.view > 0.5) {
    // Debug: red the blocks' match, green the fields disagreeing, blue what only one frame shows.
    let c = textureSampleLevel(conf, lin, p / ob.size, 0.0).xy;
    let hh = textureSampleLevel(occ, lin, p / ob.size, 0.0).xy;
    return vec4f(smoothstep(ob.sadLo, ob.sadHi, h.sad), 1.0 - smoothstep(ob.trust0, ob.trust1, max(c.x, c.y)), max(hh.x, hh.y), 1.0);
  }
  let t = h.t;
  if (t <= 0.001) { return shown(A(p)); }
  if (t >= 0.999 && t <= 1.001) { return shown(B(p)); }
  // Near either frame, mostly that frame alone: its grain and sharpness, not an average that pulses with the cadence.
  let toB = mix(t, smoothstep(0.25, 0.75, t), ob.nearBias);
  // Where the blocks agree (a pan, a zoom, a turning body), their blended vector carries the picture exactly, one per
  // pixel: four slightly different pictures laid over each other would blur it and make it wander.
  let flowed = predict(p, h.vbar * ob.scale, t, toB);
  if (h.even >= 0.999) { return shown(flowed); }
  let chosen = textureLoad(choice, vec2i(p / ob.cell), 0).xy;
  return shown(mix(predict(p, chosen * ob.scale, t, toB), flowed, h.even));
}`;

  // The frame for moment t between A (0) and B (1), at the frames' own size.
  const warpCode = common + `
struct WP {
  size: vec2f, t: f32, gamma: f32,
  occ: f32, sigma: f32, bad0: f32, bad1: f32,
  cutLo: f32, cutHi: f32, tol: f32, view: f32,
  scale: vec2f, trust0: f32, trust1: f32,
  hard0: f32, hard1: f32, _a: f32, _b: f32,
};
@group(0) @binding(0) var<uniform> wp: WP;
@group(0) @binding(1) var frameA: texture_2d<f32>;
@group(0) @binding(2) var frameB: texture_2d<f32>;
@group(0) @binding(3) var dense: texture_2d<f32>;
@group(0) @binding(4) var lin: sampler;
@group(0) @binding(5) var<storage, read> stats: array<u32, 4>;
@group(0) @binding(6) var conf: texture_2d<f32>;
@group(0) @binding(7) var lumA: texture_2d<f32>;
@group(0) @binding(8) var lumB: texture_2d<f32>;
@group(0) @binding(9) var occ: texture_2d<f32>;

fn LA(p: vec2f) -> f32 { return textureSampleLevel(lumA, lin, p / wp.size, 0.0).r; }
fn LB(p: vec2f) -> f32 { return textureSampleLevel(lumB, lin, p / wp.size, 0.0).r; }

fn F(p: vec2f) -> vec2f { return textureSampleLevel(dense, lin, p / wp.size, 0.0).xy; }
fn Bk(p: vec2f) -> vec2f { return textureSampleLevel(dense, lin, p / wp.size, 0.0).zw; }
fn A(p: vec2f) -> vec3f { return textureSampleLevel(frameA, lin, p / wp.size, 0.0).rgb; }
fn B(p: vec2f) -> vec3f { return textureSampleLevel(frameB, lin, p / wp.size, 0.0).rgb; }
fn encode(l: vec3f) -> vec3f { return select(1.055 * pow(l, vec3f(1.0 / 2.4)) - 0.055, l * 12.92, l < vec3f(0.0031308)); }
fn shown(c: vec3f) -> vec4f {
  if (wp.gamma > 0.5) { return vec4f(encode(pow(clamp(c, vec3f(0.0), vec3f(1.0)), vec3f(1.961))), 1.0); }
  return vec4f(c, 1.0);
}

@fragment fn warp(@builtin(position) pos: vec4f) -> @location(0) vec4f {
  // In the frames' pixels, whatever size this is drawn at.
  let p = pos.xy * wp.scale;
  let t = wp.t;
  if (t <= 0.001) { return shown(A(p)); }
  if (t >= 0.999) { return shown(B(p)); }
  let nearest = select(B(p), A(p), t < 0.5);
  let n = max(f32(stats[2]), 1.0);
  // A cut, or a pair most of which can't be followed: the nearer frame, whole.
  let cut = max(smoothstep(wp.cutLo, wp.cutHi, f32(stats[0]) / 4096.0 / n), smoothstep(wp.hard0, wp.hard1, f32(stats[3]) / n));
  if (cut >= 1.0) { return shown(nearest); }
  // Areas the search can't be trusted in: the nearer frame there, faded in over the blocks around.
  let c = textureSampleLevel(conf, lin, p / wp.size, 0.0).xy;
  let distrust = max(1.0 - smoothstep(wp.trust0, wp.trust1, max(c.x, c.y)), cut);
  if (distrust >= 1.0 && wp.view < 0.5) { return shown(nearest); }

  // Where this pixel was in A, following the forward field back; and in B, following the backward one.
  var u = F(p);
  u = F(p - t * u);
  u = F(p - t * u);
  var w = Bk(p);
  w = Bk(p - (1.0 - t) * w);
  w = Bk(p - (1.0 - t) * w);
  let aF = A(p - t * u);
  let bF = B(p + (1.0 - t) * u);
  let bB = B(p - (1.0 - t) * w);
  let aB = A(p + t * w);
  // How much of each is something the other frame doesn't show (from the pair's occlusion masks, at where each came
  // from): taken from its own frame alone there, as much as it is.
  let hf = textureSampleLevel(occ, lin, (p - t * u) / wp.size, 0.0).x;
  let hb = textureSampleLevel(occ, lin, (p - (1.0 - t) * w) / wp.size, 0.0).y;
  // How well each pair of ends matches, on the search's own smoothed luma: steadier than single pixels.
  let ef = abs(LA(p - t * u) - LB(p + (1.0 - t) * u));
  let eb = abs(LA(p + t * w) - LB(p - (1.0 - t) * w));
  let sf = mix(ef, wp.occ + 0.03 * t, hf);
  let sb = mix(eb, wp.occ + 0.03 * (1.0 - t), hb);
  let colF = mix(mix(aF, bF, t), aF, hf);
  let colB = mix(mix(aB, bB, t), bB, hb);
  let okF = hf < 0.5;
  let okB = hb < 0.5;
  let m = min(sf, sb);
  let wf = exp(-(sf - m) / wp.sigma);
  let wb = exp(-(sb - m) / wp.sigma);
  var col = (colF * wf + colB * wb) / (wf + wb);
  // Both ends of both directions something the other frame doesn't show: no telling which is in front; the nearer frame.
  let unsure = smoothstep(0.4, 0.8, min(hf, hb));
  col = mix(col, nearest, max(max(smoothstep(wp.bad0, wp.bad1, m), distrust), unsure));
  if (wp.view > 0.5) {
    // Debug: which way each pixel went (red forward only, blue backward only, green both, white the nearer frame).
    let k = max(max(smoothstep(wp.bad0, wp.bad1, m), distrust), unsure);
    return vec4f(mix(vec3f(select(0.0, 1.0, okF && !okB), select(0.0, 1.0, okF && okB), select(0.0, 1.0, okB && !okF)), vec3f(1.0), k), 1.0);
  }
  return shown(col);
}`;

  // One frame as it is, for a moment with no pair to draw from (the first frame after a seek, a pause).
  const stillCode = common + `
struct SP { gamma: f32, _a: f32, scale: vec2f };
@group(0) @binding(0) var<uniform> sp: SP;
@group(0) @binding(1) var frame: texture_2d<f32>;
@group(0) @binding(2) var lin: sampler;
fn encode(l: vec3f) -> vec3f { return select(1.055 * pow(l, vec3f(1.0 / 2.4)) - 0.055, l * 12.92, l < vec3f(0.0031308)); }
@fragment fn still(@builtin(position) pos: vec4f) -> @location(0) vec4f {
  let c = textureSampleLevel(frame, lin, pos.xy * sp.scale / vec2f(textureDimensions(frame)), 0.0).rgb;
  if (sp.gamma > 0.5) { return vec4f(encode(pow(c, vec3f(1.961))), 1.0); }
  return vec4f(c, 1.0);
}`;

  const pipelinesByDevice = new WeakMap();
  function pipelines(device) {
    let kept = pipelinesByDevice.get(device);
    if (kept) return kept;
    const lumaModule = device.createShaderModule({code: lumaCode});
    const searchModule = device.createShaderModule({code: searchCode});
    const denseModule = device.createShaderModule({code: denseCode});
    const warpModule = device.createShaderModule({code: warpCode});
    kept = {
      luma: device.createRenderPipeline({layout: 'auto', vertex: {module: lumaModule, entryPoint: 'full'},
        fragment: {module: lumaModule, entryPoint: 'luma', targets: [{format: 'r16float'}]}, primitive: {topology: 'triangle-list'}}),
      search: device.createComputePipeline({layout: 'auto', compute: {module: searchModule, entryPoint: 'search'}}),
      dense: device.createComputePipeline({layout: 'auto', compute: {module: denseModule, entryPoint: 'densify'}}),
      conf: device.createComputePipeline({layout: 'auto', compute: {module: device.createShaderModule({code: confCode}), entryPoint: 'confidence'}}),
      occ: device.createComputePipeline({layout: 'auto', compute: {module: device.createShaderModule({code: occCode}), entryPoint: 'occlusion'}}),
      bilateral: device.createComputePipeline({layout: 'auto', compute: {module: device.createShaderModule({code: bilateralCode}), entryPoint: 'bilateral'}}),
      obmcModule: device.createShaderModule({code: obmcCode}),
      obmcs: new Map(),
      warpModule,
      warps: new Map(),
      stillModule: device.createShaderModule({code: stillCode}),
      stills: new Map(),
      sampler: device.createSampler({magFilter: 'linear', minFilter: 'linear', addressModeU: 'clamp-to-edge', addressModeV: 'clamp-to-edge'}),
    };
    pipelinesByDevice.set(device, kept);
    return kept;
  }
  function warpPipeline(device, format) {
    const p = pipelines(device);
    if (!p.warps.has(format)) {
      p.warps.set(format, device.createRenderPipeline({layout: 'auto', vertex: {module: p.warpModule, entryPoint: 'full'},
        fragment: {module: p.warpModule, entryPoint: 'warp', targets: [{format}]}, primitive: {topology: 'triangle-list'}}));
    }
    return p.warps.get(format);
  }

  function choosePipeline(device) {
    const p = pipelines(device);
    if (!p.choose) {
      p.choose = device.createRenderPipeline({layout: 'auto', vertex: {module: p.obmcModule, entryPoint: 'full'},
        fragment: {module: p.obmcModule, entryPoint: 'choose', targets: [{format: 'rgba16float'}]}, primitive: {topology: 'triangle-list'}});
    }
    return p.choose;
  }

  function obmcPipeline(device, format) {
    const p = pipelines(device);
    if (!p.obmcs.has(format)) {
      p.obmcs.set(format, device.createRenderPipeline({layout: 'auto', vertex: {module: p.obmcModule, entryPoint: 'full'},
        fragment: {module: p.obmcModule, entryPoint: 'obmc', targets: [{format}]}, primitive: {topology: 'triangle-list'}}));
    }
    return p.obmcs.get(format);
  }

  function stillPipeline(device, format) {
    const p = pipelines(device);
    if (!p.stills.has(format)) {
      p.stills.set(format, device.createRenderPipeline({layout: 'auto', vertex: {module: p.stillModule, entryPoint: 'full'},
        fragment: {module: p.stillModule, entryPoint: 'still', targets: [{format}]}, primitive: {topology: 'triangle-list'}}));
    }
    return p.stills.get(format);
  }

  const defaults = {
    lambda: 0.0015, radius: 7, tempPen: 0.002, updPen: 0.002, zeroPen: 0.002, denseLambda: 0.004, passes: 1,
    occ: 0.05, sigma: 0.02, bad0: 0.05, bad1: 0.12, cutLo: 0.07, cutHi: 0.11, tol: 1.5,
    sadLo: 0.03, sadHi: 0.08, conLo: 1.0, conHi: 3.0, tex0: 0.012, tex1: 0.03, occLo: 0.75, occHi: 2.0,
    mode: 'obmc', baseWidth: 640, nearBias: 1, power: 1, bicubic: true, flow0: 0.75, flow1: 2.0, midStride: 8, midLambda: 0.002, midSadLo: 0.03, midSadHi: 0.07, lostSad0: 0.08, lostSad1: 0.16, midSigma: 0.02, lost0: 0.12, lost1: 0.3, px0: 0.08, px1: 0.2, col0: 0.12, col1: 0.28, trust0: 0.25, trust1: 0.6, hard0: 0.2, hard1: 0.4,
  };

  function create(device, W, H, options = {}) {
    const o = {...defaults, ...options};
    const P = pipelines(device);
    const scale = Math.max(1, Math.round(W / o.baseWidth));
    const levels = [];
    let w = Math.ceil(W / scale), h = Math.ceil(H / scale);
    for (;;) {
      levels.push({w, h, bw: Math.ceil(w / 8), bh: Math.ceil(h / 8)});
      if (w <= 100 || levels.length >= 6) break;
      w = Math.ceil(w / 2);
      h = Math.ceil(h / 2);
    }
    const usage = GPUTextureUsage;
    const dummy = device.createBuffer({size: 16, usage: GPUBufferUsage.STORAGE});

    const frames = Array.from({length: 4}, () => ({
      rgb: device.createTexture({size: [W, H], format: 'rgba8unorm', usage: usage.RENDER_ATTACHMENT | usage.TEXTURE_BINDING | usage.COPY_DST | usage.COPY_SRC}),
      lumas: levels.map((l) => device.createTexture({size: [l.w, l.h], format: 'r16float', usage: usage.RENDER_ATTACHMENT | usage.TEXTURE_BINDING})),
      time: null, serial: -1,
    }));
    for (const f of frames) f.lumaViews = f.lumas.map((t) => t.createView());
    const lumaParams = [0, 1].map((i) => {
      const b = device.createBuffer({size: 16, usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST});
      device.queue.writeBuffer(b, 0, new Uint32Array(i === 0 ? [scale, 1, 0, 0] : [2, 0, 0, 0]));
      return b;
    });
    const fieldSize = (l) => Math.max(16, l.bw * l.bh * 16);
    const pairs = Array.from({length: 3}, () => ({
      fields: levels.map((l) => ({fwd: [0, 1].map(() => device.createBuffer({size: fieldSize(l), usage: GPUBufferUsage.STORAGE})),
        bwd: [0, 1].map(() => device.createBuffer({size: fieldSize(l), usage: GPUBufferUsage.STORAGE}))})),
      dense: device.createTexture({size: [levels[0].w, levels[0].h], format: 'rgba16float', usage: usage.STORAGE_BINDING | usage.TEXTURE_BINDING | usage.COPY_SRC}),
      stats: device.createBuffer({size: 32, usage: GPUBufferUsage.STORAGE | GPUBufferUsage.COPY_DST | GPUBufferUsage.COPY_SRC}),
      a: null, b: null, serial: -1,
    }));
    const strengthParams = [o.cutLo, o.cutHi, o.hard0, o.hard1, o.lost0, o.lost1, 0, 0];
    // The grid edges pick their vector on: a few of the frame’s pixels a cell, about 960 cells across.
    const cell = Math.max(1, Math.round(W / 960));
    // The grid the drawing's block motion is made on: a block every midStride pixels of the finest level.
    const grid = {w: Math.ceil(levels[0].w / o.midStride), h: Math.ceil(levels[0].h / o.midStride)};
    for (const pair of pairs) {
      pair.denseView = pair.dense.createView();
      pair.conf = device.createTexture({size: [levels[0].bw, levels[0].bh], format: 'rgba16float', usage: usage.STORAGE_BINDING | usage.TEXTURE_BINDING});
      pair.confView = pair.conf.createView();
      pair.occ = device.createTexture({size: [levels[0].w, levels[0].h], format: 'rgba16float', usage: usage.STORAGE_BINDING | usage.TEXTURE_BINDING});
      pair.occView = pair.occ.createView();
      pair.mid = device.createBuffer({size: Math.max(16, grid.w * grid.h * 16), usage: GPUBufferUsage.STORAGE});
      pair.midParams = device.createBuffer({size: 80, usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST});
      pair.obmcParams = device.createBuffer({size: 176, usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST});
      pair.statsRead = device.createBuffer({size: 32, usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ});
      pair.choice = device.createTexture({size: [Math.ceil(W / cell), Math.ceil(H / cell)], format: 'rgba16float', usage: usage.RENDER_ATTACHMENT | usage.TEXTURE_BINDING});
      pair.choiceView = pair.choice.createView();
      pair.reading = false;
      pair.strength = null;
    }
    const occParams = device.createBuffer({size: 16, usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST});
    const occScale = device.createBuffer({size: 16, usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST});
    {
      const buf = new ArrayBuffer(16);
      new Int32Array(buf, 0, 2).set([levels[0].w, levels[0].h]);
      new Float32Array(buf, 8, 2).set([o.occLo, o.occHi]);
      device.queue.writeBuffer(occParams, 0, buf);
      device.queue.writeBuffer(occScale, 0, new Float32Array([scale, 1, o.tex0, 0]));
    }
    const confParams = device.createBuffer({size: 32, usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST});
    {
      const buf = new ArrayBuffer(32);
      new Int32Array(buf, 0, 2).set([levels[0].bw, levels[0].bh]);
      new Float32Array(buf, 8, 6).set([o.sadLo, o.sadHi, o.conLo, o.conHi, o.tex0, o.tex1]);
      device.queue.writeBuffer(confParams, 0, buf);
    }
    // One uniform buffer per level and pass, written as each pair is searched.
    const searchParams = levels.map(() => Array.from({length: o.passes}, () => device.createBuffer({size: 64, usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST})));
    const denseParams = device.createBuffer({size: 32, usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST});
    {
      const buf = new ArrayBuffer(32);
      const i32 = new Int32Array(buf), f32 = new Float32Array(buf);
      i32.set([levels[0].w, levels[0].h, levels[0].bw, levels[0].bh]);
      f32[4] = scale;
      f32[5] = o.denseLambda;
      device.queue.writeBuffer(denseParams, 0, buf);
    }
    let serial = 0, lastFrame = null, lastPair = null, pairSerial = 0;

    const ramp = (a, b, x) => { const k = Math.min(1, Math.max(0, (x - a) / (b - a))); return k * k * (3 - 2 * k); };
    // A pair's strength from its statistics: less where many blocks match badly or can't be trusted (a cut is handled
    // on the GPU at once).
    function followable(st) {
      const n = Math.max(st[2], 1);
      return 1 - Math.max(ramp(o.hard0, o.hard1, st[3] / n), ramp(o.lost0, o.lost1, st[4] / Math.max(st[5], 1)));
    }

    function pass(encoder, view, pipeline, group) {
      const r = encoder.beginRenderPass({colorAttachments: [{view, loadOp: 'clear', storeOp: 'store', clearValue: [0, 0, 0, 1]}]});
      r.setPipeline(pipeline);
      r.setBindGroup(0, group);
      r.draw(3);
      r.end();
    }

    // The texture the next frame is to be written to (rgba8unorm, W x H).
    function nextFrame() {
      return frames.reduce((oldest, f) => (f !== lastFrame && f !== lastPair?.a && (oldest == null || f.serial < oldest.serial) ? f : oldest), null);
    }

    // The frame just written to `frame.rgb`, shown at `time` (seconds). Searches the pair it makes with the one before
    // unless `contiguous` is false (a seek, a gap). Returns the pair, or null.
    function push(frame, time, contiguous = true) {
      frame.time = time;
      frame.serial = ++serial;
      const encoder = device.createCommandEncoder();
      levels.forEach((l, i) => {
        const src = i === 0 ? frame.rgb.createView() : frame.lumaViews[i - 1];
        pass(encoder, frame.lumaViews[i], P.luma, device.createBindGroup({layout: P.luma.getBindGroupLayout(0),
          entries: [{binding: 0, resource: {buffer: lumaParams[i === 0 ? 0 : 1]}}, {binding: 1, resource: src}]}));
      });
      let pair = null;
      if (lastFrame && contiguous) {
        pair = pairs.reduce((oldest, p) => (p !== lastPair && (oldest == null || p.serial < oldest.serial) ? p : oldest), null);
        const before = lastPair && lastPair.b === lastFrame ? lastPair : null;
        pair.a = lastFrame;
        pair.b = frame;
        pair.serial = ++pairSerial;
        encoder.clearBuffer(pair.stats);
        const q = o.querySet;
        let qi = 0;
        const timed = () => (q ? {timestampWrites: {querySet: q, beginningOfPassWriteIndex: qi++, endOfPassWriteIndex: qi++}} : {});
        let compute = null;
        for (let li = levels.length - 1; li >= 0; li--) {
          const l = levels[li];
          compute = encoder.beginComputePass(timed());
          compute.setPipeline(P.search);
          const coarsest = li === levels.length - 1;
          for (let k = 0; k < o.passes; k++) {
            const last = k === o.passes - 1;
            let flags = 0;
            if (!coarsest) flags |= 1;
            if (k > 0) flags |= 2;
            if (before) flags |= 4;
            if (coarsest && k === 0) flags |= 8;
            if (li === 0 && last) flags |= 16 | 32;
            const buf = new ArrayBuffer(64);
            const i32 = new Int32Array(buf), u32 = new Uint32Array(buf), f32 = new Float32Array(buf);
            f32[12] = o.zeroPen;
            const cl = levels[li + 1];
            i32.set([l.w, l.h, l.bw, l.bh, cl ? cl.bw : 1, cl ? cl.bh : 1]);
            u32[6] = flags;
            u32[7] = (pair.serial * 2654435761 + li * 97 + k * 13) >>> 0;
            f32[8] = o.lambda;
            i32[9] = o.radius;
            f32[10] = o.tempPen;
            f32[11] = o.updPen;
            device.queue.writeBuffer(searchParams[li][k], 0, buf);
            for (const dir of ['fwd', 'bwd']) {
              const [curF, refF] = dir === 'fwd' ? [pair.a, pair.b] : [pair.b, pair.a];
              const group = device.createBindGroup({layout: P.search.getBindGroupLayout(0), entries: [
                {binding: 0, resource: {buffer: searchParams[li][k]}},
                {binding: 1, resource: curF.lumaViews[li]},
                {binding: 2, resource: refF.lumaViews[li]},
                {binding: 3, resource: {buffer: coarsest ? dummy : pair.fields[li + 1][dir][o.passes - 1 & 1]}},
                {binding: 4, resource: {buffer: k > 0 ? pair.fields[li][dir][(k - 1) & 1] : dummy}},
                {binding: 5, resource: {buffer: before ? before.fields[li][dir][o.passes - 1 & 1] : dummy}},
                {binding: 6, resource: {buffer: pair.fields[li][dir][k & 1]}},
                {binding: 7, resource: P.sampler},
                {binding: 8, resource: {buffer: pair.stats}},
              ]});
              compute.setBindGroup(0, group);
              compute.dispatchWorkgroups(l.bw, l.bh);
            }
          }
          compute.end();
        }
        compute = encoder.beginComputePass(timed());
        compute.setPipeline(P.dense);
        compute.setBindGroup(0, device.createBindGroup({layout: P.dense.getBindGroupLayout(0), entries: [
          {binding: 0, resource: {buffer: denseParams}},
          {binding: 1, resource: pair.a.lumaViews[0]},
          {binding: 2, resource: pair.b.lumaViews[0]},
          {binding: 3, resource: {buffer: pair.fields[0].fwd[o.passes - 1 & 1]}},
          {binding: 4, resource: {buffer: pair.fields[0].bwd[o.passes - 1 & 1]}},
          {binding: 5, resource: pair.denseView},
          {binding: 6, resource: P.sampler},
        ]}));
        compute.dispatchWorkgroups(Math.ceil(levels[0].w / 8), Math.ceil(levels[0].h / 8));
        compute.setPipeline(P.conf);
        compute.setBindGroup(0, device.createBindGroup({layout: P.conf.getBindGroupLayout(0), entries: [
          {binding: 0, resource: {buffer: confParams}},
          {binding: 1, resource: {buffer: pair.fields[0].fwd[o.passes - 1 & 1]}},
          {binding: 2, resource: {buffer: pair.fields[0].bwd[o.passes - 1 & 1]}},
          {binding: 3, resource: pair.confView},
          {binding: 4, resource: {buffer: pair.stats}},
          {binding: 5, resource: pair.a.lumaViews[0]},
          {binding: 6, resource: pair.b.lumaViews[0]},
        ]}));
        compute.dispatchWorkgroups(Math.ceil(levels[0].bw / 8), Math.ceil(levels[0].bh / 8));
        compute.setPipeline(P.occ);
        compute.setBindGroup(0, device.createBindGroup({layout: P.occ.getBindGroupLayout(0), entries: [
          {binding: 0, resource: {buffer: occParams}},
          {binding: 1, resource: pair.denseView},
          {binding: 2, resource: P.sampler},
          {binding: 3, resource: pair.occView},
          {binding: 4, resource: {buffer: occScale}},
          {binding: 5, resource: pair.a.lumaViews[0]},
          {binding: 6, resource: pair.b.lumaViews[0]},
        ]}));
        compute.dispatchWorkgroups(Math.ceil(levels[0].w / 8), Math.ceil(levels[0].h / 8));
        compute.end();
        lastPair = pair;
        pair.strength = null;
        if (!pair.reading) {
          encoder.copyBufferToBuffer(pair.stats, 0, pair.statsRead, 0, 32);
        }
      }
      device.queue.submit([encoder.finish()]);
      lastFrame = frame;
      // How far this pair can be followed, read back as soon as the GPU is done: the page smooths it from pair to pair.
      if (pair && !pair.reading) {
        const serialNow = pair.serial;
        pair.reading = true;
        pair.statsRead.mapAsync(GPUMapMode.READ).then(() => {
          const st = new Uint32Array(pair.statsRead.getMappedRange().slice(0));
          pair.statsRead.unmap();
          pair.reading = false;
          if (pair.serial === serialNow) pair.strength = followable(st);
        }, () => { pair.reading = false; });
      }
      return pair;
    }

    const warpParams = new Map();
    // Draws moment t of `pair` into `view` (of `format`). gamma: re-encode BT.709 video for an sRGB canvas.
    // outW x outH: the size of `view`, the frames' own by default.
    // power: how much of the way between the frames to draw (1 all of it; the page passes it smoothed pair to pair).
    function render(encoder, view, format, pair, t, gamma = false, debugView = false, outW = W, outH = H, power = o.power) {
      if (o.mode === 'obmc') return renderOBMC(encoder, view, format, pair, t, gamma, debugView, outW, outH, power);
      const pipeline = warpPipeline(device, format);
      let kept = warpParams.get(pair);
      if (!kept) {
        kept = {buffer: device.createBuffer({size: 80, usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST}), groups: new Map()};
        warpParams.set(pair, kept);
      }
      device.queue.writeBuffer(kept.buffer, 0, new Float32Array([W, H, t, gamma ? 1 : 0, o.occ, o.sigma, o.bad0, o.bad1,
        o.cutLo, o.cutHi, o.tol, debugView ? 1 : 0, W / outW, H / outH, o.trust0, o.trust1, o.hard0, o.hard1, 0, 0]));
      const key = format + ' ' + pair.serial;
      let group = kept.groups.get(key);
      if (!group) {
        kept.groups.clear();
        group = device.createBindGroup({layout: pipeline.getBindGroupLayout(0), entries: [
          {binding: 0, resource: {buffer: kept.buffer}},
          {binding: 1, resource: pair.a.rgb.createView()},
          {binding: 2, resource: pair.b.rgb.createView()},
          {binding: 3, resource: pair.denseView},
          {binding: 4, resource: P.sampler},
          {binding: 5, resource: {buffer: pair.stats}},
          {binding: 6, resource: pair.confView},
          {binding: 7, resource: pair.a.lumaViews[0]},
          {binding: 8, resource: pair.b.lumaViews[0]},
          {binding: 9, resource: pair.occView},
        ]});
        kept.groups.set(key, group);
      }
      pass(encoder, view, pipeline, group);
    }

    function renderOBMC(encoder, view, format, pair, t, gamma, debugView, outW, outH, power) {
      const l = levels[0];
      // The blocks' motion at this moment, made again only for a new one.
      const midKey = pair.serial + ':' + t.toFixed(4) + ':' + power.toFixed(3);
      if (pair.midKey !== midKey) {
        const buf = new ArrayBuffer(80);
        new Int32Array(buf, 0, 4).set([l.w, l.h, l.bw, l.bh]);
        new Float32Array(buf, 16, 2).set([t, o.midLambda]);
        new Int32Array(buf, 24, 1).set([o.midStride]);
        new Float32Array(buf, 28, 1).set([power]);
        new Int32Array(buf, 32, 2).set([grid.w, grid.h]);
        new Float32Array(buf, 48, 8).set(strengthParams);
        device.queue.writeBuffer(pair.midParams, 0, buf);
        const compute = encoder.beginComputePass(o.querySet ? {timestampWrites: {querySet: o.querySet, beginningOfPassWriteIndex: 12, endOfPassWriteIndex: 13}} : {});
        compute.setPipeline(P.bilateral);
        compute.setBindGroup(0, device.createBindGroup({layout: P.bilateral.getBindGroupLayout(0), entries: [
          {binding: 0, resource: {buffer: pair.midParams}},
          {binding: 1, resource: pair.a.lumaViews[0]},
          {binding: 2, resource: pair.b.lumaViews[0]},
          {binding: 3, resource: {buffer: pair.fields[0].fwd[o.passes - 1 & 1]}},
          {binding: 4, resource: {buffer: pair.fields[0].bwd[o.passes - 1 & 1]}},
          {binding: 5, resource: {buffer: pair.mid}},
          {binding: 6, resource: P.sampler},
          {binding: 7, resource: {buffer: pair.stats}},
        ]}));
        compute.dispatchWorkgroups(grid.w, grid.h);
        compute.end();
        pair.midKey = midKey;
      }
      const pipeline = obmcPipeline(device, format);
      const buf = new ArrayBuffer(176);
      const f32 = new Float32Array(buf);
      f32.set([W, H, t, gamma ? 1 : 0, scale, o.midSadLo, o.midSadHi, o.midSigma, W / outW, H / outH, o.cutLo, o.cutHi,
        o.hard0, o.hard1, debugView ? 1 : 0, o.midStride]);
      new Int32Array(buf, 64, 2).set([grid.w, grid.h]);
      new Float32Array(buf, 72, 2).set([o.trust0, o.trust1]);
      new Float32Array(buf, 80, 8).set(strengthParams);
      new Float32Array(buf, 112, 4).set([o.px0, o.px1, o.col0, o.col1]);
      new Float32Array(buf, 128, 4).set([o.nearBias, power, o.flow0, o.flow1]);
      // The patch that picks a vector spans about as much of the picture whatever its size.
      new Float32Array(buf, 144, 4).set([Math.max(1, W / 1920), o.lostSad0, o.lostSad1, cell]);
      // Sharp resampling where the frame is shown enlarged (up to about 1440p); a 4K frame is shown near its own size,
      // where bilinear's softness barely shows and its saving keeps the drawing on time.
      new Float32Array(buf, 160, 1).set([o.bicubic && W <= 2560 ? 1 : 0]);
      device.queue.writeBuffer(pair.obmcParams, 0, buf);
      const entries = (layout, extra) => device.createBindGroup({layout, entries: [
        {binding: 0, resource: {buffer: pair.obmcParams}},
        {binding: 1, resource: pair.a.rgb.createView()},
        {binding: 2, resource: pair.b.rgb.createView()},
        {binding: 3, resource: pair.a.lumaViews[0]},
        {binding: 4, resource: pair.b.lumaViews[0]},
        {binding: 5, resource: P.sampler},
        {binding: 6, resource: {buffer: pair.mid}},
        {binding: 7, resource: {buffer: pair.stats}},
        {binding: 8, resource: pair.confView},
        {binding: 9, resource: pair.occView},
        ...extra,
      ]});
      if (pair.choiceKey !== midKey) {
        const chooser = choosePipeline(device);
        const cp = encoder.beginRenderPass({colorAttachments: [{view: pair.choiceView, loadOp: 'clear', storeOp: 'store', clearValue: [0, 0, 0, 1]}]});
        cp.setPipeline(chooser);
        cp.setBindGroup(0, entries(chooser.getBindGroupLayout(0), []));
        cp.draw(3);
        cp.end();
        pair.choiceKey = midKey;
      }
      const r = encoder.beginRenderPass({colorAttachments: [{view, loadOp: 'clear', storeOp: 'store', clearValue: [0, 0, 0, 1]}],
        ...(o.querySet ? {timestampWrites: {querySet: o.querySet, beginningOfPassWriteIndex: 14, endOfPassWriteIndex: 15}} : {})});
      r.setPipeline(pipeline);
      r.setBindGroup(0, entries(pipeline.getBindGroupLayout(0), [{binding: 10, resource: pair.choiceView}]));
      r.draw(3);
      r.end();
    }

    const stillParams = device.createBuffer({size: 16, usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST});
    // Draws one frame as it is into `view` (of `format`, outW x outH).
    function renderFrame(encoder, view, format, frame, gamma = false, outW = W, outH = H) {
      const pipeline = stillPipeline(device, format);
      device.queue.writeBuffer(stillParams, 0, new Float32Array([gamma ? 1 : 0, 0, W / outW, H / outH]));
      pass(encoder, view, pipeline, device.createBindGroup({layout: pipeline.getBindGroupLayout(0), entries: [
        {binding: 0, resource: {buffer: stillParams}}, {binding: 1, resource: frame.rgb.createView()}, {binding: 2, resource: P.sampler}]}));
    }

    function destroy() {
      stillParams.destroy();
      for (const f of frames) { f.rgb.destroy(); f.lumas.forEach((t) => t.destroy()); }
      for (const p of pairs) { p.fields.forEach((l) => [...l.fwd, ...l.bwd].forEach((b) => b.destroy())); p.dense.destroy(); p.conf.destroy(); p.occ.destroy(); p.stats.destroy(); p.mid.destroy(); p.midParams.destroy(); p.obmcParams.destroy(); p.statsRead.destroy(); p.choice.destroy(); }
      confParams.destroy();
      occParams.destroy();
      occScale.destroy();
      for (const {buffer} of warpParams.values()) buffer.destroy();
      searchParams.flat().forEach((b) => b.destroy());
      lumaParams.forEach((b) => b.destroy());
      denseParams.destroy();
      dummy.destroy();
    }

    return {W, H, scale, levels, options: o, nextFrame, push, render, renderFrame, destroy, reset() { lastFrame = null; lastPair = null; }};
  }

  return {create, defaults};
})();
