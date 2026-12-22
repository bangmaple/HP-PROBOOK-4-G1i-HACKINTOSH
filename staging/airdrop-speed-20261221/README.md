# AirDrop speed (iPhone -> Mac over AWDL), diagnosis 2026-12-21, STAGED ONLY

Nothing here is installed. No change to boot-args, Wi-Fi variant (itlnekovar=12 kept), router or OC config.

## Root cause (by design of variant 12, not a bug in rate/aggregation)
With itlnekovar=12 the Mac's AWDL listener (the "GO") lives on its OWN PHY on 2.4 GHz channel 6 at 20 MHz, HT only
(ItlIwx.cpp awdlCoexPickOwn: `if (itlNekoGo) { *width = IWX_PHY_VHT_CHANNEL_MODE20; return usable(6) ? 6 : 0; }`,
include/ItlNekoRx.hpp goWantsOwn). A 5 GHz own channel is not available: 149 overlaps the router's 153/80 block
(fw 92 LMAC fatal 0x4441, HP-NOTES.md:511); 36/44 are passive (NO-IR) and in another UNII sub-band than the station (153).
So AirDrop data runs over 2.4 GHz HT20, time-shared by the firmware with the station on 153, instead of 5 GHz VHT80
(awdl28/29 reached 15-22 MB/s with the shared/windowed 5 GHz listener = variant 9 style).

## Evidence (this boot, transfer 22:13:40-22:14:04, kext uptime s 9860-9883; all redacted)
- Kext listener state: ITLAWDLListenerRxChan "listener on 6/20 MHz"; ITLAWDLCoexChannel=6; ITLAWDLCoexWidth "listener 6/20, choice 6/20"; ITLAWDLCoexRxWide80=0, RxVht80TwoStream=0; ITLAWDLCoexBaPeerWidth=20; ITLAWDLAirtime timeline a149 5-8/s, a6 = 0.
- RX modulation of AWDL unicast data (ITLAWDLCoexRxModulation, idx 0 CCK,1 OFDM,2 HT,3 VHT,4 HE): [0, 2773, 23008, 49] = 89% HT, 11% legacy OFDM, 0.2% VHT.
- Per-second timeline (ITLAWDLTimelineStall2) for the 23 s busy window: 19.5k data frames received (~25.7 MB, avg ~9 Mbit/s, peak ~16 Mbit/s), 10% of them retries (rr 70-181/s), our TX (ACKs) 10.7% failed. Link is strong (chain RSSI A -43 / B -41 dBm), so retries are 2.4 GHz contention/time-share, not weak signal.
- Apple IO80211 scheduler: `AWDL ON:[infra(153) 24%] [sdb:0] (6/149/6) [149 149 149 149 149 149 153 153 6 6 149 6 6 6 153 153] Data + Infra` (16 slots: 149 x7, 153 x4, 6 x5). Idle: `[infra(153) 60%] [149 149 149 0 0 0 0 0 6 6 149 0 ...] Idle`. Apple also logs `isValidChannel ... not match properties (0x18) for channel 153 band 0x10` once a second: the router channel cannot be an AWDL channel.
- Station link is fine: ITLInfraPerf VHT MCS9 NSS2 80 MHz. ITLHybrid "var 12 go 1".
- NOT resolved: the reported 74 MB in 17 s (~35 Mbit/s) is more than awdl0's own byte counters show (34 MB total since boot; netstat Ibytes) and the unified log hides sharingd byte counts (<private>); part of the transfer may have used the infra path (multipath QUIC flow) or the counters differ. The measured AWDL numbers above are the hard data. The log gives no PHY rate/NSS/BW per frame and no Mac-side retry counters for TX other than the above.
- Peer "Discovered(on 2.4GHz only) ... Not Routable" lines (~500) come from two other devices (rssi -75..-71 and -88), none is the transfer iPhone.

## Proven vs speculative
- Proven: path is ch6/20 MHz/HT by listener channel, width, modulation counters; scheduler decision is in our kext source.
- Proven (code + earlier HP-NOTES): ch6 is forced because every 5 GHz own channel is rejected on this router channel/fw.
- Speculative: exact share of ceiling taken by firmware time-sharing vs 2.4 GHz contention (needs the PHY rate histogram below); that 74 MB/17 s fully went over AWDL.

## Fix
1. No kext code change can make variant 12 fast: its ch6/20 MHz own-PHY listener is the design (cherry-picked trade-off documented in HP-PROBOOK.md: "costs about half the Wi-Fi throughput ... Remove it for full speed"). Forcing a 5 GHz GO is known to assert fw 92; LOW_LATENCY_CMD is rejected by fw 92 (disabled).
2. Speed fix = variant decision, left to the user (not made here): variant 9 (shared 5 GHz listener on the station channel, 80 MHz VHT, awdl28/29 style 15-22 MB/s) when the iPhone is on the same Wi-Fi. Cost: loses the cellular-iPhone AirDrop that variant 12 provides. Expected gain: ~2-3x (9-16 -> 15-22 MB/s class as measured in awdl28/29), unproven on this boot.
3. Staged kext 0.7.11 "rxrates" (this kit): counter-only change, ITLAWDLRxRates now also filled on the GO data path (previously only filled when awdlRx monitor mode was on). It makes the next transfer show the real PHY MCS/NSS/width histogram so speculation above can be closed. No behaviour change. Does not itself speed anything up.

## Build and checks
- Source: ~/hackintosh/src/wifi-airdropspeed-20261221 (copy of wifi-airdrop-20261221 = 0.7.10 ucastdemand + 0001-rx-rate-histogram.patch). `python3 tools/build.py --target tahoe`; marker forbidden-0.7.11-rxrates; CFBundleVersion 0.7.11.
- sha256 binary e16356bf1c5277a3c8d45b149ee95b0a01b8bbf15dfd6c4f69ff5c09cdc515ce (SHA256SUMS). Installed (0.7.10) ee8542ea.
- `kmutil print-diagnostics -p ForbiddenItlwm.kext`: Dependencies OK; only "Invalid ownership (501:20) should be (0:0)" and "Bad code signature", both expected for a staged, unsigned, user-owned kext (OC injects it).
- Not loaded or run; no hardware test.

## Install (user, one change per boot; OC and OCXE both)
1. `zsh install.sh status` then `zsh install.sh kext` (needs OCBOOT writable; no sudo; backs up to ~/hackintosh/backups/airdrop-speed-*, ocvalidate each config). Reboot.
2. Verify: `kextstat | grep -i itlwm` shows 0.7.11; send a file iPhone->Mac; then `ioreg -l -w0 | grep ITLAWDLRxRates` (OSData: 16 x {rate_n_flags u32, count u32} little-endian).
3. Rollback: `zsh rollback.sh <backup dir printed by install.sh>`.
Variant 9 test (separate boot, only if you choose): see HP-PROBOOK.md; change itlnekovar only, nothing else.

## Risks
- 0.7.11: one extra array increment per received AWDL data frame in the rx path (no locking, array of 16, capped overflow counter). Negligible. First boot with a new kext is still a risk window (rollback ready).
- Variant 9 recommendation: loses cellular AirDrop; known to be fast only on the same Wi-Fi.
