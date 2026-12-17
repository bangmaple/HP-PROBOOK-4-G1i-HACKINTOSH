#!/bin/bash
# gpu-sensors-20261215 (GS1): GPU clock / utilization / temperature / power for iStat Menus (and Activity Monitor)
# through XeGfxAccel's PerformanceStatistics.  One kext (XeGfxAccel 0.1.2 = installed 0.1.1 X3 + GS1).
#   bash      install-gpu-sensors.sh status    read-only: hashes, GS1 sysctl status, the PerformanceStatistics keys
#   sudo bash install-gpu-sensors.sh accel     XeGfxAccel 0.1.1 (609ca54f) -> 0.1.2 (GS1) in /L/E + Aux KC rebuild
#   sudo bash install-gpu-sensors.sh restore   XeGfxAccel 0.1.1 (609ca54f, extdisp-extend X3) back + Aux KC rebuild
#   sudo bash install-gpu-sensors.sh gs2       XeGfxAccel 0.1.3 (10eb6f93) -> 0.1.4 (GS2: GPU memory + idle clock) + Aux KC
#   sudo bash install-gpu-sensors.sh gs3       XeGfxAccel 0.1.4 -> 0.1.5 (GS3: gated GT voltage candidate) + Aux KC
#   sudo bash install-gpu-sensors.sh gs3-back  XeGfxAccel 0.1.5 -> 0.1.4 (accel-gs2) + Aux KC
#   sudo bash install-gpu-sensors.sh gs2-back  XeGfxAccel 0.1.4 -> 0.1.3 (10eb6f93, extdisp-extend X3b) + Aux KC
# Only the Auxiliary KC is rebuilt; BootKernelExtensions.kc, OCBOOT and NVRAM are never touched.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
X3DIR="$(cd "$HERE/../extdisp-extend-20261215" && pwd)"
LE=/Library/Extensions
AUX=/Library/KernelCollections/AuxiliaryKernelExtensions.kc
ACC_X3=609ca54f5d7d49e1292b6a98900c282b28ccc60f738a9cbeaeed9af094138029    # XeGfxAccel 0.1.1 (extdisp-extend X3), installed 12-15
ACC_X3B=10eb6f93353be133459d18b733e2e2d615000a6d69160f32f1b5afad17a92995    # XeGfxAccel 0.1.3 (extdisp-extend X3b)
ACC_GS2=$(sed -n 's/^\([0-9a-f]\{64\}\)  accel-gs2\/XeGfxAccel.kext\/Contents\/MacOS\/XeGfxAccel$/\1/p' "$HERE/SHA256SUMS")
ACC_GS3=$(sed -n 's/^\([0-9a-f]\{64\}\)  accel-gs3\/XeGfxAccel.kext\/Contents\/MacOS\/XeGfxAccel$/\1/p' "$HERE/SHA256SUMS")
ACC_NEW=$(sed -n 's/^\([0-9a-f]\{64\}\)  accel\/XeGfxAccel.kext\/Contents\/MacOS\/XeGfxAccel$/\1/p' "$HERE/SHA256SUMS")
need_root() { [ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }; }
sha() { [ -f "$1" ] && shasum -a 256 "$1" | cut -c1-64 || echo absent; }
check_sums() { (cd "$HERE" && shasum -a 256 -c SHA256SUMS --quiet) || { echo "SHA256SUMS mismatch: staged files changed" >&2; exit 1; }; }
rebuild_aux() {
  rm -f /private/tmp/AuxKC.new
  kmutil create -n aux --volume-root / --allow-missing-kdk \
    -B /System/Library/KernelCollections/BootKernelExtensions.kc \
    -S /System/Library/KernelCollections/SystemKernelExtensions.kc \
    --repository /Library/Extensions -A /private/tmp/AuxKC.new -z
  ditto --noextattr /private/tmp/AuxKC.new "$AUX"
  echo "Aux KC rebuilt: $(stat -f %z "$AUX") bytes"
}
put_accel() {   # put_accel <staged kext> <want sha> <allowed current sha...>
  local src=$1 want=$2; shift 2
  local dst="$LE/XeGfxAccel.kext" cur ok=0
  [ "$(sha "$src/Contents/MacOS/XeGfxAccel")" = "$want" ] || { echo "$src is not ${want:0:16}" >&2; exit 1; }
  cur=$(sha "$dst/Contents/MacOS/XeGfxAccel")
  for a in "$@"; do [ "$cur" = "$a" ] && ok=1; done
  [ $ok = 1 ] || { echo "installed XeGfxAccel is ${cur:0:16}, not one this step expects; stop" >&2; exit 1; }
  rm -rf "$dst"; ditto --noextattr "$src" "$dst"; chown -R root:wheel "$dst"; chmod -R go-w "$dst"
  codesign --verify "$dst"
}
case "${1:-status}" in
status)
  echo "XeGfxAccel on disk $(sha $LE/XeGfxAccel.kext/Contents/MacOS/XeGfxAccel | cut -c1-16)  (609ca54f = 0.1.1 X3, ${ACC_NEW:0:8} = 0.1.2 GS1, 10eb6f93 = 0.1.3 X3b, ${ACC_GS2:0:8} = 0.1.4 GS2, ${ACC_GS3:0:8} = 0.1.5 GS3)"
  kextstat 2>/dev/null | grep -E 'org.watchthelight.XeGfxAccel ' | awk '{print "loaded:", $6, $7}' || true
  sysctl -n debug.xegfxaccel_gpu_sensors_status 2>/dev/null || echo "no debug.xegfxaccel_gpu_sensors_status (GS1 not running)"
  sysctl -n debug.xegfx_gt 2>/dev/null || true
  echo "-- PerformanceStatistics keys iStat Menus reads"
  ioreg -rw0 -c IOAccelerator -d1 2>/dev/null | grep '"PerformanceStatistics"' | tr ',' '\n' \
    | grep -E 'Device Utilization|Core Clock|Temperature\(C\)|Total Power|GPU Voltage|vramUsedBytes|vramFreeBytes|gartUsedBytes|gartSizeBytes' || echo "(none yet)"
  echo "vgt published: $(sysctl -n debug.xegfxaccel_gpu_vgt_mv 2>/dev/null || echo n/a) mV"
  sysctl -n debug.smchps_status 2>/dev/null || echo "no debug.smchps_status (SMCHPSensors not loaded)"
  DB="$HOME/Library/Application Support/iStat Menus 7/history/history.db"
  if [ -f "$DB" ]; then echo "-- SMC keys iStat Menus has recorded (md5 in its history sensorsmap)"
    have=$(sqlite3 "file:$DB?mode=ro" 'select key from sensorsmap;' 2>/dev/null)
    for k in PSYS VCAC VG0C VC0C PCPC PCPG PCPT PC0R PSTR PPBR PDTR VD0R ID0R B0AV B0AC F0Ac VC1C VCSC VG0C VG0R VM0R VN0C VP0R VP0C VS0C V5SN VR3R VBAT VH05 VC8M PG0R PGTR PM0R PMTR PN0R PH02 PZ0E PZ0R PDBR PB0R PCPL PO0R PHPC PP0R IC0R IC0C IG0R IM0R IN0R IB0R IPBR ID0C; do
      echo "$have" | grep -q "$(md5 -qs "$k")" && printf ' %s' "$k"; done; echo; fi ;;
accel)
  need_root; check_sums
  put_accel "$HERE/accel/XeGfxAccel.kext" "$ACC_NEW" "$ACC_X3" "$ACC_NEW"
  rebuild_aux
  echo "XeGfxAccel 0.1.2 (GS1) installed. Reboot, then: bash $0 status" ;;
restore)
  need_root
  put_accel "$X3DIR/accel/XeGfxAccel.kext" "$ACC_X3" "$ACC_NEW" "$ACC_X3"
  rebuild_aux
  echo "XeGfxAccel 0.1.1 (609ca54f) back. Reboot." ;;
gs2)
  need_root; check_sums
  put_accel "$HERE/accel-gs2/XeGfxAccel.kext" "$ACC_GS2" "$ACC_X3B" "$ACC_GS2"
  rebuild_aux
  echo "XeGfxAccel 0.1.4 (GS2) installed. Reboot, then: bash $0 status" ;;
gs3)
  need_root; check_sums
  put_accel "$HERE/accel-gs3/XeGfxAccel.kext" "$ACC_GS3" "$ACC_GS2" "$ACC_GS3"
  rebuild_aux
  echo "XeGfxAccel 0.1.5 (GS3) installed. Reboot, then: bash $0 status" ;;
gs3-back)
  need_root; check_sums
  put_accel "$HERE/accel-gs2/XeGfxAccel.kext" "$ACC_GS2" "$ACC_GS3" "$ACC_GS2"
  rebuild_aux
  echo "XeGfxAccel 0.1.4 (GS2) back. Reboot." ;;
gs2-back)
  need_root
  put_accel "$X3DIR/accel/XeGfxAccel.kext" "$ACC_X3B" "$ACC_GS2" "$ACC_GS3" "$ACC_X3B"
  rebuild_aux
  echo "XeGfxAccel 0.1.3 (10eb6f93) back. Reboot." ;;
*) sed -n 2,9p "$0"; exit 2 ;;
esac
