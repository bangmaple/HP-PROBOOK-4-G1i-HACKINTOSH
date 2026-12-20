#!/bin/bash
# rebuild-perf.sh <builddir> <out.dylib> <install-name>: incremental ninja + the same relink/sign as build-mesa-perf.sh
set -euo pipefail
X=/Users/bangmaple/hackintosh/src/video-encode
export PATH=$X/py312/bin:$X/venv/bin:/usr/bin:/bin:/usr/sbin:/sbin PYTHONPATH=$X/py312-site
export SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk CC=/usr/bin/clang CXX=/usr/bin/clang++ OBJC=/usr/bin/clang
ninja -C "$1" src/intel/vulkan/libvulkan_intel.dylib
"$(dirname "$0")/relink-perf.sh" "$1" "$2" "$3"
codesign -f -s - "$2"; shasum -a 256 "$2"
