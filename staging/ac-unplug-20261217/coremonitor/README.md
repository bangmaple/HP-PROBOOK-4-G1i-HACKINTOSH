# AC unplug stall, suspect 4: CoreMonitor helper + xegfx-hp-tune at the power-source change. Staged helper 1.1.1 (NOT installed)

## Who writes what on a power-source change (proven from source + logs)
| Writer | On AC <-> battery | Evidence |
|---|---|---|
| `/usr/local/bin/xegfx-hp-tune.sh` (LaunchDaemon `org.hp.xegfx-tune`, `/Library/LaunchDaemons/org.hp.xegfx-tune.plist`; installed sha `f677f885`, the core-monitor-perf patched version) | **Nothing.** The owner flag `/Library/Application Support/CoreMonitor/owns-cpu-gpu` ("coremonitor") exists, so `set_floor` (l.61), `apply_epp` (l.103), `load_profile` (l.80, no pmset), `start_transition` (l.123), `finish_step` (l.133) and `reassert` (l.142) all return before any write. It only reads `debug.xegfx_gt_min` / `..._boost_floor` and logs. | `/var/db/xegfx/hp-tune.log`: `00:57:54 power=batt (CoreMonitor helper applies its own profile)` |
| CoreMonitor helper 1.1.0 (`cmhelper.c`) | `ps_changed` (l.366-373) runs `apply_profile` **at once** on the IOPS notification. EPP / max_floor / PL1-2 / PL3 / PL4 / BD PROCHOT go through `set_if` (l.290-298), which already skips equal values. GT floor goes through `gpu_set_min` (l.230-252), which skips if equal; otherwise it writes `boost_us=0` (every time), waits for `boost_floor==0`, writes `debug.xegfx_gt_min` (an SLPC H2G request in the core), then `boost_mhz`. | `helper.log`: `00:57:54 power=battery ... gpu_min 2250->1800 rc=0`; kernel `00:57:54.376 XEGFX: GT min frequency -> 1800 MHz` |
| powerd | Switches its own per-source pmset settings (Low Power Mode stays 0 per user rule). | - |

- So there is already a **single owner** (the helper). No duplicate writer is active, and the tune script needs no change.
- At this unplug only the GT floor changed. EPP is 0 on both sources. BD PROCHOT: the DC profile wants 1, and the AC
  value was already 1 because the guard tripped at 00:32:17, so it was not rewritten. PLs are equal. HWPFix 1.2.0
  writes are lazy per core with no rendezvous (`ThinkBookHWPFix.cpp` header l.7, l.64).
- The GT floor write landed at 54.376, 0.78 s after `ac 0`, inside the stall window. One composite finished 201 ms
  late at 54.551 (its flip gave up waiting at ~54.349). **Correlation, not proven cause**: the stall had started
  27 ms before the write, and frames were already down to 8/s before the OS saw the unplug (firmware `_Q06` SMI path,
  see `../hpecwake/README.md`).

## Late-frame boost vs the helper's floor (checked)
XeGfxAccel `nvXeBoostLate`/`nvXeBoostExpire` (`~/hackintosh/src/ui-smooth-20261216/nvrm-accel.cpp` l.3000-3040)
saves `cur`, raises the floor through `xgGtMin`, and restores the **saved** floor 150 ms after the last late frame. It
returns at once when `boost_us <= 0` (l.3015).
- The helper writes `boost_us=0` before every floor change and never restores it. Live now: `boost_us=0
  boost_floor=0`. So after the helper's first floor write this boot, the boost cannot fire and cannot overwrite the
  helper's floor.
- Gaps: (a) after boot, if the first apply finds the floor already equal, `boost_us` stays at its 3000 default. (b) The
  2 s wait for `boost_floor==0` can time out and write anyway, and then the boost restores its stale saved floor. In
  both cases the 15 s `reassert` sees `gt_min != want` and rewrites it with the safe sequence. So the overwrite is
  covered within <= 15 s, not prevented. 1.1.1 keeps this as it is.

## Change: helper 1.1.1 (`src/cmhelper-1.1.0-to-1.1.1.diff`)
1. **Debounce**: a power-source change starts a 2 s timer. A newer change restarts it, and a flap back to the old source
   applies nothing. Then `apply_profile` runs once. `periodic()` does nothing while the timer runs. Battery-percent
   IOPS notifications are ignored as before.
2. **GT floor lowering held**: for 2 + 10 s after the change, `gpu_set_min` refuses to *lower* the floor and logs
   `gpu_min A->B deferred`. Raises (DC -> AC) go through at the 2 s apply. At +13 s a "floor hold over" apply lowers
   it, so the DC floor's SLPC request lands ~13 s after the unplug, outside the transient. A user `set_profile` /
   `apply_now` from the app cancels the hold.
3. **No rewrite of unchanged values**: EPP, max_floor, PLs and bdprochot were already skipped when equal (`set_if`).
   `gpu_min` was too. New: `boost_us` is written only if it is not already 0, and `boost_mhz` only if it differs.
- Not changed: wake path (+3 s apply), autoclamp, XPC/security, Low Power Mode, the tune script, profiles.plist format.
- **Kill switch** (back to 1.1.0 behaviour, no restart, checked at each power event):
  `sudo touch "/Library/Application Support/CoreMonitor/no-debounce"`. Remove the file to re-enable.

## Build (reproducible)
Source: `~/hackintosh/src/ac-unplug-20261217/coremonitor/` (copy of `usb/core-monitor-perf-20261216/src` + `build.sh`).
- Gate: the unmodified tree rebuilt bit-identical to the installed app (`7d14676b...`, helper `1134317e...`, cdhash
  `5d49aa2d...`).
- Patched, built twice (`OUT_DIR=<dir> bash build.sh`, CLT only), both identical:
  - helper `a6d0b3c27509ed912422129d70e0a9d33a73453e6cf89b71c8c8a968a27f8d3b`
  - app main `b000a6d78549bbe75952c2b249e817bda122d15d83698f0305b3dfb1b8f2ef87` (app source unchanged; the ad-hoc signature
    covers the bundled helper)
  - app cdhash `e0e4869d2b22422278e07c4b5f8554d86117dd77`. The app cdhash changes, so install.sh re-pins
    `client-requirement`.
- Self-check: `src/test_hold.c` (fake sysctls): hold blocks a lowering, a raise goes through, no write when unchanged,
  lowering works after the hold. `clang -framework CoreFoundation -framework IOKit src/test_hold.c -o /tmp/t && /tmp/t`
  prints `test_hold: ok`.

## Install (user, one change per boot; no reboot needed)
```
sudo bash ~/hackintosh/usb/ac-unplug-20261217/coremonitor/install.sh
```
Checks SHA256SUMS and that the installed helper is 1.1.0 (`FORCE=1` overrides). Backs up the app, helper, plist,
client-requirement and profiles.plist to `/Library/Application Support/CoreMonitor/backup/pre-1.1.1-<ts>/`. Installs
the app + helper, re-pins the cdhash, and restarts the helper LaunchDaemon and the app. The tune script is not touched.

## Verify
1. `tail -3 /Library/Logs/CoreMonitor/helper.log` shows `helper 1.1.1 start: ... debounce=on`.
2. Unplug AC: the log shows `power=battery ... gpu_min 2250->1800 deferred` ~2 s after the unplug, then
   `floor hold over ... gpu_min 2250->1800 rc=0` ~13 s after it. The kernel line `XEGFX: GT min frequency -> 1800` comes ~13 s later.
3. Did the distortion go away? If it did not, the remaining cause is the firmware `_Q06` SMI path or the EC (frames
   dropped before `PMRD ac 0`), not the helper.
4. Replug: `power=AC ... gpu_min 1800->2250` ~2 s after the replug.

## Rollback
`sudo bash ~/hackintosh/usb/ac-unplug-20261217/coremonitor/rollback.sh` restores the newest `pre-1.1.1-*` backup
(helper 1.1.0 `1134317e`). For an instant A/B without reinstalling, use the `no-debounce` file.

## Proven vs speculative
- Proven: the tune script writes nothing while the helper owns the knobs. The helper wrote only the GT floor at this
  unplug, 0.78 s after `ac 0`. HWPFix writes have no rendezvous. The late-frame boost is disabled (`boost_us=0`)
  and its overwrite case is covered by the 15 s reassert. The 1.1.1 hold logic passes the self-check. The builds are
  reproducible.
- Speculative: that the SLPC floor write at 54.376 makes the visible stall worse. The first frame drop came before
  macOS saw the unplug, so 1.1.1 can at best remove the second part (54.35-54.55).
