# ThinkBookHWPFix 1.1.9-hp (kext-audit 2026-12-16)

Base: installed 1.1.8-hp `83e34069` (EFI/OCXE and OC), source `~/hackintosh/src/gpu-dc/hwpfix-1.1.8`
(= `usb/gpu-dc-20261215/src`). Loaded from OpenCore Kernel->Add (OCXE/Kexts), not the Aux KC.

## Reproducibility
Lilu's plugin_start embeds `__DATE__` ("REL-118-2026-12-15"), so a plain rebuild differs in 81 bytes (date + UUID +
signature). With the date pinned it is byte-identical:
```
cd src && SOURCE_DATE_EPOCH=$(date -j -f '%Y-%m-%d %H:%M:%S' '2026-12-15 12:00:00' +%s) \
  MAC_KERNEL_SDK=~/hackintosh/src/S0ixStandby/MacKernelSDK LILU_DIR=~/hackintosh/src/S0ixStandby/Lilu/Lilu \
  OUT_DIR=/tmp/out bash build.sh      # unmodified 1.1.8 source -> 83e34069 (= installed)
```
1.1.9 built twice with `2026-12-16 12:00:00` -> `572fd742...` both times (Apple clang 21.0.0, Lilu 05001c3, MacKernelSDK
of src/S0ixStandby). New imports only: `IOService::getPMRootDomain`, `IOService::isInactive`, `gIOGeneralInterest`,
`thread_call_cancel` (all already imported by other loaded kexts: HPECWake, SMCProcessor, VoodooHDA).

Upstream (github.com/Fromnowon/ThinkBook-14-G7-IAH-Hackintosh, HEAD 2d95c35 2026-12-10) is still 1.1.1 - nothing to port;
our fork already fixes upstream's dangerous mp_rendezvous-in-sysctl bug.

## Findings (running system, boot 17:47, OCXE)
1. **Timers keep running across sleep (S0ix suspect, fixed).** Boot-args `hphwp_pl1/2=1024` and `hphwp_dc_pl4=120` arm two
   thread_calls: PL enforcer every 30 s (`MSR_PL ... ticks=16` at 8 min) and DC_PL4 every 5 s (`DC_PL4 ... ticks=90` at
   8 min = 5.3 s period), forever, on AC too. Neither stops on system sleep; the DC tick also walks the IORegistry
   (`getMatchingServices(AppleSmartBattery)`) and reads AppleSmartBattery properties. Over an 8 h lid sleep that would be
   ~5,800 + ~960 CPU wakes if Deep Idle lets thread_call timers fire (proof test: `sleep-ticks.sh before/after` on
   1.1.8 - if DC ticks grow ~sleep_s/5 during the sleep it is proven; until then this is the expected, not measured, part).
2. **XCPM hook cost (measured, not a sleep blocker).** `xcpm_set_pstate` hook: ~5,200 calls/s, ~2,900 `enforce_fix`
   wrmsr(0x774)/s at load ~3 (10 s sample). Cause: `arlhwp_epp=32` - XCPM/CPUFriend write their own EPP into 0x774 and the
   hook rewrites EPP=0x20 after ~56 % of calls (two HWP_REQUEST writes per XCPM update). No IPI/rendezvous, runs only on
   the already-awake core, ~0.5 % of one core. It does not wake idle cores. Setting EPP via CPUFriend data instead is
   not an option (EPPForce's author reports XCPM ignores CPUFriend's EPP on Arrow Lake) -> opt-in takeover mode below.
   Note EPP 32 is also forced on battery unless xegfx-hp-tune.sh changes it (it does for profile_batt).
3. Code review, no defect found: no runtime mp_rendezvous (only the one-time boot probe), sysctl writes root-only, MSR
   writes via wrmsr_carefully with lock-bit checks for 0x610/0x601/0x65C, MMIO guarded by IOLock (thread context only),
   DC_PL4 under its own IOLock, hook uses atomics only. Minor: readBattery allocated an iterator each tick (fixed).

## Fix (1.1.9, all behind kill switch `-hphwpnosleepq` = exact 1.1.8 timer behaviour)
- Root-domain general-interest notifier (registered at the first PL tick, 20 s after start): `kIOMessageSystemWillSleep`
  cancels both thread_calls and blocks re-arming; `WillPowerOn`/`HasPoweredOn` re-arms (PL enforcer after 2 s - undoes
  firmware `_WAK` RAPL rewrites faster than the old <=30 s; DC after 3 s). Handler only flips a flag + cancel/arm.
- DC_PL4 tick: 5 s only while our raised PL4 is applied on battery, otherwise 15 s (unplug -> raise within 15 s).
- AppleSmartBattery service cached (retained, dropped if inactive).
- **Opt-in `hphwp_xcpmoff=1`** (default off; idea from WTLLegionCpuPower, re-done without its 1 s tick and periodic
  all-CPU mp_rendezvous): `_xcpm_hwp_enabled` is cleared so XCPM stops rewriting 0x774 on every p-state step. Each core,
  inside its own next `xcpm_set_pstate` call (no IPI), gets min (kept, >= lowest), max = HWP highest, desired 0, EPP =
  `epp_override` (xegfx-hp-tune.sh AC/battery switching keeps working), bit 42 clear; afterwards one rdmsr per call and a
  rewrite only if something else changed 0x774. `sysctl debug.hphwp.enable=0` hands HWP back to XCPM live. Trade-off:
  XCPM per-core caps (Low Power Mode, XCPM thermal caps) no longer apply; PL1/PL2/PROCHOT/TjMax do. A/B: status line
  `XCPMOFF: on=1 xcpm_hwp_flag=0 takeover_calls=N takeover_writes=small`; `enforce_fix` stops growing; per-core
  `req(...max=82/62/25, des=0, epp=0x20)`; compare `sysctl -n debug.hphwp.edp` POWER pkg at idle and the 75 s load test.
  Speculative benefit: fewer HWP_REQUEST transactions while awake (not a sleep fix). If a core's `age=` stops updating,
  XCPM no longer calls xcpm_set_pstate there -> drop the boot-arg.
- Status: new line `SLEEPQ: on=1 state=1 asleep=0 sleeps=N wakes=N cancelled=N skipped_arm=N batt_cached=1`;
  `debug.hphwp.version` = 119.

## Risk
Low for the default build. Only timer scheduling changed; the XCPM hook and every MSR/MMIO write path are untouched. If the notifier fails to
register (`state=-2`) timers behave as 1.1.8. Worst case if a wake message were missed: PL1/PL2 re-apply stops until the
next sleep/wake cycle (watch `MSR_PL ticks` increasing after wake; MMIO PL1 1024 W in status).

`hphwp_xcpmoff=1` is medium risk (new control mode): test it on its own boot after 1.1.9 is proven.

## Forks considered (searched 2026-12-16)
| project | last commit | what it does | verdict |
|---|---|---|---|
| [Fromnowon/ThinkBook-14-G7-IAH-Hackintosh](https://github.com/Fromnowon/ThinkBook-14-G7-IAH-Hackintosh) (upstream) | 2d95c35, 2026-12-10 | HWPFix 1.1.1 | older than ours; has the rendezvous-in-sysctl panic bug; nothing to port |
| [watchthelight-labs/WTLLegionCpuPower](https://github.com/watchthelight-labs/WTLLegionCpuPower) | 7a075fe, 2026-11-26 (13 commits) | ARL-HX: MCHBAR PL copy, HWP takeover by clearing `_xcpm_hwp_enabled`, fan, sched | ported the takeover idea (opt-in, lazy per core); NOT its 1 s tick + periodic mp_rendezvous (bad for idle) |
| [Thatisjigen/HybridPM](https://github.com/Thatisjigen/HybridPM) | df4dcde, 2026-12-02 (10 commits) | ADL/RPL XE-PM: HWP unit scaling, EPP 64, EET off, XCPM C-state table C8/C10, D3 for driverless PCI, USB idle suspend (BT/camera) | HWP part = what we already do; its USB idle suspend (xHCI keeps polling BT HCI endpoint -> shallow package C-states) is an S0ix lead for the USB2_PLL/XHCI blockers, outside this kext (TSNPL licence) |
| [richardringia/EPPForce](https://github.com/richardringia/EPPForce) | 6604a9f, 2026-10-18 (2 commits) | one-shot EPP 0x10 on all CPUs at boot/wake (tested Core Ultra 270K) | we already override EPP; confirms XCPM ignores CPUFriend EPP on ARL |

## Install (user; OCXE only, no sudo)
`zsh install.sh` (checks sha, backs up 1.1.8 to `installed-backup-<ts>/` + config to ~/hackintosh/backups, copies into
EFI/OCXE/Kexts, runs ocvalidate). Reboot OCXE. Verify: `sysctl -n debug.hphwp.version` = 119,
`sysctl -n debug.hphwp.status | grep -E 'SLEEPQ|MSR_PL|DC_PL4'` (state=1). After a lid sleep: `sleeps`/`wakes` +1,
`zsh sleep-ticks.sh after` shows DC/PL ticks flat during the sleep, CPU limits still 1024 W.
## Rollback
Boot-arg `-hphwpnosleepq` (behaviour = 1.1.8), or `zsh rollback.sh` (restores the backed-up 83e34069).
