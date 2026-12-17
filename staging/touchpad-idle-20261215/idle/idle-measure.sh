#!/bin/zsh
# touchpad-idle-20261215: read-only idle-power snapshot. No sudo, writes only to stdout.
# Never reads debug.arlhwp.* ; debug.hphwp.status is safe.
# Usage: zsh idle-measure.sh [seconds]   (default 20; leave the machine alone, quit RustDesk/Activity Monitor first)
N=${1:-20}
PL=$HOME/hackintosh/usb/cpu-freq/pl-tools
IRQ=$HOME/hackintosh/usb/acpi-opt-20261215/tools/iorirq
echo "== $(date '+%F %T')  up $(uptime | sed 's/.*up \([^,]*\),.*/\1/')  power: $(pmset -g ps | head -1 | sed "s/Now drawing from //")"
echo "== boot-args: NVRAM $(nvram boot-args 2>/dev/null | cut -f2- | tr -d '\n' | wc -c | tr -d ' ') B, kernel sees $(sysctl -n kern.bootargs | tr -d '\n' | wc -c | tr -d ' ') B (max 1023)"
python3 -I - <<'PY'
import subprocess
nv = subprocess.run(['nvram', 'boot-args'], capture_output=True, text=True).stdout.split('\t', 1)[-1].split()
k = subprocess.run(['sysctl', '-n', 'kern.bootargs'], capture_output=True, text=True).stdout.split()
lost = [t for t in nv if t not in k]
print('   tokens NOT seen by the kernel:', ' '.join(lost) or 'none')
PY
echo "== touchpad / touchscreen mode"
ioreg -r -c VoodooI2CDeviceNub -l -w0 | grep -E '^\+-o|"Interrupt Mode"' | paste - - | sed 's/<class.*"Interrupt Mode"/ Interrupt Mode/; s/^/   /'
echo "== external framebuffer (phantom after HDMI unplug = still listed here with no cable)"
system_profiler SPDisplaysDataType 2>/dev/null | grep -E '^        [A-Za-z].*:$|Online' | sed 's/^ */   /'
echo "== package power / C-states (${N} s)"
"$PL/iorloop" 2000 $((N/2)) | awk '{print "   "$0}'
echo "== interrupt sources >= 5/s"
"$IRQ" 5000 1 5 | grep 'First Level' | awk '{print "   "$1, $2}'
echo "== HWPFix hook rate (~= CPU idle exits/s)"
a=$(sysctl -n debug.hphwp.status 2>/dev/null | grep -o 'calls=[0-9]*' | cut -d= -f2)
python3 -c 'import time; time.sleep(5)'
b=$(sysctl -n debug.hphwp.status 2>/dev/null | grep -o 'calls=[0-9]*' | cut -d= -f2)
[ -n "$a" ] && echo "   $(( (b - a) / 5 ))/s"
echo "== idle wakeups per process (10 s)"
top -l 3 -s 5 -n 40 -o idlew -stats pid,command,idlew 2>/dev/null | awk '/^PID/{s++} s>=2 && $1~/^[0-9]+$/{gsub(/\+/,"",$3); k=$1" "$2; if(s==2)a[k]=$3; else if(k in a) printf "   %-34s %7.0f/s\n",k,($3-a[k])/5}' | sort -k3 -nr | head -8
echo "== GPU"
echo "   $(sysctl -n debug.xegfx_gt 2>/dev/null)"
echo "== PCIe links (S0ixStandby -s0ixpcidump, if on)"
ioreg -rd1 -c S0ixStandby -a 2>/dev/null | python3 -I -c '
import plistlib, sys
try: d = plistlib.loads(sys.stdin.buffer.read())[0]
except Exception: sys.exit()
for x in d.get("PCIe link PM (awake)", []):
    if "ASPM" in x and ("root port" in x or not "integrated" in x): print("  ", x[:110])
'
cat <<'EOF'
== with sudo (run yourself, 10 s, shows the kernel's timer/IRQ sources and per-process wakeups):
   sudo powermetrics -n 2 -i 5000 --samplers cpu_power,tasks,interrupts --show-process-wakeups --show-process-energy | grep -E 'Package|C[0-9]+ residency|IRQ|kernel_task|Name|^ *[0-9a-zA-Z].*  [0-9]+\.[0-9]+ ' | head -80
EOF
