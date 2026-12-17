#!/bin/zsh
# nmi-panic-20261217 (user runs; no sudo needed if OCBOOT is mounted writable). OCXE only, ONE change per boot.
#   zsh install.sh status
#   zsh install.sh nostall on|off    step 1: launchd_shutdown_report_timeout=0 (no shutdown-stall spindump = no stackshot at shutdown)
#   zsh install.sh slto on|off       step 2: slto_us=2000000 (XNU lock/IPI timeout 0.5 s -> 2 s; stackshot window 1 s -> 4 s)
#   zsh install.sh irqcheck on|off   step 3 (optional experiment): on = drop xegfx.irqoff_check=0 (XeGfx 20 ms irq-off watchdog back on)
#   zsh install.sh probe on|off      step 4 (diagnostic): IPIProbe.kext + ipiprobe=1000 (per-CPU IPI latency, late CPU named with RIP)
#   zsh install.sh cstates conform|c6|off  step 5 (fix candidate): XCPM cstates= mask. conform = 330 (only MWAIT hints every core
#                                    type enumerates in CPUID.05H: C1E 0x01, C6 0x20, C8 0x40, C10 0x60); c6 = 10 (C1E+C6, test only)
# Every change: config backup to ~/hackintosh/backups, boot-args < 1000 bytes, ocvalidate. Kill switch = the same command with off,
# or delete the token in the OpenCore picker for one boot.
set -euo pipefail
P=${PROFILE:-OCXE}; EFI=${EFI_DIR:-/Volumes/OCBOOT/EFI/$P}   # EFI_DIR: self-test only
OCV=$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate
[ -f "$EFI/config.plist" ] || { echo "no $EFI/config.plist (OCBOOT not mounted?)"; exit 1; }
args() {   # args <remove-token-regex> [add ...]
  mkdir -p "$HOME/hackintosh/backups"; cp "$EFI/config.plist" "$HOME/hackintosh/backups/config-$P-nmipanic-$(date +%Y%m%d-%H%M%S).plist"
  python3 -I - "$EFI/config.plist" "$@" <<'EOF'
import plistlib, re, sys
p, rx, add = sys.argv[1], re.compile(sys.argv[2]), sys.argv[3:]
c = plistlib.load(open(p, 'rb'))
g = c['NVRAM']['Add']['7C436110-AB2A-4BBB-A880-FE41995C9F82']
a = [x for x in g.get('boot-args', '').split() if not rx.match(x)] + add
new = ' '.join(a)
if len(new) > 1000: sys.exit('boot-args would be %d bytes: refusing' % len(new))
g['boot-args'] = new
d = c['NVRAM'].setdefault('Delete', {}).setdefault('7C436110-AB2A-4BBB-A880-FE41995C9F82', [])
if 'boot-args' not in d: d.append('boot-args')
plistlib.dump(c, open(p, 'wb'))
print('boot-args %d bytes; kit tokens now: %s' % (len(new), [x for x in a if re.match(r'(launchd_shutdown_report_timeout|slto_us|xegfx\.irqoff_check|ipiprobe|cstates)=', x)]))
EOF
  "$OCV" "$EFI/config.plist" | tail -1; echo "takes effect next boot"
}
kadd() {   # kadd add|del: IPIProbe.kext in Kernel/Add, right after Lilu (backup done by the following args call)
  python3 -I - "$EFI/config.plist" "$1" <<'EOF'
import plistlib, sys
p, op = sys.argv[1], sys.argv[2]
c = plistlib.load(open(p, 'rb')); a = c['Kernel']['Add']
a[:] = [x for x in a if x.get('BundlePath') != 'IPIProbe.kext']
if op == 'add':
    i = next(k for k, x in enumerate(a) if x.get('BundlePath') == 'Lilu.kext') + 1
    a.insert(i, {'Arch': 'x86_64', 'BundlePath': 'IPIProbe.kext', 'Comment': 'nmi-panic-20261217 diag (ipiprobe=)', 'Enabled': True,
                 'ExecutablePath': 'Contents/MacOS/IPIProbe', 'MaxKernel': '', 'MinKernel': '25.0.0', 'PlistPath': 'Contents/Info.plist'})
plistlib.dump(c, open(p, 'wb')); print('Kernel/Add IPIProbe:', op)
EOF
}
case "${1:-status}" in
status)
  python3 -I -c "import plistlib,re;c=plistlib.load(open('$EFI/config.plist','rb'));a=c['NVRAM']['Add']['7C436110-AB2A-4BBB-A880-FE41995C9F82']['boot-args'];print('$P config (%d B):'%len(a),[x for x in a.split() if re.match(r'(launchd_shutdown_report_timeout|slto_us|xegfx\.irqoff_check|ipiprobe|cstates)=',x)])"
  echo "running: $(sysctl -n kern.bootargs | tr ' ' '\n' | grep -E '^(launchd_shutdown_report_timeout|slto_us|xegfx\.irqoff_check|ipiprobe|cstates)=' | tr '\n' ' ')"
  bt=$(sysctl -n kern.boottime | sed -E 's/.*sec = ([0-9]+).*/\1/')
  echo "this boot: $(date -r $bt '+%m-%d %H:%M')"
  echo "last 3 shutdown-stall reports: $(ls -t /Library/Logs/DiagnosticReports/*.shutdownStall 2>/dev/null | head -3 | xargs -n1 basename 2>/dev/null | cut -c16-32 | tr '\n' ' ')"
  ioreg -rc IPIProbeSvc -w0 -d1 2>/dev/null | grep -E '"(Status|Package|XCPM C-states)"' | cut -c1-300 || true
  echo "last 3 panics: $(ls -t /Library/Logs/DiagnosticReports/*.panic 2>/dev/null | head -3 | xargs -n1 basename 2>/dev/null | tr '\n' ' ')" ;;
nostall)
  case "${2:-}" in on) args '^launchd_shutdown_report_timeout=' launchd_shutdown_report_timeout=0 ;; off) args '^launchd_shutdown_report_timeout=' ;; *) echo "on|off"; exit 2 ;; esac ;;
slto)
  case "${2:-}" in on) args '^slto_us=' slto_us=2000000 ;; off) args '^slto_us=' ;; *) echo "on|off"; exit 2 ;; esac ;;
irqcheck)   # on = watchdog running (token removed); off = back to the current setting (xegfx.irqoff_check=0)
  case "${2:-}" in on) args '^xegfx\.irqoff_check=' ;; off) args '^xegfx\.irqoff_check=' xegfx.irqoff_check=0 ;; *) echo "on|off"; exit 2 ;; esac ;;
probe)
  KX=$EFI/Kexts/IPIProbe.kext; HERE=${0:A:h}
  case "${2:-}" in
  on)
    [ "$(shasum -a 256 $HERE/diag/IPIProbe.kext/Contents/MacOS/IPIProbe | cut -c1-64)" = 74cecdb5fb81d5500e2492398be5d74668c1752f0512411935e6192120e30ff7 ] || { echo "staged kext sha mismatch"; exit 1; }
    rm -rf "$KX"; ditto "$HERE/diag/IPIProbe.kext" "$KX"; kadd add; args '^ipiprobe(_late)?=' ipiprobe=1000 ;;
  off) kadd del; rm -rf "$KX"; args '^ipiprobe(_late)?=' ;;
  *) echo "on|off"; exit 2 ;; esac ;;
cstates)
  case "${2:-}" in
  conform) args '^cstates=' cstates=330 ;;
  c6) args '^cstates=' cstates=10 ;;
  off) args '^cstates=' ;;
  *) echo "conform|c6|off"; exit 2 ;; esac
  ioreg -rc IPIProbeSvc -w0 -d1 2>/dev/null | grep -o '"XCPM C-states" = "[^"]*' | cut -c1-300 || echo "(IPIProbe not running: mask assumes the 9-entry ICL table C10..C1; check its XCPM C-states property first)" ;;
*) sed -n '2,12p' "$0"; exit 2 ;;
esac
