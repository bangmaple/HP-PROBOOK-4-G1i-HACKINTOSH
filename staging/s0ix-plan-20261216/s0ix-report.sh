#!/bin/zsh
# s0ix-report.sh [label] -- read-only S0ix readout for the HP ProBook 4 G1i (Arrow Lake-H). No sudo, writes only
# ~/hackintosh/usb/s0ix-plan-20261216/results/<time>-<label>.txt. Run within 10 min of each test wake.
# Works with S0ixStandby a882c650 (meter B) and dfb5f163 (meter B + ARL PMC blocker report).
emulate -L zsh
setopt pipefail
D=${0:A:h}/results; mkdir -p $D
OUT=$D/$(date +%Y%m%d-%H%M%S)-${1:-report}.txt
{
echo "== $(date) label=${1:-report}"
echo "boot: $(sysctl -n kern.boottime | sed 's/.*} //')  cpu.signature=$(sysctl -n machdep.cpu.signature) (656981=CML spoof, 460517=ICL spoof)"
a=$(sysctl -n kern.bootargs); echo "boot-args: ${#a} bytes; s0ix flags: $(echo $a | tr ' ' '\n' | grep -E '^-?s0ix' | tr '\n' ' ')"
echo "S0ixStandby: $(shasum -a 256 /Volumes/OCBOOT/EFI/OCXE/Kexts/S0ixStandby.kext/Contents/MacOS/S0ixStandby 2>/dev/null | cut -c1-8) (OCXE file; dfb5f163 = ARL PMC report, a882c650 = meter B)"
echo
echo "== S0ixStandby (ioreg)"
ioreg -a -r -c S0ixStandby -d1 > ${TMPDIR:-/tmp}/s0ixrep.$$.plist 2>/dev/null
/usr/bin/python3 -I - ${TMPDIR:-/tmp}/s0ixrep.$$.plist <<'EOF'
import plistlib, sys
try:
    d = plistlib.load(open(sys.argv[1], 'rb'))
except Exception as e:
    print('no S0ixStandby in ioreg:', e); sys.exit(0)
d = d[0] if isinstance(d, list) else d
keys = ['HP patches', 'ARL C-state probe', 'PKG_CST_CONFIG_CONTROL', 'Sleep count', 'Last sleep type',
        'Last residency us', 'Last residency percent', 'Last C-state percent', 'Last halt C-states',
        'Total residency us', 'SLP_S0 blocker report', 'Last SLP_S0 blockers at halt', 'Live SLP_S0 blockers',
        'Last gating status at halt', 'Wi-Fi PCI power state', 'D3 devices', 'LTR ignore last sleep',
        'ARL PMC', 'ARL key status now', 'ARL blockers now (awake)', 'ARL IOE IPs powered now',
        'ARL SoC live raw', 'ARL IOE live raw', 'ARL last sleep', 'Last wake source', 'Wake GPEs']
def show(k, v, ind=''):
    if isinstance(v, dict):
        print(f'{ind}{k}:')
        for kk in sorted(v): show(kk, v[kk], ind + '    ')
    elif isinstance(v, list):
        print(f'{ind}{k}:')
        for x in v: print(f'{ind}    - {x}')
    elif isinstance(v, bytes):
        print(f'{ind}{k}: <{len(v)} bytes>')
    else:
        print(f'{ind}{k}: {v}')
for k in keys:
    if k in d: show(k, d[k])
# Anything else that mentions sleep/halt and was not listed
for k in sorted(d):
    if k not in keys and any(w in k for w in ('Last ', 'last sleep', 'at halt')) and not isinstance(d[k], bytes):
        show(k, d[k])
EOF
rm -f ${TMPDIR:-/tmp}/s0ixrep.$$.plist
echo
echo "== GPU suspend (XeGfxResident)"
ioreg -rw0 -c XeGfxResident -d1 2>/dev/null | grep -E '"XeGfxPM"' | cut -c1-300
echo
echo "== Sleeps / wakes (pmset log, last 16)"
pmset -g log | awk '$4 ~ /^(Sleep|Wake|DarkWake)$/' | tail -16 | cut -c1-200
echo
echo "== Battery"
ioreg -rn AppleSmartBattery -w0 | grep -E '"(CurrentCapacity|MaxCapacity|ExternalConnected|IsCharging|Amperage|Voltage)" =' | tr -d ' ' | tr '\n' ' '; echo
pmset -g batt | tail -1
echo
echo "== Things that keep the platform out of S0ix if present during the test"
echo "displays: $(system_profiler SPDisplaysDataType 2>/dev/null | grep -c 'Connection Type') ($(system_profiler SPDisplaysDataType 2>/dev/null | grep 'Connection Type' | sed 's/.*: //' | tr '\n' ',' ))"
echo "ethernet en0: $(ifconfig en0 2>/dev/null | awk '/status:/{print $2}')"
echo "USB-C (TXHC) devices: $(( $(ioreg -p IOUSB -w0 -r -n TXHC@0d000000 2>/dev/null | grep -c '+-o') - 1 ))"
echo "assertions: $(pmset -g assertions | grep -E 'PreventUserIdleSystemSleep|PreventSystemSleep' | head -3 | tr -s ' ' | tr '\n' ';')"
} 2>&1 | tee $OUT
echo "saved: $OUT"
