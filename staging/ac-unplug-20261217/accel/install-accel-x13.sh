#!/bin/bash
# install-accel-x13.sh: XeGfxAccel 0.1.25 (X13: never scan out an unfinished composite) over the installed 0.1.24 (ui-smooth X12).
#   bash      install-accel-x13.sh status    installed accel, X13 counters, mark-wait counters (no sudo)
#   sudo bash install-accel-x13.sh install   0.1.24 -> 0.1.25, rebuild Aux KC, reboot.  X13 is ON by default (bound 1000 ms)
#   sudo bash install-accel-x13.sh off|on    runtime A/B: debug.xegfxaccel_x13_ms=0 (old: arm after mark_ms) / 1000
#   sudo bash install-accel-x13.sh back      put 0.1.24 (57d9411e) back, rebuild Aux KC, reboot
# Boot-time kill switch without reinstalling: boot-arg xegfxx13=0 (or xegfxx13=<250..2000> for another bound).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
UI=$HOME/hackintosh/usb/ui-smooth-20261216
[ -d "$UI" ] || UI=/Users/bangmaple/hackintosh/usb/ui-smooth-20261216
LE=/Library/Extensions
AUX=/Library/KernelCollections/AuxiliaryKernelExtensions.kc
SAVE=/var/db/hp-xegfx-ui-smooth
ACC_X12=57d9411e3111f077e2a7a03fcc970b8289cb7f0be4696a01b20afd220fe83794   # 0.1.24 (installed 12-16)
ACC_X13=$(sed -n 's/^\([0-9a-f]\{64\}\)  accel-x13\/XeGfxAccel.kext\/Contents\/MacOS\/XeGfxAccel$/\1/p' "$HERE/SHA256SUMS")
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
  echo "XeGfxAccel on disk $(sha $LE/XeGfxAccel.kext/Contents/MacOS/XeGfxAccel | cut -c1-16)  (${ACC_X12:0:8} = 0.1.24, ${ACC_X13:0:8} = 0.1.25 X13)"
  kextstat 2>/dev/null | grep -E 'org.watchthelight.XeGfxAccel ' | awk '{print "loaded:", $6, $7}' || true
  sysctl -n debug.xegfxaccel_x13 2>/dev/null || echo "debug.xegfxaccel_x13 absent (0.1.25 not loaded)"
  for k in mark_ms mark_timeouts late late_cleared defer_forced defer_dropped boosts; do echo "iop_xe_$k = $(sysctl -n debug.xegfxaccel_iop_xe_$k 2>/dev/null)"; done
  sysctl -n debug.xegfxaccel_x11 2>/dev/null | cut -c1-160 || true ;;
install)
  need_root; check_sums
  [ -n "$ACC_X13" ] || { echo "accel-x13 not in SHA256SUMS" >&2; exit 1; }
  put "$HERE/accel-x13/XeGfxAccel.kext" "$ACC_X13" "$ACC_X12" "$ACC_X13"
  rebuild_aux
  echo "XeGfxAccel 0.1.25 installed (sha $(sha $LE/XeGfxAccel.kext/Contents/MacOS/XeGfxAccel | cut -c1-8)). Reboot; then: bash $0 status" ;;
on|off)
  need_root
  sysctl -n debug.xegfxaccel_x13 >/dev/null 2>&1 || { echo "0.1.25 is not loaded" >&2; exit 1; }
  sysctl debug.xegfxaccel_x13_ms=$([ "$1" = on ] && echo 1000 || echo 0); sysctl -n debug.xegfxaccel_x13 ;;
back)
  need_root
  src="$SAVE/XeGfxAccel-${ACC_X12:0:8}.kext"; [ -d "$src" ] || src="$UI/accel-x12/XeGfxAccel.kext"
  put "$src" "$ACC_X12" "$ACC_X13" "$ACC_X12"
  rebuild_aux
  echo "XeGfxAccel 0.1.24 back. Remove boot-arg xegfxx13 if you added it. Reboot." ;;
*) echo "usage: $0 status|install|on|off|back" >&2; exit 2 ;;
esac
