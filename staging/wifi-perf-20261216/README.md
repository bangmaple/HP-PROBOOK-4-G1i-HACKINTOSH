# FINAL (12-17 05:4x): AirDrop with an iPhone on cellular is exhausted on AX211 fw 92; keep v5f aea5fb9a + itlnekovar=9

**Installed and kept:** v5f aea5fb9a, `itlaudit=0x2a87`, `itlnekovar=9`. Same-network AirDrop and Universal Control work. v5g-v5k are staged for reference only.

| Mechanism for presence on a social channel beside the home station (5 GHz ch36) | Result |
|---|---|
| Aux ROC_CMD windows on 149 (vars 0-3, 6-8; Linux P2P-discovery style) | Unicast arrives, **no group/broadcast AWDL frames** (ROC receive filter) |
| ROC on the listener's own station (var 1) | Radio never served on 149 |
| Session protection + per-window LINK_CONFIG (var 4/5, stage 77) | **UMAC assert** on LINK_CONFIG |
| Listener (LISTENER type, filter 0xe) standing on its own PHY at 149 (v5h fallback state) | Works only while the station is on an idle network (2.4 GHz ch10). On busy home ch36 the time-share costs downlink (17 Mbps) and still misses the phone (Ask failed) |
| Standing P2P GO on 149 (v5g/v5h) | **UMAC assert** in the activating LINK_CONFIG (data 0x95 = 149; 5 GHz no-IR for AP/GO) |
| Standing P2P GO on 2.4 GHz ch6, iwlmld order (v5i-v5k) | Runs without asserting, but the BEACON_TEMPLATE times out (err 35). v5k left the GO without its multicast station (start_ap err 0x40000016, mcast q -1). The phone never discovered the Mac, cellular or same network. Wi-Fi 52/187 Mbps while it stood |
| Second LMAC (CDB) for 2.4 GHz | fw 92 lacks CDB (capa 40) |

**Conclusion:** fw 92 offers no way to be present on a second channel with group receive, while the station on 5 GHz keeps its throughput.
- The only configuration that reached a cellular iPhone needed the station idle on another band.
- Same-network AirDrop works because the iPhone puts AWDL slots on its own infra channel.

**Options:** the iPhone on the same Wi-Fi, or other hardware (MediaTek RZ616, HP N22541-005).

---

# Notes 12-17 05:2x: v5k (GO multicast station) and the 1-stream TX cause

## v5j failure cause and the v5k fix
- `start_ap … err 0x10000000` is v5h's own guard: the GO's multicast station used id 4, but the **channel-6 handle (MAC3, PHY2, filter 0x6) runs in this config** and holds station 4.
- So start_ap returned EBUSY before the broadcast station, the template and the filter widen. The GO stood with no stations and filter 0x20, and the phone stopped discovering us.
- **v5k:** the GO's multicast station uses id 1 instead. With the new station API, IWX_AUX_STA_ID is never added and scan names no station. The guards are dropped.
- `v5k/ForbiddenItlwm.kext` sha256 `5cb17a21e59a0bfeb77b3e04847790185c9faae2f0ec8e21120110b4a77d102e`. 2 builds, plus v5j + patch, give the same sha.
- This is the last GO iteration. If v5k with `start_ap … err 0x0`, `mcast q` ≥ 0 and `MAC1 0x2e` still shows `awdl-af` 0 for the phone, cellular AirDrop is exhausted on fw 92.

## TX 433 Mbps / 1 stream: the mesh node, not the driver (closed)

- **Bluetooth coexistence is ruled out.** With Bluetooth off, TX was still nss 1.
- **The CONTROL_AND_MGMT filter is ruled out.** A cold boot with filter GRP (`itlaudit=0x287`, MAC1 0x4) was still nss 1 under load.
- **Cause: the access point.** The user gets 866 Mbps (2 streams) near the main router. 433 Mbps is what the firmware's rate control picks when associated to the farther mesh node.
- The TLC config is identical in every capture. No fix is needed.

---|---|---|---|
| baseline 12-16 20:11 | 0x4 | 0x0 | nss 2 (866/780) |
| 03:11 var4-cell (var 9 boot, fault fallback to GRP) | 0x4 | 0x0 | nss 2 |
| 03:21 var 4 | **0xe** | 0x0 | nss 1 |
| 03:42 v5f var 9 | **0xe** | 0x0 | nss 1 |
| live v5j var 12 | 0x20 | **0x6** | nss 1 |

- The TLC config is identical in all of them, and both chains receive the AP well (A -46 / B -39 dBm).
- The common factor in the nss 1 rows: an AWDL MAC with **ACCEPT_CONTROL_AND_MGMT**.
- Probable mechanism: with that flag, the firmware passes control frames (ACK/BlockAck) up through that MAC as well. That disturbs the station's BlockAck/rate feedback, so the firmware's TLC settles on 1 stream. PROMISC showed the extreme form of this (station unicast ends in LONG_LIMIT).
- Throughput stayed near baseline in the 03:42 capture (315/265 vs 266-325/286 Mbps), so mainly the reported rate drops.

**Confirming test (no new build), one boot:**
```
zsh install.sh var 9 && zsh install.sh v5f audit 0x287    # nekorx off -> listener filter GRP 0x4 (same-network AirDrop off for that boot)
# reboot; then:
ioreg -l -w0 -d1 | grep -oE 'MAC filters now[^;]*|tx rate samples[^;]*'   # expect MAC1 0x4 and nss 2
zsh install.sh v5f audit 0x2a87                            # restore
```
**If confirmed, the fix:** CONTROL_AND_MGMT only while macOS uses awdl0 (AirDrop/UC active, demandwin-style hold), GRP otherwise. Same-network AirDrop keeps working; idle Wi-Fi gets 2 streams.

---

# wifi-perf-20261216 v5j (wifiperf5j): the v5i GO never got AWDL's receive filter

**Nothing is installed.** Live: v5i 91530956, `itlnekovar=12`.

## v5i cellular result (user: cellular AirDrop fails, same-network fails)

Live readout:
- `MAC1 0x20` (PROBE_REQ only, MAC_CONFIG sends 3), "listener MAC type 8 filter 0x20";
- `GO links 14, beacon templates 0 (errors 3, last err 35)`.

**The gap:**
- Error 35 is EWOULDBLOCK, so the BEACON_TEMPLATE command timed out: the firmware never answered it, and did not crash.
- v5i widened the GO's filter only after a successful template, so the filter stayed PROBE_REQ.
- Peer AWDL action frames (broadcast, foreign BSSID) never passed: `awdl-af 0`.
- But the iPhone **did** come to ch6: on that channel, 79 unicast data frames reached our address (`ucast-us 79`, `awdl-bssid 140` = 79 + 61 BA).

**Fix (v5j, one change):** the GO's MAC_CONFIG MODIFY to CONTROL_AND_MGMT | GRP | BEACON | PROBE_REQ is sent after start_ap whatever the template did. The GO then runs without beacons, which AWDL does not need.

Kext:
- `v5j/ForbiddenItlwm.kext` sha256 `2d03059485654add101602849f28b7556001deb844caddb8289d24cabb6264d2`, marker `forbidden-0.7.0-beta.4-wifiperf5j`.
- Source `~/hackintosh/src/wifi-perf5j-gofilt` = wifiperf5i + `wifiperf5j-on-wifiperf5i.patch`.
- Reproducibility: 2 builds, plus v5i + patch in a fresh directory, all give the same sha. `nm -u` identical to v5f.
- Offline install: ocvalidate clean.

Test (one boot; itlnekovar stays 12):
```
zsh install.sh v5j kext     # reboot
ioreg -l -w0 -d1 | grep -oE 'MAC filters now[^;]*|nekogo [^)]*\)|"ITLFwCrashRecords" = "[^"]*'
#   want MAC1 0xe or 0x2e, crash count 0
zsh capture-nekorx.sh v5j-var12-cell        # iPhone on cellular; AirDrop both ways
```
- **Pass:** `awdl-af` > 0 on ch6 and AirDrop completes.
- **Same-network AirDrop and Wi-Fi speed (≈52/187 Mbps while the GO stands) are unchanged by v5j.** A demand-gated hybrid is the next step only if this passes.
- **If `awdl-af` stays 0 with MAC1 0x2e, or the MODIFY asserts:** the cellular case is exhausted on fw 92. Go back with `zsh install.sh var 9`.

---

# Notes 12-17 05:0x: v5i var 12 result so far, and the 433 Mbps (1 stream) cause

## v5i var 12 (boot 04:55)
- **The first GO that runs:** `nekogo 1 … mac type 8 on ch 6; start_ap 3 err 0x0 mcast q 10`, no crash.
- **Costs:**
  - same-network AirDrop fails (no listener on 36);
  - Wi-Fi 52/187 Mbps while the GO stands on ch6, because the firmware time-shares it with the station.
- **Cellular result: still pending.** A hybrid (var 9's shared listener on 36 + a GO on 6, only while AWDL is active) is only worth building if cellular AirDrop works with v5i. Building it needs:
  - a second AWDL MAC with the same address;
  - its own link, PHY, MCAST/BCAST stations;
  - per-channel TX routing;
  - a demand-gated start/stop in Linux stop_ap order.

## TX 433 Mbps / 1 spatial stream: Bluetooth coexistence, not the driver
- **TLC config is identical** in the 2-stream and 1-stream captures: `ver 4 mode 2 width 2 chains 0x3 … nss1 0x3ff nss2 0x3ff`. The firmware chooses the streams.
- **The firmware's rate words differ in the antenna bits** (RATE_MCS_ANT_A = bit 14, ANT_B = bit 15):

| Capture | Rate word | Antennas | Rate |
|---|---|---|---|
| 2 streams (baseline 12-16 20:11, 03:11 var4-cell idle) | `0x0011d319` / `0x0001d314` | A+B | 866 / 351 Mbps |
| 1 stream (03:21 onward, live now) | `0x00119309` / `0x00115309` | one antenna (B, or A) | 433 Mbps |

- **Live: AirPods Pro connected (A2DP/HFP).** On Intel CNVi (AX211) one antenna is shared with Bluetooth. With BT audio active, the firmware's coexistence gives that antenna to BT and Wi-Fi transmits 1x1. Windows and Linux do the same; it is firmware policy (fw 92 COEX_SCHEMA_2, COEX_HIGH_PRIO), not something our TLC config sets.
- **Test:** disconnect the AirPods (or turn Bluetooth off for a minute), run some traffic, then:
  `ioreg -l -w0 -d1 | grep -oE 'tx rate samples[^;]*'`. Expect `nss 2 … 866666`.
- No code change is staged for this.

---

# wifi-perf-20261216 v5i (wifiperf5i): variant 12 GO on 2.4 GHz ch6 with Linux-exact activation; v5h's bad fallback fixed

**Nothing is installed.** Live: v5h 21bc3608, `itlnekovar=12`. This boot is in the degraded state described below. **Fix now: `zsh install.sh var 9`, reboot.**

## What the v5h boot (04:39) actually did (live ioreg + IO80211/sharingd log, read-only)

- **The GO asserted once.** The last UMAC command was `0x00380309` = LINK_CONFIG. `start_ap 0`, so it died in the **activating** LINK_CONFIG, before start_ap. UMAC data `0x95` = **149**. The other words (`0x741`, `0x00090010`) and UMAC id `0x200014fc` are unpublished Intel internals.
- **The fallback went to var 9 but kept `awdlFixDfsApple`** (from the boot's itlawdlcfg, live because var 12 turned fixdfs on). So the restart re-added a plain **LISTENER standing on its own PHY at 149/80**. `ITLAWDLFixDfs`: "active on ch149/80 … station ch36 reason 0x20 … adds own 3". MAC type 2, filter 0xe.
- **Station on the 2.4 GHz network (ch10, 04:40-04:43):** sharingd logged Receive/Send transfers, so cellular AirDrop worked. IO80211 ran "Data + Infra Idle" `[149 149 149 149 149 149 10 10 6 149 …]`. The far network carried almost no traffic, so the firmware's time-share left the 149 listener most of the air.
- **Station on home ch36 (from 04:44):**
  - same-network AirDrop still works;
  - cellular fails: "Ask failed" at 04:49;
  - **down 17 / up 119 Mbps**: the standing listener on 149 time-shares the radio with a busy station.
  So a standing own-channel LISTENER is not viable on 5 GHz. The 12-14 "starvation" was real in kind after all. LISTENER links are scheduled without the station's power-save signalling to the AP, which is consistent with the downlink collapse.
- **"1 spatial stream / 433 Mbps" is not new.** The v5f var-9 capture (03:42, 315/265 Mbps) also shows TLC `VHT mcs 9 nss 1 80 MHz 433333`, with TLC config chains 0x3 and nss2 0x3ff. The throughput loss is the time-sharing, not the NSS.
- **No CDB:** fw 92 lacks `IWX_UCODE_TLV_CAPA_CDB_SUPPORT` (capa 40; the list jumps 39 → 41; 39 is only BINDING_CDB). The driver already notes "no CDB on this firmware". AX211/Gf has one LMAC, so 2.4 + 5 GHz also time-share. A ch6 listener "on the other LMAC" is impossible.

## Why the 5 GHz GO asserts, and what v5i changes

A GO beacons, i.e. it initiates radiation. With LAR, Intel firmware treats most 5 GHz channels as no-IR for AP/GO (Linux needs `IEEE80211_CHAN_IR_CONCURRENT` for that). The assert data names channel 149. Owly's working AX211 GO was on **2.4 GHz ch6**, beside Wi-Fi on 36.

v5i, variant 12 only:
- **GO on 2.4 GHz ch6 at 20 MHz.** It engages unless the station itself is on 6. Our sync/MI frames advertise the listener's fixed channel (`itlAWDLFixedChannel`), so they name 6 in every slot. That is Owly's "fixed presence" for which the iPhone "makes room".
- **Activation exactly as iwlmld:** LINK MODIFY `RATES_INFO` with the PHY, then MODIFY `ACTIVE` alone. Before, it was mask 0, then ACTIVE | RATES | QOS.
- **MAC filter exactly as iwlmld (PROBE_REQ) through start_ap.** After the template it is widened to CONTROL_AND_MGMT | GRP | BEACON | PROBE_REQ by MAC MODIFY (iwlmld modifies a live GO's filter the same way). An assert on that MODIFY would show the filter is the problem.
- start_ap (MODIFY_ALL incl. BEACON_TIMING, MCAST station, BCAST station, template with btwt_offset 0) as in v5h.
- **Fallback:** a fault or router trip goes to var 9 **with the own-channel rule cleared** (`awdlFixDfsApple = false`), so no listener is left standing on another channel.

### Kext
- `v5i/ForbiddenItlwm.kext` sha256 `9153095606c45c8f5577e5b980b4eb1134fcdd26d6e5356f7d4b62dc04b9e656`, marker `forbidden-0.7.0-beta.4-wifiperf5i`.
- Source `~/hackintosh/src/wifi-perf5i-go6` = wifiperf5h + `wifiperf5i-on-wifiperf5h.patch` (+22/-10).
- Reproducibility: 2 builds, plus v5h + patch in a fresh directory, all give the same sha. Same 3 warnings, `nm -u` identical to v5f.
- `itl_nekorx` test passes.
- Offline install on an EFI copy: ocvalidate clean.

## Steps
1. **Now:** `zsh install.sh var 9`, then reboot. This gives back full Wi-Fi with same-network AirDrop.
2. **Optional test (one boot, home 5 GHz, Ethernet unplugged):**
```
zsh install.sh v5i kext && zsh install.sh var 12      # reboot
ioreg -l -w0 -d1 | grep -oE 'nekogo [^)]*\)|nekovar [^;]*|"ITLFwCrashRecords" = "[^"]*|"ITLAWDLFixDfs" = "[^"]*'
#   want: nekogo 1 … mac type 8 on ch 6; start_ap 1 err 0x0; crash count 0
networkQuality -I en1 -s                              # FIRST: Wi-Fi cost of the GO (go back to var 9 if bad)
zsh capture-nekorx.sh v5i-var12-cell ; zsh capture-nekorx.sh v5i-var12-same
```
**Pass:**
- no assert;
- cellular AirDrop works both ways;
- same-network AirDrop works;
- networkQuality acceptable (a GO is MCC-scheduled with power-save signalling to the AP, unlike a LISTENER; unproven here).

**If it asserts again** (LINK_CONFIG at activation even on ch6 with Linux's exact masks/filter): fw 92 on this card will not run a P2P GO beside the station. Every remaining mechanism is then exhausted:
- aux ROC: no group RX;
- link toggling or session windows: assert;
- standing LISTENER: time-share kills downlink and misses the phone on a busy 5 GHz link.

Cellular AirDrop then needs either the station on an idle network, or other hardware (RZ616).

Rollback: `zsh install.sh var 9`; `zsh rollback.sh installed-backup-<ts>`.

---

# wifi-perf-20261216 v5h (wifiperf5h): variant 12 again, with iwlmld's exact P2P GO start order

**Nothing is installed.** Live: v5g fbc2879b with `itlnekovar=9` (OC + OCXE).

## v5g var 12 hardware result (boot 04:26)

- 3 firmware asserts within 18 s, all id 0x71 (UMAC fatal). Then it fell back to var 9 and the station recovered (0 % ping loss).
- Last UMAC commands (byte 0 cmd, byte 1 group, bytes 2-3 sequence):
  1. `0x00380191` = LONG_GROUP (1) cmd 0x91 = **BEACON_TEMPLATE_CMD**, at 10.4 s;
  2. `0x00000309`, `0x00390309` = MAC_CONF (3) cmd 0x09 = **LINK_CONFIG**, in generations 3 and 6.

## Deviations from iwlmld found in v5g's GO bring-up (all fixed in v5h)

| # | v5g | iwlmld (`mld/mac80211.c` assign_vif_chanctx, `mld/ap.c` iwl_mld_start_ap_ibss / update_beacon_template, `mld/sta.c`) |
|---|---|---|
| 1 | BEACON_TEMPLATE v13 word 6 = 4 ("tim_size") | In v10-v14 that word is a union `tim_size`/**`btwt_offset`**. iwlmld writes `btwt_offset` = offset of an S1G TWT element (none = 0). We told the firmware a TWT element sits at byte 4 of the beacon, inside the MAC header. This is the prime suspect for assert 1. |
| 2 | Template sent before the activating LINK_CONFIG, before any station | Order: activate link → start_ap → template (BSS_CHANGED_BEACON, after both stations) |
| 3 | The GO link's beacon interval/DTIM was never applied: no LINK_CONFIG ever had `BEACON_TIMING` (bit 4) in `modify_mask`. The activation used ACTIVE \| RATES \| QOS. | start_ap sends `LINK_CONFIG MODIFY` with `MODIFY_ALL & ~(ACTIVE \| EHT)`, minus HE_PARAMS for non-HE = RATES \| PROTECT \| QOS \| BEACON_TIMING \| BSS_COLOR_DISABLE. An active AP link with bi 0 is a plausible LINK_CONFIG assert. |
| 4 | No multicast station | `iwl_mld_add_mcast_sta`: STATION_TYPE_MCAST, address 03:00:00:00:00:00, TID-0 queue, **before** the broadcast station. Stop order: bcast, then mcast, before the link goes. |
| 5 | Fallback ran on the next 1 s tick, so the restart re-added the **GO again** twice (asserts 2-3) | v5h switches to var 9 inside `itlFwNoteRestart`, before the restart re-adds anything. At most one assert per boot. |

Not changed:
- the GO MAC filter stays CONTROL_AND_MGMT | GRP | BEACON | PROBE_REQ (iwlmld: PROBE_REQ, + BEACON with clients). Without CONTROL_AND_MGMT no AWDL action frame gets in. If v5h still asserts at MAC/LINK level, this is the last difference left.
- no AP_TX_POWER_CONSTRAINTS (iwlmld sends it only on 6 GHz);
- no BINDING/quota (MLD firmware has neither; our legacy binding is translated to LINK_CONFIG).

The GO's multicast station uses id 4. Channel 6's TX station (only used by the sched-ch6 handle or the fixdfs2 aux ROC, both off in var 12) is refused while it is taken.

### Kext
- `v5h/ForbiddenItlwm.kext`, sha256 `21bc360803d7535a3c56a01481bfdd236e16cf76e9e80ed72f24c4a4a214b13e`, marker `forbidden-0.7.0-beta.4-wifiperf5h`.
- Source `~/hackintosh/src/wifi-perf5h-goap` = wifiperf5g + `wifiperf5h-on-wifiperf5g.patch` (+104/-15, ItlIwx.cpp and build.py).
- Reproducibility: 2 builds, plus v5g + patch in a fresh directory, all give the same sha. Same 3 warnings, `nm -u` identical to v5f.
- `itl_nekorx` host test passes.
- Offline install on an EFI copy: ocvalidate clean.

## Test (one boot, Ethernet unplugged)
```
cd ~/hackintosh/usb/wifi-perf-20261216
zsh install.sh v5h kext && zsh install.sh var 12      # reboot
ioreg -l -w0 -d1 | grep -oE 'nekogo [^)]*\)|nekovar [^;]*|"ITLFwCrashRecords" = "[^"]*'
#   good: nekogo 1 (offs 0 ... mac type 8 on ch 149; start_ap 1 err 0x0 mcast q <n>), crash count 0
zsh capture-nekorx.sh v5h-var12-cell     # iPhone Wi-Fi off; AirDrop both ways
zsh capture-nekorx.sh v5h-var12-same     # iPhone on home Wi-Fi
```

How to read a failure:
- **Crash records again:**
  - last cmd 0x91 = the template content;
  - 0x09 = LINK_CONFIG (step 3);
  - 0x0a/0x0c = STA_CONFIG/REMOVE (multicast station).
  Send `ITLFwCrashRecords`. It falls back to var 9 after a single assert.
- **`start_ap N err 0x2…/0x3…/0x4…`:** the link MODIFY_ALL / multicast station / multicast queue was refused, without an assert.

Rollback: `zsh install.sh var 9` (or `zsh rollback.sh installed-backup-<ts>`).

**If v5h also asserts with this order:** fw 92 refuses a P2P GO beside the station on this device. The only remaining difference from Linux is the AWDL-required CONTROL_AND_MGMT filter. That is the firmware limit. Hardware: RZ616.

---

# wifi-perf-20261216 v5g (wifiperf5g): AirDrop to a cellular iPhone, variant 12 = standing P2P GO on 149 beside the station

**Nothing is installed.** Live: wifiperf5f aea5fb9a, `itlaudit=0x2a87`, `itlnekovar=9` (OC + OCXE; OCXE also `-itlwmwpa3`).

## Why the earlier "unsupported" verdict was premature

The 12-17 verdict rested on three points. Each one is weaker than it looked:

| Claim | What the record actually shows |
|---|---|
| "Linux uses aux ROC on this firmware, and that drops broadcast AWDL frames" | True for **P2P discovery ROC**. But Linux also runs **station + P2P GO/client on two channels at once** on this firmware family. `iwl_mld_iface_combinations[0]` has `num_different_channels = 2` with STATION + P2P_GO. fw 92 has `DYNAMIC_QUOTA` (capa 44), `BINDING_CDB_SUPPORT` (39) and `MLD_API_SUPPORT` (110), parsed from `iwlwifi-bz-b0-gf-a0-92.ucode`. In MLD firmware, the firmware itself time-shares two active links on two PHYs. No driver quota or ROC is involved. |
| "An always-active own-channel listener starved the station (12-14)" | That was awdl6 on 12-14 20:44. The router was on **DFS ch116**. It was a **LISTENER** MAC with PROMISC-era filters, on the pre-mldfix firmware translation (no QoS/FIFO block, wrong remove order). The AP disassociated with reason 6 (class-2 frame from a non-authenticated station). That reads like frames from the wrong address or a wrong context, not like lost airtime. Since then: PROMISC is proven to kill the station by itself (stage 75, even out of band), and fix5 fixed the link QoS/FIFO block. So that test is confounded. It is no evidence against a non-PROMISC, MCC-scheduled MAC. |
| "GO was tried (stage 77) and failed" | Stage 77 (awdl49) toggled the GO link on and off with every fixdfs2 window. That is the same LINK_CONFIG activate/deactivate pattern that asserted in var 4. Its "beacon template err 6" is ENXIO: `iwx_send_cmd` refuses with `IWX_FLAG_HW_ERR`, so the firmware was **already dead** when the template was sent. The template did not cause the crash. A standing GO, the way Linux/hostapd runs one, was never tested. |

## Evidence for avenue A (ranked first)

1. **Owly (t4t5/owly, `drivers.toml`, 8086:51f0):** "Wi-Fi stayed on 36 with the GO on 6, and both directions worked with an iPhone." The card is an AX211, the firmware is core89 (ours is core89-91, also MLD API), and Wi-Fi was on channel 36, as here. In that mode a P2P GO on a social channel ACKs the phone, beside the associated station. That is direct evidence that this firmware generation time-shares STA + GO and passes the phone's AWDL frames on the GO's channel.
2. **var 4 (12-17 03:19):** with an AWDL MAC whose link was active on a PHY at 149, 4 peer AWDL action frames came in. So a MAC with an active link on the right PHY receives them, unlike the aux ROC. It crashed only on the per-window LINK_CONFIG (`0x00640309`).
3. **IO80211 already plans for it:** in the var-9 cellular capture IO80211 logs `setChannelSequenceUnconditional ... [36 0 149 0 0 149 36 36 6 0 149 0 0 149 36 36]` and `AWDL ON:[infra(36) 66%] ... (6/149/149)`. macOS wants 149 in 4 of 16 slots, which is what a real Mac's radio does. Our driver never gives it 149, so `monitorAWEvents: Did not get AW start event` repeats and the Ask fails (Code=7).

## Other avenues

- **B (fix var 4 directly):** the GO design *is* B done Linux's way. The link is activated once and never deactivated while stations sit on it. On teardown, stations go first, then the link, then the MAC. Per-window session protection is not needed for a first test.
- **C (make the iPhone come to 36):** rejected. Owly's spec (AWDL-11: "A node MUST be present on at least one of [6, 44, 149]") and its tests agree: an unassociated iPhone meets peers only on social channels (it found Owly on 6 within 3 s). It "makes room" for a peer's social channel, never for 36. Same-network AirDrop works only because the iPhone puts its own infra channel (36) in its sequence.
- **D (where discovery stops):** cellular var 9 shows BLE plus cached AWDL records are enough for the Mac to list the phone. The Ask over AWDL fails (Code=7, three times). That is the unicast/sync stage, which needs us on 149.

## What variant 12 does (`itlnekovar=12`, with itlaudit 0x800)

- The AWDL listener uses the existing **own-channel (fixdfs) path**: own PHY 1, own binding, link added → re-pointed → activated **once** (the 3-step order). No fixdfs2 windows, no ROC, no session protection, no coexmulti.
- **MAC type GO** (FW_MAC_TYPE_GO 8), only when it is on its own PHY. On the shared channel it is a LISTENER, as in var 9.
- **Fixed at 149/20 MHz.** `awdlCoexPickOwn` returns 149, so the retarget never moves the link (no deactivation).
- **When it engages:** the station's channel is outside 149's 80 MHz block (149-161). With the router on 149-161 it stays shared (var 9 behaviour), because a listener inside the station's 80 MHz block killed TX in stage 35.
- **GO link as in iwlmld:** bi 100, DTIM 2, no `ibss_bssid`. A BEACON_TEMPLATE v13 (fw lists LONG_GROUP 0x91 v13) with a **hidden SSID**, so no visible "DIRECT-" network appears.
- **GO filter:** CONTROL_AND_MGMT | GRP | BEACON | PROBE_REQ, never PROMISC. That is nekodrop's 0xe plus probe requests as on a Linux GO.
- **Never in place:**
  - a GO is never retyped by MAC_CONFIG MODIFY;
  - an address change on an up GO link is never re-pointed by deactivation (var 4's assert). It requests a remove + add through the fixdfs mover instead: peer stations (BAIDs first, v5f) → TX station/queue → link deactivate/remove → MAC.

**Fallbacks (kill switches):**
- **Any firmware fault:** variant 12 becomes variant 9 for the boot. The restart re-adds the listener on the station's channel as a LISTENER with filter 0xe, as today. Later faults follow v5f's shared re-arm rules.
- **A router-guard trip** (`-itlawdlinfrarecover` recovery): GO off for the boot. The fixdfs mover moves the listener back to the shared channel (settle 5 s, gap 30 s).
- **Boot-arg:** `zsh install.sh var 9` returns to today's setup at the next boot.

New readout: `ITLAudit` `nekogo 1 (offs N, last <why>, readds N; last add: mac type 8 on ch 149)`. `capture-nekorx.sh` now prints it, plus `ITLAWDLFixDfs`.

### Kext
- `v5g/ForbiddenItlwm.kext`, sha256 `fbc2879baf481cdcd27d312d79974c3dbe3d24328bcd50b383336e5828c29e50`, marker `forbidden-0.7.0-beta.4-wifiperf5g`.
- Source: `~/hackintosh/src/wifi-perf5g-go` = wifiperf5f + `wifiperf5g-on-wifiperf5f.patch` (4 files, +76/-10).
- Reproducibility:
  - 2 builds, plus v5f + patch in a fresh directory, all give the same sha (`logs/v5gb*.log`);
  - same 3 warnings;
  - `nm -u` is identical to v5f.
- Host tests:
  - `tests/itl_nekorx.cpp` passes; it adds `goWantsOwn` (36/6/44/165 own; 149/153/161/0 not).
  - `tests/awdl_reconnect_recovery.py` fails the same way on v5f (it is pre-existing: the test harness lacks the fixdfs symbols).
- Offline install on an EFI copy: `v5g kext` + `var 12` both pass ocvalidate clean; `var 13` is refused. Boot-args are 837 bytes (limit 1023).

## Test (one boot; Ethernet unplugged; nothing else changed)

```
cd ~/hackintosh/usb/wifi-perf-20261216
zsh install.sh v5g kext      # fbc2879b into OC + OCXE (var 9 keeps behaving as now)
zsh install.sh var 12
# reboot (Ethernet unplugged before the boot)
ioreg -l -w0 -d1 | grep -oE 'nekogo [^)]*\)|"ITLFwCrashRecords" = "[^"]*'
#   expect: nekogo 1 (offs 0 ... last add: mac type 8 on ch 149), count 0
zsh capture-nekorx.sh v5g-var12-cell     # iPhone Wi-Fi OFF (cellular), Bluetooth on, AirDrop "Everyone for 10 Minutes"
#   at === GO ===: AirDrop a photo iPhone -> Mac, then Mac -> iPhone
zsh capture-nekorx.sh v5g-var12-same     # then iPhone back on the home Wi-Fi: same-network regression
```

**Pass (cellular):**
- the AirDrop completes both ways;
- `nekogo 1`, offs 0, `ITLFwCrashRecords count 0`.

**Wi-Fi must stay good:**
- ping loss ≤ 1 %;
- no DNS failures;
- `router trips 0`;
- networkQuality within ~50 % of idle (a GO costs airtime by design: the firmware splits time between 36 and 149).

**Read when it fails:**
- `nekogo 0 ... last firmware fault` = fw refused the standing GO. Send `ITLFwCrashRecords` (UMAC/LMAC last cmd).
- `last router trip` = the station suffered under MCC.
- `nekogo 1` with no crash and the Ask still failing = we receive but the timing is off. Next step: session protection on the GO link aligned to macOS's 149 slots, never toggling the link.
- Same-network failing while the cellular case works = a hybrid is needed (shared listener + GO), which I'd build next.

## Rollback
- `zsh install.sh var 9` (next boot: today's shared listener with the v5g kext, identical to v5f except unused code).
- `zsh rollback.sh installed-backup-<ts>` restores v5f aea5fb9a.

## Proven vs speculative

**Proven:**
- the iwlmld combinations and the fw 92 capability bits/command versions (parsed);
- the Owly 51f0 result (its notes);
- var 4 received AFs on an active link at 149;
- stage 77 died before its template (ENXIO);
- macOS plans 149 slots (log).

**Speculative:**
- that fw 92 on Bz/Gf accepts a GO type with CONTROL_AND_MGMT plus our template without asserting;
- how the firmware splits 36/149 airtime;
- that MCC-timed 149 presence is close enough to macOS's slots for the Ask/TLS to finish. Sync frames from a time-shared context reached the air 2-64 ms late in earlier tests (`-itlschedsynctx` note).

**Firmware-limit statement if variant 12 also fails:** the only remaining path is the session-protected GO link. If that asserts too, fw 92 offers no host-controllable presence on a second channel with group RX (aux ROC filters group frames; ROC on a MAC's own station does not tune; link toggling asserts). Hardware: RZ616.

---

# wifi-perf-20261216 v5f (wifiperf5f): var 9 crash fix (BAID before STA_REMOVE) + re-arm after a fault

**Nothing is installed.** Live: wifiperf5e 90a22cf9.

## Decode of the two 0x71 asserts

- `id 0x71` = NMI_INTERRUPT_UMAC_FATAL (iwlwifi advanced lookup). The real cause is the UMAC id. Intel does not publish the 0x2000xxxx/0x2010xxxx tables, so those stay opaque.
- The last-command fields are `struct iwl_cmd_header` read as a little-endian u32: byte 0 cmd, byte 1 group, bytes 2-3 sequence.
  - **var 9, 03:11 boot:** UMAC `cmd 0x0076030c` = group 3 (MAC_CONF) cmd 0x0c = **STA_REMOVE**. LMAC `lastcmd 0x0a66001c` = 0x1c TX. UMAC id 0x2010303a. Peers' ADDBA sessions were open on the shared channel (other-af = BA 16-41 in the captures).
  - **var 4, 03:19 boot:** UMAC `cmd 0x00640309` = MAC_CONF cmd 0x09 = **LINK_CONFIG**. UMAC id 0x2000320f. That is the per-window activate/deactivate of the P2P link under session protection. Before the crash it had already let 4 peer AWDL action frames in on 149.

## Cause of the var 9 crash (code)

- `iwx_awdl_sta_remove` flushed and removed the queues, then sent STA_REMOVE. It never removed the station's RX Block Ack sessions (RX_BAID) first.
- Linux `iwl_mld_remove_sta` and the Meteor Lake branch's `stationRemove` both remove sessions, then queues, then the station.
- Shared mode makes real peer BA sessions common, so a peer eviction while a session was open hits this.

## Fix (only with itlaudit 0x800)

- Before STA_REMOVE, every RX_BAID the station has open (tracked per firmware station and TID since v5) is removed.
- A later engine REMOVE for an already-removed session is skipped, not sent twice.
- **Shared variants (9-11) re-arm after a fault:**
  - filter GRP for 60 s after each fault, then 0xe again;
  - only the 3rd fault of a boot falls back to GRP, no BSSID, no multicast port (v5e did that after the first, which silently ended AirDrop for that boot).
- The router guard ignores recoveries within 30 s of a firmware fault (the 03:11 boot logged 3 "router trips" around the crash).
- New `ITLAudit` readout: `sta-remove baid removes/errors/skips, shared faults`.

### Kext
- `v5f/ForbiddenItlwm.kext`, sha256 `aea5fb9aa942a8a22cea6591f55ebe4e764fcd3973cfc4e8c75d1611307df322`, marker `forbidden-0.7.0-beta.4-wifiperf5f`.
- Source: `~/hackintosh/src/wifi-perf5f-bafix` = wifiperf5e + `wifiperf5f-on-wifiperf5e.patch`.
- Reproducibility: 2 builds + a rebuild of 5e + patch give the same sha. Same 3 warnings, `nm -u` identical to v4.
- Host test passes.
- Offline install on an EFI copy: ocvalidate clean.

## Install and test

```
cd ~/hackintosh/usb/wifi-perf-20261216
zsh install.sh v5f kext     # aea5fb9a
zsh install.sh var 9        # if var 5 is set now
# reboot, Ethernet unplugged, iPhone on the SAME Wi-Fi
zsh capture-nekorx.sh v5f-var9
```

Then keep using the Mac for 30+ min with AirDrop/UC several times. Pass:
- `ITLFwCrashRecords count 0`;
- `shared faults 0`;
- `sta-remove baid removes` > 0 and errors 0 (proves the path ran);
- AirDrop/UC keep working.

Rollback: `zsh rollback.sh installed-backup-<ts>` (v5e).

Cellular iPhone: still not supported. var 4 (session protection on 149) let action frames in, but its LINK_CONFIG asserted the firmware.

---

# wifi-perf-20261216 v5e (wifiperf5e): the AWDL listener on the station's channel (variants 9-11)

**Nothing is installed.** Live: wifiperf5d 57bb2737, `itlaudit=0x2a87`, `itlnekovar=8`.

## Why (v5c var3 / v5d var8 captures)

- **Group frames never arrive while the radio is on 149.** That time comes from an aux ROC. var8 still showed gdata 0 with the multicast filter for MAC 1 and AWDL's BSSID on the link.
- **The iPhone's AWDL action frames arrive on the station's channel (36):** 1723 (var3) and 2200 (var8) peer frames. `ITLAWDLCoexForwarded` 2054 frames were handed to IO80211, 0 refused.
  - The iPhone shares the router and channel, and it puts AWDL slots there. A real Mac uses its infra channel the same way.
  - The 41 "other" action frames on 149 were ADDBA (category 3).
- The Mac sees the iPhone, but sharingd fails with "Ask failed Code=7". The resolve over awdl0 mDNS never gets group data back (`ITLAWDLPktDiag` rx-group 0).

## What 9-11 do

| N | |
|---|---|
| 9 | Listener on the station's channel and PHY: fixdfs/fixdfs2/coexmulti off for the boot (no ROC, no windows, no second PHY, no channel switching). Filter 0xe, never PROMISC. AWDL frames go on the listener's own queue on that channel. Links are released before a PHY change (0x800 rule 3) |
| 10 | 9 + AWDL's BSSID on the listener link + MCAST_FILTER for port 1 (pass_all, AWDL BSSID) |
| 11 | 9 + the BSSID-only-while-a-receive-session-has-data rule |

**Crash history checked:**
- The 12-14 18:10 same-channel crash loop (ADVANCED_SYSASSERT 0x1023 right after the listener's STA_CMD) came from the old legacy→MLD translation. The mldfix rewrite fixed it (queue remove before STA_REMOVE, per-station sta_mask, 3-step link moves).
- Same-channel mode then ran on 12-14 22:44 with mldfix + fix4/fix5: listener on 153, TX 1340/1340, ping/DNS fine.
- It failed then only because the router was on 153 while iPhones sent on 149's primary. Here the iPhone sends on the station's own channel.
- ch36 is allowed by the TX channel rule (non-DFS, AWDL schedule channel).

**Guards:**
- The router guard of 0x800 stays: each recovery drops the filter to GRP for 60 s, 3 recoveries end it for the boot.
- A firmware fault in 9-11 keeps the shared listener (there is no own channel this boot) but drops to filter GRP, no BSSID, no multicast port for the boot. That is the stable 12-14 shared mode.

**New counters:**
- `ITLAudit` `awdl gdata out/win`: group data carrying AWDL's BSSID on the listener's channel. In shared mode the other `ch149 rx` counters include the router's own traffic.
- The capture also saves `ITLAWDLPktDiag` (rx-group mDNS) and `ITLAWDLCoexForwarded`.

### Kext
- `v5e/ForbiddenItlwm.kext`, sha256 `90a22cf94c4cac9dc002a68a2da0bd9e2ea974f83033f54150d07720f53b8ef2`, marker `forbidden-0.7.0-beta.4-wifiperf5e`.
- Source: `~/hackintosh/src/wifi-perf5e-shared` = wifiperf5d + `wifiperf5e-on-wifiperf5d.patch`.
- Reproducibility: 2 builds + a rebuild of 5d + patch give the same sha. Same 3 warnings, `nm -u` identical to v4.
- Host test passes (adds `sharedVariant`).
- `install.sh var` takes 0-11. Tested offline on an EFI copy: ocvalidate clean, 12 refused.

## Install and test

```
cd ~/hackintosh/usb/wifi-perf-20261216
zsh install.sh v5e kext      # 90a22cf9 (itlnekovar 8 keeps working as before)
zsh install.sh var 9         # reboot, Ethernet unplugged before boot
zsh capture-nekorx.sh v5e-var9
```

Then `var 10` and `var 11`, one per boot, each with its own capture.

Check first, before the AirDrop test (Wi-Fi must be good):
- ping loss ≤ 1 %;
- `router trips 0`, fw crashes 0;
- `ITLAWDLFixDfs2` should read off/idle, and `ITLAWDLCoexChannel` = the station's channel.

Pass:
- `awdl gdata` > 0 or `ITLAWDLPktDiag` rx-group mDNS r > 0;
- AirDrop both ways and UC work.

Rollback:
- `zsh install.sh var 8` (or `var 3`): back to the ROC design. It takes effect at the next boot, because 9-11 decide at attach.
- `zsh rollback.sh installed-backup-<ts>`.

Risk: with the listener on the station's channel, CONTROL_AND_MGMT is now on the router's channel too. The router guard is the protection. If it trips (`router trips` > 0) or ping loss rises, go back with `var 8`.

---

# wifi-perf-20261216 v5d (wifiperf5d): group frames for the AWDL MAC (variants 6-8) + other-action diagnostics

**Nothing is installed.** Live: wifiperf5c a5082bc0, `itlaudit=0x2a87`, `itlnekovar=3`.

## v5c var 3 result (`hw-test-nekorx-v5c-var3-20261217-022550`)

- **Router link:** 0.1 % ping loss, 160/218 Mbps, 0 trips, 0 firmware faults.
- **Inside the aux ROC on 149:** unicast to us 77 (AWDL BSSID) and 21 "other" action frames. Those 21 match `ITLAWDLCoexForwardMalformed` 22, so they are Block Ack / ADDBA frames to us, not AWDL frames. Group frames: 0.
- **Outside the windows, on the station's channel (36):** 1723 peer AWDL action frames (`WinDiag` "outside station"; `ITLAWDLCoexActionOffChannel` 2055).
  - They are **already forwarded** to IO80211 on any context: `ITLAWDLCoexForwarded` 2054, refused 0. The copy path in `iwx_rx_frame` hands every valid AWDL action frame to `itlAWDLReceiveAction` whatever the channel.
  - The iPhone is on the same router and channel. Apple devices put AWDL slots on their own infra channel, and with filter 0xe the firmware now passes those foreign-BSSID management frames.
  - "peer AWDL action frames 0" in `ITLAWDLRxSummary` counts only the listener's channel.
- **Still missing: group data.** `ITLAWDLPktDiag` rx-group 0 (no mDNS answers over awdl0), while we send mDNS queries (tx-group q 9 / r 28). AirDrop/UC resolve over awdl0 mDNS, so this is now the blocking gap.

## What v5d adds (same selector, on top of variant 3)

| N | Adds to 3 (P2P_DEVICE + aux ROC + filter 0xe) |
|---|---|
| 6 | MCAST_FILTER_CMD for port 1 (the AWDL MAC): pass_all, AWDL BSSID (`-itlawdlmcastport` code). iwlmvm keys the multicast filter by MAC id, and MAC 1 never had one |
| 7 | AWDL BSSID on the P2P link's `ibss_bssid_addr` at all times, so group frames with A3 = AWDL BSSID match the link |
| 8 | 6 + 7 |

- A firmware fault reverts to 0 as before (mcastport and BSSID restored to their boot-arg values).
- New `ITLAudit` part: `other-af cat ba/public/vendor/other` plus the first one's bytes 24..31, and `force bssid` / `mcastport`.

### Kext
- `v5d/ForbiddenItlwm.kext`, sha256 `57bb2737d88aab02e9e22e7fdf13718ab24eca5515605eed786b1a67a8d83c58`, marker `forbidden-0.7.0-beta.4-wifiperf5d`.
- Source: `~/hackintosh/src/wifi-perf5d-nekomc` = wifiperf5c + `wifiperf5d-on-wifiperf5c.patch`.
- Reproducibility: 2 builds + a rebuild of 5c + patch give the same sha. Same 3 warnings, `nm -u` identical to v4.
- `install.sh var` now takes 0-8. Tested offline on an EFI copy: ocvalidate clean, invalid values refused.

## Install and test

```
cd ~/hackintosh/usb/wifi-perf-20261216
zsh install.sh v5d kext      # 57bb2737 (keeps the current itlnekovar)
zsh install.sh var 6         # reboot, Ethernet unplugged before boot
zsh capture-nekorx.sh v5d-var6
```

Then do `var 8`, then `var 7`, each with its own capture.

Pass:
- `ITLAWDLPktDiag` rx-group > 0 (mDNS r), or `ch149 rx gdata` > 0;
- AirDrop / UC work.

Rollback: `zsh install.sh var 3` (or `var -`), then `zsh rollback.sh installed-backup-<ts>`.

## Next if 6-8 give no group data (proposed, not built)

Run the listener **on the station's channel**: link 1 on the station's PHY, filter 0xe, no PROMISC, no ROC. The iPhone already does AWDL there (1723 AFs heard), and this is what a real Mac does with its infra channel in the AWDL plan. Group data would then arrive on the station context with no channel switch. This was abandoned in the PROMISC era because PROMISC took the station's frames (iface108) and early Bz builds crash-looped (12-14, 0x1023). It needs a new build and its own test.

---

# wifi-perf-20261216 v5c (wifiperf5c): variant selector `itlnekovar` + channel-149 receive counters

**Nothing is installed.** Live: wifiperf5b 6cc965fe with `itlaudit=0x2a87`.

## v5b result (boot 02:14, `hw-test-nekorx-test2-20261217-021704`)

The capture did complete. It was only read while still in phase 1: networkQuality was running at 02:17:47.
- **Router link:** 0.1 % loss, 210/223 Mbps, firmware crashes 0.
- **ROC on the listener's station:** accepted (372 sent, all started, 0 failed). But the window served nothing on 149:
  - `WinDiag`: frames in windows on the listener channel **0**, station channel 4262;
  - our sync frames built in-window 9, sent **0**;
  - `listener queue done: in ROC 0`.
  So that ROC does not take the radio to 149 for link 1: no RX, no TX. With the aux-station ROC (v5), we heard 15 listener-channel frames including 10 unicast, so the radio did go to 149. Only group frames were missing.

## What v5c changes

A selector, `itlnekovar=N` (with `itlaudit` 0x800). It is read at boot. Any firmware fault reverts it to variant 0 for the boot (`ITLAudit` shows `fault reverts`).

| N | Window mechanism | Listener MAC | Why try it |
|---|---|---|---|
| 0 | aux-station ROC, P2P_DISC | LISTENER, filter 0xe | v5 baseline: unicast in, no group frames |
| 1 | ROC on the listener's station | LISTENER | v5b (tested: nothing on 149) |
| 2 | aux-station ROC, activity HOTSPOT | LISTENER | a different ROC receive profile |
| 3 | aux-station ROC, P2P_DISC | **P2P_DEVICE**, filter 0xe, is_disc_extended | Linux iwlmld's P2P pairing: the P2P_DISC ROC belongs to a P2P device MAC. Stage 68 tried P2P_DEVICE with filter GRP only (0x4); the 0xe filter is new |
| 4 | SESSION_PROTECTION P2P_DEVICE_DISCOV on link 1, no ROC | P2P_DEVICE | Linux iwlmvm-MLD P2P ROC. The earlier 0x305 assert was with a LISTENER MAC |
| 5 | session protection on link 1, no ROC | LISTENER | for completeness (asserted before). Fault fallback |

`itlaudit` 0x2000 without `itlnekovar` still means variant 1.

**New diagnostic in `ITLAudit`:** `ch149 rx win/out`. It counts every frame the driver receives on the listener's channel, inside a window/ROC and outside:
- beacon, probe req/resp;
- **AWDL action** (category 127, Apple OUI), other action, other mgmt, ctrl;
- group data, unicast to our AWDL address, other unicast;
- whether A3 is AWDL's BSSID or foreign.

**How to read it:** in-window counts all 0 means the radio is not on 149 (like v5b). Beacons/foreign but awdl-af 0 means we are on 149 but the filter drops AWDL frames. awdl-af > 0 is the goal.

### Kext
- `v5c/ForbiddenItlwm.kext`, sha256 `a5082bc05abbd1bdcf284f57c8b793e51a1b6315ceb1b62c20990727ae0e3aa4`, marker `forbidden-0.7.0-beta.4-wifiperf5c`.
- Source: `~/hackintosh/src/wifi-perf5c-nekovar` = wifiperf5b + `wifiperf5c-on-wifiperf5b.patch`. It changes `ItlIwx.cpp`, `include/ItlNekoRx.hpp` (rxKind/hasBssid) and `tests/itl_nekorx.cpp` (frame classification test, passes c++14), plus the build marker.
- Reproducibility: 2 builds + a rebuild of wifiperf5b + patch in a fresh directory give the same sha. Same 3 warnings, `nm -u` identical to v4.
- `install.sh var <0-5|->` sets/removes `itlnekovar`. Tested offline on an EFI copy: ocvalidate clean, invalid values refused.

## Install and test

```
cd ~/hackintosh/usb/wifi-perf-20261216
zsh install.sh v5c kext       # a5082bc0; itlaudit 0x2a87 stays = variant 1 until 'var' is set
zsh install.sh var 3          # first variant to try (P2P_DEVICE + aux ROC)
# reboot with Ethernet unplugged before the boot
zsh capture-nekorx.sh v5c-var3    # wait for "=== GO ===" (about 60 s), then AirDrop both ways + UC
```

Then one variant per boot, in this order, each with the same capture (`v5c-varN`):
- **3, then 0** (0 is the v5 baseline, now with the counters), **then 2, then 4**.
- **5 last.** It asserted before; the fault fallback limits it to one firmware restart.

Command per step: `zsh install.sh var N`, reboot.

Pass:
- `ch149 rx` in-window `awdl-af` > 0;
- `peer AWDL action frames` > 0;
- AirDrop completes;
- ping loss ≤ 1 %, `fault reverts 0`.

Send the `hw-test-nekorx-v5c-var*` folders.

## Rollback

- `zsh install.sh var -` (back to 0x2000 = variant 1).
- `zsh install.sh v5c audit 0xa87` (v5 behaviour).
- `zsh rollback.sh installed-backup-<ts>`.

Firmware stays bz-b0-gf-a0-92 (see v5b).

---

# wifi-perf-20261216 v5b (wifiperf5b): the window's ROC served on the listener's link ("nekoroc")

**Nothing is installed.** Live: wifiperf5 acba0315 with `itlaudit=0xa87`.

## Hardware result v5 (boot 02:05, Ethernet unplugged, `hw-test-nekorx-test1-20261217-020627`)

- **Router link stable with filter 0xe:**
  - ping during AirDrop + Universal Control: 0.3 % loss (2/750), max 87 ms;
  - networkQuality 226/227 Mbps vs 227/245 idle;
  - router trips 0, firmware crashes 0.
- **AirDrop and UC failed:** peer AWDL action frames 0, `WinDiag peer AFs in-window 0`, group data 0. Yet unicast AWDL data to our address arrived (10).

## Cause (from the readouts, the code and the history)

- **Each window is a ROC.** It is a `ROC_CMD` v4 (`-itlfixdfs2roc`, activity 1 = P2P_DISC) on the **aux station 4**. Link 1 is activated too, but the firmware serves the ROC's aux context in it.
  - `ITLAWDLFixDfs2Roc`: 270 ROCs, all started.
  - `ITLAWDLFixDfs2`: link 1 is parked between windows.
- **What the aux ROC receives:** frames to its node address (our unicast arrived) but **no group frames**. The listener MAC's filter (now 0xe) doesn't apply there.
  - This matches the 12-15 note (Eric-AirportItlwm: "MLD ROC can't receive group data").
  - It explains why every working stage needed PROMISC, which acts firmware-wide.
- **Why not drop ROC:**
  - Windows without ROC (nosp, link-active only) gave the listener 4 % of the air (awdl12). The firmware never tunes to 149 for an idle second link.
  - SESSION_PROTECTION on the AWDL link asserted the firmware, both here (0x305) and in nekodrop.
  - nekodrop has the same problem: on Bz with a client connected, "the radio sits on the client's channel", and the host has no dwell control (docs/BE200.md). Its Bz concurrent mode is a permanently active listener link with **no ROC**, and it stalls with the client connected.
- **So the ROC must stay, but be tied to the listener.** ROC_CMD carries a station id. With the listener's own broadcast station (sta 2, on link 1, which the driver already supports as `itlfixdfs2rocsta=1`), the firmware should serve link 1 in the ROC, so link 1's MAC filter (0xe) and queue apply.
  - That variant (stage 9/15) was staged on 12-15 but never booted.

## Fix: itlaudit 0x2000 "nekoroc" (with 0x800), kext wifiperf5b

- **Effect:** same as `itlfixdfs2rocsta=1` when 0x800 is set. ROC on the listener's station, no aux station, sync frames and data on link 1's queue, and the ROC data route off.
- **Without 0x2000:** identical to wifiperf5.
- **Failure modes are already handled:**
  - ROC refused (8 failed starts) or any firmware fault: ROC goes off for the boot, and the windows run as nosp.
  - The router guard of 0x800 still applies.
- **Kext:** `v5b/ForbiddenItlwm.kext`, sha256 `6cc965fe99c0c594d97b0f33dcbb6d3c6d11e22853b39dc766bb0f69f1d71599`, marker `forbidden-0.7.0-beta.4-wifiperf5b`.
- **Source:** `~/hackintosh/src/wifi-perf5b-nekoroc` = wifiperf5 + `wifiperf5b-on-wifiperf5.patch` (ItlIwx.cpp, build.py).
- **Reproducibility:** two builds give the same sha, and wifiperf5 + the patch in a fresh directory gives it again (`logs/v5bb*.log`). Same 3 warnings, and `nm -u` is identical to v4.

## Firmware: kept at bz-b0-gf-a0-92

- Intel `.ucode` is signed, so it can't be changed. linux-firmware has gf-a0 92/94/96/97/98/100 only. Linux pins Gf to API 100, which adds no NAN and no relevant capability (`reports/AWDL firmware and hardware options.md`).
- Moving to -100 needs MAC_CONFIG v3 / LINK_CONFIG v7 / STA_CONFIG struct ports, a large risk for the infra path.
- Neither nekodrop (Bz: -100 on other cards, hr-100 on 7740) nor the Meteor Lake branch (ma-83) depends on a version for the listener rules.
- The blocker found here is the ROC receive context, not the firmware version.

## Install and test (one change per boot)

```
cd ~/hackintosh/usb/wifi-perf-20261216
zsh install.sh v5b kext           # 6cc965fe into OC + OCXE (keeps itlaudit 0xa87 = v5 behaviour)
# reboot, then:
zsh install.sh v5b audit 0x2a87   # + nekoroc
# reboot with Ethernet unplugged before the boot, then:
zsh capture-nekorx.sh test2       # AirDrop iPhone->Mac, Mac->iPhone, then Universal Control; Ctrl-C ends early
```

Read in `summary.txt`:
- `peer AFs: in-window listener N` > 0 and `ITLAWDLCoexAwdlAction` rising: the listener's filter now applies in the ROC.
- `listener queue done: in ROC N` > 0: our sync frames go out in the ROC.
- `ITLAWDLFixDfs2Roc` failed starts / `roc off for this boot`: the firmware refuses a ROC on a non-AUX station. Then the windows ran as nosp; send the folder.
- ping loss ≤ 1 %, fw crashes 0.

Rollback: `zsh install.sh v5b audit 0xa87` (nekoroc off), then `zsh rollback.sh installed-backup-<ts>`.

Proven: the v5 readouts above, the ROC on aux sta 4, the 4 % share without ROC (awdl12).
Speculative: that fw 92 accepts a P2P_DISC ROC for a BCAST_MGMT station and then applies link 1's filter.

---

# wifi-perf-20261216 v5 (wifiperf5): AirDrop without Ethernet, listener never promiscuous ("nekorx")

**Nothing is installed.** Live EFI today: wifiperf4 6e979106, `itlaudit=0x787`, `itlawdlcfg=0x3e33dffffff` (stage 70). The running boot still shows `itlaudit 0x387` (no reboot since the v4 install).

## Why AirDrop needs Ethernet today (proven, live readout and earlier stages)

- Stage 70 has `-itlawdlnopromisc`, which strips PROMISC **and** CONTROL_AND_MGMT. The listener's MAC_CONFIG filter is `0x4` (GRP only). Live `ITLAWDLRxSummary`: `listener MAC type 2 filter 0x4`, peer AWDL action frames 0, `ITLAWDLCoexAwdlAction 0`.
- AWDL action frames are management frames with AWDL's BSSID (00:25:00:ff:94:73), which no link has. GRP alone does not pass them. Stage 39 (nopromisc) showed this: "rx-peer action 0".
- Every stage that received them used PROMISC (40, 43, 71, 75). PROMISC kills the infra station under traffic (stages 61/62/64/75).
- The combination **CONTROL_AND_MGMT | GRP | BEACON without PROMISC** was never run here: stage 41 (`itlawdlfilter=6`) was staged and then replaced by stage 43 before any boot (HP-NOTES 12-15 19:1x).

## What nekodrop and the Meteor Lake branch do (read from source)

Sources: `~/hackintosh/downloads/mtl-awdl-20261217/{nekodrop,fi-mtl}`.
- nekodrop `iwxradio/src/iwx.cpp`, `mld_mac_cmd`, the Bz path. It is used for 8086:7740, and its CARDS.md says AirDrop works both ways on 7740.
  - Listener filter: `ACCEPT_CONTROL_AND_MGMT | ACCEPT_GRP | ACCEPT_BEACON`, never PROMISC. Their comment: "No PROMISC on Bz: with it the firmware hands every ACK to the host ... (every unicast ends in LONG_LIMIT). CONTROL_AND_MGMT is what lets the AWDL action frames (foreign BSSID) through." This is the same failure we measured.
  - LINK_CONFIG: EDCA per AC with fifos_mask, bi/dtim 100, and **no BSSID on Bz**.
  - The AWDL BSSID goes on the link only on Ma (7E40), and only while a receive BA session saw data in the last 3 s (`keep_on_channel`, `_ma_link_bssid`).
  - One STA_CONFIG peer station per AWDL peer, created when the peer's ADDBA arrives. RX_BAID per TID. Removal order: sessions, then queues, then STA_REMOVE.
  - No MCAST_FILTER on MLD.
- Meteor Lake branch `itlwm/hal_iwx/iwx_mld_awdl.h`:
  - The same filter (`newFilter` for the listener).
  - BSSID only while a receive session has data (`wantBssid`, 3 s hold).
  - `phyRelease`/`phyRestore`: AWDL links are deactivated before a PHY change and activated again after.
  - Session protection and TX/RX formats are unchanged.
- Firmware match (task 2): our fw `iwlwifi-bz-b0-gf-a0-92` reports `ItlwmFirmwareMldApi = Yes`. nekodrop treats every Bz card as MLD-only ("Bz firmware only speaks the MLD command set"). Our driver already translates AWDL's legacy MAC_CONTEXT/BINDING/ADD_STA to MAC_CONFIG/LINK_CONFIG/STA_CONFIG/RX_BAID (bz_awdl_mld 1-3, link id = MAC id, MAC 0 = station). So the rules are implemented **on our existing MLD translation**, as on Ma. There is no legacy-API path: Bz has no MAC_CONTEXT.

## Fix: itlaudit 0x800 "nekorx" (+ optional 0x1000 "nekobssid"), kext wifiperf5

Both bits are off by default. Without them the kext behaves exactly like wifiperf4: every new path is gated, and only passive bookkeeping runs.
- **Rule 1 (0x800):**
  - The listener's MAC_CONFIG filter is CONTROL_AND_MGMT|GRP|BEACON (MLD 0xe), whatever nopromisc/itlawdlfilter/gates decide.
  - No AWDL MAC ever gets PROMISC (the channel-6 handle included).
  - Host state: listener never promiscuous.
- **Router guard (0x800):** each `-itlawdlinfrarecover` recovery (stage 70 has it) backs the filter off to GRP for 60 s. After 3 recoveries it stays GRP for the boot, which is exactly stage 70. AirDrop activity still suppresses recoveries (awdl34).
- **Rule 3 (0x800):** before a PHY_CONTEXT MODIFY, every active AWDL link on that PHY is deactivated. It is reactivated after (the listener move, the second-channel retune, the ch6 handle, the station PHY).
  - If a deactivation fails, an AWDL PHY is left unchanged (the move counts as failed). The station's PHY change still goes ahead.
- **Rule 2 (0x1000, only together with 0x800):** AWDL's BSSID is in the listener link's `ibss_bssid_addr` only while an AWDL RX_BAID session exists and unicast AWDL data to us arrived in the last 3 s. Otherwise there is no BSSID, which is nekodrop's Bz behaviour.
  - Every LINK_CONFIG for link 1 carries the current rule.
  - The coex task (113 ms) re-sends it with mask RATES_INFO when the rule flips while the link is active.
  - Per-peer stations and RX_BAID were already created by the engine (ADDBA → STA_CONFIG + RX_BAID).
- **Readout:** `ITLAudit` … `nekorx 1: filter ctl|grp|beacon (MAC sends N, resends N, router trips N), phy releases N restores N errors N; nekobssid 0|1: sessions 0|1, now 0|1 (sets, clears, errors), ucast rx N`. `ITLAWDLRxSummary` should read `filter 0xe`.

### Kext
- `v5/ForbiddenItlwm.kext`, sha256 `acba03153cef4dcb9f26096f0e4e4bd1c6bd1bb0c6a5dff2160ad52488931ca7`, marker `forbidden-0.7.0-beta.4-wifiperf5`.
- Source: `~/hackintosh/src/wifi-perf5-nekorx` = wifiperf4 + `wifiperf5-on-wifiperf4.patch`.
  - Changed files: `include/ItlNekoRx.hpp` (new, pure logic), `ItlIwx.cpp`, `ItlIwx.hpp`, `tests/itl_nekorx.cpp`, `tools/test_awdl.py`, and the marker in `tools/build.py`.
- Reproducibility:
  - The unmodified copy rebuilt wifiperf4 6e979106 (`logs/v5-r0-repro-wifiperf4.log`).
  - Two builds of v5 give the same sha (`logs/v5b1.log`, `logs/v5b2.log`).
  - wifiperf4 + the patch, applied in a fresh directory, gives the same sha again.
  - Same 3 warnings as v4. `nm -u` is identical to v4.
- Host test: `tests/itl_nekorx.cpp` (filter, guard, BSSID rule, release/restore against a model firmware that refuses a PHY change under an active link) passes with -std=c++14 and c++17.
- Build: `python3 tools/build.py --target tahoe --out <dir>`.

## Install (the user; one change per boot)

```
cd ~/hackintosh/usb/wifi-perf-20261216
zsh install.sh v5 status
zsh install.sh v5 kext          # acba0315 into OC + OCXE; identical behaviour to wifiperf4 at 0x787
# reboot, check Wi-Fi as usual
zsh install.sh v5 audit 0xa87   # decisive test: nekorx + roam + A-MSDU, windows always on (no ethwin/demandwin)
# reboot, Ethernet unplugged BEFORE boot, run the test below
```
Next steps, depending on the result:
- AirDrop finds the phone but iPhone → Mac transfers stall (action frames rise, `ucast rx` stays low): `zsh install.sh v5 audit 0x1a87` (+ nekobssid).
- It works: `zsh install.sh v5 audit 0xf87` (+ ethwin/demandwin, so the windows park when AWDL is idle) or `0x1f87`.

Boot-args stay the same length. Offline test on a copy of the live EFIs: `v5 kext` + `v5 audit 0xa87` → ocvalidate "No issues found" on OC and OCXE.

## Test (Ethernet unplugged)

`zsh capture-nekorx.sh <label>`:
- It refuses while en0 is active.
- Phase 1 (idle): ping the router 30 s + networkQuality on en1.
- Phase 2 (150 s): AirDrop a photo iPhone → Mac, then Mac → iPhone. Ping runs the whole time (loss, replies > 100 ms), with one networkQuality run.
- Output: `hw-test-nekorx-<label>-<ts>/summary.txt` (redacted).

Pass:
- both transfers complete;
- ping loss during AirDrop ≤ 1 %;
- `ITLFwCrashRecords count 0`;
- `ITLInfraPerf` tx fail stays near 0;
- `nekorx ... router trips 0`.

Diagnose:
- `ITLAWDLCoexAwdlAction` rising: the filter works (rule 1).
- `trips` > 0: CONTROL_AND_MGMT also hurts the station. That is speculative, but it is the main risk. The guard has reverted to GRP. Send the folder.

## Proven vs speculative

- **Proven (code/live):**
  - The current listener filter is 0x4, so it can't pass AWDL action frames.
  - PROMISC kills the station (stages 40/61/64/75).
  - nekodrop's Bz path uses exactly CTL|GRP|BEACON without PROMISC, and reports AirDrop both ways on 7740.
  - wifiperf5 builds reproducibly, and is inert without the bits.
- **Speculative, untested on this machine:**
  - CTL|GRP|BEACON leaves the router link intact under traffic. The MTL issue reports no ping loss on Ma fw 83. nekodrop's 7740 report used the hr radio fw 100, and its concurrency is not described.
  - Unicast data from the iPhone reaches us without the BSSID (Bz) or needs 0x1000 (Ma).
  - fw 92 accepts `ibss_bssid_addr` on a RATES_INFO modify.

## Rollback

- `zsh install.sh v5 audit 0x787`: nekorx off. The kext is then wifiperf4 behaviour.
- `zsh rollback.sh installed-backup-<ts>`: puts back the kext saved by `v5 kext` (wifiperf4).
- `zsh rollback.sh config <ts>`: restores the config.

---

# wifi-perf-20261216 v4 (wifiperf4): Sidecar / Universal Control back without Ethernet ("demandwin")

**Nothing is installed.** Installed today: wifiperf3 ce89b70a with `itlaudit=0x387` and `itlawdlcfg=0x3e33dffffff`.

## Regression

Sidecar and Universal Control stopped working after v2 `ethwin` (0x100).

## Cause

The cause is proven from the source and the live state. The user's own attempt has not been captured yet: run `capture-continuity.sh`.

- With 0x100, the AWDL listener windows (and ROC) open only while Ethernet has link. Without Ethernet they never open. Live readout: `parked (itlaudit 0x100: no wired link)` for the whole boot, `windows 0`, `listener air 0 ms`.
- Sidecar and Universal Control (rapportd, `_companion-link`) resolve and connect over awdl0, as AirDrop does (v2 finding: `D2DAWDLTransport`, queries `via awdl0`). With no windows, no answer from the iPad or other Mac is ever heard.
- The demand signals the driver already has can't see this, because they are counted only when a frame reaches the firmware:
  - awdl34/39 session activity;
  - our `_airdrop` / `_companion-link` mDNS;
  - unicast to a peer.

  While parked, macOS's awdl0 frames wait in the driver queue and are never parsed. Live: `session2: weak 0 strong 0`, `activity: _airdrop mDNS sent 0`. It is a chicken-and-egg problem.
- Parked, macOS sends almost nothing on awdl0: **65 frames in 66 min** (`netstat -I awdl0`, and `ItlwmAWDLTxAccepted 65`). So a frame from macOS on awdl0 is a reliable "AWDL wanted" signal, with almost no idle noise.

## Fix: itlaudit bit 0x400 "demandwin" (kext wifiperf4, works together with 0x100)

0x400 is off by default. Without it, the kext behaves exactly like wifiperf3.

Without a wired link, the windows (the full stage-70 schedule) are open while macOS is using AWDL, and for **120 s** after the last sign of it. The signs are:

1. any frame macOS hands to awdl0 (`ItlAWDLInterface::acceptTransmit`): mDNS browse/resolve, connection setup, data;
2. any `APPLE80211_IOC_AWDL_PEER_TRAFFIC_REGISTRATION` (IO80211 registers a service's traffic with a peer);
3. the existing AWDL session activity (awdl34/39), which counts while windows are open.

What happens:
- An idle Mac: macOS AWDL is off, or nothing is queued on awdl0. The windows stay parked and Wi-Fi runs at full speed (as v2/v3).
- With Ethernet: windows are always open (as v2).
- While Sidecar, Universal Control or AirDrop is in use, the windows stay open. Wi-Fi then has the stage-70 airtime cost: about 290 instead of about 330 Mbps.
- About 2 min after the session ends and the peers go quiet, the windows park again.

Known limit: if an Apple device nearby keeps sending something over AWDL to this Mac all the time (for example Universal Control left linked), the windows stay open for as long as that continues. That is by design: Continuity is in use. Check the readout.

Readout, in `ITLAudit`: `demandwin 1: awdl0 frames N, peer traffic registrations N, periods N, open ticks N, now 0|1`.
- `ITLAWDLFixDfs2` shows the window state.
- Kernel log line: `wifi-perf: AWDL demand on/off`.

Kext:
- `v4/ForbiddenItlwm.kext`, sha256 `6e9791064a46439edb287151d1ba59ee5f7937d46b670e337243b3002c261c25`, marker `forbidden-0.7.0-beta.4-wifiperf4`.
- Source: `~/hackintosh/src/wifi-perf4-demand`, which is wifiperf3 plus `wifiperf4-on-wifiperf3.patch` (ItlIwx.cpp, AirportItlwmV2.cpp, build marker).
- Reproducibility:
  - Two builds, same sha (`logs/v4b1.log`, `logs/v4b2.log`), 3 warnings as before, and imports identical to wifiperf2/3.
  - The wifiperf3 tree was rebuilt from wifiperf2 plus its patch, and reproduced ce89b70a.

## Install (the user; one change per boot)

```
cd ~/hackintosh/usb/wifi-perf-20261216
zsh install.sh v4 status
zsh install.sh v4 kext        # 6e979106 into OC + OCXE; same behaviour as now until 0x400
# reboot
zsh install.sh audit 0x787    # 0x387 + demandwin
# reboot
```

- Boot-args: same length.
- Offline test on a scratch copy of the live EFIs: `v4 kext` and `audit 0x787`. ocvalidate: "No issues found".

## Test

Ethernet **unplugged** unless stated. For each test, start `zsh capture-continuity.sh <label>` first, and try the feature within 90 s.

1. **Idle speed.**
   - Wait for `demandwin ... now 0`, and for `ITLAWDLFixDfs2` to read `parked (itlaudit 0x100: no wired link)`.
   - Run `networkQuality -I en1 -s` 3 times. Expect wifiperf3 speed.
2. **Sidecar** (`sidecar`): Control Center > Display > the iPad.
   - Pass: the iPad shows the desktop within about 10 s.
   - `summary.txt` shows the windows open (`window ...` state) and `periods >= 1`.
3. **Universal Control** (`uc`), with the iPad or another Mac: push the pointer over the screen edge.
   - Pass: the pointer appears there, and typing works.
4. **AirDrop** (`airdrop`), both ways with the iPhone: without Ethernet, then again with Ethernet plugged.
5. **Back to idle.** Stop everything and wait 3 min.
   - `now 0` and the windows parked again.
   - `networkQuality` is back at full speed. If not, note the awdl0 opkts growth in `capture-continuity.sh` output.
6. If 2 or 3 fail while the windows show open: send the `logs/cont-*` folders. Then run `zsh install.sh audit 0x287` (roam, no ethwin: windows always on, the stage-70 baseline) for one boot, and retry, to split "windows" from other causes.

## Rollback

- `zsh install.sh audit 0x387` keeps wifiperf4 and turns demandwin off (this is wifiperf3).
- `zsh install.sh audit 0x287` turns off parking entirely (windows always, as before v2).
- `zsh rollback.sh installed-backup-<ts>` restores the kext saved by `install.sh v4 kext`.

---

# wifi-perf-20261216 v3 (wifiperf3): mesh roaming, plus a Wi-Fi security compatibility table

**Nothing is installed.** Installed today: wifiperf2 f0f6e3c3 with `itlaudit=0x187`.

## Problem

The mesh SSID has several nodes. This boot's WCL logs show four BSSes of the network:

- node A: 5 GHz ch 153/80 MHz.
- node A: 2.4 GHz ch 13.
- other nodes: 2.4 GHz ch 8 / ch 2, and 5 GHz ch 149.

Security is WPA/WPA2-Personal mixed (AKM 2 = PSK, no PMF, no FT).

When the user moves to the room of another node, the Mac stays on the old node, or it cannot connect.

## Root cause

### 1. No roaming while connected (proven from logs and source)

On Tahoe, IO80211 WCL expects the firmware to roam. Apple's Broadcom firmware has a roam engine. Every boot, WCL tries to set it up, and our driver refuses each call with `0xe00002c7` (unsupported):

- `Fail to Set cmd=<APPLE80211_IOC_WCL_ROAM_PROFILE_CONFIG, 430>`
- `Fail to Set cmd=<APPLE80211_IOC_WCL_SET_ROAM_LOCK, 428>`
- `Fail to Set cmd=<APPLE80211_IOC_WCL_CONFIG_BGSCAN, 476>`
- `WiFiRoam : Failed applying roaming profile`

This happened 48 times in 3 days. airportd computes a "MULTI-AP" roam profile (trigger -70/-75/-80 dBm), but nothing uses it.

WCL's own host roam scan is skipped too: `startRoamScan ... SKIPPING RoamScan; Env:11 isDualBand:1 isOnHighBand:1`.

The driver's own net80211 roaming (OpenBSD bgscan) is switched off by the WCL join itself:
- `startWCLJoin` always sets `IEEE80211_F_DESBSSID` (WCL.cpp).
- `ieee80211_input.c` starts the RSSI-triggered background scan only when `DESBSSID` is clear.
- `ieee80211_match_bss` rejects every other BSSID (`ASSOCFAIL_BSSID`).

So nothing ever moves the Mac. It stays on node A until the link is fully dead:
1. beacon loss, then probe, then RUN to SCAN.
2. The link goes down.
3. WCL leaves ("link down indication") and airportd auto-joins again.

At the edge of a node, beacons still get through at -80 to -88 dBm. The link then is "up" but nearly unusable, and it never drops.

### 2. A stale join candidate uses up the whole join (proven from source; WCL limit seen in logs)

WCL's join manager sends one candidate BSS at a time (`TRY_NEXT_CANDIDATE`). It gives the whole list `joinMaxTimeout=<35000>` ms.

Our driver pins each candidate's BSSID. net80211 never reports a pinned BSS that is not heard, or that does not answer: it keeps scanning. Only the 30 s `joinTimer` ends the attempt. So one out-of-range node first in the list (a cached entry) uses 30 of the 35 s, and the join fails.

airportd then marks the network `Already failed to auto-join known network profile`, and it stops trying. This matches "cannot connect to the other node".

### Seen but not addressed here

Each boot, the first join fails during a firmware restart, and WCL's next candidate is refused with `0xe00002d5` (busy), because the interface is not running yet. See 16:12, 17:03 and 17:47: `unable to set assoc request to driver rVal[-536870187]`. The join succeeds 7-11 s later. This is a firmware-restart issue (`ITLFwRestarts`), not roaming.

### Ruled out (evidence)

| Candidate | Verdict |
|---|---|
| DFS / `itlwm_cc=VN` hides node B | No. Nodes are on ch 153/149 (non-DFS) and on 2.4 GHz ch 13/8/2. WCL: `sanitizeScanData ... 0 unsupported channels removed`. |
| 802.11r FT / PMF required on another node | No. All BSSes of the SSID advertise `akm=...:0x4` (PSK), and `mfp=no`. |
| PMKSA reuse across BSSIDs | No. PSK path; `clearWCLPMKSA()` runs on every join. |
| AWDL windows block the scans | No. With ethwin and no Ethernet they are parked (`AWDL windows parked ... 14119 ticks`). With Ethernet in use, Wi-Fi is not the default route. |

## Fix: `itlaudit` bit 0x200 "roam" (kext wifiperf3)

The fix is off by default. Without 0x200 the driver behaves exactly like wifiperf2.

1. **Roam scan with the pin.**
   - While joined, net80211's RSSI-triggered background scan runs even though macOS pinned the BSSID.
   - The scan starts when the node falls below about -73 dBm (5 GHz) or about -66 dBm (2.4 GHz). This is OpenBSD's `ieee80211_node_checkrssi`, with `ic_max_rssi`.
   - During that scan only, every BSS of the same SSID and security competes.
2. **Leave for a clearly stronger node.**
   - Condition: another BSS of the network is at least **8 dB** stronger than the live RSSI of the current one.
   - The driver then:
     1. sends a deauth (reason 3) to the old node;
     2. clears `ic_wcl_join_requested`, so net80211 does not rejoin the old node by itself;
     3. goes to SCAN.
   - The link goes down. WCL leaves and removes the old BSS from its beacon cache, as at beacon loss. airportd/WCL then rejoin the strongest candidate from a fresh scan.
   - A native in-driver switch was not used. WCL tears down any link-down within milliseconds ("link down indication"), and the roam event layout of Apple's firmware is not known.
   - A failed check backs off to at most 10.5 s between scans (OpenBSD backs off up to 180 s).
3. **Fail fast per candidate.**
   - The join timer is 10 s until association, then back to 30 s for the 4-way handshake or 802.1X.
   - A stale candidate now costs 10 s, which leaves WCL time for the next one.

Expected cost:
- One reconnect of about 2-4 s when the Mac changes node. This is the same as a beacon-loss rejoin; there is no FT.
- Background scans only while the link is weak.

Readout, in `ITLAudit`: `roam 1: roam scans N, leaves for a stronger node M (last: RSSI a -> b dB, ch x -> y)`.
- RSSI is in dB above -100 dBm, as `ni_rssi` stores it.
- The log carries no MAC.

Kext:
- `v3/ForbiddenItlwm.kext`, sha256 `ce89b70a71a834724a127a359d93afcec46443c03a0f69e1a2ef5a798540e39a`, marker `forbidden-0.7.0-beta.4-wifiperf3`.
- Built from `~/hackintosh/src/wifi-perf3-roam`, a copy of the wifiperf2 tree.
- Reproducibility:
  - The unmodified copy rebuilt to f0f6e3c3.
  - The patched tree built to ce89b70a twice (`logs/v3b1.log`, `logs/v3b2.log`).
  - Warnings: 3, as before.
  - Imports (`nm -u`): identical to wifiperf2.
- Patch: `wifiperf3-on-wifiperf2.patch`. It touches 5 sources: `ieee80211_var.h`, `ieee80211_input.c`, `ieee80211_node.c`, `ItlIwx.cpp`, `WCL.cpp`, plus the build marker.

## Proven vs speculative

- **Proven:**
  - WCL roam calls are refused, and no roam ever happens (logs).
  - The BSSID pin disables bgscan and the match of other nodes (source).
  - WCL gives the whole candidate list 35 s; our per-candidate timer is 30 s (log plus source).
- **Not yet observed:** there is no walk-test capture yet. The logs since 12-14 show no disconnect caused by moving; every drop was a firmware restart or sleep.
- **Speculative:**
  - The rejoin time after a roam leave. In the 20:08 drop it took 31 s, but that drop included a firmware reset.
  - Whether airportd always picks node B first. Its candidate list is sorted by its own scan, and the old BSS is removed from its cache at link-down.

## Install (the user; one change per boot)

```
cd ~/hackintosh/usb/wifi-perf-20261216
zsh install.sh v3 status
zsh install.sh v3 kext        # wifiperf3 ce89b70a into OC + OCXE; behaves as wifiperf2 until 0x200
# reboot, check: ITLAudit says "roam 0", Wi-Fi/AirDrop as before
zsh install.sh audit 0x387    # 0x187 + roam
# reboot
```

- Boot-args grow by 0 bytes (OC 612, OCXE 698).
- Tested offline on a scratch copy of the live EFIs: `v3 status`, `v3 kext`, `audit 0x387`. ocvalidate: "No issues found".

## Test (walk test + reconnect timing)

1. Next to node A, run `zsh capture-roam.sh walk1`.
2. Walk at normal speed to the room of node B. Stay there 60 s, using the network (for example a video), then press Ctrl-C.
3. Pass:
   - `summary.txt` shows `leaves for a stronger node >= 1`.
   - The `channel` column changes (for example 153 to 149, or to 2.4 GHz).
   - The run of `state 0` / `ping -` rows around the change is 5 s or less.
   - Afterwards the network is still auto-joined. There is no `Already failed to auto-join` in `airportd.txt`.
4. Walk back to node A and repeat (`walk2`). There must be no ping-pong while standing still.
5. With 0x187 (before switching to 0x387), the same walk gives the baseline. Expected: the same channel all the way, and long `ping -` gaps or a total drop.

Send the `logs/roam-*` folders. They are redacted: BSSIDs are hashed, SSIDs replaced.

## Rollback

- `zsh install.sh audit 0x187` keeps wifiperf3 and turns roam off. This is identical to wifiperf2.
- `zsh rollback.sh installed-backup-<ts>` restores the wifiperf2 kext saved by `install.sh v3 kext`.
- `zsh rollback.sh config <ts>` restores the boot-args step.

## Wi-Fi security compatibility (Tahoe WCL path, from source; no networks of these types were available to test)

| Network | Works today? | Why / code path | Notes |
|---|---|---|---|
| Open (no security) | Yes | `classifyLegacyAuth`: Open | |
| Open + captive portal | Yes, by design | Captive Network Assistant is macOS userland. It needs only link + DHCP. | Not a driver feature. |
| OWE / "Enhanced Open", OWE-only | **No** | No OWE AKM (18) in `classifyLegacyAuth` or net80211. A join is `Invalid`, so `kIOReturnUnsupported`. | Needs a host DH (group 19) exchange in the assoc request/response, plus the PMK. Not done (crypto work, untestable here). |
| OWE transition mode | Yes, as open | The open BSS of the pair is joined as Open. | |
| WEP | Yes | `ieee80211_ioctl_setnwkeys` | |
| WPA/WPA2-Personal (PSK, TKIP/CCMP) | Yes | net80211 4-way handshake with `ic_psk` | The mesh SSID today. |
| WPA2-PSK-SHA256 (AKM 6) | Yes | `APPLE80211_AUTHTYPE_SHA256_PSK` | |
| WPA2 with PMF required (MFPR) | **Only with `-itlwmwpa3`** | `IEEE80211_C_MFP` (software BIP) is set only when `-itlwmwpa3` is in boot-args. It is not set today. | Use `-itlwmwpa3`. No new code needed. |
| WPA3-Personal SAE, H2E (hash-to-element) | **Only with `-itlwmwpa3`** | Host SAE in `ieee80211_sae.c`: P-256 PT/PWE, commit/confirm. PMF on. | Off by default (not in boot-args). Experimental upstream code, not tested on this machine. |
| WPA3-Personal SAE, hunting-and-pecking only | **No** | Only H2E is implemented. Scan results of H&P-only transition networks are rewritten to WPA2 (`selectWPA2TransitionMode`), so they join as WPA2-PSK. | Many 2.4/5 GHz routers default to H&P. SAE-only H&P networks fail. |
| WPA2/WPA3 transition (PSK + SAE) | Yes (as WPA2) | Joins with PSK. Joins with SAE only if `-itlwmwpa3` is set and the AP sends H2E. | |
| WPA2-Enterprise (PEAP-MSCHAPv2, EAP-TTLS, EAP-TLS) | Yes (path present) | `ic_wcl_enterprise`: link-up is sent at association so eapolclient runs. EAPOL goes up through the data path (`ieee80211_input.c`). The PMK/MSK from `installWCLKey`, or the join key, goes to `ieee80211_pmksa_add`. net80211 then runs the 4-way handshake. | No OKC or PMK caching across BSSIDs: `clearWCLPMKSA()` runs on every join, so each node change is a full EAP (1-3 s). That is correct, only slower. |
| WPA2-Enterprise SHA256 (AKM 5) | Yes | `APPLE80211_AUTHTYPE_SHA256_8021X` | |
| WPA3-Enterprise (AKM 5 + PMF required) | **Only with `-itlwmwpa3`** | Needs MFP, as above. | |
| WPA3-Enterprise 192-bit (Suite B, AKM 12/13, GCMP-256) | **No** | Only CCMP/TKIP; no GCMP-256 and no SHA384 KDF. | Not feasible without new crypto and firmware cipher work. |
| FT (802.11r) networks | Yes, if they also offer non-FT AKMs | We don't advertise FT, so we join via PSK/802.1X. FT-only networks (rare) fail. | |

Not implemented in this build, by choice:
- SAE hunting-and-pecking, OWE, and Suite B are each new key-exchange or crypto code.
- None of them can be verified here without such networks.
- None of them is needed for the mesh. Each is a separate, larger task.

The one cheap win already exists:
- To test WPA3 (H2E) or PMF-required networks, add `-itlwmwpa3` (one boot, then remove it if anything breaks).
- Its effect on the mesh: none. The mesh is WPA/WPA2 mixed, with no PMF.

Test plan for those networks:
- Join each type once from the Wi-Fi menu.
- Pass: IP address assigned, and `networkQuality -I en1 -s` runs.
- Enterprise: also check that `eapolclient` reports "Authenticated" (`log show --predicate 'process == "eapolclient"' --last 5m`).
- Captive portal: the CNA window opens.

---

# wifi-perf-20261216 v2: AirDrop over Ethernet back, full Wi-Fi speed without Ethernet

## Hardware result of v1 (12-16 20:3x)

| Setting | Wi-Fi speed | AirDrop over Ethernet |
|---|---|---|
| bit 35 `nowin` (awdl49 kext) | perfect | broken |
| bit 42 `idlepark` + wifiperf1 + `itlaudit=0x87` | perfect | broken |
| stage 70 (full windows, earlier) | ~290 | worked |

0x80 is working: `router A-MSDU subframes 63447 max idx 4`, so the router sends 5-subframe A-MSDUs.

## Root cause (proven from the 20:34:59 attempt, Ethernet plugged)

The sharingd connection to the phone is `app_svc com.apple.sharingd.AirDrop` ("use awdl"):
- Its parent path was en0.
- The child failed at `resolver:dns_stall` and then `DNS Error: Refused` after 16 s. This happened twice, then `Ask failed Code=7`.

The phone's AirDrop application service resolves **over awdl0 only**:
- mDNSResponder: `xD2DMapToTransportType: returning D2DAWDLTransport for interface index 0x8`.
- The queries were sent `via awdl0/8`.

So AirDrop needs the real listener windows: our queries go out, and the phone's AWDL group answers come in. awdl0 being "up" is not enough. With no windows (nowin), or only 1 s in 8 s (idlepark), the resolve never completes. Ethernet carries only the parent path.

Is 0x80 or wifiperf1 the cause? No:
- The nowin boot broke AirDrop with the old awdl49 kext and no 0x80.
- 0x80 only changes the frame size we advertise to the router. It does not touch awdl0.
- To rule it out on hardware anyway: test v2 with 0x187 first. If AirDrop fails, run `zsh install.sh audit 0x107` (ethwin without A-MSDU) for one boot.

## Fix: itlaudit 0x100 "ethwin" (kext wifiperf2)

The stage-70 windows (fixdfs2 + ROC) open only while a wired Ethernet link is active. Without a wired link they are parked, the same way `nowin` parks them.

How it works:
- The wired link is checked every 2 s on the systq task thread.
- "Active" means any `IOEthernetController` that is not Wi-Fi (`IO80211Controller`/`AirportItlwm` are excluded) with `IOLinkStatus & 3 == 3`. Here that is RTL8111: `IOLinkStatus 1` unplugged, `3` with link.
- A window that is already open finishes normally; only new windows are skipped.
- The parking path is the same one as "parked (macOS has AWDL off)", which ran more than 1000 times per boot already.

Why this split:
- AirDrop here works only with Ethernet, so the windows are useless without it.
- With Ethernet plugged, the default route is en0, so the Wi-Fi airtime cost doesn't matter.

Kext:
- `ForbiddenItlwm.kext`, sha256 `f0f6e3c30c5ed5688fd4ad0035b6a46a1c5af82134d8d69911d62972eec7518e`, marker `forbidden-0.7.0-beta.4-wifiperf2`.
- Built on wifiperf1. Two builds gave the same sha (`logs/v2b1.log`, `logs/v2b2.log`). Warnings: 3, as before.
- Patches: `wifiperf2-on-wifiperf1.patch` (the delta) and `wifiperf2.patch` (vs itlaudit1).
- New imports, 4, all standard KPI symbols, checked present in `/System/Library/Kernels/kernel`:
  - `IOService::serviceMatching`
  - `IOService::getMatchingServices`
  - `IOService::metaClass`
  - `OSMetaClassBase::metaCast(const char*)`
- Without 0x100 it behaves exactly like wifiperf1 (v1 is kept in `v1/`, sha 4a6aa501).

Readout: `ITLAudit` now also shows:
- `ethwin 1`
- `wired link 0|1 (checks, changes)`
- `AWDL windows parked for no wired link N ticks`

`ITLAWDLFixDfs2` reads `parked (itlaudit 0x100: no wired link)` while parked. The kernel log line is `wifi-perf: wired link up/down`.

## Install v2 (the user; from the current state: wifiperf1 + idlepark + 0x87)

```
cd ~/hackintosh/usb/wifi-perf-20261216
zsh install.sh status
zsh install.sh kext      # wifiperf2 f0f6e3c3 into OC + OCXE (same behaviour as now until ethwin)
zsh install.sh ethwin    # itlawdlcfg 0x7e33dffffff -> 0x3e33dffffff, itlaudit=0x87 -> itlaudit=0x187
```

- Boot-args byte counts today: OC 611 to 612, OCXE 667 to 668 (+1 byte; limit 1015).
- One reboot for both steps is acceptable: the kext alone changes nothing without 0x100.
- Steps for the coordinator by hand:
  1. Copy the kext and check the sha starts `f0f6e3c3`.
  2. In boot-args, replace `itlawdlcfg=0x7e33dffffff` with `itlawdlcfg=0x3e33dffffff`.
  3. Replace `itlaudit=0x87` with `itlaudit=0x187`.
  4. Run ocvalidate on both profiles.
- Tested offline on a scratch copy of the live EFIs: status, kext, ethwin, rollback. ocvalidate said "No issues found".

## Test v2

1. **Ethernet unplugged.**
   - `ITLAudit` shows `ethwin 1`, `wired link 0`, and the parked ticks rising.
   - `ITLInfraAirtime` shows `listener windows 0 ms/s, roc 0 ms/s`.
   - `networkQuality -I en1 -s` three times: speed as with nowin.
2. **Plug Ethernet in and wait 5 s.**
   - `wired link 1 (changes 1)`.
   - `ITLInfraAirtime` listener windows about 150-250 ms/s.
   - Then run `zsh capture-airdrop.sh eth-on`, and during its 90 s send a file both ways with the iPhone.
   - Pass: `summary.txt` shows no `DNS Error: Refused`, and a transfer finishes.
3. **Unplug Ethernet again.** Windows park within 2 s, and Wi-Fi speed is back.
4. If step 2 fails:
   - Run `zsh install.sh audit 0x107` (drops A-MSDU), reboot, and repeat step 2. If it now works, 0x80 matters.
   - Otherwise run `zsh install.sh awdlwin on; zsh install.sh audit 0x7` (stage 70 exactly, as before today) and send the capture folders.

## Rollback v2

- `zsh install.sh audit 0x87` keeps wifiperf2 and turns ethwin off (parking off: full windows at all times; set `awdlwin idlepark|nowin` for the v1 states).
- `zsh rollback.sh installed-backup-<ts>` restores the kext saved by `install.sh kext`.
- `installed-backup-20261216-203058` holds the awdl49 kext from before v1.
- `zsh rollback.sh config <ts>` restores the boot-args step.

---

# v1: Wi-Fi throughput (AX211, 5 GHz VHT80 router, 802.11ac only)

Problem: about 290 Mbps on the Mac and about 350 Mbps on an iPhone 15 Pro Max, at the same spot on the same network.

**Nothing is installed.** The installed driver is still awdl49 9d6d4918 with stage-70 boot-args.

## Ranked levers

| # | Change | Kind | Evidence | Expected gain | Risk |
|---|---|---|---|---|---|
| 1 | **Stop the AWDL listener windows/ROC**: `itlawdlcfg=0x3eb3dffffff` (adds bit 35 `-itlfixdfs2nowin`) | boot-arg only, works with the installed kext | Listener windows take **17.3 %** of the time (`listener air 263357 ms in 1521 s`). Station frames inside windows: 8.7 % of all (216619 of 2473689). That is a station rate of 0.46x inside windows. Before the ROC went off for the boot, ROC took the radio fully off-channel: 147.5 s of ~950 s, **15.5 %**. In stage 70 (nopromisc) the listener hears no AirDrop anyway (HP-NOTES 12-16 02:0x), so the windows give nothing. | **About +10 %** on down and up (1/(0.827+0.173x0.46)). With ROC running (every boot until the first ROC fault), probably 15-18 %. Shorter latency spikes under load (64 TU = 65 ms gaps every ~320 ms). It also removes the ROC firmware assert (0x71) seen this boot at 968 s. | Low. This is the same code path as "parked (macOS has AWDL off)", which already ran 1065 times this boot. awdl0 and the AW-start emulation stay. |
| 1b | Fallback for 1: `itlawdlcfg=0x7e33dffffff` (bit 42 `-itlawdlidlepark`) | boot-arg | The windows run 1 s in every 8 s | About 85 % of the gain of 1 | Low |
| 2 | **A-MSDU 11454 / HT 7935** (`itlaudit=0x87` with kext wifiperf1) | kext 4a6aa501 + boot-arg, opt-in | We advertise VHT Max MPDU **3895** and HT Max A-MSDU 3839. Linux iwlwifi advertises **11454** and **7935** by default on multi-queue RX devices (the AX211 is one) ([iwl-nvm-parse.c `iwl_init_vht_hw_capab`](https://github.com/torvalds/linux/blob/master/drivers/net/wireless/intel/iwlwifi/iwl-nvm-parse.c), [iwl-nvm-utils.c `iwl_init_ht_hw_capab`](https://github.com/torvalds/linux/blob/master/drivers/net/wireless/intel/iwlwifi/iwl-nvm-utils.c)). The hardware splits A-MSDUs into one 4 KB RX buffer per subframe, and our RX path already handles that (`IWX_RX_MPDU_MFLG2_AMSDU`: QoS A-MSDU bit cleared, same PN/SN allowed). The VHT Block Ack window is 64 MPDUs, so the AP fits about 0.9 ms of data per A-MPDU at 866 Mbps with 1 MSDU per MPDU. With 7 MSDUs per MPDU it fits up to about 5 ms. | **0 to ~+6 %** downlink. It depends on whether the router packs A-MSDUs: the new `ITLAudit` counter shows it. | Low to medium: new receive sizes from the router. The kill switch is `itlaudit=0x7`. |
| - | HE / 802.11ax | n/a | The router is 802.11ac only (user) | 0 | - |
| - | VHT beamformee, LDPC, SGI, STBC | already right | `ic_vhtcaps`: SU+MU beamformee, BF STS 3, RX LDPC, SGI80, RX STBC 1, TX STBC, A-MPDU 1 MB. This is bit-identical to Linux except the Max MPDU above. TLC flags 0x2 (LDPC), sgi 0x7. | 0 | - |
| - | MCS 8 vs 9 | firmware rate control | TX samples reach VHT MCS 9 2SS SGI 866 Mbps. `Transmit Rate` moves between 433 and 866 with load and RSSI. Retries are 25 % (15907/64317), partly from the off-channel windows. TLC is firmware-owned. | Indirect, via 1 | - |
| - | BA window 64 to 256 | n/a | 256 exists only for HE. VHT is 64. | 0 | - |
| - | TX A-MSDU (uplink), RSS multi-queue, interrupt moderation | not done | Uplink is already 286 Mbps. kernel_task is 36 % of one core at 265 Mbps down, so the CPU is not the limit. | Small | Large change |
| - | Power save 0x08, PCIe L1 0x20 | leave **off** | Both trade throughput and latency for power | Negative | - |
| - | RX trim 0x04 | already in itlaudit1 / wifiperf1 default | VT-d bounce copy of used bytes only | Small CPU | - |

## Baseline (this boot, 12-16 20:09-20:13)

Conditions:
- Ethernet inactive, default route en1.
- RustDesk was running during the tests. It was using some bandwidth.
- The ROC was already off for the boot: firmware assert id 0x71 at 968 s, "firmware fault while ROC was in use".
- The windows still ran in no-session-protection mode, where the firmware shares the air between the two links.

| Test | Down | Up | Responsiveness |
|---|---|---|---|
| `networkQuality -I en1 -v` (parallel) | 190.4 | 246.5 | 269 RPM (223 ms) |
| `networkQuality -I en1 -s` (sequential) | 325.4 | 286.5 | down 445 RPM (135 ms), up 659 RPM (91 ms) |
| `networkQuality -I en1 -u -s` (down only) | 265.7 | - | 391 RPM (153 ms) |

- Idle latency: 35 ms.
- PHY: 802.11ac, ch 153 / 80 MHz, WPA/WPA2.
- TX rate 433-866 Mbps, MCS 7-9, 2SS.
- Down varies 266-325 Mbps between runs, so compare medians of 3 runs.

Files are in `baseline/`:
- `before.txt` / `after.txt`: redacted ITL* properties.
- `nq-*.txt`.
- `phy-before.txt`.
- `top-during-down.txt`.

## Kext wifiperf1

- Binary: `ForbiddenItlwm.kext`, sha256 `4a6aa5015acd7208f5f84f8b60cd2a1d9aaf17281a25dbe62d4797569d3315e9`.
- Base: itlaudit1 7cad698e (`~/hackintosh/src/itlwm-audit-20261216`). Source: `~/hackintosh/src/wifi-perf-20261216`.
- Reproducibility gate: the unmodified copy rebuilt to **7cad698e** from the new path (`logs/b0-repro.log`).
- The patched build ran twice (b1, b2) and both gave 4a6aa501.
- `nm -u` is identical to 7cad698e. Warnings: 3, as before. Info.plist is unchanged (CFBundleVersion 0.7.0, the same convention as the awdl builds).
- Build: `python3 tools/build.py --target tahoe --out <dir>`. Marker `forbidden-0.7.0-beta.4-wifiperf1`.
- Patch: `wifiperf1.patch`, against itlaudit1. `itlaudit1-base.patch` is the earlier layer, against awdl49.
- `itlaudit` bits are unchanged from itlaudit1. **The default is still 0x7**, so with no boot-arg the binary behaves exactly like itlaudit1, apart from the new counter.
- New bit **0x80 amsdurx** (opt-in): VHT Max MPDU 11454 and HT A-MSDU 7935.
- New readout: `ITLAudit` now shows `amsdurx N; router A-MSDU subframes <n> max idx <i>`.
  - Counted with or without 0x80, so the boot on 0x7 already shows whether the router sends A-MSDUs.
  - `max idx >= 2` (3 or more subframes) only happens with 0x80. That proves the larger size is in use.

## Install (the user; one change per boot; Ethernet unplugged for every test)

```
cd ~/hackintosh/usb/wifi-perf-20261216
zsh install.sh status
# Optional, no reboot: quick look at the AWDL cost
#   sudo ifconfig awdl0 down ; networkQuality -I en1 -s ; sudo ifconfig awdl0 up
#   (works only if macOS then disables AWDL sync: ITLAWDLFixDfs2 must read "parked (macOS has AWDL off)" and
#    ITLInfraAirtime "listener windows 0 ms/s"; airportd may bring awdl0 back by itself)
# Boot 1: AWDL windows off (boot-args only, installed kext unchanged)
zsh install.sh awdlwin nowin       # itlawdlcfg 0x3e33dffffff -> 0x3eb3dffffff ; OC 597 / OCXE 632 bytes (unchanged)
# Boot 2: kext wifiperf1 (defaults 0x7 = itlaudit1 behaviour + counter)
zsh install.sh kext
# Boot 3: A-MSDU 11454
zsh install.sh audit 0x87          # + "itlaudit=0x87" = +14 bytes -> OC 611 / OCXE 646 (limit 1015)
```

For the coordinator, the same steps done by hand:
1. Copy `ForbiddenItlwm.kext` into `/Volumes/OCBOOT/EFI/{OC,OCXE}/Kexts/`.
2. Check the sha: `4a6aa501`.
3. Run ocvalidate.
4. Boot-args change, exact: replace `itlawdlcfg=0x3e33dffffff` with `itlawdlcfg=0x3eb3dffffff`. The length stays the same.
5. Later, append ` itlaudit=0x87` (14 bytes).
6. Today OC = 597 bytes and OCXE = 632 bytes. Live `kern.bootargs` is 633 including the newline.

Notes:
- `install.sh` refuses to write anything unless `itlawdlcfg` is one of the three stage-70 values.
- Each write backs up config.plist to `~/hackintosh/backups/config-{OC,OCXE}-wifiperf-<step>-<ts>.plist` and runs ocvalidate.
- The whole sequence was tested offline on a scratch copy of both EFIs: status, awdlwin nowin/idlepark/on, kext, audit 0x87, audit -, then rollback of the kext and the config. ocvalidate said "No issues found" every time.

## Test plan (same spot, Ethernet unplugged, RustDesk idle or closed, after 2 min of uptime idle)

```
for i in 1 2 3; do networkQuality -I en1 -s | grep -E 'capacity|Responsiveness'; done
system_profiler SPAirPortDataType | grep -E 'PHY Mode|Channel|Transmit Rate|MCS'
ioreg -l -w0 -d1 | grep -E '"(ITLInfraAirtime|ITLAWDLFixDfs2|ITLFwCrashRecords|ITLAudit)"' | cut -c1-500
ioreg -l -w0 -d1 | grep -o '"ITLInfraPerf" = "[^"]*' | grep -o 'tx to router[^;]*'
```

Pass criteria:
- Boot 1:
  - `ITLAWDLFixDfs2` reads `parked (-itlfixdfs2nowin: no windows)`.
  - `ITLInfraAirtime` reads `listener windows 0 ms/s, roc 0 ms/s`.
  - `ITLFwCrashRecords count 0`.
  - Median down at or above the baseline 266-325 Mbps; target ~350.
  - Responsiveness RPM higher.
  - AirDrop over Ethernet still works (Finder AirDrop with the phone, Ethernet plugged).
  - If AirDrop over Ethernet breaks, run `zsh install.sh awdlwin idlepark`.
- Boot 2: same numbers as boot 1, and `ITLAudit` shows `itlaudit 0x7 (... amsdurx 0)`.
- Boot 3:
  - `amsdurx 1`.
  - `router A-MSDU subframes` rising.
  - `max idx` >= 2 means the router uses the larger A-MSDUs.
  - Down median vs boot 2.
  - `tx to router` failed stays at about 0.
  - If `max idx` stays <= 1, the router does not use larger A-MSDUs. Keep 0x87 or drop it; there is no difference.

## Rollback

- `zsh install.sh awdlwin on`: back to stage-70 windows.
- `zsh install.sh audit -`: removes itlaudit. `audit 0` = awdl49 behaviour with this kext.
- `zsh rollback.sh installed-backup-<ts>`: the previous kext in both profiles.
- `zsh rollback.sh awdl49`: the staged 9d6d4918.
- `zsh rollback.sh config <ts>`: restores a boot-args step from `~/hackintosh/backups`.

## Proven vs speculative

Proven:
- AWDL windows/ROC airtime share and the station's reduced frame rate inside them (driver counters above).
- The VHT/HT caps we send, and how they differ from Linux defaults (source).
- The build is reproducible and imports are unchanged.
- The installer and rollback work (offline).

Speculative:
- The exact Mbps gain of each step.
- Whether the router uses A-MSDU 11454.
- That `-itlfixdfs2nowin` leaves AirDrop over Ethernet unaffected. Reasoning: awdl0 and the IO80211 AWDL emulation stay, and the listener heard no AirDrop in stage 70 anyway. Not tested on hardware.
- 0x80 has not run on hardware.

# 12-17 19:3x: v5l = v5k + BA gap-timeout crash fix (installed OC + OCXE)
- Panic 12-17 19:24 (boot 16:38, ~24 min uptime, at auto-sleep entry): page fault CR2=0 in `ieee80211_input_ba_gap_timeout+0x57`
  (`cmpq $0,(%rdx,%rdi,8)`, rdx = ba->ba_buf = NULL, ba_gapwait != 0). `splnet()` is a no-op, so the RX path (workloop) can arm
  ba_gap_to after a DELBA/teardown on another thread freed ba_buf; the stale timer then dereferences NULL.
- Fix: the handler drops the timeout when ba_ni/ba_buf is NULL or the session is not AGREED; every ba_buf free clears ba_gapwait.
  Nothing else changed (AirDrop/GO path identical). Patch: `wifiperf5l-on-wifiperf5k.patch`. Source `~/hackintosh/src/wifi-perf5l-bagap`.
- `v5l/ForbiddenItlwm.kext` sha256 2a09842d83d52b5e…, marker `forbidden-0.7.0-beta.4-wifiperf5l`. Untouched v5k tree rebuilt to 5cb17a21 (toolchain reproducible);
  same 3 warnings; `nm -u` identical to v5k. Backup of v5k: `installed-backup-20261217-193041`. Rollback: copy that kext back into OC and OCXE.

# 12-17 20:1x: v5m = v5l + infra-feed pause while AWDL data flows (installed OC + OCXE)
- First-attempt AirDrop failure (iPhone -> Mac, 19:54): HELLO over awdl0 answered, ASK never arrived, connection died 11 s later.
  IO80211 uncached the iPhone "Due to Inactivity" 3 s after HELLO (monitorCachedPeerActivity; driver activity feed was working).
- Cause found in IO80211 (26.7.3 Boot KC, disassembled): IO80211AWDLPeerManager::currentInfraTrafficType marks Wi-Fi traffic real-time
  at >= 50 packets/check. Our -itlinfrastats feed (itlawdlcfg bit 0x1) reports ~69 unicast pkts/s of background traffic, so
  infraRT:Yes 241/250 samples and the schedule stays Infra Priority / InfraRealTimeNoCachedPeers (AWDL 22-34%).
- HasActAirDrop in monitorAWDLState = activeSockets() (Skywalk port bitmap on p2p IF) is log-only; not the cause.
- v5m: reportInfraTraffic skips the feed while any AWDL peer had DATA (not discovery) within 10 s. ITLInfraStats shows paused-for-awdl N.
  sha256 63a1c29f11341f30…, marker wifiperf5m, same 3 warnings, nm -u identical to v5l. Patch wifiperf5m-on-wifiperf5l.patch.
- Rollback: installed-backup copy (v5l 2a09842d) into OC and OCXE.

# 12-17 22:4x: v5n = v5m + Block Ack teardown on the RX gate (root fix of the 19:24 panic; v5l guard removed)
- Root cause: the RX interrupt source and every CTimeout run on the main work loop gate (_fWorkloop/_fCommandGate, the same
  objects the HAL was initialised with), but task threads (taskq_thread calls t_func ungated: iwx_ba_task, newstate) run the
  BA teardown: ieee80211_delba_request (recipient), ieee80211_node_leave_ht, ieee80211_addba_req_refuse. They freed ba_buf
  while RX used it / re-armed ba_gap_to -> NULL deref in ieee80211_input_ba_gap_timeout.
- Fix: ieee80211_gated(fn,arg) in timeout.c (inGate -> direct, else _fCommandGate->runAction); the three teardowns run
  through it. v5l's NULL/state guard in the gap timeout is removed (ba_gapwait resets kept).
- v5n/ForbiddenItlwm.kext sha256 7d947270a9588970..., same 3 warnings, nm -u = v5m. Backup of v5m: installed-backup-20261217-222539.
