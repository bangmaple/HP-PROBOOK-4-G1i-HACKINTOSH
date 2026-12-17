#!/bin/zsh
# fan-max-20261216 installer (run by the user; no sudo needed for OCBOOT).  OCXE only, one change per boot.
#   zsh install.sh status            what is installed / which boot-args are set (no changes)
#   zsh install.sh kext              step 1: replace OCXE SMCHPSensors.kext (1.0.1 dfc0d401 / 1.0.2 7a8dd170 / 1.1.1 8691ef31 / 1.1.2 7bda7d99 -> 1.1.3); backup first.
#                                    SMCHPSensors is already in OCXE Kernel/Add, so config.plist is not touched.
#   zsh install.sh bootarg <N>       set smchpfan=N in OCXE boot-args (1 monitor, 2 auto/max>75 C, 4 max, 5 manual, 6 curve);
#                                    N=0 removes every smchpfan* boot-arg.  Config backup first, ocvalidate after.
#   zsh install.sh flag <name=val|-name>   add one extra fan boot-arg (e.g. smchpfanprobe=1, smchpfanwmi=1); 'flag -' clears extras
#   zsh install.sh cli               copy the hpfan CLI to /usr/local/bin (asks for sudo)
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
P=${PROFILE:-OCXE}
EFI=/Volumes/OCBOOT/EFI/$P
K=$EFI/Kexts/SMCHPSensors.kext
NEW=$HERE/smc/SMCHPSensors.kext
OCV=$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate
WANT_NEW=$(awk '/smc\/SMCHPSensors.kext\/Contents\/MacOS\/SMCHPSensors$/{print $1}' "$HERE/SHA256SUMS")
OLD_101=dfc0d401819ddcb7be9d39a99b8582c6d117db105c3f4f2f55645822f68e751f
OLD_102=7a8dd1708935fb92314a60a4bb234c0ae6cf20a7415e452622f96a9b020e9529
OLD_111=8691ef315e0d3e066c7aa0d9423311b66cfe8198793999031e4af83e9e80deca
OLD_112=7bda7d99a952b34759b28254d4755aa0ae5c386fdc0fcdcac3a5dc68bd6d3365
TS=$(date +%Y%m%d-%H%M%S)
sha() { shasum -a 256 "$1" | cut -c1-64; }
[ -d "$EFI" ] || { echo "no $EFI (is OCBOOT mounted?)"; exit 1; }
[ "$(sha "$NEW/Contents/MacOS/SMCHPSensors")" = "$WANT_NEW" ] || { echo "staged kext sha mismatch"; exit 1; }
bootargs() { python3 -I - "$EFI/config.plist" <<'EOF'
import plistlib, sys
c = plistlib.load(open(sys.argv[1], 'rb'))
print(c['NVRAM']['Add']['7C436110-AB2A-4BBB-A880-FE41995C9F82'].get('boot-args', ''))
EOF
}
[ "${1:-}" = flag ] && set -- bootarg "flag:${2:?usage: install.sh flag <smchpfanX=val | -smchpfanX | ->}"
case "${1:-status}" in
status)
  echo "$P SMCHPSensors: $(sha $K/Contents/MacOS/SMCHPSensors | cut -c1-8) ($(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' $K/Contents/Info.plist))  staged 1.1.3: ${WANT_NEW:0:8}"
  echo "$P fan boot-args: $(bootargs | tr ' ' '\n' | grep -E '^-?smchpfan' | tr '\n' ' ')"
  echo "live: $(sysctl -n debug.hpfan.status 2>/dev/null | cut -c1-160 || echo 'no debug.hpfan (1.0.1 running)')" ;;
kext)
  cur=$(sha $K/Contents/MacOS/SMCHPSensors)
  [ "$cur" = "$WANT_NEW" ] && { echo "already 1.1.3"; exit 0; }
  [ "$cur" = "$OLD_101" ] || [ "$cur" = "$OLD_102" ] || [ "$cur" = "$OLD_111" ] || [ "$cur" = "$OLD_112" ] || echo "note: installed binary ${cur:0:8} is not 1.0.1 dfc0d401 / 1.0.2 7a8dd170 / 1.1.1 8691ef31 / 1.1.2 7bda7d99; backing it up anyway"
  B=$HERE/installed-backup-$P-$TS; mkdir -p "$B"; ditto "$K" "$B/SMCHPSensors.kext"
  rm -rf "$K"; ditto "$NEW" "$K"
  echo "installed $(sha $K/Contents/MacOS/SMCHPSensors | cut -c1-8) into $P (backup: $B)"
  "$OCV" "$EFI/config.plist" | tail -1 ;;
bootarg)
  N=${2:?usage: install.sh bootarg <0|1|2|4|5|6>}
  [[ $N == (0|1|2|4|5|6|flag:*) ]] || { echo "N must be 0,1,2,4,5,6"; exit 2; }
  mkdir -p "$HOME/hackintosh/backups"; cp "$EFI/config.plist" "$HOME/hackintosh/backups/config-$P-fanmax-$TS.plist"
  python3 -I - "$EFI/config.plist" "$N" <<'EOF'
import plistlib, sys
p, n = sys.argv[1], sys.argv[2]
c = plistlib.load(open(p, 'rb'))
g = c['NVRAM']['Add']['7C436110-AB2A-4BBB-A880-FE41995C9F82']
old = g.get('boot-args', '').split()
if n.startswith('flag:'):          # extra fan flag: keep smchpfan=N, replace other smchpfan* extras
    f = n[5:]
    args = [a for a in old if not a.lstrip('-').startswith('smchpfan') or a.startswith('smchpfan=')]
    if f != '-':
        if not f.lstrip('-').startswith('smchpfan'):
            sys.exit('only smchpfan* flags')
        args.append(f)
else:
    args = [a for a in old if not a.lstrip('-').startswith('smchpfan')]
    if n != '0':
        args.append('smchpfan=' + n)
new = ' '.join(args)
if len(new) > 1000:
    sys.exit('boot-args would be %d bytes (kernel truncates at 1023): refusing' % len(new))
g['boot-args'] = new
d = c['NVRAM'].setdefault('Delete', {}).setdefault('7C436110-AB2A-4BBB-A880-FE41995C9F82', [])
if 'boot-args' not in d:
    d.append('boot-args')
plistlib.dump(c, open(p, 'wb'))
print('boot-args now %d bytes; fan args: %s' % (len(new), [a for a in args if 'smchpfan' in a]))
EOF
  "$OCV" "$EFI/config.plist" | tail -1
  echo "config backup: ~/hackintosh/backups/config-$P-fanmax-$TS.plist  (takes effect next boot)" ;;
cli)
  sudo install -m 755 "$HERE/hpfan" /usr/local/bin/hpfan && echo "installed /usr/local/bin/hpfan" ;;
*) sed -n '2,9p' "$0"; exit 2 ;;
esac
