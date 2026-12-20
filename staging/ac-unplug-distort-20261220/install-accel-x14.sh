#!/bin/bash
# install-accel-x14.sh: XeGfxAccel 0.1.26 (X14: short GPU waits keep the frame's mark; the flip's page-off runs after its
#   composite wait) over the installed 0.1.25 (X13, 399a4ca5).
#   bash      install-accel-x14.sh status    installed accel, X13 counters, page-off counters (no sudo)
#   sudo bash install-accel-x14.sh install   0.1.25 -> 0.1.26, rebuild Aux KC, then reboot
#   sudo bash install-accel-x14.sh back      put 0.1.25 (399a4ca5) back, rebuild Aux KC, then reboot
# X14 has no separate switch: it uses X13's bound (xegfxx13 boot-arg / debug.xegfxaccel_x13_ms; 0 = mark_ms 200 ms).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
AU=$HOME/hackintosh/usb/ac-unplug-20261217/accel
[ -d "$AU" ] || AU=/Users/bangmaple/hackintosh/usb/ac-unplug-20261217/accel
LE=/Library/Extensions
AUX=/Library/KernelCollections/AuxiliaryKernelExtensions.kc
SAVE=/var/db/hp-xegfx-ui-smooth   # same backup folder as the X12/X13 installers
ACC_X13=399a4ca58167cb8183275e2ec859c7b30ce08eb808fa2cc53245369cea7302e4   # 0.1.25 (installed 12-17)
ACC_X14=$(sed -n 's/^\([0-9a-f]\{64\}\)  accel-x14\/XeGfxAccel.kext\/Contents\/MacOS\/XeGfxAccel$/\1/p' "$HERE/SHA256SUMS")
need_root() { [ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }; }
sha() { [ -f "$1" ] && shasum -a 256 "$1" | cut -c1-64 || echo absent; }
check_sums() { (cd "$HERE" && shasum -a 256 -c SHA256SUMS --quiet) || { echo "SHA256SUMS mismatch: staged files changed" >&2; exit 1; }; }
rebuild_aux() {
  rm -f /private/tmp/AuxKC.new
  kmutil create -n aux --volume-root / --allow-missing-kdk \
    -B /System/Library/KernelCollections/BootKernelExtensions.kc \
    -S /System/Library/KernelCollections/SystemKernelExtensions.kc \
    --repository /Library/Extensions -A /private/tmp/AuxKC.new -z
  ditto --noextattr /private/tmp/AuxKC.new "$AUX"
  echo "Aux KC rebuilt: $(stat -f %z "$AUX") bytes"
}
put() {   # put <staged kext> <want sha> <allowed current sha...>
  local src=$1 want=$2; shift 2
  local dst="$LE/XeGfxAccel.kext" cur ok=0
  [ "$(sha "$src/Contents/MacOS/XeGfxAccel")" = "$want" ] || { echo "$src is not ${want:0:16}" >&2; exit 1; }
  cur=$(sha "$dst/Contents/MacOS/XeGfxAccel")
  for a in "$@"; do [ "$cur" = "$a" ] && ok=1; done
  [ $ok = 1 ] || { echo "installed XeGfxAccel is ${cur:0:16}, not one this step expects; stop" >&2; exit 1; }
  mkdir -p "$SAVE"
  [ -d "$SAVE/XeGfxAccel-${cur:0:8}.kext" ] || { ditto --noextattr "$dst" "$SAVE/XeGfxAccel-${cur:0:8}.kext"; echo "saved XeGfxAccel ${cur:0:8} to $SAVE"; }
  rm -rf "$dst"; ditto --noextattr "$src" "$dst"; chown -R root:wheel "$dst"; chmod -R go-w "$dst"
  codesign --verify "$dst"
}
case "${1:-status}" in
status)
  echo "XeGfxAccel on disk $(sha $LE/XeGfxAccel.kext/Contents/MacOS/XeGfxAccel | cut -c1-16)  (${ACC_X13:0:8} = 0.1.25 X13, ${ACC_X14:0:8} = 0.1.26 X14)"
  kextstat 2>/dev/null | grep -E 'org.watchthelight.XeGfxAccel ' | awk '{print "loaded:", $6, $7}' || true
  sysctl -n debug.xegfxaccel_x13 2>/dev/null || true
  sysctl -n debug.nvaccel_iop_xe_po 2>/dev/null | head -1 || true ;;
install)
  need_root; check_sums
  [ -n "$ACC_X14" ] || { echo "accel-x14 not in SHA256SUMS" >&2; exit 1; }
  put "$HERE/accel-x14/XeGfxAccel.kext" "$ACC_X14" "$ACC_X13" "$ACC_X14"
  rebuild_aux
  echo "XeGfxAccel 0.1.26 installed (sha $(sha $LE/XeGfxAccel.kext/Contents/MacOS/XeGfxAccel | cut -c1-8)). Reboot; then: bash $0 status" ;;
back)
  need_root
  src="$SAVE/XeGfxAccel-${ACC_X13:0:8}.kext"; [ -d "$src" ] || src="$AU/accel-x13/XeGfxAccel.kext"
  put "$src" "$ACC_X13" "$ACC_X14" "$ACC_X13"
  rebuild_aux
  echo "XeGfxAccel 0.1.25 back. Reboot." ;;
*) echo "usage: $0 status|install|back" >&2; exit 2 ;;
esac
