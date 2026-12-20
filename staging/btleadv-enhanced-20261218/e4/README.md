# BTLEAdvFixup 0.9.14d2: `-btleadvhfpcodec` root-cause fixes (2026-12-18)

Built and staged only. Nothing installed: no OCBOOT or config.plist write, no sudo, no reboot.
Without `-btleadvhfpcodec` this build behaves like 0.9.14d1 and official 0.9.13: every change is behind that flag.

## Summary
- **mSBC (WBS) cannot work on this controller through macOS's mSBC path.** bluetoothd sends and expects 16 kHz linear PCM over HCI
  for mSBC, and the controller is supposed to do the mSBC coding. Apple/Broadcom chips have that codec on board. The Intel 8087:0033
  passes transparent air bytes unchanged.
  - Fix: d2 stops patching bluetoothd's WBS gate. That gate is what told bluetoothd it could use mSBC.
  - mSBC-only headsets now use CVSD, the stock path that worked before the flag.
  - AirPods use UWBS (AAC-ELD), which the host encodes. That path worked in the d1 test and is unchanged.
- **Orphan Command Completes:** the kext sends its own LE scan pause/resume commands. Their Command Completes are now rewritten
  into the spec's No-Operation Command Complete (opcode 0x0000). bluetoothd only takes the command credit from it.
- **Re-framer:** now only UWBS reaches it. Once the SCO handle is known, a header that doesn't carry the handle makes the parser
  move on by one byte. d1 handed garbage handles to bluetoothd at hang-up.
- The flag stays opt-in, under the same name.
- Version 0.9.14d2: `kmutil` shows only the usual ownership/signature/Lilu errors, no property error.

## Evidence and root cause per symptom
Evidence comes from: boot 2026-12-18 18:39:07 with 0.9.14d1 (e3, sha256 37c28db6) and `-btleadvhfpcodec`; the Chrome call 20:25-20:33;
the unified log with `process != "log"`; ioreg. Disassembly is of the bluetoothd x86_64 slice of 26.7.3 25G342.

Note: `/usr/sbin/bluetoothd` as read from disk this boot carries BTLEAdvFixup's in-memory page patches, because the UBC pages are
patched in place. Its live sha256 is 717382d1. The HFP sites were restored to stock bytes for the offline test (bluetoothd.pristine in the scratch
area; the other BTLEAdv patches, such as localkeys and irklist, are still in that copy, so it is not the Apple hash).

**Correction to the earlier write-up:** the two dead sessions were not AirPods.
- bluetoothd created the second device with "codec: mSBC" and "UWBS (AAC-ELD): 0". It was a different, non-Apple headset
  (a different device hash; GetControllerInfo names it from 20:28 on).
- AirPods negotiated AAC-ELD (UWBS) and worked (session 1).

| # | Symptom (d1) | Root cause | Proof |
|---|---|---|---|
| 1 | mSBC TX: 67,211 `OI_HCI_Send failed to write SCO data (status=1205)`, 7 `DataBufferOverflow, linkType sco` | bluetoothd's mSBC sender is a 16 kHz PCM stream (32 kB/s). Its USB isoch writer queues into a 0xF00-byte ring and returns 1205 (0x4B5) when the queued bytes plus the new packet exceed 0xF00. On Alt 1 (9 B/ms) the ring fills in about 0.2 s, so every later write fails. | `calculateSleepIntervalInUs`: codec 2 interval = size / **32000.0** s (constant at 0x100a77a88), CVSD = size / 16000.0, AAC-ELD fixed 7500 us. ReadScoBuffer: "**Restore macOS maxScoPacketSize for mSBC - 120**" overrides our 60 clamp, giving 120 B every 3750 us. bm3 isoch write at 0x1000e9304: `mov r12d,0x4b5; ... add eax,len; cmp eax,0xf00; jbe ok; return r12d`. AAC-ELD sends 60 B every 7.5 ms (8 kB/s): 0 failures in session 1. |
| 2 | mSBC RX: 35,784 coreaudiod `Input Decode ... read 0 bytes`; ioreg 86,529 SCO packets in vs 746 out | The same design mismatch. coreaudiod expects PCM from the controller (`Requested 320 bytes` = 10 ms of 16 kHz 16-bit). BTAudioHALPlugin has no HFP mSBC codec: it has "Creating HFP Codec for UWBS / SBW / Stereo" and "decodeInputSize=0 for non-frame based codec". The Intel controller delivers mSBC air frames (H2 `01 x8`). Our UWBS re-framer also engaged and never synced on them (byte 0 is a constant 0x01). | Strings in BTAudioHALPlugin; ScoReframer sync rule (host test: an mSBC stream gives `active && !synced`, 0 frames out). Even a perfect pass-through would give coreaudiod encoded bytes where it expects PCM. |
| 1+2 | Why mSBC was negotiated at all | Our page patch made bluetoothd's WBS gate (0x100374738, a controller-ID range check that is false for THIRD_PARTY_DONGLE) return true. That gate stands for "controller with an mSBC codec on board". It does not mean "can carry transparent SCO". | Log "Local and remote supports WBS", "Codecs available ... WBS (mSBC): 1". In the codec-report function, UWBS and WBS are separate bit tests (`test r12b,1` gives "supports UWBS", `test r12b,2` gives "supports WBS"). |
| 3 | 6 `Command Complete, orphan event, opcode: 00002042` and 6 bluetoothd "Bluetooth error - simulated reason=635" | Our `sendExtra` LE Set Extended Scan Enable (pause at SCO setup, resume after it) gets a Command Complete from the controller. That event went to bluetoothd, which had no command pending for it. | 3 pauses + 3 resumes = 6, the same as the orphan count. bluetoothd's Command Complete handler (0x10018399f): `movzx ebx,[opcode]; test ebx,ebx; je credit-only exit`. Opcode 0x0000 is skipped after Num_HCI_Command_Packets is taken (Core spec: No-Operation Command Complete). |
| 4 | 8 `Received SCO data for unknown handle N` at the UWBS hang-up (20:26:52) | The re-framer parsed the isoch IN data as one byte stream. When an isochronous frame was lost or the link went down mid-packet, payload bytes were taken as HCI headers. Garbage handles were then copied into the re-framed packets. | The handles in the log (2814, 2262, 2049, 7...) are not the link's 0x101. The host test reproduces it: d1 logic on a stream that starts mid-packet takes a payload byte as the handle. |

## What changed (patch: btleadv-0.9.14d2-vs-0.9.14d1.patch, +test)
1. `applyHfpPagePatches`: the WBS gate signature and patch were removed. Only the UWBS gate and the bm3_usb Alt site are patched.
   - bluetoothd reports WBS (mSBC): 0 and negotiates AAC-ELD with AirPods and CVSD with mSBC-only headsets.
   - So no mSBC sender, no PCM on a transparent link, no 1205 failures, and no mSBC data in the re-framer.
   - CVSD keeps the stock Alt 2 and voice setting 0x60: no rewrite, no re-framer, no scan pause.
2. `swallowInjectedComplete` + `sendInjectedScan`: each injected 0x2042 is counted under lengthLock before it is sent
   (the counter goes back down if the send fails, and is cleared on HCI Reset). Its Command Complete is rewritten in place to opcode 0x0000, same length.
   New counter `BTLEAdvHfpInjectedSwallowed`.
3. `ScoReframer.handle`: set from Synchronous Connection Complete. A header without that handle makes the parser move on by one byte.
4. Unchanged: UWBS gate, Alt 1 for transparent SCO, the 2-EV3 / 13 ms setup rewrite, the SCO buffer clamp 60 (AAC-ELD codec 0x100
   uses the controller's value: "ReadScoBuffer size:60 ... codec:AAC-ELD"), scan pause/resume, VSC answers, `debug.btleadv_hfp_lock`.

Not done:
- An in-kernel mSBC codec (PCM to mSBC in the isoch hooks). That is the only way to get 16 kHz on mSBC-only headsets with this controller.
- Swallowing `-btleadvirklist`'s own 0x2027 completions (3 orphans this boot; a separate feature, same mechanism would apply).
- The 0x2016 x24 / 0x2035 x5 orphans seen this boot. Their source was not checked.

## Proven vs speculative
- Proven, from disassembly and logs: the 1205 mechanism (bm3 TX ring 0xF00); mSBC = 32 kB/s PCM over HCI with 120-byte packets;
  coreaudiod has no HFP mSBC codec; bluetoothd ignores opcode-0 Command Completes; the orphan count equals the injected count.
- Proven offline: host tests pass. tests/btleadv_hfp.cpp checks the No-Op rewrite, that bluetoothd's own 0x2042 passes, that the
  re-framer resyncs on the handle, that mSBC never syncs, and, on the restored bluetoothd, exactly 1 gate + 1 bm3 site with the WBS
  signature left in place. btleadv_hci/irk/advlog/kcsymbol/verify still pass.
- Speculative (hardware test needed):
  - With the WBS gate stock, AirPods still pick AAC-ELD. The codec bits are independent where they are reported; the site that
    builds the local codec mask was not traced.
  - The mSBC-only headset falls back to CVSD and works (CVSD calls worked in boots without the flag).

## Build and reproducibility
- Gate: the unmodified d1 tree rebuilt to **37c28db6...**, the same as staged e3 and installed 0.9.14d1.
- Command: `cd ~/hackintosh/src/btleadv-enhanced && python3 -I tools/build_btleadv.py --out $PWD/d2a --tree $PWD/deps --target tahoe` (twice: d2a, d2b).
  Toolchain and deps are as in ../README.md. The output has the same 3 Lilu header warnings and the libkmod note as the base build.
- Binary sha256 **6f7c7ac6fc4061a352b3b9434465f16d082be29e6974542437fbc8b301df24e4** (d2a = d2b).
  Info.plist 8ccf64c4... (d2a = d2b).
- `nm -u` is identical to 0.9.14d1: no new imports. No `mp_rendezvous`/`mp_cpus_call` in the source or the imports.
- Byte search:
  - Present: "BTLEAdvHfpInjectedSwallowed" x1, "0.9.14d2" x1.
  - UWBS signature: x1 in d2.
  - WBS signature: x0 in d2 (x1 in d1).
- `kmutil print-diagnostics -p` reports only ownership (501:20), bad code signature and the Lilu dependency, which is normal for OC-injected kexts.
  No property errors. CFBundleVersion is 0.9.14d2.
- Host test: `c++ -std=c++17 -I BTLEAdvFixup tests/btleadv_hfp.cpp -o t && ./t <bluetoothd with stock HFP bytes>`.

## Install (user; one change per boot)
Back up first: `cp -R /Volumes/OCBOOT/EFI/OC/Kexts/BTLEAdvFixup.kext ~/hackintosh/backups/BTLEAdvFixup-0.9.14d1-OC.kext`
(and the same for EFI/OCXE).
1. **Boot A, kext only, flag still removed** (as left by sweep2 `hfpcodec-off.sh`). Copy e4/BTLEAdvFixup.kext into EFI/OC/Kexts and
   EFI/OCXE/Kexts.
   - `kextstat | grep BTLEAdv` should show 0.9.14d2.
   - `ioreg -l -w0 | grep -c '"BTLEAdvHfp'` should print 0.
   - IRK, local keys and AirDrop should be as before.
2. **Boot B, add `-btleadvhfpcodec`** right after `-btleadv` in OC and OCXE. OCXE goes from 992 to 1009 B, under 1023. Run ocvalidate.
   Afterwards `sysctl -n kern.bootargs | wc -c` should be below 1023.

## Test (boot B)
`ioreg -l -w0 | grep -oE '"BTLEAdv(HfpCodecEnabled|HfpCodecPages|HfpBm3AltPatched|ScoIsocHooked)" = [0-9]+'` should give 1, **1** (d1 showed 2), >=1, 1.

1. **AirPods call** (FaceTime audio, or Chrome with AirPods as input), at least 2 minutes:
   - `log show --last 10m --predicate 'process=="bluetoothd" AND eventMessage CONTAINS "new codec"'` shows `AAC-ELD sampleRate 24000`.
   - coreaudiod: `Codecs available. NBS (CVSD): 1, WBS (mSBC): 0, UWBS (AAC-ELD): 1`.
   - ioreg: ScoLastVoice 99 (0x63); ScoReframedIn and ScoReframedOut both grow (Out is about 133/s); ScoScanPauses = ScoScanResumes;
     **BTLEAdvHfpInjectedSwallowed = ScoScanPauses + ScoScanResumes** (lower only if bluetoothd had scanning off, so there was nothing to resume).
   - These should be 0 (`log show --last 10m --predicate '...' | grep -c`):
     - bluetoothd `failed to write SCO`
     - bluetoothd `orphan event, opcode: 00002042`
     - bluetoothd `unknown handle`
     - coreaudiod `Input Decode` with `read 0 bytes`, apart from a few at start and stop
   - Both sides hear each other in wide-band.
2. **mSBC-only (non-Apple) headset call:**
   - bluetoothd `new codec CVSD` (not mSBC); coreaudiod `WBS (mSBC): 0`.
   - ScoLastVoice 96 (0x60); ScoReframedIn unchanged; no new scan pause.
   - 0 `failed to write SCO`, 0 `Input Decode ... read 0 bytes`. Narrow-band (8 kHz) audio both ways.
3. After either call, AirDrop and Instant Hotspot discovery still work (scan resumed).

## Rollback
- Remove `-btleadvhfpcodec`: 0.9.14d2 then behaves as 0.9.13 (stock CVSD).
- During a bad call, no reboot: `sudo sysctl debug.btleadv_hfp_lock=1` refuses SCO setup.
- Full: copy back the 0.9.14d1 backup (sha256 37c28db6) or the official 0.9.13 (6b51add3).

## Files
BTLEAdvFixup.kext (0.9.14d2), btleadv-0.9.14d2-vs-0.9.14d1.patch (source; the build script change is VERSION only),
btleadv_hfp.cpp (host test), src-0.9.14d1-pre-edit/ (pre-edit source), SHA256SUMS.
