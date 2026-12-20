#!/bin/bash
# core14 = core13 (48f31909) + patch 60: shmem GEM pages allocated in 16-page contiguous IOKit runs instead of one
# IOBufferMemoryDescriptor per 4 KB page (first bind of a 64 MB object: ~120 ms -> a few ms).  gemini-gpu-20261219.
#   sudo bash install-core14.sh install    swap core13 -> core14, rebuild Aux KC (BootKernelExtensions.kc untouched)
#   sudo bash install-core14.sh rollback   put core13 back, rebuild Aux KC
#   bash install-core14.sh status          (no sudo) installed core, shmem run counters
# Runtime off switch without reinstall: sudo sysctl debug.xegfx_shmem_run=0 (old per-page path for new allocations).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
LE=/Library/Extensions; AUX=/Library/KernelCollections/AuxiliaryKernelExtensions.kc; SAVE=/var/db/hp-gemini-gpu
CORE14=e0bd6aaf16c76d75c8eff21cabb6a6dd25d1c19ebb95889efc00e98dbc7cf8b2
CORE13=48f31909fbe59cec1996a27e4bc1c6bdf2678ee8fd902586daeaed9e268320b0
sha() { [ -f "$1" ] && shasum -a 256 "$1" | cut -c1-64 || echo absent; }
cur=$(sha $LE/XeGfx.kext/Contents/MacOS/XeGfx)
if [ "${1:-}" = status ]; then
  echo "installed core: ${cur:0:8} ($( [ "$cur" = "$CORE14" ] && echo core14 || { [ "$cur" = "$CORE13" ] && echo core13 || echo other; } ))"
  sysctl -n debug.xegfx_shmem_run 2>/dev/null | sed 's/^/debug.xegfx_shmem_run = /' || echo "debug.xegfx_shmem_run absent (core14 not loaded yet: reboot)"
  sysctl -n debug.xegfx_uhold 2>/dev/null | grep 'shmem runs' || true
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
  [ "$(sha "$HERE/core14/XeGfx.kext/Contents/MacOS/XeGfx")" = "$CORE14" ] || { echo "staged core14 sha mismatch" >&2; exit 1; }
  [ "$cur" = "$CORE13" ] || [ "$cur" = "$CORE14" ] || { echo "installed core is ${cur:0:8}, expected core13 48f31909" >&2; exit 1; }
  mkdir -p "$SAVE"; [ -d "$SAVE/XeGfx-${cur:0:8}.kext" ] || ditto --noextattr "$LE/XeGfx.kext" "$SAVE/XeGfx-${cur:0:8}.kext"
  put "$HERE/core14/XeGfx.kext"; rebuild_aux ;;
rollback)
  [ -d "$SAVE/XeGfx-48f31909.kext" ] || { echo "no saved core13 in $SAVE (also staged: ~/hackintosh/usb/sleep-blank-20261217/core13)" >&2; exit 1; }
  put "$SAVE/XeGfx-48f31909.kext"; rebuild_aux ;;
*) echo "usage: sudo bash $0 install|rollback ; bash $0 status"; exit 2 ;;
esac
echo "installed core: $(sha $LE/XeGfx.kext/Contents/MacOS/XeGfx | cut -c1-8). Reboot to load."
