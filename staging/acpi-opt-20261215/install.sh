#!/usr/bin/env bash
# acpi-opt-20261215 installer. NOT run by the agent that staged it.
#
#   bash install.sh [--dry-run] [--profiles OC,OCXE] CHANGE [CHANGE ...]
#
# CHANGE: C1 C2 C3 C4 C5 D0 S1 S2 S3 S4 S5 X1, or "acpi" (= C1 C2 C3).
# Recommended: one change (or one group) per reboot, in the README order.
#
# What it does, for each profile (default EFI/OC and EFI/OCXE; OCGOP and
# OCSAFE are never touched and stay as the fallback boot entries):
#   1. backup  config.plist + ACPI/ (+ RealtekRTL8111.kext for C5) to
#      ~/hackintosh/backups/acpi-opt-<timestamp>/<profile>/
#   2. edit a temporary copy of config.plist with apply_config.py
#   3. ocvalidate the copy; abort on any issue
#   4. copy SSDT-LPSSD3.aml (C3), the new config.plist and (C5) the kext's
#      Info.plist into the EFI.
# Undo: bash rollback.sh ~/hackintosh/backups/acpi-opt-<timestamp>
# Needs no sudo (OCBOOT is FAT32 mounted for this user).
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
EFI=${EFI:-/Volumes/OCBOOT/EFI}
OCV=${OCV:-$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate}
AC="python3 -I $HERE/apply_config.py"
DRY=0; PROFILES="OC OCXE"; CHANGES=()

while [ $# -gt 0 ]; do
  case $1 in
    --dry-run) DRY=1 ;;
    --profiles) PROFILES=${2//,/ }; shift ;;
    acpi) CHANGES+=(C1 C2 C3) ;;
    C1|C2|C3|C4|C5|D0|S1|S2|S3|S4|S5|X1) CHANGES+=("$1") ;;
    -h|--help) sed -n '2,20p' "$0"; exit 0 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
  shift
done
[ ${#CHANGES[@]} -gt 0 ] || { echo "no change given (see --help)" >&2; exit 2; }
[ "$(id -u)" -ne 0 ] || { echo "run as your user, not root" >&2; exit 1; }
CFG_CHANGES=$(printf '%s\n' "${CHANGES[@]}" | grep -v '^C5$' | sort -u | paste -sd, - || true)
has() { printf '%s\n' "${CHANGES[@]}" | grep -qx "$1"; }

# ---- preflight
[ -x "$OCV" ] || { echo "ocvalidate not found: $OCV" >&2; exit 1; }
for P in $PROFILES; do
  [ -f "$EFI/$P/config.plist" ] || { echo "missing $EFI/$P/config.plist" >&2; exit 1; }
  [ -w "$EFI/$P/config.plist" ] || { echo "$EFI/$P not writable (OCBOOT mounted read-only?)" >&2; exit 1; }
done
if has C3; then
  [ -f "$HERE/C3-lpss-d3/SSDT-LPSSD3.aml" ] || { echo "SSDT-LPSSD3.aml missing" >&2; exit 1; }
fi
if has C5; then
  for P in $PROFILES; do
    [ -f "$EFI/$P/Kexts/RealtekRTL8111.kext/Contents/Info.plist" ] || { echo "no RealtekRTL8111.kext in $P" >&2; exit 1; }
  done
fi

TS=$(date +%Y%m%d-%H%M%S)
B=${BACKUPS:-$HOME/hackintosh/backups}/acpi-opt-$TS
T=$(mktemp -d "${TMPDIR:-/tmp}/acpiopt-inst.XXXXXX"); chmod 700 "$T"
trap 'rm -rf "$T"' EXIT

ocv_ok() {  # never echo identity-related lines
  local out; out=$("$OCV" "$1" 2>&1 | grep -viE 'serial|mlb|uuid|rom|platforminfo' || true)
  echo "$out" | tail -2
  echo "$out" | grep -q 'No issues found'
}

echo "changes: ${CHANGES[*]}   profiles: $PROFILES   dry-run: $DRY"
# ---- stage + validate everything first (nothing written to the EFI yet)
for P in $PROFILES; do
  cp "$EFI/$P/config.plist" "$T/$P.plist"
  if [ -n "$CFG_CHANGES" ]; then
    echo "== $P: config changes $CFG_CHANGES"
    $AC --config "$T/$P.plist" --changes "$CFG_CHANGES" --diff
    ocv_ok "$T/$P.plist" || { echo "ocvalidate failed for $P, nothing installed" >&2; exit 1; }
  fi
  if has C5; then
    cp "$EFI/$P/Kexts/RealtekRTL8111.kext/Contents/Info.plist" "$T/$P.rtl.plist"
    $AC --kext-plist "$T/$P.rtl.plist" --lan-aspm on
    plutil -lint "$T/$P.rtl.plist" >/dev/null
  fi
done
if [ $DRY -eq 1 ]; then echo "dry run: nothing written"; exit 0; fi

# ---- backup
mkdir -p "$B"
printf '%s\n' "${CHANGES[@]}" > "$B/changes.txt"
echo "$PROFILES" > "$B/profiles.txt"
for P in $PROFILES; do
  mkdir -p "$B/$P"
  cp -p "$EFI/$P/config.plist" "$B/$P/config.plist"
  cp -Rp "$EFI/$P/ACPI" "$B/$P/ACPI"
  if has C5; then cp -p "$EFI/$P/Kexts/RealtekRTL8111.kext/Contents/Info.plist" "$B/$P/RealtekRTL8111.Info.plist"; fi
done
chmod -R go-rwx "$B"
(cd "$B" && find . -type f ! -name sha256.txt -exec shasum -a 256 {} + > sha256.txt)
echo "backup: $B"

# ---- install
for P in $PROFILES; do
  if has C3; then cp "$HERE/C3-lpss-d3/SSDT-LPSSD3.aml" "$EFI/$P/ACPI/SSDT-LPSSD3.aml"; fi
  if [ -n "$CFG_CHANGES" ]; then cp "$T/$P.plist" "$EFI/$P/config.plist"; fi
  if has C5; then cp "$T/$P.rtl.plist" "$EFI/$P/Kexts/RealtekRTL8111.kext/Contents/Info.plist"; fi
  ocv_ok "$EFI/$P/config.plist" >/dev/null || { echo "post-install ocvalidate failed on $P: run rollback.sh $B" >&2; exit 1; }
  echo "installed in $P"
done
sync
cat <<EOF

Done. Backup: $B
Reboot (default entry = EFI/OC; EFI/OCXE got the same change).
If it doesn't boot: F9 -> "OpenCore SAFE (HP)" or EFI/OCGOP/OpenCore.efi (untouched),
then: bash $HERE/rollback.sh $B
After boot: bash $HERE/verify.sh
EOF
