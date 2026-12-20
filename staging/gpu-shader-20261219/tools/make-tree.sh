#!/bin/sh
# make-tree.sh <dir>: <dir>/mesa = browser-gpu-20261219 tree (webgl-perf perf tree + big-BO reuse, = d02067c2) + anv-gpu-shader.patch
# Build: build.sh <dir>   (tree must be named "mesa", build dir its sibling, or assert strings and the sha differ)
set -eu
H=$(cd "$(dirname "$0")/.." && pwd); D=${1:?dir}
sh ~/hackintosh/usb/browser-gpu-20261219/tools/make-tree.sh "$D"
cd "$D/mesa" && patch -p1 --forward -s < "$H/patches/anv-gpu-shader.patch"
find . \( -name '*.orig' -o -name '*.rej' \) -delete
echo "gpu-shader tree ready: $D/mesa"
