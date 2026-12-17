#!/bin/sh
# SPDX-License-Identifier: MIT
# build-compute-lib.sh [outdir]: libxevtcompute.dylib from source (no install, no sudo, no GPU).
#   1. glslang 16.7.0 (KhronosGroup/glslang tag 16.7.0, commit d1af4663be4afac702c852479b233a93272165b9; clone in
#      ~/hackintosh/downloads/glslang-16.7.0-20261215/src), built with cmake/ninja from a private venv, if not built yet.
#      Only used to compile FFmpeg's GLSL compute shaders to SPIR-V at build time.
#   2. FFmpeg 9.0.2 (tarball sha256 8c3850283eb25fa026482078a04051e0be17347b09ef81a0849bec15a96e002e), LGPL only:
#      static libavcodec + libavutil with exactly the prores + mpeg4 decoders and the prores_vulkan hwaccel.
#   3. src/*.c linked against them; only the 7 XeCompute/XeProRes/XeMp4v entry points are exported (FFmpeg's symbols
#      stay private, so the copy of libavcodec.63/libavutil.61 the other IntelXe libraries use is not disturbed).
# Run twice into two directories: the two dylibs must have the same sha256 (they do: see README).
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
OUT=${1:-$HERE/build/out1}; mkdir -p "$OUT"; OUT=$(cd "$OUT" && pwd)
W=${W:-$HOME/hackintosh/src/video-prores-mp4v}
SDK=${SDK:-/Library/Developer/CommandLineTools/SDKs/MacOSX15.4.sdk}
TARBALL=${TARBALL:-$HOME/hackintosh/downloads/ffmpeg-9.0.2-20261215/ffmpeg-9.0.2.tar.xz}
GLSRC=${GLSRC:-$HOME/hackintosh/downloads/glslang-16.7.0-20261215/src}
VKINC=${VKINC:-$W/vk-include}            # Vulkan headers 1.4.363 (copy of video-encode/ffbuild/vk-include)
echo "8c3850283eb25fa026482078a04051e0be17347b09ef81a0849bec15a96e002e  $TARBALL" | shasum -a 256 -c - >/dev/null
GL=$W/glslang/bin/glslang
if [ ! -x "$GL" ]; then
  [ "$(git -C "$GLSRC" rev-parse HEAD)" = d1af4663be4afac702c852479b233a93272165b9 ] || { echo "glslang source is not 16.7.0" >&2; exit 1; }
  [ -x "$W/venv/bin/cmake" ] || { python3 -m venv "$W/venv" && "$W/venv/bin/pip" -q install cmake==3.31.6 ninja==1.11.1.4; }
  mkdir -p "$W/glslang-build" && (cd "$W/glslang-build" && PATH="$W/venv/bin:$PATH" cmake -G Ninja -DCMAKE_BUILD_TYPE=Release \
    -DENABLE_OPT=OFF -DGLSLANG_TESTS=OFF -DGLSLANG_ENABLE_INSTALL=ON -DBUILD_SHARED_LIBS=OFF -DCMAKE_INSTALL_PREFIX="$W/glslang" "$GLSRC" >/dev/null \
    && PATH="$W/venv/bin:$PATH" ninja install >/dev/null)
fi
"$GL" --version | head -1
# FFmpeg: fresh source + build directory inside OUT; every path mapped away
rm -rf "$OUT/ffmpeg-9.0.2" "$OUT/ff"; (cd "$OUT" && tar xf "$TARBALL"); mkdir -p "$OUT/ff"
MAP="-ffile-prefix-map=$OUT=. -ffile-prefix-map=$W=."
(cd "$OUT/ff" && ../ffmpeg-9.0.2/configure --prefix="$OUT/ff/install" --arch=x86_64 --target-os=darwin --enable-cross-compile \
  --cc="xcrun --sdk $SDK clang -arch x86_64 -mmacosx-version-min=15.0" --enable-static --disable-shared --disable-x86asm \
  --disable-autodetect --disable-everything --disable-programs --disable-doc --disable-network --disable-avformat --disable-avdevice \
  --disable-avfilter --disable-swscale --disable-swresample --disable-debug --enable-vulkan --enable-decoder=prores,mpeg4 \
  --enable-hwaccel=prores_vulkan --enable-pic --glslc="$GL" --extra-cflags="-I$VKINC -DVK_ENABLE_BETA_EXTENSIONS $MAP" > configure.log 2>&1 \
  && make -j8 install > build.log 2>&1) || { tail -20 "$OUT/ff/build.log"; exit 1; }
grep -q 'define CONFIG_PRORES_VULKAN_HWACCEL 1' "$OUT/ff/config_components.h" || { echo "no prores_vulkan hwaccel" >&2; exit 1; }
grep -q 'License: LGPL version 2.1 or later' "$OUT/ff/configure.log" || { echo "not LGPL" >&2; exit 1; }
cp "$HERE"/src/*.c "$HERE"/src/*.h "$HERE/src/exports.txt" "$OUT/"   # build from one directory so __FILE__-free objects match
(cd "$OUT" && xcrun --sdk "$SDK" clang -isysroot "$SDK" -arch x86_64 -mmacosx-version-min=15.0 -O2 -Wall -Wno-deprecated-declarations \
  -fvisibility=hidden $MAP -I"$OUT/ff/install/include" -I"$VKINC" -dynamiclib -install_name /Library/GPUBundles/xemtl/libxevtcompute.dylib \
  -Wl,-exported_symbols_list,exports.txt -o libxevtcompute.dylib xec_attach.c xec_vk.c xec_prores.c xec_mp4v.c \
  ff/install/lib/libavcodec.a ff/install/lib/libavutil.a \
  -framework CoreFoundation -framework CoreMedia -framework CoreVideo -framework VideoToolbox -framework IOSurface)
strip -x "$OUT/libxevtcompute.dylib"
codesign -f -s - "$OUT/libxevtcompute.dylib" 2>/dev/null
if strings -a "$OUT/libxevtcompute.dylib" | grep -qE '/Users/|/private/'; then echo "path leaked into the binary" >&2; exit 1; fi
shasum -a 256 "$OUT/libxevtcompute.dylib"
