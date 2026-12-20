#!/bin/bash
# gpu-warn-20261220: XeGfxAccel 0.1.28 (X15b, accelwarn-20261220) over the installed 0.1.26 (X14, 9675c8b5). 0.1.27 (8941e0a5) panicked: refused.
#   bash status | sudo bash install | sudo bash rollback   (install.sh / rollback.sh are thin wrappers)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
AU=$HOME/hackintosh/usb/ac-unplug-distort-20261220
LE=/Library/Extensions
AUX=/Library/KernelCollections/AuxiliaryKernelExtensions.kc
SAVE=/var/db/hp-xegfx-ui-smooth   # same backup folder as the X12/X13 installers
ACC_X13=9675c8b5279d0f71a1cc73161045503cf8124ab673b3898ab108e3e6ffaba340   # 0.1.26 X14 (installed)
BROKEN=8941e0a5
BROKEN_FULL=8941e0a58c9147171c4b3f49cd4f874eefb4cc720381480d427ec848b1d4a78c
ACC_X14=$(sed -n 's/^\([0-9a-f]\{64\}\)  accel-x15b\/XeGfxAccel.kext\/Contents\/MacOS\/XeGfxAccel$/\1/p' "$HERE/SHA256SUMS")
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
  echo "XeGfxAccel on disk $(sha $LE/XeGfxAccel.kext/Contents/MacOS/XeGfxAccel | cut -c1-16)  (${ACC_X13:0:8} = 0.1.26 X14, ${ACC_X14:0:8} = 0.1.28 X15b)"
  kextstat 2>/dev/null | grep -E 'org.watchthelight.XeGfxAccel ' | awk '{print "loaded:", $6, $7}' || true
 ;;
install)
  need_root; check_sums
  [ "$(sha $LE/XeGfxAccel.kext/Contents/MacOS/XeGfxAccel | cut -c1-8)" = "$BROKEN" ] && { echo "installed 0.1.27 (8941e0a5) is BROKEN (panics at WindowServer start): run rollback.sh first" >&2; exit 1; }
  [ -n "$ACC_X14" ] || { echo "accel-x15b not in SHA256SUMS" >&2; exit 1; }
  put "$HERE/accel-x15b/XeGfxAccel.kext" "$ACC_X14" "$ACC_X13"
  rebuild_aux
  echo "XeGfxAccel 0.1.28 installed (sha $(sha $LE/XeGfxAccel.kext/Contents/MacOS/XeGfxAccel | cut -c1-8)). Reboot; then: bash $0 status" ;;
rollback|back)
  need_root
  src="$SAVE/XeGfxAccel-${ACC_X13:0:8}.kext"; [ -d "$src" ] || src="$AU/accel-x14/XeGfxAccel.kext"
  put "$src" "$ACC_X13" "$ACC_X14" "$ACC_X13" "$BROKEN_FULL"
  rebuild_aux
  echo "XeGfxAccel 0.1.26 back. Reboot." ;;
*) echo "usage: $0 status|install|rollback" >&2; exit 2 ;;
esac
