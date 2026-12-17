# ForbiddenItlwm wifiperf (2026-12-15): awdl18 + 6 GHz series + router-link (5 GHz) performance work

NOT INSTALLED. Kext sha256 `b31cd6c53398ba3c7024ceaa38938197cf8198c6110dd1efd6a73806e32d2d9f` (tahoe, 17082832 bytes).
Two builds gave the same hash; `nm -u` and Info.plist are identical to awdl18 (version string unchanged at 0.7.0, as in
the whole awdl series: identify builds by sha). Same 3 pre-existing warnings in AirportItlwmV2.cpp.

**Without the new boot flags this kext behaves as awdl18** (64d51d64). Every new path checks its own flag; with none of them
set the only change is extra counters, which nothing reads.

Source: `~/hackintosh/src/ForbiddenItlwm-6g18` (copy of `ForbiddenItlwm-awdl5` = awdl18). The unmodified copy rebuilt
to exactly 64d51d64 first. Build: `python3 tools/build.py --target tahoe --out <dir>`.

## Measured before (details: `measurements/before-20261215.txt`)
- macOS showed 802.11ac, ch153, 80 MHz, **Transmit Rate 65, MCS 0**, RSSI -39 dBm.
- The link is not just slow, it barely works. Ethernet is the default route, so all Wi-Fi tests were bound to en1:
  - `networkQuality -I en1`: idle latency 4.37 s, about 0.03 Mbit/s.
  - Gateway ping over en1: 60-100 % loss, RTT 1.2-2.0 s.
  - A 25 MB curl over en1 got 1186 bytes in 30 s.
  - Over Ethernet: 311/271 Mbit/s.
- en1 Oerrs/Opkts: 5832/5849. More than 99 % of frames to the router failed at the retry limit (0x83 LONG / 0x82 SHORT,
  no ACK). Missed-beacon bursts.
- 0 firmware rate (TLC) notifications in 96 s of traffic.
- fixdfs2 windows: 2.06 per second, 14.0 % of airtime away from ch153. A firmware fault at 750 s turned ROC off.

## Findings: proven vs speculative
Proven from the code or the counters:
1. **"MCS 0 / 65 Mbit/s" is a reporting artefact, not a measured rate.** iwx_mld_run sets `ni_txmcs = 0`, and only a
   TLC_MNG_UPDATE_NOTIF raises it. None arrived in 96 s. macOS's 65 is the table value for MCS 0 (VHT 80 MHz, 2 streams,
   short GI); the tree's `getTxNSS()` is the configured NSS, not the one used.
2. **`awdl_tlc_rates` is not an infra rate bug.** It fails to compile because its fixture lacks stubs for the
   `-itlawdlfix5` code (awdlMldFix5, iwx_use_mld_api, awdlFix5Tlc, awdlMldFixPublish). It only exercises the AWDL peer
   branch (`awdlBaTlc`), which is set and cleared around a synchronous call and never touches station 0. Fixed in this
   tree: it passes.
3. **No A-MPDU uplink, no WMM on MLD firmware.** iwx_ampdu_tx_start refuses every TX Block Ack agreement on MLD firmware.
   net80211 therefore sends plain (non-QoS) data, and every router frame goes on the management-TID queue, although 8
   per-TID queues are allocated (`ItlwmMldDataQueues = 255`). Uplink is capped at single-MPDU rates.
   - It also churns: ADDBA request -> router accepts -> we refuse, every 1-4 s. The router sends DELBA reason 39 later.
4. **The AirDrop stage costs the router link at least 14 % of airtime** (fixdfs2 windows). In this boot the link was
   essentially dead (>99 % TX failures, missed beacons).
   - Which AirDrop piece breaks TX is not proven. Candidates: the windows (with ROC off after the fault, two links are
     active at once), or MAC 2 on the station's PHY (`itlawdlrx153mac=1`, stage 10+).
   - Stage 20 vs 16, and 21 vs 16, settle it in one boot each.
5. **HE on fw 92.** No bz-b0-gf-a0 firmware will ever have STA_HE_CTXT_CMD: MLD firmware carries HE in
   LINK_CONFIG/STA_CONFIG (Linux iwlmld). Newer bz firmware therefore can't "add HE support" for the old path.
   - HE needs the MLD path, which the 6 GHz patch has (6 GHz only) and `-itlmldhe` extends to all bands.
   - Whether your router on 153 is HE-capable could not be read: CoreWLAN hides the current BSS without location
     permission.
6. **-itllog costs little.** About 26 ring lines/s under load; kprintf runs without the flag too.
   - The heavy log volume is IO80211's own: 38.9k lines/10 min, mostly macOS's "AWDL SANITY FAILURE".
7. **Power save is not the cause.** Station PM is off (POWER_SAVE_ENA without POWER_MANAGEMENT_ENA); device PS is on, as
   in Linux.

Speculative (needs hardware): `-itlmldtxagg`, `-itlmldhe`, and whether the AirDrop flags are the cause (stages 20/21).

## Flags (each independent; default off)
| flag | what | status |
|---|---|---|
| `-itlperfdiag` | Registry `ITLInfraPerf` (root, live). Shows: TLC config sent for sta 0 (mode/width/chains/NSS masks/cmdver/errors), TLC notifs (count, bad length, other sta, last rate decoded), TX to the router (ok, short/long/lifetime/other failures, retries, mgmt), last rate the firmware really used, BA notifs (txed/acked/max per A-MPDU), ADDBA refused/accepted on MLD, QoS-vs-plain data frames, missed-beacon notifs | safe, read-only |
| `-itltxrate` | macOS "Transmit Rate"/MCS/NSS/width/GI come from the firmware's actual rate (TX response `initial_rate`, BA notif `tx_rate`, TLC notif) instead of the TLC start value | safe, reporting only |
| `-itlmldtxagg` | On MLD firmware, accept the router's TX Block Ack agreement when the TID's queue exists. Data then goes as QoS on its per-TID queue, where the firmware can aggregate (iwlmld sends no per-TID aggregation command). The queue is kept on DELBA. | **speculative**. If the firmware doesn't aggregate, frames still go singly, as QoS. Watch `ITLInfraPerf` "ba notifs"/"max txed" and ITLFwRestarts. |
| `-itlmldhe` | HE on 2.4/5 GHz with MLD firmware: HE caps in the association, LINK_CONFIG HE params, STA_CONFIG pkt-ext/HTC/ack-enabled + HE A-MPDU exponent, TLC in HE mode. Needs `itlwm_he=1`. Registry `ItlwmMldHE`. | **speculative**. Only matters if the router is HE (ax). A firmware assert is recovered by `-itlfwcrashrec`. |
| `-itlwm6g` (+ `-itlwmwpa3`) | The 6 GHz series (patches 0001-0009 of 6g-awdl15), rebased with no code conflicts | as before (see below) |

## 6 GHz (rebased 6g-awdl15 42102a90 onto awdl18)
- `patches/6g-on-awdl18.patch` (awdl18 -> 6G).
  - The nine patches applied in sequence with no code rejects. The only reject was the test list line in
    `tools/test_awdl.py` (awdl18 added tests there), fixed by hand.
  - The changed lines equal the original series' net change line for line.
  - The 6G-only tree built to 02acf7e4 (not staged; wifiperf is a superset).
- HE on 6 GHz comes from the MLD commands (LINK_CONFIG HE params, STA_CONFIG from the HE 6 GHz band caps), as in 42102a90.
  - Channel map: UHB NVM/LAR profile, `Itlwm6GHzChannelMap` diagnostic.
  - PSC-only passive scanning (110 ms dwell) unless macOS names channels.
  - VN: the firmware's LAR decides. The legal range is 5925-6425 MHz (ch 1-93, LPI/VLP); the driver never forces it.
- **WPA3**: 6 GHz requires SAE (H2E) or OWE/Enterprise, with PMF.
  - This tree has in-driver SAE, H2E only (`ieee80211_output.c`: "We only generate H2E commits"). That is what 6 GHz needs.
  - Enabled by `-itlwmwpa3`. Stage 19 adds it.
  - OWE is not implemented. A 6 GHz network on OWE or Enterprise-only can't be joined. WPA2-PSK can't exist on 6 GHz.
- Not done (unchanged from 42102a90): RNR/co-located scan, LARI_CONFIG_CHANGE (BIOS 6E allow bitmap), 6 GHz power types.

## Install (one change per boot), user runs, OCBOOT mounted writable
Script: `~/hackintosh/tools/hp/awdl-stage.sh N` (backup `awdl-stage.sh.bak-pre16`). It checks the staged sha (b31cd6c5)
before touching EFI, then reboot. Stages:
- **16** = stage 14 flags + `-itlperfdiag -itltxrate`. No change on air. Start here to get the counters.
- **20** = no AirDrop flags + `-itlperfdiag -itltxrate`. The A/B: Wi-Fi speed without the AirDrop stage (AirDrop off).
- **21** = 16 without `itlawdlrx153mac=1` (isolates MAC 2 on the station PHY).
- **17** = 16 + `-itlmldtxagg`.
- **18** = 16 + `-itlmldhe`.
- **19** = 16 + `-itlwm6g -itlwmwpa3` (6 GHz; supersedes `wifi6g-stage.sh`, which still installs the awdl15-based kext).

Verify (no root needed):
```
ioreg -l -w0 -d1 | grep -o '"ITLInfraPerf" = "[^"]*"'
networkQuality -v -I en1 ; ping -b en1 -c 50 -i 0.2 $(ipconfig getoption en1 router)
netstat -I en1 -i            # Opkts vs Oerrs
system_profiler SPAirPortDataType | grep -E 'PHY Mode|Transmit Rate|MCS'
ioreg -l -w0 | grep -E 'ItlwmMldHE|Itlwm6GHz(ChannelMap|HE)'
```
Read ITLInfraPerf like this:
- "tlc notifs: 0" with "tx rate samples" > 0 means the firmware never sends TLC updates, and the -itltxrate value is the
  real rate.
- "failed long" climbing close to "ok" means the router doesn't ACK us (the same symptom as now).
- With 17: "ba notifs" > 0 and "max txed" > 1 mean A-MPDU really goes out.
Success:
- Stage 20 shows >100 Mbit/s and Oerrs << Opkts: the AirDrop stage is the cause.
- Stage 21 the same: MAC 2 is the cause.

## Rollback
- `awdl-stage.sh 14` restores awdl18 and stage-14 flags, and drops every flag 16-21 added (including -itlwm6g and
  -itlwmwpa3). Simulated on a scratch plist: 19 -> 14 gives byte-identical boot-args to a direct 14.
- Or just remove the new flags: the kext then equals awdl18.

## Files
- `ForbiddenItlwm.kext`, `SHA256SUMS`, `build.log`.
- `patches/wifiperf.patch`: 6g18 -> wifiperf (ItlIwx.cpp, Skywalk/STAIOCTL rate reporting, 2 net80211 fields, tests).
- `patches/6g-on-awdl18.patch`.
- `ItlInfraPerf.hpp`, `infra_perf.cpp`: the rate decoder, unit-tested against 65/29.25/866.7/780/300/1201 Mbit/s.
- `cpp-tests.txt`: all compiled tests pass, including he_6ghz, wcl_6ghz, infra_perf, awdl_fixdfs2_roc, awdl_sui_bump18.
- `python-tests.txt`: 4 failures, the pre-existing ones with identical signatures (awdl_multi_peer,
  awdl_reconnect_recovery, awdl_tvqm_teardown, portable_rx/test-samech); awdl_tlc_rates now passes.
- `measurements/`, `tools/ringpoll.sh` (polls the ITLAWDLLog ring to a file).
