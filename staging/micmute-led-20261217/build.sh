#!/bin/bash
# Reproducible build of micmute-led: VoodooHDA x3m (x3k tree + x3l patch + x3m patch) and micledd.
#   bash build.sh <outdir>      run twice into two dirs and compare SHA256SUMS
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; OUT="${1:?outdir}"; mkdir -p "$OUT"; OUT="$(cd "$OUT" && pwd)"
X3L="$HOME/hackintosh/usb/hdmi-audio-x3l-20261216/src-patch/voodoohda-x3l-vs-x3k-aaf007d6.patch"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
cp -R "$HOME/hackintosh/src/hdmi-audio-x3/VoodooHDA" "$W/VoodooHDA"
(cd "$W/VoodooHDA" && patch -p1 -s < "$X3L" && patch -p1 -s < "$HERE/src-patch/voodoohda-x3m-vs-x3l-1be16e71.patch")
SRC="$W/VoodooHDA" OUT="$OUT" PLIST="$HERE/src-patch/Info.plist.x3m" \
  bash "$HOME/hackintosh/usb/hdmi-audio-x3-20261215/voodoohda/build-voodoohda-bl.sh" 2>&1 | grep -v 'ld: warning'
clang -O2 -Wall -Wextra -Wno-unused-parameter -Werror -mmacosx-version-min=13.0 -arch x86_64 -ffile-prefix-map="$HERE"=. \
  -o "$OUT/micledd" "$HERE/src-patch/micledd.c" -framework CoreAudio -framework IOKit -framework CoreFoundation
codesign -f -s - -i org.hp.micledd "$OUT/micledd" 2>/dev/null
(cd "$OUT" && shasum -a 256 VoodooHDA_BL.kext/Contents/MacOS/VoodooHDA_BL micledd > SHA256SUMS && cat SHA256SUMS)
