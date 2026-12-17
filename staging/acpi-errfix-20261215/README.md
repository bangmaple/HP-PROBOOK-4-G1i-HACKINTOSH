# ACPI boot-error fixes, 2026-12-15 (staged, NOT installed)

HP ProBook 4 G1i 14 (BIOS 8DEA), OpenCore 1.0.8, macOS 26.7.3, AppleACPIPlatform = ACPICA 20160930.
Built and tested offline only. Nothing was written to `/Volumes/OCBOOT`.

## Short version

The 14:25 boot logs **7 unique ACPI messages**. Every line is printed twice, so they show up as 14 lines.
The 6 "ACPI Error:" lines are really 3 errors, each printed twice. The RP01/RP06 errors are gone,
because acpi-opt C2 is active.

| # | Message (full text, de-duplicated) | Cause | Impact on macOS | Fix |
|---|---|---|---|---|
| 1 | `ACPI Exception: AE_BAD_PARAMETER, Returned by Handler for [EmbeddedControl] (evregion-388)` + `[ITLB] @00001 #002D: BFC` | `EC0._REG` -> `ECRI` -> `ITLB` reads the 16-bit EC field `BFC` (EC 0x8D). AppleACPIEC only accepts 8-bit EC fields until ECEnabler routes its handler. AppleACPIEC installs the handler, and so runs `_REG`, before that route exists | `ECRI` aborts. LB1/LB2 are not set, `SBTN` is skipped, and `PRIT` (the AC SMI chain: UDTS -> DDPL/TM06, the cause of the GPU 100 MHz clamp) is skipped. **HPECWake 1.1.0 already covers this**: it replays ITLB/GBAP/SBTN/PRIT at 6.8 s (`debug.hpecwake.status`: r 0x0 for all four) | **E1** |
| 2-4 | `ACPI Error: Method parse/execution failed [\_SB.PC00.LPCB.EC0.ITLB]`, the same for `[...EC0.ECRI]` and `[...EC0._REG]`, AE_BAD_PARAMETER (psparse-632) | the call stack of #1 | same as #1. Side effect: the failed `_REG` stops ACPICA's `_REG` walk, so the EC's other 2 regions (ECRM, SSRM) never get `_REG(3,1)`. Harmless, because ECRG was already set to 1 | **E1** |
| 5 | `ACPI Warning: \_GPE: Missing expected return value (nsrepair-311)` | the DSDT has 2 module-level `If (CondRefOf (GP1E)) { If (GP1E != Zero) { Method (_LC7 / _LA7) } }` blocks directly inside `Scope (_GPE)`. ACPICA 2016 runs module-level code as a temporary method on the enclosing node, then checks the "return value" against the predefined-name table under that node's name. `_GPE` is also a predefined name (an EC's `_GPE` returns an Integer) | none. The code still runs, and the warning is printed after it | **E2** |
| 6 | `ACPI Warning: \_GPE: Expected return object of type Integer (nspredef-381)` | same evaluation as #5 | none | **E2** |
| 7 | `ACPI Exception: AE_BAD_PARAMETER, Could not install PciConfig handler for Root Bridge PC00 (evrgnini-340)` | AppleACPIPlatform installs its own PCI_Config handler at the namespace root. When the first PCI_Config region under PC00 is set up, ACPICA's `AcpiEvPciConfigRegionSetup` tries to also install the *default* handler on the root bridge, and Apple's build refuses it. ACPICA logs the refusal, then still builds the region context (_ADR/_SEG/_BBN) and returns OK | none. PCI_Config regions under PC00 work through Apple's root handler (e.g. SSDT-LPSSD3 PMCSR writes, the RTD3 code) | **not fixable in ACPI** (see below) |

Not ACPICA errors, also present, and harmless: `ACPI: cannot translate ACPI object 14`. That is AppleACPIPlatform skipping a
BufferField (type 14) when it builds registry properties; which object it is was not traced.
`RTC: Only single RAM bank` is a consequence of the RTC `_CRS` length-2 fix.

Offline result, ACPICA 20160930 acpiexec with an AppleACPIEC emulation, on the live EFI/OC table set
(DSDT.aml + firmware SSDTs + C2-patched PLT_RTD3 + all 13 enabled EFI SSDTs):

| set | errors | exceptions | warnings | messages |
|---|---|---|---|---|
| base (= this boot) | 3 | 1 | 2 | exactly the boot log's #1-#6, including `[ITLB] @00001 #002D: BFC` |
| + E1 | 0 | 0 | 2 | only the `\_GPE` pair is left |
| + E2 | 3 | 1 | 0 | only the EC chain is left |
| + E1 + E2 | **0** | **0** | **0** | |

#7 does not show up in acpiexec, because acpiexec installs ACPICA's own PCI handler.
Expected after E1 + E2 on hardware: one ACPI line, printed twice (#7).

## E1: EC0._REG chain (SSDT-ECREG + 2 renames in DSDT.aml)

* **Why the DSDT file itself:** OpenCore applies `ACPI->Patch` *before* `ACPI->Add` (OpenCoreAcpi.c:
  `OcAcpiPatchTables` comes before `OcAcpiAddTables`). An OC patch therefore never reaches the DSDT.aml that replaces the
  firmware DSDT, and an SSDT cannot redefine an existing method. So the edit goes into DSDT.aml:
  two same-length renames, no length change, checksum fixed. It uses the same technique as `scripts/patch_dsdt.py`.
* **The edits are inside `ECRI` only.** ECRI is called from nowhere but `EC0._REG`.
  * `ITLB ()` -> `XTLB ()` and `PRIT ()` -> `XPRI ()`.
  * `_WAK`, the `_Qxx` events and HPECWake still call `ITLB` and `PRIT` directly. Those run after ECEnabler is live and are unchanged.
* `SSDT-ECREG` (`E1-ec-reg/`):
  * `Field (ECRM) { Offset (0x8D), XBF0, 8, XBF1, 8 }` is BFC as two bytes.
  * `XTLB`: on Darwin, the same math as ITLB with BFC = XBF0 | XBF1 << 8, and LB1/LB2 written when ECRG is set.
    Other OS: `ITLB ()`.
  * `XPRI`: on Darwin, nothing; PRIT is deferred. Other OS: `PRIT ()`.
* **Why PRIT is deferred and not rewritten.** With ITLB fixed, the next abort is `PRIT -> EC12`. The emulator's
  survey mode lists every wide EC access: 16-bit fields at EC 0xF9 / 0x95 / 0x89 inside EC12/EC13, and UDTS
  goes on to DDPL, TM06 and more. Rewriting that chain for 8-bit access would be a large B1B2-style patch of
  HP battery and thermal code, which ECEnabler exists to avoid. The hackintosh-acpi skill also says to "re-run such methods
  later from a kext (HPECWake) rather than rewriting EC access in AML". HPECWake already replays PRIT at ~6 s.
* **Net change on macOS:**
  * the 4 messages are gone;
  * ITLB's LB1/LB2 (low-battery alarm levels in the EC) and SBTN are now done at `_REG` time;
  * PRIT still runs only through HPECWake, exactly as today.
  * Because `_REG` no longer fails, ACPICA runs it once for each of EC0's 3 EC regions, as stock ACPICA 2016 does.
    So ECRI runs 3 times: idempotent byte writes, `PWUP`, and 3x `Notify (BAT0, 0x81)` before the battery driver binds.
* **Risk: low.**
  * Off macOS the behaviour is identical. Verified: the OSI=0 survey runs ITLB 3x and PRIT/EC12 3x from `_REG`, as before.
  * DSDT.aml is also what Windows sees if it is booted through OpenCore. The DSDT edit and the SSDT must
    always be installed together: install.sh and rollback.sh do that. With the DSDT edit but no SSDT, ECRI stops at `XTLB` with
    AE_NOT_FOUND on every OS (this was reproduced).
  * Dependency: if HPECWake.kext is ever removed, PRIT at boot is missing. That is the same as today without HPECWake (GPU clamp until AC replug).
* **Proven offline:**
  * the base set reproduces the boot-log chain byte for byte;
  * `tests/SSDT-TEST-ECREG` shows XTLB = ITLB (LB1/LB2) for BFC = 0x0FA0, 0x1234, 0x0001, 0xFFFF, 0x2B5C, 0x8D7F (all MATCH);
  * survey with Darwin: 0 wide EC accesses during init.

## E2: `\_GPE` module-level code (SSDT-GPEMLC + edits in DSDT.aml)

* DSDT.aml, same length:
  * both `If (CondRefOf (GP1E))` and both `If (GP1E != Zero)` become `Scope (\_GPE) { Noop; Noop; ... }`.
    This is the `patch_dsdt.py` If->Scope pattern, already shipped at 34 sites; PkgLength is unchanged.
  * `_LC7` / `_LA7` are renamed to `XLC7` / `XLA7`, so the DSDT has no module-level code under `\_GPE` any more.
* `SSDT-GPEMLC` (`E2-gpe-mlc/`) re-creates `\_GPE._LC7` / `\_GPE._LA7` with the same
  `If (CondRefOf (\GP1E)) { If (\GP1E != Zero) {...} }` condition. The module-level code now sits at the table root, which is not a
  predefined name. The new methods call XLC7 / XLA7, the original bodies: ADBG plus SocGpe `SLC7` / `SLA7`, the TCSS/TBT
  PME-wake and hot-plug handlers. TBT is function-disabled on this machine.
* No `_OSI` gate is needed, because the semantics are identical on every OS: the methods exist exactly when GP1E != 0, and they are
  created during the same module-code phase as before. On this machine the FADT has a GPE1 block (base 0x80, 96 GPEs), so GP1E is very likely 1.
* **Risk: very low (cosmetic fix).**
* **Proven offline:**
  * 0 warnings;
  * with GP1E = 0 (emulator default), `_LC7` / `_LA7` are absent, as in the original;
  * with GP1E = 1 (`tests/SSDT-TEST-GP1E`), both exist and run without errors;
  * the disassembly diff (`dsdt/DSDT-E1E2.dsl.diff`) shows only the intended lines.

## #7 PciConfig exception: why it is left alone

* It comes from Apple's ACPICA. Whenever a PCI_Config OperationRegion under a root bridge is first used, ACPICA tries
  to install the default handler there, and Apple's build answers AE_BAD_PARAMETER.
* The only ACPI-side way to avoid it would be to have no PCI_Config region under PC00 at all. That is not
  possible: the DSDT, the RTD3 code and SSDT-LPSSD3 need them.
* ACPICA continues after the message and the regions work.
* Whether real Macs print the same line was not checked here. The source path is generic ACPICA 2016 code, so it is likely.
* The exact reason for AE_BAD_PARAMETER inside Apple's closed build is not visible. The BootKC contains the string
  `AcpiExPciConfigSpaceHandler`, so the default handler code may exist and some other check refuses it. **Speculative.**

## Install (user, one fix per boot; needs no sudo)

```
cd ~/hackintosh/usb/acpi-errfix-20261215
bash validate_staged.sh            # optional: re-checks everything on temp copies
bash install.sh --dry-run E1       # shows the edits + ocvalidate, writes nothing
bash install.sh E1                 # EFI/OC + EFI/OCXE: DSDT.aml (E1) + SSDT-ECREG.aml + config ACPI->Add
#   reboot, then: bash verify.sh
bash install.sh E2                 # DSDT.aml (+E2) + SSDT-GPEMLC.aml
#   reboot, then: bash verify.sh
```

* install.sh does the following:
  * checks SHA256SUMS;
  * requires a known DSDT.aml: the current `e5eca497…` or the E1-only / E2-only result;
  * builds everything in a temp dir and runs ocvalidate on it before it writes anything;
  * backs up config.plist + ACPI/ to `~/hackintosh/backups/acpi-errfix-<ts>/`.
* OCGOP and OCSAFE are never touched. They stay as fallback entries with the old ACPI.
* Tested against a scratch copy of EFI/OC + EFI/OCXE: install E1, then E2, then a surgical rollback of both
  (newest first) gave byte-identical files.

**Future DSDT.aml rebuilds** (`scripts/patch_dsdt.py` / `build_efi.py` / the oc-portable kit) will drop
these edits. After a rebuild, run `python3 -I tools/dsdt_errfix.py NEW.aml OUT.aml --fix E1 --fix E2 --any-input`.
The byte patterns are still checked and the tool stops if they don't match. Then keep both SSDTs.
Consider adding this as a step in patch_dsdt.py; that was not done here (other tree).

## Verify after each boot

`bash verify.sh` prints:
* the de-duplicated ACPI messages of this boot (baseline today: 7);
* whether SSDT-ECREG / SSDT-GPEMLC loaded (kernel table list `HPHACK ECREG` / `HPHACK GPEMLC`);
* `E1 EC0._REG chain gone` and `E2 \_GPE warnings gone`;
* `debug.hpecwake.status`. It must still show the mode 1 replay with r 0x0 for all four methods; PRIT relies on it;
* battery (AppleSmartBattery capacity / charging / temperature).

Expected after E1 + E2: 1 message (#7 PciConfig). Also check:
* GPU clocks are not clamped after boot, which is HPECWake's job and unchanged;
* charging and AC plug/unplug work;
* the lid works.

## Rollback

* `bash rollback.sh ~/hackintosh/backups/acpi-errfix-<ts>`: surgical. It restores DSDT.aml from the backup, but only if the EFI still
  holds the DSDT that this install wrote. It removes only this install's ACPI->Add entries from the *current* config, and deletes
  the SSDT files it added. Roll back the newest install first.
* `--exact` restores config.plist + ACPI/ verbatim. `--dry-run` previews.
* If a change breaks booting, use F9 -> "OpenCore SAFE (HP)" or EFI/OCGOP, then run rollback.sh.

## Reproducibility

* **SSDTs:** iasl 20160930 (`~/hackintosh/src/hp-fnkeys/acpica-2016/generate/unix/bin/iasl -ve`). 0 errors, 0 warnings,
  0 remarks; they recompile byte-identically (checked by validate_staged.sh).
* **acpiexec:** a copy of ACPICA R09_30_16 in `~/hackintosh/src/acpi-errfix/acpica-2016`, built with
  `tests/acpica-2016-emulation.patch`:
  * `AE_APPLE_EC8=1`: EC field units wider than 8 bits fail like the unrouted AppleACPIEC handler.
  * `AE_APPLE_EC8=2`: survey mode; it lists those accesses and still performs them.
  * `AE_OSI_DARWIN=1`: `_OSI ("Darwin")` is true from table load on, as on macOS.
    Plain acpiexec's `osi install` runs too late for `_REG`.
* Sets: `bash tests/run_acpiexec.sh base|e1|e2|new|gp1e|tecr|survey`, and `OSI=0 bash tests/run_acpiexec.sh survey`.
  Outputs are in `tests/results-*.txt`.
* **DSDT.aml sha256:**

  | file | sha256 |
  |---|---|
  | orig | e5eca497cf0ecf30f89eacb6ae4dcc5707943a71ba9717416150deede11aba48 |
  | E1 | b25ad6ca0bed3b9461a99ff44b8f184e2c7233083814909b0eb807ff1eeeaea9 |
  | E2 | 13888276e9659238c63c06ec96635514d39729f57715e3820785e86246687bf2 |
  | E1+E2 | ed9ea0e84e76bd059f5b5cc6a8256b94e2b60bcf7e1d8da1796ede4054af2a2e |

  The result is the same in either install order. Every staged file is in `SHA256SUMS`.

## Proven vs speculative

* **Proven (offline):**
  * full text and cause of messages #1-#6: reproduced exactly in ACPICA 2016 with the EC emulation;
  * both fixes remove them; off-Darwin behaviour is unchanged;
  * XTLB = ITLB numerically;
  * GP1E semantics are preserved;
  * ocvalidate shows no issues on OC/OCXE copies;
  * install/rollback round trip on a scratch EFI.
* **Proven (live):**
  * HPECWake already replays the ECRI tail successfully, so E1 needs no further functional change;
  * C2 is active: there are no RP01/RP06 lines in this boot.
* **Assumed:**
  * the AppleACPIEC emulation matches Apple's real rejection rule (field width > 8 bits). The boot log's
    `[ITLB] @00001 #002D: BFC` and the exception site match it exactly;
  * GP1E = 1 on this machine. Irrelevant to correctness;
  * the cause of #7 inside Apple's closed ACPICA build.
* **Not tested on hardware yet:** both fixes. Install them one per boot.
