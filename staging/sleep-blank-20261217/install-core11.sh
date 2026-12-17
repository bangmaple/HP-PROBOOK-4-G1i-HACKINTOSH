#!/bin/bash
# core11 = core9 + patch 57 (M_NOWAIT never blocks) + patch 58 (i915_active allocates before tree_lock).
# Fixes 12-17 20:54 panic "thread_invoke: preemption_level 1" (i915_active_add_request -> malloc -> IOMalloc under spinlock).
#   sudo bash install-core10.sh install    swap core9 -> core10, rebuild Aux KC (BootKernelExtensions.kc untouched)
#   sudo bash install-core10.sh rollback   put core9 back, rebuild Aux KC
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
LE=/Library/Extensions; AUX=/Library/KernelCollections/AuxiliaryKernelExtensions.kc; SAVE=/var/db/hp-sleep-blank
CORE10=6234cba0d02c9a1833e7ee1201fac50b40288a887d453d177b8ee23e71aacd85
CORE9=3f5d9820f5b597a87c0157d21e7be9638eb668ed7030e5e8eee9575554274fb1
COREX=0ccf195f75ecbd83389b717de3d2aa209506dd43555107357ef79d941583bee2
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }
sha() { [ -f "$1" ] && shasum -a 256 "$1" | cut -c1-64 || echo absent; }
rebuild_aux() {
  rm -f /private/tmp/AuxKC.new
  kmutil create -n aux --volume-root / --allow-missing-kdk \
    -B /System/Library/KernelCollections/BootKernelExtensions.kc \
    -S /System/Library/KernelCollections/SystemKernelExtensions.kc \
    --repository /Library/Extensions -A /private/tmp/AuxKC.new -z
  ditto --noextattr /private/tmp/AuxKC.new "$AUX"; echo "Aux KC rebuilt: $(stat -f %z "$AUX") bytes"
}
put() { rm -rf "$LE/XeGfx.kext"; ditto --noextattr "$1" "$LE/XeGfx.kext"; chown -R root:wheel "$LE/XeGfx.kext"; chmod -R go-w "$LE/XeGfx.kext"; }
cur=$(sha $LE/XeGfx.kext/Contents/MacOS/XeGfx)
case "${1:-}" in
install)
  [ "$(sha "$HERE/core11/XeGfx.kext/Contents/MacOS/XeGfx")" = "$CORE10" ] || { echo "staged core11 sha mismatch" >&2; exit 1; }
  [ "$cur" = "$CORE9" ] || [ "$cur" = "$COREX" ] || [ "$cur" = "$CORE10" ] || { echo "installed core is ${cur:0:8}, expected core9 3f5d9820" >&2; exit 1; }
  mkdir -p "$SAVE"; [ -d "$SAVE/XeGfx-${cur:0:8}.kext" ] || ditto --noextattr "$LE/XeGfx.kext" "$SAVE/XeGfx-${cur:0:8}.kext"
  put "$HERE/core11/XeGfx.kext"; rebuild_aux ;;
rollback)
  [ -d "$SAVE/XeGfx-3f5d9820.kext" ] || { echo "no saved core9 in $SAVE" >&2; exit 1; }
  put "$SAVE/XeGfx-3f5d9820.kext"; rebuild_aux ;;
*) echo "usage: sudo bash $0 install|rollback"; exit 2 ;;
esac
echo "installed core: $(sha $LE/XeGfx.kext/Contents/MacOS/XeGfx | cut -c1-8). Reboot to load."
