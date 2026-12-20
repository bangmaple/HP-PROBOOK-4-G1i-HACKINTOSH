# Post-boot verification 2026-12-20 (boot 23:11:09, log window to ~23:17, ~6 min uptime)
Read-only. Source: /usr/bin/log show (622k lines since boot; 39k kernel). NB: zsh `log` is a builtin, use /usr/bin/log.

## Summary
No panics, no GPU hang/wedge, no UMAC/firmware faults. Two leads: needsTrigger rate NOT reduced; VoodooHDA codec 2 TIMEOUT at boot (likely pre-existing). Short window (6 min), idle-ish machine.

## XeGfx core19 0.0.53 - OK
- DMC: "successfully loaded firmware image 'i915/mtl_dmc.bin'" 23:11:17.648, "Finished loading DMC firmware i915/mtl_dmc.bin (v2.23)" 23:11:17.658. Only one DMC line; no DMC errors.
- Zero matches for DC5/DC6/dc_state/underrun/FIFO/GPU HANG in kernel log (note: kext does not appear to log DC transitions, so absence != proof they are entered).
- "media GT up: gts 2 wedged 0x0 media-gt-error 0 media-guc-load-status 0x00000000 guc 10 huc 10 gsc 8".
- Only *ERROR* in whole boot (1): `GT1: GSC proxy handler failed to init` 23:11:17.995 (media GT without MEI by design; GSC proxy not needed; probably pre-existing, not DMC related - compare with older boot logs if desired).
- kms: level=3 pipes=4 cdclk=172800; fastboot commit flip_done in 11120 us.
- debug.xegfx_build = core19 gpu-display-power-20261220 (core18c 0c2dcfcb + 68 mtl_dmc.bin embedded...). debug.xegfx_gt: slpc 1 act 1800-1900 req/min/max 2250 (idle act ~1.8-1.9 GHz with min=2250 requested: floor pinned at 2250 - check whether intended for power goals).
- xegfx pm: "attached under GPU IOPCIDevice, xegfxpcipm=3 ... suspended 0 wedged 0x0".

## XeGfxDisplay 0.7.13 / XeGfxAccel 0.1.29 - OK
- Claim/start OK (phase=2 trial=1 fail=0), "K4: core booted fixed mode 0 (60.002 Hz) desktop 1920x1200".
- 12 mode-change deliveries (24 will/did pairs, all "DidChange -> true"), `setDisplayMode(1) accepted; raster unchanged, 0 register writes` x4, pipes 0/1/2 active, accel+0xc78 enabled bit set.
- page-off flip waits: all ~1.0-2.6 ms, "0 timed out" on every line (up to 16 done).
- WindowServer: XeMTLDriver active; only boot-time CoreDisplay "[ERROR] Setting offline/main display" (23:11:26, standard virtual-FB construction, 3 of 3 FB opened) and sandbox deny for /Library/GPUBundles/xemtl/aircache/.xemtl-wprobe-207.tmp (sandbox noise). No timeouts/hangs.
- kernelmanagerd "invalid codeful kernel extension in the restricted lookup table" for all 5 XeGfx* kexts + "helper could not generate load report": boot-time, loaded anyway; no kext load failures.

## VoodooHDA 3.7.5d2 - OK with one note
- debug.vhda_pm.status: enable 0 ... state D0 entries 0 wakes 0 fails 0 (as expected, PM off).
- `TIMEOUT cad=2, numcmd=1, sent=1, received=0, first verb=0x200f0000` 23:11:17.632 (x1; codec 2 = HDMI/late probe; HDMI late-codec probe mode 2). Also "Association 4..8 (15) trace failed" x5 at 23:11:42 and 20 "<compose failure [UUID]>" lines (log formatting only). Probably pre-existing; compare to previous boot.
- coreaudiod: only boot noise (AirPlayXPCHelper sandbox deny 159, HALS_UCPlugIn construction failed, Unsupported plug-in architectures). No runtime errors.

## Wi-Fi ForbiddenItlwm 0.7.2 - no faults; rate target NOT met
- No FATAL / 0x2010300b / NMI / firmware error / disassoc / reset in kernel log (itlwm lines: init, interface published 23:11:11-12 only).
- Oddity: at 23:13:28.318-.319 corecapture removeCapture for ForbiddenItlwm pipes (StateSnapshots, DriverLogs, DatapathEvents) - capture pipes torn down (unclear trigger; no Wi-Fi power/association event beside it; worth confirming it is not a driver restart. Wi-Fi stayed up, en1 traffic continued).
- kernel `IO80211Family com.apple.p2p.en1: set Datapath Open needsTrigger 0` total 3578 in ~6 min. Per minute (airportd/kernel combined grep): 23:11 297 (partial), 23:12 830, 23:13 339, 23:14 915, 23:15 916, 23:16 281 (partial). => still ~900/min in busy minutes, i.e. NOT reduced vs the ~916/min baseline. Emitted by IO80211Family p2p/AWDL path (threads 0:3b64 1648, 0:2deb 647, 0:28a 615, 0:1c6 512, 0:5fc5 156), accompanied by awdl0 monitorInfraTraffic/setScheduleState churn ("Infra Traffic type changed Idle->Real Time->None", "kAwdlScheduleStateInfraRealTimeNoCachedPeersLowPower/Discovery"), 206+ "monitorAWDLDataMode Ignore changing the state as infraPriority 1". Lead: LQM 10 s/psmidle only affects driver RSSI; the needsTrigger loop is driven by AWDL schedule state flapping from infra traffic (tailscale + rapportd/BLE activity visible nearby) - look at who toggles datapath (sample around 23:14:34 thread 0:3b64).
- RSSI_CHANGED: 220 airportd events / 6 min (~37/min = ~0.6/s) vs previous ~1.5/s (~90/min): reduced ~60%. Per minute 56,50,38,26,36,14(partial), trending down. Kernel-side `M_RSSI_CHANGED RSSI` lines: 28,25,19,13,18,7 per minute.
- sysctl: itl_psm_quiet_s 10, itl_lqm_int_s 10 (as expected).
- sharingd/rapportd: only Manatee/CDP -5403 (iCloud circle, no Apple ID login: expected, 57x) and MediaRemote errors; no AirDrop transfer failures seen.

## Kernel / system
- No panic; no new .ips/.panic in DiagnosticReports since boot (latest sel3 .ips 20:01, harness 15:13; node .diag 23:01 pre-boot).
- Kernel noise only: CFIL sosend() failed 51/65 from io.tailscale.ipn (tailscale), sandbox violations, PMRD ON_STATE->ON_STATE.
- hphwp: v1.2.3-hp hooked=1 active=1 enforce_fix=2074481 calls=2605815; BDPROCHOT tripped=1 last_trip=100C templimit=95 (pkg 77C at sample), PERF_LIMIT 0x11000000. debug.hpecwake not inspected beyond hphwp output.

## Idle wakeups (top -l 2 -s 20 -o idlew, 2nd sample)
kernel_task 95773, codebase-memory 63638 / 6969 / 6939, RustDesk 6250, claude 5711, WindowServer 3643, tailscale 1462, Terminal 946. NOTE: "idlew" in this top build appears cumulative-since-start-of-process (95773/uptime ~380s ~ 250/s), not a 20 s delta (would be 4800/s). If cumulative, kernel_task ~250/s vs previous 130-180/s = NOT improved, though uptime is short and boot activity is included; recheck after 30+ min idle with `top -l 3 -s 60` and diff of two samples. codebase-memory-mcp and RustDesk are user-space wakeup sources unrelated to kexts.

## Root-cause leads
1. needsTrigger ~900/min: AWDL/p2p schedule churn in IO80211Family (infra traffic state flapping + AirDrop listener). Candidate: ForbiddenItlwm reporting infra-traffic/rate events making AWDL toggle schedule; test with AWDL idle (no tailscale traffic) and count per minute.
2. kernel_task wakeups not clearly lower; need delta measurement over a quiet 5-10 min window.
3. 23:13:28 ForbiddenItlwm corecapture pipes removed - confirm cause.
