// Switching spaces as Kavoom does it. The lists ride side by side, one sidebar width apart, under the fingers or on the
// app's own curves; the window's color, the name in the top row and the dots go as far as the lists have come; the page
// that leaves fades off the next one, which stands whole under it. What decides where a swipe lands is the app's
// (`SpaceSwipe` in SidebarView.swift, `Tokens.Motion` in Tokens.swift); how it gets there is the site's own, since a page
// learns that fingers have lifted late, and only by guessing.
//
// One value says where everything is: `x`, how far the lists are from home, in sidebar widths, and `speed` how fast it
// goes. Fingers pull it, a spring or a curve carries it on, and whatever comes next picks both up from what is drawn: the
// speed never breaks, whoever has hold of it.
window.KavoomSpaces = (() => {
  "use strict";

  // ---------------------------------------------------------------------------------------------------------------
  // The rules, apart from the page. Offsets are in sidebar widths, speeds in widths a second; positive is to the right.
  // ---------------------------------------------------------------------------------------------------------------
  const LANDING_SHARE = 0.35;   // Let go past this share of the way, and the next space lands
  const FLICK = 300;            // px a second: a flick this fast lands however short it is
  const VELOCITY_WINDOW = 80;   // ms of movement that count toward the speed at letting go
  const EDGE_GIVE = 0.5, EDGE_STIFFNESS = 0.55;
  const DECIDE = 6;             // px of movement before a gesture's way is decided, for the rest of it
  const STEEPEST = 1.2;         // Sideways while it rises no more steeply than this
  const SOFT = 17, FIRM = 42;   // How stiff the landing's spring is, a second: from rest, and at most for its speed's sake
  const GRIP = 70;              // The same for the lists after the fingers
  const BEHIND = 8;             // ms: the lists are where the fingers were this long ago, a step of the trackpad's
  const SWITCH = 280;           // ms: a switch by a dot, a key or a button
  const LIST_FADE = 200, PAGE_FADE = 200, REDUCED = 120;
  const PAGE_GONE = 0.5;        // The page that leaves is gone by the middle of the way

  const clamp = (v, a, b) => Math.min(Math.max(v, a), b);

  // Fingers' travel to the lists' place: one to one toward a neighbor, a rubber band where there's none; and back.
  function offsetFor(travel, hasLeft, hasRight) {
    if (travel > 0 ? hasLeft : hasRight) return clamp(travel, -1, 1);
    const pulled = (1 - 1 / ((Math.abs(travel) * EDGE_STIFFNESS) / EDGE_GIVE + 1)) * EDGE_GIVE;
    return travel < 0 ? -pulled : pulled;
  }
  function travelFor(offset, hasLeft, hasRight) {
    if (offset > 0 ? hasLeft : hasRight) return offset;
    const share = Math.min(Math.abs(offset) / EDGE_GIVE, 0.95);
    const travel = ((1 / (1 - share) - 1) * EDGE_GIVE) / EDGE_STIFFNESS;
    return offset < 0 ? -travel : travel;
  }
  // -1: the space on the left lands, 1: the one on the right, 0: back home.
  function landing(offset, velocity, flick) {
    if (!offset) return 0;
    const toward = offset > 0 ? -1 : 1;
    if (Math.abs(velocity) >= flick) return velocity > 0 === offset > 0 ? toward : 0;
    return Math.abs(offset) >= LANDING_SHARE ? toward : 0;
  }
  // A critically damped spring let go `d` from home (signed) at speed `v`: where it is and how fast it goes after `t`
  // seconds. It carries on at the speed it's given and never overshoots. As stiff as that speed asks, so what comes fast
  // only slows down from there, and what stands still sets off softly.
  function spring(d, v) {
    const pace = d ? -v / d : 0;   // Toward home, in what's left of the way a second
    const w = Math.max(SOFT, Math.min(2 * pace, FIRM), pace), c = v + w * d;
    return { at: (t) => (d + c * t) * Math.exp(-w * t), speed: (t) => (v - w * c * t) * Math.exp(-w * t) };
  }
  // How long, in ms, until it's home for good to the eye.
  function lengthOf(pull) {
    for (let t = 1.5; t > 0; t -= 1 / 120) if (Math.abs(pull.at(t)) > 0.0012) return Math.min(1500, t * 1000 + 9);
    return 0;
  }
  function bezier(x1, y1, x2, y2) {
    const at = (a, b, t) => ((1 - 3 * b + 3 * a) * t + (3 * b - 6 * a)) * t * t + 3 * a * t;
    return (x) => {
      if (x <= 0) return 0;
      if (x >= 1) return 1;
      let lo = 0, hi = 1, t = x;
      for (let i = 0; i < 24; i++) { if (at(x1, x2, t) < x) lo = t; else hi = t; t = (lo + hi) / 2; }
      return at(y1, y2, t);
    };
  }
  const drawer = bezier(0.32, 0.72, 0, 1), easeOut = bezier(0.23, 1, 0.32, 1);

  // ---------------------------------------------------------------------------------------------------------------
  // The pictures, taken apart. A captured sidebar is one opaque picture; its ground is a flat color, so what lies on
  // it (rows, favorites) can be lifted off with just as much opacity as each pixel needs, and lies on any color the
  // window takes in between. What stays put (the traffic lights, the name, the buttons) keeps its ground.
  // ---------------------------------------------------------------------------------------------------------------
  const EMPTY = [690, 710];                 // Rows of the window with nothing on them, in every state
  const LIST = [44, 752];                   // The favorites and the list: what slides
  const DOTS = [56, 762, 184, 784];         // Where the dots are, drawn live instead
  const NOISE = 2;                          // The pictures' compression, in levels: not something lying on the ground

  function takeApart(img, w, h, winH) {
    const u = h / winH;
    const plate = document.createElement("canvas"), list = document.createElement("canvas");
    plate.width = list.width = w; plate.height = list.height = h;
    const p = plate.getContext("2d", { willReadFrequently: true });
    p.imageSmoothingQuality = "high";
    p.drawImage(img, 0, 0, w, h);
    const px = p.getImageData(0, 0, w, h), src = px.data;
    // The ground, column by column: it's shaded toward the page's card.
    const y0 = Math.round(EMPTY[0] * u), y1 = Math.round(EMPTY[1] * u), ground = new Float32Array(w * 3);
    for (let x = 0; x < w; x++) for (let c = 0; c < 3; c++) {
      let sum = 0;
      for (let y = y0; y < y1; y++) sum += src[(y * w + x) * 4 + c];
      ground[x * 3 + c] = sum / (y1 - y0);
    }
    const top = Math.round(LIST[0] * u), bottom = Math.round(LIST[1] * u);
    const lifted = new ImageData(w, h), out = lifted.data;
    const clear = (i, x) => { for (let c = 0; c < 3; c++) src[i + c] = Math.round(ground[x * 3 + c]); src[i + 3] = 255; };
    for (let y = top; y < bottom; y++) for (let x = 0; x < w; x++) {
      const i = (y * w + x) * 4, g = x * 3;
      let a = 0, far = 0;
      for (let c = 0; c < 3; c++) {
        const b = ground[g + c], d = src[i + c] - b;
        far = Math.max(far, Math.abs(d));
        a = Math.max(a, d > 0 ? d / (255 - b) : -d / b);
      }
      if (far > NOISE) {
        a = Math.min(1, Math.ceil(a * 255) / 255);
        for (let c = 0; c < 3; c++) out[i + c] = clamp(Math.round((src[i + c] - (1 - a) * ground[g + c]) / a), 0, 255);
        out[i + 3] = Math.round(a * 255);
      }
      clear(i, x);
    }
    const [dx0, dy0, dx1, dy1] = DOTS.map((v) => Math.round(v * u));
    for (let y = dy0; y < dy1; y++) for (let x = dx0; x < dx1; x++) clear((y * w + x) * 4, x);
    p.putImageData(px, 0, 0);
    list.getContext("2d").putImageData(lifted, 0, 0);
    return { plate, list };
  }

  // ---------------------------------------------------------------------------------------------------------------
  // The stage: every space's parts, in the window under the pictures shown at rest, which it takes the place of while
  // anything moves.
  //   win       the window; its first child becomes the stage
  //   count     how many spaces
  //   art(s)    what space s shows now: { sb, pg, key }, pictures' names under /ui/
  //   ink()     what the dots are drawn in, as "r, g, b"
  //   rest()    puts the pictures at rest on the space you're in; resolves once they can be shown
  //   commit(s) a swipe landed on space s
  //   moved(a)  how much of each space is in the window now, as they move; together, one
  //   home()    nothing moves any more, and the pictures at rest are back
  //   beyond    Settings: one more place, right of whichever space you're in, never swiped to but swiped back from. It
  //             isn't taken apart: its `ground`, `list` and `page` are the page's own elements, over the pictures.
  //             `load()` resolves once they can be shown. As a place its number is `count`.
  // ---------------------------------------------------------------------------------------------------------------
  function create({ win, count, dots: dotAt, ink, sidebar, size, art, rest, commit, moved, home, beyond, current, reduce }) {
    const [W, H] = size;
    const el = (cls, parent, tag = "div") => { const n = document.createElement(tag); n.className = cls; parent.append(n); return n; };
    const stage = document.createElement("div");
    stage.className = "mo"; stage.setAttribute("aria-hidden", "true");
    const grounds = el("mo-grounds", stage), lists = el("mo-lists", stage), dotRow = el("mo-dots", stage, "canvas"), pages = el("mo-pages", stage);
    win.querySelector(".win-shadow").after(stage);

    const parts = Array.from({ length: count }, (_, s) => {
      const ground = el("mo-ground", grounds), list = el("mo-list", lists);
      const page = el("mo-page", pages);
      return { ground, list, page, key: null, making: null };
    });
    parts.push({ ground: beyond.ground, list: beyond.list, page: beyond.page, key: null, making: null });
    // The space a place belongs to, and the place beside it, `side` -1 or 1: null where there's none.
    let left = current();
    const spaceOf = (s) => (s === count ? left : s);
    const nextTo = (s, side) => (s === count ? (side < 0 ? left : null) : s + side >= 0 && s + side < count ? s + side : null);

    const load = async (b) => { const i = new Image(); i.alt = ""; i.decoding = "sync"; i.src = `/ui/${b}.avif`; await i.decode(); return i; };
    // The sidebar at the pixels it's drawn at, so it's as sharp sliding as it is at rest. Measured when something may have
    // changed it, never while it moves: asked for after a style is set, the browser would lay the page out again each frame.
    let measured = null;
    const measure = () => {
      const r = win.getBoundingClientRect(), wide = r.width * sidebar / W;
      return (measured = { wide, w: Math.max(1, Math.round(wide * devicePixelRatio)), h: Math.max(1, Math.round(r.height * devicePixelRatio)) });
    };
    const pixels = () => { const { w, h } = measured || measure(); return [w, h]; };

    // Space `s`'s parts made ready as it looks now. The old ones stay until the new ones can be shown.
    function prepare(s) {
      const want = art(s), [w, h] = pixels(), key = `${want.key}@${w}x${h}`, part = parts[s];
      if (part.key === key) return Promise.resolve(true);
      if (part.making && part.making.key === key) return part.making.done;
      const making = { key };
      making.done = (async () => {
        try {
          if (s === count) {
            await beyond.load();
            if (part.making !== making) return false;
            part.key = key; part.making = null;
            draw();
            return true;
          }
          // The page twice: its frame goes with the window's color, the page itself fades.
          const [sb, frame, page] = await Promise.all([load(want.sb), load(want.pg), load(want.pg)]);
          if (part.making !== making) return false;
          const { plate, list } = takeApart(sb, w, h, H);
          plate.className = "mo-plate"; frame.className = "mo-frame";
          part.ground.replaceChildren(plate, frame);
          part.list.replaceChildren(list);
          part.page.replaceChildren(page);
          part.key = key; part.making = null;
          draw();
          return true;
        } catch { if (part.making === making) part.making = null; return false; }
      })();
      part.making = making;
      return making.done;
    }
    const ready = (s) => parts[s].key !== null;
    const upToDate = (s) => { const [w, h] = pixels(); return parts[s].key === `${art(s).key}@${w}x${h}`; };

    // Where things are. `slots`: the spaces out, each `at` widths from the one you were in as this began, with its
    // list's opacity; `x` moves them all. `stack`: the pages, the lowest first, whole; the others fade off it.
    let moving = false, x = 0, slots = [{ s: current(), at: 0, o: 1 }], stack = [{ s: current(), o: 1 }];
    let run = null, frame = 0, last = 0, leaving = 0, turn = 0, origin = current(), out = false;
    // How fast `x` goes, in widths a second; the way it's on by itself, if it is ({ began, at(ms), speed(ms) }); and the
    // lists' own animations along it. `beat`: how long the page's frames last, in ms.
    let speed = 0, way = null, glides = [], seenAt = 0, beat = 1000 / 60;

    const slotOf = (s) => slots.find((o) => o.s === s);
    const shareOf = (slot) => (slot.share !== undefined ? slot.share : Math.max(0, 1 - Math.abs(slot.at + x)));

    // The stage takes the pictures' place only once it shows the same as they do.
    function reveal() {
      if (!moving || out || !upToDate(origin)) return;
      out = true;
      win.setAttribute("data-moving", "");
    }

    function draw() {
      reveal();
      const shown = slots.filter((o) => ready(o.s));
      const shares = shown.map((o) => ({ s: o.s, share: shareOf(o) })).filter((o) => o.share > 0).sort((a, b) => a.s - b.s);
      const total = shares.reduce((n, o) => n + o.share, 0);
      if (total && !reduce.matches) moved?.(dotAt.map((_, s) => shares.reduce((n, o) => n + (spaceOf(o.s) === s ? o.share : 0), 0) / total));
      parts.forEach((part, s) => {
        // The grounds: one whole, the other over it by its share, so the colors mix and never let the back through.
        const i = shares.findIndex((o) => o.s === s);
        part.ground.style.opacity = i < 0 ? 0 : i === 0 ? 1 : shares[i].share / total;
        if (s < count) part.ground.style.zIndex = i < 0 ? 0 : i + 1;
        const slot = slotOf(s);
        const seen = slot && Math.abs(slot.at + x) < 1.001;
        part.list.style.opacity = seen ? slot.o * (slot.share !== undefined ? slot.share : 1) : 0;
        // On their way home the lists go by themselves (`glide`).
        if (!glides.length) part.list.style.transform = seen ? `translate3d(${(slot.share !== undefined ? 0 : slot.at + x) * 100}%, 0, 0)` : "translate3d(-100%, 0, 0)";
        const p = stack.findIndex((o) => o.s === s);
        // Settings' page lies over the others wherever it is among them: from under one, it comes as that one goes.
        if (s === count) { part.page.style.opacity = p < 0 || !ready(s) ? 0 : p > 0 ? stack[p].o : stack.length > 1 ? 1 - stack[1].o : 1; return; }
        part.page.style.zIndex = p < 0 ? 0 : p + 1;
        part.page.style.opacity = p < 0 ? 0 : p === 0 || !ready(stack[0].s) ? 1 : stack[p].o;
      });
      drawDots();
    }

    // The lists along `way`, handed to the browser whole: it moves them between the page's own frames too, at the screen's
    // full rate where the page is drawn at half of it, and whatever else the page is busy with. A step for each frame of
    // the fastest screens, as plain keyframes: a browser may keep a curve of its own making to the page's frames.
    // What the page draws is seen later than what the browser moves, by half a page's frame (8.5 ms in WebKit, filmed), so
    // the lists set off that much later: else they'd jump ahead just as the fingers let go.
    function glide(length) {
      const steps = Math.max(1, Math.ceil(length / (1000 / 120))), { wide } = measured || measure();
      const places = Array.from({ length: steps + 1 }, (_, i) => way.at((length * i) / steps));
      glides = slots.map((slot) => {
        const a = parts[slot.s].list.animate(places.map((p) => ({ transform: `translate3d(${((slot.at + p) * wide).toFixed(3)}px, 0, 0)` })), { duration: length, fill: "both" });
        a.startTime = way.began + beat / 2;
        return a;
      });
    }
    // Out of the browser's hands: `x` and `speed` as they are at this moment. What's drawn next has to put the lists there.
    function hold() {
      if (way) { const t = performance.now() - way.began; x = way.at(t); speed = way.speed(t); way = null; seenAt = performance.now(); }
      glides.forEach((a) => a.cancel());
      glides = [];
    }

    // A quiet dot for each space; the one you're in stretches into a short pill in full ink. Drawn, not laid out: a
    // browser would round their edges to whole pixels, a pixel off the picture's.
    const pen = dotRow.getContext("2d");
    let dotted = "";
    function drawDots() {
      const [w, h] = pixels(), u = h / H, [x0, y0, x1, y1] = DOTS;
      const left = Math.floor(x0 * u), top = Math.floor(y0 * u), wide = Math.ceil(x1 * u) - left, high = Math.ceil(y1 * u) - top;
      // Settings lies over them: under it they stay as they were.
      const shares = dotAt.map((_, s) => slots.reduce((n, o) => n + (spaceOf(o.s) === s ? shareOf(o) : 0), 0));
      const now = `${w} ${h} ${ink()} ${shares.map((v) => v.toFixed(3))}`;
      if (now === dotted) return;
      dotted = now;
      if (dotRow.width !== wide || dotRow.height !== high || dotRow.dataset.at !== `${w} ${h}`) {
        dotRow.width = wide; dotRow.height = high; dotRow.dataset.at = `${w} ${h}`;
        Object.assign(dotRow.style, { left: `${(left / w) * (100 * sidebar) / W}%`, top: `${(top / h) * 100}%`, width: `${(wide / w) * (100 * sidebar) / W}%`, height: `${(high / h) * 100}%` });
      }
      pen.clearRect(0, 0, wide, high);
      dotAt.forEach(([cx, cy], s) => {
        const long = 7 + 12 * shares[s];
        pen.fillStyle = `rgba(${ink()}, ${0.288 + 0.572 * shares[s]})`;
        pen.beginPath(); pen.roundRect((cx - long / 2) * u - left, (cy - 3.5) * u - top, long * u, 7 * u, 3.5 * u); pen.fill();
      });
    }

    function begin(s) {
      if (moving) return;
      moving = true;
      measure();
      origin = s;
      x = speed = 0;
      slots = [{ s, at: 0, o: 1 }];
      stack = [{ s, o: 1 }];
      prepare(s);
      draw();
    }
    async function finish() {
      const mine = ++leaving;
      run = null; held = null;
      hold();
      const s = current();
      x = speed = 0; slots = [{ s, at: 0, o: 1 }]; stack = [{ s, o: 1 }];
      draw();
      await rest();
      if (mine !== leaving || run || held) return;
      moving = out = false;
      win.removeAttribute("data-moving");
      home?.();
    }

    // The page of `s` lowest, whole; what was over or under it goes off it from as strongly as it showed.
    function under(s) {
      const at = stack.findIndex((o) => o.s === s);
      if (at === 0) return;
      if (at < 0) { stack.unshift({ s, o: 1 }); return; }
      const [page] = stack.splice(at, 1);
      // Two whole pages, one over the other: the same picture either way up.
      if (at === 1) stack[0].o = 1 - page.o;
      stack.unshift({ s, o: 1 });
    }

    function tick(now) {
      frame = 0;
      if (!run) return;
      const dt = clamp(now - last, 0, 34);
      if (now - last > 4 && now - last < 34) beat += (now - last - beat) * 0.1;
      last = seenAt = now;
      if (run(now, dt)) { finish(); return; }
      draw();
      frame = requestAnimationFrame(tick);
    }
    function start(step) {
      leaving++;
      run = step;
      last = performance.now();
      if (!frame) frame = requestAnimationFrame(tick);
    }
    const stop = () => { leaving++; run = null; if (frame) cancelAnimationFrame(frame); frame = 0; };

    // To `s`, its slot home. After a swipe (`swiped`) it goes on at the speed it's drawn at, and both lists stay solid;
    // otherwise the list that leaves fades, so the two never compete.
    function land(s, swiped = false) {
      hold();
      const slot = slotOf(s), to = -slot.at, back = s === held?.s, still = reduce.matches;
      if (still) slots.forEach((o) => { o.share = shareOf(o); });
      const shares = slots.map((o) => o.share), fades = slots.map((o) => o.o);
      if (!back) under(s);
      const pagesFrom = new Map(stack.map((o) => [o.s, o.o]));
      // Counted from the frame it was last drawn in, so nothing stands still for one between the fingers and this.
      const now = performance.now(), began = moving && now - seenAt < 34 ? seenAt : now;
      let length = still ? REDUCED : SWITCH;
      if (!still && swiped) {
        const pull = spring(x - to, speed);
        length = lengthOf(pull);
        way = { began, at: (t) => to + pull.at(Math.max(0, t) / 1000), speed: (t) => pull.speed(Math.max(0, t) / 1000) };
      } else if (!still) {
        const from = x, at = (t) => from + (to - from) * drawer(clamp(t / SWITCH, 0, 1));
        way = { began, at, speed: (t) => ((at(t + 4) - at(t - 4)) / 8) * 1000 };
      }
      if (way && length) glide(length);
      let pageBegan = null;
      start((now, dt) => {
        const t = Math.max(0, now - began), over = t >= length;
        if (still) {
          const k = clamp(t / length, 0, 1);
          slots.forEach((o, i) => { o.share = shares[i] + ((o.s === s ? 1 : 0) - shares[i]) * k; });
        } else {
          x = over ? to : way.at(t);
          speed = over ? 0 : way.speed(t);
          if (!swiped) slots.forEach((o, i) => { o.o = o.s === s ? fades[i] + (1 - fades[i]) * easeOut(t / LIST_FADE) : fades[i] * (1 - easeOut(t / LIST_FADE)); });
        }
        if (back) return followPages(held.s, dt) && over;
        // The page only starts to go once there's one under it.
        if (!ready(s)) return over && t > 4000;
        // After a swipe it goes on going as far as the lists have come, as it did under the fingers.
        if (swiped && !still) return followPages(null, dt) && over;
        if (pageBegan === null) pageBegan = now - dt;
        const k = clamp((now - pageBegan) / (still ? REDUCED : PAGE_FADE), 0, 1);
        for (const o of stack) if (o.s !== s) o.o = pagesFrom.get(o.s) * (1 - drawer(k));
        return over && k >= 1;
      });
    }

    // The pages over the lowest fade off it as far as their lists have gone, each gone by the middle, and ease there rather
    // than jump. `top`: the one that comes back as the lists do; the others only ever go. True once they're there.
    let held = null;
    function followPages(top, dt) {
      const next = stack[0], ease = 1 - Math.exp(-dt / 24);
      let there = true;
      for (const o of stack) {
        if (o === next) continue;
        const slot = slotOf(o.s);
        let want = !ready(next.s) ? 1 : slot ? Math.max(0, 1 - Math.abs(x + slot.at) / PAGE_GONE) : 0;
        if (o.s !== top) want = Math.min(want, o.o);
        o.o += (want - o.o) * ease;
        if (Math.abs(want - o.o) < 0.004) o.o = want; else there = false;
        if (!ready(next.s) || (o.s !== top && want > 0)) there = false;
      }
      return there;
    }

    // Where the fingers had the lists at `t`, between their steps too: the trackpad's come to a beat of their own, now two
    // to a frame, now three, and followed as they come the lists would shiver.
    function travelAt(t) {
      const { steps } = held;
      for (let i = steps.length - 1; i > 0; i--) {
        const a = steps[i - 1], b = steps[i];
        if (t >= b.t) return b.to;
        if (t > a.t) return a.to + ((b.to - a.to) * (t - a.t)) / (b.t - a.t);
      }
      return steps[0].to;
    }
    // The lists after the fingers: at their speed, and on a spring to their place, too stiff to feel. What was moved before
    // it was clear that this is a swipe is caught up with, not jumped to, and a change of speed is never a corner.
    function follow(now, dt) {
      const s = held.s, want = offsetFor(travelAt(now - BEHIND), nextTo(s, -1) !== null, nextTo(s, 1) !== null), t = Math.max(dt, 1) / 1000;
      const pace = (want - held.at) / t, d = x - held.at, c = speed - pace + GRIP * d, e = Math.exp(-GRIP * t);
      x = clamp(want + (d + c * t) * e, -1, 1);
      speed = pace + (speed - pace - GRIP * c * t) * e;
      held.at = want;
      beside();
      followPages(s, dt);
      return false;
    }
    // The space on the side the lists are pulled from, beside the one you're in, and its page under yours.
    function beside() {
      const s = held.s, side = x > 0 ? -1 : x < 0 ? 1 : 0, other = side ? nextTo(s, side) : null;
      slots = slots.filter((o) => o.s === s || (o.s === other && o.at === side));
      if (other === null) return;
      if (!slotOf(other)) slots.push({ s: other, at: side, o: 1 });
      if (stack[0].s === other) return;
      if (stack[0].s === s && stack[1]?.s === other) under(other);
      else stack = [{ s: other, o: 1 }, ...stack.filter((o, i) => o.s !== other && (i > 0 || o.s === s))];
    }

    const api = {
      prepare, ready,
      get moving() { return moving; },
      // Every space's parts again at the window's size now.
      resized() { measure(); parts.forEach((p, s) => { if (p.key) prepare(s); }); },

      // To a space by a dot, a key or a button; call once `current()` is the new one. `from` is the one left.
      switchTo(s, from, v = null) {
        left = s < count ? s : from;
        const mine = ++turn, swiped = v !== null;
        begin(from);
        held = null;
        const go = () => {
          if (mine !== turn) return;
          if (!slotOf(s) || !swiped) {
            hold();
            // Beside the one on screen, on the side it comes from; the one it cuts short goes on out the other way.
            const old = slotOf(from) || slots[0], at = old.at + Math.sign(s - old.s), there = slotOf(s);
            if (s !== old.s && (!there || Math.abs(there.at - at) > 0.001)) {
              slots = slots.filter((o) => o.s !== s && Math.abs(o.at - at) > 0.001);
              slots.push({ s, at, o: 1 });
            }
          }
          land(s, swiped);
        };
        // A swipe never waits. A press waits a moment for pictures not here yet.
        if (swiped || (upToDate(from) && upToDate(s))) { prepare(s); go(); }
        else Promise.race([Promise.all([prepare(from), prepare(s)]), new Promise((r) => setTimeout(r, 700))]).then(go);
      },

      // Fingers down on the lists, wherever they're drawn, at `now`. Returns the travel that puts them there, in widths.
      grab(now = performance.now()) {
        stop();
        hold();
        turn++;
        const s = current();
        begin(s);
        if (!slotOf(s)) { x = speed = 0; slots = [{ s, at: 0, o: 1 }]; stack = [{ s, o: 1 }]; }
        const slot = slotOf(s);
        // Counted from the space you're in from here on.
        x += slot.at;
        const off = slot.at;
        slots.forEach((o) => { o.at -= off; o.o = 1; delete o.share; });
        const travel = travelFor(x, nextTo(s, -1) !== null, nextTo(s, 1) !== null);
        held = { s, at: x, steps: [{ t: now - BEHIND, to: travel }] };
        draw();
        return travel;
      },
      // The fingers have brought them to `travel` at `now`. Returns the offset that makes; the lists come after it.
      pull(travel, now = performance.now()) {
        const s = held.s, next = offsetFor(travel, nextTo(s, -1) !== null, nextTo(s, 1) !== null);
        held.want = next;
        if (reduce.matches) return next;
        held.steps.push({ t: Math.max(now, held.steps[held.steps.length - 1].t + 0.01), to: travel });
        if (held.steps.length > 16) held.steps.shift();
        const n = nextTo(s, next > 0 ? -1 : 1);
        if (next && n !== null) prepare(n);
        if (!run) start(follow);
        return next;
      },
      // Whether there's a space on the side the lists are pulled from, rather than a rubber band.
      open: (at) => !!held && nextTo(held.s, at > 0 ? -1 : 1) !== null,
      // Let go at `v` px a second. Says which way it lands.
      release(v, width, thrown = false) {
        if (!held) return 0;
        const s = held.s;
        let to = landing(held.want || 0, v, thrown ? 0 : FLICK);
        const next = to ? nextTo(s, to) : null;
        if (next === null) to = 0;
        if (reduce.matches) x = speed = 0;
        if (to) { held = null; commit(next, v / width); }
        else land(s, true);
        return to;
      },
    };
    return api;
  }

  // ---------------------------------------------------------------------------------------------------------------
  // Fingers. A page is never told when they lift from the trackpad: the wheel's steps go straight on into the momentum
  // macOS adds. So a swipe is let go when it has gone the whole way, when nothing comes for a moment, or when its steps
  // die away as evenly as only momentum does; what's left of the momentum is then swallowed, until something in it says
  // fingers are at it again. A swipe isn't let run into the end of its way either: where what's left of it is just enough
  // for the landing to slow down in from this speed, it lands.
  // ---------------------------------------------------------------------------------------------------------------
  const COAST = 0.3;        // s of its speed that momentum still goes, about
  const QUIET = 110;        // ms without a step: the fingers rest or have lifted
  const LIFTED = 50;        // The same after a flick: fingers that fast don't stop dead, and momentum comes every frame
  const TURN_GAP = 250;     // ms: a mouse wheel's turn is over

  // `roll(y)`: the page goes on down by `y`, or what's under the fingers does.
  function fingers({ win, width, inside, stage, step, roll = (y) => scrollBy({ top: y, behavior: "instant" }) }) {
    let state = "idle", ax = 0, ay = 0, blocked = false, travel = 0, samples = [], timer = 0, lastTime = -1e9, turned = -1e9, low = Infinity, high = 0, peak = 0, fading = [];

    const speed = (now, span) => {
      const recent = samples.filter((q) => now - q.t <= span);
      if (recent.length < 2 || now <= recent[0].t) return 0;
      return (recent.slice(1).reduce((n, q) => n + q.d, 0) / (now - recent[0].t)) * 1000;
    };
    // How far the fingers had gone by `t`, between steps too.
    const gone = (t) => {
      let sum = 0;
      for (let i = 1; i < samples.length; i++) {
        const q = samples[i], p = samples[i - 1];
        if (q.t <= t) sum += q.d;
        else return sum + (q.d * Math.max(0, t - p.t)) / (q.t - p.t || 1);
      }
      return sum;
    };
    // Momentum dies away evenly: each 48 ms carries the same share of the 48 before it, for as long as it lasts. Fingers
    // hold their speed, or slow harder with every step until they stand still.
    const momentum = (now) => {
      if (now - samples[0].t < 96) return false;
      const end = gone(now), middle = gone(now - 48), start = gone(now - 96);
      const k = (end - middle) / (middle - start);
      if (!(k > 0.6 && k < 0.98)) { fading = []; return false; }
      fading.push({ t: now, k });
      const all = fading.map((q) => q.k), span = now - fading[0].t;
      if (Math.max(...all) - Math.min(...all) > 0.07) { fading.shift(); return false; }
      return span >= 56 && fading.length >= 4;
    };
    const lastSpeed = () => (samples.length ? speed(samples[samples.length - 1].t, VELOCITY_WINDOW) : 0);
    const quietFor = () => (Math.abs(lastSpeed()) >= FLICK ? LIFTED : QUIET);
    // Lets go once nothing has come for long enough. Fired late, the page was busy, and steps may be waiting behind it.
    const listen = (wait) => {
      const due = performance.now() + wait;
      clearTimeout(timer);
      timer = setTimeout(() => {
        if (state !== "tracking") return;
        if (performance.now() - due > 20) listen(16); else letGo(lastSpeed());
      }, wait);
    };
    const letGo = (v, thrown = false) => { clearTimeout(timer); state = "released"; low = Infinity; high = Math.abs(v); samples = samples.slice(-1); stage.release(v, width(), thrown); };
    const track = (now, dx) => {
      state = "tracking";
      travel = stage.grab(now) * width() + dx;
      samples = [{ t: now, d: dx }];
      peak = 0; fading = [];
      stage.pull(travel / width(), now);
    };
    const move = (now, dx) => {
      travel += dx;
      samples.push({ t: now, d: dx });
      if (samples.length > 40) samples.shift();
      return stage.pull(travel / width(), now);
    };

    win.addEventListener("wheel", (e) => {
      if (e.ctrlKey) return; // A pinch
      const now = e.timeStamp, gap = now - lastTime, dx = -e.deltaX, dy = -e.deltaY;
      const wheel = Math.abs(e.wheelDeltaX || 0);
      const mouse = e.deltaMode !== 0 || (wheel > 0 && wheel % 120 === 0 && Math.abs(wheel - 3 * Math.abs(dx)) > 1);
      if (mouse) {
        if (Math.abs(dx) <= Math.abs(dy) || !inside(e.clientX, e.clientY)) return;
        e.preventDefault();
        if (now - turned > TURN_GAP) step(dx > 0 ? -1 : 1);
        turned = now;
        return;
      }
      lastTime = now;
      // A new swipe, hard on the heels of the last.
      if (state === "tracking" && gap > quietFor()) letGo(lastSpeed());
      if (gap > (state === "released" ? LIFTED + 10 : QUIET)) state = "idle";
      if (state === "idle") {
        if (!inside(e.clientX, e.clientY)) { state = "passing"; return; }
        state = "deciding"; ax = ay = 0; blocked = false;
      }
      switch (state) {
        case "deciding": {
          if (!e.cancelable) { state = "passing"; return; }
          ax += dx; ay += dy;
          // A step straight up or down is the page's from the start; anything else is held until its way is clear.
          if (blocked || dx !== 0) { e.preventDefault(); blocked = true; }
          if (Math.hypot(ax, ay) < DECIDE) return;
          if (Math.abs(ay) <= Math.abs(ax) * STEEPEST) { track(now, ax); break; }
          state = blocked ? "scrolling" : "passing";
          if (blocked) roll(-ay);
          return;
        }
        // The page's after all, but its first step was held, and a browser may keep the rest from the page for that.
        case "scrolling": e.preventDefault(); roll(e.deltaY); return;
        case "passing": return;
        case "tracking": {
          e.preventDefault();
          const at = move(now, dx), v = speed(now, VELOCITY_WINDOW);
          const left = 1 - Math.abs(at), pace = Math.abs(v) / width();
          if (left <= 0 || (at > 0 === v > 0 && pace >= (left * SOFT) / 2 && landing(at, v, FLICK) && stage.open(at))) { letGo(v); return; }
          peak = Math.max(peak, Math.abs(v));
          if (momentum(now)) {
            // Thrown at a flick's speed, whatever it has slowed to by the time it's known for one.
            if (peak >= FLICK && Math.abs(v) >= FLICK / 2) { letGo(v, true); return; }
            // Too slow for one: let go already if it lands on the same side now and where it would come to rest, so it
            // doesn't creep there first. Fingers slowing to a stop look the same, and it's right for them too.
            if (Math.abs(v) < FLICK && landing(at, 0, FLICK) === landing(at + (v * COAST) / width(), 0, FLICK)) { letGo(v); return; }
          }
          break;
        }
        case "released": {
          e.preventDefault();
          samples.push({ t: now, d: dx });
          if (samples.length > 40) samples.shift();
          const v = speed(now, 50);
          if (samples.length < 4) return;
          const was = low;
          // Let go on the way, the fingers may still be on it and going faster: the same swipe, until it has slowed.
          if (Math.abs(v) > high) { high = Math.abs(v); low = v; return; }
          if (Math.abs(v) < Math.abs(low)) low = v;
          // Turned round, or picking up speed again: momentum does neither.
          const turnedRound = Math.abs(v) > 60 && was !== Infinity && Math.sign(v) !== Math.sign(was) && was !== 0;
          if (!turnedRound && (Math.abs(low) > high * 0.6 || Math.abs(v) <= Math.abs(low) * 1.6 + 250)) return;
          track(now, dx);
          break;
        }
      }
      if (state === "tracking") listen(quietFor());
    }, { passive: false });

    // A finger on the glass does say when it lifts.
    let touch = null, dragged = false;
    win.addEventListener("pointerdown", (e) => {
      dragged = false;
      if (e.pointerType === "mouse" || !e.isPrimary || !inside(e.clientX, e.clientY)) return;
      touch = { id: e.pointerId, x: e.clientX, y: e.clientY, on: false };
    });
    win.addEventListener("pointermove", (e) => {
      if (!touch || e.pointerId !== touch.id) return;
      const dx = e.clientX - touch.x;
      if (!touch.on) {
        if (Math.hypot(dx, e.clientY - touch.y) < DECIDE) return;
        if (Math.abs(e.clientY - touch.y) > Math.abs(dx) * STEEPEST) { touch = null; return; }
        touch.on = true; dragged = true;
        win.setPointerCapture(e.pointerId);
        track(e.timeStamp, dx);
      } else move(e.timeStamp, dx);
      touch.x = e.clientX;
    });
    const lift = (e) => {
      if (!touch || e.pointerId !== touch.id) return;
      const on = touch.on;
      touch = null;
      if (!on) return;
      samples.push({ t: e.timeStamp, d: 0 });
      letGo(e.type === "pointerup" ? speed(e.timeStamp, VELOCITY_WINDOW) : 0);
      state = "idle";
    };
    win.addEventListener("pointerup", lift);
    win.addEventListener("pointercancel", lift);
    // The press that swiped isn't also a click on the row it began on.
    win.addEventListener("click", (e) => { if (dragged) { dragged = false; e.preventDefault(); e.stopPropagation(); } }, true);
  }

  // ---------------------------------------------------------------------------------------------------------------
  // The window on whole pixels, its sidebar's edge and its height too. Between them a browser puts what moves in one
  // place and the pictures at rest in another, and the sidebar jumps by a pixel as each takes over. Whole pixels of the
  // page, not only of the screen: WebKit lays a canvas on nothing finer, and on a sharp screen those are two each.
  // ---------------------------------------------------------------------------------------------------------------
  // `step`: what its width is a multiple of, so its parts and its height are whole too.
  function seat(win, step = 16) {
    const box = win.parentElement, css = win.style, dpr = devicePixelRatio, whole = Math.round(dpr);
    // How many of the page's own pixels a CSS one is: 1, or the zoom, which the ratio has in it (2.2 is a sharp screen at 110%).
    // 3 is a phone's screen or a sharp one at 150%: every other CSS pixel is whole on both.
    const k = whole === 3 && Math.abs(dpr - 3) < 0.01 ? 0.5 : Math.abs(dpr - whole) < 0.01 ? 1 : dpr / (dpr > 1.3 ? 2 : 1);
    css.width = css.left = css.top = "";
    const r = win.getBoundingClientRect();
    const x = r.left + box.scrollLeft + scrollX, y = r.top + scrollY;
    // A hair past the whole: lengths are cut to 1/64, and a hair short of it is a pixel off to whoever rounds down.
    const hair = 0.02 / k;
    const w = (Math.floor((r.width * k + 0.05) / step) * step) / k + hair;   // 16: 3/16 of it the sidebar, 10/16 of it the height
    css.width = `${w}px`;
    css.left = `${Math.round((x + (r.width - w) / 2) * k) / k - x + hair}px`;
    css.top = `${Math.round(y * k) / k - y + hair}px`;
  }

  return { create, fingers, seat, rules: { offsetFor, travelFor, landing, spring, drawer } };
})();
