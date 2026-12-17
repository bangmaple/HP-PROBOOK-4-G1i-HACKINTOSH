# s0ix-hint-20261216: why the boot core went "CC6 99 % -> 0 %" with the Ice Lake spoof, and what to fix next

Nothing here is installed. It targets OCXE (ProBook 4 G1i, Core Ultra 7 255H, Arrow Lake-H model 0xC5).

## Root cause of "CC6 99 -> 0": the meter, not the CPU

* S0ixStandby does **not** halt the CPU itself. Deep Idle halts through XNU `pmCPUHalt(PM_HALT_SLEEP)` and then XCPM, which chooses the MWAIT hint from the table for the spoofed model (`Cpuid1Data`). The kext only reads MSRs in IOPlatformQuiesceAction and IOPlatformActiveAction, just before and after the halt. Source: `S0ixStandby.cpp` callPlatformFunction/readHalt; upstream docs/SETUP.md "CPUID spoof and Deep Idle".
* The meter is **not** model-spoof dependent. It uses the raw `cpuid` instruction, and the OC spoof only changes what XNU stores. ioreg `CPU model` = 197 (0xC5) under the ICL spoof, so the same MSRs are read in both runs (CC6 0x3FD, PC2 0x60D, PC6 0x3F9, PC10 0x632). Patch 01 hard-wired **CC7 = 0 on Arrow Lake** (`out[1] = isArrowLake ? 0 : rdmsr(0x3FE)`).
* On Arrow Lake the P-cores, including the boot CPU (cpu0 = P-core), count deep idle (MWAIT C10) in **core C7 (0x3FE)**, not C6. The E and LP-E cores count it in C6. Proven on this machine:
  * Awake, `cpufreq --ior-cores` gives cpu0/1/10–13 (P): C6 0 %, C7 65–88 %; cpu2–9 (E) and cpu14/15 (LPE): C6 80–99 %, C7 0.
  * After the ICL sleep (17:04–17:18), `sysctl machdep.xcpm.deep_idle_last_stats` gives `CC7:99% C2:0% C3:0% C6:0% C7:0% C8:0% C9:0% C10:0%`.
* So with Comet Lake, XCPM stopped the boot core at C6 (CC6 99 %). With Ice Lake it reaches **CC7 99 %**, which is the deeper state, and the CC6 counter correctly reads 0. **The ICL spoof did what it should on the core side. Keep it.**
* The real problem is unchanged by the spoof: **the package stays in PC0 during the halt.** PC2/PC6/PC10 are 0 % in both runs, in both the meter and XCPM's own stats. The package cannot even reach PC2, so something outside the boot core stays active the whole time. It could be another CPU in C0/C1, or the GT/media not in RC6, which PC2 needs too. Neither the meter nor XCPM can see which. `sleep-cores.sh` (below) measures it.

## MWAIT hints: ARL vs the ICL/CML tables (task 2)

* Raw CPUID.5 EDX = `0x10102020` (`machdep.cpu.mwait.sub_Cstates` 269492256; leaf 5 isn't spoofed). Valid hints are 0x00, 0x01 (C1/C1E), 0x20, 0x21 (C6), 0x40 (C8) and **0x60 (C10)**. There is no 0x3x (C7) or 0x5x (C9) sub-state. Tiger Lake/ICL report 0x11121020, which also has 0x30/0x31/0x50.
* Linux intel_idle has no ARL entry, so ARL-H uses ACPI `_CST`. The MTL table is C1E 0x01, C6 0x20, C10 0x60, all valid on ARL ([intel_idle.c](https://github.com/torvalds/linux/blob/master/drivers/idle/intel_idle.c)). Linux perf cstate maps ARL-H to `adl_cstates`: core C1/C6/**C7**, pkg C2/C3/C6/C8/C10 ([cstate.c](https://github.com/torvalds/linux/blob/master/arch/x86/events/intel/cstate.c)). So 0x3FE is a documented ARL counter.
* XCPM is closed source, so the exact table is not proven. The evidence is that its ICL deep-idle hint gives CC7 99 % on the boot core, which is what hint 0x60 (C10) gives on a P-core. It did not fall back to C1. A hint ARL lacks (0x3x/0x5x) would not have produced CC7 99 %.
* **A forced-hint patch is not warranted.** S0ixStandby does not own the halt, and the hint already reaches the deepest core state. Replacing XCPM's halt with a private MWAIT loop would add risk to every wake and would not move the package off PC0. No such patch was built.

## What is staged

| File | sha256 | What |
|---|---|---|
| `S0ixStandby.kext` | `7de4dae9a8446101e8ce09c03234115314edf7208110572920120bd935687185` | dfb5f163 (01+02) + **patch 03**. Built twice: identical. The patch on a fresh copy of `src/s0ix-plan/tree` gives the same sha. The unmodified tree in `src/s0ix-hint/tree` rebuilds dfb5f163 exactly (reproducibility gate). `nm -u` imports unchanged. Version string stays 0.10.5, like 01/02; identify it by sha and the `HP patches` property |
| `03-s0ixstandby-arl-cc7-leaf5.patch` | SHA256SUMS | `patch -p1` in a copy of `src/s0ix-plan/tree`, then `make` |
| `tools/s0ix-cores` (+ `.c`) | SHA256SUMS | userspace pmtelemetry IOReport snapshot `save` / `diff`: per-CPU C0/C6/C7, PKG C2–C10, PKG_IA_C0_ANY, **PKG_GT_C0_ANY**, LLC flushed. No root, no MSR access |
| `sleep-cores.sh` | SHA256SUMS | `before` / `after` wrapper that saves to `results/` |
| `install-s0ix-hint.sh` | SHA256SUMS | `status`, `install [OCXE]`, `rollback [OCXE]`. Backs up the kext and config, checks sha256, runs ocvalidate. Tested on a scratch EFI copy: install then rollback gives dfb5f163 again, "No issues found" |

Patch 03 (S0ixStandby.cpp only):
* On ARL, CC7 (0x3FE) is read in the halt window and in the boot probe. Kill switch: `-s0ixnoarlcc7` gives the old behaviour.
  * Safe to read: Apple pmtelemetry reads `MSR_IA32_CORE_C7_RESIDENCY` on all 16 CPUs (P/E/LPE) each sample, XCPM reports CC7, and Linux lists it for ARL-H.
  * The boot probe still reads every MSR once at start, so a fault would show at boot, not inside the halt.
* New ioreg property `ARL MWAIT leaf 5`: the raw EDX/ECX and the list of valid hints. Expect `EDX 0x10102020, ECX 0x3; hints: 0x00 0x01 0x20 0x21 0x40 0x60`.
* `HP patches` now ends with "03 ARL boot-core CC7 + raw CPUID leaf 5".

Proven vs speculative:
* Proven: the CC6 -> CC7 explanation (XCPM stats, per-core IOReport, Linux tables); the raw CPUID model 0xC5 under the spoof; the reproducible build.
* Not run on hardware: patch 03 itself.
* Speculative: what holds PC0 during the halt (another core in C1, the GT, or both). `sleep-cores.sh` answers it.

## Steps (one change per boot)

1. **No boot needed first:** measure the cause of PC0 on the current install (ICL spoof, dfb5f163). On battery, Ethernet unplugged:
   `zsh ~/hackintosh/usb/s0ix-hint-20261216/sleep-cores.sh before` → close the lid for 10+ min → wake → `zsh ~/hackintosh/usb/s0ix-hint-20261216/sleep-cores.sh after` within 10 min.
   Read it:
   * Any CPU with C0+C6+C7 well below ~99 % spent the rest in C1 and holds PC0. That points at XCPM's offline-CPU halt on E/LPE cores, or a CpuTopologyRebuild layout issue.
   * `PKG_GT_C0_ANY` high means the GT/media is not in RC6 at sleep. That points at XeGfx suspend (the GT1/RC6 restore).
   * The window includes dark wakes, so compare with `Last halt TSC ticks`.
2. Optional, a meter fix only: `bash ~/hackintosh/usb/s0ix-hint-20261216/install-s0ix-hint.sh install OCXE`, then reboot OCXE. Verify:
   `ioreg -r -c S0ixStandby -w0 -d1 | grep -E 'HP patches|ARL MWAIT leaf 5|ARL C-state probe'`
   After a sleep, `Last halt C-state percent` should show `CC7 (boot core)` ≈ 99, matching `machdep.xcpm.deep_idle_last_stats`.
   * OC still has meter B a882c650. The installer refuses OC by design; keep OC as the fallback.
3. Rollback: `bash ~/hackintosh/usb/s0ix-hint-20261216/install-s0ix-hint.sh rollback OCXE` (dfb5f163 from the backup), or boot OC. Without reinstalling, the boot-arg `-s0ixnoarlcc7` turns patch 03 off.

## Ice Lake spoof: keep it

* Core: CC6 99 % (CML) → CC7 99 % (ICL). That is the deeper state, and it is what upstream measured on TGL/RPL before PC10 worked.
* Awake: package PC2 went from 0–2 % (CML, 12-16 plan) to **31.8 %** in a 3 s idle IOReport sample under ICL (17:2x).
* Sleep drain on AC can't be compared with the CML battery test. Repeat the battery lid test before drawing a power conclusion.
* Revert only if something breaks (boot, XCPM, CTR/HWPFix). In that case: Cpuid1Data back to `55060A00…` in OCXE (backup config in ~/hackintosh/backups).
