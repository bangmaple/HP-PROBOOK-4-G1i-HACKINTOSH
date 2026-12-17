#!/bin/bash
# Reproducible VoodooGPIO build for the HP ProBook 4 G1i (INTC105E, Arrow Lake-H).
#   base   : VoodooI2C/VoodooGPIO 733dc80 (gpio-733dc80/, from git archive)
#   honor  : 0001 (ThinkBook INTC105E: GPI_IS offset, rev>=0x110 features) + 0002 (boot GPI_IE/GPI_IS init,
#            stray-bit masking) + VoodooGPIOMeteorLakeP.{hpp,cpp}  == installed Honor build 9d6667dc
#   hp     : optional extra patches listed in $EXTRA (space separated, applied after 0002)
# Usage: OUT=<dir> [EXTRA="patches/0003-....patch"] [VERSION=1.1] bash build-gpio.sh
# Fixed build dir (no mktemp) so nothing path-dependent changes between runs.
set -euo pipefail
W="$(cd "$(dirname "$0")" && pwd)"
SDK=${MAC_KERNEL_SDK:-$HOME/hackintosh/src/S0ixStandby/MacKernelSDK}
OUT=${OUT:?set OUT}
B="$W/build/$(basename "$OUT")"
rm -rf "$B"; mkdir -p "$B"
cp -R "$W/gpio-733dc80" "$B/src"
patch -s -d "$B/src" -p1 < "$W/honor-patches/0001-voodoogpio-intel.patch"
[ -n "${SKIP0002:-}" ] || patch -s -d "$B/src" -p1 < "$W/honor-patches/0002-voodoogpio-boot-irq-init.patch"
for p in ${EXTRA:-}; do patch -s -d "$B/src" -p1 < "$W/$p"; done
mkdir -p "$B/src/VoodooGPIO/MeteorLake-P"
cp "$W/honor-patches/VoodooGPIOMeteorLakeP.hpp" "$W/honor-patches/VoodooGPIOMeteorLakeP.cpp" "$B/src/VoodooGPIO/MeteorLake-P/"
RES="$(clang -print-resource-dir)"
F=(-arch x86_64 -mmacosx-version-min=10.12 -mkernel -fapple-kext -Os -fno-common -fno-builtin -fno-stack-protector
   -nostdinc -DKERNEL -DKERNEL_PRIVATE -DDRIVER_PRIVATE -D__APPLE_API_PRIVATE -I"$SDK/Headers" -isystem "$RES/include")
objs=()
cd "$B"
for f in VoodooGPIO.cpp VoodooGPIOAMD.cpp VoodooGPIOIntel.cpp VoodooGPIOSunrisePointH.cpp VoodooGPIOSunrisePointLP.cpp \
         CannonLake-H/VoodooGPIOCannonLakeH.cpp CannonLake-LP/VoodooGPIOCannonLakeLP.cpp IceLake-LP/VoodooGPIOIceLakeLP.cpp \
         MeteorLake-P/VoodooGPIOMeteorLakeP.cpp; do
  o="$(basename "$f" .cpp).o"
  clang++ "${F[@]}" -std=gnu++11 -fno-exceptions -fno-rtti -fno-threadsafe-statics -fno-use-cxa-atexit \
    -Wno-deprecated-declarations -Wno-inconsistent-missing-override -c "src/VoodooGPIO/$f" -o "$o"
  objs+=("$o")
done
clang "${F[@]}" -std=gnu99 -c "$W/honor-patches/kmod.c" -o kmod.o
clang++ -arch x86_64 -mmacosx-version-min=10.12 -nostdlib -Wl,-kext,-export_dynamic -o VoodooGPIO.bin "${objs[@]}" kmod.o \
  -L"$SDK/Library/x86_64" -lkmodc++ -lkmod "$RES/lib/darwin/libclang_rt.cc_kext.a"
rm -rf "$OUT"; mkdir -p "$OUT/VoodooGPIO.kext/Contents/MacOS"
cp VoodooGPIO.bin "$OUT/VoodooGPIO.kext/Contents/MacOS/VoodooGPIO"
cp "$W/honor-patches/Info.plist" "$OUT/VoodooGPIO.kext/Contents/Info.plist"
if [ -n "${VERSION:-}" ]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $VERSION" -c "Set :CFBundleShortVersionString $VERSION" "$OUT/VoodooGPIO.kext/Contents/Info.plist"
fi
chmod 755 "$OUT/VoodooGPIO.kext/Contents/MacOS/VoodooGPIO"; chmod 644 "$OUT/VoodooGPIO.kext/Contents/Info.plist"
codesign --force --sign - --timestamp=none "$OUT/VoodooGPIO.kext" 2>/dev/null
shasum -a 256 "$OUT/VoodooGPIO.kext/Contents/MacOS/VoodooGPIO"
# Every GPIO symbol Honor's VoodooI2C core imports must still be exported.
REF=$HOME/hackintosh/src/vi2c/gpio-work/ref/VoodooI2C
nm -u "$REF" | grep -i gpio | awk '{print $1}' | sort -u > needs.txt
nm -gU "$OUT/VoodooGPIO.kext/Contents/MacOS/VoodooGPIO" | awk '{print $3}' | sort -u > exports.txt
miss=$(comm -23 needs.txt exports.txt | wc -l | tr -d ' ')
echo "missing GPIO symbols for VoodooI2C core: $miss"; [ "$miss" = 0 ]
nm -u "$OUT/VoodooGPIO.kext/Contents/MacOS/VoodooGPIO" | sort -u > "$OUT/undefined-symbols.txt"
