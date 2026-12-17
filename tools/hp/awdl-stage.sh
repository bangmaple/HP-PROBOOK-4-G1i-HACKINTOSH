#!/bin/bash
# awdl-stage.sh <0|1|2> : set AirDrop driver stage in EFI/OC and EFI/OCXE (backs up config first)
#  0 = baseline (mldfix behaviour, listener shares station channel)  -- awdl7 kext, no extra flags
#  1 = + -itlawdlfix4 -itlawdlfix5
#  2 = + -itlawdlfix4 -itlawdlfix5 -itlawdlfixdfs2   (parked listener + session-protection windows)
#  3 = awdl8 kext + stage 2 + -itlawdlfixdfsapple: any router channel other than 6/44/149 also engages the
#      windowed own-channel listener on 149 (dynamic channel choice)
#  4 = awdl11 kext + stage 3 + -itlawdlfollow -itlawdlrx153
#  5 = awdl12 kext + stage 4 + -itlawdlfollowaw -itlawdlfollowhold -itlawdlwintx -itlawdlwindiag
#      (AW-start events on the follow clock, follow hold, in-window MI-first/15 ms syncs, window diagnostics)
#  6 = awdl13 kext + stage 5 + -itlfixdfs2roc (each fixdfs2 window is a firmware remain-on-channel on an aux
#      station, as Linux P2P-over-AUX; -itlfixdfs2nosp stays as the fallback if ROC turns itself off)
#  7 = awdl14 kext + stage 6 + -itlfixdfs2rocdata (data frames go through the aux station's queue while a window's
#      ROC runs, instead of link 1's queue, which the firmware does not serve then)
#  8 = awdl15 kext + stage 7 + itlfixdfs2rocucast=2 (aux queue self-heals; unicast via aux as QoS No-Ack; falls back
#      to link 1 by itself if it never completes)
#  9 = awdl15 kext + stage 6 + itlfixdfs2rocsta=1 (ROC for the listener's own station, no aux station: everything on
#      link 1's queue; tests whether the firmware serves it inside the ROC)
# 10 = awdl16 kext + stage 8 + -itlawdlrxdiag itlawdlrx153mac=1 (RX diagnostics, plus a second receive context
#      for awdl0's address on the station's channel: MAC 2/link 2 LISTENER on the station's PHY, so unicast the
#      peer sends in its station-channel slots passes the firmware's address filter)
# 11 = awdl16 kext + stage 8 + -itlawdlrxdiag (diagnostics only; behaviour = stage 8)
# 12 = awdl16 kext + stage 8 + -itlawdlrxdiag itlawdlrx153mac=2 (as 10, MAC 2 as a P2P Device)
# 13 = awdl17 kext + stage 10 + -itlawdlpktdiag (what AWDL data/action frames carry both ways: mDNS, TCP 8770, ND,
#      service-response TLVs in our TX action frames; and what the peers' "other" destinations are)
# 14 = awdl18 kext + stage 13 + itlawdlsuibump=2000 (our MI frames' service update indicator steps when the service
#      records change and every 2 s, so the phone re-reads the Mac's _airdrop._tcp records)
# 15 = awdl18 kext + stage 14 but ROC on the listener's own station (itlfixdfs2rocsta=1, no aux data route): ACKed
#      unicast on link 1 if the firmware serves it inside the ROC (stage 9's untested question, now with MAC 2)
# 16 = wifiperf kext (usb/forbiddenitlwm-wifiperf-20261215: awdl18 + 6 GHz series + router-link perf work) + stage 14
#      + -itlperfdiag -itltxrate (ITLInfraPerf counters; macOS shows the TX rate the firmware really used). No on-air
#      change: the radio behaves as stage 14.
# 17 = stage 16 + -itlmldtxagg (SPECULATIVE: accept TX Block Ack with the router on MLD firmware -> A-MPDU uplink)
# 18 = stage 16 + -itlmldhe (SPECULATIVE: HE/802.11ax on 2.4/5 GHz via LINK_CONFIG/STA_CONFIG; needs itlwm_he=1)
# 19 = stage 16 + -itlwm6g -itlwmwpa3 (6 GHz; replaces wifi6g-stage.sh for the awdl18 base)
# 20 = wifiperf kext, NO AirDrop flags (base -itllog -itlfwcrashrec -itlawdlnocoexmulti only) + -itlperfdiag -itltxrate:
#      the A/B boot that measures what the AirDrop stage costs the router link. AirDrop will not work in this boot.
# 21 = stage 16 without itlawdlrx153mac=1 (isolates MAC 2 on the station's PHY as the cause of failed router TX)
# 22 = awdl19 kext (usb/forbiddenitlwm-awdl19 = wifiperf + RX fixes) + stage 16 + -itlawdlrxpad -itlawdlsvcmulti:
#      padded A-MSDU subframes from the phone (refused before: 121) go to macOS; one service cache per peer
# 23 = awdl20 kext (usb/forbiddenitlwm-awdl20) + stage 22 + -itlmldtxagg -itlawdlamsdusplit: the phone's A-MSDUs
#      (whole, with subframe headers) split into one AWDL data frame per subframe and handed to macOS
# 24 = qos21 kext (usb/forbiddenitlwm-qos21-20261215 = awdl20 + fixed uplink aggregation) + stage 23 flags with
#      -itlmldtxagg REPLACED by -itlmldqos: QoS data on the router's per-TID queues, firmware-run TX block ack (iwlmld
#      model), no host ADDBA; a guard turns it off (plain data again, DELBA, flush) if no ACK within 3 s or a 2 s window
#      is all failures. ITLMldQos shows it. -itlmldtxagg is ignored by this kext.
# 25 = awdl20 kext + stage 23 flags WITHOUT -itlmldtxagg (the 16:xx config; rollback from 24)
# 27 = awdl21q kext, NO AirDrop flags (base -itllog -itlfwcrashrec -itlawdlnocoexmulti) + -itlperfdiag -itltxrate:
#      clean router-link baseline (AirDrop off this boot). Answers: does Wi-Fi TX die without the AirDrop stage?
# 28 = stage 27 + -itlmldqos: firmware-run uplink aggregation on a clean link (guarded); AirDrop off this boot.
# 26 = awdl21q kext (usb/forbiddenitlwm-awdl21q = qos21 + awdl21) + stage 24 flags + itlawdlmcastrep=3: our mDNS
#      group frames sent again in the next 2 ROC windows (Mac -> iPhone resolve); ITLSvcMulti published in coex mode
# 29 = awdl22 kext (usb/forbiddenitlwm-awdl22 = awdl21q + QU + infra watchdog) + stage 26 flags + -itlawdlmdnsqu
#      itlawdlinfrawd=3: our mDNS questions over AWDL ask for unicast answers; router link dead 20 s while associated
#      -> MAC 2 off, then ROC off, then fixdfs2 off (one per trip, for the boot)
# 30 = stage 29 without itlawdlrx153mac=1 (no MAC 2 on the station's PHY: does the router link live, does AirDrop?)
# 31 = awdl23 kext (usb/forbiddenitlwm-awdl23) + stage 29 flags with itlawdlinfrawd=3 REPLACED by itlawdlinfrapause=30:
#      router link dead -> fixdfs2 windows paused 30 s and spaced out (gap x2, back after a quiet minute); nothing is
#      turned off for the boot, so AirDrop comes back
# 32 = stage 31 + itlawdlownchan=44 (A/B ONLY: listener outside the station's 80 MHz block; AirDrop won't find the
#      phone on 44 - tells whether the listener inside 153/80 (overlap 1) is what kills the router link)
# 33 = awdl24 kext (usb/forbiddenitlwm-awdl24) + stage 31 flags (incl. -itlmldqos) + -itlawdlnarrow: while the
#      listener's windows run inside the station's 80 MHz channel, the station drops to 20 MHz on its primary (PHY
#      context + rate control) and tells the AP (VHT Operating Mode Notification); full width again 30 s after
# Rollback from 16-23: `awdl-stage.sh 14` (it also drops every flag 16-21 added, including -itlwm6g/-itlwmwpa3).
# 34-37 = awdl25 kext (usb/forbiddenitlwm-awdl25), router-link BISECTION, one boot each, -itlinfradiag on, no watchdog:
# 34 = stage 31 flags without itlawdlinfrapause (reproduce the dead link, now with ITLInfraDiag)
# 35 = 34 + -itlfixdfs2nowin (fixdfs2 set up and parked, never a window)
# 36 = 35 without ROC/rocdata/No-Ack and without MAC 2 (only the parked own-channel listener: MAC1/link1/PHY1)
# 37 = 34 without -itlawdlfixdfs2/-itlawdlfixdfsapple/ROC (listener shares the station's channel: the good control)
# 38 = awdl26 kext (usb/forbiddenitlwm-awdl26) + stage 35 + -itlawdlnopromisc (no windows; listener MAC never promisc /
#      accept-control: tests whether the listener's promiscuous filter is what kills the station's ACKs)
# 39 = awdl26 kext + stage 34 + -itlawdlnopromisc (full AirDrop set, the fix candidate; no watchdog)
# 40-42 = awdl27 kext (usb/forbiddenitlwm-awdl27) + stage 39 WITHOUT -itlawdlnopromisc + one listener-filter variant
#      (used only while the listener is on its own channel with no Block Ack peer):
# 40 = itlawdlfilter=5  (PROMISC | ACCEPT_GRP, no ACCEPT_CONTROL_AND_MGMT)            - coordinator's top pick
# 41 = itlawdlfilter=6  (ACCEPT_CONTROL_AND_MGMT | ACCEPT_GRP, no PROMISC)
# 42 = -itlawdlnopromisc -itlawdlfix4bssid (no promisc; AWDL BSSID <mac> in the listener LINK_CONFIG)
# 43 = awdl28 kext (usb/forbiddenitlwm-awdl28) + stage 40 (itlawdlfilter=5) + -itlawdlfilterkeep -itlawdlfilterwin:
#      the listener filter only inside fixdfs2 windows, kept after a Block Ack peer exists
# 44 = awdl28 kext + stage 39 flags WITHOUT -itlawdlnopromisc + -itlawdlfilterkeep -itlawdlfilterwin: the original
#      PROMISC|CONTROL_AND_MGMT|GRP, but only inside windows (radio on 149 then), group-only outside
# 45 = awdl29 kext (usb/forbiddenitlwm-awdl29) + stage 43 + -itlawdlfilterroc itlawdlboost=160: the listener filter
#      only while a ROC runs (off 4 ms before its end), and 160-TU windows every 192 TU while AWDL data flows
# 46 = awdl29 kext + stage 43 + itlawdlboost=160 (the transfer boost alone; filter per window as in 43)
# 47 = awdl30 kext (usb/forbiddenitlwm-awdl30) + stage 39 (no promisc: router link fine) + -itlawdlmcastport: the
#      listener's multicast port with AWDL's BSSID - do the phone's AWDL frames arrive WITHOUT promisc?
# 48 = 47 + -itlawdlfix4bssid (AWDL BSSID also in the listener's LINK_CONFIG)
# 49 = awdl30 kext + stage 45 (AirDrop working) + -itlawdlmcastport, with ITLInfraCtl (control-frame subtypes)
# 50 = awdl31 kext (usb/forbiddenitlwm-awdl31) + stage 45 + -itlawdlpromiscgate: the listener's PROMISC only while
#      AirDrop may be in use (macOS AWDL on; probe 15 s, active while peer frames/data within 30 s, else 60 s off)
# 51 = awdl31 kext + stage 48 + itlawdlmactype=4 (listener as IBSS + AWDL BSSID in its link, no promisc) - RISKY
# 52 = awdl32 kext (usb/forbiddenitlwm-awdl32) + stage 50 with -itlawdlpromiscgate REPLACED by -itlawdlpromiscgate2:
#      PROMISC Active only on unicast AWDL data to/from us; otherwise probe 15 s / backoff 45 s while macOS AWDL is
#      on; router protect (2 s sample: nothing ACKed, >= 8 failures, no AWDL data -> PROMISC off 30 s)
# 53 = awdl33 kext (usb/forbiddenitlwm-awdl33) + stage 52 + -itlawdlinfrarecover: no per-ROC MAC churn while the gate
#      denies (backoff = stage 47's filter, no extra MAC commands); router link dead in ANY state -> listener filter
#      cleaned + station MAC re-sent (level 1), then also windows paused 60 s (level 2); ITLInfraCtl per-MAC filters
# 54 = awdl34 kext (usb/forbiddenitlwm-awdl34) + stage 53 + -itlawdlactivity: AirDrop activity also = our _airdrop mDNS,
#      our service requests, unicast action frames to us; 30 s gate hold; recovery suppressed during it, level 2 only
#      after 60 s without it
# 55 = awdl35 kext (usb/forbiddenitlwm-awdl35) + stage 54 + -itlawdlnoprobe: no periodic PROMISC probe at all; PROMISC
#      only after AirDrop activity (our _airdrop mDNS, service request, unicast action/data to or from us), 30 s hold
# 56 = 55 + itlawdllisten=2 (a 2-s PROMISC listen every 60 s while macOS AWDL is on, if 55 misses iPhone->Mac)
# 57 = awdl36 kext (usb/forbiddenitlwm-awdl36) + stage 55 + -itlawdlrebuild: PROMISC off -> listener REMOVE+ADD (not just
#      MODIFY); every router recovery rebuilds the listener too; 2 dead level-2 recoveries -> firmware restart
# 58 = awdl36 kext + stage 47 WITHOUT -itlawdlnopromisc + -itlawdlpromiscgate2 -itlawdlactivity -itlawdlnoprobe:
#      DIAGNOSTIC - plain PROMISC (no filter=5/keep/win/roc/boost) only on AirDrop activity: is PROMISC alone sticky?
# 59 = awdl37 kext (usb/forbiddenitlwm-awdl37) = stage 57 exactly, but its on/off flags are folded into ONE
#      itlawdlcfg=0x<hex> (bits in include/AWDLCfg37.hpp) + the numeric args, with -itllog -itlawdlwindiag -itltxrate
#      back in as bits (always, no AWDL_DIAG needed).
# 60 = awdl38 kext (usb/forbiddenitlwm-awdl38) = stage 59 (itlawdlcfg) WITHOUT -itlawdlrebuild (its STA_REMOVE crashed the
#      firmware at 00:10:12.9 in stage 57) + -itlawdlsession: AirDrop session also on _asquic/_companion-link (our
#      mDNS, our and the phone's advertised services); no Protect/rebuild during it (30 s after the last activity).
# 61 = awdl39 kext (usb/forbiddenitlwm-awdl39) = stage 60 + -itlawdlsession2: background AWDL no longer holds the
#      session (names count only when they appear, discovery capped at 120 s, unicast data only at >= 64 KB/s);
#      Protect (also on a degraded router) unless a transfer is running.
# 62 = awdl40 kext (usb/forbiddenitlwm-awdl40) = stage 61 + -itlawdlbootguard (no PROMISC until 20 s of ACKed router
#      frames in RUN) + -itlawdlrestart (firmware restart after 2 dead level-2 recoveries, no transfer, max 3);
#      ITLInfraCtl prints the effective flags.
# 63 = awdl41 kext (usb/forbiddenitlwm-awdl41) = stage 62 + -itlawdlidlepark (no session: listener windows/ROC only
#      1 s per 8 s); ITLInfraAirtime summary.
# 64 = awdl41 kext = stage 62 + -itlawdlnopromisc: DIAGNOSTIC, everything of 62 but PROMISC never (is any PROMISC
#      the station killer when Wi-Fi is primary?).
# 65 = awdl42 kext (usb/forbiddenitlwm-awdl42) = stage 62 + -itlawdlpsoff (power save off while PROMISC is allowed).
# 66 = awdl42 kext = stage 62 + -itlnops (DIAGNOSTIC: power save never on). Both publish ITLInfraPs.
# 67-69 = awdl43 kext (usb/forbiddenitlwm-awdl43), stage 64 (PROMISC never, now absolute) + a no-PROMISC receive try:
#      67 IBSS listener (itlawdlmactype=4) + -itlawdlmcastport + -itlawdlfix4bssid (AWDL BSSID in its link)
#      68 P2P-device listener (itlawdlmactype=6) + -itlawdlmcastport
#      69 = 68 + itlawdlp2pdisc=1 (is_disc_extended). ITLAWDLRxSummary shows rx-peer + router per 10 s.
# 67-70 now use the awdl44 kext (usb/forbiddenitlwm-awdl44): a firmware assert with a non-LISTENER listener type
#      falls back to LISTENER for the rest of the boot (stage 67 IBSS asserted in LINK_CONFIG 16 times on awdl43).
# 70 = stage 64 on the awdl44 kext (PROMISC never, the itlawdlfilter=5 loophole closed): Wi-Fi only.
# 71 = awdl45 kext (usb/forbiddenitlwm-awdl45) = stage 62 + -itlawdlbaoff: while PROMISC is allowed, no block ack on
#      the router link (plain non-QoS data, DELBA both directions, ADDBA refused, host drops BA/BAR to us).
# 72 = awdl46 kext (usb/forbiddenitlwm-awdl46): DIAGNOSTIC single PROMISC pulse. Stage 62 without recovery/restart/
#      bootguard/per-window/per-ROC, + -itlawdlpulse: 45 s after the router link works, PROMISC (filter 5) for 3 s, then
#      never again; ITLAWDLPulse has the per-second timeline (-10..+60 s) and the host commands at the edges.
# 73 = awdl47 kext (usb/forbiddenitlwm-awdl47) = stage 62 + -itlawdlnooverlap: the listener on 149, else 44, else 6,
#      never inside the station's occupied bandwidth; PROMISC never while it overlaps (gate/session2, per-window/ROC).
# 74 = awdl47 kext: GO-type listener (itlawdlmactype=8) without PROMISC + mcastport + nooverlap (crash-safe fallback).
# 75/76 = awdl48 kext (usb/forbiddenitlwm-awdl48): stage 73 + windows on macOS's 149 entries (listener on 44).
#      75 + -itlawdlgateopen: PROMISC (filter 5, per-window/ROC) whenever the listener is outside the station - decisive.
#      76: session triggers + our/peer unicast start (gate as 73).
# 77 = awdl49 kext (usb/forbiddenitlwm-awdl49): Owly-style GO listener: stage 70 (PROMISC never) + itlawdlmactype=8
#      (GO: beacon template, BI 100/DTIM 2, own BSSID) + itlawdlownchan=6 + -itlawdlmcastport; crash-safe fallback.
# Diag-only flags -itllog -itlawdlwindiag -itltxrate are always REMOVED unless AWDL_DIAG=1 is set.
# Refuses (writes nothing) if the resulting boot-args exceed AWDL_MAXLEN bytes (default 1020; kernel keeps 1023).
# Never adds -itlawdlfixdfs (the always-active own-channel variant that starved the station).
set -euo pipefail
S=${1:?stage 0|1|2|3|4|5|6|7|8|9|10|11|12|13|14|15|16|17|18|19|20|21|22|23|24|25|27|28|26|29|30|31|32|33|34|35|36|37|38|39|40|41|42|43|44|45|46|47|48|49|50|51|52|53|54|55|56|57|58|59|60|61|62|63|64|65|66|67|68|69|70|71|72|73|74|75|76|77}; K=/Users/bangmaple/hackintosh/usb/forbiddenitlwm-awdl7/ForbiddenItlwm.kext; WANT=abad3445
if [ "$S" = 3 ]; then K=/Users/bangmaple/hackintosh/usb/forbiddenitlwm-awdl10/ForbiddenItlwm.kext; WANT=a04e1c06; fi
if [ "$S" = 4 ]; then K=/Users/bangmaple/hackintosh/usb/forbiddenitlwm-awdl11/ForbiddenItlwm.kext; WANT=fe31ed3f; fi
if [ "$S" = 5 ]; then K=/Users/bangmaple/hackintosh/usb/forbiddenitlwm-awdl12/ForbiddenItlwm.kext; WANT=2c9b65c0; fi
if [ "$S" = 6 ]; then K=/Users/bangmaple/hackintosh/usb/forbiddenitlwm-awdl13/ForbiddenItlwm.kext; WANT=3dd21785; fi
if [ "$S" = 7 ]; then K=/Users/bangmaple/hackintosh/usb/forbiddenitlwm-awdl14/ForbiddenItlwm.kext; WANT=3374119f; fi
if [ "$S" = 8 ] || [ "$S" = 9 ]; then K=/Users/bangmaple/hackintosh/usb/forbiddenitlwm-awdl15/ForbiddenItlwm.kext; WANT=805e14ae; fi
if [ "$S" = 10 ] || [ "$S" = 11 ] || [ "$S" = 12 ]; then K=/Users/bangmaple/hackintosh/usb/forbiddenitlwm-awdl16/ForbiddenItlwm.kext; WANT=33805b3d; fi
if [ "$S" = 13 ]; then K=/Users/bangmaple/hackintosh/usb/forbiddenitlwm-awdl17/ForbiddenItlwm.kext; WANT=379e4268; fi
if [ "$S" = 14 ] || [ "$S" = 15 ]; then K=/Users/bangmaple/hackintosh/usb/forbiddenitlwm-awdl18/ForbiddenItlwm.kext; WANT=64d51d64; fi
case "$S" in 16|17|18|19|20|21) K=/Users/bangmaple/hackintosh/usb/forbiddenitlwm-wifiperf-20261215/ForbiddenItlwm.kext; WANT=b31cd6c5 ;; esac
if [ "$S" = 22 ]; then K=/Users/bangmaple/hackintosh/usb/forbiddenitlwm-awdl19/ForbiddenItlwm.kext; WANT=4bb3a81c; fi
if [ "$S" = 23 ] || [ "$S" = 25 ]; then K=/Users/bangmaple/hackintosh/usb/forbiddenitlwm-awdl20/ForbiddenItlwm.kext; WANT=3fe49119; fi
if [ "$S" = 24 ]; then K=/Users/bangmaple/hackintosh/usb/forbiddenitlwm-qos21-20261215/ForbiddenItlwm.kext; WANT=593ab8ee; fi
if [ "$S" = 27 ] || [ "$S" = 28 ]; then K=/Users/bangmaple/hackintosh/usb/forbiddenitlwm-awdl21q/ForbiddenItlwm.kext; WANT=2e60c4b5; fi
if [ "$S" = 26 ]; then K=/Users/bangmaple/hackintosh/usb/forbiddenitlwm-awdl21q/ForbiddenItlwm.kext; WANT=2e60c4b5; fi
if [ "$S" = 29 ] || [ "$S" = 30 ]; then K=/Users/bangmaple/hackintosh/usb/forbiddenitlwm-awdl22/ForbiddenItlwm.kext; WANT=b0e91d0b; fi
if [ "$S" = 31 ] || [ "$S" = 32 ]; then K=/Users/bangmaple/hackintosh/usb/forbiddenitlwm-awdl23/ForbiddenItlwm.kext; WANT=79a3bd5c; fi
if [ "$S" = 33 ]; then K=/Users/bangmaple/hackintosh/usb/forbiddenitlwm-awdl24/ForbiddenItlwm.kext; WANT=aab3a228; fi
case "$S" in 77) K=/Users/bangmaple/hackintosh/usb/forbiddenitlwm-awdl49/ForbiddenItlwm.kext; WANT=9d6d4918 ;; esac
case "$S" in 75|76) K=/Users/bangmaple/hackintosh/usb/forbiddenitlwm-awdl48/ForbiddenItlwm.kext; WANT=8d48afdf ;; esac
case "$S" in 73|74) K=/Users/bangmaple/hackintosh/usb/forbiddenitlwm-awdl47/ForbiddenItlwm.kext; WANT=d67210bb ;; esac
case "$S" in 72) K=/Users/bangmaple/hackintosh/usb/forbiddenitlwm-awdl46/ForbiddenItlwm.kext; WANT=a3daa66f ;; esac
case "$S" in 71) K=/Users/bangmaple/hackintosh/usb/forbiddenitlwm-awdl45/ForbiddenItlwm.kext; WANT=f18721bc ;; esac
case "$S" in 67|68|69|70) K=/Users/bangmaple/hackintosh/usb/forbiddenitlwm-awdl44/ForbiddenItlwm.kext; WANT=49ff0a18 ;; esac
case "$S" in 65|66) K=/Users/bangmaple/hackintosh/usb/forbiddenitlwm-awdl42/ForbiddenItlwm.kext; WANT=02e9c28b ;; esac
case "$S" in 63|64) K=/Users/bangmaple/hackintosh/usb/forbiddenitlwm-awdl41/ForbiddenItlwm.kext; WANT=a795e36b ;; esac
case "$S" in 62) K=/Users/bangmaple/hackintosh/usb/forbiddenitlwm-awdl40/ForbiddenItlwm.kext; WANT=60270a19 ;; esac
case "$S" in 61) K=/Users/bangmaple/hackintosh/usb/forbiddenitlwm-awdl39/ForbiddenItlwm.kext; WANT=7fd80b36 ;; esac
case "$S" in 60) K=/Users/bangmaple/hackintosh/usb/forbiddenitlwm-awdl38/ForbiddenItlwm.kext; WANT=0b1ea9a7 ;; esac
case "$S" in 59) K=/Users/bangmaple/hackintosh/usb/forbiddenitlwm-awdl37/ForbiddenItlwm.kext; WANT=a6a24f9d ;; esac
case "$S" in 57|58) K=/Users/bangmaple/hackintosh/usb/forbiddenitlwm-awdl36/ForbiddenItlwm.kext; WANT=ea1b34ae ;; esac
case "$S" in 55|56) K=/Users/bangmaple/hackintosh/usb/forbiddenitlwm-awdl35/ForbiddenItlwm.kext; WANT=ffa062e3 ;; esac
if [ "$S" = 54 ]; then K=/Users/bangmaple/hackintosh/usb/forbiddenitlwm-awdl34/ForbiddenItlwm.kext; WANT=2f43b6a7; fi
if [ "$S" = 53 ]; then K=/Users/bangmaple/hackintosh/usb/forbiddenitlwm-awdl33/ForbiddenItlwm.kext; WANT=2eb6bab6; fi
if [ "$S" = 52 ]; then K=/Users/bangmaple/hackintosh/usb/forbiddenitlwm-awdl32/ForbiddenItlwm.kext; WANT=4f9b96d6; fi
case "$S" in 50|51) K=/Users/bangmaple/hackintosh/usb/forbiddenitlwm-awdl31/ForbiddenItlwm.kext; WANT=038e4c80 ;; esac
case "$S" in 47|48|49) K=/Users/bangmaple/hackintosh/usb/forbiddenitlwm-awdl30/ForbiddenItlwm.kext; WANT=9307e141 ;; esac
case "$S" in 45|46) K=/Users/bangmaple/hackintosh/usb/forbiddenitlwm-awdl29/ForbiddenItlwm.kext; WANT=28da563a ;; esac
case "$S" in 43|44) K=/Users/bangmaple/hackintosh/usb/forbiddenitlwm-awdl28/ForbiddenItlwm.kext; WANT=048591a5 ;; esac
case "$S" in 40|41|42) K=/Users/bangmaple/hackintosh/usb/forbiddenitlwm-awdl27/ForbiddenItlwm.kext; WANT=87fc9f99 ;; esac
case "$S" in 38|39) K=/Users/bangmaple/hackintosh/usb/forbiddenitlwm-awdl26/ForbiddenItlwm.kext; WANT=550b1183 ;; esac
case "$S" in 34|35|36|37) K=/Users/bangmaple/hackintosh/usb/forbiddenitlwm-awdl25/ForbiddenItlwm.kext; WANT=d4675360 ;; esac
[ "$(shasum -a 256 "$K/Contents/MacOS/ForbiddenItlwm" | cut -c1-8)" = "$WANT" ] || { echo "staged kext $K is not $WANT; EFI untouched" >&2; exit 1; }
xform() {
  python3 -I - "$@" <<'EOF'
import plistlib,sys
p,s,mode=sys.argv[1],int(sys.argv[2]),sys.argv[3]; import os
DIAG=os.environ.get("AWDL_DIAG")=="1"; MAXLEN=int(os.environ.get("AWDL_MAXLEN","1020"))
G="7C436110-AB2A-4BBB-A880-FE41995C9F82"
x=s                                   # requested stage; s = the AirDrop stage its flags build on
st=x; CFG=x in (59,60,61,62,63,64,65,66,67,68,69,70,71,72,73,74,75,76,77)                # 59 = 57 expressed through itlawdlcfg; 60 = 59 - rebuild + session
if CFG: x=s=57; DIAG=True
if 16<=x<=19 or x in (21,22,23,24,25,26,29,30,31,32,33,34,35,36,37,38,39,40,41,42,43,44,45,46,47,48,49,50,51,52,53,54,55,56,57,58): s=14
if x in (20,27,28): s=0
c=plistlib.load(open(p,"rb")); a=c["NVRAM"]["Add"][G]["boot-args"].split()
drop={"-itlmldqos","-itlperfdiag","-itltxrate","-itlmldtxagg","-itlmldhe","-itlwm6g","-itlwmwpa3","-itlawdlfix4","-itlawdlfix5","-itlawdlfixdfs","-itlawdlfixdfs2","-itlawdlfix4bssid","-itlawdlnocoexprobe","-itlawdlfixdfsapple","-itlfixdfs2nosp","-itlawdlfollow","-itlawdlrx153","-itlawdlfollowyield","-itlawdlfollowaw","-itlawdlfollowhold","-itlawdlwintx","-itlawdlwindiag","-itlfixdfs2roc","-itlfixdfs2rocdata","-itlawdlrxdiag","-itlawdlpktdiag","-itlawdlrxpad","-itlawdlsvcmulti","-itlawdlamsdusplit","-itlawdlmdnsqu","-itlawdlnarrow","-itlinfradiag","-itlfixdfs2nowin","-itlawdlnopromisc","-itlawdlfilterkeep","-itlawdlfilterwin","-itlawdlfilterroc","-itlawdlmcastport","-itlawdlpromiscgate","-itlawdlpromiscgate2","-itlawdlinfrarecover","-itlawdlactivity","-itlawdlnoprobe","-itlawdlrebuild"}
a=[x for x in a if x not in drop and not x.startswith(("itlfixdfs2rocdelay=","itlfixdfs2rocact=","itlfixdfs2rocucast=","itlfixdfs2rocsta=","itlawdlrx153mac=","itlawdlsuibump=","itlawdlmcastrep=","itlawdlinfrawd=","itlawdlinfrapause=","itlawdlownchan=","itlawdlfilter=","itlawdlboost=","itlawdlmactype=","itlawdllisten=","itlawdlp2pdisc=","itlawdlcfg="))]
a=[y for y in a if y!="-itllog"]                 # diag-only: never re-added unless AWDL_DIAG=1
for f in ("-itlfwcrashrec","-itlawdlnocoexmulti"):
    if f not in a: a.append(f)
if s>=1: a+=["-itlawdlfix4","-itlawdlfix5"]
if s>=2: a+=["-itlawdlfixdfs2"]
if s>=3: a+=["-itlawdlfixdfsapple","-itlfixdfs2nosp"]
if s>=4: a+=["-itlawdlfollow","-itlawdlrx153"]
if s>=5: a+=["-itlawdlfollowaw","-itlawdlfollowhold","-itlawdlwintx","-itlawdlwindiag"]
if s>=6: a+=["-itlfixdfs2roc"]
if s in (7,8,10,11,12,13,14): a+=["-itlfixdfs2rocdata"]
if s in (8,10,11,12,13,14): a+=["itlfixdfs2rocucast=2"]
if s in (9,15): a+=["itlfixdfs2rocsta=1"]
if s>=10: a+=["-itlawdlrxdiag"]
if s in (10,13,14,15): a+=["itlawdlrx153mac=1"]
if s in (13,14,15): a+=["-itlawdlpktdiag"]
if s in (14,15): a+=["itlawdlsuibump=2000"]
if s==12: a+=["itlawdlrx153mac=2"]
if x>=16: a+=["-itlperfdiag","-itltxrate"]
if x==17: a+=["-itlmldtxagg"]
if x==18:
    a+=["-itlmldhe"]
    if not any(y.startswith("itlwm_he=") for y in a): a.append("itlwm_he=1")
if x==19:
    a+=["-itlwm6g","-itlwmwpa3"]
    if not any(y.startswith("itlwm_he=") for y in a): a.append("itlwm_he=1")
if x==21: a=[y for y in a if y!="itlawdlrx153mac=1"]
if x in (22,23,24,25,26,29,30,31,32,33): a+=["-itlawdlrxpad","-itlawdlsvcmulti"]
if x==23: a+=["-itlmldtxagg","-itlawdlamsdusplit"]
if x in (24,26,29,30,31,32,33): a+=["-itlmldqos","-itlawdlamsdusplit"]
if x in (26,29,30,31,32,33): a+=["itlawdlmcastrep=3"]
if x in (29,30): a+=["-itlawdlmdnsqu","itlawdlinfrawd=3"]
if x==30: a=[y for y in a if y!="itlawdlrx153mac=1"]
if x in (31,32,33): a+=["-itlawdlmdnsqu","itlawdlinfrapause=30"]
if x==33: a+=["-itlawdlnarrow"]
if x==32: a+=["itlawdlownchan=44"]
if x==28: a+=["-itlmldqos"]
if x==25: a+=["-itlawdlamsdusplit"]
if 34<=x<=58:
    a+=["-itlawdlrxpad","-itlawdlsvcmulti","-itlmldqos","-itlawdlamsdusplit","itlawdlmcastrep=3","-itlawdlmdnsqu","-itlinfradiag"]
if x in (35,36,38): a+=["-itlfixdfs2nowin"]
if x in (38,39,47,48,51): a+=["-itlawdlnopromisc"]
if x in (47,48,49,51,58): a+=["-itlawdlmcastport"]
if x in (48,51): a+=["-itlawdlfix4bssid"]
if x==51: a+=["itlawdlmactype=4"]
if x==50: a+=["-itlawdlpromiscgate"]
if x in (52,53,54,55,56,57,58): a+=["-itlawdlpromiscgate2"]
if x in (53,54,55,56,57): a+=["-itlawdlinfrarecover"]
if x in (54,55,56,57,58): a+=["-itlawdlactivity"]
if x in (55,56,57,58): a+=["-itlawdlnoprobe"]
if x==57: a+=["-itlawdlrebuild"]
if x==56: a+=["itlawdllisten=2"]
if x in (40,43,45,46,49,50,52,53,54,55,56,57): a+=["itlawdlfilter=5"]
if x in (43,44,45,46,49,50,52,53,54,55,56,57): a+=["-itlawdlfilterkeep","-itlawdlfilterwin"]
if x in (45,49,50,52,53,54,55,56,57): a+=["-itlawdlfilterroc"]
if x in (45,46,49,50,52,53,54,55,56,57): a+=["itlawdlboost=160"]
if x==41: a+=["itlawdlfilter=6"]
if x==42: a+=["-itlawdlnopromisc","-itlawdlfix4bssid"]
if x==36: a=[y for y in a if y not in ("-itlfixdfs2roc","-itlfixdfs2rocdata","itlfixdfs2rocucast=2","itlawdlrx153mac=1")]
if x==37: a=[y for y in a if y not in ("-itlawdlfixdfs2","-itlawdlfixdfsapple","-itlfixdfs2nosp","-itlfixdfs2roc","-itlfixdfs2rocdata","itlfixdfs2rocucast=2")]
DIAGONLY=("-itllog","-itlawdlwindiag","-itltxrate")
if DIAG: a+=[y for y in DIAGONLY if y not in a]
else: a=[y for y in a if y not in DIAGONLY]
if CFG:
    # must match include/AWDLCfg37.hpp (awdl37); never renumber
    BITS={"-itlawdlfix4":0,"-itlawdlfix5":1,"-itlawdlfixdfs2":2,"-itlawdlfixdfsapple":3,"-itlfixdfs2nosp":4,"-itlawdlfollow":5,
          "-itlawdlrx153":6,"-itlawdlfollowaw":7,"-itlawdlfollowhold":8,"-itlawdlwintx":9,"-itlfixdfs2roc":10,"-itlfixdfs2rocdata":11,
          "-itlawdlrxdiag":12,"-itlawdlpktdiag":13,"-itlperfdiag":14,"-itlawdlrxpad":15,"-itlawdlsvcmulti":16,"-itlmldqos":17,
          "-itlawdlamsdusplit":18,"-itlawdlmdnsqu":19,"-itlinfradiag":20,"-itlawdlpromiscgate2":21,"-itlawdlinfrarecover":22,
          "-itlawdlactivity":23,"-itlawdlnoprobe":24,"-itlawdlrebuild":25,"-itlawdlfilterkeep":26,"-itlawdlfilterwin":27,
          "-itlawdlfilterroc":28,"-itlawdlnopromisc":29,"-itlawdlmcastport":30,"-itlawdlpromiscgate":31,"-itlawdlwindiag":32,
          "-itltxrate":33,"-itlawdlfix4bssid":34,"-itlfixdfs2nowin":35,"-itlawdlnarrow":36,"-itllog":37,"-itlawdlsession":38,"-itlawdlsession2":39,"-itlawdlbootguard":40,"-itlawdlrestart":41,"-itlawdlidlepark":42,"-itlnops":43,"-itlawdlpsoff":44,"-itlawdlbaoff":45,"-itlawdlpulse":46,"-itlawdlnooverlap":47,"-itlawdlgateopen":48}
    if st in (60,61,62,63,64,65,66,67,68,69,70,71,72,73,74,75,76,77): a=[y for y in a if y!="-itlawdlrebuild"]+["-itlawdlsession"]
    if st in (61,62,63,64,65,66,67,68,69,70,71,72,73,74,75,76,77): a+=["-itlawdlsession2"]
    if st in (62,63,64,65,66,67,68,69,70,71,72,73,74,75,76,77): a+=["-itlawdlbootguard","-itlawdlrestart"]
    if st==63: a+=["-itlawdlidlepark"]
    if st in (64,67,68,69,70): a+=["-itlawdlnopromisc","-itlawdlmcastport"] if st not in (64,70) else ["-itlawdlnopromisc"]
    if st==67: a+=["-itlawdlfix4bssid","itlawdlmactype=4"]
    if st in (68,69): a+=["itlawdlmactype=6"]
    if st==69: a+=["itlawdlp2pdisc=1"]
    if st==65: a+=["-itlawdlpsoff"]
    if st==66: a+=["-itlnops"]
    if st==71: a+=["-itlawdlbaoff"]
    if st in (73,74,75,76): a+=["-itlawdlnooverlap"]
    if st==75: a+=["-itlawdlgateopen"]
    if st==77: a+=["-itlawdlnopromisc","-itlawdlmcastport","itlawdlmactype=8","itlawdlownchan=6"]
    if st==74: a+=["-itlawdlnopromisc","-itlawdlmcastport","itlawdlmactype=8"]
    if st==72: a=[y for y in a if y not in ("-itlawdlinfrarecover","-itlawdlrestart","-itlawdlbootguard","-itlawdlfilterwin","-itlawdlfilterroc")]+["-itlawdlpulse"]
    v=0
    for y in a:
        if y in BITS: v|=1<<BITS[y]
    a=[y for y in a if y not in BITS]+["itlawdlcfg=0x%x"%v]
    x=st
ba=" ".join(a); n=len(ba.encode())
if n>MAXLEN:
    print(p.split("/")[-2],"stage",x,": boot-args would be",n,"bytes (limit",MAXLEN,"; kernel truncates at 1023) - REFUSED, nothing written",file=sys.stderr); sys.exit(3)
if mode=="check":
    print(p.split("/")[-2],"stage",x,": boot-args",n,"bytes (limit",MAXLEN,") ok"); sys.exit(0)
c["NVRAM"]["Add"][G]["boot-args"]=ba; plistlib.dump(c,open(p,"wb"))
print(p.split("/")[-2], "stage", x, ":", n, "bytes :", " ".join(x for x in a if "itl" in x))
EOF
}
# Length check on both configs BEFORE anything is changed (kernel kern.bootargs is 1024 bytes incl. NUL).
for P in OC OCXE; do xform "/Volumes/OCBOOT/EFI/$P/config.plist" "$S" check || { echo "EFI untouched" >&2; exit 1; }; done
B=/Users/bangmaple/hackintosh/backups; TS=$(date +%Y%m%d-%H%M%S)
V=/Users/bangmaple/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate
for P in OC OCXE; do
  E=/Volumes/OCBOOT/EFI/$P; cp "$E/config.plist" "$B/config-$P-awdlstage$S-$TS.plist"
  cur=$(shasum -a 256 "$E/Kexts/ForbiddenItlwm.kext/Contents/MacOS/ForbiddenItlwm" | cut -c1-8)
  if [ "$cur" != "$WANT" ]; then
    rm -rf "$E/Kexts/ForbiddenItlwm.kext.new"; ditto "$K" "$E/Kexts/ForbiddenItlwm.kext.new"
    rm -rf "$E/Kexts/ForbiddenItlwm.kext"; mv "$E/Kexts/ForbiddenItlwm.kext.new" "$E/Kexts/ForbiddenItlwm.kext"
  fi
  xform "$E/config.plist" "$S" write
  "$V" "$E/config.plist" | tail -1
done
echo "Reboot to apply."
