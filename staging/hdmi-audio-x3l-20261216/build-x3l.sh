#!/bin/bash
# Reproduce x3l: x3k source (~/hackintosh/src/hdmi-audio-x3/VoodooHDA, rebuilds aaf007d6) + src-patch -> 1be16e71.
#   bash build-x3l.sh [outdir]
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; OUT="${1:-$HERE/build}"
W="$(mktemp -d)"; cp -R "$HOME/hackintosh/src/hdmi-audio-x3/VoodooHDA" "$W/VoodooHDA"
(cd "$W" && mv VoodooHDA VoodooHDA-x3k-base && cp -R VoodooHDA-x3k-base VoodooHDA && cd VoodooHDA && patch -p1 -s < "$HERE/src-patch/voodoohda-x3l-vs-x3k-aaf007d6.patch")
mkdir -p "$OUT"
SRC="$W/VoodooHDA" OUT="$OUT" PLIST="$HERE/src-patch/Info.plist.x3l" \
  bash "$HOME/hackintosh/usb/hdmi-audio-x3-20261215/voodoohda/build-voodoohda-bl.sh" 2>&1 | grep -v 'ld: warning'
rm -rf "$W"
echo "want 1be16e7171c9824bd4306cba2cb19b8b59a705a451b3fdaef467310b44d2f0e0"
