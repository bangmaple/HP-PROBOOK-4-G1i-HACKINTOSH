#!/bin/sh
# make-tree.sh <dir>: <dir>/mesa = gpu-shader v2 tree (cfe72216: browser-gpu tree + anv-gpu-shader.patch) + anv-v3-hiz-clear-1.patch
# Build: ../../tools/build.sh <dir>   (tree must be named "mesa", build dir its sibling)
set -eu
H=$(cd "$(dirname "$0")/.." && pwd); D=${1:?dir}
sh "$H/../tools/make-tree.sh" "$D"
cd "$D/mesa" && patch -p1 --forward -s < "$H/patches/anv-v3-hiz-clear-1.patch"
find . \( -name '*.orig' -o -name '*.rej' \) -delete
echo "gpu-shader v3 tree ready: $D/mesa"
