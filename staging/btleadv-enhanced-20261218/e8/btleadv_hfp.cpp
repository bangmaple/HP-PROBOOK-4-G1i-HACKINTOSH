// Host test for BTLEAdvHfp.hpp and BTLEAdvSwIrk.hpp (0.9.14d6).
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
    assert(r.synced && r.outPkts == 8 && r.outLen == 8 * 63);
    uint8_t out[63];
    for (int k = 0; k < 8; ++k) {
        assert(r.take(out, 63) == 63);
        assert(out[0] == 0x2a && out[1] == 0x00 && out[2] == 60 && memcmp(out + 3, frames.data() + 60 * k, 60) == 0);
    }
    // 0.9.14d5: length-60 packets are joined like the others (d4 dropped their payload and handed raw bytes on).
    ScoReframer p {};
    p.handle = 0x02a;
    for (int k = 0; k < 4; ++k) {
        uint8_t pkt[63] = {0x2a, 0x20, 60};
        memcpy(pkt + 3, frames.data() + 60 * k, 60);
        p.feed(pkt, sizeof(pkt));
    }
    p.reframe();
    assert(p.synced && p.outPkts == 4 && p.inPkts == 4);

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
    assert(u.rxLen == 0 && u.outLen == 0 && u.inPkts == 0);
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
    assert(m.inPkts == 20 && !m.synced && m.outPkts == 0);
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
    assert(r.synced && r.outPkts >= 3 && r.rxLen % 60 != 0);
    uint8_t out[63];
    unsigned good = 0;
    while (r.take(out, 63) == 63) {
        assert(uint16_t(out[0] | (out[1] & 0x0f) << 8) == link && out[2] == 60);
        ++good;
    }
    assert(good == r.outPkts);
    // Disconnection Complete for the SCO handle: the partial frame is dropped, the link's handle forgotten.
    r.reset();
    assert(r.handle == 0 && r.rxLen == 0 && r.outLen == 0);
    // Trailing isochronous data after it: the rest of the cut packet, a packet of the old link and bytes that look
    // like headers of other handles (0x1f3 = 499, 0x7ff = 2047, as logged).
    std::vector<uint8_t> tail(stream.begin() + long(cut), stream.end());
    const uint8_t junk[] = {0xf3, 0x01, 24, 0xff, 0x07, 24, 0x01, 0x01, 24};
    tail.insert(tail.end(), junk, junk + sizeof(junk));
    tail.insert(tail.end(), stream.begin(), stream.begin() + 54);
    for (size_t off = 0; off < tail.size(); off += 9)
        r.feed(tail.data() + off, uint32_t(std::min<size_t>(9, tail.size() - off)));
    r.reframe();
    assert(r.take(out, sizeof(out)) == 0 && r.outPkts == 0 && r.inPkts == 0);
}

// 0.9.14d5: the IN stream as bm3_usb's isochronous reads see it at Alt 1 (15 frames of 9 bytes per transfer), with
// the controller's 24-byte packets for link 0x201. Models the kernel completion: each frame's completeCount bytes
// are fed, a frame with an error status is a gap(), and only whole 63-byte packets are handed on per transfer.
struct IsoFrame { uint32_t request, complete; bool err; };
static std::vector<uint8_t> uwbsFrames(int count, uint8_t seq0) {
    std::vector<uint8_t> f;
    for (int k = 0; k < count; ++k) {
        // AAC-ELD payload looks random; a constant fill would fake the sequence/length pattern at offset 59.
        static uint32_t lcg = 12345;
        uint8_t x[60];
        for (auto &v : x) { lcg = lcg * 1103515245u + 12345u; v = uint8_t(lcg >> 16); }
        x[0] = uint8_t(seq0 + k); x[1] = uint8_t(20 + (k % 30));
        f.insert(f.end(), x, x + 60);
    }
    return f;
}
static std::vector<uint8_t> hciStream(const std::vector<uint8_t> &payload, uint16_t h, size_t len) {
    std::vector<uint8_t> s;
    for (size_t off = 0; off < payload.size(); off += len) {
        const size_t n = std::min(len, payload.size() - off);
        s.push_back(uint8_t(h)); s.push_back(uint8_t(h >> 8)); s.push_back(uint8_t(n));
        s.insert(s.end(), payload.begin() + long(off), payload.begin() + long(off + n));
    }
    return s;
}
// Runs one transfer; returns the bytes handed to bm3_usb (concatenated completeCounts).
static std::vector<uint8_t> transfer(ScoReframer &r, const uint8_t *data, const IsoFrame *fr, size_t nf) {
    uint32_t capacity = 0; size_t off = 0;
    for (size_t i = 0; i < nf; ++i) {
        capacity += fr[i].request;
        if (fr[i].err) r.gap(); else r.feed(data + off, fr[i].complete);
        off += fr[i].request;
    }
    r.reframe();
    uint32_t budget = r.wholeBytes(capacity);
    std::vector<uint8_t> out;
    for (size_t i = 0; i < nf; ++i) {
        uint8_t chunk[128];
        const uint32_t t = budget ? r.take(chunk, std::min(fr[i].request, budget)) : 0;
        budget -= t;
        out.insert(out.end(), chunk, chunk + t);
    }
    return out;
}
// bm3_usb's side (0x1000ecd9c): stream reassembly of 3-byte headers + length; counts packets per handle.
struct Bm3 { std::vector<uint8_t> part; unsigned good = 0, bad = 0; std::vector<uint8_t> payload;
    void push(const std::vector<uint8_t> &b, uint16_t link) {
        for (uint8_t x : b) {
            part.push_back(x);
            if (part.size() >= 3 && part.size() == size_t(3 + part[2])) {
                if (uint16_t(part[0] | (part[1] & 0x0f) << 8) == link && part[2] == 60) {
                    ++good; payload.insert(payload.end(), part.begin() + 3, part.end());
                } else ++bad;
                part.clear();
            }
        }
    }
    void transferFailed() { part.clear(); }
};
static void runStream(ScoReframer &r, Bm3 &b, const std::vector<uint8_t> &s, uint16_t link,
                      const std::vector<std::pair<size_t, IsoFrame>> &special = {}) {
    // 15 frames of 9 bytes per transfer; `special` overrides frame i (global index).
    size_t pos = 0, gi = 0;
    while (pos < s.size()) {
        IsoFrame fr[15]; std::vector<uint8_t> data(135, 0);
        size_t dpos = 0;
        for (int i = 0; i < 15; ++i, ++gi) {
            IsoFrame f {9, 9, false};
            for (auto &sp : special) if (sp.first == gi) f = sp.second;
            const size_t avail = s.size() > pos ? s.size() - pos : 0;
            if (f.complete > avail) f.complete = uint32_t(avail);
            memcpy(data.data() + dpos, s.data() + pos, f.complete);
            // An errored frame's bytes are lost on the bus: the stream still moves on by what the device sent.
            pos += f.err ? 9 : f.complete;
            dpos += 9;
            fr[i] = f;
        }
        b.push(transfer(r, data.data(), fr, 15), link);
    }
}
static void testIsocStream() {
    const uint16_t link = 0x201;
    const auto pay = uwbsFrames(40, 7);
    const auto s = hciStream(pay, link, 24);
    // Clean stream: every frame reaches bm3 with the handle, 0 bad packets, payload byte-exact.
    { ScoReframer r {}; r.handle = link; Bm3 b; runStream(r, b, s, link);
      r.reframe(); while (r.outLen) { uint8_t c[63]; std::vector<uint8_t> v(c, c + r.take(c, 63)); b.push(v, link); }
      assert(b.bad == 0 && b.good == 40 && b.payload == pay && r.stats.hdrSlips == 0 && r.stats.gaps == 0); }
    // Headers split across frames and transfers (9-byte frames cut every 27-byte packet at 0/9/18): covered above.
    // Short and empty frames (the controller had nothing yet): contiguous bytes, nothing lost.
    { std::vector<std::pair<size_t, IsoFrame>> sp {{3, {9, 0, false}}, {4, {9, 4, false}}, {17, {9, 1, false}}, {29, {9, 0, false}}};
      ScoReframer r {}; r.handle = link; Bm3 b; runStream(r, b, s, link, sp);
      r.reframe(); while (r.outLen) { uint8_t c[63]; std::vector<uint8_t> v(c, c + r.take(c, 63)); b.push(v, link); }
      assert(b.bad == 0 && b.good == 40 && b.payload == pay && r.stats.gaps == 0); }
    // Errored frames mid-packet and mid-header: partial packet and frame dropped, resync on the handle, never a
    // packet with another handle, and every frame handed on is one of the originals (no spliced frames).
    { std::vector<std::pair<size_t, IsoFrame>> sp {{20, {9, 0, true}}, {61, {9, 0, true}}, {62, {9, 0, true}}, {100, {9, 0, true}}};
      ScoReframer r {}; r.handle = link; Bm3 b; runStream(r, b, s, link, sp);
      assert(b.bad == 0 && b.good >= 20 && b.good < 40 && r.stats.gaps == 4 && r.stats.hdrSlips >= 1);
      for (size_t k = 0; k < b.payload.size(); k += 60) {
          bool found = false;
          for (size_t q = 0; q < pay.size(); q += 60) found |= memcmp(b.payload.data() + k, pay.data() + q, 60) == 0;
          assert(found);
      } }
    // Link start: wrapped transfers before Synchronous Connection Complete, then zero-filled frames (the 12-20
    // "unknown handle 0" burst), then the stream. d4 handed the zeros on raw; d5 hands on only its packets.
    { ScoReframer r {}; Bm3 b;
      std::vector<uint8_t> zeros(270, 0);
      runStream(r, b, zeros, link);                 // no handle yet: nothing parsed, nothing handed on
      assert(b.good == 0 && b.bad == 0 && r.inPkts == 0);
      r.handle = link; r.restart();
      std::vector<uint8_t> z2(135, 0); z2.insert(z2.end(), s.begin(), s.end());
      runStream(r, b, z2, link);
      assert(b.bad == 0 && b.good >= 35 && r.stats.hdrSlips == 1 && r.stats.droppedBytes >= 135); }
    // A failed transfer while a packet would straddle it: bm3 drops its partial, so packets must be whole per transfer.
    { ScoReframer r {}; r.handle = link;
      const auto s2 = hciStream(uwbsFrames(6, 1), link, 24);
      r.feed(s2.data(), uint32_t(s2.size())); r.reframe();
      assert(r.outLen == 6 * 63 && r.wholeBytes(135) == 126 && r.wholeBytes(62) == 0 && r.wholeBytes(1000) == 378); }
    // Handle change (new link 0x101 after Disconnection Complete): old-link bytes are not parsed, new ones carry 0x101.
    { ScoReframer r {}; r.handle = link; Bm3 b;
      const auto a = hciStream(uwbsFrames(6, 1), link, 24);
      r.feed(a.data(), 50); r.reset();             // link gone mid-stream
      r.handle = 0x101;
      std::vector<uint8_t> mixed(a.begin() + 50, a.end());
      const auto c = hciStream(uwbsFrames(10, 90), 0x101, 24);
      mixed.insert(mixed.end(), c.begin(), c.end());
      runStream(r, b, mixed, 0x101);
      r.reframe(); while (r.outLen) { uint8_t q[63]; std::vector<uint8_t> v(q, q + r.take(q, 63)); b.push(v, 0x101); }
      assert(b.bad == 0 && b.good == 10); }
}

// 0.9.14d6: OUT re-pack. bm3_usb's 15-frame transfer (5 x [handle, 24, payload]) becomes 2 x [handle, 60, frame],
// byte-exact and frame-aligned. Model of the controller as a byte FIFO cut into 60-byte air payloads: with 24-byte
// packets one dropped packet misaligns every later air payload; with 60-byte packets it loses one frame only.
static void testOutPack() {
    const uint16_t link = 0x201;
    const auto frames = uwbsFrames(20, 50);                 // bluetoothd's 60-byte AAC-ELD frames
    std::vector<std::vector<uint8_t>> xfers24, xfers60;
    for (size_t off = 0; off < frames.size(); off += 120) {  // bm3_usb: 120 payload bytes per transfer
        std::vector<uint8_t> pay(frames.begin() + long(off), frames.begin() + long(off + 120));
        auto x = hciStream(pay, link, 24);
        assert(x.size() == 135);
        uint8_t out[256]; ScoOutPack info {};
        const uint32_t n = repackScoOut(x.data(), uint32_t(x.size()), out, sizeof(out), info);
        assert(n == 126 && info.pktsIn == 5 && info.smallIn == 5 && info.payload == 120 && info.framesLenOk == 2);
        assert(out[0] == 0x01 && out[1] == 0x02 && out[2] == 60 && out[63] == 0x01 && out[64] == 0x02 && out[65] == 60);
        assert(memcmp(out + 3, pay.data(), 60) == 0 && memcmp(out + 66, pay.data() + 60, 60) == 0);
        // Frame layout: 14 frames of 9 bytes carry 126, the 15th is empty.
        uint32_t left = n, frames9 = 0, empty = 0;
        for (int i = 0; i < 15; ++i) { const uint32_t f = std::min(9u, left); left -= f; frames9 += f == 9; empty += f == 0; }
        assert(frames9 == 14 && empty == 1 && left == 0);
        xfers24.push_back(x); xfers60.emplace_back(out, out + n);
    }
    // Unpackable input is left alone: mixed handles, a cut packet, payload not a multiple of 60.
    { ScoOutPack info {}; uint8_t out[256];
      auto x = xfers24[0]; x[27] = 0x05; assert(repackScoOut(x.data(), uint32_t(x.size()), out, sizeof(out), info) == 0);
      x = xfers24[0]; assert(repackScoOut(x.data(), 130, out, sizeof(out), info) == 0);
      std::vector<uint8_t> p(frames.begin(), frames.begin() + 48); auto y = hciStream(p, link, 24);
      assert(repackScoOut(y.data(), uint32_t(y.size()), out, sizeof(out), info) == 0 && info.payload == 48); }
    // Controller FIFO model: drop HCI packet #k (an overflow), cut the rest into 60-byte air payloads, count air
    // payloads that equal a whole original frame.
    auto air = [&](const std::vector<std::vector<uint8_t>> &xs, size_t dropPkt) {
        std::vector<uint8_t> fifo; size_t pkt = 0;
        for (auto &x : xs) for (size_t pos = 0; pos < x.size(); ) {
            const size_t len = x[pos + 2];
            if (pkt++ != dropPkt) fifo.insert(fifo.end(), x.begin() + long(pos + 3), x.begin() + long(pos + 3 + len));
            pos += 3 + len;
        }
        unsigned whole = 0;
        for (size_t a = 0; a + 60 <= fifo.size(); a += 60)
            for (size_t q = 0; q < frames.size(); q += 60) if (memcmp(fifo.data() + a, frames.data() + q, 60) == 0) { ++whole; break; }
        return whole;
    };
    assert(air(xfers24, ~size_t(0)) == 20 && air(xfers60, ~size_t(0)) == 20);
    assert(air(xfers24, 3) <= 2);     // 24-byte drop at packet 3: only the frame before it survives; later all misaligned
    assert(air(xfers60, 3) == 19);    // 60-byte drop: exactly one frame lost, alignment kept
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
    testIsocStream();
    testOutPack();
    if (argc > 1) testBluetoothd(argv[1]);
    printf("btleadv_hfp: all passed\n");
    return 0;
}
