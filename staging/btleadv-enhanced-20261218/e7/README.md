# BTLEAdvFixup 0.9.14d5: SCO IN re-framer, header-driven, whole packets only (2026-12-20)

Built and staged only. Nothing installed: no OCBOOT or config.plist write, no sudo, no reboot.
Base: 0.9.14d4 (e6, staged, = d3 + read-only ioreg counters). Installed in OC and OCXE: 0.9.14d3 (sha256 6d5c5f5e...).
Every change is in the `-btleadvhfpcodec` path. No new boot-args.

## Read this first: which direction the user cannot hear
- **IN** (controller to Mac, isochronous IN pipe, the re-framer) carries the **AirPods microphone**. That is what the
  other people in the call hear. coreaudiod calls it "HFP uplink" ("uplink jitter lending").
- **OUT** (Mac to controller, bm3_usb's isochronous writer) carries **the other people's voices to the AirPods**.
  The user's complaint ("can't hear other people") is the OUT direction.
- The "unknown handle" lines come from the IN direction. They do **not** explain silent AirPods output.
  d5 fixes the IN defects that are proven. The OUT silence has its own likely cause, described below. It is not fixed
  here, because it is not yet measured.

## Evidence (boot of 12-20, d3 installed, AC power, Chrome call 04:23)
Unified log, per SCO link (ISOC open to close):

| Link | Handle | Length | `unknown handle` lines | When | DataBufferOverflow (OUT) | coreaudiod uplink jitter lending (IN) | `Clearing UL voice data` |
|---|---|---|---|---|---|---|---|
| 04:23:11.339-24.440 | 0x0101 | 13.1 s | 26, all handle 0 | +16 ms and +61 ms only | 1, at +129 ms | 473 | 0 |
| 04:23:28.366-36.054 | 0x0201 | 7.7 s | **0** | - | 1, at +111 ms | 357 | 10 |
| 04:23:36.514-48.150 | 0x0201 | 11.6 s | 21 (11 of handle 0, then 3566, 8, 3858, 3508, 2159, 3284, 466, 3405, 2479, 60) | +16 ms to +286 ms only | 1, at +109 ms | 447 | 16 |

- **The re-framer does resync.** No `unknown handle` line appears after the first 0.3 s of any link, and link 2 had none.
  The premise that IN framing "never resyncs" does not hold.
- **Valid IN frames reached bluetoothd.** It logged sequence and length bytes from the re-framed packets
  (`seq 231 ... length in payload 58`, `seq 233`). coreaudiod decoded the uplink, with jitter-buffer lending (frames missing).
- **IN yield is about 63%.** ioreg after the call: ScoReframedIn 3329 packets of 24 bytes (link 3; counters reset per link)
  should give 1331 frames of 60 bytes. Only 840 came out. The other frames were lost to sync searches.
- **One DataBufferOverflow (linkType sco) per link, always 109-129 ms after the ISOC pipe opens.** This is the controller
  dropping host OUT data. On 12-18 22:27 (d2, AC, the call worked) the count was 0.

## Root cause (IN, proven from source + bluetoothd disassembly + log timing)
1. **The controller's raw bytes were handed to bluetoothd at every link start.**
   - d3/d4 `replacesData()` was `active || !handle`. `active` was set only after the first packet whose length is not 60.
     Until then, wrapped transfers went to bm3_usb **unchanged**.
   - At link start the controller first sends zero bytes. bm3_usb's reassembler (`0x1000ecd9c`, called from the read
     callback `0x1000ecbb2` with the per-frame actual count) reads `00 00 00` as a header: "unknown handle 0" x10.
   - Then the first real packets arrive, cut at transfer edges, so payload bytes are read as headers (3566, 8, ...).
   - Once `active`, every packet handed on is built by the re-framer with the learned handle. So the errors stop.
     That matches the 16-286 ms window exactly.
2. **Length-60 packets were dropped.** d4 skipped their payload, a leftover from the mSBC path, which is not used since d2.
3. **Lost isochronous frames were joined over.** An IN frame with an error status was skipped, but the parser carried on.
   The rest of the cut packet was taken as payload, so a spliced 60-byte frame could be emitted.
4. **Packets could straddle two transfers.** bm3_usb frees its partial packet when a transfer completes with an error
   (`0x1000ecc8c`). The next transfer would then start mid-packet, and bluetoothd would read payload bytes as a header.

bm3_usb read layout, from disassembly: 4 outstanding reads, 15 frames of `mps` bytes each (9 at Alt 1, 135 bytes).
It handles each frame's `completeCount` as a stream, and ignores per-frame status.

## Fix (patch: btleadv-0.9.14d5-vs-0.9.14d4.patch, 4 files, +265/-61)
- `ScoReframer` (BTLEAdvHfp.hpp):
  - Header-driven, h4_recv style. A 3-byte header must carry the link's handle and a non-zero length, then exactly that
    many payload bytes follow. On a mismatch, the search moves on by one byte (counted once per slip).
  - Every packet length is joined, 60 included.
  - New `gap()`: drops the partial HCI packet and the partial 60-byte frame. Both the header search and the frame sync
    then start again. Nothing spliced is emitted.
  - New `wholeBytes(capacity)`: only whole 63-byte packets are put into a transfer.
  - Diagnostics in `stats`. They survive reset and restart.
  - `replacesData()` and `active` are removed.
- `scoIsocReadDone` (kern_start.cpp):
  - Every wrapped IN transfer carries only re-framed packets. It carries nothing before the link's handle is known.
  - A frame with an error status means `gap()`. Short or empty frames (success or underrun) feed their bytes; they are normal.
  - A transfer that failed as a whole is also a `gap()`. Its data is still passed unchanged, and bm3_usb ignores it.
  - Output per transfer is capped at the whole packets that fit (135 bytes gives 2 packets, the 120 B / 15 ms rate).
- New ioreg counters, published with ScoReframedIn every 256 packets:
  - `BTLEAdvScoInFramesOk`: frames received in full.
  - `BTLEAdvScoInFramesShort`: short or empty frames.
  - `BTLEAdvScoInHdrSlips`: header searches.
  - `BTLEAdvScoInGaps`: lost frames or transfers.
  - `BTLEAdvScoInSyncLosses`: 60-byte frame sync losses.
  - `BTLEAdvScoInDroppedBytes`: bytes skipped.
- d4's counters are kept: ScoInFrameErrs, ScoOutXfers, ScoOutFrameErrs, ScoOutLastErr, HfpScoBufOrig, ScoLinkInterval,
  ScoLinkPktLen. These are the ones that decide the OUT question.
- VERSION 0.9.14d5.

## OUT (what the user hears): likely cause, not fixed in d5
- Each link shows exactly one DataBufferOverflow, about 110 ms after start, and then none.
- bm3_usb sends the AAC-ELD byte stream to the controller as 24-byte HCI packets (e6). The AirPods need each 60-byte eSCO
  payload to be one whole AAC-ELD frame (sequence byte, length byte, data). The IN side shows the controller treats
  transparent SCO as a byte stream: 24-byte packets carry the 60-byte air frames.
- **Inference:** one dropped 24-byte host packet shifts every later air payload by 24 bytes (24 is not a multiple of 60).
  From then on, every frame the AirPods get straddles two air packets, so they play nothing for the rest of the link.
  - This fits the symptom: silent for the whole call, 1 overflow per link, AC power.
  - It also fits the history: 0 overflows on 12-18 22:27, when audio worked. On battery (12-19), 74 overflows came
    with "choppy" audio, because alignment returns only when the drops add up to a multiple of 60 bytes.
- **What proves or refutes it** (d5 has the counters):
  - `BTLEAdvScoOutFrameErrs` at the overflow tells lost USB OUT frames (host side) from a controller FIFO overrun
    (ScoOutFrameErrs 0).
  - `BTLEAdvHfpScoBufOrig` gives the controller's real SCO buffer.
- **Candidate root fix, if confirmed:** re-pack OUT data in the kext's existing OUT wrapper. Use 2 HCI packets of 60 bytes
  per 15-frame transfer (7 + 7 frames, 1 empty), in place of 5 of 24. This is the same 120 B / 15 ms. Linux sends 63-byte
  SCO packets on Alt 1 to Intel controllers.
  - The controller's buffer is above 60 (`BTLEAdvHfpScoBufClamped` = 60 means the real value was clamped down).
  - A dropped packet would then lose one whole frame, and alignment would hold.
  - Not built: it changes TX timing, and needs the measurement first.

## Verification done (offline)
- **Reproducibility gate:** the unmodified d4 tree rebuilt to ced5c941... The only differences from e6's d1d55460... are
  Lilu's build-date string (`REL-091-2026-12-20` vs `-19`) and the file path; `otool -tV` shows no code difference.
  (d4's own gate was against d3 6d5c5f5e, see e6.)
- **Build:** `cd ~/hackintosh/src/btleadv-enhanced && python3 -I tools/build_btleadv.py --out $PWD/d5a --tree $PWD/deps --target tahoe`,
  run twice (d5a, d5b). The outputs are byte-identical, with the same 8 warnings as the base.
  - Binary sha256 **a8305eb1cf8b1e10af4cab5d8ed750145faf5a39cf6c0c7d4d8d797a730e9897**.
  - A rebuild on another day differs only in the date string.
- **Version:** CFBundleVersion 0.9.14d5. `kmutil print-diagnostics -p` reports only ownership, the code signature and the
  Lilu dependency, which is normal for OC-injected kexts.
- **Imports:** `nm -u` is identical to d4. No mp_rendezvous or mp_cpus_call.
- **Byte search:** each new counter name x1, "0.9.14d5" x1, "0.9.14d4" x0.
- **Host tests:** `c++ -std=c++17 -I BTLEAdvFixup tests/btleadv_hfp.cpp -o t && ./t`. All pass. hci, irk, advlog,
  kcsymbol and verify pass too.
  - New `testIsocStream` models the kernel completion plus bm3_usb's stream reassembler over 15 x 9-byte transfers, with
    24-byte packets on link 0x201:
    - clean stream: 40/40 frames byte-exact, 0 bad headers;
    - short and empty frames: lossless;
    - errored frames mid-packet and mid-header: 4 gaps, 0 bad headers, no spliced frames;
    - link start with zero bytes before and after Synchronous Connection Complete: 0 bad headers, the case that d4 got
      wrong at 04:23;
    - whole-packet budget per transfer;
    - handle change across Disconnection Complete.
  - The existing tests are updated for the removed `active`, and length-60 packets are now joined.
- Pre-existing, unrelated: `./t /usr/sbin/bluetoothd` (the optional page-pattern scan) reports 0 gates on this 26.7.3
  binary, with d4's unmodified test as well. The live ioreg shows HfpCodecPages 1 and HfpBm3AltPatched 2, so the
  runtime patch applies. The file scan's page split is out of date. Not changed here.

## Expected vs proven
- Proven (log + source + disassembly):
  - the cause of the `unknown handle` lines (raw passthrough before `active`);
  - that the parser resyncs;
  - bm3_usb's read and reassembly behaviour.
- Expected with d5: 0 `unknown handle` lines in a call, by construction, because every byte handed on comes from whole
  packets that carry the handle. A higher IN yield is expected too: fewer lost or spliced frames, so less "uplink jitter
  lending", which means the other side hears the user better.
- **Not expected from d5: AirPods output during calls.** That is the OUT direction (above). d5's OUT counters are
  needed to fix it.

## Install (user; one change per boot)
1. Back up the installed d3 copies:
   `cp -R /Volumes/OCBOOT/EFI/OC/Kexts/BTLEAdvFixup.kext ~/hackintosh/backups/BTLEAdvFixup-0.9.14d3-OC.kext`,
   and the same for `EFI/OCXE`.
2. Copy `e7/BTLEAdvFixup.kext` into `EFI/OC/Kexts/` and `EFI/OCXE/Kexts/`. config.plist and boot-args are unchanged. Reboot.

## Verify (during a 2-minute AirPods call, Chrome/Meet or FaceTime, AC power)
```
log show --last 3m --predicate 'process=="bluetoothd"' | grep -c "unknown handle"                       # expect 0
log show --last 3m --predicate 'process=="bluetoothd"' | grep -c DataBufferOverflow                     # OUT question
log show --last 3m --predicate 'process=="coreaudiod"' | grep -c "uplink jitter lending"                # lower than d3 (~35/s)
ioreg -l -w0 | grep -oE '"BTLEAdv(Sco(In|Out)[A-Za-z]+|ScoReframed(In|Out)|ScoHandle|HfpScoBufOrig|ScoLink[A-Za-z]+)" = [0-9]+'
```
- IN is healthy when ScoReframedOut / ScoReframedIn is about 0.4, ScoInGaps is small, and ScoInHdrSlips is about 1 per link.
- For OUT, report DataBufferOverflow, ScoOutFrameErrs, ScoOutLastErr, HfpScoBufOrig, ScoLinkInterval and ScoLinkPktLen.
  Also say whether the other party could be heard at all.

## Rollback
- Copy the step-1 backups (d3, sha256 6d5c5f5e678fe5bbb6c0d1f2df7342edf7055907a2198ace9861b2a4b5f0169f) back into
  EFI/OC/Kexts and EFI/OCXE/Kexts.
- Or remove `-btleadvhfpcodec`: the kext then behaves as 0.9.13 (stock CVSD, no re-framer).
- During a bad call, no reboot: `sudo sysctl debug.btleadv_hfp_lock=1`.

## Files
- BTLEAdvFixup.kext (0.9.14d5)
- btleadv-0.9.14d5-vs-0.9.14d4.patch
- btleadv_hfp.cpp (host test)
- src-0.9.14d4-pre-edit/
- SHA256SUMS
