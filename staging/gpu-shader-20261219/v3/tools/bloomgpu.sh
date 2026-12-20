#!/bin/bash
# bloomgpu.sh TAG LIB [env...]: local three.js bloom (http://127.0.0.1:8765 mirror) in Chrome 159 with the user's flags
# and INTEL_MEASURE=draw; prints GPU ms/frame (all measured GPU events of the last 6 s / frames marked by bloom's blend
# shader 0x18c87d7c), per-op totals, and rAF fps. Output measurements/TAG.{csv,txt}.
T=$1; LIB=$2; shift 2; H=$(cd "$(dirname "$0")/.." && pwd); M=$H/measurements
CSV=/private/tmp/claude-501/bg-$T.csv; rm -f $CSV
env "$@" INTEL_MEASURE=draw,file=$CSV XEMTL_ICD_LIB=$LIB bash $H/tools/c159.sh $M/$T.txt http://127.0.0.1:8765/examples/webgl_postprocessing_unreal_bloom.html ${SECS:-14}
python3 -I - "$CSV" ${MARK:-0x39c5fe} <<'P' | tee $M/$T.sum
import sys, csv, collections
rows = [r for r in csv.reader(open(sys.argv[1])) if len(r) >= 20 and r[0].isdigit()]
end = int(rows[-1][1]); lo = end - int(6 * 19.2e6)
sel = [r for r in rows if int(r[0]) >= lo]
fr = sum(1 for r in sel if r[14] == sys.argv[2]) or 1
tot = sum(float(r[19]) for r in sel)
print("frames %d  GPU ms/frame %.2f" % (fr, tot / 1000 / fr))
k = collections.Counter(); n = collections.Counter()
for r in sel: k[r[8] + " fs " + r[14]] += float(r[19]); n[r[8] + " fs " + r[14]] += 1
for key, v in k.most_common(14): print("%7.3f ms/frame  n/frame %5.1f  %s" % (v / 1000 / fr, n[key] / fr, key))
P
grep " top " $M/$T.txt | tail -6 | awk '{print $3}' | tr '\n' ' '; echo
