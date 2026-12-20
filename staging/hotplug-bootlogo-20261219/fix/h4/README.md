# H4: rotated external accepts IOGraphicsLib's scaled desktops -- STAGED, NOT INSTALLED, UNPROVEN ON HARDWARE
Binary display/XeGfxDisplay.kext (0.7.7), sha in SHA256SUMS. Built twice from a copy of the h3 tree: identical binary, Info.plist, CodeResources.
`codesign -v` ok (ad-hoc); marker "hotplug-h4" + sysctl name in the binary; 0 mp_rendezvous/mp_cpus_call imports. Patch: patches/H4-xegfxdisplay-rot-scaled.patch.
Base: H3 be51df8a (install.sh also accepts H2 045d1a06, H1 462a5eab, a2df8e78).

## Why H3 did not work (read from IOKitUser-1445.71.1 graphics.subproj/IOGraphicsLib.c; newer tags ship a 231-line stub, so macOS 26 is inferred)
- IOFBInstallMode :1215 assigns the id itself for every timing IOGraphicsLib installs (mode -1 -> kIODisplayModeIDReservedBase + seed + count, :1228-1236).
  The userland mode list is built only there, so driver-chosen ids from setDetailedTimings (H3's 0x7e... ids) never reach CoreGraphics.
- With IOFBTransform rotation set (IOFBBuildModeList :1954-2045) every driver mode is disabled (:2037-2043); a rotated display is listed only through
  the modes IOGraphicsLib installs itself. With a scaler (scaleCandidate :1919/1944, IOFBLookScaleBaseMode :3550-3640) these come from
  IOFBInstallScaledModes (:3658, call :2063): half size (:3764) plus gIOGraphicsProperties "scale-resolutions" and display overrides (:3766-3860),
  each via IOFBInstallScaledResolution :3524/_...:3420 -> IOFBInstallScaledMode :3295 -> IOFBDriverPreflight :3881 (selector 17 = our validateDetailedTiming).
  A preflight failure drops the mode. A real Mac's rotated list is exactly these scaled sizes. We rejected all but the swapped raster (rotTimingOk).

## Fix
XeGfxExtDisplay.cpp rotTimingOk: for a rotated timing accept a stretch-to-fit scaled desktop no larger than the (swapped) raster, >=640x400, width multiple of 16
(hotplugH4Scaled). H3's synthesis removed. Unrotated behaviour unchanged. Off switch (root, default 1): debug.xegfxdisplay_rot_scaled=0, then re-rotate.
Log: "setDetailedTimings: N offered, M scaler mode(s) kept (R rotated: hotplug-h4)".

## KNOWN LIMIT (not fixed)
The accel (nvrm-accel.cpp nvX3CopyOne ~7041-7075) copies a frame only if it equals the scanout raster (or its rotation); it has no scaler, and the X3 KAPI
has no setPlane (only the built-in's KAPI does). So the list is populated, but SELECTING a scaled desktop will show "fits neither the plane" and drop frames
(frozen picture) until accel scaling is written. The native swapped 1080x1920 keeps working. Not mirrored from the built-in's S3 approach for that reason.

## Unproven
That the Displays pane lists the Dell once the mode count grows; that IOGraphicsLib on this macOS still behaves like 1445; the 4:3 (NoResTransform) twins.
## Install (user runs it)
bash install.sh   # status (default)
sudo bash install.sh install   # then reboot
Verify: rotate the Dell; kernel log "rotated: hotplug-h4" with N > 1; cgdisp.swift should show modes > 1.
Rollback: sudo bash rollback.sh [be51df8a|045d1a06|462a5eab|a2df8e78], reboot. Runtime A/B: sudo sysctl debug.xegfxdisplay_rot_scaled=0.
