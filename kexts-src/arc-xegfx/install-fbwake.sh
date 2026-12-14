#!/bin/bash
# XeGfxDisplay with the system-wake fix (port of NVRMFB familyDidWake): after a system sleep,
# run IOGraphics' framebuffer wake work (DidWake to clients, pagingState on, wake WindowServer).
# Fixes black screen + lit backlight after wake (WindowServer stuck waiting for pagingState).
#   sudo bash install-fbwake.sh        install (old kext saved once to /var/db/hp-xegfx-fbwake)
#   sudo bash install-fbwake.sh --off  put the previous XeGfxDisplay back
# Only the Auxiliary KC is rebuilt; BootKernelExtensions.kc is never touched.
set -euo pipefail
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }
HERE="$(cd "$(dirname "$0")" && pwd)"
NEW="$HERE/fbwake/XeGfxDisplay.kext"
DST=/Library/Extensions/XeGfxDisplay.kext
SAVE=/var/db/hp-xegfx-fbwake
AUX=/Library/KernelCollections/AuxiliaryKernelExtensions.kc
rebuild_aux() {
  rm -f /private/tmp/AuxKC.new
  kmutil create -n aux --volume-root / --allow-missing-kdk \
    -B /System/Library/KernelCollections/BootKernelExtensions.kc \
    -S /System/Library/KernelCollections/SystemKernelExtensions.kc \
    --repository /Library/Extensions -A /private/tmp/AuxKC.new -z
  ditto --noextattr /private/tmp/AuxKC.new "$AUX"
  echo "Aux KC rebuilt: $(stat -f %z "$AUX") bytes"
}
if [ "${1:-}" = "--off" ]; then
  [ -d "$SAVE/XeGfxDisplay.kext" ] || { echo "nothing saved in $SAVE" >&2; exit 1; }
  rm -rf "$DST"; ditto --noextattr "$SAVE/XeGfxDisplay.kext" "$DST"; chown -R root:wheel "$DST"
  rebuild_aux; echo "Previous XeGfxDisplay restored. Reboot."; exit 0
fi
grep -q 0x7d518086 "$NEW/Contents/Info.plist" || { echo "$NEW does not match this GPU (8086:7d51)" >&2; exit 1; }
grep -aq 'family wake work' "$NEW/Contents/MacOS/XeGfxDisplay" || { echo "$NEW is not the fbwake build" >&2; exit 1; }
if [ ! -d "$SAVE/XeGfxDisplay.kext" ]; then mkdir -p "$SAVE"; ditto --noextattr "$DST" "$SAVE/XeGfxDisplay.kext"; echo "saved old kext to $SAVE"; fi
rm -rf "$DST"; ditto --noextattr "$NEW" "$DST"; chown -R root:wheel "$DST"; chmod -R go-w "$DST"
rebuild_aux
echo "XeGfxDisplay fbwake installed. Reboot into OpenCore XeGfx (HP)."
