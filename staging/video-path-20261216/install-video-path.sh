#!/bin/bash
# video-path-20261216: 4K video lag. XeMTL copies every NV12/P010 video frame through a fresh staging buffer on the CPU.
#   sudo bash install-video-path.sh install   install the patched XeMTLDriver, then self-test it in a NEW process (planebench);
#                                             a failed self-test restores the old driver at once (WindowServer never loaded it)
#   sudo bash install-video-path.sh restore   put back the driver that was installed before (then reboot if you had rebooted)
#        bash install-video-path.sh test      run planebench against whatever driver a new process loads now
#        bash install-video-path.sh status    which driver is installed and which one WindowServer is running
#   sudo bash install-video-path.sh capture   while a 4K video plays: 6 s samples of WindowServer, Chrome GPU, VTDecoderXPCService
# Changes one file: /Library/GPUBundles/XeMTLDriver.bundle/Contents/MacOS/XeMTLDriver. Backup: /var/db/hp-xegfx-honor/XeMTLDriver.pre-planar
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
X=/Library/GPUBundles/XeMTLDriver.bundle/Contents/MacOS/XeMTLDriver
B=/var/db/hp-xegfx-honor; BK=$B/XeMTLDriver.pre-planar
STAGED="$HERE/bundle/XeMTLDriver"; PATCHER="$HERE/tools/patch_xemtl_planar_host.py"; BENCH="$HERE/tools/planebench"
BASE_SHA=11f3e8b31ed057e37b25b20835a406013239bb79d2b98407e2dc7ce670b4c051     # installed now: Honor + 422/usage + didModifyData
STAGED_SHA=c666a7c57c365bfba4e1e699c0774002c8b501375f1b47335e822b92efb6f496   # BASE + planar host-import patch, ad-hoc signed
sha() { shasum -a256 "$1" | cut -d' ' -f1; }
root() { [ "$(id -u)" = 0 ] || { echo "run with sudo"; exit 1; }; }

status() {
  local cur; cur=$(sha $X)
  case $cur in
    $STAGED_SHA) echo "installed: PATCHED c666a7c5 (planar video frames use the GPU host-import copy)";;
    $BASE_SHA)   echo "installed: 11f3e8b3 (no planar fix)";;
    *)           echo "installed: $(echo $cur | cut -c1-12) (neither the base nor this fix)";;
  esac
  [ -f $BK ] && echo "backup:    $BK ($(sha $BK | cut -c1-12))" || echo "backup:    none yet"
  local ws; ws=$(pgrep -x WindowServer | head -1 || true)
  echo "WindowServer pid ${ws:--} started $(ps -o lstart= -p "${ws:-1}" 2>/dev/null || echo -)  (it keeps the driver it started with until reboot)"
  echo "driver file changed: $(stat -f %Sm $X)"
}

selftest() {   # exit 0 = planar values correct
  [ -x "$BENCH" ] || { echo "missing $BENCH"; return 1; }
  echo "planebench (new process, so it loads the driver file as it is now):"
  "$BENCH" 60 2>/dev/null
}

restore() {
  root
  [ -f $BK ] || { echo "no backup $BK - nothing to restore"; exit 1; }
  codesign -v $BK || { echo "backup signature check failed - not restoring"; exit 1; }
  install -o root -g wheel -m 755 $BK $X     # install unlinks first: running processes keep the old file's pages
  echo "restored XeMTLDriver $(sha $X | cut -c1-12) from $BK"
}

capture() {
  root
  local d; d="$HERE/capture-$(date +%Y%m%d-%H%M%S)"; mkdir -p "$d"
  local ws gpu vt; ws=$(pgrep -x WindowServer | head -1)
  gpu=$(pgrep -f 'Google Chrome Helper \(GPU\)' | head -1 || true); vt=$(pgrep -x VTDecoderXPCService | head -1 || true)
  echo "Play the 4K video NOW (same video, same window size); capturing 6 s ..."
  grep -a 'host imports so far' /private/tmp/xemtl.log | tail -1 > "$d/xemtl-before.txt" || true
  top -l 3 -s 2 -o cpu -n 12 -stats pid,command,cpu,mem > "$d/top.txt" &
  sample "$ws" 6 -file "$d/windowserver.sample.txt" >/dev/null 2>&1 &
  [ -n "$gpu" ] && sample "$gpu" 6 -file "$d/chrome-gpu.sample.txt" >/dev/null 2>&1 &
  [ -n "$vt" ] && sample "$vt" 6 -file "$d/vtdecoder.sample.txt" >/dev/null 2>&1 &
  wait
  grep -a 'host imports so far' /private/tmp/xemtl.log | tail -1 > "$d/xemtl-after.txt" || true
  grep -a -E 'item 7|more than one plane|host import #' /private/tmp/xemtl.log | tail -20 > "$d/xemtl-planar.txt" || true
  for f in "$d"/*.sample.txt; do
    [ -f "$f" ] || continue
    printf '%s: staged-copy samples %s, host-xfer samples %s\n' "$(basename "$f")" \
      "$(grep -c 'nvmtl_vk_image_write_region_level_layer' "$f" || true)" "$(grep -c 'nvmtl_vk_image_xfer_host' "$f" || true)"
  done | tee "$d/summary.txt"
  chown -R "${SUDO_USER:-root}" "$d" 2>/dev/null || true
  echo "saved $d"
}

case "${1:-}" in
status) status;;
test) selftest;;
restore) restore; echo "If you rebooted with the patched driver, reboot again now.";;
capture) capture;;
install)
  root
  cur=$(sha $X)
  if [ "$cur" = "$STAGED_SHA" ]; then echo "already installed"; status; exit 0; fi
  [ "$cur" = "$BASE_SHA" ] || { echo "installed XeMTLDriver is $(echo $cur | cut -c1-12), not the tested base 11f3e8b3 - not installing"; exit 1; }
  [ "$(sha "$STAGED")" = "$STAGED_SHA" ] || { echo "staged binary checksum mismatch - not installing"; exit 1; }
  [ "$(python3 -I "$PATCHER" --check "$STAGED")" = patched ] || { echo "staged binary is not the patched code - not installing"; exit 1; }
  codesign -v "$STAGED" || { echo "staged signature check failed - not installing"; exit 1; }
  mkdir -p $B; [ -f $BK ] || cp -p $X $BK
  install -o root -g wheel -m 755 "$STAGED" $X
  echo "installed XeMTLDriver $(sha $X | cut -c1-12) (backup: $BK)"
  if selftest; then
    echo "SELF-TEST PASSED. Now REBOOT (WindowServer and running apps keep the old driver until then; logout is not enough)."
    echo "Rollback: sudo bash $0 restore, then reboot. If WindowServer will not come up: boot 'OpenCore' or 'OCSAFE' (XeGfx dormant),"
    echo "          run the restore line in Terminal, reboot into OCXE."
  else
    echo "SELF-TEST FAILED - restoring the previous driver now (nothing else to do, do not reboot for this)."
    restore; exit 1
  fi;;
*) sed -n 2,9p "$0"; exit 2;;
esac
