# Spike 1: Chrome's DevTools frontend inside Mn

Run on 2026-11-18, macOS 27.0.1, Mn Debug build, branch `devtools-adapter`. Plan:
[devtools-adapter-plan.md](devtools-adapter-plan.md). Spike 0: [devtools-spike0-report.md](devtools-spike0-report.md).

Spike code: `Mn/Developer/DevToolsFrontendSpike.swift` (Debug only, `mnctl devtools open|record|js|close`). It holds the
`mn-devtools://` file handler, the host, and the recorder. The build lives outside the repository, in
`~/Programming/Github/Personal/mn-devtools-build` (depot_tools, the checkout, `ship/`).

## Verdict: GO for the MVP

Chrome's frontend runs in a plain `WKWebView` inside Mn:
- served from disk through `mn-devtools://`;
- talking through a host of about 100 lines of JavaScript;
- no WebSocket, no Chromium.

The download is 3.3 MB, or 2.8 MB without Lighthouse. With every protocol command refused, the interface still loads
and every panel tried renders, with no uncaught error. Together with spike 0 (the backend reachable in-process), both
ends of the adapter exist. What's left is the translation itself.

**One condition: leave Lighthouse out.** It bundles axe-core under MPL-2.0, and it needs protocol domains WebKit
doesn't have anyway.

## 1. The pin

- **Chrome Stable today:** 159.0.8154.13, macOS, from
  [chromiumdash](https://chromiumdash.appspot.com/fetch_releases?channel=Stable&platform=Mac&num=1) (2026-11-18). Its
  `hashes.devtools` is `3d48567555b6795967c376050698efe2bf4f0f98`.
- **devtools-frontend:** branch `chromium/8154`. Its head (`git ls-remote`) is the same commit,
  `3d48567555b6795967c376050698efe2bf4f0f98`, "[M159] Update translations" (2026-11-17).
- **Build:**
  1. `gclient sync -D` at that commit;
  2. `gn gen out/Release --args="is_official_build=true"` (a release build: minified and bundled);
  3. `./dt build -t Release`, which took 93.5 s.
- **Shipped files:** every `resource_path` in the build's own `devtools_resources.grd`, the list Chrome packs into
  itself (861 files).
- **Archive SHA-256:**
  - `devtools-frontend-3d485675.tar.xz`: `896146d71fdd40f1105507b10dd208e37e03ab5a025861f10d2054b2693f0855`
  - `devtools-frontend-3d485675.tar.gz`: `2555a2a91e27ca2114d4a7cc67700593d0f4098c9b4a36c1657ba5a51d4d2022`
- Recorded in `DevToolsAdapter/frontend-pin.json`.
- **The archive isn't reproducible byte for byte.** tar stores timestamps, so the hash pins this file, the one Mn
  would publish. A reproducible archive (fixed mtimes and order) is an MVP task.
- **Not done:** publishing it (GitHub Releases), because that is outward-facing and waits for your go.

## 2. Size

| | Size |
|---|---|
| The whole build output (`out/Release/gen/front_end`, with tests and Chrome's `.compressed`/`.hash` copies) | 487 MB |
| **What ships: 861 files, uncompressed** | **19.6 MB** (`du`: 21 MB) |
| ↳ `tar.xz` (what users would download) | **3.29 MB** |
| ↳ `tar.gz` | 5.31 MB |
| ↳ `zip` | 5.95 MB |
| Without Lighthouse (`third_party/lighthouse`, 2.3 MB; `panels/lighthouse`, 348 KB) | 19 MB uncompressed, **2.76 MB** `tar.xz` |

For comparison, the system's WebKit Web Inspector resources are 5.7 MB on disk.

## 3. Embedding

**How it's served.** The window is a `WKWebView` with:
- a `WKURLSchemeHandler` for `mn-devtools://`, which serves only files under the frontend's folder and refuses
  anything outside it;
- a non-persistent data store.

It opens `mn-devtools://frontend/devtools_app.html?panel=<name>`. No file was missing (no 404s).

**How the host gets in.** `window.InspectorFrontendHost` is defined at document start, before any module runs. The
frontend's own `installInspectorFrontendHost` takes it, and with `isHostedMode()` false, `createMainTransport` picks
`MainConnection`, the embedder path, rather than WebSocket or stub. Messages back go in through
`InspectorFrontendAPI.dispatchMessage(<JSON string>)`. Chrome's `devtools_compatibility.js` isn't needed.

**The host has to implement all of `InspectorFrontendHostAPI`, not only what's called.** For any method missing, the
frontend copies in the one from its own stub. Those stubs use the stub class's private fields, so they throw on
Mn's object. The first run failed exactly that way, on `recordEnumeratedHistogram`, and stalled before sending a
single command. Mn's host gives every method a safe implementation:
- preferences in `localStorage`;
- callbacks always answered;
- the soft context menu, as in hosted mode;
- `copyText` to the clipboard, `openInNewTab` to Mn;
- workspaces, surveys, AI and metrics off.

**Host methods actually called** while opening Elements, Console and Network:

| Method | Calls per open | Needs real behaviour |
|---|---|---|
| `sendMessageToBackend` | 42–46 | **Yes**: the channel to the adapter |
| `isHostedMode` | 4 | **Yes**: must return `false` |
| `connectionReady` | 1 | No (signal) |
| `platform` | 1 | Yes: `"mac"` |
| `getPreferences` | 1 | **Yes**: must call back, or startup stalls |
| `registerPreference` | 104–113 | No |
| `setPreference` | 12–15 | Yes, to keep settings |
| `getHostConfig` | 2 | **Yes**: must call back (`{}` works) |
| `getSyncInformation` | 1 | Yes: must call back |
| `requestFileSystems` | 1 | Yes: must fire `fileSystemsLoaded` |
| `zoomFactor` | 1 | Yes: `1` |
| `loadCompleted`, `readyForTest`, `setWhitelistedShortcuts`, `setOpenNewWindowForPopups`, `setAddExtensionCallback` | 1 each | No |
| `recordEnumeratedHistogram`, `recordSettingAccess`, `recordUserMetricsAction`, `recordPerformanceHistogram` | 1–119 | No (metrics) |

Not called at startup, but needed once panels are used: `copyText`, `openInNewTab`, `loadNetworkResource` (source maps,
still a 404 stub), `showContextMenuAtPoint` (soft menu), `save` / `append` / `close` (saving files), `inspectedURLChanged`
(window title), `bringToFront` / `closeWindow` / `setIsDocked` (window control).

## 4. Startup with every command refused

Each command was answered `{"error": {"code": -32601, "message": "'X' wasn't found"}}`, as Chrome words it.

**Elements: 46 commands.** In order of first use:

```
Network.enable  Network.setAttachDebugStack  Page.enable  Page.getResourceTree  Profiler.enable  Runtime.enable
Debugger.enable  Debugger.setPauseOnExceptions  Debugger.setAsyncCallStackDepth  Log.enable  Log.startViolationsReport
DOM.enable  CSS.enable  Overlay.enable  Overlay.setShowViewportSizeOnResize  Emulation.setEmulatedMedia
Emulation.setEmulatedVisionDeficiency  Accessibility.enable  Animation.enable  Autofill.enable  Autofill.setAddresses
Audits.enable  ServiceWorker.enable  Inspector.enable  Target.setAutoAttach  Target.setDiscoverTargets
Target.setRemoteLocations  Runtime.addBinding  CSS.trackComputedStyleUpdates  CSS.takeComputedStyleUpdates
DOM.getDocument  Network.setBlockedURLs  Network.emulateNetworkConditionsByRule  Network.overrideNetworkState
Runtime.getIsolateId  Debugger.setBlackboxPatterns  DOMDebugger.setBreakOnCSPViolation  Runtime.runIfWaitingForDebugger
Page.setAdBlockingEnabled  Emulation.setFocusEmulationEnabled  Overlay.setShowGridOverlays  Overlay.setShowFlexOverlays
Overlay.setShowScrollSnapOverlays  Overlay.setShowContainerQueryOverlays  Overlay.setShowIsolatedElements
Page.addScriptToEvaluateOnNewDocument
```

**Console and Network: 42 commands each,** the same list without the Elements-only `Accessibility.enable`,
`CSS.trackComputedStyleUpdates`, `CSS.takeComputedStyleUpdates` and `DOM.getDocument`.

**Results:**
- **The UI loads**, with the full tab strip, toolbars and side panes.
- **Panels:**
  - Elements renders with an empty tree, and its Styles/Computed/Layout/Event Listeners panes are there.
  - Console renders, with no execution context in the selector.
  - Network renders "Currently recording network activity".
  - None broke.
- **Errors:** none uncaught. No `error` event and no unhandled rejection in any of the three runs. Each refusal shows
  only as a logged `Request X failed` line.

**What this doesn't show:** with `Target.setAutoAttach` refused, the frontend never gets a page target. So the
commands it sends *after* attaching (for the page's own session) aren't in these recordings. The real startup is
longer, and the translator's first job is to make that attach succeed.

**First look at the 46 startup commands against WebKit** (from section 2 of the plan):
- **Map or translate (13):** `Network.enable`, `Page.enable`, `Page.getResourceTree`, `Runtime.enable`,
  `Debugger.enable`, `Debugger.setPauseOnExceptions`, `Debugger.setAsyncCallStackDepth`, `Log.enable`, `CSS.enable`,
  `Inspector.enable`, `DOM.getDocument`, `Emulation.setEmulatedMedia`, `Target.setAutoAttach`. Also
  `Animation.enable` (WebKit has an Animation domain), and probably `Debugger.setBlackboxPatterns` →
  `setShouldBlackboxURL`.
- **Answered locally:** success with no effect, or a fixed answer: the rest. These are
  - `Profiler.enable`, `Log.startViolationsReport`, `DOM.enable`, `Overlay.enable`;
  - the `Overlay.setShow*` calls;
  - `Emulation.setEmulatedVisionDeficiency`, `Accessibility.enable`, `Autofill.*`, `Audits.enable`,
    `ServiceWorker.enable`;
  - `Target.setDiscoverTargets`, `Target.setRemoteLocations`, `Runtime.addBinding`, `Runtime.getIsolateId`;
  - the `CSS.*ComputedStyleUpdates` calls;
  - `Network.setBlockedURLs`, `emulateNetworkConditionsByRule`, `overrideNetworkState`, `setAttachDebugStack`;
  - `DOMDebugger.setBreakOnCSPViolation`, `Runtime.runIfWaitingForDebugger`, `Page.setAdBlockingEnabled`,
    `Emulation.setFocusEmulationEnabled`;
  - `Page.addScriptToEvaluateOnNewDocument`. WebKit's `Page.setBootstrapScript` is close, but has a single script.

## 5. Recorded sessions

Saved for the translator's tests in `DevToolsAdapter/fixtures/sessions/`: `startup-elements.jsonl`,
`startup-console.jsonl`, `startup-network.jsonl`. The format is in that folder's README. Each file holds every
message both ways, every host call, every console error, in order with timings.

## 6. Third-party licenses in what ships

From each `front_end/third_party/*/README.chromium` at the pinned commit:

| Package | Version | License |
|---|---|---|
| acorn | 8.10.0 | MIT |
| chromium | N/A | BSD-3-Clause |
| codemirror.next | 0.19.0 | MIT |
| csp_evaluator | 1.1.1 | Apache-2.0 |
| diff | 5.60.0 | Apache-2.0 |
| i18n | 15dad39 | Apache-2.0 |
| intl-messageformat | 9.8.0 | BSD-3-Clause |
| json5 | 2.2.3 | MIT |
| legacy-javascript | 0.0.4 | Apache-2.0 |
| lighthouse | 13.6.0 | Apache-2.0, **but its bundle contains axe-core 4.14.0 (MPL-2.0)** |
| lit | 2.4.1 | BSD-3-Clause |
| marked | 18.0.4 | BSD-3-Clause, MIT |
| puppeteer | 25.16.0 | Apache-2.0 |
| puppeteer-replay | 4.0.2 | Apache-2.0 |
| source-map-scopes-codec | 2.0.0 | BSD-3-Clause |
| third-party-web | 0.26.2 | MIT |
| wasmparser | 5.4.0 | Apache-2.0 |
| web-vitals | 6.2.3 | Apache-2.0 |

The devtools-frontend code itself is BSD-3-Clause.

**Not BSD, MIT or Apache: only axe-core (MPL-2.0),** inside `third_party/lighthouse/lighthouse-dt-bundle.js`.
- MPL-2.0 is file-level copyleft: shipping it means offering axe-core's source and keeping its notices.
- Recommendation: drop Lighthouse from the shipped set. With it removed, a scan finds no MPL/GPL/LGPL/CC/ISC/0BSD
  marker left.
- The other bundles were scanned for license markers: 32 `SPDX: Apache-2.0`, 6 `SPDX: BSD-3-Clause`, plus
  Lighthouse's own copyright lines.
- **Not done:** auditing every nested npm dependency inside each bundle file by file. Before release, the MVP
  collects all the license texts into the archive and THIRD_PARTY_NOTICES.md.

## Open for the MVP

- Making `Target.setAutoAttach` succeed, and recording the real startup that follows against a live page.
- Leaving Lighthouse out of the shipped set, and keeping its tab from appearing.
- A reproducible archive, and publishing it.
- `loadNetworkResource` (source maps), saving files, and window control in the host.
- Preferences that persist: they're in a non-persistent store in the spike.
