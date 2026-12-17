# IntelHybridCores 0.5.2 (kext-audit) — no 5 s power-source poll unless hcpower is set

Installed: OCXE 0.5.1 ARL fork **e5835a8d**. New: **7615ec9d** (built twice, same sha). Source:
`~/hackintosh/src/kext-audit/IntelHybridCores` (copy of `src/hybrid-sched/ihc`, upstream rodgod-rr/IntelHybridCores
6d2631b = current upstream HEAD, plus the ARL LP-E patch). Repro gate: `SOURCE_DATE_EPOCH=<2026-12-15 12:00> DEPS=deps bash build-repro.sh`
rebuilds e5835a8d exactly (Lilu embeds `__DATE__`). The new build used `SOURCE_DATE_EPOCH` = 2026-12-16 12:00. Imports unchanged.

## Review (ranked)
1. **5 s thread_call poll that does nothing (fixed)**: `pwrTick` re-arms itself every 5 s forever once the IOPMPowerSource
   is published, even though `gPowerAuto` is false (no `hcpower=` boot-arg; `sysctl debug.hc_power` = 0;
   hc_log "power: watching AppleSmartBattery"). That is 12 wakeups a minute through awake idle and lid sleep, each
   doing an OSDynamicCast/getProperty and then returning. Proven from the code and the live sysctls.
2. Scheduler hooks (`choose_processor_smt`, `sched_dualq_choose_thread`, `thread_avoid_processor`) run only on
   scheduler events. No timers, IPIs or MSR access on hot paths. `hc_stat`: moved 181k (bg threads pushed off P cores
   in mode 2 when an E-core is idle). That is the intended behaviour and costs no extra wakeups. Stats counters are
   non-atomic (cosmetic). The pset preferred/migration masks are written and cleared around the original call under the pset lock. OK.
3. `mp_rendezvous_no_intrs(hcProbe)` runs once at boot only. The 10 ms occupancy sampler runs only after a write to `debug.hc_stat`. The PL1 timer only runs with `hcpl1=` (not set).
4. sysctls `hc_mode/hc_power/hc_boost/hc_tput/hc_smt` are writable by any user (upstream design). Not changed.

## Fix
`pwrTick` stops re-arming when auto mode is off. Writing `bat,ac` to `debug.hc_power` restarts it. Boot-arg
**`-hcpwrpoll`** = old behaviour (always poll). hc_log line: "power poll: off (hcpower unset) (0.5.2 kext-audit)".

## Expected effect / risk
Removes a 0.2 Hz timer wakeup (small but non-zero for S0ix; it adds to whatever else wakes the cores). Risk very low: the
power auto-mode is off on this machine anyway.

## Verify
`sysctl -n debug.hc_log | grep 'power poll'` -> off. `sysctl -n debug.hc_stat` -> state 1, mode 2 as before. Activity Monitor P/E labels unchanged.

## Install / rollback
`bash install.sh` (OCXE only, backup + ocvalidate), `bash rollback.sh` -> e5835a8d.

## Forks considered (2026-12-16)
| Fork | Notes |
|---|---|
| rodgod-rr/IntelHybridCores (upstream, 28 stars) | HEAD 6d2631b (2026-12-14) = our base, contributors adjirade, lamjiidii1, vikenzo196, Unreal-3D, JasonBournehu already merged (0.4.2 labels, 0.5.0 signature offsets, 0.5.1 route race #5) |
| other forks | GitHub search found no other active fork with Meteor/Arrow Lake support. The fork list could not be read (anonymous API rate limit). Our ARL LP-E patch is the only LP-E aware variant known |
Upstream has the same pwrTick behaviour; worth reporting upstream.
