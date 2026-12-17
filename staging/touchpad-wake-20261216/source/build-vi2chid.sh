#!/usr/bin/env bash
# Reproducible CLT (no Xcode) build of VoodooI2CHID.kext from the INSTALLED sources (VoodooI2C 5c0c99c, VoodooI2CHID 2727793) + optional patch.
#   OUT=<dir> VERSION=1.0.2 PATCH=<abs path to .patch> bash build-vi2chid.sh
# Pins: VoodooI2C 5c0c99c (satellite VoodooI2CHID 2727793, VoodooGPIO 733dc80 headers), MacKernelSDK 3f75008, Apple clang (printed).
# Info.plist = upstream VoodooI2CHID Info.plist (same personalities/OSBundleLibraries as the Dortania build).
set -euo pipefail
H=$HOME/hackintosh/src/touchpad-wake-20261216; SDK=$HOME/hackintosh/src/kext-update-20261216/MacKernelSDK
VI=${VI:-$H/VoodooI2C.orig}
VERSION=${VERSION:-1.0.2}; OUT=${OUT:-$H/build}; PATCH=${PATCH:-}
RES=$(clang -print-resource-dir)
W=$(mktemp -d "${TMPDIR:-/tmp}/vi2chid.XXXX"); trap 'rm -rf "$W"' EXIT
# work copy with the same relative layout the sources expect (../../../Dependencies etc.)
mkdir -p "$W/src/VoodooI2C Satellites" "$W/src/VoodooI2C"
cp -R "$VI/VoodooI2C Satellites/VoodooI2CHID" "$W/src/VoodooI2C Satellites/"
cp -R "$VI/Dependencies" "$VI/Multitouch Support" "$W/src/"
cp -R "$VI/VoodooI2C/VoodooI2C" "$W/src/VoodooI2C/"
S="$W/src/VoodooI2C Satellites/VoodooI2CHID"
rm -rf "$S/.git"
if [ -n "$PATCH" ]; then (cd "$S" && patch -s -p1 < "$PATCH"); fi
F=(-arch x86_64 -mmacosx-version-min=10.11 -mkernel -fapple-kext -Os -fno-common -fno-builtin -fno-stack-protector
   -nostdinc -DKERNEL -DKERNEL_PRIVATE -DDRIVER_PRIVATE -D__APPLE_API_PRIVATE -I"$SDK/Headers" -isystem "$RES/include"
   -ffile-prefix-map="$W/src"=VoodooI2C -ffile-prefix-map="$SDK"=MacKernelSDK -fno-asynchronous-unwind-tables)
CXX=(-std=gnu++11 -fno-exceptions -fno-rtti -fno-threadsafe-statics -fno-use-cxa-atexit -w)
objs=()
cd "$S"
while IFS= read -r f; do
  o="$W/$(echo "$f" | tr '/' '_' | sed 's/\.cpp$/.o/')"
  clang++ "${F[@]}" "${CXX[@]}" -c "$f" -o "$o"; objs+=("$o")
done < <(find VoodooI2CHID -name '*.cpp' | LC_ALL=C sort)
cat > "$W/kmod.c" <<K
#include <mach/mach_types.h>
extern kern_return_t _start(kmod_info_t *, void *);
extern kern_return_t _stop(kmod_info_t *, void *);
__attribute__((visibility("default"))) KMOD_EXPLICIT_DECL(com.alexandred.VoodooI2CHID, "$VERSION", _start, _stop)
__private_extern__ kmod_start_func_t *_realmain = 0;
__private_extern__ kmod_stop_func_t *_antimain = 0;
__private_extern__ int _kext_apple_cc = __APPLE_CC__;
K
clang "${F[@]}" -std=gnu99 -c "$W/kmod.c" -o "$W/kmod.o"
K="$OUT/VoodooI2CHID.kext"; rm -rf "$K"; mkdir -p "$K/Contents/MacOS"
clang++ -arch x86_64 -mmacosx-version-min=10.11 -nostdlib -Wl,-kext,-export_dynamic -Wl,-no_uuid \
  -o "$K/Contents/MacOS/VoodooI2CHID" "${objs[@]}" "$W/kmod.o" \
  -L"$SDK/Library/x86_64" -lkmodc++ -lkmod "$RES/lib/darwin/libclang_rt.cc_kext.a"
strip -x "$K/Contents/MacOS/VoodooI2CHID"
sed -e 's/\$(DEVELOPMENT_LANGUAGE)/en/; s/\${EXECUTABLE_NAME}/VoodooI2CHID/; s/\$(EXECUTABLE_NAME)/VoodooI2CHID/' \
    -e 's/\$(PRODUCT_BUNDLE_IDENTIFIER)/com.alexandred.VoodooI2CHID/g; s/\$(PRODUCT_NAME)/VoodooI2CHID/g' \
    -e "s/\$(MODULE_VERSION)/$VERSION/g; s/\$(CURRENT_PROJECT_VERSION)/$VERSION/g; s/\$(MARKETING_VERSION)/$VERSION/g" \
    "$S/VoodooI2CHID/Info.plist" > "$K/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$VERSION" "$K/Contents/Info.plist"
plutil -replace CFBundleShortVersionString -string "$VERSION" "$K/Contents/Info.plist"
plutil -lint "$K/Contents/Info.plist" >/dev/null
echo "clang: $(clang --version | head -1)"
shasum -a 256 "$K/Contents/MacOS/VoodooI2CHID" "$K/Contents/Info.plist"
