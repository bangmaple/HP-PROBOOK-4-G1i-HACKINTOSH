# BTLEAdvFixup 0.9.14d3: no "SCO data for unknown handle" at hang-up (2026-12-18)

Built and staged only. Nothing installed: no OCBOOT or config.plist write, no sudo, no reboot.
Base: 0.9.14d2 (e4, sha256 6f7c7ac6, installed in OC and OCXE with `-btleadvhfpcodec`).
Every change is in the `-btleadvhfpcodec` path. Without that flag, d3 behaves like d2, d1 and 0.9.13.

## Symptom (boot 2026-12-18 22:15:28, 0.9.14d2)
- The AirPods AAC-ELD call worked at 24 kHz, with 0 send errors and 0 decode errors.
- At hang-up, bluetoothd logged 6 lines `Received SCO data for unknown handle 499 / 2047 / 2220 / 630 / 2837 / 596,
  discarding packet. Status STATUS 414` (link handle 0x0101 = 257).
- ioreg: ScoReframedIn 8449, ScoReframedOut 3375, ScoCount 1, ScoScanPauses 1, ScoScanResumes 1, InjectedSwallowed 2, ScoInPipes 15.

## Root cause
Two defects. Each one alone lets garbage SCO headers reach bluetoothd.

1. **Transparent mode ended at the HCI_Disconnect command, not at Disconnection Complete** (proven by log timing).
   - d2's `HCI_Disconnect` command hook cleared `scoTransparent` and `activeScoHandle` as soon as bluetoothd sent the command.
   - From then on, new isochronous IN transfers were not wrapped. The controller's raw Alt 1 stream went straight to bluetoothd:
     HCI SCO packets with a payload other than 60 bytes, starting mid-stream relative to the re-framed 63-byte packets bluetoothd
     had been parsing. bluetoothd's parser lost alignment and read payload bytes as handles.
   - The controller keeps streaming until the link is down. Timeline from the unified log:

     | Time | Event |
     |---|---|
     | 22:27:57.971 | `Disconnecting audio ... status 116` |
     | 22:27:58.097 | `Sco Disconnect is in progress`: bluetoothd's HCI_Disconnect. d2 stops wrapping here. |
     | 22:27:58.173 to .263 | 6 `unknown handle` lines, one every 15 ms (.233 missing). They start about 76 ms after the command, once the IN transfers queued before it (still wrapped) have completed. |
     | 22:27:58.263 | `Disconnecting SCO`: Disconnection Complete handled. |
     | 22:27:58.264 | `ISOC interface for SCO is closed`, `Releasing SCO connection 0x0101`. The errors stop. |

   - So every bad packet arrived while the link was still up in bluetoothd (handle 257 was still known), in the window after the kext
     had stopped re-framing. The re-framer did not emit them: they were the controller's own bytes, passed through raw.
2. **The pipe-open hook wiped the learned handle** (strong inference).
   - d2 learns the handle from Synchronous Connection Complete. The isochronous IN pipe hook then called `scoReframer.reset()`,
     which also zeroed `handle`.
   - bm3_usb opens the ISOC interface and sets the alternate setting only once the link is up. In the log, `ISOC interface for SCO is
     opened` at 22:27:30.059 is followed directly by `Number of SCO Connections: 1`. Before that, the HF send thread had
     `no associated connection handle`.
   - So during the call `handle` was most likely 0, and d2's check (`handle && ...`) never ran. Without that check, a lost frame
     mid-call would have produced the same garbage as d1.
   - Not proven directly: the event-versus-pipe order is not logged. The fix holds for either order.

## Fix (patch: btleadv-0.9.14d3-vs-0.9.14d2.patch)
- `ScoReframer` belongs to the SCO link, not to the pipe:
  - `feed()` parses nothing while `handle == 0` (no link yet, or the link has ended).
  - The header check always runs.
  - Emitted headers are built from `handle` itself, so a packet with any other handle cannot be emitted. `lastH0`/`lastH1` are removed.
  - `restart()` keeps the handle: a pipe (re)open restarts the byte stream on the same link.
  - `replacesData()` is `active || !handle`: a wrapped IN transfer that completes after the link ended is handed on with 0 bytes, not raw.
- kern_start.cpp:
  - The isochronous IN pipe open now calls `restart()` instead of `reset()`.
  - The HCI_Disconnect command hook now only restores LE scanning, as before. It no longer clears `scoTransparent` or `activeScoHandle`.
  - On Disconnection Complete for the re-framer's handle (event hook, under lengthLock), `scoReframer.reset()` runs: the partial frame
    is dropped and the handle forgotten. The existing `activeScoHandle` check there then clears `scoTransparent`.
  - HCI Reset also resets the re-framer.
  - `scoIsocReadDone` uses `replacesData()` where it used `active`.
  - New ioreg property `BTLEAdvScoHandle`: the learned handle, set at Synchronous Connection Complete (expect 257), and 0 at
    Disconnection Complete.
- Scan pause and resume are unchanged: the resume is still sent at bluetoothd's HCI_Disconnect.

## Verification done (offline)
- **Reproducibility gate:** the unmodified d2 tree rebuilt to **6f7c7ac6fc40...**, the same as e4 and the OC/OCXE installed copies.
- **Build:** `cd ~/hackintosh/src/btleadv-enhanced && python3 -I tools/build_btleadv.py --out $PWD/d3a --tree $PWD/deps --target tahoe`,
  run three times (d3a, d3b, d3c; d3c after a comment-only edit). All three are identical.
  - Binary sha256 **6d5c5f5e678fe5bbb6c0d1f2df7342edf7055907a2198ace9861b2a4b5f0169f**.
  - Info.plist sha256 face9889...
  - Same warnings as the base build (8).
- **Version:** CFBundleVersion 0.9.14d3. `kmutil print-diagnostics -p` reports only ownership 501:20, a bad code signature and the
  Lilu dependency, which is normal for OC-injected kexts. No property errors.
- **Imports:** `nm -u` is identical to d2. No `mp_rendezvous`/`mp_cpus_call` in the source or the imports.
- **Byte search:** "BTLEAdvScoHandle" x1, "0.9.14d3" x1, "0.9.14d2" x0.
- **Host tests:** `c++ -std=c++17 -I BTLEAdvFixup tests/btleadv_hfp.cpp -o t && ./t`.
  - New `testHangup` replays the hang-up: a pipe restart after Synchronous Connection Complete, a partial frame when the link goes,
    Disconnection Complete, then trailing isochronous bytes (the rest of the cut packet, 0x1f3 and 0x7ff header look-alikes, a packet of
    the old link).
  - It asserts that every emitted packet carries 0x101, and that 0 bytes come out after Disconnection Complete.
  - With d2's `reset()` behaviour in place of `restart()`, it fails (`r.handle == link`).
  - The existing re-framer tests now set the handle. The "no handle" case asserts that nothing is parsed or emitted.
  - All pass: btleadv_hfp, hci, irk, advlog, kcsymbol, verify; advsets, irk_patterns, irk_vsc, localkeys, patterns `--set 2673`
    against /usr/sbin/bluetoothd.
  - The bluetoothd HFP-page scan in btleadv_hfp was skipped: there is no pristine bluetoothd, and the live one carries the in-memory patches.
    `applyHfpPagePatches` is unchanged.
- **Defect 1 is not host-testable:** it lives in the USB hooks. Its proof is the log timing above, and the hardware test below checks it.

## Proven vs speculative
- Proven: the timing of the 6 errors (after HCI_Disconnect, before Disconnection Complete); d2 code that ends transparent mode at the
  command; d2 code that resets the handle on pipe open; the re-framer can now only emit the learned handle (host test).
- Strong inference: Synchronous Connection Complete comes before the ISOC pipe open, so d2's handle check was inert during calls.
- Speculative: how bluetoothd's own parser misreads the raw Alt 1 stream (one error per 15 ms transfer suggests per-transfer
  parsing). It does not change the fix: bluetoothd now sees only re-framed packets until the link is down, then nothing.
- Risk: if the Synchronous Connection Complete hook ever misses the event, `handle` stays 0 and the IN direction (microphone) is
  silent for that call. Check `BTLEAdvScoHandle` = 257 during a call. The hook is the same code that set `activeScoHandle` in d2.

## Install (user; one change per boot)
1. Back up the d2 copies:
   `cp -R /Volumes/OCBOOT/EFI/OC/Kexts/BTLEAdvFixup.kext ~/hackintosh/backups/BTLEAdvFixup-0.9.14d2-OC.kext`, and the same for EFI/OCXE.
2. Copy e5/BTLEAdvFixup.kext into EFI/OC/Kexts and EFI/OCXE/Kexts.
3. Keep the boot-args unchanged (`-btleadvhfpcodec` stays). Reboot.

## Test after the reboot
- `kextstat | grep BTLEAdv` should show 0.9.14d3.
- AirPods call, at least 1 minute (FaceTime audio, or Chrome with AirPods as input). During the call:
  `ioreg -l -w0 | grep -oE '"BTLEAdv(ScoHandle|ScoReframedIn|ScoReframedOut)" = [0-9]+'`.
  - ScoHandle should be 257 (or whatever handle bluetoothd logs in `Releasing SCO connection`).
  - ReframedIn and ReframedOut should grow.
  - Both sides should hear each other.
- Hang up, then:
  - `log show --last 5m --predicate 'process=="bluetoothd"' | grep -c "unknown handle"` should give **0**.
  - ioreg ScoHandle should be 0.
- These are unchanged from e4: 0 `failed to write SCO`, 0 `orphan event, opcode: 00002042`, ScoScanPauses = ScoScanResumes,
  AirDrop and Instant Hotspot discovery still work after the call.
- A second call in the same boot should behave the same: the handle is learned again.

## Rollback
- To e4 (0.9.14d2): copy the backup made in Install step 1 (sha256 6f7c7ac6) back into EFI/OC/Kexts and EFI/OCXE/Kexts.
- Or remove `-btleadvhfpcodec`: d3 then behaves as 0.9.13 (stock CVSD).
- During a bad call, no reboot: `sudo sysctl debug.btleadv_hfp_lock=1`.

## Files
- BTLEAdvFixup.kext (0.9.14d3)
- btleadv-0.9.14d3-vs-0.9.14d2.patch (source, test, and the build script VERSION change)
- btleadv_hfp.cpp (host test)
- src-0.9.14d2-pre-edit/ (pre-edit source)
- SHA256SUMS
