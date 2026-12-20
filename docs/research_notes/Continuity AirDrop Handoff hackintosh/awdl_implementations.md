# AWDL implementations (open-source and hackintosh) relevant to an Intel AX211 hackintosh being discovered by an iPhone in AirDrop — status as of 2026-12-15

Method note: primary sources were GitHub READMEs, docs, release notes, commits and issue threads fetched on 2026-12-15 (via the GitHub REST API and raw files). Nearly all results below are self-reported by project authors or testers ("claimed"); none were independently reproduced. Dates are as given on the source. Two repos named in search results (crazyhulk/itlwm release `v2.4.0-awdl-ff8db43`, TempTwo/itlwm-AWDL) returned HTTP 404 or had no releases when fetched, so their claims rest only on search-engine snippets.

## 1. OpenIntelWireless itlwm / AirportItlwm upstream: AWDL status and blockers

### Takeaway
Upstream OpenIntelWireless has never shipped working AirDrop. The open issues are tracking threads. All working Intel AirDrop in 2026 comes from forks: ForbiddenItlwm, kgp-macPro's AirportItlwm-Tahoe and Ersiter's Eric-AirportItlwm. The core blocker was always the missing lower half: Intel firmware has no AWDL scheduler, and the driver did not move awdl0 frames on the right channel at the right time. Apple's upper AWDL stack is present in macOS.

### Cited Findings
- Issue #292 (opened 2020) "AWDL (Handoff, Continuity, AirDrop, Apple Watch unlock) availability". On 2020-09-17 maintainer williambj1 said AirDrop is "not expected to work" and "still needs further investigation". The issue was locked 2020-11-20 and labelled "enhancement" on 2021-02-25. Nothing later from maintainers. Users at the time reported discovery without file transfer. — [itlwm #292](https://github.com/OpenIntelWireless/itlwm/issues/292)
- Issue #1062 (kgp-macPro, opened 2026-06-09) is the main 2026 tracking thread. Its setup was AirportItlwm 2.3.0 (Ventura ABI) + the OCLP Modern Wi-Fi root patch + Broadcom IOName spoofing + IntelBluetoothFirmware/IntelBTPatcher + BlueToolFixup 2.7.2. It got Handoff, AirPlay and Screen Mirroring working on AX210/AX201/AX211 under Tahoe, but AWDL (AirDrop, Personal Hotspot, Continuity Camera) was "the only major remaining functionality currently missing" (2026-07-01). AX211 tester anline380 (2026-06-19) reported the same behaviour: awdl0 was not created at all. — [itlwm #1062](https://github.com/OpenIntelWireless/itlwm/issues/1062)
- kgp-macPro's July 2026 tracing (AX210, Tahoe 26.5.2): awdl0 created, attach/enable succeeded, IO80211P2PInterface role 6, `options=400<CHANNEL_IO>`. `pendingPackets(0)` showed queued AWDL TX packets, but none of the legacy mbuf dequeue paths AirportItlwm used returned any. In his words, the "control plane appears to be alive" but the TX data path is not wired up. He also wrote that OCLP "does not schedule the AX210 radio, create Intel firmware stations or queues, issue Intel Time Events, transmit through an Intel TX queue, or deliver Intel RX packets to awdl0". — [itlwm #1062 comments 2026-07-09 / 2026-07-19](https://github.com/OpenIntelWireless/itlwm/issues/1062)
- On 2026-07-30 user schrup21 reported that with AX201 up to Monterey, awdl0 existed and IPv6 went out on it during AirDrop, but nothing came back. On Sonoma (no awdl0), outgoing-only AirDrop still worked because QUIC went over the infrastructure interface to a reachable recipient. — [itlwm #1062](https://github.com/OpenIntelWireless/itlwm/issues/1062)
- On 2026-08-30 kgp-macPro wrote: "Current AirportItlwm does not provide the complete native AWDL control and data path required for reliable AirDrop communication". He said downgrading to Sequoia would not help. — [itlwm #1062](https://github.com/OpenIntelWireless/itlwm/issues/1062)
- Issue #1047 (2025-12-21, itlwm + HeliPort, Tahoe 26.2): with a Cloudflare WARP / Private Relay toggle, AirDrop *send only*, Handoff and Universal Clipboard worked. That is infra-network AirDrop, not AWDL. The author closed it on 2026-03-05 because it no longer works on 26.3. — [itlwm #1047](https://github.com/OpenIntelWireless/itlwm/issues/1047)
- Other 2026 upstream issues relevant to the iServices prerequisites: #1056 "report Link Quality via Skywalk setLQM to fix iServices on macOS 14.4+" (2026-04-25), #1078 "fix double free of sc_cmd_resp_pkt in iwx_send_cmd (panic on network switch)" (2026-11-14), #1079 "Add Wi-Fi 6 HE capability" (2026-11-22). — [GitHub issue search, OpenIntelWireless/itlwm](https://github.com/OpenIntelWireless/itlwm/issues)

### Inferences
- Upstream is not where AWDL progress happens. Fork work (ForbiddenItlwm, AirportItlwm-Tahoe, Eric-AirportItlwm) began around October–November 2026, and all of it credits a shared base: laobamac's AirportItlwm 2.4.1 and kgp's DMA work.
- "Mac sees iPhone / Mac→iPhone works" has long been possible without real AWDL: BLE plus the infra path, or Mac-initiated sends. "iPhone lists the Mac" is the hard direction. It needs (a) BLE advertising from the Mac, (b) the Mac's MI/PSF frames with AirDrop service info reaching the iPhone on a shared channel, and (c) a valid Apple identity.

### Gaps
- There is no maintainer (zxystd) statement on AWDL in 2023–2026 in either thread, and no upstream AWDL branch or PR was found.

## 2. Intel forks with working AWDL: ForbiddenItlwm, AirportItlwm-Tahoe, Eric-AirportItlwm, others

### Takeaway
As of 2026-12-12, ForbiddenItlwm (retropineaple, v0.7.0-beta.4) is the most mature Intel AWDL implementation. It reports AirDrop working both ways between an AX211 hackintosh and an iPhone, with iPhone→Mac discovery, on Tahoe 26.7.x, Sequoia 15.7/15.8 and Sonoma 14.8.x. kgp-macPro's AirportItlwm-Tahoe 2.1.0-beta.1 (R49) independently claims bidirectional transfers on BE200 and AX210 using the OCLP legacy stack. Its AX211 AirDrop is unvalidated. Eric-AirportItlwm has no verified AirDrop.

### Cited Findings
**ForbiddenItlwm (retropineaple)** — [repo](https://github.com/retropineaple/ForbiddenItlwm) (415 stars, last push 2026-12-12; per the GitHub API)
- A fork of AirportItlwm that makes macOS's own stack (IO80211Family plus Skywalk) believe it has an AWDL radio. "On a real Mac, Apple's Wi-Fi stack runs most of AWDL itself: elections, timing, service discovery and the data path". The driver supplies the radio work Intel firmware does not do. The approach follows FranciumOS-org/AirPort_RTW89. — [HOW-IT-WORKS.md](https://github.com/retropineaple/ForbiddenItlwm/blob/main/docs/HOW-IT-WORKS.md)
- AX211 is the project's own test card. Users report AX201, AX210, AX200 and AX1690i. AX101 was fixed in 0.7.0-alpha.4. 7000/8000/9000-series cards on 8th/9th-gen boards get Wi-Fi only. — [README](https://github.com/retropineaple/ForbiddenItlwm)
- Measured results (author's AX211, iPhone 11):
  - Mac→iPhone connects in 1–4 s, about 25–27 MB/s (peak 33) from 0.7.0-alpha.4.
  - iPhone→Mac works at about 20 MB/s. Cold connects took 3–10 s up to 0.6.0-beta.4 and about 1–2 s with the 0.7.0-alpha.1 scheduler plus `-btleadvnodupfilter`.
  - iOS version is not stated. iPads are reported by users.
  - Known issue: an occasional failed first iPhone→Mac send (#45, #128). — [README](https://github.com/retropineaple/ForbiddenItlwm); [releases](https://github.com/retropineaple/ForbiddenItlwm/releases)
- Requirements:
  - `ForbiddenItlwm.kext` built for the exact macOS version, plus `BTLEAdvFixup.kext`.
  - Boot arg `-btleadv` (enough from 0.7.0-alpha.2). Instant Hotspot also needs `-btleadvlocalkeys -btleadvirklist`.
  - IntelBTPatcher disabled.
  - No OCLP Modern Wi-Fi patch.
  - The Mac must be joined to a Wi-Fi network; otherwise transfers sit on "Waiting".
  - Per-build gating: AirDrop stays off on unverified builds unless `-itlawdlanybuild` is set. — [README](https://github.com/retropineaple/ForbiddenItlwm); [HOW-IT-WORKS §7](https://github.com/retropineaple/ForbiddenItlwm/blob/main/docs/HOW-IT-WORKS.md)
- Release timeline (dates without year on the page; these are 2026 per repo activity):
  - 0.6.0-beta.3 (21 Nov): Sonoma; iPhones that use only channel 44 are found.
  - 0.7.0-alpha.1 (23 Nov): `itlawdlsched=1` scheduler.
  - 0.7.0-alpha.2 (24 Nov): multipeer Block Ack.
  - 0.7.0-alpha.4 (25 Nov): Block-Ack refill; Mac→iPhone 18→25–27 MB/s.
  - 0.7.0-beta.1 (29 Nov): scheduler and multipeer on by default; fix for the post-boot "Waiting" stall.
  - 0.7.0-beta.2 (03 Dec): peer-cache behaviour like a Broadcom Mac; Instant Hotspot on Tahoe.
  - 0.7.0-beta.3 (07 Dec), 0.7.0-beta.4 (12 Dec): short GI at 80 MHz; Tahoe 26.7.4 25G424 verified; Ventura 13.7.8 experimental, where devices see each other but sends fail. — [releases](https://github.com/retropineaple/ForbiddenItlwm/releases)
- Credits list: laobamac's AirportItlwm 2.4.1 (base), kgp-macPro/AirportItlwm-Tahoe (DMA design), FranciumOS-org/AirPort_RTW89 (approach and wire format), seemoo-lab/owl (frame-format and timing cross-check; "no code copied"), BlueToolFixup and IntelBTPatcher (BT hooks). — [README](https://github.com/retropineaple/ForbiddenItlwm)
- Forks exist under alikaylan, qqaoshi888, blackmailswitch and others, plus Thatisjigen ("MTK Wi-Fi"). Their version numbers differ (0.5.3, 0.6.0-beta.2, 0.7.0-beta.1). — [alikaylan fork](https://github.com/alikaylan/ForbiddenItlwm); [Thatisjigen fork](https://github.com/Thatisjigen/ForbiddenItlwm)

**kgp-macPro / AirportItlwm-Tahoe** — [repo](https://github.com/kgp-macPro/AirportItlwm-Tahoe) (44 stars, pushed 2026-11-22)
- 1.0.0 (2026-09-14, AX210, Tahoe 26.6.2): awdl0 active, IO80211P2PInterface, wifip2pd integration, AirPlay and Screen Mirroring. It explicitly did *not* restore AirDrop. — [itlwm #1062](https://github.com/OpenIntelWireless/itlwm/issues/1062)
- 2026-11-12, BE200, AWDL experimental R25 + BLE-R25-01 (based on BlueToolFixup 2.7.2) + IO80211FamilyLegacy/OCLP:
  - Transfers worked in all four directions, Hackintosh↔MacBook Pro M1 and Hackintosh↔iPhone 18 Pro.
  - Hackintosh on Tahoe 26.7.2 25G332; the MBP on "macOS 27.2.1 (26B131)"; the iPhone on "iOS 27".
  - Key finding: "native BLE advertising initialization could fail despite ordinary Bluetooth functionality. Correcting that path enabled Hackintosh visibility on the Apple devices. Further AWDL peer/cache corrections were followed by successful transfers." — [itlwm #1062](https://github.com/OpenIntelWireless/itlwm/issues/1062)
- 2026-11-17, 2.1.0-beta.1 (R49): bidirectional transfers "on both BE200 and AX210". "AX201 and AX211 paths are included for beta testing; their AirDrop hardware validation remains open." It requires the Ventura Legacy wireless environment, OCLP-CustoMac 3.0.0+ and "infrastructure primary channel 44". Mac-to-Mac is slow or fails at times, and Instant Hotspot is not reliable. — [itlwm #1062](https://github.com/OpenIntelWireless/itlwm/issues/1062); [release v2.1.0-beta.1](https://github.com/kgp-macPro/AirportItlwm-Tahoe/releases/tag/v2.1.0-beta.1)
- 2026-11-19: a modified BlueToolFixup 2.7.6 (`-kgpble`) restores the BLE patches on 26.7.3 and 26.7.4 RC. Bidirectional iPhone transfers were confirmed on both. — [itlwm #1062](https://github.com/OpenIntelWireless/itlwm/issues/1062)

**Ersiter / Eric-AirportItlwm** — [repo](https://github.com/Ersiter/Eric-AirportItlwm) (36 stars, created 2026-10-25, pushed 2026-12-12)
- AirDrop is "In development". On a BE200 with macOS 26.7 the author saw a native peer cache and bidirectional pre-pairing, but "AirDrop lists remain empty". No AirDrop transfer is verified. The only Apple-device result is Instant Hotspot on BE200. The README nonetheless states that on AX cards the design "follow[s] ForbiddenItlwm" and that "AirDrop works both ways on the AX211", which reads as a reference to ForbiddenItlwm's result rather than its own test. Boot arg `-itlawdl`. BE (MLD) cards use a standing P2P GO; AX cards use a standing listener. — [Eric-AirportItlwm README](https://github.com/Ersiter/Eric-AirportItlwm)
- Commit `a452e2d` (2026-11-29), "fix(awdl): repeat multicast data across peer windows". Each multicast (group) AWDL data frame is re-queued up to 3 more times, each 64 TU later (`txRepeatAfter(target, now + 64 * IEEE80211_DUR_TU)` with `txRepeatCount(i) < 3`), so it covers several of the peer's 64-TU slots. Changed files: `AirportItlwmAWDLInterface.cpp` and `AirportItlwmAWDLPlane.cpp/.hpp`. — [commit a452e2d](https://github.com/Ersiter/Eric-AirportItlwm/commit/a452e2d7ed36aba99258d4845c361d798e305a31)

**Other forks**
- Unopcoooo/itlwm ("YammyItlwm" Experimental Beta 1), AC9560, Sequoia 15.8.1 (24H32):
  - Claims both-way transfers between the hackintosh and Apple devices, but describes iPhone interop as limited.
  - Single machine. Exclusive radio: infra Wi-Fi drops during AWDL.
  - Five-minute session cap; a user-space helper toggles sessions from Finder's "Everyone" setting.
  - Built on BrcmPatchRAM plus crazyhulk's BlueToolFixup. Slow, with inconsistent results. — [Unopcoooo/itlwm](https://github.com/Unopcoooo/itlwm)
- crazyhulk/itlwm "AirportItlwm 2.4.0 AWDL (Tahoe) ff8db43", per a search snippet only (the release page returned 404 on fetch; repo created 2026-11-23, description "ax210 黑苹果驱动"):
  - iPhone→Mac transfers reported; Mac→iPhone untested.
  - Needs a patched BlueToolFixup with `-btlfxadvsets`, matching only 26.4.1, because with third-party BT "bluetoothd never advertises over BLE". — [search result: crazyhulk release](https://github.com/crazyhulk/itlwm/releases/tag/v2.4.0-awdl-ff8db43)
- TempTwo/itlwm-AWDL ("AirportItlwm modified to add AWDL/AirDrop support for macOS 15 Sequoia + Intel AX211", v2.4.0-alpha): known only from a search snippet. The repo returns 404 now. — [search result](https://github.com/TempTwo/itlwm-AWDL)
- DexterSLamb/itlwm: an AWDL-restoration fork for Sonoma+ without reducing SIP. It was the base for kgp's private branch, which found it identical to upstream 2.3.0 on the Ventura target. — [itlwm #1062](https://github.com/OpenIntelWireless/itlwm/issues/1062)

**Non-Intel macOS precedent: FranciumOS-org/AirPort_RTW89 (Realtek)** — [README](https://github.com/FranciumOS-org/AirPort_RTW89)
- Claims "AirDrop, both ways, and Handoff" on RTL8852BE/BTE/CE on Tahoe 26.7.x: "the iPhone lists the Mac, transfers go both ways".
- While joined to a network on another channel, the card visits AirDrop's channel (6, 44 or 149) in between.
- Uses the OCLP legacy stack (IOSkywalkFamily, IO80211FamilyLegacy, AMFIPass).
- Requires its BroadTek.kext Bluetooth plugin: "without it the iPhone never lists the Mac". Not on RTL8851BE/8852AE, which have no channel contexts for it.

### Inferences
- There are two architectures:
  - ForbiddenItlwm uses the *native* Tahoe/Sequoia WCL IO80211Family. It needs a vtable-exact `ItlAWDLInterface` (568 slots on Tahoe 25G241) and therefore a build per macOS version.
  - kgp/RTW89 use the *OCLP-restored Ventura legacy* stack.
  - Mixing the two (e.g. ForbiddenItlwm with the OCLP Modern Wi-Fi patch) is explicitly unsupported.
- Every working path needed a Bluetooth-side patch so that `bluetoothd` actually does extended LE advertising on a non-Apple controller: BTLEAdvFixup, BLE-R25-01/BlueToolFixup 2.7.6 `-kgpble`, BroadTek, or crazyhulk `-btlfxadvsets`. Several authors identify this as the gate for "iPhone lists the Mac".

### Gaps
- No source lists exact iOS versions tested for ForbiddenItlwm. kgp reports "iOS 27" on an iPhone 18 Pro, which cannot be checked.
- No independent reproduction of kgp's AX210 or BE200 claims was found. AX211 AirDrop on AirportItlwm-Tahoe is explicitly unvalidated.
- The crazyhulk and TempTwo pages could not be fetched (404), so their content is unverified.

## 3. seemoo-lab OWL / OpenDrop, papers, and the 2026 Linux successor Owly

### Takeaway
Upstream seemoo-lab OWL and OpenDrop are effectively dormant: their only 2026 commits are README/link changes, and the last code fix was 2022-01-29. Active work moved to t4t5/owly (formerly omdrop-owl). Owly is a Rust rewrite (v0.4.0, 2026-10-21; v0.5.0, 2026-12-02) with a written AirDrop/AWDL spec. It reports AX211 working with iPhones in "exclusive" mode, and AX211 `8086:51f0` in "concurrent" mode, under Linux iwlwifi.

### Cited Findings
- seemoo-lab/owl commits: 2026-10-12 "Update README.md", 2026-08-17 "Removed link to the deprecated owlink website", 2022-01-29 "Fix possible buffer overread in wlan string". seemoo-lab/opendrop: 2026-08-17 README/setup.py link removals, 2024-06-11 CITATION.cff. — [owl commits](https://github.com/seemoo-lab/owl/commits/master); [opendrop commits](https://github.com/seemoo-lab/opendrop/commits/master)
- OWL is an AWDL implementation in C for Linux/macOS. It needs monitor mode plus frame injection, creates an `awdl0` virtual interface carrying IPv6, and is paired with OpenDrop for AirDrop. — [owl README](https://github.com/seemoo-lab/owl/blob/master/README.md)
- Papers: Stute, Kreitschmann, Hollick, "One Billion Apples' Secret Sauce: Recipe for the Apple Wireless Direct Link Ad hoc Protocol", MobiCom 2018. Stute et al., "A Billion Open Interfaces for Eve and Mallory: MitM, DoS, and Tracking Attacks on iOS and macOS Through AWDL", USENIX Security 2019. Also listed as Owly spec sources: "Disrupting Continuity…" (USENIX Sec 2021), PrivateDrop (USENIX Sec 2021), Martin et al. PETS 2019, and Ale Ebrahim & Tippenhauer, "Protocol Prying…" (CISPA 2026; artifact zenodo 20442029, which documents a third-party sender that iOS 18.1 accepted). — [arXiv 1808.03156 (MobiCom'18)](https://arxiv.org/abs/1808.03156v1); [Owly open-questions.md sources](https://github.com/t4t5/owly/blob/main/docs/open-questions.md)
- t4t5/owly ("airdrop for non-apple devices", about 3.5k stars, pushed 2026-12-08). It began as omdrop-owl, a patched OWL daemon: v0.1.0 on 2026-10-12, then the v0.4.0 Rust rewrite on 2026-10-21. — [owly releases](https://github.com/t4t5/owly/releases)
- Owly AX211 results (hardware table):
  - "✅ Exclusive; concurrent on `8086:51f0`".
  - Tested on a ThinkPad X1 (8086:51f1), XPS 9320 (51f0), Legion Pro 7 (7a70) and a TUXEDO InfinityBook Arrow Lake (8086:7740, Kubuntu 26.04.1).
  - AX200, AX201, AX210, 9260, 9560 and BE200 work in exclusive mode. 7265, 3168, 8260 and 8265 fail with firmware asserts or resets. — [owly README](https://github.com/t4t5/owly)
- Owly modes:
  - **Exclusive:** for cards that "can't inject while connected, such as every Intel card tested". Wi-Fi goes down, and an IBSS (ad-hoc) cell on AWDL's BSSID ACKs the phone's frames. "Intel cards go straight to 6, the only channel where a phone has used their cell". This mode is slow: "a 2.4 MB photo takes 10–17 s on an AX201".
  - **Concurrent:** for AX211 `8086:51f0` (PR #135, v0.5.0). The station stays connected, and a P2P GO `owlygo0` on channel 6 ACKs the phone's frames.
  - **Shared:** for mt76, rtw89 and ath9k. The AP must be on 6, 44 or 149, and the monitor interface injects using the station MAC. — [owly README](https://github.com/t4t5/owly); [v0.5.0 release](https://github.com/t4t5/owly/releases/tag/v0.5.0)
- iOS compatibility: Owly's v0.4.3/v0.5.0 notes cover "upload, timeout and BLE details seen from an iPhone", "Decline /Ask with 401, which iPhones show right away" and "Preserve AWDL slot phase at driver startup" (PR #147). The CISPA artifact documents iOS 18.1 accepting a third-party sender. No explicit iOS 17/18/26 matrix was found for upstream OWL. — [owly releases](https://github.com/t4t5/owly/releases); [owly open-questions.md](https://github.com/t4t5/owly/blob/main/docs/open-questions.md)

### Inferences
- Owly's Intel lesson applies directly to a macOS driver. Mainline iwlwifi cannot inject while associated, so Linux falls back to IBSS on ch6 or a P2P GO on ch6 (AX211 only). The macOS forks get past this because they talk to the firmware directly with a second MAC context and session protection.
- An AX211 on Linux reaching iPhones only on channel 6 is consistent with ForbiddenItlwm's note that ch6 "works but is slow: the iPhone spends few slots there".

### Gaps
- There is no published OWL or OpenDrop compatibility statement for iOS 17/18/26/27. Owly's README has no iOS version matrix.

## 4. Techniques: sync/election, channel sequence, AWs, SUI/service records, unicast/ACK, multicast/mDNS, infra/AWDL scheduling

### Takeaway
The working implementations converge on these rules:
1. A 16-slot channel sequence, 64 TU per slot, with social channels 6/44/149.
2. Advertise only the slots you really serve, with 0 for the rest, and never 0 in entry 0.
3. Send unicast only inside the peer's AW on a shared channel, with guards.
4. Repeat multicast mDNS announcements across slots, or carry the records in the Service Response TLV inside MI frames.
5. ACK the peer's frames from a MAC context that carries the AWDL address.
6. Feed Apple's peer manager real RSSI and keep its peer cache alive.

### Cited Findings
**Frame format and TLVs** (Owly spec, assembled from the papers plus captures)
- All AWDL frames use BSSID `XX:XX:XX:XX:XX:XX`. The action frame header is category 127, OUI 00:17:f2, type 8, a version byte, subtype 0=PSF / 3=MIF, then phy_tx and target_tx µs timestamps. TLVs are type u8, length u16. Unknown TLVs must be skipped. Accept fewer than 3 bytes of trailing zero padding. — [Owly SPEC §3](https://github.com/t4t5/owly/blob/main/docs/SPEC.md)
- A PSF carries TLVs 4, 5, 18, 24, 6, 7, 12, 21 in that order. A MIF adds 16 (ARPA/hostname) after 7. TLV 2 = Service Response (mDNS records), 20 = Sync Tree, 22 = Bloom Filter; the layouts of 2, 20 and 22 are not publicly defined (Owly open question 11). — [Owly SPEC](https://github.com/t4t5/owly/blob/main/docs/SPEC.md); [open-questions](https://github.com/t4t5/owly/blob/main/docs/open-questions.md)
- Sync Parameters (4) values:
  - AW period 16 TU; action frame period 110 TU; extended/common AW length 16.
  - Presence mode 4 (AWs per slot).
  - Next AW sequence number; TX down-counter (TU to the next slot boundary); master address; embedded channel sequence.
  - "A reader needs only offsets 0–30." — [Owly SPEC](https://github.com/t4t5/owly/blob/main/docs/SPEC.md)
- Election: nodes elect a sync master by metric, with a counter to break ties. Start with metric 60, counter 0. A node that can't follow the master may raise its metric to win. Election v2 (TLV 24) holds the master/sync address, master counter, distance, master metric, own metric and own counter. Ignore TLV 5 from peers that send 24. A peer becomes valid only after a MIF plus a Version TLV with a nonzero version and device class (1 macOS, 2 iOS, 8 tvOS). Drop it after 5 s of silence; data frames count as hearing it. — [Owly SPEC §3.3](https://github.com/t4t5/owly/blob/main/docs/SPEC.md)
- Channel Sequence (18):
  - 16 slots (count−1 = 15); step count 3 (four AWs per slot); fill 0xffff.
  - Encodings: simple (1 byte), legacy (flags+chan), opclass (chan+opclass). Channel 0 means not present.
  - "Social channels are 6, 44 and 149… peers can only exchange data in slots where both are on the same channel."
  - "A node MUST advertise, in each slot, only the channel it'll actually be on… A peer sends into a slot it believes is shared, so a slot advertised but not served loses its frames." — [Owly SPEC §3.4](https://github.com/t4t5/owly/blob/main/docs/SPEC.md)
- Entry-0 rule from ForbiddenItlwm 0.7.0-beta.1: slots spent on the Mac's infra channel are advertised as `00 00`, "as an iPhone marks its own", *except entry 0*, which carries macOS's channel, "because Apple's `updateAwdlChanSeq` rejects `00 00` in entry 0 and drops the whole action frame". Release note: "an iPhone drops the whole action frame when entry 0 is 0". — [HOW-IT-WORKS §3b](https://github.com/retropineaple/ForbiddenItlwm/blob/main/docs/HOW-IT-WORKS.md); [releases](https://github.com/retropineaple/ForbiddenItlwm/releases)
- Service Parameters (6): reserved(3), SUI(2), bitmask(4). Owly sends zeros. "A changed SUI makes peers flush their mDNS caches." — [Owly SPEC](https://github.com/t4t5/owly/blob/main/docs/SPEC.md)
- Data Path State (12): flags 0x0100 country, 0x0200 social channel map (0x1=ch6, 0x2=ch44, 0x4=ch149), 0x0001 infra BSSID+channel, 0x0002 infra addr, 0x0004 AWDL addr. Owly announces AWDL version 3.4, HT cap 0x11ce, A-MPDU params 0x1b, and DPS flags 0x8f24 with country `X0\0`. — [Owly SPEC](https://github.com/t4t5/owly/blob/main/docs/SPEC.md); [Owly implementation.md](https://github.com/t4t5/owly/blob/main/docs/implementation.md)

**How iPhones spend slots, and the effect on speed** (ForbiddenItlwm measurements)
- The iPhone gives AWDL about 15/16 slots on the listener channel when it is unassociated or associated on 149 (about 22 MB/s), about 11 slots when it is on a quiet network on another channel (15 MB/s), and about 7 slots on a busy one (6 MB/s). Ch6 gets few slots. Apple devices spend one slot on ch6. — [HOW-IT-WORKS](https://github.com/retropineaple/ForbiddenItlwm/blob/main/docs/HOW-IT-WORKS.md)
- 5 GHz channel choice: 149 or 44, by country rules. Follow the iPhone's channel from its sequence (take 44 if it uses 44, else 149), ignoring slots it gives to its own infra. Intel firmware starts in world mode, where 5 GHz is passive. The driver uses beacon hints and the iwlwifi-style "concurrent IR" relaxation within the same channel group. — [HOW-IT-WORKS §6](https://github.com/retropineaple/ForbiddenItlwm/blob/main/docs/HOW-IT-WORKS.md)
- If the Mac's infra is on DFS 52–144 and the listener shares that channel, "no Apple device looks for AirDrop, so nothing is found" (#63). — [TROUBLESHOOTING](https://github.com/retropineaple/ForbiddenItlwm/blob/main/docs/TROUBLESHOOTING.md)

**Timing / AW / unicast / ACK**
- "Unicast data MUST be sent only inside a shared AW, keeping clear of a 3 TU guard at the window edges. Multicast keeps a 16 TU guard and goes in slots 0 and 10." A fixed-channel node sends multicast in any slot it serves. — [Owly SPEC AWDL-16](https://github.com/t4t5/owly/blob/main/docs/SPEC.md)
- ForbiddenItlwm's "send gate": frames for the iPhone go out only while it is on the listener channel, and only at the start of its AWs while it is idle. Before the gate, frames were lost and QUIC throttled itself. While the iPhone is away, its firmware station queue is paused. — [HOW-IT-WORKS §3](https://github.com/retropineaple/ForbiddenItlwm/blob/main/docs/HOW-IT-WORKS.md)
- "ACKs must match the MAC context's address. The listener carries the AWDL address so the firmware credits the peer's ACKs." Firmware TX status for broadcasts only means the frame left the queue. "The firmware gives a listener context group data only in promiscuous mode." "`LOW_LATENCY_CMD` fails on the AX211's firmware and takes Wi-Fi down." "Cross-band retunes on a live binding crash the firmware." Unicast to the Mac on ch6 cannot be ACKed. — [HOW-IT-WORKS](https://github.com/retropineaple/ForbiddenItlwm/blob/main/docs/HOW-IT-WORKS.md)
- Block Ack: accept the peer's ADDBA (window up to 64, immediate BA). With it, uploads are "several times faster" (Owly AWDL-15). ForbiddenItlwm negotiates BA with the iPhone and sends A-MPDU at VHT80 2SS. From 0.7.0-beta.1 each Apple device gets its own firmware station, up to 11 on AX211. The awdl0 TX pool is 2048 packets; 128 caused stalls because the flowswitch drops silently. — [Owly SPEC](https://github.com/t4t5/owly/blob/main/docs/SPEC.md); [HOW-IT-WORKS §4](https://github.com/retropineaple/ForbiddenItlwm/blob/main/docs/HOW-IT-WORKS.md)
- Owly holds early TCP SYNs for up to 2 s until the peer is valid and has a neighbor entry. It sends ICMPv6 echo to each peer every 3 s so that Apple peers learn its neighbor entry. Peers derive the link-local IPv6 address from the AWDL MAC (modified EUI-64); there is no ND over the air. — [Owly SPEC AWDL-18, NET-1/2](https://github.com/t4t5/owly/blob/main/docs/SPEC.md); [implementation.md OWLY-2](https://github.com/t4t5/owly/blob/main/docs/implementation.md)

**Service discovery (MI/SUI/mDNS)**
- "AWDL services travel two ways: as service-response records (TLV type 2) in MI frames, and as ordinary multicast mDNS over awdl0. Both matter for discovery, and which reaches the iPhone first decided the failed first send." Names in the TLVs are DNS-compressed (`c0 07` = `_airdrop._tcp.local`). — [HOW-IT-WORKS](https://github.com/retropineaple/ForbiddenItlwm/blob/main/docs/HOW-IT-WORKS.md)
- In ForbiddenItlwm, macOS's peer manager pushes the "MI" frame template (Mac name plus services) via `setAWDL_*`. The driver sends sync frames from it every 110 TU. Flags: `-itlawdlsvcmerge` merges service records, `-itlawdlmitx` copies the MI announcement, and `-itlawdlawsync` times frames to the iPhone's AWs. Without `-itlawdlmitx`, everything looks healthy and the iPhone hears the Mac, "but never learns it offers AirDrop". — [HOW-IT-WORKS §2](https://github.com/retropineaple/ForbiddenItlwm/blob/main/docs/HOW-IT-WORKS.md); [TROUBLESHOOTING](https://github.com/retropineaple/ForbiddenItlwm/blob/main/docs/TROUBLESHOOTING.md)
- Owly (no TLV 2) must repeat its unsolicited mDNS announcement in bursts for the whole session: 3 copies 50 ms apart every 3 s in shared mode, or 64 copies 16.4 ms apart in fixed mode. "An iPhone's mDNS doesn't reach a Linux node's awdl0", so the Owly sender also probes `/Discover` on port 8770 at each AWDL peer's link-local address. — [Owly implementation.md](https://github.com/t4t5/owly/blob/main/docs/implementation.md); [SPEC MDNS-7, DISC-5](https://github.com/t4t5/owly/blob/main/docs/SPEC.md)
- Eric-AirportItlwm's equivalent is to repeat each multicast data frame 3× at 64 TU spacing (commit a452e2d). — [commit](https://github.com/Ersiter/Eric-AirportItlwm/commit/a452e2d7ed36aba99258d4845c361d798e305a31)
- Peer creation in Apple's peer manager needs real RSSI in the RX metadata (offset 0x2c on Sequoia/Sonoma); with 0, no peer is added. — [HOW-IT-WORKS](https://github.com/retropineaple/ForbiddenItlwm/blob/main/docs/HOW-IT-WORKS.md)

**Infra plus AWDL on one radio (how a real Mac does it, and how the forks emulate it)**
- On a real Mac, IO80211's peer manager plans 16 slots of 64 TU (about 65 ms) across AirDrop, the Mac's Wi-Fi and channel 6, and hands the sequence to the driver. The Broadcom chip retunes per slot. ForbiddenItlwm `itlawdlsched=1` follows this plan: a P2P Device context requests firmware *session protection* 12 ms (`itlschedlead`) before each run of AWDL slots, plus a ch6 context for the ch6 slot. "the Intel firmware has no AWDL scheduler". The driver syncs to the master macOS elects. It posts AW start/end events, peer-cache control, AWDL packet counters (via `getPeerManager()`) and per-class infra traffic counts that macOS samples before each AW. — [HOW-IT-WORKS §3b](https://github.com/retropineaple/ForbiddenItlwm/blob/main/docs/HOW-IT-WORKS.md)
- Eric-AirportItlwm: AX cards use a "standing listener" with its own channel context. BE/MLD cards use a standing P2P GO with separate management, multicast and peer queues. AWs reserve home-channel time for infra. "Every Intel card except the AX411 has a single radio". — [Eric-AirportItlwm](https://github.com/Ersiter/Eric-AirportItlwm)
- kgp AirportItlwm-Tahoe beta requires infra primary channel 44, i.e. the infra and AWDL channels coincide. — [itlwm #1062](https://github.com/OpenIntelWireless/itlwm/issues/1062)

**Bluetooth LE side (gate for iPhone→Mac discovery)**
- "`bluetoothd` only turns on extended LE advertising after chip checks that a third-party controller fails, so on an Intel controller the Mac never advertises AirDrop." BTLEAdvFixup patches bluetoothd pages in memory, preserving APFS block verification, and fixes HCI random addresses.
- `-btleadvnodupfilter` stops Intel's address-only duplicate filter from hiding the iPhone's changed advertisement for up to about 10 s.
- After a BT toggle, chip id 0 gets 0 advertising sets, so bluetoothd restarts (reason 654); a patch fixes this.
- The Intel controller has only one legacy advertising set. While AirDrop browses, it is taken from Universal Clipboard (#65). — [HOW-IT-WORKS §5](https://github.com/retropineaple/ForbiddenItlwm/blob/main/docs/HOW-IT-WORKS.md); [TROUBLESHOOTING](https://github.com/retropineaple/ForbiddenItlwm/blob/main/docs/TROUBLESHOOTING.md)
- Identity prerequisites for "iPhone lists the Mac":
  - An empty PlatformInfo→Generic serial means Apple's identity service never registers, so "AirDrop drops the devices it finds: nothing is listed on either side". `rapportd` then logs `Failed to get self IDS Correlation Identifier`.
  - On Tahoe, en0 LinkQuality stays "off" (−2) unless the driver reports LQM. That blocks apsd/push, which AirDrop between own devices relies on.
  - Turning iMessage off and on on the iPhone, or Reset Network Settings, recovered a stuck iPhone that no longer listed the Mac. — [TROUBLESHOOTING](https://github.com/retropineaple/ForbiddenItlwm/blob/main/docs/TROUBLESHOOTING.md); [HOW-IT-WORKS §8](https://github.com/retropineaple/ForbiddenItlwm/blob/main/docs/HOW-IT-WORKS.md)
- VPN/TUN apps can capture fe80::/10 AirDrop traffic: devices show but transfers fail. — [TROUBLESHOOTING](https://github.com/retropineaple/ForbiddenItlwm/blob/main/docs/TROUBLESHOOTING.md)

### Inferences
- For "iPhone can't see AX211 Mac", the documented failure points are, in order:
  1. BLE extended advertising not running (BTLEAdvFixup or equivalent not matching the bluetoothd build).
  2. MI/service announcement not transmitted (the `-itlawdlmitx` equivalent), or `updateAwdlChanSeq` dropping frames because entry 0 = 0.
  3. Advertised slots not actually served, or a channel mismatch (DFS infra, 44 vs 149).
  4. Peer manager rejecting peers (RSSI 0).
  5. Identity/IDS/LQM/serial problems.
  6. A stuck iPhone.

  The first four are driver-side; the last two are system-side.
- The user's "AirDrop code shown, authentication stuck" symptom is past discovery (BLE plus AWDL already worked). None of these sources documents that exact stage. The closest documented causes are the identity/IDS (serial/ROM, iMessage registration) and VPN/TUN items above. This is an inference.

### Gaps
- The layout of the Service Response TLV (2), the semantics of the SUI increment beyond "changed SUI flushes mDNS caches", the Sync Tree (20) and the Bloom Filter (22) are not publicly specified (Owly open question 11).
- No source gives an exact AW timing within a slot beyond AW = 16 TU, 4 AWs per slot and 110 TU PSF spacing.

## 5. Linux iwlwifi / mt76 / ath / rtw AWDL work and Wireshark

### Takeaway
On Linux, AWDL works through monitor-mode injection on mac80211 drivers (mt76, rtw88/89, ath9k). For Intel it needs workarounds that replace injection-while-associated: IBSS on ch6, or a P2P GO on ch6 for the AX211. No in-kernel AWDL driver exists in iwlwifi, mt76 or ath.

### Cited Findings
- Owly hardware table:
  - Shared mode works on MT7925, RTL8851BE/8852AE/8852BE/8852CE, AR9287 and AR9271 (opt-in).
  - Exclusive mode works on Intel 9260/9560/AX200/AX201/AX210/AX211/BE200/BE (Panther Lake), RTL8822BE, RTL8922AE and MT7612U.
  - Failures: MT7927 (receive times out), RTL8821CE (syncs, no transfer), WCN6855 (no monitor interface), WCN7850 (receives nothing), Intel 7265/3168 (firmware assert on ad-hoc), 8260/8265 (firmware reset). — [owly README](https://github.com/t4t5/owly)
- Intel-specific Owly fixes: "Intel exclusive mode: stop losing ACKs and peers mid-transfer, start faster" (omdrop-owl PR #11, v0.1.0). "Implement experimental concurrent mode for 8086:51f0 (AX211)" (PR #135, v0.5.0). "Preserve AWDL slot phase at driver startup" (PR #147). Owly also handles world regdomain/no-IR: without a country, cfg80211 beacon hints lift no-IR, but "a phone doesn't come to a node there", so 5 GHz is left out. — [owly releases](https://github.com/t4t5/owly/releases); [implementation.md](https://github.com/t4t5/owly/blob/main/docs/implementation.md)
- Fuzzing caution: current iOS/macOS `sharingd` hits `fatalError` on an unknown HTTP path and crashes on malformed plists/HTTP. That takes down AirDrop, Handoff and Universal Clipboard until launchd restarts it. — [Owly implementation.md](https://github.com/t4t5/owly/blob/main/docs/implementation.md)

### Inferences
- Owly's channel-6-only result for Intel IBSS, and its concurrent mode on AX211 via a P2P GO on ch6, show that AX211 firmware supports a second channel context next to the station. ForbiddenItlwm exploits the same capability on macOS (a listener context on 149/44 plus session protection).

### Gaps
- Wireshark's AWDL dissector (packet-awdl, contributed by the OWL authors around 2018) was not fetched in this session, so its current field coverage for TLVs 2, 20 and 22 is unverified.
- No ath10k/ath11k AWDL success was found. Owly records WCN6855 and WCN7850 as failing.
