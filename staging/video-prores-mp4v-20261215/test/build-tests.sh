#!/bin/sh
# build-tests.sh: test tools into build/ (no install, no GPU).
#   needs the test build of FFmpeg 9.0.2 (static, LGPL, decoders prores+mpeg4, encoders mpeg4+prores_ks) in $W/ff-test;
#   it is configured here if missing (same tarball and flags as build-compute-lib.sh, no Vulkan).
set -eu
HERE="$(cd "$(dirname "$0")/.." && pwd)"; B="$HERE/build"; mkdir -p "$B"
W=${W:-$HOME/hackintosh/src/video-prores-mp4v}; SDK=${SDK:-/Library/Developer/CommandLineTools/SDKs/MacOSX15.4.sdk}
TARBALL=${TARBALL:-$HOME/hackintosh/downloads/ffmpeg-9.0.2-20261215/ffmpeg-9.0.2.tar.xz}
FT="$W/ff-test"
if [ ! -f "$FT/install/lib/libavcodec.a" ]; then
  [ -d "$W/ffmpeg-src" ] || { mkdir -p "$W" && (cd "$W" && tar xf "$TARBALL" && mv ffmpeg-9.0.2 ffmpeg-src); }
  mkdir -p "$FT" && (cd "$FT" && ../ffmpeg-src/configure --prefix="$FT/install" --arch=x86_64 --target-os=darwin --enable-cross-compile \
    --cc="xcrun --sdk $SDK clang -arch x86_64 -mmacosx-version-min=15.0" --enable-static --disable-shared --disable-x86asm --disable-autodetect \
    --disable-everything --disable-programs --disable-doc --disable-network --disable-avformat --disable-avdevice --disable-avfilter \
    --disable-swscale --disable-swresample --disable-debug --enable-decoder=prores,mpeg4 --enable-encoder=mpeg4,prores_ks --enable-pic >/dev/null && make -j8 install >/dev/null)
fi
CC="xcrun --sdk $SDK clang -isysroot $SDK -arch x86_64 -mmacosx-version-min=15.0 -O2 -Wno-deprecated-declarations"
FW="-framework Foundation -framework AVFoundation -framework CoreVideo -framework CoreMedia -framework VideoToolbox"
FF="$FT/install/lib/libavcodec.a $FT/install/lib/libavutil.a"
$CC -fobjc-arc -o "$B/mkprores" "$HERE/test/mkprores.m" $FW
$CC -fobjc-arc -I"$FT/install/include" -o "$B/ffclip" "$HERE/test/ffclip.m" $FF $FW
$CC -fobjc-arc -I"$FT/install/include" -o "$B/xeccheck" "$HERE/test/xeccheck.m" $FF $FW
$CC -fobjc-arc -o "$B/vtnative" "$HERE/test/vtnative.m" $FW
$CC -o "$B/hooktest" "$HERE/test/hooktest.c"
$CC -o "$B/loadtest-compute" "$HERE/test/loadtest-compute.c"
$CC -O1 -Wall -Wno-unused-function -o "$B/gatetest-compute" "$HERE/merged/test/gatetest-compute.c" -framework CoreFoundation -framework CoreMedia -framework VideoToolbox -framework IOKit
$CC -o "$B/abprobe" "$HERE/probes/abprobe.c" -framework CoreFoundation
$CC -o "$B/figlist-load" "$HERE/probes/figlist-load.c" -framework CoreFoundation -framework VideoToolbox
for t in mkprores ffclip xeccheck vtnative hooktest loadtest-compute gatetest-compute abprobe figlist-load; do codesign -f -s - "$B/$t" 2>/dev/null; done
echo "built: mkprores ffclip xeccheck vtnative hooktest loadtest-compute gatetest-compute abprobe figlist-load"
