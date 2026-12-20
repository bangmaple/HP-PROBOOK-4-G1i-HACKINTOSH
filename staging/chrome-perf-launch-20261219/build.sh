#!/bin/zsh
# Builds "Google Chrome (GPU).app" (ad-hoc signed) into ./build from ./src.
set -euo pipefail
cd "${0:A:h}"
APP="build/Google Chrome (GPU).app"
rm -rf build && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp src/Info.plist "$APP/Contents/Info.plist"
swiftc -O -target x86_64-apple-macos13.0 -o "$APP/Contents/MacOS/chrome-gpu" src/main.swift
codesign -s - -f "$APP"
codesign -v --strict "$APP" && echo "built: $APP"
