# ForbiddenItlwm 0.7.12 "hybridpeer" - staged, NOT installed

Marker `forbidden-0.7.12-hybridpeer`, binary sha256 `bbfef3fcd2e21c2df4c8014bfb3691a4b20e1b8237501afe50941fc71565a704`.
Source: ~/hackintosh/src/wifi-airdrophybrid-20261221 (on top of the installed 0.7.10 ucastdemand tree, plus the 0.7.11 rx-rate counter).
Patch (0.7.10 -> 0.7.12, includes the 0.7.11 counter): 0001-hybrid-peer-and-5g-pick.patch. Host test: tests/awdl_hybrid_peer.cpp (18 checks pass).
Built `python3 tools/build.py --target tahoe`; AIRPORT_WCL/VTD defined as in the installed build. `kmutil print-diagnostics -p`: Dependencies OK, version 0.7.12; only the expected ownership (501:20) and unsigned-kext errors from the user-owned staging path.
Compiled-in proof: `grep -a -c` finds the marker, `itl_hybrid_peer`, `ITLHybridPeer`, "hybrid own-channel pick" in the binary (1/2/1/1); the 0.7.10 and 0.7.11 markers are absent.

## Switch (no boot-arg, boot-args stay 771 B / 1010 B)
Runtime sysctl `debug.itl_hybrid_peer`, 0 at every boot (= today's var 12 / itlaudit 0x10000 hybrid, unchanged behaviour).
Registered only when itlaudit has 0x20000 (it has: 0x3ea8f). Read/write it by its full name only (never `sysctl debug` or `-a`).
- 1 = shared-first for a peer on the station's channel
- 2 = quiet 5 GHz own channel for the GO
- 3 = both        (write: `sysctl -w debug.itl_hybrid_peer=1`, needs root, run by the user)
State: ioreg root property `ITLHybridPeer` (mode, same-channel peer yes/no, trials, no-data blocks, GO->shared count, own pick with per-channel evidence) beside `ITLHybrid`.

## What the installed hybrid does today (and why it is always var 12)
itlaudit 0x10000 + itlnekovar=12: boots as var 9 (shared listener on the station channel), brings the GO up (var 12: own PHY, ch6, 20 MHz HT) on macOS demand, holds it 60 s since the last demand. Live: `hybrid on; var 12 go 1; ups 2 downs 0 ... ucast 26392, last 0 s ago` after 3 h. Every unicast AWDL data frame to us and every peer registration refreshes the demand, and demand cannot tell a phone on our Wi-Fi from a phone on cellular, so the GO never leaves. The transfer therefore always used ch6/20 HT (89% HT frames, 0% 80 MHz, ~9-16 Mbit/s measured).

## Design
Taken from var 9: shared listener on the station's channel/PHY (80 MHz VHT, no second firmware PHY context, no time-share with the station, no UMAC 0x2010300b GO fault).
Taken from var 12: own-channel GO listener, which is the only config where a cellular iPhone (not on our channel) works.
Merge = the existing hybrid controller (`itlHybridStep`, ItlIwx.cpp) plus peer evidence:
1. Evidence (RX sync handler, every device's sync frame): the device's Wi-Fi channel = slots 6, 7, 14, 15 of its TLV 18 sequence when all four agree (Apple gives these slots to the device's own Wi-Fi; an iPhone on a router on 36 showed 36 there). If that equals the station's channel, "same-channel peer" is fresh for 10 s (`ItlAWDL::peerWifiChannel/SameChannelEvidence`, include/AWDLHybridPeer.hpp).
2. Shared-first trial (bit 0): on macOS demand, with fresh evidence, the controller stays on (or, within 15 s of a GO up-switch with no unicast data yet, returns to) var 9. If no unicast AWDL data to us arrives within 20 s, the GO comes up exactly as today and shared-first is off for 120 s. Once data flows, it stays shared until demand lapses (60 s). A phone with no Wi-Fi channel in those slots, or on another channel, never triggers it.
3. 5 GHz picker (bit 1, `awdlHybridOwn5G` + `awdlCoexPickOwn`): the GO's own channel becomes the quietest of Apple's AWDL channels 149 and 44 (Apple logs `social channel 2G: 6 on 5G: 149 5G Alt: 44`; it rejects 153), at 20 MHz, only if: active, not DFS/no-IR/NOADHOC (`awdlCoexChannelUsable`), `stationChannelOverlap == 0` (outside the station's 80/160 MHz block, the condition that asserted fw 92), and named by the phone when known. BSS counts per channel come from the scan tree (`ic_tree`). Computed on the first GO ask and again only when the station's channel changes. Else 6/20 as before. Disabled for the boot after any firmware fault (`itlNekoFaultUS`) or GO-off.
Everything falls back to 6/20 var 12 by construction; nothing new on the unchanged (0) path.

## Evidence on this machine (station 153/80 MHz, regdomain VN)
ITLAWDLChanFlags: `6=0x34bG 36=0xf61PG 44=0xf61PG 149=0x74bG 153=0x74bG 157=0x74bG 161=0x74bG` (P = passive/no-IR, G = GO-concurrent). 36 and 44 are passive in VN: not usable for an own-channel listener (and the IR-concurrent rule only allows the station's UNII sub-band). 149/157/161 are active but lie in the station's 153/80 block: 149 -> overlap 1. 165 is not in the NVM channel map.
Scan (system_profiler, no sudo): 2.4 GHz about 20 BSS; 5 GHz 153/80 x2 (ours/mesh), 108, 128, one on 36; none on 44 or 149.
Result here: the picker finds 149 `overlap`, 44 `no` -> falls back to 6/20. Today's pick on this router is unchanged; the picker only changes behaviour when the router sits outside 149-161 and 36-48 (for example 100-128, or on 2.4 GHz): then 149 qualifies. The README of the 5 GHz GO history: usb/wifi-perf-20261216 v5g/v5h asserted the UMAC activating LINK_CONFIG for a GO on 149 with the station on ch36 (no overlap), so a 5 GHz GO is the riskiest part: unproven, test it separately (step 3).
Firmware exposes no per-channel survey/busy time (fw 92 / API 100: only own-channel STATISTICS_NOTIFICATION), so load = AP count from scans.

## Known failures checked
- UMAC_FATAL 0x2010300b hourly with GO on: unchanged (still falls back to var 9 via the existing guard); shared-first reduces GO uptime for same-channel peers.
- Cellular AirDrop: unchanged path when no same-channel peer; worst case a 20 s delay when some other device on our channel is nearby, then GO as before.
- AW-start loss: no AW/scheduler code touched.
- 5 GHz GO assert (fw 92): guarded by the overlap rule, a fault disables it for the boot, and it is a separate switch bit.

## Test plan (one change per boot; install is the user's step)
0. `zsh install.sh status`; `zsh install.sh kext` (backs up, ocvalidate), reboot with the same boot-args. Switch is 0: behaviour = 0.7.10 (check `ioreg -l -w0 | grep ITLHybrid`).
1. `sysctl -w debug.itl_hybrid_peer=1`. AirDrop from an iPhone on the same Wi-Fi: expect `ITLHybridPeer` "same-channel peer yes", "share trials" +1, ITLHybrid `var 9` during transfer, ITLAWDLCoexRxWide80 / VHT share rising, speed up. Then an iPhone on cellular: GO as before (var 12), works.
2. Next boot: `=2`; only meaningful if the router is outside 149-161/36-48; read the pick in `ITLHybridPeer` ("own pick: station N; 149 ok bss K; ...").
3. `=3` only after 1 and 2 are good.
Any fw fault or panic: `sysctl -w debug.itl_hybrid_peer=0` or rollback.

## Expected gain / risks
Gain: same-network iPhone moves from ~9-16 Mbit/s (ch6 HT20) to the var 9 level (15-22 MB/s in earlier stages), proven only by earlier stages, not on this build. Cellular unchanged.
Risks: unproven on hardware; mid-session GO->shared switch may stall the first seconds; evidence is per channel not per phone (another device on our channel makes a cellular phone wait 20 s once per 140 s); 5 GHz GO assert.

## Rollback
`zsh rollback.sh <backup dir printed by install.sh>` restores both profiles (OC, OCXE); or `sysctl -w debug.itl_hybrid_peer=0` (takes effect at the next hybrid tick).
