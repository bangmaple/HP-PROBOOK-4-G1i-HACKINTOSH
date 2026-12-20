# Overnight sleep drain, 2026-12-16 (HP ProBook 4 G1i, Arrow Lake-H)

Read-only investigation. Nothing was installed and no settings were changed. One fix (a low-battery shutdown guard) is staged in `~/hackintosh/usb/overnight-drain-20261216/`.

## Short answer

* **The ECWK dark wakes did not cause the drain. The drain caused them.**
  * Each ECWK dark wake came when the battery had dropped by exactly 1 %. That is the HP EC's battery-status event (`_Q09` → `Notify(BAT0, 0x80)`).
  * Drain was steady at 1 % every ~5 min, so there were ~12 wakes an hour.
  * Below ~11 % the EC reports more often (every ~80 s). At 0 % it reports every ~30 s. That is the "rising rate" in the log.
* **The machine used about 6 W while "asleep", for 7.6 h.**
  * Deep Idle never reached S0ix. S0ixStandby recorded **SLP_S0 = 0 %**.
  * The package is almost certainly held at PC2. The Comet Lake `Cpuid1Data` spoof caps it there (known, see acpi-opt X1).
  * The fans ran all night, and the CPU was at 50–58 °C at every dark wake. That is the heat.
* **Nothing shut the machine down at low battery.** Hibernation doesn't work on this machine yet (hibernatemode 0, standby 0, only Deep Idle sleep). macOS has no low-battery action during sleep, so it kept dark-waking at 0 % until the EC cut power at ~12:44.
* **HPECWake 1.1.1 is not the cause.** It doesn't create EC events. The EC raises its SCI on every battery change no matter which driver is loaded. 12-16 was the **first sleep on battery ever**, so no earlier night can be compared.

## 1. Evidence (proven)

### Timeline (pmset log, kernel log, S0ixStandby history, iStat Menus history DB)

* **Sleep start.** The machine slept at 04:40:12 on battery at 100 %. HDMI (DELL) had been unplugged during the 04:38 dark wake (`X3k HDMI-A-1 unplugged`).
  * The LG on USB-C (pipe C, head 6, 3840x2160) stayed configured all night. Every wake shows the head-6 scanout LIVE.
  * No unplug was ever detected for pipe C, so it's unknown whether the LG was physically connected.
* **Overnight wakes.** From 04:40 to 12:44 there were 151 DarkWakes "due to ECWK" and 5 RTC/Maintenance. There were no full wakes and no failures.
* **Time split.**

| | Seconds | Share |
|---|---|---|
| Asleep (Deep Idle) | 27,362 | 94 % |
| Dark wakes | 1,780 | 6 % |

  Dark wakes lasted 5–45 s (most 5–20 s). CPU load in them was ~3 % (iStat: user 1.6 %, sys 1.8 %). Nothing was spinning.
* **Wakes per hour, and what each wake corresponds to.**

| Hour | Wakes |
|---|---|
| 05:00–10:00 | 12–14 per hour |
| 11:00 | 28 |
| 12:00 | 45 |

  * Before ~11:37, almost every wake comes with a 1 % step. Examples: 05:02:54 at 98 %, 05:07:44 at 97 %, 05:12:58 at 96 %, and so on.
  * Below 11 % the interval is ~85 s. At 0 % it is ~25–30 s, which is the EC's critical-battery alarm.
  * One glitch: at 12:42:08 the EC reported 100 % for one sample while at 0 % (9.9 V).
* **Drain was linear,** about 12.5 %/h (100 % at 04:52 → 50 % at 08:50 → 0 % at 12:29).
* **Power estimate.**
  * Battery: 4607 mAh × ~11.4 V ≈ 52 Wh. Draining it in 7.8 h ≈ **6.7 W average**.
  * If the dark wakes ran at ~12 W, they used ~6 Wh (~11 %). That leaves **~5.5–6 W in Deep Idle itself**.
  * A working S0ix laptop sleeps at ~0.3–0.5 W (< 1 %/h).
* **No S0ix.**
  * `~/Library/Application Support/S0ixStandby/history.json` shows `slpS0Percent: 0` for the 04:38 sleep. It is also 0 for the only other metered sleep (12-15 21:37, AC).
  * The current boot shows `Residency counter at start = 0`. The LPIT SLP_S0 counter at 0xfe00193c has never moved on this machine.
  * `C-state meter = No`: the ARL meter is staged in sleep-audit B, not installed. So PC2 vs PC6/PC10 is **not measured**.
* **Heat (iStat history, 90 s samples taken during dark wakes, 62 samples).**
  * CPU sensors 50–58 °C (max 75 °C). A package that had idled deeply for 5 min would be near ambient.
  * Fans 960–2940 rpm all night.
  * Battery current −0.6 to −1.7 A at ~11 V. That is the dark-wake load plus the EC's average.
* **What each dark wake does.** It is a full XeGfx resume and suspend (GuC/HuC firmware reload, ~300 ms each way), re-checks pipes B and C, brings Wi-Fi up, then goes back to Maintenance Sleep.
  * XeGfx suspend logs `i915 raw-wakerefs=1 wakelocks=1 on cleanup` and `drm_WARN_ON(!poll_enabled)` every time. That is a leaked display wakeref (see §2).
* **Wake source plumbing.**
  * `SSDT-HPECWAKE` gives proxy `ECWK` `_PRW 0x6E`. On this HP, every EC query (battery, AC, thermal, lid, power button) arrives on that one GPE.
  * HPECWake 1.1.1 drains the queries at wake with QR_EC 0x84 and keeps the machine dark unless the lid is open or `_Q30` (power button) came in.
  * It does not log the query bytes per wake. Only the last one is kept, in ioreg `LastWakeQueries`, and that was lost at the 13:08 boot.
* **Battery events in the DSDT** (`dsdt-fix/dsdt-orig.dsl`):

| Query | What it does |
|---|---|
| `_Q09` | `Notify(BAT0, 0x80)` + IETM ODVP (battery status) |
| `_Q08` | BAT0 0x81 (battery information) |
| `_Q06` | AC adapter |
| `_Q05` | thermal sensors |
| `_Q0A` | lid |
| `_Q30` | power button |

  Matching 1 % steps to `_Q09` is a strong inference, but **not proven byte-for-byte** (see the check in §4).
* **pmset.** `hibernatemode 0`, `standby 0` (standbydelay values unused), powernap 0, tcpkeepalive 0, `sleep 0`.
  * Sleep policy: `StandbyDisabled, AutoPowerOffDisabled`, type 7 (Deep Idle). `pmset -g` also shows "sleep prevented by caffeinate, coreaudiod". That doesn't block lid sleep.
  * Hibernation is blocked for the reasons in `usb/hibernation-20261215` (RTC single bank, OC HibernateMode None, no HibernationFixup). Setting `hibernatemode 3` alone would do nothing: type 7 never writes an image.

## 2. Why "sleep" used ~6 W (proven vs. likely)

| Factor | Status | Effect |
|---|---|---|
| SLP_S0 never asserted (no S0ix) | **proven** (0 %) | the platform stays in S0 idle, so PCH, memory and VR rails stay up |
| Package capped at PC2 by the Comet Lake CPUID spoof (MWAIT hints from the CML table) | **very likely**: S0ixStandby SETUP.md measured "PC2 99 %" with CML vs "PC10 99 %" with Ice Lake on RPL; acpi-opt measured PC2-only when awake here | the biggest single item, roughly 3–5 W on ARL-H |
| Fans running in sleep (EC fan curve sees 50 °C+) | proven (iStat) | ~0.5–1 W, self-sustaining |
| Display engine has no DMC/DC states; leaked i915 wakeref at suspend; USB-C pipe C kept configured, TC port possibly still owned | speculative | can block PC10 / SLP_S0 even after X1 |
| Dark wakes (156 × ~11 s, full GPU/Wi-Fi resume) | proven | ~10 % of the battery |
| CPU busy in dark wakes, runaway timers (SMCSuperIO, VoodooHDA, ForbiddenItlwm) | **ruled out** as the main cause: 3 % CPU in dark wakes; the CPUs are halted in Deep Idle (CPUs 1–15 are restarted at every wake) | small |

## 3. Fixes, in order (one change per boot; the user installs everything)

1. **Safety net, now: low-battery shutdown guard (staged, no reboot).**
   * What it is: a LaunchDaemon that runs every 60 s, and on each wake including dark wakes. On battery it does `shutdown -h` if the lid is closed and charge is ≤ 8 %, or at any lid state when charge is ≤ 2 %.
   * Install: `sudo zsh ~/hackintosh/usb/overnight-drain-20261216/lowbatt-guard/install.sh`
   * Rollback: `sudo zsh …/lowbatt-guard/rollback.sh`. Pause it with `sudo touch /etc/lowbatt-guard.off`. Change the thresholds in `/etc/lowbatt-guard.conf` (`LID_PCT=10`).
   * Tested offline with mocked pmset/ioreg (7 %/lid closed → shutdown, 9 % → no, 2 % → shutdown, AC → no). Not yet tested in a real dark wake.
   * Check after a night: `cat /var/log/lowbatt-guard.log`.
2. **Until 3 and 4 are done: don't leave it sleeping on battery overnight.** Shut it down, or leave it on AC. On AC it is also hot (same ~6 W), but the battery stays full; SSDT-HPBATFULL stops the AC gauging wakes. Unplug the USB-C/LG and HDMI **before** closing the lid. Pipe C stayed configured all night and a USB-C unplug in sleep is not detected.
3. **Measure: install sleep-audit B** (S0ixStandby 0.10.5 + ARL C-state meter).
   * Install: `bash ~/hackintosh/usb/sleep-audit-20261215/install-sleep-audit.sh s0ix OCXE`, reboot. Rollback per that README.
   * Then run a 30-min battery lid sleep with no externals and no Ethernet. Read `Last C-state percent` and the battery Δ%.
   * Expect PC2 ≈ 99 %, PC10 0. That confirms the cap.
4. **Remove the PC2 cap: acpi-opt X1** (Ice Lake `Cpuid1Data`).
   * Kit: `~/hackintosh/usb/acpi-opt-20261215`, alone, after B. It also changes the XCPM P-state table, so recheck CPU performance and HWPFix.
   * Target: PC10 > 90 % in sleep and < 2 %/h drain. The ECWK wake rate then falls by itself, to ~1 per hour (one per 1 %).
   * If PC10 is reached but SLP_S0 stays 0, next look at the display engine (DMC/DC6) and TCSS. Also try S0ixStandby `s0ixfn=0x198`, but it needs boot-arg room (≤ 10 bytes free, so drop something first).
5. **pmset (recommend only, no change now).**
   * Keep `hibernatemode 0` until the hibernation kit is installed and verified. `standby`/`autopoweroff` do nothing on this machine (there's no SMC standby timer).
   * After the hibernation kit (`usb/hibernation-20261215`) works, use `sudo pmset -b hibernatemode 25` or the HibernationFixup auto-hibernate as the real safety net, then retire the guard.
6. **Optional, not recommended yet: no EC wake during battery sleep.**
   * How: disable `SSDT-HPECWAKE`. Then only the power button wakes the machine, and lid-open doesn't.
   * You can't mask individual `_Qxx` events in an SSDT. All EC queries share GPE 0x6E, and the GPE fires before the query byte is read, so a per-event filter can't stop the wake.
   * Saves ~10 % per night today, and almost nothing once fix 4 works.
7. **Small follow-ups for the agents** (not staged):
   * HPECWake: IOLog the wake query bytes per cycle, so the next night proves `_Q09`.
   * XeGfx: the leaked raw wakeref at suspend (`raw-wakerefs=1 wakelocks=1`) and the pipe-C TC unplug-in-sleep detection.

## 4. Checks after the next battery sleep (within 10 min of waking)

```
pmset -g log | awk '$4 ~ /^(Sleep|Wake|DarkWake)$/' | tail -20     # Δ% per wake, interval
ioreg -rw0 -c HPECWake -d1 | grep -E '"(Cycles|DarkStays|LastWakeQueries|LastReason)"'   # expect 0x09 for battery wakes
cat ~/Library/Application\ Support/S0ixStandby/history.json | tail -15                   # slpS0Percent
ioreg -rw0 -c S0ixStandby -d1 | grep -E '"(Sleep count|Last C-state percent|ARL C-state probe)"'   # after fix 3
cat /var/log/lowbatt-guard.log                                                          # after fix 1
```
Drain target: < 2 %/h. The incident night was 12.5 %/h.

## Files

* `~/hackintosh/usb/overnight-drain-20261216/README.md` (sha256 list, install and rollback)
* `~/hackintosh/usb/overnight-drain-20261216/lowbatt-guard/` (`lowbatt-guard.sh`, `local.hackintosh.lowbatt-guard.plist`, `install.sh`, `rollback.sh`)
* Working data (scratchpad, may be cleared): pm.txt, the overnight kernel log (`k_all.txt`, 180k lines 04:35–12:45), the iStat history copy.
