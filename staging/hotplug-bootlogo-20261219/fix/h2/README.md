# H2: built-in framebuffer answers kConnectionChanged = 0 -- STAGED, NOT INSTALLED, UNPROVEN ON HARDWARE
Binary: display/XeGfxDisplay.kext, sha in SHA256SUMS (built twice identical; marker "hotplug-h2" and sysctl name in binary;
imports identical to H1; 0 mp_rendezvous/mp_cpus_call).  Base: H1 462a5eab (accepts a2df8e78 too).
Evidence (capture-20261220-174848): at the plug the internal IODisplayConnect is re-created (0x100000e3d -> 0x100000fd9), same EDID;
WindowServer marks the built-in display offline.  Neither framebuffer class handled kConnectionChanged ('chng'):
XeGfxDisplay.cpp getAttributeForConnection fell to IOFramebuffer's default for it; no code in either kext posts a connect change on
the internal fb (the only post is XeGfxExtDisplay.cpp:1113, ext fb).  Fix (XeGfxDisplay.cpp ~3200): internal answers 0, success.
Off switch (root, default 1): debug.xegfxdisplay_conn_changed=0.
Assumption NOT verified here (IOGraphics is closed source): that IOGraphics asks every fb of the dependent group
kConnectionChanged and treats a non-success answer as "changed".  If the internal still re-creates display0, capture again.
Install: sudo bash install.sh install ; rollback: sudo bash rollback.sh ; reboot after each.
