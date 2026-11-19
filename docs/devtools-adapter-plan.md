# Chrome DevTools for Mn: a CDP ⇄ WebKit Inspector adapter

**Status: plan, phase 1 (research). Nothing here is implemented.** It needs approval before any code is written.

Goal: inspect the pages in Mn's own `WKWebView`s with the Chrome DevTools frontend
([ChromeDevTools/devtools-frontend](https://github.com/ChromeDevTools/devtools-frontend)), by translating the Chrome
DevTools Protocol (CDP) it speaks into the WebKit Inspector Protocol that WebKit's backend speaks, and back.

Sources marked **(local)** were read on this Mac (macOS 27.0.1, build 26A434) from the system's own WebKit. The others
are linked.

---

## 1. How Mn can reach the WebKit inspector backend of its own web views

What exists on this system **(local)**, found by listing the Objective-C runtime of WebKit.framework:

| Interface | What it is | Use for the adapter |
|---|---|---|
| `-[WKWebView _inspector]` → `_WKInspector` | The page's own inspector: `connect`, `show`, `hide`, `close`, `isConnected`, `inspectorWebView`, `setDelegate:` | Opens the one local connection to the page's backend. Mn already uses it (`Mn/Developer/InspectorTheming.swift`). |
| `-[_WKInspector inspectorWebView]` | The `WKWebView` the WebKit frontend (WebInspectorUI) runs in | Where the raw protocol messages pass through, in JavaScript. |
| `InspectorFrontendHost.sendMessageToBackend(message)` / `InspectorFrontendAPI.dispatchMessageAsync(message)` and `dispatchMessage(message)` | The frontend's two ends of the channel, inside that web view (`Main.js` of WebInspectorUI.framework) | Wrapping these two gives the raw backend channel: every message out, every message in. |
| `_WKRemoteWebInspectorViewController` (`loadForDebuggable:backendCommandsURL:`, `sendMessageToFrontend:`, `sendMessageToBackend:`) | Hosts a WebKit frontend for a *remote* target, with the embedder as transport | Frontend side only. Not a way to the backend of a local page. |
| `-[WKWebView _setAllowsRemoteInspection:]`, `isInspectable` | Lets `webinspectord` list the page for remote debuggers (Safari's Develop menu) | See option B below. |
| `webinspectord` (`/System/Cryptexes/App/usr/libexec/webinspectord`), Mach services `com.apple.webinspector` and `com.apple.webinspector.debugger` | The relay Safari's Develop menu talks to | See option B below. The daemon itself carries `com.apple.private.webinspector.webinspectord`. |
| `_WKAutomationSession` | WebDriver's automation protocol (`_dispatchMessageFromRemoteForTesting:`) | Not the inspector protocol. |
| `_WKInspectorExtension` | Web Inspector extensions: evaluate script in the inspected page or in an extension tab | Too narrow: no protocol access. |

The protocol this WebKit speaks is on disk **(local)**:
`/System/Library/PrivateFrameworks/WebInspectorUI.framework/Resources/Protocol/InspectorBackendCommands.js`, 25 domains.
`Protocol/Legacy/macOS/{13.0 … 26.0}` and `Legacy/iOS/{13.0 … 27.0}` keep each older OS's version, which shows the
protocol changes with every Safari release.

### Options

**A. Tap the page's own inspector connection, in-process (recommended).**
Mn connects the page's `_WKInspector` (`connect`, kept hidden), and puts a small script into its `inspectorWebView` that
wraps `InspectorFrontendHost.sendMessageToBackend` and `InspectorFrontendAPI.dispatchMessage[Async]`. The script
relays every message to Swift (`WKScriptMessageHandler`), sends the adapter's own commands down the same channel, and
keeps the WebKit UI itself from sending or receiving anything, so it doesn't touch node IDs or burn CPU.

- Pros: no entitlement, no daemon, no network socket. It is the same connection Safari-style local inspection uses,
  so every domain WebKit has is there, per tab, for the WebKit version the user is running.
- Cons: private API (`_inspector`, `connect`, `inspectorWebView`) and the frontend's JavaScript names
  (`InspectorFrontendHost`, `InspectorFrontendAPI`), which are internal and can change in any macOS update. One
  connection per page: while Chrome DevTools has it, WebKit's own Web Inspector can't be open on that tab.
- Unverified, to check first (spike 0):
  - that `connect` without `show` loads the frontend page;
  - that a script added to `inspectorWebView` before a reload survives and runs before `Main.js`;
  - that silencing the WebKit UI doesn't stall the backend;
  - what happens on process swap (provisional targets, `Target.didCommitProvisionalTarget`);
  - why the first inspector toggle after launch sometimes reported `visible=false` in Mn's own debug runs. It
    happened twice; the second toggle worked. Option A drives the same object from code and can't afford that.

**B. Act as a remote debugger through `webinspectord`.**
Mn connects to `com.apple.webinspector.debugger` the way Safari does, finds its own pages (made inspectable with
`isInspectable`), and speaks the Remote Web Inspector `_rpc_*` messages.

- Pros: public-facing switch (`isInspectable`); the same path Safari uses; works across processes.
- Cons: closed and private on the debugger side. What's known:
  - The Mach service `com.apple.webinspector.debugger` exists **(local**, `/System/Library/LaunchAgents/com.apple.webinspectord.plist`**)**.
  - On the page side, WebKit accepts only a peer carrying `com.apple.private.webinspector.webinspectord`, so nothing
    can stand in for the daemon
    ([RemoteInspectorXPCConnection.mm](https://raw.githubusercontent.com/WebKit/WebKit/main/Source/JavaScriptCore/inspector/remote/cocoa/RemoteInspectorXPCConnection.mm)).
  - Whether the daemon accepts a third-party *debugger* is undocumented, and no project was found that does it on
    macOS; the known tools (ios_webkit_debug_proxy, Appium) reach only iOS devices and the Simulator.
  - Apple-private `com.apple.private.*` entitlements can't be given to a Developer ID app.

  Treated as unavailable unless a short spike proves otherwise: open the Mach service from an unentitled build and see
  whether the daemon answers.

**C. Replace the WebKit frontend page with Chrome's.**
Navigate `inspectorWebView` to the Chrome DevTools frontend and run the adapter in that page, talking to the backend
through the `InspectorFrontendHost` WebKit installs there.

- Pros: one web view, no relay through Swift.
- Cons: the most fragile. WebKit decides what the inspector web view may load (`WKInspectorViewController` handles its
  navigation and its own URL scheme), and the native `InspectorFrontendHost` may only be set up for WebKit's own page.
  It also mixes Chrome's code into a web view WebKit treats as its own. It's kept only as a fallback idea.

**Risks common to all:**
- **Private API.** Mn ships with Developer ID, outside the App Store, so there's no App Store review to fail; App Store
  distribution would rule it out. Notarization doesn't look at private API.
- **macOS updates.** Each Safari/macOS release can rename or reshape protocol messages (the `Legacy` folder is the
  record). The adapter must read which commands the running WebKit registers (the tapped page has
  `InspectorBackend`'s registry), check before it calls, and fail one feature rather than the whole panel.
- **Security.** Whatever drives the channel can read and change any page in the tab, so nothing but Mn's own code may
  reach it: no listening socket, and a frontend loaded only from files whose hash Mn pinned (section 3).

---

## 2. CDP → WebKit protocol map for the MVP

Sources:
- **WebKit column:** this Mac's `InspectorBackendCommands.js` **(local)**.
- **CDP column:** the official protocol definition, `devtools-protocol` 0.0.1747637 (`json/browser_protocol.json`,
  `json/js_protocol.json`). Every CDP method and event named in this section was checked against it, 121 of them.
- **"The frontend calls it":** found in the sources of `chrome-devtools-frontend` 1.0.1745488 (`front_end/core/sdk/*.ts`,
  312 distinct `invoke_*` calls). Among them are `DOM.getBoxModel`, `DOM.pushNodesByBackendIdsToFrontend`,
  `CSS.setStyleTexts`, `CSS.getBackgroundColors`, `CSS.getPlatformFontsForNode`, `Overlay.setInspectMode`,
  `Target.setAutoAttach`, `Page.navigate`, `Page.startScreencast`, `Emulation.setDeviceMetricsOverride`,
  `Runtime.runIfWaitingForDebugger` and `DOMDebugger.getEventListeners`. `DOM.describeNode` is not called there.
- Which calls happen *at startup*, in what order, and how a refusal is handled, is not read from a source yet:
  spike 1 records it.

Legend:

- **1:1**: same method and nearly the same shape;
- **T**: translation, meaning other names, shapes or several calls;
- **S**: synthesized by the adapter from other data;
- **✗**: impossible, either no backend support or not worth faking.

### Target (needed by everything)

| CDP | WebKit | |
|---|---|---|
| `Target.setAutoAttach`, `attachToTarget`, sessions (`sessionId`) | `Target.targetCreated` / `targetDestroyed`, `Target.sendMessageToTarget(targetId, message)`, `Target.dispatchMessageFromTarget` | **T**: CDP session ⇄ WebKit target ID. WebKit's page target changes on process swap (`didCommitProvisionalTarget`); the adapter keeps one stable CDP session over it. |
| `Target.getTargets`, `Target.setDiscoverTargets` | from the targets seen | **S** |

### DOM

| CDP | WebKit | |
|---|---|---|
| `DOM.enable` / `disable` | (none; DOM is on once the document is asked for) | **S** (no-op) |
| `DOM.getDocument(depth, pierce)` | `DOM.getDocument` + `DOM.requestChildNodes` | **T**: WebKit returns the root and asks for children separately; depth is emulated. |
| `DOM.requestChildNodes`, `setChildNodes`, `childNodeInserted/Removed`, `childNodeCountUpdated`, `attributeModified/Removed`, `characterDataModified`, `documentUpdated`, `shadowRootPushed/Popped`, `pseudoElementAdded/Removed` | same names | **1:1** (node payloads need `backendNodeId` added: **S**) |
| `DOM.querySelector[All]`, `getOuterHTML`, `setOuterHTML`, `setAttributeValue`, `setAttributesAsText`, `removeAttribute`, `removeNode`, `setNodeName`, `setNodeValue`, `moveTo`, `undo`, `redo`, `markUndoableState`, `focus`, `resolveNode`, `getAttributes`, `performSearch`, `getSearchResults`, `discardSearchResults`, `pushNodeByPathToFrontend`, `requestNode`, `setInspectedNode` | same names | **1:1** (minor parameter names) |
| `DOM.getBoxModel`, `getContentQuads`, `getNodeForLocation` | none | **S** via `Runtime.callFunctionOn` (`getBoundingClientRect`, `elementFromPoint`); padding and margin boxes from computed style. |
| `DOM.describeNode`, `pushNodesByBackendIdsToFrontend`, `getFrameOwner` | none | **S** from the adapter's node table. |
| `DOMDebugger.getEventListeners` | `DOM.getEventListenersForNode` | **T** |
| `Accessibility.getPartialAXTree` | `DOM.getAccessibilityPropertiesForNode` | **T**, partial |

### Overlay (highlight and inspect mode)

| CDP | WebKit | |
|---|---|---|
| `Overlay.highlightNode`, `hideHighlight`, `highlightRect`, `highlightQuad` | `DOM.highlightNode`, `hideHighlight`, `highlightRect`, `highlightQuad` | **T** (domain move, config shape) |
| `Overlay.setInspectMode` → event `inspectNodeRequested(backendNodeId)` | `DOM.setInspectModeEnabled` → event `DOM.inspect(nodeId)` / `Inspector.inspect` | **T** |
| `Overlay.setShowGridOverlays`, `setShowFlexOverlays` | `DOM.showGridOverlay` / `showFlexOverlay` (per node) | **T** |
| `Overlay.setShowPaintRects`, rulers | `Page.setShowPaintRects`, `Page.setShowRulers` | **T** |
| `Overlay.setShowFPSCounter`, `setShowLayoutShiftRegions`, viewport-size overlay | none | **✗** |

### CSS

| CDP | WebKit | |
|---|---|---|
| `CSS.enable` / `disable`, `styleSheetAdded/Removed/Changed`, `mediaQueryResultChanged` | same | **T** (header fields differ) |
| `CSS.getMatchedStylesForNode` (returns inline, attributes, matched, pseudo, inherited, keyframes, layers…) | `CSS.getMatchedStylesForNode` + `CSS.getInlineStylesForNode` | **T**, the biggest piece: rule and style IDs (`{styleSheetId, ordinal}` ⇄ `styleSheetId` + ranges), selector lists, origins, property ranges and text. |
| `CSS.getComputedStyleForNode` | same | **1:1** |
| `CSS.setStyleTexts` (range edits) | `CSS.setStyleText(styleId, text)` | **T**: ranges ⇄ style IDs, one call per edit, with results mapped back. |
| `CSS.setRuleSelector`, `addRule`, `createStyleSheet`, `getStyleSheetText`, `setStyleSheetText`, `forcePseudoState` | same names | **T** (ID shapes) |
| `CSS.getPlatformFontsForNode` | `CSS.getFontDataForNode` | **T**, partial |
| `CSS.getBackgroundColors`, container queries, `@layer`/`@scope` detail, `trackComputedStyleUpdates`, `takeCoverageDelta` | none | **✗** (the panel works without them, minus those features) |

### Runtime and Console

| CDP | WebKit | |
|---|---|---|
| `Runtime.enable` / `disable`, `executionContextCreated` | `Runtime.enable`, `executionContextCreated` | **T**: context shape (`auxData.frameId`, `isDefault`, `uniqueId`). |
| `Runtime.evaluate`, `callFunctionOn`, `getProperties`, `releaseObject`, `releaseObjectGroup`, `awaitPromise` | same names | **T**: parameter names, and `exceptionDetails` ⇄ `wasThrown`. `RemoteObject` and preview shapes are close. |
| `Runtime.consoleAPICalled`, `Runtime.exceptionThrown` | `Console.messageAdded` (source `console-api` / `javascript`) | **T** |
| `Log.enable`, `Log.entryAdded` | `Console.messageAdded` (network, security, other sources) | **T** |
| `Runtime.runIfWaitingForDebugger`, `Runtime.addBinding`, `getHeapUsage`, `getIsolateId` | none | **S** (no-op or error) |
| `Console.clearMessages` / `Runtime.discardConsoleEntries` | `Console.clearMessages` | **1:1** |

### Network

| CDP | WebKit | |
|---|---|---|
| `Network.enable` / `disable` | same | **1:1** |
| `requestWillBeSent`, `responseReceived`, `dataReceived`, `loadingFinished`, `loadingFailed`, `requestServedFromMemoryCache` | same names | **T**: timestamps (CDP has monotonic `timestamp` plus `wallTime`), timing object, `type` names, initiator, `encodedDataLength`, security details. |
| `webSocketCreated`, `webSocketWillSendHandshakeRequest`, `…HandshakeResponseReceived`, `webSocketFrameSent/Received/Error`, `webSocketClosed` | same names | **1:1** / **T** (small) |
| `Network.getResponseBody` | same | **1:1** |
| `Network.setCacheDisabled` | `Network.setResourceCachingDisabled` | **T** |
| `Network.setExtraHTTPHeaders` | same | **1:1** |
| `Network.setUserAgentOverride` | `Page.overrideUserAgent` | **T** |
| `Network.getCookies`, `setCookie`, `deleteCookies` | `Page.getCookies`, `setCookie`, `deleteCookie` | **T** |
| `Fetch.*` (interception) | `Network.setInterceptionEnabled`, `addInterception`, `intercept*` | **T**, after the MVP |
| `Network.emulateNetworkConditions` (throttling), `requestWillBeSentExtraInfo` / `responseReceivedExtraInfo`, `Network.getCertificate` | none (certificate: `Network.getSerializedCertificate`, other format) | **✗** (extra-info events) / **T** (certificate, later) |

### Page

| CDP | WebKit | |
|---|---|---|
| `Page.enable`, `domContentEventFired`, `loadEventFired`, `frameNavigated`, `frameDetached` | same | **1:1** / **T** (frame fields) |
| `Page.getResourceTree`, `getResourceContent`, `searchInResource` | same | **T** (resource type names, frame fields) |
| `Page.reload` | same | **1:1** |
| `Page.navigate` | none | **S** through Mn itself (the tab's own `load`), or `Runtime.evaluate("location.href=…")` |
| `Page.frameStartedLoading`, `frameStoppedLoading`, `lifecycleEvent` | none | **S** from `frameNavigated`, `domContentEventFired`, `loadEventFired` |
| `Page.captureScreenshot` | `Page.snapshotRect` / `snapshotNode` (returns a data URL) | **T** |
| `Page.startScreencast` (device toolbar) | none | **✗** (or a slow emulation by polling snapshots) |
| `Emulation.setEmulatedMedia` | `Page.setEmulatedMedia` | **T** |
| `Emulation.setDeviceMetricsOverride`, `setTouchEmulationEnabled` | none in the backend | **S** through Mn's own page-size tools (`Mn/Developer/PageSizes.swift`): Mn resizes the web view. Touch: **✗** |

### Outside the MVP (startup behaviour assumed until spike 1)

Debugger, Profiler, HeapProfiler, Performance, Memory, Storage, ServiceWorker, Audits and the rest get stubs, either an
empty success or a `-32601` "method not found". The frontend calls some of them on startup and must keep going.
`Debugger.enable` and `Debugger.scriptParsed` are passed through with a minimal translation, because Console's links
to sources need script IDs.

---

## 3. Architecture

```
 ┌───────────────────────── Mn (one process) ─────────────────────────┐
 │                                                                     │
 │  Chrome DevTools window (WKWebView, mn-devtools:// scheme)          │
 │   devtools-frontend (pinned)                                        │
 │   + embedder shim: InspectorFrontendHost → postMessage to Swift     │
 │   + adapter (TypeScript → one JS file, own WKContentWorld)          │
 │        CDP ⇄ WebKit protocol, node/style/session tables             │
 │                 ▲ raw WebKit protocol (JSON strings)                 │
 │                 │                                                   │
 │  DevToolsBridge.swift: relays strings, one bridge per tab,          │
 │   owns the hidden _WKInspector connection, feature detection        │
 │                 │                                                   │
 │  Hidden WebKit inspector web view (inspectorWebView)                │
 │   tap script: wraps sendMessageToBackend / dispatchMessage[Async],  │
 │   silences WebKit's own UI                                          │
 │                 │ WebKit's own channel                              │
 │  Page WKWebView (the tab) ── WebKit inspector backend               │
 └─────────────────────────────────────────────────────────────────────┘
```

### Where the adapter runs

| Option | For | Against |
|---|---|---|
| **In-process, translator in JavaScript inside the DevTools window, Swift relays strings (recommended)** | No socket to protect; JSON stays JSON; the translator can be unit-tested in Node against recorded WebKit/CDP sessions. | A second language to maintain; translator bugs are in JS. |
| In-process, translator in Swift | One language; typed. | A lot of hand-written JSON reshaping in Swift; harder to test against recorded traffic; every change needs a rebuild. |
| Local WebSocket server (`NWListener` on 127.0.0.1) plus `?ws=` hosted mode | Uses the frontend's standard hosted mode; could serve other CDP clients (Puppeteer, VS Code) later. | A listening port that can drive every tab. It needs a random path token and origin checks, and it's still exposed to every local process. For the MVP, not worth the risk. |
| Separate helper (XPC service, like `MnPDFRenderer`) | Crash isolation for the translator. | The backend channel lives in Mn anyway (the inspector web view), so the helper only adds IPC hops. |

The frontend gets an embedder-provided `InspectorFrontendHost`, as Chrome's own embedding does, with no WebSocket.
`createMainTransport` uses a WebSocket only with a `ws`/`wss` query parameter; it uses a stub that fails every command
when `isHostedMode()` is true; and otherwise it uses `MainConnection`, which talks through `InspectorFrontendHost`
([Connections.ts](https://raw.githubusercontent.com/ChromeDevTools/devtools-frontend/main/front_end/core/sdk/Connections.ts)). So the shim, injected at
document start, provides:

- `sendMessageToBackend(message)`, which goes to the adapter;
- `connectionReady()`;
- `isHostedMode()` returning `false`
  ([InspectorFrontendHostAPI.ts](https://raw.githubusercontent.com/ChromeDevTools/devtools-frontend/main/front_end/core/host/InspectorFrontendHostAPI.ts)).

Messages back go through the `dispatchMessage` / `dispatchMessageChunk` events. Chrome delivers them via
`DevToolsAPI.dispatchMessage` from
[devtools_compatibility.js](https://raw.githubusercontent.com/ChromeDevTools/devtools-frontend/main/front_end/devtools_compatibility.js),
and Mn can do the same. The exact call is confirmed in spike 1 against the pinned version.

### How the frontend is shipped, and pinned

- **One exact version, pinned:** devtools-frontend `chromium/8154` at `3d48567555b6795967c376050698efe2bf4f0f98`
  (Chrome 159 Stable on 2026-11-18), recorded in `DevToolsAdapter/frontend-pin.json`. Updating it is a deliberate change
  made together with the adapter's tests: never automatic, never "latest". Each new frontend expects protocol methods
  the adapter may not know. (The `chrome-devtools-frontend` npm package is no shortcut: it holds the sources, not a
  build.)
- **Built by `scripts/build-devtools-frontend.sh`:**
  1. checks out the pinned commit with depot_tools, in a directory outside the repository;
  2. builds it in release mode (`is_official_build=true`);
  3. takes exactly the files Chrome packs into itself (`devtools_resources.grd`);
  4. leaves Lighthouse out;
  5. writes a reproducible `tar.xz`: sorted names, mtime 0, owner and group 0, fixed modes, single-threaded xz;
  6. prints its SHA-256, which goes into `frontend-pin.json`.
- **Bundled inside Mn.app** as `Mn/Resources/DevTools/devtools-frontend.tar.xz` (about 2.8 MB). No download and no
  hosting. The first time DevTools opens, Mn checks the archive's SHA-256 against the pin, unpacks it into
  `Application Support/Mn/DevTools/<commit>/`, and serves it from there through `mn-devtools://`. That web view has no
  network access.
  - If the hash doesn't match, or unpacking fails, Mn falls back to WebKit's Web Inspector and says why, in one clear
    message.
  - The unpacked copy is reused until the pin changes.
- **No Lighthouse:** the build script drops the one import that registers its panel (the only change to Chrome's code)
  and its files. It bundles axe-core (MPL-2.0) and needs protocol domains WebKit doesn't have.
- **Before the first release:** audit the license of every nested npm dependency inside each shipped bundle, and put
  all license texts into THIRD_PARTY_NOTICES.md and the archive. Spike 1 checked only each `third_party` package's
  declared license and scanned for license markers.

### How it opens

- **v1, its own window:** View › Developer › Chrome DevTools (⌥⇧⌘I), one window per tab, titled with the page. This is
  the least layout work. WebKit's Web Inspector stays the default for ⌥⌘I. Only one of the two can be connected to a
  tab at a time; opening one closes the other, with a note.
- **v2, docked:** beside or under the page in the tab's `PageHolder`, the way WebKit docks its own inspector today.
- **Not in the sidebar:** Mn's sidebar is too narrow for Elements + Styles.
- **Setting:** Settings › Developer › "Use Chrome DevTools for ⌥⌘I", off by default until the adapter is solid.

---

## 4. Effort (one developer who knows the codebase; rough, before the spikes)

| Piece | Estimate | Notes |
|---|---|---|
| Spike 0: tap the local connection (option A), and check option B | 2–3 days | Go/no-go for the whole plan. |
| Spike 1: build the pinned frontend, measure it, run it against a logging stub to record its startup calls and its handling of refusals | 2 days | Settles the embedder calls, the size and the stub list. |
| Bridge: hidden connection, tap script, Swift relay, lifecycle (tab close, process swap, crash) | 4–6 days | |
| Building the pinned frontend (depot_tools, GN), publishing the archive, trimming to the MVP panels | 2–3 days | Again for each deliberate version bump. |
| Embedder shim, `mn-devtools://` loading, pinned download + hash check + unpack | 3–4 days | |
| Target and sessions | 2–3 days | |
| DOM (+ `getBoxModel` and friends) | 4–5 days | |
| Overlay | 1–2 days | |
| CSS | 6–8 days | Matched styles and editing with ranges are the hard part. |
| Runtime, Console, Log | 3–5 days | |
| Network | 3–4 days | |
| Page and Emulation (via Mn's page sizes) | 2–3 days | |
| Startup stubs, feature detection against the running WebKit | 2 days | |
| Test harness: recorded sessions, Node tests for the translator, one end-to-end test in Mn | 4–5 days | |
| Window, menu, setting, polish | 2–3 days | |
| **Total MVP** | **≈ 42–58 days (8–12 weeks)** | Plus a few days per macOS release to re-check the protocol, and per frontend bump. |

---

## 5. Prior art and licenses

| Project | License | What it is | What Mn takes from it |
|---|---|---|---|
| [RemoteDebug/remotedebug-ios-webkit-adapter](https://github.com/RemoteDebug/remotedebug-ios-webkit-adapter) | The README says MIT, but **the repository has no LICENSE file**. Checked here: the GitHub API gives `license: null` and `archived: true`, and the root lists no license file. | TypeScript/Node CLI. It runs ios_webkit_debug_proxy, connects to its WebSocket per device and serves CDP on port 9000. Translation lives in `src/protocols/ios/ios.ts` as message filters (`tools::X.y`, `target::X.y`), with iOS 8/9/12 variants. Last push 2021-03-03; last release v0.4.2, 2020-03-15 (the release date comes from the research, not checked here). Read here in `ios.ts`: `DOM.getBoxModel` only calls `DOM.highlightNode` and resolves `null`, so the frontend never gets a box model. Its other translations are described from a research summary, not a full read. | **Reading only, no code copied.** Without a license file the copyright terms aren't clear. Its filter design and its list of what needed translating (CSS matched styles and `setStyleTexts`, Log ⇄ Console, `executionContextCreated`, inspect mode) inform section 2; Mn's adapter is written from the two protocol specs. |
| [google/ios-webkit-debug-proxy](https://github.com/google/ios-webkit-debug-proxy) | BSD-3-Clause ([LICENSE.md](https://raw.githubusercontent.com/google/ios-webkit-debug-proxy/master/LICENSE.md)) | Transport only: usbmuxd → `com.apple.webinspector` on iOS devices and the Simulator, `_rpc_*` plist messages ([rpc.c](https://raw.githubusercontent.com/google/ios-webkit-debug-proxy/master/src/rpc.c)), exposed as WebSockets. No macOS desktop support. | Nothing to use: Mn needs no device transport. Its README notes newer Chrome DevTools frontends don't work against WebKit directly, which is why the adapter is needed at all. |
| [ChromeDevTools/devtools-frontend](https://github.com/ChromeDevTools/devtools-frontend) | BSD-3-Clause, Copyright The Chromium Authors ([LICENSE](https://raw.githubusercontent.com/ChromeDevTools/devtools-frontend/main/LICENSE)); `front_end/third_party/` has its own licenses (CodeMirror, Lighthouse and others) | The frontend Mn would ship. | Shipped as built, unmodified apart from the embedding. All its license texts go into THIRD_PARTY_NOTICES.md and the downloaded archive. The full `third_party` list is checked when the version is pinned. |
| WebKit's own frontend (WebInspectorUI) | BSD-2-Clause (Apple, Google, others; header of `InspectorBackendCommands.js`, **local**) | The protocol definitions for the running macOS. | Read at run time from the system, never copied into Mn. |
| [microsoft/playwright](https://github.com/microsoft/playwright) (`browser_patches/`) | Not verified here | Its own patched WebKit with an extended inspector protocol (from the research; not read here). | Not usable: Mn runs the system's WebKit. |
| pymobiledevice3, inspect.dev | Not verified | Newer CDP bridges for iOS (pymobiledevice3), and a closed commercial successor to RemoteDebug (inspect.dev). | Background only. |

Open points the spikes settle:
- spike 0: the local tap (option A) and whether `webinspectord` takes a third-party debugger (option B);
- spike 1: the frontend's exact embedder calls, its built size, and which CDP calls it makes at startup for Elements,
  Console and Network, by running it against a logging stub that answers `{}`;
- whether a `-32601` reply stops a panel or is shown and skipped. This is unverified; the startup stubs assume the
  worst.

---

## 6. Decisions (2026-11-18)

1. **Way in:** the tab's own inspector connection, in-process (option A). Spike 0 confirmed it; see
   [devtools-spike0-report.md](devtools-spike0-report.md).
2. **Translator:** JavaScript, tested in Node on recorded sessions.
3. **Frontend delivery** (changed after spike 1): bundled inside Mn.app as a compressed archive and unpacked into
   Application Support on first open, after its SHA-256 is checked. No download, no hosting. If the hash doesn't match,
   Mn falls back to WebKit's Web Inspector and says why, in one clear message.
4. **Opening:** v1 is its own window on ⌥⇧⌘I; WebKit's Web Inspector stays on ⌥⌘I.
5. **Pin:** the devtools-frontend branch of the Chrome that is Stable on [chromiumdash](https://chromiumdash.appspot.com)
   on the day spike 1 starts, at a single commit.

## 7. MVP order

Each domain sits behind its own feature flag in the translator, and lands in this order:
1. Target attach;
2. Runtime + Console;
3. DOM;
4. Network;
5. CSS.

After each one: the translator's tests on recorded sessions pass, it's checked by hand in Mn, and a short note goes
into [devtools-mvp-progress.md](devtools-mvp-progress.md). Review stops after Target attach and Runtime/Console.

## 8. Design rules

- **The hidden connection exists only for the tab whose Chrome DevTools window is open.** Opening DevTools on a tab
  creates that tab's hidden connection, its WebKit frontend (inside the DevTools window, 1×1 pt, alpha 0) and the tap.
  Closing the DevTools window, closing the tab, or the tab's web view going away tears all of it down: the tap, the
  frontend and `-[_WKInspector close]`. No other tab has any of it, so tabs without DevTools cost nothing in the
  background.
- **New targets wait until they're set up.** Pause-on-start stays on, as WebKit's own UI has it (spike 0 allowed
  either turning it off or resuming each target). The translator turns the page's domains on in a new provisional
  target and then resumes it, so a cross-process navigation's document request is seen; other targets (workers) are
  resumed at once. Checked with the DevTools window minimized, covered, and closed as a navigation starts: the
  navigation never waits on it.
- **A paused target never hangs a tab** (Mn's own fail-safe, `Mn/DevTools/PausedTargets.swift`, independent of the
  translator and the frontend). Mn reads the messages each way: a target created paused that the translator hasn't
  resumed within 1.5 s is resumed by Mn. When the window closes, the frontend's process ends, the frontend loads
  again, or the translator throws, Mn resumes every paused target and turns pause-on-start off until a translator turns
  it on again. Pause-on-start belongs to the hidden connection, so tabs without Chrome DevTools are never paused.
- **One user of the connection at a time.** While Chrome DevTools holds a tab's connection, ⌥⌘I, Inspect Element and
  WebKit's context-menu inspect go to Chrome DevTools, or close it first. WebKit's UI on that connection stays
  silenced from the start and is never un-silenced.
- **The tapped frontend is never themed.** Mn's inspector CSS is only for WebKit's Web Inspector when it's shown.
- **A crashed page is noticed and reconnected.** The protocol doesn't say when the page's process dies (spike 0.5).
  Mn's `webViewWebContentProcessDidTerminate` for the tab is the crash. The window shows "Page crashed —
  reconnecting…"; once Mn has reloaded the page in its new process, it reconnects (`close`, `connect`, re-hook: tap,
  silence, embed) and the translator starts over on the new target.
- **A page that stops answering is told apart from a broken connection.** The translator's heartbeat sends a cheap
  command (`Console.getLoggingChannels`, no page script) every 2 s. Unanswered for 5 s, it's a stall, unless an
  evaluation for the frontend is running or the page is paused in its debugger (no probes while paused). On a stall Mn
  asks the page's own scripts: if they answer, the connection broke and is opened again ("Reconnecting…"); if not, the
  page is busy or hung, and the window says "Page isn’t responding" until the heartbeat is answered. A long evaluation
  never reconnects.
