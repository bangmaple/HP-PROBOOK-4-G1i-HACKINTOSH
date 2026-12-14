#!/bin/bash
# Install the XeGfx stack built from source on this Mac (hp-src/: XeGfx core + Accel + Display + IntelFB + AGDC,
# NvGfx 5a19a73f + ArrowWhatever kernel patches + Fromnowon subset, HP panel EDID compiled in) and the HiDPI
# display override (3840x2400 backing = "looks like 1920x1200" at 2x, plus 1680/1600/1440/1280 HiDPI sizes).
# The scaled (3840x2400) desktops need the core's eDP takeover, which only the
# NVRAM xegfx-disp-kms=3 arms; it survives only "OpenCore XeGfx (HP)" boots (OC/OCSAFE delete it).
#
#   sudo bash install-hp-src.sh            # install (Honor kexts saved once to /var/db/hp-xegfx-honor)
#   sudo bash install-hp-src.sh --restore  # put Honor's kexts back, remove the override
# Only the Auxiliary KC is rebuilt; BootKernelExtensions.kc is never touched.
set -euo pipefail
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC="$HERE/hp-src"
SAVE=/var/db/hp-xegfx-honor
KEXTS="XeGfx XeGfxAccel XeGfxDisplay XeGfxIntelFB XeGfxAGDC"
AUX=/Library/KernelCollections/AuxiliaryKernelExtensions.kc
OVR=/Library/Displays/Contents/Resources/Overrides/DisplayVendorID-dae

rebuild_aux() {
  rm -f /private/tmp/AuxKC.new
  kmutil create -n aux --volume-root / --allow-missing-kdk \
    -B /System/Library/KernelCollections/BootKernelExtensions.kc \
    -S /System/Library/KernelCollections/SystemKernelExtensions.kc \
    --repository /Library/Extensions -A /private/tmp/AuxKC.new -z
  ditto --noextattr /private/tmp/AuxKC.new "$AUX"
  echo "Aux KC rebuilt: $(stat -f %z "$AUX") bytes"
}

if [ "${1:-}" = "--restore" ]; then
  [ -d "$SAVE/XeGfx.kext" ] || { echo "no saved Honor kexts in $SAVE" >&2; exit 1; }
  for k in $KEXTS; do
    rm -rf "/Library/Extensions/$k.kext"
    ditto --noextattr "$SAVE/$k.kext" "/Library/Extensions/$k.kext"
    chown -R root:wheel "/Library/Extensions/$k.kext"
  done
  rm -f "$OVR/DisplayProductID-148d"
  nvram -d 7C436110-AB2A-4BBB-A880-FE41995C9F82:xegfx-disp-kms 2>/dev/null || true
  nvram -d 7C436110-AB2A-4BBB-A880-FE41995C9F82:xegfx-disp-bootmode 2>/dev/null || true
  rebuild_aux
  echo "Restored Honor's XeGfx kexts and removed the HiDPI override. Reboot."
  exit 0
fi

for k in $KEXTS; do
  [ -f "$SRC/$k.kext/Contents/MacOS/$k" ] || { echo "missing $SRC/$k.kext" >&2; exit 1; }
done

# 1. save Honor's kexts once (never overwrite an existing backup with our own build)
if [ ! -d "$SAVE/XeGfx.kext" ]; then
  mkdir -p "$SAVE"
  for k in $KEXTS; do ditto --noextattr "/Library/Extensions/$k.kext" "$SAVE/$k.kext"; done
  echo "Honor kexts saved to $SAVE"
fi

# 2. install ours
for k in $KEXTS; do
  rm -rf "/Library/Extensions/$k.kext"
  ditto --noextattr "$SRC/$k.kext" "/Library/Extensions/$k.kext"
  chown -R root:wheel "/Library/Extensions/$k.kext"; chmod -R 755 "/Library/Extensions/$k.kext"
  codesign -f -s - "/Library/Extensions/$k.kext" 2>/dev/null
  codesign --verify --strict "/Library/Extensions/$k.kext"
  echo "installed $k"
done

# 3. HiDPI override for the CMN 0x148d panel (vendor 0x0dae)
mkdir -p "$OVR"
cp "$HERE/hidpi/DisplayProductID-148d" "$OVR/DisplayProductID-148d"
chown root:wheel "$OVR/DisplayProductID-148d"; chmod 644 "$OVR/DisplayProductID-148d"
plutil -lint "$OVR/DisplayProductID-148d"
defaults write /Library/Preferences/com.apple.windowserver.plist DisplayResolutionEnabled -bool true   # HiDPI modes on a non-Retina panel

# 4. arm the eDP takeover (K2/K3: plane scaler -> 3840x2400 scaled desktops). Only the XeGfx boot entry keeps it;
#    booting "OpenCore (HP macOS)" or SAFE deletes it again (= rollback). Toggle later with hidpi-4k.sh on|off.
nvram 7C436110-AB2A-4BBB-A880-FE41995C9F82:xegfx-disp-kms=%03%00%00%00
echo "NVRAM xegfx-disp-kms=3 set"

rebuild_aux
echo
echo "Done. Reboot into 'OpenCore XeGfx (HP)' (the GOP entry clears the 4K switch),"
echo "then System Settings > Displays > pick the 1920x1200 'looks like' size."
echo "Rollback: boot 'OpenCore (HP macOS)' and run: sudo bash $0 --restore"
