#!/usr/bin/env bash
# Reproducible command-line build of SMCSuperIO.kext (no Xcode on this machine).
#   VERSION=1.3.10d1 OUT=<dir> bash build-smcsio.sh [srcdir]
# Pins: VirtualSMC fork = ~/hackintosh/src/battery-info/VirtualSMC (upstream ebea726 + patch),
#       Lilu 05001c3 (1.7.3, headers only), MacKernelSDK 3f75008, Apple clang (version printed).
set -euo pipefail
H=$HOME/hackintosh
SRC=${1:-$H/src/battery-info/VirtualSMC}
DEPS=$H/downloads/battery-info-kextdeps-20261215
SDK=$DEPS/MacKernelSDK; LILU=$DEPS/Lilu/Lilu
VERSION=${VERSION:-1.3.9}; OUT=${OUT:-$H/src/battery-info/build-ssio}
RES=$(clang -print-resource-dir)
W=$(mktemp -d "${TMPDIR:-/tmp}/smcbm.XXXX"); trap 'rm -rf "$W"' EXIT
# headers expect <Headers/...> (Lilu) and <VirtualSMCSDK/...>
mkdir -p "$W/inc"; ln -s "$LILU/Headers" "$W/inc/Headers"; ln -s "$SRC/VirtualSMCSDK" "$W/inc/VirtualSMCSDK"
FLAGS=(-arch x86_64 -mmacosx-version-min=10.8 -mkernel -fapple-kext -O3 -fno-common -fno-builtin
  -fno-stack-protector -nostdinc -fvisibility=hidden -fvisibility-inlines-hidden -fno-asynchronous-unwind-tables -mmmx -msse -msse2 -msse3 -mssse3 -mfpmath=sse
  -DKERNEL -DKERNEL_PRIVATE -DDRIVER_PRIVATE -D__APPLE_API_PRIVATE
  -DPRODUCT_NAME=SMCSuperIO -DMODULE_VERSION=$VERSION
  -I"$W/inc" -I"$SRC" -I"$SDK/Headers" -isystem "$RES/include"
  -ffile-prefix-map="$SRC"=VirtualSMC -ffile-prefix-map="$DEPS"=deps -ffile-prefix-map="$W"=build
  -Wno-unknown-warning-option -Wno-ossharedptr-misuse -Wno-vla -Wno-stdlibcxx-not-found -Wno-deprecated-declarations
  -Wno-inconsistent-missing-override -Wno-macro-redefined)
CXX=(-std=gnu++14 -fno-exceptions -fno-rtti -fno-threadsafe-statics -fno-use-cxa-atexit)
OBJS=()
for f in Devices ECDevice ECDeviceDebug ECDeviceGeneric ECDeviceNUC FintekDevice ITEDevice NuvotonDevice SMCSuperIO SuperIODevice WinbondDevice WinbondFamilyDevice; do
  clang++ "${FLAGS[@]}" "${CXX[@]}" -c "$SRC/Sensors/SMCSuperIO/$f.cpp" -o "$W/$f.o"; OBJS+=("$W/$f.o")
done
cat > "$W/kmod.c" <<K
#include <mach/mach_types.h>
extern kern_return_t SMCSuperIO_kern_start(kmod_info_t *ki, void *d);
extern kern_return_t SMCSuperIO_kern_stop(kmod_info_t *ki, void *d);
__attribute__((visibility("default"))) KMOD_EXPLICIT_DECL(ru.joedm.SMCSuperIO, "$VERSION", SMCSuperIO_kern_start, SMCSuperIO_kern_stop)
__private_extern__ kmod_start_func_t *_realmain = SMCSuperIO_kern_start;
__private_extern__ kmod_stop_func_t  *_antimain = SMCSuperIO_kern_stop;
__private_extern__ int _kext_apple_cc = __APPLE_CC__;
K
clang "${FLAGS[@]}" -c "$W/kmod.c" -o "$W/kmod.o"
K=$OUT/SMCSuperIO.kext; rm -rf "$K"; mkdir -p "$K/Contents/MacOS"
sed -e "s/\$(DEVELOPMENT_LANGUAGE)/en/; s/\$(EXECUTABLE_NAME)/SMCSuperIO/; s/\$(PRODUCT_NAME:rfc1034identifier)/SMCSuperIO/g" \
    -e "s/\$(PRODUCT_BUNDLE_IDENTIFIER)/ru.joedm.SMCSuperIO/g; s/\$(PRODUCT_NAME)/SMCSuperIO/g; s/\$(MODULE_VERSION)/$VERSION/g" \
    "$SRC/Sensors/SMCSuperIO/Info.plist" > "$K/Contents/Info.plist"
plutil -lint "$K/Contents/Info.plist" >/dev/null
clang++ -arch x86_64 -mmacosx-version-min=10.8 -nostdlib -Wl,-kext,-export_dynamic -Wl,-undefined,dynamic_lookup \
  -o "$K/Contents/MacOS/SMCSuperIO" "${OBJS[@]}" "$W/kmod.o" \
  -L"$SDK/Library/x86_64" -lkmodc++ -lkmod "$RES/lib/darwin/libclang_rt.cc_kext.a"
echo "clang: $(clang --version | head -1)"
shasum -a 256 "$K/Contents/MacOS/SMCSuperIO" "$K/Contents/Info.plist"
