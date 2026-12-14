# HP-laptop-specific factors for macOS S0ix (Deep Idle) sleep, lid wake and power-button wake

Target machine: HP ProBook 4 G1i 14 (Core Ultra 7 255H / Arrow Lake-H, board 8DEA, BIOS X72 01.05.04, EC GPE 0x6E, HP WMI hotkeys via WMIV.GVWE, lid PNP0C0D under the EC, power button PNP0C0C, firmware offers S0 Low Power Idle only), macOS Tahoe + OpenCore. Research date 2026-12-14.

Method note: the main primary source is labrouss/S0ixStandby (README, docs/SETUP.md, docs/LIMITATIONS.md, docs/BOOT-ARGS.md, docs/PLATFORMS.md, docs/PBTN-PRW0.md, docs/BATTERY-FULL.md, docs/FINDINGS.md, docs/HIBERNATION-FALLBACK.md, acpi/SSDT-LIDWAKE.dsl, macos/wake-ssdt-gen.sh), downloaded raw from GitHub, plus labrouss/EliteBook840G8 docs/SLEEP.md. The GitHub API rate limit blocked listing S0ixStandby issues. HP Community (h30434.www3.hp.com) pages returned HTTP 403 to the fetcher, so HP-forum claims below come only from search-result snippets and are marked as such.

## 1. HP EliteBook/ProBook/ZBook hackintosh sleep reports: who reached S0ix/Deep Idle, how, and the HP quirks

### Takeaway
The only HP laptop with documented macOS S0ix/Deep Idle success is the **HP EliteBook 840 G8 (Tiger Lake)**, the S0ixStandby developer's machine. It reaches about 0.25 W, SLP_S0 about 99 % and mostly S0i3.0. Its HP quirks map closely onto the ProBook 4 G1i: EC GPE **0x6E**, a lid that wakes only through an EC `_Qxx` event, a lid device with no `_PRW`, and HP CMOS that is damaged by AppleRTC writes. I found no macOS S0ix report for any Alder, Raptor, Meteor or Arrow Lake HP, and no hackintosh report at all for the ProBook 4 G1i.

### Cited Findings
**What worked on the HP 840 G8**
- S0ixStandby's results on the HP EliteBook 840 G8 (Tiger Lake):
  - "~0.25 W asleep, SLP_S0 ~99 %, mostly S0i3.0, 0.2–0.6 %/h on battery". Linux s2idle on the same machine drew 0.76 W.
  - Wake works from the power button, RTC, a key (with DeepIdleInputWake), and "the lid where the firmware allows it".
  - Platforms that reach SLP_S0: Tiger Lake, Alder Lake-P and Raptor Lake-U/H. Arrow Lake and Meteor Lake are not listed.
  - [S0ixStandby README](https://github.com/labrouss/S0ixStandby)
- The project's rationale is HP-specific. "S3 resume hangs in HP's firmware, on Linux as well as macOS. The usual macOS workaround turns sleep into a clean power-off." — [S0ixStandby README](https://github.com/labrouss/S0ixStandby)
- 840 G8 machine details:
  - HP platform ID T37, BIOS T37 01.19.00, macOS Tahoe 26.7.1, OpenCore 1.0.8, SMBIOS MacBookPro16,2.
  - S3 entry works but resume hangs. The same hang happens on Linux with `mem_sleep=deep`.
  - HP's BIOS release notes 01.10.00–01.24.02 never mention S3. 01.12.00 says "Improves modern standby".
  - [FINDINGS.md](https://github.com/labrouss/S0ixStandby/blob/main/docs/FINDINGS.md)
- The 840 G8's previous EFI workaround was an `_S3` → soft-off patch: ACPI > Patch Find `5F53335F1207040A05`, Replace `5F53335F1207040A07` (DSDT). Sleep then becomes a clean power-off and `pmset -g log` shows "EFI/Bootrom Failure". — [EliteBook840G8 docs/SLEEP.md](https://github.com/labrouss/EliteBook840G8/blob/main/docs/SLEEP.md)
- S0ixStandby says to keep any existing S3 workaround such as the `_S3` → soft-off patch: "if macOS picks S3 instead of Deep Idle, you get the old behaviour." — [S0ixStandby README](https://github.com/labrouss/S0ixStandby)

**840 G8 ACPI facts relevant to a modern HP**
- From [FINDINGS §4](https://github.com/labrouss/S0ixStandby/blob/main/docs/FINDINGS.md):
  - FADT: `Low Power S0 Idle = 1` and `Control Method Power Button = 0`, so the power button is the fixed-feature button.
  - The LPS0 device is `\_SB.PEPD` (`INT33A1`, `_CID PNP0D80`).
  - Only the Intel `_DSM` GUID is present (fn 0–6); there is no Microsoft GUID.
  - `_DSM` fn 3/4 call `ECNT(1)`/`ECNT(0)`, which set EC `SLPT = 6/0`. The note says: "Deep Idle without `_DSM` leaves the EC awake."
  - fn 5/6 call `GUAM`, `ECNT(3/2)` and DPOF for TCSS.
  - The host bridge is `\_SB.PC00`, not `PCI0`.
- Recommended 840 G8 setup ([SETUP.md](https://github.com/labrouss/S0ixStandby/blob/main/docs/SETUP.md)):
  - Ice Lake CPUID spoof.
  - WhateverXe with the retained-CSB fix (#203) and `-wex-tgl-s0-csb-resync`.
  - `-s0ixishpm s0ixishdelay=240` (for S0i3.0), `-s0ixhdapm s0ixhdapg=0`, `-s0ixwifipm`, `-nodisplaysleepDC6`.
  - Optionally `-s0ixacnortc` on AC.
  - Results: 98 dark wakes in 29.5 h on AC; 19.3 h on battery at 0.62 %/h.
- On Tahoe the 840 G8 runs the AirportItlwm build from laobamac/itlwm (a Tahoe-only fork). itlwm (the Ethernet build) does not stop the NIC for sleep. — [LIMITATIONS.md](https://github.com/labrouss/S0ixStandby/blob/main/docs/LIMITATIONS.md)

**HP lid-wake quirk on the 840 G8**
- From [LIMITATIONS.md](https://github.com/labrouss/S0ixStandby/blob/main/docs/LIMITATIONS.md):
  - "Only the power button wakes: the lid is an EC event, the lid device has no `_PRW`, and macOS arms only wake GPEs that come from a `_PRW`."
  - SSDT-LIDWAKE makes the lid wake the machine, "but **don't use it on the 840 G8**: some lid/EC wakes become 45 s dark wakes (also on battery), and the re-sleep after one hangs `GFX0()`."
  - "`-s0ixecwake` alone doesn't help: its bit is cleared before the halt."
- Mechanism, from [FINDINGS §12.2](https://github.com/labrouss/S0ixStandby/blob/main/docs/FINDINGS.md):
  - The HP lid is `_Q0A` → `Notify(LID)` on EC GPE 0x6E, and `\_SB.LID` has no `_PRW`. macOS leaves GPE 0x6E off before the halt ("EC GPE at last halt = disabled by macOS").
  - AppleACPIPlatform rewrites GPE0_EN from the devices' `_PRW` after the quiesce actions, so setting the bit by hand does not survive.
- `-s0ixecwake` on the HP 840 G8 gives "no lid wake with it (the lid's EC event is latched during standby but only delivered once the power button wakes the machine)". `s0ixecgpe=0xNN` sets the EC GPE number; the 840 G8 value is `0x6e`. — [BOOT-ARGS.md](https://github.com/labrouss/S0ixStandby/blob/main/docs/BOOT-ARGS.md)

**840 G8 lid-wake test results with SSDT-LIDWAKE**
- Source for all bullets in this group: [FINDINGS §12.2](https://github.com/labrouss/S0ixStandby/blob/main/docs/FINDINGS.md) and [TESTING.md results log](https://github.com/labrouss/S0ixStandby/blob/main/docs/TESTING.md).
- What worked:
  - Armed during halt: "GPE 0x69, 0x6d, 0x6e (EC), 0x6f".
  - Opening the lid wakes it: "due to LID/HID Activity", wake source "GPE 0x47, GPE 0x6e (EC)".
- Failures:
  - AC at 100 % with the lid closed: an EC dark wake after 31 s (45 s long), then a GFX0 hang on the re-sleep.
  - Battery overnight: one 45 s `LID/` dark wake, then a GFX0 hang.
  - AC while charging: an EC dark wake about every 80 s.
- Conclusion in the doc: "The `GFX0()` hang follows a ~45 s dark wake and its re-sleep". RTC dark wakes of 0 s on battery never hung.

**GFX0 hang after dark wakes (TGL framebuffer)**
- From [LIMITATIONS.md](https://github.com/labrouss/S0ixStandby/blob/main/docs/LIMITATIONS.md):
  - The `GFX0(): Some drivers failed to handle setPowerState` freeze is "Not seen since the WhateverXe #203 fix".
  - Without that fix, Apple's TGL framebuffer hangs on the re-sleep after a long dark wake, "also with S0ixStandby disabled".
  - With `-s0ixacnortc` plus SSDT-BATFULL on AC, the hang "became rare (about 1 in 13 AC sleeps), not gone".
- The S0ixStandby status table lists "lid wake on the HP 840 G8" as **not planned**: "EC dark wakes there led to GPU hangs; needs the WhateverXe fix first". — [STATUS.md](https://github.com/labrouss/S0ixStandby/blob/main/docs/STATUS.md)
- Ruled out on the HP: "HP's `_PTS(3)` doesn't touch the EC for S3 (`HPTS` clears `EC0.ACPI` only for S4/S5), and no AC/battery ACPI event calls into `GFX0` (`_Q06`, `HWAK`, `PNOT`…)". — [FINDINGS §12.1](https://github.com/labrouss/S0ixStandby/blob/main/docs/FINDINGS.md)

**Other HP reports**
- HP EliteBook 850 G7 (Comet Lake, InsanelyMac, Oct–Nov 2025):
  - Wake took minutes and the PS/2 keyboard and battery status did not return.
  - An ACPI trace showed `_WAK`/`HWAK` hanging on the first access to EC0 fields because the EC was unavailable.
  - The poster diagnosed that the laptop sleeps into S0 Idle (Modern Standby) rather than S3.
  - The patches renamed each affected `_PRW` (0x6D…) to XPRW, plus a separate `XHC._PRW` patch, because `XHC._PRW` does not call GPRW.
  - The thread is titled "[Solved]", but the final fix was not in the portion I could read.
  - [InsanelyMac 850 G7 thread](https://www.insanelymac.com/forum/topic/361826-solved-need-help-fixing-wake-on-the-hp-elitebook-850-g7/)
- Older-generation HP guides (EliteBook 840 G4, 840 G2):
  - Rename GPRW→XPRW to stop USB/power-state wake.
  - Disable "Wake when Lid is Opened" and "Wake when AC is Detected".
  - "Wake on LAN: Disable -> System will instantly wake from sleep with this enabled".
  - An HP-FixLidSleep quirk mutes a sleep key event sent on lid close.
  - Source: search snippets of [XXCoreRangerX/Hackintosh-HP-EliteBook-840-G4](https://github.com/XXCoreRangerX/Hackintosh-HP-EliteBook-840-G4) and the nanosector 840g2-opencore-config. These are S3-era machines, not S0ix.
- ZBook 8 G1i (2025, Windows), HP Community, search snippet only: with a fingerprint enrolled, the ELAN WBF sensor stays in D0 during Modern Standby and drains the battery. — [HP Community (snippet; page 403)](https://h30434.www3.hp.com/t5/Notebook-Hardware-and-Upgrade-Questions/Zbook-8-G1i-standby-battery-drain-ELAN-WBF-fingerprint/m-p/9484272)
- ProBook 4 G1i / G1a 16 (Windows), HP Community, search snippet only: units enter Modern Standby and later shut down at random. Driver updates did not fix it, and the affected units were sent for repair. — [HP Community (snippet; page 403)](https://h30434.www3.hp.com/t5/AI-PCs/Laptop-Shuts-Down-Randomly-When-In-Sleep-Mode/td-p/9594552)

### Inferences
- **Lid wake on the ProBook will likely behave like the 840 G8.** The ProBook's EC GPE is also 0x6E, and its lid is an EC-event lid with no `_PRW`. The lid will therefore not wake from Deep Idle without an SSDT that adds `_PRW` (SSDT-LIDWAKE). `-s0ixecwake` alone will probably not help.
- **0x6E is not HP-specific.** The ThinkPad L13 Yoga Gen 4 and the Dell Latitude 3420/5540 also show EC GPE 0x6E. It is probably the Intel PCH eSPI/EC SCI GPE on recent platforms rather than an HP choice. This is inferred from the cross-vendor match only.
- **The 840 G8's GFX0 re-sleep hang may not apply directly.** That hang belongs to the TGL framebuffer under WhateverXe. The ProBook's Arrow Lake-H iGPU is a different display/GT generation, and WhateverXe's documented sleep fixes cover TGL/ADL/RPL. The general lesson still carries over: long (~45 s) EC-driven dark wakes multiply graphics sleep/wake cycles, so test SSDT-LIDWAKE on battery first and soak it on AC.
- **The 840 G8 ACPI layout is a good template.** The ProBook DSDT very likely uses similar HP ACPI (`\_SB.PC00`, `PEPD` with `ECNT`/`GUAM` in `_DSM`, `HWAK`, `_Qxx` → `Notify(LID)`). It should be verified against the 8DEA DSDT.

### Gaps
- No macOS (or Linux s2idle) report for the HP ProBook 4 G1i, or for any Meteor/Arrow Lake HP.
- S0ixStandby's docs list no Arrow Lake support or tests. Whether its PMC/LPIT readers and `_DSM` handling work on Arrow Lake-H is unknown here; another researcher may cover it.
- S0ixStandby issues mentioning other HP models could not be listed (GitHub API rate limit).
- I found no HP EliteBook/ProBook/ZBook G9/G10/G11 OpenCore repo that documents sleep.

## 2. Generating lid-wake and power-button-wake SSDTs for an HP lid (no `_PRW`, EC GPE), HP EC `_Qxx` dark wakes, and battery-full dark wakes

### Takeaway
After one recorded Deep Idle sleep, run S0ixStandby's `macos/wake-ssdt-gen.sh`. It reads the kext's ioreg properties and writes the matching table:
- **SSDT-LIDWAKE** (a `_PRW` on the EC GPE) for a lid with no `_PRW`, which is the ProBook's case.
- **SSDT-LID-PRW0** for a lid that has a `_PRW` macOS does not arm.
- **SSDT-PBTN-PRW0** for a control-method button.

Spurious EC dark wakes can be filtered with `-s0ixecfilter s0ixecignore=<_Qxx list>`. Battery-full dark wakes on AC are fixed with SSDT-BATFULL plus a `_BST`→`XBST` rename.

### Cited Findings
**What `wake-ssdt-gen.sh` reads and decides**
- Reads the S0ixStandby properties "Lid device", "Power button device", "Power button", "EC wake", "Wake GPEs armed during halt", "Last wake source", "EC wakes" and "PM1_EN during halt". Needs kext 0.6.29+.
- Usage: `./wake-ssdt-gen.sh [output dir]`, or `IOREG_FILE=saved.txt` for a saved `ioreg -rd1 -c S0ixStandby -w0`.
- Recommended test first: sleep with the lid closed, open it (press power if it doesn't wake), then run the script, so it can tell whether the lid event came through the EC.
- Lid logic:
  - If the lid already has `PRW0`, or its `_PRW` GPE is armed, or the EC GPE is already armed, it writes nothing.
  - If the lid has a `_PRW` → SSDT-LID-PRW0 (`Name (PRW0, Package (0x02) { <EC>, 0x03 })`).
  - If the lid has no `_PRW` → SSDT-LIDWAKE: `Method (_PRW)` returning `{ <EC>, 0x03 }` under `_OSI("Darwin")`, otherwise `{ <EC>, Zero }`.
  - The path is taken from the kext, so a lid under the EC (e.g. `\_SB.PC00.LPCB.EC0.LID`) is handled.
- It compiles with `iasl` if present.
- Verification: `ioreg -p IOACPIPlane -lw0` shows `acpi-wake-gpe` on the lid (LIDWAKE) or `acpi-wake-s0-gpe` (PRW0), and the GPE appears in "Wake GPEs armed during halt". "-s0ixecwake isn't needed with a PRW0 table."
- The generated header warns: "any EC event (battery, AC, charging, thermal) can then wake the machine… Not for the HP EliteBook 840 G8".
- Source for this group: [wake-ssdt-gen.sh](https://github.com/labrouss/S0ixStandby/blob/main/macos/wake-ssdt-gen.sh)

**The SSDT templates**
- SSDT-LIDWAKE template: `External (_SB_.LID_, DeviceObj)`, `Scope (\_SB.LID)`, with `_PRW` returning `{0x6E, 0x03}` for Darwin and `{0x6E, Zero}` otherwise. "if the lid device already has a _PRW, rename it to XPRW with an OpenCore ACPI patch first, otherwise this table is rejected (duplicate _PRW)". "_PRW is read once at boot, so it can't follow the power source." — [SSDT-LIDWAKE.dsl](https://github.com/labrouss/S0ixStandby/blob/main/acpi/SSDT-LIDWAKE.dsl)
- Lid wake reports on other machines:
  - SSDT-LID-PRW0 (`PRW0 {0x6E, 0x03}` on `\_SB.LID`) gave lid wake on a ThinkPad L13 Yoga Gen 4: 35 min clamshell on battery without dark wakes, "no `-s0ixecwake` needed". Its `LID._PRW` is GPE 0x17 and is never armed.
  - An ADL-P ThinkBook 14+ needed a `_PRW` for `LID0` on the EC GPE.
  - [PLATFORMS.md](https://github.com/labrouss/S0ixStandby/blob/main/docs/PLATFORMS.md), [PBTN-PRW0.md](https://github.com/labrouss/S0ixStandby/blob/main/docs/PBTN-PRW0.md)

**Power-button wake**
- From [SETUP.md](https://github.com/labrouss/S0ixStandby/blob/main/docs/SETUP.md) and [BOOT-ARGS.md](https://github.com/labrouss/S0ixStandby/blob/main/docs/BOOT-ARGS.md):
  - Fixed-feature button (`PM1_EN.PWRBTN_EN`): nothing is needed (HP 840 G8), or `-s0ixpwrbtnwake` if "PM1_EN during halt" shows it off.
  - Control-method (`PNP0C0C`) button: first try `-s0ixpwrbtnwake`. On some machines the press also latches the fixed `PWRBTN_STS`; the ThinkPad L13 Yoga Gen 4 got a real `PWRBTN` wake this way.
  - Otherwise use SSDT-PBTN-PRW0.
- SSDT-PBTN-PRW0 (Dell Latitude 3420):
  - Adds `PRW0 {0x6E, 0x03}` to `\_SB.PBTN`. IORegistry then showed `acpi-wake-gpe = 24` and `acpi-wake-s0-gpe = 110`.
  - Check with `ioreg -p IOACPIPlane -r -n PBTN -l -w0 | grep 'acpi-wake-.*gpe'`, then look for "Wake from Deep Idle" and a `PBTN` reason in `pmset -g log`.
  - "An EC GPE can also carry lid, charging, or other EC events, so check for additional DarkWakes".
  - The project observed fixed-feature power-button wake on the HP 840 G8, which does not need this SSDT.
  - [PBTN-PRW0.md](https://github.com/labrouss/S0ixStandby/blob/main/docs/PBTN-PRW0.md)

**Filtering spurious EC dark wakes**
- `-s0ixecfilter`: "when only the EC GPE ended the Deep Idle halt, read the EC events (QR_EC)… if each one is on the `s0ixecignore` list, go straight back to MWAIT C10 instead of a DarkWake. Every consumed `_Qxx` runs once after the real wake."
- `s0ixecignore=<hex list>` takes machine-specific query numbers read from "EC filter log". The ThinkPad E16 list is `22,24,26,27,2b,40,4a,4b,4f` (battery, AC, lid close, thermal, UCSI).
- "**Never list the lid-open, power-button or critical-battery events**".
- The EC ports come from the ECDT (otherwise 0x66/0x62).
- Source: [BOOT-ARGS.md](https://github.com/labrouss/S0ixStandby/blob/main/docs/BOOT-ARGS.md)
- Known HP `_Qxx` numbers (840 G8 only): lid = `_Q0A`; AC/battery-related `_Q06`. — [FINDINGS §12.1–12.2](https://github.com/labrouss/S0ixStandby/blob/main/docs/FINDINGS.md)
- `-s0ixacnortc` stops RTC maintenance dark wakes while on AC; "recommended on AC on the 840 G8". — [BOOT-ARGS.md](https://github.com/labrouss/S0ixStandby/blob/main/docs/BOOT-ARGS.md)

**Battery-full dark wakes (SSDT-BATFULL)**
- Symptom: on AC at about 100 %, macOS dark-wakes every 4–5 min. The logs show `PowerUIAgent … com.apple.obc` and `GaugingMitigationActions`, and powerd logs "Invalid notChargingReason".
- Cause on the HP: the EC stops charging at 3620/3622 mAh, and SMCBatteryManager only sets FullyCharged when remaining ≥ last full. "This isn't HP-specific".
- Fix:
  - SSDT-BATFULL wraps `_BST` and, under macOS, reports remaining = last full when the battery is neither charging nor discharging and within 3 %.
  - It needs an ACPI > Patch `_BST`→`XBST` rename, which `tools/find-bst.py DSDT.aml` generates.
  - Detection: `s0ix-status.sh` shows "Battery full state = stuck".
- HP 840 G8 values: battery `\_SB.BAT0` (`_BST` = `Return (BTST (Zero))`), Find `140C5F42535400A44254535400`, Replace `140C5842535400A44254535400`, DSDT, count 1.
- On the 840 G8, SSDT-BATFULL plus `-s0ixacnortc` gave about 12 of 13 AC sleeps clean.
- Source: [BATTERY-FULL.md](https://github.com/labrouss/S0ixStandby/blob/main/docs/BATTERY-FULL.md)

### Inferences
- **Expected script output on the ProBook.** The lid is a PNP0C0D with no `_PRW` and the EC GPE is 0x6E, so `wake-ssdt-gen.sh` should report "has no _PRW -> SSDT-LIDWAKE" and write a `_PRW {0x6E,0x03}` scoped to the lid's EC path. If the ProBook DSDT does give the lid a `_PRW` (e.g. via GPRW), the script will write SSDT-LID-PRW0 instead, with no rename.
- **Power button: check the FADT flag first.** HP firmware has set `Control Method Power Button = 0` (fixed feature) on the 840 G8 even though a PNP0C0C device may exist. Check the ProBook FADT flag, or S0ixStandby's "Power button" property, before adding SSDT-PBTN-PRW0. A fixed-feature button probably needs nothing, or only `-s0ixpwrbtnwake`.
- **The ProBook `_BST` hex must be generated fresh.** The 840 G8 Find/Replace bytes are specific to that DSDT. Run `find-bst.py` on the 8DEA DSDT. HP EC firmware commonly stops just short of full, so the "stuck" state is likely but must be confirmed with ioreg.
- **Candidate `s0ixecignore` values.** After SSDT-LIDWAKE, AC/battery/thermal `_Qxx` numbers are the likely spurious wakers. Read them from S0ixStandby's "EC filter log" rather than guessing from the DSDT. The 840 G8's `_Q0A` lid number may or may not match 8DEA firmware.

### Gaps
- No public HP `_Qxx` map for the ProBook 4 G1i (8DEA). It has to come from the local DSDT.
- I found nothing on HP WMI hotkeys (WMIV / GVWE) waking or blocking Deep Idle. The interaction is undocumented in these sources.

## 3. HP BIOS settings that matter for S0ix, and whether 2025 ProBooks expose S3

### Takeaway
I found no official HP documentation of the ProBook 4 G1i BIOS menu. Community evidence, from search snippets only, says recent HP business notebooks have no S3 toggle: S3 is disabled at the BIOS level and only Modern Standby is offered. Relevant HP BIOS items named in sources:
- "Wake when Lid is Opened" (sometimes split from "Power on unit when lid is opened")
- "Wake When AC is Detected"
- "Wake on USB"
- "Wake on LAN"
- "Power Control"
- "Fast Boot"
- Intel PTT (firmware TPM)

### Cited Findings
**S3 availability**
- HP staff (search snippet, EliteBook 855 G7 thread) say "S3 sleep will be disabled on these systems on a BIOS level", and that downgrading or upgrading the BIOS won't help. — [HP Community 855 G7 (snippet; page 403)](https://h30434.www3.hp.com/t5/Notebook-Hardware-and-Upgrade-Questions/HP-EliteBook-855-G7-No-Sleep-Options-Available-BIOS-01-17-01/td-p/9355262)
- Users report no BIOS or Windows option to disable Modern Standby beyond a registry edit, and say disabling Modern Standby "doesn't automatically enable legacy sleep states unless supported by the BIOS". Search snippets of HP Community threads:
  - [Use S3 instead of modern standby](https://h30434.www3.hp.com/t5/Notebook-Hardware-and-Upgrade-Questions/Use-S3-sleep-instead-of-modern-standby/td-p/8179957)
  - [Enable S3 for EliteBook 845 G9](https://h30434.www3.hp.com/t5/Notebook-Operating-System-and-Recovery/Enable-S3-sleep-state-for-Elitebook-845G9/m-p/8469786)
- A user post (not official) claims Intel removed S3 starting with 11th-gen Tiger Lake. — search snippet from HP Community (same threads as above). Not verified.

**HP BIOS options named in sources**
- "Wake unit from sleep when lid is opened" and "Power on unit when lid is opened" are separate items on some EliteBooks. One BIOS update renamed "Power on when lid is opened" to "Wake when lid is opened". — [HP support doc ish_10401505](https://support.hp.com/za-en/document/ish_10401505-10401637-16); HP Community snippets.
- A ZBook G3 reply names "Wake when Lid is Opened", "Wake When AC is Detected", "Wake on USB" and "Power Control" as power options. "Fast Boot" appears in an HP BIOS settings list with a default of Disable. HP's BIOS Configuration Utility (BCU) can change these settings too. — search snippets of HP Community threads ([wake-on-USB greyed out](https://h30434.www3.hp.com/t5/Business-Notebooks/wake-on-USB-is-grayed-out/td-p/9107761)) and [HP System Default Settings softpaq sp150977](https://ftp.hp.com/pub/softpaq/sp150501-151000/sp150977.html)
- An HP white paper (search snippet) says that on Modern Standby Connected/Disconnected systems the network adapter's power-management options are not exposed to the user, so magic-packet wake can't be configured. — [HP developers: Optimized Windows Power Profiles](https://developers.hp.com/node/12742)

**BIOS settings S0ixStandby names**
- "BIOS sleep mode not Modern Standby" is listed as a cause of "PC10 99 %, SLP_S0 0". — [S0ixStandby README](https://github.com/labrouss/S0ixStandby)
- Firmware TPM: "if CSE stays on at the halt with SLP_S0 0, disable Intel PTT in the BIOS on a macOS-only machine, or try `-s0ixtpmidle`". A Comet Lake machine reached SLP_S0 98.7 % with PTT disabled. — [SETUP.md](https://github.com/labrouss/S0ixStandby/blob/main/docs/SETUP.md), [BOOT-ARGS.md](https://github.com/labrouss/S0ixStandby/blob/main/docs/BOOT-ARGS.md)
- The BIOS LPM requirement table (`PEPD` L0IX / `\LPMR`) decides which substates (S0i2.0/S0i3.0) are enabled. The Dell 5540's BIOS enables S0i2.0 only. — [SETUP.md](https://github.com/labrouss/S0ixStandby/blob/main/docs/SETUP.md), [FINDINGS §17](https://github.com/labrouss/S0ixStandby/blob/main/docs/FINDINGS.md)
- Dortania: for GLAN/XHC wake causes, "first disable Wake on LAN or Wake on USB in the BIOS" before patching. — [Dortania instant wake](https://dortania.github.io/OpenCore-Post-Install/usb/misc/instant-wake.html)

### Inferences
- **No S3 path.** The firmware exposes only S0 Low Power Idle, and HP's recent business BIOS appears to lack an S3 toggle, so the ProBook 4 G1i almost certainly has no S3. The macOS route is Deep Idle + S0ixStandby, keeping an `_S3`→soft-off patch as a safety net.
- **Settings worth checking in F10 setup**, if present:
  - Enable "Wake when lid is opened", otherwise the EC may not raise the lid `_Qxx` during standby.
  - Disable "Wake on LAN" and "Wake when AC is detected", to cut dark wakes.
  - Consider disabling Intel PTT on a macOS-only setup if CSE blocks SLP_S0.
  - Leave Fast Boot off while debugging.
  - HP Sure Start: I found no source linking it to sleep; it mainly protects the BIOS image. Note that HP firmware stores settings in CMOS (see section 4).

### Gaps
- The exact ProBook 4 G1i (X72) BIOS menu names are not found online. The HP support pages and the ProBook 4 G1i user guide or BIOS release notes could not be fetched or were not located.
- I found no source on HP Sure Start, "Modern Standby" or "Power Control" behaviour specific to S0ix on 2025 HP models.

## 4. HP "Real-Time Clock Power Loss (005)" with sleep and hibernate

### Takeaway
On HP business laptops, macOS's AppleRTC writes to RTC 0x80–0xAB (hibernation variables) and to the checksum at 0x58–0x59. HP stores BIOS settings there, so the BIOS shows "Real-Time Clock Power Loss (005)". The normal-shutdown case is fixed with RTCMemoryFixup `rtcfx_exclude=80-AB` plus OpenCore `DisableRtcChecksum`. The hibernation-restore case is **not** fixed, because boot.efi writes the hibernation key into RTC before macOS runs. The untested remedy is `AppleRtcRam` + `rtc-blacklist`.

### Cited Findings
- From [EliteBook840G8 docs/SLEEP.md](https://github.com/labrouss/EliteBook840G8/blob/main/docs/SLEEP.md):
  - "macOS's AppleRTC writes into the RTC memory (hibernation variables at 0x80-0xAB, checksum at 0x58-0x59), which on this HP holds the BIOS settings: the BIOS then shows Real-Time Clock Power Loss (005), even after a normal shutdown once those variables exist."
  - The fix: RTCMemoryFixup 1.0.7 (after Lilu), boot-arg `rtcfx_exclude=80-AB`, and `Kernel > Quirks > DisableRtcChecksum = true`.
  - After a 005 message: "F10 → check the settings → save, so the BIOS writes a valid checksum again."
- Hibernation on the 840 G8 (HibernationFixup 1.5.4, `hbfx-ahbm=1`, hibernatemode 3/25, OpenCore HibernateMode Auto/NVRAM):
  - Every restore caused 005 because boot.efi writes the key into RTC 0x80–0xAB during restore.
  - The restore also hung on the distorted preview image.
  - Next attempt, untested: `UEFI > ProtocolOverrides > AppleRtcRam = true`, NVRAM `4D1FDA02-38C7-4A6A-9CC6-4BCCA8B30102:rtc-blacklist` = bytes 0x80–0xAB, `-hbfx-disable-patch-pci`, `HibernateMode = NVRAM`, FileVault off.
  - [EliteBook840G8 docs/SLEEP.md](https://github.com/labrouss/EliteBook840G8/blob/main/docs/SLEEP.md), [HIBERNATION-FALLBACK.md](https://github.com/labrouss/S0ixStandby/blob/main/docs/HIBERNATION-FALLBACK.md), [FINDINGS §2](https://github.com/labrouss/S0ixStandby/blob/main/docs/FINDINGS.md)
- `s0ixtrace` CMOS writes: writing a standard-bank CMOS byte "caused a BIOS checksum error on the 840 G8". Use the extended bank (0x80–0xFF) only, and only bytes that read 0x00. — [BOOT-ARGS.md](https://github.com/labrouss/S0ixStandby/blob/main/docs/BOOT-ARGS.md)
- RTCMemoryFixup's README warns that offsets 0x80–0xAB store hibernation information, so excluding them breaks hibernation. Dortania describes a bisection method for finding the bad RTC region. — search snippets of [gitee RTCMemoryFixup mirror](https://gitee.com/softxing/RTCMemoryFixup) and [Dortania RTC](https://dortania.github.io/OpenCore-Post-Install/misc/rtc.html)
- Other HP reports with no confirmed fix:
  - ProDesk 600 G2: still saw 005 with `rtcfx_exclude=00-FF` and DisableRtcChecksum. — [InsanelyMac ProDesk 600 G2 (snippet)](https://www.insanelymac.com/forum/topic/348186-real-time-clock-power-loss-005-on-hp-prodesk-600-g2/)
  - 840 G3: no resolution. — [OSXLatitude 840 G3 (snippet)](https://osxlatitude.com/forums/topic/18181-hp-840-g3-bios-error-real-time-clock-power-loss-005/)

### Inferences
- **Keep the RTC protection with Deep Idle.** Deep Idle uses `hibernatemode 0` (S0ixStandby quick start), so it does not trigger the hibernation-key writes. Keep RTCMemoryFixup `rtcfx_exclude=80-AB` and DisableRtcChecksum anyway, because AppleRTC can write those offsets even without hibernation.
- **Hibernation on the ProBook is high risk.** Any hibernation fallback there probably needs `AppleRtcRam` + `rtc-blacklist`, and the BIOS settings should be noted before trying, since each failure reset CMOS on the 840 G8.
- **005 is a likely sign of a hibernation attempt.** If the ProBook shows 005 after a sleep, suspect hibernatemode ≠ 0 or `standby`/`autopoweroff` hibernating, rather than Deep Idle itself.

### Gaps
- Whether the ProBook 4 G1i (X72 BIOS) uses the same CMOS offsets for its settings is unverified.
- `AppleRtcRam` + `rtc-blacklist` on an HP has no reported result yet.

## 5. HP USB/XHCI wake (GPRW/UPRW/_PRW 0x6D) instant-wake fixes

### Takeaway
On HP Intel laptops GPE 0x6D is the PCH PME GPE shared by XHCI, LAN and others, and `_PRW` returning `{0x6D, 0x04}` is the usual cause of instant wake under S3. The standard fixes are a GPRW (or UPRW/LANC) → XPRW rename plus SSDT-GPRW, with a separate `XHC._PRW` patch when XHC doesn't call GPRW.

Under Deep Idle the picture differs. The 840 G8 with S0ixStandby showed GPE **0x6D armed during the halt** alongside 0x69, 0x6E and 0x6F, with no reported instant-wake problem. Neutering 0x6D is therefore not a prerequisite for S0ix there.

### Cited Findings
- Dortania instant-wake fix:
  - Reroute GPRW/UPRW/LANC to a new SSDT.
  - Use SSDT-GPRW + "GPRW to XPRW" if the DSDT has `Method (GPRW, 2`, SSDT-UPRW if it has `Method (UPRW, 2`, or SSDT-LANC if it has `Device (LANC)`. "Do not use all these patches at once."
  - Diagnose with `pmset -g log | grep -e "Sleep.*due to" -e "Wake.*due to"`. "Wake … due to XHC" suggests a GPRW patch is needed.
  - Disable Wake on LAN/USB in the BIOS first.
  - [Dortania instant wake](https://dortania.github.io/OpenCore-Post-Install/usb/misc/instant-wake.html)
- HP EliteBook 850 G7: patched each `_PRW` (0x6D…) to XPRW individually, and needed a separate patch because "XHC._PRW does not use method GPRW". — [InsanelyMac 850 G7](https://www.insanelymac.com/forum/topic/361826-solved-need-help-fixing-wake-on-the-hp-elitebook-850-g7/)
- A German forum thread says "0x6D wird u.a. von LAN und USB verwendet" (0x6D is used by LAN and USB, among others). — search snippet of [hackintosh-forum.de thread 55468](https://hackintosh-forum.de/forum/thread-pdf-export/55468)
- 840 G8 under Deep Idle with SSDT-LIDWAKE: "Wake GPEs armed during halt" = "GPE 0x69, 0x6d, 0x6e (EC), 0x6f". — [FINDINGS §12.2](https://github.com/labrouss/S0ixStandby/blob/main/docs/FINDINGS.md)
- ThinkPad L13 Yoga Gen 4 (S0ixStandby): "USB / XDCI-triggered wakes can leave the panel black (power and mode fine, no scanout) until a modeset". — [PLATFORMS.md](https://github.com/labrouss/S0ixStandby/blob/main/docs/PLATFORMS.md)
- Older HP guide: GPRW→XPRW "fixes wake on USB or power state changes", together with disabling Wake on LAN. — search snippet of [Hackintosh-HP-EliteBook-840-G4](https://github.com/XXCoreRangerX/Hackintosh-HP-EliteBook-840-G4)

### Inferences
- **Diagnose before patching 0x6D.** Under Deep Idle, a GPRW → `{0x6D, 0}` patch would also remove USB/XHCI wake (e.g. an external keyboard). Apply it only if `pmset -g log` shows `XHC`/`GLAN` instant or dark wakes. If an existing EFI already has SSDT-GPRW from S3-era guides, it is compatible with Deep Idle, but it disables those wake sources.
- **The Arrow Lake PME GPE may differ.** On Arrow Lake-H/Meteor Lake-class platforms the Type-C xHCI/TCSS sits on the SoC (00:0d.x) and can use a different `_PRW` path than the PCH XHC. Check every `_PRW` in the 8DEA DSDT/SSDTs rather than assuming 0x6D only.

### Gaps
- No HP S0ix-era source documents a 0x6D instant wake under Deep Idle specifically.
- I couldn't verify which GPE the ProBook 4 G1i XHCI/TCSS `_PRW` uses without its DSDT.
