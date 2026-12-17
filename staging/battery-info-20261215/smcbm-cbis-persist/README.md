# smcbm-cbis-persist: SMCBatteryManager 1.3.10d1 (keeps CBIS values across refreshes)

Status: **staged, not installed.** This is a kext change. It replaces `EFI/{OC,OCXE}/Kexts/SMCBatteryManager.kext`; config.plist stays unchanged.

## Root cause (upstream VirtualSMC 1.3.9, `Sensors/SMCBatteryManager/ACPIBattery.cpp`)
`getBatteryInfo()` evaluates `CBIS` only while `supplementConfig < 0`, which is only the first time. `updateStaticStatus()` then copies a
fresh `BatteryInfo bi` into the shared state. Static refreshes happen on unplug, replug and battery full. After the first one,
`manufactureDate` and `batteryManufacturerData` (Pack/PCB lot, FW/HW/cell rev) are back to 0. The SMBus ManufactureDate then falls back to
parsing the serial string.

## Patch (`smcbm-cbis-persist.patch`, 16 lines, against acidanthera/VirtualSMC ebea726)
- On the first CBIS read, the patch caches the parsed date and the ManufacturerData in two new ACPIBattery members.
- On every later refresh it re-applies them, along with `publishTemperatureKey`.
- There is no new behaviour without CBIS: `supplementConfig` stays 0, so nothing changes.
- No new imports: `nm -u` is identical to the unmodified build and a subset of the shipped 1.3.9 binary.

## Build (reproducible; there is no Xcode on this Mac, so this is a command-line clang build)
`VERSION=1.3.10d1 bash build-smcbm.sh ~/hackintosh/src/battery-info/VirtualSMC`
- Pins:
  - VirtualSMC fork `~/hackintosh/src/battery-info/VirtualSMC` (upstream ebea726 + patch)
  - Lilu 05001c3 (1.7.3, headers only)
  - MacKernelSDK 3f75008
  - Apple clang 21.0.0 (clang-2100.1.1.101)
- Two builds give byte-identical binaries: sha256 `f2157278…` (full sha in SHA256SUMS).
- The unmodified tree built the same way also builds twice identically (`43c70603…`). It cannot byte-match the shipped 1.3.9 (`791d8101…`):
  - The shipped binary is an Xcode 14.2 LTO universal build with an i386 slice.
  - The exported symbols are the same.
  - Our build's imports are a subset (no `__stack_chk_*`).
- Version 1.3.10d1 is newer than 1.3.9 and older than any official 1.3.10. Bundle id, personalities and OSBundleLibraries are unchanged.

## What it changes on this machine
- With SSDT-HPBATS v3.1, CBIS supplies only ManufactureDate, which is real (EC BDAT). The date now survives unplug/replug.
- Pack Lot Code, PCB Lot Code, Firmware Version, Hardware Revision and Cell Revision **stay 0**, because there is no real source (see the main README). The patch makes
  any future CBIS values persist, but it cannot invent them.
- Battery temperature (CBSS) was not affected by the bug. It is evaluated on every poll.

## Install (user; one change per boot; do not combine with other kext changes)
`bash install.sh --dry-run`, then `bash install.sh`. It backs up both kexts to `~/hackintosh/backups/smcbm-cbis-<ts>/` and runs ocvalidate. Reboot, then:
1. Run `zsh verify.sh`.
2. Unplug and replug the charger.
3. Run `verify.sh` again. Temperature/TB0T, DeviceName and Manufacturer must be unchanged, with no panic.

## Rollback
- `bash rollback.sh ~/hackintosh/backups/smcbm-cbis-<ts>`.
- Upstream 1.3.9 is also in `~/hackintosh/repo_src/components/09-power-smc-sensors/active/` (sha 791d8101…).
- Boot failure: press F9 and pick OCGOP/OCSAFE (untouched).
