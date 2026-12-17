#!/bin/bash
# Reproducible libdrm build (same recipe as installed 536e644b): bash build.sh <tree> <builddir>
# Prints the raw meson output sha and the shipped (install_name @loader_path + ad-hoc sign id libdrm.2) sha.
set -euo pipefail
T=$(cd "$1" && pwd); B=$2
export PATH=$HOME/hackintosh/tools/venv/bin:$PATH SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX15.4.sdk
rm -rf "$T/$B"
(cd "$T" && meson setup "$B" -Dbuildtype=release -Dprefix="$T/../prefix" -Dlibdir=lib -Dc_args=-mmacosx-version-min=14.4 \
  -Dc_link_args=-mmacosx-version-min=14.4 -Dintel=disabled -Damdgpu=disabled -Dradeon=disabled -Dnouveau=disabled \
  -Dvmwgfx=disabled -Domap=disabled -Dexynos=disabled -Dtegra=disabled -Dvc4=disabled -Detnaviv=disabled \
  -Dcairo-tests=disabled -Dman-pages=disabled -Dvalgrind=disabled -Dtests=false -Dinstall-test-programs=false >/dev/null)
ninja -C "$T/$B" libdrm.2.dylib >/dev/null
cp "$T/$B/libdrm.2.dylib" "$T/$B/libdrm.2.ship.dylib"
install_name_tool -id @loader_path/libdrm.2.dylib "$T/$B/libdrm.2.ship.dylib"
codesign -s - -f -i libdrm.2 "$T/$B/libdrm.2.ship.dylib" 2>/dev/null
echo "raw  $(shasum -a 256 "$T/$B/libdrm.2.dylib" | cut -d' ' -f1)"
echo "ship $(shasum -a 256 "$T/$B/libdrm.2.ship.dylib" | cut -d' ' -f1)"
