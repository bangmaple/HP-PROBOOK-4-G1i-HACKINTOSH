#!/bin/zsh
# sudo zsh rollback.sh   restore the Aux KC saved by install-aux.sh and put VoodooHDA 3.7.5d1 back in /Library/Extensions.
# Runtime only (no reboot needed to stop the feature):  sudo sysctl debug.vhda_pm.enable=0  (the codec is woken within ms).
set -eu
[ "$(id -u)" = 0 ] || { echo "run with sudo"; exit 1; }
BK=$(ls -d /var/db/vhda-pm-backup-* 2>/dev/null | tail -1)
[ -n "$BK" ] && [ -f "$BK/AuxiliaryKernelExtensions.kc" ] && [ -d "$BK/VoodooHDA.kext.prev" ] || { echo "no vhda-pm backup in /var/db"; exit 1; }
rm -rf /Library/Extensions/VoodooHDA.kext
ditto --noextattr "$BK/VoodooHDA.kext.prev" /Library/Extensions/VoodooHDA.kext
chown -R root:wheel /Library/Extensions/VoodooHDA.kext; chmod -R 755 /Library/Extensions/VoodooHDA.kext
ditto --noextattr "$BK/AuxiliaryKernelExtensions.kc" /Library/KernelCollections/AuxiliaryKernelExtensions.kc
echo "restored Aux KC + VoodooHDA kext from $BK. Reboot."
