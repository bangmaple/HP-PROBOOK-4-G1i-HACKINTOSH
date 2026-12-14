#!/bin/bash
# Arc 140T (8086:7D51) Metal acceleration for HP ProBook 4 G1i 14 on macOS Tahoe 26.7.3 (25G342).
# Source: change-48/HONOR-MagicBook-Art-14-2025-Hackintosh v1.1.0 release (same GPU rev 03, same build).
# EXPERIMENTAL. Never touches BootKernelExtensions.kc - only /Library/Extensions + Auxiliary KC.
#   sudo bash /Volumes/image/arc-xegfx/install-hp.sh            # install
#   sudo bash /Volumes/image/arc-xegfx/install-hp.sh --rollback /var/db/hp-xegfx-backup-<ts>
set -euo pipefail
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }
HERE="$(cd "$(dirname "$0")" && pwd)"
STACK="$HERE/v1.0.0"
AUX=/Library/KernelCollections/AuxiliaryKernelExtensions.kc
KEXTS="XeGfx XeGfxAGDC XeGfxAccel XeGfxDisplay XeGfxIntelFB XeNative"

if [ "${1:-}" = "--rollback" ]; then
  BK="${2:?backup dir}"
  echo "Rolling back from $BK"
  for k in $KEXTS; do rm -rf "/Library/Extensions/$k.kext"; done
  [ -d "$BK/Extensions" ] && ditto --noextattr "$BK/Extensions" /Library/Extensions 2>/dev/null || true
  if [ -f "$BK/AuxiliaryKernelExtensions.kc" ]; then ditto --noextattr "$BK/AuxiliaryKernelExtensions.kc" "$AUX"; else rm -f "$AUX"; fi
  launchctl bootout system /Library/LaunchDaemons/org.xenative.stride.plist 2>/dev/null || true
  rm -f /Library/LaunchDaemons/org.xenative.stride.plist
  # keep the SIP-labelled /Library/GPUBundles dir itself; only replace its contents
  find /Library/GPUBundles -mindepth 1 -maxdepth 1 -exec rm -rf {} + 2>/dev/null || true
  [ -d "$BK/GPUBundles" ] && ditto --noextattr "$BK/GPUBundles" /Library/GPUBundles
  echo "Done. Reboot with the 'OpenCore (HP macOS)' GOP entry."
  exit 0
fi

echo "[1/6] Preflight"
build="$(sw_vers -buildVersion)"; [ "$build" = "25G342" ] || { echo "ERROR: macOS build $build, stack is built for 25G342"; exit 1; }
pci="$(ioreg -rd1 -c IOPCIDevice)"   # capture first: grep -q + pipefail = SIGPIPE false failure
case "$pci" in *'"device-id" = <517d0000>'*) ;; *) echo "ERROR: Arc 140T 8086:7D51 not found"; exit 1;; esac
csr="$(nvram csr-active-config 2>/dev/null | awk '{print $2}')"
echo "  build=$build csr-active-config=$csr (expect %43%0a%00%00 = 0x0A43)"
case "$csr" in C%0a%00%00|%43%0a%00%00) ;; *) echo "WARNING: SIP not 0x0A43 - kmutil may refuse unsigned kexts";; esac
(cd "$STACK" && shasum -a 256 -c SHA256SUMS.txt >/dev/null) || { echo "ERROR: stack checksum mismatch"; exit 1; }

TS="$(date '+%Y%m%d-%H%M%S')"; BK="/var/db/hp-xegfx-backup-$TS"
echo "[2/6] Backup -> $BK"
mkdir -p "$BK/Extensions"
# ditto --noextattr: SIP-labelled dirs (com.apple.rootless) make "cp -p" fail copying xattrs
for k in $KEXTS; do [ -d "/Library/Extensions/$k.kext" ] && ditto --noextattr --noqtn "/Library/Extensions/$k.kext" "$BK/Extensions/$k.kext"; done
[ -f "$AUX" ] && ditto --noextattr --noqtn "$AUX" "$BK/AuxiliaryKernelExtensions.kc"
mkdir -p "$BK/GPUBundles"; [ -d /Library/GPUBundles ] && ditto --noextattr --noqtn /Library/GPUBundles "$BK/GPUBundles"
nvram -p > "$BK/nvram.txt" 2>/dev/null || true

echo "[3/6] Kexts -> /Library/Extensions"
T="$(mktemp -d)"; tar -C "$T" -xzf "$STACK/kexts-baseline/XeGfx-kexts-baseline-0.0.44.tar.gz"
for k in $KEXTS; do
  rm -rf "/Library/Extensions/$k.kext"; cp -R "$T/$k.kext" /Library/Extensions/
  chown -R root:wheel "/Library/Extensions/$k.kext"; chmod -R 755 "/Library/Extensions/$k.kext"
done
rm -rf "$T"

echo "[4/6] Rebuild Auxiliary KC only (BootKC untouched)"
kmutil create -n aux --volume-root / --allow-missing-kdk \
  -B /System/Library/KernelCollections/BootKernelExtensions.kc \
  -S /System/Library/KernelCollections/SystemKernelExtensions.kc \
  --repository /Library/Extensions -A /private/tmp/AuxKC.new -z
kmutil inspect -B /private/tmp/AuxKC.new 2>/dev/null | grep -E 'XeGfx|XeNative' || kmutil inspect --aux-path /private/tmp/AuxKC.new 2>/dev/null | grep -E 'XeGfx|XeNative' || true
cp -p /private/tmp/AuxKC.new "$AUX"

echo "[5/6] Userland Metal plugin (XeMTLDriver + ANV) via Honor installer"
bash "$STACK/scripts/install-v1.0.0.sh" --with-spvcache --clear-icon-cache
touch /private/tmp/xemtl-sync-app-surf 2>/dev/null || true

echo "[6/6] Done. Backup: $BK"
cat <<EOF
Next:
  1. Reboot, in the firmware/OpenCore boot menu pick "OpenCore XeGfx (HP)".
  2. If the screen goes black / hangs: power off, boot "OpenCore SAFE (HP)" (safe mode skips the
     Aux KC), then:  sudo bash $HERE/install-hp.sh --rollback $BK
  3. After a good boot, check:  sysctl debug.xegfx_stage ; ioreg -rc XeGfxIntelKMSFramebuffer | head
     and /var/db/xegfx/stride.log (HP panel is 1920 wide: stride fix is skipped, that is expected).
EOF
