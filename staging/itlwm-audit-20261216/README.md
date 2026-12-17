# itlwm-audit-20261216: ForbiddenItlwm awdl49 + itlaudit1 (sleep guard, upstream fixes, opt-in power save)

Kext `ForbiddenItlwm.kext` (tahoe). Binary sha256 `7cad698e95488583dbdfc99916f92d4531614c311865236eb6c54f701bd96abd`.
- Built twice from `~/hackintosh/src/itlwm-audit-20261216`. The two builds are byte-identical.
- Build command: `python3 tools/build.py --target tahoe --out <dir>`.
- **Reproducibility gate:** the unmodified copy of the awdl49 tree rebuilt to 9d6d4918 from the new path before any edit.
- `nm -u` is identical to awdl49. Warnings: 3, same as before.
- Patch: `itlaudit1.patch`, against `~/hackintosh/src/ForbiddenItlwm-awdl49`. It touches 4 files: `ItlIwx.cpp`, `ItlIwx.hpp`, `AirportItlwmV2.cpp` and the `build.py` marker. The marker is now `forbidden-0.7.0-beta.4-itlaudit1`.
- `CFBundleVersion` stays at 0.7.0, the same convention as every awdl build. Tell builds apart by sha.
- The repo's host tests were already broken on awdl49 (see `usb/forbiddenitlwm-awdl49/python-tests.txt`), so they were not used here.

**Nothing is installed.**

## 0. Finding that matters most: the EFI is still on stage **77**, not 70 (proven)

Both OC and OCXE `config.plist` still carry the stage-77 flags:
- `itlawdlmactype=8`
- `itlawdlownchan=6`
- `itlawdlcfg=0x3e37dffffff`, which includes the mcastport bit.

The kext is awdl49 9d6d4918. The script's stage 70 means the awdl44 kext with `itlawdlcfg=0x3e33dffffff` and no mactype/ownchan.

What happened on 12-16:
- At 02:44 `awdl-stage.sh 70` made its backup, `config-OC-awdlstage70-20261216-024413.plist`.
- It never wrote. OC's `config.plist` still has mtime 02:32, the stage-77 write.

Effect on this boot (17:47):
- `ITLFwCrashRecords count 2`: firmware asserts at 9.7 s and 10.0 s (id 0x71, gen 1 and 3).
- `MAC type fallbacks 1 (from type 8)`.

So **every boot restarts the firmware twice**, while the driver tries the GO listener and then falls back. After that, Wi-Fi works (router ok 85000, fail 0).

Fix: `zsh install.sh stage70`. It changes only boot-args, using the exact values that `awdl-stage.sh 70` computes. I checked this by running the script's own transform on a scratch copy. It keeps the awdl49 kext, which is a superset of awdl44.

## 1. Upstream status (task 1)

| Source | Head | Relevant to us? |
|---|---|---|
| OpenIntelWireless/itlwm master | 53c51c2 (2024-06-09, v2.4.0) | Stale. Everything is in ForbiddenItlwm already. |
| retropineaple/ForbiddenItlwm main / next-release | d11dfc9 = **our base** (0.7.0-beta.4, 12-12) | Nothing newer on main. |
| ForbiddenItlwm `0.8.0-on-beta4` (6 commits, 12-12) and `0.8.0-cont.exp` | a958c9c | All of it is Continuity Camera / RTG / AWDL timeline / ranging counter / UMI TX-status byte. That is AWDL, which is parked, so **not ported**. |
| ForbiddenItlwm issues | #149 MCC source 9 lockout | Not applicable: our tree never sends `IWX_MCC_SOURCE_MCC_API`; `itlwm_cc` doesn't use it. |
| | #105 TVQM `first_data_qid` | Already in. |
| | #148 TID flush before REMOVE_STA | AWDL paths only. |
| | #179/#180 Meteor Lake 7E40 on the MLD API | Our 7740 already runs MLD. |
| laobamac/itlwm (Tahoe fork, Oct–Nov 2026) | `bd3aadf` + `71f2900` poll_bit all-ones | **Missing. Ported (0x02).** |
| | `71f2900` RX copy only the used bytes (VT-d) | **Missing. Ported (0x04).** The helpers were already in compat.cpp, but unused. |
| | `cb68d47` scan dwell, `1ccc997`/`d8a3979` VHT160/width fallback, `90deeb0` no VHT on 2.4 GHz, `71f42de` WPA3 transition, PMF #29 | Already in. |
| amane1234/ForbiddenItlwm `rust-core` (34 ahead, 0 behind, 12-16) | `7a1d72b` firmware power save + keep L1 | **Ported as opt-in 0x08/0x20.** It is enabled by default there, but "not tested on hardware". |
| | `7024800` beacon filter | Not ported (our beacon-abort follows PSM already). |
| | `de44fd6` faster join after wake | Not ported: it touches net80211 timing; candidate for the next round. |
| | CSA follow, SAR, TWT, A-MSDU to AP | Not ported: behaviour changes on a working daily link. |

Tahoe IO80211 changes: none since 26.7.3/26.7.4 that affect the station path (upstream lists 25G424/25G429 as verified). 6 GHz is deferred by the user.

## 2. Forks considered

GitHub API, `git ls-remote` and fetch, 2026-12-16. "Ahead/behind" is measured against d11dfc9.

| Fork | Activity | vs base | What it has | Trust | Used? |
|---|---|---|---|---|---|
| [amane1234/ForbiddenItlwm](https://github.com/amane1234/ForbiddenItlwm) `rust-core` | 12-16, 34 commits in 1 day | +34/−0 | Firmware PSM, L1, beacon filter, TWT, CSA, SAR, faster join, Rust parsers | New, 0 stars, AI-co-authored, **untested on hardware** | PSM + L1 as opt-in |
| [laobamac/itlwm](https://github.com/laobamac/itlwm) | 11-24 | separate lineage (base of the Tahoe port) | poll_bit, RX trim, scan dwell, VHT fixes, WPA3 transition | Known Tahoe fork; ForbiddenItlwm merged most of it | 2 fixes ported |
| [blackmailswitch/ForbiddenItlwm](https://github.com/blackmailswitch/ForbiddenItlwm) `6ghz-join` | 12-16 | +51/−29 | 6 GHz steering/HE without HT, ioreg journals | Upstream contributor (PMF #29) | No: 6 GHz deferred |
| [mor3a/ForbiddenItlwmEnhanced](https://github.com/mor3a/ForbiddenItlwmEnhanced) | 12-16 | +10/−0 | Continuity Camera, AirPods HFP, hotspot | 3 stars | No: AWDL/BT |
| [kauansilvalopes/ForbiddenItlwm](https://github.com/kauansilvalopes/ForbiddenItlwm) `meteor-lake-*` | 12-15 | +1..3 | MTL 7E40 MLD port (= upstream PR #179, CodeBH0 api83) | PR author | No: our 7740 already runs MLD fw 92 |
| [aleramosdev/ForbiddenItlwm](https://github.com/aleramosdev/ForbiddenItlwm) | 12-15 | +2..5/−47 | Continuity llw, ADDBA TID priority, Miracast | Upstream contributor (#162) | No |
| [WarnerATCN/ForbiddenItlwm](https://github.com/WarnerATCN/ForbiddenItlwm) | 12-09 | +1..6/−29..1121 | AirDrop discovery experiments | 5 stars | No: parked |
| [ann0see/ForbiddenItlwm](https://github.com/ann0see/ForbiddenItlwm) | 12-12 | +1..2 | Auto Unlock ranging probe, WPA3 SAE | Upstream tester | No |
| [TranPhuong319](https://github.com/TranPhuong319/ForbiddenItlwm), [coolchenK](https://github.com/coolchenK/ForbiddenItlwm), ~40 more | Nov–Dec | 0–4 | Mirrors / AWDL tweaks | n/a | No |
| [Ersiter/Eric-AirportItlwm](https://github.com/Ersiter/Eric-AirportItlwm) | 12-13, 1516 commits | separate lineage | BE200/Wi-Fi 7, MLD GO/AWDL, FTM; stability work is on BE200 | 36 stars, large diff | No: no AX211 power/sleep fix found in `git log` |
| [jzrodriguez98/itlwm](https://github.com/jzrodriguez98/itlwm) | 12-13 | itlwm + ForbiddenItlwm beta.4 merge | AWDL integration | 39 stars | No: nothing beyond beta.4 for us |
| [minhnhan-tran/AirportItlwm](https://github.com/minhnhan-tran/AirportItlwm) | 12-02 | separate | macOS 27 assoc, PS only after port authorized (`ea033c7`), laobamac PR #44 PS | 7 stars | Idea used: PSM waits for `ni_port_valid` |
| [iPhone3Gssss/AirportItlwm-BE200-Fix31-RSSI](https://github.com/iPhone3Gssss/AirportItlwm-BE200-Fix31-RSSI), [FateLightX/AirportItlwm-BE200](https://github.com/FateLightX/AirportItlwm-BE200), [jkbuha/AirportItlwm-BE201](https://github.com/jkbuha/AirportItlwm-BE201) | Oct–Dec | binary / one import | BE200/BE201 only | Binary uploads, low trust | No: different hardware |
| [CodeBH0/itlwm](https://github.com/CodeBH0/itlwm) | 10-18 | = laobamac lineage | Base of MTL api83 | | No |

Downloads are in `~/hackintosh/downloads/itlwm-audit-20261216/`: bare clones only. Nothing from them was built or run.

## 3. Code review with S0ix in mind (task 2)

### What the driver does at system sleep (proven, from source and the S0ixStandby reports)

The path:
1. `setPowerStateOff`
2. `disableAdapter` → `ItlIwx::disable` → `iwx_stop`
3. `iwx_stop_device`, which does, in order:
   - disables interrupts and RX DMA
   - drops MAC_ACCESS_REQ
   - `iwx_apm_stop`, which does the *op_mode_leave* ME handshake (PREPARE | ENABLE_PME) and stop-master
   - clears INIT_DONE
   - SW reset
   - re-arms the RF-kill interrupt
   - `prepare_card_hw`
   - frees the firmware DMA

**The firmware is not running during sleep.** The step order equals Linux `_iwl_trans_pcie_gen2_stop_device`, plus the unload-time ME handshake.

`-s0ixwifipm` then puts 00:14.3 in D3: the halt report says `CNVI_D3 ok`.

What is still NO at halt: `CNVI_PG` and `CNVI_V1P05` (vnn_misc bit 31). For comparison:
- S0ixStandby FINDINGS §16 shows that on RPL/ADL, ForbiddenItlwm's stop is enough for **S0i2.0** even while "CNVI" stays listed at halt.
- Linux iwlmld does a *firmware-D3* "no-WoWLAN suspend" (`D3_CONFIG_CMD` + `iwl_trans_d3_suspend`) instead of a stop.
- The CNVi block also holds the **Bluetooth core** (USB HS10), and the BT firmware keeps running.

**Conclusion (likely, not proven):**
- CNVi PG/V1P05 is not something the Wi-Fi driver is still missing. The BT core is the prime suspect.
- It is also **not the limiting factor now**: the package never leaves PC0/PC2 (`CPU_C10 NO`, PC10 0 %), so no CNVi change can show up in power until PC10 is reached.
- `_PS3` for CNVW is effectively a no-op (`S023` is an empty method in the DSDT).

What was implemented for it:
- **0x01 sleep guard:** no MMIO and no commands to the stopped/D3 device.
- **0x40 opt-in power-gate experiment:** the Linux `force_power_gating` sequence on the system-sleep stop.

Firmware-D3 (the iwlmld suspend flow with the IPC sleep handshake) was **not** done. It is a large and risky change, and it has no measurable benefit before PC10. Section 6 has the attribution tests (BT off / Wi-Fi off) to run first.

### Idle and sleep findings

| # | Finding | Evidence | Action |
|---|---|---|---|
| R1 | About 10 AWDL/coex timers keep firing with the HAL disabled: awdlCoexTx every 1–113 ms, AW-start every 100 ms on the watchdog loop (posts AW events to IO80211 while off), awdlRx, coex cycle, RF-kill poll (MMIO on a D3 device reads all-ones = "released") | Source (sleep-audit E review, re-checked on awdl49) | **0x01**: 1 Hz idle while disabled, RF-kill MMIO skipped while asleep, host commands refused once the device is stopped |
| R2 | `iwx_poll_bit` accepts 0xffffffff as "bits set": false success right after resume or on a dead device | Source; laobamac bd3aadf | **0x02** |
| R3 | RX copies the whole 4 KB bounce buffer per frame (VT-d build), and stale bytes past the frame can parse as a packet | Source; laobamac 71f2900 | **0x04** |
| R4 | Firmware power save never enabled: MAC power = `POWER_SAVE_ENA` only, so the radio stays awake between beacons the whole time it is associated (ITLInfraAirtime: "default (device PS, MAC CAM)") | Source line `iwx_power_build_cmd` | **0x08 opt-in** (Linux default 100 ms timeouts, after port auth, never with the AWDL listener unless 0x10) |
| R5 | Driver clears PCIe L1 in Link Control (OpenBSD heritage; Linux keeps it) | Source `iwx_apm_config` | **0x20 opt-in** |
| R6 | Daily cfg carries diagnostics: `-itllog` ring, windiag, txrate, rx/pkt/perf/infradiag (bits 12–14, 20, 32, 33, 37) | Decoded `0x3e33dffffff` | Left as is. `-itllog` only fills a RAM ring (XYLog is kprintf otherwise), so it costs little; the diag timers piggyback on the coex tick. Candidate for a later lean cfg. |
| R7 | Kernel log: about **4 000 IO80211 lines/min** ("AWDL SANITY FAILURE: Back to Back start events", AW start lines), from the AWDL AW-start emulation running while AirDrop is parked; plus about 500/min corecapture "Scan Updated" for the current BSS about every 100 ms; plus about 1 700/min "compose failure" lines with no sender | `log show --last 1m`, counted by sender | Not changed (AWDL parked; the default stays identical). The real lever is dropping the AWDL emulation from boot-args, which would also remove fixdfs2 off-channel windows. That is a user decision, because "AirDrop via LAN" might depend on awdl0. |
| R8 | Locks: none new found; setProperty on the registry root from the coex tick every 2–10 s (string building) | Source | none |

## 4. What `itlaudit` does

- Bits: one boot-arg, `itlaudit=<hex>`, read once.
- Default when it is absent: **0x7**.
- `itlaudit=0` = awdl49 9d6d4918 behaviour exactly. This is the kill switch for everything.
- Live status: `ioreg -l -w0 -d1 | grep ITLAudit`.

| Bit | Default | What |
|---|---|---|
| 0x01 | on | Sleep guard (R1). Changes only the "HAL disabled" state: sleep or Wi-Fi off. |
| 0x02 | on | poll_bit all-ones never counts as success (R2) |
| 0x04 | on | RX copy only the used bytes (R3) |
| 0x08 | off | Firmware power save (R4). With stage 70 the AWDL listener station probably exists all the time, so on its own this may never engage. `ITLAudit` "psm sends / last" shows it. |
| 0x10 | off | 0x08 also while the AWDL listener exists (experimental; iwlwifi doesn't do this) |
| 0x20 | off | Keep PCIe L1 (R5) |
| 0x40 | off | Sleep power-gate experiment (HPM PG_EN\|SLP_EN on the system-sleep stop) |

Proven vs speculative:
- Proven: the build is reproducible, imports are unchanged, the defaults only add guards or match upstream-tested code.
- Not proven: that any bit lowers measured power. None of it has run on hardware yet.

## 5. Install (the user; one change per boot)

```
cd ~/hackintosh/usb/itlwm-audit-20261216
zsh install.sh status          # read-only
# Boot A: fix the stage mismatch first (boot-args only, kext unchanged)
zsh install.sh stage70         # then reboot
# Boot B: the kext (defaults 0x7)
zsh install.sh kext            # backs up the old kext + config, copies into OC and OCXE, verifies sha, ocvalidate; reboot
# Boot C (optional): firmware power save
zsh install.sh audit 0xf       # reboot; 'zsh install.sh audit -' removes it again
# Later, optional, one per boot: audit 0x1f (PSM with listener), 0x27 (L1), 0x47 (sleep PG)
```

The config backups go to `~/hackintosh/backups/config-{OC,OCXE}-itlaudit-<step>-<ts>.plist`. The old kexts go to `installed-backup-<ts>/`.

## 6. Verification (after each boot; Ethernet unplugged, en1 = Wi-Fi)

```
shasum -a 256 /Volumes/OCBOOT/EFI/{OC,OCXE}/Kexts/ForbiddenItlwm.kext/Contents/MacOS/ForbiddenItlwm | cut -c1-8   # 7cad698e
sysctl -n kern.bootargs | wc -c                                    # < 1023
sysctl -n kern.bootargs | tr ' ' '\n' | grep -E 'itlawdl(cfg|mactype|ownchan)|itlaudit'
ioreg -l -w0 -d1 | grep -E '"(ITLAudit|ITLFwCrashRecords|ITLInfraPerf)"' | cut -c1-400
ioreg -l -w0 -d1 | grep -o '"ITLAWDLRxSummary" = "[^"]*' | grep -o 'router ok [^;]*\|MAC type fallbacks [^;]*'
```

Pass criteria:
- After stage70: `ITLFwCrashRecords count 0` and `MAC type fallbacks 0`.
- After kext:
  - `ITLAudit` shows `itlaudit 0x7`.
  - ITLInfraPerf "tx to router" failed stays at about 0.
  - Same throughput as before (speed test on en1).
  - After a sleep/wake: `guard idles` > 0, `poll all-ones timeouts` 0 or small, Wi-Fi rejoins by itself.
- With 0x08:
  - `psm sends` > 0 and `last 1`. If it shows `last 0`, the AWDL listener is up; try 0x1f, or accept it.
  - Ping RTT to the router at idle rises by a few ms. That is normal for PS.
  - Watch for `ITLInfraPerf` failures.
- Sleep: within 10 min of the wake, run `zsh ~/hackintosh/usb/sleep-audit-20261215/after-sleep-report.sh itlaudit` and compare `CNVI_PG/CNVI_V1P05` at halt.

CNVi attribution tests (no code, one sleep each, same report):
1. Bluetooth off before sleep.
2. Wi-Fi off before sleep.
3. Both off.

If CNVI_PG turns ok only with BT off, the blocker is the BT core, not this driver.

## 7. Rollback

- `zsh install.sh audit 0`: this kext with every change off, same as awdl49.
- `zsh rollback.sh installed-backup-<ts>`: puts back the exact previous kext in both profiles.
- `zsh rollback.sh awdl49`: the staged 9d6d4918.
- `zsh rollback.sh config <ts>`: restores a boot-args step from `~/hackintosh/backups`.

The install and rollback scripts were tested end-to-end on a scratch copy of both EFIs: kext → stage70 → audit 0xf → audit - → rollback (kext, awdl49, config). ocvalidate reported "No issues found" each time.

## Files

- `ForbiddenItlwm.kext`
- `itlaudit1.patch`
- `install.sh`
- `rollback.sh`
- `logs/` (b0 = repro gate 9d6d4918, b1/b2 = 7cad698e)
- `SHA256SUMS`
