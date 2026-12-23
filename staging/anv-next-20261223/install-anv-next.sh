#!/bin/bash
# install-anv-next.sh: ANV v4 = our v3 (e0de2130) + 63 upstream Mesa 26.3 fixes. Used by Chrome only (icd-perf-apps), not by WindowServer.
#        bash install-anv-next.sh pretest   short off-screen tests with the STAGED library, own processes only (no sudo, changes nothing)
#   sudo bash install-anv-next.sh install   replaces ONE file, /Library/GPUBundles/xemtl/libvulkan_intel_perf.dylib; refuses unless it is v3 e0de2130;
#                                           keeps a backup in /var/db/hp-anv-next, runs the tests, puts v3 back if they fail
#        bash install-anv-next.sh test      the same tests with the installed library
#        bash install-anv-next.sh status
#   sudo bash install-anv-next.sh restore   puts v3 e0de2130 back
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; USB="$(cd "$HERE/.." && pwd)"
DIR=/Library/GPUBundles/xemtl; BK=/var/db/hp-anv-next
DST=$DIR/libvulkan_intel_perf.dylib; BKF=$BK/libvulkan_intel_perf.dylib.v3
STAGED="$HERE/lib/libvulkan_intel_perf.dylib"
OLD=e0de21303ae03d7f57aace52606c781e5777331c12090b29f8a1b2ce2344b36f
NEW=794086e570adde399f1d32a966d0128237b217f33890dcf7218a44ebed9f043c
DRM=8cf9deaecc3b44b1157f24e1bf6c97725607ecc2a8e8b4f009db59c8fb17c38c
sha() { if [ -f "$1" ]; then shasum -a 256 "$1" | cut -d' ' -f1; else echo missing; fi; }
die() { echo "REFUSED: $*" >&2; exit 1; }
root() { [ "$(id -u)" = 0 ] || die "run with sudo"; }
asuser() { if [ -n "${SUDO_USER:-}" ]; then sudo -u "$SUDO_USER" "$@"; else "$@"; fi; }
put() { install -m 755 -o root -g wheel "$1" "$DST.new" && mv -f "$DST.new" "$DST"; }   # atomic: running processes keep the old file
RC=0
run() {  # name timeout env-assignment tool args...   (a missing tool, a crash and a timeout all count as failures)
  local name="$1" t="$2" ev="$3"; shift 3; local out rc=0
  [ -x "$1" ] || { echo "  $name: FAIL (missing $1)"; RC=1; return 0; }
  out="$(env XEMTL_ICD_LIB="$LIB" DYLD_PRINT_LIBRARIES=1 "$ev" perl -e 'alarm shift; exec @ARGV or exit 127' "$t" "$@" 2>&1)" || rc=$?
  grep -qF "$LIB" <<<"$out" || { echo "  $name: FAIL ($LIB was not loaded, rc=$rc)"; RC=1; return 0; }
  out="$(grep -v '^dyld' <<<"$out" || true)"   # its UUIDs can contain "BAD"
  if [ $rc = 0 ] && ! grep -qE 'BAD|MISMATCH|FAILED' <<<"$out"; then echo "  $name: OK"
  else echo "  $name: FAIL rc=$rc"; tail -5 <<<"$out" | sed 's/^/    /'; RC=1; fi
}
selftest() {
  LIB="$1"; cd "$(dirname "$LIB")"
  run fixtest 60 A=1 "$HERE/tools/fixtest"
  for a in "20" "10 3072 1536" "10 1000 777"; do run "bigreuse $a" 120 A=1 "$USB/browser-gpu-20261219/tools/bigreuse" $a; done
  for m in vbytes bytes offset static; do run "drawbench $m" 120 A=1 "$USB/webgl-perf-20261219/tools/drawbench" $m 2000 3; done
  run planebench 200 A=1 "$USB/gpu-perf-20261216/tools/planebench" 60
  run rtest 100 A=1 "$USB/gpu-glitch-20261218/tools/rtest"
  for s in 1 0; do run "linclr shadow=$s" 120 ANV_LINEAR_SHADOW=$s "$USB/gpu-shader-20261219/tools/linclr"; done
  run fltest 120 A=1 "$USB/gpu-shader-20261219/v3/xemtl/tools/fltest"
  [ $RC = 0 ] && echo "TEST PASSED" || echo "TEST FAILED"; return $RC
}
case "${1:-}" in
  pretest) [ "$(sha "$STAGED")" = "$NEW" ] || die "staged library has the wrong hash"
    [ "$(sha "$HERE/lib/libdrm.2.dylib")" = "$DRM" ] || die "staged libdrm has the wrong hash"
    selftest "$STAGED";;
  install) root
    [ "$(sha "$STAGED")" = "$NEW" ] || die "staged library has the wrong hash"
    cur="$(sha "$DST")"; [ "$cur" != "$NEW" ] || { echo "already installed"; exit 0; }
    [ "$cur" = "$OLD" ] || die "installed library is $cur, expected v3 $OLD"
    [ "$(sha "$DIR/libdrm.2.dylib")" = "$DRM" ] || die "installed libdrm.2.dylib is not the expected one"
    mkdir -p "$BK"; cp -p "$DST" "$BKF"; [ "$(sha "$BKF")" = "$OLD" ] || die "backup is not a good copy; nothing changed"
    put "$STAGED"; [ "$(sha "$DST")" = "$NEW" ] && codesign -v "$DST" || { put "$BKF"; die "copy failed, v3 put back"; }
    echo "installed ${NEW:0:12}, backup in $BKF"
    asuser bash "$0" test || { echo "tests FAILED, putting v3 back"; put "$BKF"; echo "now $(sha "$DST")"; exit 1; }
    echo "Quit Chrome completely (Cmd-Q) and open it again to use it.";;
  test) selftest "$DST";;
  status) case "$(sha "$DST")" in "$NEW") echo "v4 (this kit) installed";; "$OLD") echo "v3 e0de2130 installed";; *) echo "unknown: $(sha "$DST")";; esac
    echo "processes routed to it: $(grep -v '^#' $DIR/icd-perf-apps 2>/dev/null | tr '\n' ' ' || true)";;
  restore) root; [ "$(sha "$BKF")" = "$OLD" ] || die "no good v3 backup at $BKF"
    put "$BKF"; [ "$(sha "$DST")" = "$OLD" ] && echo "v3 e0de2130 is back; quit and reopen Chrome";;
  *) sed -n '2,8p' "$0";;
esac
