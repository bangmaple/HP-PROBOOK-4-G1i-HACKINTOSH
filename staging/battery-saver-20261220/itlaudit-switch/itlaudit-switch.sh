#!/bin/zsh
# Change the ForbiddenItlwm itlaudit mask in OCXE (main) and OC config.plist. Same hex width => boot-args size unchanged.
# Usage: itlaudit-switch.sh 0xea8f   (PSM on)   | 0xeaa7 (keep PCIe L1) | 0xea87 (rollback/stock)
set -e
M=$1; [[ $M =~ '^0x[0-9a-f]{4,5}$' ]] || { echo "usage: $0 0xXXXX (4-5 hex digits; keep 0x10000 if hybrid is on, e.g. 0x1ea8f)"; exit 1; }
V=~/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate
K=7C436110-AB2A-4BBB-A880-FE41995C9F82
for p in OCXE OC; do
  C=/Volumes/OCBOOT/EFI/$p/config.plist
  cp $C ~/hackintosh/backups/battery-saver-$(date +%Y%m%d-%H%M%S)-$p-config.plist
  python3 -I - "$C" "$M" "$K" <<'PY'
import plistlib,sys,re
c,m,k=sys.argv[1:]
d=plistlib.load(open(c,'rb'));n=d['NVRAM']['Add'][k]
n['boot-args']=re.sub(r'itlaudit=0x[0-9a-f]+','itlaudit='+m,n['boot-args'])
assert len(n['boot-args'].encode())<=1023
plistlib.dump(d,open(c,'wb'));print(c,len(n['boot-args'].encode()),'B')
PY
  $V $C | tail -1
done
