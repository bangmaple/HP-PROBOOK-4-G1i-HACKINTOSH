#!/usr/bin/env bash
# battery-info-20261215: replace SSDT-HPBATS v2/v3.0/v3.1/v3.2 with v3.3 in EFI/OC and EFI/OCXE. Run by the USER, not an agent.
#   bash apply.sh [--dry-run]
# Only the .aml file changes; config.plist already has SSDT-HPBATS.aml enabled (entry kept as is).
# OCGOP/OCSAFE are never touched (F9 fallback). Undo: bash rollback.sh
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
EFI=${EFI:-/Volumes/OCBOOT/EFI}
OCV=${OCV:-$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate}
V2=4e3c1bd796a736a960005b1318a49fca2f0d392f357e39cc86373ddb02f743f0
V30=faffb2c71255e80ff930d6c5c86c016bcee2e7be94c27cc3590c0586f9d0632a   # v3.0 (booted 12-15 16:40)
V31=14331d96d869301f5b7a7f2f86b584956651eb315594845bb9745e3361bce2c2   # v3.1 (installed 12-15)
V32=3253883666044beb3c0a4e136c4582e8e18f142150ddfdf9b8e66444a6360bcf   # v3.2 (booted 12-15 18:08)
DRY=0; [ "${1:-}" = --dry-run ] && DRY=1
[ "$(id -u)" -ne 0 ] || { echo "run as your user, not root" >&2; exit 1; }
( cd "$HERE" && shasum -a 256 -c SHA256SUMS --quiet ) || { echo "staged files do not match SHA256SUMS" >&2; exit 1; }
V3=$(shasum -a 256 "$HERE/SSDT-HPBATS.aml" | cut -d' ' -f1)
TS=$(date +%Y%m%d-%H%M%S); BK=$HOME/hackintosh/backups/battery-info-$TS
for P in OC OCXE; do
  A=$EFI/$P/ACPI/SSDT-HPBATS.aml; C=$EFI/$P/config.plist
  [ -f "$C" ] || { echo "$P: no config.plist" >&2; exit 1; }
  python3 -I -c 'import plistlib,sys; d=plistlib.load(open(sys.argv[1],"rb")); e=[a for a in d["ACPI"]["Add"] if a["Path"]=="SSDT-HPBATS.aml"]; sys.exit(0 if e and e[0]["Enabled"] else 1)' "$C" \
    || { echo "$P: SSDT-HPBATS.aml is not an enabled ACPI->Add entry (install v2 first)" >&2; exit 1; }
  CUR=$( [ -f "$A" ] && shasum -a 256 "$A" | cut -d' ' -f1 || echo none )
  if [ "$CUR" = "$V3" ]; then echo "$P: v3.3 already installed"; continue; fi
  [ "$CUR" = "$V2" ] || [ "$CUR" = "$V30" ] || [ "$CUR" = "$V31" ] || [ "$CUR" = "$V32" ] || echo "$P: WARNING current SSDT-HPBATS.aml is not the known v2 ($CUR); it is backed up anyway"
  echo "$P: backup -> $BK/$P/ ; copy v3.3 ($V3)"
  if [ $DRY = 0 ]; then
    mkdir -p "$BK/$P"; [ -f "$A" ] && cp -p "$A" "$BK/$P/"; cp -p "$C" "$BK/$P/"
    cp "$HERE/SSDT-HPBATS.aml" "$A"
    "$OCV" "$C" | tail -1
  fi
done
[ $DRY = 1 ] && echo "(dry run, nothing written)" || { echo "Done. Backup: $BK"; echo "$(date '+%m-%d %H:%M') battery-info: SSDT-HPBATS v3.3 installed OC+OCXE (backup $BK)"; }
echo "Reboot, then: zsh $HERE/verify.sh"
