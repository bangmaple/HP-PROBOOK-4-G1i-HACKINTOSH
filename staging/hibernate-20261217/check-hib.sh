#!/bin/zsh
# Read-only hibernation checks. No sudo, no pmset changes, no nvram values printed (key names only).
#   zsh check-hib.sh boot     after the reboot with the hibernation EFI: kext loaded, HBFX routes, NVRAM, pmset
#   zsh check-hib.sh resume   after a hibernate test: did it resume from the image (same boot session) or cold boot?
#   zsh check-hib.sh mark     before a test: save the boot session id + XeGfx/WindowServer state to compare later
set -u
HERE=${0:A:h}
MARK=$HERE/hw-test/mark.txt
mkdir -p $HERE/hw-test
L=/usr/bin/log
sec() { print -- "\n== $1"; }

boot_id() { sysctl -n kern.boottime | sed 's/^{ sec = \([0-9]*\),.*/\1/'; }

case ${1:-boot} in
mark)
  { echo "boottime $(boot_id)"; echo "uuid-short $(sysctl -n kern.bootsessionuuid | cut -c1-8)";
    echo "windowserver $(pgrep -x WindowServer)"; echo "hibernatecount $(sysctl -n kern.hibernatecount)";
    echo "date $(date '+%Y-%m-%d %H:%M:%S')"; } > $MARK
  cat $MARK; echo "saved to $MARK";;
boot)
  sec "HibernationFixup loaded?"
  kextstat 2>/dev/null | grep -i hibernationfixup || echo "NOT loaded"
  sec "HBFX / Lilu kernel messages this boot"
  $L show --last boot --predicate 'process == "kernel" AND (eventMessage CONTAINS "HBFX" OR eventMessage CONTAINS "HibernationFixup")' --style compact 2>/dev/null | cut -c1-200 | tail -15
  sec "boot-args hbfx tokens"
  nvram boot-args 2>/dev/null | tr ' \t' '\n\n' | grep hbfx || echo "none"
  sec "RTC bank (expect: Only single RAM bank)"
  $L show --last boot --predicate 'process == "kernel" AND eventMessage CONTAINS "RTC: Only single"' --style compact 2>/dev/null | tail -1
  sec "pmset (hibernatemode/standby/hibernatefile)"
  pmset -g | grep -E 'hibernatemode|standby |hibernatefile|SleepDisabled|lowpowermode'
  sec "NVRAM hibernation key names present (values not printed)"
  nvram -p 2>/dev/null | awk '{print $1}' | grep -i -E 'boot-image|IOHibernateRTC|boot-signature|hbfx' || echo "none (expected while no hibernation is pending)"
  sec "OpenCore log (newest on OCBOOT), hibernation lines"
  f=$(ls -t /Volumes/OCBOOT/opencore-*.txt 2>/dev/null | head -1); [ -n "$f" ] && { echo "$f"; grep -a -E 'HibernateMode|Hibernation activation|hibernation is|boot-image is' "$f" | head; }
  sec "free space on Data volume (need > RAM, 32 GB)"
  df -h /System/Volumes/Data | tail -1;;
resume)
  sec "same boot session as the mark? (yes = resumed from the image, no = cold boot)"
  [ -f $MARK ] && cat $MARK
  echo "now: boottime $(boot_id) windowserver $(pgrep -x WindowServer) hibernatecount $(sysctl -n kern.hibernatecount)"
  if [ -f $MARK ] && [ "$(awk '/^boottime/{print $2}' $MARK)" = "$(boot_id)" ]; then echo "RESULT: same kernel session -> RESUMED (or the sleep never powered off)"; else echo "RESULT: different boot session -> COLD BOOT (image not used)"; fi
  sec "sleep policy decisions (type 4 = hibernate, 7 = Deep Idle, 3 = safe sleep, 5 = standby)"
  $L show --last 2h --predicate 'process == "kernel" AND (eventMessage CONTAINS "sleep params" OR eventMessage CONTAINS "sleep factors")' --style compact 2>/dev/null | cut -c1-200 | tail -8
  sec "kernel hibernation messages"
  $L show --last 2h --predicate 'process == "kernel" AND (eventMessage CONTAINS[c] "hibernate" OR eventMessage CONTAINS "IOPolled" OR eventMessage CONTAINS "HBFX" OR eventMessage CONTAINS[c] "sleepimage")' --style compact 2>/dev/null | cut -c1-220 | tail -40
  sec "pmset log (Sleep/Wake/HibernateStats)"
  pmset -g log | grep -E ' (Sleep|Wake|DarkWake|HibernateStats|Failure) ' | tail -8 | cut -c1-220
  sec "IOHibernateState (0 inactive, 1 hibernating, 2 woke from image)"
  ioreg -r -n IOPMrootDomain -l -w0 | grep -E '"IOHibernateState"|"Hibernate Mode"' | head -3
  sec "sleepimage"
  ls -la /var/vm/ 2>/dev/null
  sec "GPU after resume"
  sysctl -n debug.xegfx_pm 2>/dev/null
  ioreg -l -w0 | grep -E '"XeGfxPM"|"XeGfxFbSystemWakes"|"XeGfxFbPowerState"' | cut -c1-200 | head -4
  sec "HPECWake / GPU clamp (if clamped: sudo sysctl debug.hpecwake.replay=2)"
  sysctl -n debug.hpecwake.status 2>/dev/null | head -3
  sec "OpenCore log, hibernation lines"
  f=$(ls -t /Volumes/OCBOOT/opencore-*.txt 2>/dev/null | head -1); [ -n "$f" ] && { echo "$f"; grep -a -E 'HibernateMode|Hibernation activation|hibernation is|boot-image is' "$f" | head; }
  ;;
*) echo "usage: check-hib.sh boot|mark|resume";;
esac
