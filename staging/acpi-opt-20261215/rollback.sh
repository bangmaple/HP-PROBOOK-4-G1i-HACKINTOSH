#!/usr/bin/env bash
# acpi-opt-20261215 rollback.
#
#   bash rollback.sh <backup-dir> [--exact] [--dry-run]
#
# default  : surgical undo on the CURRENT EFI config.plist of only the changes
#            listed in <backup-dir>/changes.txt (keeps edits other people made
#            after the install, e.g. Wi-Fi boot-args), removes SSDT-LPSSD3.aml if
#            the backup didn't have it, restores the RealtekRTL8111 Info.plist (C5).
# --exact  : put the backed-up config.plist, ACPI/ files and kext Info.plist back
#            verbatim (loses any later edits to those files).
# Every resulting config.plist is ocvalidate'd on a temp copy before it is written.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
EFI=${EFI:-/Volumes/OCBOOT/EFI}
OCV=${OCV:-$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate}
AC="python3 -I $HERE/apply_config.py"
B=${1:-}; shift || true
EXACT=0; DRY=0
for a in "$@"; do
  case $a in --exact) EXACT=1 ;; --dry-run) DRY=1 ;; *) echo "unknown $a" >&2; exit 2 ;; esac
done
[ -n "$B" ] && [ -f "$B/changes.txt" ] || { echo "usage: rollback.sh <backup-dir> [--exact] [--dry-run]" >&2; exit 2; }
[ "$(id -u)" -ne 0 ] || { echo "run as your user, not root" >&2; exit 1; }
(cd "$B" && shasum -a 256 -c sha256.txt >/dev/null) || { echo "backup checksum mismatch in $B" >&2; exit 1; }
CHANGES=$(grep -v '^C5$' "$B/changes.txt" | paste -sd, - || true)
HASC3=$(grep -qx C3 "$B/changes.txt" && echo 1 || echo 0)
HASC5=$(grep -qx C5 "$B/changes.txt" && echo 1 || echo 0)
T=$(mktemp -d "${TMPDIR:-/tmp}/acpiopt-rb.XXXXXX"); chmod 700 "$T"
trap 'rm -rf "$T"' EXIT
ocv_ok() {
  local out; out=$("$OCV" "$1" 2>&1 | grep -viE 'serial|mlb|uuid|rom|platforminfo' || true)
  echo "$out" | tail -1; echo "$out" | grep -q 'No issues found'
}

for P in $(cat "$B/profiles.txt"); do
  [ -d "$B/$P" ] || continue
  echo "== $P"
  if [ $EXACT -eq 1 ]; then
    cp "$B/$P/config.plist" "$T/$P.plist"
  else
    cp "$EFI/$P/config.plist" "$T/$P.plist"
    if [ -n "$CHANGES" ]; then
      $AC --config "$T/$P.plist" --changes "$CHANGES" --revert --orig "$B/$P/config.plist" --diff
    fi
  fi
  ocv_ok "$T/$P.plist" || { echo "ocvalidate failed for $P, nothing written" >&2; exit 1; }
  if [ $DRY -eq 1 ]; then continue; fi
  cp "$T/$P.plist" "$EFI/$P/config.plist"
  if [ $EXACT -eq 1 ]; then
    cp -p "$B/$P/ACPI/"* "$EFI/$P/ACPI/"
  fi
  if [ "$HASC3" = 1 ] && [ ! -f "$B/$P/ACPI/SSDT-LPSSD3.aml" ]; then
    rm -f "$EFI/$P/ACPI/SSDT-LPSSD3.aml"
  fi
  if [ "$HASC5" = 1 ] && [ -f "$B/$P/RealtekRTL8111.Info.plist" ]; then
    cp -p "$B/$P/RealtekRTL8111.Info.plist" "$EFI/$P/Kexts/RealtekRTL8111.kext/Contents/Info.plist"
  fi
  echo "restored $P"
done
if [ $DRY -eq 1 ]; then echo "dry run: nothing written"; exit 0; fi
sync
echo "Rollback done. Reboot to apply."
