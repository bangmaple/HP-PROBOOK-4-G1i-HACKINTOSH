#!/bin/sh
# make-perf-tree.sh <dir>: <dir>/mesa = the video-encode-20261215 venc tree (make-tree.sh, gate f3a0aeaa) + our 2 patches.
# Build: build-mesa-perf.sh <dir>/mesa <dir>/build <abs-out>/libvulkan_intel_perf.dylib /Library/GPUBundles/xemtl/libvulkan_intel_perf.dylib
# (the tree must be named "mesa" and the build dir must be its sibling, or assert strings differ and the sha changes)
set -eu
H=$(cd "$(dirname "$0")/.." && pwd); D=${1:?dir}
mkdir -p "$D"; sh ~/hackintosh/usb/video-encode-20261215/src/make-tree.sh "$D/mesa"
cd "$D/mesa"
for p in anv-dynbuf-push-only anv-batch-bo-no-slab; do patch -p1 --forward -s < "$H/patches/$p.patch"; done
find . \( -name '*.orig' -o -name '*.rej' \) -delete
echo "perf tree ready: $D/mesa"
