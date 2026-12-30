// What moves on the page, besides a switch between spaces (spaces.js). Two things move here: the dome, which rises and
// sets, and Kavoom, which moves as the app does. Nothing here is needed to read the page: without it, or with Reduce
// Motion, everything stands where it ends up.
window.KavoomMotion = (() => {
  "use strict";
  const reduce = matchMedia("(prefers-reduced-motion: reduce)");
  const { drawer } = window.KavoomSpaces.rules;
  // The app's own (`Tokens.Motion`): a drawer or a folder coming out and going back, a panel showing up and going.
  const DRAWER = "cubic-bezier(0.32, 0.72, 0, 1)", OUT = "cubic-bezier(0.23, 1, 0.32, 1)";
  const OPENS = 260, SHUTS = 200, ENTER = 180, EXIT = 120, STATE = 160;
  const clamp = (v, a, b) => Math.min(Math.max(v, a), b);

  // ---------------------------------------------------------------------------------------------------------------
  // A folder or a group opening and shutting, out of the two pictures of the sidebar with it open and shut. What's
  // below it glides as far as it does in the app, uncovering its pages, which fade in; its wash keeps its round foot.
  // The sidebar's ground doesn't change from top to bottom, so a strip of it lies as well anywhere.
  // ---------------------------------------------------------------------------------------------------------------
  const FOOT = 752;             // Where the list ends and the row with the dots begins
  const EMPTY = [692, 708];     // Rows of the window with nothing on them, in every state
  const LEFT = 10;              // What begins left of this is in no folder

  // Where the two states part. `open` and `shut` are the states' buttons; null if they aren't one container apart.
  function folding(open, shut, id) {
    const read = (hot) => {
      const all = hot.filter((h) => h.t === "row" || h.t === "tog" || h.t === "new").sort((a, b) => a.r[1] - b.r[1]);
      const at = all.findIndex((h) => h.t === "tog" && h.id === id), next = all.findIndex((h, i) => i > at && h.r[0] < LEFT);
      if (at < 0 || next < 0) return null;
      const last = all[next - 1].r;
      return { top: all[at].r[1], bottom: last[1] + last[3], next: all[next].r[1], what: all[next].l };
    };
    const o = read(open), s = read(shut);
    if (!o || !s || o.top !== s.top || o.what !== s.what || o.next <= s.next) return null;
    // Cut under the wash and over the line that parts the pinned pages from the tabs.
    const over = Math.min(o.next - o.bottom, s.next - s.bottom) - 5;
    if (over < 1) return null;
    return { top: o.top - 5, open: o.next - over, shut: s.next - over, foot: o.next - over - (o.bottom - 7) };
  }

  // `lay` is the element with the sidebar's two pictures, `pictures` what shows one of them at rest (main.js).
  function fold(lay, [W, H], pictures) {
    const canvas = document.createElement("canvas"), g = canvas.getContext("2d");
    canvas.className = "fold"; canvas.hidden = true;
    lay.append(canvas);
    let job = null, frame = 0, turn = 0;
    const kept = new Map();
    const picture = (b) => {
      const url = `/ui/${b}${devicePixelRatio > 1 ? "@2x" : ""}.webp`;
      if (!kept.has(url)) {
        const i = new Image();
        i.src = url;
        kept.set(url, i.decode().then(() => i, (e) => { kept.delete(url); throw e; }));
        if (kept.size > 12) kept.delete(kept.keys().next().value);
      }
      return kept.get(url);
    };

    function draw() {
      const { open, shut, at, p } = job, w = canvas.width, h = canvas.height, u = h / H;
      const y = (v) => Math.round(v * u), gone = (at.open - at.shut) * p;
      const strip = (img, from, to, where, high = to - from) => {
        if (to - from < 0.1) return;
        const k = img.naturalHeight / H;
        g.drawImage(img, 0, from * k, img.naturalWidth, (to - from) * k, 0, y(where), w, y(where + high) - y(where));
      };
      g.globalAlpha = 1;
      g.drawImage(shut, 0, 0, w, h);
      if (p > 0) {
        strip(shut, EMPTY[0], EMPTY[1], at.shut, FOOT - at.shut);
        g.globalAlpha = p;
        const foot = at.shut + gone - at.foot;
        strip(open, at.top, foot, at.top);
        strip(open, at.open - at.foot, at.open, foot);
        g.globalAlpha = 1;
        strip(shut, at.shut, FOOT - gone, at.shut + gone);
      }
    }
    // The picture itself takes over, just as the last frame left it.
    async function settle() {
      if (!job) return;
      const done = job;
      cancelAnimationFrame(frame);
      done.over = true;
      await pictures.put(done.to ? done.names[0] : done.names[1]);
      if (job === done) { job = null; canvas.hidden = true; }
    }
    function tick(now) {
      if (!job || job.over) return;
      const k = clamp((now - job.began) / job.length, 0, 1);
      job.p = job.from + (job.to - job.from) * drawer(k);
      draw();
      if (k >= 1) settle(); else frame = requestAnimationFrame(tick);
    }
    function toward(to) {
      const way = Math.abs(to - job.p);
      Object.assign(job, { from: job.p, to, began: performance.now(), length: (to ? OPENS : SHUTS) * Math.max(0.4, way) });
      cancelAnimationFrame(frame);
      frame = requestAnimationFrame(tick);
    }
    return {
      // `names`: the open picture's and the shut one's. False if it can't be played, and the pictures fade instead.
      async play(names, at, opening) {
        const mine = ++turn, to = opening ? 1 : 0;
        // Turned back on its way: from where it is.
        if (job && !job.over && job.names.join() === names.join()) { toward(to); return true; }
        let two;
        try { two = await Promise.all(names.map(picture)); } catch { return false; }
        if (mine !== turn) return true;
        await settle();
        if (mine !== turn) return true;
        const r = lay.getBoundingClientRect();
        canvas.width = Math.round(r.width * devicePixelRatio); canvas.height = Math.round(r.height * devicePixelRatio);
        g.imageSmoothingQuality = "high";
        job = { names, open: two[0], shut: two[1], at, p: 1 - to };
        draw();
        canvas.hidden = false;
        toward(to);
        return true;
      },
      // Something else is about to happen to the sidebar.
      flush() { turn++; return settle(); },
      warm(names) { names.forEach((n) => picture(n).catch(() => {})); },
    };
  }

  // ---------------------------------------------------------------------------------------------------------------
  // The mark of what's chosen, one for all the choices: it glides from one to the next, or stands between two of them.
  // ---------------------------------------------------------------------------------------------------------------
  function thumb(box, items) {
    const mark = document.createElement("span");
    mark.className = "thumb"; mark.setAttribute("aria-hidden", "true");
    box.prepend(mark);
    box.classList.add("has-thumb");
    let places = [], now = null;
    const put = (x, y, w, h) => { mark.style.transform = `translate(${x}px, ${y}px)`; mark.style.width = `${w}px`; mark.style.height = `${h}px`; };
    const show = () => {
      if (!now) return;
      const sum = [0, 0, 0, 0];
      now.forEach((share, i) => places[i].forEach((v, k) => { sum[k] += v * share; }));
      put(...sum);
    };
    const measure = () => { places = items.map((i) => [i.offsetLeft, i.offsetTop, i.offsetWidth, i.offsetHeight]); show(); };
    measure();
    new ResizeObserver(measure).observe(box);
    document.fonts?.ready.then(measure);
    return {
      // Nothing is: the next one starts in its place.
      clear() { now = null; },
      // How much of each is chosen; together, one.
      share(shares) { now = shares; mark.style.transition = "none"; show(); },
      to(i, glide = true) {
        const first = !now;
        now = items.map((_, n) => (n === i ? 1 : 0));
        mark.style.transition = glide && !first && !reduce.matches ? `transform ${STATE}ms ${OUT}, width ${STATE}ms ${OUT}` : "none";
        show();
      },
    };
  }

  // ---------------------------------------------------------------------------------------------------------------
  // Scenes: played once each time their picture comes into view, from the start, and put away once it has gone.
  // ---------------------------------------------------------------------------------------------------------------
  // `arm` sets the stage while nobody sees it, `play(wait)` plays it, `rest` leaves the page as it is without any of it.
  function scene(el, { arm, play, rest, share = 0.6 }) {
    let run = 0, armed = false;
    const stop = () => { run++; armed = false; rest(); };
    const start = async () => {
      armed = false;
      const mine = ++run;
      const wait = (ms) => new Promise((ok, no) => setTimeout(() => (mine === run ? ok() : no(stop)), ms));
      // Not while the page is going past.
      try { do await wait(120); while (scrolling()); await play(wait); if (mine === run) rest(); } catch (e) { if (e !== stop) { rest(); throw e; } }
    };
    new IntersectionObserver((all) => {
      const seen = all[all.length - 1];
      if (reduce.matches) return;
      if (!seen.isIntersecting) { run++; rest(); arm(); armed = true; }
      else if (armed && seen.intersectionRatio >= share) start();
    }, { threshold: [0, share] }).observe(el);
    reduce.addEventListener("change", () => { if (reduce.matches) stop(); });
    document.addEventListener("visibilitychange", () => { if (document.hidden && !armed) stop(); });
    return { stop };
  }
  const loaded = (el) => Promise.all([...el.querySelectorAll("img")].map((i) => i.decode().catch(() => {})));

  // The command bar: ⌘T, the word, letter by letter, and then what it finds.
  const cmd = document.querySelector('[data-scene="cmd"]');
  if (cmd) {
    const act = cmd.querySelector(".act"), panel = cmd.querySelector(".act-panel"), blank = cmd.querySelector(".act-blank"), key = cmd.querySelector("kbd");
    const beside = document.querySelector('[data-scene="split"]');
    // Where each letter ends in the picture, in points from the blank's left edge (42 pt into the panel, 62 wide).
    const LETTERS = [6, 10.6, 21.6, 33.4, 45.6, 62];
    scene(cmd, {
      arm() { act.classList.add("on"); panel.classList.add("field"); panel.style.opacity = "0"; blank.style.clipPath = ""; },
      rest() { act.classList.remove("on"); act.getAnimations({ subtree: true }).forEach((a) => a.cancel()); panel.classList.remove("field"); panel.style.opacity = ""; },
      async play(wait) {
        await loaded(act);
        // Side by side with the split, it waits for it: one thing at a time.
        await wait(beside && Math.abs(beside.offsetTop - cmd.offsetTop) < 4 ? 3300 : 700);
        key?.animate([{ transform: "none" }, { transform: "translateY(1px) scale(0.93)", offset: 0.4 }, { transform: "none" }], { duration: 220, easing: OUT });
        await wait(70);
        panel.style.opacity = "1";
        panel.animate([{ opacity: 0, transform: "scale(0.96)" }, { opacity: 1, transform: "none" }], { duration: ENTER, easing: OUT });
        await wait(420);
        for (const x of LETTERS) { blank.style.clipPath = `inset(0 0 0 ${(x / 62) * 100}%)`; await wait(95 + 30 * (x % 2)); }
        await wait(90);
        panel.classList.remove("field");
        await wait(500);
        act.animate([{ opacity: 1 }, { opacity: 0 }], { duration: EXIT, easing: OUT, fill: "forwards" });
        await wait(EXIT);
      },
    });
  }

  // Two pages in one window: a tab goes from the sidebar to the page's edge, and its page opens there. The new page's
  // edge goes only the last third of its way, as in the app.
  const split = document.querySelector('[data-scene="split"]');
  if (split) {
    const act = split.querySelector(".act"), base = split.querySelector(".act-base"), tab = split.querySelector(".act-tab"), pane = split.querySelector(".act-pane"), gap = split.querySelector(".act-gap"), drop = split.querySelector(".act-drop");
    scene(split, {
      arm() { act.classList.add("on"); },
      rest() { act.classList.remove("on"); act.getAnimations({ subtree: true }).forEach((a) => a.cancel()); },
      async play(wait) {
        await loaded(act);
        await wait(700);
        const go = (el, frames, duration, easing = OUT) => el.animate(frames, { duration, easing, fill: "forwards" });
        go(tab, [{ opacity: 0, transform: "none" }, { opacity: 0.88, transform: "scale(1.03)" }], STATE);
        go(gap, [{ opacity: 0 }, { opacity: 0.6 }], STATE);
        await wait(260);
        go(tab, [{ opacity: 0.88, transform: "scale(1.03)" }, { opacity: 0.88, transform: "translate(19.4cqw, -8cqw) scale(1.03)" }], 720, "cubic-bezier(0.5, 0, 0.15, 1)");
        await wait(430);
        go(drop, [{ opacity: 0 }, { opacity: 1 }], STATE);
        await wait(760);
        go(drop, [{ opacity: 1 }, { opacity: 0 }], EXIT);
        go(gap, [{ opacity: 0.6 }, { opacity: 0 }], EXIT);
        go(tab, [{ opacity: 0.88, transform: "translate(19.4cqw, -8cqw) scale(1.03)" }, { opacity: 0, transform: "translate(19.4cqw, -8cqw) scale(0.98)" }], EXIT);
        // The pane is 240 to 754 of the window's 1280 points.
        const clip = (right) => `inset(0 ${100 - (right / 1280) * 100}% 0 18.75%)`;
        go(pane, [{ opacity: 0, clipPath: clip(574) }, { opacity: 1, clipPath: clip(758) }], OPENS, DRAWER);
        go(base, [{ opacity: 1 }, { opacity: 0 }], OPENS, OUT);
        await wait(OPENS + 40);
      },
    });
  }

  // ---------------------------------------------------------------------------------------------------------------
  // Weight. Whatever answers the hand or the scroll goes there on a spring and takes up any new pull with the speed it
  // has. One loop for all of them, asleep when nothing moves.
  // ---------------------------------------------------------------------------------------------------------------
  const awake = new Set();
  let beat = 0, last = 0;
  function run(now) {
    const dt = Math.min((now - last) / 1000, 0.05), steps = Math.max(1, Math.ceil(dt * 240));
    last = now;
    for (const b of awake) {
      let still = true;
      for (let i = 0; i < b.x.length; i++) {
        for (let n = 0; n < steps; n++) {
          b.v[i] += ((b.goal[i] - b.x[i]) * b.stiff - b.v[i] * b.damp) * (dt / steps);
          b.x[i] += b.v[i] * (dt / steps);
        }
        if (Math.abs(b.goal[i] - b.x[i]) < 0.02 && Math.abs(b.v[i]) < 0.5) { b.x[i] = b.goal[i]; b.v[i] = 0; } else still = false;
      }
      b.apply(...b.x);
      if (still) awake.delete(b);
    }
    beat = awake.size ? requestAnimationFrame(run) : 0;
  }
  // `damp` 21 on 170 goes a little past and back, as a hand would; it never swings twice.
  function weight(count, apply, { stiff = 170, damp = 21 } = {}) {
    const zero = () => Array(count).fill(0), b = { x: zero(), v: zero(), goal: zero(), apply, stiff, damp };
    const wake = () => { awake.add(b); if (!beat) { last = performance.now(); beat = requestAnimationFrame(run); } };
    return {
      get x() { return b.x; },
      to(...goal) {
        if (reduce.matches) return;
        if (goal.some((g, i) => g !== b.goal[i])) { b.goal = goal; wake(); }
      },
      set(...x) { b.x = x; b.v = zero(); apply(...x); },
    };
  }
  const px = (v) => `${v.toFixed(2)}px`;
  // Where the pointer is, once a frame, for whoever is watching; null when it has left.
  const watchers = [];
  let pointer = null, told = 0;
  const tell = () => { told = 0; if (!reduce.matches) watchers.forEach((w) => w(pointer)); };
  const say = () => { if (!told) told = requestAnimationFrame(tell); };
  if (matchMedia("(hover: hover) and (pointer: fine)").matches) {
    addEventListener("pointermove", (e) => { if (e.pointerType === "mouse" || e.pointerType === "pen") { pointer = { x: e.clientX, y: e.clientY }; say(); } }, { passive: true });
    document.documentElement.addEventListener("pointerleave", () => { pointer = null; say(); });
    addEventListener("scroll", () => { if (pointer) say(); }, { passive: true });
  }

  // The sun leans toward the hand: its nearer bands further, its light furthest. The bands reach below the horizon, so
  // there's no foot to see.
  const hero = document.querySelector(".hero");
  if (hero) {
    const lean = weight(2, (x, y) => { hero.style.setProperty("--lx", x.toFixed(2)); hero.style.setProperty("--ly", y.toFixed(2)); }, { stiff: 60, damp: 13 });
    watchers.push((p) => {
      if (scrollY > innerHeight) return;
      if (!p) { lean.to(0, 0); return; }
      lean.to(clamp((p.x / innerWidth) * 2 - 1.2, -1, 1) * 10, clamp((p.y / innerHeight) * 2 - 1, -1, 1) * 10);
    });
  }

  // Chips give way to the hand and close behind it.
  document.querySelectorAll(".chips").forEach((list) => {
    const chips = [...list.children].map((el) => ({ el, body: weight(2, (x, y) => { el.style.transform = x || y ? `translate3d(${px(x)}, ${px(y)}, 0)` : ""; }) }));
    list.chips = chips;
    watchers.push((p) => {
      const r = list.getBoundingClientRect();
      // Not while the page goes past: they'd shake against it.
      const near = p && !scrolling() && p.x > r.left - 120 && p.x < r.right + 120 && p.y > r.top - 120 && p.y < r.bottom + 120;
      if (!near) { if (list.parted) { list.parted = false; chips.forEach((c) => c.body.to(0, 0)); } return; }
      if (list.classList.contains("due")) return;
      list.parted = true;
      for (const { el, body } of chips) {
        const x = r.left + el.offsetLeft - list.offsetLeft + el.offsetWidth / 2 - p.x, y = r.top + el.offsetTop - list.offsetTop + el.offsetHeight / 2 - p.y;
        // Under the pointer itself a chip holds still, to be read.
        const d = Math.hypot(x, y * 1.5) || 1, push = Math.max(0, 1 - d / 170) ** 2 * 26 * Math.min(1, d / 60);
        body.to((x / d) * push, ((y * 1.5) / d) * push);
      }
    });
  });

  // What Arc leaves comes over from its side, one thing after another, the first time it's seen.
  const arrive = document.querySelector("[data-arrive]");
  if (arrive && !reduce.matches && arrive.getBoundingClientRect().top > innerHeight) {
    arrive.classList.add("due");
    arrive.chips.forEach(({ el }, i) => el.style.setProperty("--i", i));
    const seen = new IntersectionObserver(([e]) => {
      if (!e.isIntersecting) return;
      seen.disconnect();
      arrive.classList.add("here");
      setTimeout(() => arrive.classList.remove("due", "here"), arrive.chips.length * 60 + 800);
    }, { threshold: 0.2 });
    seen.observe(arrive);
  }

  // A button draws a little toward a hand that comes for it.
  document.querySelectorAll(".btn:not(.btn-small)").forEach((el) => {
    const body = weight(2, (x, y) => { el.style.translate = x || y ? `${px(x)} ${px(y)}` : ""; });
    let drawn = false;
    watchers.push((p) => {
      const r = el.getBoundingClientRect(), x = p ? p.x - (r.left + r.right) / 2 + body.x[0] : 1e4, y = p ? p.y - (r.top + r.bottom) / 2 + body.x[1] : 1e4;
      const near = Math.abs(x) < r.width / 2 + 28 && Math.abs(y) < r.height / 2 + 28;
      if (near) body.to(clamp(x * 0.07, -8, 8), clamp(y * 0.16, -6, 6)); else if (drawn) body.to(0, 0);
      drawn = near;
    });
  });

  // In the bar above, one ground goes from link to link.
  const nav = document.querySelector(".top nav");
  if (nav) {
    const links = [...nav.children], mark = thumb(nav, links);
    links.forEach((a, i) => a.addEventListener("pointerenter", () => { mark.to(i); nav.classList.add("over"); }));
    nav.addEventListener("pointerleave", () => { nav.classList.remove("over"); mark.clear(); });
  }

  // The ground under the window wears the space's color, as much of each as there is of it in the window; the ground
  // behind the fan, the one under the hand. Each coat is a small picture, stretched by the graphics card (its layer
  // stays small): four as large as the page cost WebKit whole frames as they scrolled into view. `stops` are its opacities from top to bottom.
  function wear(ground, hues, stops) {
    const stays = ground.matches(".ground");
    const coats = hues.map((hue) => {
      const c = document.createElement("canvas");
      c.className = "coat"; c.width = 16; c.height = 256; c.setAttribute("aria-hidden", "true"); c.style.setProperty("--hue", hue); c.style.opacity = "0.000"; c.hidden = !stays;
      ground.append(c);
      return c;
    });
    const paint = () => coats.forEach((c) => {
      const g = c.getContext("2d"), fade = g.createLinearGradient(0, 0, 0, 256);
      stops.forEach(([at, o]) => fade.addColorStop(at, `rgba(0, 0, 0, ${o})`));
      g.globalCompositeOperation = "source-over"; g.clearRect(0, 0, 16, 256); g.fillStyle = fade; g.fillRect(0, 0, 16, 256);
      g.globalCompositeOperation = "source-in"; g.fillStyle = getComputedStyle(c).color; g.fillRect(0, 0, 16, 256);
    });
    paint();
    document.addEventListener("themechange", paint);
    const size = () => {
      const w = document.documentElement.clientWidth, h = ground.matches(".ground") ? 780 : ground.offsetHeight + 90;
      coats.forEach((c) => { c.style.transform = `scale(${w / 16}, ${h / 256})`; });
    };
    size();
    new ResizeObserver(() => requestAnimationFrame(size)).observe(ground);
    // Under a page, even a clear coat has WebKit keep all that's over it in layers, so one nobody sees isn't there.
    // Taking it away costs frames too: only while the page stands still, and never under the window (`stays`).
    const off = coats.map(() => 0);
    return (shares) => coats.forEach((c, i) => {
      const o = shares[i].toFixed(3), shown = +o > 0;
      if (c.style.opacity === o) return;
      clearTimeout(off[i]);
      if (shown && c.hidden) { c.hidden = false; c.getBoundingClientRect(); }
      if (!shown && !stays) { const hide = () => { if (scrolling()) off[i] = setTimeout(hide, 300); else c.hidden = true; }; off[i] = setTimeout(hide, 600); }
      c.style.opacity = o;
    });
  }

  // The day pulled down into the foot of the window, or up out of it, by hand. `turn(night)` lands it.
  function pull(frame, day, turn, taken) {
    let grip = null;
    const away = (e) => { const r = frame.getBoundingClientRect(); return Math.hypot(e.clientX - (r.left + r.right) / 2, r.bottom - e.clientY); };
    frame.addEventListener("pointerdown", (e) => {
      if (!e.isPrimary || e.button) return;
      const whole = Math.hypot(frame.offsetWidth / 2, frame.offsetHeight), now = getComputedStyle(day).clipPath.match(/circle\(([\d.]+)(px|%)/);
      const at = now ? (now[2] === "%" ? (now[1] / 100) * (Math.hypot(frame.offsetWidth, frame.offsetHeight) / Math.SQRT2) : Number(now[1])) : 0;
      grip = { id: e.pointerId, from: away(e), at: Math.min(at, whole), r: 0, whole, moved: false, was: [] };
    });
    frame.addEventListener("pointermove", (e) => {
      if (!grip || e.pointerId !== grip.id) return;
      const far = away(e) - grip.from;
      if (!grip.moved) {
        if (Math.abs(far) < 4) return;
        grip.moved = true; grip.from += far; taken(); frame.setPointerCapture(grip.id); frame.classList.add("held");
      }
      // From wherever it's taken there's enough of the picture to pull it all the way.
      grip.r = clamp(grip.at + (away(e) - grip.from) * 1.6, 0, grip.whole);
      grip.was.push([e.timeStamp, grip.r]);
      if (grip.was.length > 6) grip.was.shift();
      day.style.clipPath = `circle(${px(grip.r)} at 50% 100%)`;
    });
    const drop = (e) => {
      if (!grip || e.pointerId !== grip.id) return;
      const g = grip;
      grip = null;
      if (!g.moved) return;
      const [t, r] = g.was[0] || [0, g.r], speed = e.timeStamp - t < 160 ? (g.r - r) / Math.max(1, e.timeStamp - t) : 0;
      // Where it would have gone: thrown, it goes on.
      const night = g.r + speed * 220 < g.whole / 2;
      frame.classList.remove("held");
      void day.offsetWidth;
      day.style.clipPath = "";
      turn(night);
    };
    frame.addEventListener("pointerup", drop);
    frame.addEventListener("pointercancel", drop);
  }

  // ---------------------------------------------------------------------------------------------------------------
  // The scroll. Nothing's place is worked out from it: a browser scrolls the page apart from its scripts, at twice their
  // rate on a fast screen, so whatever a script holds against the scroll shakes. The scroll only sets things off; the
  // browser moves them (style.css), and what a script does move goes by a speed smoothed out first.
  // ---------------------------------------------------------------------------------------------------------------
  let scrolled = -1e9;
  const scrolling = () => performance.now() - scrolled < 250;

  // Four sidebars spread out of one hand, and the last dome comes up with the words on it, once they're on their way
  // into view. Below the window again, they're ready for the next time.
  const fan = document.querySelector("[data-fan]"), close = document.querySelector(".close");
  const enter = (el, share) => {
    if (!el || reduce.matches) return;
    const put = (r) => {
      const waits = el.classList.contains("waiting");
      if (r.top >= innerHeight) { if (!waits) el.classList.add("waiting"); }
      else if (waits && r.top < innerHeight * (1 - share)) el.classList.remove("waiting");
    };
    put(el.getBoundingClientRect());
    new IntersectionObserver((all) => put(all[all.length - 1].boundingClientRect), { threshold: [0, 0.05, 0.1, 0.15, 0.2, 0.25, 0.3, 0.4, 0.5] }).observe(el);
    reduce.addEventListener("change", () => { if (reduce.matches) el.classList.remove("waiting"); });
  };
  enter(fan, 0.18); enter(close, 0.3);

  // They have weight: scrolled, they fall behind, each as heavy as it is, and come in when it stops. The nearest to the
  // hand stand up out of the row, a wave going with it.
  const HEAVY = [0.55, 1, 0.7, 1.2], strips = fan ? [...fan.children].map((el) => weight(1, (y) => el.style.setProperty("--lift", px(y)), { stiff: 150, damp: 25 })) : [];
  const shots = [...document.querySelectorAll(".dn-frame, .duo .shot")].map((el, i) => ({ el, heavy: [0.5, 0.35, 0.6][i], body: weight(1, (y) => { el.style.transform = y ? `translate3d(0, ${px(y)}, 0)` : ""; }, { stiff: 150, damp: 25 }) }));
  let up = strips.map(() => 0), drag = 0;
  const settle = () => strips.forEach((s, i) => s.to(drag * HEAVY[i] - up[i]));
  if (fan) {
    const tint = wear(fan.parentElement, [355, 240, 140, 80], [[0, 0], [0.45, 1], [0.7, 1], [1, 0]]);
    // The color waits for the page to stop: changed while it goes past, it costs frames.
    let on = -1, want = -1, waiting = 0;
    const color = () => {
      clearTimeout(waiting);
      if (want === on) return;
      if (scrolling()) { waiting = setTimeout(color, 120); return; }
      on = want; tint(strips.map((_, i) => (i === on ? 0.75 : 0)));
    };
    watchers.push((p) => {
      const r = fan.getBoundingClientRect(), over = p && p.y > r.top - 20 && p.y < r.bottom && p.x > r.left - 40 && p.x < r.right + 40;
      const one = r.width / strips.length;
      up = strips.map((_, i) => (over ? 26 * Math.exp(-(((p.x - r.left) / one - i - 0.5) ** 2) / 0.7) : 0));
      settle();
      want = over ? clamp(Math.floor((p.x - r.left) / one), 0, strips.length - 1) : -1;
      color();
    });
  }
  // The scroll as a heavy thing would follow it: how far that has yet to go is the speed, without its shivers.
  let after = scrollY, following = 0, then = 0;
  function trail(now) {
    const dt = Math.min((now - then) / 1000, 0.05), y = scrollY, far = y - after;
    then = now;
    // Further than a hand throws: a jump to a section.
    if (Math.abs(far) > innerHeight * 1.5) after = y; else after += far * (1 - Math.exp(-dt / 0.14));
    drag = clamp((y - after) * 0.085, -20, 20);
    if (Math.abs(y - after) < 0.5) { after = y; drag = 0; }
    settle();
    shots.forEach((s) => s.body.to(drag * s.heavy));
    following = after === y ? 0 : requestAnimationFrame(trail);
  }
  addEventListener("scroll", () => {
    scrolled = performance.now();
    if (!following && !reduce.matches) { then = scrolled; following = requestAnimationFrame(trail); }
  }, { passive: true });

  // The pictures further down are fetched and decoded one by one while nobody scrolls, so none is as it comes into view.
  addEventListener("load", async () => {
    if (navigator.connection?.saveData) return;
    const quiet = () => new Promise((ok) => { const look = () => (scrolling() ? setTimeout(look, 200) : ok()); setTimeout(look, 60); });
    for (const img of document.querySelectorAll('img[loading="lazy"]')) {
      await quiet();
      img.loading = "eager";
      await img.decode().catch(() => {});
    }
  });

  // ---------------------------------------------------------------------------------------------------------------
  // Questions and the connections list open their height as they fade in, and fold away.
  // ---------------------------------------------------------------------------------------------------------------
  document.querySelectorAll("details").forEach((box) => {
    const summary = box.querySelector("summary"), rest = [...box.children].filter((c) => c !== summary);
    let going = null;
    // To the part of a pixel, or it ends with a small step.
    const tall = () => box.getBoundingClientRect().height;
    summary.addEventListener("click", (e) => {
      if (reduce.matches) return;
      e.preventDefault();
      const from = tall(), opening = !box.open || box.classList.contains("shutting");
      going?.cancel();
      box.classList.toggle("shutting", !opening);
      if (opening) box.open = true;
      // The height it has shut: the same box without the rest of it.
      const whole = tall();
      box.open = false;
      const shut = tall();
      box.open = true;
      const time = opening ? { duration: OPENS, easing: DRAWER } : { duration: SHUTS, easing: DRAWER };
      const mine = (going = box.animate({ height: [`${from}px`, `${opening ? whole : shut}px`], overflow: ["clip", "clip"] }, time));
      rest.forEach((c) => c.animate({ opacity: opening ? [0, 1] : [1, 0] }, { ...time, easing: OUT }));
      mine.onfinish = () => { if (!opening) { box.open = false; box.classList.remove("shutting"); } going = null; };
    });
  });

  return { fold, folding, thumb, wear, pull, scene, scrolling, reduce, OUT, EXIT };
})();
