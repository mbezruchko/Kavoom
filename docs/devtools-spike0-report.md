# Spike 0: reaching a tab's WebKit inspector backend in-process

Run on 2026-11-18, macOS 27.0.1 (26A434), Mn Debug build, branch `devtools-adapter`. Plan:
[devtools-adapter-plan.md](devtools-adapter-plan.md). Spike code: `Mn/Developer/DevToolsSpike.swift` (Debug only, driven
by `mnctl spike …`) plus `connect` / `hide` / `frontend(forPage:)` in `Mn/Developer/InspectorTheming.swift`, which still
holds every private inspector call.

## Verdict: GO for option A, with three conditions

Mn can drive a tab's inspector backend through the tab's own inspector connection, with WebKit's interface hidden and
silenced. The conditions:

1. The hidden WebKit frontend must live in a visible window (1×1 pt, alpha 0), or backend events stall.
2. The adapter turns off pause-on-start (`Target.setPauseOnStart(false)`), or resumes each paused target itself, or
   cross-site navigations hang.
3. Mn owns ⌥⌘I and Inspect Element while Chrome DevTools is open, because WebKit's own UI shares the same connection.

Option B (`webinspectord` as a third-party debugger): **no-go.**

## What worked

| Check | Result |
|---|---|
| `-[_WKInspector connect]` without `show` | The frontend (`inspector-resource:///Main.html`) loads in ~200–300 ms with no window (`window=nil`, `isVisible=false`, `isConnected=true`), and `inspectorFrontendLoaded:` fires. |
| Tap | Replacing `InspectorFrontendHost.sendMessageToBackend` and wrapping `InspectorFrontendAPI.dispatchMessage` / `dispatchMessageAsync` in the frontend's page works. A `WKScriptMessageHandler` added to the already-loaded inspector page receives messages. |
| Own commands | `Runtime.evaluate` and `DOM.getDocument`, wrapped in `Target.sendMessageToTarget`, return the page's real answers. |
| Throughput | 300 and 1,000 `Runtime.evaluate` calls sent at once: 300/300 and 1,000/1,000 answers, none lost. |
| Silenced WebKit UI | With WebKit's UI cut off in both directions, the backend keeps answering the adapter. |
| Process swap (cross-site navigation) | With pause-on-start off: `Target.targetCreated` (provisional), then `didCommitProvisionalTarget(old → new)`, then `targetDestroyed(old)`. Commands to the new target work (`en.wikipedia.org Manganese - Wikipedia`). |
| Hidden connection at rest | 40 s idle, still connected. |
| **Soak, in the recommended setup** (tapped, silenced from the start, pause-on-start off, embedded 1×1 alpha 0, CSS theme on) | 10 minutes. A cross-site navigation every ~31 s across six sites: 20 navigations, 20 process swaps (`didCommitProvisionalTarget` ×20), and 20 of 20 `Runtime.evaluate` calls to each new target answered. The state was checked every 5 s: never disconnected. |
| Release build | Builds; the spike is Debug only. |

## What didn't, and what the adapter must do about it

| Finding | Cause, as far as seen | What the adapter does |
|---|---|---|
| **Events stall while the frontend has no window.** `didCommitProvisionalTarget` and `targetDestroyed` arrived 10–12 s late, only when the next command was sent. | WebKit throttles the frontend's web view when it has no window. A window placed off every screen still delayed some events. A covered, minimized or other-Space host window doesn't: see spike 0.5. | Put the WebKit frontend's web view inside the Chrome DevTools window as a 1×1 pt subview with alpha 0: events arrive at once. Polling every 250 ms (`evaluateJavaScript("0")`) also works; it stays only as a fallback. |
| **Cross-site navigation hangs with WebKit's UI silenced.** The new target comes `isPaused: true`, and the page stays loading. | WebKit's UI turns pause-on-start on and resumes each new target itself; silenced, it can't. | Send `Target.setPauseOnStart({pauseOnStart: false})` on attach. Tested: no pause, and pages load. Alternatively, send `Target.resume` for each paused target (also tested). |
| **Silencing WebKit's UI part-way breaks it.** After it missed target events, it lost track of the page (`WI.pageTarget` stale). | Its state goes stale once it stops getting messages. | Silence it from the start, and never un-silence it while the adapter is attached. The adapter keeps its own target table from the tapped `Target.*` events, and never asks WebKit's UI. |
| **The hidden connection closed on its own once.** At 20:51:32 UTC it was connected; by 20:51:47 it had no frontend and `isConnected=false`. | **Not explained, seen once.** It happened in a session where WebKit's UI had been silenced part-way, then un-silenced, then asked for its targets. The 10-minute soak in the recommended setup never disconnected. | If it recurs, the adapter sees `isConnected` turn false and reconnects and re-taps. |
| **Mn's CSS theme goes into the hidden frontend too.** `InspectorTheming` themes every inspector frontend when it loads, and all spike runs had it. | By design of the theming feature. | Don't theme a frontend the adapter has tapped: it's never seen, and it's one less thing touching that page. |
| **A frontend reload drops the tap.** | The page is new. | Re-tap on `inspectorFrontendLoaded:`, which fires every time. |
| **⌥⌘I while the adapter holds the connection** shows WebKit's UI on that same connection, and a second ⌥⌘I closes it, cutting the adapter off. | One connection per page. | While Chrome DevTools is open on a tab, Mn routes ⌥⌘I, Inspect Element and WebKit's context-menu inspect to it, or closes it first. |
| ~~`isVisible` can be true with nothing on screen~~ **Withdrawn.** | That reading came from the spike's broken `frontend(of:)` overload (below), which reported no frontend whatever was there. Re-run with a screenshot, `show` then `hide` leaves the inspector really on screen, so `isVisible=true` was right. | ⌥⌘I now decides by what's on screen anyway (on `main`), as a safeguard. |

Also found and fixed in the spike: the new `WebInspector.frontend(of:)` overload for a page web view resolved to the
inspector overload, since a web view is an NSObject too. It's now `frontend(forPage:)`. The shipped theming code
didn't use it. Every `frontend[none]` the spike logged before that fix (UTC 20:45–20:48) is meaningless.

## The double ⌥⌘I bug

- **Seen twice** earlier today (UTC 20:06 and 20:12). The first ⌥⌘I after launch reported `isVisible=false`, and only
  a later ⌥⌘I showed the inspector. In the 20:12 log, the frontend loaded at the first ⌥⌘I, was gone a second later
  (no inspector web view), and loaded again by itself about a second after that. So the second ⌥⌘I *closed* an
  inspector that had reopened itself, and the third opened it.
- **Two more self-closes the same day, both while the theme was being applied.**
  - At 20:17 the inspector area painted blank with `themed=true`, and showed again after the theme was turned off.
  - At 20:20 a rendered inspector was closed (`visible=false`) a second after the theme was turned on.

  All four incidents coincide with the CSS theme being applied, at a time when the CSS and the theming code were
  still changing.
- **Not reproduced in 7 tries:** foreground and background launches, after a kill with the inspector open, and with
  Settings in front. With a 100 ms trace (`mnctl spike trace`), each first ⌥⌘I opens and each second one closes.
  Turning the theme off and on 20 times on an open, visible inspector didn't close it or reload it once either.
  **But every retry used today's final CSS and theming code.** The CSS in effect at 20:06, 20:12, 20:17 and 20:20 was
  not restored. So "not reproduced" covers how Mn was launched and the session's state, not the earlier theme.
- **Leading hypothesis:** an earlier version of the theme made the inspector's web content crash or reload during
  load, and WebKit reopened it. No crash report or unified log entry survived from that time, so this is unconfirmed.
- **A stale `isVisible` is not a candidate after all.** The spike's reading of it was an artifact (see the
  withdrawn row above). ⌥⌘I on `main` now decides by whether the inspector's interface is in a visible window, not
  by `isVisible` alone, so it opens whenever nothing is on screen whatever the flag says.
- **Next step, if it shows up again:** run `mnctl spike trace`, check `~/Library/Logs/DiagnosticReports` for a
  WebContent crash, and look at the `inspector frontend loaded` lines in debug.log.

## Option B: webinspectord

An unentitled, ad-hoc-signed tool opening `com.apple.webinspector.debugger` (and `com.apple.webinspector`) gets
`Connection interrupted` at once on the first message. The daemon keeps running (never exited). The probe's message
had a guessed shape (`msgData` → `messageName`/`userInfo`, as WebKit's page side uses), so this alone doesn't tell
whether it was refused for missing entitlements or for a malformed message. Together with WebKit's entitlement check
on the page side and no known third-party debugger on macOS, it's no-go for this plan. Not pursued further.

## Spike 0.5 (2026-11-18)

Same setup as the soak: tapped, silenced from the start, pause-on-start off, the frontend embedded 1×1 pt alpha 0 in
the tab's window. Process figures:
- **CPU:** the average of ten one-second `top` samples.
- **Memory:** `phys_footprint` from `footprint`.

### Cost per inspected tab

The test page was example.com. The load test is a script in the page: every 50 ms it makes and removes 100 elements
and logs 100 console lines, that is 2,000 of each a second. That came to about 9,600 protocol messages a second
through the tap (105,651 in ~11 s), because WebKit's UI had turned on the DOM and Console domains before it was
silenced.

| Process | Idle | Under load, WebKit's UI silenced | Under load, WebKit's UI live | Under load, no inspector |
|---|---|---|---|---|
| Hidden WebKit frontend (its own web content process) | 0.0 % CPU, 78 MB | 5.5 % CPU, 78 MB | 23.6 % CPU, 135 MB | (none) |
| The inspected page | 0.0 % CPU, 87 MB | 10.7 % CPU, 90 MB | 11.1 % CPU, 125 MB | 3.2 % CPU, 88 MB |
| Mn itself (relays every message between the two) | 0.0 % CPU, 81 MB | 9.8 % CPU, 81 MB | (not measured) | 0.0 % CPU, 80 MB |

Reading:
- **At rest the cost is memory only,** about 78 MB for the hidden frontend.
- **Under a heavy event stream** the page pays for being instrumented (+7.5 points), and Mn pays for relaying (~10).
- **Silencing WebKit's UI** cuts the frontend's own cost to a quarter.
- The design rule in the plan (a connection only for the tab with DevTools open) keeps all of this off other tabs.
- An adapter can lower the stream further by turning off the domains WebKit's UI enabled and Chrome DevTools isn't
  using.

### The host window's state

The test is a cross-site navigation in the tab, timing when `Target.didCommitProvisionalTarget` reaches Mn through
the tap. The time includes the page's own network load up to commit, so it's an upper bound on any delivery delay. A
stall would show as over 12 s. Each state was measured twice, without and with a 250 ms nudge (`evaluateJavaScript("0")`
in the frontend).

| Host window | `occlusionState` (Mn's window) | Without nudge | With 250 ms nudge |
|---|---|---|---|
| Visible, Mn in the background | visible | 0.5–0.6 s | 0.6–1.4 s |
| Covered by an opaque window | occluded | 0.3–0.6 s | 0.7–1.3 s |
| Minimized | occluded | 1.1–1.2 s | 1.4–1.9 s |
| On another Space (Mn in full screen, Finder in front) | occluded | 0.6 s | 1.0–1.2 s |
| Display asleep (`pmset displaysleepnow`) | still reported visible | 0.5–0.7 s | 1.0–1.2 s |

- **No stall in any of these states, so the nudge isn't needed.** Having a window at all is what matters; whether
  it's visible doesn't.
- Two early "stalled" readings were the test's own fault: the navigation went to the same site, so there was no
  process swap to wait for. They were re-run with a forced cross-site navigation.
- **Not verified:** for the display, macOS didn't mark the window occluded, and the spike didn't confirm from inside
  that the display really slept.

### The page's own process crashing

The page's web content process was killed with `kill -9`. (Mn's `mnctl killpage` matched nothing here; that wasn't
looked into.)

- Mn reloads the page in a new process, as it does today.
- **The inspector stays `isConnected=true` with the frontend and the tap alive, but bound to a dead target:**
  - no `Target.*` event says so;
  - `Target.sendMessageToTarget` to the old target is accepted, and the inner command never gets an answer, neither
    a result nor an error;
  - the recovered page has no target until the next cross-site navigation creates one.
- **Reconnecting works:** `close`, then `connect`, the tap, silencing, pause-on-start off and the embed, the same
  sequence as opening. The new target answers from the recovered page (`https://example.com/ complete`, new process).
- **Detection, for the adapter:** the protocol doesn't announce it, so the adapter listens to Mn's own
  `webViewWebContentProcessDidTerminate` (`Tab`, `PopupWindowController`, a public delegate method). It reconnects
  once the page has reloaded. As a backstop, a command to the page that gets no answer within a few seconds is treated
  the same way.

### Still not measured

- Workers and iframes as separate targets. Only page targets appeared.
- The hidden frontend's cost on a large real page with the Chrome frontend's own domain set. That waits for spike 1,
  which brings the Chrome frontend.

## Time used

About one working session of the 3-day timebox.
