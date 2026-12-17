#!/bin/zsh
# ArlDmic HAL plug-in renamed: CoreAudio input "Internal Microphone (DMIC)" -> "Internal Macbook Microphone".
# Only the two name strings change (device name + data-source item name); the device UID stays
# com.thinkbook.ArlDmic.InternalMicrophone, so the input selection and volume are kept.
#   sudo zsh install-arldmic-name.sh install     # backs up the installed plug-in, copies this one, restarts coreaudiod
#   sudo zsh install-arldmic-name.sh rollback    # puts the backed-up plug-in (02360205) back, restarts coreaudiod
set -euo pipefail
HERE="${0:A:h}"
DST=/Library/Audio/Plug-Ins/HAL/ArlDmic.driver
BIN=Contents/MacOS/ArlDmicDriver
NEW_SHA=1b6754788e33953b5ec1b3d901d9f06e0d873fc28de7b8e01dfd69270931c2eb
OLD_SHA=02360205b81486edc778ec594f67b866ddf950fd0e3048bd177115da90e69a87
BK=/var/db/hp-arldmic-name-backup/ArlDmic.driver
sha() { shasum -a 256 "$1" | awk '{print $1}'; }
[ "$(id -u)" -eq 0 ] || { echo "run with sudo" >&2; exit 1; }
case "${1:-}" in
install)
  [ "$(sha "$HERE/ArlDmic.driver/$BIN")" = "$NEW_SHA" ] || { echo "staged plug-in sha mismatch" >&2; exit 1; }
  if [ ! -d "$BK" ]; then
    [ "$(sha "$DST/$BIN")" = "$OLD_SHA" ] || { echo "installed plug-in is not 02360205; back it up by hand" >&2; exit 1; }
    mkdir -p "${BK:h}"; ditto "$DST" "$BK"
  fi
  rm -rf "$DST"; ditto "$HERE/ArlDmic.driver" "$DST"; chown -R root:wheel "$DST"
  [ "$(sha "$DST/$BIN")" = "$NEW_SHA" ] || { echo "copy failed" >&2; exit 1; }
  killall coreaudiod 2>/dev/null || true
  echo "ArlDmic plug-in 1b675478 installed; coreaudiod restarted (launchd relaunches it)." ;;
rollback)
  [ -d "$BK" ] || { echo "no backup at $BK" >&2; exit 1; }
  rm -rf "$DST"; ditto "$BK" "$DST"; chown -R root:wheel "$DST"
  killall coreaudiod 2>/dev/null || true
  echo "ArlDmic plug-in $(sha "$DST/$BIN" | cut -c1-8) restored; coreaudiod restarted." ;;
*) echo "install | rollback" >&2; exit 2 ;;
esac
