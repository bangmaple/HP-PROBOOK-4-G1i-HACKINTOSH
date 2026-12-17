#!/bin/sh
# make-tree.sh <out-dir>: the mesa-venc source tree from the pristine Mesa archive and patches/ (nothing else).
set -eu
X=$(cd "$(dirname "$0")" && pwd); P=$X/patches; T=${1:?out-dir}
[ ! -e "$T" ] || { echo "$T exists" >&2; exit 1; }
mkdir -p "$T"; tar xzf ~/hackintosh/downloads/mesa-bffd9194-20261215/mesa-bffd9194.tar.gz -C "$T" --strip-components 1
cd "$T"
for p in nvgfx-5a19a73-mesa-macos nvgfx-5a19a73-mesa-xegfx aw-0033 tb-0025 tb-0027 tb-0031; do patch -p1 --forward -s < "$P/$p.patch"; done
patch -p0 --forward -s src/util/disk_cache_os.c < "$P/arc-ws-diskcache.patch"
# igmd 0004 (internal-shaders stub): its two anv_internal_kernels.c hunks do not apply at this base; local-venc.patch
# carries the equivalent stub in genX_internal_kernels.c
patch -p1 --forward -s < "$P/igmd-0004-stub.patch" || true
rm -f src/intel/vulkan/anv_internal_kernels.c.rej
for p in upstream-1ec6fea5 upstream-b88f9501 upstream-48776e71 upstream-246eb5bb upstream-575c685f; do patch -p1 --forward -s < "$P/$p.patch"; done
[ -f "$P/local-venc.patch" ] && patch -p1 --forward -s < "$P/local-venc.patch"
find . \( -name '*.orig' -o -name '*.rej' \) -delete
echo "tree ready: $T"
