#!/usr/bin/env bash
# Put HPECWake 1.1.1 (108eac75) back into EFI/<profile> (default OCXE). No sudo, config.plist untouched.
#   bash rollback.sh [OCXE|OC]
# Faster, no reboot needed, keeps 1.2.0's logging: sudo sysctl debug.hpecwake.resleep=0
# One boot only: add -hpecnoresleep to boot-args from the OpenCore picker (or pick the other profile).
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
PROFILE=${1:-OCXE}
case $PROFILE in OC|OCXE) ;; *) echo "usage: rollback.sh [OCXE|OC]"; exit 2 ;; esac
EFI=${EFI_ROOT:-/Volumes/OCBOOT/EFI}/$PROFILE
OCV=$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate
SHA_OLD=108eac75693d601c69a9d2406ba4416f9d2223e4f2dc8f88e098bc7bed290e7c
K="$HERE/rollback/HPECWake.kext"
[ "$(shasum -a 256 "$K/Contents/MacOS/HPECWake" | cut -d' ' -f1)" = $SHA_OLD ] || { echo "rollback kext hash mismatch"; exit 1; }
[ -d "$EFI/Kexts" ] || { echo "no $EFI/Kexts (is OCBOOT mounted?)"; exit 1; }
rm -rf "$EFI/Kexts/HPECWake.kext"
cp -R "$K" "$EFI/Kexts/"
shasum -a 256 "$EFI/Kexts/HPECWake.kext/Contents/MacOS/HPECWake" | cut -c1-8
"$OCV" "$EFI/config.plist" | tail -1
echo "== $PROFILE back on HPECWake 1.1.1. Reboot to apply."
