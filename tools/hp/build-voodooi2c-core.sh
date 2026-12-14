#!/bin/bash
# VoodooI2C master (1b660b6) core + ThinkBook lpss-pm patch (I2C0 8086:7778 LPSS D3 power gating), clang only.
# Output: src/vi2c/core-build/VoodooI2C (binary). Bundled into Honor's VoodooI2C.kext by tools/hp/stage-voodooi2c.sh.
set -euo pipefail
S=~/hackintosh/src/vi2c/VoodooI2C; B=~/hackintosh/src/vi2c/core-build
SDK=~/hackintosh/src/S0ixStandby/MacKernelSDK; RES=$(clang -print-resource-dir)
F=(-arch x86_64 -mmacosx-version-min=10.12 -mkernel -fapple-kext -Os -fno-common -fno-builtin -fno-stack-protector
   -nostdinc -DKERNEL -DKERNEL_PRIVATE -DDRIVER_PRIVATE -D__APPLE_API_PRIVATE -I"$SDK/Headers" -isystem "$RES/include")
rm -rf "$B"; mkdir -p "$B"; cd "$S"
objs=()
shopt -s nullglob; for f in VoodooI2C/VoodooI2C/*/*.cpp "Multitouch Support"/*.cpp "Multitouch Support"/Native/*.cpp Dependencies/helpers.cpp Dependencies/VoodooI2CACPIResourcesParser/*.cpp; do
  o="$B/$(basename "$f" .cpp).o"
  clang++ "${F[@]}" -I"$S/Multitouch Support" -I"$HOME/hackintosh/src/vi2c/VoodooInput/VoodooInput" -std=gnu++11 -fno-exceptions -fno-rtti -fno-threadsafe-statics -fno-use-cxa-atexit -w -c "$f" -o "$o"
  objs+=("$o")
done
cat > "$B/kmod.c" <<'K'
#include <mach/mach_types.h>
extern kern_return_t _start(kmod_info_t *, void *);
extern kern_return_t _stop(kmod_info_t *, void *);
__attribute__((visibility("default"))) KMOD_EXPLICIT_DECL(com.alexandred.VoodooI2C, "2.9.1", _start, _stop)
__private_extern__ kmod_start_func_t *_realmain = 0;
__private_extern__ kmod_stop_func_t *_antimain = 0;
__private_extern__ int _kext_apple_cc = __APPLE_CC__;
K
clang "${F[@]}" -std=gnu99 -c "$B/kmod.c" -o "$B/kmod.o"
clang++ -arch x86_64 -mmacosx-version-min=10.12 -nostdlib -Wl,-kext,-export_dynamic -o "$B/VoodooI2C" "${objs[@]}" "$B/kmod.o" \
  -L"$SDK/Library/x86_64" -lkmodc++ -lkmod "$RES/lib/darwin/libclang_rt.cc_kext.a"
echo "built $B/VoodooI2C ($(stat -f %z "$B/VoodooI2C") bytes)"
