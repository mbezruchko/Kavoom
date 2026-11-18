#!/bin/bash
# Builds Chrome's DevTools frontend at the commit pinned in DevToolsAdapter/frontend-pin.json and packs it the way Mn
# ships it: Mn/Resources/DevTools/devtools-frontend.tar.xz, reproducible byte for byte, without Lighthouse.
#
#   scripts/build-devtools-frontend.sh [build directory]
#
# The build directory (default ~/mn-devtools-build, or $MN_DEVTOOLS_BUILD) holds depot_tools and the checkout, a few GB,
# outside the repository. Needs git, python3, GNU tar (brew install gnu-tar) and xz.
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
pin="$repo/DevToolsAdapter/frontend-pin.json"
build=${1:-${MN_DEVTOOLS_BUILD:-$HOME/mn-devtools-build}}
out="$repo/Mn/Resources/DevTools/devtools-frontend.tar.xz"

commit=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["commit"])' "$pin")
command -v gtar >/dev/null || { echo "GNU tar is needed: brew install gnu-tar" >&2; exit 1; }
command -v xz >/dev/null || { echo "xz is needed: brew install xz" >&2; exit 1; }

mkdir -p "$build"
cd "$build"
if [[ ! -d depot_tools ]]; then
  git clone -q https://chromium.googlesource.com/chromium/tools/depot_tools.git
  (cd depot_tools && ./ensure_bootstrap)
fi
export PATH="$build/depot_tools:$PATH" DEPOT_TOOLS_UPDATE=0

mkdir -p devtools
cd devtools
[[ -d devtools-frontend ]] || fetch --nohooks devtools-frontend
cd devtools-frontend
git fetch -q origin "$commit"
git checkout -q "$commit"
gclient sync -D

# Lighthouse stays out: it bundles axe-core (MPL-2.0), and it needs protocol domains WebKit doesn't have. Its panel is
# registered by this one import, and nothing else in devtools_app depends on it. The only change made to Chrome's code.
entry=front_end/entrypoints/devtools_app/devtools_app.ts
git checkout -q -- "$entry"
grep -v "panels/lighthouse/lighthouse-meta.js" "$entry" > "$entry.mn" && mv "$entry.mn" "$entry"

gn gen out/Release --args="is_official_build=true"
./dt build -t Release
git checkout -q -- "$entry"

# What ships: every file Chrome packs into itself (devtools_resources.grd), minus Lighthouse.
gen=out/Release/gen/front_end
stage=$(mktemp -d)
mkdir "$stage/devtools-frontend"
python3 - "$gen" "$stage/devtools-frontend" <<'EOF'
import os, re, shutil, sys
gen, dest = sys.argv[1], sys.argv[2]
paths = re.findall(r'resource_path="([^"]+)"', open(os.path.join(gen, "devtools_resources.grd")).read())
kept = 0
for path in paths:
    if path.startswith(("third_party/lighthouse/", "panels/lighthouse/", "models/lighthouse/", "entrypoints/lighthouse_worker/")) \
            or path == "Images/lighthouse_logo.svg":
        continue
    target = os.path.join(dest, path)
    os.makedirs(os.path.dirname(target), exist_ok=True)
    shutil.copyfile(os.path.join(gen, path), target)
    kept += 1
print(f"{kept} files (of {len(paths)} in the grd)")
EOF

# Reproducible: names sorted, fixed time, owner and modes, single-threaded xz.
mkdir -p "$(dirname "$out")"
LC_ALL=C gtar --sort=name --mtime=@0 --owner=0 --group=0 --numeric-owner --mode='a+rX,u+w,go-w' \
  --format=gnu -C "$stage" -cf - devtools-frontend | xz -9e -T1 -c > "$out"
rm -rf "$stage"

sha=$(shasum -a 256 "$out" | cut -d' ' -f1)
bytes=$(wc -c < "$out" | tr -d ' ')
echo "commit  $commit"
echo "archive $out"
echo "bytes   $bytes"
echo "sha256  $sha"
