#!/bin/sh
# SPDX-License-Identifier: MIT
# build.sh: libxejpegdec.dylib (VT 'jpeg'/'dmb1' decoder on the MFX JPEG unit) + test tools. Reproducible: no
# timestamps/UUID randomness (-Wl,-no_uuid is not used; ld64 derives LC_UUID from content), run twice and compare.
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"; S="$HERE/src"; B="$HERE/build"; P="$HERE/probes"
SDK=${SDK:-/Library/Developer/CommandLineTools/SDKs/MacOSX15.4.sdk}
CC="xcrun --sdk $SDK clang -isysroot $SDK -arch x86_64 -mmacosx-version-min=15.0 -ffile-prefix-map=$HERE=. -fdebug-prefix-map=$HERE=."
DRM=/Library/GPUBundles/xemtl/libdrm.2.dylib
mkdir -p "$B"
$CC -O2 -Wall -Wno-deprecated-declarations -fvisibility=hidden -dynamiclib \
  -install_name /Library/GPUBundles/xemtl/libxejpegdec.dylib -o "$B/libxejpegdec.dylib" \
  "$S/xej_vtdec.c" "$S/xem2_vtdec.c" "$S/xe_media_attach.c" "$S/xej_jpeg.c" "$S/xem2_mpeg2.c" "$S/xej_drm.c" "$DRM" \
  -framework CoreFoundation -framework CoreMedia -framework CoreVideo -framework VideoToolbox -framework CoreGraphics -framework ImageIO
install_name_tool -change @loader_path/libdrm.2.dylib $DRM "$B/libxejpegdec.dylib"
strip -S -x "$B/libxejpegdec.dylib"
$CC -O2 -Wall -fobjc-arc -o "$B/vtjpegtest" "$P/vtjpegtest.m" "$B/libxejpegdec.dylib" \
  -framework Foundation -framework CoreMedia -framework CoreVideo -framework VideoToolbox
install_name_tool -change /Library/GPUBundles/xemtl/libxejpegdec.dylib @executable_path/libxejpegdec.dylib "$B/vtjpegtest"
$CC -O2 -Wall -fobjc-arc -o "$B/xejtest" "$P/xejtest.m" "$S/xej_jpeg.c" "$S/xej_drm.c" "$DRM" \
  -framework Foundation -framework VideoToolbox -framework CoreMedia -framework CoreVideo
install_name_tool -change @loader_path/libdrm.2.dylib $DRM "$B/xejtest"
$CC -O2 -o "$B/jenc" "$P/jenc.c"
$CC -O2 -Wall -o "$B/m2enc" "$P/m2enc.c"
$CC -O1 -Wall -o "$B/m2parse" "$P/m2parse.c" "$S/xem2_mpeg2.c" "$S/xej_jpeg.c" "$S/xej_drm.c" "$DRM"; install_name_tool -change @loader_path/libdrm.2.dylib $DRM "$B/m2parse"
$CC -O2 -Wall -o "$B/m2test" "$P/m2test.c" "$S/xem2_mpeg2.c" "$S/xej_jpeg.c" "$S/xej_drm.c" "$DRM"; install_name_tool -change @loader_path/libdrm.2.dylib $DRM "$B/m2test"
$CC -O1 -o "$B/vcsprobe" "$P/vcsprobe.c" "$S/xej_drm.c" "$DRM"; install_name_tool -change @loader_path/libdrm.2.dylib $DRM "$B/vcsprobe"
for f in "$B/libxejpegdec.dylib" "$B/vtjpegtest" "$B/xejtest" "$B/jenc" "$B/vcsprobe" "$B/m2enc" "$B/m2parse" "$B/m2test"; do codesign -f -s - "$f" 2>/dev/null; done
nm -gU "$B/libxejpegdec.dylib" | grep -E 'Xe(Jpeg|Mpeg2|Media)|xema_'
shasum -a 256 "$B/libxejpegdec.dylib"
