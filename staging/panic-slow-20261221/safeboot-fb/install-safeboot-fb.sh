#!/bin/bash
# Stage A fix: make Shift/-x safe boot on the OC and OCXE profiles get a display.
# Adds SafeBootGOPGate.kext (publishes IOResources HPSafeBootGOP only when -x)
# and enables a UEFIGraphicsFB copy whose personality requires HPSafeBootGOP.
# Normal boots: gate probe() returns NULL -> UEFIGraphicsFB never matches -> no
# change vs today. Usage: bash install-safeboot-fb.sh [OC|OCXE|both] | --rollback
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
EFI=/Volumes/OCBOOT/EFI
OCV=~/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate
TS=$(date +%Y%m%d-%H%M%S)
BK=~/hackintosh/backups/safeboot-fb-$TS
[ -d "$EFI" ] || { echo "OCBOOT not mounted"; exit 1; }
profiles() { case "${1:-both}" in OC) echo OC;; OCXE) echo OCXE;; both) echo OC OCXE;; *) echo "bad profile" >&2; exit 2;; esac; }

if [ "${1:-}" = "--rollback" ]; then
  last=$(ls -d ~/hackintosh/backups/safeboot-fb-* 2>/dev/null | tail -1)
  [ -n "$last" ] || { echo "no backup"; exit 1; }
  for p in OC OCXE; do
    [ -f "$last/$p/config.plist" ] || continue
    cp "$last/$p/config.plist" "$EFI/$p/config.plist"
    rm -rf "$EFI/$p/Kexts/SafeBootGOPGate.kext" "$EFI/$p/Kexts/UEFIGraphicsFB.kext"
    ditto --noextattr "$last/$p/UEFIGraphicsFB.kext" "$EFI/$p/Kexts/UEFIGraphicsFB.kext"
    echo "restored $p from $last"
  done; exit 0
fi

for p in $(profiles "${1:-both}"); do
  C="$EFI/$p/config.plist"
  mkdir -p "$BK/$p"; cp "$C" "$BK/$p/config.plist"
  ditto --noextattr "$EFI/$p/Kexts/UEFIGraphicsFB.kext" "$BK/$p/UEFIGraphicsFB.kext"
  rm -rf "$EFI/$p/Kexts/UEFIGraphicsFB.kext" "$EFI/$p/Kexts/SafeBootGOPGate.kext"
  ditto --noextattr "$HERE/build/UEFIGraphicsFB.kext" "$EFI/$p/Kexts/UEFIGraphicsFB.kext"
  ditto --noextattr "$HERE/build/SafeBootGOPGate.kext" "$EFI/$p/Kexts/SafeBootGOPGate.kext"
  /usr/bin/python3 -I - "$C" <<'PY'
import plistlib,sys
c=sys.argv[1]; d=plistlib.load(open(c,'rb')); add=d['Kernel']['Add']
if any(e.get('BundlePath')=='SafeBootGOPGate.kext' for e in add): sys.exit("already installed")
i=next(i for i,e in enumerate(add) if e.get('BundlePath')=='UEFIGraphicsFB.kext')
add[i]['Enabled']=True
add[i]['Comment']='UEFIGraphicsFB 1.0.1 gated: matches only with IOResources HPSafeBootGOP (safe boot)'
add.insert(i,{'Arch':'Any','BundlePath':'SafeBootGOPGate.kext','Comment':'SafeBootGOPGate 1.0.0: publish HPSafeBootGOP only with -x',
  'Enabled':True,'ExecutablePath':'Contents/MacOS/SafeBootGOPGate','MaxKernel':'','MinKernel':'','PlistPath':'Contents/Info.plist'})
plistlib.dump(d,open(c,'wb'))
print("patched",c)
PY
  if [ -x "$OCV" ]; then "$OCV" "$C" | tail -2; else echo "WARN: ocvalidate not found at $OCV"; fi
done
echo "Backup: $BK   Rollback: bash $0 --rollback"
