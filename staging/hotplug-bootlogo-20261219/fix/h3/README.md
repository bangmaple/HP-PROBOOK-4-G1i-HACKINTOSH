# H3: a rotated external keeps its full mode list -- STAGED, NOT INSTALLED, UNPROVEN ON HARDWARE
Binary: display/XeGfxDisplay.kext (0.7.6), sha in SHA256SUMS. Built twice from a copy of the h2 tree: identical binary,
Info.plist and CodeResources. `codesign -v` ok (ad-hoc). Marker "hotplug-h3" and sysctl name in the binary. Imports identical
to H2 (nm -u diff empty); 0 mp_rendezvous/mp_cpus_call. Build: KEXTROOT=<tree>/XeGfxDisplay src/display-info/tools/hp/build-xegfxdisplay.sh.
Base: H2 045d1a06 (install.sh also accepts H1 462a5eab and a2df8e78). Patch vs h2: patches/H3-xegfxdisplay-rot-modes.patch.

## Symptom
After rotating the Dell U2419HC 90 deg, System Settings > Displays lists only the Built-in Display. CoreGraphics shows the Dell with ONE
mode (1080x1920@60, id 0x80003000); unrotated it had about 20.

## Root cause (source reading; the IOGraphicsLib side is closed source)
- Unrotated, the ~20 modes are our own rasters (XeGfxExtDisplay.cpp buildModes -> fModes, one per EDID/core mode; getDisplayModes
  :408). Scaled sizes are never offered: rotTimingOk :918-921 rejects them ("scaling (only rotation is offered)").
- Rotating sets IOFBTransform. IOGraphicsLib then lists only transformed modes (X7b comment in getCurrentDisplayMode) and builds
  scaler timings only on the native raster (every validate line is 1920x1080). rotTimingOk :917-918 accepts only the exact swapped
  raster, so setDetailedTimings (:966, "3 offered, 3 kept") keeps just 1080x1920. getDisplayModeCount/getDisplayModes return
  fModeCount + fNRotDT, and the 19 other rasters have no rotated twin, so the list collapses to 1 mode and the Displays pane drops it.
- The rest of the stack already handles a rotated mode on any raster: setDisplayMode switches to base fRotBase[k] and sets fRot,
  getPixelInformation swaps the logical desktop, the accel rotates (X7b). Only the list was missing.

## Fix (XeGfxExtDisplay.cpp setDetailedTimings, after the loop)
When IOGraphicsLib has offered at least one rotated timing, every raster in fModes without a rotated twin gets one: fModes[i].dt with
the offered timing's scalerFlags, scaled size = swapped raster (not swapped for 180), id 0x7e000000|rot<<8|(i+1) (driver range, no
clash with 0x8xxxxxxx or fModes ids). Each is run through rotTimingOk, so nothing the validator refuses is offered. kMaxRotDT 32 -> 64.
Unrotated lists are unchanged (no rotated timing, nothing synthesized). Scanout, planes and accel untouched.
Log: "setDetailedTimings: ... (N rotated, M synthesized per raster: hotplug-h3)".
Off switch (root writes, default 1): debug.xegfxdisplay_rot_modes=0, then rotate again. (Never touch debug.arlhwp.*.)

## Proven vs speculative
Proven: build is reproducible, marker and sysctl compiled in, no new imports, no rendezvous. Code path reasoning from source.
NOT proven: that IOGraphicsLib accepts driver-range ids not present in its own IOFBDetailedTimings array and keeps them in the CG list;
that the Displays pane then lists the Dell; that a rotated mode on a non-native raster scans out correctly (setMode on that raster, accel
copy). If CG still shows 1 mode, the next step is giving IOGraphicsLib's array the entries (needs its mode-install path, closed source).

## Install (one change per boot; the user runs it)
bash install.sh            # status (default)
sudo bash install.sh install   # then reboot
Verify: rotate the Dell, `log show` the kernel line above (M synthesized > 0); CGDisplayCopyAllDisplayModes for 0x2b106bd5 should list
many modes with swapped sizes; Displays pane lists the Dell.
Rollback: sudo bash rollback.sh [045d1a06|462a5eab|a2df8e78], reboot. Runtime A/B: sudo sysctl debug.xegfxdisplay_rot_modes=0.
