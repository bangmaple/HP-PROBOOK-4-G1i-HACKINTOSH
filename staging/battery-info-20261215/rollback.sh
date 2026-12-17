#!/usr/bin/env bash
# battery-info-20261215 rollback: put SSDT-HPBATS v2 back in EFI/OC and EFI/OCXE. Run by the USER.
#   bash rollback.sh            (v2 from usb/compat-audit-20261215/battery-sensors, sha pinned)
#   bash rollback.sh <backupdir> (restore exactly what apply.sh saved there)
# To drop the SSDT entirely instead, set the SSDT-HPBATS.aml ACPI->Add entry to Enabled=false (opencore-config skill).
# If macOS does not boot: F9 -> OCGOP/OCSAFE (untouched by apply.sh).
set -euo pipefail
EFI=${EFI:-/Volumes/OCBOOT/EFI}
OCV=${OCV:-$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate}
V2F=$HOME/hackintosh/usb/compat-audit-20261215/battery-sensors/SSDT-HPBATS.aml
V2=4e3c1bd796a736a960005b1318a49fca2f0d392f357e39cc86373ddb02f743f0
for P in OC OCXE; do
  if [ $# -ge 1 ]; then SRC=$1/$P/SSDT-HPBATS.aml; else SRC=$V2F
    [ "$(shasum -a 256 "$SRC" | cut -d' ' -f1)" = "$V2" ] || { echo "v2 file changed: $SRC" >&2; exit 1; }; fi
  [ -f "$SRC" ] || { echo "missing $SRC" >&2; exit 1; }
  cp "$SRC" "$EFI/$P/ACPI/SSDT-HPBATS.aml"; echo "$P: restored $(shasum -a 256 "$SRC" | cut -c1-12)"
  "$OCV" "$EFI/$P/config.plist" | tail -1
done
