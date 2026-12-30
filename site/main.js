// Kavoom site: Kavoom itself, state by state; day and night; the Arc countdown; the dome rising.
(() => {
  const reduce = matchMedia("(prefers-reduced-motion: reduce)");
  const EASE = "cubic-bezier(0.16, 1, 0.3, 1)";
  const { fold, folding, thumb, wear, pull, scene, scrolling, EXIT } = window.KavoomMotion;

  // The app's pictures are one file each, as sharp as they're ever shown.
  const file = (b) => `/ui/${b}.avif`;

  // ---------------------------------------------------------------------------------------------------------------
  // The app. Every state of the window was captured from Kavoom: the sidebar and the page are separate pictures, which
  // a switch between spaces takes apart and moves as the app does (spaces.js). Over the pictures lie real buttons at
  // the places the app has its own.
  // ---------------------------------------------------------------------------------------------------------------
  // A layer: two pictures stacked. The next one is decoded off screen, then fades in over the one showing, which
  // stays whole beneath until it is covered: never a frame with nothing in it.
  function layer(el) {
    const imgs = [...el.querySelectorAll("img")];
    let top = 0, base = imgs[0].dataset.base, token = 0, timer = 0;
    imgs.forEach((i) => { i.style.opacity = i === imgs[0] ? "1" : "0"; });
    function apply(img, b) { img.src = file(b); img.dataset.base = b; }
    function settle() {
      clearTimeout(timer); timer = 0;
      const shown = imgs[top], other = imgs[1 - top];
      shown.style.transition = "none"; shown.style.opacity = "1"; shown.style.zIndex = "1";
      other.style.transition = "none"; other.style.opacity = "0"; other.style.zIndex = "0";
    }
    return {
      // Shows `b` at once, under the stage that moves; resolves when it can be seen.
      async put(b) {
        if (b === base && !timer && imgs[top].dataset.base === b) return;
        base = b;
        const mine = ++token;
        settle();
        imgs[top].decoding = "sync";
        apply(imgs[top], b);
        try { await imgs[top].decode(); } catch { /* shown as soon as it arrives */ }
        return mine === token;
      },
      // Resolves, once the next picture is ready, to the function that starts its fade.
      async prepare(b, ms) {
        if (b === base) return null;
        base = b;
        const mine = ++token;
        if (timer) settle();
        const inc = imgs[1 - top];
        apply(inc, b);
        try { await inc.decode(); } catch { /* shown as soon as it arrives */ }
        if (mine !== token) return null;
        return () => {
          if (mine !== token) return;
          const old = imgs[top];
          old.style.zIndex = "1";
          inc.style.transition = "none"; inc.style.zIndex = "2"; inc.style.opacity = "0";
          void inc.offsetWidth;
          const dur = reduce.matches ? 1 : ms;
          inc.style.transition = `opacity ${dur}ms ${EASE}`;
          inc.style.opacity = "1";
          top = 1 - top;
          timer = setTimeout(settle, dur + 40);
        };
      },
      // A reload: the page dips and comes back, only the one showing.
      flash() {
        if (reduce.matches) return;
        imgs[top].animate([{ opacity: 1 }, { opacity: 0.55, offset: 0.3 }, { opacity: 1 }], { duration: 440, easing: EASE });
      },
    };
  }

  // Every state was captured at night too, under the same name in night/.
  const dark = () => document.documentElement.dataset.theme === "dark";
  const pic = (b) => (dark() ? `night/${b}` : b);

  // The captured states, fetched once for every demo on the page.
  let statesOnce;
  const states = () => (statesOnce ||= fetch("/ui/states.json").then((r) => r.json()));

  // From one state of the sidebar to another in the same space: a folder or a group unfolds, anything else fades.
  // `side` has the pictures and the fold over them; `name` is the space's, `from` and `to` what's chosen and open.
  function reshape(side, data, name, from, to, ms) {
    const at = (st) => data.states[`${name}|${st.sel}|${st.flags}`];
    const next = pic(at(to).sb), turned = [...to.flags].flatMap((f, i) => (f === from.flags[i] ? [] : [i]));
    const fade = async () => { await side.fold.flush(); return side.pictures.prepare(next, ms); };
    if (reduce.matches || from.sel !== to.sel || turned.length !== 1) return fade();
    const opening = to.flags[turned[0]] === "1", [open, shut] = opening ? [at(to), at(from)] : [at(from), at(to)];
    const where = folding(open.hot, shut.hot, turned[0]);
    if (!where) return fade();
    return side.fold.play([pic(open.sb), pic(shut.sb)], where, opening).then((played) => (played ? null : fade()));
  }

  const app = document.querySelector("[data-app]");
  if (app) startApp(app).catch(() => {});

  async function startApp(root) {
    const data = await states();
    const [W, H] = data.meta.window;
    const spaces = data.meta.spaces;
    const byName = Object.fromEntries(spaces.map((s, i) => [s.name, i]));
    const win = root.querySelector("[data-win]");
    const hot = root.querySelector("[data-hot]");
    const tip = root.querySelector("[data-tip]");
    const live = root.querySelector("[data-live]");
    const tabs = [...root.querySelectorAll("[data-tabs] button")];

    const sb = layer(root.querySelector("[data-sb]"));
    const pg = layer(root.querySelector("[data-pg]"));
    const side = { pictures: sb, fold: fold(root.querySelector("[data-sb]"), [data.meta.sidebar, H], sb) };
    const mark = thumb(root.querySelector("[data-tabs]"), tabs);
    const worn = wear(document.querySelector(".hero .ground"), spaces.map((s) => s.hue), [[0, 1], [1, 0]]), only = (s) => spaces.map((_, i) => (i === s ? 1 : 0));
    worn(only(0));

    const bits = (s) => "1".repeat(spaces[s].containers.length);
    const mem = spaces.map((s, i) => ({ sel: s.default, flags: bits(i) }));
    let cur = { s: 0, sel: spaces[0].default, flags: bits(0) };
    const trail = [{ ...cur }];
    let at = 0;
    const key = (st) => `${spaces[st.s].name}|${st.sel}|${st.flags}`;
    const pageOf = (st) => data.pages[`${spaces[st.s].name}|${st.sel}`];

    const toast = (msg) => {
      tip.textContent = msg; tip.hidden = false; tip.classList.remove("out");
      clearTimeout(toast.t);
      toast.t = setTimeout(() => { tip.classList.add("out"); toast.t = setTimeout(() => { tip.hidden = true; }, EXIT); }, 2600);
    };
    const NOT_HERE = "That part is in the app. Download Kavoom to try it.", LOOK_ONLY = "Here you can only look around. The switches are in the app.";

    function describe(st) {
      const sp = spaces[st.s];
      const row = sp.rows.find((r) => r.id === st.sel) || sp.favs.find((f) => f.id === st.sel);
      return `${sp.name} space${row ? ", " + row.label : ""}`;
    }

    // Settings: one more place, to the right of the space you're in. `inSettings`: it's what the window shows.
    const SETTINGS = spaces.length;
    let inSettings = false;
    const place = () => (inSettings ? SETTINGS : cur.s);
    const settings = startSettings({
      win, data, pic,
      space: () => spaces[cur.s].name,
      framed(name) { const s = spaces.findIndex((sp) => sp.name === name); return pageOf({ s, ...mem[s] }); },
      close: () => closeSettings(),
      told() { toast(LOOK_ONLY); },
    });

    // The spaces' stage: what moves in a switch, by a press or by fingers (spaces.js).
    const stage = window.KavoomSpaces.create({
      win, count: spaces.length, sidebar: data.meta.sidebar, size: [W, H], reduce,
      dots: data.states[key(cur)].hot.filter((h) => h.t === "dot").map(({ r }) => [r[0] + r[2] / 2, r[1] + r[3] / 2]),
      current: place, beyond: settings,
      art(s) { if (s === SETTINGS) return { key: settings.key() }; const st = { s, ...mem[s] }; return { key: pic(key(st)), sb: pic(data.states[key(st)].sb), pg: pic(pageOf(st)) }; },
      ink: () => (dark() ? "255, 255, 255" : "0, 0, 0"),
      rest: () => Promise.all([sb.put(pic(data.states[key(cur)].sb)), pg.put(pic(pageOf(cur)))]),
      commit: (s, v) => (inSettings ? closeSettings(v) : go({ s, ...mem[s] }, true, v)),
      moved(shares) { mark.share(shares); worn(shares); },
      home() { settings.rest(inSettings); settle(); },
    });

    // What a switch leaves to do that isn't seen: the buttons over the pictures, what's said aloud, the pictures it may go
    // to next. Not while anything moves; but before anyone presses or tabs to something.
    let owed = null;
    function settle() {
      if (!owed) return;
      const { aloud } = owed;
      owed = null;
      draw(data.states[key(cur)]);
      if (aloud) live.textContent = describe(cur);
      prefetch();
    }
    addEventListener("keydown", settle, true);
    win.addEventListener("pointerdown", settle, true);

    // `v`: the speed fingers let go at, when a swipe brings the space. `aloud`: said to a screen reader, as anything
    // you did is.
    function go(next, record = true, v = null, aloud = true) {
      const a = data.states[key(next)], page = pageOf(next);
      if (!a || !page) { toast(NOT_HERE); return false; }
      const left = place(), spaceChanged = next.s !== cur.s, moves = next.s !== left;
      const pageChanged = spaceChanged || next.sel !== cur.sel;
      const was = cur;
      if (inSettings) leaveSettings();
      cur = { ...next };
      mem[cur.s] = { sel: cur.sel, flags: cur.flags };
      if (moves) { side.fold.flush(); stage.switchTo(cur.s, left, v); }
      else {
        Promise.all([reshape(side, data, spaces[cur.s].name, was, cur, 220), pageChanged ? pg.prepare(pic(page), 280) : null])
          .then((starts) => starts.forEach((start) => start && start()));
      }
      // Back and Forward walk the pages visited, as in the app; a folder opening is not a page.
      if (record && pageChanged) { trail.length = at + 1; trail.push({ ...cur }); at = trail.length - 1; }
      else if (record) trail[at] = { ...cur };
      tabs.forEach((t, i) => { t.setAttribute("aria-selected", String(i === cur.s)); t.tabIndex = i === cur.s ? 0 : -1; });
      if (reduce.matches) { mark.to(cur.s); worn(only(cur.s)); }
      owed = { aloud };
      if (!moves) settle();
      return true;
    }

    // The pictures a button opens, asked for as the pointer comes to it.
    hot.addEventListener("pointerover", (e) => {
      const act = e.target.closest(".hs")?.dataset.act;
      if (act === "settings") stage.prepare(SETTINGS);
      else if (act === "downloads") new Image().src = file(pic(data.downloads[spaces[cur.s].name].f));
    });

    // Settings comes from the right as a space does, and goes back there. A swipe back closes it too.
    function openSettings() {
      if (inSettings) return;
      const byKey = hot.contains(document.activeElement);
      settle(); side.fold.flush();
      settings.open();
      inSettings = true;
      hot.hidden = true;
      stage.switchTo(SETTINGS, cur.s);
      if (byKey) settings.focus();
      live.textContent = "Settings open, to look at. Press Escape to close them.";
    }
    // The window is the space's again; whoever calls sees to the switch.
    function leaveSettings() {
      const byKey = settings.focused();
      inSettings = false;
      settings.leave();
      hot.hidden = false;
      if (byKey) hot.querySelector('[data-keep="settings"]')?.focus({ preventScroll: true });
    }
    function closeSettings(v = null) {
      if (!inSettings) return;
      leaveSettings();
      owed = { aloud: true };
      stage.switchTo(cur.s, SETTINGS, v);
    }

    // The buttons over the picture. They're rebuilt per state, since rows move when a folder opens.
    const rectToBox = (el, [x, y, w, h]) => {
      el.style.left = `${(x / W) * 100}%`; el.style.top = `${(y / H) * 100}%`;
      el.style.width = `${(w / W) * 100}%`; el.style.height = `${(h / H) * 100}%`;
    };
    function mk(cls, label, r, act, extra) {
      const b = document.createElement("button");
      b.type = "button"; b.className = `hs ${cls}`; b.setAttribute("aria-label", label);
      b.dataset.act = act; if (extra) Object.assign(b.dataset, extra);
      rectToBox(b, r);
      return b;
    }
    // Where the app has its own controls, the same in every state: around their glyphs, round, as large as the app's
    // buttons are, 26 points in the bar and the top row and 30 at the foot. The address is its own field.
    const circle = (x, y, side) => [x - side / 2, y - side / 2, side, side];
    const fixed = [
      ["sidebar", "Hide the sidebar", circle(258.5, 26, 26), "tip"],
      ["back", "Back", circle(284.5, 26, 26), "back"],
      ["forward", "Forward", circle(306, 26, 26), "forward"],
      ["reload", "Reload", circle(330.5, 26, 26), "reload"],
      ["address", "Address, search or enter a site", [418, 11.5, 680, 29.5], "cmd"],
      ["more", "Menu", circle(1257, 26, 26), "tip"],
      ["downloads", "Downloads", circle(217, 26, 26), "downloads"],
      ["settings", "Settings", circle(22.5, 773, 30), "settings"],
      ["plus", "New space", circle(217, 773, 30), "tip"],
    ];
    function draw(state) {
      const focused = document.activeElement && root.contains(document.activeElement) ? document.activeElement.dataset.keep : null;
      hot.replaceChildren();
      const sp = spaces[cur.s], items = [];
      for (const h of state.hot) {
        let b;
        if (h.t === "row") {
          b = mk("hs-row", h.l, h.r, "row", { id: h.id, keep: `row:${h.id}` });
          if (h.id === cur.sel) b.setAttribute("aria-current", "true");
        } else if (h.t === "tog") {
          const c = sp.containers[h.id];
          b = mk("hs-row hs-tog", `${h.l}, ${c.kind}`, h.r, "tog", { id: h.id, keep: `tog:${h.id}` });
          b.setAttribute("aria-expanded", String(cur.flags[h.id] === "1"));
        } else if (h.t === "fav") {
          b = mk("hs-fav", `${h.l}, favorite`, h.r, "fav", { id: h.id, keep: `fav:${h.id}` });
          if (h.id === cur.sel) b.setAttribute("aria-current", "true");
        } else if (h.t === "new") {
          b = mk("hs-row hs-new", "New Tab", h.r, "cmd", { keep: "new" });
        } else if (h.t === "dot") {
          b = mk("hs-dot", `${h.l} space`, h.r, "dot", { id: h.id, keep: `dot:${h.id}` });
        }
        if (b) items.push([b, h.r]);
      }
      for (const [n, l, r, act] of fixed) items.push([mk(`hs-bar hs-${n}`, l, r, act, { keep: n }), r]);
      items.sort((a, b) => a[1][1] - b[1][1] || a[1][0] - b[1][0]);
      hot.append(...items.map((i) => i[0]));
      if (focused) hot.querySelector(`[data-keep="${CSS.escape(focused)}"]`)?.focus({ preventScroll: true });
    }

    hot.addEventListener("click", (e) => {
      // Made anew under the pointer as it pressed (`settle`), the button pressed is the one that's there now.
      const b = e.target.closest(".hs") || document.elementFromPoint(e.clientX, e.clientY)?.closest(".hs");
      if (!b || !hot.contains(b)) return;
      const act = b.dataset.act, id = b.dataset.id;
      if (act === "row" || act === "fav") go({ ...cur, sel: id });
      else if (act === "tog") {
        const j = Number(id), flags = cur.flags.slice(0, j) + (cur.flags[j] === "1" ? "0" : "1") + cur.flags.slice(j + 1);
        go({ ...cur, flags });
      } else if (act === "dot") {
        const s = byName[id];
        if (s !== cur.s) go({ s, sel: mem[s].sel, flags: mem[s].flags });
      } else if (act === "cmd") openCmd();
      else if (act === "downloads") openDownloads();
      else if (act === "settings") openSettings();
      else if (act === "back") { if (at > 0) { at--; go(trail[at], false); } else toast("Nothing to go back to yet."); }
      else if (act === "forward") { if (at < trail.length - 1) { at++; go(trail[at], false); } else toast("Nothing to go forward to yet."); }
      else if (act === "reload") reload();
      else toast(NOT_HERE);
    });

    function reload() {
      pg.flash();
    }

    // What opens over the window: the command bar, from the address or New Tab, and Downloads, from its button. A press
    // anywhere else, or Escape, closes it.
    function popover(name, art, said) {
      const box = root.querySelector(`[data-${name}]`), img = box.querySelector("img");
      let closing = 0;
      const dress = () => { const c = art(); img.src = file(pic(c.f)); return c; };
      const it = {
        get open() { return !box.hidden && !closing; },
        show(aloud = true) {
          rectToBox(img, dress().r);
          clearTimeout(closing); closing = 0;
          const enter = () => { box.hidden = false; box.classList.remove("in", "out"); void box.offsetWidth; box.classList.add("in"); };
          // Not before its picture is here, but not a wait anyone would notice either.
          Promise.race([img.decode().catch(() => {}), new Promise((r) => setTimeout(r, 400))]).then(enter);
          if (aloud) live.textContent = `${said} Press Escape to close.`;
        },
        close(aloud = true) {
          if (box.hidden || closing) return;
          box.classList.add("out");
          closing = setTimeout(() => { closing = 0; box.hidden = true; }, reduce.matches ? 0 : EXIT);
          if (aloud) live.textContent = describe(cur);
        },
        turned() { if (!box.hidden) dress(); },
      };
      box.querySelector("button").addEventListener("click", () => it.close());
      return it;
    }
    const cmd = popover("cmd", () => data.cmd[spaces[cur.s].name], "Command bar open.");
    const downloads = popover("downloads", () => data.downloads[spaces[cur.s].name], "Downloads open.");
    const openCmd = (aloud) => cmd.show(aloud), closeCmd = (aloud) => { cmd.close(aloud); downloads.close(aloud); }, openDownloads = () => downloads.show();
    addEventListener("keydown", (e) => {
      if (e.key !== "Escape") return;
      if (cmd.open || downloads.open) closeCmd(); else closeSettings();
    });

    tabs.forEach((t, i) => t.addEventListener("click", () => { closeCmd(); if (i !== cur.s) go({ s: i, sel: mem[i].sel, flags: mem[i].flags }); else closeSettings(); }));
    root.querySelector("[data-tabs]").addEventListener("keydown", (e) => {
      const step = { ArrowRight: 1, ArrowLeft: -1 }[e.key];
      if (!step) return;
      e.preventDefault();
      const i = (cur.s + step + spaces.length) % spaces.length;
      go({ s: i, sel: mem[i].sel, flags: mem[i].flags });
      tabs[i].focus();
    });
    // ⌃1 to ⌃4, as in Kavoom.
    addEventListener("keydown", (e) => {
      if (!e.ctrlKey || e.metaKey || e.altKey) return;
      const n = Number(e.key);
      if (n >= 1 && n <= spaces.length) { e.preventDefault(); closeCmd(); if (n - 1 !== cur.s) go({ s: n - 1, sel: mem[n - 1].sel, flags: mem[n - 1].flags }); else closeSettings(); }
    });
    // Two fingers sideways over the sidebar, or one on a touch screen: the spaces go with them.
    const lane = data.meta.sidebar / W;
    window.KavoomSpaces.fingers({
      win, stage,
      width: () => win.clientWidth * lane,
      inside: (x) => !cmd.open && !downloads.open && x - win.getBoundingClientRect().left <= win.clientWidth * lane,
      step(way) { const s = cur.s + way; if (inSettings) { if (way < 0) closeSettings(); } else if (s >= 0 && s < spaces.length) go({ s, ...mem[s] }); },
      roll: (y) => { if (!inSettings || !settings.roll(y)) scrollBy({ top: y, behavior: "instant" }); },
    });
    // Kept on whole pixels whatever moves it: its own width, the words above it, the window's size or the zoom.
    let resized = 0;
    const seat = () => window.KavoomSpaces.seat(win);
    const around = new ResizeObserver(seat);
    around.observe(win.parentElement); around.observe(document.querySelector(".stage"));
    addEventListener("resize", seat);
    new ResizeObserver(() => { clearTimeout(resized); resized = setTimeout(() => stage.resized(), 200); }).observe(win);

    // Day or night: the window as it is, in the other's pictures.
    document.addEventListener("themechange", () => {
      side.fold.flush().then(() => sb.put(pic(data.states[key(cur)].sb))); pg.put(pic(pageOf(cur)));
      cmd.turned(); downloads.turned(); settings.turned();
      stage.resized();
      prefetch();
    });

    // Pictures one click away are fetched and decoded while the pointer rests, so a click shows at once.
    const warm = new Set();
    let warming = 0;
    function neighbors() {
      const out = [], sp = spaces[cur.s], a = data.states[key(cur)];
      if (!a) return out;
      for (const h of a.hot) {
        let st = null;
        if (h.t === "row" || h.t === "fav") st = { ...cur, sel: h.id };
        else if (h.t === "tog") st = { ...cur, flags: cur.flags.slice(0, h.id) + (cur.flags[h.id] === "1" ? "0" : "1") + cur.flags.slice(h.id + 1) };
        else if (h.t === "dot" && byName[h.l] !== cur.s) { const s = byName[h.l]; st = { s, sel: mem[s].sel, flags: mem[s].flags }; }
        if (!st) continue;
        const b = data.states[key(st)], p = pageOf(st);
        if (b) out.push(pic(b.sb));
        if (p) out.push(pic(p));
      }
      out.push(pic(data.cmd[sp.name].f), pic(data.downloads[sp.name].f));
      return out;
    }
    // Taking a picture apart, or decoding one, isn't for while something moves.
    const still = async () => { while (stage.moving) await new Promise((r) => setTimeout(r, 120)); };
    function prefetch() {
      const run = ++warming;
      if (!begun) return;
      // First what a swipe may need: this space's parts and those either side of it; then the rest of them.
      const near = [cur.s, cur.s + 1, cur.s - 1, cur.s + 2, cur.s - 2, cur.s + 3, cur.s - 3].filter((s) => s >= 0 && s < spaces.length);
      const sparing = navigator.connection && navigator.connection.saveData;
      const list = neighbors().filter((b) => !warm.has(b));
      (async () => {
        for (const s of near) {
          if (run !== warming || (sparing && s !== cur.s)) break;
          await still();
          await stage.prepare(s);
        }
        await new Promise((r) => setTimeout(r, 500));
        await still();
        if (run === warming && !sparing) await stage.prepare(SETTINGS);
        for (const b of list) {
          await still();
          if (run !== warming || sparing) return;
          warm.add(b);
          const im = new Image();
          im.src = file(b);
          try { await im.decode(); } catch { /* it will load when it's wanted */ }
          await new Promise((r) => setTimeout(r, 30));
        }
      })();
    }

    tabs.forEach((t, i) => { t.setAttribute("aria-selected", String(i === 0)); t.tabIndex = i === 0 ? 0 : -1; });
    mark.to(0);
    draw(data.states[key(cur)]);
    // Once the page itself is here, or as soon as someone comes near the window.
    let begun = false;
    const warmUp = () => { if (!begun) { begun = true; prefetch(); } };
    win.addEventListener("pointerenter", warmUp, { once: true });
    if (document.readyState === "complete") warmUp(); else addEventListener("load", warmUp, { once: true });

    // Once the sun is up someone seems to be using the window: from space to space, a folder shut and opened, another
    // tab, the command bar. What it does is seen before anyone tries it. The first touch of it, by a hand or a key, and
    // it's theirs.
    let mine = !reduce.matches, inView = false, round = 0, step = 0;
    // Back goes on from the space they took it over in.
    const theirs = () => { if (mine) trail[at] = { ...cur }; mine = false; clearTimeout(round); watching.disconnect(); };
    const watching = new IntersectionObserver(([e]) => { inView = e.isIntersecting; }, { threshold: 0.12 });
    watching.observe(win);
    for (const what of ["pointerenter", "pointerdown", "focusin", "wheel"]) root.addEventListener(what, theirs, { passive: true });
    addEventListener("keydown", (e) => { if (e.ctrlKey) theirs(); });
    const show = (st) => go({ ...cur, ...st }, false, null, false);
    const space = (s) => () => (stage.ready(s) ? show({ s, ...mem[s] }) : false);
    const turnOver = () => show({ flags: (cur.flags[0] === "1" ? "0" : "1") + cur.flags.slice(1) });
    const other = (id) => () => show({ sel: cur.sel === id ? spaces[cur.s].default : id });
    // Each with how long it's left to be seen.
    const doing = [
      [space(1), 1500], [turnOver, 1100], [turnOver, 1500], [space(2), 1400], [other("r3"), 1700], [space(3), 1700],
      [space(0), 1500], [() => { openCmd(false); }, 1900], [() => { closeCmd(false); }, 1600],
    ];
    const next = () => {
      if (!mine || reduce.matches) return;
      if (!inView || document.hidden || stage.moving || scrolling()) { round = setTimeout(next, 400); return; }
      const [act, rest] = doing[step % doing.length];
      if (act() === false) { round = setTimeout(next, 400); return; }
      step++;
      round = setTimeout(next, rest);
    };
    round = setTimeout(next, 2000);
  }


  // ---------------------------------------------------------------------------------------------------------------
  // Settings, to look at: its sections in the sidebar, which can be gone through and scrolled, and each one's page in the
  // card. All of it is pictures. The column was lifted off its ground, twice: as it is, and with every section chosen, of
  // which the chosen one is shown. The stage (spaces.js) brings it in and takes it away.
  // ---------------------------------------------------------------------------------------------------------------
  function startSettings({ win, data, pic, space, framed, close, told }) {
    const set = data.settings, [W, H] = data.meta.window, SW = data.meta.sidebar, FOOT = 752, long = set.foot - set.top;
    const el = (tag, cls, into) => { const n = document.createElement(tag); n.className = cls; if (tag === "img") { n.alt = ""; n.decoding = "async"; n.draggable = false; } into.append(n); return n; };
    const box = el("div", "set", win);
    box.hidden = true; box.setAttribute("role", "group"); box.setAttribute("aria-label", "Settings, in screenshots");
    const ground = el("div", "set-ground", box), plate = el("img", "set-plate", ground), frame = el("img", "set-frame", ground), lane = el("div", "set-side", box);
    const list = el("div", "set-col", lane), all = el("div", "set-long", list), under = el("div", "set-under", all), rows = el("img", "set-rows", all), chosen = el("span", "set-chosen", all), card = el("img", "", chosen);
    const page = el("div", "set-page", box);
    all.style.height = `${(long / (FOOT - set.top)) * 100}%`;
    Object.assign(card.style, { height: `${(long / 45) * 100}%` });

    const back = el("button", "hs hs-bar set-back", lane);
    back.type = "button"; back.setAttribute("aria-label", "Back to your tabs");
    Object.assign(back.style, { left: `${(204 / SW) * 100}%`, top: `${(13 / H) * 100}%`, width: `${(26 / SW) * 100}%`, height: `${(26 / H) * 100}%` });
    back.addEventListener("click", () => close());
    const buttons = set.rows.map(({ id, l, r: [x, y, w, h] }) => {
      const b = el("button", "hs hs-row set-row", under);
      b.type = "button"; b.setAttribute("aria-label", l);
      Object.assign(b.style, { left: `${(x / SW) * 100}%`, top: `${((y - set.top) / long) * 100}%`, width: `${(w / SW) * 100}%`, height: `${(h / long) * 100}%` });
      b.addEventListener("click", () => choose(id));
      return b;
    });

    // `of`: the space it was opened in, whose colors it keeps till it's out of sight, wherever you go from it.
    let now = set.rows[0].id, sheet = null, token = 0, of = null, visit = 0;
    const where = () => of ?? space();
    const theme = () => (pic("") ? "night" : "day");
    // The chosen section's card, over a gap in the others: at night it lets what's under it through.
    function mark() {
      const i = set.rows.findIndex((r) => r.id === now), [, y] = set.rows[i].r, a = ((y - 3 - set.top) / long) * 100, b = a + (45 / long) * 100;
      buttons.forEach((n, k) => (k === i ? n.setAttribute("aria-current", "true") : n.removeAttribute("aria-current")));
      chosen.style.top = `${a}%`; chosen.style.height = `${b - a}%`;
      card.style.top = `${(-(y - 3 - set.top) / 45) * 100}%`;
      rows.style.clipPath = `polygon(0 0, 100% 0, 100% ${a}%, 0 ${a}%, 0 ${b}%, 100% ${b}%, 100% 100%, 0 100%)`;
    }
    // A section's page: its head stays, the rest goes under it, as in the app.
    async function put(id, fade) {
      const mine = ++token, name = pic(set.pages[where()][id]), tall = set.tall[theme()][id], { l } = set.rows.find((r) => r.id === id);
      const next = document.createElement("div"), roll = el("div", "set-roll", next), inner = el("div", "set-tall", roll), body = el("img", "", inner), head = el("div", "set-head", next), top = el("img", "", head);
      next.className = "set-sheet"; next.dataset.name = name;
      inner.style.height = `${((tall - set.head) / (H - set.head)) * 100}%`;
      Object.assign(body.style, { height: `${(tall / (tall - set.head)) * 100}%`, top: `${(-set.head / (tall - set.head)) * 100}%` });
      top.style.height = `${(tall / set.head) * 100}%`;
      body.alt = `The ${l} section of Kavoom’s settings`;
      if (tall > H) { roll.tabIndex = 0; roll.setAttribute("aria-label", l); }
      roll.addEventListener("scroll", () => next.toggleAttribute("data-scrolled", roll.scrollTop > 0), { passive: true });
      body.src = top.src = file(name);
      await Promise.all([body.decode(), top.decode()]).catch(() => {});
      if (mine !== token) return;
      const old = sheet;
      sheet = next;
      page.append(next);
      if (!old) return;
      if (!fade || reduce.matches) { old.remove(); return; }
      next.animate([{ opacity: 0 }, { opacity: 1 }], { duration: 200, easing: EASE }).finished.catch(() => {}).then(() => old.remove());
    }
    function choose(id) {
      if (id === now) return;
      now = id;
      mark();
      buttons.find((b) => b.hasAttribute("aria-current")).scrollIntoView({ block: "nearest", inline: "nearest" });
      put(id, true);
    }
    const dress = () => {
      const name = where();
      // The window round the card is any of the space's pages' own.
      const all = [[plate, `set/${name}-plate`], [rows, `set/${name}-rows`], [card, `set/${name}-chosen`], [frame, framed(name)]];
      return Promise.all(all.map(([img, what]) => { const src = file(pic(what)); if (img.getAttribute("src") !== src) img.src = src; return img.decode().catch(() => {}); }));
    };
    // There's more of the column above or below: it fades out there.
    const edges = () => { list.toggleAttribute("data-above", list.scrollTop > 1); list.toggleAttribute("data-below", list.scrollTop + list.clientHeight < list.scrollHeight - 1); };
    list.addEventListener("scroll", edges, { passive: true });
    page.addEventListener("click", () => told());
    mark();
    return {
      ground, list, page,
      key: () => `${pic(where())} ${visit}`,
      // Dressed as the space you're in has it, and at the section it was left at.
      async load() {
        const name = pic(set.pages[where()][now]);
        await Promise.all([dress(), sheet?.dataset.name === name ? null : put(now, false)]);
      },
      open() { of = space(); box.hidden = false; box.toggleAttribute("data-open", true); edges(); },
      leave() { box.toggleAttribute("data-open", false); },
      // Nothing moves any more: it's either what the window shows, or away, back at its first section.
      rest(shown) {
        if (shown || box.hidden) return;
        list.scrollTop = 0;
        box.hidden = true;
        of = null;
        if (now !== set.rows[0].id) { now = set.rows[0].id; visit++; mark(); }
      },
      focus() { back.focus({ preventScroll: true }); },
      focused: () => box.contains(document.activeElement),
      roll(y) { const was = list.scrollTop; list.scrollTop += y; return list.scrollTop !== was; },
      turned() { if (!box.hidden) { dress(); put(now, false); } },
    };
  }

  // ---------------------------------------------------------------------------------------------------------------
  // A small demo: the Work space's sidebar alone. Its folder and its group open and shut by themselves while it's in
  // view (not under the pointer, not with Reduce Motion), until the first click; every row and header is a button.
  // ---------------------------------------------------------------------------------------------------------------
  const miniRoot = document.querySelector("[data-mini]");
  if (miniRoot) startMini(miniRoot).catch(() => {});

  async function startMini(root) {
    const data = await states();
    const sp = data.meta.spaces.find((x) => x.name === "Work");
    if (!sp) return;
    const pictures = layer(root.querySelector("[data-mini-sb]"));
    const side = { pictures, fold: fold(root.querySelector("[data-mini-sb]"), [data.meta.sidebar, data.meta.window[1]], pictures) };
    const hot = root.querySelector("[data-mini-hot]");
    const SW = data.meta.sidebar, H = data.meta.window[1];
    let sel = sp.default, flags = "1".repeat(sp.containers.length), auto = true, timer = 0, visible = false, hovering = false;
    const flip = (f, j) => f.slice(0, j) + (f[j] === "1" ? "0" : "1") + f.slice(j + 1);
    function place(el, [x, y, w, h]) {
      el.style.left = `${(x / SW) * 100}%`; el.style.top = `${(y / H) * 100}%`;
      el.style.width = `${(w / SW) * 100}%`; el.style.height = `${(h / H) * 100}%`;
    }
    function draw() {
      const st = data.states[`Work|${sel}|${flags}`];
      if (!st) return;
      const keep = root.contains(document.activeElement) ? document.activeElement.dataset.keep : null;
      hot.replaceChildren();
      for (const h of [...st.hot].sort((a, b) => a.r[1] - b.r[1])) {
        if (h.t !== "row" && h.t !== "tog") continue;
        const b = document.createElement("button");
        b.type = "button"; b.className = h.t === "tog" ? "hs hs-row hs-tog" : "hs hs-row";
        b.dataset.t = h.t; b.dataset.id = h.id; b.dataset.keep = `${h.t}:${h.id}`;
        b.setAttribute("aria-label", h.t === "tog" ? `${h.l}, ${sp.containers[h.id].kind}` : h.l);
        if (h.t === "tog") b.setAttribute("aria-expanded", String(flags[h.id] === "1"));
        if (h.t === "row" && h.id === sel) b.setAttribute("aria-current", "true");
        place(b, h.r);
        hot.append(b);
      }
      if (keep) hot.querySelector(`[data-keep="${keep}"]`)?.focus({ preventScroll: true });
    }
    function go(nextSel, nextFlags) {
      const st = data.states[`Work|${nextSel}|${nextFlags}`];
      if (!st) return;
      const was = { sel, flags };
      sel = nextSel; flags = nextFlags;
      reshape(side, data, "Work", was, { sel, flags }, 240).then((start) => start && start());
      draw();
    }
    // On whole pixels, as the window is: a folder's last frame is then the picture at rest. 6: its height is 5/2 of its width.
    const crop = root.querySelector(".mini-crop"), seat = () => window.KavoomSpaces.seat(crop, 6);
    // A frame later: it changes the size of what is watched.
    const around = new ResizeObserver(() => requestAnimationFrame(seat));
    around.observe(root); around.observe(document.body);
    addEventListener("resize", seat);
    document.addEventListener("themechange", () => side.fold.flush().then(() => pictures.put(pic(data.states[`Work|${sel}|${flags}`].sb))));
    const stop = () => { auto = false; clearInterval(timer); };
    hot.addEventListener("click", (e) => {
      const b = e.target.closest(".hs");
      if (!b) return;
      stop();
      if (b.dataset.t === "tog") go(sel, flip(flags, Number(b.dataset.id)));
      else go(b.dataset.id, flags);
    });
    root.addEventListener("focusin", stop);
    // Shut the folder, then the group, open the folder, open the group: and again.
    const order = [0, 1, 0, 1];
    let step = 0;
    const run = () => {
      clearInterval(timer);
      if (auto && visible && !hovering && !reduce.matches) {
        timer = setInterval(() => scrolling() || go(sel, flip(flags, order[step++ % order.length] % sp.containers.length)), 1900);
      }
    };
    new IntersectionObserver(([entry]) => { visible = entry.isIntersecting; run(); }, { threshold: 0.4 }).observe(root);
    root.addEventListener("pointerenter", () => { hovering = true; run(); });
    root.addEventListener("pointerleave", () => { hovering = false; run(); });
    draw();
  }

  // The same space by day and at night; the palette beside it follows.
  const stage = document.querySelector("[data-daynight]");
  if (stage) {
    const pictures = [...stage.querySelectorAll(".dn-frame img")];
    const modes = [...stage.querySelectorAll("[data-mode]")];
    const mark = thumb(stage.querySelector(".seg"), modes);
    function turn(night) {
      stage.toggleAttribute("data-night", night);
      pictures.forEach((p, n) => p.setAttribute("aria-hidden", String(n !== (night ? 1 : 0))));
      modes.forEach((o, n) => {
        const on = n === (night ? 1 : 0);
        o.setAttribute("aria-checked", String(on));
        o.tabIndex = on ? 0 : -1;
      });
      mark.to(night ? 1 : 0);
    }
    // Seen for the first time, the window goes to the other and back, unless someone has chosen already.
    let shown = false, away = false;
    const showing = scene(stage.querySelector(".dn-frame"), {
      arm() {},
      // Cut short on the other side, it comes back.
      rest() { if (away) { away = false; turn(dark()); } },
      async play(wait) {
        if (shown) return;
        await Promise.all(pictures.map((p) => p.decode().catch(() => {})));
        await wait(700);
        shown = away = true;
        turn(!dark());
        await wait(2600);
      },
    });
    const taken = () => { shown = true; away = false; showing.stop(); };
    modes.forEach((b, n) => b.addEventListener("click", () => { taken(); turn(n === 1); }));
    pull(stage.querySelector(".dn-frame"), pictures[0], turn, taken);
    stage.querySelector(".seg").addEventListener("keydown", (e) => {
      const step = { ArrowRight: 1, ArrowDown: 1, ArrowLeft: -1, ArrowUp: -1 }[e.key];
      if (!step) return;
      e.preventDefault();
      const i = modes.findIndex((m) => m.getAttribute("aria-checked") === "true");
      const next = modes[(i + step + modes.length) % modes.length];
      next.click(); next.focus();
    });
    // The window here starts as the page is, and goes with it; either can be chosen after.
    turn(dark());
    document.addEventListener("themechange", () => { showing.stop(); turn(dark()); });
  }

  // Days left until Arc stops: December 22, 2026.
  const days = document.querySelector("[data-days]");
  if (days) {
    const end = new Date(2026, 11, 22);
    const now = new Date();
    const today = new Date(now.getFullYear(), now.getMonth(), now.getDate());
    const left = Math.round((end - today) / 86400000);
    const label = document.querySelector("[data-days-label]");
    if (left > 1) { days.textContent = left; label.textContent = "days left on Arc"; }
    else if (left === 1) { days.textContent = "1"; label.textContent = "day left on Arc"; }
    else { days.textContent = "0"; label.textContent = "Arc has stopped. Your files are still on your Mac."; }
  }

  // The bar above the page gets a ground once the page scrolls under it.
  const top = document.querySelector(".top");
  let ticking = false;
  function onScroll() {
    ticking = false;
    top.classList.toggle("scrolled", scrollY > 8);
  }
  addEventListener("scroll", () => { if (!ticking) { ticking = true; requestAnimationFrame(onScroll); } }, { passive: true });
  onScroll();
})();
