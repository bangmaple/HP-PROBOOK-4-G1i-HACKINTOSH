#!/bin/zsh
# Undo everything from this kit in OCXE: EC filter + hpecbtp boot-args off, HPECWake back to the backed-up build (1.2.1).
# Instant without reboot for the trip point: none needed (it is cleared on every wake). One boot: remove the args in the picker.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); P=${PROFILE:-OCXE}; K=/Volumes/OCBOOT/EFI/$P/Kexts/HPECWake.kext
zsh "$HERE/install.sh" ecfilter off; zsh "$HERE/install.sh" btp off
B=$(ls -d "$HERE"/installed-backup-$P-* 2>/dev/null | sort | head -1 || true)
SRC=${B:+$B/HPECWake.kext}; [ -n "$SRC" ] || SRC=$HOME/hackintosh/usb/kext-audit-20261216/HPECWake/HPECWake.kext
echo "restoring $SRC ($(shasum -a 256 $SRC/Contents/MacOS/HPECWake | cut -c1-8))"; rm -rf "$K"; ditto "$SRC" "$K"
