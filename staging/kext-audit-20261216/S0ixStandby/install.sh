#!/bin/bash
# kext-audit-20261216 / S0ixStandby 0.10.50 installer. YOU run it; no sudo. ONE change per boot.
#   bash install.sh status
#   bash install.sh kext            S0ixStandby 54446824 (patches 04 + 05) into OCXE only. Default behaviour =
#                                   7de4dae9 + 60 s live report with leeway; -s0ixidleoff is NOT set by this.
#   bash install.sh idleoff on|off  add/remove the opt-in boot-arg -s0ixidleoff in OCXE config (separate boot!)
#   bash install.sh app             S0ixStandby.app 0.10.50 (cached pmset log, 5 min refresh) into /Applications
# Backs up kext/config/app to ~/hackintosh/backups/kext-audit-20261216/S0ixStandby/ first, checks sha256, runs ocvalidate.
# S0ixStandby is injected by OpenCore (Kernel->Add, EFI/OCXE/Kexts); no Aux KC, no /Library/Extensions.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
EFI=${S0IX_EFI:-/Volumes/OCBOOT/EFI}       # S0IX_EFI only for offline tests
P=OCXE
OCV=$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate
BK=${S0IX_BK:-$HOME/hackintosh/backups/kext-audit-20261216/S0ixStandby}
NEW=54446824a7b026e5e9d371767a4a9e4adb355a505fc43d88a0458df2c864e3dc
OLD=7de4dae9a8446101e8ce09c03234115314edf7208110572920120bd935687185
CFG="$EFI/$P/config.plist"
KX="$EFI/$P/Kexts/S0ixStandby.kext/Contents/MacOS/S0ixStandby"
sha() { [ -f "$1" ] && shasum -a 256 "$1" | cut -c1-64 || echo absent; }
validate() { "$OCV" "$CFG" | tail -1; }
[ -d "$EFI" ] || { echo "$EFI not mounted" >&2; exit 1; }
ts=$(date +%Y%m%d-%H%M%S)
case "${1:-status}" in
status)
  s=$(sha "$KX"); n=other; [ "$s" = "$OLD" ] && n="7de4dae9 (01-03, installed before)"; [ "$s" = "$NEW" ] && n="54446824 (01-05)"
  echo "$P S0ixStandby: ${s:0:8} $n"
  /usr/bin/python3 -I -c 'import plistlib,sys;b=plistlib.load(open(sys.argv[1],"rb"))["NVRAM"]["Add"]["7C436110-AB2A-4BBB-A880-FE41995C9F82"]["boot-args"];print("config -s0ixidleoff:", "-s0ixidleoff" in b.split(), "| boot-args bytes:", len(b))' "$CFG"
  echo "running: $(ioreg -rd1 -c S0ixStandby -w0 | grep -E '"(Deep Idle CPUs off|Deep Idle CPUs off last sleep|Live report period)"' | tr -s ' ')"
  echo "app: $(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' /Applications/S0ixStandby.app/Contents/Info.plist 2>/dev/null)" ;;
kext)
  [ "$(sha "$HERE/S0ixStandby.kext/Contents/MacOS/S0ixStandby")" = "$NEW" ] || { echo "staged kext is not 54446824: stop" >&2; exit 1; }
  cur=$(sha "$KX")
  [ "$cur" = "$OLD" ] || [ "$cur" = "$NEW" ] || { echo "installed S0ixStandby in $P is ${cur:0:8}, expected 7de4dae9: stop" >&2; exit 1; }
  mkdir -p "$BK"; cp "$CFG" "$BK/config-$P-$ts.plist"
  [ "$cur" = "$OLD" ] && { [ -d "$BK/S0ixStandby-$P-7de4dae9.kext" ] || ditto "$EFI/$P/Kexts/S0ixStandby.kext" "$BK/S0ixStandby-$P-7de4dae9.kext"; }
  rm -rf "$EFI/$P/Kexts/S0ixStandby.kext"; cp -R "$HERE/S0ixStandby.kext" "$EFI/$P/Kexts/"
  [ "$(sha "$KX")" = "$NEW" ] || { echo "copy check failed: run rollback.sh kext" >&2; exit 1; }
  echo "S0ixStandby now 54446824 in $P (backup in $BK)"; validate
  echo "Reboot OCXE. Check: ioreg -rd1 -c S0ixStandby -w0 | grep -E 'HP patches|Live report period|Deep Idle CPUs off'" ;;
idleoff)
  [ "$(sha "$KX")" = "$NEW" ] || { echo "install the 54446824 kext first (and boot it once)" >&2; exit 1; }
  mode=${2:-}; [ "$mode" = on ] || [ "$mode" = off ] || { echo "idleoff on|off" >&2; exit 1; }
  mkdir -p "$BK"; cp "$CFG" "$BK/config-$P-$ts.plist"
  /usr/bin/python3 -I - "$CFG" "$mode" <<'EOF'
import plistlib, sys
p, mode = sys.argv[1], sys.argv[2]
d = plistlib.load(open(p, "rb"))
g = d["NVRAM"]["Add"]["7C436110-AB2A-4BBB-A880-FE41995C9F82"]
a = [x for x in g["boot-args"].split() if x != "-s0ixidleoff"]
if mode == "on": a.append("-s0ixidleoff")
s = " ".join(a)
if len(s) > 1020: sys.exit("boot-args would be %d bytes (> 1020): not written" % len(s))
dl = d["NVRAM"].get("Delete", {}).get("7C436110-AB2A-4BBB-A880-FE41995C9F82", [])
if "boot-args" not in dl: sys.exit("boot-args missing from NVRAM Delete: not written")
g["boot-args"] = s
plistlib.dump(d, open(p, "wb"))
print("boot-args now %d bytes, -s0ixidleoff %s" % (len(s), mode))
EOF
  validate; echo "Reboot OCXE (config backup in $BK)." ;;
app)
  pgrep -x S0ixStandbyApp >/dev/null && { osascript -e 'quit app "S0ixStandby"' 2>/dev/null || pkill -x S0ixStandbyApp || true; sleep 2; }
  mkdir -p "$BK"
  [ -d /Applications/S0ixStandby.app ] && ditto /Applications/S0ixStandby.app "$BK/S0ixStandby-app-before-$ts.app"
  rm -rf /Applications/S0ixStandby.app; ditto "$HERE/S0ixStandby.app" /Applications/S0ixStandby.app
  open /Applications/S0ixStandby.app
  echo "app 0.10.50 installed (old copy in $BK). Old behaviour: defaults write com.labrouss.S0ixStandbyApp legacyRefresh -bool YES; relaunch" ;;
*) sed -n 2,10p "$0"; exit 1 ;;
esac
