#!/bin/bash
# Puts back whichever XeGfxDisplay install.sh saved (1749be44 H8, 55557794 H7, ae8238c8 H6, fc95fe7f H5b, 1567da1b H5, be51df8a H3, 045d1a06 H2, 462a5eab H1 or a2df8e78).  sudo bash rollback.sh [1567da1b|be51df8a|045d1a06|462a5eab|a2df8e78], then reboot.
set -euo pipefail
LE=/Library/Extensions; SAVE=/var/db/hp-hotplug-bootlogo-h10; BIN=Contents/MacOS/XeGfxDisplay
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }
W=${1:-}; [ -z "$W" ] && for c in 3b1a7786 1749be44 55557794 ae8238c8 fc95fe7f 1567da1b be51df8a 045d1a06 462a5eab a2df8e78; do [ -d "$SAVE/XeGfxDisplay-$c.kext" ] && { W=$c; break; }; done
S="$SAVE/XeGfxDisplay-$W.kext"; [ -n "$W" ] && [ -d "$S" ] || { echo "nothing saved in $SAVE" >&2; exit 1; }
[ "$(shasum -a 256 "$S/$BIN" | cut -c1-8)" = "$W" ] || { echo "saved kext is not $W" >&2; exit 1; }
rm -rf $LE/XeGfxDisplay.kext; ditto --noextattr "$S" $LE/XeGfxDisplay.kext
chown -R root:wheel $LE/XeGfxDisplay.kext; chmod -R go-w $LE/XeGfxDisplay.kext
rm -f /private/tmp/AuxKC.new
kmutil create -n aux --volume-root / --allow-missing-kdk -B /System/Library/KernelCollections/BootKernelExtensions.kc \
  -S /System/Library/KernelCollections/SystemKernelExtensions.kc --repository /Library/Extensions -A /private/tmp/AuxKC.new -z
ditto --noextattr /private/tmp/AuxKC.new /Library/KernelCollections/AuxiliaryKernelExtensions.kc; echo "rolled back to $W. Reboot."
