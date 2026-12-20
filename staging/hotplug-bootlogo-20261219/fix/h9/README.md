# H9: supply kDisplayModeValidForHiResFlag on the built-in modes (XeGfxDisplay 0.7.11, marker hotplug-h9)

Contract (source): kDisplayModeValidForHiResFlag = 0x00800000 (IOGraphicsTypes.h:178).  IOGraphicsLib_1445.c never sets it; the
framebuffer driver must.  CoreDisplay MappedDisplay build_mode_list_if_needed (0x7FF8053E31FA) walks every mode >= 1440x900
(0x7FF8053E3FA8-3FBA) and, at 0x7FF8053E403B-405B, clears kDisplayModeValidFlag (andl $0xff7ffffe) on entries without bit 0x800000
when its HiDPI gate (gConnectRefDict 0x9c bit0, mode@0xb8 >= 3840x2160, isDisplayDeviceHIDPI mm, gCGXDisplayResolution) is off.
MPSelectMode (0x7FF8053DD2AC) then reports "Mode number N always unavailable" for a mode without Valid.  Our internal fb answered
0x203 / 0x2000007 / 0x2000003 (never 0x800000), so it relied on the gate staying on.  Our sibling drivers set the flag
(XeGfxIntelFB intelfb.cpp:360-368, NVRMFB nvrm-fb.cpp scaled entries).  Why the gate flips at plug is NOT proven.
Change: XeGfxFramebuffer::getInformationForDisplayMode (src/XeGfxDisplay.cpp, fS3 path) ORs the flag into every internal mode.
Off switch (root): debug.xegfxdisplay_hires_flag=0 (default 1).  H8 dump kept: flags in 'hotplug-h9: dump#N' lines must end 0x8002xxx
(e.g. 0x2800007, 0x2800203... i.e. bit 0x800000 set).  Other tuning sysctls as H8 (trace_attr, trace_budget, trace_dump).
Imports identical to H8.  Steps: sudo bash install.sh install; reboot (Dell unplugged, internal HiDPI); sudo sysctl debug.xegfxdisplay_trace_budget=1500 debug.xegfxdisplay_trace_dump=600;
plug the Dell; success = internal stays on the desktop, no 'always unavailable' in WS log.
Rollback: sudo bash rollback.sh.  Accepts installed 1749be44, 55557794, ae8238c8, fc95fe7f, 1567da1b, be51df8a, 045d1a06, 462a5eab, a2df8e78.
Unproven: that the missing flag is what flips at plug (needs the run); side effect: more sizes may appear in Displays settings.
