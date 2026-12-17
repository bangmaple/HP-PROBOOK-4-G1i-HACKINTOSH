#!/bin/sh
# SPDX-License-Identifier: MIT
# build-attach-lib.sh: libintelxeav1dec.dylib = the video-system "system" build (its fixed 2026-12-15 sources, copied
# read-only into src/video-system-src-copy + src/patched) + patches/libintelxeav1dec-attach.patch (loads
# libxejpegdec.dylib off the loader lock when it and a flag file are installed). Same compile line as
# ~/hackintosh/usb/arc-xegfx/video-system/src/build-system-lib.sh minus -g (temp-object debug-map names made LC_UUID vary),
# output into ./build only, fixed link dir (reproducible).
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"; B="$HERE/build"; S="$HERE/src/video-system-src-copy/igmd-videotoolbox"
V=$HOME/hackintosh/usb/arc-xegfx/video
SDK=${SDK:-/Library/Developer/CommandLineTools/SDKs/MacOSX15.4.sdk}
FFMPEG_INC=${FFMPEG_INC:-$HOME/hackintosh/src/video-encode/ffbuild/install/include}; VK_INC=${VK_INC:-$HOME/hackintosh/src/video-encode/ffbuild/vk-include}
L="$B/avlink"; mkdir -p "$L"
cp "$V/userland/libavcodec.63.dylib" "$L/libavcodec.dylib"; cp "$V/userland/libavutil.61.dylib" "$L/libavutil.dylib"
CC="xcrun --sdk $SDK clang -isysroot $SDK -arch x86_64 -mmacosx-version-min=15.0 -ffile-prefix-map=$HERE=. -fdebug-prefix-map=$HERE=."
$CC -O2 -Wall -Wno-deprecated-declarations -fvisibility=hidden -DINTELXE_ANV='"/Library/GPUBundles/xemtl/libvulkan_intel.dylib"' \
  -I"$FFMPEG_INC" -I"$VK_INC" -dynamiclib -install_name /Library/GPUBundles/xemtl/libintelxeav1dec.dylib \
  -o "$B/libintelxeav1dec.dylib" "$S/intelxeav1.c" "$S/vtdirect.c" "$S/vtdirect_h264.c" "$S/vtdirect_hevc.c" "$S/vtdirect_av1.c" \
  "$S/vtdirect_vp9.c" "$HERE/src/patched/xe_vtoop_hook.c" -L"$L" -lavcodec -lavutil \
  -framework CoreFoundation -framework CoreMedia -framework CoreVideo -framework VideoToolbox -framework IOSurface -framework IOKit
strip -S "$B/libintelxeav1dec.dylib"
codesign -f -s - "$B/libintelxeav1dec.dylib" 2>/dev/null
otool -L "$B/libintelxeav1dec.dylib" | sed -n 2,4p
shasum -a 256 "$B/libintelxeav1dec.dylib"
