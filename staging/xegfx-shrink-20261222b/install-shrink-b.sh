#!/bin/bash
# XeGfx 0.0.57 "xegfx-shrink-20261222b" (0.0.56 + skip BOs restored within 120 s: no evict/refault churn).
#   sudo bash install-shrink-b.sh install    then reboot
#   sudo bash install-shrink-b.sh rollback   restores XeGfx 0.0.56 + the Aux KC taken just before 0.0.57, then reboot
# Only XeGfx.kext changes. XeGfxDisplay 0.7.13, XeGfxAccel 0.1.31 and VoodooHDA 3.7.5d6 are only CHECKED.
# BootKC/SystemKC untouched. The new Aux KC replaces the live one only if kmutil inspect shows XeGfx 0.0.57,
# XeGfxDisplay 0.7.13, XeGfxAccel 0.1.31 and VoodooHDA 3.7.5d6.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
LE=/Library/Extensions; AUX=/Library/KernelCollections/AuxiliaryKernelExtensions.kc; BK=/var/db/hp-xegfx-shrink-20261222b
K=$LE/XeGfx.kext; KB=$K/Contents/MacOS/XeGfx; NEW=$HERE/kext/XeGfx.kext
sha() { [ -f "$1" ] && shasum -a 256 "$1" | cut -c1-64 || echo absent; }
WANTSHA=$(awk '/MacOS\/XeGfx$/{print $1}' "$HERE/SHA256SUMS")
WANTPL=$(awk '/XeGfx.kext\/Contents\/Info.plist$/{print $1}' "$HERE/SHA256SUMS")
OLD=6a29c3b2147f887f10cfd7a6d5e4e504f92f0e6e210a8aa4bfa16be397c038ac   # XeGfx 0.0.56 (xegfx-shrink-20261222)
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }
put() { rm -rf "$K"; ditto --noextattr "$1" "$K"; chown -R root:wheel "$K"; chmod -R go-w "$K"; }
case "${1:-}" in
install)
  [ "$(sha "$NEW/Contents/MacOS/XeGfx")" = "$WANTSHA" ] && [ "$(sha "$NEW/Contents/Info.plist")" = "$WANTPL" ] \
    || { echo "staged kext sha mismatch: nothing done" >&2; exit 1; }
  case "$(sw_vers -buildVersion)" in 25G*) ;; *) echo "macOS build $(sw_vers -buildVersion) not 25G*: nothing done" >&2; exit 1;; esac
  [ -f "$AUX" ] || { echo "no Aux KC at $AUX: nothing done" >&2; exit 1; }
  CUR=$(sha "$KB"); [ "$CUR" = "$OLD" ] || [ "$CUR" = "$WANTSHA" ] \
    || { echo "installed XeGfx ${CUR:0:8} is neither 0.0.56 (6a29c3b2) nor the staged 0.0.57: nothing done" >&2; exit 1; }
  [ "$(plutil -extract CFBundleVersion raw "$LE/XeGfxDisplay.kext/Contents/Info.plist")" = 0.7.13 ] || { echo "XeGfxDisplay not 0.7.13: nothing done" >&2; exit 1; }
  av=$(plutil -extract CFBundleVersion raw "$LE/XeGfxAccel.kext/Contents/Info.plist"); [ "$av" = 0.1.31 ] || { echo "XeGfxAccel is $av, expected 0.1.31: nothing done" >&2; exit 1; }
  hv=$(plutil -extract CFBundleVersion raw "$LE/VoodooHDA.kext/Contents/Info.plist"); [ "$hv" = 3.7.5d6 ] || { echo "VoodooHDA is $hv, expected 3.7.5d6: nothing done" >&2; exit 1; }
  if [ ! -e "$BK/AuxiliaryKernelExtensions.kc" ]; then
    [ "$CUR" = "$OLD" ] || { echo "no backup in $BK and the installed XeGfx is not 0.0.56: nothing done" >&2; exit 1; }
    mkdir -p "$BK"; ditto --noextattr "$AUX" "$BK/AuxiliaryKernelExtensions.kc"; ditto --noextattr "$K" "$BK/XeGfx.kext"
  fi
  echo "backup: $BK (XeGfx 0.0.56 + Aux KC)"
  put "$NEW"; echo "put XeGfx 0.0.57 (${WANTSHA:0:8})" ;;
rollback)
  [ -e "$BK/AuxiliaryKernelExtensions.kc" ] && [ -e "$BK/XeGfx.kext" ] || { echo "no backup in $BK" >&2; exit 1; }
  [ "$(sha "$BK/XeGfx.kext/Contents/MacOS/XeGfx")" = "$OLD" ] || { echo "backup XeGfx is not 0.0.56: nothing done" >&2; exit 1; }
  put "$BK/XeGfx.kext"; ditto --noextattr "$BK/AuxiliaryKernelExtensions.kc" "$AUX"; echo "rolled back XeGfx 0.0.56 + Aux KC. Reboot."; exit 0 ;;
*) sed -n 2,4p "$0"; exit 2 ;;
esac
rm -f /private/tmp/AuxKC.shrinkb
kmutil create -n aux --volume-root / --allow-missing-kdk -B /System/Library/KernelCollections/BootKernelExtensions.kc \
  -S /System/Library/KernelCollections/SystemKernelExtensions.kc --repository "$LE" -A /private/tmp/AuxKC.shrinkb -z
INS=$(kmutil inspect -a x86_64 -A /private/tmp/AuxKC.shrinkb 2>/dev/null) || { echo "cannot inspect new Aux KC; live KC kept. Undo: sudo bash $0 rollback" >&2; exit 1; }
for w in 'org.watchthelight.XeGfx	0.0.57	' 'org.watchthelight.XeGfxAccel	0.1.31	' 'org.watchthelight.XeGfxDisplay	0.7.13' 'org.voodoo.driver.VoodooHDA	3.7.5d6'; do
  printf '%s\n' "$INS" | grep -qF "$w" || { echo "new Aux KC lacks [$w]; live KC kept. Undo: sudo bash $0 rollback" >&2; exit 1; }; done
ditto --noextattr /private/tmp/AuxKC.shrinkb "$AUX"
echo "Aux KC installed with XeGfx 0.0.57 (xegfx-shrink-20261222b). Reboot. Rollback: sudo bash $HERE/install-shrink-b.sh rollback"
