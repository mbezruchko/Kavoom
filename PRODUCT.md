# Kavoom, the product

What Kavoom is, who it's for, what it holds to, and the behavior each part of it must keep, so that no update loses
them. It sits above [DESIGN.md](Kavoom/Design/DESIGN.md), which says how things look and move down to the point and the
millisecond. This document says what they're for and points to the DESIGN.md section that has the detail.

## What Kavoom is

A lightweight, open-source browser for macOS, in Swift and AppKit on the WebKit that ships with the system: no
Chromium, no Electron. It's small, its engine's security fixes arrive with macOS updates, and it behaves as a Mac app
because it is one. It began as a fork of Zigzag and was called Mn: its bundle identifiers and the label its saved passwords
carry keep that name, so nothing saved was lost to the rename.

Its shape: spaces, each with a color the whole window wears; a sidebar that carries back, forward, reload, the
address, favorites, pinned pages and tabs; the page on a card beside it. Around that: split view, a mini player, Peek,
Kavoom Mini, web apps, Chrome Web Store extensions, and ad blocking, dark pages and password autofill built in.

## Who it's for

- People who live in the browser all day on a Mac, with many tabs across several parts of their life, each in a space.
- People coming from Arc, Chrome, Safari, Firefox, Orion or Dia, bringing tabs, pins, bookmarks and passwords along.
- Trackpad and keyboard users alike: gestures work as on the Mac and the iPhone, and what's frequent has a key.
- People who build websites, and people who drive the browser from AI apps or scripts.
- Anyone who wants none of it sent anywhere: no account, no analytics, no telemetry.

## Principles

The first three come before everything else. (The transitions themselves, between spaces and between a split and one
page, are to be reworked: until then they stay as they were.)

1. **Motion feels native, as on iOS, and stays in the background.** Natural, smooth and continuous, but quiet: it
   says where a change comes from and gets out of the way, never a show you have to watch. The sidebar slides out as
   one card; a space's page fades into the next, in place. Nothing jumps from one state to the next, and nothing big moves when a
   hint will do.
   *In practice:* every movement starts from what's on screen, can be turned mid-way at its speed and never bounces;
   before reaching for a fade, ask what the thing would do as an object (DESIGN.md › Motion).
2. **Fast, and never a stutter.** Performance matters as much as smoothness: transitions are quick and never freeze or
   skip frames, which is what makes the browser feel alive. Heavy work stays out of running motion: sidebar lists are
   built ahead while you're idle, a tab's page is drawn ahead while the pointer rests on its row, and WebKit may not
   hold the window still while a page draws.
   *In practice:* check motion on a 5K external display as well as the built-in Retina one, with heavy pages open. A
   window you could see the desktop through halved scrolling on 5K, which is why the window is solid.
3. **Nothing you set is silently lost.** Spaces and their looks, pins, favorites, settings, history, passwords and
   open tabs come through every update, and the features below keep working as this document describes them.
   *In practice:* a new default reaches only what was never chosen (spaces that never moved See-through became half
   see-through; people with large space names kept them); a data file that can't be read is set aside, never
   overwritten; changing a behavior described here means changing this document on purpose, in the same change.
4. **A space is yours.** Its color fills the sidebar and the frame, by day and at night; everything on the frame is a
   step of that color, and the one accent is the space's own.
   *In practice:* check new UI in light and dark, in several spaces, solid and see-through (DESIGN.md › Space color).
5. **Calm chrome, the page first.** Thin icons, light type, no boxes, Kavoom's own drawn controls. *In practice:*
   build from `Kavoom/Design` and `Tokens.swift`; a view never invents a color, size or duration (DESIGN.md › Character).
6. **Private by default.** Nothing a person browses, types or saves leaves their Mac unless they ask.
   *In practice:* every connection Kavoom makes on its own is listed in README.md › Privacy; translation (unless you
   choose your connected AI service for it) and history search by meaning run on the Mac; pages load ahead only on the
   same site, for links that can't act.
7. **Instant where it's frequent.** What you do many times an hour, from the keyboard above all, answers at once.
   *In practice:* the command bar, the switchers, typing and switching tabs never animate; the window's layout still
   moves from a key, so you see where things went (DESIGN.md › Motion, Keys).
8. **Everyone can use it.** Reduce Motion, Reduce Transparency, Increase Contrast, VoiceOver and Full Keyboard Access
   are honored everywhere. *In practice:* glass turns solid and movement a crossfade when the Mac asks, and every word
   is in English and Simplified Chinese (CONTRIBUTING.md › Localization).

## Pillars

Each area, what must keep working, and where the detail lives. The "Must keep" lines are the regression list: a
change that breaks one is a bug, unless this document changed with it on purpose. The tests named guard them today.

### Spaces and their look

A space holds its tabs, pinned pages, favorites, its look and, if chosen, a profile of its own. The look: a curated or
custom color, an optional gradient and grain, and See-through: what floats over the page (the slid-out sidebar,
panels, toasts) is glass, with See-through for how much shows and Tint for how much of the space's color the glass
takes: the panels Liquid Glass that blurs what's behind them so what they say always reads, the slid-out sidebar
always frosted (clear glass there cost it frames). The window itself stays solid. Details:
DESIGN.md › Space color, Layers and depth, Motion, Surfaces › Space editor. Tests: `SpaceSwitchLookTests`,
`SpaceSwitchCostTests`, `PanelGlassTests`, `SpaceDefaultColorsTests`.

Must keep:
- Switching (the dots, ⌃1 to ⌃9, ⌥⌘S, two fingers sideways over the sidebar) moves the lists, the favorites and
  the page together; mid-swipe the lists and the space's colors follow the fingers while the page stays as it is,
  and let go, the switch carries on from there (the page changing then, briefly) or comes back.
- The page fades into the next in place, never sideways and never growing or shrinking; between a light page and a dark one it fades longer and softer, so
  the light never flashes; the window's light and dark cross-fade with the color, with no flicker.
- A switch to a space with many pinned tabs is as quick as to an empty one.
- The panels' glass holds on battery, gives way to the frosting only in Low Power Mode, and turns solid with
  Reduce Transparency or Increase Contrast. The slid-out sidebar is never Liquid Glass. Words on the glass read over
  any page.

### Sidebar

Docked beside the page, or hidden and slid out over it; on the left or the right; with the address in it or in a bar
above the page. Its edge drags to resize it, docked and slid out alike. Details: DESIGN.md › Surfaces › Sidebar,
Sidebar on the right, Settings; States; Motion. Tests: `SidebarSlideTests`, `SidebarEdgeTests`, `SidebarSideTests`,
`SidebarCoverTests`, `TabDropIndexTests`.

Must keep:
- It slides as one piece, the page and the bar moving with it. A quick move to the edge brings it out; a pass doesn't.
- Slid out, it stays out while something that came from it is open: a menu, Site Controls, Downloads, the icons.
- A row carried in the list makes room as an iOS list does; the tab you're on is a card that slides to the row you
  pick. Settings open in the sidebar's place, sliding in as a space does.
- Every layout holds with the sidebar on either side and the address in either place.

### Tabs that stay light

Out of sight and quiet for ten seconds, a tab is held still (scripts stop, the page kept); after the time Settings ›
Tabs chooses, it sleeps (its history and place kept); about to be gone to, it's drawn ahead. Details: DESIGN.md ›
Surfaces › A tab back from sleep, A tab held still, A live tab you're about to go to. Tests: `TabSleepTests`,
`TabFreezeTests`, `PageWarmupTests`, `ArchiveTests`, `EnergyWarningTests`.

Must keep:
- Never held still or put to sleep while it plays, is in a call, is loading or sending, or holds what you typed.
- Going back to a tab never shows a blank card or a visible reload: a waking tab's picture stands in, unmarked.
- Tabs never disappear on their own: archiving unseen tabs is off until chosen.

### Split view and tiles

Two to four pages on a 2×2 grid, made by dragging a tab onto a page's edge or corner, shown as one sidebar row. Each
pane has its own strip: back, forward, reload and its address. Details: DESIGN.md › Surfaces › Pane header, Zoom Pane,
Tiling; Motion. Tests: `TileLayoutTests`, `PaneHoverFocusTests`, `SplitGivesWayTests`, `PaneMoveTests`,
`SplitDropTests`.

Must keep:
- Focus follows the pointer: the pane it comes into and rests on becomes the one you're in. Passing across changes
  nothing, and neither does a pointer with a button held, a panel open, or typing.
- A closed pane fades where it was as the other grows over it. Nothing jumps from one layout to the next.
- A pane's strip drags to another place, a tab or a window, and one ⌘Z puts it back. Zoom Pane never reloads.

### Back, forward and pages loaded ahead

Two fingers sideways go back or forward, an arrow coming in from the page's edge; a page that scrolls sideways keeps
the swipe. Held a moment, the swipe opens the history to pick from, as a held Back or Forward does. Resting on a link
loads its page ahead, out of sight, shown at once on the click; the command bar's first row loads ahead too. Details:
no DESIGN.md section yet (see Open questions). Tests: `LinkPreloadTests`, `LinkPrefetchTests`, `TopHitPreloadTests`,
`ReturnToOpenerTests`.

Must keep:
- One back and forward history per tab: pages loaded ahead join it, so the buttons, swipes and menus all see the same
  pages in the same order. Back from a page opened in a new tab closes it and returns to where it came from.
- Only same-site links with no query (beyond language and campaign tags) and nothing in the path that sounds like an
  action load ahead; nothing such a page does reaches you until it's shown. Settings › Privacy turns it all off.
- The pointer stays a hand over a link whose page is loading ahead.

### Video and the mini player

Leave a tab while a video you were watching plays (one you can hear, or started or turned up) and it follows you in a
mini player over every window and space; go back to the tab and it returns to its page without a blink. Details:
DESIGN.md › Surfaces › Mini player, Mini player when you leave, Full screen in the page. Tests: `MiniPlayerTests`,
`MiniPlayerPageTests`, `AutoPictureInPictureTests`, `PageFullScreenTests`.

Must keep:
- Never a muted autoplay, a moving background or a link's preview. The video plays on throughout.
- It drags, throws, pinches and tucks away behind a glass tab as an iPhone's Picture in Picture does, leaving at the
  speed it was let go and easing to a stop.
- Following you out of Kavoom to another app is off unless turned on.

### Panels, toasts, find and the command bar

Menus, Downloads, Site Controls, the space editor, the find bar, toasts and the command bar are one kind of sheet in
the space's own look: its frame color, solid in a solid space, its Glass, See-through and Tint in a see-through one,
graphite in a private window. Details: DESIGN.md › Floating panels; Surfaces › Floating panel, Menu; Motion. Tests:
`PanelGlassTests`, `PanelClickTests`, `CommandBarArrivalTests`.

Must keep:
- Each grows out of what opened it and leaves quicker than it came; one on its way out takes no more clicks.
- What opens from the sidebar opens beside it, never over it.
- The command bar (⌘T, ⌘L) and the switchers are simply there and simply gone.

### Welcome and getting started

First launch is its own window in the icon's green with slowly roaming lights, over clear glass where the Mac has it,
then a few steps: import, pin the sites you use (skipped when the import brought them), ad blocking, and an offer to
set Kavoom up your way. Taken up, it asks five things (where the address bar goes, the sidebar's side, the frame, new
tabs, the archive), each beside a small window that changes with the answer. Getting started
then shows one step at a time on your own tabs. Settings › General › Start over goes back to the welcome. Details:
DESIGN.md › Materials, The voice. Tests: `WelcomeGlassTests`, `TailoringTests`, `TutorialTests`, `StartOverTests`.

Must keep:
- Onboarding is done only when finished or closed by you; quit midway, it comes back at the next launch.
- Setting Kavoom up your way is an offer with Not Now picked: Continue goes past it. Each question starts from the
  setting as it is and saves on Continue alone; Skip and Back change nothing.
- Solid with Reduce Transparency, Increase Contrast or Low Power Mode and before macOS 26; still with Reduce Motion.

### Your data, import and protection

Import reads Arc, Chromium browsers (Dia among them), Safari, Firefox and Orion. Data is written atomically under
`~/Library/Application Support/Kavoom`; passwords are Keychain items. Ad blocking, cookie pop-ups, dark pages and
sandboxed decoding of pictures and PDFs are built in. Details: README.md › How it's built, Privacy. Tests:
`ImportTests`, `SaveFailureTests`, `SecurityFixesTests`.

Must keep:
- Nothing leaves the Mac beyond the connections README.md › Privacy lists; a private window keeps nothing.
- Imported folders start folded, and the welcome doesn't ask to pin sites an import already brought.

### Chat about the page

⌘E opens a chat beside the page, on the side away from the sidebar, with an AI the person connects by its API key in
Settings › AI Features › Chat about pages: Anthropic's, or any service that speaks OpenAI's API (OpenAI, OpenRouter,
Groq, Mistral, Ollama or LM Studio on the Mac). Ask about the page, have it summarized or explained, or ask anything.
Off until turned on. Details: DESIGN.md › Surfaces › Chat beside the page. Tests: `AIChatLayoutTests`,
`AIRequestTests`, `AIEventStreamTests`, `AIChatSettingsTests`, `AIConversationTests`, `AIChatMenuTests`.

Must keep:
- It docks on the side away from the sidebar, on either side, and the page narrows for it; with an extension's side
  panel there too, one shows at a time, the chat in front. Under the bar above the page it reaches up beside the bar,
  which ends where it starts: the bar's ground is never cut short over it.
- It's the page's: ⌘E opens and closes it for the tab you're on, and each tab keeps it open or closed as you left it
  (a split's pages share one), and a space with no page has its own. Settings sets the default model new chats start
  with; a chat's header picks another for that chat alone, and New Chat starts again from the default.
- It can float instead (its header's button): tucked away at the far edge, it slides out over the page when the
  pointer comes for it, as the hidden sidebar does, and stays out while you type in it.
- Replies draw Markdown as text: tables as tables, pictures as tiles (read in the sandboxed picture helper). The model
  can look at the page's pictures, find pictures (Wikimedia Commons) and, with Anthropic, search the web: each has
  its switch in Settings, and a model that turns pictures or tools down is asked again without them.
- A long chat stays quick: only the reply on its way is drawn and measured again, and only what's near the view is
  in it.
- Nothing is sent until a message is: then the question, the page's text (unless kept out) and the quoted selection
  go to the service chosen, and nowhere else. The page's text is fenced off as the site's words, not instructions.
- Each tab has its own conversation, in memory only: it goes with the tab, when the chat is turned off, or at quit,
  and is never written anywhere. The key is a Keychain item.
- Turned off, ⌘E and View › Show Chat are gone; ⌥⌘E is Use Selection for Find.

### Other areas

- **Extensions** from the Chrome Web Store, the APIs WebKit lacks answered by Kavoom; three pin by the address. An
  extension's side panel docks beside the page on the side away from the sidebar, where the chat goes.
- **Peek**: a page in a floating card over yours; one click makes it a tab.
- **Kavoom Mini**: one page in a small window for links from other apps; Open in moves the live page into a window,
  in its space or, from the button's arrow, any other.
- **Web apps**: a site installed as an app of its own, running in Kavoom with your sign-ins and extensions.
- **Show All Tabs** (the Desk): every tab as a card, by space, on the window's own frame.
- **Windows**: each with its own tabs, or all sharing a space's tabs as in Arc.
- **Reader, Translate** (on the Mac) and **Downloads** with rules ([docs/download-rules.md](docs/download-rules.md)).
- **History** in sittings, the History menu, and search by meaning on Apple silicon.
- **Developer tools**: Developer Mode for a site, pages at a size of their own, the Web Inspector in DevTools' look.
- **Automation**: AI apps over MCP, on this Mac only, and AppleScript ([docs/automation.md](docs/automation.md)).

## Non-goals

- An engine of its own, Chromium or Electron (README.md).
- An account, analytics or telemetry (README.md › Privacy).
- A see-through window, or glass on the bar above the page: both cost frames (DESIGN.md › Layers and depth).
- Arc's complexity: its color per space, without the rest (DESIGN.md, introduction).
- Bounce, springs from rest, or motion past `large` beyond the named exceptions (DESIGN.md › Motion).
- Stock alerts, sheets and buttons in new UI, the system's blue focus, a second accent color (CONTRIBUTING.md).
- Brand-moment materials in the everyday chrome (DESIGN.md › Materials).
- Tabs archived on their own unless chosen; pages of other sites loaded ahead; macOS's Picture in Picture for a video
  that follows you.

### To decide

Nothing in the sources settles these yet: passkeys (they need Apple's browser passkey entitlement); syncing spaces, tabs or
settings between Macs; other platforms; languages beyond English and Simplified Chinese.

## Open questions for the owner

- **The shade on a space switch.** Commit 417c413 took the page's shade away as "an experiment". Keep it off?
- **The brand's color.** DESIGN.md › Materials puts brand moments (onboarding, Import, About) on `SkyBackdrop`'s
  blue and navy; the welcome is now the icon's green. Green for every brand moment, or the welcome alone?
- **DESIGN.md behind the space look.** Surfaces › Space editor names See-through and Grain but not Tint.
- **Gestures and loading ahead.** Back and forward swipes, the held history list, swipes between spaces and pages
  loaded ahead have no DESIGN.md section of their own. Add one?
- **"As on iOS."** Read here as iOS's continuity without its bounce, as DESIGN.md › Motion has it. Right?
- **Who it's for.** Inferred from what Kavoom does and whom it imports from. Right audience?

## Keeping this document

- Read a pillar before changing its area; a change to intended behavior updates its paragraph in the same commit.
- A new feature area gets a pillar when it lands: what it is, what must keep, where the detail is.
- Stay at the level of behavior: values and timings belong in DESIGN.md, what shipped in CHANGELOG.md, how the code
  does it in its comments. An answered open question moves into its pillar, principle or non-goal.
