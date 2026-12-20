# ForbiddenItlwm 0.7.5 (beacon-ack) staging, 2026-12-21

Root cause of the BEACON_TEMPLATE (0x191 in ITLFwRestarts) timeout: the firmware answers the command, the driver drops the answer.
iwx_rx_pkt() calls iwx_cmd_done() only for response codes in its handled list; the legacy id 0x91 (IWX_BEACON_TEMPLATE_CMD) was not
in it, so the reply hit `default: handled = 0`, the sync send never woke, and every GO start timed out with err 35 (ETIMEDOUT) whatever the
payload. 0.7.4 (tim_size) was correct per Linux but could not change this: a payload fix never reaches a missing ack path.
Evidence: 0.7.4 trace "beacon tmpl v13 link 1 ch 6 byte_cnt 129 tim 51/4 err 35" twice per boot, link_id/phy/ch sane, GO links up; HP-NOTES v5i
"err 35 at every GO start". Not proven live: the FATAL (UMAC 0x20003215 this boot) is a separate question, see below.

Fix: `case IWX_BEACON_TEMPLATE_CMD:` joins the handled sync-ack cases in iwx_rx_pkt (src/wifi-beacon-20261221b/itlwm/hal_iwx/ItlIwx.cpp ~35558).
0.7.4 tim_size fix and trace line kept. Patch: 0001-beacon-ack.patch (vs 0.7.4 source).

Install: `zsh install.sh status`, `zsh install.sh kext` (reboot after). Rollback: `zsh rollback.sh <backup dir>`.
Check after ~2 min: ITLWakeTrace "beacon tmpl ... err 0", no "cmd timeout 0x191", ITLAWDLRxSummary beacon templates 1+, ITLFwRestarts timeouts 0.
If the template now acks and FATAL still comes, the cause is elsewhere (UMAC 0x2010300b/0x20003215 around the P2P device session protection).
Risk: one added case label; a late 0x91 reply now completes its slot like any command (no other behavior change).
