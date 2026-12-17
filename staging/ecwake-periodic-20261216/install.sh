#!/usr/bin/env bash
# ecwake-periodic-20261216: install HPECWake 1.2.0 (battery-only EC wakes go back to sleep).
# One profile per run, OCXE first. Replaces only EFI/<profile>/Kexts/HPECWake.kext; config.plist is not
# edited (same bundle name, same Kernel->Add entry). No sudo.
#
#   bash install.sh --dry-run     # checks only, writes nothing
#   bash install.sh               # EFI/OCXE
#   (reboot into OCXE, battery lid-closed test, then: bash verify.sh)
#   bash install.sh OC            # default profile, only after OCXE has 1.2.0 and was tested
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
PROFILE=OCXE; DRY=0; FORCE=0
for a in "$@"; do
  case $a in
    --dry-run) DRY=1 ;;
    --force) FORCE=1 ;;
    OC|OCXE) PROFILE=$a ;;
    *) echo "usage: install.sh [--dry-run] [--force] [OCXE|OC]"; exit 2 ;;
  esac
done
EFI_ROOT=${EFI_ROOT:-/Volumes/OCBOOT/EFI}
BACKUP_ROOT=${BACKUP_ROOT:-$HOME/hackintosh/backups}
EFI=$EFI_ROOT/$PROFILE
OCV=$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate
die() { echo "ERROR: $*" >&2; exit 1; }
sha() { shasum -a 256 "$1" | cut -d' ' -f1; }
SHA_NEW=b2267f414ffe20ed540fb75852172c42aef73f5e48bc3291f8b6f4128418e5c1   # HPECWake 1.2.0
SHA_OLD=108eac75693d601c69a9d2406ba4416f9d2223e4f2dc8f88e098bc7bed290e7c   # HPECWake 1.1.1 (installed 12-16)

echo "== ecwake-periodic install -> $EFI $([ $DRY = 1 ] && echo '(dry run)')"
(cd "$HERE" && shasum -a 256 -c SHA256SUMS --quiet) || die "staged files do not match SHA256SUMS"
[ "$(sha "$HERE/HPECWake.kext/Contents/MacOS/HPECWake")" = $SHA_NEW ] || die "staged kext is not 1.2.0 b2267f41"
[ -f "$OCV" ] || die "ocvalidate not found: $OCV"
[ -f "$EFI/config.plist" ] || die "no $EFI/config.plist (is OCBOOT mounted?)"
[ -w "$EFI/Kexts" ] || die "$EFI/Kexts not writable"
python3 -I - "$EFI/config.plist" <<'EOF' || die "HPECWake.kext is not an enabled Kernel->Add entry in config.plist"
import plistlib, sys
c = plistlib.load(open(sys.argv[1], 'rb'))
e = [k for k in c['Kernel']['Add'] if k.get('BundlePath') == 'HPECWake.kext']
sys.exit(0 if e and e[0].get('Enabled') and e[0].get('ExecutablePath') == 'Contents/MacOS/HPECWake' else 1)
EOF
CUR="$EFI/Kexts/HPECWake.kext/Contents/MacOS/HPECWake"
[ -f "$CUR" ] || die "no installed $CUR"
cur=$(sha "$CUR")
if [ "$cur" = $SHA_NEW ]; then echo "   $PROFILE already has 1.2.0"; exit 0; fi
if [ "$cur" != $SHA_OLD ] && [ $FORCE = 0 ]; then
  die "installed HPECWake is ${cur:0:8}, expected 1.1.1 108eac75 (someone changed it). --force overrides."
fi
if [ "$PROFILE" = OC ] && [ $FORCE = 0 ]; then
  x=$(sha "$EFI_ROOT/OCXE/Kexts/HPECWake.kext/Contents/MacOS/HPECWake" 2>/dev/null || true)
  [ "$x" = $SHA_NEW ] || die "install and test OCXE first. --force overrides."
fi
echo "   installed ${cur:0:8} -> new ${SHA_NEW:0:8}"
if [ $DRY = 1 ]; then
  T=$(mktemp -d); cp "$EFI/config.plist" "$T/"; "$OCV" "$T/config.plist" | tail -1; rm -rf "$T"
  echo "   dry run OK, nothing written"; exit 0
fi
TS=$(date +%Y%m%d-%H%M%S)
B="$BACKUP_ROOT/ecwake-periodic-$PROFILE-$TS"
mkdir -p "$B"
cp -R "$EFI/Kexts/HPECWake.kext" "$B/"
cp "$EFI/config.plist" "$B/"
echo "$PROFILE" > "$B/profile"
echo "   backup: $B"
rm -rf "$EFI/Kexts/HPECWake.kext"
cp -R "$HERE/HPECWake.kext" "$EFI/Kexts/"
[ "$(sha "$CUR")" = $SHA_NEW ] || die "copy failed; restore with: bash rollback.sh $PROFILE"
"$OCV" "$EFI/config.plist" | tail -1
echo "== done. Reboot into $PROFILE ($([ $PROFILE = OCXE ] && echo 'F9 -> OpenCore XeGfx (HP)' || echo default)), then run a battery lid-closed sleep test and: bash verify.sh"
