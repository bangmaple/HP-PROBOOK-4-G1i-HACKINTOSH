# gpu-core18c (2026-12-20): GT debug sysctls refuse while the GPU is suspended (patch 67, XeGfx 0.0.52)

Staged only, nothing installed. `core18c/XeGfx.kext` = core18b 03f3e350 + `67-xegfx-core18c.patch` (3 files: `xg_pm.cpp`, `xg_kext.cpp`, `Info.plist`).
sha256 of the binary: **0c2dcfcbeeb8356901c773e9fa8f43ef3e71335fcd2d6c1eb4be318a244c1c01** (two builds equal; gate: core18b rebuilt = 03f3e350).

## What happened (sleep 20:07:42 -> wake 22:00:41, `../gpu-wake.log`, `../work/k.log`)
- Dark wake at 22:00:41 (wake reason ECWK). IOPCIFamily restored every PCI device at 22:00:41.008 **except GFX0**, which stayed in
  D3hot (PMCSR 0xb) until the full-wake promotion: `k.log:4388` "GFX0::setPCIPowerState(ON) - moving PMCSR from 0xb to D0" 22:00:45.289, D0 at 22:00:45.299.
  XeGfx's own resume (`xg_i915_pm_resume`) runs after that (22:00:45.30-.61). So the resume order is the same as Linux's (PCI D0, then resume_early,
  then resume) and is not what failed: no workaround/MOCS/context write ran in the dead window (they run in `intel_gt_init_hw` after 45.313 with live MMIO).
- Between 22:00:42.884 and 22:00:45.289 five different threads (one per ~600 ms) did GT work on the D3hot device: forcewake get -> ack reads 0xFFFFFFFF ->
  `fw_domain_wait_ack_clear` prints "MMIO unreliable" and calls `intel_gt_set_wedged_async` (drm-kmod `intel_uncore.c:184-195`).
  The wedge runs `reset_prepare`: GuC reset fails (-60), then gen11 engine resets time out (RESET_CTL ffffffff). That is the whole error list.
- Who touched the GT: the XeGfx entry points that were NOT behind the sleep gate. All `xg*` platform functions and the device node go through
  `xg_pm_enter` (`xg_kext.cpp:288`, `xg_fd.cpp:199`), but three sysctls did not: `debug.xegfx_gt`, `debug.xegfx_gt_act`, `debug.xegfx_gt_min`
  (`xg_kext.cpp:1867-1902` in core18b). They call `intel_rps_read_actual_frequency` / `intel_rps_set_min_frequency` (`xg_i915_exec.c:260-300`), which
  read GT registers. Upstream guards that read with `intel_runtime_pm_get_if_in_use`, which fails while the device is runtime-suspended
  (`intel_runtime_pm.c:239-258`, `IS_ENABLED(CONFIG_PM)`); this port has no CONFIG_PM, so the guard always succeeds and the read goes to the dead BAR.
- Polling of those sysctls: CoreMonitor helper (`/Library/Logs/CoreMonitor/helper.log`: "22:00:45 power=battery ... gpu_min=2250 (ok)" = AC unplugged
  during sleep, so the helper reacted in the dark wake; `cmhelper.c:238-275` `gpu_set_min` reads `debug.xegfx_gt`, reads/writes `debug.xegfx_gt_min`)
  and CoreMonitor.app (`perf.swift:198`, every 2 s). `hp-tune.log` 22:00:42 "power=batt" fits too. Earlier sleeps with no dark-wake power event, or no poll
  in the window, would not hit it. That is why 12-18/19 sleeps looked fine.

## Proven / not proven
- Proven (from logs + source): GFX0 is D3hot for the whole dark wake; the errors stop at the instant GFX0 goes to D0; the three sysctls are the only
  GT-touching entries outside the gate; after the wake, resume itself completed with MMIO alive (rc6 resume lines, GuC 70.53.0, wedged mask 0x0).
- NOT proven: that these sysctls were the callers (no backtrace in the log; the correlation is the power-source event at 22:00:42-45 plus the
  ~600 ms thread-varying cadence of userspace polling). Core18c logs the caller if it happens again (see below).
- NOT proven: why rcs0 hung at 22:01:14 (`GPU HANG ecode 12:0`, heartbeat). Hypothesis only: the dead-window wedge cancelled requests and reset a GuC whose
  reset failed (-60) while the engines were not reset; `gt_sanitize(force)` at resume reloaded GuC afterwards but I could not show a stale state. Treat
  as a consequence of the wedge until a wake without the dead window shows no hang.
- Disproved: "restore writes during the dead window were silently dropped" (nothing of that kind ran then; the resume ran after D0).

## Fix (patch 67)
- `xegfx_gt_sysctl`, `xegfx_gt_act_sysctl`, `xegfx_gt_min_sysctl` call `xg_pm_enter(0)` (non-blocking gate, the same gate `callPlatformFunction` uses).
  Closed gate (system sleep through the end of XeGfx's resume): `debug.xegfx_gt` and `_gt_min` return EAGAIN, `_gt_act` returns 0 ("0 while the GT sleeps").
  Open gate: unchanged. The gate is closed in `xg_pm_set_power(0)` and opened after `xg_i915_pm_resume`, so it covers exactly the D3hot window.
- Trace: `xg_pm_refused()` (xg_pm.cpp) logs the first 8 refusals with the caller's process name: `XeGfx: pm: core18c refused debug.xegfx_gt from <proc> while suspended (N refused so far)`.
  If that line shows up after the next dark wake, the cause is proven; if "MMIO unreliable" still shows up without it, the caller is another path (then the
  next step is a trace of `intel_uncore` forcewake gets with `xg_i915_pm_is_suspended()`).
- No new imports (undefined symbols identical to core18b, 463), no mp_rendezvous / mp_cpus_call, link/kpi (463)/shadow (5516) checks ok, `codesign -v` ok, CFBundleVersion 0.0.52.
- Not changed: the real fix of the ordering is not needed (resume order is already D0 -> resume_early -> resume); the userspace pollers are not changed.

## Install (user; one change, one reboot)
```
U=~/hackintosh/usb/sleep-wake-20261220/gpu-core18c
sudo bash $U/install-core18c.sh install     # accepts only installed core18b 03f3e350; backup in /var/db/hp-gpu-core18c; Aux KC rebuilt
# reboot
bash $U/install-core18c.sh status           # no sudo
```
Verify after a sleep with an AC unplug/replug during sleep: `log show --last 10m | grep -E "MMIO unreliable|core18c refused|GPU HANG|resumed in"`.
Rollback: `sudo bash $U/install-core18c.sh rollback` (core18b from the backup), reboot.
Rebuild: `bash build-core18c.sh` (gate must give 03f3e350, then two equal core18c builds; `T=` to choose the tree path).
