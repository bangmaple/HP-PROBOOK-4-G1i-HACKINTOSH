#!/bin/bash
# Install IntelHybridCores 0.5.3 fgup (956f95d3) into EFI/OCXE only (OC profile untouched). No sudo needed if OCBOOT is mounted writable.
# Backs up the installed kext, copies the new one, checks sha, runs ocvalidate. Takes effect next OCXE boot.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
K=IntelHybridCores; EXP=956f95d3; OLD=7615ec9d
DST=/Volumes/OCBOOT/EFI/OCXE/Kexts
BK=$HOME/hackintosh/backups/cpu-perf-20261219-$K-$(date +%Y%m%d-%H%M%S)
[ -d "$DST/$K.kext" ] || { echo "no $DST/$K.kext (OCBOOT mounted?)"; exit 1; }
cur=$(shasum -a 256 "$DST/$K.kext/Contents/MacOS/$K" | cut -c1-8)
echo "installed $K sha $cur (expected old $OLD)"
[ "$(shasum -a 256 "$HERE/kext/$K.kext/Contents/MacOS/$K" | cut -c1-8)" = "$EXP" ] || { echo "staged kext sha mismatch"; exit 1; }
mkdir -p "$BK"; cp -R "$DST/$K.kext" "$BK/"; cp -p /Volumes/OCBOOT/EFI/OCXE/config.plist "$BK/"
echo "$BK" > "$HERE/.last-backup"
rm -rf "$DST/$K.kext"; cp -R "$HERE/kext/$K.kext" "$DST/"
echo "now: $(shasum -a 256 "$DST/$K.kext/Contents/MacOS/$K" | cut -c1-8) (want $EXP); backup $BK"
$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate /Volumes/OCBOOT/EFI/OCXE/config.plist | tail -1
