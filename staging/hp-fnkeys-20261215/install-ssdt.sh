#!/bin/bash
# Install / remove SSDT-HPFNKEYS in OpenCore (EFI/OC and EFI/OCXE kept identical). No sudo needed.
#   bash install-ssdt.sh --check [--probe]   validate on temp copies only (writes nothing to OCBOOT)
#   bash install-ssdt.sh                     production table SSDT-HPFNKEYS.aml (e001/e002 -> F20)
#   bash install-ssdt.sh --probe             plan B, one boot: SSDT-HPFNKEYS-PROBE.aml (6 candidates -> F-keys)
#   bash install-ssdt.sh --remove            take every SSDT-HPFNKEYS* entry and AML out again
# Each run backs up both configs to ~/hackintosh/backups first. Takes effect at the next boot.
# OCSAFE/OCGOP are never touched (F9 fallback).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
EFI=${EFI:-/Volumes/OCBOOT/EFI}
OCV=${OCV:-$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate}
CHECK=0; T=SSDT-HPFNKEYS.aml; MODE=add
for a in "$@"; do case $a in
  --check) CHECK=1 ;; --probe) T=SSDT-HPFNKEYS-PROBE.aml ;; --remove) MODE=remove-all ;;
  *) echo "unknown option $a"; exit 2 ;; esac; done
case $T in   # bash 3.2: no associative arrays
  SSDT-HPFNKEYS.aml)       WANT=59a197012243a5f1a9d722b70c183f00e530e8e2ce73984b0e066bd17b37d6eb ;;
  SSDT-HPFNKEYS-PROBE.aml) WANT=c76c7c77ca33155bd6d9a40e25ea8fc73aa759421f533cdafd188dec01d84bb5 ;;
esac
TS=$(date +%Y%m%d-%H%M%S); TMP=$(mktemp -d "${TMPDIR:-/tmp}/hpfnkeys.XXXXXX")
[ -d "$EFI/OC" ] || { echo "$EFI not mounted"; exit 1; }
if [ $MODE = add ]; then
  [ "$(shasum -a 256 "$HERE/$T" | cut -d' ' -f1)" = "$WANT" ] || { echo "$T sha256 mismatch"; exit 1; }
fi
for P in OC OCXE; do
  if [ $MODE = add ]; then python3 -I "$HERE/apply_config.py" add "$T" "$EFI/$P/config.plist" "$TMP/$P.plist"
  else python3 -I "$HERE/apply_config.py" remove-all "$EFI/$P/config.plist" "$TMP/$P.plist"; fi
  "$OCV" "$TMP/$P.plist" | tail -1 | tee "$TMP/$P.ocv"
  grep -q "No issues found" "$TMP/$P.ocv" || { echo "ocvalidate failed for $P - nothing installed"; exit 1; }
done
[ $CHECK = 1 ] && { echo "check OK (temp copies in $TMP; OCBOOT untouched)"; exit 0; }
mkdir -p "$HOME/hackintosh/backups"
for P in OC OCXE; do
  cp -p "$EFI/$P/config.plist" "$HOME/hackintosh/backups/config-$P-prefnkeys-$TS.plist"
  rm -f "$EFI/$P/ACPI/"SSDT-HPFNKEYS*.aml
  [ $MODE = add ] && cp "$HERE/$T" "$EFI/$P/ACPI/$T"
  cp "$TMP/$P.plist" "$EFI/$P/config.plist"
  echo "$P: $("$OCV" "$EFI/$P/config.plist" | tail -1)"
done
echo "backups: ~/hackintosh/backups/config-{OC,OCXE}-prefnkeys-$TS.plist"
[ $MODE = add ] && echo "installed $T - reboot to apply." || echo "removed - reboot to apply."
