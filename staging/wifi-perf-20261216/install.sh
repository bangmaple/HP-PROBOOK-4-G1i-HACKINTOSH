#!/bin/zsh
# wifi-perf-20261216 installer (run by the user, no sudo needed; OCBOOT must be mounted read-write).
#   zsh install.sh status            read-only: installed kext sha, itl boot-args, length (OC + OCXE)
#   zsh install.sh awdlwin nowin     boot-args: itlawdlcfg 0x3e33dffffff -> 0x3eb3dffffff (+ -itlfixdfs2nowin, bit 35):
#                                    AWDL listener windows/ROC never open; awdl0 and the rest of stage 70 stay
#   zsh install.sh awdlwin idlepark  boot-args: itlawdlcfg -> 0x7e33dffffff (+ -itlawdlidlepark, bit 42): windows 1 s in 8 s
#   zsh install.sh awdlwin on        boot-args: itlawdlcfg back to 0x3e33dffffff (stage 70)
#   zsh install.sh kext              back up + install ForbiddenItlwm wifiperf2 (f0f6e3c3) into OC and OCXE Kexts
#   zsh install.sh v3 <mode> ...     same modes with the wifiperf3 kext (v3/, ce89b70a): 'v3 kext', 'v3 status'
#   zsh install.sh v4 <mode> ...     same modes with the wifiperf4 kext (v4/, 6e979106): 'v4 kext', 'v4 status'
#   zsh install.sh v5 <mode> ...     same modes with the wifiperf5 kext (v5/, acba0315): 'v5 kext', 'v5 audit 0xa87'
#   zsh install.sh v5c <mode> ...    same modes with the wifiperf5c kext (v5c/, a5082bc0): 'v5c kext', 'v5c var 3'
#   zsh install.sh v5d <mode> ...    same modes with the wifiperf5d kext (v5d/, 57bb2737): 'v5d kext', 'v5d var 6'
#   zsh install.sh v5f <mode> ...    same modes with the wifiperf5f kext (v5f/, aea5fb9a): 'v5f kext', 'v5f var 9'
#   zsh install.sh v5e <mode> ...    same modes with the wifiperf5e kext (v5e/, 90a22cf9): 'v5e kext', 'v5e var 9'
#   zsh install.sh v5g <mode> ...    same modes with the wifiperf5g kext (v5g/, fbc2879b): 'v5g kext', 'v5g var 12'
#   zsh install.sh v5h <mode> ...    wifiperf5h (v5h/, 21bc3608): variant 12 with iwlmld's GO start order
#   zsh install.sh v5i <mode> ...    wifiperf5i (v5i/, 91530956): variant 12 GO on ch6, Linux-exact activation
#   zsh install.sh v5j <mode> ...    wifiperf5j (v5j/, 2d030594): v5i + GO filter widened even if the template fails
#   zsh install.sh v5k <mode> ...    wifiperf5k (v5k/, 5cb17a21): v5j + GO multicast station on id 1 (4 = ch6 handle)
#   zsh install.sh var <0-12|->      boot-args: itlnekovar=<n> (6-8 need wifiperf5d+, 9-11 wifiperf5e; '-' removes it)
#   zsh install.sh v5b <mode> ...    same modes with the wifiperf5b kext (v5b/, 6cc965fe): 'v5b kext', 'v5b audit 0x2a87'
#   zsh install.sh ethwin            boot-args: itlawdlcfg=0x3e33dffffff (stage 70 windows) + itlaudit=0x187:
#                                    windows only while Ethernet has link (needs wifiperf2)
#   zsh install.sh audit <hex>       boot-args: itlaudit=<hex> (0x87 = defaults + A-MSDU 11454, 0x187 + ethwin); 'audit -' removes it
# One change per boot. Every write backs up config.plist to ~/hackintosh/backups and runs ocvalidate.
# EFI_ROOT=/some/copy overrides /Volumes/OCBOOT/EFI (used for the offline test).
set -euo pipefail
D=${0:A:h}
EFI=${EFI_ROOT:-/Volumes/OCBOOT/EFI}
K=$D/ForbiddenItlwm.kext
WANT=f0f6e3c30c5ed5688fd4ad0035b6a46a1c5af82134d8d69911d62972eec7518e
if [ "${1:-}" = v3 ]; then shift; K=$D/v3/ForbiddenItlwm.kext; WANT=ce89b70a71a834724a127a359d93afcec46443c03a0f69e1a2ef5a798540e39a; fi
if [ "${1:-}" = v4 ]; then shift; K=$D/v4/ForbiddenItlwm.kext; WANT=6e9791064a46439edb287151d1ba59ee5f7937d46b670e337243b3002c261c25; fi
if [ "${1:-}" = v5f ]; then shift; K=$D/v5f/ForbiddenItlwm.kext; WANT=aea5fb9aa942a8a22cea6591f55ebe4e764fcd3973cfc4e8c75d1611307df322; fi
if [ "${1:-}" = v5g ]; then shift; K=$D/v5g/ForbiddenItlwm.kext; WANT=fbc2879baf481cdcd27d312d79974c3dbe3d24328bcd50b383336e5828c29e50; fi
if [ "${1:-}" = v5h ]; then shift; K=$D/v5h/ForbiddenItlwm.kext; WANT=21bc360803d7535a3c56a01481bfdd236e16cf76e9e80ed72f24c4a4a214b13e; fi
if [ "${1:-}" = v5i ]; then shift; K=$D/v5i/ForbiddenItlwm.kext; WANT=9153095606c45c8f5577e5b980b4eb1134fcdd26d6e5356f7d4b62dc04b9e656; fi
if [ "${1:-}" = v5j ]; then shift; K=$D/v5j/ForbiddenItlwm.kext; WANT=2d03059485654add101602849f28b7556001deb844caddb8289d24cabb6264d2; fi
if [ "${1:-}" = v5k ]; then shift; K=$D/v5k/ForbiddenItlwm.kext; WANT=5cb17a21e59a0bfeb77b3e04847790185c9faae2f0ec8e21120110b4a77d102e; fi
if [ "${1:-}" = v5e ]; then shift; K=$D/v5e/ForbiddenItlwm.kext; WANT=90a22cf94c4cac9dc002a68a2da0bd9e2ea974f83033f54150d07720f53b8ef2; fi
if [ "${1:-}" = v5d ]; then shift; K=$D/v5d/ForbiddenItlwm.kext; WANT=57bb2737d88aab02e9e22e7fdf13718ab24eca5515605eed786b1a67a8d83c58; fi
if [ "${1:-}" = v5c ]; then shift; K=$D/v5c/ForbiddenItlwm.kext; WANT=a5082bc05abbd1bdcf284f57c8b793e51a1b6315ceb1b62c20990727ae0e3aa4; fi
if [ "${1:-}" = v5b ]; then shift; K=$D/v5b/ForbiddenItlwm.kext; WANT=6cc965fe99c0c594d97b0f33dcbb6d3c6d11e22853b39dc766bb0f69f1d71599; fi
if [ "${1:-}" = v5 ]; then shift; K=$D/v5/ForbiddenItlwm.kext; WANT=acba03153cef4dcb9f26096f0e4e4bd1c6bd1bb0c6a5dff2160ad52488931ca7; fi
V=${OCVALIDATE:-/Users/bangmaple/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate}
B=${BACKUP_DIR:-/Users/bangmaple/hackintosh/backups}
TS=$(date +%Y%m%d-%H%M%S)
PROFILES=(OC OCXE)
sha() { shasum -a 256 "$1" | cut -d' ' -f1; }

[ "$(sha $K/Contents/MacOS/ForbiddenItlwm)" = "$WANT" ] || { echo "staged kext is not $WANT - nothing done" >&2; exit 1; }

bootargs() {   # $1 config, $2 mode (show|awdlwin|audit|ethwin), $3 value
  python3 -I - "$@" <<'EOF'
import plistlib,sys
p,mode=sys.argv[1],sys.argv[2]; val=sys.argv[3] if len(sys.argv)>3 else ""
G="7C436110-AB2A-4BBB-A880-FE41995C9F82"
CFG={"on":"0x3e33dffffff","nowin":"0x3eb3dffffff","idlepark":"0x7e33dffffff"}
c=plistlib.load(open(p,"rb")); a=c["NVRAM"]["Add"][G]["boot-args"].split()
if mode=="show":
    ba=" ".join(a); print("  boot-args %d bytes; itl: %s"%(len(ba.encode())," ".join(x for x in a if "itl" in x))); sys.exit(0)
if mode=="awdlwin":
    if val not in CFG: print("  awdlwin wants nowin|idlepark|on",file=sys.stderr); sys.exit(2)
    cfg=[x for x in a if x.startswith("itlawdlcfg=")]
    if cfg not in [["itlawdlcfg="+v] for v in CFG.values()]:
        print("  unexpected itlawdlcfg %s (not stage 70) - refusing"%cfg,file=sys.stderr); sys.exit(3)
    a=[("itlawdlcfg="+CFG[val] if x.startswith("itlawdlcfg=") else x) for x in a]
elif mode=="ethwin":
    cfg=[x for x in a if x.startswith("itlawdlcfg=")]
    if cfg not in [["itlawdlcfg="+v] for v in CFG.values()]:
        print("  unexpected itlawdlcfg %s (not stage 70) - refusing"%cfg,file=sys.stderr); sys.exit(3)
    a=[("itlawdlcfg="+CFG["on"] if x.startswith("itlawdlcfg=") else x) for x in a if not x.startswith("itlaudit=")]
    a.append("itlaudit=0x187")
elif mode=="var":
    a=[x for x in a if not x.startswith("itlnekovar=")]
    if val!="-":
        if val not in [str(i) for i in range(13)]: print("  var wants 0-12 or -",file=sys.stderr); sys.exit(2)
        a.append("itlnekovar="+val)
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
    echo "$P: kext $(sha $EFI/$P/Kexts/ForbiddenItlwm.kext/Contents/MacOS/ForbiddenItlwm | cut -c1-8) (staged = ${WANT:0:8}; wifiperf2 f0f6e3c3, wifiperf3 ce89b70a, wifiperf4 6e979106, wifiperf5 acba0315, wifiperf5b 6cc965fe, wifiperf5c a5082bc0, wifiperf5d 57bb2737, wifiperf5e 90a22cf9, wifiperf5f aea5fb9a)"
    bootargs $EFI/$P/config.plist show
  done ;;
kext)
  BK=$D/installed-backup-$TS; mkdir -p $BK
  for P in $PROFILES; do
    E=$EFI/$P
    cp "$E/config.plist" "$B/config-$P-wifiperf-kext-$TS.plist"
    ditto "$E/Kexts/ForbiddenItlwm.kext" "$BK/$P/ForbiddenItlwm.kext"
    rm -rf "$E/Kexts/ForbiddenItlwm.kext.new"; ditto "$K" "$E/Kexts/ForbiddenItlwm.kext.new"
    rm -rf "$E/Kexts/ForbiddenItlwm.kext"; mv "$E/Kexts/ForbiddenItlwm.kext.new" "$E/Kexts/ForbiddenItlwm.kext"
    got=$(sha $E/Kexts/ForbiddenItlwm.kext/Contents/MacOS/ForbiddenItlwm)
    [ "$got" = "$WANT" ] || { echo "$P: copy verify FAILED ($got)" >&2; exit 1; }
    echo "$P: installed ${WANT:0:8} (old kext backed up in $BK/$P)"; validate "$E/config.plist"
  done
  echo "Reboot to apply. Rollback: zsh $D/rollback.sh $BK" ;;
awdlwin|audit|ethwin|var)
  for P in $PROFILES; do
    E=$EFI/$P; cp "$E/config.plist" "$B/config-$P-wifiperf-$1-$TS.plist"
    echo "$P:"; bootargs "$E/config.plist" "$1" "${2:-}"; validate "$E/config.plist"
  done
  echo "Config backups: $B/config-*-wifiperf-$1-$TS.plist. Reboot to apply. Undo: zsh $D/rollback.sh config $TS" ;;
*) echo "usage: zsh install.sh status|kext|ethwin|awdlwin nowin|idlepark|on|audit <hex|->" >&2; exit 2 ;;
esac
