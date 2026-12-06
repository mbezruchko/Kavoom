#!/bin/zsh
# launch.sh: a Debug copy of Kavoom just for the bench, on its own debug channel and data (work/data), not raised.
# Build Debug first (xcodebuild ... -configuration Debug -derivedDataPath build.noindex). Prints its pid.
B=${0:A:h}
mkdir -p $B/work/data
KAVOOM_DEBUG_QUIET=1 KAVOOM_DATA_DIR=$B/work/data KAVOOM_TEST_VAULT=memory KAVOOM_DEBUG_CHANNEL=app.mn.debug.bench \
  $B/../../build.noindex/Build/Products/Debug/Kavoom.app/Contents/MacOS/Kavoom > $B/work/app.log 2>&1 &
echo $!
