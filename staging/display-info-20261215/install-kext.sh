#!/bin/bash
# Step 2 (needs a reboot): XeGfxDisplay 0.5.1 "PI1" = installed 0.5 (sha f231e044, rebuilt bit-identical from
# src/NvGfx/kexts/XeGfxDisplay) + an opt-in gate that makes the driver report the panel's EDID size (301x188 mm
# instead of a hard-coded 340x220) and flag its native raster (mode 1 = 1920x1200@60 native+default, mode 3 = @40
# native). Info-only: no timing/scanout change. Gate: NVRAM xegfx-disp-panelinfo=1 (absent/0 = old behaviour).
#
#   sudo bash install-kext.sh            # back up the installed XeGfxDisplay, install PI1, rebuild Aux KC, set gate
#   sudo bash install-kext.sh --gate-off # fastest rollback: delete the gate (reboot); kext behaves exactly as 0.5
#   sudo bash install-kext.sh --restore  # put the backed-up 0.5 kext back, rebuild Aux KC, delete the gate
# Only the Auxiliary KC is rebuilt; BootKernelExtensions.kc is never touched.
set -euo pipefail
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }
HERE="$(cd "$(dirname "$0")" && pwd)"
SAVE=/var/db/display-info-20261215
DST=/Library/Extensions/XeGfxDisplay.kext
AUX=/Library/KernelCollections/AuxiliaryKernelExtensions.kc
WANT=aca207b0a309304e686631ea63625abd46e42e0f0bc0ec3d008f470cd8fa29ac
OLD=f231e04419b22dccc23a9322dded0b9ab9effad3d4e351340658bf76500ae88c

rebuild_aux() {
  rm -f /private/tmp/AuxKC.new
  kmutil create -n aux --volume-root / --allow-missing-kdk \
    -B /System/Library/KernelCollections/BootKernelExtensions.kc \
    -S /System/Library/KernelCollections/SystemKernelExtensions.kc \
    --repository /Library/Extensions -A /private/tmp/AuxKC.new -z
  ditto --noextattr /private/tmp/AuxKC.new "$AUX"
  echo "Aux KC rebuilt: $(stat -f %z "$AUX") bytes"
}

case "${1:-}" in
  --gate-off)
    nvram -d xegfx-disp-panelinfo 2>/dev/null || true
    echo "Gate deleted. Reboot: XeGfxDisplay reports the old 340x220 mm / no native flag again."
    exit 0 ;;
  --restore)
    [ -f "$SAVE/XeGfxDisplay.kext/Contents/MacOS/XeGfxDisplay" ] || { echo "no backup in $SAVE" >&2; exit 1; }
    nvram -d xegfx-disp-panelinfo 2>/dev/null || true
    rm -rf "$DST"; ditto --noextattr "$SAVE/XeGfxDisplay.kext" "$DST"
    chown -R root:wheel "$DST"; chmod -R 755 "$DST"
    rebuild_aux
    echo "Restored $(shasum -a 256 "$DST/Contents/MacOS/XeGfxDisplay" | cut -c1-16). Reboot."
    exit 0 ;;
esac

have=$(shasum -a 256 "$HERE/XeGfxDisplay.kext/Contents/MacOS/XeGfxDisplay" | cut -d' ' -f1)
[ "$have" = "$WANT" ] || { echo "staged binary sha256 $have != $WANT" >&2; exit 1; }
cur=$(shasum -a 256 "$DST/Contents/MacOS/XeGfxDisplay" | cut -d' ' -f1)
[ "$cur" = "$OLD" ] || [ "$cur" = "$WANT" ] || { echo "installed XeGfxDisplay is $cur, not the expected 0.5 ($OLD); stop" >&2; exit 1; }

mkdir -p "$SAVE"
if [ ! -d "$SAVE/XeGfxDisplay.kext" ] && [ "$cur" = "$OLD" ]; then
  ditto --noextattr "$DST" "$SAVE/XeGfxDisplay.kext"; echo "backup: $SAVE/XeGfxDisplay.kext"
fi
rm -rf "$DST"; ditto --noextattr "$HERE/XeGfxDisplay.kext" "$DST"
chown -R root:wheel "$DST"; chmod -R 755 "$DST"
codesign --verify --strict "$DST" || { codesign -f -s - "$DST"; codesign --verify --strict "$DST"; }
rebuild_aux
nvram xegfx-disp-panelinfo=%01%00%00%00
echo "NVRAM xegfx-disp-panelinfo=1 set"
echo "Reboot (same 'OpenCore XeGfx (HP)' entry), then: bash $HERE/verify.sh"
echo "Rollback: sudo bash $0 --gate-off (reboot)  or  sudo bash $0 --restore (reboot)"
