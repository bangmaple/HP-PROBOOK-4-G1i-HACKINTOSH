# battery-sensors: SSDT-HPBATS v2 (real battery temperature + manufacture date)

Status: **staged, not installed.** v1 was staged 12-14 in `usb/hp-battery/` (never enabled); this is v2 with sanity guards.

## Gap
- macOS shows a fixed battery temperature (`AppleSmartBattery Temperature = 2931` = 20.0 C, VirtualSMC default) and
  no `TB0T/TB1T/TB2T` SMC keys (checked with tools/smc/smckeys 2026-12-15). Battery health/charge/cycles already work.

## What it does
- Adds `\_SB.BAT0.CBIS` / `CBSS`, the VirtualSMC "battery information supplement" methods SMCBatteryManager polls.
  - CBSS[0] Temperature = EC `CBT` (0xE0, deci-Kelvin). Proven from HP's own DSDT: the BIX builder converts it with
    `(CBT - 0x0AAC) / 10` = degC; AppleSmartBattery uses deci-Kelvin too, so it is passed through.
  - CBIS[1] ManufactureDate = EC `BDAT` (0xCB, SBS date, the field HP's `_BIF` serial string is built from).
  - Values outside -20..+96.8 C, or a date of 0/0xFFFF, return 0xFFFFFFFF ("not available") instead of nonsense.
- Darwin-gated (`_OSI("Darwin")`), only after `_REG` (ECRG), under HP's EC mutex ECMX, `BSEL = 0` like HP's methods.
  Reads go through AppleACPIEC (+ ECEnabler for the 16-bit fields), so they are locked properly.

## Proven vs speculative
- Proven offline: iasl 20200925 (MaciASL 1.6.5) 0 errors/warnings, reproducible (v1 rebuilt byte-identical, sha 3b4658a8…).
  acpiexec **20160930** (macOS's ACPICA) with the full EFI/OC table set + firmware SSDTs: 0 errors / 0 exceptions;
  Darwin: EC zeroed -> FFFFFFFF (guard), CBT 0x0BA0 -> 0x0BA0, BDAT 0x5B5D -> 0x5B5D; non-Darwin: all FFFFFFFF.
  See `tests/acpiexec-result.txt`, rerun `bash tests/run_acpiexec.sh`. `tests/SSDT-TEST-BATSET.dsl` is emulator-only.
- ocvalidate 1.0.8: clean on temp copies of EFI/OC and EFI/OCXE (enable and disable).
- Speculative: that the real EC keeps a valid value in CBT on this unit (HP's own code relies on it) and that
  SMCBatteryManager 1.3.9 publishes TB*T from it (documented VirtualSMC behaviour, not seen on this machine yet).

## Install (user; one change per boot)
```
cd ~/hackintosh/usb/compat-audit-20261215
for P in OC OCXE; do cp /Volumes/OCBOOT/EFI/$P/config.plist ~/hackintosh/backups/config-$P-prehpbats-$(date +%Y%m%d-%H%M%S).plist
  cp battery-sensors/SSDT-HPBATS.aml /Volumes/OCBOOT/EFI/$P/ACPI/
  python3 -I apply_config.py /Volumes/OCBOOT/EFI/$P/config.plist /Volumes/OCBOOT/EFI/$P/config.plist battery --i-am-the-user
  ~/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate /Volumes/OCBOOT/EFI/$P/config.plist | tail -1; done
```
Reboot, then `zsh battery-sensors/verify.sh`: Temperature not 2931 and plausible (25-45 C), TB0T present, ACPI
error/exception line count unchanged versus the pre-install boot (12 on 2026-12-15).

## Rollback
`python3 -I apply_config.py <cfg> <cfg> battery --off --i-am-the-user` on both profiles (sets Enabled=false), or restore
the backup plist; delete `ACPI/SSDT-HPBATS.aml`. If boot fails: F9 -> OCGOP/OCSAFE (untouched).
