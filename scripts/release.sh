#!/bin/zsh
# Makes a release of Kavoom: archive → Developer ID export → notarized, stapled app in a notarized, stapled DMG →
# Sparkle appcast → GitHub release vX.Y.Z carrying the DMG, its deltas and appcast.xml (the feed SUFeedURL names).
#
#   scripts/release.sh build      # Developer ID-signed Kavoom.app in build.noindex/release/export (no notarization);
#                                 #   what "install the build" copies to /Applications
#   scripts/release.sh dmg        # build, then notarize; releases/Kavoom-X.Y.Z.dmg
#   scripts/release.sh publish    # dmg, then the appcast and a draft GitHub release; --live publishes it at once
#
# Before publishing: refresh the filter lists (scripts/update_blocklists.sh, scripts/pin-scriptlets.sh), set
# MARKETING_VERSION and CURRENT_PROJECT_VERSION in project.yml (the build number only ever goes up: Sparkle compares
# it), give the version its "## [X.Y.Z] - YYYY-MM-DD" section in CHANGELOG.md, commit, and push main.
#
# Needs, once per Mac:
#   - the notary profile: xcrun notarytool store-credentials kavoom-notary --apple-id <Apple ID> --team-id 7F46K3XVUD
#   - Sparkle's private key in the keychain under the account "kavoom" (generate_keys --account kavoom; its backup
#     is in 1Password)
#   - gh, logged in to GitHub
set -euo pipefail

repo=${0:A:h:h}
team=7F46K3XVUD
identity="Developer ID Application: Mykhailo Bezruchko ($team)"
notary_profile=${KAVOOM_NOTARY_PROFILE:-kavoom-notary}
sparkle_account=kavoom
github=mbezruchko/kavoom
work=$repo/build.noindex/release
releases=$repo/releases
sparkle_bin=$repo/build.noindex/SourcePackages/artifacts/sparkle/Sparkle/bin

step() { print -P "%B==> $*%b" }
fail() { print -u2 "release: $*"; exit 1 }

mode=${1:-}
live=false
[[ ${2:-} == --live ]] && live=true
[[ $mode == (build|dmg|publish) ]] || { sed -n '2,20p' $0 | sed 's/^# \{0,1\}//'; exit 2 }

plist() { /usr/libexec/PlistBuddy -c "Print :$2" "$1/Contents/Info.plist" }

# Publishing tags HEAD, so HEAD must be what GitHub has: committed, on main, pushed.
if [[ $mode == publish ]]; then
    cd $repo
    [[ -z $(git status --porcelain) ]] || fail "the working tree has changes: commit them first"
    [[ $(git branch --show-current) == main ]] || fail "not on main"
    git fetch -q origin main
    [[ $(git rev-parse HEAD) == $(git rev-parse origin/main) ]] || fail "main isn't pushed (or is behind origin)"
fi

step "Archive"
rm -rf $work
mkdir -p $work
xcodebuild -project $repo/Kavoom.xcodeproj -scheme Kavoom -configuration Release -derivedDataPath $repo/build.noindex \
    -archivePath $work/Kavoom.xcarchive archive > $work/archive.log 2>&1 || { tail -20 $work/archive.log; fail "archive failed ($work/archive.log)" }

step "Export with Developer ID"
xcodebuild -exportArchive -archivePath $work/Kavoom.xcarchive -exportPath $work/export \
    -exportOptionsPlist $repo/scripts/ExportOptions.plist -allowProvisioningUpdates > $work/export.log 2>&1 \
    || { tail -20 $work/export.log; fail "export failed ($work/export.log)" }
app=$work/export/Kavoom.app
codesign --verify --deep --strict $app
signature=$(codesign -dvv $app 2>&1)
[[ $signature == *"Authority=$identity"* ]] || fail "Kavoom.app isn't signed with $identity"
version=$(plist $app CFBundleShortVersionString)
build=$(plist $app CFBundleVersion)
print "Kavoom $version ($build): $app"
[[ $mode == build ]] && exit 0

# Waits for Apple's answer and stops on anything but Accepted, with Apple's log.
notarize() {
    local file=$1 answer id
    answer=$(xcrun notarytool submit $file --keychain-profile $notary_profile --wait --output-format json)
    id=$(print -r -- $answer | python3 -I -c 'import json, sys; print(json.load(sys.stdin)["id"])')
    if [[ $(print -r -- $answer | python3 -I -c 'import json, sys; print(json.load(sys.stdin)["status"])') != Accepted ]]; then
        xcrun notarytool log $id --keychain-profile $notary_profile
        fail "notarization of ${file:t} wasn't accepted ($id)"
    fi
}

dmg=$releases/Kavoom-$version.dmg
if [[ $mode == publish ]]; then
    git -C $repo rev-parse -q --verify "refs/tags/v$version" >/dev/null && fail "v$version is tagged already"
    gh release view "v$version" -R $github >/dev/null 2>&1 && fail "GitHub has a release v$version already"
    grep -q "^## \[$version\]" $repo/CHANGELOG.md || fail "CHANGELOG.md has no section for $version"
fi

step "Notarize the app"
ditto -c -k --sequesterRsrc --keepParent $app $work/Kavoom.zip
notarize $work/Kavoom.zip
xcrun stapler staple -q $app

step "Make the DMG"
mkdir -p $releases $work/dmg
ditto $app $work/dmg/Kavoom.app
ln -s /Applications $work/dmg/Applications
rm -f $dmg
hdiutil create -quiet -volname Kavoom -srcfolder $work/dmg -format ULFO -ov $dmg
codesign --sign $identity --timestamp $dmg

step "Notarize the DMG"
notarize $dmg
xcrun stapler staple -q $dmg
spctl --assess --type open --context context:primary-signature $dmg || fail "Gatekeeper refuses ${dmg:t}"
print "$dmg"
[[ $mode == dmg ]] && exit 0

step "Appcast"
# Only the newest version is listed; deltas from the versions still in releases/ come with it, in its own release.
$sparkle_bin/generate_appcast --account $sparkle_account --maximum-versions 1 \
    --download-url-prefix "https://github.com/$github/releases/download/v$version/" \
    --link "https://github.com/$github" -o $releases/appcast.xml $releases
deltas=($releases/Kavoom${build}-*.delta(N))
# The same DMG under a name without the version, for the README's download link (releases/latest/download/Kavoom.dmg).
ditto $dmg $work/Kavoom.dmg

step "GitHub release v$version"
awk -v v="## [$version]" 'index($0, v) == 1 { on = 1; next } on && /^## / { exit } on' $repo/CHANGELOG.md > $work/notes.md
draft=(--draft)
$live && draft=()
gh release create "v$version" -R $github --target $(git -C $repo rev-parse HEAD) --title "Kavoom $version" \
    --notes-file $work/notes.md $draft $dmg $work/Kavoom.dmg $deltas $releases/appcast.xml
$live || print "A draft: publish it on GitHub (or gh release edit v$version -R $github --draft=false) to reach the feed."
