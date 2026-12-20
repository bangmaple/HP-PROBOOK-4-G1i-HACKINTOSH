#!/bin/sh
# build.sh <dir>: clean build of <dir>/mesa (from make-tree.sh) -> <dir>/out/libvulkan_intel_perf.dylib, prints sha256.
# Same toolchain/flags/install name as webgl-perf-20261219 (libvulkan_intel_perf.dylib = their file name: this build
# is their perf ANV + the big-BO reuse fix, and replaces it).
set -eu
D=$(cd "${1:?dir}" && pwd)
bash ~/hackintosh/usb/webgl-perf-20261219/tools/build-mesa-perf.sh "$D/mesa" "$D/build" "$D/out/libvulkan_intel_perf.dylib" \
  /Library/GPUBundles/xemtl/libvulkan_intel_perf.dylib
