#!/bin/bash
# core19 (0.0.53) = core18c (0c2dcfcb) + patch 68: mtl_dmc.bin embedded (DMC loads), debug.xegfx_psr gate, NVRAM xegfx-disp-psr / xegfx-disp-nodmc.
#   sudo bash install-core19.sh install    swap core18c -> core19, rebuild Aux KC (BootKernelExtensions.kc untouched)
#   sudo bash install-core19.sh rollback   put core18c back, rebuild Aux KC
#   bash install-core19.sh status          (no sudo) installed/loaded core
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
LE=/Library/Extensions; AUX=/Library/KernelCollections/AuxiliaryKernelExtensions.kc; SAVE=/var/db/hp-gpu-core19
CORE19=$(awk '/core19\/XeGfx.kext\/Contents\/MacOS\/XeGfx$/{print $1}' "$HERE/SHA256SUMS")
CORE18C=0c2dcfcbeeb8356901c773e9fa8f43ef3e71335fcd2d6c1eb4be318a244c1c01
sha() { [ -f "$1" ] && shasum -a 256 "$1" | cut -c1-64 || echo absent; }
cur=$(sha $LE/XeGfx.kext/Contents/MacOS/XeGfx)
if [ "${1:-}" = status ]; then
  echo "installed core: ${cur:0:8} ($( [ "$cur" = "$CORE19" ] && echo core19 || { [ "$cur" = "$CORE18C" ] && echo core18c || echo other; } ))"
  b=$(sysctl -n debug.xegfx_build 2>/dev/null) && echo "loaded: $b" || echo "loaded: debug.xegfx_build absent"
  p=$(sysctl -n debug.xegfx_psr 2>/dev/null) && echo "debug.xegfx_psr: $p" || echo "debug.xegfx_psr: absent (not core19, or display not adopted)"
  exit 0
fi
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }
# the new Aux KC must still hold VoodooHDA 3.7.5d1 (audio) before it replaces the live one
voodoo_ok() {
  python3 -I - "$1" <<'PY'
import re, sys
d = open(sys.argv[1], 'rb').read()
for m in re.finditer(rb'<key>CFBundleIdentifier</key>\s*<string>org\.voodoo\.driver\.VoodooHDA</string>', d):
    if b'<string>3.7.5d1</string>' in d[max(0, m.start() - 3000):m.end() + 3000]:
        sys.exit(0)
sys.exit(1)
PY
}
rebuild_aux() {
  rm -f /private/tmp/AuxKC.new
  kmutil create -n aux --volume-root / --allow-missing-kdk \
    -B /System/Library/KernelCollections/BootKernelExtensions.kc \
    -S /System/Library/KernelCollections/SystemKernelExtensions.kc \
    --repository /Library/Extensions -A /private/tmp/AuxKC.new -z
  voodoo_ok /private/tmp/AuxKC.new || { echo "new Aux KC lacks org.voodoo.driver.VoodooHDA 3.7.5d1: NOT installed (live Aux KC untouched)" >&2; exit 1; }
  echo "new Aux KC contains org.voodoo.driver.VoodooHDA 3.7.5d1"
  ditto --noextattr /private/tmp/AuxKC.new "$AUX"; echo "Aux KC rebuilt: $(stat -f %z "$AUX") bytes"
}
put() { rm -rf "$LE/XeGfx.kext"; ditto --noextattr "$1" "$LE/XeGfx.kext"; chown -R root:wheel "$LE/XeGfx.kext"; chmod -R go-w "$LE/XeGfx.kext"; }
case "${1:-}" in
install)
  [ -n "$CORE19" ] && [ "$(sha "$HERE/core19/XeGfx.kext/Contents/MacOS/XeGfx")" = "$CORE19" ] || { echo "staged core19 sha mismatch" >&2; exit 1; }
  [ "$cur" = "$CORE18C" ] || { echo "installed core is ${cur:0:8}, expected core18c 0c2dcfcb" >&2; exit 1; }
  [ -d "$LE/VoodooHDA.kext" ] || { echo "$LE/VoodooHDA.kext missing: the rebuilt Aux KC would lose audio" >&2; exit 1; }
  mkdir -p "$SAVE"; [ -d "$SAVE/XeGfx-${cur:0:8}.kext" ] || ditto --noextattr "$LE/XeGfx.kext" "$SAVE/XeGfx-${cur:0:8}.kext"
  put "$HERE/core19/XeGfx.kext"; rebuild_aux ;;
rollback)
  K="$SAVE/XeGfx-0c2dcfcb.kext"
  [ "$(sha "$K/Contents/MacOS/XeGfx")" = "$CORE18C" ] || { echo "no core18c copy at $K" >&2; exit 1; }
  put "$K"; rebuild_aux ;;
*) echo "usage: sudo bash $0 install|rollback ; bash $0 status"; exit 2 ;;
esac
echo "installed core: $(sha $LE/XeGfx.kext/Contents/MacOS/XeGfx | cut -c1-8). Reboot to load."
