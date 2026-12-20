#!/bin/bash
# webgl-perf-20261219: ANV with push-constant-only dynamic offsets + pooled batch BOs (draw-call-heavy WebGL / Metal).
#        bash install-webgl-perf.sh pretest   drawbench/planebench/rtest/gpubench with the STAGED ANV in fresh processes (no sudo)
#   sudo bash install-webgl-perf.sh install   adds ONE new file /Library/GPUBundles/xemtl/libvulkan_intel_perf.dylib
#        bash install-webgl-perf.sh chrome    how to start Chrome on it (opt-in per launch, no reboot)
#        bash install-webgl-perf.sh test      the same tests against the INSTALLED copy
#        bash install-webgl-perf.sh status    file, sha, and which processes have it mapped
#   sudo bash install-webgl-perf.sh restore   removes the file (quit Chrome first if it was started on it)
# Nothing else changes: the system ANV libvulkan_intel.dylib, XeMTLDriver, nvrm610.conf and WindowServer stay as they are.
# A process uses the new ANV only when started with XEMTL_ICD_LIB=<that file> (XeMTL's own ICD switch).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
DST=/Library/GPUBundles/xemtl/libvulkan_intel_perf.dylib
STAGED="$HERE/lib/libvulkan_intel_perf.dylib"
SHA=0d46fe709f3a952f4942fdc0748d1bb5968e3caf79ee0ab2cb21e0b2fac2f341
DB="$HERE/tools/drawbench"; GB=~/hackintosh/usb/gpu-perf-20261216/tools/gpubench
PB=~/hackintosh/usb/gpu-perf-20261216/tools/planebench; RT=~/hackintosh/usb/gpu-glitch-20261218/tools/rtest
sha() { shasum -a256 "$1" | cut -d' ' -f1; }
root() { [ "$(id -u)" = 0 ] || { echo "run with sudo"; exit 1; }; }
asuser() { if [ -n "${SUDO_USER:-}" ]; then sudo -u "$SUDO_USER" "$@"; else "$@"; fi; }
T() { perl -e 'alarm shift; exec @ARGV' "$@"; }

# $1 = ANV file for XEMTL_ICD_LIB. exit 0 = every pixel/value check passed.
selftest() {
  local lib="$1" rc=0
  echo "== drawbench (30000 draws/frame, every cell's pixels checked) with $lib"
  for m in vbytes bytes offset static; do
    XEMTL_ICD_LIB="$lib" T 120 "$DB" $m 30000 30 2>&1 | grep -E "^frame|^median|^pixels" | tr '\n' ' ' | sed "s/^/  $m: /"; echo
    XEMTL_ICD_LIB="$lib" T 120 "$DB" $m 2000 3 >/dev/null 2>&1 || { echo "  $m: PIXEL MISMATCH"; rc=1; }
  done
  echo "== planebench (video planes)"; XEMTL_ICD_LIB="$lib" T 200 "$PB" 60 2>&1 | grep -E "values|RESULT" || rc=1
  XEMTL_ICD_LIB="$lib" T 200 "$PB" 60 >/dev/null 2>&1 || rc=1
  echo "== rtest (round clips: discard, coverage, stencil, MSAA)"; XEMTL_ICD_LIB="$lib" T 100 "$RT" 2>&1 | grep -v "Failed to create" | tail -8
  echo "== gpubench micro"; XEMTL_ICD_LIB="$lib" T 240 "$GB" micro 2>&1 | grep -E "^dispatch|render-to-surface|RESULT" || rc=1
  [ $rc = 0 ] && echo "TEST PASSED" || echo "TEST FAILED"
  return $rc
}

case "${1:-}" in
  pretest)
    [ "$(sha "$STAGED")" = "$SHA" ] || { echo "staged file sha mismatch"; exit 1; }
    selftest "$STAGED";;
  install)
    root
    [ "$(sha "$STAGED")" = "$SHA" ] || { echo "staged file sha mismatch - refusing"; exit 1; }
    [ -f /Library/GPUBundles/xemtl/libdrm.2.dylib ] || { echo "no libdrm.2.dylib beside it - refusing"; exit 1; }
    install -m 755 -o root -g wheel "$STAGED" "$DST.new" && mv -f "$DST.new" "$DST"
    codesign -v "$DST" && echo "installed $DST ($(sha "$DST" | cut -c1-12)); nothing uses it until a process sets XEMTL_ICD_LIB"
    asuser bash "$0" test || { echo "self-test FAILED - removing it again"; rm -f "$DST"; exit 1; };;
  test)
    [ -f "$DST" ] || { echo "$DST not installed"; exit 1; }
    selftest "$DST";;
  chrome)
    echo "Quit Chrome completely (Cmd-Q), then:"
    echo "  open -a \"Google Chrome\" --env XEMTL_ICD_LIB=$DST"
    echo "Back to the system ANV: Cmd-Q and start Chrome normally.";;
  status)
    if [ -f "$DST" ]; then echo "installed: $DST $(sha "$DST" | cut -c1-12) ($( [ "$(sha "$DST")" = "$SHA" ] && echo staged build || echo OTHER))"
    else echo "installed: no"; fi
    echo "processes with it mapped:"; for p in $(pgrep -f "Google Chrome Helper|WindowServer" 2>/dev/null); do
      vmmap -w $p 2>/dev/null | grep -q libvulkan_intel_perf && echo "  $p $(ps -o comm= -p $p | sed 's#.*/##')"; done; true;;
  restore)
    root; rm -f "$DST" && echo "removed $DST (processes already running on it keep their mapping until they quit)";;
  *) sed -n 2,10p "$0"; exit 2;;
esac
