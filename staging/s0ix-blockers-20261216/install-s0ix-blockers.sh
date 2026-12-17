#!/bin/bash
# s0ix-blockers-20261216 installer. The user runs it (no sudo). OCXE only. ONE change per boot.
#   bash install-s0ix-blockers.sh status
#   bash install-s0ix-blockers.sh kext                 S0ixStandby a69c53c7 (= 0.10.50 54446824 + patches 06-08) into OCXE
#   bash install-s0ix-blockers.sh ssdt | ssdt-off      add / remove SSDT-TCSSD3.aml (ACPI/Add, Darwin-only helpers for -s0ixtcssd3)
#   bash install-s0ix-blockers.sh add <arg>            add one boot-arg to OCXE: -s0ixssramen | -s0ixl12 | -s0ixtcssd3 | -s0ixtcssiom | s0ixltrignore=0x2
#   bash install-s0ix-blockers.sh del <arg>            remove it again (the kill switch)
#   bash install-s0ix-blockers.sh rollback             kext back to 54446824, SSDT-TCSSD3 removed, all five boot-args removed
# Backs up config.plist (and the kext before the first swap) to ~/hackintosh/backups/s0ix-blockers-20261216/,
# checks sha256, keeps boot-args under 1023 bytes, runs ocvalidate.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
EFI=${S0IX_EFI:-/Volumes/OCBOOT/EFI}   # S0IX_EFI only for offline tests
OCV=${S0IX_OCV:-$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate}
BK=${S0IX_BK:-$HOME/hackintosh/backups/s0ix-blockers-20261216}
P=OCXE
NEW=a69c53c702e2addc650399d1bce51736c8283234bdbc72cab6ac568d280726f9
P07=7447c5b7aecf89aa6d9e0734c74b24b4d4d2661eed4664851ac4ac803013780e   # patches 06+07 (second kit build)
SSDT_SHA=$(shasum -a 256 "$HERE/ssdt/SSDT-TCSSD3.aml" | cut -c1-64)
MID=7f2168f5f5598be327f3826752800fb85c7843d32f1e5d35673fcc6248947c35   # patch 06 only (first kit build)
OLD=54446824a7b026e5e9d371767a4a9e4adb355a505fc43d88a0458df2c864e3dc
OLD_STAGED=$HOME/hackintosh/usb/kext-audit-20261216/S0ixStandby/S0ixStandby.kext
ARGS="-s0ixssramen -s0ixl12 -s0ixtcssd3 -s0ixtcssiom s0ixltrignore=0x2"
CFG="$EFI/$P/config.plist"
KX="$EFI/$P/Kexts/S0ixStandby.kext/Contents/MacOS/S0ixStandby"
sha() { [ -f "$1" ] && shasum -a 256 "$1" | cut -c1-64 || echo absent; }
validate() { if [ -x "$OCV" ]; then "$OCV" "$CFG" | tail -1; else echo "ocvalidate not found: $OCV"; fi; }
backup_cfg() { mkdir -p "$BK"; cp "$CFG" "$BK/config-$P-$(date +%Y%m%d-%H%M%S).plist"; }
# bootargs <add|del|show> [token]: edits only NVRAM Add 7C436110-AB2A-4BBB-A880-FE41995C9F82 boot-args
bootargs() {
  /usr/bin/python3 -I - "$CFG" "$@" <<'PY'
import plistlib, sys
cfg, op = sys.argv[1], sys.argv[2]
tok = sys.argv[3] if len(sys.argv) > 3 else ""
G = "7C436110-AB2A-4BBB-A880-FE41995C9F82"
with open(cfg, "rb") as f:
    p = plistlib.load(f)
ba = p["NVRAM"]["Add"][G]["boot-args"]
args = ba.split()
if op == "show":
    print("boot-args %d bytes; s0ix: %s" % (len(ba.encode()), " ".join(a for a in args if "s0ix" in a) or "none"))
    sys.exit(0)
if op == "add":
    key = tok.split("=")[0]
    if any(a.split("=")[0] == key for a in args):
        print("already there: %s" % tok); sys.exit(0)
    args.append(tok)
elif op == "del":
    key = tok.split("=")[0]
    n = len(args)
    args = [a for a in args if a.split("=")[0] != key]
    if len(args) == n:
        print("not there: %s" % tok); sys.exit(0)
new = " ".join(args)
if len(new.encode()) > 1000:
    sys.exit("boot-args would be %d bytes (kernel truncates at 1023; keep < 1000): stop" % len(new.encode()))
if G not in p["NVRAM"].get("Delete", {}) or "boot-args" not in p["NVRAM"]["Delete"][G]:
    print("warning: NVRAM Delete has no boot-args entry for %s; the old NVRAM value may win" % G)
p["NVRAM"]["Add"][G]["boot-args"] = new
with open(cfg, "wb") as f:
    plistlib.dump(p, f)
print("%s %s: boot-args now %d bytes" % (op, tok, len(new.encode())))
PY
}
# acpiadd ssdt|ssdt-off: copy/remove ACPI/SSDT-TCSSD3.aml and its ACPI/Add entry (appended last, Enabled)
acpiadd() {
  if [ "$1" = ssdt ]; then
    cp "$HERE/ssdt/SSDT-TCSSD3.aml" "$EFI/$P/ACPI/SSDT-TCSSD3.aml"
    [ "$(sha "$EFI/$P/ACPI/SSDT-TCSSD3.aml")" = "$SSDT_SHA" ] || { echo "SSDT copy check failed" >&2; exit 1; }
  fi
  /usr/bin/python3 -I - "$CFG" "$1" <<'PY'
import plistlib, sys
cfg, op = sys.argv[1], sys.argv[2]
with open(cfg, "rb") as f:
    p = plistlib.load(f)
add = p["ACPI"]["Add"]
have = [e for e in add if e.get("Path") == "SSDT-TCSSD3.aml"]
if op == "ssdt" and not have:
    add.append({"Comment": "s0ix-blockers-20261216: TCSS D3cold helpers (Darwin only, used by S0ixStandby -s0ixtcssd3)",
                "Enabled": True, "Path": "SSDT-TCSSD3.aml"})
elif op == "ssdt-off" and have:
    p["ACPI"]["Add"] = [e for e in add if e.get("Path") != "SSDT-TCSSD3.aml"]
else:
    print("SSDT-TCSSD3 entry already %s" % ("present" if have else "absent")); sys.exit(0)
with open(cfg, "wb") as f:
    plistlib.dump(p, f)
print("SSDT-TCSSD3 entry %s" % ("added" if op == "ssdt" else "removed"))
PY
  [ "$1" = ssdt-off ] && rm -f "$EFI/$P/ACPI/SSDT-TCSSD3.aml"
  return 0
}
okarg() { case " $ARGS " in *" $1 "*) ;; *) echo "only these: $ARGS" >&2; exit 1;; esac; }
[ -f "$CFG" ] || { echo "$CFG not found (OCBOOT mounted?)" >&2; exit 1; }
case "${1:-status}" in
status)
  s=$(sha "$KX"); n=other; [ "$s" = "$OLD" ] && n="0.10.50 54446824 (01-05)"; [ "$s" = "$MID" ] && n="7f2168f5 (01-06)"; [ "$s" = "$P07" ] && n="7447c5b7 (01-07)"; [ "$s" = "$NEW" ] && n="a69c53c7 (01-08)"
  echo "$P: S0ixStandby ${s:0:8} $n; SSDT-TCSSD3 $(sha "$EFI/$P/ACPI/SSDT-TCSSD3.aml" | cut -c1-8)"; bootargs show ;;
kext)
  [ "$(sha "$HERE/S0ixStandby.kext/Contents/MacOS/S0ixStandby")" = "$NEW" ] || { echo "staged kext is not a69c53c7: stop" >&2; exit 1; }
  cur=$(sha "$KX")
  [ "$cur" = "$OLD" ] || [ "$cur" = "$MID" ] || [ "$cur" = "$P07" ] || [ "$cur" = "$NEW" ] || { echo "installed S0ixStandby is ${cur:0:8}, expected 54446824/7f2168f5/7447c5b7: stop" >&2; exit 1; }
  backup_cfg
  [ "$cur" = "$OLD" ] && { [ -d "$BK/S0ixStandby-$P-54446824.kext" ] || ditto "$EFI/$P/Kexts/S0ixStandby.kext" "$BK/S0ixStandby-$P-54446824.kext"; }
  rm -rf "$EFI/$P/Kexts/S0ixStandby.kext"; cp -R "$HERE/S0ixStandby.kext" "$EFI/$P/Kexts/"
  [ "$(sha "$KX")" = "$NEW" ] || { echo "copy check failed: run rollback" >&2; exit 1; }
  echo "S0ixStandby now a69c53c7 in $P (backup in $BK)"; validate ;;
add|del)
  t=${2:-}; okarg "$t"
  if [ "$1" = add ] && { [ "$t" = -s0ixtcssd3 ] || [ "$t" = -s0ixtcssiom ]; } && { [ "$(sha "$KX")" != "$NEW" ] || [ "$(sha "$EFI/$P/ACPI/SSDT-TCSSD3.aml")" != "$SSDT_SHA" ]; }; then echo "install the kext (a69c53c7) and the ssdt first" >&2; exit 1; fi
  if [ "$1" = add ] && [ "$t" = -s0ixssramen ] && [ "$(sha "$KX")" != "$NEW" ] && [ "$(sha "$KX")" != "$MID" ]; then echo "install the kext first (patch 06 reads -s0ixssramen)" >&2; exit 1; fi
  backup_cfg; bootargs "$1" "$t"; bootargs show; validate ;;
ssdt|ssdt-off)
  backup_cfg; acpiadd "$1"; validate ;;
rollback)
  backup_cfg
  acpiadd ssdt-off
  for t in $ARGS; do bootargs del "$t"; done
  if [ "$(sha "$KX")" != "$OLD" ]; then
    src="$BK/S0ixStandby-$P-54446824.kext"; [ -d "$src" ] || src="$OLD_STAGED"
    [ "$(sha "$src/Contents/MacOS/S0ixStandby")" = "$OLD" ] || { echo "no 54446824 copy found" >&2; exit 1; }
    rm -rf "$EFI/$P/Kexts/S0ixStandby.kext"; cp -R "$src" "$EFI/$P/Kexts/S0ixStandby.kext"
  fi
  echo "S0ixStandby $(sha "$KX" | cut -c1-8) in $P"; bootargs show; validate ;;
*) sed -n 2,9p "$0"; exit 1 ;;
esac
echo "Reboot OCXE for it to take effect."
