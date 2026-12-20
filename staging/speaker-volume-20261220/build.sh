#!/bin/bash
# Reproducible build of VoodooHDA 3.7.5d4 ("speaker-volume"): d3 (which includes d2/x3n/x3m/x3l) plus the internal-speaker loudness stage.  bash build.sh <outdir>
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; OUT="${1:?outdir}"; mkdir -p "$OUT"; OUT="$(cd "$OUT" && pwd)"
U="$HOME/hackintosh/usb"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
cp -R "$HOME/hackintosh/src/hdmi-audio-x3/VoodooHDA" "$W/VoodooHDA"
(cd "$W/VoodooHDA" && patch -p1 -s < "$U/hdmi-audio-x3l-20261216/src-patch/voodoohda-x3l-vs-x3k-aaf007d6.patch" \
  && patch -p1 -s < "$U/micmute-led-20261217/src-patch/voodoohda-x3m-vs-x3l-1be16e71.patch" \
  && patch -p1 -s < "$U/wtlaudio-port-20261220/src-patch/voodoohda-x3n-vs-x3m-51560e47.patch" \
  && patch -p1 -s < "$U/vhda-pm-20261220/src-patch/voodoohda-vhda-pm-d2-vs-x3n.patch" \
  && patch -p1 -s < "$U/vhda-d3-20261220/src-patch/voodoohda-d3-vs-d2.patch" \
  && patch -p1 -s < "$HERE/src-patch/voodoohda-d4-vs-d3.patch")
printf '\n/* speaker-volume-20261220 build marker: internal speaker loudness stage (gain + HP + limiter) */\nstatic const char vhda_d4_marker[] __attribute__((used)) = "speaker-volume-20261220";\n' >> "$W/VoodooHDA/tranc/VoodooHDADevice.cpp"
SRC="$W/VoodooHDA" OUT="$OUT" PLIST="$HERE/Info.plist.d4" bash "$HERE/build-voodoohda-le.sh" 2>&1 | grep -v 'ld: warning'
