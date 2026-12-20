# H10: rotated external gets a Default mode so Displays lists it -- STAGED, NOT INSTALLED, UNPROVEN ON HARDWARE
Binary display/XeGfxDisplay.kext (0.7.12) built from the h9 tree (H9 hires flag kept; H3 twins kept). Built twice, identical. `codesign -v` ok, marker
"hotplug-h10" and sysctl debug.xegfxdisplay_rot_rasters in the binary, 0 mp_rendezvous/mp_cpus_call imports. Patch: patches/H10.patch. Accepts installed 3b1a7786 (H9) and all earlier.

## Proven root cause (read-only disassembly of MonitorPanel, macOS 26.7; ~/hackintosh/downloads/mp-20261220/mp.txt)
- -[MPDisplayMgr _updateDisplaysList] 0x7FFA1CF0DF61: after initWithCGSDisplayID, `0x7FFA1CF0E08E callq *%rbx` (defaultMode) then `0x7FFA1CF0E093 testq %rax,%rax; je 0x7FFA1CF0E0E8`: a display whose defaultMode is nil is never addObject:ed.
- -[MPDisplay refreshModes] sets defaultMode only from a mode with isDefaultMode (flags bit 0x4); no fallback. Live: the Dell MPDisplay builds (6 modes) but defaultMode=nil, nativeMode=nil; built-in has Default on mode 2 only. Mode COUNT is not the test.
- Default flag source: IOGraphicsLib.c IOFBGetDisplayModeInformation :4124 gives Default only to connectRef->defaultMode, chosen by IOFBLookDefaultDisplayMode, which skips
  mirror-only modes (`kMirrorOnlyFlags & info->flags` :3113; kDisplayModeValidForMirroring 0x200000 / AirPlay 0x1000000).
- The Dell's rotated modes are 0x1300003 = those mirror-only bits (+TV): IOFBInstallScaledModes (:3658) installs them from "scale-resolutions" entries carrying setModeFlags (:3808-3853).
  They were the only timings we accepted (swapped raster); every ordinary scaled desktop (non-mirror) was rejected by rotTimingOk. So nothing could be Default -> pane hides the display.

## Fix (XeGfxExtDisplay.cpp rasterForDesktop + rotTimingOk)
For a rotated timing whose scaled size is not the swapped raster, accept it when the monitor has a raster of exactly that size (swapped for 90/270); that raster becomes the
mode's base (fRotBase), so scanout is 1:1 on a real mode and the accelerator only rotates (X7b). NO scaling is needed (not a fake mode); the accel limit "fits neither" does not apply.
Unrotated lists unchanged. Scaled sizes with no matching raster are still rejected. Off switch (root, default 1): debug.xegfxdisplay_rot_rasters=0, then re-rotate.
Log: validate lines "-> OK", "setDetailedTimings: N offered, M scaler mode(s) kept ...".

## Unproven
That the accepted modes include a non-mirror one large enough to win IOFBLookDefaultDisplayMode; that the pane then lists the Dell; that a rotated mode on a non-native raster scans out correctly (setDisplayMode
base switch + accel rotation was never run on this hardware); getDetailedInformation still reports the offered 1920x1080 active timing for those modes.
Verify after rotating: kernel validate lines OK for scaled sizes; cgdisp shows modes > 1 with a flags&4 mode (0x...7 or 0x..5).
## Install (user runs it)
bash install.sh   # status (default)
sudo bash install.sh install   # then reboot
Rollback: sudo bash rollback.sh [3b1a7786|...], reboot.
