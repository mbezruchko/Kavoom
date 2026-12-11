#!/bin/zsh
# launch.sh <app> <data dir>: an isolated Kavoom Dev copy for site screenshots, English UI, its own debug channel.
app=$1; data=$2
mkdir -p $data
KAVOOM_DATA_DIR=$data KAVOOM_TEST_VAULT=memory KAVOOM_DEBUG_CHANNEL=app.mn.debug.site \
  $app/Contents/MacOS/Kavoom -AppleLanguages '(en)' -AppleLocale en_US -NSAppSleepDisabled YES -AppleKeyboardUIMode 0 > $data/stdout.log 2>&1 &
echo $! > $data/pid
echo "pid $(cat $data/pid)"
