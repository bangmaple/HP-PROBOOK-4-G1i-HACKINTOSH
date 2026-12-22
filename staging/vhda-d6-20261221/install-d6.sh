#!/bin/bash
# VoodooHDA 3.7.5d6 (d5 + NaN-safe internal-speaker stage: one inf/NaN client sample poisoned the d4 high-pass/limiter state
# and the speaker stayed silent until coreaudiod restarted).  sudo bash install-d6.sh install   then reboot
#   sudo bash install-d6.sh rollback   restores the previous VoodooHDA (d5) + the previous Aux KC (taken just before d6), then reboot
# Only VoodooHDA.kext changes; the other kexts are only CHECKED (must be the installed core19/H11 set). BootKC/SystemKC untouched.
# The new Aux KC replaces the live one only if kmutil inspect shows XeGfx (0.0.53|0.0.54|0.0.55), XeGfxDisplay 0.7.13,
# XeGfxAccel 0.1.31 and VoodooHDA 3.7.5d6.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
LE=/Library/Extensions; AUX=/Library/KernelCollections/AuxiliaryKernelExtensions.kc; BK=/var/db/hp-vhda-d6-20261221
K=$LE/VoodooHDA.kext; KB=$K/Contents/MacOS/VoodooHDA; NEW=$HERE/kext/VoodooHDA.kext
sha() { [ -f "$1" ] && shasum -a 256 "$1" | cut -c1-64 || echo absent; }
WANTSHA=$(awk '/MacOS\/VoodooHDA$/{print $1}' "$HERE/SHA256SUMS")
OLD=49c8ccc6aaea45d816f6272a23ee4851428b8038319bd23b63398a751965b8f1   # 3.7.5d5
OLD3=$OLD
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }
put() { rm -rf "$K"; ditto --noextattr "$1" "$K"; chown -R root:wheel "$K"; chmod -R go-w "$K"; }
case "${1:-}" in
install)
  [ "$(sha "$NEW/Contents/MacOS/VoodooHDA")" = "$WANTSHA" ] || { echo "staged kext sha mismatch: nothing done" >&2; exit 1; }
  case "$(sw_vers -buildVersion)" in 25G*) ;; *) echo "macOS build $(sw_vers -buildVersion) not 25G*: nothing done" >&2; exit 1;; esac
  [ -f "$AUX" ] || { echo "no Aux KC at $AUX: nothing done" >&2; exit 1; }
  CUR=$(sha "$KB"); [ "$CUR" = "$OLD" ] || [ "$CUR" = "$OLD3" ] || [ "$CUR" = "$WANTSHA" ] || { echo "installed VoodooHDA ${CUR:0:8} is neither d5 (49c8ccc6) nor the staged d6: nothing done" >&2; exit 1; }
  xv=$(plutil -extract CFBundleVersion raw "$LE/XeGfx.kext/Contents/Info.plist")
  case "$xv" in 0.0.53|0.0.54|0.0.55) ;; *) echo "installed XeGfx is $xv, expected 0.0.53/54/55: nothing done" >&2; exit 1;; esac
  [ "$(plutil -extract CFBundleVersion raw "$LE/XeGfxDisplay.kext/Contents/Info.plist")" = 0.7.13 ] || { echo "XeGfxDisplay not 0.7.13: nothing done" >&2; exit 1; }
  av=$(plutil -extract CFBundleVersion raw "$LE/XeGfxAccel.kext/Contents/Info.plist"); case "$av" in 0.1.31) ;; *) echo "XeGfxAccel is $av, expected 0.1.31: nothing done" >&2; exit 1;; esac
  [ -e "$BK/AuxiliaryKernelExtensions.kc" ] || { mkdir -p "$BK"; ditto --noextattr "$AUX" "$BK/AuxiliaryKernelExtensions.kc"; ditto --noextattr "$K" "$BK/VoodooHDA.kext"; }
  echo "backup: $BK"
  put "$NEW"; echo "put VoodooHDA 3.7.5d6 (${WANTSHA:0:8})" ;;
rollback)
  [ -e "$BK/AuxiliaryKernelExtensions.kc" ] || { echo "no backup in $BK" >&2; exit 1; }
  put "$BK/VoodooHDA.kext"; ditto --noextattr "$BK/AuxiliaryKernelExtensions.kc" "$AUX"; echo "rolled back VoodooHDA + Aux KC. Reboot."; exit 0 ;;
*) sed -n 2,4p "$0"; exit 2 ;;
esac
rm -f /private/tmp/AuxKC.d6
kmutil create -n aux --volume-root / --allow-missing-kdk -B /System/Library/KernelCollections/BootKernelExtensions.kc \
  -S /System/Library/KernelCollections/SystemKernelExtensions.kc --repository "$LE" -A /private/tmp/AuxKC.d6 -z
INS=$(kmutil inspect -a x86_64 -A /private/tmp/AuxKC.d6 2>/dev/null) || { echo "cannot inspect new Aux KC; live KC kept. Undo: sudo bash $0 rollback" >&2; exit 1; }
printf '%s\n' "$INS" | grep -Eq $'^org\\.watchthelight\\.XeGfx\t0\\.0\\.5[345]\t' || { echo "new Aux KC lacks XeGfx 0.0.53/54/55; live KC kept. Undo: sudo bash $0 rollback" >&2; exit 1; }
printf '%s\n' "$INS" | grep -Eq $'^org\\.watchthelight\\.XeGfxAccel\t0\\.1\\.31\t' || { echo "new Aux KC lacks XeGfxAccel 0.1.31; live KC kept. Undo: sudo bash $0 rollback" >&2; exit 1; }
for w in 'org.watchthelight.XeGfxDisplay	0.7.13' 'org.voodoo.driver.VoodooHDA	3.7.5d6'; do
  printf '%s\n' "$INS" | grep -qF "$w" || { echo "new Aux KC lacks [$w]; live KC kept. Undo: sudo bash $0 rollback" >&2; exit 1; }; done
ditto --noextattr /private/tmp/AuxKC.d6 "$AUX"
echo "Aux KC installed with VoodooHDA 3.7.5d6. Reboot. Rollback: sudo bash install-d6.sh rollback"
