#!/bin/bash
# Reproducible build of VoodooHDA x3n = x3m (51560e47) + WTLAudio mixer bound/null checks + marker.
#   bash build.sh <outdir>      run twice into two dirs and compare SHA256
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; OUT="${1:?outdir}"; mkdir -p "$OUT"; OUT="$(cd "$OUT" && pwd)"
U="$HOME/hackintosh/usb"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
cp -R "$HOME/hackintosh/src/hdmi-audio-x3/VoodooHDA" "$W/VoodooHDA"
(cd "$W/VoodooHDA" && patch -p1 -s < "$U/hdmi-audio-x3l-20261216/src-patch/voodoohda-x3l-vs-x3k-aaf007d6.patch" \
  && patch -p1 -s < "$U/micmute-led-20261217/src-patch/voodoohda-x3m-vs-x3l-1be16e71.patch" \
  && patch -p1 -s < "$HERE/src-patch/voodoohda-x3n-vs-x3m-51560e47.patch")
SRC="$W/VoodooHDA" OUT="$OUT" PLIST="$HERE/src-patch/Info.plist.x3n" \
  bash "$U/hdmi-audio-x3-20261215/voodoohda/build-voodoohda-bl.sh" 2>&1 | grep -v 'ld: warning'
