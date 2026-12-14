#!/bin/bash
# sudo bash install-sleep-airdrop.sh  -- installs the PM-enabled XeGfx core, the per-boot sleep policy daemon,
# and turns S0ix sleep on. The EFI side (S0ixStandby, SSDT-DEEPIDLE, ForbiddenItlwm, BTLEAdvFixup) is already on OCBOOT/OCXE.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
bash "$HERE/install-hp-src.sh"
bash "$HERE/install-tune.sh"
bash "$HERE/sleep-mode.sh" on
echo "Done. Reboot into 'OpenCore XeGfx (HP)', then: bash $HERE/sleep-mode.sh status"
