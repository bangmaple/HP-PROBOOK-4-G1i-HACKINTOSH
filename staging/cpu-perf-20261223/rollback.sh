#!/bin/bash
# Put ThinkBookHWPFix 1.2.3 back into EFI/OCXE. rollback.sh [backup dir]
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; K=ThinkBookHWPFix; DST=/Volumes/OCBOOT/EFI/OCXE/Kexts
OLD=d0c0f32b6ea53a46de74d778a25592faab40cb7699d8e18e65c771354a98d462
BK="${1:-$(cat "$HERE/.last-backup" 2>/dev/null || true)}"
[ -d "$BK/$K.kext" ] || BK=$HOME/hackintosh/usb/battery-audio-20261218
[ "$(shasum -a 256 "$BK/$K.kext/Contents/MacOS/$K" | cut -d' ' -f1)" = $OLD ] || { echo "no valid 1.2.3 in $BK"; exit 1; }
rm -rf "$DST/$K.kext"; cp -R "$BK/$K.kext" "$DST/"; sync
echo "restored $(shasum -a 256 "$DST/$K.kext/Contents/MacOS/$K" | cut -c1-8) (expect d0c0f32b); reboot to load it"
