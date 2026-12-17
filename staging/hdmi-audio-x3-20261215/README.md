# hdmi-audio-x3-20261215: HDMI audio to the DELL U2419HC on the X3 extended display (staged, NOTHING installed)

Target: sound from the DELL's audio out on HDMI-A-1 (DDI B, pipe B, transcoder B). The display is extended on X3 (core
afac5f62, XeGfxDisplay 0.6.2, XeGfxAccel 0.1.12, AGDC). This builds on `usb/hdmi-audio-20261215` (A1/A2 core gates,
VoodooHDA late probe). That work was done for the X1 mirror and was never run on hardware.

> **Update 12-16 (supersedes the merge note):** this kit no longer installs or restores a core. The audio patch is
> patch 23 of `~/hackintosh/usb/extdisp-extend-20261215`, and every core it builds carries it: **c06d7fce** (core-x4,
> installed), 0fa8f707 (core-merged rebuilt), 38354209 (core-x3p), a7f550ca. `core` now only checks this, and `audio
> 1|2|3` accepts these cores. Core rollback belongs to the display kit; `audio off` turns the audio code off.
> SHA256SUMS covers only this kit's own files.
> **X4 check (source of c06d7fce, `src/extdisp-extend/x4-core`):** the setup loop commits each external pipe (B = HDMI-A-1,
> C = the USB-C DP connector when `xegfx-disp-ext >= 2`) with audio at level >= 2 and then writes that transcoder's
> hardware ELD (`xg_audio_ext_eld`, ELD bytes kept per X4 instance). The hotplug replug, set_mode and S0ix resume paths
> also re-commit with audio and rewrite the ELD per instance. DP is handled by i915 itself (audio from the EDID, DP audio
> config); the hardware ELD write does not depend on the port type. VoodooHDA scans device entries 0..3 on every Intel pin,
> which covers transcoder B on pin 0x06 and transcoder C on the Type-C pin. No core change is needed for two sinks.
> Expect two HDMI/DP engines (DELL, LG) if both monitors report audio in their EDID.

## Findings

| # | Finding | Status |
|---|---|---|
| 1 | The HDA controller is `HDAS@1F,3` 8086:7728. VoodooHDA_BL 3.7.0 (fa9cb9cc, Info.plist 4100fd34 AllowMSI=false) enumerated **only codec #0 (Realtek 0x10ec0236)** this boot (`evidence-x3-baseline-2240/vhda-codecs.txt`). The Intel display codec is 8086:281D at codec address 2. Windows enumerates it. Linux calls it "Meteor Lake HDMI", `patch_i915_adlp_hdmi` | proven |
| 2 | Display audio registers now (xeregread): PWR_WELL_CTL2 0x3fc0f (PW2 on), AUD_FREQ_CNTRL 0x8010 (BCLK 96 MHz), **AUD_PIN_BUF_CTL 0** (iDisp pin buffer off), AUD_CHICKENBIT 0x4000, **AUD_PIN_ELD_CP_VLD 0** (no presence or ELD on any transcoder), AUD_TS_CDCLK N 0x1b0, i.e. **CDCLK 172.8 MHz** (CDCLK_CTL 0x380158). TRANS_DDI_FUNC_CTL_B 0x90030006 is HDMI mode on DDI B (not DVI), so the HDMI link itself can carry audio | proven |
| 3 | **CDCLK 172.8 MHz is below the BSpec minimum for display audio** ("CD clock must be at least twice the Azalia BCLK" = 192 MHz). i915 applies that minimum only to a crtc whose state has audio (`intel_audio_min_cdclk`). With eDP only, or with the X3 commit made with audio off as now, nothing raises it. (At 04:28 with an older core it was 480 MHz.) | proven (source + regs); effect on codec enumeration speculative |
| 4 | The installed core afac5f62 **already contains** A1/A2 for the X3 path: `xg_kms_ext_setup` commits pipe B with `force_audio AUTO` at level ≥2, then writes the transcoder's hardware ELD and sets ELD valid + output enable (Linux ≤6.1 sequence; i915 6.14 dropped it for the audio component). A1 (AUDIO_PLAYBACK power, AUD_PIN_BUF_ENABLE, codec-wake pulse) runs just before. NVRAM `xegfx-disp-audio` is **absent**, so none of it ran | proven (source + strings) |
| 5 | Gaps in afac5f62's A2 for X3: (a) `X3 set_mode` re-commits with audio, but `hsw_audio_codec_enable` then **invalidates the ELD** and the ELD was not rewritten, so a resolution change from System Settings would leave the codec with presence but no ELD; (b) the only codec-wake pulse happens before the audio commit raises CDCLK; (c) there is no codec-wake interface for the HDA side. Linux holds `codec_wake_override` asserted around the HDA controller reset (`hda_intel_init_chip`) | proven (source) |
| 6 | VoodooHDA b320ac9 (the source of the installed binary, proven earlier) already handles Intel 0x281D: vendor verb 0x781 (all pins/converters), 10 s presence poll, D0 before a stream, ELD via `GET_HDMI_ELDD`, infoframe. But **it scans STATESTS once, ~1 s into boot**, about 9 s before XeGfx loads (X1/X3 commit at boot+9.9 s this boot). It never uses **Device Select** (verb 0x735). On ADL-P/MTL/ARL every iDisp pin has **4 device entries** (Linux `patch_i915_tgl_hdmi` dev_num 4, `codec->dp_mst = true`). Pin for DDI B = NID 0x06 (Linux port map {4,6,8,0xa,0xb,…}) | proven (source) |
| 7 | **The staged late-probe kext 85d8ebc6 carries the OLD Info.plist (AllowMSI=true, 8e75f454).** Installing it as staged would bring back the coreaudiod 36-54% CPU stall that AllowMSI=false fixed. The kext staged here uses the installed plist 4100fd34 | proven (plist diff) |
| 8 | AppleALC / `hda-gfx` / WhateverGreen connector rules do not apply: Tahoe has no AppleHDA, and the display is XeGfx, not an Apple framebuffer. There is no DeviceProperties change. OCSAFE/OCGOP still hold the AllowMSI=true plist (8e75f454) | proven |

### The chain (Linux MTL/ARL vs. here)
Linux steps:
1. i915 powers AUDIO_PLAYBACK (PW2), restores AUD_FREQ_CNTRL, sets AUD_PIN_BUF_ENABLE (`get_power`).
2. hda_intel asserts `codec_wake_override` and turns off CGCTL MISCBDCGE, then resets the HDA link. STATESTS now shows codec 2, which `patch_i915_adlp_hdmi` probes.
3. At modeset, i915 `intel_audio_codec_enable` sets AUDIO_OUTPUT_ENABLE, sets AUD_CONFIG N/CTS, and hands the ELD over the audio component (pipe → device entry).
4. CDCLK ≥ 192 MHz is guaranteed by `intel_audio_min_cdclk`.

Here:
1. **A1** (core) does step 1.
2. **VoodooHDA mode 3** does the link reset + CGCTL, with the wake override held through the new core call `xgAudioCodecWake`. Mode 1/2 just poll STATESTS / probe address 2. A sleep/wake also re-arms the probe (a wake is a link reset).
3. **A2** (core) commits with audio and writes the hardware ELD + ELD valid instead of the component.
4. **A3** (new core) holds CDCLK ≥ 192 MHz. The A2 commit also raises it, because that crtc now has audio.
5. **VoodooHDA** scans device entries 0..3 for presence and keeps the one it finds selected. Its existing Intel HDMI path then reads the ELD, picks the converter, writes the infoframe and creates the engine.

## What is staged

| file | sha256 | what |
|---|---|---|
| `core/XeGfx.kext` | **3fa2fd321b9763d5e824cc82aac2d8d67b84c8c4061538ec2de5576d60d43cd6** (UUID B5AD1155-7C26-3449-BA5D-16F264D5DAE2) | installed afac5f62 + `patches/22`, with patch 20 (fastclose) applied **last** |
| `voodoohda/kext/VoodooHDA_BL.kext` | **e14145093053e63776d72cd616c13287e394c5bd7efb5ea5305c6515174f8447**, Info.plist 4100fd34 (= installed, AllowMSI=false) | b320ac9 + late probe (85d8ebc6 code) + x3 changes |
| `rollback/XeGfx.kext` | afac5f62… | the installed core, for `core-restore` |
| `install-hdmi-audio-x3.sh`, `collect-hdmi-audio-x3.sh`, `build-core.sh`, `voodoohda/build-voodoohda-bl.sh` | `SHA256SUMS` | install/rollback, read-only snapshot, reproducible builds |

### Core patch 22 (`patches/22-xegfx-core-hdmi-audio-x3.patch`, xg_display_hook.c + xg_kext.cpp)
All of it is behind NVRAM `xegfx-disp-audio` (key absent = afac5f62 code paths):
- **Level 3 (A3)** = A2 + `force_min_cdclk = 2 × 96000`, one internal atomic commit (i915's `glk_force_audio_cdclk` without the GLK check). It is global state, so it survives later commits and S0ix. Log: `audio: A3 cdclk >= 192 MHz (2 x BCLK): 172800 -> N kHz, commit 0`.
- After each hardware ELD write (X3 setup, set_mode, resume), the codec-wake pulse is repeated.
- `X3 set_mode` with audio rewrites the ELD. Log: `audio: A2 X3 set_mode: ELD rewritten`.
- `XeGfxResident::callPlatformFunction("xgAudioCodecWake", enable)` = i915 `codec_wake_override`. It works only after A1 has powered the codec, otherwise it returns NotReady. Log: `audio: codec wake override on/off (HDA driver request)`.
- The key is clamped to 0..3. afac5f62 clamps 3 to 2.

**Build gates (`build-core.sh`):** 5b1869b3 → 2edff6a7 → 2edff6a7 (overlay move) → **afac5f62 (+20, the installed core, byte-identical)**. Then 20 is reverted, 22 is applied, and 20 is applied again **last**. Two builds, with the changed objects (xg_display_hook, i915_driver, xg_kext) deleted before each, give the same sha 3fa2fd32. Other checks:
- `nm -u` is identical to the installed core.
- Info.plist and the GuC/HuC/GSC resources are byte-identical.
- `codesign -v` passes.
- All `install-video-system.sh` markers plus the X2/X3/fastclose/audio markers are present.
- `intel_first_crtc` returns into `testq %rax` (no pointer truncation).

### VoodooHDA x3 (`voodoohda/src-patch/voodoohda-x3-vs-lateprobe-85d8ebc6.patch`; full diff vs b320ac9 alongside)
Everything is gated by boot-arg `vhda-lateprobe=N`. Without it, the only difference from stock is one extra assignment in resume.
- **Mode 1:** STATESTS poll every 2 s for 5 min.
- **Mode 2:** mode 1 + a direct probe of address 2.
- **Mode 3:** mode 2 + up to **2 link resets** (at 30 s, then 90 s later) while the display codec is still missing, **only when no stream is running**. Each reset is the suspend+resume sequence that sleep/wake already uses, wrapped in the core's wake override (`xgAudioCodecWake`) and with CGCTL bit 6 off, as Linux does. Log: `VoodooHDA HDMI: relink done (STATESTS before … after …, codec wake override held|refused|unavailable …)`.
- **Device entries:** when an Intel pin shows no presence on its current entry, the code tries entries 0..3, keeps the one with presence selected, and logs `sink on device entry N`. Before each HDMI stream it re-selects the entry, which resets to 0 after a wake, and re-applies the pin's converter selection, which is per entry.
- **Wake re-arm:** after a sleep/wake, if no Intel codec is probed yet, the probe window reopens for 60 s.
- **Fix:** `resume()` no longer leaves mLock held when the controller reset fails. This is gated; stock deadlocks there.
- **Build:** gate first. The unmodified copy rebuilds 85d8ebc6 exactly with the old plist. With the installed plist the code is identical and only the ad-hoc signature bytes differ. The x3 build was done twice with the same sha e1414509. Imports = the installed set + `IOService::copyMatchingService` + `IOPCIDevice::extendedConfigRead32/Write32` (IOPCIFamily, already a listed library). The only new warnings are `-Wsign-conversion`, as in the existing code.

## Install / test: the user runs these, ONE change per boot, HDMI monitor connected before power-on
Profile: OCXE or OC (both get the same changes). Run the collector after every boot:
`zsh ~/hackintosh/usb/hdmi-audio-x3-20261215/collect-hdmi-audio-x3.sh <label>`

| Boot | Command | Expect (pass) |
|---|---|---|
| 1 | `zsh install-hdmi-audio-x3.sh vhda-kext` | `status`: OC/OCXE e1414509, plist 4100fd34. Speakers, headset mic, volume keys, sleep/wake as now; coreaudiod ~0% CPU; no `VoodooHDA HDMI: late` lines |
| 2 | `sudo zsh install-hdmi-audio-x3.sh audio 2` (works on the **installed** afac5f62) | log `A2 display audio armed`, `audio: A1 after`, `X1 commit HDMI-A-1 pipe B … audio on (A2)`, `X3 extend ON`, `audio: A2 X1 transcoder 1 hw ELD N bytes (… sads ≥1, conn HDMI)`. Regs: AUD_PIN_BUF_CTL bit 31 set; **AUD_PIN_ELD_CP_VLD has 0x50** (transcoder B ELD valid + output enable); CDCLK ≥ 192 MHz (AUD_TS_CDCLK N ≥ 0x1e0). DELL extended desktop unchanged. VoodooHDA still codec #0 only (expected: no gate yet) |
| 3 | `zsh install-hdmi-audio-x3.sh vhda-gate 2` | log `late codec probe enabled, mode 2`, then `late codec #2 … id 0x8086281d, probing`, `late probe done, channels 2 -> N, HDMI engines ≥1`; then `sink on device entry k` and/or `HDMI engine … activated`. Sound settings list a DELL/HDMI output. **Play a tone on it.** If it works, stop here |
| 4 (if 3 has no codec #2, or `TIMEOUT cad=2` every 2 s) | (no core step: c06d7fce already has A3) | — |
| 5 | `sudo zsh install-hdmi-audio-x3.sh audio 3` | + `audio: A3 cdclk >= 192 MHz … commit 0`; eDP and DELL unchanged |
| 6 | `zsh install-hdmi-audio-x3.sh vhda-gate 3` | about 31 s after boot: `relink done (… codec wake override held …)`, then `late codec #2 …`. A short pop on the speakers at the relink is possible. If a stream is playing: `relink waits` until it stops |
| any | sleep once, then wake | with any gate on and no Intel codec yet: `resume: STATESTS 0x…, late probe re-armed`; codec #2 may appear after the wake |

## Rollback
- VoodooHDA gate only: `zsh install-hdmi-audio-x3.sh vhda-gate off`, then reboot.
- VoodooHDA kext: `zsh install-hdmi-audio-x3.sh vhda-rollback`. It removes the boot-arg, restores the backed-up fa9cb9cc + 4100fd34 from `voodoohda/installed-backup/` and checks the sha. Config backups: `~/hackintosh/backups/config-OC*-hdmi-audio-x3-<ts>.plist`.
- Core audio levels: `sudo zsh install-hdmi-audio-x3.sh audio off`, then reboot.
- Core: `sudo zsh install-hdmi-audio-x3.sh core-restore`. It reinstalls afac5f62 from `rollback/` (Aux KC), deletes the key and saves the replaced video-system core in `/var/db/hp-xegfx-hdmi-audio-x3/`.
- Won't boot, or no sound at all: pick **OCSAFE** or **OCGOP** in the OC picker (stock VoodooHDA, no gate; their plist still has AllowMSI=true). Or clear the key from Recovery with `nvram -d xegfx-disp-audio`. Then run the rollback commands.
- Nothing touches the Boot KC, DeviceProperties, /System, OCSAFE or OCGOP.

## Proven vs speculative
- **Proven:**
  - findings 1-8;
  - both builds reproducible and gated from known shas;
  - the gate-off paths are equal to installed behaviour by source inspection (core: every new path needs level ≥1/3 or `gXgAudioPowered`; VoodooHDA: every new path needs `mLateProbeMode`);
  - `DRY=1 vhda-gate 3` passes ocvalidate on temp copies of the OC and OCXE configs.
- **Speculative, never run on this hardware:**
  - that A1 + CDCLK ≥192 MHz + a link reset (or the wake pulse) makes codec 2 answer on the link;
  - that MTL/ARL still feeds the codec from the **hardware ELD buffer** (Linux stopped writing it in 6.2 because the component carries the ELD, not because the hardware lost it);
  - which device entry the SST HDMI sink shows up on (handled by scanning 0..3);
  - that VoodooHDA's Intel HDMI stream path produces sound on 281D;
  - 44.1 kHz N/CTS (A2 leaves automatic N on; Linux's `sync_audio_rate` is not reproduced; 48 kHz is the safe test rate).

## Risks
- **A2/A3 add a CDCLK change at boot.** Pipe A could blink or underrun. The X2 health check and rollback cover the external commit; A3 is a separate commit with no health check, so A3 is only step 5. If the panel misbehaves: `audio 2` or `audio off`.
- **Mode 3 relink resets the whole HDA link**, including the Realtek codec, about 30 s after boot. The analog engines are restored by the sleep/wake path. There is a ~1 ms window between the reset and the restore where a starting stream could stall; recovery is to replay or switch outputs. It is skipped while any stream runs.
- VoodooHDA late engines are added at runtime (never done before with this kext). A failure shows up as no HDMI device, not a crash. Resume with a late codec that disappears skips its restore.
- **Hotplug is not supported.** The DELL must be connected at boot (X3 limitation). An unplug leaves a phantom device.
- The audio commit makes `has_audio` part of the pipe B state. If i915 refuses it, the code falls back to the audio-off commit (afac5f62 behaviour), with a log line.

## Files
- `patches/22-…patch` + `patches/SHA256SUMS`; source tree: `~/hackintosh/src/hdmi-audio-x3/core-build/NvGfx-hdmiaudio-x3` (rebuilt by `build-core.sh`; `--prep` leaves it at gate 3 for editing); patch pairs in `~/hackintosh/src/hdmi-audio-x3/p22-{a,b}`.
- VoodooHDA source: `~/hackintosh/src/hdmi-audio-x3/VoodooHDA` (copy of the late-probe tree + x3). Build: `SRC=~/hackintosh/src/hdmi-audio-x3/VoodooHDA OUT=<dir> PLIST=voodoohda/Info.plist.installed-msioff bash voodoohda/build-voodoohda-bl.sh`.
- `evidence-x3-baseline-2240/`: this boot (22:32), before any change.
- Linux reference used: `~/hackintosh/downloads/linux-patch-hdmi-20261215/` (v6.14 `patch_hdmi.c`, `hda_codec.c`).
