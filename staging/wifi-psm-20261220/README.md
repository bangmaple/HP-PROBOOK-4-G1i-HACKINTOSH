# ForbiddenItlwm 0.7.2 "psm-idle" (staged, NOT installed)
Base: installed ca93fdc0 (hybrid+umac, 0.7.1). Marker `forbidden-0.7.2-psm`, binary sha256
`5f8e597bc833eee08fcc65f3b9bb95eb34cbb19095f3dcc5f4bf98ebce17e7ca`. Source: ~/hackintosh/src/wifi-psm-20261220
(`python3 tools/build.py --target tahoe`). Patch: 0001-psm-idle.patch (ItlIwx.cpp only) + marker.patch (tools/build.py),
both `patch -p1` clean on ~/hackintosh/src/wifi-hybrid-umac-20261220 (re-checked). No new boot-arg, no sudo in scripts.
With the same boot-args as today the new code is dormant: installing it alone changes nothing except the ITLAudit suffix.

## Root causes (read-only evidence, 2026-12-20 ~22:45-23:00, on battery, not a clean idle)
1. psmawdl 0: `itlAuditPsmWanted` (ItlIwx.cpp) returns false whenever the AWDL listener MAC exists unless itlaudit 0x10 is
   set: `if (awdlCoexAdded && !(bits & kItlAuditPsmAwdl)) return false`. Live: `psm 1 psmawdl 0`, PM sends 7, last 0, GO off
   (nekogo 0, var 9). The listener is a passive P2P_DEVICE-like MAC. Linux mvm/power.c `iwl_mvm_power_get_vifs_iterator` skips
   NL80211_IFTYPE_P2P_DEVICE (never counted) and `iwl_mvm_power_set_pm` only drops PM for an ACTIVE GO/AP on the SAME channel
   (different channel: PM stays on, our 0x4000). Our rule was stricter than Linux.
2. Wakeups from our kext: coex tick `awdlCoexTxTimer` every 113 ms (~8.8/s) even when nothing uses AWDL (kAwdlCoexTxPeriodMS);
   AW-start/end events at each EAW (protocol, left alone); WCL link-quality post every 2 s (+ beacon posts, 1095 beacon /
   480 periodic posts so far) because `itlwm_lqmint` is unset (and the boot-args are at the 1023 B limit, OCXE 1010 B).
3. Log spam, 10 min `log show` (kernel + 80211): 74k lines = ~7.4k/min. Not our XYLog. Top: IO80211Family
   `com.apple.p2p.en1: set Datapath Open needsTrigger 0` ~916/min, airportd `APPLE80211_M_RSSI_CHANGED/39 (en1)` + `Per-MLO
   link stats` ~91/min each, IONPeerManager `reportDataPathEvents ... RSSI_CHANGED` ~74/min (RSSI chain = our LqmUpdate every
   ~2 s). Rest is user space (tailscale SYN/CFIL ~400/min, code signing ~220/min, agent shells ~210/min). PROVEN: RSSI chain
   comes from our 2 s post. NOT PROVEN: that "set Datapath Open" falls with it (it comes in bursts of ~8 inside
   reportDataPathEvents, so likely partly); measure after (command below).

## Change (all behind itlaudit 0x20000 "psmidle"; needs 0x08 PSM and 0x10000 hybrid already set in 0x1ea8f)
- PS with the listener present is granted only when: no GO (`itlNekoGo` 0), and no awdl0 demand (hybrid demand clock,
  = frames to awdl0 burst or peer registration) and no coex data for `debug.itl_psm_quiet_s` seconds (default 10).
  Any demand flips it off at the next coex tick (<=113 ms, or the stretched tick) and var 12/GO takes over as before.
  Without hybrid (0x10000) it is never granted (demand is not tracked then).
- Runtime sysctls, registered only when the bit is set (all CTLFLAG_RW, int, validated, no cross-CPU call):
  `debug.itl_psm_quiet_s` 1..300 (10); `debug.itl_idle_tick_ms` 0 or 113..1000 (default 0 = 113 ms as today; applies only
  while quiet and only when nothing shortened the period); `debug.itl_lqm_int_s` 0..60 (WCL link-quality interval; 0 = every
  update as today; with the bit set the boot default is 10 s, an explicit `itlwm_lqmint` wins).
- ITLAudit suffix: `; psmidle N (quiet Xs, grants G, tick Tms, lqm Ls); pcie lnkcap 0x.. lnkctl 0x..`
  (`ioreg -l -w0 | grep -oE '"ITLAudit" = "[^"]*"'`). lnkctl bit1 = L1 enabled (read back after our write), bit0 = L0s.

## ASPM L1 (itlaudit 0x20) vs Linux
- Linux: ax210/bz/sc `.pcie_l1_allowed = true`; iwl_pcie_apm_config only sets CSR_GIO_REG L0S_DISABLED (L0s never used), never
  writes LNKCTL; L1/L1.2 and LTR are left to PCI core/BIOS. iwl_pcie_set_ltr writes LTR only for non-integrated AX210/22000
  (AX211 = integrated Bz/So: nothing). Our iwx_apm_config (ItlIwx.cpp ~5191) does the same GIO write, always clears L0s, and clears
  L1 unless 0x20; iwx_set_ltr / iwx_apm_init match gen2. So the driver programs it the same as Linux; 0x20 only stops our
  clearing. Whether L1 actually engages depends on macOS/OC setting it on the root port too: ioreg shows no ASPM state, so the
  new lnkctl field is the check. Risk: macOS has no iwlwifi-style L1 workaround set; failure mode would be firmware/PCIe timeouts
  or a hang on resume, never hardware-tested. L1.2 (substates, LTR) is not something this driver can enable; if it stays at L1
  only, expect the lower end of the 0.5-1.0 W estimate. Test last, one change per boot, with sleep guard (0x01) kept.

## Proposed boot-args (not applied; same length, 1010 B OCXE unchanged)
1. itlaudit=0x3ea8f (adds 0x20000). Verify `psmidle 1 ... grants` rises when idle, `psm sends`/`last` shows 1 and AirDrop still
   discovers (open Finder AirDrop; `ITLHybrid` should go var 12 on use and PS off).
2. Later, separate boot: itlaudit=0x3eaaf (adds 0x20 L1). Check lnkctl bit1 and wake from sleep.
Edit with the existing `~/hackintosh/usb/battery-saver-20261220/itlaudit-switch/itlaudit-switch.sh <mask>`.

## Install / verify / rollback
```
cd ~/hackintosh/usb/wifi-psm-20261220 && shasum -a 256 -c SHA256SUMS
zsh install.sh status          # read-only
zsh install.sh kext            # needs OC and OCXE both on ca93fdc0; backs up kext+config to ~/hackintosh/backups/wifi-psm-*; ocvalidate
# reboot, then: ioreg -l -w0 | grep -oE '"ITLAudit" = "[^"]*"' | grep -oE 'psmidle[^;]*;[^;]*'
sysctl debug.itl_psm_quiet_s debug.itl_idle_tick_ms debug.itl_lqm_int_s   # only exist with 0x20000
zsh rollback.sh <backup dir>   # restores ca93fdc0 in both profiles
```
Runtime A/B without reboot (root): `sudo sysctl debug.itl_lqm_int_s=0` (old LQM rate), `debug.itl_idle_tick_ms=300` (try; 0 = off).
Log rate check: `rtk bypass log show --last 10m --predicate 'process=="kernel" OR sender CONTAINS "80211"' --style compact | wc -l`
(was 74k/10 min), and count `RSSI_CHANGED` / `Datapath Open` lines.

## Checks done on the build
Info.plist CFBundleVersion/ShortVersion 0.7.2; undefined symbols identical to ca93fdc0 (`nm -u` diff empty; sysctl_handle_int,
sysctl_register_oid, sysctl_unregister_oid already imported); no mp_rendezvous/mp_cpus_call (nm -u and strings: 0); target is
tahoe with -DAIRPORT_WCL and the change is in the binary (strings `forbidden-0.7.2-psm`, `psmidle %d`, `itl_psm_quiet_s`,
`itl_idle_tick_ms`, `itl_lqm_int_s`, `lnkctl 0x`; none sits in `#ifndef AIRPORT_WCL`). install.sh/rollback.sh dry-run on a temp
copy of OC+OCXE: installed, ocvalidate clean, rolled back to ca93fdc0.

## Expected savings and risks (design reasoning, no load test allowed; treat as estimates)
- PS while idle with listener: the radio dozes between beacons; ~0.3-0.8 W typical (Linux power_save on AX211 range 0.5-1 W,
  part of it needs L1). LQM 2 s -> 10 s: ~80% fewer RSSI_CHANGED chains (airportd/IONPeerManager/IO80211 ~1.5/s -> ~0.1/s).
  Idle tick stretch (opt-in): 8.8/s -> 3.3/s at 300 ms.
- Risks: (a) PS with an AWDL listener on the station's channel can miss listener frames while dozing: gated to 10 s of no
  awdl0 use, and AirDrop use returns to the old path within one tick, but the first frames of a new AirDrop session may be
  missed. If discovery gets slower, set `debug.itl_psm_quiet_s=60` or drop 0x20000. (b) RSSI updates reach macOS only every
  10 s or on a >=3 dB change (menu bar RSSI, roaming hints slower). (c) a stretched tick (opt-in) delays PSF/retarget work
  by up to the period. (d) ASPM L1 untested on hardware.
- Not done: IO80211 "Datapath Open" has no knob in our kext. AW start/end events (protocol) and the 1 Hz watchdog are unchanged.
