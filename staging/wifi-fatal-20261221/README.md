# ForbiddenItlwm 0.7.6 (on top of 0.7.5)
Evidence (0.7.4 boot, ITLFwCrashCmds/Records): FATAL umac 0x20003215 hit on LINK_CONFIG (0x309) right after GO teardown. Command tail:
bcast STA: 0x1e flush, 0x517 SCD queue remove, 0x30c STA_REMOVE; mcast STA: 0x1e flush, 0x30c STA_REMOVE with NO 0x517.
SCD_QUEUE_CONFIG v3 requires a station's queues removed before the station (Linux iwl_mld_remove_internal_sta).
Cause (suspected, not proven): the mcast STA id (kItlNekoGoMcastSta=1) equals IWX_AUX_STA_ID, so its queue tid mask was not recorded
for iwx_awdl_sta_remove, which then skipped the queue remove. Fix: awdlCoexTxTeardown names TID 0 in awdlMldStaQueueMask before the STA remove.
Traces added: "go teardown mcast sta .. tid mask 0x.. (table had 0x..)", "go link .. deactivate err .. remove err ..".
NOT changed (deviation from Linux, unproven): P2P device MAC_CONFIG is_disc_extended around GO start/stop. Umac ids are not publicly decodable.
Test: zsh install.sh kext; reboot; after 4 min check ITLWakeTrace for the go teardown line (mask 0x1 expected, table had 0x0 confirms cause), ITLFwCrashCmds shows 0x517 before mcast 0x30c, no FATAL.
Rollback: zsh rollback.sh <backup dir>.
