# Refreshing the site's pictures

The site shows Kavoom itself: every state of one window, captured from a Debug build. When the app's look changes,
capture again. Nothing here ships; it runs on a Mac with Kavoom's debug commands.

All pictures under `site/ui` and `site/shots` come from here: screenshots of Kavoom made by `cap.py` and encoded by
`encode.py`, public pages only, none of them generated.

1. **Build a copy with an id of its own.** `xcodebuild … -configuration Debug -derivedDataPath <dir> build`, copy the app
   somewhere else, set `CFBundleIdentifier` in its `Info.plist` to an id nobody uses, and sign it again
   (`codesign -f -s - --entitlements <with com.apple.security.get-task-allow> <app>`). It then shares nothing with
   Kavoom or Kavoom Dev, neither settings nor cookies. Once: `defaults write <id> DefaultBrowserOffered -bool true` and
   the same for `ArchiveOffered`, or their offers end up in the pictures.
2. **Launch two**, day and night, each with its own data folder and channel, so they can be walked at once:
   `launch.sh <app> <data> <channel>`, and for the night one more argument, `-DarkPages always`. Then
   `<data>/ctl appearance light` (or `dark`), `<data>/ctl resize 1280 800`. They stay behind the windows you work in. To
   launch one again, remove `Running.lock` from its data folder first.
3. **Content.** `setup.sh <data>/ctl` makes four spaces from public pages: pins, folders, groups and tabs. The night copy
   can start from a copy of the day's data folder. For Downloads, serve three files from this Mac, open them one after
   another, and in the copy's `Downloads.json` put the addresses they really come from.
4. **Every state**, as PNG: `uv run --no-project --with pillow python cap.py <data>/ctl site/ui/states.json <captures>
   <day|night> <step> [Space …]`, steps `sb`, `pg`, `settings` and `shots` (what each does is in the script). `states.json`
   is the site's own: every state is checked against it, so new pictures always lie under the buttons already there. The
   sidebar's walks run at 150% of the interface: three pixels to a point, where a window has two. Lines with `!!` are
   states that didn't come out. Settings holds what the copy holds: look through its pages before publishing them,
   for anything of yours and for what no released Kavoom has yet (take that row out of the capture).
   Don't call `clearhover` (it previews Clear and fades the tabs) or `settingsbottom` without `column` (it crashes).
5. **The site's pictures**: `uv run --no-project --with pillow --with numpy python encode.py <captures> site <day|night>
   <step>`, the day first. One AVIF for each, at full color (4:4:4: with halved color, red words on a tint blur). It also
   writes where Settings' sections and the Downloads panel are into `states.json`.
6. **Prove it.** The window at rest and the stage (`site/spaces.js`) must show the same pixels: swipe slowly and let go,
   by day and at night, at 100% and 110%. Quit the copies by the pid in their data folders, and remove the id's defaults
   and its folders in `~/Library/{WebKit,Caches,HTTPStorages}`.
