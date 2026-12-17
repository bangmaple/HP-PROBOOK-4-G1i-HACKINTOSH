#!/bin/bash
# Reproducible build of IntelNPUPoL.kext.
#   MAC_KERNEL_SDK=<acidanthera/MacKernelSDK checkout> bash build.sh [outdir]
# Default SDK: ~/hackintosh/src/S0ixStandby/MacKernelSDK (commit 3f750085caa17ec3a7880f11c11bf4f48cd6a164).
set -euo pipefail
SRC="$(cd "$(dirname "$0")" && pwd)"
OUT="${1:-$SRC/out}"
SDK="${MAC_KERNEL_SDK:-$HOME/hackintosh/src/S0ixStandby/MacKernelSDK}"
VER="$(cat "$SRC/VERSION")"
KEXT="$OUT/IntelNPUPoL.kext"
FW="$SRC/fw/vpu_37xx_v1.bin"
FW_SHA=5e9e0460ec72120138adc209abb6dda46ac465172b1fc914039890083055d8aa
[ "$(shasum -a 256 "$FW" | cut -d' ' -f1)" = "$FW_SHA" ] || { echo "firmware sha256 mismatch"; exit 1; }
export ZERO_AR_DATE=1 SOURCE_DATE_EPOCH=0
RESDIR="$(xcrun clang -print-resource-dir)"
CCKEXT="$RESDIR/lib/darwin/libclang_rt.cc_kext.a"; [ -f "$CCKEXT" ] || CCKEXT=-lcc_kext
COMMON=(-arch x86_64 -mmacosx-version-min=13.0 -mkernel -nostdinc -fno-builtin -fno-common
        -DKERNEL -DKERNEL_PRIVATE -DDRIVER_PRIVATE -DAPPLE -DNeXT -I"$SDK/Headers"
        -Wall -Wextra -Wno-unused-parameter -Wno-missing-field-initializers -Werror -Os
        -ffile-prefix-map="$SRC"=. -ffile-prefix-map="$SDK"=SDK)
OBJ="$OUT/obj"; rm -rf "$OBJ" "$KEXT"; mkdir -p "$OBJ" "$KEXT/Contents/MacOS" "$KEXT/Contents/Resources"
cd "$SRC/src"
xcrun clang++ "${COMMON[@]}" -std=gnu++17 -fapple-kext -fno-rtti -fno-exceptions -c IntelNPUPoL.cpp -o "$OBJ/IntelNPUPoL.o"
xcrun clang "${COMMON[@]}" -std=gnu11 -DKEXT_VERSION="\"$VER\"" -c kmod_info.c -o "$OBJ/kmod_info.o"
( cd "$SRC/fw" && xcrun clang -arch x86_64 -c "$SRC/src/fw_blob.s" -o "$OBJ/fw_blob.o" )
xcrun clang++ -arch x86_64 -mmacosx-version-min=13.0 -mkernel -nostdlib -Xlinker -kext -Xlinker -export_dynamic \
  -Xlinker -no_uuid \
  "$OBJ/IntelNPUPoL.o" "$OBJ/kmod_info.o" "$OBJ/fw_blob.o" "$SDK/Library/x86_64/libkmod.a" "$CCKEXT" \
  -o "$KEXT/Contents/MacOS/IntelNPUPoL"
strip -x "$KEXT/Contents/MacOS/IntelNPUPoL"
sed "s/__VERSION__/$VER/g" "$SRC/Info.plist" > "$KEXT/Contents/Info.plist"
plutil -lint "$KEXT/Contents/Info.plist" >/dev/null
cp "$SRC/fw/LICENSE.intel-vpu" "$SRC/LICENSE" "$KEXT/Contents/Resources/"
echo "undefined symbols:"; nm -u "$KEXT/Contents/MacOS/IntelNPUPoL" | sed 's/^/  /'
( cd "$OUT" && shasum -a 256 IntelNPUPoL.kext/Contents/MacOS/IntelNPUPoL IntelNPUPoL.kext/Contents/Info.plist > SHA256SUMS && cat SHA256SUMS )
