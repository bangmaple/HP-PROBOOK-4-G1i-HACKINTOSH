# 16:40 boot (awdl21q 2e60c4b5, stage 26): why Wi-Fi stayed dead after the guard tripped

Live registry values were read at about 16:46 (uptime about 325 s).

## The guard worked; the link was already dead
- **ITLMldQos:** the guard tripped **at 13.8 s uptime** ("window all failed"). DELBA was sent once. Only 39 QoS frames
  were ever sent.
- **ITLInfraPerf at uptime ~325 s:**
  - Data to the router: ok 0, long-limit failures 1542 (last status 0x83), retries 21607.
  - 1519 frames were sent as plain data on the management queue after the fallback. All of them failed too.
  - Management frames: ok 0, failed 111.
  - Missed-beacon notifications: 81 (max 243 consecutive).
  - The firmware rate control fell to VHT MCS 0, 1 stream, 20 MHz.
- **Wi-Fi state:** Not Associated by about 16:46.

## Why the fallback could not restore TX
- The QoS path was not what kept TX dead. Frames on the management queue, which the flush never touched, also got no
  ACK, and the radio missed up to 243 beacons in a row. The radio was deaf to the router from association on.
- The TID queues had been flushed and were no longer used.
- **0x83 (LONG_LIMIT)** means a frame was sent the full number of times and never ACKed.
  **0x82 (SHORT_LIMIT)** is the same for frames protected by RTS: the RTS never got a CTS.
  Both mean the router did not answer; neither is a queue state.

## The dead link predates txagg/qos and awdl19-21
- 14:25 boot (awdl17, stage 13: none of the new flags): Oerrs 5832 of Opkts 5849, ping RTT 1.2-2 s.
- Only stage 16 (wifiperf) has been seen working, and only "once Wi-Fi was primary".
- So the dead state comes and goes with the same flags. The only constant is the AirDrop stage (stage >= 10:
  fixdfs2 + ROC + MAC 2 on the station PHY).
- A boot without the AirDrop flags has never been run.

## awdl19-21 changes: effect on router TX
- **rxpad, svcmulti, amsdusplit:** receive-side parsing of AWDL frames and per-peer service caches. They send no
  commands and change no queue, PHY, MAC or filter. They cannot change router TX.
- **mcastrep (awdl21):**
  - It checks `awdlCh6TxQueue` (the ROC aux queue), but submits with `iwx_tx(..., awdlCoexQueue)`.
  - If awdlCoexQueue is -1 in this mode, the repeated AWDL mDNS group frames go onto the station's management queue.
  - Not fatal: they are multicast, without ACK. But it is a real bug to fix in the AirDrop tree: pass `awdlCh6TxQueue`.

## Can uplink aggregation be made safe?
- Its safety net works: it fell back within 14 s.
- Whether fw 92 aggregates can't be judged on a link that is dead without it. In both QoS boots the link was dead.
- Before any more aggregation work, run the clean A/B:
  - **Stage 27:** awdl21q kext (2e60c4b5), no AirDrop flags, `-itlperfdiag -itltxrate`. Does TX work with Ethernet
    unplugged?
  - **Stage 28:** stage 27 + `-itlmldqos`. Aggregation on a clean link. "ba notifs" > 0 and "max txed" > 1 in
    ITLInfraPerf means it works.
  - AirDrop is off in both.
- If 27 works and stage 25/26 does not, the AirDrop stage kills router TX.
  - Recovering a dead link automatically (re-association when ok stays 0 and beacons are missed) is the next safety
    item for the AirDrop tree.
  - Aggregation (-itlmldqos) belongs only in boots where the link works.
