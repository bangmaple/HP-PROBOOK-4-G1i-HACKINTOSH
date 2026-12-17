#!/bin/zsh
[ -n "$ZSH_VERSION" ] || exec /bin/zsh "$0" "$@"   # also works when started with bash
# Read-only, no sudo. One battery lid-sleep test for the sleep-pc10 steps.
#   zsh sleep-test.sh before <step>    right before closing the lid (step = 0, 1, 2, 3)
#   zsh sleep-test.sh after  <step>    within 10 min of the wake (kernel log keeps ~1 h)
# Writes results/<time>-step<step>-{before,after}.txt. Uses the existing kits' read-only tools.
emulate -L zsh
HERE=${0:A:h}; R=$HERE/results; mkdir -p $R
HINT=$HOME/hackintosh/usb/s0ix-hint-20261216
PLAN=$HOME/hackintosh/usb/s0ix-plan-20261216
st=${2:-x}
batt() { ioreg -rn AppleSmartBattery -w0 | grep -E '"(AppleRawCurrentCapacity|CurrentCapacity|ExternalConnected)" =' | tr -d ' ' | tr '\n' ' '; echo; }
case "$1" in
before)
  out=$R/$(date +%Y%m%d-%H%M%S)-step$st-before.txt
  { echo "== $(date) step $st before"; batt; pmset -g batt | tail -1
    echo "USB-C devices (should be none):"; ioreg -p IOUSB -w0 | grep -E '^\+-o|  \+-o' | cut -c1-90
    echo "en0: $(ifconfig en0 | grep status)"
    ioreg -r -c RTL8111 -w0 -d1 | grep -o '"HP sleep L1.2" = "[^"]*"'
    zsh $HINT/sleep-cores.sh before
  } 2>&1 | tee $out; echo "saved $out. Now close the lid for 30 min (on battery, nothing on USB-C)." ;;
after)
  out=$R/$(date +%Y%m%d-%H%M%S)-step$st-after.txt
  { echo "== $(date) step $st after"; batt; pmset -g batt | tail -1
    echo "== sleep/wake"; pmset -g log | awk '$4 ~ /^(Sleep|Wake|DarkWake)$/' | tail -8 | cut -c1-180
    echo "== per-core / package residency"; zsh $HINT/sleep-cores.sh after
    echo "== S0ixStandby last sleep"
    ioreg -a -r -c S0ixStandby -d1 | python3 -I -c '
import plistlib, sys
d = plistlib.loads(sys.stdin.buffer.read()); d = d[0] if isinstance(d, list) else d
want = ("Sleep count", "PCI-PM L1.2 last sleep", "TCSS D3cold last sleep", "Key status at halt",
        "Substate residency this sleep", "Last halt C-state percent", "Last C-state percent")
def walk(o):
    if isinstance(o, dict):
        for k, v in o.items():
            if k in want: print("%s: %s" % (k, v))
            walk(v)
    elif isinstance(o, list):
        for x in o: walk(x)
walk(d)'
    echo "== required-and-unmet bits at the halt"; python3 -I $HERE/tools/arl-req-decode.py
    echo "== Realtek"
    ioreg -r -c RTL8111 -w0 -d1 | grep -o '"HP sleep L1.2" = "[^"]*"'
    log show --last 1h --style compact --predicate 'eventMessage CONTAINS "RTL8111: sleep L1.2" OR eventMessage CONTAINS "RTL8111: Link" OR eventMessage CONTAINS "Link up on en" OR eventMessage CONTAINS "Link down on en"' 2>/dev/null | tail -12 | cut -c1-220
    echo "en0: $(ifconfig en0 | grep status)"
  } 2>&1 | tee $out
  zsh $PLAN/s0ix-report.sh step$st >/dev/null 2>&1 && echo "(full s0ix-report also saved in $PLAN/results)"
  echo "saved $out" ;;
*) sed -n 2,5p $0; exit 1 ;;
esac
