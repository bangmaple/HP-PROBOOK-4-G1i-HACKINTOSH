# ForbiddenItlwm 0.7.4 "beacon-tim" (staged, NOT installed)
Base: 0.7.3 (77d54b79). Marker `forbidden-0.7.4-beacontim`, binary sha256
`7d70c3465d2ebc3dee5be7772ddcdb555a0b966770b03683a214796983713c2c`. Source: ~/hackintosh/src/wifi-beacon-20261221
(`python3 tools/build.py --target tahoe`). Patches vs 0.7.3: 0001-beacon-tim-size.patch (ItlIwx.cpp awdlGo49SendTemplate), marker.patch.
No new boot-arg/itlaudit bit/sysctl; `nm -u` identical to 0.7.3 (no mp_rendezvous); kmutil print-diagnostics -p: Dependencies OK
(only the usual ownership/ad-hoc-signature lines). Not loaded or tested live.

## Finding (contract violation, PROVEN against Linux source; that it is THE cause of the 0x191 timeout is NOT proven)
- Firmware actually loaded is iwlwifi-bz-b0-gf-a0-92 (not api 100). Its TLV CMD_VERSIONS: BEACON_TEMPLATE_CMD (grp LONG 1, id 0x91) = v13
  (parsed from the embedded ucode with tools script ~/hackintosh/src/wifi-beacon-20261221-tools/cmdver.py). Also SESSION_PROTECTION v2.
- Linux fw/api/tx.h struct iwl_mac_beacon_cmd (v10..v14): 32-byte header {byte_cnt, flags, short_ssid, reserved, link_id, tim_idx,
  tim_size|btwt_offset, ecsa_offset, csa_offset} then the frame. "tim_size: length of the tim IE (version < 14)",
  "btwt_offset: offset to the broadcast TWT IE (version >= 14)". Linux mvm (iwl_mvm_mac_ctxt_send_beacon_v9, used for v13) sets
  tim_size = beacon[tim_idx+1] via iwl_mvm_mac_ctxt_set_tim. Only iwlmld (>= v14) leaves it as btwt_offset.
- Our awdlGo49SendTemplate (ItlIwx.cpp ~25883, wifiperf5h) treated v13 as btwt_offset and sent tim_size = 0: the firmware was
  told the TIM element is empty. 0.7.4 sends the TIM length byte (4) for v < 14 and 0 for v >= 14 (version read from the firmware TLV).
- Everything else checked and matches Linux: struct size/offsets (static_assert 32), link_id = fw link id (v>12), byte_cnt, tim_idx
  (offset of EID 5 from frame start), flags 0 = OFDM 6 Mbit (fw idx 0, no CCK/ant/FILS), csa/ecsa 0 (no such IE), frame IE order and
  lengths (SSID, rates, TIM len 4, HT cap 26, HT op 22, P2P IE 18), group/id (legacy id sent in the LONG group with a wide header
  = Linux DEF_ID), cmd version 0 in header, command size 158 B (5 GHz, no DS IE) (the 208-byte LINK_CONFIG uses the same 2-TB path and works).
  Ordering (iwlmld start_ap_ibss: LINK_CONFIG without ACTIVE -> mcast STA -> bcast STA -> template on BSS_CHANGED_BEACON) is what
  awdlCoexSetup does (wifiperf5h). Linux mvm sends it CMD_ASYNC, iwlmld synchronously; we stay synchronous.
- Circumstantial: this boot's fatal error id is 0x00000071, the same id as v5g's immediate crash on BEACON_TEMPLATE (HP-NOTES 12-17,
  where tim_size was 4 but the template came before link activation/stations/mcast). So the template/GO beacon path is where the
  firmware dies; v5h fixed the ordering and (wrongly) zeroed tim_size, turning the immediate assert into an unanswered command
  followed ~88 s later by the 0x71 fatal (41.27 s timeout -> 129.6 s FATAL this boot; "ITLAWDLRxSummary: GO links 4, beacon
  templates 0 (errors 1, last err 35)").
- Not proven / open: v5g asserted with tim_size 4, so tim_size may only be one of several triggers. Unchecked: whether the GO link is
  ACTIVE and its PHY context on channel at the instant of the template (the template is sent from awdlCoexSetup after the mcast
  and bcast STA; link activation happens elsewhere). If 0.7.4 still times out, the new trace below shows what was sent.

## Diagnostics added (no behaviour): ITLWakeTrace entry per template
`beacon tmpl v13 link 2 ch 153 byte_cnt 126 tim 48/4 err 0|35` (v = firmware cmd version, tim = offset/size sent, err = result).

## Install (user, one change per boot): `zsh install.sh status`, `zsh install.sh kext` (OC and OCXE, accepts 0.7.3/0.7.2/0.7.1, backup in
~/hackintosh/backups/wifi-beacon-*, ocvalidate each), reboot, then
`ioreg -l -w0 | grep -E '"(ITLWakeTrace|ITLFwRestarts|ITLAWDLRxSummary|ITLSessProtLast)"'` after ~2 min.
Success = no `cmd timeout 0x191` in ITLWakeTrace/ITLFwRestarts, `beacon templates 1+ (errors 0)`, no FATAL. Rollback: `zsh rollback.sh <backup dir>`.
Risk: small, one field of one command on the var 12 GO path only; worst case the same timeout as 0.7.3 (recovery stays fast) or
the firmware assert seen in v5g.
