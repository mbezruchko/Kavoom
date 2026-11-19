# Recorded DevTools sessions

Sessions recorded from Chrome's DevTools frontend running in Mn, for the translator's tests. One JSON object per line,
in order, with `t` in milliseconds since recording started.

## Translator sessions

Recorded with `mnctl cdt record <path>` … `mnctl cdt stop` (Debug builds, `Mn/DevTools/ChromeDevToolsWindowController.swift`).
`test/replay.test.mjs` replays every file that has `attach` rows: `attach`, `cdp-out` and `webkit-in` go into the
translator again in order, and what it sends must match the recorded `webkit-out` and `cdp-in`.

| `kind` | `message` |
|---|---|
| `domains` | The translator's domain flags when recording started; the replay uses the same. |
| `attach` | The page target Mn attached the translator to, as a string; `new:` in front when it came with a new WebKit connection, empty for none. |
| `cdp-out` | A CDP message from Chrome's frontend to the translator. |
| `cdp-in` | A CDP message from the translator to the frontend. |
| `webkit-out` | A WebKit protocol message from the translator to the page's backend. |
| `webkit-in` | A WebKit protocol message from the backend to the translator. |

Save a recording with `node DevToolsAdapter/save-session.mjs <recorded.jsonl> <fixture.jsonl.gz>`, never by copying it
(`.gz` keeps large sessions small; plain `.jsonl` works too):
recordings hold what pages sent. The script replaces cookies (headers and cookie values), client addresses servers
echo back (`x-client-ip` and the like), authorization and any other IP address with `<redacted>`, and cuts strings over
4096 characters (page sources, large scripts). A string holding JSON is cleaned inside, so it stays valid. `test/fixtures-privacy.test.mjs` fails
for any fixture that still holds a cookie value, an IP address or authorization, and `scripts/git-hooks/pre-commit`
runs it on the staged fixtures (`git config core.hooksPath scripts/git-hooks`).

| File | Recorded |
|---|---|
| `mvp-css.jsonl.gz` | Every domain on, Elements open on a local test page (external sheet, `<style>`, style attribute, `@media`, `@supports`, `@container`, `@layer`, `@scope`, nesting, `:hover`, `::before`, grid, flex): edits to properties, the inline style, a selector and a media query, a new rule, `:hover` forced, Computed and fonts, grid and flex overlays; then a cross-site navigation (to localhost) and styles there. |
| `mvp-dom.jsonl.gz` | Every domain but CSS on, Elements open: example.com, a node expanded, an attribute set, a node appended by the page, `setOuterHTML`, search, box model and highlight, the element picker on the link, `$0`; then a cross-site navigation to en.wikipedia.org and its document. |
| `mvp-network.jsonl.gz` | Every domain but CSS on, Network open: example.com reloaded, a fetch, a cross-origin POST with a JSON body, a request to a host that doesn't exist, a WebSocket echo, cookies; then a cross-site navigation to en.wikipedia.org (the document and its subresources). |
| `mvp-target-runtime-console.jsonl.gz` | Every domain but CSS on, Console open: example.com, evaluations, `console.log`/`warn`, an uncaught `TypeError`, object properties; a cross-site navigation to en.wikipedia.org (process swap); the page's process killed and the reconnect; evaluation and `console.log` after it. |

## Spike 1 sessions

From spike 1 (`Mn/Developer/DevToolsFrontendSpike.swift`), with no backend behind the frontend:

| `kind` | What it is |
|---|---|
| `open` | The frontend's URL as opened, `url` (its query picks the first panel). |
| `out` | A message the frontend sent, `message` (a CDP command). |
| `in` | A message Mn delivered to the frontend, `message`. |
| `host` | A call to Mn's `InspectorFrontendHost`: `name`, and its `args` summarized (functions as `"[function]"`, long values cut to 300 characters). |
| `console` | Something the frontend logged as an error or warning, or an uncaught error: `level`, `text`. |
| `file` | A file `mn-devtools://` couldn't serve: `path`, `status`. |

`t` is milliseconds since Mn started recording.

| File | Recorded |
|---|---|
| `startup-elements.jsonl` | devtools-frontend `3d48567555b6795967c376050698efe2bf4f0f98` (Chrome 159 Stable), opened on Elements (`panel=elements`), with no backend: every command answered `-32601` "method not found". 12 s. |
| `startup-console.jsonl` | The same, opened on Console. |
| `startup-network.jsonl` | The same, opened on Network. |
