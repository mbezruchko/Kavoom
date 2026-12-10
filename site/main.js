// Kavoom site: the drawn window's spaces, the color chooser, the Arc countdown, and the dome rising with the scroll.
(() => {
  const reduce = matchMedia("(prefers-reduced-motion: reduce)");

  // Four spaces, written for this demo. Hues are the curated colors' OKLCH hues (Kavoom's SpaceColor).
  const spaces = [
    {
      name: "Personal", hue: 355, address: "lisbon-notes.example",
      favs: [["M", "#E5484D"], ["C", "#3E63DD"], ["P", "#F76B15"], ["W", "#30A46C"]],
      pinned: [["Lisbon trip", "#F76B15"], ["Family photos", "#8E4EC6"]],
      tabs: [["Four days in Lisbon, slowly", "#E5484D", true], ["Trains: Lisbon to Porto", "#3E63DD"], ["Pastéis de nata, a ranking", "#FFB224"], ["Sintra opening hours", "#30A46C"]],
      page: () => `
        <div class="pg-site"><b data-c="#E5484D">L</b>lisbon-notes.example</div>
        <h3 class="pg-title">Four days in Lisbon, slowly</h3>
        <p class="pg-meta">A plan with room in it</p>
        <p class="pg-body">Take the 28 tram early, before the queues, then walk down through Alfama with no map at all. Lunch wherever the tables are outside.</p>
        <ul class="pg-list">
          <li><span>Thursday: Alfama and the castle</span><span>on foot</span></li>
          <li><span>Friday: Belém and the river</span><span>tram 15</span></li>
          <li><span>Saturday: Sintra</span><span>40 min</span></li>
          <li><span>Sunday: train to Porto</span><span>2 h 49</span></li>
        </ul>`,
    },
    {
      name: "Work", hue: 240, address: "docs.example/planning",
      favs: [["D", "#3E63DD"], ["I", "#0090FF"], ["B", "#8E4EC6"], ["T", "#30A46C"]],
      pinned: [["Team board", "#8E4EC6"], ["Inbox", "#0090FF"]],
      tabs: [["Planning, first quarter", "#3E63DD", true], ["Design review notes", "#8E4EC6"], ["Release checklist", "#30A46C"], ["Hiring loop, week 3", "#F76B15"]],
      page: () => `
        <div class="pg-doc">
          <div class="pg-site"><b data-c="#3E63DD">D</b>docs.example</div>
          <h3 class="pg-title">Planning, first quarter</h3>
          <p class="pg-meta">Edited a minute ago</p>
          <table>
            <thead><tr><th>Project</th><th>Owner</th><th>Week</th><th>State</th></tr></thead>
            <tbody>
              <tr><td>New onboarding</td><td>Rosa</td><td>2</td><td><span class="pill">On track</span></td></tr>
              <tr><td>Search, faster</td><td>Jonas</td><td>4</td><td><span class="pill">On track</span></td></tr>
              <tr><td>Billing settings</td><td>Amira</td><td>6</td><td><span class="pill wait">Waiting</span></td></tr>
              <tr><td>Help center</td><td>Theo</td><td>9</td><td><span class="pill">On track</span></td></tr>
            </tbody>
          </table>
        </div>`,
    },
    {
      name: "Studio", hue: 140, address: "type.example/specimen",
      favs: [["F", "#E5484D"], ["T", "#1d1d1f"], ["S", "#30A46C"], ["C", "#FFB224"]],
      pinned: [["Moodboard", "#E5484D"], ["Type tester", "#1d1d1f"]],
      tabs: [["Specimen: a grotesque", "#30A46C", true], ["Color notes, spring", "#FFB224"], ["Kerning pairs to check", "#3E63DD"]],
      page: () => `
        <div class="pg-spec">
          <div class="pg-site pg-wide"><b data-c="#30A46C">T</b>type.example</div>
          <div class="glyphs">Aa <em>Gg</em> Rr</div>
          <p><b>Regular to Extra Bold</b>One family, every weight a step you can see.</p>
          <p><b>Set it tight</b>Display sizes like a little less space between letters.</p>
        </div>`,
    },
    {
      name: "Reading", hue: 80, address: "longreads.example",
      favs: [["R", "#AD7F58"], ["N", "#1d1d1f"], ["P", "#E5484D"], ["L", "#3E63DD"]],
      pinned: [["Reading list", "#AD7F58"]],
      tabs: [["Why we keep too many tabs", "#AD7F58", true], ["The quiet history of the sidebar", "#3E63DD"], ["On slow software", "#E5484D"]],
      page: () => `
        <div class="pg-site"><b data-c="#AD7F58">R</b>longreads.example · Reader</div>
        <h3 class="pg-title">Why we keep too many tabs</h3>
        <p class="pg-meta">12 minutes to read</p>
        <p class="pg-body">A tab is a promise to come back. Most of us make dozens a day and keep almost none, and the browser, patient as ever, holds every one of them open in case we meant it.</p>
        <p class="pg-body">The trick isn’t closing them. It’s giving them somewhere to live.</p>`,
    },
  ];

  const win = document.querySelector("[data-window]");
  if (win) {
    const q = (s) => win.querySelector(s);
    const els = { address: q("[data-address]"), favs: q("[data-favs]"), name: q("[data-space-name]"), rows: q("[data-rows]"), dots: q("[data-dots]"), page: q("[data-page]") };
    const esc = (s) => s.replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" })[c]);
    const tile = (letter, color) => `<b data-c="${color}" aria-hidden="true">${esc(letter)}</b>`;
    // The site's CSP allows no inline style attributes: colors are set through the CSSOM once inserted.
    const tint = (root) => root.querySelectorAll("[data-c]").forEach((el) => el.style.setProperty("--c", el.dataset.c));
    let current = -1;

    spaces.forEach((s, i) => {
      const b = document.createElement("button");
      b.type = "button";
      b.setAttribute("role", "tab");
      b.setAttribute("aria-label", `${s.name} space`);
      b.addEventListener("click", () => show(i));
      els.dots.append(b);
    });

    function show(i, fromKey) {
      i = (i + spaces.length) % spaces.length;
      if (i === current) return;
      const s = spaces[i];
      win.style.setProperty("--h", s.hue);
      els.address.textContent = s.address;
      els.favs.innerHTML = s.favs.map(([l, c]) => `<span>${tile(l, c)}</span>`).join("");
      els.name.textContent = s.name;
      els.rows.innerHTML =
        s.pinned.map(([t, c]) => `<li>${tile(t[0], c)}<span>${esc(t)}</span></li>`).join("") +
        `<li class="label">Tabs</li><li class="newtab"><svg viewBox="0 0 16 16"><path d="M8 3v10M3 8h10"/></svg><span>New Tab</span></li>` +
        s.tabs.map(([t, c, on]) => `<li${on ? ' class="on"' : ""}>${tile(t[0], c)}<span>${esc(t)}</span></li>`).join("");
      tint(els.favs); tint(els.rows);
      [...els.dots.children].forEach((d, n) => {
        d.setAttribute("aria-selected", String(n === i));
        d.tabIndex = n === i ? 0 : -1;
      });
      if (fromKey) els.dots.children[i].focus();

      // The page fades into the next in place: never sideways, never growing.
      const next = document.createElement("article");
      next.className = (i === 3 ? "pg-read " : "") + (current < 0 || reduce.matches ? "" : "arriving");
      next.innerHTML = s.page();
      tint(next);
      next.setAttribute("aria-label", `${s.name} space, current page`);
      const old = [...els.page.children];
      els.page.append(next);
      if (current >= 0 && !reduce.matches) {
        requestAnimationFrame(() => requestAnimationFrame(() => {
          next.classList.remove("arriving");
          old.forEach((o) => o.classList.add("leaving"));
        }));
        setTimeout(() => old.forEach((o) => o.remove()), 460);
      } else old.forEach((o) => o.remove());
      current = i;
    }
    show(0);

    // Arrow keys move between the dots, as a tab list does.
    els.dots.addEventListener("keydown", (e) => {
      if (e.key === "ArrowRight" || e.key === "ArrowLeft") {
        e.preventDefault();
        show(current + (e.key === "ArrowRight" ? 1 : -1), true);
      }
    });

    // ⌃1 to ⌃4, as in Kavoom.
    addEventListener("keydown", (e) => {
      if (!e.ctrlKey || e.metaKey || e.altKey) return;
      const n = Number(e.key);
      if (n >= 1 && n <= spaces.length) { e.preventDefault(); show(n - 1); }
    });

    // Two fingers sideways over the sidebar: one switch per gesture.
    const sb = q("[data-sidebar]");
    let acc = 0, locked = false, idle;
    sb.addEventListener("wheel", (e) => {
      if (Math.abs(e.deltaX) <= Math.abs(e.deltaY)) return;
      e.preventDefault();
      clearTimeout(idle);
      idle = setTimeout(() => { acc = 0; locked = false; }, 180);
      if (locked) return;
      acc += e.deltaX;
      if (Math.abs(acc) > 60) { show(current + (acc > 0 ? 1 : -1)); locked = true; }
    }, { passive: false });

    // A touch swipe on phones.
    let tx = null;
    sb.addEventListener("touchstart", (e) => { tx = e.touches[0].clientX; }, { passive: true });
    sb.addEventListener("touchend", (e) => {
      if (tx == null) return;
      const dx = e.changedTouches[0].clientX - tx;
      if (Math.abs(dx) > 48) show(current + (dx < 0 ? 1 : -1));
      tx = null;
    });
  }

  // The curated colors, as Kavoom has them (SpaceColor): name and OKLCH hue; white and graphite are neutral.
  const curated = [
    ["Rose", 355], ["Peach", 45], ["Sand", 80], ["Sage", 140], ["Mint", 172],
    ["Sky", 240], ["Lavender", 300], ["White", null], ["Graphite", null],
  ];
  const chooser = document.querySelector("[data-swatches]");
  const spec = document.querySelector("[data-specimen]");
  if (chooser && spec) {
    const specName = spec.querySelector("[data-spec-name]");
    let night = false, picked = 0;
    const chip = ([name, hue]) => {
      if (name === "White") return night ? "#000000" : "#ffffff";
      if (name === "Graphite") return night ? "#1F1F21" : "#E4E4E2";
      return night ? `oklch(0.27 0.04 ${hue})` : `oklch(0.915 0.045 ${hue})`;
    };
    curated.forEach((c, i) => {
      const b = document.createElement("button");
      b.type = "button";
      b.setAttribute("role", "radio");
      b.innerHTML = `<span class="chip" aria-hidden="true"></span>${c[0] === "White" ? "White · Black" : c[0]}`;
      b.addEventListener("click", () => pick(i));
      chooser.append(b);
    });
    function paint() {
      [...chooser.children].forEach((b, i) => {
        b.querySelector(".chip").style.setProperty("--chip", chip(curated[i]));
        b.setAttribute("aria-checked", String(i === picked));
        b.tabIndex = i === picked ? 0 : -1;
      });
      const [name, hue] = curated[picked];
      spec.style.setProperty("--h", hue ?? 0);
      spec.toggleAttribute("data-neutral", hue == null);
      spec.toggleAttribute("data-night", night);
      spec.style.background = hue == null ? chip(curated[picked]) : "";
      specName.textContent = name === "White" ? (night ? "Black" : "White") : name;
    }
    function pick(i, focus) {
      picked = (i + curated.length) % curated.length;
      paint();
      if (focus) chooser.children[picked].focus();
    }
    chooser.addEventListener("keydown", (e) => {
      const step = { ArrowRight: 1, ArrowDown: 1, ArrowLeft: -1, ArrowUp: -1 }[e.key];
      if (step) { e.preventDefault(); pick(picked + step, true); }
    });
    spec.querySelectorAll("[data-mode]").forEach((b) => b.addEventListener("click", () => {
      night = b.dataset.mode === "night";
      spec.querySelectorAll("[data-mode]").forEach((o) => o.setAttribute("aria-checked", String(o === b)));
      paint();
    }));
    paint();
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
  // The dome rises as you scroll the first screen: quiet, tied to the scroll, never bouncing.
  const dome = document.querySelector(".hero .dome");
  let ticking = false;
  function onScroll() {
    ticking = false;
    const y = scrollY;
    top.classList.toggle("scrolled", y > 8);
    // It starts a little below the horizon (the ground hides that part) and comes up to sit on it.
    if (dome) dome.style.setProperty("--rise", reduce.matches ? "0" : String(Math.max(0, 56 - y * 0.25)));
  }
  addEventListener("scroll", () => { if (!ticking) { ticking = true; requestAnimationFrame(onScroll); } }, { passive: true });
  onScroll();
})();
