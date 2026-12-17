#!/bin/zsh
# Read-only post-boot check: core idrfix, media GT, decode, AirDrop awdl16 stage 10. Never touches debug.arlhwp.
R='s/([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}/MAC/g'
echo "== boot: $(sysctl -n kern.boottime | sed 's/.*} //')"
echo "== core file: $(shasum -a 256 /Library/Extensions/XeGfx.kext/Contents/MacOS/XeGfx | cut -c1-8)  running UUID: $(kextstat -b org.watchthelight.XeGfx 2>/dev/null | awk 'NR==2{print $NF}')"
echo "== GPU: $(sysctl -n debug.xegfx_gt 2>/dev/null)"
ioreg -l -w0 2>/dev/null | grep -oE '"XeGfxGt" = \{[^}]*' | grep -oE '"(gts|wedged|media-gt-on|media-huc-auth)"=[0-9]+' | tr '\n' ' '; echo
echo "== Wi-Fi kext: $(shasum -a 256 /Volumes/OCBOOT/EFI/OC/Kexts/ForbiddenItlwm.kext/Contents/MacOS/ForbiddenItlwm 2>/dev/null | cut -c1-8)"
ioreg -l -w0 2>/dev/null | grep -oE '"ITLAWDL(RxDiag|RxAddr|FixDfs2RocHeal|FixDfs2RocData)" = "[^"]{0,600}' | sed -E "$R"
/usr/bin/log show --last boot --predicate 'eventMessage CONTAINS "awdl16" OR eventMessage CONTAINS "idr_remove"' 2>/dev/null | grep -v "log run" | cut -c 12-27,95-260 | tail -8
echo "== panics since boot:"; find /Library/Logs/DiagnosticReports -name 'Kernel-*.panic' -newer /var/run/utmpx 2>/dev/null
