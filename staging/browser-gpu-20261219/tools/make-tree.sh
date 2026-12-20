#!/bin/sh
# make-tree.sh <dir>: <dir>/mesa = webgl-perf-20261219 perf tree (venc recipe + its 2 patches) + anv-big-bo-reuse.patch
# Build: build.sh <dir>   (tree must be named "mesa", build dir its sibling, or assert strings and the sha differ)
set -eu
H=$(cd "$(dirname "$0")/.." && pwd); D=${1:?dir}
sh ~/hackintosh/usb/webgl-perf-20261219/tools/make-perf-tree.sh "$D"
cd "$D/mesa" && patch -p1 --forward -s < "$H/patches/anv-big-bo-reuse.patch"
find . \( -name '*.orig' -o -name '*.rej' \) -delete
echo "browser-gpu tree ready: $D/mesa"
