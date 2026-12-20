#!/bin/bash
# imsum.sh CSV [NBATCH]: INTEL_MEASURE csv -> per-event list of the last frame's batches + per-type totals over the last NBATCH batches
F=$1; N=${2:-40}
last=$(awk -F, 'NR>1{print $4}' $F | sort -n | tail -1); first=$((last - N))
awk -F, -v a=$first -v b=$last 'NR>1 && $4>a && $4<b {t[$9" fs "$15]+=$20; c[$9" fs "$15]++; tot+=$20} END{for(k in t) printf "%9.1f us/batchset  n %4d  %s\n", t[k], c[k], k; printf "TOTAL %.1f us over batches %d..%d\n", tot, a+1, b-1}' $F | sort -rn | head -30
