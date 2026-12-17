#!/bin/bash
# sleep-pc10-20261217 installer. The user runs it (no sudo). OCXE only. ONE change per boot.
#   bash install-sleep-pc10.sh status
#   bash install-sleep-pc10.sh rtl base           control: UNPATCHED 3.0.4 source, our clang build (619cf602). Tests the toolchain only.
#   bash install-sleep-pc10.sh rtl hp2            3.0.4 + sleep-L1.2 patch hp2 (72a26db2, no register access at start). Inert without the boot-arg.
#   bash install-sleep-pc10.sh s0ix               S0ixStandby a69c53c7 + patch 09 (36c30a9c): IOE PMC LTR readout at halt (with -s0ixpcidump), opt-in s0ixioeltrignore
#   bash install-sleep-pc10.sh add s0ixltrignore=0x3ffffbf | add s0ixioeltrignore=0xffffff   step F / G (Linux ltr_ignore_all_suspend)
#   bash install-sleep-pc10.sh s0ix-off           S0ixStandby back to a69c53c7
#   (hp1 83693539 failed on hardware 12-17 04:26: DHCP/ARP got no reply. Kept in variants/hp1-failed, not installable.)
#   bash install-sleep-pc10.sh add -rtlsleepl12   arm NIC CLKREQ#/L1.2 only across system sleep (needs the rtl step)
#   bash install-sleep-pc10.sh add cstates=330    step C: XCPM C-state mask (same token as nmi-panic-20261217 'cstates conform')
#   bash install-sleep-pc10.sh del <arg>          kill switch: remove -rtlsleepl12 / cstates=330 (or -s0ixl12 for the A/B step)
#   bash install-sleep-pc10.sh rollback           official RealtekRTL8111 3.0.4 (a9a99d10) back, -rtlsleepl12 and cstates=330 removed
# Backs up config.plist and the official kext to ~/hackintosh/backups/sleep-pc10-20261217/, checks sha256,
# keeps boot-args < 1000 bytes, runs ocvalidate. SPC10_EFI / SPC10_BK only for offline tests on a scratch EFI copy.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
EFI=${SPC10_EFI:-/Volumes/OCBOOT/EFI}
OCV=$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate
BK=${SPC10_BK:-$HOME/hackintosh/backups/sleep-pc10-20261217}
P=OCXE
BASE=619cf6023c95761c81aaeddda424611212722934786363bc5f7351534eb0f747
HP2=72a26db21fafb30419ce4ae7f46978ca6a0566712614bed359b3cbe57001bbc5
HP1=836935394b86aaa8ff59b23d3b40e66aa3c712780204314ca01ceb6a737f0019
S0X_NEW=36c30a9c6d9561cab7955bac2a2bac17924ebc0fca1cbc5b851bb79f432e7386
S0X_OLD=a69c53c702e2addc650399d1bce51736c8283234bdbc72cab6ac568d280726f9
SD="$EFI/$P/Kexts/S0ixStandby.kext"; SX="$SD/Contents/MacOS/S0ixStandby"
OLD=a9a99d105518bf2e1905321e35c68d127bb0414bca9ec0d40ad50cc43b55ef16
OLD_DL=$HOME/hackintosh/downloads/official-releases-20261216/RealtekRTL8111-V3.0.0/RealtekRTL8111-V3.0.0/Release/RealtekRTL8111.kext
ARGS="-rtlsleepl12 -s0ixl12 cstates=330 s0ixltrignore=0x3ffffbf s0ixioeltrignore=0xffffff"
CFG="$EFI/$P/config.plist"
KD="$EFI/$P/Kexts/RealtekRTL8111.kext"
KX="$KD/Contents/MacOS/RealtekRTL8111"
sha() { [ -f "$1" ] && shasum -a 256 "$1" | cut -c1-64 || echo absent; }
validate() { if [ -x "$OCV" ]; then "$OCV" "$CFG" | tail -1; else echo "ocvalidate not found: $OCV"; fi; }
backup_cfg() { mkdir -p "$BK"; cp "$CFG" "$BK/config-$P-$(date +%Y%m%d-%H%M%S).plist"; }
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
    print("boot-args %d bytes; this kit: %s" % (len(ba.encode()), " ".join(a for a in args if a in ("-rtlsleepl12", "-s0ixl12") or a.split("=")[0] in ("cstates", "s0ixltrignore", "s0ixioeltrignore")) or "none"))
    sys.exit(0)
key = tok.split("=")[0] + ("=" if "=" in tok else "")
same = lambda a: a == tok or (key.endswith("=") and a.startswith(key))
if op == "add":
    if any(same(a) for a in args):
        print("already there: %s" % tok); sys.exit(0)
    args.append(tok)
else:
    if not any(same(a) for a in args):
        print("not there: %s" % tok); sys.exit(0)
    args = [a for a in args if not same(a)]
new = " ".join(args)
if len(new.encode()) > 1000:
    sys.exit("boot-args would be %d bytes (kernel truncates at 1023; keep < 1000): stop" % len(new.encode()))
p["NVRAM"]["Add"][G]["boot-args"] = new
with open(cfg, "wb") as f:
    plistlib.dump(p, f)
print("%s %s: boot-args now %d bytes" % (op, tok, len(new.encode())))
PY
}
putkext() {  # putkext <src.kext> <expected sha>
  [ "$(sha "$1/Contents/MacOS/RealtekRTL8111")" = "$2" ] || { echo "source kext $1 is not ${2:0:8}: stop" >&2; exit 1; }
  rm -rf "$KD"; cp -R "$1" "$KD"
  [ "$(sha "$KX")" = "$2" ] || { echo "copy check failed (now $(sha "$KX" | cut -c1-8)): run rollback" >&2; exit 1; }
}
[ -f "$CFG" ] || { echo "$CFG not found (OCBOOT mounted?)" >&2; exit 1; }
case "${1:-status}" in
status)
  s=$(sha "$KX"); n=other; [ "$s" = "$OLD" ] && n="official 3.0.4"; [ "$s" = "$BASE" ] && n="unpatched clang build (control)"; [ "$s" = "$HP2" ] && n="3.0.4 + patch hp2"; [ "$s" = "$HP1" ] && n="hp1 (FAILED build: run rollback)"
  echo "$P: RealtekRTL8111 ${s:0:8} ($n)"; bootargs show
  echo "running: $(ioreg -r -c RTL8111 -w0 -d1 | grep -o '"HP sleep L1.2" = "[^"]*"' || echo 'no HP sleep L1.2 property (official kext running)')" ;;
rtl)
  case "${2:-}" in base) want=$BASE;; hp2) want=$HP2;; *) echo "usage: rtl base | rtl hp2" >&2; exit 1;; esac
  cur=$(sha "$KX")
  [ "$cur" = "$want" ] && { echo "already installed"; exit 0; }
  [ "$cur" = "$OLD" ] || [ "$cur" = "$BASE" ] || [ "$cur" = "$HP2" ] || { echo "installed RealtekRTL8111 is ${cur:0:8}, expected official a9a99d10 (or a kit variant): stop" >&2; exit 1; }
  backup_cfg
  [ "$cur" = "$OLD" ] && { [ -d "$BK/RealtekRTL8111-$P-a9a99d10.kext" ] || ditto "$KD" "$BK/RealtekRTL8111-$P-a9a99d10.kext"; }
  putkext "$HERE/variants/$2/RealtekRTL8111.kext" "$want"
  echo "RealtekRTL8111 now ${want:0:8} ($2) in $P (backup in $BK)"; validate ;;
s0ix|s0ix-off)
  if [ "$1" = s0ix ]; then want=$S0X_NEW; src="$HERE/variants/s0ix-09/S0ixStandby.kext"; else want=$S0X_OLD; src="$BK/S0ixStandby-$P-a69c53c7.kext"; fi
  cur=$(sha "$SX")
  [ "$cur" = "$want" ] && { echo "already installed"; exit 0; }
  [ "$cur" = "$S0X_OLD" ] || [ "$cur" = "$S0X_NEW" ] || { echo "installed S0ixStandby is ${cur:0:8}, expected a69c53c7 or 36c30a9c: stop" >&2; exit 1; }
  [ "$1" = s0ix-off ] && [ ! -d "$src" ] && src="$HOME/hackintosh/usb/s0ix-blockers-20261216/S0ixStandby.kext"
  [ "$(sha "$src/Contents/MacOS/S0ixStandby")" = "$want" ] || { echo "source $src is not ${want:0:8}: stop" >&2; exit 1; }
  backup_cfg
  [ "$cur" = "$S0X_OLD" ] && { [ -d "$BK/S0ixStandby-$P-a69c53c7.kext" ] || { mkdir -p "$BK"; ditto "$SD" "$BK/S0ixStandby-$P-a69c53c7.kext"; }; }
  rm -rf "$SD"; cp -R "$src" "$SD"
  [ "$(sha "$SX")" = "$want" ] || { echo "copy check failed: run s0ix-off" >&2; exit 1; }
  echo "S0ixStandby now ${want:0:8} in $P"; validate ;;
add|del)
  t=${2:-}; case " $ARGS " in *" $t "*) ;; *) echo "only these: $ARGS" >&2; exit 1;; esac
  if [ "$1" = add ] && [ "$t" = s0ixioeltrignore=0xffffff ] && [ "$(sha "$SX")" != "$S0X_NEW" ]; then echo "run 's0ix' first" >&2; exit 1; fi
  if [ "$1" = add ] && [ "$t" = -rtlsleepl12 ] && [ "$(sha "$KX")" != "$HP2" ]; then echo "run 'rtl hp2' first (and boot it once with working DHCP)" >&2; exit 1; fi
  backup_cfg; bootargs "$1" "$t"; bootargs show; validate ;;
rollback)
  backup_cfg
  bootargs del -rtlsleepl12
  bootargs del cstates=330
  bootargs del s0ixltrignore=0x3ffffbf
  bootargs del s0ixioeltrignore=0xffffff
  if [ "$(sha "$KX")" != "$OLD" ]; then
    src="$BK/RealtekRTL8111-$P-a9a99d10.kext"; [ -d "$src" ] || src="$OLD_DL"
    putkext "$src" "$OLD"
  fi
  echo "RealtekRTL8111 $(sha "$KX" | cut -c1-8) in $P"; bootargs show; validate ;;
*) sed -n 2,16p "$0"; exit 1 ;;
esac
echo "Reboot OCXE for it to take effect."
