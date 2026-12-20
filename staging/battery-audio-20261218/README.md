# battery-audio-20261218: built-in speaker overloads only on battery

Status: STAGED ONLY. Nothing has been installed: no OCBOOT or config.plist writes, no sysctl writes, no pmset changes.

## Summary
- Proven: the overloads follow the power source. Counts from sweep2: 3 battery windows had 129, ~1,820 and ~1,520.
  3 AC windows had 0, ~20 and ~6.
- Proven: VoodooHDA is not power-source dependent. It has no battery, power-source or timer logic in its IO path.
  It takes the wrap timestamp with `mach_absolute_time()` in the primary interrupt filter
  (`VoodooHDADevice.cpp:1880`, `takeTimeStamp(true, ...)` at :1933). That path is the same on AC and battery.
  The 0xE00002EE (kIOReturnIsoTooOld) is the HAL writing late. The HAL causes it; VoodooHDA only reports it.
- Proven (from code): HWPFix 1.2.2 pebias overrides XCPM's EPP on E/LP-E cores on battery, after XCPM has run.
  - The pebias floor is enforced in the `xcpm_set_pstate` hook after `orig()`.
  - On battery it raises the EPP of every E and LP-E core (CPUs 2-9 and 14-15) to at least 208 (0xD0).
  - It does this even when XCPM has just asked that core for performance. XCPM's per-core desired ratio goes from 8
    (idle) to 33-51 (busy). XCPM also has `machdep.xcpm.pcps_rt_override_mode=1` (40 ms) for real-time threads.
  - On battery the CoreMonitor helper sets EPP 0 (preset "max"), so pebias is the only thing that raises EPP on battery.
- Proven (from code): real-time threads are not steered to P-cores.
  - IntelHybridCores 0.5.1 skips any thread with `sched_pri >= 97` (`kRtPri`, `src/hybrid-sched/ihc/src/IntelHybridCores.cpp:94`).
  - XNU then places the coreaudiod HAL IO thread on any idle CPU. 10 of the 16 CPUs are E or LP-E cores.
- **Root cause (leading, mechanism not yet measured on battery):**
  - The HAL IO thread runs on an E or LP-E core that pebias holds at EPP 208.
  - HWP keeps that core at a low clock for a periodic 10 ms load.
  - The IO cycle then overruns its budget: "exceeding io cycle budget", and the next cycle starts after its deadline.
  - Measured lateness from 628 "Deadline is prior to Start time" lines (ns timebase): p50 0.9 ms, p90 4.2 ms, max 13.4 ms.
  - The rate is steady at ~40/min while audio plays. That fits a clock that stays low, not discrete PROCHOT bursts.
- Not yet excluded: BD PROCHOT on battery.
  - The CoreMonitor DC profile has `bdprochot=1`. The AC profile has 0, but the 95 C guard had re-enabled it.
  - The unplug recorder shows the EC asserting PROCHOT# around power transitions.
  - Test A below separates the two causes.
- Could not do: read which core the IO thread runs on. `sample` does not report the CPU, and spindump and dtrace are not allowed.
  The machine was on AC during this work, so no battery measurement was possible.
  Unified logs from before 12-18 10:00 have been purged, so the windows before pebias (12-17) cannot be compared.

## Evidence (boot 2026-12-18 18:39)
- coreaudiod since 18:39:
  - 1,135 `HALS_IOA1Engine::EndWriting ... 0xE00002EE`
  - 628 "Deadline is prior to Start time"
  - 401 "exceeding io cycle budget"
  - 189 "safety violation"
- Per minute: 18:59-20:23 on battery, ~20-73/min whenever audio played. It stopped when output moved to AirPods
  (~20:24). 20:32-21:51 on AC: 0-4/min.
- `profiles.plist` (CoreMonitor, unchanged since 12-17 04:04):
  - dc: `epp 0`, `bdprochot 1`, `gpu_min 1800`, PL1/PL2 1024
  - ac: `epp 0`, `bdprochot 0`, `gpu_min 2250`
- `hphwp_pebias=1` has been in the OCXE boot-args since the 11:53 boot, so all of today's battery windows had pebias.
- hphwp status on AC now: every core EPP 0x00, E-core desired 8 or 51, LP-E desired 8 or 33.
  Capabilities: E-cores efficient=14-16, LP-E efficient=10.
- xcpm: `pcps_mode=2 pcps_rt_override_mode=1 pcps_rt_override_ns=40000000 power_source=0 lpm_enabled=0`.
  pmset: lowpowermode 0 on both sources. No other CPU-relevant difference between AC and battery.

## Staged fix: ThinkBookHWPFix 1.2.3-hp (pebias yields to XCPM)
- Binary `ThinkBookHWPFix.kext/Contents/MacOS/ThinkBookHWPFix`
  - sha256 `d0c0f32b6ea53a46de74d778a25592faab40cb7699d8e18e65c771354a98d462`
  - UUID 4D519D75-98F2-3D7E-AB92-9927D3997385
- Source: `~/hackintosh/src/battery-audio/hwpfix-123`. Patch against 1.2.2: `hwpfix-1.2.3-pebias-yield.patch`.
- What changes:
  1. In the hook's final enforcement, the pebias EPP floor is applied only when XCPM's desired ratio for this core is
     at or below the core's HWP efficient ratio, read from the MSR 0x774 XCPM just wrote.
     - Idle or background (desired 8) still gets EPP 208, so the battery saving stays.
     - When XCPM drives the core (foreground, or the RT override for the audio thread), XCPM's EPP is kept:
       0 under CoreMonitor. This fixes the contract violation (pebias overriding XCPM's per-core decision) and is not
       a guard.
     - Lazy, per core, in the core's own hook. No new cross-calls: imports are identical to 1.2.2, and the only
       mp_rendezvous is the existing one-time start probe.
  2. New runtime knob `debug.hphwp.pebias` (RW), so A/B needs no boot-arg (the boot-args are full):
     - `0` = off. Floors are cleared and EPB goes back to the AC value.
     - `1` = yielding floor. This is the default with the existing `hphwp_pebias=1`.
     - `2` = legacy 1.2.2 floor.
  3. Status line 1 now ends with `pebias= pe_state= floorP= floorE= epb= pe_floor= pe_yield=`.
     `debug.hphwp.version` is 123.
- Build: `MAC_KERNEL_SDK=~/hackintosh/downloads/battery-info-kextdeps-20261215/MacKernelSDK LILU_DIR=~/hackintosh/downloads/battery-info-kextdeps-20261215/Lilu/Lilu OUT_DIR=<dir> bash build.sh`
  in the source dir.
  - Gate: the unmodified 1.2.2 source rebuilds bit-identical to the installed `b59bd200`, with the same UUID
    F9799614 as the loaded kext.
  - 1.2.3 builds the same hash twice.
- Not changed: VoodooHDA, IntelHybridCores, CoreMonitor and the tune script.

## A/B test

Common to every step: run on battery, play audio through the built-in speakers (not AirPods) for 5 minutes, then count.
Use `/usr/bin/log`, because a plain `log` is shadowed in zsh on this machine.
```
/usr/bin/log show --last 5m --predicate 'process=="coreaudiod" AND (eventMessage CONTAINS "EndWriting" OR eventMessage CONTAINS "exceeding io cycle")' | wc -l
```

### Phase 0: now, current kext, no install, no reboot
1. Baseline. Run the count, then `sysctl -n debug.hphwp.status | grep -E '^CPU0[2-9]|^CPU1[45]'`.
   Expect `epp=0xd0` on the E and LP-E cores.
2. Test A, PROCHOT: `sudo sysctl debug.hphwp.bdprochot=0`. Run the count, then put it back: `sudo sysctl debug.hphwp.bdprochot=1`.
   - The 95 C guard re-enables PROCHOT on its own.
   - Set it after unplugging, because the CoreMonitor helper writes bdprochot when the power source changes.
3. Test B, HWPFix enforcement (includes the pebias floor): `sudo sysctl debug.hphwp.enable=0`. Run the count, then
   `sudo sysctl debug.hphwp.enable=1`.
   - The handler only does bumpGen (lazy, no cross-calls), and the CoreMonitor helper never writes `enable`.
   - P-cores fall back to XCPM's own scaling, so performance is lower for those 5 minutes.

How to read Phase 0:
- Only B is clean: the pebias E-core EPP floor is the cause. Install 1.2.3.
  - B removes the per-core EPP enforcement.
  - EPB stays at 10, and DC_PL4 keeps running in its thread call. So B isolates the EPP floor, not EPB.
- Only A is clean: the cause is EC PROCHOT on battery. Then the fix is in the CoreMonitor DC profile (`bdprochot 0`,
  keeping the 95 C guard), not in HWPFix. Do not install 1.2.3 for this.
- Neither is clean: the cause is outside HWPFix. Next suspect: XCPM's own battery PCPS policy. Report the counts.

### Phase 1: install 1.2.3 (one change, one reboot)
```
sudo cp -R /Volumes/OCBOOT/EFI/OCXE/Kexts/ThinkBookHWPFix.kext ~/hackintosh/usb/battery-audio-20261218/installed-backup-1.2.2-b59bd200.kext
sudo rm -rf /Volumes/OCBOOT/EFI/OCXE/Kexts/ThinkBookHWPFix.kext
sudo cp -R ~/hackintosh/usb/battery-audio-20261218/ThinkBookHWPFix.kext /Volumes/OCBOOT/EFI/OCXE/Kexts/
shasum -a 256 /Volumes/OCBOOT/EFI/OCXE/Kexts/ThinkBookHWPFix.kext/Contents/MacOS/ThinkBookHWPFix   # d0c0f32b...
```
- No config.plist change is needed: same bundle and executable name, no new boot-arg. Reboot into OCXE.
- Verify:
  - `sysctl -n debug.hphwp.version` shows 123.
  - `sysctl -n debug.hphwp.status | head -1` shows `v1.2.3-hp ... pebias=1`.
  - On battery: `pe_state=1 floorE=208`, and `pe_floor` and `pe_yield` both increase.
- A/B with no reboot (on battery, speakers, 5 minutes each, count after each):
  1. `pebias=1`, the default. Expect clean or near AC levels.
  2. `sudo sysctl debug.hphwp.pebias=2`, the legacy floor. Expect the overloads to come back. This proves the mechanism.
  3. `sudo sysctl debug.hphwp.pebias=0`, off. Expect clean.
  4. Finish with `sudo sysctl debug.hphwp.pebias=1`.
- If step 1 is still bad and step 3 is clean: XCPM's desired ratio does not rise for the audio thread. Report it.
  The next fix would steer RT threads to P-cores in IntelHybridCores.

## Rollback
- Instant, no reboot: `sudo sysctl debug.hphwp.pebias=0`.
- Full: copy `installed-backup-1.2.2-b59bd200.kext` back to `/Volumes/OCBOOT/EFI/OCXE/Kexts/ThinkBookHWPFix.kext`
  and reboot. Another copy is in `~/hackintosh/usb/hwpfix-pebias-20261218/ThinkBookHWPFix.kext`.
  Booting OC (HWPFix 1.1.8, no pebias) also avoids it.
