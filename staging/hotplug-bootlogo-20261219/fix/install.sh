#!/bin/bash
# hotplug-bootlogo-20261219: XeGfxDisplay 0.7.5 H1 (internal panel answers kConnectionEnable/CheckEnable = 1).
#   bash      install.sh status
#   sudo bash install.sh install     refuses unless installed XeGfxDisplay is a2df8e78 (or already the new one)
# Only the Auxiliary KC is rebuilt.  Previous kext kept in /var/db/hp-hotplug-bootlogo/.  Reboot afterwards.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
LE=/Library/Extensions; AUX=/Library/KernelCollections/AuxiliaryKernelExtensions.kc; SAVE=/var/db/hp-hotplug-bootlogo
OLD=a2df8e7857ba20f6e306a14a4d7e6ef880ff84b774bd007b620280ade9c7781c
NEW=$(sed -n 's/^\([0-9a-f]\{64\}\)  display\/XeGfxDisplay.kext\/Contents\/MacOS\/XeGfxDisplay$/\1/p' "$HERE/SHA256SUMS")
BIN=Contents/MacOS/XeGfxDisplay
sha() { [ -f "$1" ] && shasum -a 256 "$1" | cut -c1-64 || echo absent; }
case "${1:-status}" in
status) echo "installed: $(sha $LE/XeGfxDisplay.kext/$BIN | cut -c1-8)  (old ${OLD:0:8}, new ${NEW:0:8})" ;;
install)
  [ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }
  [ -n "$NEW" ] || { echo "no new sha in SHA256SUMS" >&2; exit 1; }
  (cd "$HERE" && shasum -a 256 -c SHA256SUMS --quiet) || { echo "SHA256SUMS mismatch" >&2; exit 1; }
  cur=$(sha $LE/XeGfxDisplay.kext/$BIN)
  [ "$cur" = "$OLD" ] || [ "$cur" = "$NEW" ] || { echo "installed XeGfxDisplay is ${cur:0:8}, not ${OLD:0:8}: refusing" >&2; exit 1; }
  mkdir -p "$SAVE"; [ -d "$SAVE/XeGfxDisplay-${OLD:0:8}.kext" ] || { [ "$cur" = "$OLD" ] && ditto --noextattr $LE/XeGfxDisplay.kext "$SAVE/XeGfxDisplay-${OLD:0:8}.kext"; }
  rm -rf $LE/XeGfxDisplay.kext; ditto --noextattr "$HERE/display/XeGfxDisplay.kext" $LE/XeGfxDisplay.kext
  chown -R root:wheel $LE/XeGfxDisplay.kext; chmod -R go-w $LE/XeGfxDisplay.kext
  rm -f /private/tmp/AuxKC.new
  kmutil create -n aux --volume-root / --allow-missing-kdk -B /System/Library/KernelCollections/BootKernelExtensions.kc \
    -S /System/Library/KernelCollections/SystemKernelExtensions.kc --repository /Library/Extensions -A /private/tmp/AuxKC.new -z
  ditto --noextattr /private/tmp/AuxKC.new "$AUX"; echo "installed ${NEW:0:8}. Reboot. Off switch at runtime: sudo sysctl debug.xegfxdisplay_conn_enable=0" ;;
*) sed -n 2,5p "$0"; exit 1 ;;
esac
