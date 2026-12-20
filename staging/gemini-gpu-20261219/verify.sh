#!/bin/bash
# verify.sh: no sudo.  After the reboot into core14: (1) first-bind cost of new private buffers, (2) execbuffer stage
# deltas and frame rate on gemini.google.com/app in Playwright Chromium (Graphite, Chrome's default).
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; PW=$HOME/hackintosh/tools/pw-gpu
export PATH=$HOME/tools/node-v26.15.0-darwin-x64/bin:$PATH PLAYWRIGHT_BROWSERS_PATH=$PW/browsers
bash "$HERE/install-core14.sh" status
echo "== 1. new private buffer per submit (core13: 24 MB ~45 ms, 32 MB ~70 ms, 64 MB ~120 ms)"
"$HERE/tools/newbo" 0 0 2>&1 | grep -v 'shader cache'
echo "== 2. gemini.google.com/app, rAF frames per second (core13: 0 for 10-25 s after load)"
A=$(mktemp); B=$(mktemp)
( sleep 6; sysctl -n debug.xegfx_eb > "$A"; sleep 6; sysctl -n debug.xegfx_eb > "$B" ) &
(cd "$PW" && cp "$HERE/tools/gem2.mjs" ./gem2.mjs 2>/dev/null; node gem2.mjs 20 2>&1 | awk '/frames/{printf "%s ", $3} END{print ""}')
wait
echo "execbuffer 6 s delta (core13 during the freeze: ioctl ~62 000 us, v:pin ~61 000 us per call):"
paste "$A" "$B" | awk 'NF>=14 && ($1=="ioctl"||$1=="v:pin"||$1=="lut_miss") {n=$10-$3; s=$12-$5; printf "  %-8s n %6d avg %9.1f us\n", $1, n, (n?s/n:0)}'
rm -f "$A" "$B"
sysctl -n debug.xegfx_uhold | grep 'shmem runs'
