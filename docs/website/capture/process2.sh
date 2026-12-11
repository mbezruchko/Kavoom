#!/bin/zsh
# process.sh <shots dir> <site dir>: the chosen captures with an active window's traffic lights, as WebP at 2x and 1x.
s=$1; out=$2/shots
mkdir -p $out
pairs=(
  r6/personal.png personal



  r6/personal-night.png personal-night
  r6/split.png split
  r6/command-bar.png command-bar
)
for src name in $pairs; do
  tmp=$s/proc-$name.png
  magick $s/$src \
    -stroke '#E0443E' -strokewidth 1.5 -fill '#FF5F57' -draw 'circle 50,52 50,65' \
    -stroke '#DEA123' -fill '#FEBC2E' -draw 'circle 96,52 96,65' \
    -stroke '#1AAB29' -fill '#28C840' -draw 'circle 142,52 142,65' \
    $tmp
  cwebp -quiet -q 84 -m 6 $tmp -o $out/$name@2x.webp
  cwebp -quiet -q 84 -m 6 -resize 1280 0 $tmp -o $out/$name.webp
done
ls -la $out
