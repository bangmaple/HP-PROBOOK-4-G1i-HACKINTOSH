#!/bin/zsh
# Rollback of ac-unplug-20261217/hwpfix (user runs; no sudo). PROFILE=OC to target OC (default OCXE).
#   zsh rollback-hwpfix.sh            put back the newest installed-backup-<profile>-* kext (else 1.2.0 dbb9ff0a from
#                                     usb/core-monitor-perf-20261216/kext), remove hphwp_dcfast= / hphwp_unplug= boot-args
# Config is backed up to ~/hackintosh/backups first; ocvalidate at the end. Takes effect at the next boot.
set -euo pipefail
HERE=${0:A:h}; P=${PROFILE:-OCXE}; EFI=/Volumes/OCBOOT/EFI/$P; K=$EFI/Kexts/ThinkBookHWPFix.kext
OCV=$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate
OLD=dbb9ff0a0916b797ab2b8af3a06d0cbd320e097da4cd045932b971328fe53122
sha() { shasum -a 256 "$1" | cut -c1-64; }
[ -f "$EFI/config.plist" ] || { echo "no $EFI/config.plist (OCBOOT mounted?)"; exit 1; }
SRC=$(ls -d "$HERE"/installed-backup-$P-*/ThinkBookHWPFix.kext 2>/dev/null | tail -1 || true)
[ -n "$SRC" ] || SRC=$HOME/hackintosh/usb/core-monitor-perf-20261216/kext/ThinkBookHWPFix.kext
s=$(sha "$SRC/Contents/MacOS/ThinkBookHWPFix")
[ -n "${SRC##*installed-backup-*}" ] && [ "$s" != "$OLD" ] && { echo "fallback kext sha ${s:0:8} != 1.2.0 ${OLD:0:8}"; exit 1; }
mkdir -p "$HOME/hackintosh/backups"; cp "$EFI/config.plist" "$HOME/hackintosh/backups/config-$P-hwpfix121-rollback-$(date +%Y%m%d-%H%M%S).plist"
rm -rf "$K"; ditto "$SRC" "$K"
echo "restored $(sha $K/Contents/MacOS/ThinkBookHWPFix | cut -c1-8) from $SRC"
python3 -I - "$EFI/config.plist" <<'EOF'
import plistlib, re, sys
p = sys.argv[1]
c = plistlib.load(open(p, 'rb'))
g = c['NVRAM']['Add']['7C436110-AB2A-4BBB-A880-FE41995C9F82']
a = [x for x in g.get('boot-args', '').split() if not re.match(r'^hphwp_(dcfast|unplug)=', x)]
new = ' '.join(a)
if len(new) >= 1020: sys.exit('boot-args %d bytes: refusing' % len(new))
g['boot-args'] = new
plistlib.dump(c, open(p, 'wb'))
print('boot-args %d bytes; hphwp now: %s' % (len(new), [x for x in a if x.startswith('hphwp')]))
EOF
"$OCV" "$EFI/config.plist" | tail -1; echo "takes effect next boot"
