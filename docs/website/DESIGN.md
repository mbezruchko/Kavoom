---
name: Kavoom website
description: The public marketing page for Kavoom, set inside the app icon's own world by daylight or at night, a flat coral dome rising over a pale mint field, and below it Kavoom showing itself.
colors:
  field: "#F4FAEF"
  ground: "#E6F1DE"
  hi: "#12301F"
  ink: "#12301F"
  ink-2: "#3E5C4A"
  ink-3: "#587262"
  coral: "#F0506A"
  coral-hover: "#F4627A"
  coral-deep: "#D9546A"
  on-coral: "#1A0A0E"
  ink-hover: "#1E4630"
  mint: "#E2F3D6"
  rind: "#3FA66F"
  paper: "#FFFFFF"
  line: "rgba(31, 84, 55, 0.14)"
  line-strong: "rgba(31, 84, 55, 0.3)"
typography:
  display:
    fontFamily: "Bricolage Grotesque, ui-sans-serif, system-ui, sans-serif"
    fontSize: "clamp(40px, 5vw, 72px)"
    fontWeight: 700
    lineHeight: 0.98
    letterSpacing: "-0.035em"
  display-close:
    fontFamily: "Bricolage Grotesque, ui-sans-serif, system-ui, sans-serif"
    fontSize: "clamp(40px, 6vw, 84px)"
    fontWeight: 800
    lineHeight: 0.98
    letterSpacing: "-0.04em"
  figure:
    fontFamily: "Bricolage Grotesque, ui-sans-serif, system-ui, sans-serif"
    fontSize: "clamp(96px, 11vw, 152px)"
    fontWeight: 800
    lineHeight: 0.86
    letterSpacing: "-0.045em"
  headline:
    fontFamily: "Bricolage Grotesque, ui-sans-serif, system-ui, sans-serif"
    fontSize: "clamp(38px, 4.8vw, 66px)"
    fontWeight: 700
    lineHeight: 1
    letterSpacing: "-0.035em"
  band-line:
    fontFamily: "Bricolage Grotesque, ui-sans-serif, system-ui, sans-serif"
    fontSize: "clamp(18px, 1.4vw, 20px)"
    fontWeight: 400
    lineHeight: 1.6
  title:
    fontFamily: "Bricolage Grotesque, ui-sans-serif, system-ui, sans-serif"
    fontSize: "20px"
    fontWeight: 600
    lineHeight: 1.3
    letterSpacing: "-0.01em"
  body:
    fontFamily: "Bricolage Grotesque, ui-sans-serif, system-ui, sans-serif"
    fontSize: "17px"
    fontWeight: 400
    lineHeight: 1.6
  lede:
    fontFamily: "Bricolage Grotesque, ui-sans-serif, system-ui, sans-serif"
    fontSize: "clamp(17px, 1.3vw, 19px)"
    fontWeight: 400
    lineHeight: 1.6
  chip:
    fontFamily: "Bricolage Grotesque, ui-sans-serif, system-ui, sans-serif"
    fontSize: "16px"
    fontWeight: 500
    lineHeight: 1
  label:
    fontFamily: "Bricolage Grotesque, ui-sans-serif, system-ui, sans-serif"
    fontSize: "14px"
    fontWeight: 400
    lineHeight: 1.6
  button:
    fontFamily: "Bricolage Grotesque, ui-sans-serif, system-ui, sans-serif"
    fontSize: "17px"
    fontWeight: 600
    lineHeight: 1
rounded:
  key: "6px"
  row: "9px"
  strip: "22px"
  mini: "26px"
  panel: "36px"
  pill: "999px"
spacing:
  gutter: "clamp(20px, 5vw, 72px)"
  max: "1240px"
  band-top: "clamp(96px, 12vw, 168px)"
  panel-pad: "clamp(40px, 6vw, 88px)"
  split-gap: "clamp(32px, 6vw, 96px)"
  fan-gap: "clamp(14px, 2.2vw, 32px)"
  chip-gap: "10px"
components:
  button-primary:
    backgroundColor: "{colors.coral}"
    textColor: "{colors.on-coral}"
    typography: "{typography.button}"
    rounded: "{rounded.pill}"
    padding: "14px 24px 15px 20px"
  button-primary-hover:
    backgroundColor: "{colors.coral-hover}"
    textColor: "{colors.on-coral}"
  button-primary-active:
    backgroundColor: "{colors.coral-deep}"
    textColor: "{colors.on-coral}"
  button-small:
    backgroundColor: "{colors.coral}"
    textColor: "{colors.on-coral}"
    rounded: "{rounded.pill}"
    padding: "9px 16px 10px"
  button-ghost:
    backgroundColor: "transparent"
    textColor: "{colors.hi}"
    rounded: "{rounded.pill}"
    padding: "14px 24px 15px 20px"
  button-ghost-hover:
    backgroundColor: "{colors.paper}"
    textColor: "{colors.hi}"
  button-ink:
    backgroundColor: "{colors.hi}"
    textColor: "{colors.field}"
    rounded: "{rounded.pill}"
    padding: "14px 24px 15px 20px"
  button-ink-hover:
    backgroundColor: "{colors.ink-hover}"
    textColor: "{colors.field}"
  chip:
    backgroundColor: "{colors.paper}"
    textColor: "{colors.hi}"
    typography: "{typography.chip}"
    rounded: "{rounded.pill}"
    padding: "9px 16px 10px"
  chip-big:
    backgroundColor: "{colors.paper}"
    textColor: "{colors.ink-2}"
    rounded: "{rounded.pill}"
    padding: "14px 20px 15px"
  panel:
    rounded: "{rounded.panel}"
    padding: "{spacing.panel-pad}"
  kbd:
    backgroundColor: "{colors.paper}"
    textColor: "{colors.ink}"
    rounded: "{rounded.key}"
    padding: "0.18em 0.42em 0.22em"
  theme-toggle:
    backgroundColor: "transparent"
    textColor: "{colors.ink-2}"
    rounded: "{rounded.pill}"
    size: "36px"
  product-capture:
    width: "1120px"
  space-switch:
    textColor: "{colors.ink-2}"
    rounded: "{rounded.pill}"
    padding: "8px 14px 9px 10px"
  space-switch-selected:
    backgroundColor: "{colors.paper}"
    textColor: "{colors.hi}"
  sidebar-strip:
    backgroundColor: "{colors.paper}"
    rounded: "{rounded.strip}"
  mini-sidebar:
    backgroundColor: "{colors.paper}"
    rounded: "{rounded.mini}"
    width: "380px"
---

# Design System: Kavoom website

This is the design system of the marketing site in `site/` only. The macOS app's own system lives in `Kavoom/Design/DESIGN.md`. Neither file governs the other.

## Overview

**Creative North Star: "Dome at Dawn"**

The page is set inside the app icon, by daylight. The ground is the icon's pale mint band, and the icon's dome (green rind, mint band, coral face) comes up over a horizon behind the hero copy like a sun. At the close the dome fills the width and the final call sits on its coral face. Arc's December 22 shutdown is the sunset the copy refers to, and the dome is Kavoom's sunrise.

The page is light and quiet. One sans face carries everything, words are a deep green, and coral is the one warm voice. Below the hero the page does not explain: it demonstrates. Each section is a band with one short heading and at most one line, and the rest is Kavoom showing itself: chips of what comes over from Arc, a fan of real sidebars, a live sidebar whose folders open by themselves, the same window by day and at night, two captioned captures, and the facts as chips with the full list of connections one click away.

The page persuades with proof: a working window made of real captures, the real import list, the real download size, every connection the app makes, and the source on GitHub. Type is large and confident. Ornament is minimal, and the dome is flat.

**Key Characteristics:**
- A pale mint field (#F4FAEF) with deep green words (#12301F) and coral as the single warm voice.
- One variable grotesque (Bricolage Grotesque) at every level. Display sizes are tightly tracked.
- The flat coral dome is the signature form: hero, close and logo mark. Three bands, each with only a gentle top-to-bottom shade, never glossy.
- Below the hero, every band is one heading and at most one line; the app does the rest of the talking.
- Panels: rounded 36px bands washed in one space's colour, holding a live demonstration.
- The product is shown as itself: captures of Kavoom with public pages open, every control a real button.
- Two things move: the dome, which rises and sets, and Kavoom, which moves as the app does. Things have weight, and no section fades up as it's scrolled to.

## Colors

The palette is the icon's, seen by day: a pale mint ground, deep green ink, a coral dome with a mint band and a green rind. Hue outside that family appears only in the captures, the space dots and the panel washes.

### Primary
- **Dome Coral** (`coral`): The only accent. It is used for primary buttons, the second line of the hero heading, the days-left numeral, the dome's face and text selection. Hover lifts it to **Coral Hover** (`coral-hover`, #F4627A); press settles it to **Dome Coral Deep** (`coral-deep`). The FAQ question hover uses a darker coral text, #B8304A, so it reads on the light ground.
- **Coral Shadow Ink** (`on-coral`): Near-black with a red cast. It is the text on coral: buttons, selection and the closing dome (the fine print there is #3A0C16).

### Secondary
- **Band Mint** (`mint`): The dome's band, in the hero, the close and the logo mark. On the light page it is a form colour, not a text colour.
- **Rind Green** (`rind`): The dome's outer ring, the ghost button's hover border, the selected space button's border, the FAQ chevron and the disclosure's plus sign.

### Neutral
- **Day Field** (`field`): The page ground, the icon's pale band by daylight. It is also the browser `theme-color`, the text on the ink button, and the top bar's blurred ground at 86%.
- **Under-ground** (`ground`): The footer. Below the hero horizon a ground fades from #E4F0DA into the field over 700px.
- **Deep Green** (`hi`, `ink`): Headings, body text, links, the focus ring and the ink button's fill. Hover on the ink button is **Ink Hover** (`ink-hover`, #1E4630).
- **Fern** (`ink-2`): Secondary text: ledes, band lines, captions, nav links, chip descriptions.
- **Lichen** (`ink-3`): Tertiary text: fine print, hints, footer copy, the "Also from" line.
- **Paper** (`paper`): White, for chips, keys, the selected switch and segment, and the backing of sidebar captures.
- **Hairline** (`line`) and **Hairline Strong** (`line-strong`): deep green at 14% and 30%. `line` is for chip outlines, the switch buttons, the segmented control and the top bar's underline. `line-strong` is for the horizon, the ghost button and disclosure borders, and keys.

### The product's colours
The captures carry Kavoom's own colours. The page borrows Kavoom's curated space hues (OKLCH: Rose 355, Peach 45, Sand 80, Sage 140, Mint 172, Sky 240, Lavender 300) in three places only: the space switch dots (`oklch(0.915 0.045 h)`), the names under the fan of sidebars (`oklch(0.86 0.07 h)`), and the panel washes (`oklch(0.955 0.022 h)`: Sky for Folders and groups, Rose for Day and night). The page inside a captured window is the site's own (public pages only).

### Named Rules
**The Icon's Ink Rule.** Page chrome uses only the field, the deep greens, coral, mint and rind. If a colour is not in the icon, it does not appear outside the captures, the space dots and the panel washes.

**The Page Wears It Too Rule.** Space colours live in the captures, in small dots, and in the ground: whole-panel washes at lightness 0.955 and chroma 0.022, one hue per panel, and, stronger (`--worn`, 0.915 and 0.05 by day, 0.31 and 0.055 at night), the ground under the live window, which takes the color of the space it's in, and the ground behind the fan, which takes the one under the pointer once the page stands still. They never colour headings, text or buttons.

**The One Warm Voice Rule.** Coral is the only warm colour and it is kept for action, emphasis and the dome. Never use it for body text.

**The Green Shadow Rule.** Shadows on the light page are a soft deep green (rgba(18, 48, 31, …)), never black. Coral buttons cast a coral-tinted shadow.

## Typography

**Display Font:** Bricolage Grotesque (variable, 200–800, self-hosted woff2 in latin and latin-ext subsets), falling back to ui-sans-serif and system-ui.
**Body Font:** Bricolage Grotesque, same stack.

**Character:** A single grotesque with slightly quirky letterforms does all the work. Weight and negative tracking build the hierarchy: 700–800 for display, 600 for titles, 500 for chips and controls, 400 for text.

### Hierarchy
- **Display** (700, `clamp(40px, 5vw, 72px)`, 0.98, -0.035em, balanced wrap): The hero heading only. Its second line is a coral block span.
- **Display Close** (800, `clamp(40px, 6vw, 84px)`, 0.98, -0.04em, at most 11ch): The closing line, in Coral Shadow Ink on the dome.
- **Figure** (800, `clamp(96px, 11vw, 152px)`, 0.86, -0.045em, coral, tabular figures): Only the days left on Arc, computed live, with a 15px Fern caption under it. One big numeral on the page.
- **Headline** (700, `clamp(38px, 4.8vw, 66px)`, 1, -0.035em, balanced, at most 15ch): One per band.
- **Band line** (400, `clamp(18px, 1.4vw, 20px)`, Fern, at most 44ch, pretty wrap): The one line under a band heading.
- **Title** (600, 20px, -0.01em): FAQ questions. Captions lead with a 600 phrase in Deep Green, then Fern at 17px.
- **Chip** (500, 16px; 17px in big chips, whose lead word is 700 Deep Green).
- **Body** (400, 17px, 1.6; 16px under 720px). **Lede** (`clamp(17px, 1.3vw, 19px)`, 46ch) in the hero.
- **Label** (14–15px, Lichen or Fern): Fine print, hints, nav links (15px), switch and segment labels (500, 15px).

### Named Rules
**The One Face Rule.** Bricolage Grotesque is the site's only typeface. Other type appears only inside the captures, where it is the Mac's and the pages' own.

**The Tight Display Rule.** Tracking tightens as size grows: -0.035em at headline and display size, -0.04em to -0.045em at the close and the figure. Text sizes keep normal tracking.

## Layout

The hero stage is capped at 1240px; horizontal padding is the gutter, `clamp(20px, 5vw, 72px)`. The copy sits left over the field, the dome rises from the horizon rule on the right (at most 720px, or 51vw), and the captured window, up to 1120px wide, overlaps the horizon by 44px so it stands on it.

Below the hero the page is a run of **bands**. A band is 1240px plus two gutters wide, with `clamp(96px, 12vw, 168px)` above it and nothing below (the next band brings its own air). A **panel** is a band laid on a wash: at most 1240px (inside the gutters), 36px corners, `clamp(40px, 6vw, 88px)` padding. Split bands set the heading and the demonstration side by side at 5fr/7fr (reversed 7fr/5fr), with a `clamp(32px, 6vw, 96px)` gap, vertically centred.

The bands, in order:
1. **From Arc**: heading, line and chips on the left; the days-left countdown right-aligned at the bottom right.
2. **Spaces**: heading and line, then a fan of four sidebar captures in four columns, staggered downward (0, 36, 14, 50px), each with its space's name and dot under it.
3. **Folders and groups**: a Sky panel, heading left, a live Work sidebar right (at most 380px).
4. **Day and night**: a Rose panel, the Day/Night capture left, heading and segmented control right.
5. **Split view and the command bar**: two captioned captures side by side (the heading is visually hidden).
6. **Small, native and private**: heading and line, big chips, the connections disclosure.
7. **Free and open**: heading, line and the ghost GitHub button left; four FAQ rows right.
8. **The close**: the full dome, icon, closing line and the ink button, centred.

Breakpoints:
- **1080px:** the top nav hides; the hero dome narrows to 44vw.
- **960px:** split bands, the From Arc grid and the duo become one column (heading first); the countdown aligns left; the fan becomes two columns, every other strip offset 28px; the live sidebar narrows to 320px.
- **720px:** body text 16px; the dome becomes an in-flow block under the hero copy; the window keeps 880px inside a sideways-scrolling strip; the close is 600px tall with the dome at 185vw.

## Elevation & Depth

The page itself is flat. Depth comes from tonal light: a coral radial glow (`rgba(240, 80, 106, 0.18)`) behind the hero dome, a darker ground below the horizon, and a fainter glow (0.14) under the closing dome. Shadows are kept for objects that stand on the page: buttons, chips, captures and the live window. They are soft, low and deep green.

### Shadow Vocabulary
- **Button lift** (`0 12px 24px -12px rgba(214, 64, 92, 0.55), 0 2px 4px rgba(18, 48, 31, 0.12)`): Primary buttons; on hover `0 16px 28px -12px` at 0.6.
- **Ink lift** (`0 12px 28px -14px rgba(18, 48, 31, 0.5)`): The ink button on the dome.
- **Window stand** (`0 40px 70px -30px rgba(18, 48, 31, 0.34), 0 10px 22px -10px rgba(18, 48, 31, 0.18), 0 0 0 1px rgba(18, 48, 31, 0.1)`): The live hero window, a box-shadow on a rounded layer under its pictures.
- **Capture stand** (`0 30px 60px -14px rgba(18, 48, 31, 0.3), 0 6px 14px rgba(18, 48, 31, 0.12)`): The day/night and duo captures. A box shadow on the window's own corners (16pt of 1280×800), never `filter: drop-shadow`: some browsers cut a filter off at the picture's box, and a square shows round it. The icon on the closing dome stands on one too.
- **Strip stand** (`0 34px 54px -30px rgba(18, 48, 31, 0.4), 0 0 0 1px rgba(18, 48, 31, 0.08)`): The fan's sidebars; the live sidebar uses `0 40px 70px -34px` at 0.45.
- **Chip rest** (`0 0 0 1px var(--line), 0 6px 14px -10px rgba(18, 48, 31, 0.25)`): White chips, a hairline plus a breath of shadow.
- **Sticky bar** (`0 1px 0 var(--line)` with `backdrop-filter: saturate(140%) blur(14px)` over field at 86%).
- **Tip** (`0 14px 28px -12px rgba(18, 48, 31, 0.3), 0 0 0 1px var(--line-strong)`): The "That part is in the app" pill.

### Named Rules
**The Lit-From-Below Rule.** Only standing or interactive objects cast shadows: buttons, chips, the captures, the live window and the closing icon (`0 16px 34px rgba(80, 10, 25, 0.5)`). Bands, panels and text never do.

## Shapes

Form follows the icon. The dome is a half-disc on a baseline: the hero dome, the closing dome and the 34×18 logo mark, each three concentric solid half-discs (rind, mint band, coral). Buttons, chips, the space switch, the segmented control and the disclosure are full pills. Panels have 36px corners; sidebar captures 22px (the fan) and 26px (the live one). Captured windows keep macOS's own corners, transparent in the file. Keys and the focus ring use 6px.

**The Half-Disc Rule.** The site's one mark is the dome: a half-disc standing on a line. Avoid full circles and blobs as marks (the small space dots are the app's own).

**The Flat Dome Rule.** The dome is flat: three bands, rind green, pale mint, coral, each with only a gentle top-to-bottom shade (rind #4CC489 to #2E8A5B, flesh #F45C74 to #D9546A in the hero and close; solid in the logo mark) and no highlight, gloss, rim light or glass. The owner rejected a glossy or glassy dome twice; do not propose it again.

## Components

### Buttons
Coral pills, warm and solid, the brightest thing on any screen.
- **Shape:** full pill, a 20px stroked icon leading at a 10px gap, asymmetric padding to balance the icon.
- **Primary:** coral fill, Coral Shadow Ink text, 600 at 17px, button lift.
- **Hover / Active:** hover lifts 1px, lightens to Coral Hover and deepens the shadow over 180ms; active drops back and settles to Coral Deep.
- **Small:** 9px 16px 10px, 15px, no shadow. Download in the top bar.
- **Ghost:** transparent, Deep Green text, Hairline Strong border; hover fills white with a rind border. Source on GitHub.
- **Ink:** a Deep Green pill with Day Field text, used on the coral closing dome where coral on coral would disappear. Hover is Ink Hover.

### Chips
White pills with a hairline and a breath of shadow, listing things instead of ledgers. What comes over from Arc comes from Arc's side of the page the first time it's seen, 60ms apart. All chips give way to the pointer, up to 26px, and close behind it; the one under it holds still. **Chips** (500, 16px, 9px 16px 10px, 10px gap) list what comes over from Arc. **Big chips** (17px, 14px 20px 15px, 12px gap) carry the facts, each leading with a bold Deep Green word ("**29 MB** download", "**WebKit**, no Chromium"). Nothing happens on a click.

### Bands and panels
A band is one heading (at most 15ch) and at most one line, then a demonstration. No eyebrows, no numbers, no paragraphs. A panel is a band on a 36px rounded wash of one space's colour (`--tint: oklch(0.955 0.022 h)`), used where the demonstration is a piece of the app that benefits from its own colour.

### Navigation
A fixed top bar: the dome mark and the wordmark (700, 21px, Deep Green), Fern nav links at 15px that turn Deep Green on hover, then the small coral Download. One hairline-green pill glides from link to link under the pointer. Transparent over the hero; after 8px of scroll it becomes the field at 86% with a blur and a hairline. Below 1080px the links hide.

### The page by day and at night
The page has a night of its own, in the icon's deep green: field #0F1A14, ground #0A130E, chips and keys #1D2E25, words #EAF6E2, #E2F3D6, #A9C7B4 and #8AAA98, panel washes at lightness 0.255 and chroma 0.028. Coral, the dome and the ink button on it stay as they are; shadows turn black there. Kavoom goes dark with the page: every state was captured at night too, under the same name in `ui/night/` (`shots/…-night` for the captioned ones), and the live window keeps its space, tab and folders as it turns. It follows the Mac until the button in the top bar (a sun by day, a moon at night, before Download) says otherwise; the choice is kept in `localStorage`, and dropped once it's the Mac's own again. `site/theme.js` sets `data-theme` before the first paint, so nothing flashes, and the whole page changes at once, as a dome: the day comes up over the night from the foot of the window, a circle growing from its middle, and at night it sets there (640ms, a view transition; where there are none the page just changes). The Day and night demonstration starts as the page is and goes with it. Colours are variables at the top of `site/style.css`: one written into a rule stays day at night.

### The app (signature)
Kavoom itself, every state captured from a Debug build in an isolated test copy (address bar above the page, English, public pages only) and put back together as layers, so a space switch moves as it does in the app:

- **The sidebar and the page are separate pictures.** The window is 1280×800 pt, cut at the page card's left edge (240 pt): a sidebar picture and a page picture under `site/ui/`, one AVIF each, at full color. The sidebars have three pixels to a point (captured with the interface at 150%), since the fan and the live sidebar show them larger than the app does; pages have two. There are no smaller copies: the large one weighs less than a pair did. The frame's colour lives in both, so the colour change is a cross-fade, as in the app.
- **A switch between spaces is the app's own (`site/spaces.js`).** Each captured sidebar is taken apart in the browser: its flat ground, the parts that stay put (traffic lights, buttons) and, lifted off the ground, the favorites and the list. The lists ride side by side, one sidebar width apart. The window's colour, the name in the top row and the dots' pill go as far as the lists have come; the page that leaves fades off the next one, which stands whole under it, gone by the middle of the way, never sideways and never scaled. The numbers are the app's (`SpaceSwipe`, `Tokens.Motion`): fingers move the lists one to one, with a rubber band past the first and last space; let go past 35% of the way or at 300px a second and the next space lands on a critically damped spring at the fingers' speed; a dot, a button or a key takes 280ms on the drawer's curve, `cubic-bezier(0.32, 0.72, 0, 1)`, the list that leaves fading over 200ms. Anything new picks the lists up from where they're drawn. Between switches the captured pictures themselves show.
- **A swipe has no corners in it.** The trackpad's steps come to a beat of their own, now two to a frame, now three: the lists follow where the fingers were 8ms ago, read between the steps, on a spring too stiff to feel (GRIP), so neither the start nor a change of speed is a jerk. The landing isn't the app's to the number: there the lifting is known, here it's guessed, and late. So a swipe that is slowing down and would land anyway is let go before its steps end, while there's still way to slow down over, and the spring is as soft as the speed allows (SOFT to FIRM). On their own way home the lists are handed to the browser as one animation, which it runs at the screen's full rate (120 a second, where WebKit draws the page at 60). What the page draws is seen about 8.5ms later than what the browser moves (filmed), so that animation starts half a frame late, or the lists would jump as the fingers let go. Nothing else is done until they're home: the buttons, the words for a screen reader and the next pictures wait.
- **The window sits on whole pixels** (`seat` in `site/spaces.js`): its place, its width in steps of 16. Between pixels a browser puts the moving parts and the pictures at rest a pixel apart, and the sidebar jumps as one takes the other's place.
- **Inside a space, layers fade.** Two stacked pictures: the next is decoded off screen and fades in over the old one, which stays whole beneath, so no frame is ever empty. Choosing a row or a favorite fades the page over 280ms.
- **A folder or a group unfolds as it does in the app (`fold` in `site/motion.js`).** Out of the two captured sidebars, open and shut: what's below glides as far as the two differ, uncovering the pages, which fade in, and the wash keeps its round foot. 260ms to open and 200ms to shut on the drawer's curve; a second click turns it back from where it is. It's drawn on a canvas over the pictures, whose last frame is the picture that then shows. The rows' places come from `states.json`, so a new capture needs nothing more.
- **Someone seems to be using it.** From 2s after the page is ready, while an eighth of the window is in view (all a laptop's first screen shows): Work, its folder shut and opened, Studio, another tab there, Reading, back to Personal, the command bar, and again, 1.1 to 1.9s apart. The first pointer, key, wheel or focus in it ends that for good. It isn't in Back's pages and isn't said to a screen reader.
- **The ground wears the space's color** (`wear` in `site/motion.js`), as much of each as there is of it in the window, so it goes with a swipe under the fingers.
- **Letting go of a trackpad is guessed.** A page only gets wheel steps, momentum included, never the fingers lifting. A swipe is let go when it has gone the whole way, after 110ms of quiet (50ms after a flick), or when its steps die away as evenly as only momentum does; the rest of the momentum is swallowed until it turns round or picks up speed, which is the next swipe. A finger on a touch screen does say when it lifts.
- **Reduce Motion** keeps the gestures and crossfades the two spaces in place over 120ms; every other fade is 1ms.
- **Every control of the picture is a button over it.** Rows, folder and group headers, favorites, the space dots, New Tab, Back, Forward, Reload, the address and the app's own icons sit where `layout` reported them for each captured state (`site/ui/states.json`), as percentages of the window. Hover is the app's own: round behind an icon, 26pt in the bar and the top row and 30pt at the foot, centred on it, 5% black by day and 6% white at night; the address darkens in its own shape; a row takes 38% white by day, under its words (what's there is lit, `backdrop-filter`, since the words are in the picture), and 5% at night, New Tab and favorites less. A folder's or a group's name has no wash of its own: the block is one thing. Focus is a 2px coral ring inset 2px. Back and Forward walk the pages visited; a folder opening is not a page. Reload dips the page to 55% and back. The address and New Tab open the command bar and the Downloads button its panel, captured per space (180ms, from 96%, Downloads out of its button), closed by Escape or a click outside (120ms, to 98%). Anything without a captured state says so in a field-coloured pill at the window's foot: "That part is in the app. Download Kavoom to try it."
- **Settings, to look at.** The gear brings it in as the app does: one more place, always to the right of the space you're in, on the same stage. Its sections ride in from there, the space's go out to the left, the name, the arrow in Downloads' place and the window's foot cross-fade, and its page comes over the space's, inside the window's own frame, which its pictures carry with them. Each section opens on a click, its page under a head that stays; the column and the page scroll. A press on a switch changes nothing and says "Here you can only look around. The switches are in the app." The arrow, Escape, a swipe back or any space closes it. The pictures (`ui/set/`): for each space the empty column (`-plate`), the sections lifted off it (`-rows`), and all of them chosen (`-chosen`), of which only the chosen one is shown; the pages, one for every space that looks the same. It keeps the colors of the space it was opened in till it's out of sight.
- **Four spaces.** Personal (rose), Work (sky), Studio (sage), Reading (sand), with all combinations of open and shut folders and groups and each page selected.
- **Space buttons and keys.** Pill buttons with a hue dot under the window (a tab list; one white mark with a rind border, which goes from one to the next as far as the lists have come, under the fingers too), ⌃1–⌃4, and a sideways swipe over the sidebar, with two fingers or, on a touch screen, one. On phones the window scrolls sideways at 880px, by the page.
- **Prefetch.** Once the page has loaded or the pointer reaches the window, the spaces either side are made ready first, so a swipe never waits; then the pictures one click away are fetched and decoded while the pointer rests.

To refresh the pictures after the app changes, follow `docs/website/capture/README.md`.

### The fan of spaces
Four sidebar captures (Personal, Work, Studio, Reading), one per space colour, each in a white 240:600 crop with 22px corners and a strip stand, staggered downward. Above 960px they come as one hand, overlapping and tilted by up to 7.5°, and spread to their places once (1s, the drawer's curve) as their top passes 82% of the window's height; below the window again, they're ready for the next time. The strips near the pointer stand up out of the row, up to 26px, a wave that goes along with it, and scrolled they fall behind, each as heavy as it is, and swing in when it stops. Under each, its name at 600/16px with a 12px dot of its hue.

### The live sidebar
The Work space's sidebar alone, in a 26px-cornered crop on the Sky panel, built from the same states and layers as the hero window. While at least 40% of it is in view, its folder and group shut and open by themselves every 1.9s (folder, group, folder, group), unfolding as in the window. It sits on whole pixels too, its width in steps of 6. It pauses under the pointer, stops for good on the first click or focus inside it, and never runs under Reduce Motion. Every row and header is a button, and headers carry `aria-expanded`.

### Day and night
The Personal space captured by day and at night, the day lying over the night: it sets into the foot of the window as a dome, and rises from there (760ms), by a Day/Night segmented control. The first time 60% of it is in view it goes to the other and back by itself, unless one has been chosen. It can also be pulled: dragged, the edge of the day goes with the hand (1.6 to one), and let go it lands on the nearer side, or where it was thrown. The control: a pill radio group on 60% white with the chosen segment white, Deep Green and lightly shadowed, one mark gliding between the two (160ms); arrow keys move the choice.

### The captioned pair
Split view and the command bar, side by side: each capture with a drop shadow, then a caption leading with a bold phrase ("**Two pages, one window.**") and a short Fern sentence, which may hold a key. Each plays how it comes about, once, each time it comes into view, over the picture it ends as: a tab goes from the sidebar to the page's edge and its page opens there, the new pane's edge going only the last third of its way; then, side by side with it, ⌘T is pressed, the command bar opens as its field alone, "lisbon" is typed and what it finds opens under it. The pictures are cut from captures (`shots/personal`, `ui/sb/Personal-13`, `ui/cmd/Personal`). What isn't captured is put together by the app's rules: a see-through copy lifted to 103%, the row faint where it was, and the half it lands in washed in the accent at 14% with an edge.

### The countdown
The days left on Arc as the page's one coral figure, with "days left on Arc" under it and "Also from Dia, Chrome, Safari, Firefox and Orion." in Lichen. At 1 it reads "day left"; at 0 it says Arc has stopped and the files are still on the Mac.

### The connections disclosure
A `details` pill ("Every connection it makes on its own", 600/16px, Hairline Strong border, a rind + that becomes –, white on hover). Open, it shows the full ledger, up to 860px: each row a 600 Deep Green label and a Fern description, ruled by hairlines, two columns (220px / rest) that stack under 720px. Then a link to the full privacy notes.

### FAQ
Four `details` rows ruled by hairlines, the question at 600/20px with a rind chevron that turns over 260ms, the answer in Fern at 60ch. Question hover is #B8304A.

### Keys
Inline `kbd` at 0.82em, weight 500, white with a Hairline Strong border and 6px corners, wherever a shortcut appears in text.

### The dome (signature)
An SVG of three concentric solid half-discs: rind, mint band, coral. It rests on the bottom edge (`xMidYMax`). In the hero it comes up from behind the horizon as the page opens (1.1s, `cubic-bezier(0.2, 0.7, 0.2, 1)`, its bands close behind one another, the glow with it): the page's one entrance, and the words and the button are there from the first frame. Then it leans toward the pointer, the coral up to 17 units, the mint 6, its glow 90px. At the close it comes up its last 260px as it's come to (1.2s), and the icon, the words and the button on it, which can't be read without it. Both are still under Reduce Motion. At the close it is centred, up to 1100px wide (120vw), with the app icon (112px), the closing line and the ink button on its coral face.

### Motion
Everything that moves is either the dome or Kavoom. The dome rises (the page opening, the close, the day) and sets (the night). Kavoom moves on its own numbers (`Tokens.Motion`): the drawer's curve `cubic-bezier(0.32, 0.72, 0, 1)` for what travels, `cubic-bezier(0.23, 1, 0.32, 1)` for what shows up in place. The page's own feedback keeps the house ease, `cubic-bezier(0.16, 1, 0.3, 1)`.

- **Durations:** 140ms hotspot hover; 160ms a mark gliding; 180ms buttons, the command bar in, 120ms out, and the tip out; 260ms open and 200ms shut for folders, questions and the connections list; 280ms a space; 640ms the page's day and night, 760ms the demonstration's; 1.1s the dawn.
- **Where it lives:** `site/spaces.js` the switch between spaces, `site/motion.js` the rest, `site/style.css` what needs no script.
- **Never move the live window or anything it stands in.** It sits on whole pixels, measured on screen (`seat`): an entrance or a scroll effect on it brings the sidebar's jump back.
- **The scroll sets things off, it doesn't hold them.** No place is worked out from `scrollY`: the browser scrolls apart from the page's scripts, and what a script holds against it shakes. What comes into view gets a class and a CSS transition; what lags behind goes by a smoothed speed (`trail`). Nothing begins by itself, no picture is decoded and no color changes while the page goes past (`scrolling`), and no large layer lies under the page: WebKit then keeps all that's over it in layers, and drops frames.
- **Weight** (`weight` in `site/motion.js`): what answers the hand or the scroll goes there on a spring (170 stiff, 21 damping: a little past and back, once) and keeps its speed when pulled elsewhere. One loop, asleep when nothing moves. Chips under the pointer, strips, the primary buttons (up to 8px toward the pointer), the day/night and captioned pictures. Pointer answers only where there's a real pointer.
- **What plays by itself** plays in view and gives way to the first touch. The live window and the live sidebar go on until then; the scenes play once each time they come into view.
- **Nothing waits for motion to be read.** Without the script, or with Reduce Motion, each scene shows what it ends as. Under `prefers-reduced-motion` every transition and animation collapses to 1ms (a switch between spaces is a 120ms crossfade), nothing plays by itself, nothing answers the scroll, folders change at once and smooth scrolling turns off.

## Do's and Don'ts

### Do:
- **Do** take every colour of page chrome from the icon by day: the field, the deep greens (Deep Green, Fern, Lichen), coral, mint and rind.
- **Do** give each new section one heading of at most 15ch and at most one line, then show the thing: a capture, chips, a live demo.
- **Do** list facts as white chips, and keep long lists (like the connections) behind a disclosure.
- **Do** lay a demonstration that is a piece of the app on a panel washed in its space's colour, one hue per panel.
- **Do** show the product with real captures of Kavoom, and make its controls real buttons where the picture has them.
- **Do** keep the dome flat: three bands, rind, mint, coral, shaded only gently top to bottom.
- **Do** cast shadows in soft deep green, and only under objects that stand on the page.
- **Do** let a demonstration move by itself only while in view, and stop it on hover, click, focus and under Reduce Motion.
- **Do** move the app's pieces on the app's own curves and durations, and the dome as a sun; honour reduced motion.
- **Do** play a demonstration out of captures, ending on the captured picture.

### Don't:
- **Don't** put space colours on headings, text or buttons. They belong in the captures, the dots and the panel washes.
- **Don't** write paragraphs, ledgers or feature lists as the body of a section; the old plate grid with keylines and long ledgers is gone.
- **Don't** add more big figures. The days-left numeral is the only one; sizes go in chips.
- **Don't** make the dome glossy, glassy, gradient-lit or highlighted. The owner rejected it twice.
- **Don't** use black shadows on the light page, or `filter: drop-shadow` on a picture.
- **Don't** number sections or put eyebrow labels over headings.
- **Don't** put coral on coral. On the closing dome, use the Ink button and Coral Shadow Ink text.
- **Don't** use the category default of a centred headline over a floating screenshot on a gradient blob.
- **Don't** use Zigzag's marks.
- **Don't** fade sections or headings up as they're scrolled to: that's any page's motion.
- **Don't** slide or scale page content during a space switch. Pages cross-fade in place.
