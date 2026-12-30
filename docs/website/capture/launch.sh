#!/bin/zsh
# launch.sh <Kavoom.app> <data dir> <channel> [launch arguments]: a copy of a Debug build for the site's pictures. English,
# its own data and passwords, its own debug channel, behind the windows you work in. Writes <data dir>/ctl, which sends it
# commands: `<data dir>/ctl gospace 1`. Give the app a bundle id of its own first (README): then nothing is shared.
here=${0:A:h}; app=$1; data=$2; channel=$3; shift 3
mkdir -p $data
[[ -x $data/post ]] || swiftc -O $here/ctl.swift -o $data/post
print -r -- "#!/bin/zsh
exec ${(q)data:A}/post $channel \"\$@\"" > $data/ctl; chmod +x $data/ctl
KAVOOM_DATA_DIR=$data KAVOOM_TEST_VAULT=memory KAVOOM_DEBUG_CHANNEL=$channel KAVOOM_STAY_BEHIND=1 \
  nohup $app/Contents/MacOS/Kavoom -AppleLanguages '(en)' -AppleLocale en_US -NSAppSleepDisabled YES -AppleKeyboardUIMode 0 \
  -SearchSuggestions '<false/>' -DarkPages off -DevelopmentSites '()' "$@" > $data/stdout.log 2>&1 &
echo $! > $data/pid
echo "pid $(cat $data/pid)"
