#!/bin/bash
# rb.sh [DIR]: incremental rebuild of DIR (default ~/hackintosh/src/gpu-shader/dev) -> DIR/out/libvulkan_intel_perf.dylib (+ libdrm beside it for tests)
D=${1:-$HOME/hackintosh/src/gpu-shader/dev}
bash ~/hackintosh/usb/webgl-perf-20261219/tools/rebuild-perf.sh "$D/build" "$D/out/libvulkan_intel_perf.dylib" /Library/GPUBundles/xemtl/libvulkan_intel_perf.dylib 2>&1 | grep -E 'error|warning: unused|FAILED|^[0-9a-f]{64}' 
