# BTLEAdvFixup 0.9.14d6: d5 + optional OUT re-pack (debug.btleadv_sco_outpack), one-call A/B (2026-12-20)

Built and staged only. Nothing installed: no OCBOOT or config.plist write, no sudo, no reboot.
Base: 0.9.14d5 (e7, staged; e7/README.md explains the IN fix and the evidence). Installed: 0.9.14d3 (6d5c5f5e...).
No new boot-args. Every change is in the `-btleadvhfpcodec` path.

## What d6 adds
- **The sysctl `debug.btleadv_sco_outpack`** (root-only write, registered only with `-btleadvhfpcodec`).
  - **Default 0** behaves exactly like d5: bm3_usb's OUT packets go out unchanged, 5 x 24 bytes per 15-frame transfer.
  - **1** re-packs every transparent-SCO OUT transfer as 2 HCI packets of 60 bytes. They fill 14 frames of 9 bytes; the
    15th frame is empty. The handle and flag bits are bm3_usb's own. The payload is the same 120 bytes in the same order,
    so the rate stays 120 B / 15 ms.
  - The kext never writes the caller's buffer. It sends a copy, restores the caller's frame request counts at completion,
    and then calls bm3_usb's completion as before.
  - A transfer that does not parse as whole packets of one handle, with a payload that is a multiple of 60, is sent
    unchanged and counted.
  - The value is read at every OUT submit, so it can be switched in the middle of a call.
- **Why** (from e7): the AirPods need every 60-byte eSCO payload to be one whole AAC-ELD frame. With 24-byte host
  packets, one controller drop (`DataBufferOverflow, linkType sco`, seen once per link about 110 ms in) shifts every later
  air payload by 24 bytes, so the call goes silent. With 60-byte packets, a drop loses exactly one frame.
- **Counters** (ioreg, published every 64 OUT transfers; the overflow ones at each event):
  - `BTLEAdvScoOutPktsSmall` / `BTLEAdvScoOutPkts60`: HCI packets as sent, by size (non-60 / 60).
  - `BTLEAdvScoOutPacked` / `BTLEAdvScoOutUnpackable`: transfers re-packed / left alone while outpack=1.
  - `BTLEAdvScoOutFramesLenOk` / `BTLEAdvScoOutFramesLenBad`: 60-byte chunks of each transfer whose byte 1 is a plausible
    AAC-ELD length (10..58). Mostly Ok means bm3_usb's transfers are frame-aligned, which the re-pack assumes.
  - `BTLEAdvScoOutXferErrs` (transfer status not success) and `BTLEAdvScoOutShort` (transfers with a short frame).
  - Kept from d4: `BTLEAdvScoOutXfers`, `BTLEAdvScoOutFrameErrs`, `BTLEAdvScoOutLastErr`.
  - `BTLEAdvScoBufOverflows`: HCI Data Buffer Overflow events with Link_Type SCO. At the last one, the kext also records
    `BTLEAdvScoOverflowAtOutXfers`, `BTLEAdvScoOverflowAtOutFrameErrs` and `BTLEAdvScoOverflowAtOutPack`.
    - OutFrameErrs rising together with the overflows means OUT frames were lost on the USB side.
    - OutFrameErrs unchanged means the controller's own buffer overran.
  - The eSCO link (from d4): `BTLEAdvScoLinkPktLen` = Rx_Packet_Length | Tx_Packet_Length << 16 (60/60 = 3932220) and
    `BTLEAdvScoLinkInterval`. The controller's real SCO buffer: `BTLEAdvHfpScoBufOrig` = length | count << 8.
- Patch: `btleadv-0.9.14d6-vs-0.9.14d5.patch` (4 files, +212/-16): BTLEAdvHfp.hpp `repackScoOut`; kern_start.cpp
  sysctl, OUT wrapper (`scoOutPrepare`, `ScoOutCompletion`), overflow event count; test; VERSION.

## Verification done (offline)
- **Build:** `cd ~/hackintosh/src/btleadv-enhanced && python3 -I tools/build_btleadv.py --out $PWD/d6a --tree $PWD/deps --target tahoe`,
  run twice. Byte-identical: binary sha256 **e2a834382c0c3de02595406174b775c35548938973797a35498ca8d042693e1f**.
  The same 8 warnings as the base. CFBundleVersion 0.9.14d6.
- **Reproducibility:** e7 has the gate (unmodified d4 rebuilt; differs only in Lilu's date string). A rebuild on another
  day differs only in that string.
- **Imports:** `nm -u` is identical to d4/d5. The copy buffer uses `IOBufferMemoryDescriptor::withBytes`, which is
  already imported. No mp_rendezvous or mp_cpus_call.
- **Byte search:** every new counter name and `btleadv_sco_outpack` x1, "0.9.14d6" x1, "0.9.14d5" x0.
- **Host tests:** `c++ -std=c++17 -I BTLEAdvFixup tests/btleadv_hfp.cpp -o t && ./t`. All pass, as do hci, irk, advlog,
  kcsymbol and verify.
  - New `testOutPack`, using bm3_usb's real 135-byte transfers:
    - 5 x 24 becomes 2 x 60, byte-exact, with the handle kept, frames 14 x 9 + 1 empty and framesLenOk 2;
    - mixed handles, a cut packet and a payload that is not a multiple of 60 are all left alone;
    - a controller byte-FIFO model, with one host packet dropped:
      - **24-byte packets:** at most 2 of 20 air payloads are whole frames;
      - **60-byte packets:** 19 of 20, so alignment holds.
  - The d5 tests (`testIsocStream` and the rest) still pass.
- **Not testable offline:** whether the controller accepts 60-byte SCO packets and an empty frame at Alt 1. Linux sends
  63-byte SCO packets and empty frames to Intel controllers at Alt 1. `BTLEAdvHfpScoBufClamped` = 60 shows the
  controller's own SCO length is above 60. Also unproven until the call: that the re-pack brings the audio back. That is
  what the A/B tests.

## Install (user; one change per boot)
1. Back up the installed d3 copies: `cp -R /Volumes/OCBOOT/EFI/OC/Kexts/BTLEAdvFixup.kext ~/hackintosh/backups/BTLEAdvFixup-0.9.14d3-OC.kext`,
   and the same for `EFI/OCXE`.
2. Copy `e8/BTLEAdvFixup.kext` into `EFI/OC/Kexts/` and `EFI/OCXE/Kexts/`. config.plist and boot-args are unchanged. Reboot.
3. After boot, `sysctl debug.btleadv_sco_outpack` should print 0, and ioreg should show `BTLEAdvFixup` with version 0.9.14d6.

## One-call A/B (AC power, AirPods as both input and output, Chrome/Meet or FaceTime with someone talking)
1. **Part A, outpack=0** (d5 behaviour). Start the call and listen for about 60 s. Note whether you hear the other side
   (yes / no / choppy). Then, without hanging up:
   ```
   ioreg -l -w0 | grep -oE '"BTLEAdv(Sco(Out|In)[A-Za-z0-9]+|ScoBufOverflows|ScoOverflowAt[A-Za-z]+|ScoLink[A-Za-z]+|HfpScoBufOrig|ScoHandle|ScoReframed(In|Out))" = [0-9]+' > ~/Desktop/btleadv-A.txt
   ```
2. **Part B, outpack=1, same call:**
   ```
   sudo sysctl debug.btleadv_sco_outpack=1
   ```
   Listen for about 60 s and note again whether you hear the other side. The switch happens mid-link, so expect one
   short glitch. Then run the same ioreg line into `~/Desktop/btleadv-B.txt`.
3. Optional: hang up and start a new call with outpack still 1, to test a clean link start. Listen and run ioreg into
   `btleadv-C.txt`.
4. After the call:
   ```
   log show --last 10m --predicate 'process=="bluetoothd"' | grep -E "DataBufferOverflow|unknown handle|ISOC interface for SCO|Releasing SCO" > ~/Desktop/btleadv-log.txt
   pmset -g batt | head -1 >> ~/Desktop/btleadv-log.txt
   ```
5. To go back: `sudo sysctl debug.btleadv_sco_outpack=0`. The setting resets to 0 at every boot.

### Reading the result
- **A silent, B audible:** the alignment theory is confirmed. Make 1 the default in d7 (no sysctl needed).
- **A silent, B silent:**
  - If ScoOutPacked grows and ScoOutUnpackable is 0, the controller or AirPods reject the 60-byte form, or the cause
    lies elsewhere. Report ScoOutFrameErrs, ScoOutXferErrs, ScoOutShort, ScoBufOverflows and HfpScoBufOrig.
  - If ScoOutUnpackable grows, bm3_usb's transfers have a different shape. Report ScoOutPktsSmall and ScoOutPkts60.
- **A audible:** the silence was not reproduced. Compare ScoBufOverflows between calls.
- `ScoOutFramesLenBad` far above `LenOk` means bm3_usb's transfers are not frame-aligned, and the re-pack would need an
  alignment search. Report it.
- Overflows with `ScoOverflowAtOutFrameErrs` rising show USB OUT frame loss (host side). Overflows with it flat show a
  controller buffer overrun.
- IN (what the other side hears of you): d5's counters, and 0 `unknown handle` lines expected.

## Rollback
- `sudo sysctl debug.btleadv_sco_outpack=0`: instant, back to d5 behaviour.
- Copy the step-1 backups (d3, sha256 6d5c5f5e678fe5bbb6c0d1f2df7342edf7055907a2198ace9861b2a4b5f0169f) back into
  EFI/OC/Kexts and EFI/OCXE/Kexts.
- Or remove `-btleadvhfpcodec`: the kext then behaves as 0.9.13 (stock CVSD).
- `sudo sysctl debug.btleadv_hfp_lock=1` refuses SCO setup.

## Files
- BTLEAdvFixup.kext (0.9.14d6)
- btleadv-0.9.14d6-vs-0.9.14d5.patch
- btleadv_hfp.cpp (host test)
- src-0.9.14d5-pre-edit/
- SHA256SUMS
