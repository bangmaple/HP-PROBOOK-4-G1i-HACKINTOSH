#!/bin/bash
# ac-unplug-20261217/xegfx-core: XeGfx core-bwdiag = installed core-s0ix45 (e5148648) + patch 46 (read-only "bw:" lines
# in debug.xegfx_disp).  No behaviour change, no boot-arg, no config.plist edit.  ONE change per boot.
#   bash      install-xegfx-bwdiag.sh status     read-only: installed core sha, live "bw:" lines (if this core runs)
#   sudo bash install-xegfx-bwdiag.sh core       core-bwdiag e0b97d09 -> /L/E + Aux KC (only over e5148648)
#   sudo bash install-xegfx-bwdiag.sh core-back  core-s0ix45 e5148648 back -> /L/E + Aux KC
#   bash      install-xegfx-bwdiag.sh snap <label>  save the "bw:" lines + time + power source to snap-<label>.txt
# Only the Auxiliary KC is rebuilt; BootKernelExtensions.kc is never touched.  Previous core kept in /var/db/hp-xegfx-bwdiag/.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
LE=/Library/Extensions; DST=$LE/XeGfx.kext
AUX=/Library/KernelCollections/AuxiliaryKernelExtensions.kc
SAVE=/var/db/hp-xegfx-bwdiag
NEW=$(sed -n 's/^\([0-9a-f]\{64\}\)  core-bwdiag\/XeGfx.kext\/Contents\/MacOS\/XeGfx$/\1/p' "$HERE/SHA256SUMS")
OLD=e5148648d3d401750b54deba0580d15528b2f5e6e7b6bd1e03043298fb57d3e6
U=$HOME; [ -n "${SUDO_USER:-}" ] && U=$(eval echo "~$SUDO_USER")
OLD_STAGED=$U/hackintosh/usb/xegfx-s0ix-20261216/core-s0ix45/XeGfx.kext
need_root() { [ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }; }
sha() { [ -f "$1" ] && shasum -a 256 "$1" | cut -c1-64 || echo absent; }
rebuild_aux() {
  rm -f /private/tmp/AuxKC.new
  kmutil create -n aux --volume-root / --allow-missing-kdk \
    -B /System/Library/KernelCollections/BootKernelExtensions.kc \
    -S /System/Library/KernelCollections/SystemKernelExtensions.kc \
    --repository /Library/Extensions -A /private/tmp/AuxKC.new -z
  ditto --noextattr /private/tmp/AuxKC.new "$AUX"
  echo "Aux KC rebuilt: $(stat -f %z "$AUX") bytes"
}
swap_core() {  # $1 = kext dir, $2 = expected sha
  [ "$(sha "$1/Contents/MacOS/XeGfx")" = "$2" ] || { echo "source $1 is not $2" >&2; exit 1; }
  cur=$(sha $DST/Contents/MacOS/XeGfx)
  case "$cur" in "$OLD"|"$NEW") ;; *) echo "installed core is $cur, not core-s0ix45 / core-bwdiag: refusing (another core change is installed)" >&2; exit 1;; esac
  mkdir -p "$SAVE"
  [ -d "$SAVE/XeGfx-${cur:0:8}.kext" ] || ditto --noextattr "$DST" "$SAVE/XeGfx-${cur:0:8}.kext"
  rm -rf "$DST"; ditto --noextattr "$1" "$DST"; chown -R root:wheel "$DST"; chmod -R go-w "$DST"
  rebuild_aux
  [ "$(sha $DST/Contents/MacOS/XeGfx)" = "$2" ] || { echo "installed core has the wrong sha256" >&2; exit 1; }
  echo "core ${2:0:8} installed (previous saved in $SAVE). Reboot."
}
case "${1:-status}" in
status)
  echo "installed core: $(sha $DST/Contents/MacOS/XeGfx | cut -c1-8)  (core-bwdiag ${NEW:0:8}, core-s0ix45 ${OLD:0:8})"
  sysctl -n debug.xegfx_disp 2>/dev/null | grep '^bw:' || echo "no bw: lines (core-bwdiag not running yet)" ;;
snap)
  f="$HERE/snap-${2:-$(date +%H%M%S)}.txt"
  { date '+%F %T'; pmset -g batt | head -1; sysctl -n debug.xegfx_disp | grep '^bw:'; } > "$f"; cat "$f" ;;
core) need_root; (cd "$HERE" && shasum -a 256 -c SHA256SUMS --quiet) || { echo "SHA256SUMS mismatch" >&2; exit 1; }
  swap_core "$HERE/core-bwdiag/XeGfx.kext" "$NEW" ;;
core-back) need_root
  src="$SAVE/XeGfx-${OLD:0:8}.kext"; [ -d "$src" ] || src="$OLD_STAGED"
  swap_core "$src" "$OLD" ;;
*) sed -n 2,8p "$0"; exit 1 ;;
esac
