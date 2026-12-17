# CoreMonitor 1.1.0 test checklist

Run the stages in order. Ethernet plugged or not does not matter. Do not reboot between A and C. Note the results in HP-NOTES.

## A. Before install (read-only, no root)
1. `~/hackintosh/usb/core-monitor-perf-20261216/CoreMonitor.app/Contents/MacOS/CoreMonitor --perf`: values match `sysctl -n debug.hphwp.status` (EPP 32, PL1 1024, PL4 127, BD PROCHOT 1) and `sysctl debug.xegfx_gt`.
2. `shasum -a 256 -c SHA256SUMS` in the kit dir: all OK.

## B. Install app + helper (HWPFix 1.1.8 still loaded)
1. `sudo bash install.sh`: "helper running", log line `helper 1.1.0 start ... req=set`, then `start src=ac preset=max: epp_override 32->0 max_floor 0->1`.
2. `sysctl -n debug.hphwp.epp_override` = 0, `sysctl -n debug.hphwp.max_floor` = 1, `sysctl -n debug.hphwp.status | grep CPU00` shows `epp=0x00` within a few seconds.
3. Wait 60 s and check EPP is still 0. If it went back to 32, the tune daemon is not deferring: check `tail /var/db/xegfx/hp-tune.log` for "CoreMonitor helper owns".
4. Popover: Perf line "Max Performance (AC) · EPP 0 · PL1 1024 W · GPU ≥1800 · LPM off". Performance... window opens and shows "helper 1.1.0 connected".
5. PL3/PL4/BD PROCHOT controls are disabled with the note "need ThinkBookHWPFix 1.2.0".
6. Security: `python3 -c` or any other process cannot connect. Expected log line: "refused a client: code signing requirement not met" (optional test).

## C. Power source switching (the user rule for Low Power Mode)
1. Unplug: within about 1 s the helper log shows `power=battery preset=max` and EPP stays 0. `pmset -g | grep lowpowermode` = **0**. `sysctl debug.xegfx_gt` min = 1800.
2. Replug: `power=AC`, nothing changes. Low Power Mode is still 0.
3. Battery tab: choose Balanced and save while on AC. Nothing changes now (AC is active). Unplug: EPP 128, PL1 45, PL2 65 (MMIO), max_floor 0, GPU min 1200. Log shows `msr_pl2 ... (err)` once and then `(not writable)`. This is expected: MSR PL2 is not writable on this CPU. Then set the battery tab back to Max Performance.
4. Low Power Mode switches: turn "On battery" on. `pmset -g custom` shows Battery lowpowermode 1 and the log shows "user request: pmset -b lowpowermode 1". Turn it off again. Confirm that unplug/replug never changes it.
5. Sleep/wake (lid, 1 min): after wake the log shows `wake ...` and the values are unchanged.

## D. GPU clamp
1. If `sysctl debug.xegfx_gt` ever shows act ~100 MHz with min 1800 (e.g. after a wake on battery), the helper log shows `clamp clear: replay2 rc=0 replay3 rc=0` within about 30 s. The "Clear GPU clamp now" button also works.

## E. Control hand-back
1. Uncheck "CoreMonitor controls CPU/GPU". Within 1 s the tune daemon re-applies EPP 32 (`sysctl -n debug.hphwp.epp_override`), and the owner flag file is gone. Check it again to restore.

## F. Kernel 1.2.0 (after the coordinator installs `kext/ThinkBookHWPFix.kext` into OCXE and reboots)
1. `sysctl -n debug.hphwp.version` = 120. The `TS:` line is in `sysctl -n debug.hphwp.status`. `bdprochot` = 1, `pl3` = -1, `pl4` = -1. Before anything is written, no TS counter grows.
2. PL4 on AC (Custom, PL4 set 120, save): `TS:` shows `PL4(601)=120W pl4_err=0`. If it shows `pl4_err=4/5`, firmware ignores the write: record it, then set PL4 back to "untouched".
3. PL3: set 100, save. `PL3(615)=...(100W en=1)` or `pl3_err`. Set it back to untouched. A reboot restores 0x615 = 0.
4. BD PROCHOT (expert, on AC only): tick "Disable BD PROCHOT", confirm, save. `TS:` shows `BDPROCHOT(1FC bit0)=0 req=0`, with `core_bd` bits clearing as cores apply it. Run the load test (`OUT=<dir> zsh ~/hackintosh/usb/cpu-freq/pl-tools/run_load.sh`). The guard must re-enable it at >= 95 °C (`tripped=1`, log "re-enabled ... by the kernel temperature guard"). Then untick it again.
5. `sudo launchctl kickstart -k system/local.hp.coremonitor.helper` while BD PROCHOT is off: the helper exit restores 1.
6. Sleep/wake with BD PROCHOT off: after wake `BDPROCHOT ... =0` again (re-applied) and `reapply` counts up if firmware had set it.

## G. Overhead
`ps -o %cpu -p $(pgrep -x CoreMonitor)` with the menu closed should be about 1 % (as in 1.0.2). The helper is idle except for a 15 s tick: `ps -o time -p $(pgrep -f coremonitor.helper)`.

## Rollback
`sudo bash uninstall.sh`. Kext: put 1.1.9 `572fd742` or 1.1.8 `83e34069` back into OCBOOT.
