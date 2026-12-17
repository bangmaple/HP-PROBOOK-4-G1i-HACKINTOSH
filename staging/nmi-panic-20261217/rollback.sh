#!/bin/zsh
# Undo everything from this kit in OCXE: removes launchd_shutdown_report_timeout, slto_us, ipiprobe (and IPIProbe.kext), cstates;
# restores xegfx.irqoff_check=0. One boot without editing: delete the tokens in the OpenCore picker.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
for s in "nostall off" "slto off" "irqcheck off" "probe off" "cstates off"; do zsh "$HERE/install.sh" ${=s}; done
