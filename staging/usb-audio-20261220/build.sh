#!/bin/bash
# Reproducible build of VoodooHDA 3.7.5d1 "LE link": the installed x3n sources (BL gate 14f72edd) with Apple's
# IOAudioFamily NOT compiled in, plus a marker string. Run twice into two dirs and compare SHA256.
#   bash build.sh <outdir>
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; OUT="${1:?outdir}"; mkdir -p "$OUT"; OUT="$(cd "$OUT" && pwd)"
U="$HOME/hackintosh/usb"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
cp -R "$HOME/hackintosh/src/hdmi-audio-x3/VoodooHDA" "$W/VoodooHDA"
(cd "$W/VoodooHDA" && patch -p1 -s < "$U/hdmi-audio-x3l-20261216/src-patch/voodoohda-x3l-vs-x3k-aaf007d6.patch" \
  && patch -p1 -s < "$U/micmute-led-20261217/src-patch/voodoohda-x3m-vs-x3l-1be16e71.patch" \
  && patch -p1 -s < "$U/wtlaudio-port-20261220/src-patch/voodoohda-x3n-vs-x3m-51560e47.patch")
printf '\n/* usb-audio-20261220 build marker: LE link (Apple IOAudioFamily resolved at load, not embedded) */\nstatic const char usbaudio_le_marker[] __attribute__((used)) = "usb-audio-le-20261220";\n' >> "$W/VoodooHDA/tranc/VoodooHDADevice.cpp"
SRC="$W/VoodooHDA" OUT="$OUT" PLIST="$HERE/Info.plist.le" bash "$HERE/build-voodoohda-le.sh" 2>&1 | grep -v 'ld: warning'
