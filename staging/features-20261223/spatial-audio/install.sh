#!/bin/bash
# Spatial Audio + head tracking for AirPods: turns on one macOS feature flag.
# Usage: install.sh status | install | rollback   (install/rollback need sudo)
# Touches only $DIR/BluetoothFeatures.plist. Nothing on OCBOOT, no kext, no boot-arg.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=${SA_ROOT:-}                       # offline tests only: a fake root directory
BASE=$ROOT/Library/Preferences/FeatureFlags
DIR=$BASE/Domain
F=$DIR/BluetoothFeatures.plist
BK=$BASE/.spatial-audio-20261223
KEY=ForceSpatialAudioMacOSSupport
PB=/usr/libexec/PlistBuddy
die() { echo "ERROR: $*" >&2; exit 1; }
flag() { [ -f "$F" ] && $PB -c "Print :$KEY:Enabled" "$F" 2>/dev/null || echo "not set"; }
own() { [ -n "$ROOT" ] || chown root:wheel "$1"; chmod "$2" "$1"; }
sha() { shasum -a 256 "$1" | cut -d' ' -f1; }
nolinks() { for p in "$BASE" "$DIR" "$F" "$BK"; do [ ! -L "$p" ] || die "$p is a symlink"; done; }
needroot() { [ -n "$ROOT" ] || [ "$(id -u)" = 0 ] || die "run with sudo"; }

case "${1:-status}" in
status)
  echo "file:    $F ($([ -f "$F" ] && echo present || echo absent))"
  echo "in file: $(flag)"
  [ -n "$ROOT" ] || echo "running: $("$HERE/flagcheck")   (1 = macOS sees the flag; changes only after a reboot)"
  [ -d "$BK" ] && echo "backup:  $BK ($(cat "$BK/state"))" || echo "backup:  none (not installed by this kit)"
  ;;
install)
  needroot; nolinks
  [ ! -e "$BK" ] || die "already installed; run rollback first"
  [ "$(flag)" != true ] || die "flag is already on, set by something else; nothing to do"
  if [ -d "$DIR" ]; then hadfile=nofile; else hadfile=nodir; fi
  [ ! -d "$BASE" ] && hadfile=nobase
  mkdir -p "$DIR"; [ "$hadfile" = nobase ] && own "$BASE" 755; [ "$hadfile" = nobase ] || [ "$hadfile" = nodir ] && own "$DIR" 755
  TMP=$(mktemp "$DIR/.bf.XXXXXX"); trap 'rm -f "$TMP"' EXIT
  if [ -f "$F" ]; then
    hadfile=file; plutil -lint -s "$F" || die "existing plist is damaged"
    cp "$F" "$TMP"
  else
    plutil -create xml1 "$TMP"
  fi
  $PB -c "Print :$KEY" "$TMP" >/dev/null 2>&1 && $PB -c "Delete :$KEY" "$TMP"
  $PB -c "Add :$KEY dict" -c "Add :$KEY:Enabled bool true" "$TMP" >/dev/null
  plutil -lint -s "$TMP" || die "new plist invalid"
  mkdir "$BK"; own "$BK" 755
  [ "$hadfile" = file ] && cp -p "$F" "$BK/original.plist"
  sha "$TMP" > "$BK/installed.sha256"; echo "$hadfile" > "$BK/state"
  own "$TMP" 644; mv -f "$TMP" "$F"; trap - EXIT
  [ "$(flag)" = true ] || die "read-back failed; run rollback"
  echo "OK. Reboot, then run: bash $HERE/install.sh status"
  ;;
rollback)
  needroot; nolinks
  [ -f "$BK/state" ] || die "no backup from this kit"
  st=$(cat "$BK/state")
  if [ -f "$F" ] && [ "$(sha "$F")" != "$(cat "$BK/installed.sha256")" ]; then
    # Someone changed the file after us: remove only our key.
    $PB -c "Delete :$KEY" "$F" 2>/dev/null || true
    echo "file was changed after install: removed only $KEY"
  elif [ "$st" = file ]; then
    cp -p "$BK/original.plist" "$F.tmp"; mv -f "$F.tmp" "$F"
  else
    rm -f "$F"
  fi
  rm -f "$BK/original.plist" "$BK/installed.sha256" "$BK/state"; rmdir "$BK"
  case "$st" in nodir) rmdir "$DIR" 2>/dev/null || true;; nobase) rmdir "$DIR" "$BASE" 2>/dev/null || true;; esac
  echo "OK. Reboot to finish."
  ;;
*) die "usage: $0 status|install|rollback";;
esac
