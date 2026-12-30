# Third-party notices

Kavoom's code is licensed under the Apache License, Version 2.0; see [LICENSE](LICENSE). It builds
on, bundles, or is tested with the following works by others. Each stays under its own license, listed here
with its attribution. None of them is covered by Kavoom's license.

## Shipped in the app

### Sparkle

Software updates. Linked as a Swift package (`https://github.com/sparkle-project/Sparkle`, version 2.10.0 at
the time of writing; see `Package.resolved`) and embedded in the app as `Sparkle.framework`.

License: MIT, plus the external licenses for the code Sparkle itself includes. The full text, from
[Sparkle's LICENSE](https://github.com/sparkle-project/Sparkle/blob/2.10.0/LICENSE):

```
Copyright (c) 2006-2013 Andy Matuschak.
Copyright (c) 2009-2013 Elgato Systems GmbH.
Copyright (c) 2011-2014 Kornel Lesiński.
Copyright (c) 2015-2017 Mayur Pawashe.
Copyright (c) 2014 C.W. Betts.
Copyright (c) 2014 Petroules Corporation.
Copyright (c) 2014 Big Nerd Ranch.
All rights reserved.

Permission is hereby granted, free of charge, to any person obtaining a copy of
this software and associated documentation files (the "Software"), to deal in
the Software without restriction, including without limitation the rights to
use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of
the Software, and to permit persons to whom the Software is furnished to do so,
subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS
FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR
COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER
IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN
CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.

=================
EXTERNAL LICENSES
=================

bspatch.c and bsdiff.c, from bsdiff 4.3 <http://www.daemonology.net/bsdiff/>:

Copyright 2003-2005 Colin Percival
All rights reserved

Redistribution and use in source and binary forms, with or without
modification, are permitted providing that the following conditions 
are met:
1. Redistributions of source code must retain the above copyright
   notice, this list of conditions and the following disclaimer.
2. Redistributions in binary form must reproduce the above copyright
   notice, this list of conditions and the following disclaimer in the
   documentation and/or other materials provided with the distribution.

THIS SOFTWARE IS PROVIDED BY THE AUTHOR ``AS IS'' AND ANY EXPRESS OR
IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE
ARE DISCLAIMED.  IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR ANY
DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS
OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION)
HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT,
STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING
IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE
POSSIBILITY OF SUCH DAMAGE.

--

sais.c and sais.h, from sais-lite (2010/08/07) <https://sites.google.com/site/yuta256/sais>:

The sais-lite copyright is as follows:

Copyright (c) 2008-2010 Yuta Mori All Rights Reserved.

Permission is hereby granted, free of charge, to any person
obtaining a copy of this software and associated documentation
files (the "Software"), to deal in the Software without
restriction, including without limitation the rights to use,
copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the
Software is furnished to do so, subject to the following
conditions:

The above copyright notice and this permission notice shall be
included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,
EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES
OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND
NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT
HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY,
WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING
FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR
OTHER DEALINGS IN THE SOFTWARE.

--

Portable C implementation of Ed25519, from https://github.com/orlp/ed25519

Copyright (c) 2015 Orson Peters <orsonpeters@gmail.com>

This software is provided 'as-is', without any express or implied warranty. In no event will the
authors be held liable for any damages arising from the use of this software.

Permission is granted to anyone to use this software for any purpose, including commercial
applications, and to alter it and redistribute it freely, subject to the following restrictions:

1. The origin of this software must not be misrepresented; you must not claim that you wrote the
   original software. If you use this software in a product, an acknowledgment in the product
   documentation would be appreciated but is not required.

2. Altered source versions must be plainly marked as such, and must not be misrepresented as
   being the original software.

3. This notice may not be removed or altered from any source distribution.

--

SUSignatureVerifier.m:

Copyright (c) 2011 Mark Hamlin.

All rights reserved.

Redistribution and use in source and binary forms, with or without
modification, are permitted providing that the following conditions
are met:
1. Redistributions of source code must retain the above copyright
   notice, this list of conditions and the following disclaimer.
2. Redistributions in binary form must reproduce the above copyright
   notice, this list of conditions and the following disclaimer in the
   documentation and/or other materials provided with the distribution.

THIS SOFTWARE IS PROVIDED BY THE AUTHOR ``AS IS'' AND ANY EXPRESS OR
IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE
ARE DISCLAIMED.  IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR ANY
DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS
OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION)
HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT,
STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING
IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE
POSSIBILITY OF SUCH DAMAGE.
```

### Phosphor Icons

The icons to choose for a space, a folder or a page: every icon of Phosphor's regular weight, from the
[@phosphor-icons/core](https://github.com/phosphor-icons/core) package (version 2.1.1), gathered with their names
and tags into `Kavoom/Resources/phosphor-regular.json`.

License: MIT. The full text, from the package's LICENSE:

```
MIT License

Copyright (c) 2023 Phosphor Icons

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```
### Readability

Reader view. `Kavoom/Resources/Reader/Readability.js` and `Kavoom/Resources/Reader/Readability-readerable.js`
are Mozilla's Readability ([github.com/mozilla/readability](https://github.com/mozilla/readability)), the
engine behind Firefox's reader view, version 0.6.0, bundled unmodified.

```
Copyright (c) 2010 Arc90 Inc
```

License: Apache License, Version 2.0. The notice is kept in each file and in
`Kavoom/Resources/Reader/Readability-LICENSE.md`; the full license text is at
[apache.org/licenses/LICENSE-2.0](https://www.apache.org/licenses/LICENSE-2.0).

### Dark Reader

Dark pages. `Kavoom/Resources/DarkReader/darkreader.js` is the dynamic theme engine of
[Dark Reader](https://darkreader.org) ([github.com/darkreader/darkreader](https://github.com/darkreader/darkreader)),
from its `darkreader` npm package; `darkreader-fixes.config` is its site fixes
(`src/config/dynamic-theme-fixes.config`), unchanged. `darkreader.info.json` records the version both came from.

Changes made: `scripts/update-darkreader.sh` takes the package's proxy (`injectProxy`) out into
`darkreader-proxy.js`, unchanged, and changes `darkreader.js` in three places: it asks for the proxy with an
event instead of putting it into the page as an inline script, a style rule waiting on a picture that failed to load
keeps the picture instead of dropping it from its value, and a shorthand with a variable in it is read without its
"!important". Nothing else is changed.

License: MIT. The full text, from the package's LICENSE:

```
MIT License

Copyright (c) 2026 Dark Reader Ltd.

All rights reserved.

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

### AMD FidelityFX Super Resolution 1

Upscale videos. The two shader passes in `Kavoom/Resources/video-upscale.js`, EASU (scaling) and RCAS (sharpening),
are adapted from `ffx_fsr1.h` of AMD FidelityFX Super Resolution 1.0
([github.com/GPUOpen-Effects/FidelityFX-FSR](https://github.com/GPUOpen-Effects/FidelityFX-FSR)).

Changes made: ported from HLSL/GLSL to WGSL. Texels are read one by one instead of in gathers, the 16-bit paths
are left out, and a guard keeps divisions away from zero. RCAS's output takes the system's video gamma for
BT.709 video. The algorithms and constants are otherwise unchanged.

License: MIT. The notice is kept in the file; the full text, from the repository's license:

```
Copyright (c) 2021 Advanced Micro Devices, Inc. All rights reserved.

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in
all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT.  IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
THE SOFTWARE.
```

### llama.cpp

Search history by meaning. `scripts/build-llama.sh` builds [llama.cpp](https://github.com/ggml-org/llama.cpp)
(tag b11461) into a static library linked into the app on Apple silicon, with Metal. One change: an embedding context no
longer reserves room for logits it never produces (`scripts/llama.cpp-no-logits.patch`). Nothing else is changed.

License: MIT. The full text, from the repository's LICENSE:

```
MIT License

Copyright (c) 2023-2026 The ggml authors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

### EasyList, EasyPrivacy and the regional lists

Built-in ad and tracker blocking. `Kavoom/Resources/Blocklists/blocklist-ads.json.lzfse`,
`blocklist-regional.json.lzfse`, `blocklist-privacy.json.lzfse`, `regional-sites.txt.lzfse` (the sites the regional
lists name) and `site-hiding.json.lzfse` (the lists' hiding for named sites) are made from these lists;
`blocklist.info.json` records the versions they were made from.

- [EasyList](https://easylist.to/easylist/easylist.txt) and [EasyPrivacy](https://easylist.to/easylist/easyprivacy.txt)
  by The EasyList authors ([easylist.to](https://easylist.to)), and the regional lists published with them:
  [EasyList China](https://github.com/easylist/easylistchina),
  [EasyList Germany](https://easylist.to/easylistgermany/easylistgermany.txt),
  [EasyList Italy](https://easylist-downloads.adblockplus.org/easylistitaly.txt),
  [EasyList Spanish](https://easylist-downloads.adblockplus.org/easylistspanish.txt),
  [EasyList Dutch](https://easylist-downloads.adblockplus.org/easylistdutch.txt),
  [EasyList Hebrew](https://github.com/easylist/EasyListHebrew) and
  [IndianList](https://easylist-downloads.adblockplus.org/indianlist.txt). License:
  [CC BY-SA 3.0](https://creativecommons.org/licenses/by-sa/3.0/), as
  [easylist.to/pages/licence.html](https://easylist.to/pages/licence.html) gives it (they're also offered under
  the GNU GPL v3 or later; Kavoom uses them under CC BY-SA 3.0).
- [Liste FR](https://easylist-downloads.adblockplus.org/liste_fr.txt) and
  [Liste AR](https://easylist-downloads.adblockplus.org/Liste_AR.txt). License:
  [CC BY-SA 3.0](https://creativecommons.org/licenses/by-sa/3.0/).
- [EasyList Czech and Slovak](https://github.com/tomasko126/easylistczechandslovak) by tomasko126. License:
  [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/).
- [RU AdList](https://easylist-downloads.adblockplus.org/ruadlist.txt) and
  [RU AdList: Counters](https://github.com/easylist/ruadlist/blob/master/cntblock.txt) by Lain_13, dimisa and the
  RU AdList contributors ([github.com/easylist/ruadlist](https://github.com/easylist/ruadlist)). License:
  [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/).

Changes made: `scripts/update_blocklists.sh` downloads the lists, joins them into two groups (EasyList with the
regional lists; EasyPrivacy with RU AdList: Counters), converts the filters to WebKit content-blocker rules, writes
the regional lists' filters with a wildcard to a group of their own, for those regions' sites, writes
those that name no site so that they stop documents in frames but never a page itself
(`scripts/split_page_rules.py`), and compresses the results with LZFSE. Each converted WebKit content-blocker JSON is
an adaptation of the lists in it, licensed not under Kavoom's license but under CC BY-SA: `blocklist-ads.json.lzfse`,
`blocklist-regional.json.lzfse` and `regional-sites.txt.lzfse` under [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/) (as CC BY-SA
3.0 allows for an adaptation, and as the Czech and Slovak list requires), `blocklist-privacy.json.lzfse`
under CC BY-SA 3.0. Kavoom credits the lists in
Settings and in About Kavoom › Acknowledgments.

### Ghostery adblocker

Matching the community filter lists below against each site. `Kavoom/Resources/AdEngine/ghostery-adblocker.js` is
[@ghostery/adblocker](https://github.com/ghostery/adblocker) (version 2.20.3) by Ghostery GmbH, with the packages it
uses, bundled unmodified and unminified into one script by `scripts/update_ad_engine.sh`. It runs in a JavaScript
context of its own inside Kavoom; Kavoom's own code talks to it from a separate file
(`Kavoom/Resources/AdEngine/ad-engine.js`), which is Kavoom's, under the Apache License.

```
Copyright (c) 2017-present Ghostery GmbH. All rights reserved.
```

License: [Mozilla Public License, Version 2.0](https://mozilla.org/MPL/2.0/), for @ghostery/adblocker and the
@ghostery and @remusao packages bundled with it; MIT for tldts-core and tldts-experimental (Copyright (c) 2017
Thomas Parisot, 2018 Rémi Berson). The bundled script is the Source Code Form; the full license texts and the list of
bundled packages are in `Kavoom/Resources/AdEngine/ghostery-adblocker-LICENSE.txt`, which ships beside it.

### Autoconsent

Cookie banners. `Kavoom/Resources/Autoconsent/autoconsent.playwright.js` and
`Kavoom/Resources/Autoconsent/autoconsent-compact-rules.json` are DuckDuckGo's
[Autoconsent](https://github.com/duckduckgo/autoconsent), from its `@duckduckgo/autoconsent` npm package (its
`dist/autoconsent.playwright.js` and `rules/compact-rules.json`), bundled unmodified by `scripts/update-autoconsent.sh`;
`autoconsent.info.json` records the version. It runs in a script world of its own inside Kavoom; Kavoom's own code that
talks to it (`Kavoom/Web/CookieBanners.swift`) is Kavoom's, under the Apache License.

License: [Mozilla Public License, Version 2.0](https://mozilla.org/MPL/2.0/). The bundled files are the Source Code
Form; the full license text is in `Kavoom/Resources/Autoconsent/autoconsent-LICENSE.txt`, which ships beside them.

### Chrome extension API names

Filling in the Chrome extension APIs WebKit doesn't have. `Kavoom/Resources/Extensions/chrome-api.json` lists the
names of Chrome's extension namespaces, functions, events, constants and permissions, taken by `scripts/chrome-api.py`
from the type definitions in Google's [chrome-types](https://github.com/GoogleChrome/chrome-types) npm package, which
are built from Chromium's API schemas. Only the names are kept; none of the package's text or code is.

License: the chrome-types package is under the [Apache License, Version 2.0](https://www.apache.org/licenses/LICENSE-2.0).

### Public Suffix List

Telling one site from another (which part of an address is the site, as in `bbc.co.uk`).
`Kavoom/Resources/public_suffix_list.txt` is the [Public Suffix List](https://publicsuffix.org) by Mozilla and its
contributors, with comments removed; the source form is at
[publicsuffix.org/list/public_suffix_list.dat](https://publicsuffix.org/list/public_suffix_list.dat).

License: [Mozilla Public License, Version 2.0](https://mozilla.org/MPL/2.0/).

### HSTS preload list

Knowing which sites may only be reached over a secure connection, so their certificate warnings have no way past.
`Kavoom/Resources/hsts_preload.txt` is made by `scripts/update-hsts-preload.py` from Chromium's
[transport_security_state_static.json](https://chromium.googlesource.com/chromium/src/+/main/net/http/transport_security_state_static.json):
only the host names of its `force-https` entries are kept, one a line, `=` before a name whose subdomains aren't
covered. Taken from Chromium at `ae2874435a43aeef98ad724bcd90b06d07d1d8c8`.

License: BSD-style, from [Chromium's LICENSE](https://chromium.googlesource.com/chromium/src/+/main/LICENSE):

```
Copyright 2012 The Chromium Authors

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions are
met:

   * Redistributions of source code must retain the above copyright
notice, this list of conditions and the following disclaimer.
   * Redistributions in binary form must reproduce the above
copyright notice, this list of conditions and the following disclaimer
in the documentation and/or other materials provided with the
distribution.
   * Neither the name of Google LLC nor the names of its
contributors may be used to endorse or promote products derived from
this software without specific prior written permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS
"AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT
LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR
A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT
OWNER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL,
SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT
LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE,
DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY
THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
(INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
```

### Chrome DevTools colors

The Web Inspector's look (`Kavoom/Resources/inspector-theme.css`; Settings › Developer › Custom DevTools theme turns
it off) uses the color values of Chrome DevTools' design tokens (`design_system_tokens.css` in Chromium), resolved
for its light and dark themes. Only the values are taken; none of Chromium's code is.

License: BSD-style, Chromium's, in full under the HSTS preload list above.

### Top-level domains

Telling an address from a search in the address bar. `Kavoom/Resources/tlds.txt` is the list of top-level domains
published by the [Internet Assigned Numbers Authority](https://www.iana.org/domains/root/db)
([data.iana.org/TLD/tlds-alpha-by-domain.txt](https://data.iana.org/TLD/tlds-alpha-by-domain.txt)), lowercased.
IANA publishes it freely, without restrictions on its use.

## Downloaded by the app, not shipped

Kavoom doesn't include these. Each Mac downloads them from their publishers, and keeps them in Kavoom's own folder in
Application Support: the filter lists when Kavoom starts and again as they expire, as any ad blocker's users do; the
model once, while its setting is on.

### EmbeddingGemma 2

Search history by meaning. The text model of Google DeepMind's EmbeddingGemma 2
([huggingface.co/google/embeddinggemma-2](https://huggingface.co/google/embeddinggemma-2)), as GGUF for llama.cpp,
quantized to Q6_K ([huggingface.co/mbezruchko/embeddinggemma-2-pastemind-GGUF](https://huggingface.co/mbezruchko/embeddinggemma-2-pastemind-GGUF),
made from [ggml-org/embeddinggemma-2-GGUF](https://huggingface.co/ggml-org/embeddinggemma-2-GGUF)). Downloaded once, at one
pinned revision checked against its SHA-256, while the setting is on, into Kavoom's folder in Application Support; Pastemind's
copy is used instead where it's installed and checks out.

License: [Apache License, Version 2.0](https://www.apache.org/licenses/LICENSE-2.0).

### uBlock Origin's filter lists

"uBlock filters", "uBlock filters – Quick fixes" and "uBlock filters – Unbreak", by Raymond Hill and the uBlock
Origin contributors ([github.com/uBlockOrigin/uAssets](https://github.com/uBlockOrigin/uAssets)), downloaded from
uBlock Origin's own addresses (ublockorigin.github.io, ublockorigin.pages.dev, cdn.jsdelivr.net). Kavoom uses their
scriptlet and site-specific hiding filters.

License: [GNU General Public License v3.0](https://github.com/uBlockOrigin/uAssets/blob/master/LICENSE). Kavoom
credits the lists in Settings › Privacy and in About Kavoom › Acknowledgments.

### RU AdList for uBlock Origin

"RU AdList for uBO only", the build of RU AdList uBlock Origin itself downloads, by Lain_13, dimisa and the RU AdList
contributors ([github.com/dimisa-RUAdList/RUAdListCDN](https://github.com/dimisa-RUAdList/RUAdListCDN)), downloaded
from its own addresses (cdn.jsdelivr.net, raw.githubusercontent.com). Kavoom uses its scriptlet and site-specific
hiding filters.

License: [GNU General Public License v3.0](https://github.com/dimisa-RUAdList/RUAdListCDN/blob/main/LICENSE).

### AdGuard Russian filter

The AdGuard Russian filter by the AdGuard team and the AdGuard filters contributors
([github.com/AdguardTeam/AdguardFilters](https://github.com/AdguardTeam/AdguardFilters)), in the build AdGuard makes
for uBlock Origin, downloaded from AdGuard's own addresses (filters.adtidy.org, raw.githubusercontent.com). Kavoom uses
its scriptlet and site-specific hiding filters.

License: [GNU General Public License v3.0](https://github.com/AdguardTeam/AdguardFilters/blob/master/LICENSE).

### uBlock Origin's scriptlets

The scriptlets those lists name, from [uBlock Origin](https://github.com/gorhill/uBlock) by Raymond Hill, as Ghostery
publishes them for its engine (cdn.ghostery.com/adblocker/resources/ublock-resources-json). Kavoom checks each
download against the SHA-256 Ghostery names it by, and runs them in the pages the lists name.

License: [GNU General Public License v3.0](https://github.com/gorhill/uBlock/blob/master/LICENSE.txt).

## Used to build, not shipped

### SafariConverterLib

`scripts/update_blocklists.sh` downloads and builds AdGuard's
[SafariConverterLib](https://github.com/AdguardTeam/SafariConverterLib) (v4.3.2) as a separate command-line
tool to convert the filter lists. It's licensed under GPL-3.0. None of its code is in this repository or in the
app; only the rules it outputs (above) ship.

### XcodeGen

[XcodeGen](https://github.com/yonaskolb/XcodeGen) generates `Kavoom.xcodeproj` from `project.yml`. MIT
license. A build tool only.

## Test fixtures, not shipped

### custom-progress-bar.crx

`KavoomTests/Fixtures/custom-progress-bar.crx` is an unmodified copy of the Chrome Web Store package for
"Custom Progress Bar for YouTube" (version 4.0.25, extension ID `nbkomboflhdlliegkaiepilnfmophgfg`, by
[custom-progressbar.com](https://custom-progressbar.com)). It's used only by `CRXPackageTests` to check that a
genuinely signed store package is accepted and a tampered one refused. It belongs to its authors, is not
covered by Kavoom's license, and is not part of the app. "YouTube" is a trademark of Google LLC. It isn't in this repository: the tests that use it are skipped without it.

### firefox-profile

`KavoomTests/Fixtures/firefox-profile` is synthetic: `scripts/make_firefox_fixture.py` writes it from NSS's
documented formats, with one made-up login. It contains no third-party code or real data.

## Names and marks

Kavoom mentions other browsers (Arc, Chrome, Safari, Firefox, Zen, Edge, Brave, Dia, Vivaldi, Opera, Comet, Helium, Yandex, Whale, Chromium, Thorium, Orion) to import
from them, and popular websites in onboarding and site search. Some site
icons are loaded from their owners' servers when shown. These names, logos and icons belong to their owners; their use here doesn't mean an
endorsement, and they aren't covered by Kavoom's license.
