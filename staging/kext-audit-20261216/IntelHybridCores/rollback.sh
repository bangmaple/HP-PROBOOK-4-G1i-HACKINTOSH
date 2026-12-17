#!/bin/bash
# Put the pre-install IntelHybridCores back into EFI/OCXE (from install.sh's backup, else from the given dir).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; K=IntelHybridCores
BK="${1:-$(cat "$HERE/.last-backup" 2>/dev/null || true)}"
[ -d "$BK/$K.kext" ] || { echo "usage: rollback.sh <backup dir containing $K.kext>"; exit 1; }
DST=/Volumes/OCBOOT/EFI/OCXE/Kexts
rm -rf "$DST/$K.kext"; cp -R "$BK/$K.kext" "$DST/"
echo "restored $(shasum -a 256 "$DST/$K.kext/Contents/MacOS/$K" | cut -c1-8) (expect e5835a8d)"
$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate /Volumes/OCBOOT/EFI/OCXE/config.plist | tail -1
