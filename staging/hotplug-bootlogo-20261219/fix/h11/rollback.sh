#!/bin/bash
# Puts back the XeGfxDisplay (f0703188, H10) and XeGfxAccel (5308a517, x15b) that install.sh saved.  sudo bash rollback.sh, then reboot.
set -euo pipefail
LE=/Library/Extensions; SAVE=/var/db/hp-hotplug-bootlogo-h11
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }
SD=$SAVE/XeGfxDisplay-f0703188.kext; SA=$SAVE/XeGfxAccel-5308a517.kext
[ -d "$SD" ] && [ -d "$SA" ] || { echo "nothing saved in $SAVE" >&2; exit 1; }
[ "$(shasum -a 256 "$SD/Contents/MacOS/XeGfxDisplay" | cut -c1-8)" = f0703188 ] || { echo "saved display is not f0703188" >&2; exit 1; }
[ "$(shasum -a 256 "$SA/Contents/MacOS/XeGfxAccel" | cut -c1-8)" = 5308a517 ] || { echo "saved accel is not 5308a517" >&2; exit 1; }
for k in XeGfxDisplay XeGfxAccel; do
  rm -rf $LE/$k.kext; ditto --noextattr "$SAVE/$k-$([ $k = XeGfxDisplay ] && echo f0703188 || echo 5308a517).kext" $LE/$k.kext
  chown -R root:wheel $LE/$k.kext; chmod -R go-w $LE/$k.kext
done
rm -f /private/tmp/AuxKC.new
kmutil create -n aux --volume-root / --allow-missing-kdk -B /System/Library/KernelCollections/BootKernelExtensions.kc \
  -S /System/Library/KernelCollections/SystemKernelExtensions.kc --repository /Library/Extensions -A /private/tmp/AuxKC.new -z
INS=$(kmutil inspect -a x86_64 -A /private/tmp/AuxKC.new 2>/dev/null) || { echo "cannot inspect new Aux KC; old KC kept" >&2; exit 1; }
for want in 'org.watchthelight.XeGfx	0.0.52' 'org.voodoo.driver.VoodooHDA	3.7.5d1'; do
  printf '%s\n' "$INS" | grep -qF "$want" || { echo "new Aux KC lacks [$want]; old KC kept" >&2; exit 1; }
done
ditto --noextattr /private/tmp/AuxKC.new /Library/KernelCollections/AuxiliaryKernelExtensions.kc; echo "rolled back to H10 display + x15b accel. Reboot."
