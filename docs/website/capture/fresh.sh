#!/bin/zsh
# fresh.sh: a new test copy with the site's content.
D=/Users/mbezruchko/.claude/jobs/c920299c/tmp
[[ -f $D/data3/pid ]] && kill -TERM $(cat $D/data3/pid)
sleep 3
rm -rf $D/data3 $D/cap $D/cap.log
rm -rf /Users/mbezruchko/Programming/Github/Personal/kavoom/.claude/worktrees/website/site/ui
zsh $D/launch.sh $D/dd/Build/Products/Debug/Kavoom.app $D/data3
sleep 6
zsh $D/setup3.sh $D/ctl 2>&1 | tail -2
