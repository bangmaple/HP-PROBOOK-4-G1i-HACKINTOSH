#!/bin/zsh
# ecwake-quiet-20261217 (user runs; no sudo). OCXE only, one change per boot.
#   zsh install.sh status
#   zsh install.sh ecfilter on|off     fix 1: S0ixStandby's built-in EC filter (-s0ixecfilter s0ixecignore=09) - boot-args only
#   zsh install.sh kext                fix 2/3 carrier: HPECWake 1.2.3 (busy recorder; hpecbtp off by default)
#   zsh install.sh btp <N>|off         fix 2: hpecbtp=N (battery trip N % below the charge at sleep; 1..50)
# Every change: config backup to ~/hackintosh/backups, boot-args < 1000 bytes, ocvalidate.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); P=${PROFILE:-OCXE}; EFI=/Volumes/OCBOOT/EFI/$P; K=$EFI/Kexts/HPECWake.kext
OCV=$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate
NEW=47fd4aa940002a66f19857b135b08f4e021bd89bd5a84de99651b2dbb936c667
sha() { shasum -a 256 "$1" | cut -c1-64; }
[ "$(sha $HERE/HPECWake.kext/Contents/MacOS/HPECWake)" = "$NEW" ] || { echo "staged kext sha mismatch"; exit 1; }
args() {   # args <remove-prefix-regex> [add ...]
  mkdir -p "$HOME/hackintosh/backups"; cp "$EFI/config.plist" "$HOME/hackintosh/backups/config-$P-ecwakequiet-$(date +%Y%m%d-%H%M%S).plist"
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
print('boot-args %d bytes; now: %s' % (len(new), [x for x in a if re.match(r'-?(s0ixec|hpecbtp)', x)]))
EOF
  "$OCV" "$EFI/config.plist" | tail -1; echo "takes effect next boot"
}
case "${1:-status}" in
status)
  echo "$P HPECWake $(sha $K/Contents/MacOS/HPECWake | cut -c1-8) (staged 1.2.3 ${NEW:0:8})"
  python3 -I -c "import plistlib;c=plistlib.load(open('$EFI/config.plist','rb'));print('boot-args (fan/ec):',[x for x in c['NVRAM']['Add']['7C436110-AB2A-4BBB-A880-FE41995C9F82']['boot-args'].split() if x.lstrip('-').startswith(('s0ixec','hpec'))])"
  ioreg -rc S0ixStandby -w0 -d1 | grep -E '"EC filter' | cut -c1-220 || true
  sysctl -n debug.hpecwake.status 2>/dev/null | tr '|' '\n' | grep -E "^v|btp|busy" | cut -c1-200 ;;
ecfilter)
  case "${2:-}" in on) args '^-?s0ixec' -s0ixecfilter s0ixecignore=09 ;; off) args '^-?s0ixec' ;; *) echo "on|off"; exit 2 ;; esac ;;
btp)
  case "${2:-}" in off) args '^hpecbtp=' ;; <1-50>) args '^hpecbtp=' "hpecbtp=$2" ;; *) echo "N (1..50) | off"; exit 2 ;; esac ;;
kext)
  cur=$(sha $K/Contents/MacOS/HPECWake); [ "$cur" = "$NEW" ] && { echo "already 1.2.3"; exit 0; }
  B=$HERE/installed-backup-$P-$(date +%Y%m%d-%H%M%S); mkdir -p "$B"; ditto "$K" "$B/HPECWake.kext"
  rm -rf "$K"; ditto "$HERE/HPECWake.kext" "$K"
  echo "installed $(sha $K/Contents/MacOS/HPECWake | cut -c1-8) (was ${cur:0:8}, backup $B)"; "$OCV" "$EFI/config.plist" | tail -1 ;;
*) sed -n '2,7p' "$0"; exit 2 ;;
esac
