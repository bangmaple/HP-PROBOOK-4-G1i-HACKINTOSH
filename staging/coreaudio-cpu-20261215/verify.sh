#!/bin/zsh
# Read-only verification (no sudo). Shows: which interrupt (MSI "HDAS 1" vs INTx "HDAS 0") VoodooHDA uses,
# whether HDA interrupts arrive, whether the output engine's loop counter advances, and coreaudiod CPU/log storm.
HERE="${0:A:h}"; T="$HERE/tools"
echo "== VoodooHDA AllowMSI property (live):"; ioreg -r -c VoodooHDADevice -d1 -l -w0 | grep -E '"AllowMSI"'
echo "== HDA interrupts over 5 s (expect HDAS 0 non-zero after fix while audio plays; ~1.5/s per running stream):"
"$T/hda-irq-count" 5 HDAS | grep "Handler Count"
echo "== IOAudioEngine status (loop must advance by ~1 every 0.68 s while state=1):"
"$T/vhda-engine-status" 2 500 | grep -E "^==|t=  2"
echo "== audio power assertions:"; pmset -g assertions | grep -A1 "com.apple.audio" | grep -E "named|Created"
echo "== coreaudiod CPU (expect < 3 % idle):"; top -l 3 -s 2 -stats pid,command,cpu,idlew | grep -E " coreaudiod" | tail -2
echo "== coreaudiod IsoTooOld storm in last 2 min (expect 0):"
/usr/bin/log show --last 2m --predicate 'process == "coreaudiod" AND (eventMessage CONTAINS "EndWriting" OR eventMessage CONTAINS "QUARANTINED")' --style compact 2>/dev/null | grep -c -E "EndWriting|QUARANTINED"
