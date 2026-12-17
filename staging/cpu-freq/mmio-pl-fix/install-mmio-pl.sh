#!/bin/bash
# ThinkBookHWPFix 1.1.4-hp (MMIO RAPL readout + opt-in debug.hphwp.mmio_pl1/mmio_pl2) for HP ProBook 4 G1i.
# Staged by the CPU-frequency investigation 2026-12-14; run by the user, not by an agent.
#   bash install-mmio-pl.sh --check   no root: verify the staged kext (version, sha256, bundle id)
#   sudo bash install-mmio-pl.sh      replace ThinkBookHWPFix.kext in EFI/OC and EFI/OCXE (same bundle path, so
#                                     config.plist is NOT touched); backs up the installed kexts first
#   sudo bash install-mmio-pl.sh --off  restore the backed-up kexts (1.1.3-hp), see rollback below
# Needs the OpenCore partition: sudo diskutil mount disk0s5  (-> /Volumes/OCBOOT). Takes effect after a reboot.
# The kext writes nothing new unless you set debug.hphwp.mmio_pl1/mmio_pl2 (see apply-mmio-pl.sh).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
KEXT="$HERE/hwpfix-src/build/ThinkBookHWPFix.kext"
WANT_SHA=8b1d1080e766ff2ecc05fa4eba01c4c6436408bc86dbcc16314e5542e0b582a0
EFIS="/Volumes/OCBOOT/EFI/OC /Volumes/OCBOOT/EFI/OCXE"
BK="$HERE/backup-installed"

check() {
  local bin="$KEXT/Contents/MacOS/ThinkBookHWPFix" ok=1
  [ -f "$bin" ] || { echo "FAIL: kext not built"; return 1; }
  [ "$(shasum -a 256 "$bin" | cut -d' ' -f1)" = "$WANT_SHA" ] || { echo "FAIL: sha256 mismatch"; ok=0; }
  [ "$(defaults read "$KEXT/Contents/Info" CFBundleIdentifier)" = com.thinkbook.HWPFix ] || { echo "FAIL: bundle id"; ok=0; }
  [ "$(defaults read "$KEXT/Contents/Info" CFBundleVersion)" = 1.1.4 ] || { echo "FAIL: version"; ok=0; }
  strings "$bin" | grep -q 'v1.1.4-hp' || { echo "FAIL: not the 1.1.4-hp build"; ok=0; }
  strings "$bin" | grep -q 'arlhwp' && true   # boot-arg / log prefix only; the sysctl node is debug.hphwp
  [ $ok = 1 ] && echo "check ok ($WANT_SHA)" || { echo "check FAILED"; return 1; }
}
[ "${1:-}" = --check ] && { check; exit $?; }
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }
[ -d /Volumes/OCBOOT/EFI ] || { echo "OCBOOT not mounted: sudo diskutil mount disk0s5" >&2; exit 1; }

if [ "${1:-}" = --off ]; then
  for d in $EFIS; do n=$(basename "$d")
    if [ -d "$BK/$n.ThinkBookHWPFix.kext" ]; then
      rm -rf "$d/Kexts/ThinkBookHWPFix.kext"; cp -R "$BK/$n.ThinkBookHWPFix.kext" "$d/Kexts/ThinkBookHWPFix.kext"
      echo "$n: restored ThinkBookHWPFix $(defaults read "$d/Kexts/ThinkBookHWPFix.kext/Contents/Info" CFBundleVersion)"
    else echo "$n: no backup in $BK, left as is"; fi
  done
  echo "Reboot to load the restored kext. (MMIO limits written this boot stay until reboot/cold boot.)"
  exit 0
fi

check
mkdir -p "$BK"
for d in $EFIS; do n=$(basename "$d")
  [ -d "$d/Kexts/ThinkBookHWPFix.kext" ] || { echo "skip $n (no ThinkBookHWPFix.kext there)"; continue; }
  # keep the first pre-install copy for --off
  [ -d "$BK/$n.ThinkBookHWPFix.kext" ] || cp -R "$d/Kexts/ThinkBookHWPFix.kext" "$BK/$n.ThinkBookHWPFix.kext"
  rm -rf "$d/Kexts/ThinkBookHWPFix.kext"; cp -R "$KEXT" "$d/Kexts/ThinkBookHWPFix.kext"
  echo "$n: ThinkBookHWPFix -> 1.1.4-hp ($(shasum -a 256 "$d/Kexts/ThinkBookHWPFix.kext/Contents/MacOS/ThinkBookHWPFix" | cut -c1-16)...)"
done
echo "Backups: $BK. Reboot, then: sysctl -n debug.hphwp.status | grep MMIO_RAPL ; sudo bash $HERE/apply-mmio-pl.sh"
echo "Fallback if the kext misbehaves: boot-arg -arlhwpoff, or EFI/OCGOP / OCSAFE."
