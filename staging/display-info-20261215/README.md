# Internal panel shows as "12.3-inch (1600 × 1200)" — root cause and fix (2026-12-15)

Panel: CMN 0x148d (vendor 0xdae), 14.0" 1920x1200. EDID is correct (30x19 cm, DTD 1920x1200 @154.26 MHz, image 301x188 mm).
Stack: XeGfx core 216c87ee + XeGfxDisplay 0.5 (sha f231e044, class XeGfxIntelKMSFramebuffer — this is the live
framebuffer; XeGfxIntelFB is loaded but not driving the panel) + override DisplayProductID-148d.

## Root cause (proven on the live system, read-only)

Decoded userland mode table (`IOFBConfig`, evidence/iofbconfig-modes-before.txt) and CoreGraphics (evidence/cg-modes-before.txt):

1. **XeGfxDisplay hard-codes the physical size of its own modes to 340x220 mm** (a 16" panel):
   `src/NvGfx/kexts/XeGfxDisplay/src/XeGfxDisplay.cpp` buildMeasuredModeTable():
   `m->info.imageWidth = 340; m->info.imageHeight = 220;` ("EDID base block: 34 x 22 cm" — from another laptop).
   The driver already parsed the real EDID (boot log: `edid: 256 byte(s) ... CMN product 0x148d, 301x188 mm`)
   but the S3/M3d path never uses it. Mode 1 (1920x1200@60) and mode 3 (@40) report 340x220 mm,
   flags only Valid|Safe — **no kDisplayModeNativeFlag, no DefaultFlag**.
   → `CGDisplayScreenSize` = 341 x 219 mm (15.96") is mode 1's 340x220.
2. **The override's `target-default-ppmm` = 10.07** (a MacBook Retina value). With no native/default mode,
   IOGraphicsLib picks the default mode by pixels-per-mm closest to 10.07. The densest desktop mode is the
   4:3 **1600x1200 pillarboxed** into the 16:10 raster: IOGraphicsLib's aspect fix-up (IOFBSetImageSize) shrinks
   its image to 250x188 mm → 6.40 px/mm, beating native 1920/301 = 6.38 (and 1920/340 = 5.65). So mode
   0x8000103f (1600x1200, 250x188 mm) gets the Default flag (CG ioflags 0x207).
   **About This Mac shows the default mode: 1600 × 1200 and diag(250,188 mm) = 312.8 mm = 12.3".**
   tools/sim-default-mode.py reproduces exactly this pick from the live table.
3. **1920x1200 missing from the mode list**: every mode wider/taller than the 1600x1200 default is dropped from
   CG's list (built-in panel: nothing bigger than "default/native" is offered), so mode 1 is only reachable
   because it is the stored current mode (BetterDisplay set it). Also: the override's scale-resolutions carry
   setModeFlags 0x200000 (kDisplayModeValidForMirroringFlag = mirror-only in IOGraphicsLib), so those HiDPI
   entries never compete for the default (that's good; left unchanged).
4. Side finding (not fixed, harmless): the EDID-DTD modes 0x80001000/0x80001001 get nominal 0x0 because
   XeGfxDisplay's DT branch sets `nominalWidth = horizontalScaled` (0 for an unscaled timing), so they are unusable.
   Left alone on purpose: fixing it would make an EDID DT mode (rDefault +2) the default and route a mode set through
   the DT path, which is not tested for unscaled timings.
5. **BetterDisplay is not involved**: its prefs only mirror what macOS reports (defaultWidth 1600 / defaultHeight 1200,
   widthMillimeters 341.03 — the CG values; nativeWidth 2560x1600 is stale from an older build). No virtual screens,
   no EDID override, no mode overrides. IOGraphicsLib's own info dict (tools/dinfo.c) has the correct EDID size
   300x190 mm — it is not what CG/About This Mac use.
6. Saved WindowServer sets show an older boot where the same framebuffer's mode 1 had IOFlags 0x2000007
   (native|default) — consistent with "native flag present = correct default".

## Fix (two independent steps, one per boot)

| Step | What | Risk | Expected result |
|---|---|---|---|
| 1 | `override/DisplayProductID-148d`: same file minus `target-default-ppmm` (name, scale-resolutions, HiDPI unchanged) | userland file only | default = mode 1 → About This Mac "**(1920 × 1200)**", size still ~16" (driver's 340 mm). 1920x1200 back in the mode list. |
| 2 | `XeGfxDisplay.kext` 0.5.1 "PI1" + NVRAM `xegfx-disp-panelinfo=1` | info-only kext change, gated, default off | mode 1/3 report 301x188 mm + Native (mode 1 also Default) → "**14-inch (1920 × 1200)**", CGDisplayScreenSize ≈ 301x188 mm |

Model of the outcome (tools/sim-default-mode.py on the live table):
```
kext-PI1=False ppmm=10.07 -> 0x8000103f 1600x1200 250x188 mm = 12.3-inch   (today, matches About This Mac)
kext-PI1=False ppmm=None  -> 0x1 1920x1200 340x220 mm = 15.9-inch          (step 1)
kext-PI1=True  ppmm=any   -> 0x1 1920x1200 301x188 mm = 14.0-inch          (step 1+2)
```
The desktop stays 1920x1200 non-HiDPI at 60 Hz in all cases (the stored mode is mode 1, which becomes the default).
HiDPI sizes: the scale-resolutions list is untouched; the HiDPI default is not chosen because those entries are
mirror-only flagged.

### Proven vs speculative
- Proven: where 340x220 comes from (source + ioreg), where 250x188/12.3" comes from (IOGraphicsLib aspect fix-up,
  numbers match exactly), that 1600x1200 is the default-flagged mode, that BetterDisplay does not set it,
  that PI1 rebuilds bit-identically without the patch (f231e044) and adds no new imports.
- Model (strong, not runtime-tested): IOGraphicsLib's ppmm rule (reproduces today's pick); About This Mac using the
  default mode; 1920x1200 reappearing once it is the default. Not testable without root/logout.

## Install (user, sudo; one change per boot)
1. `sudo bash install-override.sh` → log out/in (or reboot) → `bash verify.sh`, check About This Mac.
2. Next boot: `sudo bash install-kext.sh` (backs up 0.5 to /var/db/display-info-20261215, rebuilds only the Aux KC,
   sets the gate) → reboot into the same "OpenCore XeGfx (HP)" entry → `bash verify.sh`
   (expect `XeGfxPanelInfo = 1`, version `0.5-m3d-pi1`, modes 0x1 flags 0x2000007 image 301x188, screenSize ≈ 301x188).

## Rollback
- Override: `sudo bash install-override.sh --rollback`, log out/in.
- Kext, fastest: `sudo bash install-kext.sh --gate-off`, reboot (PI1 then behaves exactly like 0.5).
- Kext, full: `sudo bash install-kext.sh --restore`, reboot (0.5 back, Aux KC rebuilt).
- If the panel does not come up after step 2: boot "OpenCore (HP macOS)"/safe entry, then `--restore`.

## Files / hashes
- XeGfxDisplay.kext/Contents/MacOS/XeGfxDisplay sha256 `aca207b0a309304e686631ea63625abd46e42e0f0bc0ec3d008f470cd8fa29ac` (0.5.1, PI1)
- Base: installed 0.5 `f231e044…` rebuilt identically from a copy at ~/hackintosh/src/display-info/
  (`KEXTROOT=$PWD/XeGfxDisplay bash tools/hp/build-xegfxdisplay.sh`, SDK MacOSX15.4, CLT clang). Patch: XeGfxDisplay-pi1.patch.
- override/DisplayProductID-148d (new), override/DisplayProductID-148d.installed-20261214 (copy of the live file).
- tools/: decode-iofbconfig.py, sim-default-mode.py, modes.swift (CG mode lister), dinfo.c (IODisplay info dict). SHA256SUMS.
