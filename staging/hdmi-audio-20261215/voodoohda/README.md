# VoodooHDA_BL 3.7.0 + opt-in late codec probe (staged 2026-12-15, nothing installed)

## Summary
- **Source found and proven.** The installed `VoodooHDA_BL.kext` (sha256 `fa9cb9cc…`, in EFI/OC, OCXE, OCGOP and
  OCSAFE) is the CloverHackyColor/VoodooHDA CI build of the BL project (`tranc/VoodooHDA_BL.xcodeproj`, Release) at
  commit **b320ac9369f9507401ea67eefd0194f7f69cbffc** ("repair AMD HDMI audio", version 3.7.0).
  - The project's own CI asset `v3.7.1-alpha` (commit d9e642d, which changes only the BL version number) differs
    from the installed binary in **16 bytes**: 15 inside LC_UUID and 1 in the kmod version string ("3.7.1" vs
    "3.7.0"). See `evidence/provenance.txt`.
  - change-48/ALC256-ARROWLAKE-HDA ships the identical binary. Its README credits chris1111's BL build of that 3.7.0.
- **A local rebuild reproduces the code, not the bytes.** There is no Xcode here, only Command Line Tools
  (Apple clang 21, SDK 15.4). CI used Xcode 16.4 / SDK 15.5. Compared with the installed binary, the rebuild of
  unmodified b320ac9 has:
  - the same 1286 functions and exactly the same 447 imported kernel symbols and 1289 exported symbols;
  - **1107 functions instruction-identical** after address normalisation. These include `scanCodecs`,
    `resetController`, `timeoutOccurred` and `setupIntelHdmi` (inlined);
  - 3 functions with the same instruction sequence. The other 176 differ in compiler idioms only. Inspected
    examples: `cmpb`/`jne` vs `testb`/`je`, a loop the old clang unrolled 24 times, `nopw`/`nopl` padding.
    `initHardware` (869 instructions) differs in one compare, `probeCodec` in one address computation;
  - every C string the installed binary has. A few of them sit in `__TEXT,__const` instead of `__cstring`.
  This comparison is `evidence/disasm-installed-vs-pristine-build.txt` (tool: `tools/cmp-disasm.py`).
- **Intel display codec support (part b) was already in this source.** b320ac9 (with 4545ddc "resolve Intel HDMI
  problem") already does the following for 0x8086281D:
  - sets vendor verb 0x781 to 1 ("enable all pins/converters", vendor widget nid 2, `setupIntelHdmi`);
  - polls pin presence every 10 s (`intelHdmiPollPresence`), because Intel codecs send no unsolicited response;
  - puts the converter and pin in D0 before each stream and enables and unmutes the pin afterwards;
  - reads the ELD with `GET_HDMI_ELDD` (`hdaa_eld_handler`) and does the HDMI/DP channel and infoframe setup
    (`streamHDMIorDPExtraSetup`).
  None of it ever runs here: **codec #2 is never probed**, because `scanCodecs()` reads STATESTS once, about 1 s into
  boot, before XeGfx powers the display audio (parent `README.md`, root-cause chain). Writing a second copy would
  only add risk. So the new code is part (a) only.
- **What is new: an opt-in late codec probe.** It is off unless the boot-arg is present. With the boot-arg absent,
  the gated build differs from the unmodified rebuild in 8 functions, plus 1 new function and a renamed static
  destructor (`evidence/disasm-pristine-vs-gated.txt`). Every change is behind `mLateProbeMode != 0`, or is a field
  set to 0. The Info.plist is **byte-identical** to the installed one (`8e75f454…`), so IOPCIMatch 0x77288086,
  LayoutId 97, NodesToPatch and the mixer settings are unchanged.

## What the gate does (`vhda-lateprobe=1`, or `-vhdalateprobe`; `=2` also probes address 2 directly)
1. Boot-time `audioBindAssociation` reserves 64 spare `Channel` slots. Live engines keep `Channel *` pointers into
   `mChannels`. The stock code grows that array with `kern_os_realloc`, which may move it, so a late `realloc`
   would leave the speaker engine with a dangling pointer. With the gate on, the array never moves after start.
   If the room ever runs out, the late codec's associations are disabled instead.
2. After `initHardware` has created the boot engines, the existing timer runs every 2 s for 5 minutes (150 ticks).
   It then falls back to the stock 10 s Intel presence poll. On each tick, `lateProbeCodecs()`:
   - reads STATESTS for codec addresses that are not probed yet. Mode 2 also adds address 2, the iDisp codec's
     address on MTL/ARL;
   - asks for the vendor ID. No answer: the codec is dropped and retried on the next tick;
   - runs the stock `probeCodec()` under `mLock`, which includes `setupIntelHdmi` (verb 0x781), the parse, the
     binding and `createPcms`. The pref-panel shared buffer is skipped for the late codec;
   - creates engines for the new channels only (`createAudioEngine`), with the lock released, as `initHardware`
     does. HDMI engines without a display stay deferred. The stock presence poll activates them later;
   - stops the window early once an Intel codec has been probed.
   The probe log goes into VoodooHDA's message buffer, so `tools/vhda-getdump` shows `Probing codec #2`.
3. A new channel that would need more stream descriptors than the controller has gets no engine. The stock code has
   no such check.
4. Resume: a late-probed codec missing from STATESTS after the controller reset is skipped, with a log line, rather
   than timing out on every restore verb.

The gate needs the codec to be powered. That is the XeGfx core gate `xegfx-disp-audio` (A1: power domain
AUDIO_PLAYBACK, AUD_PIN_BUF_ENABLE, codec-wake pulse). It is in the installed core 6cbf4b1a and in 0c16a33f (parent
README).

## Proven / speculative
| Claim | Status |
|---|---|
| Installed binary = CI build of b320ac9 BL Release | **proven** (16-byte diff, UUID + version only) |
| Local CLT rebuild = same source, same imports/exports, 1107/1286 functions identical, rest compiler idioms | **proven** for the comparison. That the 176 idiom-different functions behave the same is **strong but not exhaustive** (sampled by hand) |
| Gate off: no new code path runs; Info.plist identical | **proven** by source and disassembly diff. Real hardware still to confirm (boot 1) |
| Intel 281D verb 0x781 / ELD / pin handling exists in this source | **proven** (source, `setupIntelHdmi`, `hdaa_eld_handler`) |
| iDisp codec sets STATESTS bit 2 after XeGfx A1 (codec-wake pulse) and then answers verbs | **speculative**. This is how Linux brings it up (power before probe; codec_wake_override). Not observed on macOS yet. If STATESTS never shows it, mode 2 tries address 2 directly |
| Late engines show up in CoreAudio without problems; HDMI plays | **speculative**: never run. Needs ext=1 + A2 (ELD/presence) on the core side as well |
| Resume with a late codec | **speculative**. Worst case: no HDMI audio after wake until the next boot |

## Build (reproducible)
```
bash build-voodoohda-bl.sh                       # gated: SRC=~/hackintosh/src/hdmi-audio/VoodooHDA-b320ac9
SRC=~/hackintosh/src/hdmi-audio/VoodooHDA-b320ac9-pristine OUT=$PWD/build-pristine bash build-voodoohda-bl.sh
```
- **Source**: `git archive b320ac9` of the download (`~/hackintosh/downloads/voodoohda-clover-20261215/repo`)
  into `~/hackintosh/src/hdmi-audio/VoodooHDA-b320ac9{,-pristine}`. The change is
  `src-patch/voodoohda-lateprobe-vs-b320ac9.patch` (4 files, +159/-3).
- **Settings**: the BL Release settings: the same 25 sources and per-file flags, `-O3 -ffast-math -flto`,
  `-fno-stack-protector -DMULTICHANNEL -DDP_AUDIO -msse4`, deployment 10.13, `-kext -no_source_version -dead_strip`.
- **Headers**: the build uses the SDK's Kernel.framework headers, not MacKernelSDK. The project lists MacKernelSDK,
  but the installed binary imports `_IOMallocData`, `OSObject::Dispatch(IORPC)`, per-class `operator new/delete`
  and plain `strlcpy`, which only Kernel.framework produces. A MacKernelSDK 3f750085 build was tried: it imports a
  different set (for example `__strlcpy_chk`, `_bzero`, reserved IOAudioEngine slots; no `_IOMallocData`).
- **Gated** `kext/VoodooHDA_BL.kext`: binary sha256
  **`85d8ebc66dad09db4acf6bd1ad346c0ac401045daf0444d165a901df8711f855`**. Built twice, the second time into another
  directory: the whole bundle is identical.
- **Unmodified rebuild** (comparison only, don't install): `024c4e2be6b930742418a1a898d481d4956ca41300560a54362dfc53e3f15789`,
  also built twice with the same sha.
- **Checks**: `nm -u` is identical to the installed kext (447 symbols); `codesign -v` (ad-hoc) ok (the installed kext is unsigned; OC doesn't check signatures); Info.plist
  `cmp`-identical; the only new compiler warnings are 4 `-Wsign-conversion`, the same kind as the 300+ already
  there.

## Install (the user; one change per boot; OC and OCXE only, OCSAFE/OCGOP stay stock as a fallback)
`install-voodoohda.sh` does the sha checks and backups. Gate edits are made on temp copies of config.plist, and a
copy goes onto OCBOOT only after ocvalidate passes on it (`DRY=1` = temp copies only). Tested here: `status`, and
`DRY=1 gate 1|2|gate-off` (ocvalidate "No issues found"; a plistlib round trip of the live config is byte-identical).
1. **Kext only, gate off**:
   ```
   zsh ~/hackintosh/usb/hdmi-audio-20261215/voodoohda/install-voodoohda.sh kext
   ```
   - Backs up the stock kext to `stock-installed-backup/`.
   - Copies into `EFI/OC` and `EFI/OCXE/Kexts/VoodooHDA_BL.kext` (same name and path, so no Kernel→Add edit).
   - Checks sha 85d8ebc6 and runs ocvalidate.

   Reboot. **Expect stock behaviour**: speakers and headset mic, volume keys, sleep/wake.
2. **Core gate A1**, if not set already: `sudo nvram xegfx-disp-audio=%01%00%00%00`. Reboot. This is the parent
   README's step 2, on core 6cbf4b1a or 0c16a33f.
3. **VoodooHDA gate**:
   ```
   zsh ~/hackintosh/usb/hdmi-audio-20261215/voodoohda/install-voodoohda.sh gate 1
   ```
   This adds boot-arg `vhda-lateprobe=1` (NVRAM Add boot-args, OC + OCXE; config backups go to `~/hackintosh/backups/`).
   Reboot and wait 1 minute after login.
4. If boot 3 shows no late codec: run `install-voodoohda.sh gate 2`, then reboot.
5. For sound: connect an HDMI monitor with speakers before power-on, then follow the parent README steps 3–4
   (`xegfx-disp-ext=1`, then `xegfx-disp-audio=2`).
After each boot, run `zsh ~/hackintosh/usb/hdmi-audio-20261215/collect-hdmi-audio.sh <label>` (read-only). It now
also records the VoodooHDA sha, the gate, and the `VoodooHDA HDMI` log lines. The baseline is
`../hw-test-1215-0552-vhda-baseline/` (stock kext, codec #0 only, 2 engines).

## Verification
| Boot | Pass | Fail / meaning |
|---|---|---|
| 1 kext | `install-voodoohda.sh status`: OC/OCXE `85d8ebc6`. Speaker (Analog) + mic engines as in the baseline; sound plays; sleep/wake ok; no `VoodooHDA HDMI: late` lines | any audio regression: roll back. The rebuild is then not equivalent |
| 3 gate 1 | log `late codec probe enabled, mode 1`, then `late codec #2 (STATESTS 0x0004) id 0x8086281d, probing` (STATESTS value may vary) and `late probe done, channels 2 -> N`; getdump `Probing codec #2`, `setupIntelHdmi … vendor_verb`; speakers unchanged | no `late codec` line in 5 min: STATESTS never showed codec 2. Try gate 2. If gate 2 logs `TIMEOUT cad=2` every 2 s, the codec doesn't answer while A1 is on: a GPU-side power/wake problem, not VoodooHDA |
| 5 A2 + monitor | `HDMI engine pin=… presence=1 activated=1` (at probe or from the 10 s poll); Sound settings list the monitor; a tone plays | engine deferred: no presence/ELD from the GPU (see parent A2 checks) |

## Rollback
- Gate: `zsh install-voodoohda.sh gate-off`, then reboot.
- Kext: `zsh install-voodoohda.sh rollback`. This removes the boot-arg, restores the stock kext from
  `stock-installed-backup/` and checks sha `fa9cb9cc`. Reboot.
- If the system won't boot or has no sound: pick the **OCSAFE** or **OCGOP** profile in the OC picker (they keep the
  stock kext and have no gate). Then run `rollback` from macOS. Config backups are
  `~/hackintosh/backups/config-OC*-vhda-lateprobe-<ts>.plist`.
- Nothing touches /Library, /System, the Boot KC or DeviceProperties.

## Files
- `kext/VoodooHDA_BL.kext`: gated build, to install. `build/`: same bundle (build output). `build-pristine/`:
  unmodified rebuild, comparison only.
- `build-voodoohda-bl.sh`: CLT build. `Info.plist.installed`: copy of the installed Info.plist.
- `install-voodoohda.sh`: status / kext / gate 1|2 / gate-off / rollback (DRY=1).
- `src-patch/voodoohda-lateprobe-vs-b320ac9.patch`. `tools/cmp-disasm.py`: function-level disassembly comparison
  (read-only).
- `evidence/`: provenance, installed-vs-rebuild comparison, rebuild-vs-gated comparison. `SHA256SUMS`.

## References
- CloverHackyColor/VoodooHDA: https://github.com/CloverHackyColor/VoodooHDA. Commits b320ac9 and 4545ddc ("resolve
  Intel HDMI problem by DeeVeeDee"); release v3.7.1-alpha (CI asset).
- change-48/ALC256-ARROWLAKE-HDA (README: chris1111 BL build of VoodooHDA 3.7.0): https://github.com/change-48/ALC256-ARROWLAKE-HDA
- Linux `sound/pci/hda/patch_hdmi.c` (intel_haswell_enable_all_pins 0xf81/0x781, 0x8086281d) and
  `sound/hda/controllers/intel.c` (display power before codec probe): see the parent README references 2 and 4.
