// Kavoom site: switching between the captured spaces, day and night, the Arc countdown, and the dome rising.
(() => {
  const reduce = matchMedia("(prefers-reduced-motion: reduce)");

  // The hero's spaces: each a capture of Kavoom; the buttons, ⌃1 to ⌃4 and a sideways swipe change which shows.
  // The next picture fades in over the last, in place, as Kavoom's own page does on a switch.
  const shot = document.querySelector("[data-shot]");
  const tabs = document.querySelector("[data-tabs]");
  if (shot && tabs) {
    const pictures = [...shot.querySelectorAll("img")];
    const buttons = [...tabs.querySelectorAll("button")];
    let current = 0;
    shot.id = "space-shot";
    shot.setAttribute("role", "tabpanel");
    function show(i, focus) {
      i = (i + pictures.length) % pictures.length;
      pictures.forEach((p, n) => {
        p.classList.toggle("on", n === i);
        p.setAttribute("aria-hidden", String(n !== i));
      });
      buttons.forEach((b, n) => {
        b.setAttribute("aria-selected", String(n === i));
        b.setAttribute("aria-controls", "space-shot");
        b.tabIndex = n === i ? 0 : -1;
      });
      if (focus) buttons[i].focus();
      current = i;
    }
    buttons.forEach((b, i) => b.addEventListener("click", () => show(i)));
    tabs.addEventListener("keydown", (e) => {
      const step = { ArrowRight: 1, ArrowLeft: -1 }[e.key];
      if (step) { e.preventDefault(); show(current + step, true); }
    });
    // ⌃1 to ⌃4, as in Kavoom.
    addEventListener("keydown", (e) => {
      if (!e.ctrlKey || e.metaKey || e.altKey) return;
      const n = Number(e.key);
      if (n >= 1 && n <= pictures.length) { e.preventDefault(); show(n - 1); }
    });
    // Two fingers sideways over the window: one switch per gesture.
    let acc = 0, locked = false, idle;
    shot.addEventListener("wheel", (e) => {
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
    shot.addEventListener("touchstart", (e) => { tx = e.touches[0].clientX; }, { passive: true });
    shot.addEventListener("touchend", (e) => {
      if (tx == null) return;
      const dx = e.changedTouches[0].clientX - tx;
      if (Math.abs(dx) > 48) show(current + (dx < 0 ? 1 : -1));
      tx = null;
    });
    show(0);
  }

  // The same space by day and at night; the palette beside it follows.
  const stage = document.querySelector("[data-daynight]");
  if (stage) {
    const pictures = [...stage.querySelectorAll(".dn-frame img")];
    const modes = [...stage.querySelectorAll("[data-mode]")];
    modes.forEach((b) => b.addEventListener("click", () => {
      const night = b.dataset.mode === "night";
      stage.toggleAttribute("data-night", night);
      pictures.forEach((p, n) => {
        p.classList.toggle("on", n === (night ? 1 : 0));
        p.setAttribute("aria-hidden", String(n !== (night ? 1 : 0)));
      });
      modes.forEach((o) => {
        o.setAttribute("aria-checked", String(o === b));
        o.tabIndex = o === b ? 0 : -1;
      });
    }));
    stage.querySelector(".seg").addEventListener("keydown", (e) => {
      const step = { ArrowRight: 1, ArrowDown: 1, ArrowLeft: -1, ArrowUp: -1 }[e.key];
      if (!step) return;
      e.preventDefault();
      const i = modes.findIndex((m) => m.getAttribute("aria-checked") === "true");
      const next = modes[(i + step + modes.length) % modes.length];
      next.click(); next.focus();
    });
    pictures[1].setAttribute("aria-hidden", "true");
    modes[1].tabIndex = -1;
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
