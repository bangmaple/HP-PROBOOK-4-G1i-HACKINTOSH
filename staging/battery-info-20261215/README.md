# battery-info-20261215: SSDT-HPBATS v3.3 (battery model information + adapter watts + charge control)

## v3.3 (12-15 18:xx)
- Adds `\_SB.BAT0.CHGS` (current HP battery-control mode of battery 0) and `\_SB.BAT0.CHGI(on)` (macOS only). SMCBatteryManager
  1.3.10d5 uses them for the AlDente keys BCLM/CH0B/CH0C, and only with boot-arg `-smcbmchg`.
- They use **only HP's own WMI battery-control methods** `EC0.GBTC`/`EC0.SBTC` (= `WMIV.WGBC`/`WSBC`, HP's "Get/SetBatteryControl").
  No raw EC writes.
  - **mode 1** (`INAC=0 INCH=2 IDIS=1 MAXC=0 PSSB=0`) = charge inhibit for battery 0.
  - **mode 0** (`all 0, PSSB=1`) = HP normal.
- **Safety:**
  - CHGI never uses mode 2 (`INAC=1`, AC off / forced discharge).
  - It refuses to change another HP mode (2..5, e.g. set by HP tools on Windows).
  - It only reverts its own mode 1.
  - HP BIOS "Battery Health Manager" works through EC `LMBC`/`CBHM`, not these modes, so it is independent.
- **Offline test** (acpiexec 2016, fake EC): mode 0 → CHGI(1) → mode 1 (INCH 2, IDIS 1, INAC 0, PSSB 0) → CHGI(0) → mode 0 (PSSB 1).
  With a foreign mode 3, CHGI(1) returns 1 and CHGI(0) leaves it alone. On other OSes everything returns 0xFF and nothing is touched. 0 errors.
- **Not yet proven on hardware:** that HP mode 1 really stops charging on this EC. The names INCH = inhibit charge and IDIS = inhibit discharge come from HP's
  WMI method names "SetBatteryControl" and are not documented by HP. Check this with the test in usb/battery-health-20261215/README.

## v3.2 (12-15 17:5x)
- Adds `\_SB.AC.ACWT` (macOS only): the adapter rating in watts from EC `ACPR` (0xF9, 16-bit). This is the value HP's own
  `EC12`/`LACW` power-limit code uses. It returns 0 when the EC is not ready or the value is outside 5..250 W.
- SMCBatteryManager 1.3.10d3 (`usb/battery-health-20261215`) uses it for three things: the real ACID watts, the PDTR clamp, and VD0R/ID0R.
- Without 1.3.10d3 nothing calls it, so it is harmless.
- Everything else is identical to v3.1. acpiexec 2016: 0 errors, 0 exceptions. With fake ACPR=60, macOS gets 0x3C and other OSes get 0.

## v3.1 (after the v3.0 boot, 12-15 16:40)
- v3.0 (sha faffb2c7…) booted fine. The serial became digits only, DeviceName became `RX03056`, and Manufacturer became `333-AC-3F-A`.
- **The EC field mapping is correct.** BDN = SBS DeviceName: `RX03056` = HP RX03 pack, `056` = 56 Wh, and 4839 mAh × 11.6 V ≈ 56 Wh, so it is real.
  BMF = SBS ManufacturerName. HP packs put an HP supplier code (`333-xx-xx-x`) there instead of a name. Windows battery reports
  on HP laptops show the same kind of value. The stream order and reset are fine, because both strings came back whole and consistent.
- v3.1 changes only XSTR. A string is used only if it has ≥ 2 letters, and it is rejected if it contains a dash and has only hex digits, dashes and spaces.
  - `333-AC-3F-A` is rejected, so Manufacturer stays "Hewlett-Packard".
  - `RX03056` passes and stays the Device Name.
  - Pure digits are rejected.
  - Real names pass: `LGC-SDI` (it has non-hex letters), `SMP`, `LiP`.
  - The same rules apply to chemistry (BTY).
- OEM revision is 0x00030001. Everything else is identical to v3.0.


Status: **staged, not installed.** It replaces the installed SSDT-HPBATS v2 (sha 4e3c1bd7…). Only the
.aml file changes. The config.plist entry `SSDT-HPBATS.aml` is already enabled in EFI/OC and EFI/OCXE.

## Where System Information gets each field (VirtualSMC 1.3.9 source, acidanthera/VirtualSMC @ ebea726)
AppleSmartBattery reads SBS commands from SMCBatteryManager's fake SMBus (`SMCSMBusController.cpp` 276-360).
SMCBatteryManager fills these from ACPI `_BIX` (`ACPIBattery.cpp` 44-84) and from `CBIS`/`CBSS` (`ACPIBattery.cpp` 86-160, 205-280,
`Docs/Battery Information Supplement.md`):

| System Information | ioreg (AppleSmartBattery) | SMBus cmd | SMCBatteryManager source |
|---|---|---|---|
| Serial Number | Serial, BatteryData.Serial | AppleHardwareSerial | `_BIX[0x11]` SerialNumber |
| Device Name | DeviceName | DeviceName | `_BIX[0x10]` ModelNumber |
| Manufacturer | Manufacturer | ManufacturerName | `_BIX[0x13]` OEMInformation |
| Pack Lot / PCB Lot / Firmware / Hardware / Cell Rev | ManufacturerData (10 bytes) | ManufacturerData | `CBIS[2..6]` (PackLotCode, PCBLotCode, FirmwareVersion, HardwareVersion, BatteryVersion) |
| (not shown) | (not published on 26.7) | ManufactureDate | `CBIS[1]`, else parsed from the serial string ("YYYY/MM/DD" HP form) |
| (not shown) | – | – | `_BIX[0x12]` BatteryType is read but never used |
| AC Charger ID/Wattage/Family/Serial/Revision | AdapterDetails | SMC key ACID | **hard-coded dummy** in `KeyImplementations.cpp` 11-29 (0xba family, 0x453cbe serial, 0x3c = 60 W) |

## Investigation 12-15 17:xx: can an SSDT read the gas gauge's SBS registers? No.
- **No ACPI SMBus host interface.** The DSDT and all 29 firmware SSDTs have no `ACPI0001`, no `SMBus` OperationRegion, and none of the SMPR/SMST/SMAD/SMCM/SMD0/BCNT
  fields. The standard EC SMBus-HC window (EC 0x18-0x3F) is used by HP for thermal fields (CRZN/TEMP/fans at 0x22-0x3D).
  `SBUS` (0:1F.4) is the PCH SMBus. The battery sits on the EC's private bus, not there.
- **The only candidate is HP's `EC0.ECAB` mailbox** (EC 0x40-0x44: ABDI, ABAD, ABIX, ABDA, ABST). It has no callers in any table.
  - It moves **one data byte** (ABDA is 8-bit, and ABAD bit0 looks like the R/W bit). It cannot do SBS word reads, the ManufacturerAccess
    write-word (0x00 ← 0x0002/0x0003) or block reads (0x23/0x44). So FirmwareVersion/HardwareVersion/ManufacturerData cannot be read through it.
  - The bus id (ABDI) and status semantics are undocumented. Using it would mean blind transactions on the EC's private bus, where the charger IC
    also lives.
  - Writing ManufacturerAccess is normally harmless for read subcommands (0x0001-0x0003 only select what the next read returns). Here it is
    impossible (no word write) and unverifiable, so it was **not attempted**. Nothing was probed on hardware.
- **Result:** Pack Lot Code, PCB Lot Code, Firmware Version, Hardware Revision and Cell Revision stay **0, because no real source exists.** They would need an
  EC firmware interface HP does not expose, or Windows-only HP tools.
- The CBIS-persist SMCBatteryManager fix is staged in `smcbm-cbis-persist/`. It keeps ManufactureDate, and any future CBIS values, across refreshes.

## Root cause of the current display
- `"<serial> 2025/10/29"`: HP's `EC0.GBSS (BSN, BDAT)` builds `_BIX[0x11]` as SBS serial + space + manufacture date (that is
  HP's format, also used in Windows). It does not come from SSDT-HPBATS v2.
- `Device Name "Primary"`, `Manufacturer "Hewlett-Packard"`: HP's `_BIX` returns fixed strings from `\_SB.NBTE`. Only
  capacities, voltage, cycle count and serial are refreshed from the EC.
- Lot codes / firmware / hardware / cell revision 0: nothing supplies them. HP's EC map has no such fields. ACPI has no
  battery SMBus access (`ManufacturerAccess`/`ManufacturerData` are not exposed).
- Adapter: SMCBatteryManager has no ACPI path for adapter details. ACPI `ACPI0003` gives only `_PSR` (on/off). The
  `D?PT`/`AC-W` keys are `#if 0` in `SMCBatteryManager.cpp`. "Wattage 60" is the dummy value. It matches your 60 W charger by coincidence.

## What v3 does (Darwin-gated, v2 kept unchanged)
HP's `BAT0._BIX` is `Return (BTIX (Zero))`. In the AML (DSDT bytes `A4 42 54 49 58 00`) the call uses a bare NameSeg, so ACPI
search rules find `\_SB.BAT0.BTIX` before `\_SB.BTIX`. v3 adds `\_SB.BAT0.BTIX`, which does three things:
- On other OSes it returns `\_SB.BTIX (Arg0)` unchanged.
- On macOS it returns a copy of HP's package. HP's NBTE is never modified.
- BAT1 keeps calling `\_SB.BTIX` directly.

There is no DSDT edit and no OC rename. (An OC rename would not work anyway, because OC applies patches before the custom DSDT.aml replaces the firmware one.)

| Field | v3 value | Source | Real / placeholder |
|---|---|---|---|
| Serial Number | HP's serial string cut at the first space ("NNNNN") | EC `BSN` via HP GBSS | **real** |
| Device Name | EC `BDN` stream (7 B, SBS DeviceName), trimmed | EC 0x93 (HP WMI GDNM) | **real**: `RX03056` on this unit (else HP's "Primary") |
| Manufacturer | EC `BMF` stream (≤16 B, SBS ManufacturerName) if name-like | EC 0xCD (HP WMI GBMF) | this unit: HP supplier code `333-AC-3F-A` → rejected → "Hewlett-Packard" (HP's fixed string) |
| BatteryType (`_BIX[0x12]`) | EC `BTY` stream (4 B, SBS DeviceChemistry) | EC 0xD1 (HP WMI GDCH) | real, but not displayed by macOS |
| ManufactureDate (CBIS) | EC `BDAT` | v2 | real |
| Temperature (CBSS, TB0T/TB1T) | EC `CBT` | v2 | real |
| Pack/PCB Lot, FW, HW, Cell Rev | 0 (not reported, CBIS bits 2-6 off) | none | **blank**: the EC does not have them and Apple does not need non-zero values (real Macs often show 0 lot codes) |
| Adapter Name/Manufacturer/HW/FW/Model | not present | none | **blank**: not reachable from ACPI (see below) |

The EC strings are read once, after `_REG` (`ECRG`), under HP's `ECMX` with `BSEL = 0`. They are read in HP's own GBTI order
(BMF, CTLB, BDN, BTY). CTLB is the HP CT label, a unique identifier. It is read only to keep that order and is thrown away (never stored,
returned or logged). Every field used is 8-bit, so nothing depends on ECEnabler. A value is used only if every byte before the
NUL is 0x20..0x7E, it has ≥ 2 letters, and it is not a dash-separated hex code. Otherwise HP's fixed string stays.

## Proven vs speculative
- **Proven offline.**
  - iasl **20160930** (built from source, `~/hackintosh/src/battery-info/acpica-2016`): 0 errors, 0 warnings. The build is reproducible: two builds were byte-identical (sha in SHA256SUMS).
  - acpiexec 20160930 ran with the live EFI/OC set: DSDT.aml with E1/E2, 29 firmware SSDTs with C2 ssdt10, every enabled EFI SSDT, and v3 in place of v2. Result: **0 errors, 0 exceptions** in both Darwin and non-Darwin mode.
  - With fake EC values, Darwin `_BIX` gives `"12345"` (HP's own `_SB.BTIX` gives `"12345 2025/10/29"`, which reproduces the bug) and the EC strings replace Primary/LIon/HP. Non-Darwin output is byte-for-byte HP's.
  - BAT1 is unchanged, CBIS and CBSS are the same as v2, and XSTR rejects garbage, control characters, 0xFF and single characters. See `tests/acpiexec-result.txt` and rerun with `bash tests/run_acpiexec.sh`.
- **Proven.** ocvalidate 1.0.8 reports no issues on temp copies of the EFI/OC and EFI/OCXE configs. The configs need no change.
- **Proven on hardware (v3.0, 16:40 boot).** BDN = `RX03056`, BMF = `333-AC-3F-A`, and the serial is digits only.
- **Not yet seen.** The BTY chemistry value. macOS does not display it.
- **Known trade-off (upstream SMCBatteryManager 1.3.9 behaviour).** CBIS is applied only on the first `_BIX` read (`supplementConfig < 0`).
  - Each later static refresh (plug/unplug, battery full) builds a fresh BatteryInfo, so the CBIS ManufactureDate drops to 0.
  - The SMBus ManufactureDate then falls back to parsing the serial string. Without the date suffix it becomes 2016-02-29.
  - macOS 26.7 does not publish or display ManufactureDate (not in ioreg today), so nothing visible changes. A real fix needs a SMCBatteryManager patch that keeps the supplement values across refreshes.

## Still blank after v3, and why
- **Pack Lot Code, PCB Lot Code, Firmware Version, Hardware Revision, Cell Revision.** HP's EC exposes no such data. Only the battery's own SBS
  ManufacturerData/ManufacturerAccess has them, and the EC does not pass those through. Made-up numbers would be fake data, so they stay 0.
- **AC Charger Name, Manufacturer, Hardware/Firmware Version, real ID/Family/Serial.** SMCBatteryManager hard-codes the ACID key and has
  no ACPI input for it.
  - The data exists in two places, neither usable today. The EC has the negotiated wattage in `ACPR` (EC 0xF9, used by HP's `EC12`/`LACW`). The USB-PD source details sit behind UCSI (`USBC000`/PNP0CA0 in ssdt14).
  - macOS has no UCSI driver, and an SSDT cannot feed SMC keys. Showing them would need a SMCBatteryManager change, a kext project and not an SSDT.
- **Charging "No"** at ~98 % is HP's charge control (BIOS Battery Health Manager), not a missing field.

## Install (user, one change per boot)
```
cd ~/hackintosh/usb/battery-info-20261215
bash apply.sh --dry-run      # shows what it would do
bash apply.sh                # backs up ACPI/SSDT-HPBATS.aml + config.plist of OC and OCXE to ~/hackintosh/backups/battery-info-<ts>/
```
Reboot, then run `zsh verify.sh`. It is read-only and prints only the shape of the serial. Expected results:
- Serial shape `99999`, with no date.
- DeviceName/Manufacturer either the EC values or, if the EC data was invalid, the old Primary/Hewlett-Packard.
- Temperature still real, with TB0T present.
- The ACPI error/exception count no higher than the previous boot (5 lines on 12-15 16:2x).

## Rollback
- `bash rollback.sh` copies v2 back to both profiles (sha-pinned).
- `bash rollback.sh ~/hackintosh/backups/battery-info-<ts>` restores exactly what apply.sh saved.
- To remove the SSDT completely, set its ACPI→Add entry to Enabled=false.
- If macOS does not boot, press F9 and pick OCGOP/OCSAFE (not touched).

## Files
- `SSDT-HPBATS.dsl` / `.aml`: v3 source and binary (source copy in `~/hackintosh/src/battery-info/hpbats-v3/`).
- `tests/SSDT-TEST-BATSET.dsl`: helper for the emulator only, with fake EC values. **Never put it in an EFI.**
- `tests/run_acpiexec.sh`, `tests/acpiexec-result.txt`: the offline tests.
- `apply.sh`, `rollback.sh`, `verify.sh`, `SHA256SUMS`.
