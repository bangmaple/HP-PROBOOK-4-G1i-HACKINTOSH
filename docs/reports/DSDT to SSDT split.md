# DSDT to SSDT split: HP ProBook 4 G1i (BIOS DSDT 8DEA), 2026-12-16

Nothing was installed. I worked read-only on `/Volumes/OCBOOT` and built only into `~/hackintosh/src/acpi-split` and the staging kit `~/hackintosh/usb/acpi-split-20261216`. Install, verify and rollback steps are in that kit's README.

## Short answer

* **What the full DSDT.aml really contains.** The DSDT.aml in EFI/OC and EFI/OCXE (a83b70e4) is the firmware DSDT (ab3958df) with 67 changed regions. They come from 8 edit groups:
  * 34 module-level `If`s rewritten as `Scope`;
  * an AWAC retarget;
  * `_OSI→XOSI` ×26;
  * CNVW PowerResource `_STA` One→Ones ×2;
  * RTC `_CRS` length 8→2;
  * acpi-errfix E1 and E2;
  * acpi-pciroot E3.
  * Two config patches without any table filter (`_OSI→XOSI`, `CNVW _STA→Ones`) also run on every firmware table.
* **Why that conflicts with Windows.** OpenCore applies all of this to every OS it boots. In a Windows-like interpreter (ACPICA 20260930, inline module-level code), today's setup gives Windows:
  * **no AWAC device at all**: the retarget resolves to `\PC00.LPCB`, AE_NOT_FOUND;
  * an RTC with 2 ports instead of 8;
  * the WRST power resource returning Ones instead of One;
  * no RTD3 objects for RP01/RP06 (acpi-opt C2);
  * a rebuilt MADT.
* **The new design.** The firmware's own DSDT is always used. 26 OpenCore ACPI->Patch entries are scoped to `TableSignature DSDT` + `OemTableId 8DEA` with exact counts, plus Darwin-gated SSDTs (2 new, 1 updated). In the Windows model, every firmware object, value and tested method result is then identical to untouched firmware, except C2's RP01/RP06 objects. In the macOS model, behaviour is identical to today: 0 ACPI errors/exceptions/warnings, the same namespace apart from the AWAC path, and the same method results.
* **What it means for Windows.** OpenCore has no per-OS ACPI switch. The only way Windows gets 100 % firmware ACPI, including the MADT, is to boot it from the firmware menu (F9 → Windows Boot Manager) instead of the OpenCore picker.

## 1. Inventory (read-only)

* **EFI/OC and EFI/OCXE: identical ACPI sections**:
  * Add: DSDT.aml, APIC.aml and 19 SSDTs, of which 16 are enabled.
  * Delete: firmware APIC.
  * Patch: 2 global legacy patches + 2 C2 patches on PLT_RTD3 (pinned to OemTableId + length).
  * Quirks: defaults.
* **EFI/OCSAFE and EFI/OCGOP** carry an older full DSDT.aml (e5eca497, before E1/E2/E3). I left them alone.
* **Firmware dump**: `acpi-dump/dsdt.dat` + 29 SSDTs (Windows acpidump, 12-13).
  * The live firmware lists 31 SSDTs. The dump lacks `TxtSsdt` (302 B) and `CAPAHWID` (75 B).
  * The BIOS is unchanged since the dump: the live OpenCore log shows DSDT 359504 bytes, and the checksum refreshes go F2 → F6. That is exactly what the dumped DSDT predicts for the 26 `_OSI` and 2 CNVW replacements.
  * The old global patches only ever hit the DSDT ("replaced 26", "replaced 2"; 0 in every SSDT).
* **History of the patched DSDT**:
  * `scripts/patch_dsdt.py`: If→Scope, AWAC, baked `_OSI`/CNVW renames, RTC.
  * `usb/acpi-errfix-20261215/tools/dsdt_errfix.py`: E1 and E2.
  * `usb/acpi-pciroot-20261215`: E3.
  * HP-NOTES 12-14 "Boot fix", 12-15 lines 736/773/775.

## 2. Every change, why it was made, and where it goes now

| group | firmware code | reason (HP-NOTES) | new implementation |
|---|---|---|---|
| A (load) | 34 constant-true module-level `If (PCHS != 4)`, `(PCHA == 0)`, `CondRefOf/n <= PU2C/PU3C` | ACPICA 20160930 in AppleACPIPlatform defers module-level `If` bodies. A load-time `Scope(_SB.PC00.HDAS)` into an object created there fails, and the whole DSDT is discarded. Reproduced: firmware DSDT alone gives 48 errors and "17 table load failures" | 18 same-length OC patches with the proven bytes. The 14 PC02 USB sites are dead code (`If (PCHA != Zero)`, PCHA = 0) but byte-identical to the PC00 ones, so 12 patches use Count 2 |
| A' AWAC | root `If (PCHS == 4) {…} Else { Scope (_SB.PC00) { Device (AWAC) } }` | ACPICA 2016 links adjacent module-level blocks by AML adjacency (`AcpiPsLinkModuleCode`). This root Else runs in the preceding `Scope(_SB)` group, so the relative `_SB.PC00` resolves to `\_SB._SB.PC00` | **Corrected.** Else → `Scope (\_SB.PC00)` with an absolute path, same length (`10 43 3C 5C 2E _SB_ PC00 A3 A3`). Firmware location on every OS. The old `PC00.LPCB` retarget only worked on macOS |
| B | `_OSI` ×26 (GTOS, PC00._INI, PAGD._STA; all inside methods) | touchpad/touchscreen `_CRS` and OSYS by Windows version | OC patch, DSDT only, Count 0 + SSDT-XOSI (unchanged; returns `_OSI (Arg0)` off Darwin) |
| C | `PowerResource (WRST)._STA` in CNVW | Honor legacy "Enable CNVi" | `_STA→XSTA` + SSDT-CNVWSTA (Ones on Darwin, `XSTA ()` otherwise). Probably a no-op on macOS too; kept for fidelity |
| D | RTC `Name (_CRS)` IO 0x70 length 8 | POST error 005 | `_CRS→XCRS` + SSDT-RTCFIX (length 2 on Darwin, `XCRS` otherwise) |
| E1 | ECRI → ITLB/PRIT | EC0._REG 16-bit read before ECEnabler | OC patch pinned to TableLength + SSDT-ECREG (unchanged) |
| E2 | `\_GPE` GP1E module code → `_LC7/_LA7` | 2 cosmetic warnings | 2 OC patches + SSDT-GPEMLC v2 (only creates methods whose rename applied) |
| E3 | CNVW `If (CRFP == 1) / If (CWFC == 1)` | cosmetic PciConfig PC00 exception | 1 OC patch |

**Design rules applied:**
* **Renames:** method and name renames with a replacement that calls the original off Darwin.
* **Guards:** every replacement is defined inside `If (CondRefOf (<renamed original>))`. If OpenCore did not apply a rename, the SSDT defines nothing.
* **Same-length structural patches:** no PkgLength changes.
* **No `Base`:** OpenCore's own parser (`ACPIe`, the code behind Base) fails on this DSDT for ECRI, RTC, CNVW and `\_GPE` ("ACPI table is incorrect or not supported by parser"). Base-scoped patches would silently not apply. Precision comes from TableSignature + OemTableId + a unique (or exactly-twin) Find + Count.
* **Length pin only where needed:** only E1 is pinned to TableLength, because its SSDT hardcodes an EC offset. The structural patches are not pinned, so a BIOS update that leaves those blocks untouched keeps macOS booting.

## 3. Windows

* **OpenCore applies ACPI globally.**
  * The docs say "ACPI changes apply globally (to every operating system) with the following effective order: Delete… Quirks… Patch… Add".
  * The Windows FAQ says modifications are "supposed to be operating system agnostic".
  * Patch runs before Add, so patches never touch added tables. Confirmed in local OC 1.0.8 source, `OpenCoreAcpi.c` lines 227-252.
* **There is no official per-OS ACPI.** The unofficial btwise "OpenCore_NO_ACPI" fork adds `EnableForAll` (builds up to 1.0.9). It is not endorsed by acidanthera, and I don't recommend it.
* **SSDT audit (all 19 SSDTs in EFI/*/ACPI):**
  * Gated inside methods: XOSI, ECREG, HPBATS, HPBATFULL, HPFNKEYS, LPSSD3, DEEPIDLE, RTCAWAC, HPECWAKE.
  * Devices with `_STA` 0 off Darwin: EC, USBX, PNLF, ALS0, PLUG-ALT, PC02-OFF, SBUS, MCHC, LIDWAKE.
  * 1:1 replacement, intentionally ungated: GPEMLC.
  * None needed new gating.
  * Windows model check: firmware + all SSDTs, no patches → 239 added inert objects, 0 firmware values or results changed.
* **What cannot be gated and stays:**
  * APIC.aml + Delete APIC: the MADT is rebuilt x2APIC → xAPIC.
  * C2: PLT_RTD3 `If (RD3S == One) → Ones` for RP01/RP06. These ports don't exist on PCI, but Windows-through-OC loses their RTD3 power-resource objects. Dropping C2 would bring back 4 cosmetic macOS log lines.
* **Recommendation:**
  1. Boot Windows from the firmware: F9 → "Windows Boot Manager", or keep it first in the BIOS order and use F9 for OpenCore. This is the only way to get untouched firmware ACPI, MADT included.
  2. Optionally, put a `.contentVisibility` file containing `Disabled` in `EFI/Microsoft/Boot/` on the Windows ESP. The OpenCore picker then hides Windows, so it can't be booted through OpenCore by accident. The location is inferred from the docs ("next to the bootloader"); untested.
  3. If Windows is still booted through OpenCore, the split already makes the DSDT side equivalent.
  * An OpenShell `setvar BootNext` + `reset` Tools entry is possible in principle. It needs `FullNvramAccess` because of RequestBootVarRouting. It is undocumented in the community and was not staged.

## 4. BIOS updates

* **Firmware addresses stay correct.** The full-replacement approach froze 25 firmware-allocated `SystemMemory` addresses: GNVS at 0x61E28000 and HP's SMI/WMI buffers HPBT/HPSM/…. A BIOS update or a RAM change that moves them would make an old DSDT.aml read and write the wrong memory. Now the live firmware DSDT is always used.
* **Fail-safe, proven offline:**
  * No rename applied → only the 7 pre-errfix cosmetic messages, no duplicate objects.
  * Simulated length change → only E1 drops out (4 cosmetic EC messages).
  * In both cases Windows stays firmware-identical.
* **Not fail-safe for macOS:** the A group. Without it, ACPICA 2016 rejects the firmware DSDT.
  * After a BIOS update, dump the DSDT from Windows (`tools\acpidump.exe -b -n DSDT`) and run `check_bios.py dsdt`. It shows each patch as OK/NO with its impact.
  * If A patches fail, regenerate the patches from the new dump (`tools/make_split.py` is pinned to the 8DEA dump and would need new offsets).
* **Don't use OCSAFE / OCGOP after a BIOS update:** they still inject the old DSDT.

## 5. Verification

Full log: `usb/acpi-split-20261216/verify/verification.log`. Reproduce with `bash tests/verify_offline.sh` in `src/acpi-split`.

* **Generator:**
  * Every Find matches exactly its Count, and windows don't overlap.
  * The emulated OpenCore patching gives DSDT d63ea3a1. It differs from the proven a83b70e4 only at AWAC (corrected), RTC/WRST (renames instead of value edits) and the checksum.
  * The staged config's Patch list, applied to all 30 dumped firmware tables, gives the same DSDT (64 replacements) and the C2 reference PLT_RTD3, and changes nothing else.
* **iasl:** 0 errors and 0 warnings with 20160930, 20200925 and 20260930. I ship the 20160930 AML, like the other project SSDTs.
* **acpiexec models.** Both sides get the same assumed hardware facts. macOS model: ACPICA 20160930 + the project's AppleACPIEC / Apple PCI handler / Darwin emulation, grouped module-level code. Windows model: ACPICA 20260930 built from source.

| set | model | errors/exceptions/warnings | result |
|---|---|---|---|
| today (DSDT.aml) | macOS | 0/0/0, 131 MLC blocks (real boot: 132) | baseline |
| new | macOS | 0/0/0, 134 blocks (expect 135 on hardware) | namespace = today except AWAC at its firmware path; RTC `_CRS` length 2, WRST Ones, OSYS, touchpad `_CRS`, ECRG, USB identical |
| firmware DSDT only | macOS | 48/34/2 | the original failure, so the A patches are needed |
| new, no renames applied | macOS | 3/2/2 | exactly the pre-errfix cosmetic set; guards work |
| simulated BIOS length change | macOS | 3/1/0 | only E1 (pinned) skipped |
| today | Windows | AWAC AE_NOT_FOUND | 75 firmware objects lost (AWAC + C2); RTC 2 ports; WRST Ones |
| new | Windows | 0 (apart from the acpiexec teardown line) | only C2's 50 objects lost; 0 values changed; all tested methods = firmware |

* **E1:** XTLB (macOS 8-bit path) = firmware ITLB for three seeded BFC values.
* **ocvalidate 1.0.8:** "No issues found" on both profiles, before and after.
* **Install/rollback (on a scratch EFI copy):**
  * dry run;
  * install OCXE, with OC refused until OCXE is done;
  * a second install is refused;
  * surgical rollback gives a semantically identical config and identical ACPI files;
  * `--exact` gives a byte-identical config;
  * an injected failure mid-write restores everything byte-identical.

**Not proven:**
* a real boot;
* Windows' own interpreter (modelled with ACPICA 20260930);
* the two firmware SSDTs missing from the dump;
* the real NVS values (PCHS≠4, PCHA=0, PU2C=10, PU3C=2, CRFP=CWFC=1, GP1E=1, RD3S=1 on RP01/RP06 are assumed from earlier notes).

## 6. Other findings

* **Battery/AC errors at boot, before ECEnabler.** This morning's boot (13:08) logs 11 unique ACPI errors (100 lines) about 0.15 s after ACPI init:
  * `BAT0._BST/_BIX`, `\_SB.BTST/BTIX`, the BAT0 shadows from SSDT-HPBATFULL/HPBATS, `AC.ACWT` and `EC0._Q09`;
  * all with "Returned by Handler for [EmbeddedControl]".
  * It is the E1 problem again: 16-bit EC fields read before ECEnabler is live, this time by the battery drivers' first poll.
  * It is not caused or changed by this work. The 12-15 boots were clean, so it probably came with the 12-15/16 battery changes (SMCBatteryManager d5, HPBATS v3.x, HPBATFULL). Worth its own look.
* **`scripts/make_dsdt.sh` / `patch_dsdt.py`** still build a full DSDT.aml. After migration, they should not be used for OC/OCXE.

## Sources
* OpenCore 1.0.8 `Docs/Configuration.tex`, `Library/OcMainLib/OpenCoreAcpi.c`, `Library/OcAcpiLib/OcAcpiLib.c` (github.com/acidanthera/OpenCorePkg, tag 1.0.8; OpenCoreAcpi.c also checked locally in downloads/ocpkg-108-src-hib).
* Dortania Getting-Started-With-ACPI: SSDT-XOSI and `_OSI("Darwin")` gating (github.com/dortania/Getting-Started-With-ACPI).
* Dortania OpenCore-Multiboot, Windows page (dortania.github.io/OpenCore-Multiboot/oc/win.html).
* 5T33Z0/OC-Little-Translated: ACPI renames, advanced patching, OpenCore_NO_ACPI.
* ACPICA `documents/changes.txt`: 20151218 and 20180209, the module-level code execution model.
* insanelymac topic 361635: Windows ACPI error via the OpenCore picker, fine from the firmware menu.
* EDK2 ShellPkg `SETVAR` documentation (UefiShellDebug1CommandsLib.uni).
