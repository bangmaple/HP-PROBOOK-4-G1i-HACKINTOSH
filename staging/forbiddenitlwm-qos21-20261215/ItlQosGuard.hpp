//
//  ItlQosGuard.hpp
//  wifiperf qos21 (2026-12-15): -itlmldqos, router uplink aggregation the way Linux iwlmld does it, with a guard.
//
//  iwlmld (drivers/net/wireless/intel/iwlwifi/mld) sets IEEE80211_HW_TX_AMPDU_SETUP_IN_HW for every device and its
//  ampdu_action WARNs on any TX action: on MLD firmware the FIRMWARE negotiates and runs TX block ack. The host only
//  (1) sends unicast data as QoS data with its TID, (2) puts it on the per-TID queue made for the station with
//  SCD_QUEUE_CONFIG (sta mask, tid), (3) lets the firmware pick the rate (no IWX_TX_FLAGS_CMD_RATE for data).
//  The host never sends ADDBA itself and sends no per-TID aggregation command (none exists in the MLD API).
//
//  -itlmldtxagg (wifiperf b31cd6c5 .. awdl20) did the opposite: the HOST negotiated the session (net80211 ADDBA)
//  and accepted it. On hardware (15:57 boot) every data frame then failed (0 ok / 2093 failed, 0 BA notifs).
//  It is ignored from qos21 on.
//
//  The guard (pure logic here, unit-tested in tests/qos_guard.cpp) turns the QoS path off for the association, so
//  frames go back to plain data on the management queue (the behaviour that worked: stage 16, 258/28 Mbit/s), when:
//   - start:  3 s after the first QoS frame, at least 4 sent and none acknowledged      (kNoAckAfterStart)
//             ... and also none completed at all (queue never served)                    (kNoCompletions)
//   - steady: any 2 s window with >= 16 failures and no success                           (kWindowAllFailed)
//             any 3 s with >= 8 frames sent and no completion of any kind                 (kNoCompletions)
//  After 2 trips in one boot it stays off for the boot (kDisabledForBoot).
//
#ifndef ITL_QOS_GUARD_HPP
#define ITL_QOS_GUARD_HPP

#include <stdint.h>

namespace ItlQosGuard {

enum Reason : uint32_t {
    kKeep = 0,
    kNoAckAfterStart = 1,
    kNoCompletions = 2,
    kWindowAllFailed = 3,
};

constexpr uint64_t kStartUS = 3000000;      // grace after the first QoS frame
constexpr uint64_t kWindowUS = 2000000;     // steady-state window
constexpr uint64_t kStallUS = 3000000;      // nothing completed for this long while frames were sent
constexpr uint32_t kStartMinSent = 4;
constexpr uint32_t kWindowMinFails = 16;
constexpr uint32_t kStallMinSent = 8;
constexpr uint32_t kMaxTripsPerBoot = 2;

// Cumulative counters (they only grow): data frames to the router.
struct Sample {
    uint32_t sent;      // QoS frames put on a per-TID queue
    uint32_t ok;        // data frames acknowledged (single-frame OK + MPDUs acked in block acks)
    uint32_t failed;    // data frames that hit a retry limit / lifetime / other failure
};

struct State {
    bool enabled;       // the flag is on and the firmware is MLD
    bool active;        // QoS path in use for this association
    bool armed;         // first QoS frame seen
    bool disabledForBoot;
    uint32_t trips, lastReason;
    uint64_t armUS, winUS, lastProgressUS;
    uint32_t sentAtProgress;
    Sample atArm, atWin, last;
};

inline uint32_t delta(uint32_t now, uint32_t then) { return now - then; }   // wraps correctly

// A new association reached RUN with every data TID queue in place. `now`: the counters at that moment.
inline void startAssociation(State &s, const Sample &now) {
    s.active = s.enabled && !s.disabledForBoot;
    s.armed = false;
    s.last = now;
}
inline void stopAssociation(State &s) {
    s.active = false;
    s.armed = false;
}

// Once per second while active. Returns the reason to leave the QoS path (kKeep: stay).
inline Reason tick(State &s, const Sample &now, uint64_t nowUS) {
    if (!s.active)
        return kKeep;
    if (!s.armed) {
        if (now.sent == s.last.sent) {   // no QoS frame yet
            s.last = now;
            return kKeep;
        }
        s.armed = true;
        s.armUS = s.winUS = s.lastProgressUS = nowUS;
        s.atArm = s.atWin = s.last;      // counters from before the first QoS frame
        s.sentAtProgress = s.last.sent;
    }
    if (delta(now.ok, s.last.ok) || delta(now.failed, s.last.failed)) {
        s.lastProgressUS = nowUS;
        s.sentAtProgress = now.sent;
    }
    Reason r = kKeep;
    const uint32_t sentA = delta(now.sent, s.atArm.sent), okA = delta(now.ok, s.atArm.ok);
    const uint32_t failA = delta(now.failed, s.atArm.failed);
    if (nowUS - s.armUS >= kStartUS && okA == 0 && sentA >= kStartMinSent)
        r = failA ? kNoAckAfterStart : kNoCompletions;
    if (r == kKeep && nowUS - s.winUS >= kWindowUS) {
        if (delta(now.failed, s.atWin.failed) >= kWindowMinFails && delta(now.ok, s.atWin.ok) == 0)
            r = kWindowAllFailed;
        s.atWin = now;
        s.winUS = nowUS;
    }
    if (r == kKeep && nowUS - s.lastProgressUS >= kStallUS && delta(now.sent, s.sentAtProgress) >= kStallMinSent)
        r = kNoCompletions;
    s.last = now;
    if (r != kKeep) {
        s.active = false;
        s.armed = false;
        s.lastReason = r;
        if (++s.trips >= kMaxTripsPerBoot)
            s.disabledForBoot = true;
    }
    return r;
}

// net80211 encapsulation of unicast data (ieee80211_encap). baAgreed: a host block ack agreement exists (never on MLD
// firmware from qos21 on). qosPath: -itlmldqos active for this association. noHostAddba: MLD firmware with -itlmldqos,
// where the firmware sets up TX block ack itself (iwlmld TX_AMPDU_SETUP_IN_HW) and a host ADDBA would compete with it.
struct Encap {
    bool qos;           // build a QoS data header with the TID
    bool hostAddba;     // let net80211 ask the router for a block ack session
};
inline Encap encap(bool baAgreed, bool qosPath, bool noHostAddba, bool toBss, bool portValid, bool canAmpdu) {
    if (baAgreed)
        return {true, false};
    if (qosPath && toBss && portValid)
        return {true, false};
    return {false, canAmpdu && !noHostAddba};
}

inline const char *reasonName(uint32_t r) {
    switch (r) {
    case kNoAckAfterStart: return "no ACK after start";
    case kNoCompletions: return "no completions";
    case kWindowAllFailed: return "window all failed";
    default: return "none";
    }
}

}  // namespace ItlQosGuard

#endif
