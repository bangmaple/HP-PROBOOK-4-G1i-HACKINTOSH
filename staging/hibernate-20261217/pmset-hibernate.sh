#!/bin/zsh
# USER-RUN. The only script in this kit that changes pmset (it calls sudo itself). Claude never runs it.
#   zsh pmset-hibernate.sh            = check: read-only, prints free space vs need, gates, current pmset
#   zsh pmset-hibernate.sh test       one-off test on AC:  sudo pmset -a hibernatemode 25   (then: pmset sleepnow)
#   zsh pmset-hibernate.sh battery    daily use:           sudo pmset -b hibernatemode 25   (battery only; AC keeps Deep Idle)
#   zsh pmset-hibernate.sh undo       exact undo:          sudo pmset -a hibernatemode 0 standby 0 standbydelaylow 10800 \
#                                                            standbydelayhigh 86400 highstandbythreshold 50
#                                                          sudo rm -f /var/vm/sleepimage
#   zsh pmset-hibernate.sh selftest   checks the space gate arithmetic (no system access)
# test/battery refuse unless ALL gates pass: free space >= RAM + 4 GiB, HibernationFixup loaded, hbfx-ahbm in the
# running boot-args, uptime >= 120 s. Mode 3 and standby are never set (see README section 3).
# MIN_FREE_GIB=<n> lowers the space target (never below 20 GiB = xnu 16 GiB minimum file + 1 GiB margin + slack).
set -u
HERE=${0:A:h}
GiB=1073741824
FLOOR_GIB=20

need_bytes() {  # $1 = RAM bytes; prints the free-space target in bytes
  local n=$(( $1 + 4 * GiB ))
  if [ -n "${MIN_FREE_GIB:-}" ]; then
    local m=$(( MIN_FREE_GIB < FLOOR_GIB ? FLOOR_GIB : MIN_FREE_GIB ))
    n=$(( m * GiB ))
  fi
  echo $n
}

space_ok() {  # $1 = free bytes, $2 = RAM bytes
  [ $1 -ge $(need_bytes $2) ]
}

gates() {  # prints status, returns 0 only if every gate passes
  local ok=0 ram free need up hbfx args
  ram=$(sysctl -n hw.memsize)
  free=$(( $(df -k /System/Volumes/Data | tail -1 | awk '{print $4}') * 1024 ))
  need=$(need_bytes $ram)
  printf 'free on APFS container (Data): %d GiB, need >= %d GiB (RAM %d GiB + 4)\n' $((free/GiB)) $((need/GiB)) $((ram/GiB))
  if space_ok $free $ram; then echo "  space: OK"; else
    echo "  space: NOT ENOUGH. Free $(( (need-free)/GiB + 1 )) GiB more first (sleepimage must be on the boot volume; xnu"
    echo "         preallocates >= 'Hibernate File Min' 16 GiB, up to ~half of used RAM, and aborts hibernation if it can't)"; ok=1; fi
  if kextstat 2>/dev/null | grep -q as.lvs1974.HibernationFixup; then echo "  HibernationFixup: loaded"; else
    echo "  HibernationFixup: NOT loaded (install.sh + reboot first; without it the image is thrown away = cold boot)"; ok=1; fi
  args=$(sysctl -n kern.bootargs)
  if [[ " $args " == *" hbfx-ahbm="* ]]; then echo "  boot-args: hbfx-ahbm present"; else echo "  boot-args: hbfx-ahbm MISSING"; ok=1; fi
  up=$(( $(date +%s) - $(sysctl -n kern.boottime | sed 's/^{ sec = \([0-9]*\),.*/\1/') ))
  if [ $up -ge 120 ]; then echo "  uptime: ${up}s OK"; else echo "  uptime: ${up}s (< 120 s: XeGfxResident not in the power tree yet)"; ok=1; fi
  return $ok
}

show() { pmset -g custom | grep -E 'Power:|hibernatemode|standby|hibernatefile'; ls -la /var/vm/sleepimage 2>/dev/null || echo "no /var/vm/sleepimage"; }

case ${1:-check} in
check) gates && echo "VERDICT: ready for 'test'" || echo "VERDICT: not ready (hibernatemode stays 0; nothing changed)"; show;;
test)
  gates || { echo "refusing: gates failed, nothing changed"; exit 1; }
  sudo pmset -a hibernatemode 25 || exit 1
  show
  echo "Now: save work, then  zsh $HERE/check-hib.sh mark && pmset sleepnow"
  echo "After the test (pass or fail): zsh $HERE/pmset-hibernate.sh undo";;
battery)
  gates || { echo "refusing: gates failed, nothing changed"; exit 1; }
  sudo pmset -b hibernatemode 25 || exit 1
  show;;
undo)
  sudo pmset -a hibernatemode 0 standby 0 standbydelaylow 10800 standbydelayhigh 86400 highstandbythreshold 50
  sudo rm -f /var/vm/sleepimage
  show;;
selftest)
  r=34359738368   # 32 GiB
  space_ok $((16 * GiB)) $r && { echo "FAIL 16 GiB free passed"; exit 1; }
  space_ok $((36 * GiB)) $r || { echo "FAIL 36 GiB free refused"; exit 1; }
  space_ok $((35 * GiB)) $r && { echo "FAIL 35 GiB free passed"; exit 1; }
  [ $(MIN_FREE_GIB=5 need_bytes $r) -eq $((20 * GiB)) ] || { echo "FAIL floor"; exit 1; }
  [ $(MIN_FREE_GIB=24 need_bytes $r) -eq $((24 * GiB)) ] || { echo "FAIL override"; exit 1; }
  echo "selftest OK";;
*) echo "usage: pmset-hibernate.sh [check|test|battery|undo|selftest]"; exit 1;;
esac
