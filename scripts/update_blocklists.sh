#!/bin/zsh
# Refreshes Kavoom's built-in ad and tracker blocking: EasyList and EasyPrivacy, with the regional lists that supplement
# EasyList for sites in other languages, so a page in any of them comes without its ads by default.
#
# The lists are converted to WebKit content-blocker rules with AdGuard's SafariConverterLib, run here as a
# separate tool (it is GPL-3.0; only its output ships in the app). Only lists under a license that lets their
# converted rules ship in the app are here (CC BY-SA or CC BY, see THIRD_PARTY_NOTICES.md); lists under the GPL alone
# are downloaded by the app instead (Kavoom/Web/AdFilters.swift).
#
# They become three groups of rules, each under WebKit's limit, compressed, in Kavoom/Resources/Blocklists:
#   ads      EasyList and the regional lists. Together, because a regional list is a supplement to EasyList: its
#            exceptions undo what EasyList blocks wrongly on its sites, and in WebKit an exception reaches only the
#            rules of its own rule list.
#   regional the regional lists' filters with a wildcard, out of ads, for those regions' sites alone, which
#            regional-sites.txt names: they took most of the time WebKit spends on each address a page loads
#            (scripts/split_regional.py).
#   privacy  EasyPrivacy and RU AdList: Counters, the trackers.
# Their filters that name no site are written so that they never stop a page itself, as they don't in the blockers the
# lists are written for (scripts/split_page_rules.py). Their hiding for named sites (`example.com##.ad`) leaves them for site-hiding.json,
# which Kavoom puts on each site's pages itself: WebKit went through all of it on every page
# (scripts/split_site_hiding.py).
# Run it before a release, and before installing a build; commit what it writes.
#
#   scripts/update_blocklists.sh
set -euo pipefail

repo=${0:A:h:h}
out=$repo/Kavoom/Resources/Blocklists
tools=${KAVOOM_TOOLS:-$HOME/Library/Caches/Kavoom-build}
converter_version=v4.3.2
converter=$tools/SafariConverterLib-$converter_version/.build/release/ConverterTool
# Kavoom's minimum macOS is 15.4, which ships Safari 18.4's content blocker.
safari_version=18.4
# WebKit refuses a rule list longer than this.
max_rules=150000

# Each list: its key in blocklist.info.json, then where it's published.
ads=(
  easylist https://easylist.to/easylist/easylist.txt
  easylistchina https://easylist-downloads.adblockplus.org/easylistchina.txt
  ruadlist https://easylist-downloads.adblockplus.org/ruadlist.txt
  easylistgermany https://easylist.to/easylistgermany/easylistgermany.txt
  listefr https://easylist-downloads.adblockplus.org/liste_fr.txt
  easylistitaly https://easylist-downloads.adblockplus.org/easylistitaly.txt
  easylistspanish https://easylist-downloads.adblockplus.org/easylistspanish.txt
  easylistdutch https://easylist-downloads.adblockplus.org/easylistdutch.txt
  listear https://easylist-downloads.adblockplus.org/Liste_AR.txt
  indianlist https://easylist-downloads.adblockplus.org/indianlist.txt
  easylisthebrew https://raw.githubusercontent.com/easylist/EasyListHebrew/master/EasyListHebrew.txt
  easylistczechslovak https://raw.githubusercontent.com/tomasko126/easylistczechandslovak/master/filters.txt
)
privacy=(
  easyprivacy https://easylist.to/easylist/easyprivacy.txt
  ruadlistcounters https://raw.githubusercontent.com/easylist/ruadlist/master/cntblock.txt
)

if [[ ! -x $converter ]]; then
  echo "Building SafariConverterLib $converter_version…"
  mkdir -p $tools
  rm -rf $tools/SafariConverterLib-$converter_version
  git -c advice.detachedHead=false clone -q --depth 1 --branch $converter_version https://github.com/AdguardTeam/SafariConverterLib.git $tools/SafariConverterLib-$converter_version
  (cd $tools/SafariConverterLib-$converter_version && swift build -c release --product ConverterTool >/dev/null 2>&1)
fi

work=$(mktemp -d)
trap 'rm -rf $work' EXIT

# A list's version: its "Version" line, or when it was last changed for a list that has none, or for one that says
# neither, the start of its SHA-256, so the rules are compiled again whenever any list changes.
version() {
  local line
  line=$(grep -m1 -E '^! (Version|Last modified):' $1 || true)
  if [[ -n $line ]]; then
    print -r -- ${${line#*: }//$'\r'/}
  else
    print -r -- "sha256:$(shasum -a 256 $1 | cut -c1-16)"
  fi
}

versions=()
typeset -A counts

# convert <name> <key url key url ...>: downloads the lists, converts them as one, and writes blocklist-<name>.
convert() {
  local name=$1; shift
  local -a parts
  local key url
  while (( $# )); do
    key=$1 url=$2; shift 2
    echo "  $key"
    curl -fsSL --retry 4 --retry-all-errors --retry-delay 3 $url -o $work/$key.txt
    # Each list ends on a line of its own, so the last filter of one never runs into the title of the next.
    print >> $work/$key.txt
    parts+=$work/$key.txt
    versions+=("    \"$key\": \"$(version $work/$key.txt)\"")
  done
  cat $parts > $work/$name.txt
  $converter convert -s $safari_version --input-path $work/$name.txt \
    --safari-rules-json-path $work/$name-converted.json --advanced-blocking-rules-path $work/$name-advanced.txt >/dev/null
  python3 -I $repo/scripts/split_page_rules.py $work/$name-converted.json $work/$name.json
}

echo "Downloading and converting the ad lists…"
convert ads $ads
echo "Downloading and converting the privacy lists…"
convert privacy $privacy
echo "Taking the hiding for named sites out of the lists…"
python3 -I $repo/scripts/split_site_hiding.py $work/site-hiding.json $work/ads.json $work/ads.json $work/privacy.json $work/privacy.json

echo "Taking the regional filters with a wildcard out of the ads…"
$converter convert -s $safari_version --input-path $work/easylist.txt \
  --safari-rules-json-path $work/easylist-converted.json --advanced-blocking-rules-path $work/easylist-advanced.txt >/dev/null
python3 -I $repo/scripts/split_page_rules.py $work/easylist-converted.json $work/easylist.json
python3 -I $repo/scripts/split_site_hiding.py $work/easylist-hiding.json $work/easylist.json $work/easylist.json
regional=()
for (( i = 3; i <= $#ads; i += 2 )); do regional+=$work/$ads[i].txt; done
python3 -I $repo/scripts/split_regional.py $work/ads.json $work/easylist.json $work/easylist.txt $work/ads.json $work/regional.json \
  $work/regional-sites.txt $regional

lists=(ads regional privacy)
for list in $lists; do
  count=$(python3 -I -c "import json,sys; print(len(json.load(open(sys.argv[1]))))" $work/$list.json)
  if (( count > max_rules )); then
    echo "The $list list has $count rules, more than WebKit's $max_rules. Split it before shipping." >&2
    exit 1
  fi
  counts[$list]=$count
done
sites=$(python3 -I -c "import json,sys; print(len(json.load(open(sys.argv[1]))['sites']))" $work/site-hiding.json)
rules=()
for name in $lists; do rules+=("\"$name\": ${counts[$name]}"); done
mkdir -p $out
rm -f $out/blocklist.json.lzfse $out/blocklist-*-frames.json.lzfse(N)
for name in $lists; do
  compression_tool -encode -a lzfse -i $work/$name.json -o $out/blocklist-$name.json.lzfse
done
compression_tool -encode -a lzfse -i $work/site-hiding.json -o $out/site-hiding.json.lzfse
compression_tool -encode -a lzfse -i $work/regional-sites.txt -o $out/regional-sites.txt.lzfse
{
  print "{"
  print "  \"lists\": {"
  print -r -- ${(pj:,\n:)versions}
  print "  },"
  print -r -- "  \"rules\": { ${(j:, :)rules} },"
  print -r -- "  \"sites\": $sites,"
  print "  \"safari\": \"$safari_version\","
  print "  \"converter\": \"SafariConverterLib $converter_version\","
  # The app compiles the lists again when this file changes, so a change to how they're split changes it too.
  print "  \"split\": \"$(cat $repo/scripts/split_page_rules.py $repo/scripts/split_site_hiding.py $repo/scripts/split_regional.py | shasum -a 256 | cut -c1-16)\""
  print "}"
} > $out/blocklist.info.json
for name in $lists; do
  echo "Wrote ${counts[$name]} $name rules ($(du -h $out/blocklist-$name.json.lzfse | cut -f1) compressed) to ${out#$repo/}"
done
echo "Wrote the hiding for $sites sites ($(du -h $out/site-hiding.json.lzfse | cut -f1) compressed) to ${out#$repo/}"
