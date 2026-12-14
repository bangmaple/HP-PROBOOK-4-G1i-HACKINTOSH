#!/bin/bash
# sudo bash install-camfix.sh [--restore]
# Webcam black in Photo Booth/FaceTime/sandboxed apps: those apps cannot open /dev/dri, so XeMTL had no GPU there.
#  1. /Library/GPUBundles/xemtl/enable-sandbox-xgdr : turns on the App Sandbox 'XGDR' virtual DRM fd path
#     (Fromnowon patches 0012/0013 in our XeGfx/XeGfxAccel, 0014 already in Honor's libdrm).
#  2. libdrm.2.dylib rebuilt (libdrm b97cbde1 + NvGfx macos/xegfx + ArrowWhatever 0032 + Fromnowon 0014 + HP fix):
#     a stale emulated dma-buf fd entry with the same reused pipe number/inode swallowed the new virtual DRM fd's
#     ioctls (anv VM_CREATE -> EINVAL -> "NVK did not come up"). See camfix/libdrm-hp-efd-vfd-collision.patch.
#  3. XeMTLDriver (Honor's binary) patched by tools/cam/patch_xemtl_422.py: MTLPixelFormatGBGR422/BGRG422 (how
#     2vuy/yuvs camera frames are drawn) mapped to Vulkan G8B8G8R8/B8G8R8G8_422 instead of 'unsupported' (nil).
#     --no-422 skips this part.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; G=/Library/GPUBundles/xemtl; B=/var/db/hp-xegfx-honor
X=/Library/GPUBundles/XeMTLDriver.bundle/Contents/MacOS/XeMTLDriver
if [ "${1:-}" = --restore ]; then
  [ -f $B/libdrm.2.dylib ] && install -o root -g wheel -m 755 $B/libdrm.2.dylib $G/libdrm.2.dylib
  [ -f $B/XeMTLDriver ] && install -o root -g wheel -m 755 $B/XeMTLDriver $X
  rm -f $G/enable-sandbox-xgdr; echo "restored Honor libdrm, sandbox path off (log out/in or reboot)"; exit 0
fi
mkdir -p $B; [ -f $B/libdrm.2.dylib ] || cp -p $G/libdrm.2.dylib $B/libdrm.2.dylib
install -o root -g wheel -m 755 "$HERE/camfix/libdrm.2.dylib" $G/libdrm.2.dylib
touch $G/enable-sandbox-xgdr; chmod 644 $G/enable-sandbox-xgdr
if [ "${1:-}" != --no-422 ]; then
  [ -f $B/XeMTLDriver ] || cp -p $X $B/XeMTLDriver; rm -f /private/tmp/XeMTLDriver.422
  if python3 -I "$HERE/../../tools/cam/patch_xemtl_422.py" $B/XeMTLDriver /private/tmp/XeMTLDriver.422 >/dev/null 2>&1 \
     ; then :; fi
  if [ -f /private/tmp/XeMTLDriver.422 ]; then
    codesign -f -s - /private/tmp/XeMTLDriver.422 2>/dev/null
    install -o root -g wheel -m 755 /private/tmp/XeMTLDriver.422 $X; rm -f /private/tmp/XeMTLDriver.422
    echo "XeMTLDriver: 422 YUV texture formats enabled"
  else echo "XeMTLDriver: Honor binary not recognised, 422 patch skipped"; fi
fi
echo "installed: libdrm $(shasum -a256 $G/libdrm.2.dylib | cut -c1-12), $G/enable-sandbox-xgdr"
echo "Reboot (WindowServer and apps load libdrm at start). Rollback: sudo bash $0 --restore"
