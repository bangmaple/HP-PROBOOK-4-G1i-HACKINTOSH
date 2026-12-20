# BTLEAdvFixup 0.9.13e1: features ported from mor3a/ForbiddenItlwmEnhanced (2026-12-18)

Not installed. Built and staged only. Default behaviour = official 0.9.13 (no new flag, no change).

## Summary
- Source fork: https://github.com/mor3a/ForbiddenItlwmEnhanced, cloned to ~/hackintosh/downloads/fiwe-20261218/src (HEAD 92fa8b8).
  Its own work is one commit, 88c6b8c (2026-12-14), on top of upstream retropineaple a958c9c ("0.8.0-on-beta4").
  The other 3 commits are README, CI and unit tests. GPL-3.0, same as upstream.
- Ported here, both opt-in, onto the **official 0.9.13 source** (upstream d11dfc9 = ForbiddenItlwm 0.7.0-beta.4, the source of the
  installed 6b51add3):
  - `-btleadvhfpcodec`: wide-band HFP (16 kHz mSBC "WBS" / 24 kHz AAC-ELD "UWBS") for AirPods on the Intel controller.
  - `-btleadvswirk`: software IRK resolution (implies `-btleadvirklist`).
- Not ported: the fork's other BTLEAdvFixup changes. They are not opt-in and they change the IRK path we use now (see "Fork review").
- Tree: ~/hackintosh/src/btleadv-enhanced (BTLEAdvFixup.base = pristine 0.9.13 source; BTLEAdvFixup = ported).
  Patch: btleadv-0.9.13e1-vs-0.9.13.patch. New files: BTLEAdvFixup/BTLEAdvHfp.hpp, BTLEAdvFixup/BTLEAdvSwIrk.hpp (fork, unchanged),
  tests/btleadv_hfp.cpp.

## Build and reproducibility
- Command: `cd ~/hackintosh/src/btleadv-enhanced && python3 -I tools/build_btleadv.py --out $PWD/out1 --tree $PWD/deps --target tahoe`
  - deps = private copies: Lilu.kext SDK from src/kext-audit/IntelHybridCores/deps, MacKernelSDK from src/ForbiddenItlwm-6g (429305c),
    plus Library/x86_64/libkmod.a from CommandLineTools MacOSX26.5.sdk (the shared MacKernelSDK copies no longer hold libkmod.a).
    Apple clang 21.0.0 (clang-2100.1.1.101).
- Gate: the unmodified 0.9.13 source builds to **0d7df92c5c77b5a0...**, the same on two builds. `nm -u` is identical to the official 6b51add3.
  The official asset was built on CI and cannot be reproduced locally. The 12-17 evtdiag note got 38cd41d2 for the same source with an
  older toolchain or SDK. So the local base differs from 6b51add3 only by toolchain.
- 0.9.13e1 sha256 **f8b96a34ac8f3de3784cb99139307660ce3b35b209c4fbabf28676e51bfd0566**. Two clean builds give identical bytes.
  It has the same 3 Lilu header warnings as the base, plus ld's "libkmod built for 26.5" note, which the base build also shows.
- `nm -u` vs base: adds only `_memmove`, `_sysctl__kern_children`, `_sysctl_handle_int`, `_sysctl_register_oid` (kpi.bsd/libkern,
  also used by HWPFix).
- Byte search: "-btleadvhfpcodec", "-btleadvswirk", "btleadv_hfp_lock", "BTLEAdvHfpCodecPages", "BTLEAdvScoIsocHooked",
  "BTLEAdvSwIrkResolved" and "0.9.13e1" are present. The WBS signature and the Alt-1 replacement bytes are each in the binary once.
  BTLEAdvFixup has no AIRPORT_WCL-style guards: the tahoe build compiles all of this.
- No `mp_rendezvous` or `mp_cpus_call` in the fork (BTLEAdvFixup, ForbiddenItlwm, itlwm, itl80211, include) or in this port.
- Host tests pass. tests/btleadv_hfp.cpp: AES/ah Core-spec vector, RPA cache, Enhanced Connection Complete rewrite,
  SCO setup rewrite, VSC/Command Status answers, the Read Buffer Size clamp, the re-framer (96-byte payloads in 9-byte Alt 1
  frames become 8 x 63-byte packets; 60-byte packets pass untouched). Run against the real 26.7.3 bluetoothd x86_64 slice, every page
  patched: exactly 2 codec gates + 1 bm3 Alt site. Upstream's btleadv_irk and btleadv_hci tests still pass.

## Pattern check against this Mac (26.7.3 25G342, /usr/sbin/bluetoothd sha256 579bb5f5..., read-only)
`python3 -I scan_hfp_sigs.py /usr/sbin/bluetoothd`. Offsets are in the x86_64 slice. Each match is unique and none crosses a page.
- WBS gate 0x374738: `push rbp; call <controller>; mov ecx,[rax+0x334]; range checks on the controller ID` -> `mov al,1; ret`.
- UWBS gate 0x374784: the same kind of controller-ID check plus a vtable query -> `mov al,1; ret`.
- bm3_usb 0xe8ba8: `esi = 2 + 2*(type==3)` (SetInterface Alt 4 for transparent SCO) and `[r14+0x61] = 2*(type==3)+2`.
  The patch writes `mov esi,2; sub esi,r15d` and `neg r15b; add r15b,2`, which gives Alt 1 for transparent and Alt 2 otherwise.
  Both replacements are instruction-aligned and the same length (checked with objdump). Linux btusb also uses Alt 1 for WBS
  when the interface has no Alt 6.
- These patches go through the existing cs_validate_page hook, which only touches /usr/sbin/bluetoothd. They are recorded in the
  #62 page table, so a page validated again gets its original bytes, as the other patches do. No SIP change is needed.
  This uses the same mechanism as -btleadvlocalkeys and -btleadvirklist.

## What -btleadvhfpcodec does (kernel side)
- On bluetoothd pages: the 3 patches above (counters BTLEAdvHfpCodecPages = 2, BTLEAdvHfpBm3AltPatched = 1).
- On the HCI command path, Intel controller only:
  - VSC 0xFC7E and 0xFC1C (Broadcom-only, sent once WBS/UWBS is on) never reach the controller. A 0x1001 marker goes out
    in its place, and its Command Complete is rewritten to a success for the VSC (BTLEAdvHfpVscHandled / BTLEAdvHfpVscAnswered).
  - Setup Synchronous Connection 0x0428 with transparent air coding: packet types limited to 2-EV3 and Max_Latency capped at 13 ms.
    LE extended scanning is turned off for the link's lifetime and comes back on at its Disconnect or Disconnection Complete
    (BTLEAdvScoScanPauses/Resumes, BTLEAdvScoOrigPktType/NewPktType, BTLEAdvScoLastVoice).
  - Read Buffer Size: SCO packet length is capped at 60 (BTLEAdvHfpScoBufClamped).
  - `kern.btleadv_hfp_lock=1` refuses 0x0428/0x043D with Command Status "Command Disallowed" (BTLEAdvHfpScoBlocked).
    **Changed from the fork:** writing it needs root (the fork used CTLFLAG_ANYBODY, which let any user process block the headset mic).
- USB isochronous (new route on `IOUSBHostPipe::io(..., IOUSBHostIsochronousFrame*, ...)`, BTLEAdvScoIsocHooked = 1):
  this applies only while a transparent link is set up. Transfers start on the next available frame (firstFrameNumber 0;
  IOUSBHostPipe.h says "If 0, the transfer will start on the next available frame (XHCI only)"). IN data whose HCI SCO payload
  is not 60 bytes (UWBS) is re-framed into 60-byte frames (BTLEAdvScoReframedIn/Out).
  **Changed from the fork:** when the SCO link ends or fails on the remote side, LE scanning is restored at bluetoothd's next
  command. The fork restored it only on a host Disconnect, so a remote hang-up left scanning off and AirDrop/Continuity
  discovery dead until Bluetooth was toggled.
  **Changed from the fork:** the fork re-framed any non-60-byte SCO stream, so CVSD (8 kHz, headsets without WBS) would have gone silent.
  Here CVSD, or no flag, is stock behaviour.
- Cost: every interrupt-IN event is read (32 bytes) while the flag is on. -btleadvirklist already wraps every read.
  Allocation and prepare() in the completions follow the existing rewriteCompletion pattern. Spinlock sections hold no allocation.

## What -btleadvswirk does
- The resolving-list VSC 0xFCE9 from bluetoothd is answered with a marker. The IRK goes into a 16-entry kernel table instead of
  the controller, so the controller's address resolution is never turned on.
- Each connectable advertising report from a random resolvable address is checked against the table: AES-128 ah(IRK, prand), in
  software, under the existing spinlock, with no allocation. A match is cached until the RPA changes.
- When bluetoothd adds an identity to the Filter Accept List (0x2011), the identity's last seen RPA is added too. It is removed
  with the identity.
- LE Enhanced Connection Complete from a resolved RPA is rewritten to the identity address (type 0x02/0x03, RPA moved into the
  Peer_RPA field).
- Counters: BTLEAdvSwIrkEnabled, BTLEAdvSwIrkCount, BTLEAdvSwIrkResolved, BTLEAdvSwIrkFalAdds, BTLEAdvSwIrkConnRewrites.
- The fork's reason: on Intel 8087:0AAA the hardware resolving list caused HWError 12 during A2DP and status 702 on outgoing
  LE Extended Create Connection. **This Mac is 8087:0033 (AX211).** Its hardware path works now: IrkAdds 3, IrkLastAddStatus 0,
  Privacy/Resolution status 0. So use swirk only if Instant Hotspot / identity connects still fail with -btleadvirklist
  (BTLEAdvConnectsIdentity is 0 this boot; that alone isn't a failure if no hotspot join was tried).
- Limit (inherited): if the iPhone rotates its RPA (~15 min) after the FAL add, the injected entry is stale until bluetoothd adds again.

## Proven vs speculative
- Proven offline: patterns match this bluetoothd uniquely and the replacements are coherent x86. The build is reproducible,
  default paths are unchanged (every new branch is gated by a flag that is off by default), and the host tests pass.
- Speculative (no hardware test here; the fork author's own claim only, with no logs published): AirPods actually come up in
  UWBS 24 kHz / mSBC 16 kHz on the AX211; the re-framer's sync rule (sequence byte +1..2, length byte 10..58) matches what the
  AX211 delivers; 0xFC7E/0xFC1C answered as success is enough for bluetoothd. Fork code that could not be cross-checked:
  Apple's UWBS framing.
- Not a root-cause fix for "audio overloads after wake while AirPods were the input". HFP/SCO itself is the trigger.
  `sudo sysctl kern.btleadv_hfp_lock=1` (with the flag), or simply keeping the built-in mic as input, avoids SCO. Whether mSBC/UWBS
  instead of CVSD changes the overloads is untested.

## Flag budget (boot-args are full)
- Measured now from the configs: OC 753 bytes, **OCXE 992 bytes** (kernel keeps 1023; project rule: stay under ~1015).
- `-btleadvhfpcodec` adds 17 bytes (space included): OCXE 992 -> **1009**, OC 753 -> 770. That fits, but leaves only 6 bytes of margin.
- `-btleadvswirk` **replaces** `-btleadvirklist` (swirk implies it): -2 bytes (1009 -> 1007).
- Put the new flag right after `-btleadv`, not at the end. After boot check `sysctl -n kern.bootargs | wc -c` (< 1023) and that it contains the flag.
- If more room is needed later, the user could drop a diagnostic flag (e.g. `-s0ixpcidump`, 13 bytes + space); not done here.

## Install (user; one change per boot; don't combine with the pending Wi-Fi v5s/itlaudit change in the same boot)
Back up first: `cp -R /Volumes/OCBOOT/EFI/OC/Kexts/BTLEAdvFixup.kext ~/hackintosh/backups/BTLEAdvFixup-0.9.13-6b51add3-OC.kext` (and the OCXE one).
1. **Boot A, kext only.** Copy BTLEAdvFixup.kext (0.9.13e1) over EFI/OC/Kexts and EFI/OCXE/Kexts. No config change.
   Verify: `kextstat | grep BTLEAdv` shows 0.9.13e1; AirDrop and BT as before; `ioreg -l -w0 | grep -oE '"BTLEAdv(IrkAdds|IrkLastAddStatus|LocalKeys|PatchedPages|VerifyHook)" = [0-9]+'`
   are the same values as now (IrkAdds 3, status 0, LocalKeys 1, VerifyHook 1). There must be no BTLEAdvHfp* or BTLEAdvSwIrk* keys.
2. **Boot B, `-btleadvhfpcodec`.** Insert it after `-btleadv` in OC and OCXE boot-args. Run ocvalidate and check the length is 1009 / 770.
   Verify:
   - `ioreg -l -w0 | grep -oE '"BTLEAdv(HfpCodecEnabled|HfpCodecPages|HfpBm3AltPatched|ScoIsocHooked|ScoInPipes|ScoOutPipes)" = [0-9]+'`
     should read 1, 2, 1, 1, >=1, >=1.
   - `sysctl kern.btleadv_hfp_lock` should read 0.
   - Make a call with AirPods as the input (FaceTime audio, or QuickTime audio recording with AirPods selected). Then:
     `system_profiler SPAudioDataType | grep -A10 -i airpods` should show the input at 16000 (mSBC) or 24000 (UWBS) Hz, not 8000.
     `ioreg -l -w0 | grep -oE '"BTLEAdv(Sco[A-Za-z]+|HfpVsc[A-Za-z]+)" = [0-9]+'` should show ScoCount, ScoLastVoice (low bits 3 = transparent),
     NewPktType, HfpVscHandled; ScoReframedIn/Out for UWBS; ScoScanPauses = ScoScanResumes after hang-up.
   - Mic audio is clear both ways. `log show --last 10m --predicate 'process=="bluetoothd"' | grep -iE 'restart|exceed|codec'` shows no restarts.
   - AirDrop / Instant Hotspot still work after the call (scanning resumed).
   - Optional: `sudo sysctl kern.btleadv_hfp_lock=1`, then AirPods should stay in A2DP when an app opens the mic (ScoBlocked increments).
3. **Boot C, optional:** only if Instant Hotspot / LE identity connects fail with the hardware path: replace `-btleadvirklist` with
   `-btleadvswirk`. Verify BTLEAdvSwIrkEnabled 1, SwIrkCount = number of paired Apple devices, SwIrkResolved > 0 with the iPhone
   nearby, SwIrkConnRewrites > 0 after joining its hotspot.

## Rollback
- Remove `-btleadvhfpcodec` (and/or put `-btleadvirklist` back in place of `-btleadvswirk`). With no new flag 0.9.13e1 behaves as 0.9.13.
- Full: copy the backed-up official BTLEAdvFixup.kext (sha256 6b51add3...) back into OC and OCXE.
- Audio broken in a call: `sudo sysctl kern.btleadv_hfp_lock=1` stops SCO at once without a reboot; then remove the flag.

## Fork review (88c6b8c) by component
| Component | What it patches | Verified on 26.7.3 | Safety | Verdict |
|---|---|---|---|---|
| BTLEAdvFixup -btleadvhfpcodec | bluetoothd pages (WBS/UWBS gates, bm3_usb Alt) via cs_validate_page; kernel HCI command/event rewrite; new IOUSBHostPipe isoc route + SCO re-framer; sysctl | Patterns: yes, unique, here. Function: no | No rendezvous. Patched pages recorded for #62. Sysctl was world-writable (fixed). CVSD would be silenced (fixed) | **Ported, staged (opt-in)** |
| BTLEAdvFixup -btleadvswirk | kernel only: HCI VSC/FAL/event rewrite, software AES | n/a (no new bluetoothd bytes) | No rendezvous, no allocation under spinlock | **Ported, staged (opt-in)**; probably not needed on AX211 |
| BTLEAdvFixup hardware-IRK changes (not opt-in) | every -btleadvirklist add: drops Device Privacy Mode 0x204E (upstream ad16f82), re-sends Resolution Enable on every add, pauses/restores LE scan+adv around each add with 3x IOSleep(5) on bluetoothd's command thread; `-btleadvirkpauseacl` | - | Changes our working path (adds succeed, status 0) | **Skip** (spec-correct idea, "pause scan/adv around Add Resolving", noted for later only if adds start failing with 0x0C) |
| BTLEAdvFixup reverted upstream code | the fork's kern_start is the beta.4 file: it silently drops upstream 8d10afc's completion pool and the extended-advertising channel stamp | - | Regression vs 0.8.0 material | Skip (we stay on 0.9.13 anyway) |
| ForbiddenItlwm llw0 / Continuity Camera | upstream 8d10afc..a958c9c (~2,000 lines), not the fork | upstream says ~30 fps on its hardware, listener sharing the station's 5 GHz channel | default-on | **Plan only**, see wifi-perf-20261216/README.md "v5u" |
| ForbiddenItlwm -itlawdlrtgate/-itlawdlrtnoch6 (fork, ~70 lines) + ADDBA highest-TID-first | ItlIwx.cpp coex gate/TX AC/sched; AWDLBlockAck.hpp | no | opt-in, but sits on llw0 | Plan only (needs llw0; rtnoch6 contradicts var 12) |
| tools/AirPodsMode | user app: CoreAudio listeners, sets default input back to built-in mic, writes kern.btleadv_hfp_lock via sysctlbyname | - | No network, no root; relied on the world-writable sysctl | **Review only, not built.** With this port the lock write needs root, so its "Auto-HandsFree Lock" would fail. Codec display (CoreAudio only) still works; the default-input guard is separate CoreAudio code but untested without the sysctl. Build is a plain `swiftc` (build.sh); `--install` writes /Applications |
