#!/bin/bash
# Reproducible build of CoreMonitor.app 1.1.0 + its privileged helper with Command Line Tools only (no Xcode).
# The ThinkBookHWPFix 1.2.0 kext is prebuilt in kext/ (see kext/README section in README.md for its build command).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC="$HERE/src"
OUT="${OUT_DIR:-$HERE}"
APP="$OUT/CoreMonitor.app"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/coremon.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
export ZERO_AR_DATE=1
# build from a fixed relative path so no absolute source paths end up in the binaries
cp "$SRC/app/cm_native.c" "$SRC/app/cm_native.h" "$SRC/app/main.swift" "$SRC/app/perf.swift" "$SRC/helper/cmhelper.c" "$WORK/"
cd "$WORK"
clang -arch x86_64 -mmacosx-version-min=13.0 -O2 -Wall -Wextra -Wno-unused-parameter -c cm_native.c -o cm_native.o
swiftc -swift-version 5 -O -target x86_64-apple-macosx13.0 -import-objc-header cm_native.h \
  -module-name CoreMonitor main.swift perf.swift cm_native.o -o CoreMonitor \
  -framework AppKit -framework SwiftUI -framework ServiceManagement -framework IOKit -framework CoreFoundation \
  -lIOReport -Xlinker -no_adhoc_codesign
clang -arch x86_64 -mmacosx-version-min=13.0 -O2 -Wall -Wextra -Wno-unused-parameter cmhelper.c -o local.hp.coremonitor.helper \
  -framework CoreFoundation -framework IOKit -Xlinker -no_adhoc_codesign
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Library/LaunchServices"
cp CoreMonitor "$APP/Contents/MacOS/CoreMonitor"
cp local.hp.coremonitor.helper "$APP/Contents/Library/LaunchServices/local.hp.coremonitor.helper"
cp "$SRC/app/Info.plist" "$APP/Contents/Info.plist"
cp "$SRC/helper/local.hp.coremonitor.helper.plist" "$APP/Contents/Resources/local.hp.coremonitor.helper.plist"
plutil -lint "$APP/Contents/Info.plist" "$APP/Contents/Resources/local.hp.coremonitor.helper.plist" >/dev/null
printf 'APPL????' > "$APP/Contents/PkgInfo"
codesign --force --sign - --identifier local.hp.coremonitor.helper "$APP/Contents/Library/LaunchServices/local.hp.coremonitor.helper"
codesign --force --sign - --identifier local.hp.CoreMonitor "$APP"
codesign --verify --strict --deep "$APP"
shasum -a 256 "$APP/Contents/MacOS/CoreMonitor" "$APP/Contents/Library/LaunchServices/local.hp.coremonitor.helper"
echo "cdhash: $(codesign -dvvv "$APP" 2>&1 | sed -n 's/^CDHash=//p')"
echo "Built: $APP"
