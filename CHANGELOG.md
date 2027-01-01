# Changelog

Every release of Kavoom, newest first. The app shows the notes for the version you're running.

## [0.9.30] - 2027-01-01

Videos on YouTube stay in sight when you point at them.

### Fixed

- With dark pages on, a site with a dark look of its own keeps it while you use it. On YouTube, pointing at a video could
  put a second dark over the whole page, and the video, its preview and the pictures round it went missing.
- A shut folder or group without a color lights up under the pointer, as one with a color does.

## [0.9.29] - 2026-12-31

Changing tabs is easier on the eyes.

### New

- Another tab's page comes in softly over the one you were on, instead of replacing it at a cut, also while you scroll. It's
  over in a blink, and you can click and type in the new page right away, as before.

### Fixed

- With dark pages on, a page no longer shows white for a moment while its style is still loading, and nor does a site's
  cookie question as it opens. Boxes that stayed light under light text, such as some notices on Wikipedia, are dark too.
- The first new tab after you go to a space on another profile opens its page as soon as the ones after it: the page made
  ahead for the next tab now follows the space you're in.
- The address above the page stands evenly in its bar, with as much room over it as under it. In a split with one page
  over the other, the lower page's too.
- In a split, the button that closes the page no longer lies on top of ⋯ at the end of the bar.
- New Tab and Open Location chosen in the menu bar with the mouse always do what they say.

## [0.9.28] - 2026-12-29

No more stray rings around buttons.

### Fixed

- With keyboard navigation on in the Mac's settings, a colored ring no longer turns up by itself around the space's name or
  Downloads. It shows only where you go with Tab.

## [0.9.27] - 2026-12-28

Clean corners when Kavoom fills the screen.

### Fixed

- Filling the screen, Kavoom's corners are as clean as any window's. With a picture of your own on the desktop, that's what
  shows at them, not the black edges of the windows behind it.

## [0.9.26] - 2026-12-28

Swiping between spaces keeps up with your fingers, whatever the pages are doing.

### Fixed

- Swiping between spaces over the sidebar no longer catches on a busy page. The tabs move with your fingers even while
  Kavoom itself is held up, and slide on if you let go right then.
- A page that draws all the time (a map, a game, a feed) stops drawing while you swipe away from it, so the swipe has
  the screen to itself, and goes on if you change your mind. What it's loading or sending carries on.
- Swiping back to a video in the mini player no longer hesitates as you start.
- Fingers resting halfway through a swipe no longer keep a large screen busy.
- A swipe starts, moves and lands at your screen's full speed, 120 times a second where it can, on a 5K screen too.
  Kavoom gets the next space ready before the tabs start to move, and leaves the rest until they've landed.
- The tabs set off with your fingers without a jerk as a swipe begins, also while a page keeps Kavoom busy.
- With Kavoom filling the screen, a blurred window behind it (a see-through terminal, say) no longer slows it down.
- Swiping to a split no longer flashes the last page's color along its top.

## [0.9.25] - 2026-12-24

Pages in new tabs and in tabs back from sleep are there sooner.

### Fixed

- Pages in new tabs appear sooner, on many sites by a tenth to a third of a second. The next tab's page is made ahead,
  blocking ads and trackers takes less than half the time it did for each address a page loads, on most sites a fifth,
  and what Kavoom does in a page (answering cookie banners, looking at its colors) waits until the page has been drawn.
- The regional ad lists' slowest filters, the ones with wildcards, now work only on sites in those regions' domains
  (.ru, .cn, .fr and others) and on the ones only those lists name.
- A tab back from sleep, or opened again after Kavoom restarts, shows its page as soon as the page has drawn, ready to
  use, where you were on it. It no longer shows a picture of the page until everything had loaded, up to two and a half
  seconds, which looked like the page but didn't answer.
- Swiping away from a space that shows a PDF no longer stops for a moment as you let go, and the PDF fades away with the
  swipe instead of disappearing at once.

## [0.9.24] - 2026-12-24

Kavoom opens sooner, open tabs take less memory, and it stays quiet behind other windows.

### Fixed

- Kavoom's window opens about a fifth of a second sooner, and the page in it, your last one or a link from another app,
  is there sooner too. Opened with a link, the tab you were on last loads when you go back to it.
- A tab in the background takes about a third less memory; with twenty simple pages open, that's about a fifth less
  in all.
- Behind another window of the same size, Kavoom no longer goes on animating pages nobody sees, nor wakes the Mac up to
  250 times a second.

## [0.9.23] - 2026-12-22

Set Kavoom up your way in the welcome.

### New

- The welcome can set Kavoom up your way: where the address bar and the sidebar go, a frame around the page or none,
  where new tabs open and when unused tabs are put away, each with a small window that shows your answer. It's
  optional, and everything is in Settings too.

### Fixed

- In the welcome's questions, the answer that isn't picked keeps its outline.

## [0.9.22] - 2026-12-22

The trackpad taps as a swipe reaches the next space.

### New

- Swiping between spaces, the trackpad taps lightly as you reach the point where letting go takes you to the next one.
  Settings › Tabs › Haptic feedback between spaces turns it off.

## [0.9.21] - 2026-12-22

The address reads from the first moment of a swipe from an empty space to a light page.

### Fixed

- Swiping from an empty space to one with a page, the address and the bar's buttons are dark on a light page from the
  start: they came in white on white, and only showed once the space was there.

## [0.9.20] - 2026-12-22

Choose the language selected text is translated from; the address comes in with a swipe from an empty space; a calmer
hover on folders; the sidebar and swipes between spaces run smoother.

### New

- In the card that translates selected text, choose the language the text is in when it was taken for another (Dutch
  for German). The rest of the page's selections follow.

### Fixed

- Going from an empty space to one with a page, the address above the page comes in with the swipe, as it goes off the
  other way, rather than appearing once the space is there. A swipe called off brings it back softly too.
- The line between the pinned tabs and today's tabs no longer goes missing now and then, whole or in part.
- A folder without a color no longer lights up under the pointer like a tab, as colored folders and groups don't.
- The sidebar keeps up while tabs load, open and close, and while a pinned page rewrites its address as you scroll it.
- Swiping quickly between spaces drops fewer frames with a heavy page or a 4K video in one of them.

## [0.9.19] - 2026-12-12

Bringing over several browsers at once, the welcome window puts their sidebars together in one you can shape before
anything is written; Kavoom's own spaces can be exported from Settings; an Arc Data Export file imports as Arc had it.

### New

- Importing from two or more browsers, the welcome window shows your Kavoom sidebar on the left with everything merged,
  and each browser's beside it on the space yours shows. Take out a page, a folder or a whole space with its check,
  start from one browser only, or drag pages and folders where you want them, between rows, into a folder, into
  Favorites or onto another space's dot. Swipe between your spaces as in the sidebar; collapse and open folders.
- A browser's space can go into one of yours of another name: with the chain beside its name, by dragging its name
  onto your sidebar, or one of your spaces' dots onto another.
- In your merged sidebar each page, favorite and folder shows the icon of the browser it came from, and folders sit at
  the top, as in the sidebar.
- Settings › General › Export saves your spaces, pinned pages, folders and favorites to a Markdown file, which Kavoom
  can import again.
- A private window starts clean: its sidebar shows only New Tab, without your favorites, pinned pages or folders.

### Fixed

- An Arc Data Export file imports as Arc had it: only Arc's favorites become favorites, the pinned tabs come after them,
  and folders keep their folders inside them. The file picker and its messages name Arc's export too.
- A page that differs only by a tracking part of its address (Gmail's `?pli=1`, `utm_` tags) comes over once.

## [0.9.18] - 2026-12-10

A folder's menu is drawn like the sidebar's own, with a symbol on every item; folders and groups open with a quieter chevron, and a colored folder shows its color only under the pointer or while open; the command bar's row after the search is the site you were on last; long sidebar lists and swipes between spaces run smoother.

### New

- A folder's right-click menu is Kavoom's own, like the menu of the sidebar's empty space: a symbol on every item and a soft gray highlight, with the folder's colors and icon on top.
- The command bar's third row, after the search, is the site you were on last, at the page you opened last there, when it isn't the site the address completes to (still the one you go to most).

### Fixed

- A shut folder or group with a color of its own and nothing showing in it keeps only its name's color at rest: its colored field shows at half strength under the pointer, and whole while pressed or open.
- A folder without a color takes the same hover as a tab; a group's band no longer lights up under the pointer like a tab.
- The chevron of a folder or a group no longer turns when it opens or shuts: the new arrow eases into shape, as Extensions' does in Site Controls.
- A long list in the sidebar scrolls without dropping frames: its rows no longer make their close and sound buttons,
  or a split's second half, until they show.
- Swiping between spaces keeps up with the fingers: the lists' bottom fade is drawn into their picture while they
  move, the next page's picture is ready before the next swipe, and the panels out of sight no longer redo their
  glass on every step.
- Going from a space with a dark page to one with a light page no longer stutters as you let go: the page changes
  from its first frame once the switch is ready, rather than partway in.
- Swiping between spaces of different profiles no longer rebuilds the favorites on the way in.
- The window turning light or dark redraws far less: site icons and the globe are kept as they were drawn.

## [0.9.17] - 2026-12-09

⌘D pins every tab picked in the sidebar at once; a group of tabs closes with one click; a link opened behind the page says "New Tab Created" at the top right.

### New

- With several rows picked in the sidebar, ⌘D pins all their tabs as one step (with only pinned rows picked, it unpins them), and the File menu says how many. ⌘Z takes it back.
- A group of tabs has a close button at the end of its row, shown under the pointer as on a tab: it closes every tab in the group, with Undo.
- With the sidebar hidden, the note for a link opened in a new tab behind the page (⌘-click) says "New Tab Created" and comes in at the top right of the page.

## [0.9.16] - 2026-12-09

The AI service has its own section in Settings, with a monthly spending limit for its API key; translating with an AI no longer needs the chat on;
pulling a page down no longer reloads it unless you turn that on; the bar above the page keeps in step with the page in a switch between spaces.

### New

- Settings › AI Features › AI Connection: the AI service, its address and API key are in a section of their own, apart from the chat, and stay there with the chat off.
- A monthly spending limit for the AI's API key. Kavoom counts what chats and translations cost from the tokens each reply reports, and sends nothing more to the AI once the limit is reached, until next month, a higher limit or Reset. An OpenAI-compatible service has prices to set, since no list holds them.
- Settings › Translation › Translate with is always there: choosing an AI while none is connected takes you to AI Features to connect one with its API key, and translating with the AI no longer needs the chat turned on.
- Pulling a page down at its top no longer reloads it unless you turn on Settings › Tabs › Pull down to reload the page (off by default).

### Fixed

- Choosing another tab in the same space changes the bar above the page to its color at once, rather than fading. In a switch between spaces the bar above the page changes color on the same curve as the page, so they no longer drift apart.
- Switching to a space with no tab takes the bar's address off as you swipe and over the whole switch, rather than all at once as it lands.
- After a swipe between spaces the bar above the page is the next page's color as soon as the page is, rather than staying half-way and catching up behind it.

## [0.9.15] - 2026-12-09

The bar above the page changes color together with a switch between spaces and goes toward the next page's color as you swipe;
Site Controls' tiles are Share, Screenshot, Print and Install as App; a folder's arrow stays off its name as you rename it.

### New

- Site Controls' tiles are Share, Screenshot, Print and Install as App: Developer Mode is in the ⋯ menu.

### Fixed

- Renaming a folder in the sidebar: its arrow no longer lies over the name you type.
- Swiping toward a space whose page has a colored header, the bar goes toward the color it will have, not the page's
  plain background.
- Switching spaces: the bar above the page changes color together with the page coming in and the last one going, not
  at once before it.

## [0.9.14] - 2026-12-09

The bar above the page takes the color at the page's top edge as it scrolls; a chosen space color can follow the Mac's
light and dark; big pages don't stall in their first seconds; Site Controls' tiles are Share, Screenshot, Print,
Install as App and Developer Mode.

### New

- Every button's hover and press are the AI chat's soft neutral wash, in the sidebar, the bars and the panels alike.
- Settings and History no longer keep the gear in the sidebar's bottom bar; the back arrow closes them.
- Site Controls' row of action tiles is Share, Screenshot, Print, Install as App and Developer Mode (and Picture in
  Picture on a page with a video): Copy Link, Translate and Reader are in the bar's own buttons, the ⋯ menu and This
  Site's Always translate.
- The bar above the page takes the color at the page's top edge as it scrolls, as Chrome's and Safari's toolbars do: a
  dark site header (Amazon's) tints it dark while it's there, and the page's own color once it has scrolled away,
  softly. Scrolling down from the top it goes straight to the page's own color; scrolling back up it follows the top
  edge. A page's own progress bar along the top is looked through, and a page whose top is a picture or gradient keeps
  the page's color.
- A new Follow Mac switch under Shade in the space editor: a color you chose with a shade of its own can still go
  light and dark with the Mac, keeping a shade for each look (kept readable under the window's text), instead of
  staying dark. Spaces you already set keep their shade until you turn it on.

### Fixed

- The bar above the page no longer flashes dark for a frame as a header comes back on scrolling up (WebKit's own color
  extension over the bar's band is off), and after a swipe to another space that was called off, or a switch, the bar
  keeps the color and the ink it had instead of dark ink on a dark bar.
- Switching spaces no longer makes the bar blink: its icons and address took the new color a moment after the bar did,
  and all but vanished meanwhile.
- The address in the bar fades out with a switch to a space with no page (its empty page has a field of its own),
  and comes back with a page.
- Amazon's product pages (and other big pages) no longer stall while you scroll in the first seconds after they open: the
  cookie-banner search ran its few hundred rules in one go, over and over, which stalled the page for tens of
  milliseconds each time. It now looks in small chunks, stops once it finds a banner, and tries 10 times, not 20.
- Closing the command bar over the address capsule (Esc, or a click away): the capsule's color comes back with the
  address sliding in, not in the last few frames, and its link, Translate and Site Controls glyphs are light on the
  dark bar first, then darken with it, as the text does.
- ⇧⌘D (Dark Pages) no longer changes the color of the slid-out sidebar: a see-through space's color lay thin over a
  dark page and thick over a light one, so the sidebar turned gray. It keeps the space's color over any page.
- Translate and Site Controls at the capsule's end stay put while you swipe or switch between spaces, instead of
  fading out and back in.
- ⌘T right after clicking the address no longer leaves the capsule's link, site name and Translate on the new tab
  bar's top line.
- The back arrow's turn in Settings no longer slides toward the top right; the glyph turns about its middle.

## [0.9.13] - 2026-12-08

The address in the bar is a capsule again, with the command bar opening in it on ⌘L and over the page on ⌘T; the
chat beside the page is written in a card with its model, microphone and send in a row; new tabs open on top.

### New

- The site's name sits in a field again, a rounded capsule in the bar's middle, in the manner of Safari: the link
  button at its start, Translate, Reader and Site Controls inside its end. Clicking it or ⌘L opens the command bar
  right in the capsule, the address coming from where the name was and going back to it on Esc, with the page's icon
  at its start; ⌘T opens the bar in the middle of the page, as before. Split view's panes and Kavoom Mini have the
  same capsule.
- ⋯ at the bar's end is Kavoom's own menu, as Chrome has it: new tabs and windows, History, Downloads, Passwords,
  Extensions, Print, Save Page As, Find, Settings, Developer and Help, with their shortcuts. It takes the place of the
  developer tools' own ⋯ and shows their notices.
- With the sidebar hidden, Downloads stands in the bar after Reload while a download is coming, its ring filling, and
  goes quietly once it's done; the list and a finished download's row open under it.
- A finished download is said by the Downloads button itself: the arrow drops into the circle and a green check
  draws itself in its place.
- The chat beside the page is written in a card in the capsule's fill: the text above, and under it a row with +, the
  model, the microphone and send (a glass button in the space's color). + opens a menu to add a picture from a file
  or take the page in or out of the question, and the model's menu moved down from the header. The light that runs
  along the field when you start typing runs along the card's foot, as it does along the address.
- Settings and History close from Downloads' place, at the end of their title line.

- Every button standing on its own lights up as a circle under the pointer, the space dots and pinned extensions too.
- The address capsule is rounded as the command bar's panel is when it opens over it, so it turns into the panel
  corner for corner.
- The bar's buttons stand an even way apart, and Reload's stop keeps its place while a page loads.
- The thin line before the pinned extensions is gone, and a download's row can no longer be swiped away.
- New tabs open on top, right under + New Tab, until you choose otherwise in Settings › Tabs › New tabs open: a page
  you open from the command bar lands where you pressed New Tab, not below the tab you were on.
- After a swipe between spaces the sidebar lands no faster than it moves in a switch of its own (a width in 0.2 to
  0.3 s): a hard flick used to carry on at the fingers' speed and the lists flew across in a tenth of a second.
- Pointing at a sleeping tab in the sidebar no longer wakes it: it wakes when you click it. A live one is still drawn
  ahead.

### Fixed

- A page you open yourself from the command bar no longer joins the link group of the tab it opens beside.

## [0.9.12] - 2026-12-07

A calmer bar above the page, with the site's name in its middle and its buttons always at hand; a page's load is a
quiet beam under the name, and with the sidebar hidden, downloads show in the page's corner.

### New

- The welcome window's import step always offers Import from a file…, under the browsers: a password manager's
  export, a bookmarks file, or Safari's or Dia's export come over from there.
- The bar above the page is calmer, in Safari's manner: the site's name sits in its middle, with a link button before
  it that copies the page's address (⇧⌘C), and clicking the name opens the command bar. Translate, Reader, Site
  Controls and the extensions you pinned stay at the bar's end, always in sight, with a thin line between Kavoom's
  buttons and the extensions, and a hairline runs along the bar's foot. Kavoom Mini and split view's panes match it,
  and Settings and History cover the bar.
- A page loading is a quiet beam of light running along the foot of the site's name, in the space's colors.
- Translate is on every page; on a page already in your language it says so.
- With the sidebar hidden, a download comes to the page's top corner and its row shows there. While it's coming it
  folds to a small round button whose ring fills as it comes; point at it to see the row again. When it's done, the
  row says Just downloaded with a green check and slides away, and a download done in the background shows the same
  row instead of a notice. ⌘J opens the list in that corner.
- Folders can have an icon of their own in place of the stack, chosen first in their color row. Space and folder
  colors are a step brighter.
- Pointing at a space's dot at the sidebar's foot shows its name. Downloads sits by the space's name, + at the end of
  the sidebar's foot, which is a little larger, and the + menu opens above it.
- Pinned tabs are simpler: − puts an open one to sleep, × unpins one that isn't open, no outline marks a loaded one,
  and there's no button or menu item to go back to the page a tab was pinned with.
- An extension you install is pinned to the bar while there's room. In Site Controls the page's actions are a row of
  tiles, and the Extensions section starts folded.
- The icon picker has its search on top, a switch between Icons and Emoji, and buttons for a picture from a file or a
  link.
- Reader's button is off at first: Settings › Appearance › Reader button brings it back. Spelling isn't corrected as
  you type unless you turn on Settings › General › Correct spelling automatically.

### Fixed

- YouTube's Loop stays on. It went off whenever the page loaded the video again: when an ad blocker's fix for a
  stalled stream reloaded it, or when the tab came back from sleep, so the video ended and the next one played.
- A scroll over a panel (Downloads, Site Controls, a menu) no longer scrolls the page under it.
- A pinned tab always shows its page's title, never its address.

## [0.9.11] - 2026-12-06

Control+Tab keeps to the space you're in, and translation can use any of the AI service's models.

### New

- Control+Tab stays in the space you're in unless you turn off Settings › Tabs › Control+Tab stays in the space,
  which shows every space's pages, a row each.
- Settings › Translation › Translate with lists every model of the AI service you connected, so translation can
  use a quicker or a larger one than the chat; until you choose, it uses the chat's.

## [0.9.10] - 2026-12-06

Switching spaces, swiping between them and sliding the sidebar out stay smooth, on large displays and over a playing
video too, and pages show wide-gamut colors as fully as the display can.

### New

- Pages, their pictures and their video show wide-gamut (Display P3) colors as fully as the display can, instead of
  clipped to sRGB. Everyday colors look as before.

### Fixed

- Switching spaces, and swiping between them with the sidebar slid out, drops far fewer frames: the sidebar's lists
  no longer hold up the screen as they slide and fade, and the window answers sooner after each switch.
- The sidebar sliding out over the page, and back, starts and stops without a hitch; showing and hiding the docked
  sidebar drops far fewer frames.
- Landing on a space no longer stalls, even back on a page left a while ago or whose video went to the mini player:
  a page reading its language, getting Reader ready or loading a link ahead waits until the switch has landed.

## [0.9.9] - 2026-12-06

The AI chat's replies light up as they come and its field glows a moment as you click in; whatever is fixed as you
type lights up everywhere, and more words typed in the wrong layout are fixed; Control+Tab shows a row for each space,
switches look like the Mac's own, and translation can use the chat's AI.

### New

- The AI chat's replies come in as if typed: each character lights up and settles into the text, and the chat follows
  a long reply down smoothly. Its field glows round the edge for a moment as you click into it, checks and corrects
  spelling as other text fields do, and ↑ and ↓ bring back the questions you asked in that chat.
- In a split or tile group, the chat's next question takes every page of it along, each named, the one you're in
  first. The line over the field names them all, and one × keeps them out.
- Tables in the chat's replies are rounded cards with columns as wide as their words need, and a long word that
  doesn't fit breaks between syllables, with a hyphen.
- The Translate card for selected text has a menu for the language to translate into, which becomes the one pages are
  translated into too. With an AI service connected for the chat, Settings › Translation › Translate with can send
  pages and selected text to it instead of using Apple's translation on the Mac; the setting says where the text goes.
- Words fixed for the keyboard layout, and words macOS corrects as you type, light up as they're replaced: in the
  command bar, Find, the chat and the fields of web pages. The chat's field fixes the layout as you type too. More is
  fixed now: words with letters on punctuation keys (“uhf;lfyt” for “граждане”), words the Mac's Russian dictionary
  lacks (“ujnjdrf” for “готовка”), and runs of short words (“Ш пщ ещ еру school” for “I go to the school”).
- Control+Tab shows each space's pages in a row of its own, named, in the sidebar's order of spaces. A quick
  Control+Tab still goes to the page you were just on, wherever it is; held, ← and → move along a row and ↑ and ↓
  between spaces. Settings › Tabs › Control+Tab stays in the space keeps it to the space you're in.
- Switches look like the Mac's own on macOS 26: a pill of a knob that turns to glass while held and can be dragged
  across, the trackpad tapping as it crosses the middle.

### Fixed

- Kavoom could crash as the pointer moved over a page whose tooltip had just changed.
- On a page zoomed in with a pinch, two fingers sideways pan it to its edge first; only there do they go back or
  forward.
- Editing the address with the sidebar slid out over the page tucks the sidebar away first, instead of opening over
  its top, and switching spaces puts away an address you were editing.
- Tables in the chat's replies were missing their right edge.

## [0.9.8] - 2026-12-06

Words typed in the wrong keyboard layout fix themselves, a page's video or sound downloads with yt-dlp, a loading page
glows round its address, and pages show sooner with ad blocking and dark pages on.

### New

- Text typed with the wrong keyboard layout on, like “ghbdtn” meant as “привет”, is fixed as you type, and the layout
  switches to the right one. In page fields (search boxes like YouTube's, chat boxes and Google Docs too) and Kavoom's
  own (the command bar, Find, names), a word is fixed once you type a space after it, along with short words before it
  like “z yt” for “я не”. The command bar also fixes the word you're typing when you pause, including one that leads
  to a site you've been to, like “нщгегиу” for youtube. Find fixes what you typed when it finds nothing on the page and
  the other layout's reading does. Delete or ⌘Z right after puts it back, switches back, and leaves those words alone
  from then on. Password fields, code editors and code are never touched, and Settings › General › Fix keyboard
  layout as you type turns it off. Edit › Transformations › Fix Keyboard Layout (⌃⌘L), or Fix Layout in a field's
  right-click menu, retypes the selection or the word before the cursor.
- A page loading shows as light drifting round the edge of its address field, white with the space's own color,
  rather than as a line along the top of the page: in the bar above the page, in the sidebar, and in each split pane's
  own field. It comes in and fades out slowly. YouTube's searches and videos, which change page without loading one,
  show it too, in place of YouTube's own red line. With the sidebar put away, or in a window without an address field,
  the line is still there; with Reduce Motion the light stays still.
- A page's video or sound can be downloaded with yt-dlp. On a page yt-dlp knows (YouTube, Vimeo, X, Instagram, TikTok,
  SoundCloud and some 1,600 more sites), or one with a video of ten seconds or more, a download button shows in the
  address bar beside Translate and Reader. It offers the best quality, a couple of smaller sizes, the sound alone, the
  sound as MP3 and the whole playlist. The download goes into the Downloads list with its progress, speed and time
  left, Cancel and Show in Finder. Only the page's own site's cookies go along, so videos you can watch signed in
  download too. Higher quality and MP3 need ffmpeg. With no yt-dlp on the Mac, the button offers to install it from
  yt-dlp's GitHub releases, checked against its checksums, and keeps that copy up to date. Live streams can be
  recorded too: from now, from their start when they began in the last few hours (YouTube, Twitch), or as sound only,
  until you stop the recording, which keeps what was recorded. A stream or premiere still to come is downloaded once
  it starts, and its row in Downloads says when.

### Fixed

- With dark pages on, light pages no longer freeze for a moment as you come back to their tab, or a few seconds
  after they load. Kavoom looked again whether such a page had gone dark on its own each time, turning Dark Reader's
  style off and on, a fifth of a second or more on a big page; it now looks only when the page's own style says its
  look may have changed. Pages also take about a third less work to darken as they load.
- With ad blocking on, pages show up to half a second sooner (The Guardian's front page: 0.4 s → 0.24 s). WebKit went
  through all 24,000 of the lists' rules for hiding things on named sites on every page, though only a handful ever
  name its site; Kavoom now puts on each site's pages only the hiding for that site. Links are no longer hidden
  everywhere by their address alone, which kept a page with as many links as a long Wikipedia article busy for three
  quarters of a second.
- An article no longer spends up to 0.4 s of its page's time, just after loading, being read ahead for Reader. It's
  read when the pointer comes to Reader's button, or as Reader opens, and before its page is translated, so Reader
  still shows it as written.
- With dark pages on, frames too small to see (hidden helper pages, one-pixel trackers) no longer run Dark Reader.
- A link's page is loaded ahead once the pointer has rested on the link for a fifth of a second, rather than 60 ms,
  so pages aren't loaded one after another as the pointer slows over links while you read. In Low Power Mode, or with
  the Mac running hot, only a press on the link does.
- Find on page, a toast such as the offer to translate, and a site's questions move along with the page as the AI
  chat opens or closes beside it, rather than waiting where they were and jumping when it's done.
- A finished or failed download says so by the Downloads button, where its panel opens, rather than at the top of the
  page: put the panel away mid-download, and the word comes from where it was.

## [0.9.7] - 2026-12-05

Large downloads come over several connections when that's faster, and the ready-made aria2 and Motrix rules are
gone.

### New

- Large downloads can come over several connections at once, as download managers do. Kavoom starts with one and
  adds more, up to eight, only while that makes the file come faster: it helps most with far-away servers (one in
  Sydney came about three times as fast) and changes nothing where one connection already fills your line. A server
  that says it's had enough gets fewer. A download under way when Kavoom quits unexpectedly is listed again, to go
  on from where it was. Settings › Downloads can turn it off.

### Fixed

- Add Rule no longer offers ready-made rules for aria2 and Motrix. aria2 has known flaws, one of them unfixed
  (CVE-2026-8367), and these rules handed it your sign-in cookies. Rules made from them before stay as they are.

## [0.9.6] - 2026-12-05

Pins keep the names you give them, a crash in the sidebar is gone, and updates show within the hour.

### New

- Kavoom looks for updates every hour, and at launch and on wake when it's been an hour, so a new version shows on
  the sidebar card within about an hour of its release.

### Fixed

- Pin This Page names the pin after the page it now keeps, without a count like YouTube's "(2)", unless you named
  the pin yourself. The note after closing a pinned tab names the page you were on.
- A name you give a tab or a pinned tab stays: it comes along when you pin the tab or unpin it, and nothing puts a
  page's name in its place.
- A crash that could come as the pointer moved over the sidebar, where a row put its tooltips back on every
  layout.

## [0.9.5] - 2026-12-05

Fixes from a security review of the whole app.

### Fixed

- AI chat: a reply shows as pictures only the addresses the AI was given, the page's own pictures and its picture
  search. Any other picture it writes is a link and isn't loaded, so a page can't use the reply to send what the AI
  read anywhere.
- AI apps: an app can no longer get a saved password filled with the keys it presses, or read a password a page shows
  as text. Kavoom takes no screenshot while one shows, and refuses selectors that look at a field's value.
- Extensions can't run user scripts on local files or open local files in a tab.
- Fill from My Card says which fields the form takes from your card, like name, email and phone, and fills only those.
- Load pages ahead loads only the page's own links, never those of a frame from another site in it, like an ad.
- Ask before a site downloads files also covers downloads a page starts without a click.
- Download rules: a page can't get another site's cookies handed to your download app.
- An OpenAI-compatible service's key goes only to the server it was given for. After changing the server address,
  enter the key again.
- Only the page itself can ask to use WebRTC, not a frame from another site in it.
- Updated ad-blocking lists.

## [0.9.4] - 2026-12-05

The first public release. Download the DMG, drag Kavoom to Applications, and from here on it updates itself.

### New

- A browser for macOS on the WebKit that ships with the system: no Chromium, no Electron, small, and its engine's
  security fixes arrive with macOS updates.
- Spaces, each with its own color and, if you like, its own profile; pinned tabs, folders and favorites in a sidebar
  that carries back, forward, reload and the address.
- Your tabs, pins, bookmarks, history and passwords come along from Arc, Chrome and the browsers built on it, Safari,
  Firefox and Orion.
- Extensions from the Chrome Web Store, ad and tracker blocking built in, cookie pop-ups answered for you, and dark
  pages.
- Passwords in your Keychain, synced by iCloud Keychain and unlocked with Touch ID.
- Sites as apps of their own, Kavoom Mini for links from other apps, and Reader.
- Forked from [Zigzag](https://github.com/ZigaoWang/zigzag) at 8fe5839.
