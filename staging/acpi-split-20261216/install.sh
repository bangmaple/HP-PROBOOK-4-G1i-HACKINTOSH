#!/usr/bin/env bash
# acpi-split-20261216 installer - replaces the full DSDT.aml (ACPI->Add) with OpenCore ACPI->Patch
# entries on the firmware DSDT + Darwin-gated SSDTs. One profile per run, OCXE first.
#
#   bash install.sh --dry-run            # OCXE: all checks + ocvalidate on a temp copy, writes nothing
#   bash install.sh                      # OCXE: backup, install, re-validate
#   (reboot into OCXE, then: bash verify-boot.sh)
#   bash install.sh OC                   # default profile, only after OCXE booted and verified
#
# Writes only EFI/<profile>/config.plist and EFI/<profile>/ACPI/ (OCSAFE/OCGOP are never touched).
# No sudo. Backup: ~/hackintosh/backups/acpi-split-<profile>-<timestamp>/ (rollback.sh uses it).
# Test hooks: EFI_ROOT (default /Volumes/OCBOOT/EFI), BACKUP_ROOT (default ~/hackintosh/backups),
#             OCLOG_DIR (default /Volumes/OCBOOT).
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
PROFILE=OCXE; DRY=0; FORCE=0
for a in "$@"; do
  case $a in
    --dry-run) DRY=1 ;;
    --force) FORCE=1 ;;
    OC|OCXE) PROFILE=$a ;;
    *) echo "usage: install.sh [--dry-run] [--force] [OCXE|OC]"; exit 2 ;;
  esac
done
EFI_ROOT=${EFI_ROOT:-/Volumes/OCBOOT/EFI}
BACKUP_ROOT=${BACKUP_ROOT:-$HOME/hackintosh/backups}
OCLOG_DIR=${OCLOG_DIR:-/Volumes/OCBOOT}
EFI=$EFI_ROOT/$PROFILE
OCV=$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate
PY="python3 -I"
die() { echo "ERROR: $*" >&2; exit 1; }
sha() { shasum -a 256 "$1" | cut -d' ' -f1; }

# expected pre-install files (EFI/OC == EFI/OCXE on 2026-12-16)
SHA_DSDT=a83b70e4c1f23156e2bd5082b96caac8799e6760ed2453a0149196b3683ad63a      # DSDT.aml (E1+E2+E3)
SHA_ECREG=b4529782f2d6bd242958b1e35ed9018fa0f2b469614e76a4de0b71e76043064e     # acpi-errfix E1, unchanged
SHA_XOSI=367d5d7e51da1eb8b17947b94b2554bbeb5e62fb5c1f3125c744614e47ba8e1f      # unchanged
SHA_GPEMLC1=9fdc6df21e7a8a8c66573c754471eab7da8efe84cfce5c535786c57e2274a337   # v1, replaced by v2

echo "== acpi-split-20261216 install -> $EFI $([ $DRY = 1 ] && echo '(dry run)')"
(cd "$HERE" && shasum -a 256 -c SHA256SUMS --quiet) || die "staged files do not match SHA256SUMS"
[ -f "$OCV" ] || die "ocvalidate not found: $OCV"
[ -f "$EFI/config.plist" ] || die "no $EFI/config.plist (is OCBOOT mounted?)"
[ -w "$EFI/config.plist" ] && [ -w "$EFI/ACPI" ] || die "$EFI not writable"

if [ "$PROFILE" = OC ] && [ $FORCE = 0 ]; then
  st=$($PY "$HERE/tools/apply_acpi_split.py" state "$EFI_ROOT/OCXE/config.plist" | head -1)
  [ "$st" = post ] || die "install and boot-test OCXE first (EFI/OCXE state: $st). --force overrides."
fi

# firmware fingerprint from the newest OpenCore log: the patches were built for DSDT 8DEA, 359504 bytes
LOGF=$(ls -t "$OCLOG_DIR"/opencore-*.txt 2>/dev/null | head -1 || true)
if [ -n "$LOGF" ]; then
  dl=$(grep -a -m1 'Detected DSDT at' "$LOGF" | grep -o 'of [0-9]* bytes' || true)
  [ "$dl" = "of 359504 bytes" ] || die "firmware DSDT in $LOGF is '$dl', patches were built for 359504 bytes (BIOS update?). Run: python3 -I tools/check_bios.py dsdt <new dump>"
  echo "   firmware DSDT size OK (359504) in $(basename "$LOGF")"
else
  echo "   WARNING: no OpenCore log in $OCLOG_DIR - firmware DSDT size not checked"
fi

# live files must be the tested pre-install state
st=$($PY "$HERE/tools/apply_acpi_split.py" state "$EFI/config.plist")
[ "$(echo "$st" | head -1)" != post ] || die "$PROFILE already has acpi-split installed (use rollback.sh first to reinstall)"
[ "$(echo "$st" | head -1)" = pre ] || die "config.plist ACPI section is not in the expected state: $st"
[ -f "$EFI/ACPI/DSDT.aml" ] || die "$EFI/ACPI/DSDT.aml missing"
[ "$(sha "$EFI/ACPI/DSDT.aml")" = "$SHA_DSDT" ] || die "$EFI/ACPI/DSDT.aml is not the tested a83b70e4 build"
for f in SSDT-ECREG:$SHA_ECREG SSDT-XOSI:$SHA_XOSI SSDT-GPEMLC:$SHA_GPEMLC1; do
  n=${f%%:*}; h=${f#*:}
  case "$(sha "$EFI/ACPI/$n.aml")" in $h*) ;; *) die "$EFI/ACPI/$n.aml differs from the tested version ($h)";; esac
done

TMP=$(mktemp -d "${TMPDIR:-/tmp}/acpisplit-install.XXXX")
WRITING=0
cleanup() { rm -rf "$TMP"; }
restore() {
  if [ $WRITING = 1 ]; then
    echo "!! install failed while writing - restoring $EFI from $BK" >&2
    cp -p "$BK/config.plist" "$EFI/config.plist"
    cp -p "$BK/ACPI/DSDT.aml" "$BK/ACPI/SSDT-GPEMLC.aml" "$EFI/ACPI/"
    rm -f "$EFI/ACPI/SSDT-RTCFIX.aml" "$EFI/ACPI/SSDT-CNVWSTA.aml"
    echo "!! restored; nothing else changed" >&2
  fi
  cleanup
}
trap restore EXIT

cp "$EFI/config.plist" "$TMP/config.orig.plist"
$PY "$HERE/tools/apply_acpi_split.py" apply "$TMP/config.orig.plist" "$TMP/config.plist" "$HERE/patches/acpi-patch-DSDT.plist" | sed 's/^/   /'
"$OCV" "$TMP/config.plist" > "$TMP/ocv.txt" 2>&1 || true
grep -q 'No issues found' "$TMP/ocv.txt" || { cat "$TMP/ocv.txt"; die "ocvalidate failed on the new config"; }
echo "   ocvalidate (new config, temp copy): No issues found"
$PY - "$TMP/config.plist" "$HERE/patches/acpi-section-$PROFILE.plist" "$TMP/config.orig.plist" <<'EOF' || die "new ACPI section differs from the staged/tested one"
import plistlib, sys
new = plistlib.load(open(sys.argv[1], 'rb')); ref = plistlib.load(open(sys.argv[2], 'rb')); old = plistlib.load(open(sys.argv[3], 'rb'))
assert new['ACPI'] == ref, 'ACPI section != staged acpi-section plist'
assert all(new[k] == old[k] for k in old if k != 'ACPI'), 'non-ACPI section changed'
print('   ACPI section == staged/tested; all other sections unchanged')
print('   ACPI/Add  :', len(old['ACPI']['Add']), '->', len(new['ACPI']['Add']), 'entries (- DSDT.aml, + SSDT-RTCFIX, + SSDT-CNVWSTA)')
print('   ACPI/Patch:', len(old['ACPI']['Patch']), '->', len(new['ACPI']['Patch']), 'entries (- 2 global legacy patches, + 26 acpi-split DSDT patches; C2 kept)')
EOF

if [ $DRY = 1 ]; then echo "== dry run OK: nothing written"; exit 0; fi

TS=$(date +%Y%m%d-%H%M%S)
BK=$BACKUP_ROOT/acpi-split-$PROFILE-$TS
mkdir -p "$BK"
cp -p "$EFI/config.plist" "$BK/config.plist"
cp -Rp "$EFI/ACPI" "$BK/ACPI"
echo "$PROFILE" > "$BK/PROFILE"
(cd "$BK" && shasum -a 256 config.plist ACPI/* > MANIFEST.sha256)
echo "   backup: $BK"

WRITING=1
cp "$HERE/ssdt/SSDT-RTCFIX.aml" "$HERE/ssdt/SSDT-CNVWSTA.aml" "$HERE/ssdt/SSDT-GPEMLC.aml" "$EFI/ACPI/"
rm -f "$EFI/ACPI/DSDT.aml"
cp "$TMP/config.plist" "$EFI/config.plist"
sync
for f in SSDT-RTCFIX SSDT-CNVWSTA SSDT-GPEMLC; do
  [ "$(sha "$EFI/ACPI/$f.aml")" = "$(sha "$HERE/ssdt/$f.aml")" ] || die "copy check failed for $f.aml"
done
[ ! -e "$EFI/ACPI/DSDT.aml" ] || die "DSDT.aml still present"
"$OCV" "$EFI/config.plist" 2>&1 | grep -q 'No issues found' || die "ocvalidate failed on the installed config"
[ "$($PY "$HERE/tools/apply_acpi_split.py" state "$EFI/config.plist" | head -1)" = post ] || die "installed config not in post state"
$PY -c 'import plistlib,sys,hashlib; print(hashlib.sha256(plistlib.dumps(plistlib.load(open(sys.argv[1],"rb"))["ACPI"])).hexdigest())' "$EFI/config.plist" > "$BK/post-acpi.sha256"
WRITING=0
echo "== installed into $EFI (ocvalidate: No issues found)"
echo "   next: reboot, pick the $PROFILE entry (F9 -> OpenCore, or the OC picker), then: bash $HERE/verify-boot.sh"
echo "   rollback: bash $HERE/rollback.sh $BK"
echo "   HP-NOTES line: - $(date +%m-%d) $(date +%H:%M): installed acpi-split-20261216 into $PROFILE (no DSDT.aml; 26 DSDT patches + SSDT-RTCFIX $(sha "$HERE/ssdt/SSDT-RTCFIX.aml" | cut -c1-8) + SSDT-CNVWSTA $(sha "$HERE/ssdt/SSDT-CNVWSTA.aml" | cut -c1-8) + SSDT-GPEMLC v2 $(sha "$HERE/ssdt/SSDT-GPEMLC.aml" | cut -c1-8)); backup $BK; rollback: bash usb/acpi-split-20261216/rollback.sh $BK"
