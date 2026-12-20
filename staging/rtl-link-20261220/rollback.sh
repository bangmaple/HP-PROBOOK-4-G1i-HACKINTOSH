#!/bin/bash
# Restore the OCXE RealtekRTL8111 kext from the backup install.sh made. User runs it, no sudo.
set -euo pipefail
EFI=${RL_EFI:-/Volumes/OCBOOT/EFI}
BK=${RL_BK:-$HOME/hackintosh/backups/rtl-link-20261220}
OCV=$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate
DST="$EFI/OCXE/Kexts/RealtekRTL8111.kext"
[ -f "$BK/OCXE.last" ] || { echo "no backup record in $BK"; exit 1; }
SRC=$(cat "$BK/OCXE.last"); [ -d "$SRC" ] || { echo "backup missing: $SRC"; exit 1; }
cp -R "$SRC" "$DST.new"; mv "$DST" "$DST.old" && mv "$DST.new" "$DST" && rm -rf "$DST.old"
echo "restored from $SRC: $(shasum -a 256 "$DST/Contents/MacOS/RealtekRTL8111" | cut -c1-8)"
if [ -x "$OCV" ]; then "$OCV" "$EFI/OCXE/config.plist" | tail -1; fi
