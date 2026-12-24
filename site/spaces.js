// Switching spaces as Kavoom does it. The lists ride side by side, one sidebar width apart, under the fingers or on the
// app's own curves; the window's color, the name in the top row and the dots go as far as the lists have come; the page
// that leaves fades off the next one, which stands whole under it. Every number here is the app's
// (`SpaceSwipe` in SidebarView.swift, `Tokens.Motion` in Tokens.swift).
//
// One value says where everything is: `x`, how far the lists are from home, in sidebar widths. Fingers set it, a spring
// or a curve moves it, and whatever comes next picks it up from where it is drawn.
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
  const TOP_SPEED = 7.4;        // The fastest a landing goes, in widths a second
  const SETTLE = 0.16;          // s: the landing spring's length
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
  // The landing's spring: critically damped, so it carries on at the fingers' speed and never overshoots, and never
  // faster than TOP_SPEED. `d` is how far it has to go (signed), `v` the speed now. Returns d(t), t in seconds.
  function spring(d, v) {
    if (!d) return () => 0;
    const natural = (2 * Math.PI) / SETTLE, top = TOP_SPEED / Math.abs(d);
    const w = Math.min(natural, Math.E * top);
    const peak = (u) => (u < w / 2 ? (w - u) * Math.exp(-(w - 2 * u) / (w - u)) : u);
    let u = Math.min(-v / d, w);
    if (u > 0 && peak(u) > top) {
      let lo = 0, hi = u;
      for (let i = 0; i < 40; i++) { const m = (lo + hi) / 2; if (peak(m) > top) hi = m; else lo = m; }
      u = lo;
    }
    return (t) => d * (1 + (w - u) * t) * Math.exp(-w * t);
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
  // ---------------------------------------------------------------------------------------------------------------
  function create({ win, count, dots: dotAt, ink, sidebar, size, art, rest, commit, moved, current, reduce }) {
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

    const url = (b) => `/ui/${b}.webp`, set = (b) => `/ui/${b}.webp 1x, /ui/${b}@2x.webp 2x`;
    const load = async (b) => { const i = new Image(); i.alt = ""; i.decoding = "sync"; i.srcset = set(b); i.src = url(b); await i.decode(); return i; };
    // The sidebar at the pixels it's drawn at, so it's as sharp sliding as it is at rest.
    const pixels = () => {
      const r = win.getBoundingClientRect();
      return [Math.max(1, Math.round((r.width * sidebar / W) * devicePixelRatio)), Math.max(1, Math.round(r.height * devicePixelRatio))];
    };

    // Space `s`'s parts made ready as it looks now. The old ones stay until the new ones can be shown.
    function prepare(s) {
      const want = art(s), [w, h] = pixels(), key = `${want.key}@${w}x${h}`, part = parts[s];
      if (part.key === key) return Promise.resolve(true);
      if (part.making && part.making.key === key) return part.making.done;
      const making = { key };
      making.done = (async () => {
        try {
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
      if (total && !reduce.matches) moved?.(parts.map((_, s) => (shares.find((o) => o.s === s)?.share || 0) / total));
      parts.forEach((part, s) => {
        // The grounds: one whole, the other over it by its share, so the colors mix and never let the back through.
        const i = shares.findIndex((o) => o.s === s);
        part.ground.style.opacity = i < 0 ? 0 : i === 0 ? 1 : shares[i].share / total;
        part.ground.style.zIndex = i < 0 ? 0 : i + 1;
        const slot = slotOf(s);
        const seen = slot && Math.abs(slot.at + x) < 1.001;
        part.list.style.opacity = seen ? slot.o * (slot.share !== undefined ? slot.share : 1) : 0;
        part.list.style.transform = seen ? `translate3d(${(slot.share !== undefined ? 0 : slot.at + x) * 100}%, 0, 0)` : "translate3d(-100%, 0, 0)";
        const p = stack.findIndex((o) => o.s === s);
        part.page.style.zIndex = p < 0 ? 0 : p + 1;
        part.page.style.opacity = p < 0 ? 0 : p === 0 || !ready(stack[0].s) ? 1 : stack[p].o;
      });
      drawDots();
    }

    // A quiet dot for each space; the one you're in stretches into a short pill in full ink. Drawn, not laid out: a
    // browser would round their edges to whole pixels, a pixel off the picture's.
    function drawDots() {
      const [w, h] = pixels(), u = h / H;
      if (dotRow.width !== w || dotRow.height !== h) { dotRow.width = w; dotRow.height = h; }
      const g = dotRow.getContext("2d"), [x0, y0, x1, y1] = DOTS;
      g.clearRect(x0 * u, y0 * u, (x1 - x0) * u, (y1 - y0) * u);
      dotAt.forEach(([cx, cy], s) => {
        const slot = slotOf(s), share = slot ? shareOf(slot) : 0, wide = 7 + 12 * share;
        g.fillStyle = `rgba(${ink()}, ${0.288 + 0.572 * share})`;
        g.beginPath(); g.roundRect((cx - wide / 2) * u, (cy - 3.5) * u, wide * u, 7 * u, 3.5 * u); g.fill();
      });
    }

    function begin(s) {
      if (moving) return;
      moving = true;
      origin = s;
      x = 0;
      slots = [{ s, at: 0, o: 1 }];
      stack = [{ s, o: 1 }];
      prepare(s);
      draw();
    }
    async function finish() {
      const mine = ++leaving;
      run = null; held = null;
      const s = current();
      x = 0; slots = [{ s, at: 0, o: 1 }]; stack = [{ s, o: 1 }];
      draw();
      await rest();
      if (mine !== leaving || run || held) return;
      moving = out = false;
      win.removeAttribute("data-moving");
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
      last = now;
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

    // To `s`, its slot home. After a swipe `v` is the fingers' speed (widths a second), and both lists stay solid;
    // otherwise the list that leaves fades, so the two never compete.
    function land(s, v = null) {
      const slot = slotOf(s), from = x, to = -slot.at, back = s === held?.s;
      const still = reduce.matches;
      const pull = v === null ? null : spring(from - to, v);
      const length = still ? REDUCED : SWITCH;
      if (still) slots.forEach((o) => { o.share = shareOf(o); });
      const shares = slots.map((o) => o.share), fades = slots.map((o) => o.o);
      if (!back) under(s);
      const pagesFrom = new Map(stack.map((o) => [o.s, o.o]));
      let began = null, pageBegan = null;
      const pageLength = still ? REDUCED : PAGE_FADE * (v === null ? 1 : clamp(Math.abs(from - to), 0.35, 1));
      start((now, dt) => {
        if (began === null) began = now - dt;
        const t = now - began;
        let home;
        if (still) {
          const k = clamp(t / length, 0, 1);
          slots.forEach((o, i) => { o.share = shares[i] + ((o.s === s ? 1 : 0) - shares[i]) * k; });
          home = k >= 1;
        } else if (pull) {
          const d = pull(t / 1000);
          x = to + d;
          home = Math.abs(d) < 0.0015;
        } else {
          x = from + (to - from) * drawer(t / length);
          slots.forEach((o, i) => { o.o = o.s === s ? fades[i] + (1 - fades[i]) * easeOut(t / LIST_FADE) : fades[i] * (1 - easeOut(t / LIST_FADE)); });
          home = t >= length;
        }
        if (back) { followPages(dt); return home && stack.every((o, i) => i === 0 || o.s !== s || o.o > 0.995); }
        // The page only starts to go once there's one under it.
        if (!ready(s)) return home && t > 4000;
        if (pageBegan === null) pageBegan = now - dt;
        const k = clamp((now - pageBegan) / pageLength, 0, 1);
        for (const o of stack) if (o.s !== s) o.o = pagesFrom.get(o.s) * (1 - drawer(k));
        return home && k >= 1;
      });
    }

    // While fingers hold the lists: the page you're on fades off the one coming, gone by the middle. Caught mid-way it
    // eases to where the fingers have it rather than jumping there.
    let held = null;
    function followPages(dt) {
      if (!held) return true;
      const top = stack.find((o) => o.s === held.s), next = stack[0];
      for (const o of stack) if (o !== top && o !== next) o.o *= Math.exp(-dt / 40);
      if (!top || top === next) return true;
      const want = ready(next.s) ? Math.max(0, 1 - Math.min(1, Math.abs(x + slotOf(held.s).at)) / PAGE_GONE) : 1;
      if (!ready(next.s)) held.catching = true;
      if (held.catching && dt) {
        top.o += (want - top.o) * (1 - Math.exp(-dt / 30));
        if (Math.abs(want - top.o) < 0.01) { top.o = want; held.catching = false; }
      } else if (!held.catching) top.o = want;
      return !held.catching;
    }

    const api = {
      prepare, ready,
      get moving() { return moving; },
      // Every space's parts again at the window's size now.
      resized() { parts.forEach((p, s) => { if (p.key) prepare(s); }); },

      // To a space by a dot, a key or a button; call once `current()` is the new one. `from` is the one left.
      switchTo(s, from, v = null) {
        const mine = ++turn;
        begin(from);
        held = null;
        const go = () => {
          if (mine !== turn) return;
          if (!slotOf(s) || v === null) {
            // Beside the one on screen, on the side it comes from; the one it cuts short goes on out the other way.
            const old = slotOf(from) || slots[0], at = old.at + Math.sign(s - old.s), there = slotOf(s);
            if (s !== old.s && (!there || Math.abs(there.at - at) > 0.001)) {
              slots = slots.filter((o) => o.s !== s && Math.abs(o.at - at) > 0.001);
              slots.push({ s, at, o: 1 });
            }
          }
          land(s, v);
        };
        // A swipe never waits. A press waits a moment for pictures not here yet.
        if (v !== null || (upToDate(from) && upToDate(s))) { prepare(s); go(); }
        else Promise.race([Promise.all([prepare(from), prepare(s)]), new Promise((r) => setTimeout(r, 700))]).then(go);
      },

      // Fingers down on the lists, wherever they're drawn. Returns the travel that puts them there, in widths.
      grab() {
        stop();
        turn++;
        const s = current();
        begin(s);
        if (!slotOf(s)) { x = 0; slots = [{ s, at: 0, o: 1 }]; stack = [{ s, o: 1 }]; }
        const slot = slotOf(s);
        // Counted from the space you're in from here on.
        x += slot.at;
        const off = slot.at;
        slots.forEach((o) => { o.at -= off; o.o = 1; delete o.share; });
        held = { s, catching: stack.length > 1 };
        return travelFor(x, s > 0, s < count - 1);
      },
      // Moved: the lists at `travel`. Returns the offset.
      pull(travel) {
        const s = held.s, next = offsetFor(travel, s > 0, s < count - 1);
        if (reduce.matches) { held.x = next; return next; }
        x = next;
        const side = x > 0 ? -1 : x < 0 ? 1 : 0, n = s + side;
        const other = side && n >= 0 && n < count ? n : null;
        slots = slots.filter((o) => o.s === s || (o.s === other && o.at === side));
        if (other !== null) {
          if (!slotOf(other)) slots.push({ s: other, at: side, o: 1 });
          // The page you're on over the one coming.
          if (stack[0].s !== other) {
            if (stack[0].s === s && stack[1]?.s === other) under(other);
            else {
              const rest = stack.filter((o, i) => o.s !== other && (i > 0 || o.s === s));
              stack = [{ s: other, o: 1 }, ...rest];
            }
          }
          prepare(other);
        }
        // Drawn once a frame, however many steps the fingers sent.
        if (!run) start((_, dt) => { followPages(dt); return false; });
        return x;
      },
      // Let go at `v` px a second. Says which way it lands.
      release(v, width, thrown = false) {
        if (!held) return 0;
        const s = held.s, at = reduce.matches ? held.x || 0 : x;
        let way = landing(at, v, thrown ? 0 : FLICK);
        if (s + way < 0 || s + way >= count) way = 0;
        if (reduce.matches) x = 0;
        if (way) { held = null; commit(s + way, v / width); }
        else { land(s, v / width); }
        return way;
      },
    };
    return api;
  }

  // ---------------------------------------------------------------------------------------------------------------
  // Fingers. A page is never told when they lift from the trackpad: the wheel's steps go straight on into the momentum
  // macOS adds. So a swipe is let go when it has gone the whole way, when nothing comes for a moment, or when its steps
  // die away as evenly as only momentum does; what's left of the momentum is then swallowed, until something in it says
  // fingers are at it again.
  // ---------------------------------------------------------------------------------------------------------------
  const QUIET = 110;        // ms without a step: the fingers rest or have lifted
  const LIFTED = 50;        // The same after a flick: fingers that fast don't stop dead, and momentum comes every frame
  const TURN_GAP = 250;     // ms: a mouse wheel's turn is over

  function fingers({ win, width, inside, stage, step }) {
    let state = "idle", ax = 0, ay = 0, blocked = false, travel = 0, samples = [], timer = 0, lastTime = -1e9, turned = -1e9, low = Infinity, peak = 0, fading = [];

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
    const letGo = (v, thrown = false) => { clearTimeout(timer); state = "released"; low = Infinity; samples = samples.slice(-1); stage.release(v, width(), thrown); };
    const track = (now, dx) => {
      state = "tracking";
      travel = stage.grab() * width() + dx;
      samples = [{ t: now, d: dx }];
      peak = 0; fading = [];
      stage.pull(travel / width());
    };
    const move = (now, dx) => {
      travel += dx;
      samples.push({ t: now, d: dx });
      if (samples.length > 40) samples.shift();
      return stage.pull(travel / width());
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
          if (blocked) scrollBy({ top: -ay, behavior: "instant" });
          return;
        }
        // The page's after all, but its first step was held, and a browser may keep the rest from the page for that.
        case "scrolling": e.preventDefault(); scrollBy({ top: e.deltaY, behavior: "instant" }); return;
        case "passing": return;
        case "tracking": {
          e.preventDefault();
          const at = move(now, dx), v = speed(now, VELOCITY_WINDOW);
          if (Math.abs(at) >= 1) { letGo(v); return; }
          peak = Math.max(peak, Math.abs(v));
          // Thrown at a flick's speed, whatever it has slowed to by the time it's known for one.
          if (momentum(now) && peak >= FLICK && Math.abs(v) >= FLICK / 2) { letGo(v, true); return; }
          break;
        }
        case "released": {
          e.preventDefault();
          samples.push({ t: now, d: dx });
          if (samples.length > 40) samples.shift();
          const v = speed(now, 50);
          if (samples.length < 4) return;
          const was = low;
          if (Math.abs(v) < Math.abs(low)) low = v;
          // Turned round, or picking up speed again: momentum does neither.
          const turnedRound = Math.abs(v) > 60 && was !== Infinity && Math.sign(v) !== Math.sign(was) && was !== 0;
          if (!turnedRound && Math.abs(v) <= Math.abs(low) * 1.6 + 250) return;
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
