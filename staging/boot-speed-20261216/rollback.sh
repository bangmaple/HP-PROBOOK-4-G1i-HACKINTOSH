#!/bin/bash
# rollback.sh: restore both OpenCore configs saved by the last install-boot-speed.sh run (or a given timestamp).
#   bash rollback.sh                 uses ~/hackintosh/backups/boot-speed-last.txt
#   bash rollback.sh 20261216-200000 a specific backup
# Moved OC logs (purge-oclogs) are not put back; they are only logs, kept in ~/hackintosh/backups/oclogs-*/.
set -euo pipefail
ESP=${ESP:-/Volumes/OCBOOT}
BK=$HOME/hackintosh/backups
OCV=$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate
TS=${1:-$(cat "$BK/boot-speed-last.txt")}
for P in OC OCXE; do
    b="$BK/config-$P-bootspeed-$TS.plist"; [ -f "$b" ] || { echo "missing $b" >&2; exit 1; }
done
for P in OC OCXE; do
    cp -p "$BK/config-$P-bootspeed-$TS.plist" "$ESP/EFI/$P/config.plist"
    echo "restored $P from $TS: $("$OCV" "$ESP/EFI/$P/config.plist" 2>&1 | tail -1)"
done
