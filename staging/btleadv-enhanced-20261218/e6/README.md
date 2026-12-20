# BTLEAdvFixup 0.9.14d4: choppy AirPods HFP (AAC-ELD) investigation, diagnostics build (2026-12-19)

Built and staged only. Nothing installed: no OCBOOT or config.plist write, no sudo, no reboot.
Base: 0.9.14d3 (e5, sha256 6d5c5f5e, installed for the next boot). d4 = d3 plus read-only ioreg counters.
d4 changes no data, command or timing. Without `-btleadvhfpcodec` it behaves like d3, d2 and 0.9.13.

## Verdict
- **The choppy AirPods audio is not caused by the kext.** The cause is host CPU starvation on battery.
  - coreaudiod's hosted DSP (the call's voice processing) needs about 19 ms per 12.5 ms IO cycle on battery, so IO cycles are missed.
  - bluetoothd's AAC-ELD sender then runs dry ("ControllerExhausted") and the uplink starves.
  - The same call path on AC power showed none of this.
- **No kext defect was found behind `DataBufferOverflow, linkType sco`.**
  - Our SCO buffer clamp and the 2-EV3 setup do not control the transmit (TX) rate. bm3_usb's isochronous writer does,
    and it cannot send faster than the air drains.
  - The overflows appear only in the battery sessions, and they grow with the coreaudiod overload rate.
  - The exact controller-side mechanism is not proven. d4 adds the counters that decide it on the next call.
- **SCO stayed open after the input switch because Chrome kept it open.** Chrome's helper kept its IO running on the
  AirPods hands-free input. Neither the scan pause nor the kext held it.

## Evidence (boot 2026-12-18 22:15:28, kext 0.9.14d2)

| Call | Power | Hosted DSP overloads | bluetoothd ControllerExhausted | DataBufferOverflow |
|---|---|---|---|---|
| 22:27:29-22:27:58 (AAC-ELD, Chrome) | AC (pmset log) | 0 | 0 | 0 |
| 01:40:57-01:46:20 (AAC-ELD, Chrome) | battery (woke 01:27:59 "Using BATT"; AC again at 01:45:46) | 377 (about 80/min) | 32 in 01:42:47-01:43:50 (one every 3.6 s) | 74: 2, 2, 5, 13, 13, 37 (01:45), 2 per minute |
| 12-18 20:25 (d1, AAC-ELD) | battery | 88 in 1.5 min | n/a | 1 |

- coreaudiod: `[hal_dsp][overload] Hosted DSP processing overloaded the IO cycle (Budgeted Time: 12541667) (Processing Time: 20183205)`.
  Over the 316 overloads in 01:40:57-01:44:59, processing time averaged **19.2 ms** (max 22.8 ms) against a **12.5 ms** budget
  (io_buffer_size 240, cause HostedDSPOverload).
- BTAudio: `Shared memory size (303 bytes available) has less than requested buffer length (720), deferring write`,
  `Input Decode: Requested 1920 bytes, but only read 0 bytes`, `HFP uplink jitter starving`. Both directions starve.
- At 01:45, after the input was switched to the built-in mic (VoodooHDA), coreaudiod logged 4,790 overloads/min and
  6,474 `HALS_IOANEngine::EndWriting: got an error from the kernel trap` from the VoodooHDA engine.
  That is a separate audio-driver problem, and it made the AirPods output worse.
- The pattern points at the battery CPU policy (HWPFix 1.2.2 `hphwp_pebias` E-core EPP floor / EPB on battery) or at CPU
  state after the 3 h sleep. Not checked here: it is another agent's area, and debug.arlhwp must not be read.

## Answers to the questions asked

### 1. Controller SCO buffer, our clamp, Alt 1 timing, flow control
- **Reported buffer:** bluetoothd logs `ReadScoBuffer size:60, count:6, codec:AAC-ELD`.
  - 60 is our clamp. `BTLEAdvHfpScoBufClamped` = 60 means the controller's own length was above 60.
  - The real length was not recorded by d2/d3. d4 publishes it as `BTLEAdvHfpScoBufOrig` (length | count << 8).
  - The count, 6, is the controller's own value (the kext does not change it).
- **The clamp does not affect TX** (disassembly of bluetoothd 26.7.3 x86_64):
  - bluetoothd uses the length only as the AAC-ELD frame size: `Creating HF SendThread: HCI 60 length`.
  - bm3_usb removes bluetoothd's HCI headers into its own 0xF00-byte payload ring. The isochronous writer (0x1000e9544) needs
    15*(mps-1) bytes, then builds **five HCI SCO packets of 3*(mps-1) payload bytes**, each spanning exactly 3 USB frames.
  - At Alt 1 (mps 9) that is 5 x 24-byte packets, 135 bytes in 15 frames, carrying **120 payload bytes per 15 ms = 8000 B/s**.
    That is exactly AAC-ELD's 60 B every 7.5 ms, paced by the USB frame clock.
  - The same formula gives stock CVSD Alt 2 = 16000 B/s and Alt 4 = 32000 B/s (mSBC PCM, see e4).
  - Up to 4 requests (60 ms) are in flight.
  - The completion (0x1000ecff3) resubmits only if 120 bytes are queued. A miss lowers the in-flight depth for good. At 0
    ("nbrOfOutstandingIsochWrites < 1 -- need to restart"), the next write restarts with 4 requests.
  - So the host never delivers more than 8000 B/s to the controller, however bursty bluetoothd is.
  - The controller's RX framing agrees: ScoReframedIn/Out = 107009/42789 = 2.5, so it sends 24-byte packets as well.
- **bluetoothd's sender** (HFPSendThreadHostCodec, 0x1003389a8 tick, 0x100338cf2 state machine):
  - Each 7.5 ms tick, its model of the controller loses 60 bytes (`fAudioBytesOutstanding`, `Draining controller voice`).
  - For codec 0x100 (AAC-ELD) it sends every queued frame, and nothing caps this at `numScoBuffers` (the only bound is
    MAX_VOICE_SIZE_IN_BYTES 0x240 = 576 B).
  - "ControllerExhausted" with "SendState Filling, 0, 0" means: the model reached 0 and no encoded frame was queued.
    That is a TX underrun caused by the audio source, not by the controller.
  - "OTA interval 0 us, bt clk 0x0": bluetoothd gets no air-clock information, so it paces by host timer (7500 us).
- **SCO flow control:** bm3_usb never uses SCO credits, so enabling Write_Synchronous_Flow_Control_Enable could not pace it.
  It would only add Number Of Completed Packets events for the SCO handle. Rejected.
- **Linux, from source memory (not re-fetched):**
  - btusb picks the transparent-air alt as 6 if the interface has it, else 3 (with BTUSB_USE_ALT3_FOR_WBS and sco_mtu >= 72),
    else 1. Intel 8087:0033 has no Alt 6 and no Alt3 flag, so **Linux uses Alt 1 too**. Our bm3 Alt 4 -> 1 patch matches it.
  - `__fill_isoc_descriptor` splits each SCO skb into mps-sized frames. The alt-6 7/8-frame interleave
    (BTUSB_ALT6_CONTINUOUS_TX) does not apply here.
  - hci_sched_sco does not consume SCO credits: no SCO flow control.
  - Linux userspace (PipeWire) paces TX by received packets, i.e. by the air clock. bm3 paces by the USB frame clock. The
    clock drift (tens of ppm) is about one 24-byte packet per minute, far from 74 overflows in 5 minutes.
- **eSCO parameters:** bluetoothd does not log Synchronous Connection Complete. d4 publishes them
  (`BTLEAdvScoLinkInterval`, `BTLEAdvScoLinkPktLen`).

### 2. DataBufferOverflow: what is known
- Proven:
  - bluetoothd's AAC-ELD bursts cannot reach the controller faster than 8000 B/s (bm3 paces by USB frames).
  - Our clamp does not touch the TX path.
  - The overflows occur only on battery, together with the coreaudiod overloads.
  - They often come in pairs 3 ms apart (01:42:34.663/.666, 01:43:56.490/.493, 01:44:13.545/.548 ...). 3 ms is one
    27-byte packet at 9 B/ms, so the controller is dropping consecutive host packets.
- Two candidate mechanisms remain. d4 tells them apart:
  - (a) **Lost OUT frames.** A missed isochronous OUT frame cuts one of bm3's 3-frame HCI packets, the controller loses
    framing, and it reports overflow. Likely under starvation or deep package C-states on battery.
    d4 counts this: `BTLEAdvScoOutFrameErrs` / `BTLEAdvScoOutLastErr`.
  - (b) **The controller misses air drains** (coex, scheduling). Six 24-byte buffers hold only 18 ms, so one missed
    7.5 ms interval overflows them. In that case OUT frame errors stay 0 while the overflows continue.
- No behaviour change is made without this measurement (memory: root-cause-not-guards).
  - If (a) holds: the fix is in bm3's frame scheduling or in host power (LTR / C-states), in the kext or elsewhere.
  - If (b) holds: the only lever is bigger HCI packets. That means patching bm3's writer to send 60-byte packets
    (7 frames + 1 empty frame per 15 ms), so the 6 buffers hold 45 ms.

### 3. Why SCO stayed open after the input changed to the built-in mic (read-only)
- 01:45:16.549: Chrome.helper (PID 1599, clientID 482) stopped its **output** IO. coreaudiod then logged
  `StopIO on profile tsco, activeIO:2` and `Status : IO = YES eSCO Running = YES ... Not disconnecting eSCO`.
- 01:46:17.670: Chrome.helper clientID 491 stopped its IO on `BTAudioInputShimDevice ... 14:28:..-tsco`, the AirPods
  hands-free input.
- 2 s later (`Delayed Transport Disconnect: Disconnect Timer Fired`) the eSCO link was torn down: 01:46:19.67,
  `Disconnecting SCO`.
- So Chrome's existing getUserMedia/WebRTC stream kept the AirPods HFP input open after the system input changed. Chrome
  does not move a live stream to the new default device until the call or page restarts its capture.
- Not the scan pause: it only reacts to SCO setup and disconnect. ioreg ScoScanPauses 2 = Resumes 2.
- Side notes:
  - The same hang-up logged 13 `SCO data for unknown handle` (01:46:19.88-20.00): the d2 defect that d3/d4 fix.
  - bluetoothd restarted at 01:28 after the wake (pid 163 -> 4601). Its cause was not checked.

## What d4 changes (patch: btleadv-0.9.14d4-vs-0.9.14d3.patch, +117/-5)
All changes are in `-btleadvhfpcodec` paths, and all only publish ioreg properties:
- `BTLEAdvHfpScoBufOrig`: the controller's Read Buffer Size SCO length | count << 8, read before the clamp
  (`BTLEAdv::scoBufferNote`).
- `BTLEAdvScoLinkInterval` = Tx_Interval (slots) | Retransmission_Window << 8 | Air_Mode << 16, and
  `BTLEAdvScoLinkPktLen` = Rx_Packet_Length | Tx_Packet_Length << 16, from a successful Synchronous Connection Complete
  (`BTLEAdv::syncConnParams`; the BD_ADDR is skipped).
- `BTLEAdvScoInFrameErrs` / `BTLEAdvScoInLastErr`: isochronous IN frames whose status is not success or underrun. Counted in
  the existing IN completion before the re-framer rewrites the frame statuses.
- `BTLEAdvScoOutXfers`, `BTLEAdvScoOutFrameErrs`, `BTLEAdvScoOutLastErr`: the transparent-SCO OUT transfers now get a counting
  completion (`scoIsocWriteDone`) built the same way as the IN wrapper. Data, frame number (0, as before) and the caller's
  completion are unchanged. A refused submit frees the wrapper.
- Published at the first error, and on the existing cadence: every 256 re-framed IN packets, every 64 OUT transfers.

## Verification done (offline)
- **Reproducibility gate:** the unmodified d3 tree rebuilt to 0b82b2ce... (gate-d3). It differs from the staged
  6d5c5f5e... only in Lilu's embedded build date: strings `REL-091-2026-12-18` vs `-19`, 17 bytes, `otool -tV` diff 0 lines.
- **Build:** `cd ~/hackintosh/src/btleadv-enhanced && python3 -I tools/build_btleadv.py --out $PWD/d4a --tree $PWD/deps --target tahoe`,
  run twice (d4a, d4b). The outputs are identical, with the same 8 warnings as the base.
  - Binary sha256 **d1d55460e089e2c876f4438655e130b0ae3317e42f872846a7b69346003caca0**.
  - Info.plist sha256 3cbe3ba4...
  - A rebuild on another day differs only in the date string.
- **Version:** CFBundleVersion 0.9.14d4. `kmutil print-diagnostics -p` reports only ownership 501:20, a bad code signature
  and the Lilu dependency, which is normal for OC-injected kexts. No property errors.
- **Imports:** `nm -u` is identical to d3. No `mp_rendezvous`/`mp_cpus_call` in the source or the imports.
- **Byte search:**
  - BTLEAdvScoOutFrameErrs, BTLEAdvScoInFrameErrs, BTLEAdvHfpScoBufOrig, BTLEAdvScoLinkPktLen, BTLEAdvScoLinkInterval: x1 each.
  - "0.9.14d4" x1, "0.9.14d3" x0.
- **Host tests:** `c++ -std=c++17 -I BTLEAdvFixup tests/btleadv_hfp.cpp -o t && ./t`.
  - New `testSyncConnParams`, and scoBufferNote asserts in testAnswers (read before the clamp, failed or short events give 0).
  - All pass, as do btleadv_hci, irk, advlog, kcsymbol and verify.
- The OUT and IN frame counters are USB hooks and cannot be tested on the host. They follow the existing IN wrapper pattern.

## Proven vs speculative
- Proven:
  - The correlation of choppiness and overflows with battery, and the DSP timing (19.2 ms vs a 12.5 ms budget).
  - bm3's 24-byte, USB-paced TX framing; bluetoothd's uncapped AAC-ELD send; Chrome holding SCO open (all from
    disassembly and logs).
- Strong inference: the hosted-DSP overloads cause the TX underruns ("ControllerExhausted") and the uplink starvation.
  Both are timed to the overloads.
- Speculative:
  - Which mechanism, (a) or (b), drives DataBufferOverflow.
  - Whether HWPFix pebias, rather than the post-sleep CPU state, slows the DSP. Not checked.

## Install (user; one change per boot)
d3 (6d5c5f5e) is already installed for the next boot. Keep that step, then:
1. **Test with no install** (on AC now, then on battery): a 5-minute AirPods call each time (Chrome/Meet or FaceTime audio).
2. To get the d4 counters on a later boot:
   - Back up the copies in place: `cp -R /Volumes/OCBOOT/EFI/OC/Kexts/BTLEAdvFixup.kext ~/hackintosh/backups/BTLEAdvFixup-0.9.14d3-OC.kext`,
     and the same for EFI/OCXE.
   - Copy e6/BTLEAdvFixup.kext into EFI/OC/Kexts and EFI/OCXE/Kexts.
   - Boot-args are unchanged (`-btleadvhfpcodec` stays). Reboot.

## Verification (target: 0 DataBufferOverflow over a 5-minute AirPods call, smooth audio)
During or right after the call:
```
log show --last 6m --predicate 'process=="bluetoothd"' | grep -c DataBufferOverflow           # 0
log show --last 6m --info --predicate 'process=="bluetoothd"' | grep -c ControllerExhausted     # 0
log show --last 6m --predicate 'process=="coreaudiod"' | grep -c "Hosted DSP processing overloaded"  # 0
pmset -g batt | head -1                                                                        # AC or battery
ioreg -l -w0 | grep -oE '"BTLEAdv(HfpScoBufOrig|ScoLink[A-Za-z]+|Sco(In|Out)[A-Za-z]+|ScoHandle|ScoReframed(In|Out))" = [0-9]+'
```
Reading the result:
- **AC clean, battery overloaded:** the fix belongs to HWPFix's battery policy (pebias / EPP on battery), not BTLEAdvFixup.
- **DataBufferOverflow > 0 and ScoOutFrameErrs grows with it:** mechanism (a). Note the ScoOutLastErr value
  (an IOReturn, e.g. 0xe00002ee = IsoTooOld).
- **DataBufferOverflow > 0 and ScoOutFrameErrs = 0:** mechanism (b). Report HfpScoBufOrig and ScoLinkInterval/PktLen
  (expect 12 | 2 << 8 | 3 << 16 = 197132 and 60 | 60 << 16 = 3932220 for Tesco 12, WeSCO 2, transparent, 60/60 bytes).
- After hang-up: 0 `unknown handle` (the d3 fix) and ScoHandle 0.
- Separately, do not pick the built-in mic while the AirPods are the output: the VoodooHDA engine errors (EndWriting)
  overload coreaudiod. Pick the AirPods for both, or the built-in devices for both.

## Rollback
- d4 -> d3: copy the backup from Install step 2 back (sha256 6d5c5f5e) into EFI/OC/Kexts and EFI/OCXE/Kexts.
- Or remove `-btleadvhfpcodec`: the kext then behaves as 0.9.13 (stock CVSD).
- During a bad call, no reboot: `sudo sysctl debug.btleadv_hfp_lock=1`.

## Files
- BTLEAdvFixup.kext (0.9.14d4)
- btleadv-0.9.14d4-vs-0.9.14d3.patch (source, test, VERSION)
- btleadv_hfp.cpp (host test)
- src-0.9.14d3-pre-edit/
- SHA256SUMS
