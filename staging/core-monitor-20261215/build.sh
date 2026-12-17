#!/bin/bash
# Reproducible build of CoreMonitor.app with Command Line Tools only (no Xcode): clang + swiftc + ad-hoc codesign.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC="$HERE/src"
OUT="${OUT_DIR:-$HERE}"
APP="$OUT/CoreMonitor.app"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/coremon.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
export ZERO_AR_DATE=1
# build from a fixed relative path so no absolute source paths end up in the binary
cp "$SRC/cm_native.c" "$SRC/cm_native.h" "$SRC/main.swift" "$WORK/"
cd "$WORK"
clang -arch x86_64 -mmacosx-version-min=13.0 -O2 -Wall -Wextra -Wno-unused-parameter -c cm_native.c -o cm_native.o
swiftc -swift-version 5 -O -target x86_64-apple-macosx13.0 -import-objc-header cm_native.h \
  -module-name CoreMonitor main.swift cm_native.o -o CoreMonitor \
  -framework AppKit -framework SwiftUI -framework ServiceManagement -framework IOKit -framework CoreFoundation \
  -lIOReport -Xlinker -no_adhoc_codesign
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp CoreMonitor "$APP/Contents/MacOS/CoreMonitor"
cp "$SRC/Info.plist" "$APP/Contents/Info.plist"
plutil -lint "$APP/Contents/Info.plist" >/dev/null
printf 'APPL????' > "$APP/Contents/PkgInfo"
codesign --force --sign - --identifier local.hp.CoreMonitor "$APP"
codesign --verify --strict "$APP"
shasum -a 256 "$APP/Contents/MacOS/CoreMonitor"
echo "Built: $APP"
