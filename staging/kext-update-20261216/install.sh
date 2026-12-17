#!/bin/bash
# kext-update-20261216 installer - for the USER to run (no sudo needed; OCBOOT is user-writable).
# Installs ONE group per boot into EFI/OCXE only. EFI/OC (default entry) stays untouched as the fallback.
#
#   bash install.sh status                 # show installed vs staged sha256 per kext
#   bash install.sh <group> [--dry-run]    # group: core | input | input-idle | misc
#
# Each install: verifies staged sha256 (SHA256SUMS) -> backs up EFI/OCXE/Kexts + config.plist to
# ~/hackintosh/backups/kext-update-20261216-<ts>-<group>/ -> replaces the kext bundles -> checks
# Kernel/Add entries (edits config.plist only if a BundlePath/ExecutablePath needs fixing; none expected)
# -> verifies installed sha256 -> runs ocvalidate. Undo: bash rollback.sh
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
EFI="${KU_TEST_EFI:-/Volumes/OCBOOT/EFI/OCXE}"   # KU_TEST_EFI: scratch copy for testing only
KX="$EFI/Kexts"
CFG="$EFI/config.plist"
OCV="$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate"
BK_ROOT="${KU_TEST_BK:-$HOME/hackintosh/backups}"

# group -> "<staged dir>:<bundle name>" (bundle replaced at $KX/<bundle name>)
group_items() {
  case "$1" in
    core)       echo "Lilu:Lilu.kext VirtualSMC:VirtualSMC.kext SMCProcessor:SMCProcessor.kext SMCLightSensor:SMCLightSensor.kext SMCSuperIO:SMCSuperIO.kext" ;;
    input)      echo "VoodooI2CHID:VoodooI2CHID.kext" ;;
    input-idle) echo "VoodooI2CHID-idle:VoodooI2CHID.kext" ;;
    misc)       echo "NVMeFix:NVMeFix.kext" ;;
    *) return 1 ;;
  esac
}
exe_of() { /usr/libexec/PlistBuddy -c "Print :CFBundleExecutable" "$1/Contents/Info.plist"; }
sha_of() { shasum -a 256 "$1" | awk '{print $1}'; }

[ -d "$EFI" ] || { echo "ERROR: $EFI not found (is OCBOOT mounted?)"; exit 1; }

if [ "${1:-}" = status ]; then
  printf "%-18s %-24s %-10s %-10s %s\n" STAGED BUNDLE INSTALLED STAGED STATE
  for g in core input input-idle misc; do
    for it in $(group_items $g); do
      d=${it%%:*}; b=${it#*:}; s="$HERE/kexts/$d/$b"; e=$(exe_of "$s")
      si=$(sha_of "$s/Contents/MacOS/$e"); ii=$(sha_of "$KX/$b/Contents/MacOS/$e" 2>/dev/null || echo none)
      st=old; [ "$si" = "$ii" ] && st=NEW
      printf "%-18s %-24s %-10s %-10s %s (%s)\n" "$d" "$b" "${ii:0:8}" "${si:0:8}" "$st" "$g"
    done
  done
  exit 0
fi

G="${1:-}"; DRY=0; [ "${2:-}" = "--dry-run" ] && DRY=1
ITEMS=$(group_items "$G") || { echo "usage: bash install.sh status | <core|input|input-idle|misc> [--dry-run]"; exit 2; }

echo "== verify staged files against SHA256SUMS"
(cd "$HERE" && shasum -a 256 -c SHA256SUMS --quiet) || { echo "ERROR: staged files do not match SHA256SUMS"; exit 1; }

[ -x "$OCV" ] || { echo "ERROR: ocvalidate not found at $OCV"; exit 1; }
"$OCV" "$CFG" | tail -1 | grep -q "No issues found" || echo "WARNING: config.plist did not validate cleanly BEFORE this install"

TS=$(date +%Y%m%d-%H%M%S); BK="$BK_ROOT/kext-update-20261216-$TS-$G"
echo "== group '$G' -> $KX   (backup: $BK)"
for it in $ITEMS; do d=${it%%:*}; b=${it#*:}; e=$(exe_of "$HERE/kexts/$d/$b")
  echo "   $b: $(sha_of "$KX/$b/Contents/MacOS/$e" | cut -c1-8) -> $(sha_of "$HERE/kexts/$d/$b/Contents/MacOS/$e" | cut -c1-8)"; done
if [ $DRY = 1 ]; then echo "(dry run: nothing changed)"; exit 0; fi

mkdir -p "$BK"
cp -Rp "$KX" "$BK/Kexts"
cp -p "$CFG" "$BK/config.plist"
echo "$G" > "$BK/GROUP"; echo "$EFI" > "$BK/TARGET"
(cd "$BK" && shasum -a 256 config.plist > config.plist.sha256)
echo "$BK" > "$BK_ROOT/kext-update-20261216-LAST"

for it in $ITEMS; do
  d=${it%%:*}; b=${it#*:}; src="$HERE/kexts/$d/$b"; e=$(exe_of "$src")
  rm -rf "$KX/$b"; cp -R "$src" "$KX/$b"; xattr -cr "$KX/$b" 2>/dev/null || true
  [ "$(sha_of "$KX/$b/Contents/MacOS/$e")" = "$(sha_of "$src/Contents/MacOS/$e")" ] || { echo "ERROR: copy mismatch for $b - run: bash $HERE/rollback.sh"; exit 1; }
done

echo "== Kernel/Add check"
python3 -I - "$CFG" $ITEMS <<'PY'
import plistlib, sys, os
cfg = sys.argv[1]; items = sys.argv[2:]
kx = os.path.join(os.path.dirname(cfg), "Kexts")
with open(cfg, "rb") as f: c = plistlib.load(f)
add = c["Kernel"]["Add"]; changed = False
for it in items:
    b = it.split(":", 1)[1]
    with open(os.path.join(kx, b, "Contents/Info.plist"), "rb") as f: info = plistlib.load(f)
    exe = "Contents/MacOS/" + info["CFBundleExecutable"]
    ents = [e for e in add if e.get("BundlePath") == b]
    if not ents:
        sys.exit(f"ERROR: no Kernel/Add entry for {b} (not expected; not adding automatically - run rollback.sh)")
    for e in ents:
        if e.get("ExecutablePath") != exe:
            print(f"   fix ExecutablePath {b}: {e.get('ExecutablePath')!r} -> {exe!r}"); e["ExecutablePath"] = exe; changed = True
        print(f"   {b}: Enabled={e.get('Enabled')} MinKernel={e.get('MinKernel')!r} MaxKernel={e.get('MaxKernel')!r} OK")
if changed:
    with open(cfg, "wb") as f: plistlib.dump(c, f)
    print("   config.plist updated")
else:
    print("   no config.plist change needed")
PY

echo "== ocvalidate"
"$OCV" "$CFG" | tail -2
echo
echo "Done. Boot 'OpenCore XeGfx' (OCXE) once, then verify (see README 'Verify'). Undo: bash $HERE/rollback.sh"
