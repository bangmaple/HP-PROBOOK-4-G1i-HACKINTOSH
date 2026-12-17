#!/bin/bash
# text-glitch-20261215: half-drawn / stale text (System Information while scrolling, Power pane) on XeMTLDriver d7b6dcaa.
#   sudo bash install-didmodify.sh            install the patched XeMTLDriver (then REBOOT; logging out does not restart WindowServer here)
#   sudo bash install-didmodify.sh --restore  put back the driver that was installed before (then reboot)
#        bash install-didmodify.sh --status   which driver is installed, and whether WindowServer still drops didModifyData
# Changes one file: /Library/GPUBundles/XeMTLDriver.bundle/Contents/MacOS/XeMTLDriver. Backup: /var/db/hp-xegfx-honor/XeMTLDriver.pre-didmodify
# Patch: tools/patch_xemtl_didmodify.py (A: client-storage stand-in pool skipped; B: -[XeMTLTexture didModifyData] re-copies the
# texture's stand-in from the caller's bytes). See README.md.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
X=/Library/GPUBundles/XeMTLDriver.bundle/Contents/MacOS/XeMTLDriver
B=/var/db/hp-xegfx-honor; BK=$B/XeMTLDriver.pre-didmodify
STAGED="$HERE/bundle/XeMTLDriver.bundle/Contents/MacOS/XeMTLDriver"; PATCHER="$HERE/tools/patch_xemtl_didmodify.py"
BASE_SHA=d7b6dcaa20380407212f72d3520aabc50a13b53eb26198853d4b01f43dc41b5b     # installed today: Honor + 422 + usage patches
STAGED_SHA=11f3e8b31ed057e37b25b20835a406013239bb79d2b98407e2dc7ce670b4c051   # BASE + this patch, ad-hoc signed (flat-file signing)
sha() { shasum -a256 "$1" | cut -d' ' -f1; }

status() {
  local cur; cur=$(sha $X)
  case $cur in
    $STAGED_SHA) echo "installed: PATCHED ($(echo $cur | cut -c1-12), didModifyData fix)";;
    $BASE_SHA)   echo "installed: original d7b6dcaa (no fix)";;
    *)           echo "installed: $(echo $cur | cut -c1-12) (neither the base nor this fix)";;
  esac
  [ -f $BK ] && echo "backup:    $BK ($(sha $BK | cut -c1-12))" || echo "backup:    none yet"
  echo "WindowServer pid $(pgrep -x WindowServer || echo -) started $(ps -o lstart= -p "$(pgrep -x WindowServer | head -1)" 2>/dev/null || echo -)"
  local n; n=$(grep -a -c 'SPI-STUB -\[XeMTLTexture didModifyData\]' /private/tmp/xemtl.log 2>/dev/null || true)
  echo "xemtl.log 'SPI-STUB -[XeMTLTexture didModifyData]' lines this boot: ${n:-0} (the fixed driver handles it and logs none)"
}

case "${1:-}" in
--status) status; exit 0;;
--restore)
  [ "$(id -u)" = 0 ] || { echo "run with sudo"; exit 1; }
  [ -f $BK ] || { echo "no backup $BK - nothing to restore"; exit 1; }
  codesign -v $BK || { echo "backup signature check failed - not restoring"; exit 1; }
  install -o root -g wheel -m 755 $BK $X
  echo "restored XeMTLDriver $(sha $X | cut -c1-12) from $BK"
  echo "Now REBOOT (WindowServer keeps the old driver until it restarts; logging out does not restart it on this machine)."
  exit 0;;
"") ;;
*) sed -n 2,7p "$0"; exit 2;;
esac

[ "$(id -u)" = 0 ] || { echo "run with sudo"; exit 1; }
cur=$(sha $X)
if [ "$cur" = "$STAGED_SHA" ]; then echo "already installed ($STAGED_SHA)"; status; exit 0; fi
mkdir -p $B; [ -f $BK ] || cp -p $X $BK
T=$(mktemp -d /private/tmp/xemtl-didmodify.XXXXXX); trap 'rm -rf "$T"' EXIT
if [ "$cur" = "$BASE_SHA" ] && [ "$(sha "$STAGED")" = "$STAGED_SHA" ]; then
  cp "$STAGED" "$T/XeMTLDriver"; echo "using the tested staged binary"
else
  echo "installed XeMTLDriver is $(echo $cur | cut -c1-12), not the tested base d7b6dcaa - patching it in place"
  python3 -I "$PATCHER" $X "$T/XeMTLDriver" || { echo "patcher refused this binary - nothing installed"; exit 1; }
  codesign -f -s - "$T/XeMTLDriver" 2>/dev/null
fi
codesign -v "$T/XeMTLDriver" || { echo "signature check failed - nothing installed"; exit 1; }
install -o root -g wheel -m 755 "$T/XeMTLDriver" $X
echo "installed XeMTLDriver $(sha $X | cut -c1-12) (backup of the previous one: $BK)"
echo "Now REBOOT into OCXE. Logging out is NOT enough here: WindowServer stayed the same process across log-out/in today."
echo "Rollback: sudo bash $0 --restore, then reboot. If WindowServer will not come up: boot 'OpenCore' or 'OCSAFE' (XeGfx dormant),"
echo "          run the --restore line in Terminal, reboot into OCXE."
echo "NEVER create /private/tmp/xemtl-no-rohost with this driver: it would make WindowServer write into read-only client memory and crash."
