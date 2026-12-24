<p align="center">
  <img src=".github/readme/icon-512.png" width="128" height="128" alt="Kavoom icon">
</p>

<h1 align="center">Kavoom</h1>

<p align="center">Web goes boom.</p>

<p align="center">
  <a href="https://github.com/mbezruchko/kavoom/releases/latest/download/Kavoom.dmg"><picture><source media="(prefers-color-scheme: dark)" srcset=".github/readme/macos-dark.svg"><img src=".github/readme/macos-light.svg" width="20" height="16" align="absmiddle" alt=""></picture><b>Download for macOS</b></a>
  &nbsp;·&nbsp;
  <a href="https://kavoom.pages.dev"><picture><source media="(prefers-color-scheme: dark)" srcset=".github/readme/link-dark.svg"><img src=".github/readme/link-light.svg" width="20" height="16" align="absmiddle" alt=""></picture>kavoom.app</a>
  <br>
  <sub>macOS 15.4 or later · Apple silicon and Intel · free and open source</sub>
</p>

A lightweight, open-source browser for macOS, built on the WebKit that ships with the system. It used to be called
Mn: its bundle identifiers (`com.mbezruchko.mn…`) and the label its saved passwords carry keep that name.

Kavoom is a fork of [Zigzag](https://github.com/ZigaoWang/zigzag) by Zigao Wang, forked at `8fe5839`. It's early:
expect rough edges. Once installed, it updates itself.

## How it's built

Kavoom is about 120,000 lines of Swift 6 and AppKit around `WKWebView`. There's no Chromium and no Electron: the
engine is the WebKit that ships with macOS, which is why the app is small and why engine security fixes arrive
with macOS updates.

| Part | How |
|---|---|
| **Pages** | One `WKWebView` per tab. Tabs you haven't used in a while can be suspended: the web view is released and the tab keeps its snapshot and state, then reloads when you come back. Private windows use a non-persistent data store. |
| **Extensions** | WebKit's web extension support (`WKWebExtensionController`, the reason for the macOS 15.4 minimum). Kavoom downloads the CRX3 package from the Chrome Web Store, checks its signatures, and loads it. Chrome APIs WebKit doesn't have (history, bookmarks, downloads, notifications, side panels, offscreen pages, web sign-in, tab audio, new tab pages, user scripts, proxies and more) are answered by Kavoom itself through a small bridge, checked against each extension's own permissions. A search engine an extension gives (`search_provider`) joins the choices in Settings, used only once you pick it. Native messaging connects the helper apps of 1Password and other extensions. |
| **Sandboxing** | Pictures and PDFs from websites are read in two sandboxed XPC helpers, `KavoomImageDecoder` and `KavoomPDFRenderer`, with no network and no file access, so a malformed image or PDF can't reach your passwords or profiles. The PDF viewer draws the pages the helper renders; the app never opens a site's PDF itself. |
| **Secure connections** | Certificate warnings say what's wrong under Details. A site that asked for secure connections only, by its HSTS header or on Chromium's preload list (bundled, about 95,000 names, read in place only when a warning needs it), gets no Visit anyway, as in Safari and Chrome. A site that asks for a certificate to identify you is offered the ones in your Keychain that it would take, as in Safari: add one by opening its .p12 in Keychain Access. |
| **Ad blocking** | EasyList and EasyPrivacy, with the regional lists that supplement them (RU AdList and its counters, EasyList China, Germany, Italy, Spanish, Dutch, Hebrew, Czech and Slovak, Liste FR, Liste AR, IndianList), converted ahead of time with SafariConverterLib into three content rule lists (`WKContentRuleListStore`): ads, trackers, and the regional lists' filters with a wildcard, used only on those regions' sites. Filters naming no site are kept off whole pages, as in the blockers the lists are written for; compiled once and cached. uBlock Origin's lists and the builds of RU AdList and AdGuard Russian for it, downloaded as they expire, are matched by Ghostery's adblocker engine in its own JavaScript context, and each page gets the scriptlets and hiding rules its site needs as it starts to load. |
| **Dark pages** | Dark Reader's dynamic theme and its site fixes, bundled, in a script world of its own. Pages are told the window is dark first, so a site with its own dark theme uses it and is left alone. |
| **Cookie pop-ups** | DuckDuckGo's Autoconsent and its rules, bundled, in a script world of its own. |
| **Passwords** | Saved as Keychain items, so iCloud Keychain syncs them and Touch ID unlocks them. Passkeys need Apple's browser passkey entitlement, which Kavoom doesn't have yet. Autofill is a small content script that only fills fields you can see. |
| **Import** | Reads each browser's own files: Arc's `StorableSidebar.json`, Chromium's bookmarks and SQLite history, Safari's `Bookmarks.plist`, Firefox's `places.sqlite`, Orion's `favourites.plist` and `history`. Chromium passwords are decrypted with the key from that browser's Keychain item, after macOS asks you. |
| **Your data** | Spaces, pins and favorites in `Library.json`, profiles in `Profiles.json`, open tabs in `Session.json`, history in SQLite (one file per profile), all under `~/Library/Application Support/Kavoom`. Writes are debounced and atomic, and a file that can't be read is set aside, never overwritten. |
| **Reader** | Mozilla's Readability, run in the page, shown in Kavoom's own typography. |
| **Web apps** | A site installed as an app is a small app of its own in `~/Applications/Kavoom Apps` that hands every launch to Kavoom, so the page runs in Kavoom with your sign-ins, extensions and blocking. |
| **Updates** | Release builds update themselves with Sparkle 2: each GitHub release carries the appcast, and every update is signed with Kavoom's EdDSA key as well as Developer ID and notarized. A ready update waits on a card in the sidebar and installs on Restart or quit. Debug builds never update. `scripts/release.sh` makes a release. |

The source is organized by feature: `Sidebar`, `Tabs`, `Web`, `Extensions`, `Passwords`, `Import`, `Profiles`,
`CommandBar`, `Desk` (every tab at once), `Peek`, `WebApps`, `Developer`, `MCP` (AI apps), `Settings`, `Window` and
`Design` (Kavoom's own drawn controls and design tokens). Over 2,000 tests cover importing, passwords, extensions,
address handling, history, AI apps and the security fixes.

## Privacy

No account, no analytics, no telemetry. Nothing about how you browse is sent anywhere. These are the only
connections Kavoom makes on its own, apart from the pages you open:

- **Search suggestions.** As you type in the address bar, the text goes to your search engine for suggestions,
  without cookies. Google, DuckDuckGo, Brave, Bing, Kagi and Ecosia offer them; with any other engine, nothing is
  sent. Turn them off in Settings › Search.
- **Site icons.** Icons come from each site itself, also for pinned tabs, favorites and imported bookmarks you
  haven't opened yet.
- **Filter lists.** At launch and then as they expire, every few hours to once a day, Kavoom downloads uBlock
  Origin's filter lists from uBlock Origin's own addresses (GitHub Pages, Cloudflare Pages or jsDelivr), RU AdList's
  from jsDelivr or GitHub, AdGuard Russian from AdGuard's filters.adtidy.org or GitHub, and the scriptlets from
  Ghostery's CDN. EasyList, EasyPrivacy and the regional lists ship
  in the app, as does Kavoom's own short list of site fixes; they aren't downloaded.
  The requests carry no cookies, and nothing about you or your browsing.
- **Extensions.** Installing one downloads it from the Chrome Web Store. At launch, at most once a day, Kavoom
  asks the store whether your extensions have updates, which sends their IDs and versions to Google.
- **Setup.** The welcome screens show a few site icons from Google's icon service and load Wikipedia's front page
  as a preview.
- **AI chat.** Off until you turn on Settings › AI Features › Chat about pages and connect a service: Anthropic's, or
  one that speaks OpenAI's API at the address you give (a server on your Mac, like Ollama, keeps it all on the Mac).
  Only when you send a message do your question, the page's text and the addresses of its pictures (every page's in
  a split or tile group, unless you keep them out), the first few of those pictures (with See pictures on) and what
  you selected go to that service, with your key, which stays in your Keychain. With Search the web on, Claude may
  search and read the web on Anthropic's side. With Find pictures on, the words the AI looks for pictures by go to Wikimedia Commons. Pictures
  shown in the chat come from where they are, without cookies. While Settings › AI Features shows, and when the chat
  opens without it, Kavoom asks the service for its list of models. Conversations stay in memory and are never saved.

Translation runs on your Mac, with Apple's on-device Translation, unless you choose the AI service you connected for
the chat in Settings › Translation › Translate with: then the text of the pages and selections you translate goes to
that service, with your key, and nothing else of the page. Fraudulent website warnings are WebKit's own,
the same as Safari's. Passwords stay in your Mac's Keychain and sync only through your own iCloud Keychain.
Help › Report a Problem writes a report you can read first, and nothing is sent unless you send it.

## Build from source

Requirements: macOS 15.4 or later, Xcode 26 or later, and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
brew install xcodegen
git clone https://github.com/mbezruchko/kavoom.git
cd kavoom
xcodegen generate
open Kavoom.xcodeproj
```

Run the **Kavoom** scheme. Debug builds run as a separate app, "Kavoom Dev" (`com.mbezruchko.mn.dev`), with their own
data, so they never touch your everyday Kavoom.

`project.yml` is the source of truth; `Kavoom.xcodeproj` is generated from it. To sign with your own team, change
`DEVELOPMENT_TEAM` and the `PRODUCT_BUNDLE_IDENTIFIER`s in `project.yml` and run `xcodegen generate` again.

Run the tests:

```sh
TEST_RUNNER_KAVOOM_TEST_VAULT=memory xcodebuild test -project Kavoom.xcodeproj -scheme Kavoom
```

## Feedback

- **Bugs and ideas:** [open an issue](https://github.com/mbezruchko/kavoom/issues/new/choose), or Help › Send
  Feedback… in the app.
- **Security problems:** see [SECURITY.md](SECURITY.md). Please don't post them in public issues.

## Contributing

Read [CONTRIBUTING.md](CONTRIBUTING.md) for how the project is built, tested and styled.

## License

Kavoom is licensed under the [Apache License, Version 2.0](LICENSE). It's based on Zigzag, copyright 2026 Zigao
Wang; see [NOTICE](NOTICE) and [TRADEMARKS.md](TRADEMARKS.md). Third-party work Kavoom uses is listed in
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
