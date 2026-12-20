# macOS Continuity on Intel BT/Wi-Fi hackintoshes (Sonoma 14 / Sequoia 15 / Tahoe 26), as of 2026-12-15

Scope: Intel CNVi/PCIe AX2xx/BE2xx (e.g. AX211, BT USB 8087:0033) with OpenIntelWireless itlwm/AirportItlwm + IntelBluetoothFirmware, compared with Broadcom alternatives; plus iMessage/FaceTime (IDS) sign-in. Most hackintosh sources are forum posts, forks and READMEs. Many GitHub release pages show day and month but no year, and those dates are marked "year not shown".

## 1. Per-feature requirements (Apple) and Intel-hackintosh status

### Takeaway
Apple's official requirements list only device and OS versions. On an Intel BT + AirportItlwm hackintosh, upstream OpenIntelWireless only claims Handoff and Universal Clipboard. AirDrop, AirPlay to Mac and Handoff on Tahoe exist only through third-party (kgp) AirportItlwm-Tahoe/OCLP-CustoMac forks, and their status ranges from beta to self-reported. iPhone Mirroring is hard-gated to Apple silicon or T2 Macs.

### Cited Findings
Apple requirements (support.apple.com/108046):
- **Handoff:** macOS 10.10+ on "MacBook (2015) or later… other Macs from 2012 or later". Handing off FaceTime calls needs macOS 13+ and iOS 16+ — [Apple Continuity requirements](https://support.apple.com/en-us/108046)
- **Universal Clipboard:** macOS 10.12+. Copying whole files between Macs needs 10.13+ — [Apple](https://support.apple.com/en-us/108046)
- **AirPlay to Mac:** macOS 12+ on Macs from 2018 or later (iMac Pro, Mac mini 2020). AirPlay Receiver must be on — [Apple](https://support.apple.com/en-us/108046)
- **Auto Unlock:** macOS 10.13+ (Macs 2013+), watchOS 3+. Approving admin requests needs watchOS 6+ and macOS 10.15+ — [Apple](https://support.apple.com/en-us/108046)
- **Continuity Camera (webcam):** macOS 13+ on all Macs, iPhone XR+ on iOS 16+. Photo and scan capture needs macOS 10.14+ — [Apple](https://support.apple.com/en-us/108046)
- **Continuity Sketch/Markup:** macOS 10.15+ and iOS 13+ — [Apple](https://support.apple.com/en-us/108046)
- **Instant Hotspot:** macOS 10.10+. The iPhone needs a carrier plan with Personal Hotspot — [Apple](https://support.apple.com/en-us/108046)
- **iPhone Cellular Calls:** macOS 10.10+, all Macs. Apple states the devices must be "on the same network" as the iPhone — [Apple](https://support.apple.com/en-us/108046)
- **Text Message Forwarding:** macOS 10.10+, all Macs — [Apple](https://support.apple.com/en-us/108046)
- **iPhone Mirroring:** macOS 15+ on "a Mac with Apple silicon or a Mac with the Apple T2 Security Chip", iOS 18+ — [Apple](https://support.apple.com/en-us/108046)
- **Sidecar:** macOS 10.15+ on "MacBook Air (2018) or later… other Macs from 2016 or later" — [Apple](https://support.apple.com/en-us/108046)
- **Universal Control:** macOS 12.4+ on Macs from 2016 or later — [Apple](https://support.apple.com/en-us/108046)
- **AirDrop:** the page gives no device or OS list, only per-device guides — [Apple](https://support.apple.com/en-us/108046)
- Apple's page does not list Apple Account, Bluetooth or Wi-Fi prerequisites per feature (the WebFetch summary confirmed this) — [Apple](https://support.apple.com/en-us/108046)

Intel (OpenIntelWireless upstream):
- itlwm FAQ: "Only Handoff and Universal Clipboard works with AirportItlwm, other features are not supported". AirDrop is not supported. "Handoff only works in one direction in macOS Monterey and newer (from mobile devices to Mac)". Instant Hotspot is recognized only if the iPhone hotspot is already on — [itlwm FAQ](https://openintelwireless.github.io/itlwm/FAQ.html)
- itlwm.kext uses IOEthernetController (Ethernet), so Find My and Location do not work with it. AirportItlwm uses IO80211Family, which gives the native Wi-Fi menu "with limited continuity features" — [itlwm FAQ](https://openintelwireless.github.io/itlwm/FAQ.html)
- itlwm release history: v1.1.0 says AirportItlwm supports Handoff and Universal Clipboard and that Instant Hotspot may fail. v1.2.0 says "Support AWDL service initialization (no further services available)". v2.2.0 says Handoff is disabled on Ventura. v2.3.0 (latest upstream, "09 Jun", year not shown, Sonoma 14 era) says iMessage won't work out of the box with AirportItlwm and recommends itlwm or a built-in NIC as the primary interface. Upstream does not mention Sequoia or Tahoe — [itlwm releases](https://github.com/OpenIntelWireless/itlwm/releases)
- IntelBluetoothFirmware FAQ: "Fixes for Continuity features and other issues are not planned" — [IBF FAQ](https://openintelwireless.github.io/IntelBluetoothFirmware/FAQ.html)

Intel via third-party kgp forks (Tahoe 26):
- The kgp OCLP-CustoMac fork thread was started 2025-12-04 and updated through 2026; it lists builds 26.0 through 26.6.2 and the 26.7 RC. For the reference AX210 (using AirportItlwm-Tahoe 1.0.0), it reports Wi-Fi, AirPlay, Screen Mirroring and Handoff working. It "explicitly does not claim bidirectional AirDrop, Personal Hotspot or Continuity Camera for Intel" — [InsanelyMac 362042](https://www.insanelymac.com/forum/topic/362042-experimental-fork-of-oclp-300-nightly-%E2%80%93-modern-wi-fi-awdl-and-applehda-fully-working-under-tahoe/)
- In the AirportItlwm-Tahoe thread (kgp), the title lists BE200, AX210, AX201 and AX211. The author reports bidirectional AirDrop on BE200 and AX210, which is more consistent with iPhones than Mac-to-Mac. **AX211 and AX201 are beta, and "AirDrop hardware validation is still open"**. Instant Hotspot is unreliable (BLE setup and WLAN scan/match failures). Continuity Camera, Find My and Hotspot are not established. Handoff, Universal Clipboard, Sidecar and iMessage are not covered. 6 GHz, EHT, MLO and 320 MHz are unsupported — [InsanelyMac 363194](https://www.insanelymac.com/forum/topic/363194-airportitlwm-tahoe-100-%E2%80%93-intel-wi-fi-with-applevtdiommu-and-awdl-baseline-support-on-macos-tahoe/)
- AirDrop beta requirements in the same thread: OCLP-CustoMac 3.0.0+ with matching "Ventura Legacy wireless" root patches ("installing the kext alone isn't enough"). Infrastructure Wi-Fi must be on **5 GHz channel 44**, because the AWDL context uses ch44 at 20 MHz. HE must run without beamforming, with boot-args `-itlwmhe -itlwm-awdl -itlwmbeawdldpnoinfra -kgpble` and `-itlwmbf` left off at first. Ethernet should be disabled on both Macs during AirDrop tests. Bluetooth uses the project-modified BlueToolFixup 2.7.5 (2.7.6 hotfix for 26.7.3/26.7.4 RC) with IntelBluetoothFirmware 2.5.3 and IntelBTPatcher 2.5.3. The first post is dated "September 14", with updates through "November 19" (year not shown; probably 2026) — [InsanelyMac 363194](https://www.insanelymac.com/forum/topic/363194-airportitlwm-tahoe-100-%E2%80%93-intel-wi-fi-with-applevtdiommu-and-awdl-baseline-support-on-macos-tahoe/)
- The fetched portion (the first ~100k of 205k characters) contains no reports of AirDrop pairing or authentication hanging specifically. The nearest are Mac-to-Mac attempts that are "delayed or fail" — [InsanelyMac 363194](https://www.insanelymac.com/forum/topic/363194-airportitlwm-tahoe-100-%E2%80%93-intel-wi-fi-with-applevtdiommu-and-awdl-baseline-support-on-macos-tahoe/)
- Sonoma reAWDL AirportItlwm thread: AX210 peer-to-peer AirPlay was demonstrated. One tester lists "Full AirDrop transfer ❌" — [InsanelyMac 363255](https://www.insanelymac.com/forum/topic/363255-reawdl-airportilwm-for-somona-ax210-peer-to-peer-airplay-demonstrated-increased-performance/)
- A Sequoia 15.4 r/hackintosh post (2025-04) reports itlwm + HeliPort with working iServices but **not** AirDrop — [r/hackintosh mirror](https://reddit.birdcat.cafe/r/hackintosh/comments/1jxiy1r/sequoia_154_success_w_airdrop_and_iservices); a separate AirportItlwm-for-Sequoia thread exists — [InsanelyMac 363312](https://www.insanelymac.com/forum/topic/363312-airportitlwm-for-macos-sequoia/)
- The Surface Laptop 3 OpenCore repo says AirportItlwm on Sequoia and Tahoe needs root patches from Laobamac's OCLP-Mod — [jlempen/Surface-Laptop-3-OpenCore](https://github.com/jlempen/Surface-Laptop-3-OpenCore)

### Inferences
- Per-feature verdict for Intel AX211 + AirportItlwm on Tahoe. These are inferred from the sources above.
  - **Handoff:** works, mostly iPhone→Mac.
  - **Universal Clipboard:** works for small items.
  - **AirDrop:** beta, AX211 not validated.
  - **AirPlay to Mac:** reported working with kgp builds. Note also that Apple's model list (2018+) is satisfied by MacBookPro16,x and similar SMBIOS.
  - **Instant Hotspot:** unreliable.
  - **Continuity Camera:** not established.
  - **Sidecar (wireless):** no source. Wired USB Sidecar may work independently of Wi-Fi, but this is unverified.
  - **iPhone Mirroring:** not possible. It is gated to Apple silicon or T2, and hackintosh SMBIOS cannot provide a T2.
  - **Auto Unlock / Approve with Watch:** no Intel success report found. Not supported on Intel per the upstream FAQ ("other features are not supported").
  - **Continuity Markup/Sketch:** relies on the same Handoff/Continuity channel. No Intel report found.
  - **Calls/SMS relay:** these ride on IDS/iMessage registration, not AWDL. They work if iMessage/FaceTime registers and the devices are on the same network.
- A "code shown, then authentication stuck" AirDrop symptom fits the kgp thread's report that BLE discovery works but the AWDL/TLS data path is unreliable. The data path is very sensitive to the infrastructure channel (needs 5 GHz ch44), beamforming and HE flags, and to Ethernet being active.

### Gaps
- I found no source for Auto Unlock, Sidecar, Continuity Camera, Markup or Sketch on Intel. Silence is not proof of failure.
- The second half of the 363194 and 362042 threads was not read (character limit), so later AX211 AirDrop reports may exist there.
- The iOS 26 "AirDrop code" (unknown-contact) flow and its authentication step on hackintosh were not researched.

## 2. Intel Bluetooth stack on macOS 14–26 (versions, boot-args, BLE)

### Takeaway
The stack is BlueToolFixup (acidanthera BrcmPatchRAM) + IntelBluetoothFirmware + IntelBTPatcher. IntelBluetoothInjector must not be used on Monterey+. Tahoe 26 additionally needs `-ibtcompatbeta` according to Dortania. The kgp Tahoe AirDrop path uses a project-modified BlueToolFixup 2.7.5/2.7.6 with IBF/IBTPatcher 2.5.3 and adds `-kgpble`.

### Cited Findings
- Monterey+ setup: IntelBTPatcher (Lilu ≥1.6.2) plus IntelBluetoothFirmware ≥2.2.0 plus BlueToolFixup from acidanthera/BrcmPatchRAM. "Do NOT use [IntelBluetoothInjector] on macOS Monterey and newer". IntelBTPatcher is a "Workaround for a bug in bluetoothd by initializing the bluetooth module properly" — [IBF FAQ](https://openintelwireless.github.io/IntelBluetoothFirmware/FAQ.html)
- IntelBluetoothFirmware GitHub releases (page dates show no year):
  - v2.4.0 ("27 Feb", latest on the page) adds BE200/BE202/AX101 and updates gen3 firmware.
  - v2.3.0 adds Sonoma support and fixes an IntelBTPatcher crash.
  - v2.2.0 introduces IntelBTPatcher.
  - v2.1.0 adds AX210/AX211/AX411 firmware.
  - v2.0.0 adds AX210 0x0032/0x0033 — [IBF releases](https://github.com/OpenIntelWireless/IntelBluetoothFirmware/releases)
- Version conflict: the kgp thread cites IntelBluetoothFirmware/IntelBTPatcher **2.5.1** and **2.5.3** as "original", which is newer than the 2.4.0 the WebFetch saw as "Latest". Either the releases page was cached or partial, or the 2.5.x builds came from another channel — [InsanelyMac 363194](https://www.insanelymac.com/forum/topic/363194-airportitlwm-tahoe-100-%E2%80%93-intel-wi-fi-with-applevtdiommu-and-awdl-baseline-support-on-macos-tahoe/) vs [IBF releases](https://github.com/OpenIntelWireless/IntelBluetoothFirmware/releases)
- Dortania Tahoe page: "On macOS 26, you need the `-ibtcompatbeta` boot argument to use Intel Bluetooth". The page does not mention BlueToolFixup, AirportItlwm or Continuity — [Dortania Tahoe](https://dortania.github.io/OpenCore-Install-Guide/extras/tahoe.html)
- An InsanelyMac post (May–June 2024) reports Intel BT working on Sonoma and Sequoia with BlueToolFixup + IntelBluetoothFirmware and without IntelBTPatcher — [InsanelyMac 359575](https://www.insanelymac.com/forum/topic/359575-intel-bluetooth-kexts-on-sequoia/)
- A thread on Bluetooth breaking after the macOS 26.4.1 upgrade exists — [InsanelyMac 362630](https://www.insanelymac.com/forum/topic/362630-bluetooth-not-working-after-upgrading-to-macos-2641/)

### Inferences
- `bluetoothExternalDongleFailed` / `bluetoothInternalControllerInfo` are NVRAM keys that BlueToolFixup historically manages for Monterey+. I found no 2024–2026 source recommending manual values for Intel Continuity, so treat them as non-levers.
- BLE Continuity adverts (Handoff/Universal Clipboard advertising) evidently function with Intel BT, since Handoff and Universal Clipboard work. No source documents LE extended-advertising limits.

### Gaps
- I could not confirm what `-ibtcompatbeta` does internally, or which BlueToolFixup version first honours it.
- I found no authoritative statement on the BlueToolFixup upstream version as of 2026-12. kgp's 2.7.5/2.7.6 are project-modified builds.

## 3. Which features need Wi-Fi/AWDL, and how itlwm/AirportItlwm users fare

### Takeaway
BLE alone only gives discovery and small payloads. AirDrop, AirPlay to Mac (peer-to-peer), Continuity Camera, wireless Sidecar, Instant Hotspot joining and iPhone Mirroring all need AWDL or Wi-Fi. itlwm (Ethernet mode) has no AWDL at all. Upstream AirportItlwm only initialises AWDL. kgp's Tahoe builds add an AWDL data path, but it is beta.

### Cited Findings
- itlwm v1.2.0: "Support AWDL service initialization (no further services available)" — [itlwm releases](https://github.com/OpenIntelWireless/itlwm/releases)
- kgp's AWDL context is pinned to ch44 at 20 MHz, and the infrastructure network must be on 5 GHz ch44 for the AirDrop beta — [InsanelyMac 363194](https://www.insanelymac.com/forum/topic/363194-airportitlwm-tahoe-100-%E2%80%93-intel-wi-fi-with-applevtdiommu-and-awdl-baseline-support-on-macos-tahoe/)
- An OCLP forum post says Intel Wi-Fi users typically lose Continuity, Handoff and AirDrop (as summarised in a search result) — [AMD-OSX forum](https://forum.amd-osx.com/posts/42064)
- Apple's Handoff and Universal Clipboard guidance (per Apple Community users) needs Wi-Fi and Bluetooth on, with both devices on the same network — [Apple Community 255963466](https://discussions.apple.com/thread/255963466)

### Inferences
- Running 6 GHz or a non-ch44 5 GHz infrastructure network will likely degrade AWDL on kgp builds, because the single radio has to channel-hop.
- itlwm.kext (Ethernet mode) users get Bluetooth-only features: Handoff and Universal Clipboard (small items), plus Calls/SMS via IDS.

### Gaps
- No primary Apple document gives a per-feature split between BLE and AWDL.

## 4. Hardware alternatives (Broadcom) and CNVi slot compatibility

### Takeaway
Native Broadcom (BCM94360/BCM943602) cards give the fullest Continuity. Since Sonoma they need OCLP-style root patches, AppleBCMWLANCompanion, or Tahoe forks such as BroadcomVTD or SimpleBCM. An AX211 is a CNVio2 module, and a CNVi-only socket cannot host a PCIe Broadcom card. Whether a particular laptop's E-key slot also carries PCIe must be checked.

### Cited Findings
- BCM94360NG is "M.2 NGFF (Key A or Key E)" and "not compatible with NGFF CNVIo or CNVIo2 slot" — [vendor listing](https://ubbthreads.com/store/item/1200Mbps-M-2-Wifi-Card-BCM94360NG-Dual-Band-Wireless-Bluetooth-for-PC-Hackintosh_176466391876.html); the Fenvi BCM94360NG is listed as natively supported — [Dortania Wireless Buyers Guide M.2](https://dortania.github.io/Wireless-Buyers-Guide/types-of-wireless-card/m2.html)
- AX211 works only on CNVio2 platforms. Intel says CNVio and CNVio2 are not compatible — [Intel community](https://community.intel.com/t5/Wireless/Intel-ax211-compatibility-with-CNVIO2-sockets/m-p/1449647), [Intel CNVio vs CNVio2](https://community.intel.com/t5/Wireless/CNVio-VS-CNVio2-documentation/m-p/1193474)
- HaC-Mini guide: BCM94352Z and BCM94360NG are reported as working M.2 options — [osy86/HaC-Mini wifi.md](https://github.com/osy86/HaC-Mini/blob/master/post-installation/wifi.md)
- Dortania Tahoe: Broadcom support was removed in Sonoma. AppleBCMWLANCompanion "brings back support for macOS 15 and 26 without needing root patching" but "is not fully stable nor feature-complete yet", and it requires VT-d — [Dortania Tahoe](https://dortania.github.io/OpenCore-Install-Guide/extras/tahoe.html)
- AppleBCMWLANCompanion (0xFireWolf) targets "selected Broadcom FullMAC" cards on 14–26. Its tested builds include Sequoia 15.7.x. I found no AirDrop or Continuity claim in it — [repo mirror](https://github.qingwei-s.workers.dev/0xFireWolf/AppleBCMWLANCompanion)
- Official OCLP (Dortania) README: "officially supports patching… Big Sur through Sonoma". Its Sequoia+ legacy-wireless (IOSkywalk downgrade) patches remain community or fork territory for Tahoe — [OCLP repo](https://github.com/dortania/Opencore-Legacy-Patcher), [Chriswayg Broadcom on Sequoia guide](https://chriswayg.gitbook.io/opencore-visual-beginners-guide/advanced-topics/open-core-legacy-patcher-oclp/broadcom-wifi-on-macos-sequoia)
- kgp OCLP-CustoMac (2025-12 to 2026) reports working Wi-Fi, native BT, bidirectional AirDrop, AirPlay, Continuity Camera, Personal Hotspot and Handoff on a BCM943602CDP. Other BCM94360 variants "may work". It needs SIP `csr-active-config=03080000`, AMFIPass 1.4.1 with `-amfipassbeta` and `DisableIoMapper=true`, and it advises avoiding FileVault — [InsanelyMac 362042](https://www.insanelymac.com/forum/topic/362042-experimental-fork-of-oclp-300-nightly-%E2%80%93-modern-wi-fi-awdl-and-applehda-fully-working-under-tahoe/)
- BroadcomVTD-Tahoe: Broadcom with AppleVTD enabled (experimental). The author reports bidirectional AirDrop, AirPlay, AWDL, Continuity Camera and Hotspot — [InsanelyMac 363186](https://www.insanelymac.com/forum/topic/363186-broadcomvtd-tahoe-broadcom-wi-fi-with-applevtd-enabled-on-macos-tahoe/)
- SimpleBCM: a no-patch Broadcom driver. Users report AirDrop and AirPlay on Tahoe, and it does not work on Sonoma or Sequoia — [InsanelyMac 363371](https://www.insanelymac.com/forum/topic/363371-simplebcm-no-patch-to-drive-broadcom-wireless-card-in-macos/)
- On a BCM94360NG, one user reports AirDrop is send-only and Handoff/Continuity is broken — [InsanelyMac 360578](https://www.insanelymac.com/forum/topic/360578-bcm94360ng-bluetooth-features-doesnt-works-airdrop-only-send-handsoff-and-continuity/)

### Inferences
- Many 12th-gen-and-later laptop M.2 2230 E-key slots that ship with AX211 are "hybrid" (CNVio2 + PCIe + USB). If the HP ProBook slot is hybrid, a BCM94360NG or an AX210 (PCIe) would physically work. This is unverified for this board. Check that the slot exposes a PCIe root port (for example, look in ACPI/IOReg for an empty RP with an E-key device, or test with an AX210), and check for any HP BIOS Wi-Fi whitelist.

### Gaps
- I found no HP ProBook 4 G1i-specific source on slot wiring or a BIOS whitelist.

## 5. iMessage/FaceTime (IDS) requirements, signed-out-after-seconds, and Registration Error 31

### Takeaway
Dortania's requirements are generated or valid SMBIOS (serial, MLB, SmUUID), ROM equal to the en0 MAC, en0 built-in, working NVRAM, and an Apple ID in good standing. "Customer Code" means the account is blacklisted and needs a call to Apple. Live data from this machine shows iCloud sign-in OK but IDS "Registration Error: 31". I could not find a public source mapping 31 to an enum name. Local binary strings show IDS has absinthe (validation-data), Key Transparency and NGM stages that can produce that log line.

### Cited Findings
- Dortania requirements:
  - PlatformInfo Generic MLB/ROM/SystemProductName/SystemSerialNumber/SystemUUID.
  - NVRAM must work: "Without NVRAM, iMessage can neither see nor store keys".
  - en0 must be built-in, using a DeviceProperties `built-in`=01 property, or NullEthernet + ssdt-rmne if no en0 exists.
  - ROM is the real en0 MAC without colons.
  - The Apple ID is "the single most influential factor".
  - Brand-new Apple IDs "will almost certainly not work".
  - Serial check: "Valid Purchase Date" is preferred. "Purchase Date not Validated" can work but "can cause issues down the line". "Unable to check coverage" means rejected.
  - Clear Messages and IDS caches and keychain iServices entries before retrying.
  - "Customer Code" means blacklisted: call Apple, and adding a payment card may help — [Dortania iServices](https://dortania.github.io/OpenCore-Post-Install/universal/iservices.html)
- Dortania does not list "sign in to iCloud first" as a step — [Dortania iServices](https://dortania.github.io/OpenCore-Post-Install/universal/iservices.html)
- AirportItlwm as primary breaks iMessage out of the box. Use itlwm or a built-in NIC as en0 — [itlwm v2.3.0 release](https://github.com/OpenIntelWireless/itlwm/releases)
- Symptom reports: login works for about 10 s then logs out (Sequoia), and after 5 s it signs out despite NVRAM reset, keychain clear and SMBIOS change. Some users fixed it only by calling Apple to unblock the account — [MacRumors login loop](https://forums.macrumors.com/threads/login-loop-in-imessage-and-facetime.2464759), [InsanelyMac Big Sur iMessage](https://www.insanelymac.com/forum/topic/346419-imessage-facetime-over-big-sur-111-oc-065/)
- **Registration Error 31 (historic):** the identityservicesd log shows "Registration Error 31" with "server registration unsupported" and then "Disabling service" — [MacRumors MacPro1,1](https://forums.macrumors.com/threads/apple-cant-activate-imessage-on-macpro-1-1.1982403/). On a Mojave hackintosh with Error 31, helpers asked about a real vs generated serial and about NVRAM, and the user saw it with both kinds of serial — [InsanelyMac 340385](https://www.insanelymac.com/forum/topic/340385-imessage-facetime-activation-issue/). One AIO-guide user fixed it by making MLB/ROM/System-ID/board-id consistent, then erasing NVRAM and resetting iMessage — [InsanelyMac AIO guides p16](https://www.insanelymac.com/forum/topic/298027-guide-aio-guides-for-hackintosh/page/16/). One reply advises at most one sign-in attempt per 30 min because of server throttling (same thread set; anecdotal).
- An older hackintosh case logged "Failure reason: 18" with "INTERNAL: Server Error". Deleting `/Library/Preferences/SystemConfiguration` (network interfaces re-enumerated) fixed it — [iATKOS 2019](https://www.iatkos.in/2019/03/imessage-registration-fails-with.html)
- On macOS 26 T1 Macs (BridgePatcher), IDS failures were fixed by stopping identityservicesd, deleting the user IdentityServices cache and rebooting — [BridgePatcher #605](https://github.com/bridgepatcher/BridgePatcher/issues/605)
- Tahoe 26.3 (real Macs): Messages asks for sign-in, with "Account does not appear to be primary" in the identityservicesd log — [Apple Community 256243642](https://discussions.apple.com/thread/256243642)
- Local evidence from this machine's identityservicesd binary (macOS 26, `strings`; primary artifact, not web), log formats and symbols present:
  - `=> Failed account, let's see if we should kick it (Registration Error: %d)`
  - `Not enabling account due to irreparable registration error {registrationError: %ld, ...}`
  - the `IrreparableServerRejection` symbol
  - `Checking disabled account {..., registrationError: %lld, shouldCheckKTStates: %@}`
  - `!addGroup(%llu) register` / `!addGroup(%llu) authenticate`
  - the `IDSAppleIDSRegistrationErrorDomain` symbol
  - absinthe/validation-data strings: `Failed building validation data with error: %d`, `Failed establishing validation data with error: %d`, `*** Absinthe Error from Server ***`, `Maximum absinthe retries reached, failing registration`
  - Key Transparency and NGM classes (`IDSKeyTransparencyVerifier`, `IDSNGMKeyLoadingErrorContainer`)
  (source: /System/Library/PrivateFrameworks/IDS.framework/identityservicesd.app/Contents/MacOS/identityservicesd)

### Inferences
- In the observed sequence, the server response is "status: 0" and is followed by `!addGroup(2) register`, then Error 31, then "Deleting all statuses", then unregistered. That order suggests the registration HTTP round-trip succeeded at transport level, and the failure was classified afterwards, in the register stage of the registration group pipeline. The phrase "shouldCheckKTStates" next to registrationError suggests that some registration errors are evaluated against Key Transparency state. This is speculative. Getting the exact enum name needs disassembly of `-[... registrationError]` switch tables or a private header dump (IDSFoundation `IDSRegistrationError`/`IDSRegistrationFailureReason`).
- The practical hackintosh levers, in priority order, are drawn from Dortania and the threads above:
  1. Confirm the serial shows "Valid Purchase Date" (or is cleanly unverifiable) and that the MLB is consistent with it (`macserial -s`).
  2. Confirm ROM equals the built-in en0 MAC, en0 is an Ethernet or itlwm-style built-in NIC, and AirportItlwm is not en0.
  3. Confirm NVRAM is native and persistent.
  4. Clear `~/Library/IdentityServices`, Messages and caches, and iServices keychain items, then reboot.
  5. Wait 30 min or more between attempts.
  6. If a "Customer Code" appears, call Apple.
- AMFI-off and SIP-relaxed setups (needed for OCLP/kgp root patches) are commonly suspected of breaking validation data or attestation. I found **no 2025–2026 source** confirming that AMFI or SIP state causes Error 31. List it as a hypothesis to test by booting a non-root-patched profile.

### Gaps
- I found no public mapping of IDS registration error 31. Pre-2016 threads associate it with "server registration unsupported" / disable service. The 2026 meaning may differ.
- I found no 2025–2026 hackintosh reports tying Tahoe Key Transparency, SecureBootModel, AppleSmcIo or AMFI state to IDS failures.
- The local `log show` from this agent returned no IDS lines (likely privacy-redacted or inaccessible). The coordinator's log excerpt is the only live evidence.

## 6. Apple Account sign-in per Continuity feature

### Takeaway
Apple's requirements page does not specify Apple Account requirements per feature. By Apple's general documentation (not fetched here), Handoff, Universal Clipboard, Auto Unlock, Sidecar, Universal Control, Instant Hotspot, iPhone Mirroring and Continuity Camera need the same Apple Account on both devices. Calls and SMS relay also need iMessage/FaceTime (IDS) registration. AirDrop and AirPlay to Mac can work across accounts (Contacts Only / Everyone).

### Cited Findings
- The requirements page lists only devices and OS versions, with no Apple Account notes — [Apple](https://support.apple.com/en-us/108046)

### Inferences
- Because IDS registration currently fails (Error 31) on this machine, Calls/SMS relay and FaceTime handoff will not work. The IDS device identity is also used by several Continuity services, so Handoff and Universal Clipboard pairing can be affected until IDS registers. This is inferred, not sourced.

### Gaps
- Apple's per-feature Apple Account requirement pages were not fetched (tool budget).
