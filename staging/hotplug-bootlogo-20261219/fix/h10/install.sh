#!/bin/bash
# hotplug-bootlogo H10 (rotated external lists scaled desktops that match a monitor raster, so it gets a Default mode).
#   bash      install.sh status
#   sudo bash install.sh install     refuses unless installed XeGfxDisplay is 3b1a7786 (H9), ae8238c8 (H6), fc95fe7f (H5b), 1567da1b (H5), be51df8a (H3), 045d1a06 (H2), 462a5eab (H1), a2df8e78 or already H10
# Only the Auxiliary KC is rebuilt.  Previous kext kept in /var/db/hp-hotplug-bootlogo-h10/.  Reboot afterwards.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
LE=/Library/Extensions; AUX=/Library/KernelCollections/AuxiliaryKernelExtensions.kc; SAVE=/var/db/hp-hotplug-bootlogo-h10
H9=3b1a77860a63b878963ecdfd6b668268b0c804abbc500628bca46100f1882387; H8=1749be448b5aecd9d10a45c977b785e3cabe0ef797ab79c39ba72acb01a9afa1; H7=55557794bd52feaa3969179be1b9562b017d231640f3c9fb0c00c04eca7945d3; H6=ae8238c8e3a1b02cd3e2fbfa2115865dc1ef995034c09c0c8f2229b28e182cdb; OLD=a2df8e7857ba20f6e306a14a4d7e6ef880ff84b774bd007b620280ade9c7781c; H5b=fc95fe7fadc3e4492bfb6512a6bcf2fc29932b73f4e4679215c6ca40b889e585; H1=462a5eabb610c379c2f508a76bf843917e6e0b6cbfcacd8b9adfbaf6e23e2c75; H5=1567da1b9bf1bbfc3f7f2209ce9647a62db0b4810373f1c52cbfddec0d120699; H3=be51df8ae9e4322d53e755633b5bcd94451770d1d83139510ce144652441b572; H2=045d1a06e83a15de91bc1c4f03a308f1bb045659f0eceb514e7a8fe347d19966
NEW=$(sed -n 's/^\([0-9a-f]\{64\}\)  display\/XeGfxDisplay.kext\/Contents\/MacOS\/XeGfxDisplay$/\1/p' "$HERE/SHA256SUMS")
BIN=Contents/MacOS/XeGfxDisplay
sha() { [ -f "$1" ] && shasum -a 256 "$1" | cut -c1-64 || echo absent; }
case "${1:-status}" in
status) echo "installed: $(sha $LE/XeGfxDisplay.kext/$BIN | cut -c1-8)  (H10 ${NEW:0:8}; accepted: 3b1a7786, 1749be44, 55557794, ae8238c8, fc95fe7f, 1567da1b, 462a5eab, a2df8e78, 045d1a06, be51df8a)" ;;
install)
  [ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }
  [ -n "$NEW" ] || { echo "no new sha in SHA256SUMS" >&2; exit 1; }
  (cd "$HERE" && shasum -a 256 -c SHA256SUMS --quiet) || { echo "SHA256SUMS mismatch" >&2; exit 1; }
  cur=$(sha $LE/XeGfxDisplay.kext/$BIN)
  [ "$cur" = "$OLD" ] || [ "$cur" = "$H1" ] || [ "$cur" = "$H2" ] || [ "$cur" = "$H3" ] || [ "$cur" = "$H5" ] || [ "$cur" = "$H5b" ] || [ "$cur" = "$H6" ] || [ "$cur" = "$H7" ] || [ "$cur" = "$H8" ] || [ "$cur" = "$H9" ] || [ "$cur" = "$NEW" ] || { echo "installed XeGfxDisplay is ${cur:0:8}, not H9 ${NEW:0:8}: (expected 1749be44, 55557794, ae8238c8, fc95fe7f, 1567da1b, 462a5eab, a2df8e78, 045d1a06 or be51df8a): refusing" >&2; exit 1; }
  mkdir -p "$SAVE"; [ -d "$SAVE/XeGfxDisplay-${cur:0:8}.kext" ] || { [ "$cur" != "$NEW" ] && ditto --noextattr $LE/XeGfxDisplay.kext "$SAVE/XeGfxDisplay-${cur:0:8}.kext"; }
  rm -rf $LE/XeGfxDisplay.kext; ditto --noextattr "$HERE/display/XeGfxDisplay.kext" $LE/XeGfxDisplay.kext
  chown -R root:wheel $LE/XeGfxDisplay.kext; chmod -R go-w $LE/XeGfxDisplay.kext
  rm -f /private/tmp/AuxKC.new
  kmutil create -n aux --volume-root / --allow-missing-kdk -B /System/Library/KernelCollections/BootKernelExtensions.kc \
    -S /System/Library/KernelCollections/SystemKernelExtensions.kc --repository /Library/Extensions -A /private/tmp/AuxKC.new -z
  ditto --noextattr /private/tmp/AuxKC.new "$AUX"; echo "installed ${NEW:0:8}. Reboot. Off switch at runtime: sudo sysctl debug.xegfxdisplay_rot_rasters=0 (then re-rotate)" ;;
*) sed -n 2,5p "$0"; exit 1 ;;
esac
