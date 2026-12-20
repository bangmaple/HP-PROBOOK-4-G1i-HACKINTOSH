# btcoex3: ForbiddenItlwm 0.7.1 = btcoex2 rebased onto upstream 0.8.0-alpha.1

Staged 2026-12-20. Nothing installed, nothing pushed, no live load. Binary sha256 (MacOS/ForbiddenItlwm):
`ce18d8556bedf7ac6be62d09fcd4d36ee8a14bc640ff170906b297f5693dee57` (17925256 bytes; btcoex2 was 12b7b3b2..., 17182560). Version 0.7.1, marker `forbidden-0.7.1-btcoex3`.

## What it is
- Our fork's 6 commits (v5a..v5v, btcoex1, btcoex2, BTLEAdvFixup, docs) rebased onto upstream/main 235714b ("Prepare 0.8.0-alpha.1", 44 commits ahead of our base d11dfc9). Source: ~/hackintosh/src/wifi-btcoex3-20261220, branch btcoex3 (HEAD 1ad0354), `patches/` = git format-patch series.
- Kept from ours: v5v (wake-scan abort, cmd-ring reclaim, dcmps, awown), btcoex1/2 (fw BT notif 0xce, SMPS, antenna B, 2.4 -> 5 GHz return), match_bss TA==BSSID, itlaudit 0xea87 / itlnekovar=12 untouched (no config change).
- Dropped: our BTLEAdvFixup 0.9.14d3/d4 (HFP / software IRK) commits: they conflicted with upstream's own -btleadvswirk and BTLEAdvFixup is a separate kext, not part of this binary. The btcoex3 tree uses upstream's BTLEAdvFixup unchanged. Re-apply from patches/0004 on top if wanted.
- Fork base note: bangmaple/ForbiddenItlwm hp-probook-4-g1i was force-pushed by the coordinator during this work (c6bd616 -> 131e15f, trailers stripped, same tree). btcoex3 was rebased from the old c6bd616; trees are identical, commit hashes differ. Patch series has no AI trailers.
- Build: `taskpolicy -b nice -n 20 python3 tools/build.py --target tahoe --out DIR` (adds -DAIRPORT_WCL -DAIRPORT_VTD; MacKernelSDK copied from the btcoex2 tree).

## Post-rebase fixes beyond conflict resolution (patch 0007)
- include/ItlChannelsInfo.hpp: upstream's shared CHANNELS_INFO struct lacked our sixGHz[] (offset 0x1aa0) and band-aware chanspec; added back (struct size unchanged 0x2720, static_assert).
- iwx_rx_buf_used declaration restored in ItlIwx.hpp; iwx_umac_scan_v16 (upstream MLD only) mapped to our iwx_umac_scan_v14_and_above; duplicate MLD case labels in the RX cmd-response switch removed (same values as the DATA_PATH_GROUP ones); missing brace in iwx_load_ucode_wait_alive; duplicate sc_pnvm_status member.
- PNVM: upstream's iwx_pnvm.h reader adopted. For our BZ (not sc_mtl) it is contiguous (non-fragmented) like before, a read error stays non-fatal and the doorbell is still rung.

## Verdict table (44 upstream commits, d11dfc9..235714b)
No commit adds mp_rendezvous / mp_cpus_call / mp_broadcast (git grep on upstream and on ours, diff grep, and `nm -u` of the binary: 0 hits).
"conflict" = textual conflict met during the rebase of our commits; all resolved, none dropped.

| # | upstream | verdict | reason | mp_rendezvous |
|---|---|---|---|---|
| 1 | 5fab8c7 Continuity Camera experiment (0.8.0 material, not teste | take | Continuity Camera exp; opt-in/unreachable without matching client, compiled in (BTLEAdvFixup part not in our kext) | no |
| 2 | 85a819e Fix the UMI TX status byte sent to IO80211 | take | UMI TX status byte fix, AWDL only | no |
| 3 | 289c217 RTG share on any band and width | take | RTG share any band, AWDL only | no |
| 4 | 016de16 Confirm peer cache adds at once; add a per-second AWDL  | take | peer cache confirm + timeline, AWDL only | no |
| 5 | 0d04b7a AWDLBlockAck: pick highest pending ADDBA TID first (#15 | take | AWDL BlockAck TID order | no |
| 6 | fbd8268 ItlLLWInterface: enlarge RX pool/queues and publish RX  | take | llw0 RX pool/queues | no |
| 7 | c9e0421 ItlIwx: add opt-in -itlawdlrtgate and -itlawdlrtnoch6 f | take | opt-in -itlawdlrtgate/-itlawdlrtnoch6 (off by default) | no |
| 8 | 648c41f Ventura: answer the AWDL gets, record action-frame RSSI | take | Ventura-only AWDL gets | no |
| 9 | 20bb64a AirDrop: per-second data-path timeline, kept around sta | take | AirDrop timeline logging | no |
| 10 | e94a171 awdl_timeline.sh: read the boot time's seconds, not its | take | script fix (awdl_timeline.sh) | no |
| 11 | b1f8985 AirDrop timeline: block-ack reports at 80 MHz, frames o | take | timeline logging | no |
| 12 | 9596331 AirDrop: keep a sync frame in the peer's own slots on t | take | AirDrop sync frame in peer slots (AWDL data path; AirDrop proven path stays v5v) | no |
| 13 | 62461f2 AirDrop: show the firmware's rate and width for the pee | take | timeline logging | no |
| 14 | c40c92b Tahoe 26.7.4 (25G429): build check and BTLEAdvFixup pat | take | Tahoe 26.7.4 build guard, BTLE patterns (BTLEAdvFixup only) | no |
| 15 | 18d9199 Meteor Lake AX211 (8086:7E40, ma-b0-gf-a0, firmware 83) | conflict, take | Meteor Lake (7E40) MLD API; textual conflicts with our BZ MLD code in ItlIwx.cpp/.hpp/if_iwxvar.h (PNVM members). Upstream gate iwx_mld_api() needs sc_mtl + ma-b0 fw 83 => dead on our BZ fw-92; our iwx_use_mld_api() path kept | no |
| 16 | 2cca8c7 AWDL on the MLD API: translate the listener's context,  | conflict, take | AWDL on MLD API; same gate, dead on BZ; conflicts resolved keeping ours first-class | no |
| 17 | 8f8b75f iwx, wcl, awdl: add opt-in unassociated AWDL coexistenc | conflict, take | opt-in -itlawdlunassoc (WCL.cpp conflict with our joinTimer/scanIdle, merged); off by default | no |
| 18 | b789da9 Merge pull request #176 from kauansilvalopes/tahoe-26.7 | take | merge of Tahoe 26.7.4 PR | no |
| 19 | 61e288c Merge pull request #163 from aleramosdev/pr-addba-tid | take | merge of ADDBA TID PR | no |
| 20 | 0eb674a Merge pull request #164 from aleramosdev/pr-llw-rx-pool | take | merge of RX pool PR | no |
| 21 | 467d9e7 Merge pull request #165 from aleramosdev/pr-rt-gate | take | merge of RT gate PR | no |
| 22 | 06988b7 Ventura: build the Continuity Camera code | take | Ventura CC build | no |
| 23 | 4fd2fd4 Count the ranging requests macOS sends (#85) | take | ranging request count | no |
| 24 | e4f08cd ItlIwx: keep awdlCoexTimeline distinct from awdlTimelin | take | rename awdlCoexTimeline | no |
| 25 | b44039a BTLEAdvFixup: release completionPool slot instead of IO | take | BTLEAdvFixup only (not in this kext) | no |
| 26 | 9cccf4c BTLEAdvFixup: opt-in software IRK/RPA resolver (-btlead | take | BTLEAdvFixup swirk opt-in, not in this kext | no |
| 27 | 2bfcbcf ItlIwx: guard RTG share entry against non-zero why and  | take | RTG share guard (null deref guard) | no |
| 28 | d544d71 ItlLLWInterface: serialize teardown on queueWorkLoop an | take | LLW teardown serialization, taskq/workloop only | no |
| 29 | 7c8dbcf ItlAWDLInterface: guard UMI/peer-cache timer teardown a | take | AWDL timer teardown guards | no |
| 30 | bbab9bc BTLEAdvFixup: run -btleadvswirk AES unlocked, fix FAL l | take | BTLEAdvFixup only | no |
| 31 | e365668 ItlIwx: atomic llw0 lease, throttle ITLAWDLPeerTlc, ses | take | llw0 lease/throttle | no |
| 32 | 19eb313 BTLEAdvFixup: clean up FAL entries on kIrkClear and gat | take | BTLEAdvFixup only | no |
| 33 | 6ce41f6 AirportItlwmV2: stop watchdog before UMI/peer-cache tim | take | watchdog stop ordering | no |
| 34 | 95bfbf4 ItlIwx: reset awdlTlcSlot0Rate on firmware-restart peer | take | TLC slot reset | no |
| 35 | 30ee096 Merge pull request #179 from kauansilvalopes/meteor-lak | conflict, take | merge Meteor Lake base (see 18d9199) | no |
| 36 | 8099bc7 ItlIwx: isolate non-MLD paths from Meteor Lake changes  | conflict, take | isolate non-MLD paths; helps us (our paths keep working); dead on BZ | no |
| 37 | b574da4 Merge pull request #180 from kauansilvalopes/meteor-lak | conflict, take | merge Meteor Lake AWDL | no |
| 38 | 9ca8d94 ItlIwx: restore released MLD AWDL links on PHY error an | take | MLD AWDL link restore, dead on BZ | no |
| 39 | 5a5bdd0 ItlDma/ItlIwx: fix 32 MB DMA arena exhaustion on TXQ fa | conflict, take | 32 MB DMA arena exhaustion fix (ItlDma.cpp/.hpp conflict with our stats fields; both kept); affects all HW, a real fix | no |
| 40 | 71f6ebe Ventura/Sonoma: route llw0 ioctl 293 and admit native s | take | Ventura/Sonoma only | no |
| 41 | 6e9e59d Ventura/Sonoma: fix llw0 packet pool, ioctl 344, and ty | take | Ventura/Sonoma only | no |
| 42 | 732c35b Ventura/Sonoma: implement CHANNELS_INFO and accept trai | conflict, take | CHANNELS_INFO shared header; merged with our 6 GHz/band-aware chanspec (sixGHz[] field added, band-aware appendChannel kept) | no |
| 43 | 211fb7b Merge pull request #186 from TranPhuong319/awdl-unassoc | conflict, take | merge of unassoc PR (WCL.cpp) | no |
| 44 | 235714b Prepare 0.8.0-alpha.1: update docs, check_compat.sh, an | conflict, take | docs/versions; build.py markers: we set VER 0.7.1 and marker forbidden-0.7.1-btcoex3 instead of 0.8.0-alpha.1 | no |

## Proven vs untested
Proven (offline):
- Gate: rebuild of btcoex2 source (6bc8b12 + MacKernelSDK) = 12b7b3b2... = installed.
- btcoex3 builds clean; two builds into different dirs give identical sha (binary and Info.plist both).
- Byte search of the binary (`strings -a`): 385 of 440 string literals added by our diff vs upstream found; the 45 not found are static_assert messages, #include paths and unused format fragments. Hits include ITLBtCoex, "smps told AP %s (frames ...)", "antenna B %u", "2.4 GHz band checks %u, leaves for 5 GHz %u, foreign-transmitter candidates refused %u", itlaudit; upstream strings found: forbidden-0.7.1-btcoex3, itlawdlunassoc, itlawdlrtgate, AirportItlwmMtlPnvm*. The AIRPORT_WCL-only band-check arming is covered by the audit counters it feeds (compiled in).
- `kmutil print-diagnostics -p ForbiddenItlwm.kext`: "Dependencies: OK". It also reports "Invalid ownership (501:20)" and "Bad code signature": expected for any non-root, unsigned staged kext; same as btcoex2 (OpenCore injects it).
- Linker check in tools/build.py (no undefined methods of own classes) passes.
Untested: loading it, boot, Wi-Fi association, BT coexistence, AirDrop (AWDL) with the upstream AWDL changes, sleep/wake, roam. The upstream AWDL/AirDrop changes (RTG share, timeline, llw0 lease/throttle, teardown serialization) touch the same code as our v5v AirDrop path and are the main regression risk. 7E40 Meteor Lake code is inert on our 7740 BZ.

## Risk
Medium. Large merge (100 files, ~+19.7k/-3k vs upstream, ~ +0.75 MB binary). Rollback is one command and does not need a config change. If Wi-Fi does not come up, boot with the old kext via rollback from another OS or the OpenCore picker's recovery shell.

## Install (user runs; OCBOOT mounted read-write; no sudo)
```
D=/Users/bangmaple/hackintosh/usb/wifi-btcoex-20261220/btcoex3
( cd $D && shasum -a 256 -c SHA256SUMS )
zsh $D/install.sh status
zsh $D/install.sh kext      # backs up OC and OCXE kexts to $D/installed-backup-<ts>/<profile>/, installs, runs ocvalidate on both config.plist
# manual ocvalidate (same tool):
/Users/bangmaple/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate /Volumes/OCBOOT/EFI/OC/config.plist
/Users/bangmaple/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate /Volumes/OCBOOT/EFI/OCXE/config.plist
```
Reboot. Verify: `ioreg -p IOService -d1 -l | grep -A12 ITLBtCoex` (counters), `plutil -p /Volumes/OCBOOT/EFI/OC/Kexts/ForbiddenItlwm.kext/Contents/Info.plist | grep Version` (0.7.1), `/usr/bin/log show --last 5m --predicate 'process == "bluetoothd"' | grep -c "Audio Queue full"`.

## Rollback to btcoex2 (12b7b3b2)
```
zsh $D/rollback.sh btcoex2          # restores ../btcoex2/ForbiddenItlwm.kext into OC and OCXE, ocvalidate
# or: zsh $D/rollback.sh $D/installed-backup-<ts>     # exact kexts that were installed before
```
Then reboot.

## Files
ForbiddenItlwm.kext, install.sh, rollback.sh, SHA256SUMS, patches/ (format-patch series on upstream 235714b), btcoex3-vs-upstream-0.8.0-alpha.1.patch (our total delta over upstream, excl. BTLEAdvFixup), btcoex3-vs-btcoex2.patch (excl. tests and BTLEAdvFixup), upstream-44.txt.
