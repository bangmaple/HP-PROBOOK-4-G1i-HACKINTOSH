#!/usr/bin/env bash
# Undo an acpi-errfix-20261215 install.
#   bash rollback.sh [--dry-run] [--exact] ~/hackintosh/backups/acpi-errfix-<ts>
# default (surgical): DSDT.aml <- backup copy (only if the EFI still has the DSDT this
#   install wrote, else it stops), the install's ACPI->Add entries removed from the
#   CURRENT config.plist (later edits by others are kept), the SSDT files it added deleted.
# --exact: config.plist and the whole ACPI/ folder restored verbatim from the backup.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
EFI=${EFI:-/Volumes/OCBOOT/EFI}
OCV=${OCV:-$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate}
DRY=0; EXACT=0; B=
while [ $# -gt 0 ]; do
  case $1 in --dry-run) DRY=1 ;; --exact) EXACT=1 ;; -h|--help) sed -n '2,8p' "$0"; exit 0 ;; *) B=$1 ;; esac; shift
done
[ -n "$B" ] && [ -f "$B/fixes.txt" ] || { echo "usage: rollback.sh [--dry-run] [--exact] <backup dir>" >&2; exit 2; }
(cd "$B" && shasum -a 256 -c sha256.txt --quiet) || { echo "backup checksum mismatch" >&2; exit 1; }
FIXES=$(cat "$B/fixes.txt"); PROFILES=$(cat "$B/profiles.txt")
RARGS=(); for x in $FIXES; do RARGS+=(--remove "$x"); done
T=$(mktemp -d "${TMPDIR:-/tmp}/acpierrfix-rb.XXXXXX"); trap 'rm -rf "$T"' EXIT
for P in $PROFILES; do
  echo "== $P (fixes: $FIXES)"
  if [ $EXACT -eq 1 ]; then
    echo "restore $B/$P/config.plist and ACPI/ verbatim"
    [ $DRY -eq 1 ] || { cp -p "$B/$P/config.plist" "$EFI/$P/config.plist"; rm -rf "$EFI/$P/ACPI"; cp -Rp "$B/$P/ACPI" "$EFI/$P/ACPI"; }
    continue
  fi
  cur=$(shasum -a 256 "$EFI/$P/ACPI/DSDT.aml" | cut -d' ' -f1)
  if [ "$cur" != "$(cat "$B/$P/installed-dsdt.sha256")" ]; then
    echo "EFI/$P DSDT.aml changed since this install ($cur); use --exact or restore by hand" >&2; exit 1
  fi
  cp "$EFI/$P/config.plist" "$T/$P.plist"
  python3 -I "$HERE/tools/apply_config.py" "$T/$P.plist" "${RARGS[@]}"
  "$OCV" "$T/$P.plist" 2>&1 | grep -q 'No issues found' || { echo "ocvalidate failed on rolled-back $P config" >&2; exit 1; }
  echo "DSDT.aml <- backup; remove: $(tr '\n' ' ' < "$B/$P/added-files.txt")"
  [ $DRY -eq 1 ] && continue
  cp -p "$B/$P/ACPI/DSDT.aml" "$EFI/$P/ACPI/DSDT.aml"
  cp "$T/$P.plist" "$EFI/$P/config.plist"
  while read -r f; do [ -n "$f" ] && rm -f "$EFI/$P/ACPI/$f"; done < "$B/$P/added-files.txt"
done
[ $DRY -eq 1 ] && echo "dry run: nothing written" || { sync; echo "rolled back; reboot"; }
