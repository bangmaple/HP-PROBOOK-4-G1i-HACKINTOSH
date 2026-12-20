# wifi-fix: ForbiddenItlwm 0.7.1 "btcoex3d-trace" (TRACE-ONLY, not a fix)

Nothing is installed. Live: btcoex3c 347ad9f1 in OC and OCXE, var 12 stays, no boot-arg or config.plist change.
Staged binary sha256 `45ac2e3f333cef3cfbcac2092e9393fd534b40bf01643e77f59576ada6c761b9`
(marker `forbidden-0.7.1-btcoex3d-trace`, built with `python3 tools/build.py --target tahoe` in
`~/hackintosh/src/wifi-btcoex3d-trace-20261220`, a copy of the btcoex3c tree). Diff: `btcoex3d-trace-vs-btcoex3c.patch`.
`kmutil print-diagnostics -p`: Dependencies OK; the only errors are ownership 501:20 and unsigned, same as every staged kext.

## Problem (12-20 sleep 20:07:40, wake 22:00:46)
Proven from logs: auto-join DID retry and succeed after wake (join 22:00:50, link up 22:00:52.6, IP 22:00:54).
RSSI then fell -53 -> -75 -> -84 within 3 s, backhaul broken 22:01:00, link down 22:01:02.7, then every
association timed out (-3905, scans still worked) until the user power-cycled Wi-Fi (22:03:15 off, 22:03:21 on,
joined 22:03:40). The 3 UMAC faults 0x2010300b (driver clock 333/389/420 s) fall AFTER the toggle, not at link death.
BT had no audio device connected at wake. Wake and the manual power-on both go through `ItlIwx::enable()`;
code reading found no wake-only difference. **Root cause is NOT proven**; AWDL being enabled at 22:00:46.734 with
var-12 listener/GO contexts is a suspect only.

## What this build adds
Registry property `ITLWakeTrace` (ring of 48 lines, on the root registry entry) written at: setPowerStateOff/On,
`enable()`, `disable()`, `iwx_init` done (tx/rx antenna masks, NVM valid ants, SMPS), every `iwx_newstate_task`
entry and exit (state change, error, rssi, channel), fw command timeouts and fatal firmware errors.
No behaviour change otherwise.

## Install (one change per boot, user runs, no sudo)
1. `zsh install.sh status`, then `zsh install.sh kext` (needs both profiles on 347ad9f1; backs up to
   `~/hackintosh/backups/wifi-btcoex3d-trace-<ts>/{OC,OCXE}`; runs ocvalidate). Reboot.
2. Verify: `ioreg -l -w0 -r -c AirportItlwm | grep ITLWakeTrace` (or `ioreg -l -w0 | grep ITLWakeTrace`) shows entries; `strings` of the kext holds the marker.

## Capture at next failed wake (before toggling Wi-Fi)
`ioreg -l -w0 > f.txt` (ITLWakeTrace, ITLFwRestarts, ITLFwCrashRecords, ItlwmWCLTrace, ITLInfraDiag, ItlwmScanStats),
plus `log show --last 10m --predicate 'process == "kernel" OR process == "airportd"'`, with the wall-clock time.
Driver clock = uptime minus total slept time. Also save ioreg before sleeping.

## Rollback
`zsh rollback.sh <backup dir printed by install>` or `zsh rollback.sh btcoex3c`. Reboot.
