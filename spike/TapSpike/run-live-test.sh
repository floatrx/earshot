#!/bin/zsh
# Live Task 0 test: play a video in the browser, talk into the mic, record 20 s.
# Usage: ./run-live-test.sh <bundlePrefix> [seconds]   e.g. ./run-live-test.sh com.google.chrome
set -e
cd "${0:A:h}"
out=~/Desktop/earshot-spike-$(date +%H%M%S)
echo "Audio processes producing output right now:"
.build/debug/tapspike list | awk 'NR==1 || $4=="Y"'
.build/debug/tapspike record "$1" "${2:-20}" "$out"
for t in mic system; do
  ffmpeg -nostdin -v error -y -i "$out/$t.caf" -c:a aac -b:a 96k "$out/$t.m4a"
done
echo "→ $out (mic.m4a, system.m4a)"
open "$out"
