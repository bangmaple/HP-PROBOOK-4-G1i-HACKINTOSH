#!/bin/bash
# XeGfx 0.0.64 "xegfx-next2-20261223" (0.0.63 + RCU grace periods that wait with interrupts on).
#   sudo bash install.sh install    then reboot   (accepts installed XeGfx 0.0.61 or 0.0.63)
#   sudo bash install.sh rollback   restores the XeGfx + Aux KC that were there before 0.0.64, then reboot
# Only XeGfx.kext changes. XeGfxDisplay 0.7.13, XeGfxAccel 0.1.31 and VoodooHDA 3.7.5d6 are only CHECKED.
# BootKC/SystemKC untouched. The new Aux KC replaces the live one only if kmutil inspect shows all four versions.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
LE=/Library/Extensions; AUX=/Library/KernelCollections/AuxiliaryKernelExtensions.kc; BK=/var/db/hp-xegfx-next2-20261223
TMPKC=/private/tmp/AuxKC.xgnext2
K=$LE/XeGfx.kext; KB=$K/Contents/MacOS/XeGfx; NEW=$HERE/kext/XeGfx.kext
sha() { [ -f "$1" ] && shasum -a 256 "$1" | cut -c1-64 || echo absent; }
WANTSHA=$(awk '/MacOS\/XeGfx$/{print $1}' "$HERE/SHA256SUMS")
WANTPL=$(awk '/XeGfx.kext\/Contents\/Info.plist$/{print $1}' "$HERE/SHA256SUMS")
ver() { case "$1" in   # known versions this kit may replace or restore
  901718fd57c9d3db3f481884a16a4afb52223b8b382b62b97af268c2c41ec2b5) echo 0.0.61 ;;
  f078af9ea58f720d55d657745740fe2f5d77c27635c519e673e1fb1d7ce7d890) echo 0.0.63 ;;
  *) echo unknown ;; esac; }
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }
die() { echo "$*" >&2; exit 1; }
put() { rm -rf "$K"; ditto --noextattr "$1" "$K"; chown -R root:wheel "$K"; chmod -R go-w "$K"; }
kcver() { kmutil inspect -a x86_64 -A "$1" 2>/dev/null | awk '$1=="org.watchthelight.XeGfx"{print $2}'; }
case "${1:-}" in
install)
  [ "$(sha "$NEW/Contents/MacOS/XeGfx")" = "$WANTSHA" ] && [ "$(sha "$NEW/Contents/Info.plist")" = "$WANTPL" ] || die "staged kext sha mismatch: nothing done"
  case "$(sw_vers -buildVersion)" in 25G*) ;; *) die "macOS build $(sw_vers -buildVersion) not 25G*: nothing done" ;; esac
  [ -f "$AUX" ] || die "no Aux KC at $AUX: nothing done"
  CUR=$(sha "$KB"); CV=$(ver "$CUR")
  [ "$CV" != unknown ] || [ "$CUR" = "$WANTSHA" ] || die "installed XeGfx ${CUR:0:8} is not 0.0.61 (901718fd), 0.0.63 (f078af9e) or the staged 0.0.64: nothing done"
  for p in XeGfxDisplay:0.7.13 XeGfxAccel:0.1.31 VoodooHDA:3.7.5d6; do
    v=$(plutil -extract CFBundleVersion raw "$LE/${p%%:*}.kext/Contents/Info.plist") || v=missing
    [ "$v" = "${p#*:}" ] || die "${p%%:*} is $v, expected ${p#*:}: nothing done"; done
  if [ "$CUR" = "$WANTSHA" ]; then
    [ "$(ver "$(sha "$BK/XeGfx.kext/Contents/MacOS/XeGfx")")" != unknown ] && [ -f "$BK/AuxiliaryKernelExtensions.kc" ] || die "0.0.64 is already installed and there is no usable backup in $BK: nothing done"
  else
    # kext on disk and live Aux KC must be the same version, or the backup would mix two versions
    LV=$(kcver "$AUX") || LV=""; [ "$LV" = "$CV" ] || die "XeGfx on disk is $CV but the live Aux KC has '${LV:-none}': finish or roll back the earlier install first. Nothing done"
    rm -rf "$BK.new"; mkdir -p "$BK.new"
    ditto --noextattr "$K" "$BK.new/XeGfx.kext"; ditto --noextattr "$AUX" "$BK.new/AuxiliaryKernelExtensions.kc"
    cmp -s "$AUX" "$BK.new/AuxiliaryKernelExtensions.kc" && [ "$(sha "$BK.new/XeGfx.kext/Contents/MacOS/XeGfx")" = "$CUR" ] || die "backup copy differs: nothing done"
    [ ! -e "$BK" ] || mv "$BK" "$BK.before-$(date +%Y%m%d%H%M%S)"
    mv "$BK.new" "$BK"
  fi
  echo "backup: $BK (XeGfx $(ver "$(sha "$BK/XeGfx.kext/Contents/MacOS/XeGfx")") + Aux KC)"
  put "$NEW"; echo "put XeGfx 0.0.64 (${WANTSHA:0:8})" ;;
rollback)
  [ -f "$BK/AuxiliaryKernelExtensions.kc" ] && [ -d "$BK/XeGfx.kext" ] || die "no backup in $BK"
  BV=$(ver "$(sha "$BK/XeGfx.kext/Contents/MacOS/XeGfx")"); [ "$BV" != unknown ] || die "backup XeGfx is neither 0.0.61 nor 0.0.63: nothing done"
  put "$BK/XeGfx.kext"; ditto --noextattr "$BK/AuxiliaryKernelExtensions.kc" "$AUX"; echo "rolled back to XeGfx $BV + its Aux KC. Reboot."; exit 0 ;;
*) sed -n 2,4p "$0"; exit 2 ;;
esac
rm -f "$TMPKC"
kmutil create -n aux --volume-root / --allow-missing-kdk -B /System/Library/KernelCollections/BootKernelExtensions.kc \
  -S /System/Library/KernelCollections/SystemKernelExtensions.kc --repository "$LE" -A "$TMPKC" -z || die "kmutil create failed; live KC kept. Undo: sudo bash $0 rollback"
INS=$(kmutil inspect -a x86_64 -A "$TMPKC" 2>/dev/null) || die "cannot inspect new Aux KC; live KC kept. Undo: sudo bash $0 rollback"
for w in 'org.watchthelight.XeGfx	0.0.64' 'org.watchthelight.XeGfxAccel	0.1.31' 'org.watchthelight.XeGfxDisplay	0.7.13' 'org.voodoo.driver.VoodooHDA	3.7.5d6'; do
  printf '%s\n' "$INS" | grep -qF "$w" || die "new Aux KC lacks [$w]; live KC kept. Undo: sudo bash $0 rollback"; done
ditto --noextattr "$TMPKC" "$AUX"
echo "Aux KC installed with XeGfx 0.0.64 (xegfx-next2-20261223). Reboot. Rollback: sudo bash $HERE/install.sh rollback"
