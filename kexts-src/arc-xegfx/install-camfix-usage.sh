#!/bin/bash
# sudo bash install-camfix-usage.sh [--restore]
# Webcam still black after install-camfix.sh: Photo Booth gets frames, but CoreImage refuses its render destination
#   "-[CIRenderDestination initWithMTLTexture:commandBuffer:] texture usage must include MTLTextureUsageShaderWrite"
#   -> "The destination is nil".
# CVMetalTextureCache textures are created with MTLTextureUsageUnknown (0) = "any usage" on Apple drivers, but
# Honor's XeMTLDriver reported Unknown as ShaderRead (1). tools/cam/patch_xemtl_usage.py makes -[XeMTLTexture usage]
# answer ShaderRead|ShaderWrite|RenderTarget (7) for Unknown (one immediate at 0x32a2c: movl $1 -> movl $7,%eax).
# Applied on top of the installed (422-patched) driver. Backup: /var/db/hp-xegfx-honor/XeMTLDriver.pre-usage.
# NOTE: re-running install-camfix.sh re-patches from Honor's original and drops this fix - run this script again after.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; B=/var/db/hp-xegfx-honor
X=/Library/GPUBundles/XeMTLDriver.bundle/Contents/MacOS/XeMTLDriver
STAGED="$HERE/camfix/XeMTLDriver.usage"; PATCHER="$HERE/../../tools/cam/patch_xemtl_usage.py"
BASE_SHA=eeeeeed70f7bb016b10d2e9dea8ec606fa995968f3c6ebb6f95d18cb97a5fd08     # installed 422-patched driver
STAGED_SHA=d7b6dcaa20380407212f72d3520aabc50a13b53eb26198853d4b01f43dc41b5b   # = BASE + usage patch, ad-hoc signed
[ "$(id -u)" = 0 ] || { echo "run with sudo"; exit 1; }
sha() { shasum -a256 "$1" | cut -d' ' -f1; }

if [ "${1:-}" = --restore ]; then
  [ -f $B/XeMTLDriver.pre-usage ] || { echo "no backup $B/XeMTLDriver.pre-usage - nothing to restore"; exit 1; }
  install -o root -g wheel -m 755 $B/XeMTLDriver.pre-usage $X
  echo "restored XeMTLDriver $(sha $X | cut -c1-12) from $B/XeMTLDriver.pre-usage - quit and relaunch camera apps (or log out/in)"
  exit 0
fi

cur=$(sha $X)
if [ "$cur" = "$STAGED_SHA" ]; then echo "already installed ($STAGED_SHA)"; exit 0; fi
mkdir -p $B; [ -f $B/XeMTLDriver.pre-usage ] || cp -p $X $B/XeMTLDriver.pre-usage
T=$(mktemp /private/tmp/XeMTLDriver.usage.XXXXXX)
trap 'rm -f "$T"' EXIT
if [ "$cur" = "$BASE_SHA" ] && [ -f "$STAGED" ] && [ "$(sha "$STAGED")" = "$STAGED_SHA" ]; then
  cp "$STAGED" "$T"; echo "using the tested staged binary"
else
  echo "installed XeMTLDriver is $(echo $cur | cut -c1-12) (not the tested base) - patching it in place"
  python3 -I "$PATCHER" $X "$T" || { echo "patcher refused this binary - nothing installed"; exit 1; }
  codesign -f -s - "$T" 2>/dev/null
fi
codesign -v "$T" || { echo "signature check failed - nothing installed"; exit 1; }
install -o root -g wheel -m 755 "$T" $X
echo "installed XeMTLDriver $(sha $X | cut -c1-12): MTLTextureUsageUnknown now reported as 0x7"
echo "Quit and relaunch Photo Booth/FaceTime (each process loads the driver at start; log out/in to cover everything)."
echo "Rollback: sudo bash $0 --restore"
