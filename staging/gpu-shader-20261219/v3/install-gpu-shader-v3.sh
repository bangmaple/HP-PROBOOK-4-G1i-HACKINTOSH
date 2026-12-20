#!/bin/bash
# install-gpu-shader-v3.sh: ANV v3 = v2 cfe72216 + anv-v3-hiz-clear-1.patch (depth+stencil images fast-clear to 1.0, the value every XeMTL client uses)
#        bash install-gpu-shader-v3.sh pretest   pixel/regression tests with the STAGED lib in fresh processes (no sudo)
#   sudo bash install-gpu-shader-v3.sh install   copies ONE file to /Library/GPUBundles/xemtl/libvulkan_intel_perf.dylib
#                                              (backs up the installed one, i.e. v2 cfe72216, to /var/db/hp-gpu-shader3), self-test
#        bash install-gpu-shader-v3.sh chrome    how to start Chrome on it (opt-in per launch, no reboot)
#        bash install-gpu-shader-v3.sh status
#   sudo bash install-gpu-shader-v3.sh restore   puts the backup back (or removes the file if there was none)
# Nothing else changes. Only processes started with XEMTL_ICD_LIB=<that file> (or listed in icd-perf-apps with the v3 XeMTL icd patch) use it.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
DST=/Library/GPUBundles/xemtl/libvulkan_intel_perf.dylib; BK=/var/db/hp-gpu-shader3
STAGED="$HERE/lib/libvulkan_intel_perf.dylib"
SHA=e0de21303ae03d7f57aace52606c781e5777331c12090b29f8a1b2ce2344b36f
DB=~/hackintosh/usb/webgl-perf-20261219/tools/drawbench; PB=~/hackintosh/usb/gpu-perf-20261216/tools/planebench
RT=~/hackintosh/usb/gpu-glitch-20261218/tools/rtest; BR=~/hackintosh/usb/browser-gpu-20261219/tools/bigreuse; LC="$HERE/../tools/linclr"; FL="$HERE/xemtl/tools/fltest"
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
  echo "== linclr (linear IOSurface clears + LOAD/blend passes, shadow on and off)"
  for sh in 1 0; do
    ANV_LINEAR_SHADOW=$sh XEMTL_ICD_LIB="$lib" T 120 "$LC" > /tmp/linclr.$$ 2>&1 && echo "  shadow=$sh OK" || { echo "  shadow=$sh MISMATCH"; rc=1; }
    grep -E '^clear IOSurface.*\(0,0,0,0\)|LOAD pass, 8' /tmp/linclr.$$ | sed 's/^/    /'; rm -f /tmp/linclr.$$
  done
  echo "== drawbench, shadow off"; for m in vbytes static; do
    ANV_LINEAR_SHADOW=0 XEMTL_ICD_LIB="$lib" T 120 "$DB" $m 2000 3 >/dev/null 2>&1 && echo "  $m OK" || { echo "  $m MISMATCH"; rc=1; }; done
  echo "== fltest (non-zero colour clears, depth clears via MSAA D24S8 in bigreuse above; readback + sampling)"
  XEMTL_ICD_LIB="$lib" T 120 "$FL" 2>&1 | grep -E 'BAD|FLTEST' || rc=1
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
          echo "Back: Cmd-Q, start Chrome normally. Shadow off without reinstall: add --env ANV_LINEAR_SHADOW=0";;
  status) [ -f "$DST" ] && echo "$DST $(sha "$DST" | cut -c1-12) (staged ${SHA:0:12})" || echo "not installed"
          for p in $(pgrep -f "Google Chrome Helper" || true); do lsof -p $p 2>/dev/null | grep -q libvulkan_intel_perf && echo "  pid $p uses it"; done;;
  restore) root
    if [ -f "$BK/libvulkan_intel_perf.dylib.prev" ]; then cp -p "$BK/libvulkan_intel_perf.dylib.prev" "$DST" && echo "restored previous $DST"
    else rm -f "$DST" && echo "removed $DST"; fi;;
  *) sed -n 2,9p "$0";;
esac
