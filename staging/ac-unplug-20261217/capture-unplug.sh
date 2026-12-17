#!/bin/zsh
# capture-unplug.sh: user-run, NO sudo.  Records the AC->DC transition at 4 Hz so the stall can be attributed.
#   zsh capture-unplug.sh [seconds=14] [label]
# Start it while ON AC with something animating (a video, or scroll a page); unplug the adapter when it says UNPLUG.
# Reads only named sysctls (debug.hphwp.edp/status/unplug, debug.xegfx_gt, debug.xegfxaccel_*, debug.hpecwake.status).
# Never reads debug.arlhwp.* and never enumerates the debug tree.  Output: capture-<time>[-label]/ next to this script.
set -u
HERE=${0:A:h}
DUR=${1:-14}; LABEL=${2:-}
D="$HERE/capture-$(date +%Y%m%d-%H%M%S)${LABEL:+-$LABEL}"; mkdir -p "$D"
T0=$(date '+%Y-%m-%d %H:%M:%S')
echo "capturing ${DUR}s into $D"
{ echo "start $T0"; sysctl -n kern.boottime; sysctl -n kern.bootargs | tr ' ' '\n' | grep -E '^(xegfx|hphwp|hpec|arlhwp_epp)' ; } > "$D/meta.txt" 2>&1
python3 -I - "$D" "$DUR" <<'PY'
import subprocess, sys, time, re, os
D, dur = sys.argv[1], float(sys.argv[2])
def sc(k):
    try: return subprocess.run(["/usr/sbin/sysctl","-n",k],capture_output=True,text=True,timeout=2).stdout.strip()
    except Exception as e: return "ERR %s"%e
def batt():
    try: o=subprocess.run(["/usr/sbin/ioreg","-rn","AppleSmartBattery","-d1"],capture_output=True,text=True,timeout=2).stdout
    except Exception: return {}
    r={}
    for k in ("ExternalConnected","InstantAmperage","Voltage"):
        m=re.search(r'^\s*"%s" = (\S+)'%k,o,re.M); r[k]=m.group(1) if m else "?"
    return r
def hexf(pat,s):
    m=re.search(pat,s); return m.group(1) if m else "-"
raw=open(os.path.join(D,"samples.txt"),"w"); csv=open(os.path.join(D,"timeline.csv"),"w")
cols="t,ac,amps,mV,msr64F,pkg1B1,core19C,gt0_plr,pl4,bdprochot,gt_act,gt_req,gt_min,mark_timeouts,late,late_cleared,defer_forced,x13".split(",")
csv.write(",".join(cols)+"\n")
gtkeys=["debug.xegfxaccel_iop_xe_mark_timeouts","debug.xegfxaccel_iop_xe_late","debug.xegfxaccel_iop_xe_late_cleared","debug.xegfxaccel_iop_xe_defer_forced"]
t_end=time.time()+dur; said=False; t_start=time.time()
while time.time()<t_end:
    t=time.time()
    if not said and t-t_start>=2: print("\a>>> UNPLUG THE AC ADAPTER NOW <<<", flush=True); said=True
    ts=time.strftime("%H:%M:%S",time.localtime(t))+".%03d"%int((t%1)*1000)
    edp=sc("debug.hphwp.edp"); st=sc("debug.hphwp.status"); gt=sc("debug.xegfx_gt")
    unp=sc("debug.hphwp.unplug"); ec=sc("debug.hpecwake.status"); x13=sc("debug.xegfxaccel_x13")
    acc=[sc(k) for k in gtkeys]; b=batt()
    ts_line=next((l for l in st.splitlines() if l.startswith("TS:")),"")
    raw.write("=== %s\n%s\n%s\n%s\nGT %s\nUNPLUG %s\nECWAKE %s\nX13 %s\nACC %s\nBATT %s\n"%(ts,edp,"\n".join(l for l in st.splitlines() if not l.startswith("CPU")),"",gt,unp,ec,x13," ".join(acc),b))
    row=[ts,b.get("ExternalConnected","?"),b.get("InstantAmperage","?"),b.get("Voltage","?"),
         hexf(r"64F=(0x[0-9a-f]+)",edp),hexf(r"1B1=(0x[0-9a-f]+)",edp),hexf(r"19C=(0x[0-9a-f]+)",edp),
         hexf(r"GT0_PERF_LIMIT_REASONS\(1381A8\)=(0x[0-9a-f]+)",edp),hexf(r"PL4\(601\)=(\d+W)",edp),
         hexf(r"BDPROCHOT\(1FC bit0\)=(\d)",ts_line),hexf(r"act (\d+)",gt),hexf(r"req (\d+)",gt),hexf(r"min (\d+)",gt)]+acc+[("on" if x13.startswith("X13 on") else "off" if x13.startswith("X13 off") else "-")]
    csv.write(",".join(row)+"\n"); csv.flush()
    time.sleep(max(0,0.25-(time.time()-t)))
raw.close(); csv.close()
PY
T1=$(date '+%Y-%m-%d %H:%M:%S')
echo "end $T1" >> "$D/meta.txt"
sleep 1
/usr/bin/log show --start "$T0" --end "$(date '+%Y-%m-%d %H:%M:%S')" --style compact \
  --predicate 'process == "kernel" AND (eventMessage CONTAINS "XeGfx" OR eventMessage CONTAINS "XEGFX" OR eventMessage CONTAINS "NMXAccel" OR eventMessage CONTAINS "X13" OR eventMessage CONTAINS "hphwp" OR eventMessage CONTAINS "HWPFix" OR eventMessage CONTAINS "HPECWake" OR eventMessage CONTAINS "PMRD" OR eventMessage CONTAINS "SmartBattery" OR eventMessage CONTAINS "ACPI" OR eventMessage CONTAINS[c] "underrun" OR eventMessage CONTAINS[c] "pmdemand" OR eventMessage CONTAINS[c] "sagv")' \
  2>/dev/null | awk '!seen[substr($0,24)]++' > "$D/kernel.txt"
/usr/bin/log show --start "$T0" --end "$(date '+%Y-%m-%d %H:%M:%S')" --style compact \
  --predicate '(process == "powerd" AND eventMessage CONTAINS[c] "power source") OR process == "WindowServer" AND eventMessage CONTAINS[c] "timeout"' 2>/dev/null | head -200 > "$D/userland.txt"
for f in "/Library/Logs/CoreMonitor/helper.log" "/Library/Application Support/CoreMonitor/helper.log" /var/db/xegfx/hp-tune.log; do
  [ -r "$f" ] && { echo "== $f"; tail -15 "$f"; }; done > "$D/daemons.txt" 2>/dev/null
# redact identifiers
sed -i '' -E 's/([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}/<mac>/g; s/[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}/<uuid>/g' "$D"/*.txt
echo "--- timeline (ac, amps, 64F, 1B1, GT0 limits, PL4, BDPROCHOT, GT act/req/min, mark timeouts, late) ---"
column -t -s, "$D/timeline.csv" | cut -c1-200
echo "--- kernel lines ---"; grep -E "arming anyway|stopped waiting|X13|GT min|late frame|underrun|ac 0|ac 1|hphwp|HPECWake" "$D/kernel.txt" | cut -c12-200 | head -40
echo "saved $D  (send this folder name back)"
