#!/usr/bin/env bash
set -euo pipefail
# 在包含上游 VoodooGPIO 源码 (src/)、MacKernelSDK (sdk/ 或 MAC_KERNEL_SDK) 与参考二进制 (ref/) 的工作目录中执行。
HERE="$(cd "$(dirname "$0")" && pwd)"
work="$PWD"
b="$(mktemp -d "${TMPDIR:-/tmp}/voodoogpio-build.XXXXXX")"
trap 'rm -rf "$b"' EXIT

gpio="$b/src"
sdk="${MAC_KERNEL_SDK:-$work/sdk}"
[ -d "$work/src" ] || { echo "Missing upstream VoodooGPIO source at $work/src" >&2; exit 1; }
[ -d "$sdk/Headers" ] || { echo "Missing MacKernelSDK at $sdk (set MAC_KERNEL_SDK)" >&2; exit 1; }

cp -R "$work/src" "$gpio"
patch -d "$gpio" -p1 < "$HERE/0001-voodoogpio-intel.patch"
patch -d "$gpio" -p1 < "$HERE/0002-voodoogpio-boot-irq-init.patch"
mkdir -p "$gpio/VoodooGPIO/MeteorLake-P"
cp "$HERE/VoodooGPIOMeteorLakeP.hpp" "$HERE/VoodooGPIOMeteorLakeP.cpp" "$gpio/VoodooGPIO/MeteorLake-P/"

res="$(clang -print-resource-dir)"
flags=(
    -arch x86_64
    -mmacosx-version-min=10.12
    -mkernel
    -fapple-kext
    -Os
    -fno-common
    -fno-builtin
    -fno-stack-protector
    -nostdinc
    -DKERNEL
    -DKERNEL_PRIVATE
    -DDRIVER_PRIVATE
    -D__APPLE_API_PRIVATE
    -I"$sdk/Headers"
    -isystem "$res/include"
)

sources=(
    "$gpio/VoodooGPIO/VoodooGPIO.cpp"
    "$gpio/VoodooGPIO/VoodooGPIOAMD.cpp"
    "$gpio/VoodooGPIO/VoodooGPIOIntel.cpp"
    "$gpio/VoodooGPIO/VoodooGPIOSunrisePointH.cpp"
    "$gpio/VoodooGPIO/VoodooGPIOSunrisePointLP.cpp"
    "$gpio/VoodooGPIO/CannonLake-H/VoodooGPIOCannonLakeH.cpp"
    "$gpio/VoodooGPIO/CannonLake-LP/VoodooGPIOCannonLakeLP.cpp"
    "$gpio/VoodooGPIO/IceLake-LP/VoodooGPIOIceLakeLP.cpp"
    "$gpio/VoodooGPIO/MeteorLake-P/VoodooGPIOMeteorLakeP.cpp"
)

objects=()
for f in "${sources[@]}"; do
    obj="$b/$(basename "$f" .cpp).o"
    clang++ "${flags[@]}" -std=gnu++11 -fno-exceptions -fno-rtti -fno-threadsafe-statics -fno-use-cxa-atexit -Wno-deprecated-declarations -Wno-inconsistent-missing-override -c "$f" -o "$obj"
    objects+=("$obj")
done

clang "${flags[@]}" -std=gnu99 -c "$HERE/kmod.c" -o "$b/kmod.o"
clang++ -arch x86_64 -mmacosx-version-min=10.12 -nostdlib -Wl,-kext,-export_dynamic -o "$b/VoodooGPIO.bin" "${objects[@]}" "$b/kmod.o" -L"$sdk/Library/x86_64" -lkmodc++ -lkmod "$res/lib/darwin/libclang_rt.cc_kext.a"

mkdir -p "$work/VoodooGPIO.kext.new/Contents/MacOS"
cp "$b/VoodooGPIO.bin" "$work/VoodooGPIO.kext.new/Contents/MacOS/VoodooGPIO"
cp "$HERE/Info.plist" "$work/VoodooGPIO.kext.new/Contents/Info.plist"
chmod 755 "$work/VoodooGPIO.kext.new/Contents/MacOS/VoodooGPIO"
chmod 644 "$work/VoodooGPIO.kext.new/Contents/Info.plist"
codesign --force --sign - --timestamp=none "$work/VoodooGPIO.kext.new"
codesign --verify --deep --strict --verbose=2 "$work/VoodooGPIO.kext.new"
dwarfdump --uuid "$work/VoodooGPIO.kext.new/Contents/MacOS/VoodooGPIO"

if [ -f "$work/ref/VoodooGPIO" ] && [ -f "$work/ref/VoodooI2C" ]; then
    echo "=== Check VoodooI2C undefined symbols vs VoodooGPIO.new exports ==="
    nm -gU "$work/ref/VoodooGPIO" | awk '{print $3}' | sort -u > "$b/ref.exports"
    nm -gU "$work/VoodooGPIO.kext.new/Contents/MacOS/VoodooGPIO" | awk '{print $3}' | sort -u > "$b/new.exports"
    nm -u "$work/ref/VoodooI2C" | grep -i gpio | awk '{print $1}' | sort -u > "$b/i2c.needs" || true
    comm -23 "$b/i2c.needs" "$b/new.exports" > "$b/missing_for_i2c" || true
    echo "Missing symbols required by VoodooI2C: $(wc -l < "$b/missing_for_i2c")"
    test ! -s "$b/missing_for_i2c"
fi
