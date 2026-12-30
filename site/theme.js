// Day or night. Runs before the page is drawn, so it never flashes the other one: the Mac's own choice, unless the
// button in the top bar has said otherwise.
(() => {
  const KEY = "kavoom-theme", root = document.documentElement, night = matchMedia("(prefers-color-scheme: dark)");
  const saved = () => { try { return localStorage.getItem(KEY); } catch { return null; } };
  const wanted = () => { const s = saved(); return s === "dark" || s === "light" ? s : night.matches ? "dark" : "light"; };
  const button = () => document.querySelector("[data-theme-toggle]");

  // Kavoom's pictures were taken by day and at night, under the same names: /ui/sb/… and /ui/night/sb/…, /shots/split
  // and /shots/split-night. Those marked `data-pic` go with the page.
  const NIGHT = [[/\/ui\/(?!night\/)/g, "/ui/night/"], [/(\/shots\/[a-z-]+?)(?<!-night)(@2x)?\.avif/g, "$1-night$2.avif"]];
  const DAY = [[/\/ui\/night\//g, "/ui/"], [/-night(@2x)?\.avif/g, "$1.avif"]];
  const named = (text, theme) => (theme === "dark" ? NIGHT : DAY).reduce((s, [a, b]) => s.replace(a, b), text);
  function dress(img, theme) {
    const src = named(img.getAttribute("src"), theme);
    if (src === img.getAttribute("src")) return;
    if (img.srcset) img.srcset = named(img.srcset, theme);
    img.src = src;
    if (img.dataset.base) img.dataset.base = theme === "dark" ? `night/${img.dataset.base}` : img.dataset.base.replace("night/", "");
  }
  const pictures = () => [...document.querySelectorAll("img[data-pic]")];
  const seen = (img) => { const r = img.getBoundingClientRect(); return r.bottom > 0 && r.top < innerHeight; };

  function show(theme) {
    root.dataset.theme = theme;
    document.querySelector('meta[name="theme-color"]')?.setAttribute("content", theme === "dark" ? "#0F1A14" : "#F4FAEF");
    button()?.setAttribute("aria-pressed", String(theme === "dark"));
    pictures().forEach((img) => dress(img, theme));
    document.dispatchEvent(new CustomEvent("themechange", { detail: theme }));
  }
  // The pictures on screen as `theme` has them, fetched ahead, so they turn with the page and not after it.
  function fetchAhead(theme) {
    return Promise.all([...document.querySelectorAll("img[data-pic], [data-win] .lay img, [data-mini-sb] img")].filter((img) => !img.src.startsWith("data:") && seen(img)).map((img) => {
      const next = new Image();
      if (img.srcset) { next.sizes = img.sizes; next.srcset = named(img.srcset, theme); }
      next.src = named(img.getAttribute("src"), theme);
      return next.decode().catch(() => {});
    }));
  }
  let turn = 0, going = null;
  async function change(theme) {
    const mine = ++turn;
    going = theme;
    if (theme === root.dataset.theme) return;
    await Promise.race([fetchAhead(theme), new Promise((r) => setTimeout(r, 600))]);
    if (mine !== turn) return;
    // The whole page at once, rather than each part in its own time: the day rises over the night, or sets (style.css).
    if (document.startViewTransition && !matchMedia("(prefers-reduced-motion: reduce)").matches) {
      root.dataset.turn = theme === "dark" ? "dusk" : "dawn";
      document.startViewTransition(() => show(theme)).finished.finally(() => { if (mine === turn) delete root.dataset.turn; });
    } else show(theme);
  }

  show(wanted());
  // Each picture in its night's clothes as the page is read, before it's drawn.
  if (root.dataset.theme === "dark") {
    const reading = new MutationObserver((all) => {
      for (const { addedNodes } of all) for (const n of addedNodes) if (n.matches?.("img[data-pic], img[data-base]")) dress(n, "dark");
    });
    reading.observe(root, { childList: true, subtree: true });
    document.addEventListener("DOMContentLoaded", () => reading.disconnect());
  }
  night.addEventListener("change", () => change(wanted()));
  // Changed in another tab.
  addEventListener("storage", (e) => { if (e.key === KEY || e.key === null) change(wanted()); });
  document.addEventListener("DOMContentLoaded", () => {
    const b = button();
    if (!b) return;
    b.hidden = false;
    b.setAttribute("aria-pressed", String(root.dataset.theme === "dark"));
    const other = () => ((going || root.dataset.theme) === "dark" ? "light" : "dark");
    b.addEventListener("pointerenter", () => fetchAhead(other()));
    b.addEventListener("click", () => {
      const next = other();
      // Back to what the Mac has: it follows the Mac again.
      try { if (next === (night.matches ? "dark" : "light")) localStorage.removeItem(KEY); else localStorage.setItem(KEY, next); } catch { /* for this visit only */ }
      change(next);
    });
  });
})();
