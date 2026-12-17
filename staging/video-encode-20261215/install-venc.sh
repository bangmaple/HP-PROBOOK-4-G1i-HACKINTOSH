#!/bin/bash
# IntelXe VideoToolbox HARDWARE ENCODE (H.264, HEVC Main/Main10, AV1 opt-in) for the Arc 140T, macOS 26.7.3.
#   bash install-venc.sh status            read-only state (no sudo)
#   sudo bash install-venc.sh files        install the three libraries; every encoder switch stays OFF (inert)
#   sudo bash install-venc.sh flag on|off  enable-venc: register the H.264 + HEVC encoders in new processes
#   sudo bash install-venc.sh av1 on|off   enable-venc-av1: also register AV1 (only after run-e2e.sh av1 passed)
#   sudo bash install-venc.sh --restore    flags off, new files removed, the saved libintelxeav1dec.dylib put back
# One change per boot: files -> reboot -> run-e2e.sh system-off -> flag on -> reboot -> run-e2e.sh system -> (av1 on).
# Prerequisite: the idr-fixed XeGfx core (usb/arc-xegfx/video/core-idrfix) installed and booted. With the 12-15 core
# (UUID AF2D83F0-...) an invalid DRM_IOCTL_SYNCOBJ_DESTROY from ANY Vulkan client panics the kernel.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
GB=/Library/GPUBundles/xemtl
SAVE=/var/db/hp-xegfx-video-encode
DEC=libintelxeav1dec.dylib; ENC=libintelxevenc.dylib; ANV=libvulkan_intel_venc.dylib
FLAG=$GB/enable-venc; FLAG_AV1=$GB/enable-venc-av1
BAD_CORE=AF2D83F0-2B85-34BE-8697-674962062233
# libintelxeav1dec.dylib builds this one may replace: Dec 14 system build, and its 12-15 loader-lock deadlock fix
KNOWN_DEC="3bf5c72616dbee84 374d286acd0d81dd"
need_root() { [ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }; }
sha() { shasum -a 256 "$1" | cut -c1-64; }
sha16() { shasum -a 256 "$1" | cut -c1-16; }
verify() {   # the staged files against SHA256SUMS
  (cd "$HERE" && shasum -a 256 -c SHA256SUMS --quiet) || { echo "SHA256SUMS mismatch: staged files changed" >&2; exit 1; }
}
core_uuid() { kextstat -l -b org.watchthelight.XeGfx 2>/dev/null | awk '{for(i=1;i<=NF;i++) if ($i ~ /^[0-9A-F-]{36}$/) print $i}' | head -1; }
mine() { [ -f "$GB/$DEC" ] && [ "$(sha "$GB/$DEC")" = "$(sha "$HERE/lib/$DEC")" ]; }
case "${1:-status}" in
status)
  echo "XeGfx core UUID: $(core_uuid)$([ "$(core_uuid)" = "$BAD_CORE" ] && echo '  <- 12-15 core WITHOUT the idr fix: do not enable')"
  for f in $DEC $ENC $ANV libdrm.2.dylib libvulkan_intel.dylib libavcodec.63.dylib; do
    if [ -f "$GB/$f" ]; then printf '  %-28s %s %s\n' "$f" "$(sha16 "$GB/$f")" "$(stat -f '%Su:%Sg %Sp' "$GB/$f")"; else printf '  %-28s absent\n' "$f"; fi
  done
  mine && echo "  $DEC is this stage's build" || echo "  $DEC is NOT this stage's build"
  for f in "$FLAG" "$FLAG_AV1"; do [ -e "$f" ] && echo "  $(basename "$f"): ON" || echo "  $(basename "$f"): off"; done
  [ -d "$SAVE" ] && ls -l "$SAVE" | sed 's/^/  saved: /' || true ;;
files)
  need_root; verify
  [ "$(core_uuid)" != "$BAD_CORE" ] || { echo "the running XeGfx core is the 12-15 build without the idr fix; install core-idrfix first" >&2; exit 1; }
  for f in libdrm.2.dylib libavcodec.63.dylib libavutil.61.dylib libvulkan_intel.dylib; do
    [ -f "$GB/$f" ] || { echo "$GB/$f missing: the Arc140T stack / install-video.sh userland first" >&2; exit 1; }; done
  [ "$(sha "$GB/libdrm.2.dylib")" = "$(sha "$HERE/lib/libdrm.2.dylib")" ] || { echo "installed libdrm.2.dylib differs from the one this stage was built and tested against" >&2; exit 1; }
  if [ -f "$GB/$DEC" ] && ! mine; then
    cur=$(sha16 "$GB/$DEC")
    case " $KNOWN_DEC " in *" $cur "*) ;; *) echo "installed $DEC ($cur) is an unknown build: rebuild this stage on top of it (src/vt/build-vt.sh)" >&2; exit 1;; esac
    mkdir -p "$SAVE"; [ -f "$SAVE/$DEC" ] || { cp -p "$GB/$DEC" "$SAVE/$DEC"; echo "saved installed $DEC ($cur) to $SAVE/$DEC"; }
  fi
  rm -f "$FLAG" "$FLAG_AV1"
  for f in $ANV $ENC $DEC; do install -o root -g wheel -m 755 "$HERE/lib/$f" "$GB/$f.new"; mv -f "$GB/$f.new" "$GB/$f"; done
  echo "installed $ANV $ENC $DEC (encoders stay off until 'flag on'). Reboot, then: bash test/run-e2e.sh system-off" ;;
flag)
  need_root
  case "${2:-}" in
  on)  [ "$(core_uuid)" != "$BAD_CORE" ] || { echo "core without the idr fix: refusing" >&2; exit 1; }
       mine && [ -f "$GB/$ENC" ] && [ -f "$GB/$ANV" ] || { echo "run 'files' first" >&2; exit 1; }
       install -o root -g wheel -m 644 /dev/null "$FLAG"; echo "enable-venc ON: new processes register H.264 + HEVC (reboot per the one-change rule)" ;;
  off) rm -f "$FLAG" "$FLAG_AV1"; echo "enable-venc off (new processes register no IntelXe encoder)" ;;
  *) echo "flag on|off" >&2; exit 2 ;;
  esac ;;
av1)
  need_root
  case "${2:-}" in
  on)  [ -e "$FLAG" ] || { echo "turn 'flag on' first" >&2; exit 1; }
       install -o root -g wheel -m 644 /dev/null "$FLAG_AV1"; echo "enable-venc-av1 ON" ;;
  off) rm -f "$FLAG_AV1"; echo "enable-venc-av1 off" ;;
  *) echo "av1 on|off" >&2; exit 2 ;;
  esac ;;
--restore|restore)
  need_root
  rm -f "$FLAG" "$FLAG_AV1" "$GB/$ENC" "$GB/$ANV"
  if [ -f "$SAVE/$DEC" ]; then install -o root -g wheel -m 755 "$SAVE/$DEC" "$GB/$DEC"; echo "restored $DEC ($(sha16 "$GB/$DEC"))"
  else echo "no saved $DEC (none was replaced)"; fi
  echo "encoders removed; new processes are back to Apple's software encoders" ;;
*) sed -n 2,8p "$0"; exit 2 ;;
esac
