# ForbiddenItlwm qos21: awdl20 + a corrected router-uplink aggregation path (2026-12-15)

NOT INSTALLED.
- Kext sha256 `593ab8eeb41f222c4da45ca0ca86d8c2e79b6a3f517f3f27c87b8fe3df8854ce` (tahoe, 17097272 bytes).
- Two builds produced identical kext trees.
- `nm -u` and Info.plist are identical to awdl20 (3fe49119). Same 3 pre-existing warnings.

Source: `~/hackintosh/src/ForbiddenItlwm-qos21`, a copy of `ForbiddenItlwm-awdl19` (= awdl20). The unmodified copy
rebuilt to exactly 3fe49119 first. Patch: `qos21.patch` (against awdl20).

Everything AirDrop in awdl20 is unchanged: `-itlawdlamsdusplit`, `-itlawdlsvcmulti`, `-itlawdlrxpad`, SUI bump, diagnostics.

**Without `-itlmldqos`, this kext behaves as awdl20, with one exception: `-itlmldtxagg` is now ignored** (it is the flag
that killed TX).

## Why -itlmldtxagg killed TX (15:57 boot)
What the counters showed:
- ADDBA accepted 2.
- 3161 QoS frames on the TID queue.
- Data: 0 ok, 1814 short-limit + 1142 long-limit failures, 21759 retries.
- 0 BA notifications.
- Management frames: 0 ok, 329 failed.
- 306 missed-beacon notifications (max 255 consecutive).
- TID-0 ring stuck with 198 queued; `iwx_start` returning errors (queue full).

Proven: on MLD firmware the host must not run TX block ack.
- Linux iwlmld (`mld/mac80211.c`) sets `IEEE80211_HW_TX_AMPDU_SETUP_IN_HW` for every device.
- Its `ampdu_action` handles only RX_START/RX_STOP and WARNs on any TX action: "all support TX A-MPDU offload in
  hardware".
- The firmware negotiates and runs TX BA itself. The host's job is only:
  1. send unicast data as QoS data with its TID;
  2. put it on the per-TID queue created with SCD_QUEUE_CONFIG (sta mask, tid);
  3. leave the rate to the firmware (no IWX_TX_FLAGS_CMD_RATE for data).
- No per-TID aggregation command exists in the MLD API.

-itlmldtxagg did the opposite: net80211 sent ADDBA, the router agreed, and the host marked the session agreed. The
firmware never knew about that session and ran its own block-ack manager on the same TID.

The exact on-air failure is inferred, not proven. Possible mechanisms:
- the router answers single frames with Block Ack for a session the firmware doesn't have;
- the firmware's own ADDBA collides with the host's.

Either way, the result was a TID queue that never completed a frame. Its retries then starved the radio, which explains
the management failures and the missed beacons.

Why stage 16 worked but never aggregated (ba notifs 0): net80211 sends plain (non-QoS) data until a host BA exists.
Plain data can't be aggregated, and it went on the management TID's queue.

## The fix: `-itlmldqos` (the iwlmld model), with a guard
**What it changes:**
- From RUN on, and only when all 8 data TID queues exist (ItlwmMldDataQueues = 0xff), unicast data to the router goes
  as QoS data with its TID, on that TID's queue.
- The firmware sets up and runs TX block ack.
- The host never sends ADDBA (`ic_no_host_addba`). It never accepts a TX session on MLD firmware, flag or not.
- EAPOL and anything before the port is valid stay plain data on the management queue.

**The guard (`include/ItlQosGuard.hpp`) checks once a second and turns the QoS path off for the association when:**

| condition | timing | reason |
|---|---|---|
| ≥4 QoS frames sent and none acknowledged | 3 s after the first QoS frame | `no ACK after start` (or `no completions` if nothing completed at all) |
| ≥16 failures and 0 ACKs | any 2 s window | `window all failed` |
| ≥8 frames sent and no completion of any kind | 3 s | `no completions` |

**What a trip does, in this order:**
1. `ic_mld_qos = 0`. The very next frame is plain data on the management queue, the stage-16 behaviour that worked
   (258/28 Mbit/s).
2. TXPATH_FLUSH of the data TIDs used. Management is left alone.
3. DELBA as originator for each of those TIDs, so the router drops any session the firmware made.

After 2 trips in one boot the QoS path stays off for the boot. A trip is counted and published.
- Worst case from the 15:57 failure: about 3 s of failed uplink once per association, then back to the working path.
- Registry `ITLMldQos` (with `-itlmldqos` or `-itlmldtxagg`) shows:
  - flag, active/armed;
  - associations started / not started (queues missing);
  - trips, last reason and time, off-for-boot;
  - DELBAs sent, TIDs used;
  - QoS sent/ok/failed.
- `ITLInfraPerf` is unchanged. "ba notifs" > 0 and "max txed" > 1 prove A-MPDU uplink; "addba accepted" stays 0.

## Offline tests (all pass)
**`tests/qos_guard.cpp`** (ASan/UBSan):
- replays the 15:57 boot (trips within 4 s);
- queue never served;
- a 10-minute healthy link with a 38 % failure share (never trips);
- a healthy link that stops ACKing (trips ≤ 4 s), or stalls (≤ 4 s);
- idle (never arms);
- 2 trips -> off for boot;
- counter wrap;
- flag off;
- the encapsulation decision table.

**`tests/mld_qos_sequence.py`** checks the driver source against the iwlmld model:
- the MLD branch of `iwx_ampdu_tx_start` always refuses;
- net80211 uses the tested decision and has exactly one host-ADDBA trigger;
- start only after the per-TID queue allocation and only with all 8 queues;
- host ADDBA off before QoS on;
- on a trip, QoS off before the flush, flush/DELBA limited to the used data TIDs, DELBA as originator;
- per-TID queue only after the port is valid;
- no fixed rate for HT/VHT data;
- one place sets each switch.

**Other suites:**
- All compiled tests pass, including awdl_amsdu20, he_6ghz, infra_perf and qos_guard.
- Python: the same 4 pre-existing failures as awdl20 (awdl_multi_peer, awdl_reconnect_recovery, awdl_tvqm_teardown,
  portable_rx/test-samech).

Not testable offline: whether fw 92 actually aggregates once QoS data sits on its TID queue. The guard is what makes
trying it safe.

## Install (user, OCBOOT writable): `~/hackintosh/tools/hp/awdl-stage.sh 24`, reboot
Backup of the script: `awdl-stage.sh.bak-pre24`. The script checks the sha (593ab8ee) before touching EFI.

Stage 24 boot-args (itl part, simulated on a scratch plist):
```
itlwm_cc=VN itlwm_he=1 -itllog -itlfwcrashrec -itlawdlnocoexmulti -itlawdlfix4 -itlawdlfix5 -itlawdlfixdfs2
-itlawdlfixdfsapple -itlfixdfs2nosp -itlawdlfollow -itlawdlrx153 -itlawdlfollowaw -itlawdlfollowhold -itlawdlwintx
-itlawdlwindiag -itlfixdfs2roc -itlfixdfs2rocdata itlfixdfs2rocucast=2 -itlawdlrxdiag itlawdlrx153mac=1 -itlawdlpktdiag
itlawdlsuibump=2000 -itlperfdiag -itltxrate -itlawdlrxpad -itlawdlsvcmulti -itlmldqos -itlawdlamsdusplit
```
This is stage 23 with `-itlmldtxagg` replaced by `-itlmldqos`.

Verify:
```
ioreg -l -w0 -d1 | grep -o '"ITLMldQos" = "[^"]*"'
ioreg -l -w0 -d1 | grep -o '"ITLInfraPerf" = "[^"]*"'   # ba notifs, max txed, tx ok/failed, retries
networkQuality -v -I en1            # with Wi-Fi primary / Ethernet unplugged, as the user did
```
Reading the result:
- `active 1`, trips 0, and "ba notifs" > 0 with "max txed" > 1: A-MPDU uplink works. Expect upload to rise from 28.5
  toward download.
- `trips 1`, "QoS uplink off": the firmware didn't serve the TID queues. The link went back to plain data by itself.
  Report the reason. Uplink is then as in stage 16.
- `associations not started (queues missing)` > 0: not all 8 TID queues were made (see ItlwmMldTxqErr). The QoS path
  never ran.

## Rollback
`awdl-stage.sh 25`: awdl20 kext + stage 23 flags without `-itlmldtxagg`. This is the current configuration.
- Simulated: 24 -> 25 gives boot-args identical to a direct 25.
- Or remove `-itlmldqos` from boot-args: this kext then behaves as awdl20 without txagg.

## The ~38 % retries when it works (stage 16)
Not attributable from one boot. The contributors measured earlier:
- **AirDrop windows:** fixdfs2 + ROC take the radio off ch153 about 2 times per second for about 64 TU, roughly 14 % of
  airtime (12-15 measurement: 1872 windows / 907 s, listener air 14.0 %). Frames queued at the edge of a window are
  retried.
- **Co-channel network:** another network on ch153 (20 MHz, primary 153, about -50 dBm) shares the same primary, so
  every single frame contends.
- **Rate probing:** the firmware's TLC probes higher MCS; failed probes count as retries.
- **No aggregation:** without A-MPDU every packet pays its own contention and ACK. With working A-MPDU, retries count per
  MPDU inside a block ack and the ratio usually falls.

To separate them: compare ITLInfraPerf "retries"/"ok" in stage 24 against stage 20 (no AirDrop flags).
