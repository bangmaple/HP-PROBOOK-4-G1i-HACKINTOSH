# ForbiddenItlwm 0.7.3 "fatal-fast" (staged, NOT installed)
Base: installed 5f8e597b (0.7.2 psm-idle). Marker `forbidden-0.7.3-fwfatal`, binary sha256
`77d54b798d7061230ec5d5d02357bc886195ee7400cdb1dffd2f5a5b02a62623`. Source: ~/hackintosh/src/wifi-awdlchurn-20261220
(`python3 tools/build.py --target tahoe`). Patches vs 0.7.2: 0001-fail-fast-after-fatal.patch (ItlIwx.cpp), marker.patch.
No new boot-arg, itlaudit bit or sysctl; imports identical to 0.7.2 (no mp_rendezvous); kmutil print-diagnostics -p shows
only the same ownership/ad-hoc-signature lines as 0.7.2, dependencies OK.

## Problem 1: "set Datapath Open needsTrigger 0" ~916/min is IO80211 by design, not a driver mis-report
Chain (IO80211Family 26.7.x disassembly): IO80211AWDLPeerManager::reportDataPathEvents, AW-start event (41) ->
(AWDL presence mode ivar != 0 and infra interface present) IO80211Controller::setCurrentChannel(NULL) ->
setPrimaryInterfaceDatapathState(true) -> IO80211PeerManager::setDataPathState, which logs the line every call (no dedupe).
Presence mode is 4 by default (IO80211AWDLPeerManager::configure) and is only changed by our answer to set AWDL_PRESENCE_MODE
(0x802869c8). Measured 5 min: 4577 lines = 15.25/s = 65.5 ms spacing = one AW (64 TU) = ITLAWDLAwStartPosts rate (+153 in 10 s);
lines occur only while en1 is enabled and awdl0 is up (stopped at the 22:01 Wi-Fi disable, resumed with it). A real Broadcom
posts the same AW-start event, so the rate is the same. Nothing to fix in our reports; the only levers are fewer AW events
(AirDrop discovery latency: not changed) or refusing presence mode (breaks IO80211 AW sanity checks): both rejected.

## Problem 2: 28 s recovery after a firmware fatal error (fixed) ; why the firmware dies (not proven)
ITLWakeTrace of this boot (NOT after a sleep): assoc RUN 11.7 s; `cmd timeout 0x191` (BEACON_TEMPLATE, AWDL listener GO link)
at 39.96 s; `FATAL firmware error state 4` at 105.6 s; then 14 more cmd timeouts (0x309 LINK_CONFIG, 0x308 MAC_CONFIG, 0x517
SCD_QUEUE_CONFIG, 0x30c, 0x11e TXPATH_FLUSH) 2.1 s apart until 133.0 s; `init ok` at 133.455 s. Cause of the delay: the
FATAL interrupt handler only queued iwx_init_task; it did not mark the firmware dead (IWX_FLAG_HW_ERR is set only for the
HW_ERR cause and would make init_task skip the restart), so host commands from still-running tasks went to dead firmware and
each waited IWX_HOST_COMPLETE_TIMEOUT_MS (2 s), serially, holding the restart back.
Change: `itlFwDeadGen` = sc_generation recorded in both fatal-error handlers (MSI-X and legacy); iwx_send_cmd returns ENXIO at
once for that generation and ends waits already in progress (ENXIO, not counted as a timeout). iwx_stop()/iwx_init()
advance sc_generation, so the mark clears itself when the restart starts. Counter `failed fast after fatal N` is appended to
`ITLFwRestarts`. Expected after: FATAL -> init ok within a few hundred ms to ~2 s instead of 28 s.
Not proven: what makes the firmware assert ~66 s after the first BEACON_TEMPLATE timeout (AWDL listener/GO link, hybrid var 12
experiments); the earlier "RSSI collapse after wake" is not shown by this boot (no sleep) - same fatal/timeout signature,
so it is probably the same hang, recovered only after the long wait. Trace to capture next wake: `ioreg -l -w0 | grep -E
'"(ITLWakeTrace|ITLFwRestarts|ITLFwCrashCmds|ITLFwCrashRecords|ITLSessProtLast)"'` right after the failure, before toggling Wi-Fi.

## Install (user): `zsh install.sh status`, `zsh install.sh kext` (OC and OCXE, backups in ~/hackintosh/backups/wifi-awdlchurn-*,
ocvalidate each), reboot. Rollback: `zsh rollback.sh <backup dir>`.
