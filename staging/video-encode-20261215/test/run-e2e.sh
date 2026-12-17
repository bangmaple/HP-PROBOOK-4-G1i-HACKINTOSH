#!/bin/bash
# run-e2e.sh <mode>: end-to-end checks of the IntelXe VideoToolbox hardware encoders. No sudo; nothing is installed.
#   inproc      BEFORE installing anything: the staged lib/ in this process only (INTELXE_ANV + --lib).
#               probe, H.264 (2 B / no reorder), HEVC Main (7 B pyramid / no reorder / CBR realtime), HEVC Main10,
#               4K, AVAssetWriter .mov round trip; each decoded and compared with its source.
#   av1         AV1 Main 8-bit and 10-bit, staged lib/, decoded by the IntelXe AV1 decoder (staged libintelxeav1dec).
#               Upstream marks AV1 VDEnc "only validated on DG2": run this alone, after inproc passed.
#   system-off  after 'install-venc.sh files' + reboot: encoders must NOT be registered yet (flag off).
#   system      after 'install-venc.sh flag on' + reboot: the encoders come from the installed auto-registration
#               (no --lib, no env): RequireHardwareAcceleratedVideoEncoder sessions, VideoToolbox's own pick.
# Output and logs: $OUT (default ~/venc-e2e-<time>). Exit status 0 = every check passed.
# REQUIRES the idr-fixed XeGfx core: with the 12-15 core (UUID below) any Vulkan client that sends the kernel an
# invalid syncobj destroy panics the machine (Kernel-2026-12-15-045118.panic). XE_IDRFIX_OK=1 overrides the check.
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"; L="$(cd "$HERE/../lib" && pwd)"
OUT=${OUT:-$HOME/venc-e2e-$(date +%Y%m%d-%H%M%S)}; mkdir -p "$OUT"
BAD_CORE=AF2D83F0-2B85-34BE-8697-674962062233
MODE=${1:-}
core=$(kextstat -l -b org.watchthelight.XeGfx 2>/dev/null | awk '{for(i=1;i<=NF;i++) if ($i ~ /^[0-9A-F-]{36}$/) print $i}' | head -1)
if [ "$core" = "$BAD_CORE" ] && [ "${XE_IDRFIX_OK:-0}" != 1 ]; then
  echo "running XeGfx core $core is the 12-15 build without the idr_remove fix: install core-idrfix first" >&2; exit 3; fi
[ -n "$core" ] || { echo "XeGfx not loaded" >&2; exit 3; }
pass=0; fail=0
note() { echo "$*" | tee -a "$OUT/summary.txt"; }
klog() {   # XeGfx kernel messages since the step started that look like trouble (sender-limited: no other subsystems)
  /usr/bin/log show --start "$1" --predicate 'sender == "XeGfx"' --style compact 2>/dev/null |
    grep -i -w -E "hang|reset|wedged|fault|timeout|timed out|GuC|banned|error" | grep -v -E "^Timestamp|Filtering" | head -20
}
step() {   # step <name> <expect: ok-regex> <cmd...>
  local name=$1 expect=$2; shift 2
  local t0; t0=$(date '+%Y-%m-%d %H:%M:%S')
  echo "== $name" >> "$OUT/log.txt"; echo "\$ $*" >> "$OUT/log.txt"
  "$@" > "$OUT/$name.txt" 2>&1; local rc=$?
  cat "$OUT/$name.txt" >> "$OUT/log.txt"
  sleep 3
  local k; k=$(klog "$t0")
  if [ -n "$k" ]; then echo "$k" > "$OUT/$name.klog"; fi
  local ok=1 re rest="$expect"   # expect: regexes joined by ' && '; a leading ! means "must not appear"
  while [ -n "$rest" ]; do
    re=${rest%% && *}; [ "$re" = "$rest" ] && rest="" || rest=${rest#* && }
    if [ "${re#!}" != "$re" ]; then grep -q -E "${re#!}" "$OUT/$name.txt" && ok=0; else grep -q -E "$re" "$OUT/$name.txt" || ok=0; fi
  done
  if [ "$ok" = 1 ] && [ -z "$k" ]; then pass=$((pass+1)); note "PASS $name"
  else fail=$((fail+1)); note "FAIL $name (rc $rc; $OUT/$name.txt$([ -n "$k" ] && echo ", kernel: $OUT/$name.klog"))"; fi
}
Q="$HERE/vtencq"; E="$HERE/venc_e2e"; P="$HERE/vkvenc_probe"
case "$MODE" in
inproc)
  export INTELXE_ANV="$L/libvulkan_intel_venc.dylib"
  step probe          'RESULT encode_h264=1 encode_h265=1' "$P" "$L/libvulkan_intel_venc.dylib"
  step h264-2b        'RESULT: ok' "$Q" --codec h264 --lib "$L/libintelxevenc.dylib" --size 1920x1080 --frames 120 --bitrate 8000000
  step h264-noreorder 'RESULT: ok' "$Q" --codec h264 --lib "$L/libintelxevenc.dylib" --size 1920x1080 --frames 120 --noreorder
  step hevc-main      'RESULT: ok' "$Q" --codec hevc --lib "$L/libintelxevenc.dylib" --size 1920x1080 --frames 120 --bitrate 8000000
  step hevc-noreorder 'RESULT: ok' "$Q" --codec hevc --lib "$L/libintelxevenc.dylib" --size 1920x1080 --frames 120 --noreorder
  step hevc-cbr-rt    'RESULT: ok' "$Q" --codec hevc --lib "$L/libintelxevenc.dylib" --size 1280x720 --frames 120 --bitrate 3000000 --cbr --realtime
  step hevc-main10    'RESULT: ok' "$Q" --codec hevc --10bit --lib "$L/libintelxevenc.dylib" --size 1920x1080 --frames 60
  step h264-4k        'RESULT: ok' "$Q" --codec h264 --lib "$L/libintelxevenc.dylib" --size 3840x2160 --frames 30 --patterns gradient,noise
  step hevc-4k        'RESULT: ok' "$Q" --codec hevc --lib "$L/libintelxevenc.dylib" --size 3840x2160 --frames 30 --patterns gradient,noise
  step mov-h264       'RESULT PASS' "$E" --lib "$L/libintelxevenc.dylib" --codec h264 "$OUT/h264.mov"
  step mov-hevc       'RESULT PASS' "$E" --lib "$L/libintelxevenc.dylib" --codec hevc "$OUT/hevc.mov" ;;
av1)
  export INTELXE_ANV="$L/libvulkan_intel_venc.dylib"
  step probe-av1      'RESULT .*encode_av1=1' "$P" "$L/libvulkan_intel_venc.dylib"
  step av1-short      'RESULT: ok' "$Q" --codec av1 --lib "$L/libintelxevenc.dylib" --declib "$L/libintelxeav1dec.dylib" --decoder any --size 640x480 --frames 10 --patterns gradient
  [ "$fail" -eq 0 ] && step av1-1080p   'RESULT: ok' "$Q" --codec av1 --lib "$L/libintelxevenc.dylib" --declib "$L/libintelxeav1dec.dylib" --decoder any --size 1920x1080 --frames 120
  [ "$fail" -eq 0 ] && step av1-10bit   'RESULT: ok' "$Q" --codec av1 --10bit --lib "$L/libintelxevenc.dylib" --declib "$L/libintelxeav1dec.dylib" --decoder any --size 1920x1080 --frames 60 ;;
system-off)
  unset INTELXE_ANV
  step list-none      '!intelxe' "$E" --list
  step not-registered 'HW-required session: -12908' "$E" --codec h264 "$OUT/none.mov" ;;
system)
  unset INTELXE_ANV
  step list           'hvc1 +io.github.yusufklncc.intelxe.videoencoder.hevc +hw=1 && avc1 +io.github.yusufklncc.intelxe.videoencoder.h264 +hw=1' "$E" --list
  step sys-h264       'encoder: io.github.yusufklncc.intelxe.videoencoder.h264 hw=1 && RESULT PASS' "$E" --codec h264 "$OUT/sys-h264.mov"
  step sys-hevc       'encoder: io.github.yusufklncc.intelxe.videoencoder.hevc hw=1 && RESULT PASS' "$E" --codec hevc "$OUT/sys-hevc.mov"
  step sys-hevc-q     'encoder: io.github.yusufklncc.intelxe.videoencoder.hevc \(hardware yes\) && RESULT: ok' "$Q" --codec hevc --encoder system --metal --size 1920x1080 --frames 120
  step sys-h264-q     'encoder: io.github.yusufklncc.intelxe.videoencoder.h264 \(hardware yes\) && RESULT: ok' "$Q" --codec h264 --encoder system --metal --size 1920x1080 --frames 120
  if [ -e /Library/GPUBundles/xemtl/enable-venc-av1 ]; then
    step list-av1     'av01 +io.github.yusufklncc.intelxe.videoencoder.av1 +hw=1' "$E" --list
    step sys-av1-q    'RESULT: ok' "$Q" --codec av1 --encoder system --metal --decoder any --size 1920x1080 --frames 60
  fi ;;
*) sed -n 2,14p "$0"; exit 2 ;;
esac
note "$MODE: $pass passed, $fail failed  (core $core; details in $OUT)"
[ "$fail" -eq 0 ]
