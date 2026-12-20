#!/bin/bash
# Install IntelHybridCores 0.5.4 fgpick (223863a3) into EFI/OCXE only (OC profile untouched). No sudo needed if OCBOOT is mounted writable.
# Expects 0.5.3 fgup (956f95d3) installed. Backs up the installed kext + config, copies the new one, checks sha, runs ocvalidate.
# Takes effect next OCXE boot. EFI_ROOT overrides /Volumes/OCBOOT (used to test on a fake copy).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
K=IntelHybridCores; EXP=223863a3; OLD=956f95d3
ROOT=${EFI_ROOT:-/Volumes/OCBOOT}; DST=$ROOT/EFI/OCXE/Kexts
BK=$HOME/hackintosh/backups/cpu-perf-054-$K-$(date +%Y%m%d-%H%M%S)
[ -d "$DST/$K.kext" ] || { echo "no $DST/$K.kext (OCBOOT mounted?)"; exit 1; }
cur=$(shasum -a 256 "$DST/$K.kext/Contents/MacOS/$K" | cut -c1-8)
echo "installed $K sha $cur (expected old $OLD)"
[ "$cur" = "$EXP" ] && { echo "already installed"; exit 0; }
[ "$(shasum -a 256 "$HERE/kext/$K.kext/Contents/MacOS/$K" | cut -c1-8)" = "$EXP" ] || { echo "staged kext sha mismatch"; exit 1; }
mkdir -p "$BK"; cp -R "$DST/$K.kext" "$BK/"; cp -p "$ROOT/EFI/OCXE/config.plist" "$BK/"
echo "$BK" > "$HERE/.last-backup"
rm -rf "$DST/$K.kext"; cp -R "$HERE/kext/$K.kext" "$DST/"
echo "now: $(shasum -a 256 "$DST/$K.kext/Contents/MacOS/$K" | cut -c1-8) (want $EXP); backup $BK"
$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate "$ROOT/EFI/OCXE/config.plist" | tail -1
