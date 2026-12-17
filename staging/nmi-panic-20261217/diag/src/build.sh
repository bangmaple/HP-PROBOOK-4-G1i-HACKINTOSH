#!/usr/bin/env bash
# Reproducible build of IPIProbe.kext (Command Line Tools). Same recipe as IntelHybridCores build-repro.sh.
# DEPS (default: ~/hackintosh/src/kext-audit/IntelHybridCores/deps) holds MacKernelSDK and Lilu.kext.
# Usage: bash build.sh [outdir, default ./build]
set -euo pipefail
S=$(cd "$(dirname "$0")" && pwd); OUT=${1:-$S/build}
DEPS=${DEPS:-$HOME/hackintosh/src/kext-audit/IntelHybridCores/deps}
SDK=$(cd "$DEPS/MacKernelSDK" && pwd -P); LILU=$DEPS/Lilu.kext/Contents/Resources
[ -d "$SDK" ] && [ -d "$LILU" ] || { echo "missing $SDK or $LILU"; exit 1; }
W=$(mktemp -d); W=$(cd "$W" && pwd -P); trap 'rm -rf "$W"' EXIT; cd "$W"
NAME=IPIProbe; BID=org.hp.IPIProbe; VER=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$S/Info.plist")
FLAGS=(-arch x86_64 -mkernel -nostdinc -fno-builtin -fno-common -fno-stack-protector -mmacosx-version-min=13.0 -mmmx -msse -msse2
       -DKERNEL -DKERNEL_PRIVATE -DDRIVER_PRIVATE -DAPPLE -DNeXT -DPRODUCT_NAME=$NAME -DMODULE_VERSION=$VER
       -isystem $SDK/Headers -I$LILU -O2 -ffile-prefix-map=$W=. -ffile-prefix-map=$S=. -ffile-prefix-map=$SDK=sdk -ffile-prefix-map=$DEPS=deps)
cat > info.c <<EOC
#include <mach/mach_types.h>
#include <mach/kmod.h>
extern kern_return_t ${NAME}_kern_start(kmod_info_t *ki, void *data);
extern kern_return_t ${NAME}_kern_stop(kmod_info_t *ki, void *data);
__attribute__((visibility("default"))) KMOD_EXPLICIT_DECL($BID, "$VER", ${NAME}_kern_start, ${NAME}_kern_stop)
__private_extern__ kmod_start_func_t *_realmain = 0;
__private_extern__ kmod_stop_func_t *_antimain = 0;
__private_extern__ int _kext_apple_cc = __APPLE_CC__;
EOC
clang "${FLAGS[@]}" -c info.c -o info.o
CXX=(-std=gnu++17 -nostdinc++ -fno-exceptions -fno-rtti -fapple-kext -Wall -Werror -Wno-deprecated-declarations -Wno-unused-parameter)
clang++ "${FLAGS[@]}" "${CXX[@]}" -c "$S/IPIProbe.cpp" -o p.o
clang++ "${FLAGS[@]}" "${CXX[@]}" -Wno-error -c $LILU/Library/plugin_start.cpp -o plugin_start.o
K=$NAME.kext; mkdir -p $K/Contents/MacOS; cp "$S/Info.plist" $K/Contents/
clang++ -arch x86_64 -mkernel -nostdlib -static -Xlinker -kext -Xlinker -export_dynamic -mmacosx-version-min=13.0 \
  info.o p.o plugin_start.o $SDK/Library/x86_64/libkmod.a -lcc_kext -o $K/Contents/MacOS/$NAME
strip -S -x $K/Contents/MacOS/$NAME; codesign -f -s - $K >/dev/null 2>&1 || true
plutil -lint $K/Contents/Info.plist >/dev/null
mkdir -p "$OUT"; rm -rf "$OUT/$K"; cp -R $K "$OUT/"; echo "$OUT/$K"; shasum -a 256 "$OUT/$K/Contents/MacOS/$NAME" | cut -c1-64
