#!/bin/bash
# Install / roll back the event-driven AC<->battery power policy.
#   sudo bash install-power-switch.sh [balanced|performance|saver]   install (default profile: balanced)
#   sudo bash install-power-switch.sh --off                          restore the previous tune script + pmset values
#   bash install-power-switch.sh --check                             no root: syntax/binary checks only
# Replaces /usr/local/bin/xegfx-hp-tune.sh (keeps LaunchDaemon org.hp.xegfx-tune), adds /usr/local/bin/hp-powerwatch
# and /usr/local/bin/hp-power-profile. Never touches debug.arlhwp.* / ThinkBookHWPFix, NVRAM, OCBOOT.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
BIN=/usr/local/bin/xegfx-hp-tune.sh
WATCH=/usr/local/bin/hp-powerwatch
PROF=/usr/local/bin/hp-power-profile
PL=/Library/LaunchDaemons/org.hp.xegfx-tune.plist
BK=/var/db/xegfx/power-switch-backup
batt_val(){ pmset -g custom | awk -v k="$1" '/^Battery Power/{b=1;next} /^AC Power/{b=0} b&&$1==k{print $2}'; }

check() {
  bash -n "$HERE/xegfx-hp-tune.sh" && bash -n "$HERE/hp-power-profile.sh" && bash -n "$HERE/power-watch.sh"
  file "$HERE/hp-powerwatch" | grep -q "x86_64" || { echo "hp-powerwatch missing/not x86_64 - build it (see hp-powerwatch.c)"; exit 1; }
  "$HERE/hp-powerwatch" --once >/dev/null
  if grep -n 'arlhwp' "$HERE/xegfx-hp-tune.sh" "$HERE/power-watch.sh" "$HERE/hp-power-profile.sh" | grep -v '^[^:]*:[0-9]*:#'; then
    echo "FAIL: a staged script uses debug.arlhwp (all-CPU rendezvous, panicked 2026-12-14)"; exit 1; fi
  echo "check ok"
}
[ "${1:-}" = "--check" ] && { check; exit 0; }
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }

restart_daemon() {
  launchctl bootout system "$PL" 2>/dev/null || true
  # kill a leftover helper from the old daemon instance (bootout kills the job's process group, this is a safety net)
  pkill -x hp-powerwatch 2>/dev/null || true
  sleep 1
  launchctl bootstrap system "$PL"
}

if [ "${1:-}" = "--off" ]; then
  [ -d "$BK" ] || { echo "no backup at $BK - nothing to roll back"; exit 1; }
  [ -f "$BK/xegfx-hp-tune.sh" ] && install -o root -g wheel -m 755 "$BK/xegfx-hp-tune.sh" "$BIN"
  rm -f "$WATCH" "$PROF" /var/run/hp-power-switch.state /var/run/hp-power-switch.pid /var/run/hp-powerwatch.fifo
  # restore the battery pmset values and the GPU boost knobs that were live before install
  [ -f "$BK/pmset" ] && while read -r k v; do [ -n "$v" ] && pmset -b "$k" "$v"; done < "$BK/pmset"
  [ -f "$BK/sysctl" ] && while read -r k v; do [ -n "$v" ] && sysctl -w "$k=$v" >/dev/null 2>&1 || true; done < "$BK/sysctl"
  restart_daemon
  mv "$BK" "$BK.restored.$(date +%Y%m%d%H%M%S)"
  echo "Rolled back to the previous tune script (15-s polling) and pmset battery values:"
  pmset -g custom | sed -n '/Battery Power/,/AC Power/p' | grep -E 'lowpowermode|lessbright'
  exit 0
fi

PROFILE=${1:-balanced}
case "$PROFILE" in balanced|performance|saver) ;; *) echo "unknown profile $PROFILE" >&2; exit 2;; esac
check
mkdir -p /var/db/xegfx
if [ ! -d "$BK" ]; then     # first install only: keep the pre-install state for --off
  mkdir -p "$BK"
  [ -f "$BIN" ] && cp -p "$BIN" "$BK/xegfx-hp-tune.sh"
  { echo "lowpowermode $(batt_val lowpowermode)"; echo "lessbright $(batt_val lessbright)"; } > "$BK/pmset"
  for k in debug.xegfx_gt_min debug.xegfxaccel_iop_xe_boost_us debug.xegfxaccel_iop_xe_boost_hold_ms debug.xegfxaccel_iop_xe_boost_mhz; do
    echo "$k $(sysctl -n $k 2>/dev/null || true)"; done > "$BK/sysctl"
  echo "backup -> $BK"
fi
install -o root -g wheel -m 755 "$HERE/hp-powerwatch" "$WATCH"
install -o root -g wheel -m 755 "$HERE/xegfx-hp-tune.sh" "$BIN"
install -o root -g wheel -m 755 "$HERE/hp-power-profile.sh" "$PROF"
echo "$PROFILE" > /var/db/xegfx/power-profile; chmod 644 /var/db/xegfx/power-profile
if [ ! -f "$PL" ]; then
  cat > "$PL" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>org.hp.xegfx-tune</string>
  <key>ProgramArguments</key><array><string>/bin/bash</string><string>$BIN</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><false/>
  <key>ProcessType</key><string>Interactive</string>
</dict></plist>
EOF
  chown root:wheel "$PL"; chmod 644 "$PL"
fi
plutil -lint "$PL"
restart_daemon
sleep 4
echo "--- state"; cat /var/run/hp-power-switch.state 2>/dev/null || echo "(no state yet - XeGfx not loaded? see log)"
echo "--- log"; tail -5 /var/db/xegfx/hp-tune.log
echo "Installed profile '$PROFILE'. Switch later: sudo hp-power-profile balanced|performance|saver. Roll back: sudo bash $0 --off"
