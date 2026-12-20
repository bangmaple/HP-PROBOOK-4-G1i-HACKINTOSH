#!/bin/sh
# build.sh <dir>: clean build of <dir>/mesa -> <dir>/out/libvulkan_intel_perf.dylib (same toolchain/flags/install name as
# webgl-perf-20261219 / browser-gpu-20261219: this build replaces their libvulkan_intel_perf.dylib), prints sha256.
set -eu
D=$(cd "${1:?dir}" && pwd)
bash ~/hackintosh/usb/webgl-perf-20261219/tools/build-mesa-perf.sh "$D/mesa" "$D/build" "$D/out/libvulkan_intel_perf.dylib" \
  /Library/GPUBundles/xemtl/libvulkan_intel_perf.dylib
