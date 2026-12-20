#!/bin/bash
# gpu-shader v3 XeMTL patches (base: installed XeMTLDriver 4acde32e). Four staged variants, install ONE per boot:
#   icd      Chrome (bundle id prefix in /Library/GPUBundles/xemtl/icd-perf-apps) gets libvulkan_intel_perf.dylib
#            without XEMTL_ICD_LIB; every other process keeps the stock ICD. Takes effect when Chrome is relaunched.
#   fmtlist  private textures without MTLTextureUsagePixelFormatView get a VkImageFormatListCreateInfo in every process
#            (WindowServer already had it): non-zero colour clears become fast clears (three.js bloom -1.6 ms GPU/frame).
#   roots    texture-from-IOSurface creation no longer sweeps all of XeMTL's per-IOSurface roots once more than 4096
#            IOSurfaces are known (was O(n): 1.2 ms per texture at 10000 surfaces; ~40 % of Chrome's GPU main thread
#            busy time in MotionMark Images).
#   all      icd + fmtlist + roots.
#        bash install-xemtl-v3.sh pretest [VARIANT]  test the staged driver(s) in a fresh process, nothing installed (no sudo)
#   sudo bash install-xemtl-v3.sh install VARIANT    back up the installed driver (once), install, self-test (fails -> restore)
#   sudo bash install-xemtl-v3.sh restore            put back the backed-up 4acde32e driver and remove icd-perf-apps
#        bash install-xemtl-v3.sh status | test
# Changes: /Library/GPUBundles/XeMTLDriver.bundle/Contents/MacOS/XeMTLDriver and (icd/all) /Library/GPUBundles/xemtl/icd-perf-apps.
# Backup: /var/db/hp-gpu-shader3/XeMTLDriver.4acde32e
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
X=/Library/GPUBundles/XeMTLDriver.bundle/Contents/MacOS/XeMTLDriver
CONF=/Library/GPUBundles/xemtl/icd-perf-apps; PERF=/Library/GPUBundles/xemtl/libvulkan_intel_perf.dylib
B=/var/db/hp-gpu-shader3; BK=$B/XeMTLDriver.4acde32e
BASE_SHA=4acde32e
vsha() { case $1 in   # staged variants, ad-hoc signed (bash 3.2: no associative arrays)
  icd)     echo 3ea7a9e94f379ece41aaf2d0ba010119975a1effd33a75349810697dc461a668;;
  fmtlist) echo 8f252fbb9ba8a39042e503dca8fe028bcc6541990dde4234a8f53824c62f5820;;
  roots)   echo a4770c96b49b3aeb77dceca89c161b17d134037b5c0f2948838f81fe8cb493fd;;
  all)     echo 4079b75ab5f96c3ec292448720e05c6d1a15dbe02b9f56b46bca75a0ec6a9c17;;
  *)       echo none;; esac; }
T="$HERE/tools/fltest"
sha() { shasum -a256 "$1" | cut -d' ' -f1; }
root() { [ "$(id -u)" = 0 ] || { echo "run with sudo"; exit 1; }; }
asuser() { if [ -n "${SUDO_USER:-}" ]; then sudo -u "$SUDO_USER" "$@"; else "$@"; fi; }
variant_of() { local s; s=$(sha "$1"); for v in icd fmtlist roots all; do [ "$s" = "$(vsha $v)" ] && { echo $v; return; }; done
  case $s in $BASE_SHA*) echo "stock 4acde32e";; *) echo "unknown $(echo $s | cut -c1-12)";; esac; }

status() {
  echo "installed XeMTLDriver: $(variant_of $X)"
  [ -f $BK ] && echo "backup: $BK ($(sha $BK | cut -c1-8))" || echo "backup: none yet"
  [ -f $CONF ] && { echo "icd-perf-apps:"; grep -v '^#' $CONF | sed 's/^/  /'; } || echo "icd-perf-apps: absent (every app: stock ICD)"
  echo "perf ICD: $( [ -f $PERF ] && sha $PERF | cut -c1-8 || echo missing)"
  local ws; ws=$(pgrep -x WindowServer | head -1 || true)
  echo "WindowServer pid ${ws:--} started $(ps -o lstart= -p "${ws:-1}" 2>/dev/null || echo -) (keeps its driver until reboot)"
  local g; g=$(pgrep -f 'Google Chrome Helper \(GPU\)' | head -1 || true)
  [ -n "$g" ] && echo "Chrome GPU process $g maps: $(lsof -p $g 2>/dev/null | grep -o '/Library/GPUBundles/xemtl/libvulkan_intel[a-z_]*\.dylib' | sort -u | tr '\n' ' ')"
}

# $1 driver file ("" = installed one, as Metal loads it); $2 variant. Pixel checks always; ICD routing for icd/all; surfroots for roots/all.
selftest() {
  local drv="$1" v="$2" rc=0 app
  echo "== fltest (non-zero clears + readback + sampling; BGRA8/RGBA8/RGBA16F, with/without PixelFormatView, sRGB views)"
  asuser env GB_DRIVER="$drv" "$T" 2>&1 | grep -E 'BAD|FLTEST|ICD loaded' || rc=1
  if [ "$v" = roots ] || [ "$v" = all ]; then
    # the absolute time depends on AC/battery and load, so compare with the stock driver in the same run:
    # the fix must at least halve the stock time (12-20: stock 744 us, roots 147-227 us on battery)
    echo "== surfroots (6000 live IOSurface textures; patched must be <= 50 % of stock, best of 2 runs each)"
    local ref=$BK; [ -f "$ref" ] || ref=$X
    local us st sr
    us=$(for k in 1 2; do asuser env GB_DRIVER="$drv" "$HERE/tools/surfroots" 6000 300 2>/dev/null | sed -n 's/.*surfroots.*avg \([0-9]*\).*/\1/p'; done | sort -n | head -1)
    st=$(for k in 1 2; do asuser env GB_DRIVER="$ref" "$HERE/tools/surfroots" 6000 300 2>/dev/null | sed -n 's/.*surfroots.*avg \([0-9]*\).*/\1/p'; done | sort -n | head -1)
    echo "surfroots avg per new texture: patched ${us:-?} us, stock ${st:-?} us ($ref)"
    [ -n "$us" ] && [ -n "$st" ] && [ $((us * 2)) -le "$st" ] || { echo "ROOTS SWEEP STILL SLOW"; rc=1; }
  fi
  if [ "$v" = icd ] || [ "$v" = all ]; then
    app=$(mktemp -d /tmp/xemtlv3.XXXX)
    for id in com.google.Chrome.xemtl-selftest com.example.xemtl-selftest; do
      mkdir -p "$app/$id.app/Contents/MacOS"; cp "$T" "$app/$id.app/Contents/MacOS/fltest"
      printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>%s</string><key>CFBundleExecutable</key><string>fltest</string></dict></plist>\n' $id > "$app/$id.app/Contents/Info.plist"
      codesign -f -s - "$app/$id.app" 2>/dev/null; chmod -R a+rX "$app"
    done
    local c o
    c=$(asuser env -u XEMTL_ICD_LIB GB_DRIVER="$drv" "$app/com.google.Chrome.xemtl-selftest.app/Contents/MacOS/fltest" 2>/dev/null | grep -o 'ICD loaded: .*libvulkan_intel[a-z_]*\.dylib' | grep -v venc)
    o=$(asuser env -u XEMTL_ICD_LIB GB_DRIVER="$drv" "$app/com.example.xemtl-selftest.app/Contents/MacOS/fltest" 2>/dev/null | grep -o 'ICD loaded: .*libvulkan_intel[a-z_]*\.dylib' | grep -v venc)
    echo "listed app   -> $c"; echo "unlisted app -> $o"
    if [ -f $CONF ] && grep -qx 'com.google.Chrome' $CONF; then
      [[ "$c" == *libvulkan_intel_perf.dylib ]] && [[ "$o" == *libvulkan_intel.dylib ]] || { echo "ICD ROUTING WRONG"; rc=1; }
    else
      echo "(icd-perf-apps not installed yet: the listed app must get the stock ICD too)"; [[ "$c" == *libvulkan_intel.dylib ]] || { echo "ICD ROUTING WRONG"; rc=1; }
    fi
    rm -rf "$app"
  fi
  return $rc
}

restore() {
  root; [ -f $BK ] || { echo "no backup $BK"; exit 1; }
  codesign -v $BK || { echo "backup signature check failed - not restoring"; exit 1; }
  install -o root -g wheel -m 755 $BK $X; rm -f $CONF
  echo "restored XeMTLDriver $(sha $X | cut -c1-8); removed $CONF"
}

V=${2:-all}
case "${1:-}" in
status) status;;
pretest)
  for v in ${2:-icd fmtlist roots all}; do
    [ "$(sha "$HERE/bin/XeMTLDriver.$v")" = "$(vsha $v)" ] || { echo "staged $v checksum mismatch"; exit 1; }
    echo "######## $v"; selftest "$HERE/bin/XeMTLDriver.$v" $v || { echo "PRETEST FAILED ($v) - do not install"; exit 1; }
  done; echo "PRETEST PASSED (staged drivers, fresh processes, nothing installed)";;
test) v=$(variant_of $X); selftest "" "$v" && echo "TEST PASSED ($v)" || { echo "TEST FAILED"; exit 1; };;
restore) restore; echo "Relaunch Chrome; reboot if the patched driver was loaded by WindowServer (i.e. you rebooted after installing).";;
install)
  root; [ -n "$(vsha $V | grep -v none)" ] || { echo "variant: icd | fmtlist | roots | all"; exit 2; }
  S="$HERE/bin/XeMTLDriver.$V"; cur=$(sha $X)
  [ "$(sha "$S")" = "$(vsha $V)" ] || { echo "staged checksum mismatch - not installing"; exit 1; }
  codesign -v "$S" || { echo "staged signature check failed"; exit 1; }
  case $cur in $BASE_SHA*) ;; $(vsha icd)|$(vsha fmtlist)|$(vsha roots)|$(vsha all)) [ -f $BK ] || { echo "patched driver installed but no backup"; exit 1; };;
    *) echo "installed XeMTLDriver is $(echo $cur | cut -c1-12), not 4acde32e or a v3 variant - not installing"; exit 1;; esac
  mkdir -p $B; [ -f $BK ] || { case $cur in $BASE_SHA*) cp -p $X $BK;; esac; }
  install -o root -g wheel -m 755 "$S" $X
  if [ "$V" = fmtlist ] || [ "$V" = roots ]; then rm -f $CONF; else install -o root -g wheel -m 644 "$HERE/icd-perf-apps" $CONF; fi
  echo "installed XeMTLDriver $V ($(sha $X | cut -c1-8)); backup $BK"
  if selftest "" $V; then
    echo "SELF-TEST PASSED."
    { [ "$V" = icd ] || [ "$V" = all ]; } && echo "icd: Cmd-Q Chrome and start it normally (no --env): its GPU process should map libvulkan_intel_perf.dylib (bash $0 status)."
    [ "$V" != icd ] && echo "fmtlist/roots: new processes (relaunch Chrome) use it now; WindowServer after a reboot (fmtlist: WindowServer unchanged by design)."
    echo "Rollback: sudo bash $0 restore. If WindowServer fails after a reboot: boot OCSAFE, run the restore line, reboot."
  else echo "SELF-TEST FAILED - restoring"; restore; exit 1; fi;;
*) sed -n 2,13p "$0"; exit 2;;
esac
