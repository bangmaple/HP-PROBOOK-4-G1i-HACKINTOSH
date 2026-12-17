#!/bin/zsh
# ac-unplug-20261217/hwpfix: ThinkBookHWPFix 1.2.1-hp (user runs; no sudo). OCXE only (PROFILE=OC to target OC).
#   zsh install-hwpfix.sh status
#   zsh install-hwpfix.sh kext              install 1.2.1 (backs up the installed kext first), ocvalidate
#   zsh install-hwpfix.sh dcfast on|off     off = boot-arg hphwp_dcfast=0 (1.2.0 DC timing); on = remove it (default)
#   zsh install-hwpfix.sh unplug 0|1|2      hphwp_unplug=N (0 recorder off, 1 no log clearing, 2 = default: removes the arg)
# Rollback: zsh rollback-hwpfix.sh. Every boot-args change: config backup to ~/hackintosh/backups, length < 1020 B,
# boot-args kept in NVRAM Delete, ocvalidate. Takes effect at the next boot. One change per boot.
set -euo pipefail
HERE=${0:A:h}; P=${PROFILE:-OCXE}; EFI=/Volumes/OCBOOT/EFI/$P; K=$EFI/Kexts/ThinkBookHWPFix.kext
OCV=$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate
NEW=86d2adbd8a9f9478b52c6997fb2402b8394bff2c529800e02f2c719b06dbab7b
sha() { shasum -a 256 "$1" | cut -c1-64; }
[ "$(sha $HERE/ThinkBookHWPFix.kext/Contents/MacOS/ThinkBookHWPFix)" = "$NEW" ] || { echo "staged kext sha mismatch"; exit 1; }
[ -f "$EFI/config.plist" ] || { echo "no $EFI/config.plist (OCBOOT mounted?)"; exit 1; }
args() {   # args <remove-prefix-regex> [add ...]
  mkdir -p "$HOME/hackintosh/backups"; cp "$EFI/config.plist" "$HOME/hackintosh/backups/config-$P-hwpfix121-$(date +%Y%m%d-%H%M%S).plist"
  python3 -I - "$EFI/config.plist" "$@" <<'EOF'
import plistlib, re, sys
p, rx, add = sys.argv[1], re.compile(sys.argv[2]), sys.argv[3:]
c = plistlib.load(open(p, 'rb'))
g = c['NVRAM']['Add']['7C436110-AB2A-4BBB-A880-FE41995C9F82']
a = [x for x in g.get('boot-args', '').split() if not rx.match(x)] + add
new = ' '.join(a)
if len(new) >= 1020: sys.exit('boot-args would be %d bytes (kernel keeps 1023): refusing' % len(new))
g['boot-args'] = new
d = c['NVRAM'].setdefault('Delete', {}).setdefault('7C436110-AB2A-4BBB-A880-FE41995C9F82', [])
if 'boot-args' not in d: d.append('boot-args')
plistlib.dump(c, open(p, 'wb'))
print('boot-args %d bytes; hphwp now: %s' % (len(new), [x for x in a if x.startswith('hphwp')]))
EOF
  "$OCV" "$EFI/config.plist" | tail -1; echo "takes effect next boot"
}
case "${1:-status}" in
status)
  echo "$P ThinkBookHWPFix $(sha $K/Contents/MacOS/ThinkBookHWPFix | cut -c1-8) (staged 1.2.1 ${NEW:0:8}; 1.2.0 = dbb9ff0a)"
  python3 -I -c "import plistlib;c=plistlib.load(open('$EFI/config.plist','rb'));a=c['NVRAM']['Add']['7C436110-AB2A-4BBB-A880-FE41995C9F82']['boot-args'];print('config boot-args', len(a), 'B, hphwp:', [x for x in a.split() if x.lstrip('-').startswith('hphwp')])"
  echo "running: version $(sysctl -n debug.hphwp.version 2>/dev/null || echo '?')"
  sysctl -n debug.hphwp.status 2>/dev/null | grep -E '^(UNPLUG|DCFAST|DC_PL4):' | cut -c1-260 || true ;;
kext)
  cur=$(sha $K/Contents/MacOS/ThinkBookHWPFix); [ "$cur" = "$NEW" ] && { echo "already 1.2.1"; exit 0; }
  B=$HERE/installed-backup-$P-$(date +%Y%m%d-%H%M%S); mkdir -p "$B"; ditto "$K" "$B/ThinkBookHWPFix.kext"
  rm -rf "$K"; ditto "$HERE/ThinkBookHWPFix.kext" "$K"
  echo "installed $(sha $K/Contents/MacOS/ThinkBookHWPFix | cut -c1-8) (was ${cur:0:8}, backup $B)"; "$OCV" "$EFI/config.plist" | tail -1
  echo "reboot to load it; then: zsh $0 status" ;;
dcfast)
  case "${2:-}" in off) args '^hphwp_dcfast=' hphwp_dcfast=0 ;; on) args '^hphwp_dcfast=' ;; *) echo "on|off"; exit 2 ;; esac ;;
unplug)
  case "${2:-}" in 0|1) args '^hphwp_unplug=' "hphwp_unplug=$2" ;; 2) args '^hphwp_unplug=' ;; *) echo "0|1|2"; exit 2 ;; esac ;;
*) sed -n '2,8p' "$0"; exit 2 ;;
esac
