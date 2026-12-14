#!/bin/bash
# sudo bash install-xegfxpm2.sh            install XeGfx with the fixed sleep layer (xg_pm v2) and drop xegfxpm=0 from
#                                          the "OpenCore XeGfx (HP)" entry, so the next XeGfx boot runs it
# sudo bash install-xegfxpm2.sh --off      only put xegfxpm=0 back (sleep layer off, kext stays)
# The five XeGfx boot freezes on 2026-12-14 were xg_pm v1 (c289d5e); see HP-NOTES.md.
set -euo pipefail
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }
HERE="$(cd "$(dirname "$0")" && pwd)"
CFG=/Volumes/OCBOOT/EFI/OCXE/config.plist
[ -f "$CFG" ] || { echo "OCBOOT not mounted ($CFG missing)" >&2; exit 1; }
setarg() {	# $1 = add|remove
python3 -I - "$CFG" "$1" <<'PY'
import plistlib, sys
p, mode = sys.argv[1], sys.argv[2]
NV = '7C436110-AB2A-4BBB-A880-FE41995C9F82'
c = plistlib.load(open(p, 'rb')); a = [x for x in c['NVRAM']['Add'][NV]['boot-args'].split() if x != 'xegfxpm=0']
if mode == 'add': a.append('xegfxpm=0')
c['NVRAM']['Add'][NV]['boot-args'] = ' '.join(a)
plistlib.dump(c, open(p, 'wb'), sort_keys=False)
print('OCXE boot-args: xegfxpm=0', 'present' if mode == 'add' else 'removed')
PY
}
if [ "${1:-}" = --off ]; then setarg add; exit 0; fi
grep -aq 'power-down request outside system sleep' "$HERE/hp-src/XeGfx.kext/Contents/MacOS/XeGfx" \
  || { echo "hp-src/XeGfx.kext is not the xg_pm v2 build" >&2; exit 1; }
bash "$HERE/install-hp-src.sh"
grep -aq 'power-down request outside system sleep' /Library/Extensions/XeGfx.kext/Contents/MacOS/XeGfx \
  || { echo "installed XeGfx is not v2; leaving xegfxpm=0 in place" >&2; exit 1; }
setarg remove
echo "Reboot into 'OpenCore XeGfx (HP)'. If it freezes: boot 'OpenCore (HP)' and run: sudo bash $0 --off"
