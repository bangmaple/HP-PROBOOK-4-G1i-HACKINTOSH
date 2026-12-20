# ForbiddenItlwm 0.7.8 (on top of 0.7.7; keeps the multicast queue fix, which matches Linux iwl_mld_add_mcast_sta)
0.7.7 live: mcast queue 11 present, template err 0, queue removed before STA, yet umac 0x20003215 on the GO link deactivate LINK_CONFIG (0x309) 6 ms later.
## Compared with Linux iwlmld (not a proven cause)
- LINK_CONFIG v2 struct (208 B) matches fw_api/mac-cfg.h field for field; deactivate = MODIFY mask ACTIVE active 0 like iwl_mld_deactivate_link/change_link_in_fw (same bi/dtim/QoS/rates fill).
- Order stop_ap: bcast STA, mcast STA (queue first), then link deactivate at chanctx unassign: ours matches. BEACON_TEMPLATE stop (iwl_mld_stop_beacon) only for cmd ver >= 15; fw 92 is v13: Linux sends nothing.
- is_disc_extended on the P2P device MAC (mld_ap.c start/stop): optional, we never set it, so nothing to unwind; not changed.
- 8x 0x305 in the ring = SESSION_PROTECTION ADDs on the P2P-device link 2, the last one 5.5 s before teardown (no command in between).
- Deviation found: iwl_mld_deactivate_link() cancels session protection FIRST; our GO removal path (awdlCoexTeardown, binding REMOVE) never called awdlSchedSpCancel (only the move path did).
  Notes already record a fw assert when a session is live on a link/binding being removed.
## Changes
1. awdlSchedSpCancel(sc) before the station/binding/link teardown (no-op when no session is live or awaited).
2. Traces before the GO deactivate send: "golink deact a l m p mask act bi dtim fl ibss" and "golink deact cck ofdm slot prot qos phy2 phy3 sp live/wait l2".
## Test: zsh install.sh kext, reboot, var 12, wait for hybrid downswitch. Read ITLWakeTrace golink lines (sp live/wait 1 = session was live: cause confirmed),
ITLFwCrashRecords. If it still asserts, next suspects: deactivating the handle link 2 (P2P device, same PHY) before the GO link; data1 0x64 = bi.
Rollback: zsh rollback.sh <backup dir>.
