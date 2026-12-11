---
name: Kavoom website
description: The public marketing page for Kavoom, set inside the app icon's own world, a coral dome rising over a near-black green field.
colors:
  field: "#0E1511"
  ground: "#0A0F0C"
  deep: "#283930"
  coral: "#F0506A"
  coral-deep: "#D9546A"
  mint: "#E2F3D6"
  green: "#8CC1A1"
  rind: "#3FA66F"
  ink-2: "#A9C7B4"
  ink-3: "#7FA08C"
  on-coral: "#1A0A0E"
  line: "rgba(140, 193, 161, 0.22)"
  line-strong: "rgba(140, 193, 161, 0.42)"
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
    fontSize: "clamp(34px, 4.2vw, 58px)"
    fontWeight: 700
    lineHeight: 1.02
    letterSpacing: "-0.03em"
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
  tile: "4px"
  key: "6px"
  row: "9px"
  pill: "999px"
spacing:
  gutter: "clamp(20px, 5vw, 72px)"
  max: "1240px"
  column-gap: "24px"
  row: "16px"
  row-loose: "20px"
  head-gap: "56px"
  plate-top: "clamp(96px, 12vw, 160px)"
  plate-bottom: "clamp(72px, 9vw, 120px)"
components:
  button-primary:
    backgroundColor: "{colors.coral}"
    textColor: "{colors.on-coral}"
    typography: "{typography.button}"
    rounded: "{rounded.pill}"
    padding: "14px 24px 15px 20px"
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
    textColor: "{colors.mint}"
    rounded: "{rounded.pill}"
    padding: "14px 24px 15px 20px"
  button-ink:
    backgroundColor: "{colors.field}"
    textColor: "{colors.mint}"
    rounded: "{rounded.pill}"
    padding: "14px 24px 15px 20px"
  button-ink-hover:
    backgroundColor: "{colors.deep}"
    textColor: "{colors.mint}"
  kbd:
    textColor: "{colors.mint}"
    rounded: "{rounded.key}"
    padding: "0.18em 0.42em 0.22em"
  product-capture:
    width: "1120px"
    aspectRatio: "1280 / 800"
  space-switch:
    rounded: "{rounded.pill}"
    textColor: "{colors.ink-2}"
---

# Design System: Kavoom website

This is the design system of the marketing site in `site/` only. The macOS app's own system lives in `Kavoom/Design/DESIGN.md`. Neither file governs the other.

## Overview

**Creative North Star: "Dome at Dawn"**

The page is set inside the app icon. The icon's coral dome, ringed by a pale mint band and a green rind, comes up over a near-black green field like a sun over a horizon, and the whole page takes place in that light. In the first viewport the dome stands behind the copy. At the close it fills the width and the final call sits on its coral face. Arc's December 22 shutdown is the sunset the copy refers to, and the dome is Kavoom's sunrise.

The page is dark and quiet. One sans face carries everything, and all ink comes from the icon. Each section is a plate on a shared 12-column grid, topped by a single hairline keyline. The plates are ruled lists (ledgers), not cards. The only full-colour object is Kavoom itself, captured: real windows with public pages open, switched between spaces by real controls. Everywhere else the page keeps to green, coral and mint.

The page persuades with proof. That means a working window, the real import list, real download and install sizes, the real list of connections, and the source on GitHub. Type sizes are large and confident. Ornament is minimal.

**Key Characteristics:**
- Dark green field with coral as the single warm voice and mint as the light.
- One variable grotesque (Bricolage Grotesque) at every level. Display sizes are tightly tracked.
- A horizon rule in the hero and a keyline on every plate. Ledger rows have hairlines above and below.
- The coral dome is the signature form. It appears in the hero, at the close, as list bullets and as the colour chips.
- The product is shown as itself: captures of Kavoom with public pages open, switched by real controls.
- Motion is slow, eased and in place: fades, a scroll-tied rise, no bounce.

## Colors

The palette is the icon's palette: a green-black field, a coral dome, a mint band and a green rind. Nothing outside the captures and the space colour chips uses any other hue.

### Primary
- **Dome Coral** (`coral`): The only accent. It is used for primary buttons, the second line of the hero headline, the big figure (the days-left counter), ordered-list markers, the list-bullet domes and text selection. Hover lifts it to a lighter coral (`coral-hover`, #F4627A). Press settles it to **Dome Coral Deep** (`coral-deep`), which is also the lower stop of the dome's flesh gradient.
- **Coral Shadow Ink** (`on-coral`): Near-black with a red cast. It is the text on coral, on buttons, on selection and on the closing dome.

### Secondary
- **Band Mint** (`mint`): The light of the system. It is used for headlines, link colour, the focus ring, the ghost button text, and the band ring of the dome. The body ink token `--ink` has the same value.
- **Rind Green** (`rind`): The outer ring of the dome in the logo mark and the list bullets. The large dome paints its rind as a gradient from #4CC489 to #2E8A5B.
- **Icon Green** (`green`): Quiet accents such as the FAQ chevron and the ghost button's hover border. Its rgba form is the source of both line tokens.

### Neutral
- **Night Field** (`field`): The page background and the text colour inside the ink button. It is also the browser `theme-color`.
- **Under-ground** (`ground`): The footer, one step darker than the field. The hero's ground fade begins at #0B120E and blends into the field over 900px.
- **Deep Moss** (`deep`): The scrollbar thumb and the ink button's hover.
- **Lichen** (`ink-2`): Secondary text: ledes, list descriptions, nav links, plate paragraphs.
- **Dusk Sage** (`ink-3`): Tertiary text: fine print, hints, footer copy.
- **Keyline** (`line`) and **Keyline Strong** (`line-strong`): Icon Green at 22% and 42%. `line` is for plate keylines and ledger rules. `line-strong` is for the horizon, the ghost button border, the kbd border and the chip baselines.

### The product's colours
The captures carry Kavoom's own colours; the palette chips and the space buttons take theirs from Kavoom's curated space colours (OKLCH hues: Rose 355, Peach 45, Sand 80, Sage 140, Mint 172, Sky 240, Lavender 300, plus White and Graphite as neutrals). By day the frame is `oklch(0.915 0.045 h)`. At night it is `oklch(0.27 0.04 h)`. Frame ink is `oklch(0.28 0.05 h)`. The page inside the window is white with Apple-grey ink (#1d1d1f, #6e6e73, #86868b).

### Named Rules
**The Icon's Ink Rule.** Page chrome uses only field, coral, mint and the greens. If a colour is not in the icon, it does not appear outside the captures.

**The Window Holds the Spectrum Rule.** Space colours appear only inside the captures, the palette chips and the space buttons’ dots. They never tint page chrome, headings or buttons.

**The One Warm Voice Rule.** Coral is the only warm colour and it is kept for action, emphasis and the dome. Never use it for body text.

## Typography

**Display Font:** Bricolage Grotesque (variable, 200–800, self-hosted woff2 in latin and latin-ext subsets), falling back to ui-sans-serif and system-ui.
**Body Font:** Bricolage Grotesque, same stack.

**Character:** A single grotesque with slightly quirky letterforms does all the work. Weight and negative tracking build the hierarchy: 700–800 for display, 600 for titles, 400 for text. The face reads warm and modern without decoration.

### Hierarchy
- **Display** (700, `clamp(40px, 5vw, 72px)`, 0.98, -0.035em, balanced wrap): The hero headline only. Its second line is a coral block span.
- **Display Close** (800, `clamp(40px, 6vw, 84px)`, 0.98, -0.04em): The closing line, set in Coral Shadow Ink on the dome.
- **Figure** (800, `clamp(96px, 11vw, 152px)`, 0.86, -0.045em, coral, tabular figures): Real numbers set as monuments: days left on Arc, and the download and install sizes (the size figures use a smaller clamp, `clamp(72px, 8vw, 112px)`). A small Lichen caption at 15px always sits under the figure.
- **Headline** (700, `clamp(34px, 4.2vw, 58px)`, 1.02, -0.03em, mint): One per plate, in the plate head.
- **Title** (600, 19–24px, 1.2–1.3, -0.01 to -0.015em, mint): Row heads in ledgers. The import list uses 24px, FAQ summaries 20px, the feature index 19px.
- **Body** (400, 17px, 1.6; 16px under 720px): Plate paragraphs are capped at 60ch and the lede at 46ch, both with pretty wrapping.
- **Label** (14–15px, ink-3 or ink-2): Fine print, hints, nav links (15px), figure captions (15px).

### Named Rules
**The One Face Rule.** Bricolage Grotesque is the site's only typeface. Other type appears only inside the captures, where it is the Mac’s and the pages’ own.

**The Tight Display Rule.** Tracking tightens as size grows: -0.03em at headline size, -0.035em to -0.045em at display and figure size. Text sizes keep normal tracking.

## Layout

The hero stage is capped at 1240px. Plates allow that width plus two gutters. Horizontal padding is the gutter, `clamp(20px, 5vw, 72px)`. Every plate below the hero is a 12-column grid with a 24px column gap and generous vertical padding (`clamp(96px, 12vw, 160px)` above, `clamp(72px, 9vw, 120px)` below). The plate head spans columns 1–7 and sits 56px above the content. Each plate places its content asymmetrically, for example a 7-column list with a 4-column sticky aside from column 9, or a 4-column palette with the day/night captures from column 6. Content is never centred in a single column, except at the close.

The hero is a stage. The copy sits left over the field. The dome rises from the horizon rule on the right (at most 720px wide, or 51vw). The captured window, up to 1120px wide, overlaps the horizon by 44px so that it stands on it.

Ledger rows set label and description in two columns (200–220px for the label, the rest for the description) with 16–20px of vertical padding, each row ruled with a hairline.

Breakpoints:
- **1080px:** the top nav hides, and every plate collapses to full width. The deadline becomes a two-column block, the palette shows five colours per row, and the feature index becomes one column.
- **720px:** the dome becomes an in-flow block under the copy, and the window keeps its size inside a sideways-scrolling strip. Ledger rows stack and the facts become a single column.

## Elevation & Depth

The page itself is flat. Depth comes from tonal light: a coral radial glow (`rgba(240, 80, 106, 0.18)`) behind the dome, a darker ground under the horizon, and the dome's own gradients. Real shadows are kept for objects that stand on the page: the buttons and the captured windows. These shadows are soft and drop long and low, as if lit by the dome.

### Shadow Vocabulary
- **Button lift** (`box-shadow: 0 10px 24px -10px rgba(0,0,0,0.6), 0 2px 4px rgba(0,0,0,0.25)`): Primary buttons at rest. On hover it deepens to `0 14px 28px -10px` at 0.65.
- **Window stand** (`filter: drop-shadow(0 34px 44px rgba(0,0,0,0.5)) drop-shadow(0 6px 10px rgba(0,0,0,0.35))`): A captured window, a heavy object on the horizon; the drop shadow follows the capture's own rounded, transparent corners.
- **Gallery stand** (`filter: drop-shadow(0 24px 32px rgba(0,0,0,0.45))`): The smaller captures with captions.
- **Sticky bar** (`box-shadow: 0 1px 0 var(--line)` with `backdrop-filter: saturate(140%) blur(14px)` over field at 86%): The top bar once the page scrolls.
- **Dome rings** (`box-shadow: 0 0 0 2px var(--field), 0 0 0 4px var(--mint), 0 0 0 6px var(--rind)`): Stacked spread rings that draw the icon's band and rind around a small coral dome. They are used on list bullets and on the selected chip (3px field, 5px mint).

### Named Rules
**The Lit-From-Below Rule.** Only standing or interactive objects cast shadows: buttons, the captured windows and the closing icon (`drop-shadow(0 16px 24px rgba(80, 10, 25, 0.35))`). Plates, ledgers and text never do.

## Shapes

Form follows the icon. Every round shape is a half-disc on a baseline: the hero dome, the closing dome, the logo mark, the 18×10 list bullets, and the colour chips (2:1 with radius `999px 999px 0 0`, each over a strong hairline). Buttons are full pills. The captures keep macOS’s own window corners, transparent in the file. Keys and the focus ring use 6px. Plates and ledgers have no corners at all. They are open bands held by hairlines.

**The Half-Disc Rule.** A new signature mark on the site is the dome: a half-disc standing on a line. Avoid full circles and blobs.

## Components

### Buttons
Buttons are coral pills that feel warm and solid, the brightest thing on any screen.
- **Shape:** full pill (`999px`), with a 20px stroked icon leading at a 10px gap. Padding is asymmetric to balance the icon.
- **Primary:** coral fill, Coral Shadow Ink text, 600 at 17px, button lift shadow.
- **Hover / Active:** hover lifts 1px, lightens to #F4627A and deepens the shadow over 180ms with the house ease. Active drops back to rest and settles to Coral Deep.
- **Small:** 9px 16px 10px, 15px text, no shadow. It is used for Download in the top bar.
- **Ghost:** transparent with mint text and a Keyline Strong border. Hover adds a 6% mint wash and a green border. It is used for Source on GitHub.
- **Ink:** a field-coloured pill with mint text, used on the coral closing dome, where coral on coral would disappear. Hover turns it Deep Moss.

### Ledgers (lists, the site's cards)
The site uses ruled lists instead of cards. A ledger row is a two-column grid with a mint 600 label and a Lichen description, with a hairline (`line`) above every row and below the last one. Variants include the import list (`moving`, with dome bullets), the connections list (`ledger`), the feature index (`dl` in two columns of 5fr/7fr pairs), the three facts (top-ruled), and the FAQ (`details` rows with a 20px title and a rotating chevron drawn from two green borders). The row is the container: none of these variants has a background, radius or shadow.

### Plates
A plate is a section: a 12-column grid with a single hairline keyline across its top edge, inset by the gutter, and a plate head holding a mint headline and one or two Lichen paragraphs. Plates are not numbered, have no eyebrow and use no background colour.

### Navigation
A fixed top bar holds the logo mark (a three-ring half-disc, 34×18) and the wordmark at 700/21px, then Lichen nav links at 15px that turn mint on hover, then the small coral Download button. The bar is transparent over the hero. After scrolling it becomes a blurred field at 86% with a hairline underneath. Below 1080px the links hide and only the brand and Download remain.

### The app (signature)
Kavoom itself, every state captured from a Debug build in an isolated test copy (address bar above the page, English, public pages only) and put back together in the page as layers, so a space switch moves as it does in the app:

- **The sidebar and the page are separate pictures.** The window is 1280×800 pt, captured at 2x and cut at the page card's left edge (240 pt): a sidebar picture and a page picture, each WebP at 1x and 2x under `site/ui/`, with their origin embedded. The frame's color lives in both, so the color change is a cross-fade, as in the app.
- **A switch is two layers fading together.** The next sidebar slides 16px in from the side it comes from while it fades in over 380ms; the next page fades in place over 420ms, never sideways and never scaled. Each layer is two stacked pictures: the next is decoded off screen, both fades start once both are ready, and the old one stays whole beneath until it is covered, so no frame is ever empty. Choosing a row or a favorite fades the page over 280ms and the sidebar's highlight over 220ms; opening a folder or group fades the sidebar alone over 220ms. Reduce Motion makes every fade 1ms.
- **Every control of the picture is a button over it.** Rows (pinned, in folders and groups, tabs), folder and group headers, favorites, the space dots, New Tab, Back, Forward, Reload, the address, and the app's own icons sit at the places `layout` reported for each captured state (`site/ui/states.json`), as percentages of the window. Hover washes a row with a 32% white. Back and Forward walk the pages visited; a folder opening is not a page. Reload dips the page to 55% and back. The address and New Tab open the command bar, captured per space with a query that finds that space's pages: the panel's own crop, 1.05cqw corners, closed by Escape or a click outside. Anything that has no captured state (the sidebar toggle, Downloads, Settings, the menu, a new space) says so in a pill: "That part is in the app. Download Kavoom to try it."
- **Four spaces, one of each kind of thing.** Personal (rose): pinned pages, a folder of day trips, tabs. Work (sky): pinned pages, a folder of docs, a group of color pages, a tab. Studio (sage): a pinned page, a group of type pages, a tab. Reading (sand): a pinned page, a folder of books, tabs. All combinations of open and shut folders and groups, with each page selected, were captured.
- **Space buttons and keys.** Pill buttons with a hue dot under the window (a tab list), ⌃1–⌃4, and a sideways swipe over the sidebar switch spaces; on phones the window scrolls sideways at 880px and a swipe over its sidebar switches.
- **Prefetch.** After each state, the pictures one click away are fetched and decoded while the pointer rests.

To refresh the pictures after the app changes, follow `docs/website/capture/README.md`.

### Palette and day/night
A static palette of dome chips, one per curated colour with its name, beside the Personal space captured by day and at night. A Day/Night segmented control (pill, radio group) swaps the captures with a 420ms fade, and the chips follow it from lightness 0.915 to 0.27.

### Big figures
A coral display number with a small Lichen caption underneath. It is used once, for the days left on Arc, computed live: one big numeral per page, and sizes stay in running text.

### Keys
Inline `kbd` at 0.82em, weight 500, with a 6px radius, a Keyline Strong border and a 5% mint wash. It is used wherever a shortcut appears in text.

### The dome (signature)
An SVG of three concentric half-discs: a rind gradient (#4CC489 to #2E8A5B), the mint band, and a flesh gradient (#F45C74 to Coral Deep). It rests on the bottom edge (`xMidYMax`). In the hero it rises with scroll: its offset goes from 56px to 0 over the first 224px of scroll, with no easing beyond the scroll itself, and it stays still under reduced motion. At the close it is centred, up to 1100px wide (120vw), under a coral radial glow.

### Motion
One curve, `cubic-bezier(0.16, 1, 0.3, 1)`, an ease-out with a long, soft landing. Durations: 180ms for buttons, 200–320ms for dots, chips and the chevron, 240ms for the top bar, 420ms for recolouring and page cross-fades. Under `prefers-reduced-motion` every transition collapses to 1ms, the dome stops rising and smooth scrolling turns off.

## Do's and Don'ts

### Do:
- **Do** take every colour of page chrome from the icon: field, coral, mint, and the greens (Rind, Icon Green, Lichen, Dusk Sage).
- **Do** put each new section on a plate: the 12-column grid, a keyline on top, a mint headline, and an asymmetric placement of its content.
- **Do** list things as ruled ledger rows with a mint label and a Lichen description.
- **Do** use the half-disc dome (with its field, mint and rind rings) as the site's only mark and as the only bullet for unordered lists. Ordered lists use coral numeric markers.
- **Do** show the product by drawing it in HTML/CSS, with colours from Kavoom's curated OKLCH hues, and make it respond to input.
- **Do** set real numbers as coral figures with a small caption, and only when the number is true.
- **Do** animate with the house ease, in place, over 180–420ms, and honour reduced motion.

### Don't:
- **Don't** put space colours (rose, sky, lavender and the others) on page chrome, headings or buttons. They belong inside the captures, the chips and the space buttons.
- **Don't** wrap content in cards with backgrounds, radii and shadows around anything. The captures stand on their own shadow; plates and ledgers are held by hairlines.
- **Don't** number sections or put eyebrow labels over headings.
- **Don't** put coral on coral. On the closing dome, use the Ink button and Coral Shadow Ink text.
- **Don't** use the category default of a centred headline over a floating screenshot on a gradient blob.
- **Don't** use Zigzag's marks.
- **Don't** slide or scale page content during a space switch. Pages cross-fade in place.
