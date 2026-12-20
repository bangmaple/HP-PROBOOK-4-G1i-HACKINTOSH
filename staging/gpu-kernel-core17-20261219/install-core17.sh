#!/bin/bash
# core17 = core16c (0561531a) + patch 64: pool of freed shmem runs (reused instead of a new IOKit allocation per
# fresh page), Fibonacci hash for the thread-shadow table (xg_curthread).  gpu-kernel-core17-20261219.
#   sudo bash install-core17.sh install    swap core16c -> core17, rebuild Aux KC (BootKernelExtensions.kc untouched)
#   sudo bash install-core17.sh rollback   put core16c back (core15 if no core16c copy is found), rebuild Aux KC
#   bash install-core17.sh status          (no sudo) installed/loaded core, switches, counters
# Runtime off switch (no reinstall, sudo): debug.xegfx_shmem_pool=0 (core16c allocation; the pool drains within 1 s).
# core16's switches (shmem_contig, shmem_memset, shmem_run) and core15's are unchanged.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
LE=/Library/Extensions; AUX=/Library/KernelCollections/AuxiliaryKernelExtensions.kc; SAVE=/var/db/hp-gpu-core17
CORE17=$(awk '/core17\/XeGfx.kext\/Contents\/MacOS\/XeGfx$/{print $1}' "$HERE/SHA256SUMS")
CORE16C=0561531a20e13416569b5627ffb288a9e8ec756944985398820ddb2a93393918
CORE15=ac64dc482cf13e0a5082822c889fcc7b331198651817e1d4ed92211594024283
sha() { [ -f "$1" ] && shasum -a 256 "$1" | cut -c1-64 || echo absent; }
name() { case "$1" in "$CORE17") echo core17 ;; "$CORE16C") echo core16c ;; "$CORE15") echo core15 ;; *) echo other ;; esac; }
cur=$(sha $LE/XeGfx.kext/Contents/MacOS/XeGfx)
if [ "${1:-}" = status ]; then
  echo "installed core: ${cur:0:8} ($(name "$cur"))"
  b=$(sysctl -n debug.xegfx_build 2>/dev/null) && echo "loaded: $b" || echo "loaded: debug.xegfx_build absent"
  for k in shmem_pool shmem_contig shmem_memset shmem_run shmem_zcheck surf_sync cond_resched; do
    v=$(sysctl -n debug.xegfx_$k 2>/dev/null) && echo "debug.xegfx_$k = $v"
  done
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
find_core() {	# $1 = sha, rest = candidate kext dirs
  local want=$1 c; shift
  for c in "$@"; do [ "$(sha "$c/Contents/MacOS/XeGfx")" = "$want" ] && { echo "$c"; return 0; }; done
  return 1
}
case "${1:-}" in
install)
  [ -n "$CORE17" ] && [ "$(sha "$HERE/core17/XeGfx.kext/Contents/MacOS/XeGfx")" = "$CORE17" ] || { echo "staged core17 sha mismatch" >&2; exit 1; }
  [ "$cur" = "$CORE16C" ] || [ "$cur" = "$CORE17" ] || { echo "installed core is ${cur:0:8}, expected core16c 0561531a" >&2; exit 1; }
  mkdir -p "$SAVE"; [ -d "$SAVE/XeGfx-${cur:0:8}.kext" ] || ditto --noextattr "$LE/XeGfx.kext" "$SAVE/XeGfx-${cur:0:8}.kext"
  put "$HERE/core17/XeGfx.kext"; rebuild_aux ;;
rollback)
  K=$(find_core "$CORE16C" "$SAVE/XeGfx-0561531a.kext" "$HERE/../gpu-kernel-core16-20261219/core16/XeGfx.kext") ||
  K=$(find_core "$CORE15" /var/db/hp-gpu-core16/XeGfx-ac64dc48.kext /var/db/hp-gpu-core15/XeGfx-ac64dc48.kext \
      "$HERE/../gpu-kernel-core15-20261219/core15/XeGfx.kext") ||
  { echo "no core16c or core15 copy found" >&2; exit 1; }
  echo "rolling back to $(name "$(sha "$K/Contents/MacOS/XeGfx")") from $K"
  put "$K"; rebuild_aux ;;
*) echo "usage: sudo bash $0 install|rollback ; bash $0 status"; exit 2 ;;
esac
echo "installed core: $(sha $LE/XeGfx.kext/Contents/MacOS/XeGfx | cut -c1-8). Reboot to load."
