#!/bin/bash
# gpuframe.sh TAG LIB URL SECS [env...]: Playwright Chromium with INTEL_MEASURE=draw; prints GPU ms per frame (sum of all
# measured GPU events of the last 8 s / frames counted by the marker shader MARK, default bloom's blend 0x18c87d7c), GT act.
T=$1; LIB=$2; URL=$3; S=$4; shift 4
O=/private/tmp/claude-501/gf-$T.csv; rm -f $O
cd ~/hackintosh/tools/pw-gpu; export PATH=~/tools/node-v26.15.0-darwin-x64/bin:$PATH PLAYWRIGHT_BROWSERS_PATH=~/hackintosh/tools/pw-gpu/browsers WIN=${WIN:-1920,1024}
( sleep $((S-4)); for i in 1 2 3 4 5 6 7 8; do sysctl -n debug.xegfx_gt | awk '{print $4}'; sleep 0.4; done > /private/tmp/claude-501/gf-$T.gt ) &
env "$@" INTEL_MEASURE=draw,file=$O XEMTL_ICD_LIB=$LIB node mm2.mjs "$URL" $S --disable-gpu-sandbox $EXTRA > /private/tmp/claude-501/gf-$T.fps 2>&1; wait
python3 -I - "$O" "${MARK:-0x18c87d7c}" <<'P'
import sys,csv
rows=[r for r in csv.reader(open(sys.argv[1])) if len(r)>=20 and r[0].isdigit()]
end=int(rows[-1][1]); f=1e9/19.2e6*1  # timestamps in GPU ticks (19.2 MHz on ARL)
lo=end-int(8*19.2e6)
sel=[r for r in rows if int(r[0])>=lo]
tot=sum(float(r[19]) for r in sel); fr=sum(1 for r in sel if r[14]==sys.argv[2])
print("frames %d  GPU ms/frame %.2f" % (fr, tot/1000/max(fr,1)))
P
echo "GT act MHz: $(sort -n /private/tmp/claude-501/gf-$T.gt | tr '\n' ' ')"; grep top /private/tmp/claude-501/gf-$T.fps | tail -6 | awk '{print $3}' | tr '\n' ' '; echo
