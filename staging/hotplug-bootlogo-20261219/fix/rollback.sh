#!/bin/bash
# Puts XeGfxDisplay 0.7.5 a2df8e78 back (from /var/db/hp-hotplug-bootlogo).  sudo bash rollback.sh, then reboot.
set -euo pipefail
LE=/Library/Extensions; SAVE=/var/db/hp-hotplug-bootlogo; BIN=Contents/MacOS/XeGfxDisplay
OLD=a2df8e7857ba20f6e306a14a4d7e6ef880ff84b774bd007b620280ade9c7781c
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }
S="$SAVE/XeGfxDisplay-${OLD:0:8}.kext"
[ "$(shasum -a 256 "$S/$BIN" 2>/dev/null | cut -c1-64)" = "$OLD" ] || { echo "no saved a2df8e78 in $SAVE" >&2; exit 1; }
rm -rf $LE/XeGfxDisplay.kext; ditto --noextattr "$S" $LE/XeGfxDisplay.kext
chown -R root:wheel $LE/XeGfxDisplay.kext; chmod -R go-w $LE/XeGfxDisplay.kext
rm -f /private/tmp/AuxKC.new
kmutil create -n aux --volume-root / --allow-missing-kdk -B /System/Library/KernelCollections/BootKernelExtensions.kc \
  -S /System/Library/KernelCollections/SystemKernelExtensions.kc --repository /Library/Extensions -A /private/tmp/AuxKC.new -z
ditto --noextattr /private/tmp/AuxKC.new /Library/KernelCollections/AuxiliaryKernelExtensions.kc; echo "rolled back to ${OLD:0:8}. Reboot."
