#!/bin/bash
# run.sh TAG URL SECS [chromium args...]: Playwright Chromium (tools/pw-gpu) on URL for SECS s with
#  - rAF frames/s (mm.mjs), GT act/req + RC6 % per 250 ms (telem.sh), GPU-process CPU % per s (ps),
#  - debug.xegfx_eb delta (execbuffer per-stage us) over the run,
#  - optional: SAMPLE_AT=<sec> -> `sample` of the GPU process for 5 s from that second.
# Output: measurements/TAG.{fps,gt,cpu,eb,sample}.txt. Read-only sysctls; nothing installed. Env passes to Chromium
# (e.g. XEMTL_VERBOSE=1 XEMTL_LOG_PATH=...; needs --disable-gpu-sandbox for the GPU process to write a log).
S=$(cd "$(dirname "$0")/.." && pwd); M=$S/measurements; T=$1; URL=$2; SECS=$3; shift 3
export PATH=~/tools/node-v26.15.0-darwin-x64/bin:$PATH PLAYWRIGHT_BROWSERS_PATH=~/hackintosh/tools/pw-gpu/browsers
sysctl -n debug.xegfx_eb > $M/$T.eb0
bash $S/tools/telem.sh $((SECS + 6)) $M/$T.gt.txt & TP=$!
bash $S/tools/ebsec.sh $((SECS + 6)) $M/$T.ebsec.txt & EP=$!
( for i in $(seq $((SECS + 6))); do
    pid=$(pgrep -f "chromium-1260.*type=gpu-process" | head -1)
    [ -n "$pid" ] && echo "$(date +%T) gpu $(ps -o %cpu= -p $pid) rend $(pgrep -f 'chromium-1260.*type=renderer' | xargs -n1 ps -o %cpu= -p 2>/dev/null | sort -rn | head -1)"
    if [ -n "$SAMPLE_AT" ] && [ "$i" = "$SAMPLE_AT" ] && [ -n "$pid" ]; then sample $pid 5 -file $M/$T.sample.txt >/dev/null 2>&1 & fi
    sleep 1; done > $M/$T.cpu.txt ) & CP=$!
(cd ~/hackintosh/tools/pw-gpu && node ${MM:-mm2.mjs} "$URL" $SECS "$@") > $M/$T.fps.txt 2>&1
sysctl -n debug.xegfx_eb > $M/$T.eb1
kill $TP $CP $EP 2>/dev/null; wait 2>/dev/null
# eb delta: per stage n and avg us
paste $M/$T.eb0 $M/$T.eb1 | awk 'NR>1 && NF>=12 { dn=$10-$3; ds=$12-$5; if (dn>0) printf "%-12s n %7d avg_us %9.1f\n", $1, dn, ds/dn }' > $M/$T.eb.txt
rm -f $M/$T.eb0 $M/$T.eb1
echo "== $T"; grep -v '^loaded\|^closed' $M/$T.fps.txt | awk '{print $3, $4}' | tr '\n' ' '; echo
awk '{s+=$NF; n++} END {if(n) printf "rc6%% avg %.0f  ", s/n}' <(grep -o 'rc6% [0-9-]*' $M/$T.gt.txt | awk '$2!=""')
awk '{s+=$3; n++} END {if(n) printf "gpu-proc cpu%% avg %.0f\n", s/n}' $M/$T.cpu.txt
grep -E '^(ioctl|v:pin|lut_miss|validate|req_add)' $M/$T.eb.txt
