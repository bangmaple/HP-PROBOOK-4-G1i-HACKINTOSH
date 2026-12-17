#!/bin/zsh
# Runs install.sh/rollback.sh against a synthetic config.plist (no OCBOOT, no PlatformInfo). Exit 0 = pass.
set -euo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd); T=$(mktemp -d)
mkdir -p $T/Kexts $T/home/hackintosh/tools/oc/x/Utilities/ocvalidate
printf '#!/bin/sh\necho stub\n' > $T/home/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate; chmod +x $T/home/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate
python3 -I -c "import plistlib;plistlib.dump({'Kernel':{'Add':[{'BundlePath':'Lilu.kext'},{'BundlePath':'X.kext'}]},'NVRAM':{'Add':{'7C436110-AB2A-4BBB-A880-FE41995C9F82':{'boot-args':'keepsyms=1 xegfx.irqoff_check=0 ctrsmt=off'}},'Delete':{}}},open('$T/config.plist','wb'))"
export EFI_DIR=$T HOME=$T/home
ba() { python3 -I -c "import plistlib;print(plistlib.load(open('$T/config.plist','rb'))['NVRAM']['Add']['7C436110-AB2A-4BBB-A880-FE41995C9F82']['boot-args'])"; }
zsh $HERE/install.sh nostall on >/dev/null; zsh $HERE/install.sh nostall on >/dev/null; zsh $HERE/install.sh slto on >/dev/null; zsh $HERE/install.sh irqcheck on >/dev/null
[ "$(ba)" = "keepsyms=1 ctrsmt=off launchd_shutdown_report_timeout=0 slto_us=2000000" ] || { echo "FAIL on: $(ba)"; exit 1; }
zsh $HERE/install.sh probe on >/dev/null; zsh $HERE/install.sh cstates conform >/dev/null
[ "$(ba)" = "keepsyms=1 ctrsmt=off launchd_shutdown_report_timeout=0 slto_us=2000000 ipiprobe=1000 cstates=330" ] || { echo "FAIL probe/cstates: $(ba)"; exit 1; }
[ -x $T/Kexts/IPIProbe.kext/Contents/MacOS/IPIProbe ] || { echo "FAIL kext copy"; exit 1; }
python3 -I -c "import plistlib;a=plistlib.load(open('$T/config.plist','rb'))['Kernel']['Add'];assert [x['BundlePath'] for x in a]==['Lilu.kext','IPIProbe.kext','X.kext'],a"
zsh $HERE/rollback.sh >/dev/null
python3 -I -c "import plistlib;a=plistlib.load(open('$T/config.plist','rb'))['Kernel']['Add'];assert [x['BundlePath'] for x in a]==['Lilu.kext','X.kext'],a"
[ ! -e $T/Kexts/IPIProbe.kext ] || { echo "FAIL kext remove"; exit 1; }
[ "$(ba)" = "keepsyms=1 ctrsmt=off xegfx.irqoff_check=0" ] || { echo "FAIL rollback: $(ba)"; exit 1; }
python3 -I -c "import plistlib;assert plistlib.load(open('$T/config.plist','rb'))['NVRAM']['Delete']['7C436110-AB2A-4BBB-A880-FE41995C9F82']==['boot-args']"
rm -rf $T; echo PASS
