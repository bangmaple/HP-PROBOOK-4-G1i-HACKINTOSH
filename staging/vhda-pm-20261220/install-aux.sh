#!/bin/zsh
# Needs root, run by the owner:  sudo zsh install-aux.sh
# Replaces the installed VoodooHDA 3.7.5d1 (binary sha 40d9dfa6) in /Library/Extensions with 3.7.5d2 (vhda-pm) and rebuilds
# ONLY the Auxiliary KC (BootKC/SystemKC untouched), same kmutil call as usb-audio-20261220/install-aux.sh. The new Aux KC
# is checked to hold XeGfx 0.0.52 and VoodooHDA 3.7.5d2 before it replaces the live one. OC configs are not touched.
# debug.vhda_pm.enable is 0 after boot: the build behaves like d1 until you turn it on.
set -eu
HERE="${0:A:h}"; AUX=/Library/KernelCollections/AuxiliaryKernelExtensions.kc
K=/Library/Extensions/VoodooHDA.kext; KB=$K/Contents/MacOS/VoodooHDA
WANT=$(awk '/MacOS\/VoodooHDA$/{print $1}' "$HERE/SHA256SUMS"); OLD=40d9dfa6d33923f03086403b24c9a33a82d4387e1c37fac305471ccb0361031e
[ "$(id -u)" = 0 ] || { echo "run with sudo"; exit 1; }
[ "$(shasum -a 256 "$HERE/kext/VoodooHDA.kext/Contents/MacOS/VoodooHDA" | cut -d' ' -f1)" = "$WANT" ] || { echo "staged kext sha mismatch"; exit 1; }
case "$(sw_vers -buildVersion)" in 25G*) ;; *) echo "macOS build $(sw_vers -buildVersion) not 25G*, abort"; exit 1;; esac
[ -f "$AUX" ] || { echo "no Aux KC at $AUX (XeGfx stack not installed?) abort"; exit 1; }
[ -f "$KB" ] || { echo "no installed VoodooHDA at $K (usb-audio step 1 not done?) abort"; exit 1; }
CUR=$(shasum -a 256 "$KB" | cut -d' ' -f1)
if [ "$CUR" = "$OLD" ]; then echo "installed VoodooHDA is 3.7.5d1 (40d9dfa6): ok"
elif [ "$CUR" = "$WANT" ]; then echo "3.7.5d2 already installed, rebuilding the Aux KC anyway"
else echo "installed VoodooHDA sha ${CUR%${CUR#????????}} is neither 40d9dfa6 nor the staged one, abort"; exit 1; fi
TS=$(date +%Y%m%d-%H%M%S); BK=/var/db/vhda-pm-backup-$TS
echo "[1/4] backup -> $BK"; mkdir -p "$BK"; ditto --noextattr --noqtn "$AUX" "$BK/AuxiliaryKernelExtensions.kc"
ditto --noextattr --noqtn "$K" "$BK/VoodooHDA.kext.prev"
echo "[2/4] kext -> $K"
rm -rf "$K"; ditto --noextattr --noqtn "$HERE/kext/VoodooHDA.kext" "$K"; chown -R root:wheel "$K"; chmod -R 755 "$K"
echo "[3/4] rebuild Aux KC only"
kmutil create -n aux --volume-root / --allow-missing-kdk \
  -B /System/Library/KernelCollections/BootKernelExtensions.kc \
  -S /System/Library/KernelCollections/SystemKernelExtensions.kc \
  --repository /Library/Extensions -A /private/tmp/AuxKC.vhdapm -z
OUT=$(kmutil inspect -A /private/tmp/AuxKC.vhdapm --no-header 2>/dev/null)
echo "$OUT" | grep -E 'VoodooHDA|XeGfx' || true
back() { rm -rf "$K"; ditto --noextattr "$BK/VoodooHDA.kext.prev" "$K"; chown -R root:wheel "$K"; chmod -R 755 "$K"; echo "previous kext put back, Aux KC untouched"; }
echo "$OUT" | grep -q "org.voodoo.driver.VoodooHDA.*3.7.5d2" || { echo "new Aux KC lacks VoodooHDA 3.7.5d2, NOT installing it"; back; exit 1; }
echo "$OUT" | grep -q "org.watchthelight.XeGfx.*0\.0\.52" || { echo "new Aux KC lacks XeGfx 0.0.52, NOT installing it"; back; exit 1; }
echo "[4/4] install Aux KC"; cp -p /private/tmp/AuxKC.vhdapm "$AUX"
cat <<MSG
Done. Backup: $BK
Reboot, then check:  kextstat | grep -i voodoohda   (3.7.5d2)   and   sysctl debug.vhda_pm.status   (enable 0)
Try it:  sudo sysctl debug.vhda_pm.enable=1   (3 s idle -> codec D3; check 'sysctl debug.vhda_pm.status' and play a sound)
Undo:    sudo zsh $HERE/rollback.sh    (puts 3.7.5d1 and the old Aux KC back, then reboot)
MSG
