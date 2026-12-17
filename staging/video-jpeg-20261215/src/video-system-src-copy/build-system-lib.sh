#!/bin/sh
# SPDX-License-Identifier: MIT
# build-system-lib.sh: the "system" libintelxeav1dec.dylib = the same IntelXe VT decoder as video/userland (yusufklncc
# intel-gpu-macos-driver 235a2f6 videotoolbox/ + Fromnowon 0032 + local diff, snapshot in igmd-videotoolbox/) plus
# xe_vtoop_hook.c (out-of-process takeover of Apple's AVD registry items inside VTDecoderXPCService), and vtoopcheck.
#   FFMPEG_INC=<ffmpeg 9.0.2 install>/include VK_INC=<Vulkan-Headers include> build-system-lib.sh
# Links against video/userland's libavcodec.63 / libavutil.61 (install names /Library/GPUBundles/xemtl/...).
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"; VS="$(cd "$HERE/.." && pwd)"; V="$VS/../video"
S="$HERE/igmd-videotoolbox"; OUT="$VS/userland"; T="$VS/test"
SDK=${SDK:-/Library/Developer/CommandLineTools/SDKs/MacOSX15.4.sdk}
SCR=/private/tmp/claude-501/s/218821274952/scratchpad/video
FFMPEG_INC=${FFMPEG_INC:-$SCR/ffbuild/install/include}; VK_INC=${VK_INC:-$SCR/ffbuild/vk-include}
L=$(mktemp -d); trap 'rm -rf "$L"' EXIT
cp "$V/userland/libavcodec.63.dylib" "$L/libavcodec.dylib"; cp "$V/userland/libavutil.61.dylib" "$L/libavutil.dylib"
mkdir -p "$OUT" "$T"
CC="xcrun --sdk $SDK clang -isysroot $SDK -arch x86_64 -mmacosx-version-min=15.0"
$CC -O2 -g -Wall -Wno-deprecated-declarations -fvisibility=hidden -DINTELXE_ANV='"/Library/GPUBundles/xemtl/libvulkan_intel.dylib"' \
  -I"$FFMPEG_INC" -I"$VK_INC" -dynamiclib -install_name /Library/GPUBundles/xemtl/libintelxeav1dec.dylib \
  -o "$OUT/libintelxeav1dec.dylib" "$S/intelxeav1.c" "$S/vtdirect.c" "$S/vtdirect_h264.c" "$S/vtdirect_hevc.c" "$S/vtdirect_av1.c" \
  "$S/vtdirect_vp9.c" "$HERE/xe_vtoop_hook.c" -L"$L" -lavcodec -lavutil \
  -framework CoreFoundation -framework CoreMedia -framework CoreVideo -framework VideoToolbox -framework IOSurface -framework IOKit
strip -S "$OUT/libintelxeav1dec.dylib"
$CC -O2 -Wall -Wno-deprecated-declarations -fobjc-arc -o "$T/vtoopcheck" "$HERE/vtoopcheck.m" \
  -framework Foundation -framework AVFoundation -framework CoreMedia -framework CoreVideo -framework VideoToolbox -framework IOKit
for f in "$OUT/libintelxeav1dec.dylib" "$T/vtoopcheck"; do codesign -f -s - "$f"; done
otool -L "$OUT/libintelxeav1dec.dylib" | sed -n 2,4p
nm -gU "$OUT/libintelxeav1dec.dylib" | grep -E 'CreateInstance|XeVTOOP'
