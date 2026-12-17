#!/usr/bin/env bash
# Build A2 CpuTopologyRebuild with CLT clang (no Xcode). Usage: SRC=<cpp> VER=<x.y.z> OUT_DIR=<dir> bash build.sh
# SDK: MacKernelSDK @429305c (src/ForbiddenItlwm-6g/MacKernelSDK); Lilu headers 1.7.3 (src/S0ixStandby/Lilu/Lilu).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SDK="${MAC_KERNEL_SDK:-/Users/bangmaple/hackintosh/src/ForbiddenItlwm-6g/MacKernelSDK}"
LILU_INC="${LILU_DIR:-/Users/bangmaple/hackintosh/src/S0ixStandby/Lilu/Lilu}"
SRC="${SRC:-$HERE/CpuTopologyRebuild.cpp}"; VER="${VER:-2.2.1}"; OUT_DIR="${OUT_DIR:-$HERE/build}"
RES="$(clang -print-resource-dir)"; WORK="$(mktemp -d "${TMPDIR:-/tmp}/a2ctr.XXXXXX")"; trap 'rm -rf "$WORK"' EXIT
FLAGS=(-arch x86_64 -mmacosx-version-min=10.15 -mkernel -fapple-kext -Os -fno-common -fno-builtin -nostdinc
  -DKERNEL -DKERNEL_PRIVATE -DDRIVER_PRIVATE -D__APPLE_API_PRIVATE -DPRODUCT_NAME=CpuTopologyRebuild -DMODULE_VERSION=$VER
  -ffile-prefix-map="$HERE"=. -I"$HERE" -isystem "$LILU_INC" -I"$SDK/Headers" -isystem "$RES/include")
CXXFLAGS=(-std=c++14 -Wall -Wno-unused-parameter -Wno-macro-redefined -Wno-deprecated-declarations
  -Wno-inconsistent-missing-override -fno-exceptions -fno-rtti -fno-threadsafe-statics -fno-use-cxa-atexit)
cp "$SRC" "$WORK/CpuTopologyRebuild.cpp"; cp "$HERE/CpuTopologyRebuild.h" "$WORK/"
clang++ "${FLAGS[@]}" "${CXXFLAGS[@]}" -c "$WORK/CpuTopologyRebuild.cpp" -o "$WORK/ctr.o"
cat > "$WORK/kmod.c" <<K
#include <mach/mach_types.h>
extern kern_return_t _start(kmod_info_t *ki, void *data);
extern kern_return_t _stop(kmod_info_t *ki, void *data);
__attribute__((visibility("default"))) KMOD_EXPLICIT_DECL(org.b00t0x.CpuTopologyRebuild, "$VER", _start, _stop)
__private_extern__ kmod_start_func_t *_realmain = 0;
__private_extern__ kmod_stop_func_t  *_antimain = 0;
__private_extern__ int _kext_apple_cc = __APPLE_CC__;
K
clang "${FLAGS[@]}" -c "$WORK/kmod.c" -o "$WORK/kmod.o"
KEXT="$OUT_DIR/CpuTopologyRebuild.kext"; rm -rf "$KEXT"; mkdir -p "$KEXT/Contents/MacOS"
cp "$HERE/Info.plist.installed" "$KEXT/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$VER" "$KEXT/Contents/Info.plist"
plutil -replace CFBundleShortVersionString -string "$VER" "$KEXT/Contents/Info.plist"
clang++ -arch x86_64 -mmacosx-version-min=10.15 -nostdlib -Wl,-kext -Wl,-export_dynamic -Wl,-undefined,dynamic_lookup \
  -o "$KEXT/Contents/MacOS/CpuTopologyRebuild" "$WORK/ctr.o" "$WORK/kmod.o" \
  -L"$SDK/Library/x86_64" -lkmodc++ -lkmod "$RES/lib/darwin/libclang_rt.cc_kext.a"
strip -x "$KEXT/Contents/MacOS/CpuTopologyRebuild" 2>/dev/null || true
codesign --force --sign - "$KEXT" 2>/dev/null
shasum -a 256 "$KEXT/Contents/MacOS/CpuTopologyRebuild"
