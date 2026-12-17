#!/bin/zsh
# Restore the HPECWake backed up by install.sh (1.2.1) into OCXE. One boot without the diagnostics: boot-arg -hpecnobusy.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); P=${PROFILE:-OCXE}; K=/Volumes/OCBOOT/EFI/$P/Kexts/HPECWake.kext
B=$(ls -d "$HERE"/installed-backup-$P-* 2>/dev/null | sort | head -1 || true)
SRC=${B:+$B/HPECWake.kext}; [ -n "$SRC" ] || SRC=$HOME/hackintosh/usb/kext-audit-20261216/HPECWake/HPECWake.kext
echo "restoring $SRC ($(shasum -a 256 $SRC/Contents/MacOS/HPECWake | cut -c1-8))"; rm -rf "$K"; ditto "$SRC" "$K"
$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate /Volumes/OCBOOT/EFI/$P/config.plist | tail -1
