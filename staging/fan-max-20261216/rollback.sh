#!/bin/zsh
# fan-max-20261216 rollback (user).  Instant, no reboot:   sudo sysctl debug.hpfan.mode=0     (EC automatic fan)
# Next boot without the controller:                        zsh install.sh bootarg 0          (removes smchpfan*)
# Kill switch from the OpenCore picker (one boot):         add -smchpfanoff to boot-args
# Back to SMCHPSensors 1.0.1 (dfc0d401):                   zsh rollback.sh
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
P=${PROFILE:-OCXE}
K=/Volumes/OCBOOT/EFI/$P/Kexts/SMCHPSensors.kext
B=$(ls -d "$HERE"/installed-backup-$P-* 2>/dev/null | sort | head -1 || true)
SRC=${B:+$B/SMCHPSensors.kext}
[ -n "$SRC" ] || SRC=$HOME/hackintosh/usb/gpu-sensors-20261215/smc/SMCHPSensors.kext   # 1.0.1 staging copy
s=$(shasum -a 256 "$SRC/Contents/MacOS/SMCHPSensors" | cut -c1-64)
echo "restoring $SRC (${s:0:8}) into $P"
rm -rf "$K"; ditto "$SRC" "$K"
zsh "$HERE/install.sh" bootarg 0
echo "done; reboot to load it. The EC resets FTGC itself only on EC reset; if the fan stays fast after a crash, see README."
