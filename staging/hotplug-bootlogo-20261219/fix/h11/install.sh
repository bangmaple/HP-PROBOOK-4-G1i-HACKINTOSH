#!/bin/bash
# hotplug-bootlogo H11: rotated external gets scaled "looks like" sizes.
#   XeGfxDisplay 0.7.13 (accepts scaled rotated desktops, tells accel the logical size)
#   XeGfxAccel   0.1.29 (CPU rotate+scale copy for head 5/6)
#   bash      install.sh status
#   sudo bash install.sh install     refuses unless installed XeGfxDisplay is H10 f0703188 and XeGfxAccel is x15b 5308a517 (or already H11)
# Only the Auxiliary KC is rebuilt, and only put in place if it still has XeGfx 0.0.52 and VoodooHDA 3.7.5d1.
# Previous kexts kept in /var/db/hp-hotplug-bootlogo-h11/.  Reboot afterwards (one change).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
LE=/Library/Extensions; AUX=/Library/KernelCollections/AuxiliaryKernelExtensions.kc; SAVE=/var/db/hp-hotplug-bootlogo-h11
D_OLD=f07031882248cbce292ab72ca310d449319a8e2814c58d639ca3c4465b22572e
A_OLD_PFX=5308a517
DB=Contents/MacOS/XeGfxDisplay; AB=Contents/MacOS/XeGfxAccel
D_NEW=$(sed -n 's/^\([0-9a-f]\{64\}\)  display\/XeGfxDisplay.kext\/Contents\/MacOS\/XeGfxDisplay$/\1/p' "$HERE/SHA256SUMS")
A_NEW=$(sed -n 's/^\([0-9a-f]\{64\}\)  accel\/XeGfxAccel.kext\/Contents\/MacOS\/XeGfxAccel$/\1/p' "$HERE/SHA256SUMS")
sha() { [ -f "$1" ] && shasum -a 256 "$1" | cut -c1-64 || echo absent; }
case "${1:-status}" in
status) echo "XeGfxDisplay installed $(sha $LE/XeGfxDisplay.kext/$DB | cut -c1-8)  (H11 ${D_NEW:0:8}, accepted f0703188)"
        echo "XeGfxAccel   installed $(sha $LE/XeGfxAccel.kext/$AB | cut -c1-8)  (H11 ${A_NEW:0:8}, accepted $A_OLD_PFX)" ;;
install)
  [ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }
  [ -n "$D_NEW" ] && [ -n "$A_NEW" ] || { echo "no new sha in SHA256SUMS" >&2; exit 1; }
  (cd "$HERE" && shasum -a 256 -c SHA256SUMS --quiet) || { echo "SHA256SUMS mismatch" >&2; exit 1; }
  dc=$(sha $LE/XeGfxDisplay.kext/$DB); ac=$(sha $LE/XeGfxAccel.kext/$AB)
  [ "$dc" = "$D_OLD" ] || [ "$dc" = "$D_NEW" ] || { echo "installed XeGfxDisplay is ${dc:0:8}, expected f0703188 (H10) or ${D_NEW:0:8}: refusing" >&2; exit 1; }
  [ "${ac:0:8}" = "$A_OLD_PFX" ] || [ "$ac" = "$A_NEW" ] || { echo "installed XeGfxAccel is ${ac:0:8}, expected $A_OLD_PFX (x15b) or ${A_NEW:0:8}: refusing" >&2; exit 1; }
  mkdir -p "$SAVE"
  [ "$dc" = "$D_NEW" ] || [ -d "$SAVE/XeGfxDisplay-${dc:0:8}.kext" ] || ditto --noextattr $LE/XeGfxDisplay.kext "$SAVE/XeGfxDisplay-${dc:0:8}.kext"
  [ "$ac" = "$A_NEW" ] || [ -d "$SAVE/XeGfxAccel-${ac:0:8}.kext" ] || ditto --noextattr $LE/XeGfxAccel.kext "$SAVE/XeGfxAccel-${ac:0:8}.kext"
  put() { rm -rf "$LE/$1.kext"; ditto --noextattr "$HERE/$2/$1.kext" "$LE/$1.kext"; chown -R root:wheel "$LE/$1.kext"; chmod -R go-w "$LE/$1.kext"; codesign --verify "$LE/$1.kext"; }
  put XeGfxDisplay display; put XeGfxAccel accel
  rm -f /private/tmp/AuxKC.new
  kmutil create -n aux --volume-root / --allow-missing-kdk -B /System/Library/KernelCollections/BootKernelExtensions.kc \
    -S /System/Library/KernelCollections/SystemKernelExtensions.kc --repository /Library/Extensions -A /private/tmp/AuxKC.new -z
  INS=$(kmutil inspect -a x86_64 -A /private/tmp/AuxKC.new 2>/dev/null) || { echo "cannot inspect new Aux KC; old KC kept" >&2; exit 1; }
  for want in 'org.watchthelight.XeGfx	0.0.52' 'org.voodoo.driver.VoodooHDA	3.7.5d1' 'org.watchthelight.XeGfxDisplay	0.7.13' 'org.watchthelight.XeGfxAccel	0.1.29'; do
    printf '%s\n' "$INS" | grep -qF "$want" || { echo "new Aux KC lacks [$want]; old KC kept (kexts in /Library/Extensions are already H11: run rollback.sh)" >&2; exit 1; }
  done
  ditto --noextattr /private/tmp/AuxKC.new "$AUX"
  echo "installed display ${D_NEW:0:8} + accel ${A_NEW:0:8}. Reboot. Runtime off switches: sudo sysctl debug.xegfxdisplay_rot_scaled=0 (then re-rotate), debug.xegfxaccel_x3scale=0" ;;
*) sed -n 2,8p "$0"; exit 1 ;;
esac
