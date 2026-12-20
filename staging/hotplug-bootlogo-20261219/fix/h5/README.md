# H5: diagnostic build on H3 (hotplug-h5). No behaviour change.

Why: H1 (kConnectionEnable) and H2 (kConnectionChanged=0) did not stop the built-in panel going offline in WindowServer when
the external is replugged. Cause is NOT proven. Evidence (capture-20261220-174848, logs 18:34):
- internal IODisplayConnect (display0) is re-created at the plug (0x100000e3d -> 0x100000fd9), EDID/vendor/product unchanged;
  IOFBModes ID of the internal fb moves 0x80001000 -> 0x80003000 (setDetailedTimings re-publication), so IOGraphics re-probes the
  internal fb as part of the plug.  CoreDisplay then logs "Setting main display 0x6b8582e0 offline" and the new service keeps the
  placeholder id 0x003f003c / isBuiltIn=NO (the Dell resolves to its real id).
- The placeholder on PLANE_SURF A (core xg_display_hook.c: xg_kms_set_plane ~2259, layout commits, X3p restore 3248-3270 which only
  covers pipe B commits) is a consequence: setPlane/layout commits always scan gXgKmsFb (placeholder); the accel writes
  PLANE_SURF A only when WindowServer flips a new frame, and WindowServer does not draw to a display it has marked offline.
  Fixing the plane without fixing the offline state would not bring the panel back.  Not changed.
- Neither framebuffer class logged which IOGraphics selectors are asked.  This build logs them.

What it does: first 300 attribute calls on the built-in fb (getAttribute/setAttribute/ForConnection, selector as 4 chars) are logged
as "hotplug-h5: internal G|S[C] 'xxxx' val 0x..".  Off switch: root `sysctl debug.xegfxdisplay_trace_attr=0` (default 1).
Install: install.sh (status default, `sudo bash install.sh install`; accepts be51df8a, 045d1a06, 462a5eab, a2df8e78), rollback.sh.
After install+reboot: replug the external, then `log show --predicate 'process=="kernel" AND eventMessage CONTAINS "hotplug-h5"'`
around the plug.  The selector list shows whether kConnectionChanged is asked of the internal fb at all, and what else is.
Build: sha in SHA256SUMS, identical twice, codesign -v ok, 0 mp_rendezvous/mp_cpus_call imports, marker and sysctl name in binary.
