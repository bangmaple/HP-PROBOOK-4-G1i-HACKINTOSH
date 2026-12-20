#!/bin/bash
# upstream-merge-20261220/stock installer - for the USER to run (no sudo; OCBOOT is user-writable).
# One kext per run, one change per boot. Only into the profiles where that kext is enabled.
#
#   bash install-stock.sh status                      # installed vs staged sha256, per profile
#   bash install-stock.sh <kext> [OC|OCXE] [--dry-run] # kext: NVMeFix | Lilu | VirtualSMC
#
# Default profile list per kext (from Kernel/Add, 2026-12-20):
#   NVMeFix    -> OC only   (OCXE already runs the same 1.1.4 fd6e1047 bundle)
#   Lilu       -> OCXE, OC  (optional; do OCXE first, OC after a good OCXE boot)
#   VirtualSMC -> OCXE, OC  (optional; core only, SMC* plugins untouched)
# Steps: verify SHA256SUMS -> back up the replaced bundle + config.plist to
# ~/hackintosh/backups/stock-20261220-<ts>-<kext>-<profile>/ -> replace bundle -> check Kernel/Add entry
# (never edits config.plist) -> verify installed sha256 -> ocvalidate. Undo: bash rollback-stock.sh
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="${ST_TEST_ROOT:-/Volumes/OCBOOT/EFI}"   # ST_TEST_ROOT: scratch copy for testing only
OCV="$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate"
BK_ROOT="${ST_TEST_BK:-$HOME/hackintosh/backups}"

profiles_of() {
  case "$1" in
    NVMeFix) echo "OC" ;;
    Lilu|VirtualSMC) echo "OCXE OC" ;;
    *) return 1 ;;
  esac
}
sha_of() { shasum -a 256 "$1" | awk '{print $1}'; }

if [ "${1:-}" = status ]; then
  for k in NVMeFix Lilu VirtualSMC; do
    si=$(sha_of "$HERE/$k/$k.kext/Contents/MacOS/$k")
    for p in OC OCXE; do
      ii=$(sha_of "$ROOT/$p/Kexts/$k.kext/Contents/MacOS/$k" 2>/dev/null || echo none)
      st=old; [ "$si" = "$ii" ] && st=NEW
      printf "%-11s %-5s installed %-8s staged %-8s %s\n" "$k" "$p" "${ii:0:8}" "${si:0:8}" "$st"
    done
  done
  exit 0
fi

K="${1:-}"; shift || true
PROFS=$(profiles_of "$K") || { echo "usage: bash install-stock.sh status | <NVMeFix|Lilu|VirtualSMC> [OC|OCXE] [--dry-run]"; exit 2; }
DRY=0
for a in "$@"; do
  case "$a" in
    --dry-run) DRY=1 ;;
    OC|OCXE) echo " $PROFS " | grep -q " $a " || { echo "ERROR: $K is not staged for $a"; exit 2; }; PROFS=$a ;;
    *) echo "unknown arg $a"; exit 2 ;;
  esac
done

[ "$(echo $PROFS | wc -w)" -eq 1 ] || { echo "ERROR: name the profile for $K (one change per boot): OCXE first, then OC"; exit 2; }

echo "== verify staged files against SHA256SUMS"
(cd "$HERE" && shasum -a 256 -c SHA256SUMS --quiet) || { echo "ERROR: staged files do not match SHA256SUMS"; exit 1; }
[ -x "$OCV" ] || { echo "ERROR: ocvalidate not found at $OCV"; exit 1; }

SRC="$HERE/$K/$K.kext"
for P in $PROFS; do
  EFI="$ROOT/$P"; KX="$EFI/Kexts"; CFG="$EFI/config.plist"
  [ -d "$KX/$K.kext" ] || { echo "ERROR: $KX/$K.kext not found (is OCBOOT mounted?)"; exit 1; }
  echo "== $K -> $P: $(sha_of "$KX/$K.kext/Contents/MacOS/$K" | cut -c1-8) -> $(sha_of "$SRC/Contents/MacOS/$K" | cut -c1-8)"
  [ $DRY = 1 ] && continue
  "$OCV" "$CFG" | tail -1 | grep -q "No issues found" || echo "WARNING: $P config.plist did not validate cleanly BEFORE this install"
  BK="$BK_ROOT/stock-20261220-$(date +%Y%m%d-%H%M%S)-$K-$P"
  mkdir -p "$BK"
  cp -Rp "$KX/$K.kext" "$BK/$K.kext"; cp -p "$CFG" "$BK/config.plist"
  echo "$K" > "$BK/KEXT"; echo "$EFI" > "$BK/TARGET"
  (cd "$BK" && shasum -a 256 config.plist "$K.kext/Contents/MacOS/$K" > backup.sha256)
  echo "$BK" > "$BK_ROOT/stock-20261220-LAST"
  rm -rf "$KX/$K.kext"; cp -R "$SRC" "$KX/$K.kext"; xattr -cr "$KX/$K.kext" 2>/dev/null || true
  [ "$(sha_of "$KX/$K.kext/Contents/MacOS/$K")" = "$(sha_of "$SRC/Contents/MacOS/$K")" ] || { echo "ERROR: copy mismatch - run: bash $HERE/rollback-stock.sh"; exit 1; }
  python3 -I - "$CFG" "$K.kext" <<'PY'
import plistlib, sys
c = plistlib.load(open(sys.argv[1], "rb")); b = sys.argv[2]
ents = [e for e in c["Kernel"]["Add"] if e.get("BundlePath") == b]
if not ents or not any(e.get("Enabled") for e in ents):
    sys.exit(f"ERROR: {b} has no enabled Kernel/Add entry here - run rollback-stock.sh")
for e in ents:
    print(f"   Kernel/Add {b}: Enabled={e.get('Enabled')} ExecutablePath={e.get('ExecutablePath')!r} OK")
PY
  echo "   backup: $BK"
  "$OCV" "$CFG" | tail -1
done
[ $DRY = 1 ] && echo "(dry run: nothing changed)"
echo "Done. Reboot into the changed profile once, then verify (README 'Verify'). Undo: bash $HERE/rollback-stock.sh"
