# SMCHPSensors 1.0.2 (on-demand sampling) — kext audit 2026-12-16

Installed: 1.0.1 dfc0d401 (OCXE Kernel>Add). Staged: **1.0.2 7a8dd170** (`SMCHPSensors.kext`).
Source that builds the installed binary: `~/hackintosh/src/gpu-sensors/SMCHPSensors` (+ `usb/gpu-sensors-20261215/build-smchps.sh`,
VirtualSMC SDK ebea726 fork headers, Lilu 05001c3, MacKernelSDK 3f75008, Apple clang 21.0.0). Gate: unmodified copy rebuilt to
dfc0d401 (twice). 1.0.2 built twice: 7a8dd1708935fb92... both times. Build: `VERSION=1.0.2 OUTDIR=<dir> bash src/build.sh`
(SRC defaults to ~/hackintosh/src/kext-audit/SMCHPSensors/src). No upstream (our own plugin).

## Bug (proven)
A 1 s IOTimerEventSource (`tick`: rdmsr 0x64D + 0x198, `sysctlbyname("debug.xegfxaccel_gpu_vgt_mv")` = sysctl tree walk +
lock, IOSimpleLock) is re-armed forever, also in Deep Idle, with no leeway and no sleep handling.
Evidence (17:58 and 17:59, uptime ~11 min): `sysctl debug.smchps_status` → `ticks 653` → `ticks 673` in 20 s (1 Hz) and
`reads: PSYS=0 VCAC=0 VG0C=0` — nothing has ever read the three keys; VG0C source absent (`accel sysctl absent`), so the
sysctl lookup fails every second. 100 % of the work is wasted: one forced CPU wake per second during S0ix.

## Fix
The timer only runs while one of our keys was read in the last 30 s. The first read after a pause restarts it with
`thread_call_enter` (never blocks or takes the work-loop gate in the SMC read path) and returns the last value; the timer
then samples at once and every second until reads stop. First sample 1 s after start as before. Status line adds
`timer on-demand running N restarts N idle-stops N`.
Kill switch: boot-arg `-smchpalways` = 1.0.1 behaviour. New imports: OSCompareAndSwap, thread_call_allocate, thread_call_enter.

## Expected effect / risk
-1 wake/s in Deep Idle and awake idle (small alone, but it is one of the few fixed-rate kext timers left). Risk low: a
monitoring app (iStat) sees a value up to 1 sample stale on its first read after >30 s of not reading.

## Install (user, OCXE only, no sudo)  /  verify  /  rollback
`zsh ~/hackintosh/usb/kext-audit-20261216/SMCHPSensors/install.sh` (backs up to ~/hackintosh/backups/, copies, ocvalidate), reboot OCXE.
Verify: `sysctl -n debug.smchps_status` → `1.0.2`, after ~40 s `running 0 idle-stops 1`, `ticks` stops growing.
Rollback: `zsh .../SMCHPSensors/rollback.sh` (restores dfc0d401) or boot-arg `-smchpalways`.

## Forks considered (2026-12-16)
| Source | Relevance | Port? |
|---|---|---|
| acidanthera/VirtualSMC SMCProcessor (already installed) | owns VC0C/package power; no PSys | n/a |
| Human79 / nikitenich / rajhlinux VirtualSMC forks | laptop sensor credits (lvs1974, usr-sse2); no HP / PSYS plugin | no |
| hieplpvip/AsusSMC, trulyspinach/SMCAMDProcessor | other vendors' VirtualSMC plugins (models only) | no |
| kangtastic/hp-wmi-sensors (Linux) | HP WMI sensors, business models; would need an ACPI WMI path, not cheap per read | no |
No HP or Arrow Lake VirtualSMC sensor plugin exists that does more than ours.
