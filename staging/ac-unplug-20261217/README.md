# ac-unplug-20261217: screen distortion and CPU/GPU hiccup about 1 s after unplugging AC

Status: everything here is staged only. Nothing is installed and nothing has been tested on hardware.
Each sub-kit has its own README, SHA256SUMS (all verified), build script, and install/rollback script.

## Evidence (unplug at 2026-12-17 00:57:53, kernel log in evidence/)

| time | event |
|---|---|
| 52.55-53.56 | X8 head 4: 8 frames/s (normally 29-30). The drop starts **before** macOS sees the unplug. |
| 53.594 | `PMRD ... ac 0`. Firmware `EC0._Q06`: Notify(AC), then UDTS -> TM06 -> PT04 -> GSWS 0xB3 SW-SMI, which sets PL4 to 80 W. |
| 54.135 / .350 / .563 | `iop: GPU not idle after 0 us -- arming anyway`: mark_ms (200 ms) expired and the frame was **armed with its composite unfinished**. |
| 54.376 | CoreMonitor DC profile: GT min 2250 -> 1800. |
| 54.551 | `surface 17: its composite finished 201692 us after the flip stopped waiting` (the GPU stall lasted about 400 ms). |
| 54.6-57.0 | 4-10 frames/s. |
| 57.17 | Display idle-dim and Software Sleep. This may account for part of the reported "2-3 s". |

- **Proven:** the panel scanned out partly drawn surfaces three times (from the accel source and the log). That is the visible distortion. Fix A below targets exactly this.
- **Proven:** the stall starts in firmware or the EC before any OS event, so no OS-side handler can pre-empt it.
- **Proven:** BD PROCHOT can't be turned off on this machine. Every 0x1FC bit0 clear fails (`err=112`, `core_bd=0xffff`). CoreMonitor's `bdprochot 1->0 rc=0` only stores the request.
- **Speculative:** whether the trigger is a charger/EC PROCHOT pulse or the PL4 SMI. The hwpfix recorder and capture-unplug.sh will show it.
- Side observation (baseline-ac capture, while on AC): 1B1 occasionally shows digital readout 0 and the thermal status bit, so the package sits at its TCC limit on AC. That is a background condition.

## Cause, evidence, fix and kill switch

| # | Suspect | Evidence | Fix staged | Kill switch |
|---|---|---|---|---|
| A | Flip arms unfinished frames | 3x "arming anyway", composite finished 201 ms later | **accel/ XeGfxAccel 0.1.25 `399a4ca5` (patch 47, X13):** the flip keeps waiting for its own composite up to 1000 ms, so the last finished frame stays on the panel. Under X11 an unfinished frame is dropped instead. The stuck-worker hatch is moved to x13+250 ms. X13 turns itself off after 8 expiries in a row. | `sudo sysctl debug.xegfxaccel_x13_ms=0` (runtime); boot-arg `xegfxx13=0`; `install-accel-x13.sh back` |
| 1 | PROCHOT at unplug | prochot_log bits set; BD PROCHOT can't be cleared (writes fail on all cores); the stall precedes the OS event | **hwpfix/ 1.2.1 `86d2adbd`:** an AC-notify recorder (61 samples over 3 s of 1B1/19C/64F/1FC/PL4/PL1/GT0 limits, clearing the PROCHOT log after each sample), read with `debug.hphwp.unplug`. **No BD PROCHOT mitigation:** it can't take effect here and would come too late anyway. | `hphwp_unplug=1` (record only, no writes) / `=0` (off) |
| 2 | Battery PL4/PL1 | 1.2.0 leaves PL4 at the firmware's 80 W for 0-15 s and MMIO PL1 at 25 W for up to 30 s | **hwpfix/ 1.2.1 dcfast:** the AC notify starts re-checks at 0-3 s (every 100 ms, then every 250 ms), raise-only, all guards kept | `hphwp_dcfast=0` |
| 3 | HPECWake replay | It does nothing at an awake unplug (source l.220-231; no log line); rebuild matches `8724c44b` | **None needed** (hpecwake/README.md) | - |
| 4 | CoreMonitor + tune at the same instant | The tune script already defers to the helper (owns-cpu-gpu). The helper lowered the GT floor 0.78 s after `ac 0`, in the middle of the stall. | **coremonitor/ helper 1.1.1 `a6d0b3c2`:** 2 s debounce, a lower GT floor held for 12 s, no rewrite of unchanged boost knobs | `sudo touch "/Library/Application Support/CoreMonitor/no-debounce"`; `rollback.sh` |
| 5 | SAGV/QGV/underrun | No underrun, pmdemand or sagv lines. The port has upstream MTL SAGV blocking (tgl_crtc_can_enable_sagv, mtl_find_qgv_points, pmdemand). | **xegfx-core/ core-bwdiag `e0b97d09`:** read-only `bw:` lines in `debug.xegfx_disp` (QGV points, pmdemand qclk, underrun armed) to compare AC with DC. No behaviour change. | `install-xegfx-bwdiag.sh core-back` |

## Install order (user, one change per boot; each step verified before the next)

1. **Accel X13** (the required display fix):
   - `sudo bash accel/install-accel-x13.sh install`, then reboot.
   - `bash accel/install-accel-x13.sh status` should show `X13 on: bound 1000 ms`.
2. **CoreMonitor 1.1.1** (no reboot):
   - `sudo bash coremonitor/install.sh`.
   - helper.log should show `1.1.1 ... debounce=on`.
3. **Test:**
   - On AC with a video or scroll running, run `zsh capture-unplug.sh 14 x13`. Unplug when it beeps.
   - Look for `X13: composite finished after ... armed complete` in the output, and no "arming anyway".
   - The screen should freeze briefly on the last good frame instead of showing a distorted one.
4. **HWPFix 1.2.1** (OCXE only):
   - Run `zsh hwpfix/install-hwpfix.sh kext` and `zsh hwpfix/install-hwpfix.sh dcfast off`, then reboot.
   - Do the unplug test, then read `sysctl -n debug.hphwp.unplug`. This attributes PROCHOT/PL4 to the stall.
   - Then `dcfast on`, reboot, and repeat the test.
5. **Optional:** core-bwdiag:
   - `sudo bash xegfx-core/install-xegfx-bwdiag.sh core`, then reboot.
   - Run `snap ac`, unplug, then `snap dc`.
   - This one is diagnostic only. Remove it with `core-back`.

## Capture script (no sudo)

`zsh capture-unplug.sh [seconds] [label]`:
- samples at 4 Hz;
- records AC state, battery current and voltage, 64F/1B1/19C, GT0 limit reasons, PL4, BD PROCHOT, GT act/req/min, accel mark-timeout/late counters, X13, and `debug.hphwp.unplug` when present;
- adds kernel, powerd and daemon log lines;
- redacts MACs and UUIDs.

It reads only named sysctls (never debug.arlhwp, never enumerates debug). `capture-20261217-013219-baseline-ac/` is a 3 s on-AC baseline.

## Rollback

- accel: `sudo bash accel/install-accel-x13.sh back` (0.1.24 57d9411e), then reboot.
- coremonitor: `sudo bash coremonitor/rollback.sh`.
- hwpfix: `zsh hwpfix/rollback-hwpfix.sh`, then reboot.
- core: `sudo bash xegfx-core/install-xegfx-bwdiag.sh core-back`, then reboot.

## Build (reproducible)

- **accel:** `bash accel/build-accel-x13.sh`.
  - The chain first rebuilds 0.1.12 through 0.1.24 bit-exact: 0.1.24 = installed 57d9411e.
  - It then applies patch 47 and builds twice: `399a4ca58167cb8183275e2ec859c7b30ce08eb808fa2cc53245369cea7302e4` both times.
  - Warnings stay at 41 and the undefined symbols are unchanged.
- **The others:** see the sub-kit READMEs.
  - The hwpfix 1.2.0 rebuild gives dbb9ff0a.
  - The helper 1.1.0 rebuild gives 1134317e.
  - The core rebuild gives e5148648.
  - HPECWake gives 8724c44b.

## Known limits and risks

- X13 trades the distortion for a freeze of up to 1 s (or longer, up to 2 s, if set with xegfxx13=<ms>). During that time WindowServer waits for its transaction, as it would for a slow vblank. If the GPU stays stalled for more than 1 s, the old arm-anyway still happens after 1 s, and 8 such expiries in a row turn X13 off for the boot.
- X13 is ON by default in 0.1.25. This differs from the usual opt-in rule, because the fix is required; the kill switch works at runtime.
- The firmware/EC transient itself (PROCHOT pulse or SMI) cannot be removed from macOS. BD PROCHOT is hardware-locked on, and it protects the battery at the moment the adapter is pulled.
