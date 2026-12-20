#!/bin/bash
# core15 = core14 (e0bd6aaf) + patch 61: IOSurface fence on every IOSurface of an execbuffer (no 64 cap), per-stage
# timing of fresh shmem pages, cond_resched() without a voluntary thread_block.  gpu-kernel-core15-20261219.
#   sudo bash install-core15.sh install    swap core14 -> core15, rebuild Aux KC (BootKernelExtensions.kc untouched)
#   sudo bash install-core15.sh rollback   put core14 back, rebuild Aux KC
#   bash install-core15.sh status          (no sudo) installed/loaded core, switches, counters
# Runtime off switches (no reinstall, sudo): debug.xegfx_surf_sync=1 (core14 behaviour) or 0 (off),
#   debug.xegfx_cond_resched=1 (core14 behaviour).  debug.xegfx_shmem_run is core14's (16).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
LE=/Library/Extensions; AUX=/Library/KernelCollections/AuxiliaryKernelExtensions.kc; SAVE=/var/db/hp-gpu-core15
CORE15=$(awk '/core15\/XeGfx.kext\/Contents\/MacOS\/XeGfx$/{print $1}' "$HERE/SHA256SUMS")
CORE14=e0bd6aaf16c76d75c8eff21cabb6a6dd25d1c19ebb95889efc00e98dbc7cf8b2
sha() { [ -f "$1" ] && shasum -a 256 "$1" | cut -c1-64 || echo absent; }
cur=$(sha $LE/XeGfx.kext/Contents/MacOS/XeGfx)
if [ "${1:-}" = status ]; then
  echo "installed core: ${cur:0:8} ($( [ "$cur" = "$CORE15" ] && echo core15 || { [ "$cur" = "$CORE14" ] && echo core14 || echo other; } ))"
  b=$(sysctl -n debug.xegfx_build 2>/dev/null) && echo "loaded: $b" || echo "loaded: not core15 (debug.xegfx_build absent: reboot after install)"
  for k in surf_sync cond_resched shmem_run shmem_zcheck; do v=$(sysctl -n debug.xegfx_$k 2>/dev/null) && echo "debug.xegfx_$k = $v"; done
  sysctl -n debug.xegfx_uhold 2>/dev/null | grep -E 'shmem runs|surf sync' || true
  sysctl -n debug.xegfx_shmem_t 2>/dev/null || true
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
  [ -n "$CORE15" ] && [ "$(sha "$HERE/core15/XeGfx.kext/Contents/MacOS/XeGfx")" = "$CORE15" ] || { echo "staged core15 sha mismatch" >&2; exit 1; }
  [ "$cur" = "$CORE14" ] || [ "$cur" = "$CORE15" ] || { echo "installed core is ${cur:0:8}, expected core14 e0bd6aaf" >&2; exit 1; }
  mkdir -p "$SAVE"; [ -d "$SAVE/XeGfx-${cur:0:8}.kext" ] || ditto --noextattr "$LE/XeGfx.kext" "$SAVE/XeGfx-${cur:0:8}.kext"
  put "$HERE/core15/XeGfx.kext"; rebuild_aux ;;
rollback)
  K="$SAVE/XeGfx-e0bd6aaf.kext"; [ -d "$K" ] || K="$HERE/../gemini-gpu-20261219/core14/XeGfx.kext"
  [ "$(sha "$K/Contents/MacOS/XeGfx")" = "$CORE14" ] || { echo "no core14 copy found ($SAVE or gemini-gpu-20261219/core14)" >&2; exit 1; }
  put "$K"; rebuild_aux ;;
*) echo "usage: sudo bash $0 install|rollback ; bash $0 status"; exit 2 ;;
esac
echo "installed core: $(sha $LE/XeGfx.kext/Contents/MacOS/XeGfx | cut -c1-8). Reboot to load."
