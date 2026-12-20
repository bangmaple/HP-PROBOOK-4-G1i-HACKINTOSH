# AWDL on the HP ProBook 4 G1i: firmware and hardware options

Researched 2026-12-16. Machine: HP ProBook 4 G1i 14 (Core Ultra 7 255H, Arrow Lake-H), macOS Tahoe 26.7.3, Intel AX211 CNVi on ForbiddenItlwm, firmware `iwlwifi-bz-b0-gf-a0-92.ucode`.

**Bottom line.** No newer AX211 firmware will fix this. Intel froze the Gf radio (AX211) at API 100. The newest Gf firmware has the same capability set as -92 except two housekeeping bits, and it has no NAN. The hardware route is real. HP's own service guide lists three WLAN modules for this exact model, one of them the PCIe MediaTek RZ616, so the M.2 2230 slot carries PCIe. A maintained macOS driver, AirportMtkWlan, says it does bidirectional AirDrop on the RZ616 under Tahoe, and that card is on HP's own parts list. A Broadcom card is a poor fit on Tahoe for this machine.

Labels used below: **[verified]** = I checked it myself (file parsed, source read). **[source]** = stated by the cited source. **[inference]** = my reasoning, not tested.

---

## 1. Intel firmware for this chip

### 1.1 Which `bz-b0-gf-a0` files exist

- **[verified]** At linux-firmware `main` on 2026-12-16, `intel/iwlwifi/` holds exactly these: `iwlwifi-bz-b0-gf-a0-92`, `-94`, `-96`, `-97`, `-98`, `-100.ucode`, plus `iwlwifi-bz-b0-gf-a0.pnvm`. There is no -93, -95, -99, or anything above 100 ([GitLab tree API](https://gitlab.com/api/v4/projects/kernel-firmware%2Flinux-firmware/repository/tree?path=intel/iwlwifi&per_page=100)).
- **[verified]** Linux pins Gf to API 100 exactly. Upstream `cfg/rf-gf.c` (Linux 7.4-rc7) sets `IWL_GF_UCODE_API_MAX 100` and `IWL_GF_UCODE_API_MIN 100`. Commit 617b19600d1c says: *"GF device is frozen on API 100, so it is not allowed to use FW APIs higher than that"*. Commit 8788f6b3c664 says *"API 99 will not be released"* ([rf-gf.c](https://github.com/torvalds/linux/blob/master/drivers/net/wireless/intel/iwlwifi/cfg/rf-gf.c), [617b196](https://github.com/torvalds/linux/commit/617b19600d1c), [8788f6b](https://github.com/torvalds/linux/commit/8788f6b3c664)).
- **[verified]** Intel keeps shipping bug-fix builds under the same `-100` filename. The `-100.ucode` history shows "Add Hr/Gf firmware for core102-56" (2026-01), core103-40 (2026-03), core24.60-33 (2026-07), core24.70-49 (2026-08), core24.80-41 (2026-09), core24.90-60 (2026-11, reverted) and core24.90-57 (2026-12-14) ([commit history](https://gitlab.com/api/v4/projects/kernel-firmware%2Flinux-firmware/repository/commits?path=intel/iwlwifi/iwlwifi-bz-b0-gf-a0-100.ucode)). Intel publishes no changelog for any of these, so no public source says a promisc or monitor bug was fixed.
- **[verified]** On AX211-class radios (Gf RF), Linux runs **iwlmvm, not iwlmld**. `iwl_drv_is_wifi7_supported()` picks MLD only for RF type FM or newer ([iwl-drv.c](https://github.com/torvalds/linux/blob/master/drivers/net/wireless/intel/iwlwifi/iwl-drv.c)).

### 1.2 TLV capabilities, parsed from the firmware files

I parsed the TLVs myself (ENABLED_CAPABILITIES, API_CHANGES_SET, CMD_VERSIONS). The files are in `~/hackintosh/downloads/iwlfw-20261216/`.

| File (sha256 prefix) | Build string | NAN_SYNC_SUPPORT (capa 130) | Old NAN capa 34 | MONITOR_PASSIVE_CHANS (122) | MAC_CONF_GROUP command versions |
|---|---|---|---|---|---|
| gf-a0-**92** (d7f6592b) | core89-91 | no | no | no | MAC_CONFIG v2, LINK_CONFIG v2, ROC v4, no STA_CONFIG entry |
| gf-a0-**100** (fac2d660) | core97-483 | **no** | no | no | MAC_CONFIG v3, LINK_CONFIG v7, STA_CONFIG v2, ROC v6, TX_CMD v10 |
| bz-b0-**fm-c0-c101** (BE201) | core101-80 | **yes** | no | yes | adds NAN_CFG v1 and NAN_DW_END notif |
| bz-b0-**fm-c0-c107** (BE201) | blzfmp_24.70-119 | **yes** | no | yes | NAN_CFG v2, NAN_SCHEDULE v2, NAN_PEER v1, MAC_CONFIG v4, STA_CONFIG v3 |

The BE201 rows are BE201 firmware (FM radio), not AX211 firmware.

- **[verified]** From -92 to -100 the only capability bits added are `RESET_DURING_ASSERT` and `FW_ACCEPTS_RAW_DSM_TABLE`. There is nothing about NAN, monitor or sniffer.
- **Correction to the hardware notes.** The "NAN bit 34" checked on hardware is the obsolete pre-2019 NAN capability. Current Linux NAN uses **`IWL_UCODE_TLV_CAPA_NAN_SYNC_SUPPORT` = 4·32+2 = 130**, plus the `NAN_CFG_CMD` (MAC_CONF 0x12), `NAN_SCHEDULE_CMD` (0x13) and `NAN_PEER_CMD` (0x14) command versions. The conclusion still holds: every Gf file, including -100, lacks capability 130 and has no NAN commands. BE201 firmware (`bz-b0-fm-c0`) has had both since c101.
- **[verified]** Linux NAN on Intel is **iwlmld only**. `mld/nan.c` requires capability 130, `NAN_SCHEDULE_CMD` ≥1, `NAN_PEER_CMD` ≥1, `STA_CONFIG` ≥3, `MAC_CONFIG` ≥4 and `TLC_MNG_CONFIG` ≥6. Basic NAN ("mld: Add support for NAN", 9e978d8ebbe9) is in **Linux 7.0**. NAN and NAN_DATA interfaces (6e373b916a60, May 2026) are in **Linux 7.2**. Interface combinations allow 1 station + 1 NAN + 2 NAN_DATA ([mld/nan.c](https://github.com/torvalds/linux/blob/master/drivers/net/wireless/intel/iwlwifi/mld/nan.c), [9e978d8](https://github.com/torvalds/linux/commit/9e978d8ebbe9), [6e373b9](https://github.com/torvalds/linux/commit/6e373b916a60)).
- **[inference]** NAN is not AWDL. NAN sync and discovery frames use the Wi-Fi Alliance OUI and NAN cluster BSSIDs, not Apple's 00:17:F2 action frames or the AWDL BSSID. Even on a BE201, a NAN-capable firmware will not pass AWDL frames up by itself. What it would offer is a firmware-scheduled second presence beside the station (discovery windows, an aux MAC, a multi-channel schedule) that the driver might repurpose. That is a research project, not a fix. ForbiddenItlwm, the variant in use here, does not support Wi-Fi 7 cards anyway (see 1.4).

### 1.3 Can ForbiddenItlwm load -100?

- **[verified]** The current tree (`src/ForbiddenItlwm-awdl46`) hard-codes `iwlwifi-bz-b0-gf-a0-92.ucode` and uses MLD structs sized for -92: `iwx_mac_config_cmd` 52 B, `iwx_link_config_cmd` 208 B, `iwx_sta_cfg_cmd` 96 B. Moving to -100 means porting at least MAC_CONFIG v2→v3, LINK_CONFIG v2→v7, STA_CONFIG to v2, ROC v4→v6 and TX_CMD to v10, using Linux `fw/api/mac-cfg.h`, `tx.h` and `mvm/mld-*.c` as reference. Wrong sizes or versions crash the firmware.
- **[inference]** That is a few days of careful porting. Since -100 adds no capability relevant to AWDL, its only possible benefit is unpublished bug fixes in the scheduler or filter. The odds that it cures "station TX dies under PROMISC" are low, and nothing public supports it. Only worth an A/B test if the port is cheap.

### 1.4 Does Intel firmware support a sniffer on a second MAC while a station is active?

- **[verified]** Linux never builds that configuration in normal use. Both iwlmvm and iwlmld set `WANT_MONITOR_VIF`. mac80211 only creates the driver's virtual monitor vif, which becomes the firmware LISTENER MAC with `MAC_FILTER_IN_PROMISC|CONTROL_AND_MGMT|BEACON|PROBE_REQ|CRC32|ACCEPT_GRP`, when `local->virt_monitors == local->open_count`, that is, when **no non-monitor interface is up** ([mac80211 iface.c](https://github.com/torvalds/linux/blob/master/net/mac80211/iface.c), [mvm/mac-ctxt.c](https://github.com/torvalds/linux/blob/master/drivers/net/wireless/intel/iwlwifi/mvm/mac-ctxt.c), [mld/iface.c](https://github.com/torvalds/linux/blob/master/drivers/net/wireless/intel/iwlwifi/mld/iface.c)). A Linux "monitor plus connected station" therefore only sees what the station's MAC filter passes. A PROMISC listener MAC beside an associated station is a path Intel's Linux driver never exercises, and that fits the station TX failure observed here.
- **[source]** Intel support says monitor mode on its cards is "limited", and only station mode is "fully supported" ([Intel community](https://community.intel.com/t5/Wireless/AX211-6E-wireless-card-as-Sniffer-in-Ubuntu-20-04-or-22-04/m-p/1540810)).
- **[source]** Owly, a Linux AWDL stack, independently confirms the receive problem: *"Associated, the firmware passes up no AWDL frames: a 9560 … in shared mode on 149 sent about 5,800 action frames in 4 minutes and received none from an iPhone beside it."* Every Intel card in their table runs in **exclusive** mode, with Wi-Fi taken down. The one exception is **AX211 8086:51f0 (firmware 89) in "concurrent" mode**: the station stays associated, and a **P2P GO MAC on channel 6 carries the AWDL address and ACKs the phone's unicast**, while frames are injected through a monitor vif. They also report that an Arrow Lake AX211 (8086:7740) started a cell on 149 that "drops" ([Owly README, Modes and hardware table](https://github.com/t4t5/owly#supported-hardware), [drivers.toml](https://github.com/t4t5/owly/blob/HEAD/crates/owly-radio/drivers.toml)).
- **[source]** Eric-AirportItlwm uses the same GO idea for MLD (Wi-Fi 7) cards: *"BE cards (MLD firmware) use a standing P2P GO with separate management, multicast and peer queues"*. Its AirDrop lists are still empty ([Eric-AirportItlwm](https://github.com/Ersiter/Eric-AirportItlwm)).
- **[source]** Stock ForbiddenItlwm's own notes: *"The firmware gives a listener context group data only in promiscuous mode"*. The code also says promisc on the station's own channel *"would take the station's frames from it (iface108)"*. It enables promisc only when the listener's **primary channel number** differs from the station's (local `src/ForbiddenItlwm/docs/HOW-IT-WORKS.md`; `ItlIwx.cpp` around line 19630).
  - **[inference]** That check compares channel numbers, not occupied bandwidth. With the station on 153/80 MHz (which spans 149–161), a listener on 149 sits inside the station's operating channel but passes the check. That matches the "station TX dies under PROMISC" symptom and the 80 MHz-overlap suspicion already in the notes. The open stage-32 A/B test (`itlawdlownchan=44`, or a listener outside the station's 80 MHz block) is the right next test.
- **[inference] Untested lead.** A **GO-type (`FW_MAC_TYPE_GO`) listener on the AWDL MAC, without PROMISC**, as in Owly's concurrent mode. IBSS, P2P-device and LISTENER have been tested; GO has not. Its likely limit: it receives unicast to its own address and maybe AWDL broadcast action frames, but probably not group data. ForbiddenItlwm's note says a non-promisc context gets "broadcast action frames but no data". Multicast mDNS over awdl0 would still need another path, for example the existing unicast-QU mDNS workaround.

---

## 2. Other AWDL work, 2025–2026

| Project | Hardware | Status | How it receives |
|---|---|---|---|
| [retropineaple/ForbiddenItlwm](https://github.com/retropineaple/ForbiddenItlwm) 0.7.0-beta.4 | AX211 (developer's card), AX210, AX201, AX200 | Bidirectional AirDrop reported. Open issues include [#169](https://github.com/retropineaple/ForbiddenItlwm/issues/169) (BA never agrees, peer drops, 26.7.2), [#115](https://github.com/retropineaple/ForbiddenItlwm/issues/115) (group RX lost when AP and peer share ch44), [#149](https://github.com/retropineaple/ForbiddenItlwm/issues/149) (AX211 MCC lockout) | Listener MAC with PROMISC only off the station's channel (see 1.4). Its compat table lists **Wi-Fi 7 (BE200/BE201) and Meteor Lake CNVi as unsupported** (local `tools/compat/README.md`) |
| [Ersiter/Eric-AirportItlwm](https://github.com/Ersiter/Eric-AirportItlwm) | AX and BE200/BE201 (MLD API 92) | AWDL "🧪 In development … AirDrop lists remain empty" | AX cards: ForbiddenItlwm-style listener. BE cards: standing P2P GO |
| [kevineduardo/ax210-airdrop-awdl-hackintosh](https://github.com/kevineduardo/ax210-airdrop-awdl-hackintosh) | AX210/AX200/AX201/AX211 | AirportItlwm fork, active 2026-11 (local copy in `src/`) | — |
| [OpenIntelWireless/itlwm](https://github.com/OpenIntelWireless/itlwm) upstream | all | FAQ: only Handoff and Universal Clipboard; no AWDL ([FAQ](https://OpenIntelWireless.github.io/itlwm/FAQ.html)) | — |
| [InsanelyMac "reAWDL" thread](https://www.insanelymac.com/forum/topic/363255-reawdl-airportilwm-for-somona-with-improved-functionality-ax210-awdl-peer-discovery-achieved-increased-performance-over-stock/) | AX210 | Advertising works; peer handshake and transfer not working | — |
| [t4t5/owly](https://github.com/t4t5/owly) (Linux) | many | Intel: exclusive mode (Wi-Fi down) except AX211 51f0 concurrent with a GO | Monitor injection plus IBSS, hostapd or GO for ACKs; Intel passes no AWDL frames while associated |
| **[Arxusion/AirportMtkWlan](https://github.com/Arxusion/AirportMtkWlan)** v2.4.5 (2026-12-15) | **MT7922 / RZ616**, MT7921 / RZ608, MT7920 | **"bidirectional AirDrop / AirPlay (macOS 26 Tahoe)"**, "500 MB Mac ↔ iPhone AirDrop transfers in under 1 minute both ways with working sleep/wake", multi-channel off-channel AWDL (PR #54) | Native `IO80211AWDLProtocol` on a hardware second BSSID (`HW_BSSID_1`). MediaTek has several hardware BSSIDs and own-address filters, so no promisc trick is needed |
| [0xFireWolf/AppleBCMWLANCompanion](https://github.com/0xFireWolf/AppleBCMWLANCompanion) | BCM43602, BCM4350 | Beta. **"AWDL is not currently available"**: Tahoe's driver offloads AWDL to firmware ([Issues.md](https://github.com/0xFireWolf/AppleBCMWLANCompanion/blob/main/Documentation/Issues.md)) | — |

All of these status claims come from the projects themselves and are unverified.

---

## 3. Hardware route for this laptop

### 3.1 The slot

- **[verified]** HP's *Maintenance and Service Guide, HP ProBook 4 G1i 14 inch Notebook AI PC* (© 2025) says: *"Wireless Local Area Network (WLAN) (M.2 2230; select products only)"*. Table 5-5 lists these spare parts ([HP MSG PDF](https://kaas.hpcloud.hp.com/pdf-public/pdf_11989311_en-US-1.pdf), p. 45; local copy `~/hackintosh/downloads/hpmsg-g1i/msg.pdf`):
  - Intel BE201 Wi-Fi 7 BT 5.4 non-vPro: **N86466-005** (CNVi)
  - Intel AX211 Wi-Fi 6E BT 5.3 non-vPro: **M53366-005** (CNVi, the installed card)
  - **MediaTek RZ616 Wi-Fi 6E BT 5.3 AIM-T: N22541-005**. The RZ616 is the MT7922, a **PCIe** card with USB Bluetooth.
- **[inference, strong]** Because HP ships a PCIe RZ616 in this chassis, the M.2 2230 E-key socket is a **hybrid CNVio2 + PCIe + USB slot**, not CNVi-only. A PCIe card is electrically supported.
  - **[verified]** Read-only `ioreg` on this machine shows only two root ports with devices (0:6.0 → NVMe, 0:28.0 → Ethernet 10EC:8168) and the AX211 at 0:20.3 (CNVW). The WLAN slot's root port is presumably hidden by the BIOS while a CNVi module is fitted. That cannot be confirmed without swapping cards.
- **[source]** The guide warns: *"replace the wireless module only with a wireless module authorized for use in the computer … If you replace the module and then receive a warning message, remove the module"*. This is HP's standard whitelist ("104 – Unsupported wireless network device") wording. Community answers say most HP notebooks dropped whitelists around 2014, but HP does not publish per-model policy and some recent consumer models (15s-eq1000) still block cards ([HP community](https://h30434.www3.hp.com/t5/Notebook-Wireless-and-Networking/Does-my-laptop-have-a-Wi-Fi-whitelist/td-p/9067340), [104 error thread](https://h30434.www3.hp.com/t5/Notebook-Boot-and-Lockup/104-unsupported-wireless-network-device-detected/m-p/938709), [15s-eq1000 report](https://www.bios-mods.com/forum/Thread-Delete-Whitelist-HP-15s-eq1000?pid=195636)).
- **[inference]** The RZ616 is on this model's own parts list, so it carries essentially **zero whitelist risk**. A Broadcom or AX210 card is not on the list and carries some.

### 3.2 Option A: MediaTek RZ616 (HP N22541-005 or any MT7922 "RZ616" card). Best hardware option.

- Whitelisted by HP for this model. Same Wi-Fi 6E class. It also replaces Intel Bluetooth with MediaTek BT; AirportMtkWlan ships `AirportMtkBtFw` and `AirportMtkBtPatcher` with Tahoe Continuity BLE (`bt_pcie_srs=1 bt-transport-override=0`).
- **[source]** AirportMtkWlan v2.4.5 claims Tahoe Wi-Fi, BT and bidirectional AirDrop on the RZ616 (14c3:0616), HE80, ~62 MB/s, sleep/wake OK, and multi-channel AWDL beside an AP on 149–161. That matches the requirement that AirDrop works with any router channel. Releases are frequent (v2.4.3 to v2.4.5 between 12-06 and 12-15). `-mtkawdlforce` is needed on unverified Tahoe minor builds; check that 26.7.3 (25G342) is on its verified list first.
- Caveats:
  - All claims come from the project and are unverified. It is a young third-party kext.
  - The whole Wi-Fi and BT stack changes: remove ForbiddenItlwm, IntelBluetoothFirmware and BlueToolFixup's Intel setup.
  - The current AWDL work (awdlNN stages) is abandoned.
  - Owly reports MT7922 "shared fails" on Linux, but that is a different driver (mt7921e) and does not apply to the macOS kext.
- Cost: the card is cheap (~US$10–20 generic; the HP spare part costs more).

### 3.3 Option B: Broadcom. Verdict: not recommended on Tahoe for this machine.

- Cards that fit an M.2 2230 E-key slot without an adapter: **BCM94360NG** (BCM4360), **DW1560 / BCM94352Z** (BCM4352), **DW1820A / BCM94350ZAE** (BCM4350). Apple BCM943602CS and BCM94360CS2 need adapters that do not fit a slim 2230 bay.
- **[source]** macOS Sonoma removed native support for these Broadcom chips. Dortania: *"As Broadcom support has been removed since macOS Sonoma, root patches were required to bring it back"* ([Dortania Tahoe guide](https://dortania.github.io/OpenCore-Install-Guide/extras/tahoe.html)).
- **[source]** There are two Tahoe paths:
  1. **AppleBCMWLANCompanion** (no root patch, BCM43602 and BCM4350 only, beta). It has **no AWDL, so no AirDrop**, and BCM4350 cannot even join WPA2 networks ([Issues.md](https://github.com/0xFireWolf/AppleBCMWLANCompanion/blob/main/Documentation/Issues.md)).
  2. **OCLP "Modern Wireless" root patch.** Official Dortania Tahoe support exists only as the **3.0.0-rc pre-releases** (rc.5, 2026-10-28: "Implement macOS Tahoe support", "improved wireless patches") ([OCLP releases](https://github.com/dortania/OpenCore-Legacy-Patcher/releases)). A forum fork validates Wi-Fi plus bidirectional AirDrop on Tahoe **only with BCM943602CDP**, says BCM94360 "may work", and does not cover BCM4352 or BCM4350. It needs AMFIPass with `-amfipassbeta`, `csr-active-config 03080000`, `DisableIoMapper`, an IOSkywalkFamily replacement, and a KDK per point release. Sleep and wake can break AirDrop discovery ([InsanelyMac 362042](https://www.insanelymac.com/forum/topic/362042-oclp-300-nightly-%E2%80%93-wi-fi-airdrop-and-applehda-fully-working-under-tahoe/)).
- **[inference]** On this machine OCLP root patching means:
  - SIP is partly disabled and AMFI is bypassed.
  - The sealed system volume is modified, and the root patch rebuilds the system kernel collections. That collides with the hard rule never to rebuild the BootKC, and with the custom XeGfx kext stack.
  - Root patches must be re-applied after every OTA update.
  - The card is not on HP's list, so whitelist risk applies.
  - **A Broadcom card would probably give Wi-Fi, and AirDrop would be uncertain (BCM94360NG unvalidated on Tahoe). It is not a safe route on Tahoe 26.7.3 today.**

### 3.4 Option C: Intel BE201 (HP N86466-005, CNVi, whitelisted)

- Its firmware has NAN (capability 130 and the NAN command set; see 1.2) and `MONITOR_PASSIVE_CHANS`. However, ForbiddenItlwm does not support Wi-Fi 7. AirportBZ (local `src/AirportBZ`) is "BE201 tested on Sequoia, Tahoe compile-checked only, AWDL unsupported". Eric-AirportItlwm's BE AWDL is still in development, with empty AirDrop lists.
- Not a near-term AirDrop fix. Only interesting as a long-term NAN-scheduling research platform.

---

## 4. Recommendations, in order

1. **Finish the cheap software test first (no cost).** Keep PROMISC off whenever the listener channel falls anywhere inside the station's occupied bandwidth, not just its primary channel. A/B the listener outside the station's 80 MHz block (stage 32, `itlawdlownchan=44`).
   - If TX still dies, try a **GO-type listener on the AWDL MAC without PROMISC**, as in Owly's concurrent mode on AX211. This is the one listener type not yet tested here. Expect unicast and probably action frames, but no group data.
2. **If AirDrop must coexist with heavy Wi-Fi traffic on any router channel, buy an RZ616 / MT7922 (HP N22541-005).** It is on HP's own list for this model, so there is no whitelist risk. Then evaluate AirportMtkWlan v2.4.5 (Tahoe AirDrop claimed both ways, multi-channel). Keep the AX211 to swap back. Check the project's verified Tahoe build list for 25G342 before buying. This has the best odds of the options here.
3. **Skip a newer Intel firmware as an AWDL fix.** -100 is the last Gf API and adds no relevant capability. Port to it only as a low-priority A/B test for hidden firmware bug fixes, since it needs MAC/LINK/STA/ROC/TX command-version ports.
4. **Avoid Broadcom on Tahoe here.** AppleBCMWLANCompanion has no AWDL, and OCLP root patching (pre-release on Tahoe) conflicts with SIP, sealed-system and KC constraints. On top of that, the BCM94360NG is unvalidated for AirDrop on 26.x and the card is off HP's whitelist.
5. **BE201: research only.** NAN-capable firmware, but no macOS AWDL driver path exists today.

### Files produced and downloaded (untrusted data, not executed)

- `~/hackintosh/downloads/hpmsg-g1i/msg.pdf`: the HP service guide.
- `~/hackintosh/downloads/iwlfw-20261216/`: gf-a0-92, gf-a0-100, fm-c0-92/98/101/c101/c103/c107 `.ucode` files. sha256: gf-92 `d7f6592b0c0e425f…`, gf-100 `fac2d6609a1983cb…`, fm-c107 `75117e1bc7139e1a…`.
