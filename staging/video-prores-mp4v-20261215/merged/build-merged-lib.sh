#!/bin/sh
# SPDX-License-Identifier: MIT
# build-merged-lib.sh [outdir] [merged|base]: the integrated libintelxeav1dec.dylib (no install, no sudo, no GPU).
#   merged (default) = video-system 374d286a sources (src/igmd-videotoolbox + src/xe_vtoop_hook.c.374d286a)
#                      + patches/01-venc_autoreg.patch (gated encoder registration, video-encode-20261215)
#                      + patches/02-xe_vtoop_hook-media-attach.patch (gated libxejpegdec load, video-jpeg-20261215)
#   base             = the unmodified 374d286a sources with the same reproducible recipe (comparison only)
# Recipe = video-jpeg's build-attach-lib.sh (reproduced 8285f0d4 bit for bit from another directory): no -g,
# file-prefix maps, libavcodec.63/libavutil.61 from usb/arc-xegfx/video/userland (= the installed ones) as link stubs,
# FFmpeg 9.0.2 + Vulkan headers from ~/hackintosh/src/video-encode/ffbuild (headers only).
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"; S="$HERE/src"
OUT=${1:-$HERE/build}; MODE=${2:-merged}; mkdir -p "$OUT"; OUT=$(cd "$OUT" && pwd)
V=$HOME/hackintosh/usb/arc-xegfx/video
SDK=${SDK:-/Library/Developer/CommandLineTools/SDKs/MacOSX15.4.sdk}
FFMPEG_INC=${FFMPEG_INC:-$HOME/hackintosh/src/video-encode/ffbuild/install/include}; VK_INC=${VK_INC:-$HOME/hackintosh/src/video-encode/ffbuild/vk-include}
L="$OUT/avlink"; mkdir -p "$L"
cp "$V/userland/libavcodec.63.dylib" "$L/libavcodec.dylib"; cp "$V/userland/libavutil.61.dylib" "$L/libavutil.dylib"
CC="xcrun --sdk $SDK clang -isysroot $SDK -arch x86_64 -mmacosx-version-min=15.0 -ffile-prefix-map=$HERE=. -fdebug-prefix-map=$HERE=. -ffile-prefix-map=$OUT=./build"
case "$MODE" in
  merged) HOOK="$S/xe_vtoop_hook.c"; EXTRA="$S/venc_autoreg.c"; LIBOUT="$OUT/libintelxeav1dec.dylib" ;;
  base)   HOOK="$S/xe_vtoop_hook.c.374d286a"; EXTRA=""; LIBOUT="$OUT/libintelxeav1dec-base.dylib" ;;
  *) echo "mode merged|base" >&2; exit 2 ;;
esac
cp "$HOOK" "$L/xe_vtoop_hook.c"   # the same source file name in both modes
$CC -O2 -Wall -Wno-deprecated-declarations -fvisibility=hidden -DINTELXE_ANV='"/Library/GPUBundles/xemtl/libvulkan_intel.dylib"' \
  -I"$FFMPEG_INC" -I"$VK_INC" -dynamiclib -install_name /Library/GPUBundles/xemtl/libintelxeav1dec.dylib \
  -o "$LIBOUT" "$S/igmd-videotoolbox/intelxeav1.c" "$S/igmd-videotoolbox/vtdirect.c" "$S/igmd-videotoolbox/vtdirect_h264.c" \
  "$S/igmd-videotoolbox/vtdirect_hevc.c" "$S/igmd-videotoolbox/vtdirect_av1.c" "$S/igmd-videotoolbox/vtdirect_vp9.c" \
  "$L/xe_vtoop_hook.c" $EXTRA -L"$L" -lavcodec -lavutil \
  -framework CoreFoundation -framework CoreMedia -framework CoreVideo -framework VideoToolbox -framework IOSurface -framework IOKit
strip -S "$LIBOUT"
codesign -f -s - "$LIBOUT" 2>/dev/null
if [ "$MODE" = merged ]; then   # offline test tool (status | decode <clip> | selftest-hook <dylib>), same as video-system/test
  $CC -O2 -Wall -Wno-deprecated-declarations -fobjc-arc -o "$OUT/vtoopcheck" "$S/vtoopcheck.m" \
    -framework Foundation -framework AVFoundation -framework CoreMedia -framework CoreVideo -framework VideoToolbox -framework IOKit
  codesign -f -s - "$OUT/vtoopcheck" 2>/dev/null
fi
rm -f "$L/xe_vtoop_hook.c"
shasum -a 256 "$LIBOUT"
