# DevTools adapter: MVP progress

Plan: `docs/devtools-adapter-plan.md`, section 7. Each domain sits behind its own flag in the translator
(`DEFAULT_DOMAINS` in `DevToolsAdapter/translator.js`); `defaults write com.mbezruchko.mn.dev ChromeDevToolsDomains -dict-add <domain> -bool <on>`
overrides one. The whole feature is off unless `ChromeDevTools` is set; then Developer › Chrome DevTools (⌥⇧⌘I).

How to check: `node --test DevToolsAdapter/test` (no dependencies, Node 22+).

## 1. Target attach

Flags: `target`, `page`. Status: done, waiting for review.

- Mn opens a hidden WebKit inspector connection for the tab (`Mn/DevTools/InspectorBackendChannel.swift`) and tells
  the translator the page's target. The translator answers the frontend's `Target.setAutoAttach`,
  `setDiscoverTargets` and the rest itself: Chrome's frontend sees one page target, the connection it opened.
- On attach it turns off whatever WebKit's own (silenced) interface had enabled, so events come only for what Chrome's
  frontend asked for, and `Target.setPauseOnStart(false)`.
- Process swaps: a provisional target gets the enabled domains before it commits; `didCommitProvisionalTarget`
  moves everything to the new target and clears execution contexts. Paused provisional targets are resumed.
- Page: `enable`, `getResourceTree`, `getFrameTree`, `getResourceContent`, `reload`, `navigate`,
  `getNavigationHistory`, `frameNavigated`, `frameDetached`, `domContentEventFired`, `loadEventFired`;
  `Emulation.setEmulatedMedia` → `Page.setEmulatedMedia`; `Storage.getStorageKey` from the frame's origin.
- Crash: `webViewWebContentProcessDidTerminate` (or no answer to a page command in 8 s) shows "Page crashed —
  reconnecting…". Mn reloads the page in a new process; when that load ends, the WebKit connection is closed and opened
  again (reusing the old one leaves WebKit's interface on the dead target) and the translator starts over on the new
  target. A stall with no crash reconnects at once.

Manual check in Mn (Debug, 2026-11-19): attached on example.com; cross-site navigation to en.wikipedia.org (new
process, new target) kept working; killed the page's process twice in a row, the window reconnected each time and
evaluation worked afterwards.

## 2. Runtime + Console

Flags: `runtime`, `console`. Status: done, waiting for review.

- `Runtime.enable` also enables WebKit's `Console`. Contexts: WebKit `normal` → default context, `user` (Mn's own
  worlds and extensions) → isolated contexts with their names, `internal` hidden.
- `evaluate`: `silent` → `doNotPauseOnExceptionsAndMuteConsole`, `userGesture` → `emulateUserGesture`,
  `awaitPromise` via `Runtime.awaitPromise`, `wasThrown` → `exceptionDetails`; `throwOnSideEffect` (eager evaluation
  as you type) is refused, so the frontend shows no preview rather than running code.
- `callFunctionOn` (with no `objectId`, on the context's `globalThis`), `getProperties`, `releaseObject`,
  `releaseObjectGroup`, `compileScript` → `Runtime.parse`, `discardConsoleEntries`.
- Remote objects: WebKit's `Array` with a size becomes `Array(n)`; previews take the value from `valuePreview`.
- `Console.messageAdded` → `Runtime.consoleAPICalled` (log, info, warn, error, debug, table, trace, dir, group,
  assert, count, time…), uncaught errors → `Runtime.exceptionThrown`, everything else (network, security, content
  blocker) → `Log.entryAdded`. Line and column go from 1-based to 0-based. Repeat counts are sent again as messages.

Tests: 22 unit tests (`test/runtime.test.mjs`), 17 for targets (`test/target.test.mjs`), and a replay of the session
recorded in Mn (`test/replay.test.mjs`, `fixtures/sessions/mvp-target-runtime-console.jsonl`): every message the
translator sent each way matches the recording. 40 pass.

Manual check in Mn (Debug, 2026-11-19): Console panel on example.com shows the evaluation result, `console.log` with
an object (expandable, `a=1`, `nested=Object`), `console.warn` and an uncaught `TypeError` with the right levels; the
context picker lists `top` and Mn's worlds; after a process swap and after a crash, evaluation and `console.log` work.

### Known gaps

- `getProperties` with `ownProperties: false` returns WebKit's flattened list (own and prototype properties together),
  not Chrome's per-prototype layout.
- An evaluation sent in the moment a cross-site navigation commits can fail with WebKit's "Missing target for given
  targetId" instead of Chrome's "context destroyed"; evaluating again works.
- Breakpoints and stepping: Debugger is answered locally (`enable`, blackboxing) and nothing more, so `debugger;`
  doesn't pause. Sources is the next stage after the MVP.
- Network, DOM and CSS commands are answered `-32601` (flags off): the Elements and Network panels stay empty.

## Next

3 DOM, 4 Network, 5 CSS, after review.
