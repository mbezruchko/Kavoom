// Dark pages (Settings › Appearance): a page that's dark on its own is left alone, any other is drawn dark by Dark
// Reader's dynamic theme (darkreader.js, MIT, in Kavoom/Resources/DarkReader; see THIRD_PARTY_NOTICES.md), which
// rewrites the site's own style (its sheets, custom properties, inline styles, shadow roots) rather than filtering it.
// Runs in Kavoom's own script world, in every frame, from the start of the document. DarkPages.swift puts the
// choices in `config` below: { on: default for sites without a choice, sitesOn, sitesOff, sitesForced, native: sites
// last seen dark on their own, marker: the mark this site's own dark look sets on the root, prepaint: the ground a
// page starts on, topWanted and topForced: the top page's choice, for frames, theme: Dark Reader's theme, fix and
// frameFix: Dark Reader's fixes for the page and for its frames }, and Dark Reader itself where it's marked below.
//
// First the site gets to do it: the web view is dark wherever dark pages are on, so `prefers-color-scheme: dark`
// matches and a site with a dark theme of its own uses it. A page starts on a plain dark ground (`prepaint`), so no
// white shows first: its site's own dark if it was last seen dark (with the mark its dark look sets, `marker`), else
// the dark Dark Reader draws white as. Just before the first frame the page has its style in, it's looked at: one
// dark on its own keeps its own colors, any other is drawn by Dark Reader from that frame on. A page that switches its
// theme later is looked at again, with Dark Reader's style switched off.
(() => {
  if (window.__mnDark) return;
  const config = __CONFIG__;
  const isTop = window === window.top;
  const type = document.contentType || '';
  // A page left alone still says so: what Kavoom heard about the page before this one doesn't hold here.
  const leftAlone = () => {
    if (!isTop) return;
    try { window.webkit.messageHandlers.mnDark.postMessage({ darkened: false, native: false, site: '' }); } catch (e) {}
  };
  // A picture, video or PDF opened on its own has nothing to darken.
  if (!/html|xml|text\/plain/.test(type)) { leftAlone(); return; }
  // Web pages, files and Kavoom's own pages; an extension's own page is its own business. A frame with no address of
  // its own (about:blank, srcdoc) is part of the page around it.
  if (!(isTop ? /^(https?|file|about|mn):$/ : /^(https?|file|about):$/).test(location.protocol)) { leftAlone(); return; }

  const siteOf = (host) => host.toLowerCase().replace(/^www\./, '');
  const matches = (site, list) => list.some((s) => site === s || site.endsWith('.' + s));
  const site = siteOf(location.hostname || '');
  // A frame follows the top page's choice. Off holds over anything else kept for the site, and Force is on too, as
  // DarkPages.siteChoice reads them.
  const choice = () => (!isTop ? config.topWanted === true
    : matches(site, config.sitesOff) ? false
      : matches(site, config.sitesOn) || matches(site, config.sitesForced || []) ? true : config.on);
  // Force dark (the site panel, #134): darkened even when it looks dark on its own.
  const forced = () => (isTop ? matches(site, config.sitesForced || []) : config.topForced === true);
  // A frame of a size nobody sees (`look`).
  const tooSmall = () => !isTop && (innerWidth < 40 || innerHeight < 40);
  let wanted = choice();
  // null until the page has been looked at; a site last seen dark starts as dark.
  // Not where dark pages aren't wanted: there the site's own look follows the Mac's, which may be light now.
  let native = isTop && wanted && matches(site, config.native) ? true : null;
  let darkened = false;
  let lastSent = '';
  // The plain script (`DarkPages.plainSource`, no Dark Reader in it) once dark pages are wanted: Dark Reader's takes over.
  let retired = false;

  // MARK: Dark Reader

  // Bytes Kavoom sent as base64 (a style sheet or picture fetched for Dark Reader, up to megabytes): WebKit's own
  // decoder where it has one, else a plain loop, not a callback per byte.
  const bytesOf = (base64) => {
    if (typeof Uint8Array.fromBase64 === 'function') return Uint8Array.fromBase64(base64);
    const text = atob(base64);
    const out = new Uint8Array(text.length);
    for (let i = 0; i < text.length; i++) out[i] = text.charCodeAt(i);
    return out;
  };

  // Dark Reader in this world alone: the page never sees it, and its `window.chrome` stand-in stays here.
  const DarkReader = (() => {
    const module = { exports: {} };
    const exports = module.exports;
    // The pictures it looks at (a background icon, to tell whether it needs turning light) it loads as data: URLs,
    // which a page's Content-Security-Policy can refuse even here, where an extension's own world wouldn't (Hacker
    // News allows its own images only): the picture then counted as missing and the page's icons went with it. So
    // its `Image` is this: a canvas, drawn with the picture as an image loads it where the page allows that, else
    // decoded without loading anything, by the page's own decoder for a bitmap or by Kavoom for an SVG.
    const Image = function () {
      const canvas = document.createElement('canvas');
      canvas.width = 0;
      canvas.height = 0;
      let done = false;
      const fail = () => { if (!done) { done = true; if (canvas.onerror) canvas.onerror(); } };
      const draw = (source, width, height) => {
        if (done) return;
        canvas.width = Math.max(1, Math.round(width));
        canvas.height = Math.max(1, Math.round(height));
        try { canvas.getContext('2d').drawImage(source, 0, 0, canvas.width, canvas.height); } catch (e) { fail(); return; }
        done = true;
        if (canvas.onload) canvas.onload();
      };
      // A data: URL's bytes, read here: fetching it is a request the page's policy could refuse too.
      const blobOf = (url) => {
        const comma = url.indexOf(',');
        const head = url.slice(5, comma);
        const body = url.slice(comma + 1);
        const text = /;base64$/i.test(head) ? atob(body) : decodeURIComponent(body);
        return new Blob([Uint8Array.from(text, (c) => c.charCodeAt(0))], { type: head.split(';')[0] });
      };
      const decode = async (url) => {
        if (!url.startsWith('data:')) { fail(); return; }
        try {
          if (/^data:image\/svg\+xml/i.test(url)) {
            const got = await window.webkit.messageHandlers.mnDarkImage.postMessage(url);
            if (!got || !got.png) { fail(); return; }
            const bytes = bytesOf(got.png);
            const bitmap = await createImageBitmap(new Blob([bytes], { type: 'image/png' }));
            draw(bitmap, got.width, got.height);
          } else {
            const bitmap = await createImageBitmap(blobOf(url));
            draw(bitmap, bitmap.width, bitmap.height);
          }
        } catch (e) { fail(); }
      };
      Object.defineProperty(canvas, 'src', {
        set(url) {
          const real = new window.Image();
          real.onload = () => draw(real, real.naturalWidth, real.naturalHeight);
          real.onerror = () => { decode(String(url)); };
          real.src = url;
        },
      });
      return canvas;
    };
    __DARKREADER__
    return module.exports;
  })();
  // What it can't fetch itself (a style sheet or picture from another site, without CORS) Kavoom fetches for it,
  // without cookies.
  DarkReader.setFetchMethod(async (address) => {
    const url = new URL(address, location.href);
    if (url.origin === location.origin || url.protocol === 'data:' || url.protocol === 'blob:') return fetch(url.href);
    const got = await window.webkit.messageHandlers.mnDarkFetch.postMessage(url.href);
    if (!got || typeof got.body !== 'string') throw new Error('Not fetched: ' + url.href);
    const bytes = bytesOf(got.body);
    return new Response(bytes, { status: 200, headers: { 'Content-Type': got.type || '' } });
  });
  const theme = () => config.theme;
  // A frame's address isn't the page's: the fix for every address alone.
  const fix = () => (isTop ? config.fix : config.frameFix) || null;
  // Dark Reader's first pass over a big page's style takes a while, all in one go. Its own rough dark (its
  // "fallback": every surface on its dark, every text in its light) goes on first, so the page is drawn at once and
  // readable, and the pass runs just after that first paint. It comes off in the frame after the pass: style still
  // loading then has Dark Reader's own fallback (Kavoom's is apart from it, so Dark Reader never empties it early).
  const fallback = document.createElement('style');
  fallback.className = 'darkreader mn-dark-fallback';
  fallback.media = 'screen';
  const fallbackCSS = () => {
    const t = theme();
    return `html, body, body :not(iframe) { background-color: ${t.darkSchemeBackgroundColor} !important; `
      + `border-color: #776e62 !important; color: ${t.darkSchemeTextColor} !important; }`;
  };
  let started = 0;
  // The page's first paint with something in it, which WebKit holds back until there's enough to show: the pass
  // waits for it, so it doesn't hold the paint back too.
  let painted = isTop ? performance.getEntriesByName('first-contentful-paint').length > 0 : true;
  const paintWaiters = [];
  if (!painted) {
    try {
      new PerformanceObserver((list, observer) => {
        if (!list.getEntriesByName('first-contentful-paint').length) return;
        observer.disconnect();
        painted = true;
        paintWaiters.splice(0).forEach((f) => f());
      }).observe({ type: 'paint', buffered: true });
    } catch (e) { painted = true; }
  }
  // Just after the page's first paint, else the next frame; a page that isn't being drawn (a tab behind others) gets
  // neither, so a little later regardless.
  const startSoon = () => {
    const run = ++started;
    const go = () => {
      if (run !== started || !darkened) return;
      started++;
      DarkReader.enable(theme(), fix());
      requestAnimationFrame(() => { if (darkened) fallback.remove(); });
      setTimeout(() => { if (darkened) fallback.remove(); }, 1000);
    };
    if (painted) requestAnimationFrame(() => setTimeout(go, 0));
    else paintWaiters.push(() => setTimeout(go, 0));
    setTimeout(go, painted ? 150 : 1500);
  };
  const apply = (on) => {
    if (on === darkened) return;
    darkened = on;
    started++;
    if (on) {
      dropPrepaint();
      fallback.textContent = fallbackCSS();
      const root = document.head || document.documentElement;
      if (root && fallback.parentNode !== root) root.appendChild(fallback);
      startSoon();
    } else {
      fallback.remove();
      DarkReader.disable();
    }
    send();
  };

  // MARK: The site's own dark ground and mark

  // The plain dark ground a page starts on while it's not known whether it's dark on its own (`prepaint`).
  const prepaint = document.createElement('style');
  prepaint.setAttribute('data-mn-dark', 'prepaint');
  // A frame shows what's around it instead: many have no ground of their own, and would stand on the page as a dark box.
  prepaint.textContent = !config.prepaint || isTop ? config.prepaint || ''
    : ':root { color-scheme: dark !important; } html, body { background: transparent !important; }';
  const putPrepaint = () => {
    const root = document.documentElement;
    if (config.prepaint && root && prepaint.parentNode !== root) root.appendChild(prepaint);
  };
  const dropPrepaint = () => { if (prepaint.parentNode) prepaint.remove(); if (!darkened) fallback.remove(); };
  // One waiting for its style may be drawn meanwhile (a sheet put in by a script holds nothing back), its boxes white
  // on the dark ground: the rough dark goes over them until it can be looked at.
  const veil = () => {
    if (darkened || fallback.parentNode || !document.head) return;
    fallback.textContent = fallbackCSS();
    document.head.appendChild(fallback);
  };

  // A site that marks its dark look on the root by script (a class of "dark", data-theme="dark") draws light until that
  // script has run. Seen setting one, the site's pages start with it (`config.marker`), so its dark style applies from
  // the first sheet. Only a mark the site was seen setting itself, and only where the root has none of its own yet; the
  // site touching it makes it the site's, and one the site never touches by a moment after the page has loaded is
  // taken off again and forgotten (the site's look doesn't use it any more).
  const markAttributes = ['data-color-mode', 'data-theme', 'data-bs-theme', 'data-mode', 'data-color-scheme', 'data-mantine-color-scheme'];
  const markClasses = ['dark', 'dark-mode', 'theme-dark', 'dark-theme'];
  const lightClasses = ['light', 'light-mode', 'theme-light', 'light-theme'];
  const marksOn = (root) => {
    const out = [];
    if (!root || !root.getAttribute) return out;
    for (const a of markAttributes) if ((root.getAttribute(a) || '').toLowerCase() === 'dark') out.push('attr:' + a + '=dark');
    for (const c of markClasses) if (root.classList.contains(c)) out.push('class:' + c);
    return out;
  };
  // What the page came with, before any script of its own ran.
  const servedMarks = isTop ? marksOn(document.documentElement) : [];
  // The mark Kavoom put on the root, while the site hasn't touched it.
  let markPut = null;
  // The site took it off without using it: said once, so it's forgotten.
  let markDropped = false;
  const markWatch = new MutationObserver(() => {
    const root = document.documentElement;
    markWatch.disconnect();
    // The site's now; but a light look it asks for isn't held dark by the class left beside it.
    if (markPut && markPut.cls && root && lightClasses.some((c) => root.classList.contains(c))) root.classList.remove(markPut.cls);
    markPut = null;
  });
  const putMark = () => {
    const root = document.documentElement;
    const m = /^attr:([\w-]+)=dark$|^class:([\w-]+)$/.exec(config.marker || '');
    if (!root || !m) return;
    if (m[1]) {
      if (!markAttributes.includes(m[1]) || root.hasAttribute(m[1])) return;
      root.setAttribute(m[1], 'dark');
      markPut = { attr: m[1] };
    } else {
      if (!markClasses.includes(m[2]) || [...markClasses, ...lightClasses].some((c) => root.classList.contains(c))) return;
      root.classList.add(m[2]);
      markPut = { cls: m[2] };
    }
    markWatch.observe(root, { attributes: true, attributeFilter: [markPut.attr || 'class'] });
  };
  const releaseMark = () => {
    if (!markPut) return;
    markWatch.disconnect();
    const root = document.documentElement;
    if (root) { if (markPut.attr) root.removeAttribute(markPut.attr); else root.classList.remove(markPut.cls); }
    markPut = null;
    markDropped = true;
  };
  // The mark the site's dark look set by script, for Kavoom to keep: "" for none, undefined until the page has loaded
  // (a script setting it may not have run) or while it's the one Kavoom put.
  const markNow = () => {
    if (markDropped) return '';
    if (markPut || document.readyState !== 'complete') return undefined;
    const set = marksOn(document.documentElement).filter((m) => !servedMarks.includes(m));
    return set.length ? set[0] : '';
  };

  // MARK: Is the page dark on its own?

  // Any color the page's computed style gives (rgb(), oklch(), lab(), color()...) as sRGB, by drawing it: a page's own
  // design system may be written in any of them.
  let ink = null;
  const known = new Map();
  const rgba = (text) => {
    if (!text) return null;
    if (known.has(text)) return known.get(text);
    try {
      if (!ink) ink = new OffscreenCanvas(1, 1).getContext('2d', { willReadFrequently: true });
      ink.clearRect(0, 0, 1, 1);
      ink.fillStyle = '#000';
      ink.fillStyle = text;
      ink.fillRect(0, 0, 1, 1);
      const d = ink.getImageData(0, 0, 1, 1).data;
      const c = { r: d[0], g: d[1], b: d[2], a: d[3] / 255 };
      if (known.size > 256) known.clear();
      known.set(text, c);
      return c;
    } catch (e) { return null; }
  };
  const lightness = (c) => (0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b) / 255;

  // Dark Reader's own test for a site with a dark theme of its own (its detector.ts, MIT): points across the window,
  // each one's background light or not, then the root and body. Where the background is see-through, Dark Reader
  // judges by the element's text; here only an element with text of its own is, and one without (a box around other
  // things) by the ground it's drawn on. Its text color is only inherited and may never be drawn: YouTube's dark theme
  // colors its text, not the boxes around it, which kept the black they inherit, so YouTube read as light and Dark
  // Reader went over the whole of its own dark (a heavy page, all the more so for that).
  const hasOwnText = (el) => {
    for (const n of el.childNodes) if (n.nodeType === 3 && n.textContent.trim()) return true;
    return false;
  };
  // The ground a box is drawn on: the nearest background color around it, unless a picture or gradient comes first
  // (a light one over a dark root would read as the root's dark), then not known (null).
  const groundUnder = (el) => {
    for (; el && el.nodeType === 1; el = el.parentElement) {
      const style = getComputedStyle(el);
      if (style.backgroundImage && style.backgroundImage !== 'none') return null;
      const c = rgba(style.backgroundColor);
      if (c && c.a > 0.6) return c;
    }
    return null;
  };
  // Whether what's at a point says the page is light.
  const readsLight = (el, style) => {
    const bg = rgba(style.backgroundColor);
    if (!bg) return true;
    if (bg.a === 1) {
      if (lightness(bg) <= 0.6) return false;
      // A layer that's hardly drawn (its `opacity`) isn't what's seen there, the dark behind it is: every button of
      // YouTube's has a white one over it for the pointer, at 0 until it's pressed.
      const behind = parseFloat(style.opacity) < 0.6 ? groundUnder(el.parentElement) : null;
      return !behind || lightness(behind) > 0.6;
    }
    const under = hasOwnText(el) ? null : groundUnder(el);
    if (under) return lightness(under) > 0.6;
    const text = rgba(style.color);
    return !text || lightness(text) < 0.4;
  };
  // `known`: this page was found dark, or its site was last time. One light thing under a point (a white button, a picked chip, a
  // player whose style isn't there yet) doesn't make it a light page then: more than a quarter of the points do.
  // YouTube, looked at again as a video's preview came up, went under the rough dark for one, preview and all.
  const drawsDark = (known) => {
    const rootStyle = getComputedStyle(document.documentElement);
    if (rootStyle.filter.includes('invert(1)') || rootStyle.colorScheme === 'dark') return true;
    const w = innerWidth, h = innerHeight;
    const stepX = Math.floor(w / Math.min(4, Math.ceil(w / 256))), stepY = Math.floor(h / Math.min(4, Math.ceil(h / 256)));
    const read = new Map();
    let points = 0, light = 0;
    for (let y = Math.floor(stepY / 2); y < h; y += stepY) {
      for (let x = Math.floor(stepX / 2); x < w; x += stepX) {
        const el = document.elementFromPoint(x, y);
        if (!el) continue;
        points++;
        if (el.tagName.toLowerCase() === 'img') continue;
        if (!read.has(el)) read.set(el, readsLight(el, el === document.documentElement ? rootStyle : getComputedStyle(el)));
        if (!read.get(el)) continue;
        if (!known) return false;
        light++;
      }
    }
    if (light * 4 > points) return false;
    const root = rgba(rootStyle.backgroundColor);
    const body = document.body ? rgba(getComputedStyle(document.body).backgroundColor) : { r: 0, g: 0, b: 0, a: 0 };
    if (!root || !body) return false;
    if (root.a === 0 && body.a === 0) {
      const text = rgba(rootStyle.color);
      if (text) return lightness(text) > 0.5;
    }
    const rootL = (1 - root.a) + root.a * lightness(root);
    return (1 - body.a) * rootL + body.a * lightness(body) < 0.5;
  };
  // Dark Reader's style, and Kavoom's ground: switched off to look at the page as it draws itself, and on again in
  // the same go, so nothing is drawn in between.
  const ownSheets = () => {
    const out = [];
    for (const s of document.styleSheets) {
      const node = s.ownerNode;
      if (node && node.classList && (node.classList.contains('darkreader') || node === prepaint)) out.push(s);
    }
    for (const s of document.adoptedStyleSheets || []) {
      try { if (s.cssRules[0] && s.cssRules[0].selectorText && s.cssRules[0].selectorText.startsWith('#__darkreader')) out.push(s); } catch (e) {}
    }
    return out.filter((s) => !s.disabled);
  };
  // Every transition ended where it's going, for a look just after the site switched its theme: one that fades its
  // background over a moment would be read halfway, as the theme it's leaving (#134). Put in and taken out in the same
  // go, so a fade that's under way just ends; nothing is drawn in between.
  const freeze = document.createElement('style');
  freeze.setAttribute('data-mn-dark', 'freeze');
  freeze.textContent = '*, *::before, *::after { transition: none !important; }';
  // True when the page draws itself dark, false when light. `settled`: with its transitions ended (`freeze`).
  const isDarkOnItsOwn = (settled) => {
    if (!settled) return looksDark(native === true);
    const root = document.documentElement;
    root.appendChild(freeze);
    try { getComputedStyle(root).backgroundColor; return looksDark(false); } finally { freeze.remove(); }
  };
  // While a sheet is on its way WebKit leaves switching another off undone: Kavoom's own dark, put aside for a look,
  // is still there, and a light page reads as dark on its own. It was then left alone, white, until it had loaded.
  const failedSheets = new WeakSet();
  addEventListener('error', (e) => { if (e.target && e.target.tagName === 'LINK') failedSheets.add(e.target); }, true);
  const sheetsComing = (within) => {
    if (document.readyState === 'complete' || !within) return false;
    return [...within.querySelectorAll('link[rel~="stylesheet" i]')].some((l) => l.href && !l.sheet && !l.disabled && !failedSheets.has(l)
      && (!l.media || matchMedia(l.media).matches));
  };
  // Taken for light for as long as a sheet is coming, and looked at properly once the page has loaded.
  let guessed = false;
  // A look found this page dark on its own (not only its site last time, as `native` starts): none of Kavoom's dark
  // is on it, so it's read as it is, whatever is still coming.
  let foundDark = false;
  const looksDark = (known) => {
    const meta = document.querySelector('meta[name="color-scheme"]');
    if (meta) {
      const content = (meta.content || '').toLowerCase().trim();
      if (content === 'dark' || content === 'only dark') return true;
      if (content === 'light' || content === 'only light') return false;
    }
    // A dark mark the site set itself (not one Kavoom put there to start it on its own dark).
    const root = document.documentElement;
    if (!markPut && (root.classList.contains('dark') || (document.body && document.body.classList.contains('dark'))
      || (root.dataset.theme || '').toLowerCase() === 'dark')) return true;
    const sheets = ownSheets();
    sheets.forEach((s) => { s.disabled = true; });
    try { return drawsDark(known); } finally { sheets.forEach((s) => { s.disabled = false; }); }
  };
  // Whether there's a page to look at: a body with something drawn in it, and some style of its own.
  const hasStyle = () => {
    if (document.querySelector('meta[name="color-scheme"]')) return true;
    if (document.documentElement.style.backgroundColor || (document.body && document.body.style.backgroundColor)) return true;
    for (const s of document.styleSheets) {
      const node = s.ownerNode;
      if (node && !(node.classList && node.classList.contains('darkreader')) && node !== prepaint) return true;
    }
    return false;
  };
  const styled = () => {
    const body = document.body;
    if (!body) return false;
    if (document.readyState === 'complete') return true;
    if (body.scrollHeight < 32 || body.clientHeight < 32 || !hasStyle()) return false;
    for (const child of body.children) if (!/^(SCRIPT|STYLE|LINK)$/.test(child.tagName)) return true;
    return false;
  };

  // MARK: Whether a look would find anything new

  // On a page Dark Reader draws, a look turns its style off and on again, so the whole page's style is worked out
  // twice: a fifth of a second or more on a big page (CNN, Wikipedia), the page frozen meanwhile. Most looks are only in
  // case (a moment after loading, back in sight, the head changing as ads load, a single-page app's new address) and
  // would find what the last one did. So what could make the page dark or light on its own is noted at each look, and a
  // look only in case is skipped on a darkened page while all of it is as it was: the page's style that's about its
  // look (rules for the root or body, ones naming a theme), its theme marks and inline colors on the root
  // and body, its color-scheme and theme-color, the scheme asked for, the large boxes in the body (an app put in over
  // its loading screen), and roughly how many elements there are (an app drawn into a box that was already there).
  // Component style (a widget's, an ad's, a script's classes) is left out: it changes all the time as a page loads. Where
  // Dark Reader isn't drawing, a look costs a few milliseconds and always runs.
  const rootSelector = /(^|[\s,>~+(])(html|body|:root)(?![\w-])/i;
  // A theme's own class or attribute, whole (.dark, .theme-light, [data-theme]): not a widget's .x-dark-filter.
  const themeSelector = /\.(?:(?:dark|light)(?:-mode|-theme)?|theme-(?:dark|light))(?![\w-])|\[(?:data-color-mode|data-theme|data-bs-theme|data-mode|data-color-scheme|data-mantine-color-scheme)\b/i;
  const aboutTheLookOfThePage = (rule) => {
    if (rule.selectorText !== undefined) return rootSelector.test(rule.selectorText) || themeSelector.test(rule.selectorText);
    if (rule.cssRules) for (const r of rule.cssRules) if (aboutTheLookOfThePage(r)) return true;
    return false;
  };
  // Each sheet's rule count when last read, and how many of those were about the page's look: a sheet a script keeps
  // adding to is read on from where it was.
  const readSheets = new WeakMap();
  // A sheet's part in the page's look: '' if nothing in it is about the look. One that switches with the scheme asked
  // for, or one of a set of named sheets the site switches between, always counts; one from another site, which can't
  // be read (a widget's, mostly: the site's own style is there by the first look), only then.
  const sheetPart = (s) => {
    const node = s.ownerNode;
    const media = s.media ? s.media.mediaText : '';
    const head = (node ? node.nodeName : 'adopted') + ' ' + (s.href || '') + ' ' + media + ' ' + (s.disabled ? 0 : 1);
    const switches = /prefers-color-scheme/i.test(media) || !!(node && node.getAttribute && node.getAttribute('title'));
    let rules = null;
    try { rules = s.cssRules; } catch (e) {}
    if (!rules) return switches ? head : '';
    const count = rules.length;
    let read = readSheets.get(s);
    if (!read || count < read.count) read = { count: 0, about: 0 };
    if (count > read.count) {
      let about = read.about;
      for (let i = read.count; i < count; i++) if (aboutTheLookOfThePage(rules[i])) about++;
      read = { count, about };
      readSheets.set(s, read);
    }
    return read.about || switches ? head + ' ' + read.about : '';
  };
  const isDarkReaderAdopted = (s) => {
    try { return !!(s.cssRules[0] && s.cssRules[0].selectorText && s.cssRules[0].selectorText.startsWith('#__darkreader')); } catch (e) { return false; }
  };
  // The root's or body's own theme marks and inline colors, as the theme watch reads them (`aboutTheLook`).
  const marksOf = (el) => {
    if (!el) return '-';
    const classes = [...tokens(el.getAttribute('class'))].filter((t) => themeWord.test(t)).sort().join(' ');
    const colors = [...declarations(el.getAttribute('style'))].filter(([k]) => lookProperty.test(k) && !k.startsWith('--darkreader'))
      .map(([k, v]) => k + ':' + v).sort().join(';');
    const others = themeAttributes.filter((a) => a !== 'class' && a !== 'style').map((a) => el.getAttribute(a) || '').join(' ');
    return classes + '/' + colors + '/' + others;
  };
  // The page's look as noted, in parts, so the debug state can say which one changed.
  const pageKey = () => {
    const sheets = [];
    for (const s of document.styleSheets) {
      const node = s.ownerNode;
      if (node && ours(node)) continue;
      const part = sheetPart(s);
      if (part) sheets.push(part);
    }
    for (const s of document.adoptedStyleSheets || []) {
      if (isDarkReaderAdopted(s)) continue;
      const part = sheetPart(s);
      if (part) sheets.push(part);
    }
    const metas = ['color-scheme', 'theme-color'].map((name) => {
      const meta = document.querySelector(`meta[name="${name}"]`);
      return meta ? meta.content : '-';
    });
    const boxes = [];
    const body = document.body;
    if (body) {
      const quarter = innerWidth * innerHeight / 4;
      let i = 0;
      for (const child of body.children) {
        if (++i > 64) break;
        if (ours(child)) continue;
        const r = child.getBoundingClientRect();
        if (r.width * r.height >= quarter) boxes.push(i + ' ' + child.nodeName + '#' + child.id);
      }
    }
    return { sheets: sheets.join('|'), marks: marksOf(document.documentElement) + '|' + marksOf(document.body), metas: metas.join('|'),
      scheme: matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'light', boxes: boxes.join('|') };
  };
  const elementCount = () => document.getElementsByTagName('*').length;
  // What the last look saw (null: nothing yet, or it couldn't decide), how many looks ran and were skipped, and why
  // the last few ran or didn't (the debug state).
  let lastKey = null, lastCount = 0, looks = 0, skipped = 0;
  const trail = [];
  const note = (entry) => { trail.push(entry); if (trail.length > 24) trail.shift(); };
  // What changed since the last look: '' for nothing.
  const changeSinceLastLook = () => {
    if (lastKey === null) return 'unseen';
    const count = elementCount();
    // Twice as many or half as many: something new was drawn.
    if (count > lastCount * 2 + 50 || count * 2 + 50 < lastCount) return 'count';
    const key = pageKey();
    for (const part of Object.keys(key)) if (key[part] !== lastKey[part]) return part;
    return '';
  };

  // `settled`: the site just switched its theme, so it's looked at as the theme ends up (`freeze`). `inCase`: nothing
  // says the look changed, so on a darkened page it's only looked at if what makes it changed since the last look.
  // `why`: what asked.
  const check = (settled, inCase, why) => {
    if (retired) return;
    settled = settled === true;
    let reason = why || 'asked';
    if (inCase === true && !settled && darkened && native !== null) {
      const changed = changeSinceLastLook();
      if (!changed) { skipped++; note(reason + ':same'); return; }
      reason += ':' + changed;
    }
    if (darkened && native === false && choice() && !forced() && sheetsComing(document)) { note(reason + ':coming'); return; }
    looks++;
    note(reason);
    guessed = false;
    look(settled);
    if (native !== null && !guessed) { lastKey = pageKey(); lastCount = elementCount(); } else lastKey = null;
  };
  const look = (settled) => {
    wanted = choice();
    // A frame too small to see (a hidden helper page, a one-pixel tracker, a payment script's frame) gets no Dark
    // Reader: there's nothing of it to darken, and each ran all of it. Looked at again if it grows (`resize`).
    if (wanted && tooSmall()) { apply(false); return; }
    if (!wanted || forced()) foundDark = false;
    // Not wanted, it's still looked at, for the bar above it: a page dark on its own gives it its dark (#134).
    // A dark app over an unpainted root and body is dark at both the top and middle; a light page with a dark top bar
    // (star-history.com) is light.
    if (!wanted) { dropPrepaint(); releaseMark(); apply(false); if (styled()) native = isDarkOnItsOwn(settled) || !!quietDark(true); send(); return; }
    if (forced()) { native = null; apply(true); return; }
    if (styled()) {
      guessed = !foundDark && sheetsComing(document);
      // A site last seen dark waits for its sheet on its own dark ground, not under Dark Reader: YouTube has a sheet of
      // its own in the body, and was drawn over for as long as that one took.
      if (guessed && native === true) { fallback.remove(); send(); return; }
      native = !guessed && isDarkOnItsOwn(settled);
      foundDark = native;
      dropPrepaint();
    }
    // Until the page can be looked at it stays on its dark ground (`prepaint`), never white: Dark Reader goes to work
    // only on a page that needs it, not first on every page with a dark look of its own too.
    else if (native === null) { putPrepaint(); send(); return; }
    apply(native !== true);
    send();
  };

  // MARK: Telling Kavoom

  const hex = (c) => '#' + [c.r, c.g, c.b].map((v) => Math.round(v).toString(16).padStart(2, '0')).join('');
  const backgroundOf = (el) => {
    for (; el && el.nodeType === 1; el = el.parentElement) {
      const c = rgba(getComputedStyle(el).backgroundColor);
      if (c && c.a > 0.6) return c;
    }
    return null;
  };
  // The page's color as it's drawn now, for the bar above it.
  const colorOf = () => {
    const body = document.body;
    let c = body ? backgroundOf(body) : null;
    // Nothing painted under a natively dark page: use its dark, not Dark Reader's.
    if (!c && native === true && !darkened) c = quietDark();
    if (!c) c = darkened || native === true ? rgba(theme().darkSchemeBackgroundColor) : { r: 255, g: 255, b: 255, a: 1 };
    // A page dark on its own whose root and body paint white or nothing (a dark app laid over them): the dark at its
    // top, else its middle, which is what's seen under the bar (#134). Only a quiet dark, not a button's green.
    if (native === true && !darkened && lightness(c) >= 0.5 && body) c = quietDark() || c;
    return hex(c);
  };
  // The quiet dark at the page's top, else its middle: what's seen under the bar. Not a button's green.
  // `both`: only when top and middle are both a quiet dark (returns the top's).
  const quietDark = (both) => {
    if (!document.body) return null;
    let found = null;
    for (const [x, y] of [[0.5, 0.02], [0.5, 0.5]]) {
      const el = document.elementFromPoint(innerWidth * x, innerHeight * y);
      const under = el ? backgroundOf(el) : null;
      const quiet = under && lightness(under) < 0.3 && Math.max(under.r, under.g, under.b) - Math.min(under.r, under.g, under.b) <= 48;
      if (quiet && !both) return under;
      if (!quiet && both) return null;
      if (quiet && !found) found = under;
    }
    return found;
  };
  // Only the top page tells Kavoom; a frame's look is the page's business.
  const send = () => {
    if (!isTop || retired) return;
    // `looked`: whether checked yet; until then `native` is unset.
    const message = { darkened, native: native === true, color: colorOf(), site, wanted, looked: native !== null };
    if (native === true && !darkened) { const mark = markNow(); if (mark !== undefined) message.marker = mark; }
    const key = JSON.stringify(message);
    if (key === lastSent) return;
    lastSent = key;
    try { window.webkit.messageHandlers.mnDark.postMessage(message); } catch (e) {}
  };

  // MARK: When to look

  // The page is looked at again whenever its look may have changed, live, for as long as it's open (#134): a site
  // switching its theme with its own selector, an app drawing its dark over a white page after it has loaded, a
  // style sheet swapped. Never more than once a `delay` from the first change asking: a page changing all the time
  // is looked at as often as that, not once per change. A look asked for sooner than the one waiting takes its place.
  let checkTimer = 0, checkDue = 0, checkSettled = false, checkWhy = '';
  const checkSoon = (delay, settled, why) => {
    if (retired) return;
    if (settled) checkSettled = true;
    if (!checkWhy || settled) checkWhy = why;
    const due = performance.now() + delay;
    if (checkTimer && checkDue <= due) return;
    clearTimeout(checkTimer);
    checkDue = due;
    checkTimer = setTimeout(() => {
      checkTimer = 0;
      const s = checkSettled, w = checkWhy;
      checkSettled = false;
      checkWhy = '';
      check(s, true, w);
    }, delay);
  };
  // The site switched its theme (a class, data-theme, color-scheme or style on the root or body): looked at almost at
  // once, as the theme ends up, so Dark Reader takes over a page that went light, or steps aside for one that went
  // dark, before much of the other is drawn; and again a little later, for a site whose script finishes it in steps.
  const themeChanged = () => {
    checkSoon(40, true, 'theme');
    setTimeout(() => checkSoon(0, true, 'theme'), 700);
  };
  // Only a change that's about the look: a theme mark set, a class like "dark" or "theme-light" put on or taken off,
  // or the root's or body's own background, colors or color-scheme set inline. A site that sets a class or style on
  // its body as you scroll or open a menu isn't looked at again for it.
  const themeWord = /dark|light|theme|night|day|mode|scheme/i;
  const tokens = (text) => new Set((text || '').split(/\s+/).filter(Boolean));
  const declarations = (text) => {
    const out = new Map();
    for (const part of (text || '').split(';')) {
      const i = part.indexOf(':');
      if (i > 0) out.set(part.slice(0, i).trim().toLowerCase(), part.slice(i + 1).trim());
    }
    return out;
  };
  const lookProperty = /^(color|color-scheme|background|background-color)$|^--.*(color|bg|background|theme|surface|scheme|base)/;
  const aboutTheLook = (r) => {
    const now = r.target.getAttribute(r.attributeName);
    if (r.attributeName === 'class') {
      const was = tokens(r.oldValue), is = tokens(now);
      return [...was].some((t) => !is.has(t) && themeWord.test(t)) || [...is].some((t) => !was.has(t) && themeWord.test(t));
    }
    if (r.attributeName === 'style') {
      const was = declarations(r.oldValue), is = declarations(now);
      return [...new Set([...was.keys(), ...is.keys()])].some((k) => lookProperty.test(k) && was.get(k) !== is.get(k));
    }
    return r.oldValue !== now;
  };
  const themes = new MutationObserver((records) => { if (records.some(aboutTheLook)) themeChanged(); });
  const themeAttributes = ['class', 'style', 'data-theme', 'data-color-mode', 'data-mode', 'data-bs-theme', 'data-color-scheme',
    'data-mantine-color-scheme'];
  const themeOptions = { attributes: true, attributeOldValue: true, attributeFilter: themeAttributes };
  // Dark Reader's own nodes and Kavoom's aren't the page changing.
  const ours = (node) => node.nodeType !== 1 || node === prepaint || node === freeze || node === fallback
    || (node.classList && node.classList.contains('darkreader')) || (node.getAttribute('name') || '') === 'darkreader';
  const theirs = (records) => records.some((r) => r.type === 'attributes' ? !ours(r.target)
    : [...r.addedNodes, ...r.removedNodes].some((n) => !ours(n)));
  // What else can change the look: the body's own children (an app's root put in or swapped), and the head's style
  // sheets, their media and addresses, and its color-scheme and theme-color.
  const content = new MutationObserver((records) => { if (theirs(records)) checkSoon(400, false, 'content'); });
  let watchedBody = null;
  const watchBody = () => {
    if (document.body && document.body !== watchedBody) {
      watchedBody = document.body;
      themes.observe(watchedBody, themeOptions);
      content.observe(watchedBody, { childList: true });
    }
  };
  let watchedHead = null;
  const watchHead = () => {
    if (document.head && document.head !== watchedHead) {
      watchedHead = document.head;
      content.observe(watchedHead, { childList: true, subtree: true, attributes: true, attributeFilter: ['href', 'media', 'disabled', 'content'] });
    }
  };
  // A fade of the root's or body's background, once it's done.
  addEventListener('transitionend', (e) => {
    if ((e.target === document.documentElement || e.target === document.body) && /^(background|color|all)/.test(e.propertyName)) checkSoon(30, false, 'transition');
  }, true);
  document.addEventListener('visibilitychange', () => { if (document.visibilityState === 'visible') checkSoon(100, false, 'visible'); });
  // A frame that was too small to darken may have grown to be seen: a site's cookie question is made out of sight and
  // then shown. That one is looked at now, before it's drawn, or it would be white until then.
  let wasSmall = tooSmall();
  if (!isTop) addEventListener('resize', () => {
    const grown = wasSmall && !tooSmall();
    wasSmall = tooSmall();
    if (darkened || wasSmall) return;
    if (grown) check(false, false, 'grown'); else checkSoon(200, false, 'resize');
  });
  // While the page comes in it's looked at just before each frame is drawn (`requestAnimationFrame` runs then), until
  // it has its style: the first look decides it in the frame its own colors would first show in.
  let decided = false;
  // Once the next frame is drawn; a page out of sight draws none.
  const afterDrawing = (f) => {
    let done = false;
    const go = () => { if (!done) { done = true; f(); } };
    requestAnimationFrame(() => setTimeout(go, 0));
    setTimeout(go, 300);
  };
  const beforeFrame = () => {
    if (decided) return;
    watchBody();
    watchHead();
    if (!wanted || forced()) { decided = true; return; }
    // One whose head still waits for a sheet isn't drawn yet either.
    if (styled()) {
      if (!sheetsComing(document.head)) { decided = true; check(false, false, 'first'); return; }
      if (!tooSmall()) veil();
    }
    requestAnimationFrame(beforeFrame);
  };

  // No white page first: a page starts on a dark ground until it's looked at, its site's own dark if it was last
  // seen dark (with its own dark mark), else the dark Dark Reader draws white as. A forced one is darkened at once.
  if (wanted && forced() && !tooSmall()) apply(true);
  else { if (wanted) { putPrepaint(); if (native === true) putMark(); } send(); }
  requestAnimationFrame(beforeFrame);
  if (document.documentElement) themes.observe(document.documentElement, themeOptions);
  document.addEventListener('DOMContentLoaded', () => {
    watchBody();
    watchHead();
    const ready = () => { if ((!decided || !wanted) && styled() && !(wanted && sheetsComing(document.head))) { decided = true; check(false, false, 'ready'); } };
    // Where dark pages aren't wanted it's only looked at for the bar above it: after the page has been drawn, not before,
    // when it would have WebKit work out the page's style and layout while its scripts wait.
    if (wanted) ready(); else afterDrawing(ready);
  });
  addEventListener('load', () => {
    decided = true;
    // A mark the site never touched isn't one its look uses now.
    if (markPut) setTimeout(() => { if (markPut) { releaseMark(); check(false, false, 'mark'); } }, 2000);
    check(false, true, 'load');
    watchBody();
    watchHead();
    // An app that draws a light loading screen, then its own dark, by a style its watched parts don't show (on a
    // darkened page, only if what makes its look changed: `check`).
    for (const t of [600, 2000, 5000, 10000]) setTimeout(() => checkSoon(0, false, 'timer'), t);
  });
  // Back from the back-forward cache, the tab may hold another page's look since: said again even if unchanged here.
  addEventListener('pageshow', (e) => { if (e.persisted) { lastSent = null; check(false, false, 'pageshow'); } });
  // The look the page is asked for changed (the Mac's, or a site's choice): a site that follows it switches its theme.
  matchMedia('(prefers-color-scheme: dark)').addEventListener('change', themeChanged);

  window.__mnDark = {
    // Kavoom's choice changed (a setting, the site's own row, the Mac's appearance).
    set(config2) {
      const themeWas = JSON.stringify(config.theme);
      Object.assign(config, config2);
      // Pure black changed: drawn again with the new theme.
      if (darkened && JSON.stringify(config.theme) !== themeWas) DarkReader.enable(theme(), fix());
      check(false, false, 'set');
    },
    // Kavoom asking again (a single-page app's new address, a change of look drawn): only if anything changed.
    check: () => check(false, true, 'kavoom'),
    state: () => ({ wanted, darkened, native, color: colorOf(), engine: 'darkreader', forced: forced(), plain: DarkReader.plain === true,
      looks, skipped, trail: trail.slice() }),
    // The plain script, which steps aside for Dark Reader's (`retire`) once dark pages are wanted.
    plain: DarkReader.plain === true,
    retire() { retired = true; clearTimeout(checkTimer); themes.disconnect(); content.disconnect(); delete window.__mnDark; },
  };
})();
