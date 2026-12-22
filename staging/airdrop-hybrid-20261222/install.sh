#!/bin/zsh
# ForbiddenItlwm 0.7.13 hybrid-gap installer, run by the user; OCBOOT mounted read-write; no sudo; boot-args untouched.
#   zsh install.sh status   read-only: installed sha in OC and OCXE vs staged, itlaudit token and boot-args length
#   zsh install.sh kext     refuse unless BOTH profiles hold one of the known builds (list in ALLOWED) or the staged build
#                           back up to ~/hackintosh/backups, install, ocvalidate each config
# itlaudit and boot-args are not changed: the switch is the runtime sysctl debug.itl_hybrid_peer, 0 after every boot.
# Rollback: zsh rollback.sh <backup dir printed here>
set -euo pipefail
D=${0:A:h}
EFI=${EFI_ROOT:-/Volumes/OCBOOT/EFI}
K=$D/ForbiddenItlwm.kext
WANT=be960957cc90f35f4ea8131180601ef92cb16b103903db2eb6322ccac2dc0aed
ALLOWED=(ee8542ea e16356bf 77d54b79 5f8e597b ca93fdc0 7d70c346 bbfef3fc ${WANT:0:8} d53d56cc 014fc8c0 77266c74 050e1b08 1c152709)
V=${OCVALIDATE:-/Users/bangmaple/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate}
TS=$(date +%Y%m%d-%H%M%S)
PROFILES=(OC OCXE)
sha() { shasum -a 256 "$1" | cut -d' ' -f1; }
ba() { plutil -extract NVRAM.Add.7C436110-AB2A-4BBB-A880-FE41995C9F82.boot-args raw -o - "$EFI/$1/config.plist" 2>/dev/null || true; }
[ "$(sha $K/Contents/MacOS/ForbiddenItlwm)" = "$WANT" ] || { echo "staged kext is not $WANT - nothing done" >&2; exit 1; }
case "${1:-status}" in
status)
  for P in $PROFILES; do
    b=$(ba $P)
    echo "$P: installed $(sha $EFI/$P/Kexts/ForbiddenItlwm.kext/Contents/MacOS/ForbiddenItlwm | cut -c1-8) (staged 0.7.13 ${WANT:0:8}; replaces: ${ALLOWED[*]}); boot-args ${#b} B, $(print -r -- "$b" | grep -oE 'itlaudit=[^ ]*|itlnekovar=[^ ]*' | tr '\n' ' ')"
  done ;;
kext)
  for P in $PROFILES; do
    cur=$(sha $EFI/$P/Kexts/ForbiddenItlwm.kext/Contents/MacOS/ForbiddenItlwm | cut -c1-8)
    (( ${ALLOWED[(Ie)$cur]} )) || { echo "$P holds $cur, not one of ${ALLOWED[*]} - nothing done" >&2; exit 1; }
  done
  BK=/Users/bangmaple/hackintosh/backups/airdrop-hybrid2-$TS; mkdir -p $BK
  for P in $PROFILES; do
    E=$EFI/$P
    ditto "$E/Kexts/ForbiddenItlwm.kext" "$BK/$P/ForbiddenItlwm.kext"
    cp "$E/config.plist" "$BK/$P/config.plist"
    rm -rf "$E/Kexts/ForbiddenItlwm.kext.new"; ditto "$K" "$E/Kexts/ForbiddenItlwm.kext.new"
    rm -rf "$E/Kexts/ForbiddenItlwm.kext"; mv "$E/Kexts/ForbiddenItlwm.kext.new" "$E/Kexts/ForbiddenItlwm.kext"
    got=$(sha $E/Kexts/ForbiddenItlwm.kext/Contents/MacOS/ForbiddenItlwm)
    [ "$got" = "$WANT" ] || { echo "$P: copy verify FAILED ($got) - run: zsh $D/rollback.sh $BK" >&2; exit 1; }
    echo "$P: installed 0.7.13 ${WANT:0:8} (old kext + config backed up in $BK/$P)"; "$V" "$E/config.plist" | tail -1
  done
  echo "Reboot to apply (same boot-args as today). Rollback: zsh $D/rollback.sh $BK" ;;
*) echo "usage: zsh install.sh status|kext" >&2; exit 2 ;;
esac
