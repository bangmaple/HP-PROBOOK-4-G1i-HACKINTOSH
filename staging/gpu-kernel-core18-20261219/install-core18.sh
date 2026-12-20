#!/bin/bash
# core18 = core17 (e280bd2b) + patch 65: the shmem pool gives memory back.  Every second while it holds runs it
# returns the pages that sat unused for that second (low watermark), and all of it when macOS memory pressure is
# warn or critical (kern.memorystatus_vm_pressure_level), then pools nothing for 30 s.  gpu-kernel-core18-20261219.
# core18b (installed by "install" since 12-20) = core18 + patch 66: thread shadow table 4096 -> 65536 slots (README).
#   sudo bash install-core18.sh install    swap core17/core18 -> core18b, rebuild Aux KC (BootKernelExtensions.kc untouched)
#   sudo bash install-core18.sh rollback   put core17 back (core16c if no core17 copy is found), rebuild Aux KC
#   bash install-core18.sh status          (no sudo) installed/loaded core, switches, counters
# Runtime switches (sudo, no reinstall): debug.xegfx_shmem_pool_policy=0 (core17's pool rule),
# debug.xegfx_shmem_pool=0 (no pool = core16c allocation).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
LE=/Library/Extensions; AUX=/Library/KernelCollections/AuxiliaryKernelExtensions.kc; SAVE=/var/db/hp-gpu-core18
CORE18B=$(awk '/core18b\/XeGfx.kext\/Contents\/MacOS\/XeGfx$/{print $1}' "$HERE/SHA256SUMS")
CORE18=$(awk '/core18\/XeGfx.kext\/Contents\/MacOS\/XeGfx$/{print $1}' "$HERE/SHA256SUMS")
CORE17=e280bd2b234f33dafacbc272f14e5a76cd8cf87dd3c97c0ad88a2c940efd3b13
CORE16C=0561531a20e13416569b5627ffb288a9e8ec756944985398820ddb2a93393918
sha() { [ -f "$1" ] && shasum -a 256 "$1" | cut -c1-64 || echo absent; }
name() { case "$1" in "$CORE18B") echo core18b ;; "$CORE18") echo core18 ;; "$CORE17") echo core17 ;; "$CORE16C") echo core16c ;; *) echo other ;; esac; }
cur=$(sha $LE/XeGfx.kext/Contents/MacOS/XeGfx)
if [ "${1:-}" = status ]; then
  echo "installed core: ${cur:0:8} ($(name "$cur"))"
  b=$(sysctl -n debug.xegfx_build 2>/dev/null) && echo "loaded: $b" || echo "loaded: debug.xegfx_build absent"
  for k in shmem_pool shmem_pool_policy shmem_contig shmem_memset shmem_run shmem_zcheck surf_sync cond_resched; do
    v=$(sysctl -n debug.xegfx_$k 2>/dev/null) && echo "debug.xegfx_$k = $v"
  done
  echo "kern.memorystatus_vm_pressure_level = $(sysctl -n kern.memorystatus_vm_pressure_level 2>/dev/null)"
  sysctl -n debug.xegfx_shmem_t 2>/dev/null | grep -E '^core1[78]' || true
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
find_core() {	# $1 = sha, rest = candidate kext dirs
  local want=$1 c; shift
  for c in "$@"; do [ "$(sha "$c/Contents/MacOS/XeGfx")" = "$want" ] && { echo "$c"; return 0; }; done
  return 1
}
case "${1:-}" in
install)
  [ -n "$CORE18B" ] && [ "$(sha "$HERE/core18b/XeGfx.kext/Contents/MacOS/XeGfx")" = "$CORE18B" ] || { echo "staged core18b sha mismatch" >&2; exit 1; }
  [ "$cur" = "$CORE17" ] || [ "$cur" = "$CORE18" ] || [ "$cur" = "$CORE18B" ] || { echo "installed core is ${cur:0:8}, expected core17 e280bd2b or core18 4999b3b2" >&2; exit 1; }
  mkdir -p "$SAVE"; [ -d "$SAVE/XeGfx-${cur:0:8}.kext" ] || ditto --noextattr "$LE/XeGfx.kext" "$SAVE/XeGfx-${cur:0:8}.kext"
  put "$HERE/core18b/XeGfx.kext"; rebuild_aux ;;
rollback)
  K=$(find_core "$CORE17" "$SAVE/XeGfx-e280bd2b.kext" /var/db/hp-gpu-core17/XeGfx-e280bd2b.kext \
      "$HERE/../gpu-kernel-core17-20261219/core17/XeGfx.kext") ||
  K=$(find_core "$CORE16C" /var/db/hp-gpu-core17/XeGfx-0561531a.kext "$HERE/../gpu-kernel-core16-20261219/core16/XeGfx.kext") ||
  { echo "no core17 or core16c copy found" >&2; exit 1; }
  echo "rolling back to $(name "$(sha "$K/Contents/MacOS/XeGfx")") from $K"
  put "$K"; rebuild_aux ;;
*) echo "usage: sudo bash $0 install|rollback ; bash $0 status"; exit 2 ;;
esac
echo "installed core: $(sha $LE/XeGfx.kext/Contents/MacOS/XeGfx | cut -c1-8). Reboot to load."
