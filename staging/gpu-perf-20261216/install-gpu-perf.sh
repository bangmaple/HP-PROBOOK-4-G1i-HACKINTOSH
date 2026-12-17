#!/bin/bash
# gpu-perf-20261216: XeMTL asynchronous host-import surface upload (fixes "laggy while playing video and scrolling").
#        bash install-gpu-perf.sh pretest   test the STAGED driver in a fresh process WITHOUT installing it (no sudo)
#   sudo bash install-gpu-perf.sh install   install it, self-test in a NEW process; a failed self-test restores at once
#   sudo bash install-gpu-perf.sh restore   put back the driver that was installed before (then reboot if you had rebooted)
#        bash install-gpu-perf.sh test      self-test against whatever driver a new process loads now
#        bash install-gpu-perf.sh status    which driver is installed and which one WindowServer is running
#        bash install-gpu-perf.sh bench     the A/B numbers: base (backup or installed) vs staged, combined scenario
# Changes one file: /Library/GPUBundles/XeMTLDriver.bundle/Contents/MacOS/XeMTLDriver. Backup: /var/db/hp-xegfx-honor/XeMTLDriver.pre-asynchostin
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
X=/Library/GPUBundles/XeMTLDriver.bundle/Contents/MacOS/XeMTLDriver
B=/var/db/hp-xegfx-honor; BK=$B/XeMTLDriver.pre-asynchostin
STAGED="$HERE/bundle/XeMTLDriver"; PATCHER="$HERE/tools/patch_xemtl_async_hostin.py"
GB="$HERE/tools/gpubench"; PB="$HERE/tools/planebench"
BASE_SHA=c666a7c57c365bfba4e1e699c0774002c8b501375f1b47335e822b92efb6f496     # installed now: 11f3e8b3 + planar host-xfer
STAGED_SHA=601ea68bfb8109b50b9c61c6014287a458adf296852fb9140d392f4af0f0ec9d   # BASE + async host-in + ALL_COMMANDS barrier, ad-hoc signed
sha() { shasum -a256 "$1" | cut -d' ' -f1; }
root() { [ "$(id -u)" = 0 ] || { echo "run with sudo"; exit 1; }; }
asuser() { if [ -n "${SUDO_USER:-}" ]; then sudo -u "$SUDO_USER" "$@"; else "$@"; fi; }

status() {
  local cur; cur=$(sha $X)
  case $cur in
    $STAGED_SHA) echo "installed: PATCHED 601ea68b (async host-import surface upload)";;
    $BASE_SHA)   echo "installed: c666a7c5 (planar fix, synchronous host upload)";;
    *)           echo "installed: $(echo $cur | cut -c1-12) (neither the base nor this fix)";;
  esac
  [ -f $BK ] && echo "backup:    $BK ($(sha $BK | cut -c1-12))" || echo "backup:    none yet"
  local ws; ws=$(pgrep -x WindowServer | head -1 || true)
  echo "WindowServer pid ${ws:--} started $(ps -o lstart= -p "${ws:-1}" 2>/dev/null || echo -)  (keeps the driver it started with until reboot)"
  echo "driver file changed: $(stat -f %Sm $X)"
  echo "knob: $(grep -h XEMTL_ASYNC_SURFACE_UPLOAD /Library/GPUBundles/xemtl/nvrm610.conf 2>/dev/null || echo 'XEMTL_ASYNC_SURFACE_UPLOAD unset (WindowServer sync, apps async)')"
}

# exit 0 = all values correct. $1 = driver file to load (empty: the installed one, as Metal loads it)
selftest() {
  local drv="${1:-}"; local rc=0
  [ -x "$GB" ] && [ -x "$PB" ] || { echo "missing $GB / $PB"; return 1; }
  echo "== planebench (NV12/P010/BGRA values through the host-import upload)"
  asuser env GB_DRIVER="$drv" "$PB" 60 2>&1 | grep -vE 'shader cache|is implemented in both' || rc=1
  echo "== the same with XEMTL_ASYNC_SURFACE_UPLOAD=0 (the old synchronous path must still work)"
  asuser env GB_DRIVER="$drv" XEMTL_ASYNC_SURFACE_UPLOAD=0 "$PB" 30 2>&1 | grep -E 'NV12|P010|RESULT' || rc=1
  echo "== stress: 2 threads x 1500 new NV12 surfaces, dropped while the copy may be in flight"
  asuser env GB_DRIVER="$drv" "$GB" stress 1500 2>&1 | grep -E 'stress|MISMATCH|RESULT' || rc=1
  echo "== combined: video + scrolling + composite, 6 s"
  asuser env GB_DRIVER="$drv" "$GB" combined 6 4 nv12 2>&1 | grep -E '^combined|commit|phases|MISMATCH|RESULT' || rc=1
  # every tool prints RESULT: PASS only when its values were right; grep above fails the step if a tool printed nothing
  return $rc
}
verdict() { local log=$1; ! grep -qE 'RESULT: FAIL|VALUES WRONG|MISMATCH' "$log" && [ "$(grep -c 'RESULT: PASS' "$log")" -ge 4 ]; }

restore() {
  root
  [ -f $BK ] || { echo "no backup $BK - nothing to restore"; exit 1; }
  codesign -v $BK || { echo "backup signature check failed - not restoring"; exit 1; }
  install -o root -g wheel -m 755 $BK $X     # install unlinks first: running processes keep the old file's pages
  echo "restored XeMTLDriver $(sha $X | cut -c1-12) from $BK"
}

case "${1:-}" in
status) status;;
pretest)
  [ "$(sha "$STAGED")" = "$STAGED_SHA" ] || { echo "staged binary checksum mismatch"; exit 1; }
  L=$(mktemp -t gpuperf); selftest "$STAGED" | tee "$L"
  if verdict "$L"; then echo "PRETEST PASSED (staged driver, fresh process, nothing installed)"; else echo "PRETEST FAILED - do not install"; exit 1; fi;;
test)
  L=$(mktemp -t gpuperf); selftest "" | tee "$L"; verdict "$L" && echo "TEST PASSED" || { echo "TEST FAILED"; exit 1; };;
bench)
  base="$X"; [ "$(sha $X)" = "$STAGED_SHA" ] && [ -f $BK ] && base=$BK
  for d in "$base" "$STAGED"; do
    echo "== $(sha "$d" | cut -c1-8): GPU loaded by a second process"
    asuser "$GB" load 10 10 >/dev/null 2>&1 & sleep 1
    asuser env GB_DRIVER="$d" "$GB" combined 8 4 nv12 2>&1 | grep -E '^combined|commit|phases'; wait
  done;;
restore) restore; echo "If you rebooted with the patched driver, reboot again now.";;
install)
  root
  cur=$(sha $X)
  if [ "$cur" = "$STAGED_SHA" ]; then echo "already installed"; status; exit 0; fi
  [ "$cur" = "$BASE_SHA" ] || { echo "installed XeMTLDriver is $(echo $cur | cut -c1-12), not the tested base c666a7c5 - not installing"; exit 1; }
  [ "$(sha "$STAGED")" = "$STAGED_SHA" ] || { echo "staged binary checksum mismatch - not installing"; exit 1; }
  [ "$(python3 -I "$PATCHER" --check "$STAGED")" = patched ] || { echo "staged binary is not the patched code - not installing"; exit 1; }
  [ "$(python3 -I "$PATCHER" --check "$X")" = base ] || { echo "installed binary does not have the expected unpatched code - not installing"; exit 1; }
  codesign -v "$STAGED" || { echo "staged signature check failed - not installing"; exit 1; }
  mkdir -p $B; [ -f $BK ] || cp -p $X $BK
  install -o root -g wheel -m 755 "$STAGED" $X
  echo "installed XeMTLDriver $(sha $X | cut -c1-12) (backup: $BK)"
  L=$(mktemp -t gpuperf); selftest "" | tee "$L"
  if verdict "$L"; then
    echo "SELF-TEST PASSED. Now REBOOT (WindowServer and running apps keep the old driver until then; logout is not enough)."
    echo "Soft off without reinstalling: add XEMTL_ASYNC_SURFACE_UPLOAD=0 to /Library/GPUBundles/xemtl/nvrm610.conf and reboot"
    echo "  (this also turns WindowServer's staged async upload off: the old behaviour of both)."
    echo "Rollback: sudo bash $0 restore, then reboot. If WindowServer will not come up: boot 'OpenCore' or 'OCSAFE' (XeGfx dormant),"
    echo "          run the restore line in Terminal, reboot into OCXE."
  else
    echo "SELF-TEST FAILED - restoring the previous driver now (WindowServer never loaded the new one; no reboot needed)."
    restore; exit 1
  fi;;
*) sed -n 2,9p "$0"; exit 2;;
esac
