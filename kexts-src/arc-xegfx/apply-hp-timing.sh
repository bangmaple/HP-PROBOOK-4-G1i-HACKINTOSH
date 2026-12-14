#!/bin/bash
# Install the HP-panel-timing-patched XeGfx.kext (see scripts/patch_xegfx_timing.py) and rebuild
# the Auxiliary KC only. BootKC is never touched.
#   sudo bash apply-hp-timing.sh             # apply
#   sudo bash apply-hp-timing.sh --rollback  # restore the unpatched (Honor) XeGfx.kext
set -euo pipefail
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }
HERE="$(cd "$(dirname "$0")" && pwd)"
NEW="$HERE/hp-timing/XeGfx.kext"
LE=/Library/Extensions/XeGfx.kext
AUX=/Library/KernelCollections/AuxiliaryKernelExtensions.kc
ORIG=/var/db/hp-xegfx-orig/XeGfx.kext

rebuild_aux() {
  rm -f /private/tmp/AuxKC.new
  kmutil create -n aux --volume-root / --allow-missing-kdk \
    -B /System/Library/KernelCollections/BootKernelExtensions.kc \
    -S /System/Library/KernelCollections/SystemKernelExtensions.kc \
    --repository /Library/Extensions -A /private/tmp/AuxKC.new -z
  ditto --noextattr /private/tmp/AuxKC.new "$AUX"
  echo "Aux KC rebuilt: $(stat -f %z "$AUX") bytes"
}

if [ "${1:-}" = "--rollback" ]; then
  [ -d "$ORIG" ] || { echo "no saved original at $ORIG"; exit 1; }
  rm -rf "$LE"; ditto --noextattr "$ORIG" "$LE"; chown -R root:wheel "$LE"
  rebuild_aux; echo "Rolled back to the unpatched XeGfx.kext. Reboot."; exit 0
fi

[ -f "$NEW/Contents/MacOS/XeGfx" ] || { echo "missing $NEW"; exit 1; }
grep -qa 'hp-edid-1920x1200-60hz' "$NEW/Contents/MacOS/XeGfx" || { echo "kext in $NEW is not the patched build"; exit 1; }
if [ ! -d "$ORIG" ]; then
  mkdir -p "$(dirname "$ORIG")"; ditto --noextattr "$LE" "$ORIG"; echo "saved original -> $ORIG"
fi
rm -rf "$LE"; ditto --noextattr "$NEW" "$LE"
chown -R root:wheel "$LE"; chmod -R 755 "$LE"
codesign -f -s - "$LE"            # binary changed -> fresh ad-hoc signature
codesign --verify --strict "$LE" && echo "codesign OK"
rebuild_aux
echo "Done. Reboot -> 'OpenCore XeGfx (HP)'. If still black: boot 'OpenCore (HP macOS)' and tell Claude."
