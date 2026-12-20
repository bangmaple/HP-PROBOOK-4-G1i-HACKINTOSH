# RTLAirLink audit vs our Intel AX211 stack (2026-12-20)

Read only. Nothing from their repo was built, run or installed. No system changes.

- Their repo: `~/hackintosh/downloads/rtlairlink-20261220/repo` (shallow clone, one commit `315ce8f`, v1.1.1, 2026-12-18). Below, `T:` means a path under it.
- Our tree: `~/hackintosh/src/wifi-perf5v-awstart`. Below, `O:` means a path under it.
- Earlier analysis: `~/hackintosh/usb/rtlairlink-analysis-20261218/README.md`, made against `89d5aeb` (v1.1.0).

## What changed since the 12-18 analysis (`diff -r` of the 12-18 and 12-20 clones)

- **No driver change.** `T:Source-Build/src/compat_rtw89/*`, `third_party/rtw89/*`, `front/*.cpp` and `kext/*.cpp` are identical. Only the `Info.plist`/`kmod_info` version fields, tests and tools changed. Every Wi-Fi/AWDL conclusion from 12-18 still holds.
- **Bridge (RTLAirBridge.kext) changes:**
  1. **Private-COW patching** (`T:Bridge-Source/src/OwlyUserCowPatch.hpp:223`, `Plugin.cpp:1109`, `:1269`). The `_cs_validate_page` hook is gone. bluetoothd/wifip2pd pages are now patched in a per-process `VM_PROT_COPY` shadow at exec (`KAUTH_FILEOP_EXEC` + route `_task_set_main_thread_qos`). Reason: issue #4, an APFS `EBADMSG`/SIGBUS crash loop on shared decmpfs blocks (`T:docs/ISSUE_4.md`).
  2. **BT5 Rule 15** `kBitHciTimeoutRecover` (`T:Bridge-Source/src/OwlyBT5Patch.hpp:64, 684-720`). In bluetoothd's STATUS 621 (`OI_HCI_EXPECTED_EVENT_TIMEOUT`) check, `jbe` becomes `jb`. One ~10 s timeout then runs Apple's stall recovery (bluetoothd respawns) instead of staying wedged.
  3. **BT5 Rule 16** `kBitEventMaskPage2Opt` (`:65`). It skips `HCI_Set_Event_Mask_Page_2` when the controller does not list it. This is for RTL8852BE-VT `0BDA:B86A`.
  4. A `skipMask` parameter in `OwlyP2PDNSPatch.hpp:72-98`. The patch bytes did not change.

## Feature table

Status: **present** (we have an equivalent), **missing**, **different** (we do it another way on purpose), **n/a** (does not apply to Intel AX211 / our architecture).
"Portable/provable" means it can be ported and proven correct without a hardware test (offline pattern match, unit test or disassembly).

| # | Area | RTLAirLink feature | Their evidence | Ours | Status | Portable / provable offline |
|---|---|---|---|---|---|---|
| 1 | AWDL sched | Host slot-level multichannel AWDL (14/16 `0x7F7F` bulk, 8/16 `0x5555` interactive, 4/16 `0x1111` discovery boost) | `T:Source-Build/src/compat_rtw89/owly_awdl_mc.h:35-96` | fw-owned. var 12 = standing GO on ch6, var 9 = shared-channel listener; `O:itlwm/hal_iwx/ItlIwx.cpp:837-967` (`itlnekovar`) | n/a | No. rtw89 gives the host channel control (chanctx); AX211 fw 92/100 owns the channel and has no NAN/AWDL scheduler (HP-NOTES 12-18 intel-fw-awdl) |
| 2 | AWDL sched | 3 s discovery boost on sync enable, outbound MI and RX/TX (`owly_mc_wake_async`) | `T:.../rtw89_glue.c:686, 1907, 1941` | `itlDemand*` opens windows for 120 s after any awdl0 frame | present (other mechanism) | — |
| 3 | var 12 analogue | None. RTLAirLink has no GO/P2P mode; it treats a ch6 2.4 GHz AP as "home" social (`ap_peer_ch`) with zero switching | `T:.../rtw89_glue.c:653, 1890, 3973-3976` | var 12 GO on ch6 | n/a | Nothing to port for var 12 |
| 4 | var 9 analogue | SCC: AWDL on the station's own channel (`owly_awdl_scc.c`, `owly_scc_rx_policy.h`) | `T:.../owly_awdl_scc.c` | var 9 shared-channel listener; `awown` own-clock AW starts (itlaudit 0x8000) | present (other mechanism) | — |
| 5 | AW TX timing | Idle-peer gate: proactive mDNS only in the first 4 ms of a present AW, **multicast too** | `owly_native_link.c:404-450, 747-760` (12-18 cites; file unchanged) | Unicast only (`O:include/AWDLPeerSchedule.hpp:264 usUntilPresentAw`). Group repeats fixed 64 TU (`O:include/AWDLTxBurst.hpp:24`) or per window (`AWDLMcastRep21.hpp`) | different (partial) | Partly. Under var 12 the GO multicast queue timing is fw-owned. Speculative, needs a hardware test (12-18 item 2) |
| 6 | AWDL MI | ARPA TLV 16 filled from our own outbound mDNS when the template lacks it | `owly_awdl_sync.c:368-370, 472` (12-18) | MI TLVs kept byte for byte (`O:include/AWDLPeerProbe.hpp:142`) | different | Only if our MI lacks TLV 16. Not checked here (needs an MI capture) |
| 7 | IO80211 ioctl | Peer cache GET 130 / SET 143 + event 0x33 | `T:Source-Build/src/front/RTLAirLinkFront.cpp:1687-1700` | `O:ForbiddenItlwm/AirportItlwmV2.cpp:435-505`, `ItlIwx.cpp:11692, 11730` | present | — |
| 8 | IO80211 ioctl | `HE_CAPABILITY` (570) answered, peer TLV17 HE, ADDBA ext 128 MPDU | `T:Source-Build/src/kext/RTLAirLinkNative.cpp:2225` | `getHE_CAPABILITY` returns Unsupported (`O:ForbiddenItlwm/AirportItlwmSkywalkInterface.hpp:252`) | missing | No gain: our AWDL data path is a 2.4 GHz 20 MHz GO (var 12) or a fw-scheduled listener. HE AWDL would need fw support we lack |
| 9 | IO80211 ioctl | Sparse/mixed SET 129 social channel sequences (encoding<=3, fill 0/255) | `T:.../owly_native_config.c:109-126` | fw/GO owns the sequence; we do not program a host sequence | n/a | — |
| 10 | IO80211 ioctl | `APPLE80211_M_DRIVER_AVAILABLE` (0x37, 248 B) posted at boot, caps GET, wake, power on (fixes airportd "driver not available" after S3) | `T:Source-Build/src/kext/rtw89_driver_avail.hpp:3, 51` | Constant only (`O:include/Airport/apple80211_var.h:665`). Our Skywalk/WCL path uses the modern family, which tracks availability itself | n/a (Legacy-family ABI) | No. Only matters if auto-join after wake breaks, and we have no such report |
| 11 | IO80211 ioctl | AWDL real-time mode (RTG, `MPRemoteCamera` 0x40) toggled by a daemon for iPhone Mirroring | `T:Source-Build/tools/rtlairlink_rtgd.c:13, 45-46` | `setWCL_REAL_TIME_MODE` unsupported (`O:.../AirportItlwmSkywalkInterface.hpp:425`) | missing | No. RTG means `shared_slots=0xffff`, i.e. host slot control we do not have (row 1) |
| 12 | Power save | `APPLE80211_IOC_POWERSAVE` wired to LPS; **LPS forced off while AWDL is active** | `T:.../RTLAirLinkNative.cpp:1302-1328`, `rtw89_glue.c:2666-2690` | WCL `setPOWERSAVE` only stores the level (`O:ForbiddenItlwm/WCL/WCL.cpp:1448`). fw PM via itlaudit 0x08/0x4000 `dcmps`: PM=1 to the AP **while the GO/listener is on another channel** (`ItlIwx.cpp:826, 20362-20390`), as iwlmvm does | different (on purpose) | No. Their LPS-off fixes a Realtek Port-0/Port-1 LPS fw bug (MODIFICATIONS v1.1.0, Issue #2). For Intel DCM, iwlmvm requires PM on |
| 13 | Power save / MCC | Null frame with PM=1 to the AP before each off-channel AWDL visit | `T:.../owly_awdl_mc.h:12` | `dcmps` (0x4000) gives the same effect through fw PM | present | — |
| 14 | **BT coex** | macOS scoreboard fix: all-zero BT scoreboard is treated as "BT on, idle", so PTA does not park the antenna on WLAN-only and drop BLE (`-rtw89btstrict` reverts) | `T:Source-Build/third_party/rtw89/coex.c:1004, 7850-7865`; `src/kext/RTLAirLink.cpp:500-510` | Intel coex is in firmware. We send `BT_CONFIG` mode NW + SYNC2SCO + HIGH_BAND_RET + MPLUT (`O:ItlIwx.cpp:31262-31290`). No scoreboard exists on CNVi | n/a (Realtek host-driven BTC) | No |
| 15 | **BT coex** | Coex link mode forced to `BTC_WLINK_V0_5G` (FDD, no TDMA with BT) when AWDL/SCC RX sits on 5 GHz; `rtw89_btc_ntfy_awdl_chan()` reruns coex on every AWDL channel change | `coex.c:8543-8563, 13403-13418`; caller `T:.../rtw89_glue.c:2763` | Missing as a concept: we never tell fw anything when the GO/listener channel changes. `BT_PROFILE_NOTIFICATION` 0xce defined but unhandled (`O:itlwm/hal_iwx/if_iwxreg.h:1994`) | different. Caller is already fixing the Intel equivalent (0xce, SMPS, non-shared-antenna TX) | Principle only: "re-evaluate coex whenever a 2nd vif changes channel/band". This matches iwlmvm `iwl_mvm_bt_coex_vif_change`, which is in the caller's scope |
| 16 | **BT coex / A2DP on 2.4 GHz** | Upstream rtw89 policy for **2.4 GHz MCC with shared antenna and BT connected**: `BTC_CXP_OFFE_DEF` (TDMA off, PTA arbitration only) | `coex.c:6877-6892` (upstream, not an RTLAirLink change) | Our failing case = station ch11 + var-12 GO ch6 = two 2.4 GHz channels time-shared (2G MCC) | n/a (insight only) | Even Realtek has no special A2DP schedule for 2G MCC. Getting the station off 2.4 GHz (caller's band steering) is the real fix. No RTLAirLink code helps A2DP |
| 17 | Roaming / band | Join: a 5/6 GHz BSS of the same SSID replaces the strongest 2.4 GHz one if it is >= -70 dBm and within 15 dB, **only when airportd did not pin a BSSID**, and only with a compatible key (`glue_same_key`) | `T:.../rtw89_glue.c:5766-5850` | Initial choice prefers 5 GHz above -70 dBm (`O:itl80211/openbsd/net80211/ieee80211_node.c:1424-1460`, `ieee80211_var.h:230`). No margin rule | different | Yes, as unit-testable logic. See port item 2 |
| 18 | Roaming / band | In-association 2.4 to 5 GHz upgrade: candidate if same key, fresh (`GLUE_ROAM_FRESH_AGE`), and `signal >= -70 && signal+15 > cur`. Periodic check only when `cur_rssi < roam_thresh`. Targeted scan every 20 s (multi-AP) or 120 s (single AP). 802.11k/v/r FT | `rtw89_glue.c:6276-6300, 6420-6460`; `T:.../rtw89_roam.h:64` | No in-association band upgrade | missing (caller is adding band steering) | Thresholds and gating are portable, see port item 2 |
| 19 | Scan policy | Background scans held 15 s after the last AWDL unicast (`OWLY_NATIVE_DATA_HOLD_US`); 15 s AirDrop scan holdoff on roam | `T:.../owly_native_scan_policy.h:8`, `owly_native_link.c:730` | Our own AWDL bgscan is opt-in (`-itlawdlbgscan`, `O:ItlIwx.cpp:36339`). airportd/WCL scans are not deferred during AWDL data (not verified) | missing (partial) | Relevant only if our band-steering roam scans run during AirDrop. Add the same 15 s hold to the new steering code (port item 2) |
| 20 | Continuity BLE | BT5 rules 1-9 (ext adv/scan/conn, multi adv sets, LE event mask, per-set random addr) | `T:Bridge-Source/src/OwlyBT5Patch.hpp:50-58` | BTLEAdvFixup `O:BTLEAdvFixup/BTLEAdvPatches.hpp`, `BTLEAdvHci.hpp` | present | — |
| 21 | AirDrop discovery | Rule 6 controller duplicate filter off | `OwlyBT5Patch.hpp:55` | `-btleadvnodupfilter` (`O:BTLEAdvFixup/BTLEAdvPatches.hpp:62-68, 516-525`; `kern_start.cpp:31, 91`); in boot-args since 12-18 (HP-NOTES 1318, 1324: discovery fast) | present | — |
| 22 | Continuity BLE | Rules 10-14 host RPA to Filter Accept List | `OwlyBT5Patch.hpp:59-63` | `-btleadvirklist` resolving list (Intel has LL privacy) | different (ours better) | — |
| 23 | BT stability | **Rule 15** single 621 timeout runs stall recovery | `OwlyBT5Patch.hpp:684-720` | missing | missing | Pattern match offline: yes. Benefit: unproven for Intel. The trigger is a Realtek controller dropping a Command Complete. `log show` for bluetoothd returned 0 lines even for a plain 1 h query, so the check is inconclusive (not readable without privileges or not persisted). Port only if "Bluetooth error - simulated" is seen |
| 24 | BT init | Rule 16 skip Event Mask Page 2 | `OwlyBT5Patch.hpp:65` | — | n/a | Realtek 0BDA:B86A only. Intel 8087:0033 inits fine |
| 25 | Patch delivery | Private COW at exec, no shared-page modification | `OwlyUserCowPatch.hpp`, `Plugin.cpp:1109, 1269` | BTLEAdvFixup keeps the `_cs_validate_page` hook plus the #62 original-bytes re-validation (`O:BTLEAdvFixup/kern_start.cpp:64-100`, `BTLEAdvVerifyRevalidations`) | different | Their #4 failure mode (decmpfs 16 KiB block verified with one patched resident page) is in theory open for any `_cs_validate_page` patcher, BTLEAdvFixup included. We have no report of it. Not a port candidate unless "EBADMSG"/SIGBUS loops appear in bluetoothd |
| 26 | AirDrop send | wifip2pd D2D AAAA guard (skip shared-peer AAAA goodbye on `_companion-link` teardown; fixes 45 s back-to-back send stalls) | `T:Bridge-Source/src/OwlyP2PDNSPatch.hpp:33-58` (bytes unchanged) | missing (BTLEAdvFixup hook is keyed to `/usr/sbin/bluetoothd` only, `kern_start.cpp:68`) | missing | Yes. 31-byte pattern byte-identical on our 25G342 wifip2pd (proven 12-18). See port item 1 |
| 27 | IDS / Contacts-only | None | — | — | n/a | Their repo still has no IDS code |
| 28 | Throughput | HE-SU AWDL, A-MSDU, TXOP, QUIC coalescing, dot-slot gating | MODIFICATIONS v0.4-v1.0 | — | n/a | Host-owned TX on a single-MAC rtw89 path. Our AWDL data path is fw GO on ch6 20 MHz |

## Worth porting (only items that clearly apply to AX211 + our architecture), ranked

1. **wifip2pd D2D AAAA guard as an opt-in BTLEAdvFixup flag.** Unchanged since 12-18, still the only drop-in candidate.
   - Where: `O:BTLEAdvFixup/kern_start.cpp:64-100` (`patched_cs_validate_page`). Today it returns early unless the path is `/usr/sbin/bluetoothd` (`:68`). Add a second path, `/usr/libexec/wifip2pd`, with its own 31-byte find / 6-byte replace (`0f 85 cb 05 00 00` becomes `e9 cc 05 00 00 90`). Put the pattern in `BTLEAdvPatches.hpp` and gate it on a new boot-arg. The #62 `patchedPages` bookkeeping must cover that vnode too, or re-validation brings back "Code Signature Invalid".
   - What it changes: a second back-to-back Mac-to-iPhone AirDrop no longer stalls ~45 s after `_companion-link` closes.
   - Provable offline: yes. Pattern count = 1 on 25G342 wifip2pd, plus a disassembly check (both done 12-18).
   - Do it only if those stalls are seen. Boot-args room is tight (~1009 B OCXE vs 1023 limit).
2. **Constants and guard rails for the caller's 2.4 to 5 GHz band steering**, taken from RTLAirLink's tested logic. This is not new code, only parameters for code the caller is already writing.
   - Where: the caller's steering code next to `O:itl80211/openbsd/net80211/ieee80211_node.c:1392` (`ieee80211_node_choose_bss`) and its roam/bgscan trigger.
   - Rules to copy:
     - Floor -70 dBm (already our `IEEE80211_RSSI_THRES_5GHZ`).
     - Switch only if `rssi5 + 15 dB > rssi_cur`.
     - Same SSID **and** compatible key class (open/open, PSK or SAE/PSK, 802.1X/802.1X).
     - **Never override when airportd pinned a BSSID.** Their issue #7: a phone hotspot's "other band" is a different device.
     - Candidate seen within the fresh-age window.
     - Hold any steering scan/roam for 15 s after the last AWDL unicast, so an AirDrop is not cut.
   - Provable offline: yes, as a pure decision function with an assert table.
3. Nothing else is worth porting now.
   - Rule 15 (row 23) is conditional on seeing bluetoothd 621 wedges.
   - The multicast AW-phase gate (row 5) is still speculative and fw-owned under var 12.
   - All RTLAirLink BT-coex code (rows 14-16) is Realtek host-driven BTC with no Intel analogue. Its one portable idea, re-running coex on every second-vif channel/band change, belongs to the caller's iwlmvm-style 0xce/SMPS work.

## Proven vs not

- Proven by reading: driver tree unchanged since 12-18 (diff). Their coex changes are limited to `coex.c:1004, 7850-7865, 8543-8563, 13403` plus the boot-arg hook. Their band-preference constants and BSSID-pinned exception are as quoted. Our BTLEAdvFixup has no wifip2pd path. 0xce is defined but unhandled in our tree.
- Not proven: whether Rule 15's failure happens on Intel (logs unreadable here). Whether our MI carries ARPA TLV 16. Whether WCL scans run during AirDrop data.
