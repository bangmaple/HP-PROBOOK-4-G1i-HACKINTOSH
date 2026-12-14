#!/bin/bash
# One diagnostic boot of the media GT (GT1 = VCS/VECS video engines) on the already-installed safety core 8d7fc44f.
# Nothing is copied, no KC is rebuilt, no config.plist / OCBOOT is touched: only NVRAM xegfx-media-gt changes.
#   bash install-gt1-retry.sh status         read-only (no sudo)
#   sudo bash install-gt1-retry.sh arm       xegfx-media-gt=1 (one-shot: the kernel writes it back to 2 during that boot)
#   sudo bash install-gt1-retry.sh on        xegfx-media-gt=3 (every boot) - only accepted when THIS boot has GT1 up
#   sudo bash install-gt1-retry.sh off       xegfx-media-gt=2 (the state the kernel leaves after a one-shot)
# After the armed boot (any outcome): bash collect-gt1.sh   (read-only; writes gt1-<time>.log next to this script)
# Full rollback of the video core: sudo bash ~/hackintosh/usb/arc-xegfx/install-video-system.sh --off (core 8d5cb711)
set -euo pipefail
DST=/Library/Extensions/XeGfx.kext/Contents/MacOS/XeGfx
WANT=8d7fc44f11c112fae914ed27af6700888191f1243041384d3c8dd7bbcb0e8a56   # sha256 prefix of the GT1 safety core (67b32cb flush+diag, b2b71ec non-fatal drop, 4ba525a PM restore)
need_root() { [ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }; }
gtdict() { ioreg -l -w0 -r -c XeGfxResident | grep -o '"XeGfxGt" = {[^}]*}' || echo "no XeGfxGt"; }
check_core() {
  local s; s=$(shasum -a 256 "$DST" | awk '{print $1}')
  [ "$s" = "$WANT" ] || { echo "installed core sha $s is not the safety core $WANT - refusing (a GT1 failure on older cores wedges the GPU)" >&2; exit 1; }
  for m in 'XeGfx M1 diag: params' 'dropping the media GT' 'GT1 power management restored'; do
    grep -aq "$m" "$DST" || { echo "core lacks '$m'" >&2; exit 1; }; done
}
case "${1:-status}" in
status)
  echo "core sha: $(shasum -a 256 "$DST" | awk '{print $1}') (want $WANT)"
  echo "xegfx-media-gt: $(nvram xegfx-media-gt 2>/dev/null | awk '{print $2}' || echo unset)"
  echo "xegfx-vt-oop:   $(nvram xegfx-vt-oop 2>/dev/null | awk '{print $2}' || echo unset)"
  gtdict ;;
arm)
  need_root; check_core
  if nvram xegfx-vt-oop >/dev/null 2>&1; then echo "note: xegfx-vt-oop is set; it is harmless (nub needs GT1) but test in-process first"; fi
  nvram xegfx-media-gt=%01%00%00%00
  nvram xegfx-media-gt
  echo "Armed for ONE boot. Prefer a full shutdown + cold boot (the PL4 100 MHz clamp slows GuC load). Then run collect-gt1.sh." ;;
on)
  need_root; check_core
  d=$(gtdict)
  echo "$d" | grep -q '"gts"=2' && echo "$d" | grep -q '"wedged"=0' && echo "$d" | grep -q '"media-gt-on"=1' \
    || { echo "GT1 is not up in this boot ($d) - not enabling it permanently" >&2; exit 1; }
  nvram xegfx-media-gt=%03%00%00%00; nvram xegfx-media-gt ;;
off)
  need_root; nvram xegfx-media-gt=%02%00%00%00; nvram xegfx-media-gt ;;
*) sed -n 2,10p "$0"; exit 1 ;;
esac
