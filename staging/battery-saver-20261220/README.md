# Battery saver kit 2026-12-20 (HP ProBook 4 G1i, macOS 26.7.3)
Nothing here is installed. No script uses sudo. Each item is independent.

## Baseline (measured read-only 22:30-22:40, on battery 75->70%, NOT a clean idle: other agents were building)
- Battery 11.87 V, ~2.7-2.9 A = ~32-35 W at the wall of the cell. SMC: PSTR 20.2 W system, PPBR 16.5 W, TC0P 83 C, fan 2458 rpm.
  (InstantAmperage is quantized, so treat as +-30%.)
- Package (usb/cpu-freq/cpufreq --ior): pkg 8.4-14.4 W, cores 3.2-8.3 W, P cores 2.7-3.4 GHz, c0any 57-72% (package almost never idle).
- GPU: RC6 78.9% awake, GT pinned 2250 MHz min (debug.xegfx_gt_min=2250); display DC5/DC6 off (reg 0x45504=0), DMC not loaded,
  PSR1/PSR2/FBC all disabled (regs 0x60800, 0x60900, 0x43224), brightness 100%.
- pmset battery: sleep 0, displaysleep 5, lowpowermode 0.

## Findings ranked (watt numbers are estimates, design reasoning, no load test allowed)
1. CoreMonitor battery profile = Max Performance (EPP 0, PL1/PL2 1024 W, turbo on, GPU floor 2250 MHz). It owns the CPU/GPU knobs, so the
   xegfx-hp-tune battery profile never applies. Fix: `cm-profile/` (saver: EPP 192, PL1 20, PL2 35, no extra turbo, GPU floor 800). Est. 6-12 W
   in typical light use (EPP 0 keeps cores at high clocks even at 10% load; GPU floor 2250 vs 800 is ~2-4 W). Trade-off: slower bursts. `balanced` also staged (EPP 128, PL 45/65, GPU 1200), est. 3-7 W.
2. Display 100% brightness: user setting (see list). eDP 1920x1200 backlight is typically 3-6 W swing between 100% and 40%.
3. Display power features off (XeGfx core, other agent): DMC firmware never loads so DC5/DC6 cannot work; PSR/FBC off (compat.linuxkpi.i915_enable_psr=0
   set when kms>=2, xg_kext.cpp:2858). Linux on MTL/ARL gets 1-3 W from PSR2+DC6+FBC at idle. See proposals.
4. Wi-Fi: itlaudit 0xea87 has PSM, PSM-with-AWDL, PCIe L1 and sleep power-gate all off (opt-in, never hardware-tested: itlwm-audit-20261216 README).
   Linux iwlwifi power_save + L1.2 saves ~0.5-1.0 W. Config-only switch staged in `itlaudit-switch/` (0xea8f = PSM on, 0xeaa7 = keep L1). One bit per boot; test Wi-Fi throughput/AWDL after each. Boot-args size unchanged (1009 B OCXE).
5. Wakeups: kernel_task/IO80211 log spam (~4000 lines/min), RustDesk server, ridgekeyd, iStat helper, codebase-memory-mcp keep the package in C0 57-72%. User side (below).
6. Idle sleep disabled (pmset sleep 0) with assertions from sharingd/bluetoothd/F108Pro dongle/caffeinate: machine never idle-sleeps on battery. User side.
7. NVMe: NVMeFix loaded, APST present ("apst"=Yes), nothing to change. Ethernet unplugged (inactive), RTL -rtlsleepl12 already set. Audio/USB: no gap measurable read-only.

## Staged (each switchable, with rollback)
| item | file | apply | rollback |
|---|---|---|---|
| CoreMonitor battery profile | cm-profile/cm-battery-profile.sh saver|balanced | script backs up live plist to ~/hackintosh/backups and prints the sudo line (or use CoreMonitor app, Battery profile = Battery Saver, no sudo) | `cm-battery-profile.sh rollback` prints the restore line |
| Wi-Fi itlaudit mask | itlaudit-switch/itlaudit-switch.sh 0xea8f | edits OCXE+OC config.plist on OCBOOT, backup to ~/hackintosh/backups/battery-saver-*, ocvalidate run (dry-tested on copy: 1009 B, no issues) | `itlaudit-switch.sh 0xea87` |
Marker: helper logs `set_profile dc preset=saver ...` (hp-tune.log / helper log). Never touches LPM.

## Proposals for trees owned by other agents (not edited)
- XeGfx (gpu-core18c): (a) load mtl_dmc.bin (err -2 today) so DC5/DC6 can enter; (b) re-enable PSR1/PSR2 (stop forcing enable_psr=0 in xg_kext.cpp:2858) after the panel
  sink caps are checked, behind a boot-arg; (c) FBC only if the extended-display bug is fixed; (d) let SLPC drop min below 2250 when the CoreMonitor profile asks (debug.xegfx_gt_min), already settable via gpu_min.
- ForbiddenItlwm: make PSM engage despite AWDL listener (coalesce AWDL timers, R1), set MAC PM (R4), keep PCIe L1 like Linux (R5), cut IO80211 log/scan wakeups (R7).
- VoodooHDA: idle power-down of codec widgets (D3 after ~2 s of silence) as snd_hda power_save=1 does.

## User-side settings for your consent (nothing applied)
- Brightness 40-50% on battery. `pmset -b displaysleep 2`, `pmset -b sleep 10` (sleep 0 now), `pmset -b disksleep 5`, `pmset -b powernap 0` (already 0), `pmset -b lessbright 1`.
- Turn off Handoff (sharingd assertion), quit RustDesk server / ridgekeyd / iStat helper / AlDente while on battery, avoid long-running caffeinate and the F108Pro dongle if idle.
- Do not enable Low Power Mode (your rule).
