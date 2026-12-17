# "Non-monotonic time" panic, 12-17 (file Kernel-2026-12-17-163839.panic) — investigation

Read-only investigation, 2026-12-18. Nothing on the system was changed. Sources were fetched into
`~/hackintosh/downloads/xnu-tsc-20261218/` (xnu `acpi.c`, `rtclock.c`, `mp.c`, `model_dep.c`, `IOCPU.cpp`,
`IOPMrootDomain.cpp` from github.com/apple-oss-distributions/xnu main; Linux `tsc_sync.c`, `tsc.c`) and
`~/hackintosh/downloads/cputscsync-src-20261218/` (acidanthera CpuTscSync 17db149).

## 1. Panic inventory
14 panic files. Only one is "Non-monotonic time": `Kernel-2026-12-17-163839.panic`.
`Kernel-2026-12-17-120436.panic` is a different signature (`mp_kdp_enter() timed-out on cpu 1`).

```
panic(cpu 2 ...): Non-monotonic time: invoke at 0x827dbdc8ba7, runnable at 0x893e8c4b432 @sched_prim.c:3051
Last Sleep:           absolute           base_tsc          base_nano
  Uptime  : 0x00000827dbe0617e
  Sleep   : 0x000007417953fe9e 0x00001aad02652b01 0x0000073572b7f082
  Wake    : 0x0000073573a27073 0x00001b0d79f9de67 0x00000741845195b6
```
Kexts in that boot: CpuTscSync 1.1.2 (`-cputsbeta`), S0ixStandby 0.10.50, DeepIdleInputWake 1.1.1,
HWPFix 1.2.1, CPUFriend 1.3.0, CpuTopologyRebuild 2.2.1. The panic log only keeps the first 255
characters of boot-args, so it cuts off after `-s0ixd`. That boot used the OCXE profile, where
`-s0ixecfilter s0ixecignore=09` has been on since 12-17 02:1x (HP-NOTES line 1173).

## 2. What the "Last Sleep" table means (xnu model_dep.c `panic_display_times`, rtclock.c)
- `Uptime` is `mach_absolute_time()` on the CPU that panicked (CPU 2).
- `Sleep absolute` is `gIOLastSleepAbsTime`. IOPMrootDomain stamps it when system sleep starts.
- `Wake absolute` is `gIOLastWakeAbsTime`. IOPMrootDomain stamps it (`clock_get_uptime`) only after
  `getPlatform()->sleepKernel()` returns, and that happens after IOCPUSleepKernel has restarted every CPU.
- `base_tsc` / `base_nano` are not sleep and wake values. `rtc_nanotime_init()` copies the
  nanotime base before the rebase into the "Sleep" row and the base after the rebase into the "Wake" row.
  Deep Idle wake calls it through `rtc_sleep_wakeup(acpi_idle_abstime)`.

**Wake abs < Sleep abs is expected when the panic happens inside the wake path.** It doesn't mean the
clock went back 52 s. `gIOLastWakeAbsTime` (7926.15 s) is still the wake stamp from the previous
cycle (the 14:36:27 dark wake), so this wake never reached the stamp. The panic happened between the
CPUs restarting and `sleepKernel()` returning. acidanthera/bugtracker#1900 shows the same swapped
pattern in its Non-monotonic panics.

Decoded (TSC = 3.6864 GHz, `machdep.tsc.frequency`):
| quantity | value |
|---|---|
| previous Deep Idle entry (Sleep-row base_nano) | 7926.139 s |
| previous IOKit wake stamp | 7926.155 s (+15 ms) |
| this IOKit sleep stamp (14:37:12 maintenance sleep) | 7977.790 s (51.6 s later; pmset shows "45 secs" dark wake) |
| this Deep Idle entry = rebase base (Wake-row base_nano) | 7977.974 s |
| TSC between the two rebases | 414.3e9 ticks = 112.39 s, so 60.56 s of TSC sleep before pmCPUHalt returned |
| CPU 2 clock at panic (invoke) | rebase + 989.31 s |
| runnable stamp | rebase + 1453.38 s, i.e. **464.07 s ahead of CPU 2** (not 474) |

`mach_absolute_time = ns_base + (rdtsc - tsc_base) * scale` uses one global base, so a per-core TSC
difference shows up directly as a difference in absolute time. Some CPU (likely CPU 0, the CPU that
runs the wake path) had a TSC about 464 s * 3.6864e9 = 1.71e12 ticks ahead of CPU 2's TSC.

Timeline: the unified log was lost after 14:36:44, and pmset has no Wake entry after 14:37:14.
debug=0x100 kept the machine on the panic screen until it was forced off at 16:38, so the file time
is not the panic time. Because gIOLastWakeAbsTime was never updated, the panic happened during the
first real wake after 14:37. The +989 s and +1453 s are clock readings, not real time spent awake.

## 3. Which CPU stamps what (sched_prim.c, local copy downloads/xnu-sched-20261215)
`thread_invoke()` takes `ctime = recount_snapshot().rsn_time_mach` on **the CPU that switches to the
thread** (CPU 2), and panics if `ctime < thread->last_made_runnable_time`. `last_made_runnable_time`
is stamped by **the CPU that made the thread runnable**:
- `thread_unblock`: `mach_absolute_time()` on the waking CPU (sched_prim.c:828);
- the handoff path: `processor->last_dispatch` of the other processor (:3519);
- `thread_setrun`-side (:6533).

So the panic proves that two CPUs' TSC-derived clocks disagreed by more than 464 s.

## 4. How xnu handles TSC across Deep Idle and S3
- **Deep Idle** (`acpi_idle_kernel`): the boot CPU runs `pmCPUHalt(PM_HALT_SLEEP)`. On return it runs
  `rtc_sleep_wakeup(acpi_idle_abstime)`, which rebases the global nanotime using **CPU 0's** `rdtsc`,
  so the time slept is removed from uptime. **Then** it runs `IOCPURunPlatformActiveActions()`.
- **S3** (`acpi_sleep_kernel`): does `rtc_nanotime_init(acpi_sleep_abstime)`, again from CPU 0's TSC.
- **Non-boot CPUs:** during IOCPUSleepKernel they are halted and deactivated (`cpu_running = FALSE`).
  `processor_wake()` restarts them after `tracePoint(kIOPMTracePointWakeCPUs)`. When each one starts,
  `start_cpu`/`started_cpu` meet at a barrier and compare TSCs (`TSC_sync_margin`, default 0xFFF).
  In a RELEASE kernel this only `kprintf`s "Unsynchronized TSC" (it panics only in DEBUG builds).
  **xnu never corrects per-CPU TSC skew. It assumes the hardware TSCs are already in sync.**

## 5. CpuTscSync on this machine: what it really does (proven from source)
- The default method on 10.7+ is the tracepoint method. At `IOPMrootDomain::tracePoint(kIOPMTracePointWakeCPUs)`
  it calls `mp_rendezvous_no_intrs(reset_tsc_adjust)`, which writes `MSR_IA32_TSC_ADJUST = 0`.
- In IOCPUSleepKernel, `tracePoint(kIOPMTracePointWakeCPUs)` runs **before** `processor_wake()` restarts
  the other CPUs. `mp_cpus_call()` skips every CPU where `!cpu_is_running(cpu)` (mp.c ~1358).
  **So the write reaches only CPU 0. Offline CPUs are never synced.**
- It also runs **after** the `rtc_sleep_wakeup` rebase. If CPU 0's TSC_ADJUST is not zero at that
  moment, writing 0 moves CPU 0's TSC, and so CPU 0's absolute time, by `-TSC_ADJUST0` relative to
  every other CPU. That is exactly a one-CPU timebase jump. On Monterey+ this method can therefore
  create skew and can't remove it.
- `TSC_sync_margin` (any value) or `-cputsclock` selects the other method. It syncs on the first
  `clock_get_calendar_microtime()` after `IOHibernateSystemWake`, when every CPU is online, and zeroes
  TSC_ADJUST on all of them. This is why `TSC_sync_margin=0` fixed acidanthera/bugtracker#1900.
  lvs1974's build that set the margin internally did not fix it, because the method is chosen from the
  boot-arg. In xnu, `TSC_sync_margin=0` only turns off the start_cpu barrier/kprintf check.
- Zeroing TSC_ADJUST fixes skew only if the skew lives in TSC_ADJUST, meaning something wrote IA32_TSC.
  If cores lost TSC counts in hardware, TSC_ADJUST stays 0 and CpuTscSync does nothing.
- Dortania (ktext.html): CpuTscSync is "Needed for syncing TSC on some of Intel's HEDT and server
  motherboards". It doesn't recommend it for single-socket laptops. HP-NOTES records no reason it was added here.
- Linux (`tsc_sync.c`): the boot CPU forces TSC_ADJUST to 0 at boot ("[Firmware Bug] TSC ADJUST: CPU0 … force to 0").
  On resume (`tsc_resume` -> `tsc_verify_tsc_adjust(true)`), at idle and every 10 minutes, **each CPU**
  puts back its own recorded value ("TSC ADJUST differs … Restoring"). This was added in 2016 because
  "some BIOSes fiddle with TSC_ADJUST during suspend/resume". I found no Arrow Lake, Meteor Lake or
  Alder Lake specific report either way.

## 6. A second finding: the S0ixStandby EC filter runs after the rebase
`-s0ixecfilter`'s `ecFilterLoop()` runs inside `IOPlatformActiveAction`. In `acpi_idle_kernel` that
action runs *after* `rtc_sleep_wakeup()`. All the time the loop spends in MWAIT C10, swallowing
ignored EC events, therefore counts as **awake** uptime. Only the time until the first EC event counts
as sleep, which matches the 60.56 s TSC sleep. This is the first battery cycle with a long filter loop
(about 60 s to the first EC event, then up to about 24 min in the loop), and the panic came at the end
of it. This doesn't create cross-CPU skew by itself, because the TSC is global. But it is the one new
condition in this cycle: CPU 0 sat in C10 with IF=0 for a long time while the other cores stayed offline.

## 7. Verdict
**Proven:**
- The panic is a cross-CPU TSC skew of about 464 s that was present while IOCPUSleepKernel was waking the CPUs.
- The "wake < sleep" in the table is a stale wake stamp, not a clock going backwards.
- On this kernel, CpuTscSync's default method only writes CPU 0, and does it after the nanotime rebase.

**Not proven (two hypotheses, no data yet):**
- **H-A:** CPU 0's TSC_ADJUST was not zero at WakeCPUs, for example because firmware or microcode
  wrote IA32_TSC on S0ix exit. CpuTscSync zeroed it, which jumped CPU 0's clock by about 464 s.
- **H-B:** the non-boot cores' TSCs did not track CPU 0's across the long S0ix and EC-filter sleep.
  Nothing on the wake path corrects them: CpuTscSync's tracepoint method can't reach them, and xnu only logs.

Both hypotheses fit the numbers. Earlier short wakes in the same boot didn't panic, so CPU 0's TSC_ADJUST
was 0 at those wakes. That rules out a nonzero TSC_ADJUST left over from boot.

## 8. Fix (one change per boot, OCXE first)
1. **Add `-cputsclock`** to boot-args. `TSC_sync_margin=0` is equivalent for CpuTscSync; it is the
   upstream README wording and also turns off xnu's barrier check. boot-args is 896 chars now, so
   either fits under 1023. Effect: the CPU-0-only TSC_ADJUST write after the rebase stops, and all
   CPUs are zeroed once every CPU is online. This removes H-A. Verify by doing 5+ battery clamshell
   sleeps (including long ones) with no panic.
2. If the panic comes back: **remove CpuTscSync** (Kernel/Add Enabled=false, and drop `-cputsbeta`).
   Run the diagnostic below first so the decision is based on data.
3. A/B for H-B: one long battery sleep with `-s0ixecfilter` removed.
4. Separate from the panic: S0ixStandby could rebase after the filter loop, or run the filter before
   the rebase. Today uptime counts swallowed sleep time as awake time.

Rollback for each step: remove the boot-arg / re-enable the kext in the profile backup.

## 9. Diagnostic design (S0ixStandby is the natural host: it already has the quiesce/active hooks and records `tscAtQuiesce`/`tscAtActive`; HWPFix works too)
Expose results only through an ioreg property ("TSC diag" string). No sysctls, and never under debug.arlhwp.
- **Boot** (thread call, once): `mp_rendezvous_no_intrs` that reads `rdmsr(0x3B)` on each CPU → `adjBoot[i]`.
- **Before sleep** (kIOMessageSystemWillSleep, all CPUs online, once per sleep): a rendezvous that reads
  `adjPre[i]` plus `rdtsc`. The rendezvous entry barrier keeps the reads within microseconds, which
  is plenty to resolve skew measured in seconds. Store `tscPre[i] - tscPre[0]`.
- **IOPlatformQuiesceAction / IOPlatformActiveAction** (CPU 0 only, interrupts off; just 2 rdmsr + rdtsc,
  no logging): `adj0Quiesce`, `adj0Active`. `adj0Active` is the value CpuTscSync is about to zero at
  WakeCPUs. **adj0Active != 0 proves H-A**, and `-adj0Active / f` is the jump in seconds.
- **After wake** (the existing 300 ms thread call): one rendezvous that reads `adjPost[i]` and
  `tscPost[i] - tscPost[0]`. A |delta| above about 1 ms with `adjPost[i] == adjPre[i]` means the
  hardware TSC diverged (H-B). `adjPost[i] != adjPre[i]` means firmware wrote the TSC.
- Optionally also record a calendar (RTC) delta against the TSC delta, to see whether the TSC stopped during S0ix.
- Keep the last 8 cycles in a ring and publish them as one string from the thread call. No `IOLog`
  with interrupts off, and no rendezvous in the idle or interrupt path.

## Sources
- xnu: https://github.com/apple-oss-distributions/xnu (osfmk/i386/acpi.c, rtclock.c, mp.c, AT386/model_dep.c; iokit/Kernel/IOCPU.cpp, IOPMrootDomain.cpp)
- CpuTscSync: https://github.com/acidanthera/CpuTscSync (README warning re TSC_sync_margin=0)
- https://github.com/acidanthera/bugtracker/issues/1900 (same panic; TSC_sync_margin=0 fixed it for several users)
- Linux: https://github.com/torvalds/linux/blob/master/arch/x86/kernel/tsc_sync.c ; "x86/tsc: Validate TSC_ADJUST after resume" https://lkml.iu.edu/hypermail/linux/kernel/1612.1/04561.html
- Dortania: https://dortania.github.io/OpenCore-Install-Guide/ktext.html
