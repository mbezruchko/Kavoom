#!/bin/zsh
# all.sh: the whole capture, from a fresh test copy to the site's pictures, then puts the shared Dev defaults back.
D=/Users/mbezruchko/.claude/jobs/c920299c/tmp
S=/Users/mbezruchko/Programming/Github/Personal/kavoom/.claude/worktrees/website/site
IMP=/Users/mbezruchko/.claude/skills/impeccable/scripts/impeccable
log() { print -r -- "$(date +%T) $*" >> $D/all.log }
: > $D/all.log

# The copy shares these with Kavoom Dev: no developer badge on Wikipedia, no network suggestions while capturing.
defaults write com.mbezruchko.mn.dev DevelopmentSites -array 127.0.0.1 amazon.de google.com localhost
defaults write com.mbezruchko.mn.dev SearchSuggestions -bool false
defaults write com.mbezruchko.mn.dev DarkPages off
log defaults set

zsh $D/fresh.sh >> $D/all.log 2>&1
log content made
cd $D && uv run --no-project --with pillow python cap.py >> $D/all.log 2>&1
log states done
rm -rf $D/shots/r6
zsh $D/shoot6.sh $D/ctl $D/shots/r6 >> $D/all.log 2>&1
rm -f $S/shots/*.webp $S/shots/*.json
zsh $D/process2.sh $D/shots $S >> $D/all.log 2>&1
uv run --no-project python $D/wire.py $S >> $D/all.log 2>&1
log static done

[[ -f $D/data3/pid ]] && kill -TERM $(cat $D/data3/pid)
defaults write com.mbezruchko.mn.dev DevelopmentSites -array 127.0.0.1 amazon.de en.wikipedia.org google.com localhost
defaults delete com.mbezruchko.mn.dev SearchSuggestions
defaults write com.mbezruchko.mn.dev DarkPages off
log defaults restored
log FINISHED
