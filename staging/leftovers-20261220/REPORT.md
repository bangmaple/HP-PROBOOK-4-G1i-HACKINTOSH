# Leftovers 2026-12-20

## 1. VoodooHDA `TIMEOUT cad=2 ... first verb=0x200f0000`

Verdict: benign, self-inflicted speculative probe. HDMI audio is not affected. Fixed in VoodooHDA 3.7.5d3 (staged, not installed).

Evidence
- Persisted logs only reach back to the 22:44 boot (d1) and the 23:11 boot (d2). Both show the TIMEOUT (22:44:43.109, 23:11:17.632). Logs for 12-15..12-19 are gone (queries empty), so "longstanding" is confirmed only to d1, i.e. late-probe mode 2.
- 23:11 boot: VoodooHDA starts at +15.58 s. TIMEOUT at 17.632 (first late-probe tick, +2 s). XeGfx audio stage A1 powers the well (PWR_WELL_CTL2 0x0003fc0f) at 17.92. From 20.02 s the real probe ("late codec #2 (STATESTS 0x0004) id 0x8086281d") reads the id fine. At 42.67 s: setupIntelHdmi ok, 4 HDMI engines, "channels 2 -> 6".
- Cause: mode 2 of `lateProbeCodecs` (tranc/VoodooHDADevice.cpp) always ORs bit 2 into the probe mask ("also try address 2 directly"). The first tick happens ~0.3 s before XeGfx wakes the codec, so the vendor-id verb 0xf00/0 gets no response. `sendCommands` then waits 10 retries x 200 x 10 us (~20 ms) under `mLock` and logs the error.
- XeGfx needs no change: PW_2 is already on at A1.

Fix (d3): guess cad 2 only if STATESTS bit 2 is not set AND at least 4 passes (8 s) have elapsed since arming. The guess is quiet (`mSendQuiet`) with a single retry (`mSendRetries=1`). Real STATESTS-bit probes, the sink-scan defer and the HDMI path are unchanged. `debug.vhda_pm.version` is now 3.

Staged: `~/hackintosh/usb/vhda-d3-20261220/` (`kext/VoodooHDA.kext`, `build.sh`, `install-d3.sh`, `src-patch/voodoohda-d3-vs-d2.patch`, `SHA256SUMS`, `README.md`). Source tree: `~/hackintosh/src/vhda-d3-20261220/VoodooHDA`.
- VoodooHDA binary sha256 fd033ba3bfb002fdcc1a964d584c5ea03d3de4acba9be1915f61668206caf1d0 (version 3.7.5d3, marker `vhda-d3-20261220`)
- install-d3.sh sha256 0cd331e35691f367d45762a2ab86e2fe53e3f36e7377b601451f283ab5ef1153
- Lives in the Aux KC (/Library/Extensions + AuxiliaryKernelExtensions.kc).
- Installer: refuses unless the installed set is XeGfx 0.0.53/54/55, XeGfxDisplay 0.7.13, XeGfxAccel 0.1.29 and VoodooHDA d2/d3. It backs up to `/var/db/hp-vhda-d3-20261220`, builds the Aux KC in `/private/tmp`, verifies the new set (VoodooHDA 3.7.5d3) with `kmutil inspect`, then installs. Rollback is included. Syntax-checked and the verification regex tested against the live Aux KC. NOT run, since no sudo or reboot is allowed.

User commands
```
sudo bash ~/hackintosh/usb/vhda-d3-20261220/install-d3.sh install     # then reboot
/usr/bin/log show --boot --predicate 'eventMessage CONTAINS "TIMEOUT cad="'   # expect none
sudo bash ~/hackintosh/usb/vhda-d3-20261220/install-d3.sh rollback
```

## 2. 22:01 `GPU HANG`

Verdict: root cause is the CoreMonitor `debug.xegfx_gt*` sysctl poll hitting the BAR while the GT was in D3hot across a dark wake. That wedged the GT and broke the engine resets. The hang at 22:01:14 was the delayed result of that wedge. core18c fixes the cause and core19 (0.0.53, installed) contains it. It has not yet been exercised live after a sleep.

Timeline (extracts in `~/hackintosh/usb/leftovers-20261220/work/`; earlier analysis in `~/hackintosh/usb/sleep-wake-20261220/`)
- 22:00:41.000 system wake (ECWK). Only the lid was closed; XeGfx got `kIOMessageSystemCapabilityChange` and the GT stayed in D3hot.
- 22:00:42.9..45.3, every ~0.6 s from different threads: `*ERROR* gt:/render: MMIO unreliable (forcewake register returns 0xFFFFFFFF)!`. Same cadence as the CoreMonitor poll.
- 22:00:44.084 `GT0: Failed to reset GuC, ret = -60`. At 45.287-45.289 the rcs0/bcs0/ccs0 resets timed out with `RESET_CTL: ffffffff`.
- Lid opened at 45.287, WillPowerOn. XeGfx resume 45.324-45.613 OK (`resume rc 0 ... wedged 0x0`). HasPoweredOn 46.714.
- 22:01:14.090984 `GPU HANG: ecode 12:0:00000000` (render engine class, ctx 0). 14.091022 `Resetting chip for stopped heartbeat on rcs0`. 14.091316 `[ 6897.476612]: xnu[100076] context reset due to GPU hang`. GuC re-enabled at 14.110.
- The hang came 28.5 s after resume. This is the heartbeat catching an engine whose state or submission was lost in the wedged window. It is not a user workload; WindowServer logged nothing relevant.
- No seqno or context id is logged for this class of hang (`ecode 12:0:0`), so there is nothing more to extract.

Fix status
- The 22:01 kexts were core18/18b. core18c (0.0.52, installed ~22:41, backup `/var/db/hp-gpu-core18c`) wraps `xegfx_gt_sysctl`, `xegfx_gt_act_sysctl` and `xegfx_gt_min_sysctl` in `xg_pm_enter(0)`. When the GT is not in D0 they return EAGAIN/0 instead of reading the BAR (`gpu-core18c/67-xegfx-core18c.patch`). core19 (0.0.53, from 23:09/23:11) includes it.
- Since the 22:44 boot there has been no `GPU HANG`, no `MMIO unreliable`, and no sleep/wake cycle at all. A closed-lid or dark-wake sleep test is still needed to confirm.
- No XeGfx code changes were made.

## 3. kernel_task idle wakeups

Measurement (`top -l 3 -s 30 -o idlew`, files in `work/top.txt`)
- IDLEW is cumulative since process start. Consecutive samples continue the count and are marked with "+".
- kernel_task: 466595 at 23:34:37, 481611 at 23:35:07, 494616 at 23:35:37. That is +15016 and +13005 per 30 s, about 430-500 wakeups/s, or ~30 per second per logical CPU (16 CPUs). The mean since boot (23:11:09) is ~324/s.
- The machine was not quiet: load 3-4, then 25-30 from other agents. Under load IDLEW barely moves (544811 to 544826 over 40 s), because it counts wakeups from idle only. A clean number needs an idle machine.

Attribution of our timers (rates are upper bounds; whole set is about 2-4/s, under 1 % of kernel_task)

| Kext | Timer | Period | Leeway now | Notes |
|---|---|---|---|---|
| ThinkBookHWPFix 1.2.3 (OC) | thread_call_enter_delayed gPlCall / gDcCall / gBdCall | 30 s / 15 s (5 s after AC events) / 2 s (re-arm) | none | live `ticks=51/102/4` after 24 min, so BD is not at 2 s steady. dcFast/upTick are one-shot bursts after an AC change. |
| HWPFix HWP hook | no timer, runs inside XCPM hwp_request calls | ~3.9k calls/s, `enforce_fix` ~3.7k/s (`debug.hphwp.status` calls=6.23M to 6.31M in 20 s) | n/a | A wrmsr in XCPM's own context. It adds no wakeups, but it is the largest source of kernel-side work we own. |
| S0ixStandby 0.10.61 (OC) | IOTimerEventSource scan / wifi / ac / batt / gpu / live / sender / publish | 60 s, 30 s, 5 s, 30 s, 10 s, 10 s, 10-60 s, 0.5 s after an event | none | acTimer 5 s is the busiest, about 0.2/s |
| IntelHybridCores 0.5.4 (OC) | thread_call pwrTick, pl1Tick | 5 s each | none | occTick is 10 ms only inside a requested window |
| CpuTopologyRebuild | one-shots | 5 s, 20 s | none | |
| SMCHPSensors 1.2.2 (OC) | IOTimerEventSource | 1 s only while the SMC keys or `debug.smchps` are read; stops after `kIdleStopMs` | none | iStat/CoreMonitor reading keeps it at 1/s |
| HPECWake 1.2.4 (OC) | IOTimerEventSource | event-driven bursts (80/150/500 ms, 2 s busy) | none | no steady periodic timer |
| VoodooHDA d2/d3 (Aux KC) | poll timer | 10 s (2 s during the first 150 late-probe ticks); PM idle timer | 20 % already (`armPollTimer`) | already done in kext-audit x3k-a1 |
| IPIProbe 1.0.0 (OC) | thread_call + mp_cpus_call | `ipiprobe=` boot-arg | n/a | OFF: no boot-arg, "off (no ipiprobe=...)". Keep it that way (no cross-CPU rendezvous rule). |
| XeGfx (Aux KC, core19, not ours to edit) | irqoff checker 20 ms | disabled by boot-arg `xegfx.irqoff_check=0` | n/a | wdog 60 s per boot stage, trace 250 ms only with `xegfx.nvram_trace=1` (off) |
| XeGfx linuxkpi callouts | `callout_reset_sbt_on` -> `thread_call_enter1_delayed` (`shim/src/fbsd/xg_task.c:308-327`) | i915 heartbeat, retire, hangcheck, etc. | the `prec` argument is IGNORED, no leeway | Finding for the core19c agent: pass `prec` (or ~iv/8) as leeway. |
| ForbiddenItlwm | coex tick 113 ms / idle tick | not inspected (other agent) | | Likely the largest of the remaining timer sources. Report only. |

Conclusion: our own periodic timers (HWPFix, S0ix, IHC, SMCHPSensors, HPECWake, VoodooHDA) add up to about 2-4 wakeups/s. The ~430-500/s in kernel_task is dominated by something else: interrupt-driven wakeups (I2C/GPIO trackpad, GPU/XeGfx, Ethernet, Wi-Fi coex), the 113 ms ForbiddenItlwm tick (~9/s) and XeGfx i915 timers without leeway.

Leeway changes: none implemented, and nothing staged for item 3.
- `thread_call_enter_delayed_with_leeway` is exported by the x86_64 kernel (`nm -gU /System/Library/Kernels/kernel`). It is NOT in MacKernelSDK `kern/thread_call.h` and no installed kext imports it, so whether kexts can link it is unverified.
- The gain would be under 1 % of the wakeups and the changes would touch OC kexts (HWPFix, S0ix, IHC).
- If wanted later: IOTimerEventSource-based kexts (S0ixStandby, SMCHPSensors, HPECWake) can use `setTimeout(kIOTimeOptionsWithLeeway, interval, leeway)` (public KPI, MacKernelSDK `IOTimerEventSource.h:299`). Rebuild in the OC EFI kext set. The thread_call users (HWPFix, IHC, CTR) would need the private symbol resolved through Lilu.

User command for real attribution (needs sudo, run when the machine is idle for ~1 min):
```
sudo powermetrics --samplers tasks,interrupts,timer -n 1 -i 20000 --show-process-wakeups
top -l 3 -s 30 -o idlew -stats pid,command,idlew     # per-interval = difference between consecutive samples
```
