#!/bin/bash
# One Aux KC rebuild for: XeGfx core19 0.0.53 (DMC) + XeGfxDisplay 0.7.13 / XeGfxAccel 0.1.29 (H11) + VoodooHDA 3.7.5d2 (idle PM, off by default).
#   sudo bash install-all.sh install    then reboot
#   sudo bash install-all.sh rollback   restores the 4 kexts + previous Aux KC from the backup, then reboot
# BootKernelExtensions.kc untouched. New Aux KC replaces the live one only if kmutil inspect shows all 4 new versions.
set -euo pipefail
U=/Users/bangmaple/hackintosh/usb
LE=/Library/Extensions; AUX=/Library/KernelCollections/AuxiliaryKernelExtensions.kc; BK=/var/db/hp-install-all-20261220
sha() { [ -f "$1" ] && shasum -a 256 "$1" | cut -c1-64 || echo absent; }
pfx() { sha "$1" | cut -c1-8; }
# name|staged kext dir|binary|expected installed prefix|staged prefix
ITEMS=(
 "XeGfx|$U/display-power-20261220/core19/XeGfx.kext|XeGfx|0c2dcfcb|6e6b31a6"
 "XeGfxDisplay|$U/hotplug-bootlogo-20261219/fix/h11/display/XeGfxDisplay.kext|XeGfxDisplay|f0703188|41c3437b"
 "XeGfxAccel|$U/hotplug-bootlogo-20261219/fix/h11/accel/XeGfxAccel.kext|XeGfxAccel|5308a517|28be179c"
 "VoodooHDA|$U/vhda-pm-20261220/kext/VoodooHDA.kext|VoodooHDA|40d9dfa6|fc1a1d24"
)
WANT=('org.watchthelight.XeGfx	0.0.53' 'org.watchthelight.XeGfxDisplay	0.7.13' 'org.watchthelight.XeGfxAccel	0.1.29' 'org.voodoo.driver.VoodooHDA	3.7.5d2')
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }
put() { rm -rf "$LE/$1.kext"; ditto --noextattr "$2" "$LE/$1.kext"; chown -R root:wheel "$LE/$1.kext"; chmod -R go-w "$LE/$1.kext"; }
case "${1:-}" in
install)
  for it in "${ITEMS[@]}"; do IFS='|' read -r n src bin old new <<<"$it"
    s=$(pfx "$src/Contents/MacOS/$bin"); [ "$s" = "$new" ] || { echo "staged $n is $s, expected $new: nothing done" >&2; exit 1; }
    c=$(pfx "$LE/$n.kext/Contents/MacOS/$bin"); [ "$c" = "$old" ] || [ "$c" = "$new" ] || { echo "installed $n is $c, expected $old: nothing done" >&2; exit 1; }
  done
  [ -e "$BK/AuxiliaryKernelExtensions.kc" ] || { mkdir -p "$BK"; ditto --noextattr "$AUX" "$BK/AuxiliaryKernelExtensions.kc"
    for it in "${ITEMS[@]}"; do IFS='|' read -r n src bin old new <<<"$it"; ditto --noextattr "$LE/$n.kext" "$BK/$n.kext"; done; }
  echo "backup: $BK"
  for it in "${ITEMS[@]}"; do IFS='|' read -r n src bin old new <<<"$it"; put "$n" "$src"; echo "put $n $new"; done ;;
rollback)
  [ -e "$BK/AuxiliaryKernelExtensions.kc" ] || { echo "no backup in $BK" >&2; exit 1; }
  for it in "${ITEMS[@]}"; do IFS='|' read -r n src bin old new <<<"$it"; put "$n" "$BK/$n.kext"; done
  ditto --noextattr "$BK/AuxiliaryKernelExtensions.kc" "$AUX"; echo "rolled back kexts + Aux KC. Reboot."; exit 0 ;;
*) sed -n 2,5p "$0"; exit 2 ;;
esac
rm -f /private/tmp/AuxKC.all
kmutil create -n aux --volume-root / --allow-missing-kdk -B /System/Library/KernelCollections/BootKernelExtensions.kc \
  -S /System/Library/KernelCollections/SystemKernelExtensions.kc --repository "$LE" -A /private/tmp/AuxKC.all -z
INS=$(kmutil inspect -a x86_64 -A /private/tmp/AuxKC.all 2>/dev/null) || { echo "cannot inspect new Aux KC; live KC kept. Undo kexts: sudo bash $0 rollback" >&2; exit 1; }
for w in "${WANT[@]}"; do printf '%s\n' "$INS" | grep -qF "$w" || { echo "new Aux KC lacks [$w]; live KC kept. Undo kexts: sudo bash $0 rollback" >&2; exit 1; }; done
ditto --noextattr /private/tmp/AuxKC.all "$AUX"
echo "Aux KC installed with core19 + H11 + VoodooHDA d2. Reboot."
echo "Emergency switches: sudo nvram xegfx-disp-nodmc=1 (DMC off); sudo sysctl debug.xegfxaccel_x3scale=0; VoodooHDA PM is off unless debug.vhda_pm.enable=1"
