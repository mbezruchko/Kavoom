# Download rules

Settings › Downloads decides where a file goes after Save downloads to. It has two lists:

- **File Types** send files of a type to a folder of their own, or open them in your Mac's app once they're saved.
- **Hand Off Downloads and Links** hand a download, or a link you click, to another app or service instead of saving
  it in Kavoom.

Both are one list underneath, tried from the top, and the first entry that fits takes the file. File types always
come first: Settings shows them above the handoff rules, and a new file type goes after the other file types and
before the first handoff rule, so a catch-all handoff below can't take a file a type has already claimed. Each entry
can be switched off without being deleted, and moved up or down. Whatever nothing matches is saved where downloads
go, as before.

**Test a Rule**, at the bottom, takes a link or a file's address and says which entry would take it, and what it
would do.

## File types

Add File Type… asks for one or more extensions, like `pdf, epub`, and what happens to those files:

- **Save** writes them to the folder you choose.
- **Open** saves them where downloads go, then opens them in the app your Mac uses for that type, the one a
  double-click in Finder would open.

Open works only for safe types. Apps, scripts, installers, disk images, archives, plug-ins, web pages and links to
other places (`.webloc`, `.inetloc` and the like), Office files with macros and `.mobileconfig` profiles are always
just saved, never opened. A file with no extension is never opened either. Kavoom checks the extension against its
own list and against what macOS says the type is, and a name like `file.tar.gz` counts as an archive. An Open entry
for one of these types, from a hand-edited rules file say, doesn't run: the file is saved as if the entry weren't
there, and a later entry can still decide where it goes.

A file type matches a download by its file name, never a link, since a link has no name yet. In a private window,
Save still applies; Open only runs there when **Run in private windows** is on for that file type.

## Handoff rules

A handoff rule is one match and one action.

### What a rule matches

A rule applies to downloads only, or to links and downloads. It matches the address by:

- **Starts with**, **Contains** or **Ends with**, with **Match case** off by default.
- **Regular Expression**, for the cases the three plain kinds can't say. A regex that doesn't compile is kept as typed
  but never matches, so a half-written rule can't catch anything.
- **Any address**, the catch-all at the bottom of a list when it is used at all.

With several rules, the first match wins. Whatever no rule matches is saved by Kavoom exactly as before.

The ready-made rules for rTorrent and yt-dlp catch **downloads only**: a file a page sends, or one you
download, is handed to the service. A link you merely click is not, even if it is a magnet or a video page. Make a
rule that applies to links and downloads if you want that, and choose what it sends to. The ready-made rules for mpv
and IINA are the exception: they catch links and downloads whose address contains `youtube.com/watch`, so a
YouTube video opens in the player.

### What a rule does

Add Rule lists the ready-made rules first. **Custom…** holds the four actions below, for a rule of your own.

- **Open App** opens the link in the app at the path chosen in the rule. **Choose…** lists the apps in your
  Applications folders, and Choose an App… picks one kept anywhere else.
- **Open URL** opens a URL the rule builds, such as `mpv://{encoded_link}`. This is how a scheme another app handles is
  reached.
- **Run Script** runs an executable, with every value as its own argument or environment variable. A `.sh` file is run
  by `/bin/sh`; anything else must be executable. Kavoom never builds a shell line, so `&`, `;`, `$()` and quotes in a
  URL arrive as part of one argument, not as commands. Scripts can live in Kavoom's Scripts folder, which **Choose… ›
  Show Scripts Folder** opens: a script there is named in the rule by its file name, like `yt-dlp.sh`, and any other
  script by its full path.
- **JSON-RPC** or **XML-RPC** sends the link to a service such as rTorrent. The endpoint and method are literal, as
  an app's or script's path is. An optional token is kept in the Keychain, never in the rules file.

There is no ready-made rule for aria2 or Motrix, which runs aria2 inside: aria2 has known flaws, one of them unfixed
(CVE-2026-8367: it doesn't check that a server's certificate was issued for a server), and such a rule would hand it
your sign-in cookies. A JSON-RPC rule of your own can still reach it.

The executable path, the script path, the endpoint and the method are **literal**. A page can fill the values a rule
passes along, but it cannot choose what runs or where the values are sent.

### Values and tokens

An Open URL template, a script's arguments and a service's parameters may use:

| Token | Value |
| --- | --- |
| `{link}` | The address the rule caught. |
| `{encoded_link}` | The same, as one query value. |
| `{host}` | The address's host, such as `www.google.com`. |
| `{path}` | Its path, percent-encoded as the address has it. |
| `{query}` | Its query, without the `?`. |
| `{referrer}` | The page that linked to it. |
| `{cookies}` | A `cookies.txt` file written for this one handoff. |
| `{cookie_header}` | A `Cookie:` header, for a service that takes one. |
| `{filename}` | The download's name, or a safe name made from the address. |
| `{mime}` | The file's media type, where there is one. |
| `{space}` | The name of the space the tab is in. |

A script also gets `KAVOOM_LINK`, `KAVOOM_REFERRER`, `KAVOOM_FILENAME`, `KAVOOM_MIME`, `KAVOOM_SPACE`,
`KAVOOM_COOKIES` and `KAVOOM_COOKIE_HEADER` where they apply. A JSON-RPC or XML-RPC rule may use `{secret}` in its
parameters for the token kept in the Keychain; a script is not given the token.

### Cookies

A rule that names `{cookies}` or `{cookie_header}` gets the tab's cookies from its own profile, never another
profile's. They are read for the target only when the target is the page's own site, or when you clicked the link
that led there. A download a page starts on its own, or one from the context menu, is treated as not clicked, so it
gets no cookies. A page that names another site on its own gets none of this site's cookies, whichever rule it names.
A JSON-RPC or XML-RPC rule also gets them only when its endpoint is on this Mac: a remote service is reached without
the site's sign-in.

The cookie file is made in a private temporary folder, readable by its owner only, and removed once the app or script
has had its moment to read it.

### Before a handoff

A rule asks before it hands anything off, on the same card over the page that a site's other questions use:
**Hand Off**, **Open in Browser** (or **Save in Kavoom** for a download), or **Don't Allow**, with a close button for
"not now". The answer holds for the page that asked, so a link and the download it starts ask once. Open in Browser, or Save in Kavoom, leaves the link or download exactly as it would have
been without the rule. Don't Allow refuses it: a link goes nowhere, and a download is not saved.

A question is only asked where it can be seen: in the page in front, in a window that is visible and front. A page's
earlier answer still holds in a background tab or a window behind another; where it has no earlier answer, a new
question is not asked there, and the link or download carries on as if no rule had matched. A pop-up window never asks:
its links and downloads are always handled by Kavoom itself.

### Private windows

A rule stays out of private windows unless **Run in private windows** is turned on in its own sheet. Off, a private
window never asks and never runs the rule; the link or download carries on as if no rule had matched. A private
window's address, and the cookies a rule names, are what that promise protects.

## A page's video or audio

Apart from the rules, the address bar has a **Download Video or Audio** button, beside Translate and Reader. It shows
on a web page yt-dlp has a site extractor for (a YouTube or Vimeo video, a tweet, a reel, a SoundCloud track), and on
any page with a video of ten seconds or more. Nothing runs to decide that: Kavoom reads yt-dlp's own address patterns
once per yt-dlp version, from the yt-dlp installed, and keeps them in its Tools folder. Until it has them, or with no
yt-dlp yet, a short list of the best-known video sites stands in. A site's front page never shows the button.

A click asks yt-dlp what the page has, with the page's cookies, and offers a few choices: the best quality, a couple
of smaller sizes, the sound alone (M4A where the site has it), the sound as MP3, and the whole playlist when the page
is one, or is in one. Putting the best picture together with its sound, and making an MP3, needs ffmpeg; without it
only what comes as one file is offered, and the panel says so. A video locked behind DRM offers nothing, and the
panel says why: the site isn't supported, wants you signed in, the video is gone, and so on. What yt-dlp said is kept
for ten minutes, so the panel opens again at once.

A live stream can be recorded: **Record from Now** records until you stop it or the stream ends, and **Record Audio
Only** records just its sound. **Record from the Start** (`--live-from-start`) is offered too where the site allows it
(YouTube, Twitch, TVer, mellow-fan) and the stream began within the last four hours, so a stream that has run for days
never comes all at once. A stream or premiere still to come offers **Download When It Starts**: yt-dlp looks again
every minute (`--wait-for-video 60`) and records it from its start once it's on; its row says it's waiting, and when it
is to start. A stream that has ended downloads as any video does. Recording needs ffmpeg.

While it records, the row shows how much has come and for how long, and its button is **Stop Recording**. Stopping
interrupts yt-dlp as Ctrl-C would: it has ffmpeg finish the file with what it has and puts it in Downloads, and the
row then shows the file. Should that take longer than a minute (and a second more per 100 MB recorded), it's stopped
outright and the row says the recording couldn't be finished. Quitting Kavoom finishes a recording the same way,
waiting up to ten seconds for it; one that isn't done by then is listed after the next launch as stopped. A download
still waiting for its stream is simply canceled.

The choice goes to Downloads like any download, into the folder downloads are saved to, named after the video's
title and its id, with its progress, speed and time left. Cancel stops yt-dlp, and ffmpeg if it was running, and
removes what had come so far. yt-dlp keeps its unfinished parts in a private temporary folder, never in Downloads, so
Try Again after a failure goes on from them. A download still coming when Kavoom quits stops, and is listed after the
next launch as stopped, with Try Again. A finished file is marked as downloaded from its page (Finder's Where From).

yt-dlp runs as a list of arguments, never a shell line, with `--ignore-config`, so your own yt-dlp config can't add
`--exec` or anything else that runs commands, and with its plugins turned off. It fetches 16 fragments at once
(`-N 16`). Kavoom looks for yt-dlp and ffmpeg where Homebrew, MacPorts and pipx put them (`/opt/homebrew/bin`,
`/usr/local/bin`, `/opt/local/bin`, `~/.local/bin`), since an app opened from Finder doesn't get your shell's `PATH`.

The cookies yt-dlp gets are the tab's own profile's, for the page's site only (its domain and that domain's
subdomains), written to a private temporary file only you can read and removed once yt-dlp is done. A private window's
page uses the private window's own cookies, and its downloads are listed only in private windows, as any download
there is.

With no yt-dlp on the Mac, the panel offers **Install yt-dlp**: Kavoom downloads yt-dlp's own build for the Mac
(`yt-dlp_macos`) from its latest GitHub release, together with that release's `SHA2-256SUMS`, and installs it in its
Tools folder only if the checksum matches. Once a week it lets that copy update itself (`yt-dlp -U`); a yt-dlp from
Homebrew or pip is left to them. Kavoom doesn't install ffmpeg.
