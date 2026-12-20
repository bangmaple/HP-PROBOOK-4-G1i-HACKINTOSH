// -btleadvhfpcodec helpers (0.9.14d5). Kernel-free, so tests/btleadv_hfp.cpp can run them on the host.
// Ported from mor3a/ForbiddenItlwmEnhanced 88c6b8c (GPL-3.0, like this project); behaviour kept, factored out of
// kern_start.cpp. Changes from the fork: the re-framer runs only for transparent (mSBC/UWBS) links, so CVSD audio is
// never touched; a VSC answer that could not be sent is taken back off the queue.
#pragma once
#include <stdint.h>
#include <stddef.h>
#include <string.h>

namespace BTLEAdv {

enum : uint16_t {
    kOpSetupSync = 0x0428,          // HCI_Setup_Synchronous_Connection
    kOpEnhancedSetupSync = 0x043D,  // HCI_Enhanced_Setup_Synchronous_Connection
    kOpHciDisconnect = 0x0406,
    kOpLeExtScanEnable = 0x2042,
    kOpReadBufferSize = 0x1005,
    kOpBrcmVsc7E = 0xFC7E,          // Broadcom-only HFP vendor commands bluetoothd sends with WBS/UWBS on
    kOpBrcmVsc1C = 0xFC1C,
};
enum : uint8_t { kEvtSyncConnComplete = 0x2C, kEvtDisconnComplete = 0x05, kEvtCmdStatus = 0x0F, kEvtCmdComplete = 0x0E };
static const uint8_t kLeExtScanDisable[9] = {uint8_t(kOpLeExtScanEnable & 0xff), uint8_t(kOpLeExtScanEnable >> 8), 6,
                                             0, 0, 0, 0, 0, 0};
static constexpr uint8_t kScoFrame = 60;

// bluetoothd 26.7.3 (25G342) x86_64, checked read-only on this machine (one hit each, inside one page):
// the UWBS gate at file 0x378784 (controller-ID range check) becomes "return true"; bm3_usb's alternate setting for
// transparent SCO at 0xecba8 (2 + 2*(type==3) = Alt 4) becomes 2 - (type==3) = Alt 1, both in the SetInterface argument
// and in the value it stores at +0x61.
// The WBS (mSBC) gate at 0x378738 stays stock (false) since 0.9.14d2. bluetoothd's mSBC path moves 16 kHz linear PCM
// over HCI and leaves mSBC coding to the controller (Apple/Broadcom on-chip codec): calculateSleepIntervalInUs uses
// size/32000 s for codec 2 (120 B every 3750 us), "Restore macOS maxScoPacketSize for mSBC - 120", and
// BTAudioHALPlugin has no HFP mSBC codec ("non-frame based codec"). The Intel controller carries transparent air
// bytes unchanged, so with that gate on, PCM went on air as "mSBC" and 32 kB/s overran Alt 1 (bm3 TX ring full,
// status 1205). With it off, mSBC-only headsets use CVSD (stock) and AirPods use UWBS (AAC-ELD, encoded on the host).
static const uint8_t kHfpRetTrue[3] {0xb0, 0x01, 0xc3};  // movb $1, %al; retq
static const uint8_t kHfpSigUwbs[16] {0x55,0x48,0x89,0xe5,0x41,0x56,0x53,0x48,0x83,0xec,0x20,0xe8,0xde,0xfc,0x01,0x00};
static const uint8_t kHfpSigBm3Alt[21] {0x45,0x31,0xff,0x80,0xfa,0x03,0x41,0x0f,0x94,0xc7,0x48,0x8b,0x06,
                                        0x42,0x8d,0x34,0x7d,0x02,0x00,0x00,0x00};
static const uint8_t kHfpSigAlt2[7] {0x45,0x00,0xff,0x41,0x80,0xc7,0x02};   // addb %r15b,%r15b; addb $2,%r15b
static const uint8_t kHfpRepAlt1[8] {0xbe,0x02,0x00,0x00,0x00,0x44,0x29,0xfe}; // movl $2,%esi; subl %r15d,%esi
static const uint8_t kHfpRepAlt2[7] {0x41,0xf6,0xdf,0x41,0x80,0xc7,0x02};   // negb %r15b; addb $2,%r15b

inline const uint8_t *hfpFind(const uint8_t *p, size_t size, const uint8_t *sig, size_t len, size_t from = 0) {
    for (size_t off = from; off + len <= size; ++off)
        if (p[off] == sig[0] && memcmp(p + off, sig, len) == 0)
            return p + off;
    return nullptr;
}

// Patches one validated bluetoothd page in place. Returns the codec gates patched (UWBS only); *bm3 gets 1 if the
// Alt site was.
inline unsigned applyHfpPagePatches(uint8_t *page, size_t size, unsigned *bm3) {
    unsigned applied = 0;
    if (const uint8_t *hit = hfpFind(page, size, kHfpSigUwbs, sizeof(kHfpSigUwbs))) {
        memcpy(page + (hit - page), kHfpRetTrue, sizeof(kHfpRetTrue));
        ++applied;
    }
    *bm3 = 0;
    for (size_t from = 0; size >= 0x26 + sizeof(kHfpSigAlt2);) {
        const uint8_t *hit = hfpFind(page, size - (0x26 + sizeof(kHfpSigAlt2) - sizeof(kHfpSigBm3Alt)), kHfpSigBm3Alt,
                                     sizeof(kHfpSigBm3Alt), from);
        if (!hit)
            break;
        const size_t off = size_t(hit - page);
        if (memcmp(page + off + 0x26, kHfpSigAlt2, sizeof(kHfpSigAlt2)) == 0) {
            memcpy(page + off + 0x0d, kHfpRepAlt1, sizeof(kHfpRepAlt1));
            memcpy(page + off + 0x26, kHfpRepAlt2, sizeof(kHfpRepAlt2));
            *bm3 = 1;
            break;
        }
        from = off + 1;
    }
    return applied;
}

// HCI_Setup_Synchronous_Connection with transparent air coding (Voice_Setting bits 0-1 == 3): allow 2-EV3 only
// (clear "2-EV3 may not be used", set "may not be used" for 3-EV3, 2-EV5, 3-EV5) and cap Max_Latency at 13 ms.
// cmd is the whole 20-byte command (3-byte header). Returns true and fills the packet types when it rewrote.
inline bool rewriteTransparentSetupSync(uint8_t cmd[20], uint16_t *origPkt, uint16_t *newPkt) {
    if (uint16_t(cmd[0] | cmd[1] << 8) != kOpSetupSync || cmd[2] != 17 || (cmd[15] & 0x03) != 0x03)
        return false;
    const uint16_t o = uint16_t(cmd[18] | cmd[19] << 8);
    const uint16_t n = uint16_t((o & ~uint16_t(0x0040)) | uint16_t(0x0380));
    cmd[18] = uint8_t(n & 0xff);
    cmd[19] = uint8_t(n >> 8);
    if (uint16_t(cmd[13] | cmd[14] << 8) > 13) {
        cmd[13] = 13;
        cmd[14] = 0;
    }
    *origPkt = o;
    *newPkt = n;
    return true;
}

// Enhanced setup: Transmit_Coding_Format's ID at byte 13 (0 u-law, 1 A-law, 2 CVSD; 3 transparent, 5 mSBC, 0xff vendor).
inline bool enhancedSetupIsTransparent(const uint8_t *cmd, size_t len) {
    return len >= 14 && cmd[13] >= 0x03;
}

// Read Buffer Size's Command Complete: SCO data packet length (byte 8) capped at 60.
inline bool clampScoBufferSize(uint8_t *event, size_t size) {
    if (size < 13 || event[0] != kEvtCmdComplete || event[3] != uint8_t(kOpReadBufferSize & 0xff) ||
        event[4] != uint8_t(kOpReadBufferSize >> 8) || event[5] != 0x00 || event[8] <= kScoFrame)
        return false;
    event[8] = kScoFrame;
    return true;
}

// 0.9.14d4 diagnostics (ioreg only, nothing rewritten).
// The controller's own SCO buffer as Read Buffer Size reports it, before the clamp: length | count << 8. 0 if the
// event is not a successful Read Buffer Size Command Complete.
inline uint32_t scoBufferNote(const uint8_t *event, size_t size) {
    if (size < 13 || event[0] != kEvtCmdComplete || event[3] != uint8_t(kOpReadBufferSize & 0xff) ||
        event[4] != uint8_t(kOpReadBufferSize >> 8) || event[5] != 0x00)
        return 0;
    return uint32_t(event[8]) | uint32_t(event[11] | event[12] << 8) << 8;
}

// The eSCO link the controller negotiated (successful Synchronous Connection Complete, 17 parameter bytes):
// *interval = Transmission_Interval (slots) | Retransmission_Window << 8 | Air_Mode << 16,
// *pktLen = Rx_Packet_Length | Tx_Packet_Length << 16. The BD_ADDR is skipped.
inline bool syncConnParams(const uint8_t *event, size_t size, uint32_t *interval, uint32_t *pktLen) {
    if (size < 19 || event[0] != kEvtSyncConnComplete || event[1] < 17 || event[2] != 0x00)
        return false;
    *interval = uint32_t(event[12]) | uint32_t(event[13]) << 8 | uint32_t(event[18]) << 16;
    *pktLen = uint32_t(event[14] | event[15] << 8) | uint32_t(event[16] | event[17] << 8) << 16;
    return true;
}

// Opcodes answered from here, oldest first. Each one went out as a 0x1001 marker whose Command Complete is rewritten.
struct OpQueue {
    uint16_t ops[8] {};
    uint8_t head {}, count {};
    bool push(uint16_t op) {
        if (count >= 8)
            return false;
        ops[(head + count) & 7] = op;
        ++count;
        return true;
    }
    bool pop(uint16_t &op) {
        if (!count)
            return false;
        op = ops[head];
        head = uint8_t((head + 1) & 7);
        --count;
        return true;
    }
    void dropNewest() {
        if (count)
            --count;
    }
    void clear() { head = count = 0; }
};

// Rewrites a 0x1001 Command Complete (event[3..4] == 01 10) into the answer owed for op: Command Status "Command
// Disallowed" for a refused SCO setup, Command Complete success for a VSC. Returns the new length (6).
inline size_t answerForOp(uint8_t *event, uint16_t op) {
    if (op == kOpSetupSync || op == kOpEnhancedSetupSync) {
        event[0] = kEvtCmdStatus;
        event[1] = 4;
        event[2] = 0x0C;   // Command Disallowed
        event[3] = 0x01;   // Num_HCI_Command_Packets
        event[4] = uint8_t(op & 0xff);
        event[5] = uint8_t(op >> 8);
    } else {               // event[0] (0x0E) and Num_HCI_Command_Packets stay
        event[1] = 4;
        event[3] = uint8_t(op & 0xff);
        event[4] = uint8_t(op >> 8);
        event[5] = 0x00;   // success
    }
    return 6;
}

inline bool isMarkerComplete(const uint8_t *event, size_t size) {
    return size >= 6 && event[0] == kEvtCmdComplete && event[3] == 0x01 && event[4] == 0x10;
}

// The Command Complete of a command this kext sent on its own (the LE scan pause/resume around transparent SCO) is
// not bluetoothd's: passed on, it logs "Command Complete, orphan event" and a simulated fault (reason 635). It becomes
// the spec's No-Operation Command Complete (opcode 0x0000), which only carries Num_HCI_Command_Packets; bluetoothd
// 26.7.3 takes the credit and skips the rest (OI HCI event handler: opcode == 0 -> credit update only). Same length,
// rewritten in place. pending counts the injected commands of that opcode still owed a completion.
inline bool swallowInjectedComplete(uint8_t *event, size_t size, uint16_t op, uint8_t &pending) {
    if (!pending || size < 6 || event[0] != kEvtCmdComplete || event[1] < 3 || uint16_t(event[3] | event[4] << 8) != op)
        return false;
    --pending;
    event[3] = 0;
    event[4] = 0;
    return true;
}

// SCO IN re-framer (fork 88c6b8c). The controller's HCI SCO packets on the isochronous IN pipe carry
// a payload length other than 60 for UWBS at Alt 1; their payloads are joined, cut into the 60-byte frames bluetoothd
// expects (each starts with a sequence byte that steps by 1-2 and a length byte 10..58), and handed back as
// 63-byte HCI SCO packets (handle header + length 60). Only UWBS reaches it since 0.9.14d2 (mSBC is never negotiated).
// 0.9.14d2: once the link's handle is known, a header that doesn't carry it is a byte-stream slip (a lost isochronous
// frame, the link going down), so the parser moves on by one byte instead of taking payload bytes as a header (the
// d1 build passed 8 packets with garbage handles to bluetoothd at hang-up: "SCO data for unknown handle").
// 0.9.14d3: the re-framer belongs to the SCO link, not to the pipe. Without a handle (before Synchronous Connection
// Complete, after Disconnection Complete) nothing is parsed and a wrapped transfer is handed on empty; every packet
// handed on carries the learned handle. A pipe (re)open restarts the byte stream but keeps the handle: bm3_usb opens
// the ISOC interface once the SCO link is up (after Synchronous Connection Complete set the handle), and d2's reset()
// there cleared the handle, so its handle check most likely never ran during a call.
// 0.9.14d5: every wrapped IN transfer carries only this re-framer's output. d3/d4 handed the controller's raw bytes
// on while no packet had been parsed yet (replacesData() was active || !handle): at each link start bluetoothd got
// raw Alt 1 data (zero bytes, then packets cut at transfer edges) and logged "SCO data for unknown handle 0 / 3566 /
// 8 ..." (12-20 04:23, the first 15-290 ms of 2 of 3 links). Length-60 packets are joined like the others (d4 dropped
// their payload). A lost isochronous frame or transfer drops the partial packet and frame (gap()), and only whole
// 63-byte packets go into a transfer (wholeBytes()).
struct ScoReframer {
    // 0.9.14d5 diagnostics. They survive reset()/restart() (per boot, not per link).
    struct Stats {
        uint32_t hdrSlips {};       // header searches started: a header lacked the link's handle (byte-stream slip)
        uint32_t gaps {};           // isochronous frames or transfers lost (gap()): partial packet and frame dropped
        uint32_t syncLosses {};     // 60-byte frame sync lost (sequence or length byte out of range)
        uint32_t droppedBytes {};   // bytes skipped by the header search, the frame sync search and gap()
    };
    uint16_t handle {};             // the SCO link's connection handle, 0 while there is no link
    uint8_t hciHdr[3] {};
    uint8_t hciHdrGot {};
    uint8_t hciNeed {};
    uint8_t hciGot {};
    bool slipping {};
    bool synced {};
    uint8_t lastSeq {};
    uint32_t inPkts {}, outPkts {};
    uint8_t rxBuf[1024] {};
    uint32_t rxLen {};
    uint8_t outBuf[1024] {};        // whole 63-byte packets only
    uint32_t outLen {};
    Stats stats {};

    void reset() { const Stats s = stats; *this = ScoReframer{}; stats = s; }
    // New isochronous pipe, same link.
    void restart() { const uint16_t h = handle; reset(); handle = h; }

    // A lost isochronous frame or transfer: the bytes in it are gone, so the HCI packet being read and the 60-byte
    // frame being joined can't be completed. Both are dropped; the header search and frame sync start again.
    void gap() {
        if (!handle)
            return;
        ++stats.gaps;
        stats.droppedBytes += rxLen + (hciHdrGot < 3 ? hciHdrGot : hciGot + 3u);
        hciHdrGot = 0;
        hciGot = 0;
        rxLen = 0;
        synced = false;
    }

    // Header-driven (Linux btusb/h4_recv style): a 3-byte header carrying the link's handle and a non-zero length,
    // then exactly that many payload bytes. A header without the handle is a slip: the search moves on by one byte.
    void feed(const uint8_t *bytes, uint32_t n) {
        if (!handle)
            return;
        for (uint32_t j = 0; j < n; ++j) {
            const uint8_t b = bytes[j];
            if (hciHdrGot < 3) {
                hciHdr[hciHdrGot++] = b;
                if (hciHdrGot < 3)
                    continue;
                if (uint16_t(hciHdr[0] | (hciHdr[1] & 0x0F) << 8) != handle || hciHdr[2] == 0) {
                    if (!slipping) {
                        slipping = true;
                        ++stats.hdrSlips;
                    }
                    ++stats.droppedBytes;
                    hciHdr[0] = hciHdr[1];
                    hciHdr[1] = hciHdr[2];
                    hciHdrGot = 2;
                    continue;
                }
                slipping = false;
                hciNeed = hciHdr[2];
                hciGot = 0;
                continue;
            }
            if (rxLen >= sizeof(rxBuf)) {   // the frame sync is stuck: start it again
                stats.droppedBytes += rxLen;
                rxLen = 0;
                synced = false;
            }
            rxBuf[rxLen++] = b;
            if (++hciGot >= hciNeed) {
                ++inPkts;
                hciHdrGot = 0;
            }
        }
    }

    void drop(uint32_t n) {
        memmove(rxBuf, rxBuf + n, rxLen - n);
        rxLen -= n;
    }

    void reframe() {
        while (rxLen >= kScoFrame) {
            if (!synced) {
                if (rxLen < 3 * kScoFrame)
                    break;
                const uint8_t d1 = uint8_t(rxBuf[60] - rxBuf[0]), d2 = uint8_t(rxBuf[120] - rxBuf[60]);
                if (d1 >= 1 && d1 <= 2 && d2 >= 1 && d2 <= 2 && rxBuf[1] >= 10 && rxBuf[1] <= 58 &&
                    rxBuf[61] >= 10 && rxBuf[61] <= 58 && rxBuf[121] >= 10 && rxBuf[121] <= 58) {
                    synced = true;
                    lastSeq = uint8_t(rxBuf[0] - 1);
                } else {
                    ++stats.droppedBytes;
                    drop(1);
                }
                continue;
            }
            if (uint8_t(rxBuf[0] - lastSeq) > 16 || rxBuf[1] > 58) {
                ++stats.syncLosses;
                synced = false;
                continue;
            }
            if (outLen + 3 + kScoFrame > sizeof(outBuf))
                break;
            outBuf[outLen++] = uint8_t(handle);
            outBuf[outLen++] = uint8_t(handle >> 8 & 0x0F);
            outBuf[outLen++] = kScoFrame;
            memcpy(outBuf + outLen, rxBuf, kScoFrame);
            outLen += kScoFrame;
            lastSeq = rxBuf[0];
            drop(kScoFrame);
            ++outPkts;
        }
    }

    // Bytes of whole packets that fit in an isochronous transfer of `capacity` bytes. bm3_usb drops its partial
    // packet when a transfer fails, so a packet must never straddle two transfers.
    uint32_t wholeBytes(uint32_t capacity) const {
        const uint32_t n = outLen < capacity ? outLen : capacity;
        return n - n % (3u + kScoFrame);
    }

    uint32_t take(uint8_t *dst, uint32_t max) {
        const uint32_t n = outLen < max ? outLen : max;
        if (n) {
            memcpy(dst, outBuf, n);
            memmove(outBuf, outBuf + n, outLen - n);
            outLen -= n;
        }
        return n;
    }
};

}  // namespace BTLEAdv
