# Security

Kavoom is a browser and keeps people's passwords, so security reports matter a lot. Thank you for taking the
time to report one responsibly.

## Reporting a vulnerability

**Please don't open a public GitHub issue, discussion or pull request for a security vulnerability.** Report it
privately instead:

- **GitHub's private vulnerability reporting**: the repository's Security tab › Report a
  vulnerability, or [github.com/mbezruchko/mn-browser/security/advisories/new](https://github.com/mbezruchko/mn-browser/security/advisories/new).
  Only you and the maintainers can see it, and we can talk it through and work on the fix there.

Please include:

- What the issue is and what an attacker could do with it.
- The Kavoom version and build (Kavoom › About Kavoom) and your macOS version.
- Steps to reproduce it, as small as you can make them. A test page or proof of concept helps a lot.
- Whether it needs anything unusual: a particular site, extension, setting or a local attacker.
- How you'd like to be credited, if at all.

Please don't include real passwords or personal data in your report. Use test accounts.

## What to expect

Kavoom has one maintainer, so these are aims rather than promises:

- An acknowledgment, usually within a few days.
- An initial assessment, and a plan if it's confirmed, usually within two weeks.
- Updates as the fix progresses.
- Once the fixed version is out, a GitHub security advisory for the issue, and a line in the release notes. You're
  credited in both if you'd like to be.

Please give a reasonable time to fix the issue before disclosing it publicly; we'll agree on a date together.

## Supported versions

Security fixes go into the latest version on `main`. Please check the issue on a build from it.

## Scope

In scope: the Kavoom app and its code in this repository. That includes:

- The password manager, passkeys, autofill and import from other browsers.
- Extension support: installing from the Chrome Web Store or a folder, the Chrome APIs Kavoom adds, native
  messaging, and user scripts for script managers like Tampermonkey and Violentmonkey.
- AI apps over MCP: the local server, its key and how it's stored and copied, what tools can reach (private
  windows, passwords, Kavoom's own pages) and how page content is marked in tool results. AppleScript and
  JavaScript from Apple Events too.
- The sandboxed helpers that read pictures and PDFs from websites (KavoomImageDecoder and KavoomPDFRenderer).
- Secure connections: certificate warnings, Visit anyway, sites on the HSTS preload list, and trusting servers
  on this Mac in Developer Mode.
- Site permissions (camera, microphone, screen sharing, location, notifications, pop-ups, opening apps, WebRTC,
  JavaScript), the permission card that asks for them, and Protect IP address from WebRTC.
- Downloads, file types (Save and Open) and download rules, and links that open other apps.
- Private windows, profiles, Kavoom Mini and sites installed as apps.
- Content blocking, dark pages and cookie banner handling, including the filter lists and scriptlets Kavoom
  downloads.

Out of scope:

- Bugs in WebKit or macOS themselves. Report those to [Apple](https://security.apple.com).
- Bugs in third-party extensions or in websites.
- Attacks that need you to be tricked into doing something unusual (social engineering), someone using your Mac
  while it's unlocked, or pasting code into a page's console yourself (self-XSS).

If you're not sure, report it anyway.

## Safe harbor

We won't pursue or support legal action against anyone for good-faith security research that follows this
policy: test only against your own accounts and data, don't harm other people or their data, and give us the
time to fix the issue before you disclose it.
