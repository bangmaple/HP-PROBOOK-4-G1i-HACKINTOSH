#!/bin/bash
# s0ix-hint-20261216 installer (the user runs it; no sudo; ONE change per boot).
#   bash install-s0ix-hint.sh status
#   bash install-s0ix-hint.sh install  [OCXE|OC]   S0ixStandby 7de4dae9 (= dfb5f163 + patch 03: ARL boot-core CC7 + raw CPUID leaf 5)
#   bash install-s0ix-hint.sh rollback [OCXE|OC]   back to dfb5f163 (backup taken by install, else the s0ix-plan staging copy)
# Backs up the installed kext and config.plist to ~/hackintosh/backups/s0ix-hint-20261216/ first, checks sha256, runs ocvalidate.
# No config.plist change is needed (same bundle name/id/path); the config is only backed up and validated.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
EFI=${S0IX_EFI:-/Volumes/OCBOOT/EFI}   # S0IX_EFI only for offline tests
OCV=$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate
BK=${S0IX_BK:-$HOME/hackintosh/backups/s0ix-hint-20261216}
NEW=7de4dae9a8446101e8ce09c03234115314edf7208110572920120bd935687185
OLD=dfb5f163b069dffb38e4d875b06e94e4dbc15238603f038e6995e035ca224e89
OLD_STAGED=$HOME/hackintosh/usb/s0ix-plan-20261216/s0ix-arl-pmc/S0ixStandby.kext
sha() { [ -f "$1" ] && shasum -a 256 "$1" | cut -c1-64 || echo absent; }
prof() { case "${1:-OCXE}" in OC|OCXE) echo "${1:-OCXE}";; *) echo "profile must be OC or OCXE" >&2; exit 1;; esac; }
KX() { echo "$EFI/$1/Kexts/S0ixStandby.kext/Contents/MacOS/S0ixStandby"; }
validate() { "$OCV" "$EFI/$1/config.plist" | tail -1; }
[ -d "$EFI" ] || { echo "$EFI not mounted" >&2; exit 1; }
case "${1:-status}" in
status)
  for P in OC OCXE; do
    s=$(sha "$(KX $P)"); n=other; [ "$s" = "$OLD" ] && n="dfb5f163 (01+02)"; [ "$s" = "$NEW" ] && n="7de4dae9 (01+02+03)"
    echo "$P: S0ixStandby ${s:0:8} $n; Cpuid1Data $(/usr/bin/python3 -I -c 'import plistlib,sys;print(plistlib.load(open(sys.argv[1],"rb"))["Kernel"]["Emulate"]["Cpuid1Data"].hex())' "$EFI/$P/config.plist")"
  done
  echo "running: cpu.signature $(sysctl -n machdep.cpu.signature) (460517 = Ice Lake spoof); xcpm deep idle: $(sysctl -n machdep.xcpm.deep_idle_last_stats)" ;;
install)
  P=$(prof "${2:-}")
  [ "$(sha "$HERE/S0ixStandby.kext/Contents/MacOS/S0ixStandby")" = "$NEW" ] || { echo "staged kext is not 7de4dae9: stop" >&2; exit 1; }
  cur=$(sha "$(KX $P)")
  [ "$cur" = "$OLD" ] || [ "$cur" = "$NEW" ] || { echo "installed S0ixStandby in $P is ${cur:0:8}, expected dfb5f163: stop" >&2; exit 1; }
  mkdir -p "$BK"; ts=$(date +%Y%m%d-%H%M%S)
  cp "$EFI/$P/config.plist" "$BK/config-$P-$ts.plist"
  [ "$cur" = "$OLD" ] && { [ -d "$BK/S0ixStandby-$P-dfb5f163.kext" ] || ditto "$EFI/$P/Kexts/S0ixStandby.kext" "$BK/S0ixStandby-$P-dfb5f163.kext"; }
  rm -rf "$EFI/$P/Kexts/S0ixStandby.kext"; cp -R "$HERE/S0ixStandby.kext" "$EFI/$P/Kexts/"
  [ "$(sha "$(KX $P)")" = "$NEW" ] || { echo "copy check failed: run rollback $P" >&2; exit 1; }
  echo "S0ixStandby now 7de4dae9 in $P (backup in $BK)"; validate "$P"
  echo "Reboot ($P). Then: ioreg -r -c S0ixStandby -w0 -d1 | grep -E 'HP patches|ARL MWAIT leaf 5|ARL C-state probe'" ;;
rollback)
  P=$(prof "${2:-}")
  src="$BK/S0ixStandby-$P-dfb5f163.kext"; [ -d "$src" ] || src="$OLD_STAGED"
  [ "$(sha "$src/Contents/MacOS/S0ixStandby")" = "$OLD" ] || { echo "no dfb5f163 copy found" >&2; exit 1; }
  rm -rf "$EFI/$P/Kexts/S0ixStandby.kext"; cp -R "$src" "$EFI/$P/Kexts/S0ixStandby.kext"
  echo "S0ixStandby back to $(sha "$(KX $P)" | cut -c1-8) in $P"; validate "$P"; echo "Reboot." ;;
*) sed -n 2,7p "$0"; exit 1 ;;
esac
