#!/bin/bash
# sudo bash install-mic.sh [--remove]  -- internal PDM mic via ArlDmic v1.0.0 (Fromnowon, ACE 1.5 SOF IPC4)
# The kext is in EFI/OCXE (scripts/apply_mic.py). This installs the SOF firmware (Intel-signed, SHA256-pinned,
# thesofproject/sof-bin v2026.09.2), the arldmicd daemon and the "Internal Microphone (DMIC)" CoreAudio device.
set -euo pipefail
A="$(cd "$(dirname "$0")" && pwd)/arldmic"
if [ "${1:-}" = --remove ]; then bash "$A/userspace/install.sh" uninstall; exit; fi
bash "$A/fetch-firmware.sh"
cd "$A" && bash userspace/install.sh build
echo "Done. After the next 'OpenCore XeGfx (HP)' boot pick 'Internal Microphone (DMIC)' in Sound > Input."
