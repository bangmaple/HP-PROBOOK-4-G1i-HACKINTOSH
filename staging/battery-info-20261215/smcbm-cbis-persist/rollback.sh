#!/usr/bin/env bash
# Restore SMCBatteryManager.kext from an install.sh backup:  bash rollback.sh ~/hackintosh/backups/smcbm-cbis-<ts>
# No backup at hand: copy ~/hackintosh/repo_src/components/09-power-smc-sensors/active/SMCBatteryManager.kext (upstream 1.3.9).
# Boot failure: F9 -> OCGOP/OCSAFE (untouched).
set -euo pipefail
B=${1:?backup dir}; EFI=${EFI:-/Volumes/OCBOOT/EFI}
for P in OC OCXE; do
  [ -d "$B/$P/SMCBatteryManager.kext" ] || { echo "missing $B/$P/SMCBatteryManager.kext" >&2; exit 1; }
  rm -rf "$EFI/$P/Kexts/SMCBatteryManager.kext"; cp -R "$B/$P/SMCBatteryManager.kext" "$EFI/$P/Kexts/"
  echo "$P restored $(shasum -a 256 "$EFI/$P/Kexts/SMCBatteryManager.kext/Contents/MacOS/SMCBatteryManager" | cut -c1-12)"
done
