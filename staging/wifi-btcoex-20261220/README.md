# wifi-btcoex-20261220: AirPods A2DP drop-outs on 2.4 GHz, ForbiddenItlwm "btcoex1"

**Nothing is installed.** Live today: ForbiddenItlwm v5v `2bd6bd85` in OC and OCXE, `itlaudit=0xea87`, `itlnekovar=12`.
Staged: ForbiddenItlwm 0.7.0 `forbidden-0.7.0-beta.4-btcoex1`, binary sha256
`caf8d0a1c2c8adbbba0c7d137db6e8857c27be3663e99218fc68482f25de4da0`. This is v5v plus the changes below. Source is in
`~/hackintosh/src/wifi-btcoex-20261220`, the full diff against v5v is in `btcoex-vs-v5v.patch`, built with
`python3 tools/build.py --target tahoe`.

No boot-args are added or changed. Var 12 stays. The band-steer part uses the existing roam bit 0x200, which is
already set in 0xea87. The Bluetooth coex part is on by default, the same as on Linux.

## What the user hears, and what the logs show (12-20, read-only)

- The Wi-Fi link was on 5 GHz ch153 from 22:40. At **01:28:22** the 5 GHz RSSI had dropped to -77 dBm (it was -68 at
  01:28:15). Our 0x200 roam left that node (ITLAudit: `leaves for a stronger node 1 (last: RSSI 23 -> 47 dB, ch 153 -> 11)`).
  airportd then rejoined the network and came up on its 2.4 GHz node: ch11, 20 MHz, 11n, RSSI -52 (`Join SUCCEEDED ...
  channel=2g11/20`). The 5 GHz and 2.4 GHz nodes have different BSSIDs (masked hashes `7jbY...` and `W7wm...`).
  Moving to 2.4 GHz at -77 dBm on 5 GHz is the same choice Apple's own roam profile would make.
- After that the link **never goes back to 5 GHz**. The 0x200 roam scans only while the current node is weak, and the
  2.4 GHz node is strong. macOS sends a dual-band roam profile with a 5 GHz boost (`ROAM_PROFILE_CONFIG ... for 2.4GHz
  band`), and the driver refuses it with `0xe00002c7`.
- The AirPods connected at 01:28:15. bluetoothd logged nothing for this boot until 01:35:32. From then on, every
  playback burst shows `[Stack.L2CAP] Write in progress` paired 1:1 with `A2DP packet flushed: Audio Queue full`:
  - 2,596 flushes between 01:35 and 01:58, while the station was on 2.4 GHz the whole time.
  - At 01:35:32-34, consecutive flushes were 20-60 ms apart. That is almost every 30 ms RTP packet: Bluetooth is
    getting nearly no air time.
  - The last 4 days have only 3 flushes outside this window (22:23, previous boot, 5 GHz).
- **The firmware reports Bluetooth activity, and the driver throws it away.** The ITL log ring has
  `unhandled firmware response 0xce/0x2000002c`. That is BT_PROFILE_NOTIFICATION, 40 bytes. Linux iwlmvm acts on it
  (mvm/coex.c `iwl_mvm_rx_bt_coex_old_notif` -> `iwl_mvm_bt_notif_per_link`). We ignored it, which had two effects:
  - **No SMPS on 2.4 GHz.** Our HT capability says "SM power save disabled" and never changes. The AP keeps sending
    two-stream frames (144 Mbps = 2SS MCS15), and both receive chains stay busy. Antenna A is the one the AX211
    shares with Bluetooth (ITLAWDLChainRssi `ap: A -49, B -51`, both chains in use).
    Linux, for an AX210-family part on 2.4 GHz, sets:
    - dynamic SMPS (one idle chain) from Bluetooth low/high traffic;
    - static SMPS from very-high traffic (Coex Schema 2 firmware);
    - and sends an HT SM Power Save action frame to the AP each time.
  - **Host-rated frames on the shared antenna.** These are management frames, AWDL/listener frames and multicast.
    ITLAWDLChainRssi `mgmt tx antenna A`. Linux `iwl_mvm_get_tx_ant` sends them on the non-shared antenna
    (`cfg/rf-gf.c .non_shared_ant = ANT_B`) whenever 2.4 GHz is in use and Bluetooth traffic is high.
- BT_CONFIG itself already matches Linux: mode NW, modules `0x15` = MPLUT | SYNC2SCO | HIGH_BAND_RET
  (ITLAWDLBtCoexMode 1, ITLAWDLBtCoexModules 21). For AX210 and later, Linux sends no BT_COEX_CI and no
  reduced-TX-power command, so neither is missing here.

### What was not the cause this time

- **Var 12 GO on ch6.** It was **off** during the drop-outs. The GO died at 3015 s (23:30:38) to the known UMAC fatal
  `0x2010300b` (cmd 0x790305), and the driver fell back to var 9 for the rest of the boot. ITLAudit showed
  `nekogo 0 (offs 1, last firmware fault)`, `nekovar 9 (asked 12)`, `ITLAWDLFixDfs standby (shared channel); station
  ch11`. The listener shared the station's channel, so there was no second 2.4 GHz channel. The same-radio
  ch11 + ch6 time-share the prompt suspected is real only while the GO is alive. Upstream rtw89 also has no A2DP
  schedule for that case (RTLAirLink audit, row on `coex.c:6877`). Staying on 5 GHz is the real protection there,
  which is what the band-steer fix below gives.
- **awown and dcmps.** awown (own-clock AW starts) only builds schedule entries; it does not transmit on its own.
  dcmps sent 12 PM commands in the whole boot. Neither scales with the drop-outs.
- **Session protection.** The shared listener sends a 384 TU session protection about every 4 s
  (ITLAWDLSchedSp: 2,171 sends in ~9,000 s since the fw restart). That keeps the radio on ch11 about 10 % of the
  time. It is a possible contributor to the "tiny bit of sound every ~5 s" pattern, but this is **unproven**. It is
  left unchanged because the AirDrop listener needs it.

### Other Wi-Fi defects seen

- The var 12 GO UMAC fatal `0x2010300b` struck again, about once an hour. It is the open trigger from the 12-18 notes,
  and it is not addressed here.
- The station had 480 data TX failures in the ~200 s log ring, all with status `0x97` (ITLInfraDiag: 3,853 "other"
  failures out of 230k, last fail `0x97`). `0x97` is not in Linux's `tx.h` status enum (the highest is `0x92`), so
  its meaning is unknown. It is not addressed here.
- airportd's 5 GHz scan results look normal: 5g153 and 5g116 are both in its BSS list. No DFS reporting defect was
  found.

## Fix (btcoex1)

1. **BT_PROFILE_NOTIFICATION is handled.** The 40-byte payload is stored (Linux `iwl_bt_coex_prof_old_notif` v4/5)
   and published live as `ITLBtCoex`. The pure logic is in `include/ItlBtCoex.hpp`, host-tested by
   `tests/bt_coex.cpp`.
2. **SMPS per Linux `iwl_mvm_bt_notif_per_link`.** It applies only to the station on 2.4 GHz, associated with an HT
   AP, and never when the firmware reports RRC on the station's PHY:
   - very high traffic (Coex Schema 2, capa 45) -> static SMPS;
   - low or high traffic -> dynamic SMPS;
   - otherwise off.

   It runs in the existing station PHY task (`chan_ctxt_task`) in mac80211's order. When turning SMPS on, the HT SM
   Power Save action frame goes first, then the PHY context receive chains (dynamic: 1 idle / 2 MIMO; static: 1/1
   with no diversity widening). When turning it off, the chains come back first and the frame follows. The state
   is tied to one association (node + AID), and a new association starts as "off". If Bluetooth is already busy
   when an association completes, the task is queued (the firmware only notifies changes).
3. **TX antenna per Linux `iwl_mvm_get_tx_ant`.** While Bluetooth traffic is high, host-rated frames on 2.4 GHz use
   antenna B. Frames whose rate the firmware chooses (station data, MLD station management) are untouched; the
   firmware's rate control already handles coex for those.
4. **Back to 5 GHz (roam bit 0x200).** This is in `include/ItlBandSteer.h`, host-tested by `tests/band_steer.cpp`.
   - While associated on 2.4 GHz with a good signal, the driver runs a roam scan after 2 min. Each time it finds no
     qualifying node, the next scan waits twice as long, up to 32 min. A new join resets the interval.
   - It leaves for a 5/6 GHz node of the same network when that node is at least about -65 dBm (net80211 5 GHz
     ratio threshold + 12 points).
   - The 5 -> 2.4 GHz leave still needs the 5 GHz node to be below -73 dBm. The 8 dB gap stops ping-pong.
   - Leaving works as it already did for 0x200: a deauth, then airportd rejoins from its own scan (airportd prefers
     5 GHz; at 01:28 it even tried 5 GHz at -80). Expect a ~2.5 s Wi-Fi gap when this happens.
   - ITLAudit's roam part adds `2.4 GHz band checks N, leaves for 5 GHz M`.

Checks: build is deterministic (two clean builds, same sha). The new strings are in the binary (`ITLBtCoex`,
`2.4 GHz band checks`, `smps told AP`, `btcoex1`). `kmutil print-diagnostics -p`: Dependencies OK; the only errors
are file ownership and code signature, which are expected for an OC-injected kext and are the same for every earlier
kit. Both host tests pass. `install.sh` and `rollback.sh` were run against a copy of both EFI profiles, and ocvalidate
reported no issues.

## Expected vs proven

| Claim | Status |
|---|---|
| Station moved to 2.4 GHz through the 0x200 leave at -77 dBm, then airportd's rejoin | proven (logs + ITLAudit) |
| Driver never returns to 5 GHz on its own; macOS's roam profile is refused | proven (code + `0xe00002c7` logs) |
| Firmware sends BT_PROFILE_NOTIFICATION and the driver dropped it | proven (ITL log ring) |
| A2DP flushes only while on 2.4 GHz, near-total starvation | proven for this boot (2,596 flushes, none on 5 GHz in 4 days except 3) |
| Missing SMPS / shared-antenna TX is what starves Bluetooth on 2.4 GHz | **likely, not proven**: it is the difference from Linux, but the exact firmware arbitration is not visible |
| btcoex1 removes the flushes on 2.4 GHz | **unproven**, needs the user's playback test after a reboot |
| Band steer brings the link back to 5 GHz within 2-32 min when 5 GHz >= -65 dBm | unproven on hardware (logic host-tested) |
| The A2DP grading the firmware reports for AirPods (low/high/very high) | unknown until `ITLBtCoex` is read on hardware |

## Install (user runs it, one change per boot)

```
zsh ~/hackintosh/usb/wifi-btcoex-20261220/install.sh status
zsh ~/hackintosh/usb/wifi-btcoex-20261220/install.sh kext     # OC + OCXE, backs up v5v, runs ocvalidate
# reboot
```

## Verify after the reboot (read-only; no load test is needed, normal listening is enough)

1. The kext is loaded: `ioreg -p IOService -d1 -l | grep -c ITLBtCoex` gives 1.
2. With the AirPods playing music:
   `ioreg -p IOService -d1 -l | grep '"ITLBtCoex"'`. Expect `notifs` > 0 and `grading` 2-4. On 2.4 GHz expect
   `smps told AP dynamic` (or `static`), `frames` >= 1, `errors 0`, `phy errors 0`, and `antenna B` growing.
   On 5 GHz `smps` stays `off`; that is correct.
3. Drop-outs (run after 5 minutes of playback):
   `/usr/bin/log show --last 5m --predicate 'process == "bluetoothd" AND eventMessage CONTAINS "Audio Queue full"' | wc -l`.
   This was 300-600 a minute on 12-20. The goal is about 0. Use `/usr/bin/log`: the shell's `log` is a function.
4. Band: `ioreg -p IOService -d1 -l | grep -o 'roam 1: [^;]*'`. Once a 2.4 GHz link has run longer than 2 min,
   `2.4 GHz band checks` or `leaves for 5 GHz` should grow. The Wi-Fi menu shows the channel.
5. No new firmware faults: `ITLFwCrashRecords count` stays as before. The GO's hourly `0x2010300b` is the known,
   separate issue.

If the AP reacts badly to the SMPS frame (Wi-Fi stalls only while the AirPods play on 2.4 GHz), roll back and report
the `ITLBtCoex` line.

## Rollback

```
zsh ~/hackintosh/usb/wifi-btcoex-20261220/rollback.sh <installed-backup-dir printed by install.sh kext>
zsh ~/hackintosh/usb/wifi-btcoex-20261220/rollback.sh v5v      # same result from the staged v5v copy
```

## RTLAirLink audit

The full table (28 rows, file:line in both trees) is in `RTLAirLink-audit.md`. Their repo was cloned read-only to
`~/hackintosh/downloads/rtlairlink-20261220/repo` (v1.1.1, `315ce8f`). Nothing in it was built or run.

- **Changes since the 12-18 analysis:** only their Bridge kext changed: bluetoothd/wifip2pd patched in a per-process
  copy (their issue #4), BT5 Rule 15 (one HCI 621 timeout triggers bluetoothd's stall recovery) and Rule 16 (a
  Realtek 0BDA:B86A event-mask quirk). The driver tree is identical, so every 12-18 Wi-Fi conclusion still holds.
- **BT coex:** n/a. Realtek runs coex on the host, Intel runs it in firmware. The idea that carries over, re-running
  coex whenever a link changes, is what this kit does through the 0xce notification and the per-association SMPS
  state. Their 2.4 GHz policy with two channels and Bluetooth connected is "TDMA off, PTA only" (`coex.c:6877`), so
  they have no A2DP fix for that case either.
- **AWDL scheduling, var 9/var 12 analogues, HE ioctl, real-time mode:** n/a. Each needs host channel control, which
  AX211 firmware does not give. They have no GO mode, so nothing maps to var 12.
  - Present by another mechanism: the discovery boost (our demandwin), the peer cache, the PM null before
    off-channel visits (our dcmps) and the BLE duplicate-filter fix (`-btleadvnodupfilter`, already installed).
- **Power save:** different on purpose. They turn PS off while AWDL is active to work around a Realtek firmware bug;
  our dcmps follows iwlmvm.
- **Band steering:** their limits were checked against fix 4. Same SSID, a weak-candidate floor, no override of an
  airportd-named BSSID (we never switch BSSID ourselves: we leave and airportd picks), and only fresh scan results
  (the roam scan frees the node table first). Their "no steering scan for 15 s after AWDL unicast" was not ported:
  our first check comes after 2 minutes and backs off to 32. If an AirDrop transfer stalls during a band check, that
  is the next refinement.
- **Possibly worth porting later, not done:** a wifip2pd D2D AAAA guard as an opt-in BTLEAdvFixup flag. Only do this
  if a second AirDrop send in a row stalls for 45 s; it is not related to this problem.

## Files

- `ForbiddenItlwm.kext`: btcoex1, sha256 above
- `btcoex-vs-v5v.patch`: source diff against v5v (`src/wifi-perf5v-awstart`)
- `install.sh`, `rollback.sh`
- `RTLAirLink-audit.md`
- `SHA256SUMS`

---

# btcoex2 (12-20 ~03:00): Wi-Fi joined at 54 Mbps 802.11a right after the btcoex1 boot

**Nothing installed.** Staged: `btcoex2/ForbiddenItlwm.kext`, ForbiddenItlwm 0.7.0 `forbidden-0.7.0-beta.4-btcoex2`,
binary sha256 `12b7b3b2e968d8467c87ad468102bd0be9fbda36c5e803a831ecd2799e275602` (Info.plist unchanged, `2b5c4324...`).
Source: `~/hackintosh/src/wifi-btcoex2-20261220` (btcoex1 tree + the fix). Diff against btcoex1:
`btcoex2/btcoex2-vs-btcoex1.patch`. No boot-args, var 12 unchanged.

## Verdict: btcoex1 did not cause it

This is an older, intermittent join defect that btcoex1 does not touch. The evidence:
- **The btcoex1 code paths were not active.** Grading was 1, and SMPS, antenna B and band steer only act on 2.4 GHz.
  `smps ... applies 0`, `antenna B 0`, `band checks 0`, `roam scans 0`.
- **The code is the same as v5v.** `btcoex-vs-v5v.patch` has no hunk in `ieee80211_match_bss`, `ieee80211_node_choose_bss`,
  `ieee80211_recv_probe_resp`, the assoc-response parser or the WCL join. The only `end_scan` change is inside the
  0x200 roam branch, which runs only in background scans.
- **The same boot recovered.** At 02:44:18 there was a link-down and airportd rejoined at 02:44:21. That join came up
  on the same btcoex1 kernel as 802.11ac, VHT80: ITLInfraPerf showed `tlc mode 2 width 2 nss1/nss2 0x3ff`, QoS data
  flowing, and system_profiler showed `802.11ac, 153 (80MHz)`.
- **The offending BSS is not new.** The foreign 11a BSS (below) has been in the scan results since 12-19 21:46,
  under v5v.

## Cause

net80211 keys a node by the transmitter address (addr2). It copies `ni_bssid` from addr3 of every beacon and probe
response (`ieee80211_recv_probe_resp`). `ieee80211_match_bss` checks only `ni_bssid` against the BSSID that macOS
pinned. So a node whose transmitter is a different device passes the pinned-BSSID check once that device sends a
frame with our AP's BSSID in addr3. If its RSSI is higher, `choose_bss` picks it. We then authenticate and associate
through that device.

At 02:37 that device was a legacy 11a transmitter on ch153. It has a different vendor OUI from every node of the home
mesh. Its own beacons hide the SSID, carry no HT/VHT and no WME, and use the same WPA/WPA2-TKIP security. Our
assoc response then had no HT, VHT or WME. The result:
- TLC NON_HT: `mode 0 ... legacy 0xff0`, OFDM 54 Mbps;
- no QoS: `qos on tid queue 0, plain 53164`;
- PHY context at 20 MHz;
- macOS shows `PHY Mode: 802.11a`.

The frame that put the home BSSID in that device's addr3 was not captured; the ring had rolled. What that device is
(a repeater or another radio) is unknown.

## Evidence (logs from this boot, read-only, identities masked)

- airportd asked for the home node: `Joining network (... channel=5g153/20, phy=n/ac, rssi=-52)` at 02:37:04.60,
  then `Will associate to [... rssi=-52]`.
- The join completed on another BSS. Auto-join METRIC at 02:37:10 showed `networkOUI=fc:4d:xx`,
  `networkPHYMode=a`, `networkRSSI=-46`.
  - Every other 5 GHz join from 12-19 17:40 to 02:49 showed `networkOUI=7c:00:xx`, `networkPHYMode=n/ac` (19 joins).
  - The 2.4 GHz join showed `48:b2:xx`, `n`.
- airportd recorded **two different BSSIDs, 4 ms apart, for this one join**: bssList `5g153/20 assoc 02:37:06.887` and
  `5g153/20 assoc 02:37:06.891`. The first is the BSSID the driver reports in ConnectComplete (the pinned one). The
  second is `ic_bss->ni_bssid`, after the foreign device's own beacon rewrote addr3. No other join in 3 days shows this.
- The scan results contain an SSID-less `phy=a` entry on 5g153 with exactly the home network's security: 61 sightings
  on v5v since 12-19 21:46, and again this boot at -45/-38 dBm, stronger than the home node's -52/-55.
- ITLInfraPerf at 02:39 showed `tlc config ... mode 0 width 0 ... nss1 0x000 nss2 0x000 legacy 0xff0`, `qos on tid
  queue 0`. ITLInfraDiag showed `PHY0 ... ch153 width 0`. After the 02:44 rejoin: `mode 2 width 2 ... 0x3ff`, QoS 10809.

## Fix (btcoex2)

1. `ieee80211_match_bss`: a candidate must be the BSS itself, with transmitter == BSSID (`itl_bss_ta_ok`,
   `include/ItlBandSteer.h`). An infrastructure AP always sends beacons and probe responses with addr2 == addr3, and
   this net80211 builds no nodes for nontransmitted multiple-BSSID profiles, so no real AP is excluded. The check
   covers WCL joins, the 0x200 roam and the btcoex1 band steer, since all of them go through `choose_bss`.
   ITLAudit's roam part adds `foreign-transmitter candidates refused N`. N counts named candidates that would
   otherwise have passed the BSSID check, once per scan evaluation.
2. WCL: the BSS information and the associated-beacon snapshot that macOS reads (`wclBssInfo`, `wclBeaconInfo`) come
   only from the BSS's own beacons, not from a foreign transmitter that claims its BSSID. Otherwise macOS could show
   the 11a BSS's data even while we are on the right node.

Checks:
- Two clean builds give the same sha. The new strings are in the binary (`foreign-transmitter candidates refused`,
  `btcoex2`).
- `tests/band_steer.cpp`, with new transmitter/BSSID cases, and `tests/bt_coex.cpp` pass. The header also compiles
  as C99.
- `kmutil print-diagnostics -p`: Dependencies OK. The only errors are ownership and code signature, as for every
  OC-injected kit.
- install.sh `kext2`, rollback.sh `btcoex1`, rollback.sh `v5v` and rollback.sh `<backup>` were run against a copy of
  both EFI profiles; ocvalidate reported no issues.

## Expected vs proven

| Claim | Status |
|---|---|
| The 02:37 link was legacy 11a/54 Mbps with no QoS, on a BSS other than the one airportd asked for | proven (METRIC OUI/PHY, double bssList entry, ITLInfraPerf) |
| btcoex1 code did not cause it | proven: same join/selection code as v5v, btcoex1 paths idle, same boot reached VHT80 at 02:44 |
| The mechanism is a foreign transmitter's frame with the home BSSID in addr3 passing the pinned-BSSID check | **inferred from code**: it is the only path by which `ic_bss` can be a node whose BSSID later differs from the pinned one; the frame itself was not captured |
| btcoex2 stops such joins | **unproven on hardware**: the defect is intermittent; it needs the foreign device heard during the join scan |

## Install (user runs it, one change per boot)

```
zsh ~/hackintosh/usb/wifi-btcoex-20261220/install.sh status
zsh ~/hackintosh/usb/wifi-btcoex-20261220/install.sh kext2    # OC + OCXE, backs up the installed kext, ocvalidate
# reboot
```

## Verify after the reboot (read-only)

1. Check the PHY mode:
   `system_profiler SPAirPortDataType | sed -n '/Current Network/,/MCS/p' | grep -E 'PHY|Channel|Rate'`.
   Expect `802.11ac` (or `ax`), `153 (5GHz, 80MHz)` and a rate above 54.
2. Check the TLC config:
   `ioreg -p IOService -d1 -l | grep '"ITLInfraPerf"' | grep -o 'tlc config:[^;]*;\|data:[^;]*'`.
   Expect `mode 2` (VHT) or `3`/`4`, `width 2`, `nss1 0x3ff`, and `qos on tid queue` > 0. `mode 0 ... legacy` is
   the failure.
3. Check the new counter: `ioreg -p IOService -d1 -l | grep -o 'foreign-transmitter candidates refused [0-9]*'`.
   A value > 0 means the foreign 11a device was heard and refused. 0 is also fine (it was not heard).
4. The btcoex1 checks above still apply.

## Rollback

```
zsh ~/hackintosh/usb/wifi-btcoex-20261220/rollback.sh <installed-backup-dir printed by install.sh kext2>
zsh ~/hackintosh/usb/wifi-btcoex-20261220/rollback.sh btcoex1   # staged btcoex1 caf8d0a1
zsh ~/hackintosh/usb/wifi-btcoex-20261220/rollback.sh v5v       # staged v5v 2bd6bd85
```

`installed-backup-20261220-021754` (v5v, from the btcoex1 install) was deleted by mistake while the scripts were
tested. It was recreated from the staged v5v kext (same sha 2bd6bd85); see `NOTE.txt` there. It is equivalent to
`rollback.sh v5v`.
