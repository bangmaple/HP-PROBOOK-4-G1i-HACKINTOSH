# WTLWireless review (2026-12-20): nothing to port

Result: no kext built, nothing staged to install. No install.sh/rollback.sh on purpose; installed Wi-Fi stays ForbiddenItlwm btcoex3b (de5c1b1c) or btcoex3c (347ad9f1).

## What WTLWireless is
- https://github.com/watchthelight-labs/WTLWireless, branches main, recovery-0.12, scan-cache-roc (69 commits total, last push 2026-11-27).
- A MediaTek MT7925 / MT7927 (Filogic 360) Wi-Fi + Bluetooth-firmware-loader kext for macOS, ported from Linux mt76 v6.18 (src/core: MtkFw, MtkScan, MtkJoin, MtkNet, MtkBa, MtkPower, MtkSec, MtkDma), plus a native IO80211/WCL front end with per-build ABI headers (abi/24H32, 25G241, 25G332, 25G416) and src/bt (MT7925 BT loader).
- Not itlwm-derived, no shared git history with ours; only the README credits itlwm and ForbiddenItlwm as ideas. Content diff is pointless: zero Intel/iwlwifi code. Clone is in ~/hackintosh/downloads/wtlw-20261220/repo (untrusted, nothing run).

## Verdicts (verdicts.tsv, 69 commits): all skip
- MT7925 chip/firmware code: wrong hardware (we have Intel BZ, fw iwlwifi-bz-b0-gf-a0-92).
- BT loader: MediaTek; ours is Intel 8087:0033 (IntelBluetoothFirmware 2.5.3 / BTLEAdvFixup stay).
- Link quality (setLQM slot 378 -> reportLinkQuality, iMessage/push over Wi-Fi): we already have it (AirportItlwmSkywalkInterface.cpp postLinkQuality via IOSkywalkNetworkInterface::reportLinkQuality).
- "Join ROC held until keys installed" (0.12.x), scan cache 128 entries: mt76/MT7925 firmware behaviour; no analogue in our iwlwifi/MLD path.
- WCL ABI headers for 25G416 (macOS 26.7.3 family): ours already boots on this build; no ABI gap observed, nothing to take.
- HDR_TRANS rx-frame drop fix (0.15.3), CLC/SKU power tables, DMA/reset recovery: all MT7925 hardware specific.

## Open bugs
Nothing in WTLWireless addresses them: (1) SESSION_PROTECTION 0x305 UMAC_FATAL / P2P_DEVICE ROC, (2) 20 MHz legacy rejoin after fw restart, (3) BEACON_TEMPLATE_CMD no ack at GO start, (4) slow infra throughput/association. It has no P2P/AWDL/GO, no session-protection and no MLD/UMAC code. The Linux iwlwifi MLD source (ROC for P2P_DEVICE in mld/roc.c, no session protection) remains the right reference for bug 1.

## Not done / untested
No build, no tests (nothing taken). Bug 1 hypothesis (ROC instead of session protection) is untested and unaffected by this review.
