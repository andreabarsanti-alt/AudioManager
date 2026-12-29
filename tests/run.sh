#!/bin/bash
# All checks on build/AudioManager.app (or OUT=dist), Apple silicon and Intel (Rosetta) at the same time, without sound,
# and the player check on the Apple silicon build.
# Needs ffmpeg, python3, node 20+ and Playwright's headless Chromium. Usage: tests/run.sh [work folder]
cd "$(dirname "$0")"; W=${1:-$(mktemp -d)}; mkdir -p "$W"; W=$(cd "$W" && pwd)
[ -f "$W/truth.json" ] || bash make-concerts.sh "$W" > /dev/null || exit 1
run() { n=$1; shift; "$@" > "$W/$n.log" 2>&1 & pids+=($!); names+=($n); }
run player-arm python3 player.py arm64 18731 "$W/Gig"; run player-intel python3 player.py x86_64 18732 "$W/Gig"
run split-arm python3 split.py arm64 18741 "$W"; run split-intel python3 split.py x86_64 18742 "$W"
run vinyl-arm python3 vinyl.py arm64 18821 "$W"; run vinyl-intel python3 vinyl.py x86_64 18822 "$W"
run tags-arm python3 tags.py arm64 18831 "$W"; run tags-intel python3 tags.py x86_64 18832 "$W"
run qta-arm python3 qta.py arm64 18801 "$W/Qta"; run qta-intel python3 qta.py x86_64 18802 "$W/Qta"
run player-slim env OUT="${OUT:-build}/AppleSilicon" python3 player.py arm64 18733 "$W/Gig"
run library node --experimental-websocket library.js "$W"
run backup node --experimental-websocket backup.js "$W"
run sync python3 sync.py 18811 "$W"
run sync-page node --experimental-websocket sync-page.js "$W"
run screens node --experimental-websocket ui.js "$W"
bad=0
for i in "${!pids[@]}"; do
  if wait "${pids[$i]}"; then echo "ok ${names[$i]} ($(grep -c PASS "$W/${names[$i]}.log"))"; else bad=1; echo "FAILED ${names[$i]}"; grep -E 'FAIL|ERROR|rror:' "$W/${names[$i]}.log" | cut -c1-400; fi
done
echo "logs and pictures: $W"; exit $bad
