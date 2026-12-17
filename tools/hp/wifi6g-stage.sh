#!/bin/bash
# wifi6g-stage.sh on|off [--no-wpa3] [--keep-wpa3] [--only OC|OCXE]
#
# Swaps ForbiddenItlwm in EFI/OC and EFI/OCXE for the 6 GHz build on top of awdl15
# (usb/forbiddenitlwm-6g-awdl15) and adds its boot flags. Nothing else in boot-args changes, so the
# AirDrop stage set by awdl-stage.sh (stage 8: -itlfixdfs2roc -itlfixdfs2rocdata itlfixdfs2rocucast=2) stays as it is.
#
#   on   : kext 6g-awdl15 (sha256 below) + -itlwm6g, + -itlwmwpa3 (6 GHz networks are WPA3-SAE only;
#          leave it out with --no-wpa3), + itlwm_he=1 if missing (HE is mandatory on 6 GHz).
#   off  : kext back to awdl15 (805e14ae), drops -itlwm6g, and drops -itlwmwpa3 unless --keep-wpa3.
#          (Same kext as `awdl-stage.sh 8`; that script alone also works but leaves -itlwm6g/-itlwmwpa3 in
#          boot-args: awdl15 ignores -itlwm6g, but it does honour -itlwmwpa3.)
# The previous awdl14-based version of this script is wifi6g-stage.sh.bak-awdl14.
#
# Every run backs up config.plist to ~/hackintosh/backups/config-<P>-wifi6g-<on|off>-<time>.plist and the kext
# it replaces to ~/hackintosh/backups/ForbiddenItlwm.kext.<P>-wifi6g-<time>, then runs ocvalidate.
# The user runs it (OCBOOT must be mounted writable); reboot afterwards. Staged, not run, 2026-12-15.
set -euo pipefail

MODE=${1:?usage: wifi6g-stage.sh on|off [--no-wpa3] [--keep-wpa3] [--only OC|OCXE]}; shift
WPA3=1; KEEPWPA3=0; ONLY=""
while [ $# -gt 0 ]; do
  case "$1" in
    --no-wpa3) WPA3=0 ;;
    --keep-wpa3) KEEPWPA3=1 ;;
    --only) ONLY=${2:?--only OC|OCXE}; shift ;;
    *) echo "unknown option $1" >&2; exit 2 ;;
  esac
  shift
done

H=/Users/bangmaple/hackintosh
K6=$H/usb/forbiddenitlwm-6g-awdl15/ForbiddenItlwm.kext
W6=42102a90679fe00ce9f52fa5d38b0bb72924320a64118a086450cc13c69ef9f3
K15=$H/usb/forbiddenitlwm-awdl15/ForbiddenItlwm.kext
W15=805e14ae076e6fba8ba19b24eff576034abe73a2f8a2d829efd805f965050cd0
B=$H/backups; TS=$(date +%Y%m%d-%H%M%S)
V=$H/tools/oc/x/Utilities/ocvalidate/ocvalidate

case "$MODE" in
  on) K=$K6; WANT=$W6 ;;
  off) K=$K15; WANT=$W15 ;;
  *) echo "mode must be on or off" >&2; exit 2 ;;
esac

sha() { shasum -a 256 "$1/Contents/MacOS/ForbiddenItlwm" | cut -d' ' -f1; }
[ "$(sha "$K")" = "$WANT" ] || { echo "staged kext $K does not have sha256 $WANT; not touching EFI" >&2; exit 1; }
[ -d /Volumes/OCBOOT/EFI ] || { echo "/Volumes/OCBOOT is not mounted" >&2; exit 1; }
[ -w /Volumes/OCBOOT/EFI ] || { echo "/Volumes/OCBOOT/EFI is not writable (mount it read-write first)" >&2; exit 1; }
[ -x "$V" ] || { echo "ocvalidate not found at $V" >&2; exit 1; }
mkdir -p "$B"

PARTS="OC OCXE"; [ -n "$ONLY" ] && PARTS=$ONLY
for P in $PARTS; do
  E=/Volumes/OCBOOT/EFI/$P
  [ -f "$E/config.plist" ] || { echo "$E/config.plist missing, skipped"; continue; }
  cp "$E/config.plist" "$B/config-$P-wifi6g-$MODE-$TS.plist"
  cur=$(sha "$E/Kexts/ForbiddenItlwm.kext" 2>/dev/null || echo none)
  if [ "$cur" != "$WANT" ]; then
    [ -d "$E/Kexts/ForbiddenItlwm.kext" ] && ditto "$E/Kexts/ForbiddenItlwm.kext" "$B/ForbiddenItlwm.kext.$P-wifi6g-$TS"
    rm -rf "$E/Kexts/ForbiddenItlwm.kext.new"; ditto "$K" "$E/Kexts/ForbiddenItlwm.kext.new"
    [ "$(sha "$E/Kexts/ForbiddenItlwm.kext.new")" = "$WANT" ] || { echo "copy to $E failed the sha check" >&2; exit 1; }
    rm -rf "$E/Kexts/ForbiddenItlwm.kext"; mv "$E/Kexts/ForbiddenItlwm.kext.new" "$E/Kexts/ForbiddenItlwm.kext"
  fi
  python3 -I - "$E/config.plist" "$MODE" "$WPA3" "$KEEPWPA3" <<'EOF'
import plistlib, sys
p, mode, wpa3, keep = sys.argv[1], sys.argv[2], sys.argv[3] == "1", sys.argv[4] == "1"
G = "7C436110-AB2A-4BBB-A880-FE41995C9F82"
c = plistlib.load(open(p, "rb")); a = c["NVRAM"]["Add"][G]["boot-args"].split()
if mode == "on":
    for f in ["-itlwm6g"] + (["-itlwmwpa3"] if wpa3 else []):
        if f not in a: a.append(f)
    if not any(x.startswith("itlwm_he=") for x in a): a.append("itlwm_he=1")
else:
    a = [x for x in a if x != "-itlwm6g" and (keep or x != "-itlwmwpa3")]
# NVRAM Delete must list boot-args so the new value replaces the stored one.
d = c["NVRAM"].setdefault("Delete", {}).setdefault(G, [])
if "boot-args" not in d: d.append("boot-args")
c["NVRAM"]["Add"][G]["boot-args"] = " ".join(a); plistlib.dump(c, open(p, "wb"))
print(p.split("/")[-2], "wifi6g", mode, ":", " ".join(x for x in a if "itl" in x))
EOF
  "$V" "$E/config.plist" | tail -1
  echo "$P kext sha256 now $(sha "$E/Kexts/ForbiddenItlwm.kext")"
done
echo "Reboot to apply."
