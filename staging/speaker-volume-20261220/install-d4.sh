#!/bin/bash
# VoodooHDA 3.7.5d4 (d3 cad=2 fix + internal-speaker loudness stage: +6 dB, 150 Hz high-pass, -0.5 dBFS peak limiter; speaker only).
#   sudo bash install-d4.sh install    then reboot
#   sudo bash install-d4.sh rollback   restores the previous VoodooHDA (d2 or d3) + the previous Aux KC from the backup, then reboot
# Only VoodooHDA.kext changes; the other kexts are only CHECKED (must be the installed core19/H11 set). BootKC/SystemKC untouched.
# The new Aux KC replaces the live one only if kmutil inspect shows XeGfx (0.0.53|0.0.54|0.0.55), XeGfxDisplay 0.7.13,
# XeGfxAccel 0.1.29 and VoodooHDA 3.7.5d4.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
LE=/Library/Extensions; AUX=/Library/KernelCollections/AuxiliaryKernelExtensions.kc; BK=/var/db/hp-vhda-d4-20261220
K=$LE/VoodooHDA.kext; KB=$K/Contents/MacOS/VoodooHDA; NEW=$HERE/kext/VoodooHDA.kext
sha() { [ -f "$1" ] && shasum -a 256 "$1" | cut -c1-64 || echo absent; }
WANTSHA=$(awk '/MacOS\/VoodooHDA$/{print $1}' "$HERE/SHA256SUMS")
OLD=fc1a1d246b97b44b196df2044a64c371f17af72fa20de0ea9283918d6bc9fc8e   # 3.7.5d2 (vhda-pm)
OLD3=fd033ba3bfb002fdcc1a964d584c5ea03d3de4acba9be1915f61668206caf1d0   # 3.7.5d3 (vhda-d3)
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }
put() { rm -rf "$K"; ditto --noextattr "$1" "$K"; chown -R root:wheel "$K"; chmod -R go-w "$K"; }
case "${1:-}" in
install)
  [ "$(sha "$NEW/Contents/MacOS/VoodooHDA")" = "$WANTSHA" ] || { echo "staged kext sha mismatch: nothing done" >&2; exit 1; }
  case "$(sw_vers -buildVersion)" in 25G*) ;; *) echo "macOS build $(sw_vers -buildVersion) not 25G*: nothing done" >&2; exit 1;; esac
  [ -f "$AUX" ] || { echo "no Aux KC at $AUX: nothing done" >&2; exit 1; }
  CUR=$(sha "$KB"); [ "$CUR" = "$OLD" ] || [ "$CUR" = "$OLD3" ] || [ "$CUR" = "$WANTSHA" ] || { echo "installed VoodooHDA ${CUR:0:8} is neither d2 (fc1a1d24), d3 (fd033ba3) nor the staged d4: nothing done" >&2; exit 1; }
  xv=$(plutil -extract CFBundleVersion raw "$LE/XeGfx.kext/Contents/Info.plist")
  case "$xv" in 0.0.53|0.0.54|0.0.55) ;; *) echo "installed XeGfx is $xv, expected 0.0.53/54/55: nothing done" >&2; exit 1;; esac
  [ "$(plutil -extract CFBundleVersion raw "$LE/XeGfxDisplay.kext/Contents/Info.plist")" = 0.7.13 ] || { echo "XeGfxDisplay not 0.7.13: nothing done" >&2; exit 1; }
  av=$(plutil -extract CFBundleVersion raw "$LE/XeGfxAccel.kext/Contents/Info.plist"); case "$av" in 0.1.29|0.1.30) ;; *) echo "XeGfxAccel is $av, expected 0.1.29/0.1.30: nothing done" >&2; exit 1;; esac
  [ -e "$BK/AuxiliaryKernelExtensions.kc" ] || { mkdir -p "$BK"; ditto --noextattr "$AUX" "$BK/AuxiliaryKernelExtensions.kc"; ditto --noextattr "$K" "$BK/VoodooHDA.kext"; }
  echo "backup: $BK"
  put "$NEW"; echo "put VoodooHDA 3.7.5d4 (${WANTSHA:0:8})" ;;
rollback)
  [ -e "$BK/AuxiliaryKernelExtensions.kc" ] || { echo "no backup in $BK" >&2; exit 1; }
  put "$BK/VoodooHDA.kext"; ditto --noextattr "$BK/AuxiliaryKernelExtensions.kc" "$AUX"; echo "rolled back VoodooHDA + Aux KC. Reboot."; exit 0 ;;
*) sed -n 2,4p "$0"; exit 2 ;;
esac
rm -f /private/tmp/AuxKC.d4
kmutil create -n aux --volume-root / --allow-missing-kdk -B /System/Library/KernelCollections/BootKernelExtensions.kc \
  -S /System/Library/KernelCollections/SystemKernelExtensions.kc --repository "$LE" -A /private/tmp/AuxKC.d4 -z
INS=$(kmutil inspect -a x86_64 -A /private/tmp/AuxKC.d4 2>/dev/null) || { echo "cannot inspect new Aux KC; live KC kept. Undo: sudo bash $0 rollback" >&2; exit 1; }
printf '%s\n' "$INS" | grep -Eq $'^org\\.watchthelight\\.XeGfx\t0\\.0\\.5[345]\t' || { echo "new Aux KC lacks XeGfx 0.0.53/54/55; live KC kept. Undo: sudo bash $0 rollback" >&2; exit 1; }
printf '%s\n' "$INS" | grep -Eq $'^org\\.watchthelight\\.XeGfxAccel\t0\\.1\\.(29|30)\t' || { echo "new Aux KC lacks XeGfxAccel 0.1.29/0.1.30; live KC kept. Undo: sudo bash $0 rollback" >&2; exit 1; }
for w in 'org.watchthelight.XeGfxDisplay	0.7.13' 'org.voodoo.driver.VoodooHDA	3.7.5d4'; do
  printf '%s\n' "$INS" | grep -qF "$w" || { echo "new Aux KC lacks [$w]; live KC kept. Undo: sudo bash $0 rollback" >&2; exit 1; }; done
ditto --noextattr /private/tmp/AuxKC.d4 "$AUX"
echo "Aux KC installed with VoodooHDA 3.7.5d4. Reboot, then play audio at max volume (see README.md listening test). Rollback: sudo bash install-d4.sh rollback"
