// qos21 -itlmldqos: the guard that turns the QoS/per-TID uplink off before it can leave TX dead (ItlQosGuard.hpp),
// and the net80211 encapsulation decision. Replays the 15:57 hardware boot (every data frame failed).
#include <cassert>
#include <cstdio>
#include <ItlQosGuard.hpp>
using namespace ItlQosGuard;

static State fresh() { State s{}; s.enabled = true; return s; }
constexpr uint64_t S = 1000000;

int main() {
    // 1. Replay of the 15:57 boot: ~300 QoS frames/s on the TID queue, 0 OK, failures pile up. Trips at 3 s.
    {
        State s = fresh(); Sample c{0, 0, 0};
        startAssociation(s, c);
        Reason r = kKeep; uint64_t t = 0; int ticks = 0;
        while (r == kKeep && ticks < 20) {
            t += S; ++ticks; c.sent += 300; c.failed += 150;
            r = tick(s, c, t);
        }
        assert((r == kNoAckAfterStart || r == kWindowAllFailed) && ticks <= 4 && !s.active && s.trips == 1 && !s.disabledForBoot);
    }
    // 2. Queue never served (no completion of any kind): kNoCompletions at the start check.
    {
        State s = fresh(); Sample c{0, 0, 0};
        startAssociation(s, c);
        Reason r = kKeep; uint64_t t = 0; int ticks = 0;
        while (r == kKeep && ticks < 20) { t += S; ++ticks; c.sent += 10; r = tick(s, c, t); }
        assert(r == kNoCompletions && ticks == 4);
    }
    // 3. Healthy link for 10 minutes, with a steady ~38 % retry/failure share (stage 16 saw retries ~38 %): never trips.
    {
        State s = fresh(); Sample c{0, 0, 0};
        startAssociation(s, c);
        uint64_t t = 0;
        for (int i = 0; i < 600; ++i) { t += S; c.sent += 2000; c.ok += 1900; c.failed += 100; assert(tick(s, c, t) == kKeep); }
        assert(s.active && s.trips == 0);
    }
    // 4. Healthy, then the router stops ACKing: >=16 failures and 0 OK in a 2 s window -> trips within 4 s.
    {
        State s = fresh(); Sample c{0, 0, 0};
        startAssociation(s, c);
        uint64_t t = 0;
        for (int i = 0; i < 30; ++i) { t += S; c.sent += 500; c.ok += 500; assert(tick(s, c, t) == kKeep); }
        Reason r = kKeep; int ticks = 0;
        while (r == kKeep && ticks < 10) { t += S; ++ticks; c.sent += 50; c.failed += 20; r = tick(s, c, t); }
        assert(r == kWindowAllFailed && ticks <= 4);
    }
    // 5. Healthy, then completions stop entirely while frames keep going in: kNoCompletions within 4 s.
    {
        State s = fresh(); Sample c{0, 0, 0};
        startAssociation(s, c);
        uint64_t t = 0;
        for (int i = 0; i < 10; ++i) { t += S; c.sent += 100; c.ok += 100; tick(s, c, t); }
        Reason r = kKeep; int ticks = 0;
        while (r == kKeep && ticks < 10) { t += S; ++ticks; c.sent += 5; r = tick(s, c, t); }
        assert(r == kNoCompletions && ticks <= 4);
    }
    // 6. Idle association: no QoS frame, never arms, never trips; light traffic with ACKs is fine.
    {
        State s = fresh(); Sample c{0, 0, 0};
        startAssociation(s, c);
        uint64_t t = 0;
        for (int i = 0; i < 100; ++i) { t += S; assert(tick(s, c, t) == kKeep); }
        assert(!s.armed);
        for (int i = 0; i < 100; ++i) { t += S; if (i % 7 == 0) { c.sent += 1; c.ok += 1; } assert(tick(s, c, t) == kKeep); }
        // A few failures (< 16 per window) with no OK in that window, after OKs earlier: kept.
        for (int i = 0; i < 10; ++i) { t += S; c.sent += 2; c.failed += 2; assert(tick(s, c, t) == kKeep); }
    }
    // 7. Two trips in a boot: off for the boot; a new association stays on the plain path.
    {
        State s = fresh(); Sample c{0, 0, 0};
        for (int trip = 0; trip < 2; ++trip) {
            startAssociation(s, c);
            assert(s.active);
            Reason r = kKeep; uint64_t t = 0;
            while (r == kKeep) { t += S; c.sent += 100; c.failed += 100; r = tick(s, c, t); }
        }
        assert(s.disabledForBoot && s.trips == 2);
        startAssociation(s, c);
        assert(!s.active && tick(s, c, 1) == kKeep);
    }
    // 8. Counters that wrap.
    {
        State s = fresh(); Sample c{0xfffffff0u, 0xfffffff0u, 0xfffffff0u};
        startAssociation(s, c);
        uint64_t t = 0;
        for (int i = 0; i < 20; ++i) { t += S; c.sent += 100; c.ok += 100; assert(tick(s, c, t) == kKeep); }
    }
    // 9. Disabled flag: nothing happens.
    {
        State s{}; Sample c{0, 0, 0};
        startAssociation(s, c);
        c.sent = 1000; c.failed = 1000;
        assert(!s.active && tick(s, c, 10 * S) == kKeep);
    }
    // 10. Encapsulation: the iwlmld model. QoS + no host ADDBA on the QoS path; plain + host ADDBA (refused later, as
    //     before) without it; plain and no host ADDBA once the guard tripped with the flag on; EAPOL time (port not
    //     valid) is plain.
    {
        Encap e = encap(false, true, true, true, true, true);
        assert(e.qos && !e.hostAddba);
        e = encap(false, false, false, true, true, true);
        assert(!e.qos && e.hostAddba);
        e = encap(false, false, true, true, true, true);
        assert(!e.qos && !e.hostAddba);
        e = encap(false, true, true, true, false, true);
        assert(!e.qos && !e.hostAddba);
        e = encap(true, false, false, true, true, true);
        assert(e.qos && !e.hostAddba);
        e = encap(false, true, true, false, true, true);   // not the router's node
        assert(!e.qos);
    }
    std::puts("MLD QoS uplink guard (15:57 replay, stall, healthy 10 min, wrap, boot disable) and encap: passed");
    return 0;
}
