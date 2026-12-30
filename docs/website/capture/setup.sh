#!/bin/zsh
# setup.sh <ctl>: four spaces with pins, folders, groups and tabs, all public pages.
c=$1
w() { sleep $1 }
$c appearance light; $c darkpages off; w 1
$c resize 1280 800; w 1
$c tourskip; $c tourend; w 1

$c addfav https://en.wikipedia.org/wiki/Main_Page Wikipedia
$c addfav https://www.openstreetmap.org/ OpenStreetMap
$c addfav https://github.com/mbezruchko/kavoom GitHub
$c addfav https://webkit.org/ WebKit
w 1

# Personal, rose: two pins, a folder of day trips, three tabs
$c namespace Personal; $c spacecolor rose; w 1
$c addpin https://en.wikivoyage.org/wiki/Lisbon Lisbon trip
$c addpin https://en.wikipedia.org/wiki/Porto Porto
$c addpin https://en.wikipedia.org/wiki/Sintra Sintra
$c addpin https://en.wikipedia.org/wiki/Cascais Cascais
$c addpin https://en.wikipedia.org/wiki/%C3%89vora Evora
$c makefolder 'Day trips|Sintra,Cascais,Evora'
$c renamepin "Lisbon trip|Lisbon trip"
$c renamepin "Porto|Porto"
$c renamepin "Sintra|Sintra"
$c renamepin "Cascais|Cascais"
$c renamepin "Evora|Evora"

$c open https://en.wikipedia.org/wiki/Pastel_de_nata; w 2
$c open https://www.openstreetmap.org/#map=14/38.7110/-9.1390; w 2
$c open https://en.wikipedia.org/wiki/Lisbon; w 6

# Work, sky: two pins, a folder of docs, a group of color pages, one tab
$c newspace Work; w 2; $c spacecolor sky; w 1
$c addpin https://github.com/mbezruchko/kavoom/issues Issues
$c addpin https://developer.mozilla.org/en-US/docs/Web/CSS CSS reference
$c addpin https://www.swift.org/documentation/ Swift docs
$c addpin https://developer.apple.com/documentation/appkit AppKit
$c makefolder 'Docs|Swift docs,AppKit'
$c renamepin "Issues|Issues"
$c renamepin "CSS reference|CSS reference"
$c renamepin "Swift docs|Swift docs"
$c renamepin "AppKit|AppKit"

$c open https://webkit.org/blog/; w 2
$c open https://en.wikipedia.org/wiki/Color_space; w 2
$c open https://developer.mozilla.org/en-US/docs/Web/CSS/color_value/oklch; w 6
$c grouptabs 0,1; w 1; $c groupname 0 Color; w 1

# Studio, sage: one pin, a group of type pages, one tab
$c newspace Studio; w 2; $c spacecolor sage; w 1
$c addpin https://commons.wikimedia.org/wiki/Main_Page Wikimedia Commons
$c renamepin "Wikimedia Commons|Wikimedia Commons"

$c open https://en.wikipedia.org/wiki/Color_wheel; w 2
$c open https://en.wikipedia.org/wiki/Serif; w 2
$c open https://en.wikipedia.org/wiki/Sans-serif; w 2
$c open https://en.wikipedia.org/wiki/Typography; w 6
$c grouptabs 0,1,2; w 1; $c groupname 0 Type; w 1

# Reading, sand: one pin, a folder of books, two tabs
$c newspace Reading; w 2; $c spacecolor sand; w 1
$c addpin https://www.gutenberg.org/ Project Gutenberg
$c addpin https://www.gutenberg.org/ebooks/1342 Pride and Prejudice
$c addpin https://www.gutenberg.org/ebooks/2701 Moby Dick
$c addpin https://www.gutenberg.org/ebooks/84 Frankenstein
$c makefolder 'Books|Pride and Prejudice,Moby Dick,Frankenstein'
$c renamepin "Project Gutenberg|Project Gutenberg"
$c renamepin "Pride and Prejudice|Pride and Prejudice"
$c renamepin "Moby Dick|Moby Dick"
$c renamepin "Frankenstein|Frankenstein"

$c open "https://en.wikipedia.org/wiki/Tab_(interface)"; w 2
$c open https://en.wikipedia.org/wiki/History_of_the_web_browser; w 6

$c gospace 1; w 3; $c groupname 0 Color; w 2
$c gospace 2; w 3; $c groupname 0 Type; w 2
$c gospace 0; w 2
$c save
echo done
