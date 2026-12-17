# boot-speed-20261216: startup and shutdown time on the HP ProBook 4 G1i (OCXE)

Staged only. Nothing here has been installed. All numbers come from the boots at 17:03, 17:47, 18:43 and 19:06
on 2026-12-16 (OCXE, macOS 26.7.3). You can re-measure them at any time with `bash boot-time.sh 4`.

## 1. Where the time goes (measured)

| Phase | 17:03 | 17:47 | 18:43 | 19:06 | Source |
|---|---|---|---|---|---|
| **Previous shutdown**, from confirming Restart to the OpenCore start | 41.2 | 27.9 | 46.2 | 29.8 | loginwindow `logout state:`, launchd, OC log file name (UTC) |
| . confirm until all apps have quit (PointOfNoReturn) | 3.3 | 2.5 | 3.3 | 3.8 | loginwindow |
| . until launchd starts the system shutdown, then until the last logged line | 0.9 | 0.9 | 0.9 | 1.0 | launchd (logd dies here) |
| . **"dark" part**: the rest of the kernel shutdown, plus HP POST, plus any F9 menu use | **37.0** | **24.4** | **42.0** | **25.1** | nothing is logged here |
| . a shutdown_stall report was written | yes | yes | yes | no | DiagnosticReports |
| **OpenCore** total | 4.3 | 5.0 | 4.6 | 6.2 | timestamps inside the OC log |
| . time the picker waited for your Enter key | 0.9 | 1.6 | 1.0 | 1.5 | OCB "Showing menu" to OCHK "FreeHotKeys" |
| . OC handing over, then boot.efi, until the kernel starts | 1.7 | 2.0 | 2.4 | 0.8 | 1 s resolution |
| **Kernel start to login window shown** (the machine's part) | 18.5 | 20.9 | 18.4 | 19.3 | see below |
| . kernel start to launchd | 2.1 | 1.9 | 2.4 | 2.0 | "BSD root" is at +1.4 s; there is no root wait |
| . launchd until the Aux KC XeGfx kexts are loaded | 5.2 | 4.8 | 4.6 | 5.2 | kernelmanagerd load notice (it lags the real start by about 1 s) |
| . XeGfx boot stage 1 until XeGfxAccel is READY | 5.2 | 4.9 | 5.1 | 4.9 | contains 2 deliberate 3 s sleeps (see item B) |
| . Accel READY until loginwindow connects to WindowServer, then the UI is shown | 5.2 | 8.5 | 4.9 | 6.2 | WindowServer is silent from launchd+0.5 s until the Accel is READY |
| login UI until the password is accepted (this is you) | 6.3 | 6.2 | 5.9 | 5.4 | |
| **Password to login complete** | 13.1 | 12.2 | 9.9 | 11.5 | |
| . password to Finder/Dock to desktop ready | 3.3 | 3.2 | 2.8 | 5.7 | |
| . **desktop ready until login items start** (TAL waits for restored apps) | **9.8** | **9.0** | **7.0** | **5.7** | talagentd: `Still waiting for registration from com.google.Chrome` |

Detailed critical path of the 19:06 boot (`log show`):
`kernel 47.0` > `launchd 49.0` > `WindowServer "Server is starting up" 49.5`. WindowServer then waits for a framebuffer:
`Aux KC XeGfx loaded about 52.9` > `XeGfx boot-armed: "stages 1..7 start in 2000 ms" 53.17` > `stage 1 55.17` > `stage 4 done 56.75`
(KMS commit 1.11 s) > `XeGfxAccel start 56.77: "sequence in 3000 ms"` and `XeGfxDisplay start complete 57.02: "delayed L0 gate"`
(XeGfxL0Ready published 3 s later) > `Accel 1/6 head gate open 00.02, READY 00.02` > `WindowServer session 01.03` >
`loginwindow WindowServerConnectionMade 03.74` > `LoginwindowUIShown 06.26`.

Things that were checked and are not on the critical path: FileVault is off. "Still waiting for root device" does not appear.
The kernel phase is 2 s. The OC-injected kexts (VoodooHDA lateprobe, S0ixStandby, HPECWake, VoodooI2C, AMFIPass) all start
before launchd or run on their own threads. The DMC firmware `error 60` lines (57.2 s and 59.2 s) come from an asynchronous
loader thread. The XeGfx stack cannot be moved out of the Aux KC to start earlier, because XeGfxDisplay, IntelFB, AGDC and Accel
link against kexts that exist only in the System KC (oc-portable-20261215 finding, HP-NOTES 12-15 03:3x).

The ESP has only **11 MiB free** (100 % full). 159 OpenCore file logs of 256 KiB each (about 40 MB) are on the ESP root.

## 2. Proposals ranked by seconds saved

| # | Item | Saves | Evidence | Debug impact / risk | Staged? |
|---|---|---|---|---|---|
| A | Turn off "Reopen windows when logging back in", or quit Chrome before a restart | **5.7-9.8 s** until the login items run (hpfnkeysd, xebrightkeys, CoreMonitor, iStat, BetterDisplay, S0ixStandbyApp all spawn at the "LoginItems" step). The desktop itself does not appear sooner. | 19:06: Chrome did not register until 22.3, and LoginItems started at 23.0 | None. You lose the window restore. | No. This is your setting: untick the checkbox in the Restart dialog, or run `defaults write com.apple.loginwindow TALLogoutSavesState -bool false` |
| B | XeGfx stack: shorten the fixed boot sleeps (code change for the display-stack owner) | **about 3.5-4.5 s** from kernel start to login UI | The core waits `XG_BOOT_DELAY_MS 2000` (`src/idrfix/NvGfx-idrfix/gpu/xegfx/shim/src/xnu/xg_kext.cpp:2122`). XeGfxDisplay publishes XeGfxL0Ready 3000 ms after start (`kexts/XeGfxDisplay/src/XeGfxDisplay.cpp:3888`). XeGfxAccel sleeps `gBootArmDelayMs 3000` (`nvrm-accel.cpp:165`). The last two run in parallel, so **both** must drop to gain anything. | **High.** These sleeps protect against a known IOFramebuffer::getAttributeExt crash and a matching race. Make them boot-arg tunables, keep the defaults, try about 500 ms on OCXE only, and keep OCSAFE ready. The core must stay the ONE merged core (rebuild on the shutdown-fast-x3 chain, fastclose last). | No. This needs 3 kext rebuilds and hardware trials. |
| C | `nofilelog`: Misc/Debug/Target 65 to 17 | **about 1.3-2.4 s** in OpenCore | Each of the 1126 OC log lines costs at least 2-3 ms. The sum of these per-line floors is 1.27-2.37 s per boot. The OC manual says file logging "is attempted in the safest manner and thus, is very slow". | Low. The OC log stays available in macOS through the volatile UEFI variable: `nvram 4D1FDA02-38C7-4A6A-9CC6-4BCCA8B30102:boot-log \| awk '{gsub(/%0d%0a%00/,"");gsub(/%0d%0a/,"\n")}1'`. It is limited to 32 KB and has no timestamps, so boot-time.sh then shows "OC n/a". `install-boot-speed.sh oclog` turns file logging back on. | **Yes** (in the staged configs) |
| D | `nopicker`: ShowPicker false (PollAppleHotKeys stays true) | **0.9-1.6 s**, and you no longer need to press Enter | Measured picker wait (it is your key press) | You must hold Esc or Option while OC starts to get the picker (Windows, Recovery, Reset NVRAM). Windows also works from F9. The default boot entry is macOS (efi-boot-device). | No, optional install item |
| E | `timeout`: Timeout 5 to 2 | 0 s when you press Enter. Up to 3 s when nobody is at the keyboard (for example a RustDesk remote reboot). | The picker always waits for the Timeout when unattended | None. The picker is still shown. | **Yes** (in the staged configs) |
| F | `noverbose`: remove `-v` (keepsyms=1 and debug=0x100 stay) | 0-1 s (not proven) | About 6500 kernel lines are printed to the console before the login UI. The kernel phase itself is only 2 s. | **Loses the on-screen boot text**, which is your main tool for diagnosing hangs. Try it only when the stack is stable. | No, optional install item |
| G | Shutdown, the dark part (24-42 s) | unknown | No log covers it. The 4 stall reports show only user-space processes still alive 2-3 s after the shutdown started: duetexpertd in all 4 (blocked in `ATXLocationManager updateLocationWithTimeout`, a CoreLocation wait), sideloadly-daemon, the AlDente license helper and ReportCrash (18:42), the xegfx-tune bash and hp-powerwatch (17:02), amsaccountsd and milod (16:11). There are no XeGfx or WindowServer frames anymore (fastclose works). The 19:06 boot had no stall and took 25.1 s, but 17:47 had a stall and took 24.4 s, so the stalls do not explain the 37-42 s cases. | Optional: (1) once, time the gap from the screen going dark to the HP logo with a stopwatch, to split the kernel tail from POST. (2) Speculative: Location Services > System Services > Suggestions & Search off (targets the duetexpertd wait). (3) Speculative: HP BIOS Fast Boot or a "POST HotKey delay" of 0, if present. | No |
| H | `purge-oclogs` | 0 s | ESP 100 % full | None. The logs are moved to ~/hackintosh/backups/oclogs-<ts>/. A full ESP makes future kext or config installs fail. | Install item |

Expected total from the staged set (C+E): about 1.3-2.4 s per boot, plus up to 3 s on unattended boots. With A, the login
items are ready 6-10 s earlier. B is the biggest remaining machine-side gain, but it needs kext work.

## 3. Files

| File | What |
|---|---|
| `boot-time.sh` | Read-only timeline: `bash boot-time.sh [N]` covers the last N boots (previous shutdown, OC, kernel, display chain, login). No sudo. |
| `install-boot-speed.sh` | `status` or `<item>...` (`nofilelog timeout nopicker noverbose oclog purge-oclogs`). It edits **both** EFI/OC and EFI/OCXE the same way with Python plistlib, keeps `boot-args` in NVRAM Delete, refuses boot-args of 1015 bytes or more, runs ocvalidate on both, and restores both automatically if validation fails. Backups go to `~/hackintosh/backups/config-{OC,OCXE}-bootspeed-<ts>.plist`. |
| `rollback.sh` | Restores both configs saved by the last install run (or `rollback.sh <ts>`), then runs ocvalidate. |
| `config-OC.staged.plist`, `config-OCXE.staged.plist` | The live configs with **only** C+E applied: diff = `Misc/Debug/Target 65 to 17` and `Misc/Boot/Timeout 5 to 2`. PlatformInfo is redacted, so these are for review and diff only. **Do not copy them to the ESP**; use the install script, which edits the live files. ocvalidate: no issues found (both). |

The installer was tested on a scratch copy of the ESP. The tests covered status, nofilelog+timeout, nopicker+noverbose,
rollback, an unknown item (refused before any backup) and purge-oclogs (keeps the newest 10). ocvalidate reported no issues
after every step.

## 4. Install (you; one change per boot so each one can be measured)

```
cd ~/hackintosh/usb/boot-speed-20261216
bash boot-time.sh 2                 # baseline (already in the table above)
bash install-boot-speed.sh purge-oclogs     # optional: frees about 37 MB on the ESP first
bash install-boot-speed.sh nofilelog        # C
# restart, then:
bash boot-time.sh 1                 # the OC phase shows n/a now; compare "previous shutdown ... -> kernel start" and the kernel/login rows
nvram 4D1FDA02-38C7-4A6A-9CC6-4BCCA8B30102:boot-log | head -c 300   # the OC log is still there
bash install-boot-speed.sh timeout          # E (or nopicker for D)
```
Optional later: `bash install-boot-speed.sh noverbose` (F). A is the TAL setting in item A above.

Verify after each boot: `bash install-boot-speed.sh status` shows the same values for OC and OCXE, and `sysctl -n kern.bootargs | wc -c` is under 1023.

## 5. Rollback

`bash rollback.sh` restores the configs from before the last install run. For an older state, run `ls ~/hackintosh/backups/*bootspeed*`
and then `bash rollback.sh <ts>`. To undo only C: `bash install-boot-speed.sh oclog`. If macOS does not boot at all, choose
OCSAFE or OCGOP in the firmware boot menu (F9); they are untouched.

## 6. Proven vs speculative

- Proven from logs: every number in the table. The TAL wait for Chrome before the login items. The two 3 s sleeps and the 2 s sleep in the XeGfx chain, and that WindowServer waits for them. The OC per-line logging floor. The ESP being full.
- Estimated: C saves 1.3-2.4 s (the per-line floor includes a little real work). B saves 3.5-4.5 s (assumes about 0.5 s is enough for each sleep, which is untested).
- Speculative: F (verbose cost) and every item under G (shutdown dark part). The split between the kernel tail and POST is unknown.
