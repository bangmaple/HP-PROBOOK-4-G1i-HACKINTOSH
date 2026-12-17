# HDMI / USB-C DP audio on the HP ProBook 4 G1i (staged 2026-12-15, nothing installed)

## Summary
- **HDMI audio can't work end to end with what is installed today.** The GPU side is fixable, and this core
  fixes it behind a gate. The HDA side also needs a change to VoodooHDA, which is **not** built here (see "What is
  still missing").
- **AppleALC, `hda-gfx`/`onboard-1`/`no-hda-gfx` and the WhateverGreen connector-type rules do nothing on this machine.**
  They are AppleHDA plus Apple Intel framebuffer mechanisms. Tahoe has no AppleHDA (HP-NOTES: AppleALC removed for
  that reason), and the iGPU runs on XeGfx, not an Apple framebuffer. WhateverGreen's FAQ says digital audio needs
  `hda-gfx` *and* an HDMI `connector-type` in the Apple framebuffer [1]. Nothing here reads those values. So **no
  DeviceProperties change is staged**. `layout-id`/`voodoo-layout-id` = 97 on `PciRoot(0x0)/Pci(0x1f,0x3)` stay
  as they are (VoodooHDA uses them).
- **Separate finding, important:** the X1 HDMI mirror code in the installed core 743c6aac calls
  `intel_crtc_for_pipe()` without a prototype. The compiler treats the return value as `int`, so the 64-bit
  `struct intel_crtc *` gets cut to 32 bits (`callq _intel_crtc_for_pipe; testl %eax,%eax; ...; cltq` in
  `xg_display_hook.c.o`). With NVRAM `xegfx-disp-ext=1` (the staged compat-audit `extdisp-enable`), the next line
  dereferences that pointer. A kernel pointer (0xffffff80........) can't survive a 32-bit sign extension, so this
  is a page fault and **very likely a boot panic**. **Don't enable `xegfx-disp-ext` on 743c6aac.** The core here
  fixes it (`#include "intel_crtc.h"`: now `callq; testq %rax,%rax`). A scan of every overlay i915 source with
  `-Wimplicit-function-declaration` finds this as the only case.

## Hardware and current state (all read-only)
| Item | Evidence | Status |
|---|---|---|
| HDA controller | ioreg `HDAS@1F,3` `pci8086,7728`, class 040100, sub 103c:8dea | VoodooHDA_BL 3.7.0 (OC, sha fa9cb9cc) owns it; AppleHDA absent on Tahoe |
| Analog codec | VoodooHDA message buffer: `Probing codec #0 ... 0x10ec0236` | works (speaker + headset mic engines) |
| Intel display codec | Windows setupapi: `HDAUDIO\SUBFUNC_01&VEN_8086&DEV_281D` and `INTELAUDIO\SGPC_FUNC_01&VEN_8086&DEV_281D` (evidence/windows-hda-codecs.txt). 0x8086281D = "Meteor Lake HDMI", `patch_i915_adlp_hdmi` in Linux [2] | **exists**: Windows enumerates it |
| ... under macOS | `evidence/vhda-msgbuffer.txt` (tools/vhda-getdump reads VoodooHDA's own copy of its probe log, a read-only buffer): only `Probing codec #0`. VoodooHDA probes every STATESTS bit once, at start (`scanCodecs`, Parser.cpp), at ~1 s into boot | **not enumerated** |
| Display audio regs now (XeNative sel 18, evidence/xeregs-live-0428.txt) | PWR_WELL_CTL2 0x0003fc0f (PW1, PW2, PW_A..D on: XeGfx K1 never drops the INIT wakeref); AUD_FREQ_CNTRL 0x8010 (8T, 96 MHz BCLK = the i915 gen12 value); **AUD_PIN_BUF_CTL 0x00000000** (bit 31 AUD_PIN_BUF_ENABLE off); AUD_CHICKENBIT 0x4000 (codec-wake override off); AUD_PIN_ELD_CP_VLD 0 (no ELD, no output enable); AUD_TS_CDCLK M=60 N=1200 (CDCLK 480 MHz) | codec link buffer off, no ELD anywhere |
| XeGfx audio code | `intel_audio.c` is compiled, but `intel_audio_init`/`register` sit behind `kms_level >= 1 -> return` (overlay intel_display_driver.c) and are `#ifdef __linux__` no-ops in drm-kmod anyway. X1 commits pipe B with `force_audio = HDMI_AUDIO_OFF`. drm-kmod is Linux 6.14: `hsw_audio_codec_enable` no longer writes the hardware ELD buffer. It **invalidates** ELD and sends the ELD only through the audio component [3] | GPU side never enables audio |

## Root cause, as a chain (proven unless marked)
1. The iDisp codec is powered and clocked from the display engine. Linux's HDA driver therefore binds to i915's audio
   component and asks for display power before probing codecs ("display codec needs the power", hda_intel
   `azx_probe_continue`; `snd_hdac_set_codec_wakeup` around `azx_init_chip`) [4]. i915's `get_power` takes
   POWER_DOMAIN_AUDIO_PLAYBACK (PW2 on MTL/ARL), restores AUD_FREQ_CNTRL and sets AUD_PIN_BUF_ENABLE (display 10+).
   `codec_wake_override` toggles AUD_CHICKENBIT bit 15 [5][6]. On macOS nothing does any of this. Here
   AUD_PIN_BUF_CTL is 0 even now.
2. VoodooHDA scans the link once, at ~1 s. The XeGfx core loads from the Aux KC several seconds later. So even a
   GPU-side fix runs too late for the VoodooHDA that is installed. VoodooHDA keeps WAKEEN at 0 and has no codec
   hot-add.
3. Even with the codec on the link, VoodooHDA learns about a monitor only from pin sense and the ELD it reads over HDA
   verbs. i915 6.2+ stopped programming the hardware ELD buffer (Ville Syrjala, "Don't program the hardware ELD buffer
   on ilk+/hsw+") [3], and there is no component on macOS. So the ELD must be written to AUD_EDID_DATA again, as Linux
   6.1 did [7].
4. Linux's own HDMI codec driver for these Intel codecs refuses to run without the i915 binding ("requires i915
   binding", `alloc_intel_hdmi`) [2]. It also sets the Intel vendor verb 0x781 bit 0 (enable the 2nd/3rd pins and
   converters) and a port map. VoodooHDA doesn't know these codecs (it would show "Intel (Unknown)").
   *Speculative:* the converter/pin mapping will need Intel-specific handling there.

## What was built
`core/XeGfx.kext`: XeGfx core = installed 743c6aac + HDMI-audio gates A1/A2 + the X1 prototype fix.
- **sha256 `125f745db072e01abb044fd63b6e673c5713a2c9d7abbe25f5adefae48b490bb`**, built twice with the same sha.
  Info.plist and Resources (GuC/HuC/GSC) are byte-identical to the installed core. CFBundleVersion is not bumped,
  as for every M1 core: tell builds apart by sha. 458 imported symbols, the same set as 743c6aac (`nm -u` diff
  empty). link/kpi/shadow checks ok, `codesign -v` ok. It passes every marker check in `install-video-system.sh core`.
- **Reproducibility gate:** `~/hackintosh/src/hdmi-audio/NvGfx-hdmiaudio` is a `cp -Rc` copy of
  `~/hackintosh/src/NvGfx-gt1fix` (hp-gt1fix2 43cc777, tree clean, its out/ at 743c6aac), with the `.git` worktree
  link removed so no git state is shared. Unmodified, `bash build-hdmiaudio.sh --repro` printed
  **743c6aacd1c9...**, the installed core. NvGfx-gt1fix was not modified.
  Pristine copy for diffing: `~/hackintosh/src/hdmi-audio/NvGfx-hdmiaudio-pristine-gpu`.
- Patch: `src-patch/hdmiaudio-vs-743c6aac.patch` (4 files, +215/-9: xg_display_hook.c/.h, xg_i915_pm.c, xg_kext.cpp).
- Rebuild: `bash build-hdmiaudio.sh` (no sudo, no install, no KC).

### Gates (NVRAM `xegfx-disp-audio`, 4 bytes LE; only at `xegfx-disp-kms=3`, which is set)
| Value | Effect |
|---|---|
| absent / 0 | No audio register is touched. Same code paths as 743c6aac, except that the X1 path (only with `xegfx-disp-ext`) no longer truncates the crtc pointer |
| 1 (A1) | After the K2 eDP commit: holds an AUDIO_PLAYBACK display-power wakeref for the boot, sets AUD_FREQ_CNTRL to 0x8010 only if it differs, sets AUD_PIN_BUF_ENABLE, and pulses the codec wake signal (bit 15 clear / set / clear, 1-1.5 ms each). That is i915 `get_power` + `codec_wake_override`. Logs `XEGFX_DISP: audio: A1 before/after` with the registers. Re-applied after an S0ix resume (`xg_i915_pm_resume`). VoodooHDA keeps WAKEEN=0, so the wake pulse can't raise an HDA interrupt |
| 2 (A2) | A1, plus with `xegfx-disp-ext>=1` the X1 commit asks for audio (`force_audio = HDMI_AUDIO_AUTO`: i915 decides from the EDID, and its own `intel_audio_codec_enable` sets AUDIO_OUTPUT_ENABLE and AUD_CONFIG). The ELD i915 computed is then written to the transcoder's hardware ELD buffer and ELD valid is set (Linux 6.1 sequence). If i915 refuses the commit with audio, it retries without audio (the 743c6aac commit). Logs `audio: A2 X1 transcoder 1 hw ELD N bytes ...`. Also covers Type-C DP at `xegfx-disp-ext=2` (experimental) |

## What is still missing (needed before any sound comes out)
**Update 2026-12-15:** the VoodooHDA side is now built: see `voodoohda/README.md`. The source of the installed
kext was found (CloverHackyColor/VoodooHDA b320ac9, proven by a 16-byte diff against the project's CI build), and
a late codec probe is added behind boot-arg `vhda-lateprobe`. Items 2 (iDisp verb 0x781, ELD, pin D0/output) were
already in that source. The text below is the original analysis.

Original note: a VoodooHDA change, not built here. The installed VoodooHDA_BL 3.7.0 had no local source, and
`src/VoodooHDA-SOF` is a different (3.6.8-based) codebase. It needs:
1. **Late codec probe.** Either delay VoodooHDA's controller reset and codec scan until XeGfx has done A1 (for
   example wait up to ~30 s for an XeGfx-published resource/property, then fall back), or rescan STATESTS bit 2
   later and probe codec 2 then.
2. Intel iDisp handling: vendor verb 0xF81/0x781 bit 0 (all pins and converters), converter-to-pin selection,
   presence/ELD from pin sense plus `GET_HDMI_ELDD`, the HDMI audio infoframe (VoodooHDA already has a generic
   FreeBSD-hdaa HDMI path and an `hdaa_eld_handler` fallback for non-ATI codecs).
3. *Speculative:* sample rates other than 48 kHz may need N/CTS help from the GPU (Linux `sync_audio_rate`). A2
   leaves automatic N on.
Alternative to 1 (*speculative, not recommended*): unload and reload VoodooHDA after boot. It is OC-injected, and it
is unverified whether a Boot-KC kext can be reloaded.

## Proven vs speculative
- Proven: the codec exists (Windows); VoodooHDA saw only codec 0 this boot; VoodooHDA scans once at start;
  AUD_PIN_BUF_ENABLE is off; XeGfx never runs intel_audio init and forces X1 audio off; i915 6.14 doesn't
  write the hardware ELD; Tahoe has no AppleHDA, so AppleALC/hda-gfx are irrelevant; the 743c6aac X1 crtc
  pointer truncation (disassembly); the new core reproduces and links with the same imports.
- Speculative, not run on hardware: that A1 makes the codec answer on the link; that MTL/ARL still honours the
  hardware ELD buffer (Linux removed it as "not worth programming", not as missing hardware [3]); that the X1
  mirror itself works (never tested before either); that VoodooHDA can drive the codec once it is probed.

## Install (the user; one change per boot; nothing here was run)
0. Back up: the installed core is 743c6aac and is also staged at
   `~/hackintosh/usb/arc-xegfx/video/core-gt1fix2/XeGfx.kext`. `install-video-system.sh` keeps only its *first*
   saved core in /var/db, which may be older.
1. Core (gates off):
   ```
   rm -rf ~/hackintosh/usb/arc-xegfx/video-system/core/XeGfx.kext
   ditto ~/hackintosh/usb/hdmi-audio-20261215/core/XeGfx.kext ~/hackintosh/usb/arc-xegfx/video-system/core/XeGfx.kext
   shasum -a 256 ~/hackintosh/usb/arc-xegfx/video-system/core/XeGfx.kext/Contents/MacOS/XeGfx   # 125f745d...
   sudo bash ~/hackintosh/usb/arc-xegfx/install-video-system.sh core      # /L/E + Aux KC only; never the Boot KC
   ```
   Reboot. Expect the same behaviour as 743c6aac: desktop, GT1 decode (vtcheck2), sleep, speakers.
2. A1: `sudo nvram xegfx-disp-audio=%01%00%00%00`, then reboot.
3. HDMI monitor with speakers connected **before** power-on: `sudo nvram xegfx-disp-ext=%01%00%00%00`, then reboot
   (the first hardware test of the X1 mirror; only safe on this core).
4. A2: `sudo nvram xegfx-disp-audio=%02%00%00%00`, then reboot with the monitor connected.
After each boot: `zsh ~/hackintosh/usb/hdmi-audio-20261215/collect-hdmi-audio.sh <label>` (read-only).

## Verification / test plan
| Boot | Pass | Fail / meaning |
|---|---|---|
| 1 core | sha 125f745d in /L/E; `XeGfxAudioLevel`=0; xeregs identical to baseline (AUD_PIN_BUF_CTL 0); vtcheck2 HW yes; speakers ok | anything different: roll back |
| 2 A1 | log `audio: A1 after`; AUD_PIN_BUF_CTL bit 31 = 1; AUD_CHICKENBIT bit 15 = 0 again; speakers/headset unchanged; sleep/wake ok, with an `A1 resume` line after wake | VoodooHDA still lists only codec #0: **expected** (it scanned before XeGfx loaded). This boot proves A1 is harmless, not that HDMI audio works |
| 3 ext=1 | `X1 connector HDMI-A-1 ... edid 1`, `X1 commit ... -> 0`, the monitor mirrors | no picture: X1 problem, separate from audio; drop ext |
| 4 A2 | `X1 commit ... audio on (A2)`; `A2 X1 transcoder 1 hw ELD N bytes` with N >= 20 and sads >= 1; AUD_PIN_ELD_CP_VLD shows 0x50 for transcoder B (ELD valid bit 4 + output enable bit 6); AUD_CFG_B pixel-clock field set | `audio asked, i915 said no`: the monitor's EDID has no audio (DVI) or the ELD is empty |
| later, with a VoodooHDA late-probe build | getdump: `Probing codec #2`, codec ID 0x8086281d; a VoodooHDA HDMI engine; Sound settings show the monitor; a tone plays | — |

## Rollback
- Gates: `sudo nvram -d xegfx-disp-audio` (and `sudo nvram -d xegfx-disp-ext`), then reboot. Gate 0 = 743c6aac paths.
- Core: put 743c6aac back with step 1, using `~/hackintosh/usb/arc-xegfx/video/core-gt1fix2/XeGfx.kext` (check sha
  743c6aac...) instead. Never use install-video-system's `--off`: it restores an old core.
- Nothing touches OCBOOT, config.plist, DeviceProperties or the Boot KC.

## Files
- `core/XeGfx.kext`: the core variant. `SHA256SUMS`
- `build-hdmiaudio.sh`: build (`--repro` gate). `src-patch/hdmiaudio-vs-743c6aac.patch`
- `collect-hdmi-audio.sh`: read-only snapshot. `tools/vhda-getdump` (from VoodooHDA getdump2.c: maps VoodooHDA's
  read-only message buffer) and `tools/xeregread` (XeNative selector 18 BAR0 read)
- `evidence/`: VoodooHDA probe log, live audio registers, Windows codec log lines

## References
1. WhateverGreen, FAQ.IntelHD "Digital Audio (HDMI / DVI / DP)": https://github.com/acidanthera/WhateverGreen/blob/master/Manual/FAQ.IntelHD.en.md
2. Linux `sound/pci/hda/patch_hdmi.c` (v6.14): `intel_haswell_enable_all_pins` (0xf81/0x781), `alloc_intel_hdmi` "requires i915 binding", `patch_i915_adlp_hdmi`; 0x8086281d added in "ALSA: hda: MTL: add HD Audio PCI ID and HDMI codec vendor ID": https://raw.githubusercontent.com/torvalds/linux/v6.14/sound/pci/hda/patch_hdmi.c , https://lkml.rescloud.iu.edu/2206.2/03837.html
3. "drm/i915/audio: Don't program the hardware ELD buffer on ilk+/hsw+": https://lists.freedesktop.org/archives/intel-gfx/2023-January/317058.html , https://lists.freedesktop.org/archives/intel-gfx/2023-January/317059.html ; local drm-kmod 6.14 `intel_audio.c` (`hsw_audio_codec_enable`: "The audio componenent is used to convey the ELD instead using of the hardware ELD buffer")
4. Linux HDA Intel controller driver (`hda_intel_init_chip`, `azx_probe_continue` display power comment): https://raw.githubusercontent.com/torvalds/linux/master/sound/hda/controllers/intel.c
5. `include/drm/drm_audio_component.h` (get_power/put_power/codec_wake_override/sync_audio_rate/get_eld/pin_eld_notify): https://raw.githubusercontent.com/torvalds/linux/master/include/drm/drm_audio_component.h
6. Local drm-kmod 6.14 `intel_audio.c`: `i915_audio_component_get_power` (AUD_FREQ_CNTRL restore, AUD_PIN_BUF_ENABLE), `i915_audio_component_codec_wake_override`, `i915_audio_component_init` (AUD_FREQ_GEN12); `intel_display_power_map.c` (MTL: AUDIO_PLAYBACK in PW_2)
7. Linux v6.1 `intel_audio.c` `hsw_audio_codec_enable` (ELD address reset, AUD_EDID_DATA writes, AUDIO_ELD_VALID): https://raw.githubusercontent.com/torvalds/linux/v6.1/drivers/gpu/drm/i915/display/intel_audio.c
8. Kernel docs, Intel display audio: https://kernel.org/doc/html/latest/gpu/intel-display/audio.html
