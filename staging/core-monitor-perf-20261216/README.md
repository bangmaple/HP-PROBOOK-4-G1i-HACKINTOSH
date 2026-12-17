# CoreMonitor 1.1.0: Performance control (CPU/GPU profiles, ThrottleStop-style limits, Low Power Mode)

HP ProBook 4 G1i (Core Ultra 7 255H, Arc 140T / XeGfx), macOS Tahoe 26.7.3. Staged 2026-12-16. **Nothing is installed yet.**

What it adds to the menu-bar app:
- A **Perf** line in the popover (active preset, EPP, effective PL1, GPU floor, Low Power Mode, live throttle reason and DTS package temperature) and a **Performance...** window.
- **Status:** live 0x64F limit reasons (now and since boot), 0x1B1 package / 0x19C core thermal status (PROCHOT, thermal and power-limit status and log bits), BD PROCHOT state, EPP (override and per-core cache), PL1/PL2 (MSR and MMIO, locks, tau, effective value), PL3, PL4, PSys, GPU act/req/min/max/RPn, GPU 100 MHz clamp check, Low Power Mode (now/AC/battery), XCPM LPM.
- **AC and battery profiles**, each a preset (Max Performance / Balanced / Battery Saver) or Custom: CPU EPP slider, PL1, PL2, PL3, PL4 (AC only), full turbo range, GPU min MHz and BD PROCHOT (expert, warning dialog). The root helper applies them on plug/unplug (IOPSNotificationCreateRunLoopSource), after wake, and at boot. It also does this when the app is closed.
- **Default for both AC and battery = Max Performance:** EPP 0 on all cores, PL1 = PL2 = 1024 W (unlimited), PL3/PL4 left as the hardware has them, full turbo range (HWP max = highest on every core), GPU floor 1800 MHz, GPU max = hardware max (2250), automatic GPU-clamp clearing, BD PROCHOT **enabled**.
- **Low Power Mode:** shown, and changed only by the two switches (AC / battery). Default stays off. It is never changed on unplug or by any preset (memory rule `no-low-power-mode-on-battery`).
- The UI says it plainly: hardware thermal protection (TjMax thermal throttling, the CPU's own PROCHOT, critical shutdown) cannot be defeated, and CoreMonitor does not try.
- Fan: a section appears automatically if `debug.hpfan.status` exists (the fan kext is still being built). It shows the text and has no controls yet.

## Files
| path | what | sha256 (prefix) |
|---|---|---|
| `CoreMonitor.app` | app 1.1.0 (build 4), helper inside `Contents/Library/LaunchServices/` | app `7d14676b`, helper `1134317e` |
| `kext/ThinkBookHWPFix.kext` | HWPFix **1.2.0-hp** (1.1.9 + pl3/pl4/bdprochot) | `dbb9ff0a` |
| `kext/src/`, `kext/hwpfix-1.1.9-to-1.2.0.diff` | kext source + diff vs staged 1.1.9 (`572fd742`) | |
| `src/app/` | `main.swift`, `perf.swift` (new), `cm_native.c/.h`, `Info.plist` | |
| `src/helper/` | `cmhelper.c`, LaunchDaemon plist | |
| `src/tune/` | patched `xegfx-hp-tune.sh` (`f677f885`), original (`82e5b8cb` = installed), `tune-script.diff` | |
| `install.sh` / `uninstall.sh` | user runs with sudo | |
| `TESTING.md` | test checklist | |
| `build.sh`, `SHA256SUMS` | | |

## Knob inventory (each sysctl was checked by reading it by its exact name; no tree was enumerated, debug.arlhwp.* was never read)
| knob | sysctl (writer) | real effect | range / notes | used |
|---|---|---|---|---|
| CPU EPP | `debug.hphwp.epp_override` (HWPFix >= 1.1.2) | forced into MSR 0x774 on **all** cores, lazily per core in the XCPM hook | -1 (XCPM/CPUFriend 0x30), 0..255. **No per-core EPP knob exists**; the per-core value is shown read-only from the status cache | yes |
| HWP max (full turbo range) | `debug.hphwp.max_floor` | per-core HWP max raised to highest (drops XCPM per-core caps, which include the LPM/thermal caps) | 0/1. There is **no turbo-disable knob** (IA32_MISC_ENABLE bit 38 is not exposed), so the "turbo" switch means max_floor | yes |
| HWP min ratio | none | XCPM sets min 4 | not available: not offered | no |
| PL1 / PL2 | `debug.hphwp.msr_pl1/2` + `mmio_pl1/2` (>= 1.1.7) | MSR 0x610 and MCHBAR 0x59A0 (the CPU uses the lower); 30 s re-apply; lock bit honoured | 5..1024 W. **MSR 0x610 PL2 is not writable on this CPU** (msr_pl2 err=4, field stays 0/disabled). The MMIO PL2 is the effective one; the helper does not retry refused writes | yes |
| PL1 tau | none writable | shown (28 s, MMIO) | read-only | display |
| PL3 | `debug.hphwp.pl3` (**new 1.2.0**) | MSR 0x615 | -1/0/40..200 W, lock + read-back. Firmware has it disabled (0x0); default profile leaves it untouched | profiles |
| PL4 | `debug.hphwp.pl4` (**new 1.2.0**, AC only); `dc_pl4` (1.1.8, battery) | MSR 0x601 + MCHBAR 0x59B0 | AC: 40..127 W. It is never raised above 127 W, the highest value the HP firmware programs (this is the VR/EDP peak). Battery: dc_pl4 (boot-arg 120, battery-current budget) | profiles (AC) |
| BD PROCHOT | `debug.hphwp.bdprochot`, `bd_templimit` (**new 1.2.0**) | MSR 0x1FC bit 0, applied per core in the hook | 1 default. 0 only by explicit opt-in. Auto re-enabled at 95 °C, when the helper exits, and when control is handed back | profiles (expert) |
| PSys PL | `debug.hphwp.psys_pl` | MSR 0x65C (EC sets it to what the charger can give) | **not offered** (battery/charger protection); shown read-only | display |
| GPU floor | `debug.xegfx_gt_min` (XeGfx) | i915 SLPC min, clamped RPn..max | written race-free like xegfx-hp-tune: `xegfxaccel_iop_xe_boost_us=0`, wait `boost_floor==0`, write, `boost_mhz=floor` | yes |
| GPU max / boost | none writable | `debug.xegfx_gt` shows max = RP0 = 2250 already | read-only (XeGfx has no max knob) | display |
| GPU 100 MHz clamp | `debug.hpecwake.replay` 2 then 3 | TM06 SW-SMI, then EC0._Q06 (what an AC replug runs) | button + optional auto: act <= 200 MHz with floor >= 800 for 2 checks 15 s apart, at most once per 120 s | yes |
| Low Power Mode | `pmset -a/-b/-c lowpowermode 0|1` | XCPM 2.8 GHz cap | explicit switch only | yes |
| IHC `debug.hc_pl1` | IntelHybridCores | second PL1 writer (MMIO) | **not used**: off here, and a second writer would fight HWPFix | no |
| `desired_zero`, `per_core`, `enable`, `psys_pl`, `d3_unused`, `debug.hc_mode` | | expert / unrelated | left alone | no |

## Coordination with org.hp.xegfx-tune (important)
The installed `xegfx-hp-tune.sh` re-asserts `epp_override` (AC 32) and the GT floor every 30 s, and it rewrites pmset lowpowermode when it loads its profile. Left alone, it would undo the helper's EPP 0 within 30 s. `install.sh` therefore swaps in a patched copy (`src/tune/tune-script.diff`, 64 lines). It does so only if the installed file has the known sha `82e5b8cb`. The patched copy does **not** write EPP, the GT floor/boost or pmset while `/Library/Application Support/CoreMonitor/owns-cpu-gpu` exists. Its boot part, sleep policy and state file are unchanged. The installer then restarts it with `launchctl kickstart -k`, which re-runs its boot part and briefly sets `disablesleep 1` until XeGfx is seen, as at every boot. The control switch "CoreMonitor controls CPU/GPU" off removes the flag and SIGHUPs the tune daemon. Its own profile (EPP 32, floor 1800, LPM 0) then comes back, and BD PROCHOT is set back to enabled.

## Kernel part: ThinkBookHWPFix 1.2.0-hp (staged, installed separately by the coordinator)
Base: staged 1.1.9 `572fd742` (reproducibility gate: unmodified 1.1.9 rebuilt to `572fd742`). 1.2.0 keeps all of 1.1.9 (sleep quiesce, slower DC tick, cached battery, opt-in xcpmoff) and adds root-only, opt-in sysctls. **Nothing new is written until one of them is written:**
- `pl3`: MSR 0x615, -1 untouched / 0 disable / 40..200 W. Window and duty bits are kept. Refused if locked, verified by read-back, re-applied by the 30 s PL tick.
- `pl4`: MSR 0x601 + MCHBAR 0x59B0 on **AC only**, 40..127 W. EBUSY on battery, where dc_pl4 owns PL4. Read-back verified, re-applied by the 30 s tick if firmware rewrote it.
- `bdprochot`: MSR 0x1FC bit 0. Each core applies the request inside its own next `xcpm_set_pstate` call: no IPI, and it works whether 0x1FC is package- or core-scoped. The hook costs one atomic load per call when nothing is pending. A write of 0 is refused when the temperature is unknown or >= limit-5 °C (EBUSY), and under the kill-switch boot-arg `-hphwpnobdp` (EPERM). While BD PROCHOT is off, a 2 s guard thread_call re-enables it at `bd_templimit` (80..100, default 95 °C) and re-applies the request if firmware set the bit again (wake, AC/DC SMI). The guard stops on sleep; on wake the request is re-applied.
- Status line `TS:` (PL3, PL4, MMIO PL4, BD PROCHOT request and live bit, per-core BD mask, guard trips, 0x1B1, 0x19C, 0x64F). `debug.hphwp.version` = 120.
- Build: `cd kext/src && SOURCE_DATE_EPOCH=$(date -j -f '%Y-%m-%d %H:%M:%S' '2026-12-16 12:00:00' +%s) MAC_KERNEL_SDK=~/hackintosh/src/S0ixStandby/MacKernelSDK LILU_DIR=~/hackintosh/src/S0ixStandby/Lilu/Lilu OUT_DIR=/tmp/out bash build.sh`. Built twice: `dbb9ff0a0916b797...` both times. `nm -u` is identical to 1.1.9 (no new imports).
- Install: replace ThinkBookHWPFix.kext in EFI/OCXE/Kexts first (one change per boot), ocvalidate, keep the boot-args. After a good boot, also install into EFI/OC. Rollback: 1.1.9 `572fd742` (usb/kext-audit-20261216) or installed 1.1.8 `83e34069`.

Proven vs speculative:
- Proven on this machine (read-only): every sysctl name and current value above; MSR 0x615 = 0 (PL3 off); 0x601 = 127 W unlocked; 0x610 PL2 writes do not stick (err=4); 0x1FC bit 0 = 1; the status/edp parsing (`CoreMonitor --perf` output matches `sysctl -n debug.hphwp.status`).
- Not yet tested on hardware (needs the kext + a boot): pl3/pl4/bdprochot writes. Earlier notes say PL4 acts as an EDP/IccMax peak that firmware rewrites on AC/DC switches. If a write does not stick, the kernel returns EIO, the UI shows "not writable" and the helper stops retrying. Whether 0x1FC is package- or core-scoped is unknown; the per-core lazy apply covers both (`core_bd` mask in `TS:`).
- Also unverified: whether disabling BD PROCHOT gains anything here. 0x64F now shows only max_turbo, with EDP/PL4/PSys and thermal in the log, and no PROCHOT log in 0x64F (0x1B1 has a prochot-log bit set since boot).

## Security (helper)
- LaunchDaemon `local.hp.coremonitor.helper` (root) at `/Library/PrivilegedHelperTools/`, XPC Mach service in the system domain. Only a root plist can register that name.
- **Peer pinning:** every connection gets `xpc_connection_set_peer_code_signing_requirement` with `identifier "local.hp.CoreMonitor" and cdhash H"<cdhash of the installed app>"`. install.sh writes that string to `/Library/Application Support/CoreMonitor/client-requirement` (root:wheel 0644; the helper refuses the file if it is not root-owned or is group/world-writable). Any other process, or a modified or rebuilt app, is refused. After a rebuild, run install.sh again.
- **Allow-list:** `get`, `set_profile`, `set_control`, `set_autoclamp`, `apply_now`, `clear_gpu_clamp`, `set_lpm`. Every value is an int64 checked against a fixed range (EPP -1..255, PL1/PL2 5..1024, PL3 -1/0/40..200, PL4 -1/40..127, GPU 0/100..3000, flags 0/1, preset from 4 names, LPM scope ac/battery/all). Sysctl names are compile-time constants, so a client cannot name one. There is no shell; the only exec is `/usr/bin/pmset <-a|-b|-c> lowpowermode <0|1>` through posix_spawn with a fixed argv and env.
- The helper and the app refuse any name starting with `debug.arlhwp`.
- The kernel re-checks every range itself, and its sysctls are root-only.
- Files: profiles in `/Library/Application Support/CoreMonitor/profiles.plist` (root 0644), log `/Library/Logs/CoreMonitor/helper.log` (512 KB rotation), state `/var/run/coremonitor-helper.state`.
- Fail-safe: on SIGTERM (bootout/uninstall) the helper re-enables BD PROCHOT. After a kernel temperature trip it does not disable BD PROCHOT again until the user saves or applies a profile.
- Not done: SMAppService.daemon registration. It needs Login Items approval and a properly signed bundle, so plain launchd plus an install script is used, as requested.

## Install (user, one step; app/helper need no reboot)
```
sudo bash ~/hackintosh/usb/core-monitor-perf-20261216/install.sh
```
Then open CoreMonitor > Performance... and run TESTING.md. The kext is a separate step for the next boot (coordinator: OCXE first).

## Verify
- `CoreMonitor --perf` (read-only text dump), `cat /var/run/coremonitor-helper.state`, `tail /Library/Logs/CoreMonitor/helper.log`.
- `sysctl -n debug.hphwp.epp_override` -> 0, `sysctl -n debug.hphwp.max_floor` -> 1, `sysctl debug.xegfx_gt` -> min 1800.
- `pmset -g | grep lowpowermode` -> 0, on AC and on battery.

## Rollback
`sudo bash uninstall.sh`: removes the helper, restores the tune script and the previous app 1.0.2 (backed up by install.sh), sets BD PROCHOT 1 and max_floor 0, and restarts the tune daemon. `--keep-app` removes only the helper. A reboot restores all firmware MSR values. Kext: put 1.1.9/1.1.8 back into OCBOOT.
