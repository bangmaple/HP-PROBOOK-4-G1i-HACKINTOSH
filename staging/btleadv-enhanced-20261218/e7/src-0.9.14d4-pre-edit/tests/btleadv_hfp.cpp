// Host test for BTLEAdvHfp.hpp and BTLEAdvSwIrk.hpp (0.9.14d3).
// c++ -std=c++17 -I BTLEAdvFixup tests/btleadv_hfp.cpp -o /tmp/t && /tmp/t [x86_64 bluetoothd slice]
#include <assert.h>
#include <stdio.h>
#include <vector>
#include "BTLEAdvHfp.hpp"
#include "BTLEAdvSwIrk.hpp"
using namespace BTLEAdv;

static void testSwIrkVector() {
    // Core spec v5.x Vol 3 Part H, D.7 (ah): k = ec0234a357c8ad05341010a60a397d9b, prand 708194 -> hash 0dfbaa.
    const uint8_t kBe[16] = {0xec,0x02,0x34,0xa3,0x57,0xc8,0xad,0x05,0x34,0x10,0x10,0xa6,0x0a,0x39,0x7d,0x9b};
    uint8_t irkLe[16];
    for (int i = 0; i < 16; ++i) irkLe[i] = kBe[15 - i];
    const uint8_t rpaLe[6] = {0xaa,0xfb,0x0d,0x94,0x81,0x70};
    assert(matchRpa(irkLe, rpaLe));
    uint8_t bad[6]; memcpy(bad, rpaLe, 6); bad[0] ^= 1;
    assert(!matchRpa(irkLe, bad));
    SwIrkTable t {}; const uint8_t id[6] = {1,2,3,4,5,6};
    assert(t.add(0, id, irkLe) && t.count() == 1);
    bool fresh = false;
    assert(t.resolveRpa(rpaLe, &fresh) && fresh);
    assert(t.resolveRpa(rpaLe, &fresh) && !fresh);   // cached
    // LE Enhanced Connection Complete from that RPA is rewritten to the identity (public identity -> type 0x02).
    uint8_t ev[31] = {0x3e, 29, 0x0a, 0x00, 0x40, 0x00, 0x00, 0x01};
    memcpy(ev + 8, rpaLe, 6);
    assert(t.rewriteEnhancedConnComplete(ev, sizeof(ev)));
    assert(ev[7] == 0x02 && memcmp(ev + 8, id, 6) == 0 && memcmp(ev + 20, rpaLe, 6) == 0);
}

static void testSetupSync() {
    uint8_t cmd[20] = {0x28, 0x04, 17, 0x01, 0x00, 0x40,0x1f,0,0, 0x40,0x1f,0,0, 0x0d,0x00, 0x63,0x00, 0x02, 0x3f,0x03};
    uint16_t o = 0, n = 0;
    assert(rewriteTransparentSetupSync(cmd, &o, &n));
    assert(o == 0x033f && n == ((0x033f & ~0x0040) | 0x0380) && cmd[18] == (n & 0xff) && cmd[19] == (n >> 8));
    cmd[13] = 0x20; assert(rewriteTransparentSetupSync(cmd, &o, &n) && cmd[13] == 13 && cmd[14] == 0);
    cmd[15] = 0x60;   // CVSD air coding: untouched
    assert(!rewriteTransparentSetupSync(cmd, &o, &n));
}

static void testAnswers() {
    uint8_t ev[6] = {0x0e, 4, 1, 0x01, 0x10, 0x00};
    assert(isMarkerComplete(ev, 6));
    assert(answerForOp(ev, kOpBrcmVsc7E) == 6);
    const uint8_t vsc[6] = {0x0e, 4, 1, 0x7e, 0xfc, 0x00};
    assert(memcmp(ev, vsc, 6) == 0);
    uint8_t ev2[6] = {0x0e, 4, 1, 0x01, 0x10, 0x00};
    answerForOp(ev2, kOpSetupSync);
    const uint8_t st[6] = {0x0f, 4, 0x0c, 0x01, 0x28, 0x04};
    assert(memcmp(ev2, st, 6) == 0);
    OpQueue q {}; uint16_t op;
    assert(q.push(1) && q.push(2)); q.dropNewest(); assert(q.pop(op) && op == 1 && !q.pop(op));
    // Our own LE scan pause's Command Complete becomes the No-Operation Command Complete (opcode 0); bluetoothd's
    // own one, or any once nothing is owed, passes untouched.
    uint8_t pending = 1;
    uint8_t cc[6] = {0x0e, 4, 1, 0x42, 0x20, 0x00};
    assert(swallowInjectedComplete(cc, 6, kOpLeExtScanEnable, pending) && pending == 0);
    const uint8_t nop[6] = {0x0e, 4, 1, 0x00, 0x00, 0x00};
    assert(memcmp(cc, nop, 6) == 0);
    uint8_t cc2[6] = {0x0e, 4, 1, 0x42, 0x20, 0x00};
    assert(!swallowInjectedComplete(cc2, 6, kOpLeExtScanEnable, pending) && cc2[3] == 0x42);
    pending = 1;
    uint8_t other[6] = {0x0e, 4, 1, 0x28, 0x04, 0x00};
    assert(!swallowInjectedComplete(other, 6, kOpLeExtScanEnable, pending) && pending == 1);
    uint8_t rbs[14] = {0x0e, 0x0b, 1, 0x05, 0x10, 0x00, 0xfd, 0x03, 0x60, 0x08, 0x00, 0x08, 0x00};
    assert(scoBufferNote(rbs, 14) == (0x60u | 8u << 8));   // read before the clamp, as kern_start does
    assert(clampScoBufferSize(rbs, 14) && rbs[8] == 60 && !clampScoBufferSize(rbs, 14));
    assert(scoBufferNote(rbs, 12) == 0 && scoBufferNote(cc2, 6) == 0);
    rbs[5] = 0x01;
    assert(scoBufferNote(rbs, 14) == 0);   // failed Read Buffer Size
}

static void testSyncConnParams() {
    // Synchronous Connection Complete: status 0, handle 0x101, BD_ADDR, eSCO, Tx_Interval 12, WeSCO 2,
    // Rx/Tx length 60, air mode 3 (transparent).
    uint8_t e[19] = {0x2c, 17, 0x00, 0x01, 0x01, 1, 2, 3, 4, 5, 6, 0x02, 12, 2, 60, 0, 60, 0, 0x03};
    uint32_t iv = 0, pl = 0;
    assert(syncConnParams(e, 19, &iv, &pl) && iv == (12u | 2u << 8 | 3u << 16) && pl == (60u | 60u << 16));
    assert(!syncConnParams(e, 18, &iv, &pl));
    e[2] = 0x0d;
    assert(!syncConnParams(e, 19, &iv, &pl));   // failed setup
}

static void testReframer() {
    // Five 60-byte frames (sequence byte k+5, length byte 30), carried in HCI SCO packets of 96-byte payload.
    std::vector<uint8_t> frames;
    for (int k = 0; k < 8; ++k) {
        uint8_t f[60]; memset(f, 0xa0 + k, sizeof(f)); f[0] = uint8_t(5 + k); f[1] = 30;
        frames.insert(frames.end(), f, f + 60);
    }
    std::vector<uint8_t> stream;
    for (size_t off = 0; off < frames.size(); off += 96) {
        const size_t n = std::min<size_t>(96, frames.size() - off);
        stream.push_back(0x2a); stream.push_back(0x20); stream.push_back(uint8_t(n));
        stream.insert(stream.end(), frames.begin() + long(off), frames.begin() + long(off + n));
    }
    ScoReframer r {};
    r.handle = 0x02a;   // learned from Synchronous Connection Complete
    for (size_t off = 0; off < stream.size(); off += 9)   // Alt 1: 9 bytes per isochronous frame
        r.feed(stream.data() + off, uint32_t(std::min<size_t>(9, stream.size() - off)));
    r.reframe();
    assert(r.active && r.synced && r.outPkts == 8 && r.outLen == 8 * 63);
    uint8_t out[63];
    for (int k = 0; k < 8; ++k) {
        assert(r.take(out, 63) == 63);
        assert(out[0] == 0x2a && out[1] == 0x00 && out[2] == 60 && memcmp(out + 3, frames.data() + 60 * k, 60) == 0);
    }
    // 60-byte payloads (mSBC at the expected size) pass untouched: the re-framer stays inactive.
    ScoReframer p {};
    p.handle = 0x02a;
    uint8_t pkt[63] = {0x2a, 0x20, 60};
    p.feed(pkt, sizeof(pkt)); p.reframe();
    assert(!p.active && p.outLen == 0);

    // A slipped byte stream (a lost isochronous frame) with the link's handle known: the parser resyncs on the next
    // header that carries the handle, and every packet handed to bluetoothd carries it (d1 passed garbage handles).
    ScoReframer s {};
    s.handle = 0x02a;
    std::vector<uint8_t> slipped(stream.begin() + 40, stream.end());   // starts mid-payload
    for (size_t off = 0; off < slipped.size(); off += 9)
        s.feed(slipped.data() + off, uint32_t(std::min<size_t>(9, slipped.size() - off)));
    s.reframe();
    assert(s.outPkts >= 1);
    while (s.take(out, 63) == 63)
        assert(out[0] == 0x2a && (out[1] & 0x0f) == 0x00 && out[2] == 60);
    // Without a known handle (no link, or the link has ended) nothing is parsed or handed on (d1/d2 took payload
    // bytes as headers here), and a wrapped transfer is emptied rather than passed raw.
    ScoReframer u {};
    for (size_t off = 0; off < slipped.size(); off += 9)
        u.feed(slipped.data() + off, uint32_t(std::min<size_t>(9, slipped.size() - off)));
    u.reframe();
    assert(!u.active && u.rxLen == 0 && u.outLen == 0 && u.replacesData());
    // mSBC (H2 header 01 x8 every 60 bytes) never syncs as UWBS: the reason it must not reach the re-framer at all.
    ScoReframer m {};
    m.handle = 0x02a;
    std::vector<uint8_t> msbc;
    const uint8_t h2[4] = {0x08, 0x38, 0xc8, 0xf8};
    for (int k = 0; k < 8; ++k) {
        uint8_t f[60]; memset(f, 0x55, sizeof(f)); f[0] = 0x01; f[1] = h2[k & 3]; f[2] = 0xad;
        msbc.insert(msbc.end(), f, f + 60);
    }
    for (size_t off = 0; off < msbc.size(); off += 24) {
        uint8_t hdr[3] = {0x2a, 0x20, 24};
        m.feed(hdr, 3); m.feed(msbc.data() + off, 24);
    }
    m.reframe();
    assert(m.active && !m.synced && m.outPkts == 0);
}

// Hang-up (boot 2026-12-18 22:15, 0.9.14d2): bluetoothd logged 6x "Received SCO data for unknown handle 499 / 2047 /
// 2220 ..." between its HCI_Disconnect and Disconnection Complete. Replays the re-framer's side of that hang-up:
// the isochronous pipe is (re)opened after Synchronous Connection Complete, a partial frame is buffered when the
// link goes, and isochronous bytes keep arriving after Disconnection Complete. Every packet handed on must carry
// the learned handle, and after Disconnection Complete nothing at all may be handed on.
static void testHangup() {
    const uint16_t link = 0x101;
    std::vector<uint8_t> frames;
    for (int k = 0; k < 6; ++k) {
        uint8_t f[60]; memset(f, 0x30 + k, sizeof(f)); f[0] = uint8_t(130 + k); f[1] = 58;
        frames.insert(frames.end(), f, f + 60);
    }
    std::vector<uint8_t> stream;   // HCI SCO packets of 24-byte payload (UWBS at Alt 1), handle 0x101
    for (size_t off = 0; off < frames.size(); off += 24) {
        stream.push_back(uint8_t(link)); stream.push_back(uint8_t(link >> 8)); stream.push_back(24);
        stream.insert(stream.end(), frames.begin() + long(off), frames.begin() + long(off + 24));
    }
    ScoReframer r {};
    r.handle = link;                // Synchronous Connection Complete
    r.restart();                    // bm3_usb sets the ISOC alternate setting after it: the pipe opens again
    assert(r.handle == link);       // d2 reset() here cleared the handle, so its handle check never ran in a call
    const size_t cut = stream.size() - 40;   // the link goes mid-packet, part of a frame is buffered
    for (size_t off = 0; off < cut; off += 9)
        r.feed(stream.data() + off, uint32_t(std::min<size_t>(9, cut - off)));
    r.reframe();
    assert(r.active && r.synced && r.outPkts >= 3 && r.rxLen % 60 != 0);
    uint8_t out[63];
    unsigned good = 0;
    while (r.take(out, 63) == 63) {
        assert(uint16_t(out[0] | (out[1] & 0x0f) << 8) == link && out[2] == 60);
        ++good;
    }
    assert(good == r.outPkts);
    // Disconnection Complete for the SCO handle: the partial frame is dropped, the link's handle forgotten.
    r.reset();
    assert(r.handle == 0 && r.rxLen == 0 && r.outLen == 0 && r.replacesData());
    // Trailing isochronous data after it: the rest of the cut packet, a packet of the old link and bytes that look
    // like headers of other handles (0x1f3 = 499, 0x7ff = 2047, as logged).
    std::vector<uint8_t> tail(stream.begin() + long(cut), stream.end());
    const uint8_t junk[] = {0xf3, 0x01, 24, 0xff, 0x07, 24, 0x01, 0x01, 24};
    tail.insert(tail.end(), junk, junk + sizeof(junk));
    tail.insert(tail.end(), stream.begin(), stream.begin() + 54);
    for (size_t off = 0; off < tail.size(); off += 9)
        r.feed(tail.data() + off, uint32_t(std::min<size_t>(9, tail.size() - off)));
    r.reframe();
    assert(r.take(out, sizeof(out)) == 0 && r.outPkts == 0 && !r.active);
}

static void testBluetoothd(const char *path) {
    FILE *f = fopen(path, "rb");
    if (!f) { printf("skip bluetoothd scan (no %s)\n", path); return; }
    std::vector<uint8_t> b; uint8_t buf[65536]; size_t n;
    while ((n = fread(buf, 1, sizeof(buf), f)) > 0) b.insert(b.end(), buf, buf + n);
    fclose(f);
    unsigned gates = 0, bm3Pages = 0;
    for (size_t off = 0; off + 4096 <= b.size(); off += 4096) {
        unsigned bm3 = 0;
        gates += applyHfpPagePatches(b.data() + off, 4096, &bm3);
        bm3Pages += bm3;
    }
    printf("bluetoothd: %u codec gates, %u bm3 Alt sites\n", gates, bm3Pages);
    // UWBS gate + bm3 Alt site only; the WBS (mSBC) gate's bytes stay stock.
    const uint8_t wbs[16] {0x55,0x48,0x89,0xe5,0xe8,0x31,0xfd,0x01,0x00,0x8b,0x88,0x34,0x03,0x00,0x00,0x8d};
    unsigned wbsHits = 0;
    for (size_t off = 0; off + sizeof(wbs) <= b.size(); ++off)
        wbsHits += b[off] == 0x55 && memcmp(b.data() + off, wbs, sizeof(wbs)) == 0;
    printf("bluetoothd: WBS gate signature still present %u time(s)\n", wbsHits);
    assert(gates == 1 && bm3Pages == 1 && wbsHits == 1);
}

int main(int argc, char **argv) {
    testSwIrkVector();
    testSetupSync();
    testAnswers();
    testSyncConnParams();
    testReframer();
    testHangup();
    if (argc > 1) testBluetoothd(argv[1]);
    printf("btleadv_hfp: all passed\n");
    return 0;
}
