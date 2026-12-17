# acpi-split-20261216: firmware DSDT + OpenCore patches + Darwin-gated SSDTs (staged, NOT installed)

HP ProBook 4 G1i 14, BIOS DSDT `HPQOEM 8DEA` (359504 bytes), OpenCore 1.0.8, macOS 26.7.3.
Nothing was written to `/Volumes/OCBOOT`. Built in `~/hackintosh/src/acpi-split`; tested offline only.
Full analysis: `~/hackintosh/reports/DSDT to SSDT split.md`.

## Short version

* **Today** EFI/OC and EFI/OCXE replace the firmware DSDT with `ACPI/DSDT.aml` (a83b70e4). That is the
  firmware DSDT with byte edits from `scripts/patch_dsdt.py` + `acpi-errfix` E1/E2 + `acpi-pciroot` E3.
  Two **global** OC patches (`_OSI→XOSI`, `CNVW _STA→Ones`, no table filter) also apply to every
  firmware table. OpenCore applies all of it to **every OS it boots, Windows included**.
* **New**: no DSDT.aml. The firmware's own DSDT is loaded. **26 OpenCore ACPI->Patch entries** are pinned
  to `TableSignature DSDT` + `OemTableId 8DEA`, with exact match counts. Two new SSDTs (`SSDT-RTCFIX`,
  `SSDT-CNVWSTA`) and `SSDT-GPEMLC` v2 replace the renamed methods. Every macOS-only behaviour is behind
  `If (_OSI ("Darwin"))`, and every other OS gets the firmware method.
* **Offline result**:
  * macOS model (ACPICA 20160930 + Apple emulation): 0 errors / 0 exceptions / 0 warnings, as today.
    Namespace and method results are identical to today's setup, except that AWAC returns to its
    firmware path. It is hidden on macOS either way.
  * Windows model (ACPICA 20260930): every firmware object, integer value and tested method result
    is identical to the untouched firmware. The only exception is the RTD3 objects of the two
    absent ports RP01/RP06, which the existing acpi-opt C2 patch has removed since 12-15.
* **Windows**: OpenCore cannot skip ACPI for one OS. The only way to give Windows 100 % firmware ACPI
  is to boot Windows from the firmware menu (F9 → Windows Boot Manager), not from the OpenCore picker.
  Details below.

## What was in DSDT.aml and where it went

| # | Edit inside DSDT.aml a83b70e4 | Why | Now | Other OSes see |
|---|---|---|---|---|
| A | 34 module-level `If (PCHS != 4 / PCHA == 0 / PU2C / PU3C …)` → same-length `Scope` | ACPICA 2016 (macOS) defers module-level `If` bodies, so a later load-time `Scope()` into XHCI/HDAS/… fails and macOS **drops the whole DSDT** (reproduced: 48 errors, "17 table load failures") | 18 OC patches, bytes copied from a83b70e4. 6 unique sites; 12 USB sites use `Count 2` because the PC00 copy and its PC02 twin are byte-identical over ~1.5 KB. The twin is inside `If (PCHA != Zero)`, which is dead code here | identical: the predicates are constant-true on this hardware, so `If` and `Scope` create the same objects |
| A' | AWAC `Else { Scope (_SB.PC00) }` retargeted to `PC00.LPCB` | ACPICA 2016 merges adjacent module-level blocks, so this root-level Else ran as `\_SB._SB.PC00` (AE_NOT_FOUND) | **corrected** OC patch: Else → `Scope (\_SB.PC00)` (absolute, same length) | identical to firmware. **The old retarget breaks AWAC on Windows**: it resolves `\PC00.LPCB`, AE_NOT_FOUND, and AWAC is lost (reproduced) |
| B | `_OSI → XOSI` x26, baked in, plus the global config patch | the I2C touchpad/touchscreen `_CRS` depends on the Windows version | OC patch, DSDT only (all 26 sites are inside methods) + SSDT-XOSI (unchanged) | `XOSI(x)` = `_OSI(x)` |
| C | `CNVW.WRST._STA` `Return (One)` → `Return (Ones)`, baked in, plus a global config patch (Honor legacy) | "Enable CNVi" (legacy) | rename `_STA → XSTA` (Count 2: PC00 + dead twin) + **SSDT-CNVWSTA**: Ones on Darwin, else `XSTA ()` | firmware `One` (was `Ones`) |
| D | RTC `_CRS` IO(0x70) length 8 → 2 | HP POST error 005 (RTC power loss) | rename RTC `Name (_CRS) → XCRS` + **SSDT-RTCFIX**: length 2 on Darwin, else `XCRS` | firmware length 8 (was 2) |
| E1 | ECRI: `ITLB/PRIT → XTLB/XPRI` | EC0._REG 16-bit EC read before ECEnabler | OC patch, **TableLength pinned** (SSDT-ECREG hardcodes EC offset 0x8D) + SSDT-ECREG (unchanged, Darwin-gated) | `ITLB ()` / `PRIT ()` |
| E2 | `\_GPE` GP1E If → Scope, `_LC7/_LA7 → XLC7/XLA7` | 2 cosmetic warnings | 2 OC patches + **SSDT-GPEMLC v2**, which creates `_LC7/_LA7` only if the rename applied | the same GPE handlers (1:1 replacement; intentionally not Darwin-gated) |
| E3 | CNVW `If (CRFP == 1) { If (CWFC == 1)` → Scope | cosmetic "PciConfig PC00" exception | 1 OC patch | identical while CNVi is enabled in BIOS |

Unchanged and still applied to every OS: acpi-opt **C2** (2 PLT_RTD3 patches) and **APIC.aml** (MADT x2APIC→xAPIC)
with ACPI->Delete of the firmware APIC. Neither can be Darwin-gated. See "Windows".

**SSDT gating audit (all 19 EFI SSDTs; files unchanged except GPEMLC):** XOSI, ECREG, HPBATS, HPBATFULL, HPFNKEYS,
LPSSD3, DEEPIDLE, RTCAWAC and HPECWAKE gate every effect inside their methods with `_OSI ("Darwin")`.
EC, USBX, PNLF, ALS0, PLUG-ALT, PC02-OFF, SBUS, MCHC and LIDWAKE create devices that return `_STA` 0 off
Darwin. GPEMLC is a 1:1 replacement. No SSDT changes behaviour off macOS (Windows model: `pristine+ssdts`
= firmware + 239 inert objects, 0 values or results changed).

## Windows

* **OpenCore 1.0.x applies ACPI to every OS it boots.** The docs say "ACPI changes apply globally (to every operating
  system)", and the order is Delete → Patch → Add (`OpenCoreAcpi.c` 1.0.8, lines 227-252, checked locally).
  The unofficial fork "OpenCore_NO_ACPI" (`EnableForAll`) is not recommended.
* **After this change**, Windows booted *through OpenCore* sees:
  * semantically neutral DSDT patches;
  * inert SSDTs;
  * C2 (RTD3 objects of two non-existent ports);
  * the replaced MADT.
* **Recommended: boot Windows from the firmware** (F9 → "Windows Boot Manager", or keep it first in the BIOS boot
  order and reach OpenCore with F9). Then Windows gets untouched firmware ACPI.
* **Optional: hide Windows in the OpenCore picker** so it can't be started there by accident. Put a file
  `.contentVisibility` containing `Disabled` next to `bootmgfw.efi` (`EFI/Microsoft/Boot/` on the Windows ESP).
  You do this yourself; I have not tested it.

## Install (one profile per boot, OCXE first)

```
cd ~/hackintosh/usb/acpi-split-20261216
bash install.sh --dry-run          # all checks + ocvalidate on a temp copy; writes nothing
bash install.sh                    # EFI/OCXE: backup -> copy 3 SSDTs, remove ACPI/DSDT.aml, new config -> ocvalidate
# reboot: F9 -> "OpenCore XeGfx (HP)" (EFI/OCXE)
bash verify-boot.sh                # OC log: 26 patches replaced as tested, no "Replaced DSDT"; kernel log; devices
# after a normal day (sleep/wake, AC unplug/replug, Wi-Fi, touchpad, battery):
bash install.sh OC                 # the default profile (refused until OCXE is in the new state)
```

* `install.sh` checks, before writing anything:
  * SHA256SUMS;
  * the newest OpenCore log (firmware DSDT must be 359504 bytes);
  * the exact pre-install files (DSDT.aml a83b70e4, SSDT-ECREG/XOSI/GPEMLC v1);
  * the config ACPI state.
* It then builds the new config from the **live** config (only the ACPI section changes; all other sections are
  verified unchanged), runs ocvalidate, and compares the result with `patches/acpi-section-<profile>.plist`.
* Backup: `~/hackintosh/backups/acpi-split-<profile>-<ts>/`. If a write step fails, it restores itself (tested).
* OCSAFE / OCGOP are never touched (they still inject the old e5eca497 DSDT.aml). No sudo.

**Expected after the OCXE boot**:
* OC log: every acpi-split patch "replaced" 1, 2 or 26 as tested; no "Replaced DSDT"; final "Refreshed DSDT checksum to 9B".
* Kernel log:
  * no new ACPI messages;
  * tables HPHACK RTCFIX / CNVWSTA / GPEMLC (rev 00002000) loaded;
  * "Executed 135 blocks" (132 today);
  * "RTC: Only single RAM bank" still present.
* Devices: Wi-Fi en1, 2 I2C HID, 11 USB ports, battery, HPECWake r 0x0, AWAC absent.

Pre-existing and not related to this change: this morning's boot (13:08) logs 11 unique battery/AC errors (`BAT0._BST/_BIX`,
`AC.ACWT`, `EC0._Q09`, EmbeddedControl handler AE_BAD_PARAMETER) about 0.15 s after ACPI init. They are 16-bit EC reads
before ECEnabler is live, from methods this change does not touch. verify-boot.sh lists them separately.

## Rollback

```
bash rollback.sh ~/hackintosh/backups/acpi-split-OCXE-<ts>            # surgical: ACPI section + 4 files only
bash rollback.sh ~/hackintosh/backups/acpi-split-OCXE-<ts> --exact    # verbatim config.plist + ACPI files
```

* If macOS does not boot on OCXE: F9 → "OpenCore (HP macOS)" (EFI/OC is untouched until step 4) → run rollback.sh.
* If both are broken: use OCSAFE / OCGOP.
* Tested on a scratch EFI copy:
  * surgical rollback gives a semantically identical config and byte-identical ACPI files;
  * `--exact` gives a byte-identical config.plist.

## BIOS updates

* There is no DSDT.aml to go stale. The live firmware DSDT is always loaded.
  * That includes its 25 runtime memory addresses (GNVS at 0x61E28000, HP SMI/WMI buffers), which a static
    DSDT.aml freezes.
* Every patch fails safe: if its bytes are not found, OpenCore skips it silently, and the SSDTs check
  `CondRefOf (X…)` before defining anything.
  * Proven offline: all renames missing → only the 7 old cosmetic messages, no duplicate-object errors.
  * Simulated length change → only E1 drops out (4 cosmetic EC messages).
* **The structural A patches are needed for macOS to boot at all.** If a BIOS update changes those blocks,
  macOS on that profile loses its DSDT.
* Before trusting a new BIOS, dump its DSDT (Windows: `tools\acpidump.exe -b -n DSDT`) and run
  `python3 -I tools/check_bios.py dsdt dsdt.dat`. It prints, per patch, OK/NO and the impact.
* After a boot, verify-boot.sh runs `check_bios.py oclog` on the OpenCore log.

## Verification (offline; `verify/verification.log`, reproduce with `bash tests/verify_offline.sh` from `~/hackintosh/src/acpi-split`)

* **Patches**:
  * every Find matches exactly its Count;
  * no two windows overlap;
  * no `_OSI` inside another window;
  * the OC emulation (Delete → Patch semantics, per-table Count/Skip, checksum refresh) turns the firmware
    DSDT into d63ea3a1;
  * the result differs from a83b70e4 only at AWAC (corrected), RTC/WRST (now renames) and the checksum.
* **The staged config's Patch list, applied to all 30 dumped firmware tables**:
  * DSDT: 64 replacements, = the tested DSDT;
  * PLT_RTD3: 2 replacements, = the acpi-opt C2 reference;
  * nothing else touched.
* **SSDTs**:
  * 0 errors / 0 warnings with iasl 20160930, 20200925 and 20260930;
  * the shipped AML is the iasl 20160930 output, the same compiler as the other project SSDTs.
* **acpiexec**, with the same assumed hardware facts on both sides (PCHS≠4, PCHA=0, PU2C=10, PU3C=2,
  CRFP=CWFC=1, GP1E=1, RD3S=1 on RP01/RP06):
  * macOS model, today vs new: 0/0/0 both. Calibration: today's set executes 131 module-level blocks vs 132
    on the real boot; the gap fits the 2 firmware SSDTs missing from the dump.
  * Windows model:
    * firmware vs new: 0 objects lost apart from C2's 50 RP01/RP06 RTD3 objects; 0 integer values changed;
    * RTC `_CRS`, WRST `_STA`, AWAC `_STA`, OSYS, touchpad `_CRS`, ECRG, USB `_ADR`, `_LC7/_LA7`, `BAT0._STA`
      and LB1/LB2 are all identical.
  * macOS model: RTC `_CRS` length 2, WRST `_STA` Ones, AWAC `_STA` 0, XOSI("Windows 2017") true and
    ("Windows 2022") false, as today.
  * E1: XTLB on macOS = firmware ITLB for BFC 0x0FA0 / 0x1234 / 0x2B5C (LB1/LB2 40/20, 47/24, 111/56).
* **ocvalidate (OpenCore 1.0.8)**: "No issues found" on both profiles, before and after (temp copies) and on the redacted review copies.
* **OpenCore Base is deliberately not used.** `ACPIe` (OpenCore's AML parser, which Base uses) fails on this DSDT for
  ECRI, RTC, CNVW and `\_GPE`, so Base-scoped patches would silently skip.

**Proven** (offline): everything above. **Not proven**:
* a real boot;
* Windows' own AML interpreter (modelled with ACPICA 20260930);
* the two firmware SSDTs the 12-13 dump lacks (TxtSsdt 302 B, CAPAHWID 75 B);
* the real NVS values (assumed as above).

**Evidence the BIOS is unchanged**: the live OC log shows DSDT 359504 bytes and checksum refreshes F2 → F6, exactly
what the dumped DSDT predicts for the current 26 + 2 global replacements.

## Risks

* **First hardware boot**: medium-low. macOS ACPI behaviour is modelled with the project's ACPICA 2016 build, which
  reproduced every earlier boot-log error byte for byte. Recovery is the untouched OC profile.
* **AWAC path** moves back to the firmware path `\_SB.PC00.AWAC` on macOS. It is still hidden (`_STA` 0, STAS=1).
* **E3 / CNVW**: if WLAN is disabled in BIOS (CRFP/CWFC = 0), CNVW still exists, on every OS that OC boots.
* **`_OSI→XOSI` remains** (needed for the touchpad). It is safe on Windows only because SSDT-XOSI passes
  `_OSI (Arg0)` through. Never ship the rename without SSDT-XOSI.
* `scripts/make_dsdt.sh` / `patch_dsdt.py` still build a full DSDT.aml. Don't use them for OC/OCXE any more;
  `tools/make_split.py` + `check_bios.py` replace them.
* OCSAFE / OCGOP still carry the old full DSDT.aml (pre-E1/E2/E3). Migrate them only after OC is proven.

## Files

| file | sha256 (first 16) | what |
|---|---|---|
| ssdt/SSDT-RTCFIX.aml / .dsl | c470e01e46be93f3 | RTC `_CRS` length 2 on Darwin |
| ssdt/SSDT-CNVWSTA.aml / .dsl | 4709119e145ea881 | WRST `_STA` Ones on Darwin |
| ssdt/SSDT-GPEMLC.aml / .dsl | f882358f9a630c67 | v2, guarded `_LC7/_LA7` |
| patches/acpi-patch-DSDT.plist, patches.json | | the 26 DSDT patches (hex + rationale per patch) |
| patches/acpi-section-OC/OCXE.plist | | the complete new ACPI section (identical for both profiles) |
| patches/DSDT-ocpatched.aml | d63ea3a1be2fd1f7 | firmware DSDT after the emulated OC patches (tests only; never install) |
| config/config-*.acpi-split.REVIEW.plist | | full configs with PlatformInfo emptied, **review only** (install.sh rebuilds from the live config) |
| install.sh, rollback.sh, verify-boot.sh | | see above |
| tools/ | | make_split.py (generator), ocpatch.py (OC emulation), apply_acpi_split.py, check_bios.py, dsdt_paths.py |
| tests/, verify/ | | test harness, verification.log, namespace/eval comparisons, gzip'd acpiexec logs |

Sources:
* OpenCore 1.0.8 Configuration.tex and OpenCoreAcpi.c / OcAcpiLib.c (acidanthera/OpenCorePkg tag 1.0.8);
* Dortania Getting-Started-With-ACPI (SSDT-XOSI);
* OC-Little-Translated (ACPI renames, OpenCore_NO_ACPI);
* ACPICA changes.txt (20151218, 20180209);
* insanelymac topic 361635 (Windows ACPI error via OC vs firmware menu).
