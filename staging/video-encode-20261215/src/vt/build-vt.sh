#!/bin/sh
# SPDX-License-Identifier: MIT
# build-vt.sh <outdir> [orig]: the IntelXe VideoToolbox libraries for the encode stage.
#   libintelxeav1dec.dylib  = usb/arc-xegfx/video-system "system" decoder (igmd 235a2f6 + Fromnowon 0032 + local diff +
#                             xe_vtoop_hook.c), plus venc_autoreg.c (gated encoder registration) unless "orig"
#   libintelxevenc.dylib    = igmd 235a2f6 encoder/intelxevenc.c (+ venc.diff unless "orig")
#   vtenctest, vtencq       = igmd test tools (unchanged)
# Links the installed FFmpeg 9.0.2 libraries' install names (/Library/GPUBundles/xemtl/libav*.dylib); headers from
# ../ffbuild/install/include (pristine ffmpeg-9.0.2 headers; the FFmpeg patches change no public header) and Mesa's include/.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd); X=$(cd "$HERE/.." && pwd)
OUT=${1:?outdir}; MODE=${2:-new}; mkdir -p "$OUT"; OUT=$(cd "$OUT" && pwd)
SDK=/Library/Developer/CommandLineTools/SDKs/MacOSX15.4.sdk
FFI=$X/ffbuild/install/include; VKI=$X/mesa-venc/include
L=$(mktemp -d); trap 'rm -rf "$L"' EXIT
cp /Library/GPUBundles/xemtl/libavcodec.63.dylib "$L/libavcodec.dylib"; cp /Library/GPUBundles/xemtl/libavutil.61.dylib "$L/libavutil.dylib"
CC="xcrun --sdk $SDK clang -isysroot $SDK -arch x86_64 -mmacosx-version-min=15.0"
S=$HERE/system/igmd-videotoolbox
EXTRA=""; [ "$MODE" = orig ] || EXTRA="$HERE/system/venc_autoreg.c"
$CC -O2 -g -Wall -Wno-deprecated-declarations -fvisibility=hidden -DINTELXE_ANV='"/Library/GPUBundles/xemtl/libvulkan_intel.dylib"' \
  -I"$FFI" -I"$VKI" -dynamiclib -Wl,-S -install_name /Library/GPUBundles/xemtl/libintelxeav1dec.dylib \
  -o "$OUT/libintelxeav1dec.dylib" "$S/intelxeav1.c" "$S/vtdirect.c" "$S/vtdirect_h264.c" "$S/vtdirect_hevc.c" "$S/vtdirect_av1.c" \
  "$S/vtdirect_vp9.c" "$HERE/system/xe_vtoop_hook.c" $EXTRA -L"$L" -lavcodec -lavutil \
  -framework CoreFoundation -framework CoreMedia -framework CoreVideo -framework VideoToolbox -framework IOSurface -framework IOKit
E=$HERE/encoder; ESRC=$E/intelxevenc.c
if [ "$MODE" = orig ]; then ESRC=$L/intelxevenc.c; sed 's#/Library/GPUBundles/nvmtl/libvulkan_intel.dylib#/Library/GPUBundles/xemtl/libvulkan_intel.dylib#' "$E/intelxevenc.orig.c" > "$ESRC"; cp "$E/vtencplugin.h" "$L/"; fi
$CC -O2 -g -Wall -Wno-deprecated-declarations -fvisibility=hidden -dynamiclib -Wl,-S -o "$OUT/libintelxevenc.dylib" "$ESRC" -I"$FFI" -I"$VKI" -I"$E" \
  -L"$L" -lavcodec -lavutil -install_name /Library/GPUBundles/xemtl/libintelxevenc.dylib \
  -framework CoreFoundation -framework CoreMedia -framework CoreVideo -framework VideoToolbox -framework IOKit -framework IOSurface
$CC -O2 -g -Wall -Wno-deprecated-declarations -fvisibility=hidden -fobjc-arc -o "$OUT/vtenctest" "$E/vtenctest.m" -framework Foundation -framework CoreMedia -framework CoreVideo -framework VideoToolbox -framework Metal
$CC -O2 -g -Wall -Wno-deprecated-declarations -fvisibility=hidden -fobjc-arc -o "$OUT/vtencq" "$E/vtencq.m" -framework Foundation -framework CoreMedia -framework CoreVideo -framework VideoToolbox -framework Metal
for f in libintelxeav1dec.dylib libintelxevenc.dylib; do strip -S "$OUT/$f"; done
rm -rf "$OUT"/*.dSYM
for f in libintelxeav1dec.dylib libintelxevenc.dylib vtenctest vtencq; do codesign -f -s - "$OUT/$f" 2>/dev/null; done
shasum -a 256 "$OUT"/*.dylib
