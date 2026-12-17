#!/bin/bash
# CPU frequency/EPP stack for HP ProBook 4 G1i (Core Ultra 7 255H). Staged in usb/cpu-freq; run by the user.
#   bash install-cpu-freq.sh --check          no root: build/syntax/safety checks only
#   sudo bash install-cpu-freq.sh             install everything (kext into EFI/OC + EFI/OCXE, scripts, tool)
#   sudo bash install-cpu-freq.sh --scripts   only the userland part (works with either kext; EPP needs 1.1.2-hp)
#   sudo bash install-cpu-freq.sh --kext      only ThinkBookHWPFix 1.1.2-hp into EFI/OC + EFI/OCXE
#   sudo bash install-cpu-freq.sh --off       restore the previous kext (both EFIs) and previous scripts
# The kext part needs the OpenCore partition mounted:  sudo diskutil mount disk0s5   (-> /Volumes/OCBOOT)
# Kext change takes effect after a reboot; config.plist is NOT modified (same BundlePath / ExecutablePath).
# Never touches debug.arlhwp.* (ThinkBookHWPFix 1.1.1 rendezvous sysctls), NVRAM, or pmset lowpowermode (stays 0).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; HP="$(cd "$HERE/../.." && pwd)"
KEXT="$HERE/hwpfix-src/build/ThinkBookHWPFix.kext"
EFIS="/Volumes/OCBOOT/EFI/OC /Volumes/OCBOOT/EFI/OCXE"
BK=/var/db/xegfx/cpu-freq-backup
KBK="$HP/backups/cpu-freq-kext"
BIN=/usr/local/bin/xegfx-hp-tune.sh PROF=/usr/local/bin/hp-power-profile CF=/usr/local/bin/hp-cpufreq
PL=/Library/LaunchDaemons/org.hp.xegfx-tune.plist

check() {
  local ok=1
  bash -n "$HERE/xegfx-hp-tune.sh" && bash -n "$HERE/hp-power-profile.sh" && bash -n "$HERE/power-watch.sh" || ok=0
  # code lines (comments stripped) must not reference the 1.1.1 node
  if sed 's/#.*//' "$HERE/xegfx-hp-tune.sh" "$HERE/hp-power-profile.sh" "$HERE/power-watch.sh" | grep -n 'arlhwp'; then
    echo "FAIL: staged script uses debug.arlhwp"; ok=0; fi
  grep -q 'lowpowermode "\$B_LPM"' "$HERE/xegfx-hp-tune.sh" && \
    awk '/^profile_batt\(\)/,/^}/' "$HERE/xegfx-hp-tune.sh" | grep -E '^[[:space:]]+(performance|saver|[*])[)]' | awk '{print $7}' | grep -qv '^0$' && { echo "FAIL: a profile enables Low Power Mode"; ok=0; }
  file "$HERE/cpufreq" | grep -q x86_64 || { echo "FAIL: cpufreq not built"; ok=0; }
  [ -f "$KEXT/Contents/MacOS/ThinkBookHWPFix" ] || { echo "FAIL: kext not built (hwpfix-src/build.sh)"; ok=0; }
  if [ -f "$KEXT/Contents/MacOS/ThinkBookHWPFix" ]; then
    [ "$(defaults read "$KEXT/Contents/Info" CFBundleIdentifier)" = com.thinkbook.HWPFix ] || { echo "FAIL: bundle id"; ok=0; }
    [ "$(defaults read "$KEXT/Contents/Info" CFBundleVersion)" = 1.1.2 ] || { echo "FAIL: kext version"; ok=0; }
    strings "$KEXT/Contents/MacOS/ThinkBookHWPFix" | grep -q '1.1.2-hp' || { echo "FAIL: not the -hp build"; ok=0; }
    echo "kext sha256 $(shasum -a 256 "$KEXT/Contents/MacOS/ThinkBookHWPFix" | cut -d' ' -f1)"
  fi
  [ $ok = 1 ] && echo "check ok" || { echo "check FAILED"; return 1; }
}
[ "${1:-}" = --check ] && { check; exit $?; }
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }

restart_daemon() {
  [ -f "$PL" ] || { echo "no $PL (power-switch not installed?) - scripts copied, daemon not restarted"; return 0; }
  launchctl bootout system "$PL" 2>/dev/null || true
  pkill -x hp-powerwatch 2>/dev/null || true
  sleep 1; launchctl bootstrap system "$PL"
}

kext_install() {
  [ -d /Volumes/OCBOOT/EFI ] || { echo "OCBOOT not mounted: sudo diskutil mount disk0s5" >&2; exit 1; }
  local ts; ts=$(date +%Y%m%d-%H%M%S); mkdir -p "$KBK"
  for d in $EFIS; do
    [ -d "$d/Kexts/ThinkBookHWPFix.kext" ] || { echo "skip $d (no ThinkBookHWPFix.kext there)"; continue; }
    local n; n=$(basename "$d")
    if [ ! -d "$KBK/$n.ThinkBookHWPFix.kext" ]; then   # keep the FIRST pre-install kext for --off
      cp -R "$d/Kexts/ThinkBookHWPFix.kext" "$KBK/$n.ThinkBookHWPFix.kext"
    fi
    cp -R "$d/Kexts/ThinkBookHWPFix.kext" "$KBK/$n.ThinkBookHWPFix.kext.$ts"
    rm -rf "$d/Kexts/ThinkBookHWPFix.kext"; cp -R "$KEXT" "$d/Kexts/ThinkBookHWPFix.kext"
    echo "$n: ThinkBookHWPFix -> 1.1.2-hp ($(shasum -a 256 "$d/Kexts/ThinkBookHWPFix.kext/Contents/MacOS/ThinkBookHWPFix" | cut -c1-16)...)"
  done
  local v="$HP/tools/oc/x/Utilities/ocvalidate/ocvalidate"
  [ -x "$v" ] && for d in $EFIS; do "$v" "$d/config.plist" | tail -1; done || true
  echo "Kext backups: $KBK. Reboot to load 1.1.2-hp. Fallback without it: boot-arg -arlhwpoff, or EFI/OCGOP / OCSAFE."
}

scripts_install() {
  mkdir -p /var/db/xegfx
  if [ ! -d "$BK" ]; then
    mkdir -p "$BK"
    for f in "$BIN" "$PROF" "$CF"; do [ -f "$f" ] && cp -p "$f" "$BK/"; done
    echo "script backup -> $BK"
  fi
  install -o root -g wheel -m 755 "$HERE/xegfx-hp-tune.sh" "$BIN"
  install -o root -g wheel -m 755 "$HERE/hp-power-profile.sh" "$PROF"
  install -o root -g wheel -m 755 "$HERE/cpufreq" "$CF"
  pmset -b lowpowermode 0; pmset -c lowpowermode 0          # user rule
  restart_daemon; sleep 4
  echo "--- state"; cat /var/run/hp-power-switch.state 2>/dev/null || true
  echo "--- debug.hphwp.version: $(sysctl -n debug.hphwp.version 2>/dev/null || echo 'absent (1.1.1 loaded: EPP switching inactive until reboot with 1.1.2-hp)')"
}

if [ "${1:-}" = --off ]; then
  if [ -d /Volumes/OCBOOT/EFI ]; then
    for d in $EFIS; do n=$(basename "$d")
      if [ -d "$KBK/$n.ThinkBookHWPFix.kext" ]; then
        rm -rf "$d/Kexts/ThinkBookHWPFix.kext"; cp -R "$KBK/$n.ThinkBookHWPFix.kext" "$d/Kexts/ThinkBookHWPFix.kext"
        echo "$n: restored previous ThinkBookHWPFix ($(defaults read "$d/Kexts/ThinkBookHWPFix.kext/Contents/Info" CFBundleVersion))"
      fi
    done
  else echo "OCBOOT not mounted - kext NOT restored (sudo diskutil mount disk0s5, then re-run --off)"; fi
  if [ -d "$BK" ]; then
    # the tune script lives on: restore the pre-install copy (power-switch version); drop the tool if it was new
    if [ -f "$BK/xegfx-hp-tune.sh" ]; then
      # never bring back a version with Low Power Mode on battery (installed 19:18 copy had saver lpm=1)
      sed -i '' 's/echo "800 4000 200 1600 1 1"/echo "800 4000 200 1600 0 1"/' "$BK/xegfx-hp-tune.sh"
      install -o root -g wheel -m 755 "$BK/xegfx-hp-tune.sh" "$BIN"; fi
    [ -f "$BK/hp-power-profile" ] && install -o root -g wheel -m 755 "$BK/hp-power-profile" "$PROF"
    if [ -f "$BK/hp-cpufreq" ]; then install -o root -g wheel -m 755 "$BK/hp-cpufreq" "$CF"; else rm -f "$CF"; fi
    # EPP back to XCPM/CPUFriend if 1.1.2-hp is still loaded this boot
    v=$(sysctl -n debug.hphwp.version 2>/dev/null || true); [ -n "$v" ] && sysctl -w debug.hphwp.epp_override=-1 debug.hphwp.max_floor=0 >/dev/null || true
    restart_daemon
    mv "$BK" "$BK.restored.$(date +%Y%m%d%H%M%S)"; echo "scripts restored"
  fi
  pmset -b lowpowermode 0; pmset -c lowpowermode 0
  echo "Done. Reboot to load the previous kext."
  exit 0
fi

check
case "${1:-all}" in
  --kext) kext_install;;
  --scripts) scripts_install;;
  all|"") kext_install; scripts_install;;
  *) echo "unknown option $1" >&2; exit 2;;
esac
