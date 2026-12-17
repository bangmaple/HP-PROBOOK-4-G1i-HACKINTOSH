// wifiperf: the firmware rate decoder used by -itltxrate and the ITLInfraPerf line of -itlperfdiag (ItlInfraPerf.hpp).
#include <cstdio>
#include <cstring>
#include <cassert>
#include <ItlInfraPerf.hpp>
using namespace ItlPerf;

static uint32_t vht(unsigned mcs, unsigned nss, unsigned widthIdx, bool sgi) {
    return kModVht | mcs | ((nss - 1) << kNssPos) | (widthIdx << kWidthPos) | (sgi ? 1u << kGiPos : 0);
}
static uint32_t ht(unsigned mcs, unsigned widthIdx, bool sgi) {
    return kModHt | (mcs & 7) | ((mcs / 8) << kNssPos) | (widthIdx << kWidthPos) | (sgi ? 1u << kGiPos : 0);
}
static uint32_t he(unsigned mcs, unsigned nss, unsigned widthIdx, unsigned gi) {
    return kModHe | mcs | ((nss - 1) << kNssPos) | (widthIdx << kWidthPos) | (gi << kGiPos);
}

int main() {
    // The figure macOS showed on the user's link (VHT 80 MHz, 2 streams, SGI, MCS 0): 65 Mbit/s.
    assert(rateKbps(vht(0, 2, 2, true)) == 65000);
    assert(rateKbps(vht(0, 1, 2, false)) == 29250);
    // VHT80 2SS MCS 9 SGI: 866.7 Mbit/s; LGI 780.
    assert(rateKbps(vht(9, 2, 2, true)) == 866666);
    assert(rateKbps(vht(9, 2, 2, false)) == 780000);
    // VHT 20 MHz MCS 9 is not a valid VHT rate for 1SS in the standard but decodes (fw never sends it): 86.6
    assert(rateKbps(vht(8, 1, 0, false)) == 78000);
    // HT: MCS 7 20 MHz LGI 65, MCS 15 40 MHz SGI 300.
    assert(rateKbps(ht(7, 0, false)) == 65000);
    assert(rateKbps(ht(15, 1, true)) == 300000);
    assert(rateMcs(ht(15, 1, true)) == 15 && rateNss(ht(15, 1, true)) == 2);
    // HE SU 80 MHz 2SS MCS 11, 0.8 us GI: 1201 Mbit/s; MCS 0 1SS 20 MHz 3.2 us GI: 7.3
    assert(rateKbps(he(11, 2, 2, 1)) == 1200980);
    assert(rateKbps(he(0, 1, 0, 3)) == 7312);
    assert(rateShortGi(he(11, 2, 2, 1)) && !rateShortGi(he(11, 2, 2, 3)));
    // HE MU/TB (type 2/3): unknown.
    assert(rateKbps(he(5, 1, 2, 1) | (2u << kHeTypePos)) == 0);
    // Legacy.
    assert(rateKbps(kModOfdm | 0) == 6000 && rateKbps(kModOfdm | 7) == 54000);
    assert(rateKbps(kModCck | 3) == 11000);
    // Fields.
    assert(rateMcs(vht(7, 2, 2, true)) == 7 && rateNss(vht(7, 2, 2, true)) == 2 && rateWidthMHz(vht(7, 2, 2, true)) == 80);
    assert(rateShortGi(vht(7, 2, 2, true)) && !rateShortGi(vht(7, 2, 2, false)));
    assert(rateWidthMHz(vht(0, 1, 3, false)) == 160 && rateWidthMHz(vht(0, 1, 1, false)) == 40);
    // Out of range.
    assert(rateKbps(vht(10, 1, 2, false)) == 0 && rateKbps(5u << kModPos) == 0);

    Counters c;
    memset(&c, 0, sizeof(c));
    c.txOk = 10;
    c.txFailLong = 3;
    c.txLastRate = vht(9, 2, 2, true);
    c.txRateSamples = 10;
    char line[2048];
    const int n = format(line, sizeof(line), c, true, false, false);
    assert(n > 0 && size_t(n) < sizeof(line) && strlen(line) == size_t(n));
    assert(strstr(line, "reported rate 866666 kbps"));
    assert(strstr(line, "failed short 0 long 3"));
    // Truncation stays terminated.
    char small[32];
    const int m = format(small, sizeof(small), c, true, false, false);
    assert(m == int(sizeof(small) - 1) && small[sizeof(small) - 1] == 0);
    std::puts("infra perf rate decoder and ITLInfraPerf line: passed");
    return 0;
}
