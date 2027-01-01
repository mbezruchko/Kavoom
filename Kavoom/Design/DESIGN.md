# Kavoom's design language

Thin, calm and warm: each space is a soft color of its own, and the whole window wears it. The chrome on top is
light: thin icons, light type with a clear hierarchy, no boxes, lines only where they structure something, and every
fill a wash of the space's own color, so a space feels like yours rather than a gray template. Motion is short,
eased out, never bouncy, and gets out of the way. The references are Arc's color per space without its complexity,
Aside's polish, and the interaction craft of animations.dev. Still unmistakably Kavoom: the mark, the icon's
watermelon dome, exactly as it is, the see-through frame, the sidebar that carries back, forward, reload and the
address.

## Character

Arc's warmth and a color per space, set with the care of a good piece of hardware: light words with a
confident jump in size, thin precise line drawings, a few small details that each do something, and controls you want
to touch. Warm and friendly, never techy: no monospace, no capitals for effect, no readouts.

- **Typeface: SF Pro, tuned.** Kavoom keeps the system face on purpose: it renders natively at every size, covers every
  script a page title can be in, and its display cut is the Univers-like grotesque this direction wants. What makes it
  ours is how it's set: light weights, one large display size against small text, display type tracked tight
  (`Font.voiceKern`), and tabular figures where numbers mark something (`Font.figures`).
- **Case, decided once.** Every word Kavoom says is in its normal case, titles included: "History", "Downloads",
  buttons, labels, menu items, tooltips ("New Tab", "Clear", "Close Duplicates"). No lowercase styling. Content keeps
  its own case: a page's title, a site's name, what you typed.
- **Confident contrast.** Rows at 13pt and labels at 11pt, nothing in between; the space's name is the one heading
  over them, a semibold step at the rows' size, or 26 light where it's set large.
- **Line drawings** (`LineGlyph`): where a stock symbol says too little, Kavoom draws its own on a 16pt square with
  one 1.1pt stroke, round caps and joins, 1.5pt margins: the sidebar toggle, the plus for new tab and new space,
  downloads (its circle shares the stroke, so the progress ring lies on it). Every other symbol is SF's light weight.
- **No extra accent color.** What's on or chosen takes the space's own accent (`Brand.Theme.accent`); there is no
  separate warm or orange accent anywhere.
- **Small details that work:** the space dots, the one you're in stretched into a short pill; the selected card's top edge catching the light by one pixel at night (`Chrome.rim`, `setCardRim`; by day the card is too near white for a lit edge to read at 1x, so it has none); a
  hairline under the toolbar only while the list is scrolled under it.
- **Scroll edge in the sidebar** (`Color.separator`, 12pt in from each side): a hairline on the list's top edge only
  while it's scrolled. Tabs running on under the bottom bar fade out instead of meeting a line. Nothing divides the
  favorites from the list; the space between them does.
- **Edges.** The sidebar has three, and everything sits on one of them: the container edge (6pt: the address field,
  the favorites, the cards), the icon column (12pt: the traffic lights, the address's host, every icon, the
  "Tabs" label, and the space's name, whose ink is pulled back by its side bearing to meet it), and the text column
  (36pt: every row's title, "New Tab"). The large name stands on the outer edge as a heading, a full 24pt out from the rows'
  text, not a near miss. No state moves anything: hover, selection, the sliding card and switching spaces change
  fills and color only.

## Space color

The soul of the window. A space's color fills the sidebar and the frame around the page completely, by day and at
night (`SpaceColor`, `Tokens.Frame`).

- **Curated colors**: white, sky, lavender, rose, peach, sand, sage, mint and graphite. The hues sit at one OKLCH
  lightness (0.915) and one gentle chroma (0.045) by day, and at a deep, quiet tint (0.27, 0.04) at night, so any two
  look right side by side and each is colored enough to tell at a glance. A curated space follows the Mac between
  its two shades. A new space takes the next curated color no other space has.
- **Custom**: any hue and depth from the wheel, mixed in OKLCH (`SpaceColor.paint`); a deep one turns the window dark.
- **Effects**, all optional: a second color for a gradient and its direction, see-through (the slid-out sidebar and
  the panels as glass over the page, the page blurred under a thinner coat of the color), and grain.
- **Ink**: on the frame, row titles and quiet words take the space's own ink (`Theme.rowInk`, `quietInk`), a deep or
  pale tone of its hue, checked against every curated color under the hover and card washes: titles at least 11.7:1
  by day and 7.5:1 at night, quiet words 5.2:1 and 4.8:1. Each space's inks are checked against its own frame (both
  ends of a gradient, bare and under the washes) in each mode, and only a mode that would miss AA falls back to the
  plain near-black or near-white.
- **Switching spaces** cross-fades the frame's color, gradient and grain together (`Motion.large`, eased out); from the keyboard too, since the
  layout of the window should move so you see where you went. Swiping between spaces over the sidebar, only the
  space's look follows the fingers (the lists, the sidebar's and the frame's colors); the page, its address and a
  mini player's card stay as they are, and the page changes once the switch lands, as from the space's dot
  (`PageCardView.slideSpaces`): the page leaving fades off the new one over at least `large`, soft at both ends
  (after a swipe the switch lands in `state`, and a page gone in half of that struck the eye). Called off, the page never moved. A picture of the other space's page following the
  fingers cost the swipe frames on a 5K display, and the page under them never needs to move.
- Everything on the frame derives from the color (`Tokens.Chrome`): washes of white over it, so in any space, on a
  gradient or see-through, each fill is a lighter step of that same color.

Every value lives in `Tokens.swift`. Every shared part lives in `Components.swift`, `Controls.swift` and
`Page.swift`. A view never invents a color, radius, shadow, size or duration; if the system lacks one, add it to
Tokens with a line saying what it's for, and use it everywhere it applies. Rebuild a view to the system rather than
tuning its old numbers, and delete one-off styling instead of keeping it beside the new.

## Layers and depth

Four layers, front to back. Each has one material and one depth cue; nothing else casts a shadow.

| Layer | What | Material | Depth |
|---|---|---|---|
| 0. Frame | The window behind everything: the space's color, gradient and grain, always solid | Space color (`SpaceColor`) | None |
| 1. Surfaces | The page card; Settings, History, Passwords pages | Opaque `Color.surface`; Passwords' column of places a light tint of their window's space (`Theme.wash`); Settings' sections are in the sidebar; History has no column and stays plain | `Color.cardShadow`, barely there |
| 2. Cards | The selected tab, a selected favorite; grouped rows and chosen rows on pages and panels | On the frame `Chrome.card`; elsewhere `Color.selectedFill` / `surfaceGroup` | A quiet edge and a shadow-sm (`Chrome.cardEdge`, `cardShadow`; `setLifted`) |
| 3. Floating | Panels, popovers, menus, the command bar, find, downloads, Peek, the switcher | Opaque, the window frame's own space color (`Brand.Theme.panel`) | Hairline `panelEdge` and one soft small shadow (`Shadow.panelRadius` 16, `panelDrop` 3) |

The sidebar has no surface of its own: it is the frame, in the space's full color. What sits on it is quiet (rows at
rest, labels) or a soft wash of that color: the address and the favorites are soft fields (`Chrome.field`) with no
line around them; the tab you're on is a light card of the color (`Chrome.card`, white at 96% by day, 18% at night)
with an edge only just there and a shadow-sm, seen at a glance on any color. Hover is a gentler wash (`Chrome.hover`).
No bevels, no puffy shadows, no boxes.

No glass gimmicks, and never the desktop: a window you can see through had the window server blend all of it over what's behind on every frame, which halved scrolling on a 5K display. A space's See-through is glass over the page instead: the sidebar that slides out over the page and the floating panels (solid at none). Over the glass the space's color thins evenly along See-through, from solid to as thin as the words allow on that page (`ClearGlass`). The glass isn't a space's choice: the floating panels (menus, toasts, Site Controls, the space editor, the Desk) are Liquid Glass of the regular kind wherever the Mac has it, blurring what's behind so a page's words and pictures never fight the panel's own, the space's color over it never thinner than `ClearGlass.panelLeast` (30%) however see-through the space (the guided tour's card alone keeps the clear kind); the slid-out sidebar is always the frosting, as see-through, only blurring what shows (clear glass there, recomposing the page under it on every frame, cost the sidebar its smoothness). Mid-swipe between spaces, the sidebar's color lies as thick as it would over the two spaces' pages, as far as the fingers have come (`SidebarContainer.pageUnder`): over the page still on screen, a light one, a see-through space coming showed nearly solid. The panels' glass holds on battery and gives way to the frosting only in Low Power Mode (`PowerSaving`). The bar above the page stays the page's color: glass there (the page scrolling under it, as under Safari's toolbar) cost frames and, filled in the page's color while scrolled, looked the same. A see-through space's frame stays solid, its color moved toward frosted gray as far as it saw through (`SpaceInfo.glassOffFrost`), so it keeps the tone it had as glass. Those are the only blurs (brand moments keep their `GlassSurface`, under Materials). With Reduce Transparency, or Low Power Mode, the sliding sidebar is the space's solid color.

## Size scale

One scale for pages and panels, in `Tokens`: the same role is the same size everywhere on them. Pages read calm,
Mac-like. The browser window's chrome (the sidebar and a split pane's header) is a compact scale of its own,
`Tokens.Sidebar` and `Tokens.Pane`, in the table after these. Nothing else picks a size.

Every size here is the interface at 100%. Settings › Appearance › Interface size (`InterfaceScale`, 80% to 150%)
draws the whole window larger or smaller at once: its content view's bounds are that much smaller than its frame,
so views keep laying out in these points and AppKit draws them at the scale they're shown at, crisp. No view scales
a size of its own for it. Web content is never part of it: a page, Reader's article and an extension's panel sit in
an `ActualSizeView`, which undoes the interface size (only that: the mini player drawing a page larger stays so) so
WebKit lays them out and draws them 1:1, a page keeping its own zoom (History, Kavoom's own page, zooms by the interface
size to match Settings). A layer drawn by hand takes `pixelScale`, not the backing scale, for its `contentsScale`,
and a bitmap drawn at exactly its pixels (a favicon) takes its frame from `onWholePixels`: at 110% a point is 2.2
pixels on Retina, and a picture between pixels is resampled, soft. The traffic lights, the window's own, are put on
whole pixels the same way. Fingers' travel and speed are divided by `pointScale`, so what follows them stays under
them at any size.

SF Pro, one weight per role. Secondary text is light gray and never bold; selection never changes weight. The
space's name in the sidebar is the one heading there, in the case you typed it and the space's own ink
(`Brand.Theme.ink`): 13 semibold in a row's 30pt slot (`SpaceHeaderView.nameFont`), the start for a new install, a plain
heading anyone coming from Arc reads at a glance; or, with Large space names (Settings › Appearance, or the name's
right-click), 26 light, tracked tight (`Font.spaceName`), low in a 36pt slot. Someone who used Kavoom before small
became the start keeps the large names they had (`settleSpaceNameStyle`).

| Text | Token | Size, weight | For |
|---|---|---|---|
| label | `Font.label()` | 12 medium, `textTertiary` | A section's label ("Tabs", the space name), a group's heading on a page |
| | `Font.detail()` | 12 regular, `textSecondary` | A row's explanation under its title |
| small | `Font.small()` | 11 | Small print, captions, counts, keycaps |
| body | `Font.body()`, `Font.control()` | 13 regular | Panels, forms, menus; what a button or dropdown says |
| row | `Font.row()` | 14 regular | A row's title in a list on a page: Settings' sections and rows, History, Passwords |
| heading | `Font.heading()` | 15 semibold | A panel's title, a section's title on a page |
| title | `Font.title()` | 17 semibold | A page's title in its header, a big panel's title, the command bar's field |
| display | `Brand.display`, `TypeSize.display` | 22 heavy | Brand moments only, one line per window |

| Icon | Token | pt | For |
|---|---|---|---|
| glyph | `Symbol.glyph` | 17 | In an icon button: toolbar, bottom bar, pane header, find bar, a panel's close |
| compact glyph | `Symbol.compactGlyph` | 14 | In a compact icon button, inside a row or a field |
| row icon | `Metric.favicon`, `Symbol.row` | 18 slot, 16pt symbol | A favicon, or the symbol in its place, wherever a row has a picture |
| inline | `Symbol.inline` | 11 | A lock, a disclosure chevron, a dropdown's arrows |

| Hit target | Token | pt | For |
|---|---|---|---|
| icon button | `Metric.iconButton`, `IconButton(.regular)` | 32 | Everything above that takes a `glyph` |
| compact icon button | `Metric.compactIconButton`, `IconButton(.compact)` | 24 | A tab's close and mute, the address's Reader and extensions, a row's trash |
| control | `Metric.controlHeight` (`Page.controlHeight`) | 28 | Pill buttons, dropdowns, search fields, a menu's items |
| row | `Metric.rowHeight` (`Page.rowHeight`) | 34 | A list of places, History |

Every symbol is light weight (`Symbol.weight`), a thin monochrome outline tinted `Color.icon`, centered by its ink
(`IconButton` measures it with `Symbol.inkOffset`), and the hover fill shows the whole target. A tick small enough to
need it (a checkbox, a folder's cut-out icon) is the only bolder mark. The sidebar is never narrower than
`Metric.sidebarMinWidth` (216), the room the traffic lights and the four toolbar buttons need; it opens at 240.

The browser window's compact scale (`Tokens.Sidebar`, `Tokens.Pane`):

| Element | Size |
|---|---|
| Toolbar | 14pt glyphs in 26pt buttons (`Sidebar.glyph`, `button`), no fill at rest, a radius-6 hover fill; every glyph's ink on the traffic lights' center line (`Sidebar.lightsCenter`, 22), reload's ink as far from the right edge as the lights from the left |
| Address | 30pt soft field, radius 8, `Chrome.field` and no line, its buttons 26pt with 14pt glyphs, 2pt in from its ends so their corners run with its own, and the host at 13pt as far in from the left end as Site Controls' ink ends from the right (`AddressView.contentInset`, 8.5pt; the bar's field across the page keeps the same at both ends, and the same radius 8, never a capsule, so the buttons at its end keep inside its corners), Translate first on a page in another language (on while it's shown translated, a click shows the original), then Reader, then Download Video or Audio on a page yt-dlp can download from (its choices in `MediaPanel`, a floating panel placed as Site Controls' is), then Site Controls, which ends the field; up to 3 pinned extensions after the field, outside it (`AddressView.shelf`): in the sidebar the field gives them its end, the first 4pt after the field, the last 2pt from the row's end so reload stands over it; above the page they come last of all, after the page's tools, the field ending 4pt before them, always showing while the field's own buttons wait for the pointer. Dragged to reorder as the space icons are (the pin stays faint in its place, a see-through copy follows the pointer, a 2pt accent line marks the gap), hiding from the right (furthest from the field) before the host or the prompt is cut (and never below 72pt for it), each pin the same 26pt button as Reader and Site Controls, unframed with a control's corners, the extension's icon at 16pt in the middle, 2pt between every button; a count is a 12pt dark pill with 9pt semibold white figures in the button's bottom-right corner, 1pt inside it (the same pill, 3pt in, on a Site Controls tile); in Site Controls a 16pt round pin button (control fill, hairline, 9pt glyph, 20pt target) 2pt inside the tile's top-right corner, the top-left when the tile has a count: always there and filled (pin.fill) while pinned, an outline pin on hover otherwise, dimmed at the limit, and Pin to Address in the tile's menu; the accent ring from the keyboard |
| Favorites | As many to a row as fit 56pt wide (3 at the usual width), or 2, 3 or 4 as chosen in Settings; 44pt soft tiles 8pt apart, 18pt icons, radius 12, `Chrome.field`; a fine `Chrome.openEdge` while the page is loaded (not while it sleeps or waits since a relaunch), the card while it's the one you're on; the × chip 14pt, 3pt inside the corner |
| Space name | As typed, its ink on the icon column: 13 semibold in a 30pt slot; large, 26 light (`Font.spaceName`), kern -0.6, 36pt slot |
| Rows | The pages' rows: 14pt text (`Font.sidebarRow`), 38pt tall, 4pt apart, 18pt favicons; icons at 14pt from the sidebar's edge, titles at 40; a pinned page that's open has a fine `Chrome.openEdge`, as a favorite does, only while its page is loaded. A tab whose page isn't running looks the same however it got there (put to sleep, or not loaded yet since Kavoom reopened, #205): in the Tabs list, a split's parts, the ⌃Tab switcher and Show All Tabs, the sleeping ring (a hairline of even dashes in `textTertiary`, 1.5pt out, the icon at 82% inside it); a pinned page or favorite that isn't running has no edge and no ring, as one never opened. Its hover card, or a favorite's tooltip, says why: asleep, and what that freed, or not loaded since Kavoom reopened; a running page's hover card says about how much memory it holds, its share of its process, so a heavy tab is found where you point at it |
| Selected row | `Chrome.card` with a 1px `Chrome.cardEdge` and a shadow-sm, radius 6; hover is `Chrome.hover`, pressed `Chrome.pressed` |
| Folders | A folder's or a group's row: a stack of cards (`IconChoice.stackSymbol`), a chosen icon cut out of its front card, an emoji or a picture of your own in its place; the name in `Font.sidebarFolder` (a row's, semibold) and the chevron right after it. No wash under the pointer or a press, as a tab's row has: only its chevron steps up, and a shut one's area shows: a colored one's at half strength, one without a color in `Chrome.areaHover`, either whole while pressed; an open one takes no hover. Open, or showing pages while shut, it sits on its area, as Dia sets a folder apart: its row and the rows in it on a rounded field (`Sidebar.areaRadius`, 12) with a hairline edge, `Chrome.area` (a deeper step of the space by day, a lighter one at night) or its color's (`FolderColor`: seven presets or one of your own from the space editor's wheel, a tinted glass about half see-through, the name and stack in a muted shade of the hue). The rows in an area stop `Sidebar.areaInset` (4) short of its trailing edge and it runs 4 past its last row, a folder in a folder on an area of its own, set in a step; an area, a shut folder's too, stands `Sidebar.areaGap` further off what's around it (8pt in all), so opening a folder moves nothing but what's below it; none under the folder row an area opens from. The area grows and folds with its rows, on their curve. The color comes from the dots at the top of the folder's menu, the space editor's swatches (`RoundSwatch`), the last one the wheel |
| Row buttons | 20pt targets, 11pt glyphs: close, and a speaker beside the half that plays |
| Developer Mode | A tab on a site in Developer Mode (#141) is marked on its icon, as a sleeping one is: a round chip on the favicon's bottom-trailing corner, half the icon's side (`Sidebar.developerBadgeShare`), reaching 30% of its own side past the corner, the mode's hammer knocked out of it (`developerGlyphShare`) so the ground shows through, and the icon, its sleeping ring and its globe cut away round it by `developerBadgeGap` (1pt), as a status on an avatar. In the space's accent (`Theme.badge`), the row's ink where the accent would fall under 3:1 on the frame or on a see-through one, whose ground can't be known; never a fixed color, so it reads on every space. The row keeps its height, its one line, its card and its edges; at rest, under the pointer and selected alike, beside the ring, the loader and the speaker. Each part of a split in it has its own chip, and a favorite's icon has it too. Pointing at the icon says "Developer Mode" and the host with its port, and the hover card says "Developer Mode" under the address; VoiceOver says it after the name |
| Section labels | 11pt medium, the space's quiet ink, on the icon column, low in a 24pt slot; Clear at its end in the same ink |
| Bottom bar | 14pt glyphs in 26pt buttons; a space dot for each space (`SpaceDotView`) in a 26pt target: a 6pt dot in the space's ink at rest, the one you're in stretched into a 16pt pill in full ink, eased over `standard`; a space with an icon shows it at 14pt in place of its dot, brightest when it's yours. No numbers: the tooltip names the space and its ⌃ key, and holding ⌃ shows the numbers just above |
| Pane header (split) | 30pt tall, 13pt glyphs in 24pt buttons, the address at 12pt in a 22pt field; narrow, swap and the layout fold into ⋯ first, then Separate, Forward and Reload, so the address keeps 72pt (`Pane.addressMinWidth`) and × is never cut |
| Peek's strip | The pane header's scale: 30pt tall (`Metric.peekHeaderHeight`), 13pt glyphs in 24pt buttons, the host at 12pt after a 16pt favicon placed as a button's would be; the page 2pt inside the panel's rim at the sides and below (`Metric.peekInset`), its corners concentric. Once the page has a color, the panel and strip take it, the ink light or dark by contrast, as a pane's strip does (`PeekHeaderView.ground`). Pages keep WebKit's own scrollbars, as in Safari: overlay or always shown as the Mac is set, in the page's own light or dark |

## Spacing

A 4pt grid (`Space.x1`...`x16`). Rhythm:

- Sidebar: 6pt from its edges (`Sidebar.edge`); rows 38 with 4 between, so rows sit 42pt apart, a little roomier than Settings'
  sections do; 8pt from a row's edge to its 18pt icon and 8pt from the icon to its title, so one left edge runs down
  the sidebar: the traffic lights, every icon and the "Tabs" label at 14, every title at 40. The address 40pt from the top, the favorites 8pt
  under it, the list 12pt (`Sidebar.sectionGap`) under them.
- Sections are separated by space and a quiet label, low in its slot (`Metric.sectionLabelHeight`, 32, on pages and
  panels; `Sidebar.labelHeight`, 24, in the sidebar's compact scale), not by divider lines; the sidebar's scroll edges
  are the only ones.
- Panels: 12pt padding (`Space.x3`), 4pt inset for rows inside them so a row's corners run with the panel's.
- Pages: `Tokens.Page` (gutter 28, header 16 + 28 + 12, max width 880). Grouped rows are at least 44 tall with 16pt
  (`groupPad`) from the group's edge and 12pt (`groupRowPad`) above and below their two lines; list rows are 34.
  Narrower than a row's text needs, its control moves under the text instead of squeezing it, and a header's search
  gives way to the title before either is cut.

## Radii

One scale, concentric where things nest (inner = outer minus the gap):

| `Radius.` | pt | For |
|---|---|---|
| `small` | 4 | Tiny marks, thumbnails in rows |
| `control` | 6 | Icon buttons, small controls |
| `field` | 8 | Fields, menu buttons, page card (`card`) |
| `row` | 10 | Rows in panels and menus (the sidebar's are `Sidebar.rowRadius`, 6) |
| `group` | 10 | Grouped rows on a page |
| `tile` | 12 | Glass tiles; the sidebar's favorites and folder areas (`Sidebar.favoriteRadius`, `Sidebar.areaRadius`) |
| `panel` | 14 | Floating panels, popovers, menus |
| `large` / `window` | 16 | Big floating surfaces holding rounded things; the window |

Pills (pill buttons, pill fields, the Clear chip) are capsules: radius = height / 2. Corners are always
`.continuous`.

## States

One look for each state, everywhere:

- Rest: nothing (rows), `fieldFill` (fields, plain pills), `Chrome.field` (the sidebar's address and favorites), `glassFill` (glass tiles).
- Hover: on the frame `Chrome.hover` (rows, the toolbar's buttons, the space dots); elsewhere `Color.hoverFill`
  (rows, quiet buttons), `controlHover` (outlined buttons, dropdowns), `glassHover` (tiles), a step lighter on the
  primary. Instant both ways, in and out: a fade on something you sweep past all day reads as lag.
- Pressed: a step darker (`pressedFill`, `controlPressed`, `primaryPressed`, `Chrome.pressed` on the frame) at
  once; the address and the favorites step back from their hover to `Chrome.fieldPressed`, never below the field at
  rest. Things that read as objects (space dots, pill buttons, favorites) sink (`pressSinks`, `showSink`): down
  `Motion.pressSink` (1pt) in `pressIn` (100ms), eased out, and back over `pressSettle` (120ms), eased out, with
  no bounce. Rows and small icon buttons give instead (`pressScales`, `showPress`): to
  `Motion.pressScale` (0.97) and back the same way. Both start from wherever they are, and the action
  never waits on them. Not from the keyboard, not with Reduce Motion. The switch's knob travels its short way in
  `Motion.state`, eased out, with its track's color.
- Selected / current: in the sidebar the light card of the space's color (`Chrome.card`, `cardEdge`, a shadow-sm);
  on a panel a clear neutral fill, `selectedFill`, with a 1px `selectedEdge` and `setLifted(true)`'s shadow-sm
  (`applyRowStyle`). In a list of places
  (Settings' sections) and for a keyboard-chosen result: the accent at `Color.selectionAlpha`.
- Keyboard highlight in a floating list: `Color.highlight`.
- Focus: never the system's blue. A field shows the accent at `focusAlpha` (60%), 1.5pt, while typing. A drawn
  control reached with Tab (Full Keyboard Access) shows a ring in the accent at 60%, `Metric.focusRing` (2pt) wide,
  `Metric.focusGap` (2pt) outside it, following its shape. Only Tab brings it: never a click, nor the Mac looking for something to focus
  (a window coming on screen, a page being hidden; `InteractiveView.tabReaches`).
- Pointer: the arrow on every control, as on the Mac; the I-beam in text; the pointing hand only for links in a
  page's text. Hover feedback is the fill, not the cursor.
- Disabled: `Opacity.disabled` (50%) on a control with a fill; words alone take `Color.textDisabled`. Either way
  its words keep 3:1 on a panel or page.
- Increase Contrast (the Mac's, `Tokens.Contrast`): hairlines, edges, separators, quiet text, icons, the chrome's
  fills and the controls' borders take their stronger versions (`Color.dynamic(light:dark:highLight:highDark:)`),
  quiet and tertiary text at AA or better on every surface and frame; every window draws again when it changes.
  With it or Reduce Transparency, floating panels are opaque. Debug builds force it with KAVOOM_HIGH_CONTRAST=1 or
  `contrast on|off|system`.
- Drop target: the accent at 14% with a 1.5pt accent edge; an insertion is a 2pt accent line with round ends. A
  carried item stays faint in place (`CarriedCopy.faint`) while a see-through copy follows the pointer, lifted a
  little (`Motion.liftScale`, 1.03) and settling back as it lands.
- A row carried within its own sidebar list doesn't get a line: the list makes room for it, as a list on iOS does.
  It comes out of the list and the rows part where it would land, gliding there and closing up behind it, its faint
  stand-in waiting in the room, set in as deep as it would land (in a folder, under a tab, in a group); within the
  room it holds still, and only past the middle of the next row does the room move on (`SidebarListView.makeRoom`).
  Resting on a row's middle to open the two side by side, or on a folder or group to go in it, the rows hold still
  under the pointer. Off the list they close up; let go, the row takes the room's place as the copy lands on it.
  Something carried in from elsewhere makes room the same way (`externalHover`): a favorite pulled out of its grid
  (its row faint in the room, as the row it will be), another window's tab or pinned page, a pane's strip.
- A favorite moved within its grid does the same (`FavoritesView.aimRoom`): its faint tile goes into the place of
  the favorite the pointer has gone past, out its far side (the middle is for opening the two side by side; where
  they can't be, past its middle), the rest gliding round it; in its own place or on a middle nothing moves, and off
  the grid it stands back where it was. A tab or pinned page carried in over the grid gets room the same way, an
  empty tile standing where it would go, opening between the tiles it comes in between. A room that takes another
  row grows the grid, and the sidebar makes room for it at the same pace, the list below moving with it; let go,
  the new favorite takes the room's place.

## Motion

Quick, eased, no bounce (`Tokens.Motion`). The bar is the craft at animations.dev: every movement says where
something came from, answers at once, and can be interrupted.

Every animation plays one of five roles (`Motion.Role`), and takes its duration and curve from it, never from a
number of its own (`scripts/check-motion.sh` fails on one):

- **Feedback** (`.feedback`): hover hints and a press, `feedbackIn` 100ms down, `feedbackOut` 120ms back, eased out.
- **State** (`.state`): a small change in place, a toggle, a row's selection, a chip fading in, `state` 160ms, eased out.
- **Present** (`.present`): a panel, popover, menu or sheet showing up in `enter` 180ms, growing a little and fading,
  and going in `exit` 120ms, eased out.
- **Drawer** (`.drawer`): the sidebar sliding, a notice from beyond the window's edge, and the layout making room,
  `drawerIn` 260ms out, `drawerOut` 200ms back (and for a move with no way in or out), on `Motion.drawer`.
- **Large** (`.large`): switching spaces, the Desk, the whole window changing, `large` 280ms, on `Motion.drawer`.
- **Reduce Motion**: feedback is instant, every other role only crossfades in place in `crossfade` 120ms.

Two curves, one family: `Motion.easeOut` (0.23, 1, 0.32, 1) for what answers or appears, and for every fade and
color change; `Motion.drawer` (0.32, 0.72, 0, 1) for what travels. Outside the roles: the download's flight and
progress ring, the page's loading line (`progressCreep`) and the update's bar (`progressStep`), linear as progress
is, and ambient motion (`Motion.Ambient`: the brand's, and waiting with no share to show, `sweep` and `spin`).

The rules behind them, from animations.dev, Emil Kowalski's writing and Apple's HIG:

- Ease out for anything entering or answering, never ease in: it starts slow, right when you're looking.
- Custom curves, not the system's ease: the built-in ones are too weak.
- Under 300ms: `large` is the ceiling, and most things are shorter. Switching spaces, the page leaving fades off the
  new one in `spaceFade` (200ms), whatever their colors: it only softens the cut. Drawn out between a dark page and a
  light one, the dark one hung over the new page as a shade. A switch begun before the fade is done lets it finish
  rather than jump (`carryLight`).
- Exits are quicker than entrances.
- Animate from where it came from: a popover grows out of its control, never from its middle or from nothing.
- What you do many times an hour, from the keyboard most of all, is instant or nearly so.
- Another tab in the same space: its page comes in over the one you were on (`tabFade`: 0.15 s, eased out, most of it
  within the first few frames; `PageCardView.comeIn`), so the light changes softly rather than at a cut, from a
  key as from the pointer, with the bar's color and ink. Nothing waits for it: the new page is the page from the first
  moment, clicks and keys go to it, and the row, the address and the title change at once. The page you left stays whole
  under it till it's covered. One not drawn yet comes in as soon as it is; one asleep, its color first. Chosen again
  before it was covered, the page you left comes back from as strongly as it still shows. A tab closed, a PDF, a new
  tab's page, anything into or out of a split and a tab with the chat beside it after one without still change at a cut.
- Springs only for what's already moving, so it carries on at its speed: what the fingers threw (a swipe let go
  mid-move), and a glide turned mid-way. Never a bounce, and never from rest, with one exception: search results
  fitting what's found as you type, which move as Pastemind's search panel does, on a critically damped spring of
  response `resultsGrow` (200ms) growing and `resultsShrink` (220ms) giving the room back, drawn at up to 120 frames
  a second (`fluidFrameRate`). From rest it gathers speed over its first frames and settles softly, where the house
  ease-out covers half the way in two frames and then crawls, a jump on something that changes with every letter;
  turned by the next letter it carries its speed into the new way.
  - The command bar's list (`FloatingPanelView.resize`): its frame is there at once and what's in it is laid out
    once, pinned to the top; the render server moves the rounded edges, hairline, corners and shadow over a glass and
    material laid out large enough for the whole way.
  - The Desk's cards as you search its tabs (`DeskController.move`), and as tabs close or a dragged card makes room,
    on the same spring so the Desk reflows one way: the matches grow bigger and close up as fewer match, one spring
    for each card's left and top edges, width and height, each carrying its own speed into the next letter's reflow;
    the cards that no longer match fold to 90% from where they're drawn as they fade in `exit`, and the ones that
    match again grow in from `enterScale`, fading in on the same spring. A space's heading only moves: its count
    changes its width. A letter that matches the same tabs leaves every card going as it was.
- Interruptible: a new change starts from what's on screen now, at the speed it's moving there, never jumps or surges.
- Reduce Motion is respected everywhere, with a crossfade or nothing.

- Showing up and going: one vocabulary, `Motion.present(_:from:entering:)`, and `FloatingPanelView.present` and
  `dismiss` on it. Where a thing lives decides where it comes from (`Motion.Origin`):
  - `.point`: a menu, popover or panel grows out of the control that opened it (`growsFrom`), from `enterScale`
    (0.96) with a fade, in `enter` (180ms) on the house ease-out (0.23, 1, 0.32, 1). A field's menu grows from its
    edge facing the field (`grow(from:)`), a tab's hover preview from its side facing the sidebar, at the row's
    height. A sheet, a page's dialog too, grows from a little below its middle (`sheetOrigin`), its scrim fading in
    `enter` and out in `exit` (`Motion.fadeBackdrop`); the dimming under a peek fades with its card the same way.
  - `.edge`: a bar that hangs from an edge slides `edgeOffset` (6pt) in from it: the find bar (⌘F) and a toast
    from the page's top, the Desk's and a PDF's bars from the bottom.
  - `.offstage`: a notice from outside (a site's question, Save password?, an offer) comes down from beyond the
    window's top edge in `noticeIn` (260ms) on the drawer curve and goes back up in `noticeOut` (200ms).
  - `.inPlace`: what stands in for something under it (the address being edited) only fades.
  Leaving is quicker and subtler, two thirds to three quarters: `exit` (120ms) toward 0.98, or half the edge offset.
  The fade runs a touch quicker than the movement coming in, so it's solid before it settles.
  Whatever is on its way out (a panel, a menu, a toast, a sheet and its scrim) takes no more clicks: they reach
  what's under it at once, so a quick click after closing never lands on something already leaving.
- The selected tab's card slides: picking another row with the pointer, the card travels there from the row it was
  on (`SelectionCardView`, `Motion.selection`, eased out), and the new row takes it over when it lands. A click
  mid-slide carries on from where the card is. From the keyboard, with Reduce Motion or while dragging, it lands.
- Space color: switching spaces cross-fades the frame, its color, gradient, grain and mode in one `large` fade; pointing at a preset in the space editor tries it on the
  window at once, and moving off puts back what you have.
- Light and dark: the Mac's appearance changing (at sunset too) and dark pages turned on or off (⇧⌘D, Settings, a
  site's choice) cross-fade each window they change (`AppearanceCrossfade`). A picture of the window as it was, pages
  included, holds over it until it and its pages have drawn the new look (at most `appearanceHold`, 300ms), so no page
  is seen restyling, then fades off it in `large`, eased out (`appearanceFade`; the crossfade with Reduce Motion). It
  takes no clicks, a click, a scroll or a key fades it at once, and a switch while it fades carries on from what's on
  screen. A window without a page cross-fades on the render server, as a space's mode does.
- One highlight that moves: in a menu, the soft gray pill glides from row to row (`highlightGlide`, the state role) instead of
  each row lighting on its own. A list of places (Settings' sections) glides its selection the same way
  (`SelectionGlide`). From the keyboard it simply lands.
- Interruptible: every animation starts from what's on screen now (`presentation()`), so opening and closing fast,
  or pressing twice, never queues or jumps. Turned around partway, it takes only the time left
  (`Motion.remainingDuration`): ⌘F pressed twice fast lifts the bar a little and brings it straight back.
  A glide turned toward somewhere else on its way (the selection card picked again, a list's selection, a
  highlight, rows and favorites making room) keeps the speed it's drawn at, read off its curve, and is handed to a
  spring with no bounce set off at that speed (`Motion.carryingOn`), over `springShare` (0.55) of its role's time:
  from rest that spring keeps the house ease-out's pace (a third of the way after a frame, nine tenths and the last
  hundredth at the same moments), so the turn is neither a surge off at the curve's opening speed, nor a creep off
  when it was slow near the end of its last move, nor a snap round when it heads back; heading back it carries on
  a hair, turns and settles. It never passes its place: going faster toward it than the spring's own pace, it's
  held to that pace. From rest a glide is its role's curve and lands on time. A resize turned mid-way grows on from
  the size it's drawn at. What moves in step with something on another clock starts afresh instead (`keepsSpeed:
  false`, `Motion.slide`): the sidebar, the page and the bar's controls, the lists with the page, so they stay
  together.

- Hover itself is instant both ways: a fade on something you sweep past all day reads as lag.
- Keys: a panel shows up and goes the same way whether a key or the pointer asked (⌘F, Esc, a menu), because the
  movement says where it is. What you summon to type in or flick through many times an hour is simply there and
  simply gone: the command bar (⌘T, ⌘L), the tab and space switchers (⌃Tab), the link under the pointer, and anything
  shown while ⌘T is handled (`Arrival.instant`, `Motion.isKeyboardDriven`). Typing and moving through a list with the
  arrows never animate, but for search results fitting what's found (the command bar's list and the Desk's cards,
  above), and switching tabs moves nothing, only the page comes in softly (`tabFade`, above); the find bar following
  its tab comes and goes at once.
  Changes made with `Motion.animate` (layout, hovers) are still instant from a key, except the window's layout (the
  sidebar, splits, switching spaces), which moves so you see where things went (`evenFromKeyboard`), and the
  sidebar's rows coming and going, which move the same from a key as from the pointer.
- Light and dark cross-fade with the space's color when a space changes the window's mode: one fade, no flicker.
- A closed tab's row folds away: it takes no more clicks, and its height closes as it fades, in step with the rows
  below gliding up. A new one (a new tab, a link opened in one, a tab moved in, a group or folder opened) does the
  same backwards: the rows below glide down and its height opens as it fades in.
- Reduce Motion (the Mac's, or Settings › Appearance › Reduce motion for Kavoom alone): nothing slides, scales or
  travels; fades and color changes still play (`Motion.animate(moves:)`), anything showing up or going crossfades
  in place in `crossfade` (120ms), and a space switch cross-fades the list in place instead of sliding it.
- Arrivals and departures in lists: a new tab's row opens its height from nothing as it fades in; a closed one folds
  away. Favorites keep their tiles by id and glide to new places; a new one fades in, a removed one fades out.
  A favicon that swaps for another cross-fades (`state`). A split opens at `standard`, a closed pane fades where it
  was as the other grows over it, and double-clicking the divider glides the panes back to even.
- The sidebar, docked or hidden at the window's edge, comes out in `drawerIn` (260ms) and goes back in `drawerOut`
  (200ms) on `Motion.drawer` (0.32, 0.72, 0, 1), the page and the bar with it: eased out, but it starts at about twice its average speed, not four
  times, so it travels its whole width in even steps. The card moves whole, glass, color, shadow and rows, as one
  layer on the render server, with nothing laid out on the way. With Reduce Motion it fades where it lands, or where
  it was. Whether the pointer meant it is decided once, 100ms after it meets the edge (`SidebarEdgeReveal`): a quick
  move counts, even one that runs on past the edge and comes back within 400ms or bounces back off the screen's
  edge, and then it slides all the way out before leaving can send it back, and out past the edge the pointer has
  400ms more to come back, so a quick move and a slow one look the same.
- The one movement past `large`: a download thrown into its button, `Motion.flight` (1.1s), eased out along its arc.
- Moves whose completion must land on time (the Desk's zoom) use `Motion.easeAnimation`, not a spring, which settles
  well after it looks done.

## Surfaces

- **Window frame**: the space's color or gradient, its grain, optionally see-through. The sidebar and the gaps
  around the page are the frame.
- **Sidebar**: on the frame, compact (`Tokens.Sidebar`, the table above). Top row: the traffic lights,
  `Sidebar.lightsGap` (12) to the toggle's glyph, then back, forward and reload at the trailing end, every glyph's
  ink centered on the lights' line (`Symbol.inkOffset`), in `Color.chromeIcon`, no fill until the pointer is on it.
  The address: a soft field of the space's color (`Chrome.field`, the host in `textPrimary`, its own small buttons ending in Site Controls,
  the accent ring from the keyboard), any pinned extensions just after it, outside the field, as Zen and Chrome have them. A link, an address or words dragged over any address field (the sidebar's, the
  bar above the page's, a pane strip's, Kavoom Mini's) get the accent drop ring around the field, and let go they
  load in that field's page, or search for the words (`AddressDrop`, #182). Favorites: small soft tiles four to a row in the same look. The space's name
  over its pinned tabs. The tab you're on: the light card of the color, which slides when you pick another. A split row (two pages, or a tile group's three or four) is one row: a part
  of one width for each page in reading order (`TabRowView.splitParts`), a `Color.separator` hairline between them 8pt
  short of the row's top and bottom, and in each part a tab's row in small: the icon 6pt in from the part's start, the
  title after it faded where it's cut, ending 6pt before the next hairline, and while that page plays or is muted, its
  speaker at the part's end. Where a part is narrower than its icon, the gaps and a few letters
  (`TabRowView.segmentMinWidth`, 56 at Medium), every part shows its icon alone in its middle, hairlines still between.
  In the split you're on, the page you're in has its title in the row's ink and the others in `quietInk`; with icons
  alone, the page you're in has the hover wash under its part. The close button comes as a tab's does, over the last
  title's faded end, so nothing moves under the pointer; its room is kept, at rest too, where it would cover too much (icons
  alone, a speaker in the last part, or the last part's whole title), decided by the row's width, never its state. A pinned page split beside a tab carries the pair in its own row, so each page
  shows once and one row is lit. Pointing at a part names its page, and a double-click renames that page (over its
  title, or the row for the moment when the part shows no title).
  A pinned page that has wandered reads "<its name> / <the page it's on>". Then
  the bottom bar: Settings, space dots, Downloads, whose panel rises out of it. The + stands at the end of the space
  name's line, as far in from the sidebar's edge as Downloads is below: on the top row beside the window's buttons,
  or over the list's pinned name when the address holds the top row, going with the name as the lists slide; its
  menu opens below it. A space with an icon shows it in place of its dot, at the sidebar's size
  (`Sidebar.spaceIcon`: a favorite's icon, 16, 18, 20), each in a 26pt key (28 at Large, `Sidebar.spaceTarget`).
  With many spaces the keys narrow, but never past the icon and 4pt (`Sidebar.spaceKeyWidth`): the row scrolls first.
- **Sidebar on the right** (#166, Settings › Appearance, View › Move Sidebar to Right): the whole layout is the
  left one's mirror image (`BrowserRootView.mirrored`): the page on the left, its window corners on its left side,
  the resize edge on the sidebar's left, the hidden sidebar coming out of the right edge, panels that open beside
  the sidebar (previews, the space editor, icons) opening left of it, the mini player first in the page's bottom
  left. Everything else is the left layout's, not its mirror: the traffic lights ride in the sidebar's top row, as
  Arc's right sidebar has them, and the row reads as the left one does, the lights, the toggle after them (glyph
  `sidebar.right`), back, forward and reload at the trailing end (`SidebarView.topRowFrames`), so the page runs up
  to the top as beside a left sidebar, with no strip of frame above it. Hidden, the lights go with the sidebar and
  come back with it slid out, as on the left; a bar above the page there for a page's tools alone leaves them in the
  sidebar, and carries them at its leading end only while the sidebar is hidden, as on the left. With the address
  bar above the page they're at the bar's leading end always, and the sidebar's top row is the mirror image, the
  toggle at its outer end where the bar keeps it while the sidebar is hidden, so it stays put as the sidebar comes
  and goes. The command bar stays centered on the window. Changing sides, the sidebar slides across
  while the pages glide the other way (`gentle`).
- **Developer tools in the bar** (`DeveloperBarTools`, #141): for a tab on a site in Developer Mode and shown on
  its own, with Tools above the page on (`TopBarView.accessory`), the bar's own kind of button (`Tokens.Sidebar`:
  26pt targets, 14pt glyphs) wearing its ink and its fills. With the address kept in the sidebar the bar is there
  for them alone, as Arc's developer bar: from the page's left edge the page's whole address
  (`DeveloperAddressView`: the lock, then scheme, host, port, path and query in `Font.code`, SF Mono at the label
  size), taking the room the tools leave, a click editing it as the address does, then Copy Link; at the trailing
  end the tools in groups a hairline apart (`lineRoom`, the line 16pt tall in `Color.separator`): Console and
  Inspect Element; the page's look and size; reload's choices and ⋯. The address keeps
  `DeveloperBarTools.addressMinWidth` before a button gives way. With the address in the bar, the tools alone
  after it, the same groups, and they give way first, into ⋯, the last first; the address keeps
  `TopBarView.addressMinWidth`. The address and the sidebar's rows stay where the setting puts them, so nothing
  in the sidebar moves for it. Never in a split, where the row is the panes' own strips: there, and with the
  setting off, the console, inspecting and reloading are tiles under Developer in Site Controls, after the
  page's actions. The console's button carries the page's errors as a count, the pill a pinned extension's
  count is (`BadgeView`), "99+" past that; on ⋯ while the console is under it. A count of what happened on the
  page, not a readout: nothing shows at zero.
  A button that holds a choice wears the choice's symbol (Page Appearance: the half-filled circle following the
  Mac, the sun, the moon, a printer for print styles), and its menu checks the one in effect.
  Page Size's button is a phone, a tablet or a laptop by the size chosen (a tablet: short side 500 or more, squarer
  than 1.55 and under 1400 long), with the size after it (`PageSizeReadout`) while the page has a size of its own:
  the listed size's name in `textSecondary`, then the width and height as two fields at the label size in
  tabular figures with "×" between, then "at 86%" in `textTertiary` while it's shown smaller. A field shows the
  bar's hover fill under the pointer and `fieldFill` while you type; Return sets it, Esc leaves it, ↑ and ↓ step it
  by 1, ⇧ by 10, Tab goes on to the height, and a side stays within `PageSizes.limits`. Pressed anywhere else, the
  readout (with the hover fill a button has) opens Page Size's menu. Where room is short the name goes first,
  then the readout.
  ⋯ is filled (`ellipsis.circle.fill`) while something chosen under it is in effect (JavaScript, images or styles
  off, another user agent, outlines, or what a button that gave way into it holds), so no choice is one nothing
  shows. Its menu: what gave way, what's on or off, User Agent under
  its heading with Open In after it, then View Source, Developer Settings and Turn Off Developer Mode.
- **Developer Mode for a site** (#141): one per-site switch (the list in Settings › Developer), turned on or off
  alike from Turn On (Off) Developer Mode in Site Controls' ⋯ menu and the command bar, and View › Developer ›
  Turn On (Off) Developer Mode for This Site (⌥⇧⌘D, shown in the menus). Not a row of This Site (#198): it's for
  the people who build sites, and one menu item is enough. At once, with a toast naming the site and Undo, in `DeveloperTool.modeSymbol`
  (the outline hammer, the one mark Developer Mode has in menus, toasts and Settings). Never from a private window,
  which keeps nothing about its sites: its tabs follow the list, but can't change it.
- **A page at a size of its own** (`PageCardView.pageSize`, the developer tools'): in the middle of its room on
  the card, both ways, on the PDF viewer's backdrop (`Color.pdfBackdrop`) rather than the page's color, with a
  hairline in `Color.cardEdge` round it, so its edges show on a light page or a dark one; the bar above the page
  turns plain with it. The Web Inspector docks beside it, in room of its own
  (`PageHolder.dockedRoom`): the page keeps its size. A size larger than the room is laid out at its size and shown smaller, whole, through WebKit's view scale (`_setViewScale:`, asked first; without it, cut to the room), never below a quarter; the size beside the button then says how large ("at 54%"). Grips lie on the backdrop beside it, never over it (`PageSizeHandle`): a short 4pt bar in `textTertiary`, `textSecondary` under the pointer, at the right edge for the width, under it for the height, a dot at the corner for both; a drag takes both sides, the page staying in the middle, and none shows where the page meets its room or the Web Inspector is docked. What covers
  the page (a PDF, Reader) fills the room as ever.
- **Pane header** (split view): on the page card, 30 tall: back, forward and reload, the address centered in a small
  field, and the split's own buttons. Everything in it is its own pane's page: its buttons act on it, its loading
  line and reload state follow it, and clicking its address focuses that pane and opens the address bar over it.
  Focus follows the pointer (`PaneHoverFocus`): the pane it comes into and rests on, slow there for
  `Motion.paneFocusDelay` (50ms), becomes the one you're in, as a click would make it, so a pointer crossing a pane
  on its way elsewhere changes nothing. Coming into a pane counts, not moving about inside one, and never with a
  button held, something open over the page (a menu, a panel, the command bar, find), or a field of Kavoom's own taking
  the keys; a press or a key while it waits calls it off.
  A tile group's panes (#160) have no swap or layout buttons: their places are where they were dropped. Its ink is
  light or dark by contrast with its page's color, as the bar above the page's is (`PaneHeaderView.ground`).
  Pressed and moved 4pt, the strip picks its pane up (`PaneDrag`), as every drag goes: the pane stays faint, a small
  rounded picture of its page follows the pointer, and the drop hint shows where it lands ("Swap Places", "Move Top
  Left"): another pane's middle swaps, the page's edges and corners take a half or quarter as for a tab, the sidebar's
  list (its line) makes it a tab of its own there, outside every window a new window (⌥: Kavoom Mini). Esc, or its own
  place, changes nothing; one ⌘Z puts it back. Up in the bar above the page the strip moves the window instead.
- **Zoom Pane** (#160): a terminal's or editor's "maximize pane", in Peek's look: the pane (live, the same page, never
  reloaded) grows out of its place to Peek's card frame over the rest, which stay live under Peek's dimming
  (`BrowserRootView.setZoomedPane`, `PaneZoom`). From ⇧-clicking its part of the row of the pages on screen (elsewhere
  ⇧ still picks rows), the strip's button (with zoom, swap and the layout, into ⋯ first) or View › Zoom Pane, ⇧⌘↩.
  Esc, a click beside it, zooming it again or going to another pane puts it back; so does any change to the group.
  Nothing is saved. The row lights the zoomed part with the pressed fill. With Reduce Motion, a crossfade.
- **Tiling** (`TileLayout.swift`): two to four panes on a 2×2 grid, halves and quarters, with a line between the
  columns and one between the rows, each dragged on its own and run only where it divides panes. A tab dragged over
  the page: its edges are halves, its corners quarters, anywhere else the half of the pane under the pointer (beside a
  page alone, the left or right half, as always), and a quarter that can't split takes the tab in its place. The drop
  hint shows where it lands, in the split's one style, named for the place ("Open Top Left") on a toast's pill so it
  reads over any page: near the zone's top, or its bottom while the pointer is in its upper half, clear of what hangs
  under the pointer.
- **Windows** (#167): each window has its own tabs, as in Chrome and Safari; pinned tabs and favorites are every
  window's. A tab dragged out of the sidebar follows the drag-and-drop model: over another window's sidebar that
  list makes room where it lands, its row faint in the room. Let go there, or over that window's page, and it moves in,
  on screen; let go outside Kavoom and it becomes a window of its own (with ⌥, Kavoom Mini). The page moves as it is,
  never reloaded, a split or tile group whole. A window a move leaves with no tabs closes, unless it's the only one,
  and one ⌘Z in the window they went to sends them back. A private window keeps its tabs to itself.
  With Settings › Tabs › Windows share a space’s tabs on (#162), every everyday window lists the same tabs instead, as
  in Arc, each with its own space and tab on screen. A page is on screen in one window at a time: another window on it
  shows the card's own ground, "Shown in another window" and Show Here (the
  surface's one prominent pill). Moving a tab to another window then only shows it there, and closing a window closes
  none of its tabs.
- **Page**: the opaque card the web page sits in, `Radius.card`, concentric with the window. Beside the sidebar and
  meeting the window's edges it meets the frame cleanly: all four corners at the window's radius as macOS draws it
  (`PageCardView.attachedRadius`, `Radius.attached` where it can't be read), square in full screen, where the window
  has no corners, no outline, no shadow.
- **Chat beside the page** (`AIChatPanelView`, ⌘E, Settings › AI Features › Chat about pages): a second pane on the
  side away from the sidebar (on the left when the sidebar is on the right), `Metric.cardInset` from the page, shaped
  and filled like it (`Color.cardBackground`, `panelEdge`, `Radius.card`), 380 wide to start (`Metric.chatPanelWidth`),
  its edge by the page dragged between 300 and 600 and kept. An extension's side panel docks in the same place; one
  shows at a time, the chat in front. Under the bar above the page it reaches up to the bar's top as the page's card
  does, and the bar ends where it starts, so the bar's ground (the page's color) runs across the page alone; its
  header is then the bar's row, the title on the address's line (with the sidebar on the right, the traffic lights
  sit at its leading end). Header 40 tall on its own: "Chat" in body semibold, then New Chat (only once there's a conversation) and close, both compact (the model is in the composer, below). Open
  or closed per tab (a split's pages share it): another tab shows its own as it left it, simply there, no motion;
  a switch between spaces where it's open on one side and not the other changes the layout as a split's does: the
  swipe shows the next space's pages at their own width and the chat coming in or going off as far as the fingers
  have come; they land at that width (drawn ahead at it, laid out for the chat from the start, never at the other one
  for a frame) under the panes going off as one, and the chat (itself, fading on the render server, nothing drawn
  again for it) and what ends the bar above the page (the address's buttons, its pinned extensions, a page's tools) go
  off where they were and come in where they land on the panes' fade; nothing changes width after the landing. What
  ends the bar does the same whenever it would be otherwise in the next space (other extensions pinned there too),
  going off with the page as far as a swipe has come. The pages either side are drawn ahead again whenever the room the
  chat leaves them changes (docked or floating, its width), and pictured again there if their picture was of another
  shape; any page drawn ahead (the one you've just left, a row under the pointer) is at the width its own chat leaves
  it, never the card's as it is now; a swipe never shows a picture stretched to a shape it wasn't taken at, only the page's color.
  Floating (its header's sidebar button, then a pin to dock it):
  the slid-out sidebar's card on the far side, `floatingSidebarInset` from the window's edges, over the bar and the
  pages with the panel shadow; out on `edgeSlide` when the pointer meets the far edge (a strip the frame's width,
  below the bar), back on `edgeTuck` once it leaves (`SidebarEdgeReveal`'s rules), held out while you type in it.
  Pictures in a reply are tiles 112 square, `Radius.tile`, the picture filling them, the site small in white along
  their foot over a shade; tables are a card of hairline cells (`Radius.group` continuous corners, a hairline all round) with the head on `fieldFill` in its semibold. While a tool works,
  the reply's tertiary line says what it does ("Searching the web for …"). A question sits at the trailing side on
  `fieldFill` in `Radius.row`, as wide as its words (at most 85%), the pages it carried a small tertiary line over it;
  a reply is plain selectable text across the pane (`AIReplyText`: headings in heading and row semibold, lists with
  hanging bullets, code in SF Mono a point smaller, links in the space's accent and only web links), how it ended in
  a tertiary line under it, Try Again for one that failed or was declined. Empty: one quiet line and three `.quiet`
  suggestions; not connected: one line and Open Settings. The composer is a card of Liquid Glass (`ComposerCard`,
  2026-12-08: `NSGlassEffectView` `.regular` tinted with the panel's own color so it has no gray body and only the
  glass's rim shows, radius 28 (the glass draws circular corners whatever `cornerCurve` says); a filled field with a
  hairline under Reduce Transparency or Increase Contrast) with the text in its upper part and a row under it: + (`.plain` circle: a menu to
  Add Picture… from a file and to take the page in or out), the model in a capsule dropdown (the service's models; this
  chat's own choice, Settings' being the default new chats start with), then the `.plain` microphone and the
  send (a lens of Liquid Glass tinted with the space's accent, `PillButton.Style.glass`; the solid `.prominent` without
  glass; a `.plain` stop while a reply comes) at its end, all 28 tall, 8 in from the card's edges. The
  field (`MultilineField`, bare: no fill or ring, text insets 12 and 10) lies over the whole card with `bottomReserve`
  for the row, so the card grows with the text to six lines and a click on its empty part focuses it; typing coming
  to it runs the address field's beam once along the card's foot, no bigger than the capsule's
  (`LoadingGlow.beamReferenceMax`). Return sends and ⇧Return breaks the line, Esc goes back to the page; above the
  card the page that goes with the next question (a compact × keeps it out, Add Page brings
  it back) and the quoted selection. In a split or tile group every page of it goes, the one you're in first, named on
  that one line ("3 pages: Swing bowling, Test cricket and Cricket ball", without the site's name they share); the ×
  keeps them all out, Add Pages brings them back. Motion: it comes in from the window's edge as the page gives it room, on
  `edgeSlide` (and back on `edgeTuck`), the page's edge moving at widths WebKit has drawn (`FrameTween.followsPage`),
  the chat keeping to it; it crosses with the pages when the sidebar changes sides.
- **Reader** (`Reader.swift`): the article on the page card, scripts off, crossfading in and out in `crossfade`. One
  column of 34em (the text's own size, so about 70 characters a line; Narrow 29em, Wide 40em), and everything in it
  on that column's left edge: the header (the site's icon and name at 14pt, the title in the body face at 2.1em,
  bold, balanced, then the author and the day it was published if the page says), generous space, no rule, then the
  text. New York at 20px with 1.6 leading by default (SF as Sans); Chinese, Japanese and Korean in PingFang, Hiragino
  Sans or Apple SD Gothic Neo at 1.8 in either face, never italic. Pictures at their own size or the column's,
  never larger; captions 14pt in the soft ink under them. Links in the text's color with a quiet underline, the link
  color on hover; quotes behind a 2pt rule; code and tables scroll sideways. Light (warm off-white), Sepia, Dark
  (`Color.surface` at night) and Auto, from `Reader.Palette`. Its one control, Aa, sits on the article's paper at
  the top right, there at the top and when you scroll back up, away while you read on; its panel holds size, face,
  width and colors. Reader itself comes and goes with the address's Reader button, ⌥⌘R or Esc.
- **A page coming into its card** (`PageCardView.cover`): WebKit is told not to hold the window still until a page
  that comes into it has drawn (`WebKitSetup`, `_waitsForPaintAfterViewDidMoveToWindow`): a heavy page put away a
  while took a quarter of a second, and every animation in the window stopped meanwhile, so switching spaces froze and
  then jumped. The page stays out of sight instead until WebKit has shown it drawn, at most a second, over what's
  under it: the switch's picture of it (kept past the switch's landing), or with no switch the page it replaces; then
  it fades in over that in `state`.
- **A tab back from sleep** (`Tab.isWaking`, `PageCardView.cover`): it seems never to have gone. Its picture, as you
  left it, stands in the card while its page loads, is put back where you were and has filled in what it fetches
  (`PageState.settled`: nothing new for a quarter second), at most 2.5 seconds; then the page fades in over it in
  `state`. Nothing is put over the picture meanwhile (no dimming, no word that it's waking): it simply stands in. A
  click on the picture only shows the page, which isn't yet where the picture shows it; a scroll begun on it or
  typing goes on to it (the rest of the swipe that brought it, and its momentum, don't count). Where you're about to go, the page starts loading ahead (`Tab.wakeAhead`): the pointer resting 0.2 s on its
  row in the sidebar, or its card chosen in the ⌃Tab switcher. One woken so that you never came to sleeps again on
  the next pass a minute on, its picture unchanged. Measured on a tab left asleep: a white page and the page building
  for 0.4 s (Wikipedia), 1.1 s (GitHub) and 1.6 s (YouTube) became the picture and one fade.
- **A tab held still** (`Tab.freeze`, `TabSleep.freezers`): between running and asleep. Out of sight ten seconds with
  nothing going on (no sound, call or floating video, no notifications from its site, no load or request under way, so
  a message being sent or a draft being saved finishes first; not the tab before this one, kept drawn ahead; not a
  favorite, a pinned page or a site kept awake, which you expect to stay current), its page is held still: its scripts, timers
  and animations stop where they are. It saves processor time, not memory: a busy page went from 47% of a core to
  under 2%, and only 12 to 17 MB more than a page out of sight gives back anyway.
  Nothing marks it in the sidebar, as nothing about it is lost: resting on its row or its ⌃Tab card lets it go on and
  draws it ahead, chosen it goes on at once as it was, with no reload and no picture standing in, and it still sleeps
  when Settings › Tabs says, as any tab does. WebKit (`_suspendPage:`, not public
  API) raises an exception on nearly every call to a page it holds still, so the tab has no web view meanwhile, as
  one asleep hasn't, and whatever still holds the web view itself lets the page go on before calling it
  (`BrowserWebView.goesOn`). A page let go on gets a `pageshow` and a brief `visibilitychange`, so it's done only as
  it's wanted.
- **A live tab you're about to go to** (`PageWarmer`, `PageCardView.warm`): drawn ahead, as Firefox warms a tab you
  point at. Out of the window WebKit doesn't draw a page, so one that changed while away (a feed, a chat) paints whole
  after the click, and the page you were on stands still meanwhile. Its holder goes into the window early, in a hidden
  room under the card's page: WebKit draws it there as it is now, and the page stays hidden to itself (no
  `visibilitychange`, no animation frames). Never stacked under the page instead, or at alpha 0: WebKit counts that
  as seen. The pointer resting 0.08 s on its row, on the close button of the tab you're in (for the tab that comes
  forward), its card chosen in the ⌃Tab switcher; at most three at once, each let go 2 s after you've moved on.
  The tab you were on before stays drawn ahead whatever the pointer does (`PageWarmer.keep`), taken a moment after
  the switch once the page that came has drawn over it: ⌃Tab's first card, and where a keyboard switch most often
  goes, with no resting pointer to draw it ahead. It costs the drawn page's memory (about 60 MB at 1100×760) and
  next to no processor time, its scripts throttled as any hidden page's.
  Measured on a heavy page changing as it waited: 45–120 ms from the switch to its first frame became 6–18 ms.
- **A space's list in the sidebar** (`SidebarView.trade`, `keptLists`): built once, then kept. A switch never builds
  one: the list that brought the space in (the pane's, built ahead) becomes the list, scroll view and all, and the
  one left goes in the pane on the other side; a space's list out of sight stays as it was, and coming back it's
  only brought up to date. A list with many pinned tabs took tens of milliseconds to build, two or three of them a
  switch, so switching and swiping between such spaces stuttered. Nothing moves between scroll views: moving a list
  out of one takes each row out of the window and back, as slow as building it. Every space's list is built ahead
  (`prepareLists`): two seconds after the window shows a space, and after each switch, one list at a time, the spaces
  either side first, then the rest nearest first, each only once nothing has been typed, clicked or scrolled for half
  a second, so a first visit after launch finds its list made and no build lands on a key or a scroll.
- **Mini player** (`MiniPlayer`): leave a tab while a video you were watching plays and it follows you in a card that
  floats in a panel of its own (`MiniPlayerPanel`, #172), over the window and other apps, on every space and beside a
  full screen window, as Picture in Picture does: one you can hear, or one you started or turned up yourself; never a muted autoplay, a page's moving
  background, a card's preview in a link, or anything on a page that's on its way out to another
  (`MiniPlayerLayout.followed`). The tab's own live page moved in and scaled so only its video shows, never laid out
  again. A third of the page area wide (240 to 480), the video's shape, never over half its height, until you resize
  it by any edge or corner, as a window: the video's shape kept, the opposite edge or corner staying put, from 200
  wide to 80% of the screen, its longer side kept for the next video; `Radius.panel` (the page clipped to it
  with `clipsToBounds`, which a web view's layers obey), the floating layer's hairline and the window's own shadow, first
  12pt into the page area's bottom right. It shows up in its corner as a panel does (`Motion.present` from that corner; a fade with Reduce Motion), never
  travelling from where the video was, and fades as it closes. Leaving the tab by switching spaces, the page goes
  with the switch live, video and all, and the mini player takes it once the switch has landed
  (`PageCardView.afterSwitch`): its own window and WebKit moving the page into it take tens of milliseconds, which
  would hold the switch still as it starts. Going back to the tab, the
  card holds still on its last picture and fades in its corner, while the video plays on in its page: the page is
  made whole and scrolled back before it moves (sent ahead, so it's done by its first drawing there), and stays out
  of sight until WebKit has shown it drawn there (`PageCardView.cover`), over its picture with the card's
  last frame in the video's place (inside the card's rim: its rounded corners and hairline, a few times bigger there,
  showed as a light border), then fades in over it in `state`, never shown for a moment as the card had it. Swiping
  toward its space, the page goes along from the first step: live in the picture of it coming in, whole and
  scrolled back, its video's part in the video's place there (`PageCardView.hostVideo`), under the page being left
  and its shade as the picture is, so the video plays on in its page as it comes, as it does going the other way;
  the card holds still on what it showed and goes as the page being left does (all of it by half way). Landing, the
  page, drawn already, simply takes its place; called off, it goes back into the card under that still until WebKit
  has drawn it there, and the card comes back in `snap` (`MiniPlayer.followSwipe`). In the card, only the video's player
  (its box not much bigger than the video) and what lies over the video are hidden, never the page around, so coming
  back redraws little: hiding the whole page had YouTube take a third of a second to draw again. Pointing at it brings its
  controls in a quick fade over a 38% dim, deeper at the top and bottom, so white reads over any picture, words in
  it too: the arrow and the site's name at the top left (one button back to the tab), minimize and close at the top
  right, back 15 seconds, play or pause and forward 15 seconds in the middle (36pt, semibold 20 to 24pt white glyphs
  on a soft shadow), and along the bottom, as far in as the top row, Repeat at the left, the speaker at the right and
  a thin time line between them to press or drag (no skipping, time line or Repeat for a live stream). Repeat is the
  video's own loop, on with a white plate under it (`Color.mediaOn`); turned on once the video has ended, it plays
  again from the start. The speaker mutes the tab, as its speaker in the sidebar does, and brings the sound back,
  the video's own too, turned back up to where it was last heard if it was all the way down; its waves fill with the
  volume (one symbol with a variable value, so it never shifts) and it's struck through when nothing is heard.
  Pointed at, it opens upward into a pill (`Motion.snappy`, the hover's wash) with the volume's line rising in it,
  72pt or as tall as there's room for under the top row, to press or drag, heard as it goes; it closes 0.4 seconds
  after the pointer leaves it (`MiniPlayerVolume`). With the card's keyboard, the arrows up and down step it by 10%
  and open it to show where it is, and M mutes. They go 2.5 seconds after the pointer stops. Drag it anywhere on screen, 4pt in from the edges of its usable
  part (clear of the menu bar and the Dock); let go over its window, it glides (`Motion.snappy`) into the page area's
  nearest corner, 12pt in, and keeps to that corner as the window moves and changes; let go anywhere else, into the
  screen's nearest corner, 12pt in, as the Mac's Picture in Picture does, and stays there whatever the window does.
  On a trackpad, two fingers move it as a drag does, going where they go, the pointer carried along as far as the card
  stays on screen but never as it's sent past an edge; the rest of the gesture reaches the card by way of an unseen
  catcher under the pointer (`GestureCatcher`) wherever the card has gone. Held past an edge of the screen it gives way, the stiffer the further, never by half of
  itself, and springs back as it's let go; across an edge another screen shares it goes straight on; past a side with
  no screen beyond that it was already against as it was taken hold of (in its corner will do), all but a 28pt tab may
  go, and no further: it goes out of sight in two moves, to the side and then on, never in one fling from across the
  screen. Every way it's let go, it leaves at the speed it was
  going and eases to a stop with nothing past the end (`MiniPlayerLayout.carried`: a cubic that starts at the fingers'
  speed, within `large`, never a spring's kick from that speed to far faster); the panel isn't a layer the render
  server can move, so it's moved a frame at a time on the display's own clock, and taking hold of it again (pointer,
  fingers or a pinch) takes it from where it is on screen. Let go on the move, it carries on a step and stops in
  `state`; thrown, the fingers still going as they lift (450pt a second or faster, or 250 after carrying it 120pt or
  more that way, however short or long the swipe: placing it, they slow almost to a stop first;
  `MiniPlayerLayout.isThrow`), it flies on into a corner of the screen, 12pt in, the way it went on
  each axis it went along (mostly sideways, it keeps to its top or bottom), and keeps to that corner, while the
  momentum the trackpad sends after the lift lands on that catcher rather than scrolling what the card uncovered.
  Going away from where it lands (pushed down past the screen's bottom, its corner above), it starts from still
  rather than carrying on off the screen. A pinch resizes it about the point under the pointer, giving way past its smallest and largest
  and coming back to them as it's let go, its size kept as an edge's resize is. AppKit sends a pinch only to the key
  window of the app in front, so every pinch Kavoom gets is looked at first and one on the card is the card's, key or
  not; with Kavoom behind another app none reaches Kavoom at all, and two fingers spreading or closing over the card are read
  off the trackpad itself (MultitouchSupport, `TrackpadTouches`), only while it shows and Kavoom isn't in front. All the
  scrolls its panel gets are the card's (`MiniPlayerPanel.sendEvent`): macOS sends the rest of a two-finger move at
  where the pointer was before the card carried it on, off the card by then, where AppKit dropped the fingers' lift;
  the momentum after a lift counts as one too, and a quarter second without a word from the fingers. Let go a quarter of its width or more
  past a side of the screen with no screen beyond and no Dock, counting where a sideways flick would carry it in a
  quarter of a second (so a light flick at the side it's beside will do), it tucks away there as an iPhone's Picture
  in Picture does: only the tab stays, a handle of Liquid Glass over its edge of the video (`NSGlassEffectView`, its
  rounded side catching the light, wider than the tab off the screen so no other side shows; before macOS 26 the
  `hudWindow` material with a light gray through it; a step brighter under the pointer; solid with Reduce
  Transparency) with a white chevron pointing back in. The glass can't fade, so it's there at once as the card slides
  off and gone at once as it's taken back out; the chevron comes in `entering`; no controls, no resize; the video plays on. A click on
  the tab (VoiceOver's Show Video), or the least pull or flick back in (12pt, or 200pt a second), brings it back out
  against that side, however hard it was flicked; pulled on until less than a quarter of it is past, it's let go as
  any drag is. Not kept: the next video comes out against that side. With Reduce Motion it's simply put where it
  goes, the tab still fading.
  Let go with ⌘ held, it stays where it's let go, settling a margin in only within 16pt of an edge, and keeps its
  distance from the screen's nearest corner. Pointed at, it takes the keyboard (and the trackpad's gestures) at once,
  without bringing Kavoom in front of the app you're in, and gives it back as the pointer leaves: to Kavoom's window it was
  in, or to the app in front; clicked, it keeps it: Space plays or pauses, Esc and ⌘W close it. Double-click it, or its arrow or site name, to go back to the
  tab, in its own space, its window coming forward. Minimize makes it a pill in the card's corner, `Radius.tile`, on
  `panelBackground`: the video live in a 54 by 32 thumbnail, the tab's title, play or pause, and expand; a click
  brings the card back there. The video plays on all the while. (Not the sidebar's Now Playing row: that shows only
  for a tab you can hear, and a silent video plays on too.)
- **Mini player when you leave** (`AutoPictureInPicture`, #238): off unless Settings › Tabs › Show a mini player when
  you leave Kavoom is on. Leave Kavoom for another app or desktop while the tab you're on (the focused half of a split,
  a private window's) plays a video you were watching, with sound and in view, and the video moves into the window's
  mini player (`MiniPlayer.takeOnLeaving`), never macOS's Picture in Picture. Only a real switch: Kavoom stays in the
  background for 0.8 s with an app of yours in front (not Spotlight, a menu bar item, a system prompt, Kavoom itself
  or one of its web apps). Back in front of that tab, it goes back in its page; back on another tab or window, it
  plays on until you go to its tab. Picture in Picture or full screen you started, a mini player already showing, a
  video the page won't let float (`disablePictureInPicture`), and Kavoom Mini's page are left alone.
- **Full screen in the page** (`PageFullScreen`, #168): with Settings › Tabs › Full screen videos fill set to The Page,
  or a site's own Full screen fills the page row in its controls, a page's full screen (a player's button, its key)
  fills the page card, or its pane in a split, in black, the window's chrome as it was. No bar, no note: the player's
  own controls say it's in full screen, and Esc, in the page or anywhere in the window, leaves it.
- **The bar of a one-page window** (`PageBar`, Kavoom Mini and installed apps): the page's own color, as a web app's
  title bar is in Chrome and Safari, the page under it edge to edge so the two read as one surface. The color is the
  site's theme color (WebKit picks its light or dark one), an installed app's manifest `theme_color` after it, each
  only on the page's side of light and dark, else the page's own background; the plain card ground until the page
  says. No space color or grain on it. Its ink is light or dark by contrast (`PageBar.inkAppearance`), its
  controls take the neutral fills (`isOnPage`), and a 1px hairline marks its foot only when the page under it is
  within `PageBar.hairlineContrast` of it. Kavoom Mini's strip: back, forward and reload after the traffic lights, then
  the address as the bar above a browser window's page has it, the same view at a split pane's strip's size
  (`PaneAddressView`, 22pt): the site alone, named as that bar names it, plain text at the leading end across the
  room from reload to Keep on Top, `TopBarView.fieldInset` from both, that turns a field under the pointer with Site
  Controls at its end; a click edits it in place, a right-click opens Site Controls, a middle-click closes the window,
  and a drag from it moves the window, as the strip is the window's only title bar (a `TitleBandGuard` under it keeps
  the window server from taking the press, so the release never edits it after a move). Then Keep on Top, Copy
  Link and Open in at its end. Narrow, Open in's shortcut gives way first, so the address keeps Site Controls at its
  end; then Site Controls steps out to a button of its own before Keep on Top; then the address steps aside. Open in
  alone names the space the page goes to, the one you were in as it opened. It is a split pill: its round right end, after
  a hairline, is a chevron of its own (`MiniOpenArrow`) whose menu, the spaces with the named one checked, opens the
  page straight in any of them; a press held on the words opens it too, and its end takes a wash a step deeper than
  the pill under the pointer or with its menu open. The menu lists the spaces in the sidebar's order, a profile's
  name over its spaces only where the space switcher would say it (`ProfileDirectory.shownName`), never over a space
  alone on a profile called what it is.
- **A site installed as an app** (`WebAppWindowController`, #165): that bar, `Metric.miniStripHeight` tall: the
  traffic lights, back, forward and reload in `Tokens.Pane` sizes on the lights' center line, and the app's name in
  the middle in the window title's font (`titleBarFont`), dimmed while the window isn't key (the host instead, on
  another site it went to for a sign-in). No sidebar, no address. Show Toolbar off (its View menu, the bar's
  right-click, Settings › General › Installed Apps), the page fills the window with the traffic lights over it in a
  title bar's place (`Metric.webAppTitleBarHeight`), which still moves the window around them and in an 8pt band
  across the top (`Metric.webAppDragBand`), leaving the page's own controls under it alone. While its window is
  key the menu bar is the app's own (`WebAppMenuBar`): Hide and Quit name it and act on it alone, and there's no
  New Tab or other browser item. It opens at `Metric.webAppWindowSize` and keeps its own frame.
  The install sheet is a `FormSheet`: the icon at 72pt over the name field, Install as its one prominent button. The
  icon is the site's own picture filling the Mac's rounded square (824 of 1024, with the system's soft shadow), a
  shape of its own on white with room around it, or the name's first letter on the site's color.
- **Empty states** (`Tokens.EmptyState`, the same in HTML through `PageStyle`): the mark 64pt wide at 8%, 16pt
  to a quiet line no wider than 360, 24pt to an optional action. History, Passwords and the error page share it.
- **A space with no page open** (`EmptyPage`): the page card stays, in the space's wash (`Theme.wash`, the sidebar's
  color a few steps lighter by day, deep and calm at night), with the wordmark engraved in its middle. White, grays,
  black and private windows keep the plain card. A picture chosen in the space's editor (Background) fills the card
  instead, aspect fill and centered, read only while the page is empty; on it the wordmark is laid on in white with
  one soft shadow (`Color.markOnPicture`), since an engraving can't read over every picture. Wash, picture and
  wordmark are one page, and a switch between spaces treats it as one: it goes off the next space's page, or is
  there whole under the page you leave, as a page is; the wordmark never shows on its own over another page.
- **Built-in pages** (History, Settings, Passwords): one plain `Color.surface` (the column of places in Passwords in a
  light tint of their window's space, `Brand.Theme.for(view).wash`), `PageTitleView` (wordmark, hairline, title) at
  the top left, `PageHeader` with search and actions at the right, `ListItem` for a column of places, quiet rows.
- **Settings** are no tab: ⌘, (or kavoom://settings) puts their sections in the sidebar in place of the space's rows, as
  the sidebar's own rows (its size, its card on the chosen one, its section labels), "Settings" where the space's
  name is, and the chosen section on one card over the pages and the bar above them, whatever panes are under it.
  The sections slide in as the next space's rows do, a whole width from the right as the space's go off to the left
  (the space switch's curve), and the chosen section changes in depth (`settingsDepth`): the card's
  ground comes over the page and Settings settle down onto it; with Reduce Motion they only fade. In: the gear at
  the bottom bar's start, or ⌘,. Out again: Esc, the back arrow in the gear's place, two fingers back over the
  sidebar, ⌘W or ⌘[, or any
  page coming forward (a tab, ⌘T, a link from another app, another space). The sidebar keeps its own ways with them
  in it: docked, hidden or sliding out, ⌘S as ever; hidden, it slides out as they open and stays out while they
  show, the section laid out beside it. They never jump as the sidebar moves: they slide with the pages as it docks
  or goes, what's on them keeps to its edge as it slides out over them or docks from there, and going, they fade
  where they were while it tucks away. The bar above the page names them, and the card joins it as a page's does; in split view, whose strips
  are up in the bar, the card covers the bar too.
- **Floating panel** (`FloatingPanelView`): the window's frame color, as the space lays it under the sidebar
  (`Brand.Theme.panel`, `frame`), over the popover material, so a panel opened from the sidebar is the sidebar's color;
  graphite in a private window. Windows outside a space: near white by day and a deep gray at night, leaning just
  perceptibly toward the hue.
  Panel radius, a crisp hairline edge, one soft small shadow, 12pt padding, `CardRow`-style rows inset 4pt. It grows
  out of what opened it. Command bar, space and profile editors, icon picker, site panel, find, downloads, previews,
  Peek, and the Control-Tab switcher, which centers on the page beside the sidebar.
- **Space editor** (`SpaceEditorPanel`, `SpaceLookEditor`): the space's name, then one row of swatches: Default (the
  colors it was made with), six presets in light and deep pairs, Background (the empty page's picture, a dashed slot
  until there is one, then its thumbnail with a × on hover) and Custom, ringed when the colors are none of the
  others, which unfolds the wheel and Shade. Under them Effects, folded under a disclosure (`DisclosureRow`): a
  second color and its direction, See-through, Grain. Effects opens by itself when the space uses any of them. Last,
  under a hairline, Profile: a dropdown of the profiles, with New Profile at its end (a profile of the space's own,
  named after it and following its name while you type it, in one step with no sheet); its tooltip says spaces on
  the same profile share sign-ins, history and extensions. The
  same editor opens for a new space, wherever it's made (the sidebar, the menus, the command bar, Settings ›
  Spaces), so the choice is there from the start. With one profile nothing else names profiles; with more, the
  space's header, the space switcher's rows and the top of a space's menu show its profile's name, quiet, unless
  it's the space's own name.
- **Profile editor** (`ProfileEditorPanel`): the same popover, dropping from a profile's Edit… in Settings ›
  Profiles as a space's drops from its own in Settings › Spaces: the name, the profile's tile where a space shows
  its icon, then the space editor's swatches without Effects, its picture in the Background swatch's place. Kept as
  you go; Return, Esc or a click outside closes it, and one ⌘Z puts back what it changed. New Profile makes one at
  once, called by its number, and opens it there with that name selected; under a hairline it then chooses which
  extensions the profile starts with, when another has any. Esc before anything's changed takes it away again.
- **Menu** (`MenuPanel`): Kavoom draws its own; only right-click menus are the system's, except the sidebar's empty
  space, whose menu is the +'s. The floating panel's
  surface and its one shadow, `Radius.panel`, a hairline `panelEdge`. `body` items
  `Metric.controlHeight` tall with `Radius.row`, inset 4pt; every item has its picture slot, a neutral globe where a
  site's icon is missing; the chosen item has a check at its trailing end in the window's accent. An item's shortcut,
  as the menu bar has it now, sits at the trailing end in `textTertiary`, as the Mac's menus set it. The sidebar's +
  opens its menu (New Tab, New Folder, New Space) outside the sidebar, as Downloads opens: `Space.x2` off its edge,
  over the page, its top level with the +, growing from that side; a right-click on the
  sidebar's empty space opens the same items, with Edit Space…, under the pointer. Keys: Up and Down,
  Home and End, Return or Space to choose, Esc or Tab to close, typing to jump to a name. VoiceOver reads it as a menu
  of menu items and speaks the item the keys reach. A click outside closes it and goes no further. Panels under it
  leave Esc and that click to it (`MenuPanel.current`). The HTML pages' `.menu` matches it.
- **Dropdown** (`DropdownButton`): a choice from a list. The secondary look with `Radius.row` corners, the current
  choice with its picture, and the up-down chevron. Its menu opens with the chosen item right over the button and
  its text lined up with the button's, as macOS places it; below the button when there's no room, scrolled when the
  list is taller than the window. Press and drag to an item to choose in one movement. With the keyboard, Space,
  Return, Up or Down opens it. VoiceOver: a pop-up button whose value is the choice. `actions` are items after a
  separator that do something and choose nothing ("New Profile"). A choice of profile is filled by
  `ProfileChoice`, each profile with its tile, wherever one is asked for. `showsPictureOnly` leaves only the
  choice's picture where there's no room for its name (Settings' profile menu beside the search on a narrow
  page); the name is then its tooltip and its VoiceOver value.
- **Card**: the chosen thing in a list (`applyRowStyle`, `GlassTile` when selected).
- **Row** (`CardRow`): icon, title, quiet trailing detail; states above.
- **A row's delete** (`RowDelete`): the compact trash, 8pt before the row's last control, shown while the row is
  pointed at or has keyboard focus, and always with VoiceOver on. Hidden, it keeps its room, so nothing moves.
- **Tile** (`GlassTile`): soft glass, `Radius.tile`; a fine darker edge (`openEdge`) when its page is open.
- **Pill button** (`PillButton`): capsule, `.plain` on `fieldFill`, `.quiet` fill on hover only, `.prominent` in
  the accent, one per surface; `isDestructive` for what can't be undone. `PrimaryButton` and `TextButton` remain
  in Settings and a few panels until rebuilt.
- **Dialog** (`Tokens.Dialog`): `DialogHeader` (a picture, the question in the heading's weight, a quiet line under
  it), the explaining text, then `DialogButtons` (the answers at the trailing end, the main one last and filled; a
  quiet choice alone at the leading end). Confirmations, page dialogs, extension and save-password prompts use it.
  A form (`FormSheet`) is the same dialog with rows between the text and the buttons: a field, or a control after
  its label, the labels sharing a column. For what needs more than yes or no: a site to add, or a profile's name
  typed to remove it. Return confirms once it can be, never what's destructive; Tab stays within it.
- **Buttons** (`ButtonLook`, `applyButtonLook`), capsules `Metric.controlHeight` (28) tall, `Font.control()`:
  - Secondary (`PillButton` `.plain`, `TextButton.form`): `controlFill` (white; a lighter step of the surface in
    dark mode), a hairline `controlEdge` and a faint `controlShadow` (1.5pt, 0.5 down). A symbol may lead the title.
  - Primary (`PillButton` `.prominent`, `PrimaryButton`): the one thing to do on a surface, a pill filled with the
    space's accent (`Brand.Theme.accent`) and its `onAccent` text, a step lighter under the pointer and deeper
    pressed, as a switch that's on; red only for what can't be undone. `Color.primaryFill` (dark, light at night) is
    left only for the plain `ButtonLook.primary` with no tint.
  - Quiet (`.quiet`): no fill until the pointer is over it.
  `PrimaryButton` and `TextButton` draw the same looks for the forms that still use them; new code uses `PillButton`.
- **Switch** (`Toggle`): the Mac's own switch as macOS 26 draws it (Liquid Glass), measured on the compact
  `NSSwitch`: a flat capsule track, 38 by 20, and a white pill of a knob, 21 by 16. Off, the track is a faint tint of
  its ground (`Switch.track`); on, the knob slides right and the track fills with the space's accent, where the
  Mac's takes the system accent: so on reads at a glance in every space. Held, the knob swells 4pt each way into a
  lens of glass (`NSGlassEffectView`, `.regular`, untinted, as the address bar's capsule) over the track, slides as glass (300ms, eased out) and settles
  back to white where it lands (160ms). Reduce Motion: the knob jumps, the color fades. Before macOS 26 there's no
  glass: the held knob stretches 4pt toward where it would go.
- **Field** (`FilledField`): soft fill, accent ring while typing; `.isPill` for a field on its own in a panel;
  `.isOutlined` for the page look, white with a hairline and a faint shadow like the buttons beside it, which a
  page's header gives its search; `FilledField.search` with the magnifying glass.

## Materials

For brand moments (onboarding, Import, About) only, never for the browser's everyday chrome, which stays plain and
calm: things drawn as objects under one light straight above. `Materials.swift` holds them; every value is in `Tokens.Material`.

- **Light**: highlights on top edges, shadows straight down, tinted with the navy (`Material.shadowInk`), deeper in
  dark mode (`darkShadowGain`). Every lifted thing has two shadows, a tight contact one and a soft ambient one
  (`CastShadow`, from a path, so they cost nothing to move).
- **`SkyBackdrop`**: the world they stand in. Kavoom's own colors as a sky (pale ribbon blue by day, deep navy by
  night), a few soft drifting fields (`Atmosphere`), grain, and a pool of light from above. `tint` leans it toward
  the space in front. Never stock gradients.
- **`GlassSurface`**: the one panel. Liquid Glass (frost before macOS 26) under a wash brighter at the top, a glow
  inside the edge, a specular rim on the top edge with a faint catch light on the bottom, grain, and a hot spot that
  leans toward `light` (the pointer). `Radius`: `Material.heroRadius`. One per screen; nothing nests in it but
  controls.
- **`RaisedTile`** (and `RaisedTileLayers` for a 3D scene): the app-icon object. Continuous corners at
  `tileCorner` of its side, a porcelain or colored body, a bevel (light top edge, darker bottom one), a hairline, a
  hot spot that slides toward the pointer. A site's own square icon fills the face (`fillsFace`). Hover lifts it
  `tileLift` and grows its shadow; it turns up to `Material.tilt` degrees toward the pointer.
- **`TactileButton`**: a capsule `controlHeight` tall, or `largeControlHeight` with `largeText` for a brand
  moment's one big action. `.primary` is glossy in the deep accent (in dark mode too) with white text and a shadow
  of its own color, one per surface; `.secondary` is porcelain; `.link` is words in the accent, underlined under the
  pointer, for the quieter way on under a primary. Hover rises `lift`; pressed it sinks `sink`, shrinks to
  `pressScale`, its gradient turns over and its shadow tightens.
- **`TactileToggle`**: a glassy knob on its own shadows in a recessed track; the accent fills the track when on.
  With a title, the whole row is the control. Pressed, the knob stretches toward where it's going.
- **`RecessedField`**: set into the surface: darker under the top lip, an inner shadow, the lower lip catching
  light. Typing, the accent rings it with a soft glow.
- **`EmbossedWordmark`**: the mark as an object: solid navy with a fine top light by day, the ribbon's
  pale blue, beveled, by night; a glint follows the pointer only while it's over the mark.
- **A brand moment's words**: the wordmark, one headline (`Material.headline`, semibold) saying plainly what Kavoom
  is, one quiet line (`largeText`, `textSecondary`), then the one big action.
- **Recipes**: `MaterialShape.rounded` (continuous corners as a path), `GradientStroke` (rims, bevels, lips),
  `InnerShadow` (recesses), `MaterialMotion` (the ease-out, poses, tilt), `OcclusionPause`.

Motion: the material ease-out (`Motion.easeOut`), no bounce, interruptible (each change starts where the last got
to). A material object's hover moves (`settle`, 0.2) rather than appearing at once, because a thing is moving, not a
fill changing; pressing in is quicker (`pressIn`). Turning toward the pointer is slower (`follow`), for weight.
From the keyboard everything is instant; with Reduce Motion nothing drifts, tilts or lifts. Drift pauses while the
window is out of sight. Text stays on the wash or a solid surface, at AA contrast; effects never sit under it.

## Words

US English. No em dashes, no "A · B · C" lines, no filler. Labels say what a thing is; nothing explains itself.

## Floating panels

The floating panels (Downloads, Site Controls, the address bar opened over the page) speak the sidebar's language:

- **One sheet, no boxes inside.** A panel is a single calm sheet of the space's own color family (a lighter step of
  the frame by day, a deeper one by night), with one hairline edge and the one panel shadow. No tiles, no grouped
  cards, no outlined buttons inside it.
- **Type does the structure.** A large light title in the space's ink, like the sidebar's space name ("Downloads",
  "example.com"), then plain rows. Secondary words are small and quiet. Normal case throughout; a space's name shows
  as you typed it.
- **Actions are a row of thin line glyphs with small labels under them**, set on a grid (share, copy link, screenshot), not three big rounded buttons.
- **Settings for the site are plain rows** with the slide switch at the end, separated by space, not by a card.
- **One accent:** only what's on or chosen (a switch that's on, the main button) takes the space's accent.
- **Empty states are one quiet line**, never a big icon and sentence ("Nothing downloaded yet").
- **Beside the sidebar, never over it.** Downloads opens as a space's editor does: 300pt wide, right of the sidebar
  (left of one on the right), over the page, rising from its button at the sidebar's foot, its foot by the button's,
  so it hides none of the tabs.
- **A file that's gone swipes off the list** as a row in an iOS list does: two fingers to the left bring out Delete
  (a red capsule, the trash and the word in white) from behind the row, following them; let go past half of it and
  it stays out, past 60% of the row and the row goes. A click on the row or anywhere else puts it back.
- **The address bar over the page** is the same sheet: the address in large light type, suggestions as plain rows
  below, the chosen row a soft wash, no dark slab.
- **Toasts** are plain panels in their space's look, as the menus are: solid in a solid space, and in a see-through
  one the panels' glass at its See-through and Tint (solid with Reduce Transparency or Increase Contrast).
  A translated page's says only the language it's in now ("Translated
  to English") with Show Original, for 3s, once its first words are in it.

One box is left: Site Controls' Dark page choice is still a dropdown.

## The voice

Kavoom speaks in one type style: SF Pro Light, tracked in by 2.3% of its size, in normal case. It's what makes the app
feel like itself, so it's used only where the app is naming something: a space's name set large (26), a page's title (26), a
panel's title (Downloads, 26), the welcome (`Welcome.titleSize`), and in its own case the address bar's text (22 for a
new tab, the sidebar's size over the address). Everything else is SF Pro Regular in normal case.

Always set it through `Tokens.Font.voice(_:)` and `Tokens.Font.voiceText(_:)`, and `letter-spacing: -0.023em` on the
HTML pages, so its weight, tracking and case never drift between screens. Never in bold, never in caps, never for
body text or controls.
