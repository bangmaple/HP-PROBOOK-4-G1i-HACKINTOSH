#!/bin/bash
# rollback.sh - undo everything hp-fnkeys installed. No sudo.
#   bash rollback.sh          remove the LaunchAgent and the SSDT entry/AML (reboot afterwards)
#   bash rollback.sh agent    remove only the LaunchAgent
#   bash rollback.sh ssdt     remove only the SSDT (reboot afterwards)
# If macOS won't boot after the SSDT step: in the OpenCore picker choose the OCSAFE/OCGOP profile (F9),
# then run "bash rollback.sh ssdt" or restore ~/hackintosh/backups/config-{OC,OCXE}-prefnkeys-<ts>.plist.
HERE="$(cd "$(dirname "$0")" && pwd)"
case "${1:-all}" in
  agent) bash "$HERE/install-agent.sh" --remove ;;
  ssdt)  bash "$HERE/install-ssdt.sh" --remove ;;
  all)   bash "$HERE/install-agent.sh" --remove; bash "$HERE/install-ssdt.sh" --remove ;;
  *) echo "usage: rollback.sh [agent|ssdt|all]"; exit 2 ;;
esac
echo "If the microphone was left muted: bin/hpfnkeysd --mic-toggle, or System Settings > Sound > Input."
