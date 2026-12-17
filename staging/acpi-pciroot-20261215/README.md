# E3: "Could not install PciConfig handler for Root Bridge PC00", 2026-12-15 (staged, NOT installed)

HP ProBook 4 G1i (BIOS 8DEA), macOS 26.7.3, AppleACPIPlatform = ACPICA 20160930. Follows acpi-errfix-20261215
(E1 + E2 are installed: EFI/OC and EFI/OCXE DSDT.aml = ed9ea0e8...). The earlier verdict "not fixable from ACPI" was wrong.

## Root cause (proven)

1. **Which call fails.** AppleACPIPlatform was extracted from the BootKC (fileset entry
   com.apple.driver.AppleACPIPlatform, symbols present) and disassembled:
   * `AcpiEvInstallRegionHandlers` installs ACPICA's *default* handlers at `\` (SystemMemory, SystemIO, PCI_Config,
     DataTable); `AcpiEvInstallSpaceHandler`'s default switch still has PCI_Config -> `AcpiExPciConfigSpaceHandler` /
     `AcpiEvPciConfigRegionSetup` (jump table decoded). Nothing Apple-specific.
   * `AcpiEvPciConfigRegionSetup` (stock 2016 code) finds the root bridge above the region (PC00, _HID PNP0A08) and calls
     `AcpiInstallAddressSpaceHandler(PC00, PCI_Config, ACPI_DEFAULT_HANDLER)`, the only caller in the kext.
   * The only AE_BAD_PARAMETER (0x1001) exits reachable from there without another log line: NULL handle, invalid
     handle, or `AcpiEvInstallSpaceHandler`'s node-type gate: `Node->Type` must be Device / Processor / Thermal
     (bitmask 0x3040) or the root.
2. **Why PC00 is not a Device at that moment.** The exception is logged at 15:57:40.668, inside the module-level-code
   phase ("Executed 131 blocks of module-level executable AML code" at 40.685; the `\_GPE` MLC warnings sit in the same
   phase). ACPICA 2016 runs each module-level block by attaching a temporary Method object to the block's parent node
   (`AcpiNsExecModuleCode`: `AcpiNsAttachObject (ParentNode, MethodObj, ACPI_TYPE_METHOD)`), so while the block runs
   the parent's type is **Method (8)**. ACPICA itself knows this (comment in `AcpiEvInitializeRegion`, case ACPI_TYPE_METHOD).
3. **Which block.** DSDT `Scope (_SB.PC00) { If (CRFP == One) { If (CWFC == One) { Device (CNVW) { ...
   OperationRegion (CWAR, SystemMemory, BASE (), 0x0100) ...` (dsl line 19201). The region's address is evaluated while
   the block runs: `BASE -> PC2M -> GPCB -> ^MC.PXBR`, a field of `PC00.MC.HBUS` (PCI_Config). That is the first
   PCI_Config access of the boot, its setup wants to put the default handler on PC00, PC00 is a Method right now ->
   AE_BAD_PARAMETER. CRFP = CWFC = 1 on this machine (CNVi AX211; `CNVW@140003` exists in IOACPIPlane).
   ACPICA then goes on (region context from PC00's _SEG/_BBN = 0/0) and the next PCI_Config setup (THC0, parent
   THC0) installs the handler on PC00 normally. Hence one message (logged twice), no functional effect.
4. **Reproduced offline**, ACPICA 20160930 acpiexec (copy in `~/hackintosh/src/pciroot-errfix/acpica-2016`,
   `tests/acpica-2016-pciroot.patch`): `-em` (grouped module-level code, as Apple), `AE_APPLE_PCIDEF=1` (keep the
   default PCI_Config handler at `\`), `-fi` with CRFP=1/CWFC=1:
   `PCIROOT-TRACE: region [HBUS] parent [MC__] root [PC00] root type 8` followed by the exact boot message
   (`evrgnini-347` = 340 + the 7 trace lines). With CRFP=0 (acpiexec's NVS default) THC0 comes first and nothing is
   printed, which is why the earlier analysis did not see it.

Real Macs: their DSDTs are Apple-written and carry little module-level code; this message on a Mac needs a
module-level block directly in a PCI root bridge scope that touches PCI_Config. No public MacBookPro16,2 DSDT was
found to check that (only a hackintosh forum report of the same line, which also appeared under Linux there).

## Fix E3 (DSDT.aml byte edit, same length, no SSDT)

`tools/dsdt_errfix.py --fix E3` (this dir's copy of the acpi-errfix tool: E1/E2 unchanged, E3 added):
both `If (CRFP == One)` and `If (CWFC == One)` of the **PC00** CNVW block become `Scope (^PC00) { Noop ...`
(the If->Scope pattern patch_dsdt.py ships at 34 sites, same PkgLength; `^PC00` from `\_SB.PC00` is `\_SB.PC00`).
CNVW is then declared at table load, CWAR's address is evaluated during object initialization after the
module-level phase, when PC00 is a Device. The PC02 copy (disabled second root bridge) is untouched. Disassembly
diff: `dsdt/DSDT-E3.dsl.diff` (2 Ifs -> Scope + 2 Noop, nothing else).

Trade-off: CNVW no longer depends on CRFP/CWFC. On this machine both are 1, so nothing changes. If CNVi Wi-Fi were
disabled in BIOS, `\_SB.PC00.CNVW` (an `_ADR` device for 00:14.3) would still exist without its PCI function; OSes ignore an
`_ADR` node with no PCI function behind it. Not Darwin-gated: a same-length edit has no room for `_OSI`, and the
change is the same on every OS. Not applicable via OC ACPI->Patch (applied before ACPI->Add replaces the DSDT).

| file | sha256 |
|---|---|
| DSDT E1+E2 (installed now) | ed9ea0e84e76bd059f5b5cc6a8256b94e2b60bcf7e1d8da1796ede4054af2a2e |
| DSDT E1+E2+E3 (`dsdt/DSDT-E1E2E3.aml`) | a83b70e4c1f23156e2bd5082b96caac8799e6760ed2453a0149196b3683ad63a |

Same result from the original DSDT with `--fix E1 --fix E2 --fix E3`; re-running E3 is a no-op.

## Proven offline (`tests/results.txt`, `bash tests/run_pciroot.sh <dsdt> [init]`)

| DSDT | CRFP/CWFC | first PC00 install attempt | exceptions |
|---|---|---|---|
| E1+E2 | 1/1 | HBUS, PC00 type 8 (Method) | **1** (the boot message) |
| E1+E2+E3 | 1/1 | THCR, PC00 type 6 (Device) | **0** |
| E1+E2+E3 | 0/0 | THCR, type 6 | 0 |

Also: 0 errors / 0 warnings in all three; CNVW._ADR = 0x140003, CNVW.BASE, MC.PXBR, THC0.VDID evaluate the same before and after.

## Install (user; no sudo needed for OCBOOT on this setup, same as acpi-errfix)

```
cd ~/hackintosh/usb/acpi-pciroot-20261215
bash install.sh --dry-run     # checks SHA256SUMS, requires E1+E2 DSDT in EFI/OC + EFI/OCXE, rebuilds and compares
bash install.sh               # backs up to ~/hackintosh/backups/acpi-pciroot-<ts>/, writes DSDT.aml (OC + OCXE)
# reboot, then:
bash verify.sh
```
No config.plist change. OCGOP / OCSAFE untouched (fallback).

## Verify
`bash verify.sh`: DSDT sha, count of `PciConfig handler` lines this boot (expect 0; was 2), remaining ACPI
messages, CNVW/THC0 present in IOACPIPlane, Wi-Fi interface present.

## Rollback
`bash rollback.sh ~/hackintosh/backups/acpi-pciroot-<ts>` (restores only where E3 is still the installed file).
Boot problem: F9 -> OpenCore SAFE (HP) or OCGOP, then rollback.sh.

## Future DSDT rebuilds
After `patch_dsdt.py` / `build_efi.py`: `python3 -I tools/dsdt_errfix.py NEW.aml OUT.aml --fix E1 --fix E2 --fix E3 --any-input`
(patterns are checked; it stops if they do not match) and keep SSDT-ECREG + SSDT-GPEMLC.
