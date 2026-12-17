#!/usr/bin/env bash
# acpi-errfix-20261215 installer. NOT run by the agent that staged it.
#
#   bash install.sh [--dry-run] [--profiles OC,OCXE] E1|E2 [E2]
#
#   E1  EC0._REG -> ECRI -> ITLB AE_BAD_PARAMETER chain (4 boot-log messages)
#       DSDT.aml: ECRI calls XTLB/XPRI instead of ITLB/PRIT; adds SSDT-ECREG.aml
#   E2  "\_GPE: Missing expected return value" / "Expected return object of type Integer"
#       DSDT.aml: GP1E module-level Ifs under \_GPE -> Scope, _LC7/_LA7 -> XLC7/XLA7;
#       adds SSDT-GPEMLC.aml (re-creates _LC7/_LA7 under the same GP1E condition)
# Each fix = one DSDT.aml edit + one SSDT; the script always installs them together.
# Recommended: E1 alone, reboot + verify.sh, then E2 alone, reboot + verify.sh.
#
# Per profile (default EFI/OC and EFI/OCXE; OCGOP and OCSAFE are never touched and
# stay as fallback boot entries with the old ACPI):
#   1. DSDT.aml must be a known build (sha256 pinned in tools/dsdt_errfix.py)
#   2. build the new DSDT.aml + edit a config.plist copy in a temp dir; ocvalidate it
#   3. backup config.plist + ACPI/ to ~/hackintosh/backups/acpi-errfix-<ts>/<profile>/
#   4. copy SSDT(s), DSDT.aml and config.plist into the EFI; ocvalidate again
# Undo: bash rollback.sh ~/hackintosh/backups/acpi-errfix-<ts>
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
EFI=${EFI:-/Volumes/OCBOOT/EFI}
OCV=${OCV:-$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate}
DRY=0; PROFILES="OC OCXE"; FIXES=()
while [ $# -gt 0 ]; do
  case $1 in
    --dry-run) DRY=1 ;;
    --profiles) PROFILES=${2//,/ }; shift ;;
    E1|E2) FIXES+=("$1") ;;
    -h|--help) sed -n '2,22p' "$0"; exit 0 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
  shift
done
[ ${#FIXES[@]} -gt 0 ] || { echo "no fix given (E1 and/or E2; see --help)" >&2; exit 2; }
[ "$(id -u)" -ne 0 ] || { echo "run as your user, not root" >&2; exit 1; }
[ -x "$OCV" ] || { echo "ocvalidate not found: $OCV" >&2; exit 1; }
( cd "$HERE" && shasum -a 256 -c SHA256SUMS --quiet ) || { echo "staged files do not match SHA256SUMS" >&2; exit 1; }
ssdt_of() { case $1 in E1) echo E1-ec-reg/SSDT-ECREG.aml ;; E2) echo E2-gpe-mlc/SSDT-GPEMLC.aml ;; esac; }
FARGS=(); CARGS=(); for x in "${FIXES[@]}"; do FARGS+=(--fix "$x"); CARGS+=(--add "$x"); done

T=$(mktemp -d "${TMPDIR:-/tmp}/acpierrfix-inst.XXXXXX"); chmod 700 "$T"; trap 'rm -rf "$T"' EXIT
ocv_ok() { local out; out=$("$OCV" "$1" 2>&1 | grep -viE 'serial|mlb|uuid|rom|platforminfo' || true); echo "$out" | tail -1; echo "$out" | grep -q 'No issues found'; }

echo "fixes: ${FIXES[*]}   profiles: $PROFILES   dry-run: $DRY"
for P in $PROFILES; do
  [ -f "$EFI/$P/config.plist" ] && [ -f "$EFI/$P/ACPI/DSDT.aml" ] || { echo "missing $EFI/$P config.plist or ACPI/DSDT.aml" >&2; exit 1; }
  [ $DRY -eq 1 ] || [ -w "$EFI/$P/config.plist" ] || { echo "$EFI/$P not writable" >&2; exit 1; }
  echo "== $P"
  python3 -I "$HERE/tools/dsdt_errfix.py" "$EFI/$P/ACPI/DSDT.aml" "$T/$P.DSDT.aml" "${FARGS[@]}"
  cp "$EFI/$P/config.plist" "$T/$P.plist"
  python3 -I "$HERE/tools/apply_config.py" "$T/$P.plist" "${CARGS[@]}"
  ocv_ok "$T/$P.plist" || { echo "ocvalidate failed for $P, nothing installed" >&2; exit 1; }
done
if [ $DRY -eq 1 ]; then echo "dry run: nothing written"; exit 0; fi

TS=$(date +%Y%m%d-%H%M%S)
B=${BACKUPS:-$HOME/hackintosh/backups}/acpi-errfix-$TS
mkdir -p "$B"; printf '%s\n' "${FIXES[@]}" > "$B/fixes.txt"; echo "$PROFILES" > "$B/profiles.txt"
for P in $PROFILES; do
  mkdir -p "$B/$P"; cp -p "$EFI/$P/config.plist" "$B/$P/config.plist"; cp -Rp "$EFI/$P/ACPI" "$B/$P/ACPI"
  : > "$B/$P/added-files.txt"
  for x in "${FIXES[@]}"; do f=$(basename "$(ssdt_of "$x")"); [ -e "$EFI/$P/ACPI/$f" ] || echo "$f" >> "$B/$P/added-files.txt"; done
  shasum -a 256 "$T/$P.DSDT.aml" | cut -d' ' -f1 > "$B/$P/installed-dsdt.sha256"
done
chmod -R go-rwx "$B"; (cd "$B" && find . -type f ! -name sha256.txt -exec shasum -a 256 {} + > sha256.txt)
echo "backup: $B"
for P in $PROFILES; do
  for x in "${FIXES[@]}"; do cp "$HERE/$(ssdt_of "$x")" "$EFI/$P/ACPI/"; done
  cp "$T/$P.DSDT.aml" "$EFI/$P/ACPI/DSDT.aml"
  cp "$T/$P.plist" "$EFI/$P/config.plist"
  cmp -s "$T/$P.DSDT.aml" "$EFI/$P/ACPI/DSDT.aml" || { echo "DSDT.aml copy mismatch on $P: run rollback.sh $B" >&2; exit 1; }
  ocv_ok "$EFI/$P/config.plist" >/dev/null || { echo "post-install ocvalidate failed on $P: run rollback.sh $B" >&2; exit 1; }
  echo "installed ${FIXES[*]} in $P"
done
sync
cat <<MSG

Done. Backup: $B
Reboot (default entry EFI/OC; EFI/OCXE got the same change).
If it doesn't boot: F9 -> "OpenCore SAFE (HP)" or EFI/OCGOP (old ACPI, untouched), then
  bash $HERE/rollback.sh $B
After boot: bash $HERE/verify.sh
MSG
