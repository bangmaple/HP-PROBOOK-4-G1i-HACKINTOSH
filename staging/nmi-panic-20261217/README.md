# nmi-panic-20261217: "mp_kdp_enter() ... expected 16 acks but received 15" panics

Staged, NOT installed. Boot-args only (OCXE), one change per boot. No kext build is needed.

## Summary

- The panics happen when something takes a stackshot. A stackshot stops every CPU. Twice, one CPU did not answer within the kernel's 0.5 s + 0.5 s window, so XNU panicked.
- The word "NMI" in the panic is misleading. In this kernel a stackshot never sends a real NMI. Its "NMI" fallback is a second ordinary, maskable IPI. The NMI theories are ruled out: no IDT/NMI gate problem, no NMI blocked in SMM, no x2APIC NMI delivery bug. See the proof below.
- The real fault: now and then one CPU does not service ordinary IPIs for 0.5 s to more than 2 s. The same signature appears in 4 panics since 12-14: 2 stackshots, plus 2 `mp_rv_action() entry: 15 of 16 responses` rendezvous timeouts (one with HWPFix 1.1.1, one at boot 23 s). This kit does not prove which code or which state causes it (see "Root fault, not proven").
- The S0ixStandby EC filter (IDT swap) and `-s0ixidleoff` are cleared. The 03:17 panic boot never slept (panic header Sleep/Wake = 0), so there was no Deep Idle halt and no IDT swap. The 12-14 and 12-16 00:07 cross-call timeouts happened before both features existed. The EC filter copies the whole 4 KiB IDT (NMI gate and IST included) and runs only in the sleep active action, on the boot CPU.
- Trigger for panic 2: every shutdown on this machine stalls about 6 s (duetexpertd keeps `_ATXAppLaunchMonitor-appLaunch` os_transactions after SIGTERM). launchd then runs `spindump -shutdownstall`, which takes a stackshot. That gives 70 `.shutdownStall` reports, so each shutdown is one more chance to panic.

## Evidence chain (all read-only)

1. `evidence/panic-*.txt` (panic strings only, no UUIDs):
   - 12-16 22:09: pid spindump (capture-hidpi.sh), "NMI pending on cpus: 0 14", 15/16. Sleep/wake happened 14 min earlier with `-s0ixidleoff`.
   - 12-17 03:17:30: pid 2422 spindump, "System shutdown begun: YES", "NMI pending on cpus: 0 3", 15/16. No sleep in that boot.
   - 12-14 19:10: `mp_rv_action() entry: 15 of 16 responses` in an HWPFix 1.1.1 sysctl rendezvous.
   - 12-16 00:07: the same message at 23 s uptime (cpu_signal_handler). These two then report "received 1" after NMI. That is expected: on the panic path the NMI handler spins without acking while `panic_active()`.
   - The two rendezvous timeouts waited 2.0 s, computed as (cur - start) / 3.6864 GHz TSC = 4 x LockTimeOut. One CPU still did not answer.
2. `evidence/kernel-disasm.txt` (25G342 kernel, `otool -tV`):
   - `i386_send_NMI` sends a real NMI only if the NMIPI flag (`__bss`, starts at 0) is set. Otherwise it sends a normal IPI on vector base+0xE.
   - `mp_kdp_enter` sets that flag only for debugger op 3 (panic) or op 4 (debugger).
   - `stack_snapshot_from_kernel` calls `DebuggerTrapWithState` with op 1 (stackshot). So the stackshot "NMI" was another maskable IPI, and "NMI pending on cpus: 0 3" only lists CPUs that had not answered the first IPI within 0.5 s.
   - `LockTimeOutTSC` = 0.5 s (0x1DCD6500 ns), which matches the 1843200000 ticks at 3.6864 GHz. The `slto_us` boot-arg overrides it (64-bit field).
3. `evidence/launchd-disasm.txt` (/sbin/launchd x86_64):
   - The boot-arg `launchd_shutdown_report_timeout=` overrides `ShutdownReportTimeout`.
   - When the value is 0, the stall-report timer is never created: no "Generating shutdown stall report", no spindump. launchd itself sets 0 for BaseSystem and Restore, so 0 is a supported value.
4. Shutdown stalls: the 30 reports of 12-16/12-17 were decoded without spindump (base64 + zlib, then strings). All 30 contain duetexpertd. The log at 03:07:52 shows duetexpertd with 5 os_transactions left after SIGTERM. shutdownNoReturn was at 03:07:51.2 and the report at 03:07:57.
5. Unified log: kernel logging stops about 50 s before each panic (03:16:38 vs 03:17:30; 22:02 vs ~22:08), so no per-CPU activity survives. The panic reports contain no stackshot ("no on disk ... panic stackshot found").
6. Upstream XeGfx (src/boot-logo/tree/gpu/xegfx/README.md, xg_kext.cpp:1590) reports the same open bug on Arrow Lake: "one CPU keeps interrupts off for over half a second ... does not answer a rendezvous". Its note says "xegfx.irqoff_check=0 turns the checker off: N-290 passed with it, is its 20 ms wakeup the fix?". This OCXE runs with `xegfx.irqoff_check=0`, the checker OFF.

## Root fault, not proven

These are ranked hypotheses, not findings:

1. **An idle CPU does not wake on an ordinary IPI** and only runs again at its own next timer deadline. This fits:
   - random CPUs (0/14, 0/3) and stall lengths from 0.5 s to more than 2 s;
   - two CPUs late at once;
   - one of them answering 0.5 to 1 s later;
   - no TLB-shootdown panics (XNU skips idle CPUs there);
   - upstream's "20 ms wakeup" observation.
2. **A long interrupts-off section in a kext.** The XeGfx spin mutexes are bounded at 150 ms by `xg_spin_note`, but non-spin work inside a spin section is not checked while `irqoff_check=0`. Display or GPU activity coincides with 3 of the 4 events: hidpi capture, shutdown, and boot at 23 s.
3. A CPU stalled in a long MMIO or I/O read.

Ruled out: SMM, NMI delivery, wrong APIC mapping (IOReg cpus @APIC-ID equals logical-cpu-id), the IDT swap, and idleoff.

## Fixes, one per boot (OCXE)

| step | command | what it does | risk |
|---|---|---|---|
| 1 | `zsh install.sh nostall on` | `launchd_shutdown_report_timeout=0`: launchd no longer runs spindump at shutdown. This removes the trigger of panic 2. | Shutdown-stall diagnostics stop. Shutdown itself is unchanged (SIGTERM 5 s, then SIGKILL). |
| 2 | `zsh install.sh slto on` | `slto_us=2000000`: XNU lock/IPI timeout goes from 0.5 s to 2 s. The stackshot window becomes 4 s and the rendezvous wait 8 s, so other stackshots (hang reports, sysdiagnose) and rendezvous survive short stalls. | A real deadlock freezes 2 s before it panics. It does not fix stalls longer than the window. TLBTimeOut follows it. |
| 3 (optional test) | `zsh install.sh irqcheck on` | Removes `xegfx.irqoff_check=0`, so the XeGfx 20 ms watchdog runs again. Upstream saw the rendezvous panic stop with it. If an XeGfx irq-off section lasts over 100 ms, the panic names it ("xegfx: cpu N has had interrupts off ..."). | A 20 ms wakeup costs idle and S0ix power. It can turn a silent 100-500 ms irq-off into a named panic, which is a diagnosis, not a regression. |

Boot-args after steps 1 and 2: 776 + 50 = 826 bytes, under the 1023 kernel limit. `install.sh` refuses anything over 1000.

Install: `zsh ~/hackintosh/usb/nmi-panic-20261217/install.sh nostall on`, reboot, verify, then the next step. To use OC instead of OCXE, set `PROFILE=OC` after OCXE has been verified.

## Verification

- `zsh install.sh status`: the tokens must appear in both the config and the running boot-args.
- Step 1: after the next shutdown, no new `/Library/Logs/DiagnosticReports/shutdown_stall_*.shutdownStall`. `log show --start '<shutdown time>' --predicate 'process=="launchd" AND eventMessage CONTAINS "stall"'` must not show "Generating shutdown stall report".
- Step 2: `sysctl -n kern.bootargs | grep -o 'slto_us=[0-9]*'`. A future mp_kdp/mp_rv panic would print 7372800000 ticks (2 s) instead of 1843200000.
- All steps: no new `Kernel-*.panic` with mp_kdp_enter or mp_rv_action. Never run spindump to test this (hard rule).

## Rollback

`zsh rollback.sh` removes `launchd_shutdown_report_timeout` and `slto_us` and puts `xegfx.irqoff_check=0` back. Each step also has its own `off`. For one boot only, delete the token in the OpenCore picker. Config backups are in `~/hackintosh/backups/config-OCXE-nmipanic-*.plist`.


## Part 2 (12-17 later): naming the quiet CPU, and a targeted fix

Installed so far (by the user): nostall in OC+OCXE, slto_us=2000000 in OCXE.

### Code evidence for hypothesis 1 (idle CPU slow to take an IPI)

All from the 25G342 kernel disassembly plus a CPUID read from userland on all 16 CPUs (`cpuid` is unprivileged; 32 threads, 2M samples each).

1. **How XCPM idles** (`_xcpm_idle`). It arms MONITOR on `xcpm_cpus[cpu]+0x40`, then runs MWAIT with EAX = the hint from `xcpm_cstate_table` and ECX = 1. ECX = 1 makes an interrupt wake the core even with IF=0, so an IPI should end the MWAIT.
2. **IPIs to idle CPUs are rare.** Ordinary wake-ups (`pmCPUExitIdle`) write the monitored line instead of sending an IPI. A real IPI reaches an idle CPU almost only from a rendezvous, `mp_cpus_call`, or a stackshot. That is exactly the set of operations that panicked.
3. **Idle CPUs have no local timer.** `xcpm_idle` moves the timer queue of every idle CPU other than 0 to CPU 0 (`timer_queue_migrate_cpu`). An idle CPU that misses an IPI has no local deadline to wake it, which fits stalls of more than 2 s.
4. **The C-state table comes from the Ice Lake spoof.**
   - The spoofed model 0x7E hits the `_xcpm_bootstrap` case that sets `xcpm_cpu_model` to 0x20000 or 0x40000.
   - Both models use a 9-entry table: C10 0x60, C9 0x50, C8 0x40, C7s 0x33, C7 0x31, C6 0x20, C3 0x10, C1E 0x01, C1 0x00. All entries are enabled; the only difference is the thresholds.
5. **The hardware does not list several of those hints.** CPUID.05H:EDX, as measured:
   - P and E cores: 0x10102020, i.e. C1 x2, C3 x2, C5 x1, C7 x1. That covers hints 0x00/0x01, 0x20/0x21, 0x40 and 0x60. There is no 0x10, no 0x3x and no 0x50.
   - LP-E cores (APIC 0x40 and 0x42, no L3): 0x11112020. These add 0x30 and 0x50, but still have no 0x31/0x33.
   - So XCPM asks every core for sub-states it does not list (C7 and C7s on all cores; C3 and C9 on P and E cores). The SDM calls this model-specific behaviour.
   - **Not proven:** that an unlisted hint delays the IPI wake. The probe below settles it.
6. **Upstream fits too.** XeGfx upstream saw the rendezvous panic stop with a 20 ms periodic wakeup, which keeps cores out of long deep idle.

The other hypotheses still stand: interrupts held off in a kext, or a CPU stuck in a long MMIO read. The probe separates them using the interrupted RIP: an idle path (`xcpm_idle`/`machine_idle`) versus a kext spin site.

### Step 4 (diagnostic): `zsh install.sh probe on`

Adds IPIProbe.kext 1.0.0 (Lilu plugin, sha256 `74cecdb5fb81d550...`, source in `diag/src`, built twice with identical sha by `diag/src/build.sh`) plus the boot-arg `ipiprobe=1000`.

How it works:
- Without the `ipiprobe=` boot-arg the kext does nothing: no symbols are resolved and no timer runs. `-ipiprobeoff` turns the whole plugin off.
- Every 1 s it sends `mp_cpus_call(NOSYNC)` to each CPU that has no probe still outstanding. NOSYNC never waits: the disassembly shows that only SYNC and ASYNC spin. A CPU that is still pending is skipped, so the probe holds at most one call per CPU and cannot cause a timeout itself.
- When the call finally runs on a late CPU (late means >= 50 ms; set `ipiprobe_late=<ms>` to change it), the kext records:
  - the latency;
  - the interrupted RIP, its IF bit and up to 6 frames, read from `%gs:0x28` cpu_int_state with `ml_nofault_copy`;
  - that core's C6+C7 residency share since its previous probe (MSR 0x3FD/0x3FE, read with `rdmsr_carefully`);
  - CPUID 0x1A and 0x05.
- A CPU still pending is logged once per second as "has not answered for N ms".
- Output goes to the kernel log (`IPIProbe: LATE cpu N <P|E|LP-E> ...`) and to the ioreg properties of `IPIProbeSvc`: Status, PerCPU, Late, "XCPM C-states" (the live table) and Package (PC2..PC10 residency). It is paused across system sleep.
- Cost: 15 IPIs per second.

Read it with `zsh diag/report.sh`, which resolves the RIP and frames to kernel and kext symbols.

How to read the results:
- **Late CPUs whose RIP is in `xcpm_idle`/`machine_idle`/`processor_idle`, with deep idle near 100 %:** confirms hypothesis 1. Do step 5.
- **A RIP in a kext:** that kext held interrupts off. Fix that kext instead.

### Step 5 (fix candidate, kill switch): `zsh install.sh cstates conform`

This adds the stock XNU boot-arg `cstates=330`. `xcpm_monitor_init` parses it into `cstatemask` and clears the enabled flag of table entries; I verified this in the disassembly.

- **Bit mapping for the 9-entry table:** bit1 C1E, bit2 C3, bit3 C6, bit4 C7, bit5 C7s, bit6 C8, bit7 C9, bit8 C10. C1 is always kept.
- **330 = 0x14A** keeps C1E (0x01), C6 (0x20), C8 (0x40) and C10 (0x60). Every core type lists all four hints. C3, C7, C7s and C9 are turned off.
- **`cstates c6` = 10** keeps only C1E and C6. It is a test switch to see whether depth matters, and it costs real idle power.
- **Kill switch:** `zsh install.sh cstates off`, or delete the token in the picker.
- **Before you enable it,** check that the probe's "XCPM C-states" property shows that 9-entry table. If the table is different, the mask is wrong.

Power cost (estimated, not measured yet):
- C10 and C8 stay, so long idle and package C-states are unchanged.
- Idle predictions of about 115..265 us, which used C7/C7s, now use C6.
- Idle predictions of about 371..2600 us, which used C9, now use C8.
- To measure it, run `zsh diag/report.sh 10` idle on battery, once without and once with `cstates`, and compare PC8/PC10 % and per-CPU deep idle %. On AC you can also run `sudo powermetrics --samplers cpu_power -n 30 -i 2000`.

Order: one step per boot. Step 4 first, and collect at least one late event or a day without one. Then step 5 with the probe still on, so the before and after numbers come from the same tool. Rollback: `zsh rollback.sh` now also removes ipiprobe, IPIProbe.kext and cstates.

## Not done

- The duetexpertd stall itself was not fixed (an Apple daemon; the Siri Suggestions/App prediction transaction is held at SIGTERM). Step 1 makes it harmless.
- Part 1 needed no kext. Part 2's IPIProbe builds reproducibly (two builds, same sha256). Script hashes are in SHA256SUMS. `tests/selftest.sh` runs install and rollback against a synthetic plist and passes.
- The quiet CPU is now instrumented by IPIProbe (step 4). It is not installed, so nothing has been observed yet.
- The power cost of cstates=330 is estimated only. diag/report.sh measures it after install.
