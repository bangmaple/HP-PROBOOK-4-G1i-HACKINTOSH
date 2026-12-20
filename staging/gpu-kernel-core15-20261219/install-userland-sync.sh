#!/bin/bash
# Issue 1, userland side (gpu-kernel-core15-20261219): drop the per-commit GPU wait of apps that write IOSurfaces.
#   bash install-userland-sync.sh status    (no sudo) driver, flag, tune script, kernel sync mode
#   bash install-userland-sync.sh pretest   (no sudo) staged driver in fresh processes, flag hidden: race + pixel tests
#   sudo bash install-userland-sync.sh install    patched XeMTLDriver + boot script stops creating the flag (reboot)
#   sudo bash install-userland-sync.sh rollback   original driver + script back, flag recreated at once
# Two changes that belong together (never the second without the first):
#  1. XeMTLDriver 601ea68b -> 4acde32e (tools/patch_xemtl_sched_after_submit.py): a command buffer is reported
#     "scheduled" only after its execbuffer was issued (601ea68b did it just BEFORE vkQueueSubmit, so a consumer
#     process could submit its read first and the kernel's IOSurface fence could not order it).
#  2. /usr/local/bin/xegfx-hp-tune.sh (LaunchDaemon org.hp.xegfx-tune, at boot) no longer creates
#     /private/tmp/xemtl-sync-app-surf; xemtl-ws-nowait stays.  /private/tmp is emptied at boot, so the flag is gone
#     after the reboot, when the new driver and core15 are loaded too.
# Quick off switch at runtime (sudo, no reboot; apps re-check the flag every second):
#   sudo touch /private/tmp/xemtl-sync-app-surf && sudo chmod 644 /private/tmp/xemtl-sync-app-surf
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
X=/Library/GPUBundles/XeMTLDriver.bundle/Contents/MacOS/XeMTLDriver
TUNE=/usr/local/bin/xegfx-hp-tune.sh; FLAG=/private/tmp/xemtl-sync-app-surf; SAVE=/var/db/hp-gpu-core15
BASE_SHA=601ea68bfb8109b50b9c61c6014287a458adf296852fb9140d392f4af0f0ec9d
NEW_SHA=4acde32ea7470eda1251295f61c9820ae35f12e4615007001eb04414afedefb3
CORE15=$(awk '/core15\/XeGfx.kext\/Contents\/MacOS\/XeGfx$/{print $1}' "$HERE/SHA256SUMS")
OLDLINE='for f in xemtl-ws-nowait xemtl-sync-app-surf; do'
NEWLINE='for f in xemtl-ws-nowait; do   # gpu-kernel-core15: xemtl-sync-app-surf no longer created (kernel IOSurface fence + XeMTL 4acde32e)'
sha() { [ -f "$1" ] && shasum -a 256 "$1" | cut -c1-64 || echo absent; }
asuser() { if [ -n "${SUDO_USER:-}" ]; then sudo -u "$SUDO_USER" "$@"; else "$@"; fi; }
status() {
  local c; c=$(sha $X)
  case $c in $NEW_SHA) echo "XeMTLDriver: 4acde32e (scheduled after submit)";; $BASE_SHA) echo "XeMTLDriver: 601ea68b (original)";;
    *) echo "XeMTLDriver: ${c:0:8} (unknown)";; esac
  [ -e $FLAG ] && echo "flag $FLAG: present (app IOSurface commits wait for the GPU)" || echo "flag $FLAG: absent"
  grep -qF "$OLDLINE" $TUNE && echo "boot script: creates the flag" || { grep -q 'xemtl-sync-app-surf no longer created' $TUNE && echo "boot script: does not create the flag"; } || echo "boot script: unknown"
  echo "kernel: $(sysctl -n debug.xegfx_build 2>/dev/null || echo 'not core15') surf_sync=$(sysctl -n debug.xegfx_surf_sync 2>/dev/null || echo n/a)"
}
pretest() {
  local T; T=$(mktemp -d -t core15ul); trap 'rm -rf "$T"' RETURN
  [ "$(sha "$HERE/xemtl/XeMTLDriver")" = "$NEW_SHA" ] || { echo "staged driver checksum mismatch"; return 1; }
  cp -Rc /Library/GPUBundles/XeMTLDriver.bundle "$T/"; cp "$HERE/xemtl/XeMTLDriver" "$T/XeMTLDriver.bundle/Contents/MacOS/XeMTLDriver"
  local D="$T/XeMTLDriver.bundle/Contents/MacOS/XeMTLDriver" rc=0
  echo "== race: producer GPU-writes an IOSurface, consumer process reads it; app sync flag hidden; 4000 iterations"
  local r; r=$(for i in 1 2 3 4 5 6 7 8 9 10; do GB_DRIVER=$D DYLD_INSERT_LIBRARIES="$HERE/tools/ebspy.dylib" \
      sandbox-exec -f "$HERE/tools/nosync.sb" "$HERE/tools/hostrace" 400 0 0 2>&1; done |
    awk '/early_scheduled/{e+=$NF} /^RESULT/{it+=$3; st+=$5} END{printf "iters %d stale %d early_scheduled %d", it, st, e}')
  echo "$r (expected: stale 0 early_scheduled 0; driver 601ea68b gave ~0.07 % stale)"; case $r in *"stale 0 early_scheduled 0") ;; *) rc=1;; esac
  echo "== rtest (round-clip mechanisms)"; GB_DRIVER=$D "$HERE/tools/rtest" 2>&1 | grep -vE 'shader cache|driver loaded' | tail -9
  echo "== drawbench pixels"; for m in vbytes bytes offset static; do GB_DRIVER=$D "$HERE/tools/drawbench" $m 2>&1 | tail -1 | grep -q 'OK' || rc=1; done
  [ $rc = 0 ] && echo "PRETEST PASSED" || echo "PRETEST FAILED - do not install"
  return $rc
}
case "${1:-}" in
status) status ;;
pretest) pretest ;;
install)
  [ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }
  [ "$(sha "$HERE/xemtl/XeMTLDriver")" = "$NEW_SHA" ] || { echo "staged driver checksum mismatch" >&2; exit 1; }
  # the kernel side must be core15 (every IOSurface of a composite fenced), running or installed for the next boot
  [ "$(sysctl -n debug.xegfx_surf_sync 2>/dev/null || true)" = 2 ] || [ "$(sha /Library/Extensions/XeGfx.kext/Contents/MacOS/XeGfx)" = "$CORE15" ] ||
    { echo "core15 is neither loaded nor installed: run install-core15.sh install first" >&2; exit 1; }
  c=$(sha $X); [ "$c" = "$BASE_SHA" ] || [ "$c" = "$NEW_SHA" ] || { echo "installed XeMTLDriver ${c:0:8} is not 601ea68b" >&2; exit 1; }
  grep -qF "$OLDLINE" $TUNE || grep -q 'xemtl-sync-app-surf no longer created' $TUNE || { echo "boot script line not found in $TUNE" >&2; exit 1; }
  mkdir -p $SAVE
  [ -f $SAVE/XeMTLDriver-601ea68b ] || { [ "$c" = "$BASE_SHA" ] && cp -p $X $SAVE/XeMTLDriver-601ea68b; }
  [ -f $SAVE/xegfx-hp-tune.sh.pre-core15 ] || cp -p $TUNE $SAVE/xegfx-hp-tune.sh.pre-core15
  install -o root -g wheel -m 755 "$HERE/xemtl/XeMTLDriver" $X     # unlinks first: running processes keep their pages
  if grep -qF "$OLDLINE" $TUNE; then
    awk -v o="$OLDLINE" -v n="$NEWLINE" '$0 == o {print n; next} {print}' $TUNE > $TUNE.new
    chmod 755 $TUNE.new; chown root:wheel $TUNE.new; mv -f $TUNE.new $TUNE
  fi
  status
  echo "Reboot now (same reboot as core15). Until then running apps keep the old driver AND the flag (still safe)." ;;
rollback)
  [ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }
  : > $FLAG; chmod 644 $FLAG                                         # apps wait again within 1 s, before anything else
  [ -f $SAVE/XeMTLDriver-601ea68b ] && install -o root -g wheel -m 755 $SAVE/XeMTLDriver-601ea68b $X
  [ -f $SAVE/xegfx-hp-tune.sh.pre-core15 ] && install -o root -g wheel -m 755 $SAVE/xegfx-hp-tune.sh.pre-core15 $TUNE
  status; echo "Driver change takes effect per process at relaunch (WindowServer: reboot)." ;;
*) echo "usage: bash $0 status|pretest ; sudo bash $0 install|rollback"; exit 2 ;;
esac
