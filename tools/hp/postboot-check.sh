#!/bin/bash
# Post-reboot verification (read-only, no sudo). Redacts MAC addresses. Never touches debug.arlhwp.
R(){ sed -E 's/([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}/XX:XX/g'; }
echo "== boot"; uptime; nvram 4D1FDA02-38C7-4A6A-9CC6-4BCCA8B30102:boot-path 2>/dev/null | grep -oE 'EFI\\[A-Z]+'
nvram boot-args | grep -oE '\-itl[a-z0-9]+' | tr '\n' ' '; echo
echo "== kexts"; kextstat 2>/dev/null | grep -E 'ForbiddenItlwm|HWPFix|XeGfx |XeGfxDisplay|XeGfxAccel' | awk '{print $6,$7}'
shasum -a 256 /Library/Extensions/XeGfx.kext/Contents/MacOS/XeGfx | cut -c1-16
echo "== wifi"; ifconfig en1 2>/dev/null | grep -E 'status'; ifconfig awdl0 2>/dev/null | grep -E 'flags|status'
netstat -I awdl0 -b 2>/dev/null | head -3
echo "== AWDL listener (ioreg)"
ioreg -l -w0 -d 2 2>/dev/null | grep -oE '"ITLAWDL(MldFix|Coex(Added|MacResult|BindResult|StaResult|QueueStage|QueueResult|AddrApplied|AddrFailures|TxSubmitted|TxOK|TxFailed|MgmtOK|MgmtFailed|DataRx))"[^,}]*' | R | sort -u
echo "== fw errors this boot"
/usr/bin/log show --last boot --style compact --predicate 'eventMessage CONTAINS "SYSASSERT" OR eventMessage CONTAINS "LMAC_FATAL" OR eventMessage CONTAINS "Error Log Dump"' 2>/dev/null | grep -vc 'log run'
echo "== AW start warnings (last 10m)"
/usr/bin/log show --last 10m --style compact --predicate 'eventMessage CONTAINS[c] "Did not get AW start event"' 2>/dev/null | grep -vc 'log run'
echo "== CPU kext"; sysctl -n debug.hphwp.version 2>/dev/null || echo "hphwp absent"
echo "== GPU"; sysctl -n debug.xegfx_gt 2>/dev/null
/usr/bin/log show --last boot --predicate 'sender == "XeGfx"' 2>/dev/null | grep -E "perf_limit_reasons|Fence expiration" | cut -c1-200 | tail -5
B=/Users/bangmaple/hackintosh/tools/hp/gpubench
if [ -x "$B" ]; then ("$B" 5 >/tmp/gpubench.$$ 2>&1 &); for i in 1 2 3 4; do /bin/sleep 1; sysctl -n debug.xegfx_gt | awk '{print "  load:",$3,$4,$5,$6}'; done
  /bin/sleep 3; grep -v shader /tmp/gpubench.$$ || echo "  gpubench did not finish (GPU stuck?)"; pkill -f tools/hp/gpubench; rm -f /tmp/gpubench.$$; fi
echo "== webcam 422"; ls /Library/GPUBundles/xemtl/enable-sandbox-xgdr 2>/dev/null
echo "== panics since boot"; find /Library/Logs/DiagnosticReports -name 'Kernel-*.panic' -newer /private/var/run/bootstrap_handoff 2>/dev/null; ls -t /Library/Logs/DiagnosticReports | head -3
