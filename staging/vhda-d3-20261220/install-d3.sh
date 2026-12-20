#!/bin/bash
# VoodooHDA 3.7.5d2 -> 3.7.5d3 (late-probe no longer guesses cad 2 on the first ticks: no boot-time "TIMEOUT cad=2").
#   sudo bash install-d3.sh install    then reboot
#   sudo bash install-d3.sh rollback   restores VoodooHDA d2 + the previous Aux KC from the backup, then reboot
# Only VoodooHDA.kext changes; the other kexts are only CHECKED (must be the installed core19/H11 set). BootKC/SystemKC untouched.
# The new Aux KC replaces the live one only if kmutil inspect shows XeGfx (0.0.53|0.0.54|0.0.55), XeGfxDisplay 0.7.13,
# XeGfxAccel 0.1.29 and VoodooHDA 3.7.5d3.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
LE=/Library/Extensions; AUX=/Library/KernelCollections/AuxiliaryKernelExtensions.kc; BK=/var/db/hp-vhda-d3-20261220
K=$LE/VoodooHDA.kext; KB=$K/Contents/MacOS/VoodooHDA; NEW=$HERE/kext/VoodooHDA.kext
sha() { [ -f "$1" ] && shasum -a 256 "$1" | cut -c1-64 || echo absent; }
WANTSHA=$(awk '/MacOS\/VoodooHDA$/{print $1}' "$HERE/SHA256SUMS")
OLD=fc1a1d246b97b44b196df2044a64c371f17af72fa20de0ea9283918d6bc9fc8e   # 3.7.5d2 (vhda-pm)
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }
put() { rm -rf "$K"; ditto --noextattr "$1" "$K"; chown -R root:wheel "$K"; chmod -R go-w "$K"; }
case "${1:-}" in
install)
  [ "$(sha "$NEW/Contents/MacOS/VoodooHDA")" = "$WANTSHA" ] || { echo "staged kext sha mismatch: nothing done" >&2; exit 1; }
  case "$(sw_vers -buildVersion)" in 25G*) ;; *) echo "macOS build $(sw_vers -buildVersion) not 25G*: nothing done" >&2; exit 1;; esac
  [ -f "$AUX" ] || { echo "no Aux KC at $AUX: nothing done" >&2; exit 1; }
  CUR=$(sha "$KB"); [ "$CUR" = "$OLD" ] || [ "$CUR" = "$WANTSHA" ] || { echo "installed VoodooHDA ${CUR:0:8} is neither d2 (fc1a1d24) nor the staged d3: nothing done" >&2; exit 1; }
  xv=$(plutil -extract CFBundleVersion raw "$LE/XeGfx.kext/Contents/Info.plist")
  case "$xv" in 0.0.53|0.0.54|0.0.55) ;; *) echo "installed XeGfx is $xv, expected 0.0.53/54/55: nothing done" >&2; exit 1;; esac
  [ "$(plutil -extract CFBundleVersion raw "$LE/XeGfxDisplay.kext/Contents/Info.plist")" = 0.7.13 ] || { echo "XeGfxDisplay not 0.7.13: nothing done" >&2; exit 1; }
  [ "$(plutil -extract CFBundleVersion raw "$LE/XeGfxAccel.kext/Contents/Info.plist")" = 0.1.29 ] || { echo "XeGfxAccel not 0.1.29: nothing done" >&2; exit 1; }
  [ -e "$BK/AuxiliaryKernelExtensions.kc" ] || { mkdir -p "$BK"; ditto --noextattr "$AUX" "$BK/AuxiliaryKernelExtensions.kc"; ditto --noextattr "$K" "$BK/VoodooHDA.kext"; }
  echo "backup: $BK"
  put "$NEW"; echo "put VoodooHDA 3.7.5d3 (${WANTSHA:0:8})" ;;
rollback)
  [ -e "$BK/AuxiliaryKernelExtensions.kc" ] || { echo "no backup in $BK" >&2; exit 1; }
  put "$BK/VoodooHDA.kext"; ditto --noextattr "$BK/AuxiliaryKernelExtensions.kc" "$AUX"; echo "rolled back VoodooHDA + Aux KC. Reboot."; exit 0 ;;
*) sed -n 2,4p "$0"; exit 2 ;;
esac
rm -f /private/tmp/AuxKC.d3
kmutil create -n aux --volume-root / --allow-missing-kdk -B /System/Library/KernelCollections/BootKernelExtensions.kc \
  -S /System/Library/KernelCollections/SystemKernelExtensions.kc --repository "$LE" -A /private/tmp/AuxKC.d3 -z
INS=$(kmutil inspect -a x86_64 -A /private/tmp/AuxKC.d3 2>/dev/null) || { echo "cannot inspect new Aux KC; live KC kept. Undo: sudo bash $0 rollback" >&2; exit 1; }
printf '%s\n' "$INS" | grep -Eq $'^org\\.watchthelight\\.XeGfx\t0\\.0\\.5[345]\t' || { echo "new Aux KC lacks XeGfx 0.0.53/54/55; live KC kept. Undo: sudo bash $0 rollback" >&2; exit 1; }
for w in 'org.watchthelight.XeGfxDisplay	0.7.13' 'org.watchthelight.XeGfxAccel	0.1.29' 'org.voodoo.driver.VoodooHDA	3.7.5d3'; do
  printf '%s\n' "$INS" | grep -qF "$w" || { echo "new Aux KC lacks [$w]; live KC kept. Undo: sudo bash $0 rollback" >&2; exit 1; }; done
ditto --noextattr /private/tmp/AuxKC.d3 "$AUX"
echo "Aux KC installed with VoodooHDA 3.7.5d3. Reboot, then: kextstat | grep -i voodoohda ; log show --last 3m --predicate 'eventMessage CONTAINS \"TIMEOUT cad=\"' (expect none)"
