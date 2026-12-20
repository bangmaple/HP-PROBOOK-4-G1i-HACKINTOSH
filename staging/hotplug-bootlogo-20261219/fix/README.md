# XeGfxDisplay 0.7.5 H1 (hotplug: internal panel lost on external plug) -- STAGED, NOT INSTALLED, FIX UNPROVEN

New XeGfxDisplay sha256: 462a5eabb610c379c2f508a76bf843917e6e0b6cbfcacd8b9adfbaf6e23e2c75 (display/XeGfxDisplay.kext).
Installed base: a2df8e7857ba20f6e306a14a4d7e6ef880ff84b774bd007b620280ade9c7781c (rebuilt from the same tree as the gate: equal).

## Evidence (16:44:28 plug, and 12-19 18:18:41 the same sequence)
- Kernel: pipe B up, XeGfxExtFramebuffer sends the connect change; right after, the INTERNAL fb's IODisplay is re-probed
  (B1 brightness on AppleBacklightDisplay) and A1 setPlane 1920x1200 runs.
- WindowServer: "[ERROR] Setting main display 0x6b8582e0 offline" in complete_connect_change <- displayConnectChange, then
  "Display id 0x6b8582e0 -> 0x003f003c" (internal loses its identity, isBuiltIn=NO).  Kernel side stays fine (ioreg: display0 +
  EDID + AppleBacklightDisplay present, vblanks count).  So IOGraphics/CoreDisplay concluded the internal connection went away.
- The one asymmetry in our code: XeGfxExtFramebuffer::getAttributeForConnection (src XeGfxExtDisplay.cpp:739) answers
  kConnectionEnable/kConnectionCheckEnable (1 when online).  XeGfxFramebuffer::getAttributeForConnection
  (src XeGfxDisplay.cpp:3163) answered neither and fell to IOFramebuffer's default (unsupported).

## Fix (patches/H1-xegfxdisplay-conn-enable.patch)
Internal (built-in) fb answers kConnectionEnable and kConnectionCheckEnable with 1, success.  Off switch (root only, default 1):
`sudo sysctl debug.xegfxdisplay_conn_enable=0` restores the old answer at once.  Registered at the first fb start.

## Build proof
Gate build of the unpatched tree = a2df8e78 (installed).  Patched built twice: both 462a5eab...  No compiler warnings.
`grep -a xegfxdisplay_conn_enable` finds the sysctl name in the binary.  codesign -v ok (ad-hoc).  Undefined symbols vs installed:
only +_sysctl__debug_children, _sysctl_handle_int, _sysctl_register_oid (com.apple.kpi.bsd, already a declared dependency;
the installed XeGfxAccel imports the same three).  0 mp_rendezvous/mp_cpus_call imports.  See undef-display.txt.
Tree: src/hotplug-bootlogo/display (pre/ = unpatched copy).

## UNPROVEN
- Not run on hardware.  That the missing Enable/CheckEnable answer is what makes IOGraphics drop the internal is a hypothesis
  from the only asymmetry found; the same WS sequence also happened on 12-19 (when the internal showed the logo), so it may be
  only part of it.  The accel/setPlane issue from the first report (no head-4 frames after the 1x setPlane) is NOT addressed.
- If the internal still vanishes: capture with capture-hotplug.sh and `log show` for "offline" / "Display id" at the plug.

## Install / rollback (you run them; nothing was installed)
`sudo bash install.sh install` (refuses unless installed is a2df8e78), reboot.  `sudo bash rollback.sh`, reboot.
