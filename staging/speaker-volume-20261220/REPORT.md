# Speaker volume (HP ProBook 4 G1i 14, ALC236 103c:8dea) -> VoodooHDA 3.7.5d4

## Identity
- Codec: Realtek ALC236 (0x10ec0236), cad0, PCI SSID 103c:8dea on Intel HDA 8086:7728 (HDAS@1F,3). Source: usb/hdmi-audio-20261215/evidence/vhda-msgbuffer.txt, live ioreg.
- Speaker: pin 0x14 (cfg 0x90170110, Info.plist NodesToPatch makes 0x90170112), analog line out, EAPD, pin amp is mute-only, single path to DAC 0x02. Widgets 0x15-0x17 are vendor widgets, not pins: no second/bass speaker pin.
- NO smart amp: no CSC3551/CSC3556/TIAS2781/CLSA/10EC1318 in DSDT/SSDTs or ioreg. The only 10EC1308/INT34C2 devices (dsdt.dsl 57633-58085) are Intel reference I2S nodes gated off (not present in ioreg). RTKC@1 is just the HDA codec node (dsdt.dsl 58125). HDAS has IDA/SNDW SoundWire controller nodes with no peripheral. The speaker is a plain analog external amp driven by the codec (EAPD).

## Linux quirk
- No SND_PCI_QUIRK for 0x103c:0x8dea in sound alc269.c (torvalds master fetched 2026-12-17, local copy downloads/linux-alc269-20261217/alc269.c). Neighbours: 8dec/8ded/8dee/8def/8df0/8df1/8dfc/8dfe = ALC236_FIXUP_HP_GPIO_LED (mute-LED only), 8dfb/8dfd/8e0d = ALC236_FIXUP_HP_MUTE_LED_MICMUTE_VREF; 8de8/8de9 = ALC245_FIXUP_TAS2781_SPI_2 (different codec). So Linux treats this machine with the generic parser + alc256_init; none of those fixups touch speaker gain/routing (alc285_fixup_hp_gpio_amp_init coef 0x65 is ALC285 only).
  - https://github.com/torvalds/linux/blob/master/sound/hda/codecs/realtek/alc269.c (older path: sound/pci/hda/patch_realtek.c)
- Web search: search MCP down, DDG/bugzilla bot-walled, GitHub issue search returned nothing relevant for "ProBook 4 G1i"/103c:8dea. No community report found; findings rest on code and live state.

## Current VoodooHDA state (live ioreg, d2)
- DAC amp 0x57 = step 87 = 0 dB (the codec maximum, 0.75 dB/step, range -65.25..0), pin amp unmuted, EAPD on, engine volume 100/100, MixerValues PCM 95, Boost=1 (integer multiplier, x1). coef 0x46/0x57/0x45/0x1b/0x49 set as Linux alc256_init does.
- => The hardware gain path is already at its designed maximum; there is no missing amp-enable/COEF/GPIO/DAC-routing quirk to apply, and increasing codec gain is not possible (no steps above 0 dB). A hardware-side "fix" does not exist.

## Root cause
The macOS output signal reaches the DAC at only what the mix delivers (typical program is -10..-14 dBFS RMS, peaks well below full scale) with no loudness processing; Windows on this HP uses the Realtek/Waves audio DSP (loudness EQ + limiter) that macOS/VoodooHDA lacks. Headroom exists only in the digital domain.

## Change (VoodooHDA 3.7.5d4 = d3 + src-patch/voodoohda-d4-vs-d3.patch)
Internal-speaker-only stage in tranc/AppleAudioClip.cpp clipOutputSamples (before the existing Boost):
1. +6 dB digital gain (plist `SpeakerGainHalfDB` = 12, units 0.5 dB, hard cap 18 = +9 dB in code; 0 = feature off, bit-identical to d3).
2. 150 Hz 2x one-pole high-pass (12 dB/oct; -11 dB at 60 Hz): small laptop drivers can't reproduce sub-bass; it only eats headroom and over-excurses the cone.
3. Linked peak limiter, ceiling -0.5 dBFS (0.944), instant attack, 120 ms release, plus hard clamp: the DAC never sees more than the full-scale signal the path takes at max volume today (no gain beyond design; loudness is raised via lower crest factor, not higher peak).
Applies only when the engine port name is "Internal Macbook Speaker"/"Speaker" (headphones, HDMI, soft-volume engines bypassed). Offline sine test of the exact DSP: peak out <= 0.944 for all inputs; 1 kHz at -20 dBFS gains +5.6 dB; 60 Hz -11 dB.
Also includes d3 (cad=2 TIMEOUT fix), so d4 supersedes d3 and d2.
Tuning: edit `SpeakerGainHalfDB` in /Library/Extensions/VoodooHDA.kext/Contents/Info.plist and rebuild the Aux KC (or ask for a rebuild); 8 = +4 dB, 6 = +3 dB. If distortion at max, lower it.

## Build / checks
- build.sh reproduces from the original source tree + 6 patches (d3 rebuilt reproducibly to fd033ba3, confirming same toolchain). d4 binary sha256 09e0cc48a3009a9a8f3f47a8bc8d56cca0ce830b5a0b31fe962c03202a627fba. Info.plist 268382ff...; CFBundleVersion 3.7.5d4.
- `kmutil print-diagnostics -p kext/VoodooHDA.kext`: Dependencies OK; only complaints are the staged-copy ownership (501:20) and ad-hoc signature, same as d3/d2 staging (fixed by the installer's chown).
- install-d4.sh: bash -n OK, NOT run. Accepts installed VoodooHDA = d2 or d3 or d4; checks XeGfx 0.0.53/54/55, XeGfxDisplay 0.7.13, XeGfxAccel 0.1.29, macOS 25G*; backup /var/db/hp-vhda-d4-20261220 (Aux KC + old kext); Aux KC built to /private/tmp/AuxKC.d4 and swapped in only if kmutil inspect shows all four expected versions (VoodooHDA 3.7.5d4); rollback restores kext + Aux KC.
- SHA256SUMS in this dir.

## User commands
    cd ~/hackintosh/usb/speaker-volume-20261220 && shasum -a 256 -c SHA256SUMS
    sudo bash install-d4.sh install     # then reboot
    sudo bash install-d4.sh rollback    # if anything is wrong, then reboot

## Safe listening test (no stress/load)
1. System volume ~25%, play speech/music you know; raise slowly to max over ~10 s. Listen for crackle/buzz/rattle; if any, immediately drop the volume and report.
2. Compare to d3 (rollback) at the same slider position: expect clearly louder speech/midrange (~+5 dB), thinner bass (intended).
3. Do not play test tones/sweeps/bass-heavy content at max; do not test on battery (known unrelated overload issue from CPU starvation of coreaudiod).
4. Headphones and HDMI should be unchanged (check quickly at low volume).

## Not built / assessed
Smart-amp driver: not needed (no I2C/SPI amp exists). No third-party software installed. Other on-machine options (Boost integer, coreaudio EQ/limiter) exist but Boost x2 hard clips with no limiter, so not used.
