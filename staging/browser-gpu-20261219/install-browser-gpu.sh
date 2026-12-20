#!/bin/bash
# install-browser-gpu.sh: ANV with the big-BO reuse fix (= webgl-perf-20261219 perf ANV 0d46fe70 + anv-big-bo-reuse.patch)
#        bash install-browser-gpu.sh pretest   pixel/regression tests with the STAGED lib in fresh processes (no sudo)
#   sudo bash install-browser-gpu.sh install   copies ONE file to /Library/GPUBundles/xemtl/libvulkan_intel_perf.dylib
#                                              (backs up an existing one, e.g. webgl-perf's 0d46fe70), self-test
#        bash install-browser-gpu.sh chrome    how to start Chrome on it (opt-in per launch, no reboot)
#        bash install-browser-gpu.sh status
#   sudo bash install-browser-gpu.sh restore   puts the backup back (or removes the file if there was none)
# Nothing else changes. Only processes started with XEMTL_ICD_LIB=<that file> use it.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
DST=/Library/GPUBundles/xemtl/libvulkan_intel_perf.dylib; BK=/var/db/hp-browser-gpu
STAGED="$HERE/lib/libvulkan_intel_perf.dylib"
SHA=d02067c2c91021fb903309fa8cb5269c3e1701aa430ecd83aeba896d63739519
DB=~/hackintosh/usb/webgl-perf-20261219/tools/drawbench; PB=~/hackintosh/usb/gpu-perf-20261216/tools/planebench
RT=~/hackintosh/usb/gpu-glitch-20261218/tools/rtest; BR="$HERE/tools/bigreuse"
sha() { shasum -a256 "$1" | cut -d' ' -f1; }
root() { [ "$(id -u)" = 0 ] || { echo "run with sudo"; exit 1; }; }
asuser() { if [ -n "${SUDO_USER:-}" ]; then sudo -u "$SUDO_USER" "$@"; else "$@"; fi; }
T() { perl -e 'alarm shift; exec @ARGV' "$@"; }
selftest() {  # $1 = ANV file; exit 0 = every check passed
  local lib="$1" rc=0
  echo "== bigreuse (MSAA targets in re-used BOs, every pixel)"
  for a in "20" "10 3072 1536" "10 1000 777"; do
    XEMTL_ICD_LIB="$lib" T 120 "$BR" $a 2>&1 | grep '^bigreuse' || true
    XEMTL_ICD_LIB="$lib" T 120 "$BR" $a >/dev/null 2>&1 || { echo "  bigreuse $a: MISMATCH"; rc=1; }
  done
  echo "== drawbench"; for m in vbytes bytes offset static; do
    XEMTL_ICD_LIB="$lib" T 120 "$DB" $m 2000 3 >/dev/null 2>&1 && echo "  $m OK" || { echo "  $m MISMATCH"; rc=1; }; done
  echo "== planebench"; XEMTL_ICD_LIB="$lib" T 200 "$PB" 60 2>&1 | grep RESULT || rc=1
  echo "== rtest"; XEMTL_ICD_LIB="$lib" T 100 "$RT" 2>&1 | grep -v "Failed to create" | tail -8
  [ $rc = 0 ] && echo "TEST PASSED" || echo "TEST FAILED"; return $rc
}
case "${1:-}" in
  pretest) [ "$(sha "$STAGED")" = "$SHA" ] || { echo "staged sha mismatch"; exit 1; }
           (cd "$HERE/lib" && selftest "$STAGED");;
  install) root
    [ "$(sha "$STAGED")" = "$SHA" ] || { echo "staged sha mismatch - refusing"; exit 1; }
    [ -f /Library/GPUBundles/xemtl/libdrm.2.dylib ] || { echo "no libdrm.2.dylib in /Library/GPUBundles/xemtl - refusing"; exit 1; }
    mkdir -p "$BK"; if [ -f "$DST" ] && [ ! -f "$BK/libvulkan_intel_perf.dylib.prev" ]; then cp -p "$DST" "$BK/libvulkan_intel_perf.dylib.prev"; fi
    install -m 755 -o root -g wheel "$STAGED" "$DST.new" && mv -f "$DST.new" "$DST"
    codesign -v "$DST" && echo "installed $DST ($(sha "$DST" | cut -c1-12))"
    asuser bash "$0" test || { echo "self-test FAILED - restoring"; bash "$0" restore; exit 1; };;
  test) selftest "$DST";;
  chrome) echo "Quit Chrome completely (Cmd-Q), then:"; echo "  open -a \"Google Chrome\" --env XEMTL_ICD_LIB=$DST"
          echo "Back: Cmd-Q, start Chrome normally. Cache off without reinstall: add --env ANV_BIG_BO_CACHE=0";;
  status) [ -f "$DST" ] && echo "$DST $(sha "$DST" | cut -c1-12) (staged ${SHA:0:12})" || echo "not installed"
          for p in $(pgrep -f "Google Chrome Helper" || true); do lsof -p $p 2>/dev/null | grep -q libvulkan_intel_perf && echo "  pid $p uses it"; done;;
  restore) root
    if [ -f "$BK/libvulkan_intel_perf.dylib.prev" ]; then cp -p "$BK/libvulkan_intel_perf.dylib.prev" "$DST" && echo "restored previous $DST"
    else rm -f "$DST" && echo "removed $DST"; fi;;
  *) sed -n 2,9p "$0";;
esac
