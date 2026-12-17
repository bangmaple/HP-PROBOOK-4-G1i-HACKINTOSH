#!/usr/bin/env bash
# Build HPUnfair.kext (Lilu plugin) with plain clang, no Xcode.
#   MAC_KERNEL_SDK=<MacKernelSDK> LILU_DIR=<Lilu/Lilu> OUT_DIR=<dir> bash build.sh
# Defaults: the pinned trees already on this machine (MacKernelSDK 3f750085, Lilu 1.7.3 05001c39).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SDK="${MAC_KERNEL_SDK:-$HOME/hackintosh/src/S0ixStandby/MacKernelSDK}"
LILU_INC="${LILU_DIR:-$HOME/hackintosh/src/S0ixStandby/Lilu/Lilu}"
VER="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$HERE/Info.plist")"
[ -d "$SDK/Headers" ] || { echo "missing MacKernelSDK at $SDK" >&2; exit 1; }
[ -f "$LILU_INC/Library/plugin_start.cpp" ] || { echo "missing Lilu source at $LILU_INC" >&2; exit 1; }
RES="$(clang -print-resource-dir)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/hpunfair-build.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
FLAGS=(
  -arch x86_64 -mmacosx-version-min=10.15 -mkernel -fapple-kext -Os
  -fno-common -fno-builtin -fno-stack-protector -nostdinc
  -DKERNEL -DKERNEL_PRIVATE -DDRIVER_PRIVATE -D__APPLE_API_PRIVATE
  -DPRODUCT_NAME=HPUnfair -DMODULE_VERSION="$VER"
  -ffile-prefix-map="$HERE"=. -ffile-prefix-map="$LILU_INC"=Lilu -ffile-prefix-map="$SDK"=MacKernelSDK
  -ffile-prefix-map="$WORK"=work
  -isystem "$LILU_INC" -I"$SDK/Headers" -isystem "$RES/include"
)
CXXFLAGS=(
  -std=c++14 -Wall -Wextra -Werror -Wno-macro-redefined -Wno-unused-parameter
  -Wframe-larger-than=1536
  -fno-exceptions -fno-rtti -fno-threadsafe-statics -fno-use-cxa-atexit
  -Wno-deprecated-declarations -Wno-inconsistent-missing-override
)
clang++ "${FLAGS[@]}" "${CXXFLAGS[@]}" -c "$HERE/HPUnfair.cpp" -o "$WORK/HPUnfair.o"
clang++ "${FLAGS[@]}" "${CXXFLAGS[@]}" -c "$LILU_INC/Library/plugin_start.cpp" -o "$WORK/plugin_start.o"
cat > "$WORK/kmod.c" <<KMOD
#include <mach/mach_types.h>
extern kern_return_t HPUnfair_kern_start(kmod_info_t *ki, void *d);
extern kern_return_t HPUnfair_kern_stop(kmod_info_t *ki, void *d);
__attribute__((visibility("default"))) KMOD_EXPLICIT_DECL(org.hpprobook.HPUnfair, "$VER", HPUnfair_kern_start, HPUnfair_kern_stop)
__private_extern__ kmod_start_func_t *_realmain = HPUnfair_kern_start;
__private_extern__ kmod_stop_func_t  *_antimain = HPUnfair_kern_stop;
__private_extern__ int _kext_apple_cc = __APPLE_CC__;
KMOD
clang "${FLAGS[@]}" -c "$WORK/kmod.c" -o "$WORK/kmod.o"
OUT_DIR="${OUT_DIR:-$HERE/../build}"
KEXT="$OUT_DIR/HPUnfair.kext"
rm -rf "$KEXT"; mkdir -p "$KEXT/Contents/MacOS"
cp "$HERE/Info.plist" "$KEXT/Contents/Info.plist"
plutil -lint "$KEXT/Contents/Info.plist" >/dev/null
( cd "$WORK" && clang++ -arch x86_64 -mmacosx-version-min=10.15 -nostdlib -Wl,-kext,-export_dynamic \
  -Wl,-undefined,dynamic_lookup \
  -o "$KEXT/Contents/MacOS/HPUnfair" HPUnfair.o plugin_start.o kmod.o \
  -L"$SDK/Library/x86_64" -lkmodc++ -lkmod "$RES/lib/darwin/libclang_rt.cc_kext.a" )
codesign --force --sign - "$KEXT" 2>/dev/null
shasum -a 256 "$KEXT/Contents/MacOS/HPUnfair"
echo "Built: $KEXT ($VER)"
