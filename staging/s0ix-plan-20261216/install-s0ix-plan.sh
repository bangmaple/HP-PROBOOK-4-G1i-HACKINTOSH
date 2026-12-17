#!/bin/bash
# s0ix-plan-20261216 installer (the user runs it; no sudo needed; ONE change per boot, see "S0ix plan.md").
#   bash install-s0ix-plan.sh status
#   bash install-s0ix-plan.sh pmc        [OCXE|OC]   S0ixStandby dfb5f163 = meter B (a882c650) + ARL two-PMC blocker report
#   bash install-s0ix-plan.sh pmc-back   [OCXE|OC]   back to meter B a882c650
#   bash install-s0ix-plan.sh arg-add  <flag> [OCXE|OC]   add one boot-arg (e.g. -s0ixlpssd3), length-checked, validated
#   bash install-s0ix-plan.sh arg-del  <flag> [OCXE|OC]   remove it again (exact token match)
# Every write backs up config.plist / the kext to ~/hackintosh/backups/s0ix-plan-20261216/ first and runs ocvalidate.
# Default profile is OCXE; do OC only after OCXE booted fine (OC stays the fallback until then).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
EFI=${S0IX_EFI:-/Volumes/OCBOOT/EFI}   # S0IX_EFI only for offline tests
OCV=$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate
BK=${S0IX_BK:-$HOME/hackintosh/backups/s0ix-plan-20261216}
METER_B=a882c650fa5acb2cefeeb9b32c783bd9847fcfd0cab949fc7d1501dc4f8075f5
PMC=dfb5f163b069dffb38e4d875b06e94e4dbc15238603f038e6995e035ca224e89
B_KEXT=$HOME/hackintosh/usb/sleep-audit-20261215/s0ix-arl-cstate/S0ixStandby.kext
sha() { [ -f "$1" ] && shasum -a 256 "$1" | cut -c1-64 || echo absent; }
prof() { case "${1:-OCXE}" in OC|OCXE) echo "${1:-OCXE}";; *) echo "profile must be OC or OCXE" >&2; exit 1;; esac; }
validate() { "$OCV" "$EFI/$1/config.plist" | tail -1; }
[ -d "$EFI" ] || { echo "$EFI not mounted" >&2; exit 1; }
KX() { echo "$EFI/$1/Kexts/S0ixStandby.kext/Contents/MacOS/S0ixStandby"; }
bootargs_edit() {   # $1 add|del  $2 flag  $3 profile
  local P=$3; mkdir -p "$BK"
  cp "$EFI/$P/config.plist" "$BK/config-$P-$1-${2//[^A-Za-z0-9]/_}-$(date +%Y%m%d-%H%M%S).plist"
  /usr/bin/python3 -I - "$EFI/$P/config.plist" "$1" "$2" <<'EOF'
import plistlib, sys, os, tempfile
path, op, flag = sys.argv[1:4]
G = '7C436110-AB2A-4BBB-A880-FE41995C9F82'
c = plistlib.load(open(path, 'rb'))
ba = c['NVRAM']['Add'][G].get('boot-args', '')
toks = ba.split()
if op == 'add':
    if flag in toks: print('already present:', flag); sys.exit(0)
    toks.append(flag)
else:
    if flag not in toks: print('not present:', flag); sys.exit(0)
    toks = [t for t in toks if t != flag]
new = ' '.join(toks)
if len(new) > 1000:
    print(f'refused: boot-args would be {len(new)} bytes (kernel keeps 1023; keep < 1000)'); sys.exit(2)
c['NVRAM']['Add'][G]['boot-args'] = new
fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path)); os.close(fd)
plistlib.dump(c, open(tmp, 'wb')); os.replace(tmp, path)
print(f'boot-args {op} {flag}: {len(ba)} -> {len(new)} bytes')
EOF
  validate "$P"
}
case "${1:-status}" in
status)
  for P in OC OCXE; do
    s=$(sha "$(KX $P)"); n=other; [ "$s" = "$METER_B" ] && n="meter B"; [ "$s" = "$PMC" ] && n="meter B + ARL PMC report"
    a=$(/usr/bin/python3 -I -c 'import plistlib,sys;c=plistlib.load(open(sys.argv[1],"rb"));b=c["NVRAM"]["Add"]["7C436110-AB2A-4BBB-A880-FE41995C9F82"].get("boot-args","");print(len(b),"bytes;"," ".join(t for t in b.split() if "s0ix" in t))' "$EFI/$P/config.plist")
    echo "$P: S0ixStandby ${s:0:8} ($n); boot-args $a"
    /usr/bin/python3 -I -c 'import plistlib,sys;c=plistlib.load(open(sys.argv[1],"rb"));print("   Cpuid1Data",c["Kernel"]["Emulate"]["Cpuid1Data"].hex())' "$EFI/$P/config.plist"
  done
  echo "running: kern boot-args $(sysctl -n kern.bootargs | wc -c | tr -d ' ') bytes, cpu.signature $(sysctl -n machdep.cpu.signature)" ;;
pmc)
  P=$(prof "${2:-}")
  [ "$(sha "$HERE/s0ix-arl-pmc/S0ixStandby.kext/Contents/MacOS/S0ixStandby")" = "$PMC" ] || { echo "staged kext is not dfb5f163: stop" >&2; exit 1; }
  cur=$(sha "$(KX $P)")
  [ "$cur" = "$METER_B" ] || [ "$cur" = "$PMC" ] || { echo "installed S0ixStandby in $P is ${cur:0:8}, not meter B a882c650: stop" >&2; exit 1; }
  mkdir -p "$BK"; [ -d "$BK/S0ixStandby-$P-meterB.kext" ] || ditto "$EFI/$P/Kexts/S0ixStandby.kext" "$BK/S0ixStandby-$P-meterB.kext"
  rm -rf "$EFI/$P/Kexts/S0ixStandby.kext"; cp -R "$HERE/s0ix-arl-pmc/S0ixStandby.kext" "$EFI/$P/Kexts/"
  echo "S0ixStandby now $(sha "$(KX $P)" | cut -c1-8) in $P"; validate "$P"
  echo "Reboot. ~30 s after login: zsh $HERE/s0ix-report.sh pmc-awake   (ARL PMC line must not say LOCKED/unavailable)" ;;
pmc-back)
  P=$(prof "${2:-}")
  src="$BK/S0ixStandby-$P-meterB.kext"; [ -d "$src" ] || src="$B_KEXT"
  [ "$(sha "$src/Contents/MacOS/S0ixStandby")" = "$METER_B" ] || { echo "no meter B copy found" >&2; exit 1; }
  rm -rf "$EFI/$P/Kexts/S0ixStandby.kext"; cp -R "$src" "$EFI/$P/Kexts/S0ixStandby.kext"
  echo "S0ixStandby back to $(sha "$(KX $P)" | cut -c1-8) in $P. Reboot." ;;
arg-add|arg-del)
  F="${2:?flag}"; P=$(prof "${3:-}")
  case "$F" in -s0ix*|s0ix*=*|-xegfx*|xegfx*=*) ;; *) echo "only s0ix/xegfx flags are handled here" >&2; exit 1;; esac
  bootargs_edit "${1#arg-}" "$F" "$P"; echo "Reboot, then: zsh $HERE/s0ix-report.sh" ;;
*) sed -n 2,9p "$0"; exit 1 ;;
esac
