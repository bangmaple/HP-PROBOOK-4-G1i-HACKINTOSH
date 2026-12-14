#!/bin/bash
# Installs ONLY the XeGfx core (panic fix: _callout_stop_safe spins instead of sleeping with preemption off,
# Kernel-2026-12-14-154206.panic). Leaves XeGfxDisplay (fbwake v3) and the other kexts alone.
# Rebuilds the Aux KC only. --off restores the previous core.
set -euo pipefail
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }
HERE="$(cd "$(dirname "$0")" && pwd)"
NEW="$HERE/panicfix/XeGfx.kext"
DST=/Library/Extensions/XeGfx.kext
SAVE=/var/db/hp-xegfx-panicfix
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
  [ -d "$SAVE/XeGfx.kext" ] || { echo "nothing saved in $SAVE" >&2; exit 1; }
  rm -rf "$DST"; ditto --noextattr "$SAVE/XeGfx.kext" "$DST"; chown -R root:wheel "$DST"
  rebuild_aux; echo "Previous XeGfx core restored. Reboot."; exit 0
fi
B="$NEW/Contents/MacOS/XeGfx"
grep -aq 'power-down request outside system sleep' "$B" || { echo "$NEW is not the xg_pm v2 build" >&2; exit 1; }
[ -f "$NEW/Contents/Resources/mtl_guc_70.bin" ] || { echo "$NEW has no embedded GuC firmware" >&2; exit 1; }
otool -tV -p __callout_stop_safe "$B" | sed -n 3,60p | grep -q mach_absolute_time || { echo "$NEW lacks the panic fix" >&2; exit 1; }
[ -d "$SAVE/XeGfx.kext" ] || { mkdir -p "$SAVE"; ditto --noextattr "$DST" "$SAVE/XeGfx.kext"; echo "saved old core to $SAVE"; }
rm -rf "$DST"; ditto --noextattr "$NEW" "$DST"; chown -R root:wheel "$DST"; chmod -R go-w "$DST"
rebuild_aux
grep -aq 'family wake work' /Library/Extensions/XeGfxDisplay.kext/Contents/MacOS/XeGfxDisplay && echo "XeGfxDisplay fbwake still in place."
echo "XeGfx core panic fix installed. Reboot."
