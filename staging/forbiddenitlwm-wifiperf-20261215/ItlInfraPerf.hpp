//
//  ItlInfraPerf.hpp
//  wifiperf (2026-12-15): infrastructure (router) link diagnostics and the firmware rate decoder.
//
//  Pure helpers, shared by ItlIwx.cpp and the host test (tests/infra_perf.cpp):
//  - rateKbps(): bit rate of a firmware rate_n_flags word (v2 layout: TLC_MNG_UPDATE_NOTIF v3+, TX_CMD responses
//    and BA notifications of this firmware generation), for CCK, OFDM, HT, VHT and HE SU.
//  - rateMcs()/rateNss()/rateWidthMHz()/rateShortGi(): the fields macOS reports (MCS index, streams, width, GI).
//  - Counters + format(): what -itlperfdiag publishes as ITLInfraPerf.
//
//  Flags (all off by default; without them the driver behaves as awdl18 / 6g18):
//    -itlperfdiag   publish ITLInfraPerf (read-only counters, no behaviour change)
//    -itltxrate     report the rate the firmware really used (TX responses / BA notifications) to macOS
//    -itlmldtxagg   accept TX Block Ack agreements on MLD firmware (per-TID queues already exist) -> A-MPDU TX
//    -itlmldhe      HE (802.11ax) on 2.4/5 GHz with MLD firmware (HE parameters via LINK_CONFIG/STA_CONFIG)
//
#ifndef ITL_INFRA_PERF_HPP
#define ITL_INFRA_PERF_HPP

#include <stddef.h>
#include <stdint.h>

namespace ItlPerf {

// rate_n_flags v2 (Linux iwlwifi fw/api/rs.h, RATE_MCS_*; same values as IWX_RATE_MCS_* in if_iwxreg.h,
// checked with static_asserts in ItlIwx.cpp).
constexpr uint32_t kModPos = 8, kModMsk = 7u << kModPos;
constexpr uint32_t kModCck = 0u << kModPos, kModOfdm = 1u << kModPos, kModHt = 2u << kModPos,
                   kModVht = 3u << kModPos, kModHe = 4u << kModPos;
constexpr uint32_t kWidthPos = 11, kWidthMsk = 7u << kWidthPos;
constexpr uint32_t kNssPos = 4, kNssMsk = 1u << kNssPos;
constexpr uint32_t kCodeMsk = 0xf;
constexpr uint32_t kHtCodeMsk = 0x7;
constexpr uint32_t kLegacyMsk = 0x7;
constexpr uint32_t kGiPos = 20, kGiMsk = 7u << kGiPos;     // SGI bit for HT/VHT, GI/LTF for HE
constexpr uint32_t kHeTypePos = 23, kHeTypeMsk = 3u << kHeTypePos;
constexpr uint32_t kHe106tMsk = 1u << 26;
constexpr uint32_t kHeDcmMsk = 1u << 18;

inline unsigned rateWidthMHz(uint32_t r) {
    switch ((r & kWidthMsk) >> kWidthPos) {
    case 1: return 40;
    case 2: return 80;
    case 3: return 160;
    default: return 20;
    }
}
inline unsigned rateNss(uint32_t r) {
    const uint32_t mod = r & kModMsk;
    if (mod == kModHt || mod == kModVht || mod == kModHe)
        return ((r & kNssMsk) >> kNssPos) + 1;
    return 1;
}
// HT: the 802.11n MCS index (0-15); VHT/HE: the MCS (0-11); legacy: the rate index.
inline unsigned rateMcs(uint32_t r) {
    const uint32_t mod = r & kModMsk;
    if (mod == kModHt)
        return (r & kHtCodeMsk) + 8 * (((r & kNssMsk) >> kNssPos));
    if (mod == kModVht || mod == kModHe)
        return r & kCodeMsk;
    return r & kLegacyMsk;
}
inline bool rateShortGi(uint32_t r) {
    const uint32_t mod = r & kModMsk;
    if (mod == kModHt || mod == kModVht)
        return (r & (1u << kGiPos)) != 0;
    if (mod == kModHe)   // 0.8 us GI (GI/LTF 0 or 1) is "short" for HE SU
        return ((r & kGiMsk) >> kGiPos) <= 1;
    return false;
}

// kbit/s, 0 when the word can't be decoded (MU/TB HE, EHT, out-of-range fields).
inline uint32_t rateKbps(uint32_t r) {
    static const uint16_t cck[4] = {1000, 2000, 5500, 11000};
    static const uint16_t ofdm[8] = {6000, 9000, 12000, 18000, 24000, 36000, 48000, 54000};
    // bits per subcarrier and coding rate num/den for MCS 0-11
    static const uint8_t bits[12] = {1, 2, 2, 4, 4, 6, 6, 6, 8, 8, 10, 10};
    static const uint8_t num[12] = {1, 1, 3, 1, 3, 2, 3, 5, 3, 5, 3, 5};
    static const uint8_t den[12] = {2, 2, 4, 2, 4, 3, 4, 6, 4, 6, 4, 6};
    const uint32_t mod = r & kModMsk;
    const unsigned widthIdx = (r & kWidthMsk) >> kWidthPos;
    switch (mod) {
    case kModCck:
        return cck[r & 3];
    case kModOfdm:
        return ofdm[r & kLegacyMsk];
    case kModHt:
    case kModVht: {
        static const uint16_t nsd[4] = {52, 108, 234, 468};
        const unsigned mcs = mod == kModHt ? (r & kHtCodeMsk) : (r & kCodeMsk);
        if (widthIdx > 3 || mcs > 9)
            return 0;
        const uint64_t symNs = (r & (1u << kGiPos)) ? 3600 : 4000;
        const uint64_t nss = ((r & kNssMsk) >> kNssPos) + 1;
        return uint32_t(uint64_t(nsd[widthIdx]) * nss * bits[mcs] * num[mcs] * 1000000ULL / (den[mcs] * symNs));
    }
    case kModHe: {
        static const uint16_t tones[4] = {234, 468, 980, 1960};
        const unsigned type = (r & kHeTypeMsk) >> kHeTypePos;
        const unsigned mcs = r & kCodeMsk;
        const unsigned gi = (r & kGiMsk) >> kGiPos;
        if (type > 1 || widthIdx > 3 || mcs > 11 || gi > 4)
            return 0;
        // 12.8 us symbol + GI: 0.8 (GI/LTF 0,1), 1.6 (2), 3.2 (3, 4)
        const uint64_t symNs = 12800 + (gi == 2 ? 1600 : gi >= 3 ? 3200 : 800);
        const uint64_t nss = ((r & kNssMsk) >> kNssPos) + 1;
        const uint64_t nsd = (r & kHe106tMsk) ? 102 : tones[widthIdx];
        uint64_t d = uint64_t(den[mcs]) * symNs;
        if (r & kHeDcmMsk)
            d *= 2;
        return uint32_t(nsd * nss * bits[mcs] * num[mcs] * 1000000ULL / d);
    }
    default:
        return 0;
    }
}

inline const char *rateModName(uint32_t r) {
    switch (r & kModMsk) {
    case kModCck: return "CCK";
    case kModOfdm: return "OFDM";
    case kModHt: return "HT";
    case kModVht: return "VHT";
    case kModHe: return "HE";
    default: return "other";
    }
}

struct Counters {
    // TLC_MNG_CONFIG for the router's station (sta 0)
    uint32_t tlcCfgSent, tlcCfgErrors, tlcCfgLastErr, tlcCfgVer;
    uint32_t tlcCfgMode, tlcCfgWidth, tlcCfgChains, tlcCfgFlags, tlcCfgSgi, tlcCfgNss1, tlcCfgNss2, tlcCfgNonHt;
    // TLC_MNG_UPDATE_NOTIF
    uint32_t tlcNotifs, tlcNotifBadLen, tlcNotifLastLen, tlcNotifOtherSta, tlcNotifNoRate, tlcNotifRate, tlcLastRate;
    // TX responses for the router's station (not AWDL queues)
    uint32_t txOk, txFailShort, txFailLong, txFailLife, txFailOther, txLastFailStatus, txRetries;
    uint32_t txMgmtOk, txMgmtFail, txLastRate, txRateSamples;
    // compressed BA notifications on the router's queues
    uint32_t baNotifs, baTxed, baDone, baMaxTxed, baLastRate;
    // block ack / aggregation on MLD firmware
    uint32_t ampduRefused, ampduAccepted, ampduStopped;
    // data frames to the router: QoS on a per-TID queue, or plain on the management queue
    uint32_t txQosTidQueue, txNonQos;
    // missed-beacon notifications over the threshold
    uint32_t bmissNotifs, bmissMaxConsec;
};

// One line of text for the registry. The includer provides snprintf (libkern in the kext, <cstdio> on the host).
inline int format(char *buf, size_t len, const Counters &c, bool txRateFw, bool mldTxAgg, bool mldHe) {
    if (!buf || !len)
        return 0;
    const uint32_t shown = c.txLastRate ? c.txLastRate : c.tlcLastRate;
    int n = snprintf(buf, len,
        "flags: txrate %d mldtxagg %d mldhe %d; "
        "tlc config: sent %u (errors %u, last %u) ver %u mode %u width %u chains 0x%x flags 0x%x sgi 0x%x "
        "nss1 0x%03x nss2 0x%03x legacy 0x%03x; "
        "tlc notifs: %u (bad length %u last %u, other sta %u, no rate %u, rate %u) last 0x%08x %s mcs %u nss %u %u MHz %u kbps; "
        "tx to router: ok %u, failed short %u long %u lifetime %u other %u (last 0x%x), retries %u; mgmt ok %u failed %u; "
        "tx rate samples %u last 0x%08x %s mcs %u nss %u %u MHz %s GI %u kbps; "
        "ba notifs %u txed %u acked %u max txed %u last rate 0x%08x; "
        "addba on MLD: refused %u accepted %u stopped %u; data: qos on tid queue %u, plain %u; "
        "missed beacon notifs %u (max consecutive %u); reported rate %u kbps",
        txRateFw, mldTxAgg, mldHe,
        c.tlcCfgSent, c.tlcCfgErrors, c.tlcCfgLastErr, c.tlcCfgVer, c.tlcCfgMode, c.tlcCfgWidth, c.tlcCfgChains,
        c.tlcCfgFlags, c.tlcCfgSgi, c.tlcCfgNss1, c.tlcCfgNss2, c.tlcCfgNonHt,
        c.tlcNotifs, c.tlcNotifBadLen, c.tlcNotifLastLen, c.tlcNotifOtherSta, c.tlcNotifNoRate, c.tlcNotifRate,
        c.tlcLastRate, rateModName(c.tlcLastRate), rateMcs(c.tlcLastRate), rateNss(c.tlcLastRate),
        rateWidthMHz(c.tlcLastRate), rateKbps(c.tlcLastRate),
        c.txOk, c.txFailShort, c.txFailLong, c.txFailLife, c.txFailOther, c.txLastFailStatus, c.txRetries,
        c.txMgmtOk, c.txMgmtFail,
        c.txRateSamples, c.txLastRate, rateModName(c.txLastRate), rateMcs(c.txLastRate), rateNss(c.txLastRate),
        rateWidthMHz(c.txLastRate), rateShortGi(c.txLastRate) ? "short" : "long", rateKbps(c.txLastRate),
        c.baNotifs, c.baTxed, c.baDone, c.baMaxTxed, c.baLastRate,
        c.ampduRefused, c.ampduAccepted, c.ampduStopped, c.txQosTidQueue, c.txNonQos,
        c.bmissNotifs, c.bmissMaxConsec, shown ? rateKbps(shown) : 0);
    if (n < 0)
        n = 0;
    if (size_t(n) >= len)
        n = int(len - 1);
    return n;
}

}  // namespace ItlPerf

#endif
