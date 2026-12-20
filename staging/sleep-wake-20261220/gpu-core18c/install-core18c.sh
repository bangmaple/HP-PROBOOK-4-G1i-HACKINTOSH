#!/bin/bash
# core18c = core18b (03f3e350) + patch 67: debug.xegfx_gt / _gt_act / _gt_min refuse while the GPU is suspended.
#   sudo bash install-core18c.sh install    swap core18b -> core18c, rebuild Aux KC (BootKernelExtensions.kc untouched)
#   sudo bash install-core18c.sh rollback   put core18b back, rebuild Aux KC
#   bash install-core18c.sh status          (no sudo) installed/loaded core
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
LE=/Library/Extensions; AUX=/Library/KernelCollections/AuxiliaryKernelExtensions.kc; SAVE=/var/db/hp-gpu-core18c
CORE18C=$(awk '/core18c\/XeGfx.kext\/Contents\/MacOS\/XeGfx$/{print $1}' "$HERE/SHA256SUMS")
CORE18B=03f3e350bd7423926551ec8081e687e237ed09c2d298a81a42ea4e200dd11fc0
sha() { [ -f "$1" ] && shasum -a 256 "$1" | cut -c1-64 || echo absent; }
cur=$(sha $LE/XeGfx.kext/Contents/MacOS/XeGfx)
if [ "${1:-}" = status ]; then
  echo "installed core: ${cur:0:8} ($( [ "$cur" = "$CORE18C" ] && echo core18c || { [ "$cur" = "$CORE18B" ] && echo core18b || echo other; } ))"
  b=$(sysctl -n debug.xegfx_build 2>/dev/null) && echo "loaded: $b" || echo "loaded: debug.xegfx_build absent"
  exit 0
fi
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }
rebuild_aux() {
  rm -f /private/tmp/AuxKC.new
  kmutil create -n aux --volume-root / --allow-missing-kdk \
    -B /System/Library/KernelCollections/BootKernelExtensions.kc \
    -S /System/Library/KernelCollections/SystemKernelExtensions.kc \
    --repository /Library/Extensions -A /private/tmp/AuxKC.new -z
  ditto --noextattr /private/tmp/AuxKC.new "$AUX"; echo "Aux KC rebuilt: $(stat -f %z "$AUX") bytes"
}
put() { rm -rf "$LE/XeGfx.kext"; ditto --noextattr "$1" "$LE/XeGfx.kext"; chown -R root:wheel "$LE/XeGfx.kext"; chmod -R go-w "$LE/XeGfx.kext"; }
case "${1:-}" in
install)
  [ -n "$CORE18C" ] && [ "$(sha "$HERE/core18c/XeGfx.kext/Contents/MacOS/XeGfx")" = "$CORE18C" ] || { echo "staged core18c sha mismatch" >&2; exit 1; }
  [ "$cur" = "$CORE18B" ] || { echo "installed core is ${cur:0:8}, expected core18b 03f3e350" >&2; exit 1; }
  mkdir -p "$SAVE"; [ -d "$SAVE/XeGfx-${cur:0:8}.kext" ] || ditto --noextattr "$LE/XeGfx.kext" "$SAVE/XeGfx-${cur:0:8}.kext"
  put "$HERE/core18c/XeGfx.kext"; rebuild_aux ;;
rollback)
  K="$SAVE/XeGfx-03f3e350.kext"
  [ "$(sha "$K/Contents/MacOS/XeGfx")" = "$CORE18B" ] || { echo "no core18b copy at $K" >&2; exit 1; }
  put "$K"; rebuild_aux ;;
*) echo "usage: sudo bash $0 install|rollback ; bash $0 status"; exit 2 ;;
esac
echo "installed core: $(sha $LE/XeGfx.kext/Contents/MacOS/XeGfx | cut -c1-8). Reboot to load."
