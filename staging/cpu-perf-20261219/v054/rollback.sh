#!/bin/bash
# Put the pre-install IntelHybridCores (0.5.3 fgup 956f95d3) back into EFI/OCXE, from install.sh's backup or the given dir.
# Runtime alternative without a reboot: sudo sysctl debug.hc_fgpick=0 (exact 0.5.3 behaviour).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; K=IntelHybridCores
BK="${1:-$(cat "$HERE/.last-backup" 2>/dev/null || true)}"
[ -d "$BK/$K.kext" ] || { echo "usage: rollback.sh <backup dir containing $K.kext>"; exit 1; }
ROOT=${EFI_ROOT:-/Volumes/OCBOOT}; DST=$ROOT/EFI/OCXE/Kexts
rm -rf "$DST/$K.kext"; cp -R "$BK/$K.kext" "$DST/"
echo "restored $(shasum -a 256 "$DST/$K.kext/Contents/MacOS/$K" | cut -c1-8) (expect 956f95d3)"
$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate "$ROOT/EFI/OCXE/config.plist" | tail -1
