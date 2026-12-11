#!/bin/zsh
# shoot6.sh <ctl> <out dir>: the static pictures: day, night, a split, the command bar with a query.
c=$1; o=$2
mkdir -p $o
$c appearance light; $c darkpages off; sleep 2
$c gospace 0; sleep 3
$c selecttitle 'Lisbon - Wikipedia'; sleep 3; $c unfocus; sleep 1
$c capture $o/personal.png; sleep 2
$c appearance dark; $c darkpages always; sleep 5
$c capture $o/personal-night.png; sleep 2
$c appearance light; $c darkpages off; sleep 5
$c groupnamed 'OpenStreetMap|Lisbon - Wikipedia'; sleep 6; $c unfocus; sleep 1
$c capture $o/split.png; sleep 2
$c unsplit; sleep 3
$c selecttitle 'Lisbon - Wikipedia'; sleep 2
$c commandbar lisbon; sleep 3
$c capture $o/command-bar.png; sleep 2
$c dismissbar
echo done
