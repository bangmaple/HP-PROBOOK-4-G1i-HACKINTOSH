#!/bin/zsh
# itlwm-audit-20261216 installer (run by the user, no sudo needed; OCBOOT must be mounted read-write).
#   zsh install.sh status            read-only: installed kext sha, itl boot-args, length (OC + OCXE)
#   zsh install.sh kext              back up + install ForbiddenItlwm itlaudit1 (7cad698e) into OC and OCXE Kexts
#   zsh install.sh stage70           boot-args: drop the stage-77 GO-listener flags (itlawdlmactype=8 itlawdlownchan=6)
#                                    and set itlawdlcfg=0x3e33dffffff (= awdl-stage.sh 70 flags; kext unchanged)
#   zsh install.sh audit <hex>       boot-args: set itlaudit=<hex> (e.g. 0xf = defaults + firmware power save); 'audit -' removes it
# One change per boot. Every write backs up config.plist to ~/hackintosh/backups and runs ocvalidate.
# EFI_ROOT=/some/copy overrides /Volumes/OCBOOT/EFI (used for the offline test).
set -euo pipefail
D=${0:A:h}
EFI=${EFI_ROOT:-/Volumes/OCBOOT/EFI}
K=$D/ForbiddenItlwm.kext
WANT=7cad698e95488583dbdfc99916f92d4531614c311865236eb6c54f701bd96abd
V=${OCVALIDATE:-/Users/bangmaple/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate}
B=${BACKUP_DIR:-/Users/bangmaple/hackintosh/backups}
TS=$(date +%Y%m%d-%H%M%S)
PROFILES=(OC OCXE)
sha() { shasum -a 256 "$1" | cut -d' ' -f1; }

[ "$(sha $K/Contents/MacOS/ForbiddenItlwm)" = "$WANT" ] || { echo "staged kext is not $WANT - nothing done" >&2; exit 1; }

bootargs() {   # $1 config, $2 mode (show|stage70|audit), $3 value
  python3 -I - "$@" <<'EOF'
import plistlib,sys
p,mode=sys.argv[1],sys.argv[2]; val=sys.argv[3] if len(sys.argv)>3 else ""
G="7C436110-AB2A-4BBB-A880-FE41995C9F82"
c=plistlib.load(open(p,"rb")); a=c["NVRAM"]["Add"][G]["boot-args"].split()
if mode=="show":
    ba=" ".join(a); print("  boot-args %d bytes; itl: %s"%(len(ba.encode())," ".join(x for x in a if "itl" in x))); sys.exit(0)
if mode=="stage70":
    cfg=[x for x in a if x.startswith("itlawdlcfg=")]
    if cfg!=["itlawdlcfg=0x3e37dffffff"] and cfg!=["itlawdlcfg=0x3e33dffffff"]:
        print("  unexpected itlawdlcfg %s - refusing (use tools/hp/awdl-stage.sh)"%cfg,file=sys.stderr); sys.exit(3)
    a=[x for x in a if x not in ("itlawdlmactype=8","itlawdlownchan=6","-itlawdlmcastport")]
    a=[("itlawdlcfg=0x3e33dffffff" if x.startswith("itlawdlcfg=") else x) for x in a]
elif mode=="audit":
    a=[x for x in a if not x.startswith("itlaudit=")]
    if val!="-":
        int(val,16); a.append("itlaudit="+val)
ba=" ".join(a); n=len(ba.encode())
if n>1015: print("  boot-args would be %d bytes (kernel keeps 1023) - refusing"%n,file=sys.stderr); sys.exit(3)
c["NVRAM"]["Add"][G]["boot-args"]=ba; plistlib.dump(c,open(p,"wb"))
print("  boot-args now %d bytes; itl: %s"%(n," ".join(x for x in a if "itl" in x)))
EOF
}

validate() { "$V" "$1" | tail -1; }

case "${1:-status}" in
status)
  for P in $PROFILES; do
    echo "$P: kext $(sha $EFI/$P/Kexts/ForbiddenItlwm.kext/Contents/MacOS/ForbiddenItlwm | cut -c1-8) (itlaudit1 = ${WANT:0:8})"
    bootargs $EFI/$P/config.plist show
  done ;;
kext)
  BK=$D/installed-backup-$TS; mkdir -p $BK
  for P in $PROFILES; do
    E=$EFI/$P
    cp "$E/config.plist" "$B/config-$P-itlaudit-kext-$TS.plist"
    ditto "$E/Kexts/ForbiddenItlwm.kext" "$BK/$P/ForbiddenItlwm.kext"
    rm -rf "$E/Kexts/ForbiddenItlwm.kext.new"; ditto "$K" "$E/Kexts/ForbiddenItlwm.kext.new"
    rm -rf "$E/Kexts/ForbiddenItlwm.kext"; mv "$E/Kexts/ForbiddenItlwm.kext.new" "$E/Kexts/ForbiddenItlwm.kext"
    got=$(sha $E/Kexts/ForbiddenItlwm.kext/Contents/MacOS/ForbiddenItlwm)
    [ "$got" = "$WANT" ] || { echo "$P: copy verify FAILED ($got)" >&2; exit 1; }
    echo "$P: installed ${WANT:0:8} (old kext backed up in $BK/$P)"; validate "$E/config.plist"
  done
  echo "Reboot to apply. Rollback: zsh $D/rollback.sh $BK" ;;
stage70|audit)
  for P in $PROFILES; do
    E=$EFI/$P; cp "$E/config.plist" "$B/config-$P-itlaudit-$1-$TS.plist"
    echo "$P:"; bootargs "$E/config.plist" "$1" "${2:-}"; validate "$E/config.plist"
  done
  echo "Config backups: $B/config-*-itlaudit-$1-$TS.plist. Reboot to apply." ;;
*) echo "usage: zsh install.sh status|kext|stage70|audit <hex|->" >&2; exit 2 ;;
esac
