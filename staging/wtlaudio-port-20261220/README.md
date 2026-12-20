# WTLAudio review (2026-12-20): one small hardening port, VoodooHDA_BL x3n (not installed)

## What WTLAudio is
- https://github.com/watchthelight-labs/WTLAudio (renamed from VoodooHDA-Legion), single branch `main`, 5 commits, last push 2026-11-26, BSD-2, no issues/PRs.
- Not AppleALC-like, not DMIC/SOF, not Arrow Lake-H: a 47-line `legion.patch` + `build.sh` that builds **CloverHackyColor/VoodooHDA @ beb415a** (3.7.0, **LE** variant: links the system IOAudioFamily, goes in /Library/Extensions) for a Lenovo Legion 5 15IAX10 (ALC257 behind Arrow Lake-**HX** 8086:7F50, layout 18).
- Lineage: same upstream as ours (VoodooHDA_BL x3m = CloverHackyColor b320ac9 + our x3k/x3l/x3m patches). Clone (untrusted, nothing run): ~/hackintosh/downloads/wtlaudio-20261220/repo. Per-commit verdicts: verdicts.tsv.
- Internal mic: it has none working ("detected, not tested"); it only credits VoodooHDA-SOF as a lead (we already have src/VoodooHDA-SOF; SOF/DMIC for Arrow Lake stays ArlDmic).

## Taken (x3n = x3m + 2 hunks of legion.patch + marker)
| Hunk | Taken | Why |
|---|---|---|
| mixer bound check: `audioCtlOssMixerSet` + `changeSliderValue` reject `dev/sliderNum >= SOUND_MIXER_NRDEVICES` | yes | our tree has the same hole: user client SetMixer (VoodooHDADevice.cpp ~1723) passes an unchecked 0..255 byte into `pcmDevice->left[dev]/right[dev]` (25 slots) = ~230-byte kernel OOB write. All internal callers pass valid OSS devs, so no behaviour change. |
| `setMath`: `!engine->mChannel` early return | yes | same null deref via the SetMath user-client action |
| marker `wtlaudio-port-20261220` | yes | byte-search proof |
- User-visible effect: none in normal use (hardening only; speaker/mic/LED/sleep behaviour unchanged). It does not fix the open items (battery speaker overload, USB audio, crackle).
- Skipped: LayoutId-before-PCI-layout-id (we already fall back to plist LayoutId and set voodoo-layout-id=97, which wins; reordering adds risk); build.sh Info.plist edits (LE, 7F50-only match, layout 18 are Legion-specific); CI/readme/docs commits.

## Option, not done: WTLAudio's LE variant vs our BL
- LE links the system `com.apple.iokit.IOAudioFamily` instead of compiling Apple's in. That is the only thing in this repo that touches our known-open "USB audio blocked by VoodooHDA's bundled IOAudioFamily". Evidence for: their README states the BL duplicate class names clash with Apple's IOAudioFamily on Tahoe. Evidence against/unknown: their LE needs /Library/Extensions + SIP allowing unsigned kexts + AuxKC rebuild (`csr-active-config 0x0A43`), which our OCXE/no-/Library rules rule out; whether OC can inject an LE kext that resolves IOAudioFamily from the kernel collection on this Intel box is untested. Nothing to swap; WTLAudio adds no approach beyond the stock upstream LE project. Decision on USB audio stays with the owner.

## Build / proof
- Reproducible: `bash build.sh /tmp/a` and `/tmp/b` (via taskpolicy -b nice -n 20) both give **14f72edd5e8046c37cf233a4b2d1c15908ea0ca13e7f50f36b3bf307b14cac01** (kext/VoodooHDA_BL.kext/Contents/MacOS/VoodooHDA_BL, 690288 B, CFBundleVersion 3.7.4, ad-hoc signed).
- Gate: the same pipeline without the port patch rebuilds x3m **51560e47** exactly; it equals the installed OC+OCXE binary.
- Byte-search: `wtlaudio-port-20261220` present once. MH_KEXT_BUNDLE, NOUNDEFS. `nm -u` identical to x3m (evidence/undefined.txt), no rendezvous/cpus_call/mp_ imports.
- `kmutil print-diagnostics -p`: "Dependencies: OK"; only complaints are root-ownership/ad-hoc signature of a user-owned copy (same for x3m).
- NOT tested: load on the machine, SetMixer rejection at runtime, any audio path (no audio load tests by rule).

## Install (one change per boot, user runs; no sudo)
1. `zsh install.sh status` (expects x3m in OC and OCXE; refuses otherwise)
2. `zsh install.sh kext` (backs up to ~/hackintosh/backups/wtlaudio-port-<ts>, copies x3n into OC + OCXE, ocvalidate), reboot.
3. Check: `kextstat -l -b org.voodoo.driver.VoodooHDA` shows 3.7.4; speakers/mic/LED as before.
Risk: low; two added comparisons and a null check, same imports; a bad kext would only cost audio.
## Rollback
`zsh rollback.sh` (refuses unless both profiles hold x3n; restores x3m 51560e47 from usb/micmute-led-20261217/kext), reboot. OCGOP/OCSAFE profiles are untouched.
