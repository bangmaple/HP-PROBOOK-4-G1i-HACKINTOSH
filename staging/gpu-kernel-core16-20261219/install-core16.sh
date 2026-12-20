#!/bin/bash
# core16 = core15 (ac64dc48) + patch 62: shmem pages from page-granular IOKit allocations (no contiguous scan), no
# second zeroing (IOKit's KMA_ZERO already zero-fills), 64 pages per allocation.  gpu-kernel-core16-20261219.
#   sudo bash install-core16.sh install    swap core15 -> core16, rebuild Aux KC (BootKernelExtensions.kc untouched)
#   sudo bash install-core16.sh rollback   put core15 back, rebuild Aux KC
#   bash install-core16.sh status          (no sudo) installed/loaded core, switches, counters
# Runtime off switches (no reinstall, sudo): debug.xegfx_shmem_contig=1 + debug.xegfx_shmem_run=16 (core15
#   allocation), debug.xegfx_shmem_memset=1 (core15 memset).  core15's switches are unchanged.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
LE=/Library/Extensions; AUX=/Library/KernelCollections/AuxiliaryKernelExtensions.kc; SAVE=/var/db/hp-gpu-core16
CORE16=$(awk '/core16\/XeGfx.kext\/Contents\/MacOS\/XeGfx$/{print $1}' "$HERE/SHA256SUMS")
CORE15=ac64dc482cf13e0a5082822c889fcc7b331198651817e1d4ed92211594024283
sha() { [ -f "$1" ] && shasum -a 256 "$1" | cut -c1-64 || echo absent; }
cur=$(sha $LE/XeGfx.kext/Contents/MacOS/XeGfx)
if [ "${1:-}" = status ]; then
  echo "installed core: ${cur:0:8} ($( [ "$cur" = "$CORE16" ] && echo core16 || { [ "$cur" = "$CORE15" ] && echo core15 || echo other; } ))"
  b=$(sysctl -n debug.xegfx_build 2>/dev/null) && echo "loaded: $b" || echo "loaded: debug.xegfx_build absent"
  for k in shmem_contig shmem_memset shmem_run shmem_zcheck surf_sync cond_resched; do
    v=$(sysctl -n debug.xegfx_$k 2>/dev/null) && echo "debug.xegfx_$k = $v"
  done
  sysctl -n debug.xegfx_uhold 2>/dev/null | grep -E 'shmem runs' || true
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
  [ -n "$CORE16" ] && [ "$(sha "$HERE/core16/XeGfx.kext/Contents/MacOS/XeGfx")" = "$CORE16" ] || { echo "staged core16 sha mismatch" >&2; exit 1; }
  [ "$cur" = "$CORE15" ] || [ "$cur" = "$CORE16" ] || [ "$cur" = "040640b92d547a410e850f051cbd699cf607da8340f207ce7f11d7e2fed4b178" ] || [ "$cur" = "418f3c4b4b1808bea70d39f70bfb778d1efc97338076bca5d0e15f6858946e3d" ] || { echo "installed core is ${cur:0:8}, expected core15 ac64dc48" >&2; exit 1; }
  mkdir -p "$SAVE"; [ -d "$SAVE/XeGfx-${cur:0:8}.kext" ] || ditto --noextattr "$LE/XeGfx.kext" "$SAVE/XeGfx-${cur:0:8}.kext"
  put "$HERE/core16/XeGfx.kext"; rebuild_aux ;;
rollback)
  K=""
  for c in "$SAVE/XeGfx-ac64dc48.kext" /var/db/hp-gpu-core15/XeGfx-ac64dc48.kext "$HERE/../gpu-kernel-core15-20261219/core15/XeGfx.kext"; do
    [ "$(sha "$c/Contents/MacOS/XeGfx")" = "$CORE15" ] && { K=$c; break; }
  done
  [ -n "$K" ] || { echo "no core15 copy found ($SAVE, /var/db/hp-gpu-core15 or gpu-kernel-core15-20261219/core15)" >&2; exit 1; }
  put "$K"; rebuild_aux ;;
*) echo "usage: sudo bash $0 install|rollback ; bash $0 status"; exit 2 ;;
esac
echo "installed core: $(sha $LE/XeGfx.kext/Contents/MacOS/XeGfx | cut -c1-8). Reboot to load."
