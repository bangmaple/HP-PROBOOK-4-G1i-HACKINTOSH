#!/bin/bash
# awdl-stage.sh <0|1|2> : set AirDrop driver stage in EFI/OC and EFI/OCXE (backs up config first)
#  0 = baseline (mldfix behaviour, listener shares station channel)  -- awdl7 kext, no extra flags
#  1 = + -itlawdlfix4 -itlawdlfix5
#  2 = + -itlawdlfix4 -itlawdlfix5 -itlawdlfixdfs2   (parked listener + session-protection windows)
#  3 = awdl8 kext + stage 2 + -itlawdlfixdfsapple: any router channel other than 6/44/149 also engages the
#      windowed own-channel listener on 149 (dynamic channel choice)
# Never adds -itlawdlfixdfs (the always-active own-channel variant that starved the station).
set -euo pipefail
S=${1:?stage 0|1|2|3}; K=/Users/bangmaple/hackintosh/usb/forbiddenitlwm-awdl7/ForbiddenItlwm.kext; WANT=abad3445
if [ "$S" = 3 ]; then K=/Users/bangmaple/hackintosh/usb/forbiddenitlwm-awdl10/ForbiddenItlwm.kext; WANT=a04e1c06; fi
B=/Users/bangmaple/hackintosh/backups; TS=$(date +%Y%m%d-%H%M%S)
V=/Users/bangmaple/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate
for P in OC OCXE; do
  E=/Volumes/OCBOOT/EFI/$P; cp "$E/config.plist" "$B/config-$P-awdlstage$S-$TS.plist"
  cur=$(shasum -a 256 "$E/Kexts/ForbiddenItlwm.kext/Contents/MacOS/ForbiddenItlwm" | cut -c1-8)
  if [ "$cur" != "$WANT" ]; then
    rm -rf "$E/Kexts/ForbiddenItlwm.kext.new"; ditto "$K" "$E/Kexts/ForbiddenItlwm.kext.new"
    rm -rf "$E/Kexts/ForbiddenItlwm.kext"; mv "$E/Kexts/ForbiddenItlwm.kext.new" "$E/Kexts/ForbiddenItlwm.kext"
  fi
  python3 -I - "$E/config.plist" "$S" <<'EOF'
import plistlib,sys
p,s=sys.argv[1],int(sys.argv[2]); G="7C436110-AB2A-4BBB-A880-FE41995C9F82"
c=plistlib.load(open(p,"rb")); a=c["NVRAM"]["Add"][G]["boot-args"].split()
drop={"-itlawdlfix4","-itlawdlfix5","-itlawdlfixdfs","-itlawdlfixdfs2","-itlawdlfix4bssid","-itlawdlnocoexprobe","-itlawdlfixdfsapple","-itlfixdfs2nosp"}
a=[x for x in a if x not in drop]
for f in ("-itllog","-itlfwcrashrec","-itlawdlnocoexmulti"):
    if f not in a: a.append(f)
if s>=1: a+=["-itlawdlfix4","-itlawdlfix5"]
if s>=2: a+=["-itlawdlfixdfs2"]
if s>=3: a+=["-itlawdlfixdfsapple","-itlfixdfs2nosp"]
c["NVRAM"]["Add"][G]["boot-args"]=" ".join(a); plistlib.dump(c,open(p,"wb"))
print(p.split("/")[-2], "stage", s, ":", " ".join(x for x in a if "itl" in x))
EOF
  "$V" "$E/config.plist" | tail -1
done
echo "Reboot to apply."
