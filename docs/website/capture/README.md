# Refreshing the site's pictures

The site shows Kavoom itself: every state of one window, captured from a Debug build. When the app's look changes,
capture again. Nothing here ships; it runs on a Mac with Kavoom's debug commands.

1. **Build and launch an isolated copy.** `xcodebuild … -configuration Debug -derivedDataPath <dir> build`, then
   `launch.sh <Kavoom.app> <fresh data dir>`: it uses its own data folder, the test vault, English and its own debug
   channel (`app.mn.debug.site`), so it never touches your data. Debug builds also share `com.mbezruchko.mn.dev`
   defaults with Kavoom Dev: note them first and put them back (address above the page on, Search suggestions off while
   capturing, dark pages off).
2. **Poster.** Compile `ctl.swift` (`swiftc -O ctl.swift -o ctl`); every command goes through it, outside the sandbox.
3. **Content.** `setup3.sh <ctl>` makes four spaces from public pages: pins, folders, groups and tabs. Name the two
   groups by hand if `groupname` isn't in the build (it is not in the repo: a four-line debug command beside
   `groupfold`); otherwise they are "New Group".
4. **Every state.** `cap.py` (`uv run --with pillow python cap.py [Space …]`): for each space, each page selected and
   each favorite, with every combination of open and shut folders and groups, it saves the sidebar and the page as WebP
   under `site/ui/`, the command bar's crop, and `states.json` with every control's place from the app's `layout`
   command. The paths at the top of the script are this machine's: change them. Never click (a click leaves the keyboard
   ring); it toggles with `togglefolder` and `groupfold`, selects with sendclick, and hands focus back through the
   command bar. Don't call `clearhover`: it previews Clear and fades the tabs.
5. **Static pictures.** `shoot6.sh` and `process2.sh`: day and night, the split and the command bar's query, with the
   traffic lights painted in an active window's colors.
6. **Night.** The site has a night of its own and shows the same states in the dark: `NIGHT=1 … cap.py` walks them again
   into `site/ui/night/` under the same names. The site reads places from the day's `states.json` alone, so the rows must
   be the same: compare the two `states.json`, then delete the night's. `shots/split-night` and
   `shots/command-bar-night` are `shoot6.sh`'s after `appearance dark`. Several copies, each with its own data folder and
   channel, can walk a space each. Settings can go in as launch arguments (`-DarkPages always -SearchSuggestions
   '<false/>'`), which leaves the shared defaults alone. GitHub showing its sign-in page means an old session in Kavoom
   Dev's cookies, which a copy shares: take that page in a new profile (`newprofile`, `spaceprofile`, `delprofile`).
7. **Wire and prove.** `wire.py <site>` puts the first state's pictures into `index.html`; run
   `impeccable embed-prompt --scan site` and give each new picture its origin.
