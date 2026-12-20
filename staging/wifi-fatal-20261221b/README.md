# ForbiddenItlwm 0.7.7 (on top of 0.7.6)
## Root cause (evidence)
- ioreg ITLAWDL* on the 0.7.6 boot: "nekogo 0 (... start_ap 1 err 0x40000016 mcast q -1)": GO start step 4 (iwx_tvqm_enable_txq for the multicast
  STA, TID 0) returned -EINVAL (0x16). The GO ran with a multicast STA (id 1) that has NO queue. Linux iwl_mld_add_mcast_sta always makes one (add_txq=true, tid 0)
  and iwl_mld_remove_internal_sta removes it (SCD_QUEUE_REMOVE, then STA_REMOVE) at stop_ap.
- Why EINVAL: iwx_tvqm_enable_txq admits only station 0, monitor 2, AWDL peers, ch6 (4), plus "mldStationQueue" = sta 0/1 when iwx_mld_api(sc).
  iwx_mld_api() is true only for fw name iwlwifi-ma-b0-gf-a0-83; this machine runs iwlwifi-bz-b0-gf-a0-92, so sta 1 (kItlNekoGoMcastSta, chosen in v5k
  to dodge ch6's station 4) was rejected at the whitelist. v5i (mcast on station 4, whitelisted) did start with start_ap err 0 and crash 0.
- Both FATALs (0.7.4 and 0.7.6 boots) hit umac 0x20003215 on the LINK_CONFIG that deactivates the GO link, right after the GO STA teardown whose
  ITLFwCrashCmds tail shows the multicast STA_REMOVE (0x30c) with no 0x517; hybrid var12->9 teardown only exposes it (crash 80-120 s after start, not at start).
- Not proven: that this is the only trigger (umac id/data1 0x64 are not publicly decodable). The 8 repeating 0x305 in the ring are SESSION_PROTECTION ADDs
  (conf 3, P2P device link 2, AirDrop scheduler, ~1.05 s apart, last one 5.3 s before the crash): unrelated to the teardown.
## Fix
- iwx_tvqm_enable_txq admits kItlNekoGoMcastSta and runs the same free-qid ownership check the ch6 queue has (new block before the final queue-index test).
- 0.7.6's tid-mask forcing is removed (the table is now filled by the queue itself); its trace lines stay, plus "go mcast sta 1 tid 0 queue N|FAILED".
## Test (user): zsh install.sh kext, reboot, var 12 up; ITLWakeTrace "go mcast sta 1 tid 0 queue N" (N>0), ioreg "mcast q N" and start_ap err 0x0.
Downswitch/teardown: ITLFwCrashCmds shows 0x517 before the multicast 0x30c; no FATAL. If it still asserts, the queue is not the trigger: next candidates
P2P-device MAC_CONFIG is_disc_extended around GO start/stop (Linux mld_ap.c:339/396), link deactivation payload (we send bi/dtim/QoS with mask ACTIVE).
Rollback: zsh rollback.sh <backup dir>.
