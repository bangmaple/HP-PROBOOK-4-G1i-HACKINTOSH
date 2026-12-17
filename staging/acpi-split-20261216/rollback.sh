#!/usr/bin/env bash
# acpi-split-20261216 rollback (no sudo). Restores the full-DSDT setup from an install backup.
#   bash rollback.sh ~/hackintosh/backups/acpi-split-<profile>-<ts> [--dry-run]
#        surgical: puts back only the backup's ACPI section into the CURRENT config.plist (other
#        sections keep any later edits), restores ACPI/DSDT.aml + SSDT-GPEMLC.aml v1, removes
#        SSDT-RTCFIX.aml + SSDT-CNVWSTA.aml. Refuses if the ACPI section was edited after install
#        (--force overrides).
#   bash rollback.sh <backup> --exact [--dry-run]
#        restores config.plist and the ACPI files verbatim from the backup.
# If macOS does not boot: F9 -> boot the other OpenCore profile (OC or OCXE), or OCSAFE / OCGOP,
# then run this from macOS. Test hooks: EFI_ROOT (default /Volumes/OCBOOT/EFI).
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
BK=${1:?usage: rollback.sh BACKUP_DIR [--exact] [--dry-run] [--force]}
shift
EXACT=0; DRY=0; FORCE=0
for a in "$@"; do
  case $a in --exact) EXACT=1 ;; --dry-run) DRY=1 ;; --force) FORCE=1 ;; *) echo "unknown arg $a"; exit 2 ;; esac
done
BK=$(cd "$BK" && pwd)
PROFILE=$(cat "$BK/PROFILE")
EFI_ROOT=${EFI_ROOT:-/Volumes/OCBOOT/EFI}
EFI=$EFI_ROOT/$PROFILE
OCV=$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate
PY="python3 -I"
die() { echo "ERROR: $*" >&2; exit 1; }
sha() { shasum -a 256 "$1" | cut -d' ' -f1; }

echo "== acpi-split rollback: $BK -> $EFI ($([ $EXACT = 1 ] && echo exact || echo surgical)$([ $DRY = 1 ] && echo ', dry run'))"
(cd "$BK" && shasum -a 256 -c MANIFEST.sha256 --quiet) || die "backup does not match its MANIFEST.sha256"
[ -f "$EFI/config.plist" ] || die "no $EFI/config.plist"
TMP=$(mktemp -d "${TMPDIR:-/tmp}/acpisplit-rollback.XXXX"); trap 'rm -rf "$TMP"' EXIT

if [ $EXACT = 1 ]; then
  extra=$(cd "$EFI/ACPI" && for f in *; do [ -e "$BK/ACPI/$f" ] || echo "$f"; done)
  echo "   files in $EFI/ACPI not in the backup (will be removed): ${extra:-none}"
  for f in $extra; do
    case $f in SSDT-RTCFIX.aml|SSDT-CNVWSTA.aml) ;; *) [ $FORCE = 1 ] || die "unexpected extra file $f (added after install?) - use --force to remove it";; esac
  done
  if [ $DRY = 1 ]; then echo "== dry run: nothing written"; exit 0; fi
  cp -p "$BK/config.plist" "$EFI/config.plist"
  cp -p "$BK"/ACPI/* "$EFI/ACPI/"
  for f in $extra; do rm -f "$EFI/ACPI/$f"; done
else
  st=$($PY "$HERE/tools/apply_acpi_split.py" state "$EFI/config.plist" | head -1)
  [ "$st" = post ] || [ $FORCE = 1 ] || die "current config is not in the acpi-split state ($st)"
  now=$($PY -c 'import plistlib,sys,hashlib; print(hashlib.sha256(plistlib.dumps(plistlib.load(open(sys.argv[1],"rb"))["ACPI"])).hexdigest())' "$EFI/config.plist")
  [ "$now" = "$(cat "$BK/post-acpi.sha256")" ] || [ $FORCE = 1 ] || die "ACPI section changed since install (other ACPI edits would be lost) - use --exact or --force"
  $PY - "$EFI/config.plist" "$BK/config.plist" "$TMP/config.plist" <<'EOF'
import plistlib, sys
cur = plistlib.load(open(sys.argv[1], 'rb')); bk = plistlib.load(open(sys.argv[2], 'rb'))
cur['ACPI'] = bk['ACPI']
plistlib.dump(cur, open(sys.argv[3], 'wb'))
print('   ACPI section taken from the backup; all other sections kept from the current config')
EOF
  "$OCV" "$TMP/config.plist" 2>&1 | grep -q 'No issues found' || die "ocvalidate failed on the rolled-back config"
  echo "   ocvalidate (rolled-back config, temp copy): No issues found"
  for f in SSDT-RTCFIX SSDT-CNVWSTA; do
    if [ -e "$EFI/ACPI/$f.aml" ] && [ "$(sha "$EFI/ACPI/$f.aml")" != "$(sha "$HERE/ssdt/$f.aml")" ] && [ $FORCE = 0 ]; then
      die "$EFI/ACPI/$f.aml is not the staged file - use --force"
    fi
  done
  if [ $DRY = 1 ]; then echo "== dry run: nothing written"; exit 0; fi
  cp -p "$BK/ACPI/DSDT.aml" "$BK/ACPI/SSDT-GPEMLC.aml" "$EFI/ACPI/"
  rm -f "$EFI/ACPI/SSDT-RTCFIX.aml" "$EFI/ACPI/SSDT-CNVWSTA.aml"
  cp "$TMP/config.plist" "$EFI/config.plist"
fi
sync
for f in DSDT.aml SSDT-GPEMLC.aml; do
  [ "$(sha "$EFI/ACPI/$f")" = "$(sha "$BK/ACPI/$f")" ] || die "restore check failed for $f"
done
"$OCV" "$EFI/config.plist" 2>&1 | grep -q 'No issues found' || die "ocvalidate failed on the restored config"
echo "   state: $($PY "$HERE/tools/apply_acpi_split.py" state "$EFI/config.plist" | head -1) (pre = full DSDT.aml setup)"
echo "== rolled back $EFI; reboot to use it"
