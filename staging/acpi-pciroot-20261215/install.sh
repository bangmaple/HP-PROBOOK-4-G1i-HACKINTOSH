#!/usr/bin/env bash
# E3: replace EFI/OC and EFI/OCXE ACPI/DSDT.aml (E1+E2, ed9ea0e8...) with E1+E2+E3 (a83b70e4...).
# No config.plist change, no SSDT. OCGOP/OCSAFE untouched (fallback). Usage: bash install.sh [--dry-run]
set -eu
D=$(cd "$(dirname "$0")" && pwd); E=${EFI_ROOT:-/Volumes/OCBOOT/EFI}
IN=ed9ea0e84e76bd059f5b5cc6a8256b94e2b60bcf7e1d8da1796ede4054af2a2e
OUT=a83b70e4c1f23156e2bd5082b96caac8799e6760ed2453a0149196b3683ad63a
(cd "$D" && shasum -a 256 -c SHA256SUMS >/dev/null) || { echo "SHA256SUMS mismatch"; exit 1; }
[ "$(shasum -a 256 "$D/dsdt/DSDT-E1E2E3.aml" | cut -d' ' -f1)" = $OUT ] || exit 1
# rebuild from the live file and require the identical result
for p in OC OCXE; do
  f=$E/$p/ACPI/DSDT.aml; h=$(shasum -a 256 "$f" | cut -d' ' -f1)
  if [ "$h" = $OUT ]; then echo "$p: E3 already installed"; continue; fi
  [ "$h" = $IN ] || { echo "$p: unexpected DSDT.aml $h (need E1+E2 $IN); nothing written"; exit 2; }
  t=$(mktemp -d); python3 -I "$D/tools/dsdt_errfix.py" "$f" "$t/DSDT.aml" --fix E3 >/dev/null
  [ "$(shasum -a 256 "$t/DSDT.aml" | cut -d' ' -f1)" = $OUT ] || { echo "$p: rebuild mismatch"; exit 3; }
done
[ "${1:-}" = --dry-run ] && { echo "dry run OK: OC + OCXE DSDT.aml $IN -> $OUT"; exit 0; }
B=${BACKUP_ROOT:-$HOME/hackintosh/backups}/acpi-pciroot-$(date +%Y%m%d-%H%M%S); mkdir -p "$B"
for p in OC OCXE; do
  f=$E/$p/ACPI/DSDT.aml
  [ "$(shasum -a 256 "$f" | cut -d' ' -f1)" = $OUT ] && continue
  mkdir -p "$B/$p"; cp -p "$f" "$B/$p/DSDT.aml"
  cp "$D/dsdt/DSDT-E1E2E3.aml" "$f"; sync
  [ "$(shasum -a 256 "$f" | cut -d' ' -f1)" = $OUT ] && echo "$p: DSDT.aml -> E1+E2+E3"
done
echo "backup: $B   (rollback: bash $D/rollback.sh $B)"
