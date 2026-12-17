# kext-audit-20261216 / S0ixStandby 0.10.50 (OCXE)

Nothing here is installed. `install.sh` is for you to run (no sudo). Make one change per boot.

## Source and reproducibility

* Installed OCXE kext 7de4dae9 = upstream labrouss/S0ixStandby **10e6f15 (0.10.5)** + HP patches 01/02 (`src/s0ix-plan/tree`) + 03 (`usb/s0ix-hint-20261216/03-*.patch`).
* Rebuilt here from `src/s0ix-plan/tree` + patch 03 → **7de4dae9a8446101…, identical** (gate passed). Work tree: `~/hackintosh/src/kext-audit/S0ixStandby` (base copy: `…/S0ixStandby-base`).
* New kext **0.10.50 = 54446824a7b026e5e9d371767a4a9e4adb355a505fc43d88a0458df2c864e3dc**. Two clean builds gave the same sha. `04-05-s0ixstandby-timers-idleoff-app.patch` applied to a fresh copy of the base also gives 54446824.
  * Build command: `make` in the tree (MacKernelSDK in-tree, Xcode CLT clang 21).
  * New imports: `_cpu_number`, `_pmCPUControl`, `_real_ncpus` (com.apple.kpi.unsupported, verified in the xnu `Unsupported.x86_64.exports`) and `_nanoseconds_to_absolutetime` (kpi.mach; VoodooHDA/VoodooI2C/itlwm import it too).
* App 0.10.50: the installed app is 0.10.4, and upstream app/ and macos/ did not change between 0.10.4 and 0.10.5, so the source matches. SwiftPM builds are **not** bit-reproducible (two clean builds gave different binaries), so the app sha in SHA256SUMS is for this one build only.

## Upstream

Upstream HEAD is de01e73 (0.10.7, 2026-12-16). Since 0.10.5 there are two commits, 0.10.6 and 0.10.7, and both only touch the SATA Slumber code (`-s0ixsataslumber`). This machine is NVMe-only and that flag is off, so **nothing relevant is missing**. Nothing was ported.

## Findings (ranked by expected S0ix/battery impact)

1. **Lead for "package PC0 during the halt": the other CPUs are never moved from halt to off in Deep Idle.** Proven from source; the effect on this machine has not been measured.
   * xnu `acpi_sleep_kernel` (S3) calls `pmCPUExitHaltToOff()` for every non-boot CPU before sleeping.
   * `acpi_idle_kernel` (Deep Idle) does not. Its comment says slaves "are expected already to have been offlined in the deepest C-state", which holds on real Macs.
   * Here the boot core reaches CC7 99 %, yet PC2/PC6/PC10 stay at 0 %. That pattern means some other core is not deep.
   * vikenzo196/S0ixSleep runs this same loop before its Deep Idle wait (`debug.s0ix.idle_off`). On Raptor Lake it reports PC10 up to 99.9 % with all cores in C10.
   * Wake is the same in both paths: IOCPUSleepKernel restarts the CPUs with `processor_wake` (INIT/SIPI). The xnu source was read: `osfmk/i386/acpi.c`, `iokit/Kernel/IOCPU.cpp`.
   * → patch 05 (**opt-in**).
2. **S0ixStandbyApp: about 5 s of CPU every 2 minutes, around the clock.** Proven.
   * Every refresh runs `pmset -g log`. That log is 17 MB / 76k lines here, and `pmset` alone costs 2.8 s of CPU.
   * The parse then compiles an `NSRegularExpression` once per line (2.0 s in a benchmark on this log).
   * On top of that it runs kextstat, nvram and `s0ix-suggest.sh` (an `ioreg` of every PCI device).
   * Measured: the process used 64 s of CPU in the first 10.4 min after boot, then 10 s per 2.5 min. That fits the "96 % CPU" sighting: a burst at each refresh. It also runs during dark wakes.
   * → app 0.10.50.
3. **Kernel periodic timers: small cost, and they cannot block the halt.** Proven.
   * The live report runs every 10 s forever (ARL PMC MMIO read + OSArray/strings + setProperty). The battery/EC check runs every 60 s.
   * The AC timer is off (`-s0ixacnortc`). The Wi-Fi, scan and GPU timers stop after boot.
   * During the Deep Idle halt no timer can fire: `acpi_idle_kernel` cancels the deadline (`setPop(0)`). They only run while awake and during dark wakes. No IPI or mp_rendezvous anywhere in the kext. Per-core MSRs are read only on the boot CPU at the quiesce/active actions.
   * → patch 04 (60 s + 25 % leeway; on by default, kill switch).
4. **Diagnostic boot-args cost: negligible.**
   * `-s0ixpcidump`: one PCI scan 60 s after boot, 68 PMC LTR words copied at each halt, decoding at wake. Under 0.1 ms per sleep, nothing periodic. It can stay or go.
   * `-s0ixd3`, `-s0ixwifipm`: beneficial (device D3).
   * `-s0ixnogpureset`: no cost.
5. Code review, no action needed.
   * `stop()` cancels the timers before removing them. The kext is never unloaded (OC injection).
   * Platform actions do only port I/O, MMIO and MSR reads with interrupts off, no locks and no allocation.
   * `onSleep()` (IOPlatformSleepAction) reads an IOPMrootDomain property, which takes the registry lock. This is upstream code, the risk is low, and it was left as is.

## Fixes staged

| # | What | Default | Kill switch / enable |
|---|---|---|---|
| 04 | Live report period 10 s → 60 s. The first 30 s stay at 10 s for the ARL PMC setup. Live and battery timers get 25 % leeway (`setTimeout(kIOTimeOptionsWithLeeway)`). ioreg `Live report period` | on | `-s0ixfasttimers` (old 10 s, no leeway); `s0ixlivems=<1000..600000>` |
| 05 | At the Deep Idle quiesce action (sleep type 7 only), `pmCPUExitHaltToOff(cpu)` for every non-boot CPU, exactly as the S3 path does. The function isn't a KPI: it is located near the exported `pmCPUControl` by its 81 code bytes, with rip-relative displacements masked, and a **unique** match is required. Otherwise the property says "off: … not found" and nothing is called. ioreg `Deep Idle CPUs off`, `Deep Idle CPUs off last sleep` (count, rc) | **off** | **`-s0ixidleoff`** (opt-in) |
| app | `pmset -g log` is cached until the next sleep/wake or for 15 min. Compiled regexes are cached. Irrelevant lines are skipped before the regex. Timer 120 s → 300 s with 60 s tolerance | on | `defaults write com.labrouss.S0ixStandbyApp legacyRefresh -bool YES`, relaunch |

Risks:
* 04: none known. It only changes the timer cadence of awake-only reports.
* 05: medium. It changes the CPU state before every Deep Idle halt. The worst case is a hang at sleep or at wake: the power button or a hard reset gets out, then boot without the flag. It only runs with the boot-arg set.
* App: low. Its History/status line may lag up to 15 min if a power event isn't seen.

## Install order (one per boot)

1. `bash install.sh app`: no reboot, any time. Afterwards `ps -o pcpu,time -p $(pgrep -x S0ixStandbyApp)` should grow by about 1 s per 5 min. If you don't need the app, just quit it or remove it from login items.
2. `bash install.sh kext`, then reboot OCXE. Check: `ioreg -rd1 -c S0ixStandby -w0 | grep -E 'HP patches|Live report period|Deep Idle CPUs off'`. Expect "60000 ms, leeway 25%" and "off (opt-in …)".
3. `bash install.sh idleoff on`, then reboot OCXE. Check that `Deep Idle CPUs off` = "armed: … pmCPUControl-224, 16 CPUs".
   * Then run the battery lid test: `zsh ~/hackintosh/usb/s0ix-hint-20261216/sleep-cores.sh before`, sleep 10+ min, wake, `… after`.
   * Look at `Last halt C-state percent` (PC2/PC6/PC10) and `Deep Idle CPUs off last sleep` (rc 0x0, 15 CPUs).
   * Success = PC2+ above 0 / PC10 > 0 and lower drain. If the sleep or wake hangs: power button, boot OC or remove the flag (`install.sh idleoff off`).

Expected effect: 04 is marginal (fewer awake wakeups; nothing changes inside the halt). The app fix saves about 4 % of one core around the clock and its bursts in dark wakes. Patch 05 is the only change here that can move the package out of PC0 during the halt (speculative until measured).

## Rollback

* `bash rollback.sh kext`: back to 7de4dae9 and removes `-s0ixidleoff`.
* `bash rollback.sh app`.
* Without file changes: drop `-s0ixidleoff`, add `-s0ixfasttimers`, or boot the OC profile (untouched).

## Forks considered

The fork list comes from the GitHub API. Commits ahead and behind were computed locally with `git fetch` of each fork's HEAD against upstream de01e73 (2026-12-16).

| Repo | Ahead / behind upstream | Last push | Notes / used? |
|---|---|---|---|
| [labrouss/S0ixStandby](https://github.com/labrouss/S0ixStandby) | upstream (38 stars, 13 forks) | 2026-12-16 | base; 0.10.6/0.10.7 SATA-only, not needed |
| [agostino64/S0ixStandby](https://github.com/agostino64/S0ixStandby) | 3 / 62 | 2026-12-02 | adds DeepIdleInputWake (already installed, separate kext, another agent's scope) + old SATA PM; nothing to port |
| [Inward-dev/S0ixStandby](https://github.com/Inward-dev/S0ixStandby) | 0 / 71 | 2026-11-24 | stale mirror, no own commits |
| macintelk, blackmailswitch, khangthk, coolchenK, Thatisjigen, ekin678, ann0see, aditdotid, keenerdavid18, KoalafiedDev, tiwarisatyadeep /S0ixStandby | 0 / 8–106 | 2026-11-05 … 12-12 | mirrors, no own commits |
| [vikenzo196/S0ixSleep](https://github.com/vikenzo196/S0ixSleep) (independent, Lilu, 54 commits, 0.1.8, 2026-11-30) | n/a | 2026-11-30 | Raptor Lake Galaxy Book3 Ultra, own S3-route wait + experimental Deep Idle; **ported idea: other CPUs halt→off before the Deep Idle halt (patch 05)**; its HPET comparator fix is already in our build; L1.2 already on NVMe |

I didn't find a separate "MateBook MTL" S0ixStandby repository through search. No other active fork with Meteor Lake or Arrow Lake code was found. Our ARL PMC/LTR tables (patches 01–03) are the only ARL-specific S0ixStandby code.

Sources: GitHub API forks list of labrouss/S0ixStandby; `git fetch` of each fork; xnu main `osfmk/i386/acpi.c`, `iokit/Kernel/IOCPU.cpp`, `osfmk/i386/pmCPU.c`, `config/Unsupported.x86_64.exports`; S0ixSleep `kern_s0ix.cpp` (idleCpusOff) and README (Deep Idle section). Downloads: `~/hackintosh/downloads/s0ix-upstream-202612161801`, `s0ixsleep-*`, `xnu-ref-*`.
