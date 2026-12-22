# ForbiddenItlwm 0.7.13 "hybridgap" - staged, NOT installed

Marker `forbidden-0.7.13-hybridgap`, binary sha256 `be960957cc90f35f4ea8131180601ef92cb16b103903db2eb6322ccac2dc0aed`.
Source: ~/hackintosh/src/wifi-airdrophybrid-20261222 (0.7.12 tree + this change). Patch 0.7.12 -> 0.7.13: 0002-hybrid-idle-gap-switch.patch.
Host test tests/awdl_hybrid_peer.cpp: 29 checks pass (18 old + 11 new). Built `python3 tools/build.py --target tahoe`.
`kmutil print-diagnostics -p`: Dependencies OK, version 0.7.13; only the usual ownership (501:20) and unsigned-kext errors of a user-owned staging path (identical to the 0.7.12 kit).
Binary byte search (`grep -a -c`): marker 1, `itl_hybrid_peer` 2, `forbidden-0.7.12` 0.
install.sh: installed build must be one of ALLOWED, which now lists 0.7.12 `bbfef3fc` (and 0.7.10 etc.); backup in ~/hackintosh/backups/airdrop-hybrid2-<ts>; rollback.sh unchanged.

## Why 0.7.12 never engaged the shared path (evidence)
Live ITLWakeTrace of the user's boot: `#41 46.638 hybrid up demand: peer 0 frames 7 ucast 0` -> the GO came up ~46 s after boot on boot-time AWDL demand, 5 s before any phone: `#45 51.757 go chan 6 +5119 ms`, `#48 ucast rx 10s n 21`.
`debug.itl_hybrid_peer=1` was written later. The 0.7.12 controller only returned a GO to shared "within 15 s of the up-switch while no unicast data had arrived". The GO was older than 15 s, and unicast data kept refreshing the demand (`ucast 19934, last 2 s ago`), so it never fired although `same-channel peer yes (6 s ago)`. Result: `share trials 0, GO->shared 0`, the whole 74 MB-class file over ch6/20 HT.

## Change (root: evidence was only acted on in a window that closes, not at a safe point)
1. A GO that is up (var 12) with the switch on, fresh same-channel evidence, demand and no block goes to shared (var 9, one share trial counted) at a safe point: `goIdleGap()` = no unicast data to us since it came up (no transfer in flight: immediately, any age), or none for 1 s (`kShareGapUS`). 1 s justification: AWDL sync period 110 TU (~113 ms), 16-slot sequence 16 x 16 TU (~262 ms); a sending peer has data in every awake window, so 1 s = >= 8 sync periods / 3 whole sequences with zero data frames (mid-transfer rate here never below 34 frames/s). A transfer in flight is never cut mid-burst; an AirDrop handshake pause (Ask/accept) is such a gap.
2. Re-evaluated on the sysctl write: writing `debug.itl_hybrid_peer` clears the trial and any block and forces a publish; the next controller tick (<= ~113 ms) judges the GO that is already up. (The handler does not touch firmware itself: the switch happens on the tick thread.)
3. Kept: 20 s no-data fallback (GO up again, as before) and 120 s block.
4. Small fix in the trial: once unicast data has flowed on the shared listener the trial is kept even if the 10 s evidence lapses (before, a missed sync frame would have thrown a working shared transfer back to the GO). Without data and without evidence it still ends.
5. `ITLHybridPeer` gains `ucast last N ms ago`; the wake trace line on the switch gets the unicast count and gap.
Nothing changes with the switch at 0.

## Detection time (9 s) - not caused by the GO bring-up
The GO was already up (46 s after boot), so bring-up (5.1 s up-switch to ch6) was not on the path in that test. Kernel log of the boot: iPhone peer cached at 23:47:29.7 (sync heard, CC 6), AWDL schedule Idle/Low Power (10 % duty) with `ValidSvc 4`, `Posted Peer Absence` at :34.99 (cache lapsed after ~5 s) and `CommonChannel change (149 -> 6)`, then macOS entered `Discovery` only at 23:47:39.385 on `BonjourServiceAdded` (`_asquic._udp` PTR browse), i.e. the 9.1 s is macOS' own AWDL state machine waiting for the browse trigger from sharingd, in schedules that use 3-4 of 16 slots. Nothing in our kext decides that; a possible kext contribution is the peer-absence after 5 s in the Idle schedule (we only listen in few slots), unproven and not changed. Needs a trace with the exact user times (sharingd AirDrop log is mostly <private>) to go further.

## Test plan (install is the user's step; one change per boot)
0. `zsh install.sh status`, `zsh install.sh kext`, reboot, same boot-args.
1. Boot, wait for the boot-time GO (`ITLHybrid ... var 12 go 1`), then `sysctl -w debug.itl_hybrid_peer=1`. Within ~1 s with no transfer expect `GO->shared 1, share trials 1`, `ITLHybrid var 9`; ITLWakeTrace `hybrid down: peer on the station's channel, shared first (...)`. AirDrop from an iPhone on the same Wi-Fi: should run var 9 (80 MHz VHT).
2. Mid-transfer set (GO up, data flowing): no switch until a 1 s gap.
3. iPhone on cellular: same-channel `no` -> stays var 12 (as before).
`sysctl -w debug.itl_hybrid_peer=0` turns it off at the next tick.

## Risks
Unproven on hardware; the GO->shared switch mid-session may stall the first seconds of a TCP flow (recovers by retransmit); evidence is per channel, not per phone: another device on our channel makes a cellular phone wait 20 s then run on the GO, then blocked 120 s (cycle repeats every ~140 s while demand lasts). Handshake pause > 1 s is treated as a gap by design.
