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
- Process swaps: new targets start paused (`Target.setPauseOnStart(true)`, as WebKit's own interface does); a
  provisional page target gets the enabled domains, then `Target.resume`, so the navigation's document request is
  already seen by Network there. Workers are resumed at once. `didCommitProvisionalTarget` moves everything to the new
  target and clears execution contexts. Navigation doesn't wait on the DevTools window: checked with it minimized,
  covered by the browser window, and closed just as a cross-site navigation started.
- Fail-safe in Swift (`PausedTargets`, 6 Swift tests): a target the translator leaves paused for 1.5 s is resumed by
  Mn; the window closing, the frontend's process ending, the frontend loading again or the translator throwing resume
  every paused target and turn pausing off. The translator also resumes a new target when setting it up throws (a
  test). Checked in Mn: the frontend's process killed three times just as a cross-site navigation started (Wikipedia,
  example.org, iana.org): each page loaded, the frontend came back and evaluated; the frontend frozen for 6 s as a
  navigation started: Mn resumed the target after 1.5 s and the page loaded; the window closed, then a cross-site
  navigation: loaded; a second tab without DevTools: never paused.
- Page: `enable`, `getResourceTree`, `getFrameTree`, `getResourceContent`, `reload`, `navigate`,
  `getNavigationHistory`, `frameNavigated`, `frameDetached`, `domContentEventFired`, `loadEventFired`;
  `Emulation.setEmulatedMedia` → `Page.setEmulatedMedia`; `Storage.getStorageKey` from the frame's origin.
- Crash: `webViewWebContentProcessDidTerminate` shows "Page crashed — reconnecting…". Mn reloads the page in a new
  process; when that load ends, the WebKit connection is closed and opened again (reusing the old one leaves WebKit's
  interface on the dead target) and the translator starts over on the new target. Commands left waiting on the old
  connection are answered with an error.
- Heartbeat (replaced "any command unanswered for 8 s"): every 2 s the translator sends the page
  `Console.getLoggingChannels`, which runs no page script. Unanswered for 5 s, it reports a stall, unless an evaluation
  for the frontend is running (`Runtime.evaluate`, `callFunctionOn`, `awaitPromise`) or the page is paused in its
  debugger (`Debugger.paused`/`resumed`; no probes at all while paused). On a stall Mn asks the page's own scripts
  (`callAsyncJavaScript` in Mn's world): if they answer, the inspector connection broke and is opened again
  ("Reconnecting…"); if not, the page is busy or hung, and the window says "Page isn’t responding" until the heartbeat
  is answered again. No reconnect for a busy page.
- A command that meets "Missing target for given targetId" (sent as a process swap commits) is sent once more when the
  next target is attached; an evaluation goes to the new page's main world, since context ids don't carry over. Only
  commands that name nothing of the old target's: one with a node, object, search, request, style sheet or listener
  id fails as before, since the same number can mean something else on the new target.

Manual check in Mn (Debug, 2026-11-19): attached on example.com; cross-site navigation to en.wikipedia.org (new
process, new target) kept working; killed the page's process twice in a row, the window reconnected each time and
evaluation worked afterwards. A 15 s evaluation in the console: no status, no reconnect. A page that blocks its own
main thread for 14 s: "Page isn’t responding" after about 9 s, gone when it answered again, no reconnect.

Hidden panels: Lighthouse's registration (`panels/lighthouse/lighthouse-meta.js`) isn't imported by
`devtools_app.ts` in the build (scripts/build-devtools-frontend.sh), so its tab and commands never exist; its panel
code stays in the archive for AI assistance's static imports. AI assistance, console insights, the AI settings tab and
the global AI button are hidden by the host config Mn's `InspectorFrontendHost.getHostConfig` returns: AIDA not
available and blocked by policy, every AI feature off. Their registrations' conditions are false, so they never appear.
Checked in Mn: the main tabs are Elements, Console, Sources, Network, Performance, Memory, Application, Security,
Recorder, and no AI or Lighthouse view is registered.

## 2. Runtime + Console

Flags: `runtime`, `console`. Status: done, waiting for review.

- `Runtime.enable` also enables WebKit's `Console`. Contexts: WebKit `normal` → default context, `user` (Mn's own
  worlds and extensions) → isolated contexts with their names, `internal` hidden.
- `evaluate`: `silent` → `doNotPauseOnExceptionsAndMuteConsole`, `userGesture` → `emulateUserGesture`,
  `awaitPromise` via `Runtime.awaitPromise` (with `returnByValue`, the promise comes back as an object first, then its
  value; fixed during the Network stage, where awaited fetches came back as `{}`), `wasThrown` → `exceptionDetails`; `throwOnSideEffect` (eager evaluation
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
- Breakpoints and stepping: Debugger is answered locally (`enable`, blackboxing) and nothing more, so `debugger;`
  doesn't pause. Sources is the next stage after the MVP.
- CSS commands are answered `-32601` (flag off): the Styles and Computed panes stay empty.

## 3. DOM (Elements tree)

Flag: `dom` (now on by default). Status: done.

- `DOM.getDocument`, `requestChildNodes` and WebKit's `setChildNodes`, `childNodeInserted`/`Removed`/`CountUpdated`,
  `attributeModified`/`Removed`, `characterDataModified`, `inlineStyleInvalidated`, shadow roots and pseudo-elements.
  WebKit has no backend node ids; its node ids last as long as the document, so they serve as both. WebKit leaves text
  and comment node names empty (filled in as `#text`, `#comment`) and puts `frameId` on every node (CDP's means the frame
  a frame owner holds, so only that is kept).
- DOM events reach the frontend only after it asked for the document: WebKit's own (silenced) interface may have asked
  for one earlier. A process swap or a new connection sends `DOM.documentUpdated`, and the frontend asks again.
- Editing: `setAttributeValue`, `setAttributesAsText`, `removeAttribute`, `setNodeValue`, `setNodeName`, `setOuterHTML`,
  `removeNode`, `moveTo`, `undo`/`redo`/`markUndoableState`; `getOuterHTML`, `querySelector(All)`, search
  (`performSearch`/`getSearchResults`/`discardSearchResults`), `resolveNode`, `requestNode`, `setInspectedNode` ($0),
  `focus`. Commands naming a node by `objectId` or `backendNodeId` are resolved first.
- `describeNode` and `pushNodesByBackendIdsToFrontend` answer from the nodes the frontend has been told about.
- WebKit has no box model command: `getBoxModel`, `getContentQuads`, `scrollIntoViewIfNeeded` and `getNodeForLocation`
  run a small function on the node in the page.
- Overlay: `highlightNode`, `hideHighlight`, `highlightRect`, `highlightFrame` go to WebKit's DOM highlighting with the
  colors it knows (content, padding, border, margin, info). Element picker: `Overlay.setInspectMode` →
  `DOM.setInspectModeEnabled`; WebKit reports the pick as `Inspector.inspect` (a node object), which becomes
  `Overlay.inspectNodeRequested`. With no picker on, `Inspector.inspect` is the console's `inspect()` and becomes
  `Runtime.inspectRequested`.

Tests: 11 unit tests (`test/dom.test.mjs`) and a replay of `fixtures/sessions/mvp-dom.jsonl` (example.com: Elements
opened, a node expanded, an attribute set, a node appended by the page, `setOuterHTML`, search, box model and
highlight, the picker, `$0`, then a cross-site navigation to en.wikipedia.org and the document again). Recordings now
start with the domain flags they were made with, and the replay sends heartbeat probes where the recording has them.
61 tests pass.

Manual check in Mn (Debug, 2026-11-19): the Elements tree on example.com matches the page (doctype, `<html lang="en">`,
head, body with its paragraphs, link and script); expanding, editing an attribute and `setOuterHTML` change the page;
nodes the page adds and removes show and go; search finds the text; hover highlights in the page; the picker selects
the clicked node and `$0` follows; after the swap to Wikipedia the tree is the new page's.

Known gaps: Event Listeners (`DOMDebugger.getEventListeners`), DOM breakpoints, grid/flex overlays, "Capture node
screenshot" and `copyTo` aren't there; the box model is computed in the page and doesn't account for transforms or
nested frames.

## 4. Network

Flag: `network` (now on by default). Status: done, waiting for review.

- Requests: `requestWillBeSent` (type `StyleSheet` → `Stylesheet`, `Beacon` → `Ping`; initiator and its stack 0-based;
  post data kept for `getRequestPostData`; redirects carry the previous response), `responseReceived`, `dataReceived`,
  `loadingFinished` (size on the wire from WebKit's metrics, else the encoded bytes received), `loadingFailed` (with the
  type CDP wants). `requestServedFromMemoryCache` becomes a whole request served from cache (`requestWillBeSent`,
  `requestServedFromCache`, `responseReceived`, `loadingFinished`).
- Timing: WebKit gives fetch start in seconds and the rest in milliseconds after it (0 or less for "didn't happen");
  CDP's `ResourceTiming` takes `requestTime` and milliseconds after it, -1 for "didn't happen". TLS ends with the
  connection. Response source → `fromDiskCache` (disk or memory cache) / `fromServiceWorker`.
- A navigation to another process: network events from the provisional target pass (only those), so the document
  request shows.
- WebSockets: created, handshake request and response, frames sent and received, errors, closed.
- Commands: `getResponseBody`, `getRequestPostData`, `setCacheDisabled` → `Network.setResourceCachingDisabled`,
  `setExtraHTTPHeaders`, `setUserAgentOverride` (Network and Emulation) → `Page.overrideUserAgent`, `getCookies` and
  `getAllCookies` → `Page.getCookies`, `deleteCookies` → `Page.deleteCookie`.
- Request blocking, throttling and bypassing service workers aren't there: refused with a message when turned on,
  answered when off (the frontend sends them off at startup).

Tests: 12 unit tests (`test/network.test.mjs`) and a replay of `fixtures/sessions/mvp-network.jsonl` (example.com:
Network opened, a reload, a fetch, a cross-origin POST with a JSON body, a request to a host that doesn't exist, a
WebSocket echo, cookies, then a cross-site navigation to en.wikipedia.org). The three MVP recordings were made again
with this build. The replay now pairs recorded and replayed commands by what they say, so a frontend command sent from
inside an event the translator is still emitting can't send WebKit's answers to the wrong command. 78 tests pass.

Manual check in Mn (Debug, 2026-11-19): the Network panel on en.wikipedia.org lists the document (200, 164 kB, with
its body in Response and its timing) and the page's 40 subresources with status, type, initiator (`Manganese:2348`),
size or "(disk cache)", time, and the DOMContentLoaded and Load lines; on example.com the fetch (200), the POST (200,
its payload shown), the failed request ("A server with the specified hostname could not be found."), and the WebSocket
with its frames.

Known gaps: no protocol or remote address column (WebKit gives them only when loading finishes, after CDP's response
is out), no security details beyond protocol and cipher, no request blocking or throttling, no "Clear browser cache"
or "Clear browser cookies", no HAR import of WebKit's own format, `Initiator` chains for scripts depend on WebKit's
stack, and response bodies come only for resources WebKit kept.

## Testing tools

`mnctl mouse moved x y` (Debug) posts a real mouse-moved event, which web content sees; the element picker needs one
before the click, since WebKit picks the node the mouse last moved over.

## Next

5 CSS, after review of DOM and Network.
