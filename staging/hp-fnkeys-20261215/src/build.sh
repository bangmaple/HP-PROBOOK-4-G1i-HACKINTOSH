#!/bin/bash
# Build everything for hp-fnkeys into $1 (default ./out). Reproducible: run twice, compare SHA256SUMS.
set -euo pipefail
SRC="$(cd "$(dirname "$0")" && pwd)"; OUT="${1:-$SRC/out}"; mkdir -p "$OUT"
IASL="${IASL:-$SRC/acpica-2016/generate/unix/bin/iasl}"
CF=(-O2 -Wall -Werror -mmacosx-version-min=13.0 -arch x86_64 -ffile-prefix-map="$SRC"=.)
cd "$SRC"
clang "${CF[@]}" -fobjc-arc -o "$OUT/hpfnkeysd" hpfnkeysd.m \
  -sectcreate __TEXT __info_plist Info.plist \
  -framework Foundation -framework AppKit -framework CoreWLAN -framework CoreAudio -framework IOKit \
  -framework IOBluetooth -framework ApplicationServices
clang "${CF[@]}" -o "$OUT/acpinotify-watch" acpinotify-watch.c -framework IOKit -framework CoreFoundation
clang "${CF[@]}" -o "$OUT/ps2logscan" ps2logscan.c -framework IOKit -framework CoreFoundation
codesign -f -s - -i org.hp.hpfnkeys "$OUT/hpfnkeysd" 2>/dev/null
codesign -f -s - -i org.hp.acpinotify-watch "$OUT/acpinotify-watch" 2>/dev/null
codesign -f -s - -i org.hp.ps2logscan "$OUT/ps2logscan" 2>/dev/null
: > "$OUT/iasl.log"
for T in SSDT-HPFNKEYS SSDT-HPFNKEYS-PROBE; do
  cp "$T.dsl" "$OUT/"
  "$IASL" -vs -p "$OUT/$T" "$T.dsl" >> "$OUT/iasl.log" 2>&1 || { cat "$OUT/iasl.log"; exit 1; }
done
grep -E "Compilation complete" "$OUT/iasl.log"
( cd "$OUT" && shasum -a 256 hpfnkeysd acpinotify-watch ps2logscan SSDT-HPFNKEYS.aml SSDT-HPFNKEYS-PROBE.aml > SHA256SUMS && cat SHA256SUMS )
