# ac-unplug-20261217 / hwpfix: ThinkBookHWPFix 1.2.1-hp (AC->DC stall suspects 1 and 2)

Staged 2026-12-17. **Nothing is installed.** The base is the installed OCXE 1.2.0-hp `dbb9ff0a` (source
`~/hackintosh/src/core-monitor-perf/hwpfix-1.2.0`). The unmodified tree was rebuilt to `dbb9ff0a0916b797...` before any
change (cherry-pick on the installed source, no swap).

| file | what |
|---|---|
| `ThinkBookHWPFix.kext` | 1.2.1-hp, sha256 `86d2adbd8a9f9478b52c6997fb2402b8394bff2c529800e02f2c719b06dbab7b` (built twice, same hash) |
| `patches/01-unplug-recorder.patch` | ACPI AC notifier + AC/DC event recorder (`debug.hphwp.unplug`, `unplug_arm`, `UNPLUG:` status line) |
| `patches/02-dcfast.patch` | DC limits react to the AC notify (burst of dc_pl4 + PL1/PL2 re-applies over 3 s) |
| `patches/03-version-1.2.1.patch` | version 1.2.1 / `debug.hphwp.version` = 121, header notes |
| `src/` | patched `ThinkBookHWPFix.cpp`, `build.sh`, `Info.plist` |
| `build-kext.sh` | gate (rebuild 1.2.0 = `dbb9ff0a`), apply 01..03, build, compare with the staged `86d2adbd`, `nm -u` diff |
| `install-hwpfix.sh`, `rollback-hwpfix.sh` | user scripts (no sudo, OCXE only, nothing run by the agent) |
| `SHA256SUMS` | |

Build: `zsh build-kext.sh` (SOURCE_DATE_EPOCH 2026-12-16 12:00, MacKernelSDK + Lilu from `~/hackintosh/src/S0ixStandby`).
`nm -u` is identical to 1.2.0 (340 symbols, no new imports). No IPI or mp_rendezvous was added. The new code
runs only in thread_calls, in the interest handler (stamp + schedule only) and in sysctl handlers.

## Evidence (12-17 00:57:50-00:58:02, `../evidence/`)
| time | event |
|---|---|
| 52.55-53.56 | X8 head 4: **8 frames/1010 ms** (29-30 in the two windows before): the stall starts **before the OS knows** |
| 53.594 | ACPI notify -> SMCBatteryManager -> `PMRD ... ac 0`, the first OS-visible point |
| 54.135-54.563 | "GPU not idle ... arming anyway" x3; surface 17 composite finished **201.7 ms** late |
| 54.344 | AppleSmartBattery poll finished: `ExternalConnected` turns 0 here, **~750 ms after** the notify |
| 54.376 | CoreMonitor sets GT min 2250 -> 1800 |
| 54.58 / 55.86 / 56.91 | X8: 4 frames/1015 ms, 8/1284 ms, 10/1050 ms |

ACPI (read-only `acpi-dump/dsl/dsdt.dsl`): `EC0._Q06` = `PWUP` -> `Notify(AC, 0x80)` -> ... -> `UDTS(1,0)` -> `TM06` ->
`PT04(0x2D)` -> `GSWS(0xB3)` (battery SW-SMI that writes PL4 = 0x280 = 80 W). The AC notify is queued *before* the SMI in
the same `_Q06`, so the SMI lands within ms of the notify (exact order unknown). `\_SB.AC._PSR` has side effects (ACST
update, a WMI event), so the kext never evaluates it. It takes the direction from ExternalConnected instead.

Live state (read 12-17 ~01:5x, `debug.hphwp.status`):
- `TS: ... BDPROCHOT(1FC bit0)=1 req=1 tripped=1 last_trip=104C writes=0 err=112 reapply=6 core_known=0xffff core_bd=0xffff`.
  **The 1.2.0 BD PROCHOT clear never took effect.** 112 = 7 request generations x 16 CPUs. Every per-core write of
  bit 0 = 0 faulted or did not stick (`writes=0`). The 2 s guard saw the bit still at 1 six times (`reapply=6`). Then the
  104 C trip set the request back to 1. CoreMonitor's helper logged `bdprochot 1->0 rc=0` because the sysctl only
  stores the request. **On this machine 0x1FC bit 0 cannot be cleared from macOS.**
- `MMIO_RAPL ... mmio_before=0x42a00000dd80c8 mmio_reapply=6`: the firmware rewrote MCHBAR 0x59A0 6 times this boot,
  and the last time it set **PL1 = 25 W**. The 30 s PL tick put it back to 1024 W. Which event (unplug, replug or wake)
  did it is not known yet. The recorder shows this per sample (PL1 column).
- `DC_PL4: ... fw_raw=0x280 our_raw=0x318 writes=15`: dc_pl4 works. In 1.2.0 it runs every 15 s while on AC (5 s only
  once applied on battery), so after an unplug, PL4 stays at the firmware's 80 W for **0-15 s**.

## Suspect 1: PROCHOT at unplug
**What HWPFix 1.2.0 could see:** only cumulative bits. `1B1`/`19C` prochot_log and the `64F`/GT log bits are sticky
since boot. Nothing ran at the transition, and nothing cleared the logs, so an unplug PROCHOT could not be told apart
from the 104 C load earlier. It had no AC/DC hook at all.

**Added (patch 01, default on): AC/DC event recorder.**
- Hook: `registerInterest(gIOGeneralInterest)` on the IOACPIPlatformDevice `ACPI0003` (`\_SB.AC`). This is the same
  notification SMCBatteryManager uses, and it is the earliest OS-visible point. It is registered at the first 30 s PL
  tick (~20 s after start) and retried for 10 min. The handler only stamps the time and schedules thread_calls.
- Window: one sample at the notify, then every 50 ms for 3 s (61 samples). Each sample holds `0x1B1`, `0x19C` and
  `0x1FC` (of the CPU the sample ran on), `0x64F`, PL4 `0x601` and MCHBAR `0x59B0`, PL1/PL2 MCHBAR `0x59A0`, and
  `GT0_PERF_LIMIT_REASONS` (read-only map). Calling-CPU reads only. The direction is ExternalConnected at the start and
  the end (`ext=1->0` = unplug).
- Log clearing (`hphwp_unplug=2`, default): PROCHOT# log bit 3 of `0x1B1` (package) and of the sampling CPU's `0x19C`
  is R/WC0 (Intel SDM). The write is Linux `clear_therm_status_log()`: (current & log-bit mask) & ~bit 3, so 1 is
  written only to log bits that are already 1. It runs after every sample that shows the bit, so **`L`/`l` in a sample =
  PROCHOT# was asserted since the previous sample**. Clearing also happens at notifier registration, at the end of
  each window, and with `sudo sysctl debug.hphwp.unplug_arm=1`. A faulting access stops clearing for the boot
  (`clear_err`). `0x64F` and the GT register are never written. Side effect: CoreMonitor's "prochot_log since boot"
  now means "since the last clear".
- Read: `sysctl -n debug.hphwp.unplug` (anyone). It shows one line per sample in which anything changed, and a summary
  (first/last ms with live PROCHOT, log samples, EDP samples, GT reasons OR). `debug.hphwp.status` gets an `UNPLUG:` line.

**Opt-in BD PROCHOT unplug window: NOT staged.** Two independent reasons:
1. **Timing cannot work.** The frame rate collapses in the 52.55-53.56 window, before the notify at 53.594. Any
   PROCHOT that causes that part (most likely the charger/EC asserting PROCHOT# when the adapter drops) comes before
   every OS event: the ACPI notify, ExternalConnected and the root-domain message. An OS-side clear of BD PROCHOT
   cannot pre-empt it.
2. **The hardware ignores the write here** (`writes=0 err=112`, see above), so a window that clears bit 0 would be a no-op.

Also, the seconds right after an adapter drop are exactly when PROCHOT# protects the battery from over-current, before
the 80 W PL4 lands. Ignoring it there would be the riskiest moment to do so. The existing `bdprochot` sysctl, its
95 C guard and `-hphwpnobdp` are unchanged.

## Suspect 2: battery power limits (PL4, PL1/PL2)
**Added (patch 02, default on): DC limits react to the AC notify.** The same notify starts a burst at +0 ms, then every
100 ms to 1 s, every 250 ms to 2 s, then 2.5 s and 3 s. Each step runs the unchanged `dcTickLocked()` (dc_pl4) plus the
PL1/PL2 MSR + MMIO re-apply (`mmioPlReapplyNow()`, split out of the 30 s tick; same code). The repeats cover both
unknowns: when the SMI writes 80 W, and when ExternalConnected turns 0 (~750 ms). After the burst the normal DC tick is
re-armed (5 s if applied on battery, else 15 s). Expected result: PL4 back to 99-101 W about 0.75-0.85 s after the
notify instead of 0-15 s. A firmware-lowered MMIO PL1 (25 W) is restored within ~100 ms instead of up to 30 s.

All guards are unchanged. dc_pl4 writes only when ExternalConnected = 0, SoC >= 20 %, battery <= 45 C, >= 10.5 V. It is
also capped by the 10.7 A current budget and the 120 W ceiling, and refused if the lock bit is set. On AC nothing is
written; a previous apply is simply forgotten.

**Transient-lower audit (no lower write found):**
- `pl4WriteRaw`: MSR 0x601 first, then MCHBAR 0x59B0. On a raise the momentary pair is (new, old 80 W), so the
  effective limit never drops below the previous value. dc_pl4 lowers only (a) when it follows the battery-voltage
  budget down, (b) when a guard trips, or (c) on `dc_pl4=-1`. All three are intended.
- MMIO 0x59A0 re-apply: one 64-bit write per field, and only that field changes. A field is written only when it
  differs from the target (1024 W), so it can only raise. If an SMI races between the read and the write, the stale
  value written back for the other field is the *higher* pre-SMI value. The next step fixes the field the SMI lowered.
- MSR 0x610: PL2 never sticks (`err=4`), so `msrPlApply` rewrites the same value at every 30 s tick, and now also at each
  burst step (up to 17 extra identical writes per AC event). Never lower; it is the existing behaviour.
- Replug (DC->AC) while ExternalConnected still says battery: firmware PL4 120/127 W >= our budget, so `allowRaw > fw` is
  false and nothing is written. No lowering.

## Kill switches
| boot-arg | effect |
|---|---|
| `hphwp_dcfast=0` | no burst: 1.2.0 DC timing (`zsh install-hwpfix.sh dcfast off`) |
| `hphwp_unplug=1` | recorder without any MSR write (log bits stay sticky) |
| `hphwp_unplug=0` | no recorder (with `hphwp_dcfast=0` too, no AC notifier at all) |
| rollback | `zsh rollback-hwpfix.sh`: previous kext back, both boot-args removed |

## Install (user, one change per boot, OCXE first)
1. `zsh install-hwpfix.sh kext` and `zsh install-hwpfix.sh dcfast off`. Reboot. This boot adds only the recorder (passive
   plus log-bit clears) and gives an unplug baseline with the 1.2.0 DC timing.
2. Test below. Then `zsh install-hwpfix.sh dcfast on`, reboot, and test again (A/B of the PL4/PL1 restore time).
3. Good on OCXE: `PROFILE=OC zsh install-hwpfix.sh kext` (OC still has 1.1.8 `83e34069`).

Each step backs up the config to `~/hackintosh/backups`, keeps boot-args < 1020 B (now 732 B, adds <= 15 B) and runs
ocvalidate.

## Verify after boot
```
sysctl -n debug.hphwp.version                      # 121
sysctl -n debug.hphwp.status | grep -E '^(UNPLUG|DCFAST|DC_PL4|TS):'   # UNPLUG notifier=1 (after ~20 s), DCFAST on=0/1
/usr/bin/log show --last 10m --predicate 'eventMessage CONTAINS "ACPI AC notifier"'
```
Unplug test (on AC, something animating):
```
sudo sysctl debug.hphwp.unplug_arm=1               # clean PROCHOT logs just before the test
zsh ../capture-unplug.sh 14 dcfast-off             # unplug when it says so (it also saves debug.hphwp.unplug)
sysctl -n debug.hphwp.unplug                       # within a few minutes; the next AC event overwrites it
```
How to read it:
- Sample `+0ms` with `L` (1B1 log) and `armed N ms before the notify`: PROCHOT# was asserted between the arm and the notify,
  i.e. **before the OS event**. This would show that an OS-side mitigation cannot help suspect 1.
- `P`/`p`/`H` in later samples: PROCHOT# still asserted after the notify (how long: `summary: prochot_now first/last`).
- `PL4=127W/127W -> 80W/80W` at +t: the SMI time. With dcfast on, `-> 99..101W` at `DCFAST pl4_ok_at` (~ `ext0_at`).
- `PL1=25W` at any point: the firmware also lowers MMIO PL1 on unplug. With dcfast on it goes back to 1024 W within ~100 ms.
- `E` / `GT0=...PL4/EDP`: the EDP limit active while PL4 = 80 W.

## Proven vs speculative
Proven:
- Source of the installed binary: the 1.2.0 rebuild gives `dbb9ff0a`. 1.2.1 is reproducible (`86d2adbd` x2, also from
  `build-kext.sh`). No new imports.
- The stall begins before the first OS-visible AC event (log timeline). ExternalConnected lags the notify by ~750 ms.
  `Notify(AC)` and the 0xB3 SMI come from the same `_Q06`.
- 0x1FC bit 0 = 0 does not stick on this machine (live counters). CoreMonitor's AC `bdprochot=0` has never been in effect.
- 1.2.0 leaves battery PL4 at 80 W for up to 15 s after an unplug, and a firmware-lowered MMIO PL1 for up to 30 s.
  The firmware has lowered MMIO PL1 to 25 W at least once this boot.
- No transient-lower write in the PL4 / PL1 / PL2 paths (code audit above).

Speculative / not yet tested on hardware:
- That a PROCHOT# pulse (charger/EC) causes the pre-event part of the stall. The recorder's `+0ms` sample will show it.
- How much of the 1-3 s distortion after the event comes from PL4 80 W / PL1 25 W (fixed by dcfast) and how much
  from other causes: CoreMonitor GT min 2250->1800 at +0.78 s, XeGfx "GPU not idle" arming, and WindowServer.
- That the `ACPI0003` name match finds the AC nub. The ioreg node `AC` has `"name" = <"ACPI0003">`, and ACPI nubs match
  IONameMatch on it, but the notifier itself is only proven by `UNPLUG: notifier=1` after the first boot.
- `0x19C` is per core. A sample reads it on whichever CPU the thread_call ran on (shown as `cpu`), so `p`/`l` covers
  only that core.

## Notes for the other kit parts
- CoreMonitor: `bdprochot=0` is accepted by the sysctl (rc 0) but never applied. Its UI/helper should read `TS: writes=/err=`
  and show "not supported" instead of assuming BD PROCHOT is off on AC.
- The new `UNPLUG:`/`DCFAST:` status lines are separate lines; the `TS:` line format is unchanged (CoreMonitor parses it).
