// JSON opened on its own (an API's answer, a .json file): shown as a tree you can fold, colored as code, with a switch
// to the text as it came (Raw), as the JSON Formatter extension does, in Kavoom's look. JSONViewer.swift puts the design's
// style and the words in `config`. Runs in Kavoom's own script world, in the top frame, once the document is in, and only
// where WebKit shows the answer as text (one <pre> in the body): JSON, or plain text that parses as an object or array.
// The text stays in the document, hidden while the tree shows, so Raw is exactly what came and Find finds it there.
(() => {
  if (window.__mnJSON) return;
  window.__mnJSON = true;
  const config = __CONFIG__;
  const type = (document.contentType || '').toLowerCase();
  const declared = /^(application|text)\/([a-z0-9.-]*\+)?json$/.test(type);
  if (!declared && type !== 'text/plain') return;
  const body = document.body;
  const pre = body && body.childElementCount === 1 && body.firstElementChild.tagName === 'PRE' ? body.firstElementChild : null;
  if (!pre) return;
  const text = pre.textContent;
  if (text.length > config.limit || !/^\s*[{[]/.test(text)) return;

  // A number JavaScript can't hold as written (a big ID, 1.0, 1e3) keeps the text it came as, where WebKit tells it.
  class Exact { constructor(source) { this.source = source; } }
  let exact = false;
  try { JSON.parse('1', (key, value, context) => { exact = !!context && typeof context.source === 'string'; return value; }); } catch (e) {}
  let data;
  try {
    data = exact
      ? JSON.parse(text, (key, value, context) => typeof value === 'number' && context && typeof context.source === 'string'
        && String(value) !== context.source ? new Exact(context.source) : value)
      : JSON.parse(text);
  } catch (e) { return; }
  if (data === null || typeof data !== 'object') return;

  // A style sheet made by script: a site's Content Security Policy keeps out a page's own <style>, not this.
  try {
    const sheet = new CSSStyleSheet();
    sheet.replaceSync(config.style);
    document.adoptedStyleSheets = [...document.adoptedStyleSheets, sheet];
  } catch (e) { return; }

  const make = (tag, className, content) => {
    const element = document.createElement(tag);
    if (className) element.className = className;
    if (content !== undefined) element.textContent = content;
    return element;
  };
  const isTree = (value) => value !== null && typeof value === 'object' && !(value instanceof Exact);
  const size = (value) => Array.isArray(value) ? value.length : Object.keys(value).length;
  // A count in the form the language gives n: each form comes with a number of its own (`Words.countedForms`).
  const plural = new Intl.PluralRules(config.words.language);
  const sizeText = (value) => {
    const n = size(value);
    const forms = Array.isArray(value) ? config.words.items : config.words.keys;
    const form = forms.find((f) => plural.select(f.n) === plural.select(n)) || forms[forms.length - 1];
    return form.text.replace('{n}', n.toLocaleString());
  };
  const link = /^https?:\/\/[^\s"]+$/i;

  function scalar(value) {
    if (value instanceof Exact) return make('span', 'mnj-number', value.source);
    switch (typeof value) {
      case 'string': {
        const quoted = JSON.stringify(value);
        if (value.length > 2048 || !link.test(value)) return make('span', 'mnj-string', quoted);
        // A link opens as any link on a page does.
        const span = make('span', 'mnj-string');
        const a = make('a', 'mnj-link', quoted.slice(1, -1));
        a.href = value;
        span.append('"', a, '"');
        return span;
      }
      case 'number': return make('span', 'mnj-number', String(value));
      case 'boolean': return make('span', 'mnj-literal', String(value));
      default: return make('span', 'mnj-literal', 'null');
    }
  }

  // What's inside an object or array, by its element, and those already made, when first unfolded.
  const contents = new WeakMap();
  const filled = new WeakSet();

  // One entry: its line, with its key in an object, then its value, or for an object or array its bracket, folded
  // to a count until it's opened, what's in it, and the line that closes it.
  function entry(key, value, last) {
    const line = make('div', 'mnj-line');
    if (key !== null) line.append(make('span', 'mnj-key', JSON.stringify(key)), make('span', 'mnj-punct', ': '));
    const comma = () => make('span', 'mnj-punct', ',');
    if (!isTree(value) || size(value) === 0) {
      line.append(isTree(value) ? make('span', 'mnj-punct', Array.isArray(value) ? '[]' : '{}') : scalar(value));
      if (!last) line.append(comma());
      return line;
    }
    const [open, close] = Array.isArray(value) ? ['[', ']'] : ['{', '}'];
    const node = make('div', 'mnj-node');
    const toggle = make('span', 'mnj-toggle');
    toggle.setAttribute('role', 'button');
    toggle.setAttribute('aria-expanded', 'false');
    line.prepend(toggle);
    line.append(make('span', 'mnj-punct', open), make('span', 'mnj-folded mnj-count', sizeText(value)), make('span', 'mnj-folded mnj-punct', close));
    if (!last) line.append(make('span', 'mnj-folded mnj-punct', ','));
    const end = make('div', 'mnj-line mnj-end');
    end.append(make('span', 'mnj-punct', close));
    if (!last) end.append(comma());
    node.append(line, make('div', 'mnj-kids'), end);
    contents.set(node, value);
    return node;
  }

  function unfold(node, on) {
    const value = contents.get(node);
    if (!value) return;
    if (on && !filled.has(node)) {
      filled.add(node);
      const items = Array.isArray(value) ? value.map((v) => [null, v]) : Object.entries(value);
      const fragment = document.createDocumentFragment();
      items.forEach(([k, v], i) => fragment.append(entry(k, v, i === items.length - 1)));
      node.children[1].append(fragment);
    }
    node.classList.toggle('mnj-open', on);
    node.firstElementChild.firstElementChild.setAttribute('aria-expanded', String(on));
  }

  const tree = make('div', 'mnj-tree');
  const top = entry(null, data, true);
  tree.append(top);
  // Unfolded level by level, as far as about `config.unfolded` lines go; the levels below start folded. The top is
  // always open.
  let room = config.unfolded;
  for (const queue = [top]; queue.length;) {
    const node = queue.shift();
    const n = size(contents.get(node));
    if (node !== top && n > room) break;
    room -= n;
    unfold(node, true);
    for (const child of node.children[1].children) if (child.classList.contains('mnj-node')) queue.push(child);
  }

  // A click on the arrow or a folded count opens or closes it; with ⌥, everything inside it too.
  tree.addEventListener('click', (event) => {
    const target = event.target.closest('.mnj-toggle, .mnj-count');
    if (!target) return;
    const node = target.closest('.mnj-node');
    const on = !node.classList.contains('mnj-open');
    if (!event.altKey) { unfold(node, on); return; }
    const all = [node];
    while (all.length) {
      const next = all.pop();
      unfold(next, on);
      if (on || filled.has(next)) for (const child of next.children[1].children) if (child.classList.contains('mnj-node')) all.push(child);
    }
  });

  // Raw or Parsed, on one track with the chosen one raised, as Kavoom's own sliding switches.
  const choice = make('div', 'mnj-switch');
  choice.setAttribute('role', 'radiogroup');
  const raw = make('button', null, config.words.raw);
  const parsed = make('button', null, config.words.parsed);
  const show = (asTree) => {
    document.documentElement.classList.toggle('mnj-raw', !asTree);
    raw.setAttribute('aria-checked', String(!asTree));
    parsed.setAttribute('aria-checked', String(asTree));
  };
  for (const [button, asTree] of [[raw, false], [parsed, true]]) {
    button.setAttribute('role', 'radio');
    button.addEventListener('click', () => show(asTree));
  }
  choice.append(make('span', 'mnj-thumb'), raw, parsed);
  show(true);
  document.documentElement.classList.add('mnj-json');
  body.append(choice, tree);
})();
