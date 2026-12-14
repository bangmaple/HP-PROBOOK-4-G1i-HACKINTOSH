#!/bin/bash
# sudo bash install-hp-dmic.sh [--restore]
# Internal mic recorded only loud broadband noise (-5 dBFS in a quiet room, no trace of a played 1 kHz tone):
# arldmicd programmed the ThinkBook 14 G7+ DMIC setup (3.84 MHz PDM clock, OSR 80); this HP's NHLT asks for 2.4 MHz,
# CIC 25 x FIR 2. This installs arldmicd built with an NHLT blob loader plus this machine's NHLT DMIC blob, and resets
# the input gain from +48 dB (slider at max) to the +30 dB default. --restore puts the previous daemon back.
set -euo pipefail
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }
HERE="$(cd "$(dirname "$0")" && pwd)"
DST="/Library/Application Support/ArlDmic"
BIN=$(/usr/libexec/PlistBuddy -c 'Print :ProgramArguments:0' /Library/LaunchDaemons/com.thinkbook.arldmicd.plist)
mkdir -p "$DST"
if [ "${1:-}" = --restore ]; then
  [ -f "$DST/arldmicd.orig" ] && cp -p "$DST/arldmicd.orig" "$BIN"; rm -f "$DST/dmic-blob.bin"
else
  [ -f "$DST/arldmicd.orig" ] || cp -p "$BIN" "$DST/arldmicd.orig"
  install -m 755 -o root -g wheel "$HERE/arldmicd" "$BIN"
  install -m 644 -o root -g wheel "$HERE/dmic-blob.bin" "$DST/dmic-blob.bin"
  osascript -e 'set volume input volume 67' 2>/dev/null || true   # 67% of -6..+48 dB = +30 dB
fi
launchctl kickstart -k system/com.thinkbook.arldmicd
killall coreaudiod 2>/dev/null || true
echo "done: $BIN, blob $( [ -f "$DST/dmic-blob.bin" ] && echo NHLT || echo built-in ). Test: ~/hackintosh/tools/mic/miclevel"
