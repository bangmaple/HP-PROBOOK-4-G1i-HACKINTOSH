#!/bin/bash
# Build only the VoodooPS2Controller executable with Command Line Tools (no Xcode).
# usage: build_controller.sh <src-root> <out-exe> <module-version>
# src-root: VoodooPS2 tree containing VoodooPS2Controller/ ; SDK: $SDK (default: <this tree>/MacKernelSDK)
set -euo pipefail
SRC=$(cd "$1" && pwd); OUT=$2; VER=$3
HERE=$(cd "$(dirname "$0")/.." && pwd)
SDK=${SDK:-$HERE/MacKernelSDK}
OBJ=$(mktemp -d /tmp/vps2obj.XXXXXX)
ID=as.acidanthera.driver.VoodooPS2Controller
cat > "$OBJ/_info.cpp" <<EOT
#include <mach/mach_types.h>
#include <mach/kmod.h>
extern "C" {
extern kern_return_t _start(kmod_info_t *, void *);
extern kern_return_t _stop(kmod_info_t *, void *);
KMOD_EXPLICIT_DECL($ID, "$VER", _start, _stop)
__attribute__((visibility("hidden"))) kmod_start_func_t *_realmain = 0;
__attribute__((visibility("hidden"))) kmod_stop_func_t *_antimain = 0;
__attribute__((visibility("hidden"))) int _kext_apple_cc = __APPLE_CC__;
}
EOT
CFLAGS=(-arch x86_64 -Os -g0 -mmacosx-version-min=10.10 -mkernel -nostdinc -fno-builtin -fno-common
  -DKERNEL -DKERNEL_PRIVATE -DDRIVER_PRIVATE -DAPPLE -DNeXT '-DLOGNAME="hp"'
  -fno-stack-protector -fvisibility=hidden -fvisibility-inlines-hidden
  -x c++ -std=gnu++14 -fapple-kext -fno-exceptions -fno-rtti -Wno-deprecated-register -Wno-inconsistent-missing-override
  "-ffile-prefix-map=$SRC=." -I"$SDK/Headers" -iquote "$SRC/VoodooPS2Controller")
objs=()
for f in "$SRC"/VoodooPS2Controller/*.cpp "$OBJ/_info.cpp"; do
  o="$OBJ/$(basename "$f" .cpp).o"
  if [ "$f" = "$OBJ/_info.cpp" ]; then
    # kmod_info must stay exported (default visibility) or -dead_strip drops it and the kext cannot load
    xcrun clang $(printf '%s\n' "${CFLAGS[@]}" | grep -vE '^-fvisibility') -c "$f" -o "$o"
  else
    xcrun clang "${CFLAGS[@]}" -c "$f" -o "$o"
  fi
  objs+=("$o")
done
mkdir -p "$(dirname "$OUT")"
xcrun clang++ -arch x86_64 -mmacosx-version-min=10.10 -nostdlib -Xlinker -kext -Xlinker -no_fixup_chains -Xlinker -dead_strip \
  -lkmodc++ -lkmod -lcc_kext -o "$OUT" "${objs[@]}"
xcrun strip -x "$OUT" 2>/dev/null || true
# fail on undefined methods of classes this kext defines (vtable slot -> nowhere)
own=$(nm -m "$OUT" | sed -nE 's/.*\(__DATA(_CONST)?,__const\) (non-)?external __ZTV([0-9]+[A-Za-z_][A-Za-z0-9_]*)$/\3/p')
for c in $own; do if nm -u "$OUT" | grep -qE "^__ZN?K?$c"; then echo "undefined method of own class $c"; nm -u "$OUT" | grep -E "^__ZN?K?$c"; exit 1; fi; done
nm -m "$OUT" | grep -q ' external _kmod_info$' || { echo "kmod_info missing/not external"; exit 1; }
strings "$OUT" | grep -qx "$VER" || { echo "version $VER not embedded"; exit 1; }
rm -rf "$OBJ"
shasum -a 256 "$OUT"
