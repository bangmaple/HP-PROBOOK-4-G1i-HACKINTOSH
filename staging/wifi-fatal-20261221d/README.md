# ForbiddenItlwm 0.7.9 (on top of 0.7.8; keeps the 0.7.7 mcast queue fix and 0.7.8 session cancel + trace)
## Root cause (evidence)
- ITLWakeTrace 0.7.8, boot with 2 FATALs (146 s gen 1, 1053 s gen 3): the teardowns that PASSED (#93-#98) print "golink deact ... mask 0x1 act 0 bi 100 dtim 200",
  sp 0/0 (so no live session: the 0.7.8 theory is out). The teardown that FATALed (#101 "go teardown", then #102 FATAL) printed NO "golink deact" line, although the
  crash ring ends with the GO link deactivate (0x517, 0x30c, 0x309/208).
- The trace and the GO fields of iwx_awdl_mld_link() (bi 100, dtim 200, ibss_bssid zero) were gated on awdlMacType31 == GO / itlNekoGo = host state. itlHybridStep()
  on the var 12 -> 9 downswitch calls itlNekoVarApply(9), which sets awdlMacType31 = 0 and itlNekoGo = false BEFORE the GO is torn down (ITLHybrid "downs 1" = 1 FATAL per boot).
  So only downswitch teardowns sent the deactivate LINK_CONFIG with bi 0 / dtim 0 and ibss_bssid = own address, for a link the firmware had as GO with bi 100:
  umac 0x20003215 data1 0x64 = 100 = the bi it had, 0x309 right after the multicast STA_REMOVE. Teardowns with the variant still 12 (restarts, ups) passed.
- Linux iwl_mld_change_link_in_fw fills bi/dtim_interval from the link on EVERY LINK_CONFIG (deactivate included). Not proven by a decoded assert text; consistent with all 4 observations.
## Fix
- iwx_awdl_mld_link(): goFw = awdlMacType31 == GO || awdlMldMacTypeSent[mac] == GO (the type last sent to the firmware); GO bi/dtim and zero ibss_bssid use goFw, the trace too.
- Trace now "golink deact t31 <awdlMacType31> ..." : t31 0 with a GO link, and bi 100, shows the fix applied on a downswitch.
## Test: zsh install.sh kext, reboot, var 12, wait for the hybrid downswitch (ITLHybrid downs >= 1). No FATAL; ITLWakeTrace golink deact t31 0 ... bi 100 dtim 200 ibss 0.
If it still asserts, compare t31/bi/ibss; remaining suspects: sending cck/ofdm/QoS differently when mac type is 0. Rollback: zsh rollback.sh <backup dir>.
