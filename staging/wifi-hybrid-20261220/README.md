# wifi-hybrid-20261220 (kext 0d1ec24c, version 0.7.1, marker forbidden-0.7.1-hybrid)
Base: btcoex3d-trace 45ac2e3f. Source: ~/hackintosh/src/wifi-hybrid-20261220 (patch: hybrid-vs-btcoex3d-trace.patch). Not installed.

## What it does
itlaudit bit 0x10000 (needs 0x800 and itlnekovar=12, both already set). The boot starts as var 9 (listener shared on the
station's channel, ~300 Mbps). The var-12 GO (own PHY, ch6/20, time-shared) is brought up only while macOS uses awdl0 and
torn down again after:
- demand = a peer traffic registration (IO80211 setAWDL_PEER_TRAFFIC_REGISTRATION) or >= 6 frames handed to awdl0 within 10 s.
- GO up when demand and no fault cool-down; GO down 60 s after the last demand. The move is the existing fixdfs own<->shared switch (min 30 s apart, 5 s settle).
- Firmware fault or router trip: GO off 10 min (existing fault path, then cool-down), 3rd time: shared for the boot.
- Bit off (kext alone) = exactly 45ac2e3f behaviour.
Registry: `ioreg -l -w0 | grep ITLHybrid` (var, ups/downs, peer/frames demand counts, last demand age, go offs); ITLAudit "nekogo" fields as before.

## Install (no sudo)
- `zsh install.sh status`, `zsh install.sh kext` (kext only, inert), `zsh install.sh enable` (kext + itlaudit 0xea87 -> 0x1ea87 in OC and OCXE; OCXE boot-args 1010 B), `zsh install.sh disable`.
- Refuses unless OC and OCXE both hold 45ac2e3f. Backups of kext+config.plist in ~/hackintosh/backups/wifi-hybrid-<ts>. ocvalidate runs per profile.
- Rollback: `zsh rollback.sh <backup dir>` or `zsh rollback.sh bootarg`.

## Test after reboot
1. Idle: `ioreg -l -w0 | grep -o 'ITLHybrid.*'` shows var 9, go 0; speedtest/iperf ~300 Mbps.
2. Same-Wi-Fi AirDrop (iPhone on the same Wi-Fi): works as var 9; ITLHybrid ups may or may not increment.
3. Cellular AirDrop (iPhone Wi-Fi off/cellular): ITLHybrid ups 1, var 12 within ~5-35 s of opening AirDrop, transfer, then downs 1 about 60 s after.
4. If ups never rises on cellular AirDrop, demand signal does not reach awdl0 early enough: report peer/frames counts.
5. If var stays 12 while idle: background awdl0 traffic trips the burst threshold (peer/frames counters rise): report them.
