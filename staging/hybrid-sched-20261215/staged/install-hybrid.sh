#!/bin/bash
# install-hybrid.sh — staged hybrid-scheduling trial for the HP ProBook 4 G1i (Core Ultra 7 255H), ONE step per boot.
# Run by the user with sudo. Default profile = OCXE (trial profile). OC/OCGOP/OCSAFE are never touched unless
# PROFILE=OC is given explicitly (only after the OCXE trial was good).
#
#   sudo bash install-hybrid.sh status
#   sudo bash install-hybrid.sh step1     # CpuTopologyRebuild A2 2.2.1 (same behaviour as 2.2.0 until step2)
#   sudo bash install-hybrid.sh step2     # boot-arg ctrsmt=off: flat topology (E/LP-E are no longer fake SMT siblings)
#   sudo bash install-hybrid.sh step3     # IntelHybridCores 0.5.1-ARL (QoS steering, LP-E third class) in Kernel/Add
#   sudo bash install-hybrid.sh undo3 | undo2 | undo1      # reverse a step (undo in reverse order)
# After each step: reboot, pick the OCXE entry, then run: bash verify.sh
# Emergency rollback: pick the OC entry in the OpenCore picker (unchanged), or restore the printed backup.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); ROOT=$(cd "$HERE/.." && pwd)
PROFILE=${PROFILE:-OCXE}; EFI=${EFI_ROOT:-/Volumes/OCBOOT/EFI}; P=$EFI/$PROFILE; CFG=$P/config.plist
OCV=/Users/bangmaple/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate
BK=${BACKUP_DIR:-/Users/bangmaple/hackintosh/backups}; TS=$(date +%Y%m%d-%H%M%S)
CTR_NEW=60acc39d6571b918f0ceab3ac9b59666e40db771b540054427897dd0137a0cca   # A2 2.2.1 (this kit)
CTR_OLD=94b3179481997071a58143420fb5194beebfd81bef1af17c53208b5f76edf6de   # A2 2.2.0-hwp (installed, upstream HONOR build)
IHC_NEW=e5835a8de7408655fbfc4493220f7f6a8246f3f7817a7a0a34d81e12e4669965
CMD=${1:-status}

sha(){ shasum -a 256 "$1" 2>/dev/null | cut -c1-64; }
need_root(){ [ -n "${HYBRID_TEST:-}" ] || [ "$(id -u)" = 0 ] || { echo "run with sudo"; exit 1; }; }
backup_cfg(){ mkdir -p "$BK"; cp -p "$CFG" "$BK/config-$PROFILE-hybrid-$1-$TS.plist"; echo "config backup: $BK/config-$PROFILE-hybrid-$1-$TS.plist"; }
validate(){ [ -x "$OCV" ] && "$OCV" "$CFG" | tail -1 || true; }
plist_edit(){ # $1 = python snippet operating on dict p (boot-args helpers available)
  /usr/bin/python3 -I - "$CFG" "$1" <<'PY'
import plistlib,sys
path,code=sys.argv[1],sys.argv[2]
p=plistlib.load(open(path,'rb'))
G='7C436110-AB2A-4BBB-A880-FE41995C9F82'
def args(): return p['NVRAM']['Add'][G]['boot-args'].split()
def setargs(t):
    assert 'boot-args' in p['NVRAM']['Delete'].get(G,[]), 'boot-args missing from NVRAM Delete'
    p['NVRAM']['Add'][G]['boot-args']=' '.join(t)
exec(code)
plistlib.dump(p,open(path,'wb'))
PY
}

status(){
  echo "profile $PROFILE"
  echo "  CpuTopologyRebuild sha: $(sha "$P/Kexts/CpuTopologyRebuild.kext/Contents/MacOS/CpuTopologyRebuild")  (2.2.0=${CTR_OLD:0:8} 2.2.1=${CTR_NEW:0:8})"
  echo "  IntelHybridCores   sha: $(sha "$P/Kexts/IntelHybridCores.kext/Contents/MacOS/IntelHybridCores")"
  /usr/bin/python3 -I -c "
import plistlib,sys
p=plistlib.load(open(sys.argv[1],'rb'))
b=p['NVRAM']['Add']['7C436110-AB2A-4BBB-A880-FE41995C9F82']['boot-args'].split()
print('  boot-args tokens:', [t for t in b if t.startswith(('ctr','hc'))])
for i,k in enumerate(p['Kernel']['Add']):
    if any(s in k['BundlePath'] for s in ('Lilu','Topology','HybridCores')): print('  Kernel/Add[%d] %s enabled=%s' % (i,k['BundlePath'],k.get('Enabled')))
" "$CFG"
  echo "running: $(ioreg -w0 -r -c CpuTopologyRebuild -l 2>/dev/null | grep -o '"VersionInfo" = "[^"]*"' | head -1)  hc_stat: $(sysctl -n debug.hc_stat 2>/dev/null | cut -c1-80)"
}

case "$CMD" in
status) status;;
step1)
  need_root
  [ "$(sha "$ROOT/kexts/CpuTopologyRebuild.kext/Contents/MacOS/CpuTopologyRebuild")" = "$CTR_NEW" ] || { echo "staged CTR sha mismatch"; exit 1; }
  mkdir -p "$BK"; B="$BK/CpuTopologyRebuild-$PROFILE-$TS.kext"; cp -Rp "$P/Kexts/CpuTopologyRebuild.kext" "$B"; echo "kext backup: $B"
  rm -rf "$P/Kexts/CpuTopologyRebuild.kext"; cp -R "$ROOT/kexts/CpuTopologyRebuild.kext" "$P/Kexts/"
  echo "installed sha $(sha "$P/Kexts/CpuTopologyRebuild.kext/Contents/MacOS/CpuTopologyRebuild")"; validate;;
undo1)
  need_root
  B=$(ls -d "$BK"/CpuTopologyRebuild-$PROFILE-*.kext 2>/dev/null | head -1)   # oldest backup = the original 2.2.0
  [ -n "$B" ] && [ "$(sha "$B/Contents/MacOS/CpuTopologyRebuild")" = "$CTR_OLD" ] || { echo "no 2.2.0 backup found in $BK"; exit 1; }
  rm -rf "$P/Kexts/CpuTopologyRebuild.kext"; cp -R "$B" "$P/Kexts/CpuTopologyRebuild.kext"; echo "restored 2.2.0 from $B";;
step2)
  need_root; backup_cfg step2
  plist_edit "t=args()
assert any(x.startswith('ctra2=') for x in t), 'ctra2 token missing'
t=[x for x in t if not x.startswith('ctrsmt=')]+['ctrsmt=off']; setargs(t); print('boot-args += ctrsmt=off')"
  validate;;
undo2)
  need_root; backup_cfg undo2
  plist_edit "setargs([x for x in args() if not x.startswith('ctrsmt=')]); print('ctrsmt token removed')"; validate;;
step3)
  need_root
  [ "$(sha "$ROOT/kexts/IntelHybridCores.kext/Contents/MacOS/IntelHybridCores")" = "$IHC_NEW" ] || { echo "staged IHC sha mismatch"; exit 1; }
  backup_cfg step3
  rm -rf "$P/Kexts/IntelHybridCores.kext"; cp -R "$ROOT/kexts/IntelHybridCores.kext" "$P/Kexts/"
  plist_edit "
ka=p['Kernel']['Add']
assert ka[0]['BundlePath']=='Lilu.kext', 'Lilu must be first'
ka[:]=[k for k in ka if k['BundlePath']!='IntelHybridCores.kext']
i=[n for n,k in enumerate(ka) if k['BundlePath']=='CpuTopologyRebuild.kext'][0]
ka.insert(i+1, {'Arch':'x86_64','BundlePath':'IntelHybridCores.kext','Comment':'IntelHybridCores 0.5.1 ARL LP-E (hybrid-sched-20261215)',
  'Enabled':True,'ExecutablePath':'Contents/MacOS/IntelHybridCores','MaxKernel':'25.99.99','MinKernel':'25.0.0','PlistPath':'Contents/Info.plist'})
print('Kernel/Add[%d] = IntelHybridCores.kext' % (i+1))"
  validate;;
undo3)
  need_root; backup_cfg undo3
  plist_edit "p['Kernel']['Add'][:]=[k for k in p['Kernel']['Add'] if k['BundlePath']!='IntelHybridCores.kext']; print('IntelHybridCores entry removed')"
  rm -rf "$P/Kexts/IntelHybridCores.kext"; validate;;
*) echo "usage: sudo bash $0 status|step1|step2|step3|undo3|undo2|undo1"; exit 2;;
esac
sync
