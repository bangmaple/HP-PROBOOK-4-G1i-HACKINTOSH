#!/bin/zsh
# STEP 1 of 2 (needs root, run by the owner):  sudo zsh install-aux.sh
# Puts VoodooHDA 3.7.5d1 (LE link) into /Library/Extensions and rebuilds ONLY the Auxiliary KC
# (BootKC/SystemKC untouched), same kmutil call the XeGfx installer used. OC configs are not touched here;
# the embedded-family VoodooHDA_BL stays active until step 2, so this boot is unaffected.
set -eu
HERE="${0:A:h}"; AUX=/Library/KernelCollections/AuxiliaryKernelExtensions.kc
K=/Library/Extensions/VoodooHDA.kext; WANT=$(awk '/MacOS\/VoodooHDA$/{print $1}' "$HERE/SHA256SUMS")
[ "$(id -u)" = 0 ] || { echo "run with sudo"; exit 1; }
[ "$(shasum -a 256 "$HERE/kext/VoodooHDA.kext/Contents/MacOS/VoodooHDA" | cut -d' ' -f1)" = "$WANT" ] || { echo "staged kext sha mismatch"; exit 1; }
case "$(sw_vers -buildVersion)" in 25G*) ;; *) echo "macOS build $(sw_vers -buildVersion) not 25G*, abort"; exit 1;; esac
[ -f "$AUX" ] || { echo "no Aux KC at $AUX (XeGfx stack not installed?) abort"; exit 1; }
TS=$(date +%Y%m%d-%H%M%S); BK=/var/db/vhda-le-backup-$TS
echo "[1/4] backup -> $BK"; mkdir -p "$BK"; ditto --noextattr --noqtn "$AUX" "$BK/AuxiliaryKernelExtensions.kc"
[ -d "$K" ] && ditto --noextattr --noqtn "$K" "$BK/VoodooHDA.kext.prev" || true
echo "[2/4] kext -> $K"
rm -rf "$K"; ditto --noextattr --noqtn "$HERE/kext/VoodooHDA.kext" "$K"; chown -R root:wheel "$K"; chmod -R 755 "$K"
echo "[3/4] rebuild Aux KC only"
kmutil create -n aux --volume-root / --allow-missing-kdk \
  -B /System/Library/KernelCollections/BootKernelExtensions.kc \
  -S /System/Library/KernelCollections/SystemKernelExtensions.kc \
  --repository /Library/Extensions -A /private/tmp/AuxKC.vhda -z
OUT=$(kmutil inspect -A /private/tmp/AuxKC.vhda --no-header 2>/dev/null)
echo "$OUT" | grep -E 'VoodooHDA|XeGfx' || true
echo "$OUT" | grep -q "org.voodoo.driver.VoodooHDA.*3.7.5d1" || { echo "new Aux KC lacks VoodooHDA 3.7.5d1, NOT installing it"; exit 1; }
echo "$OUT" | grep -q "org.watchthelight.XeGfx" || { echo "new Aux KC lost XeGfx, NOT installing it"; exit 1; }
echo "[4/4] install Aux KC"; cp -p /private/tmp/AuxKC.vhda "$AUX"
cat <<MSG
Done. Backup: $BK
Next: reboot once (still the old embedded VoodooHDA_BL path), check 'kextstat | grep -i voodoohda' shows 3.7.4 and audio works,
then run (no sudo):  zsh $HERE/install.sh   and reboot again.
Undo this step:  sudo zsh $HERE/rollback.sh aux
MSG
