# H7: trace-only build (hotplug-h7), XeGfxDisplay 0.7.9, no behaviour change

Purpose: test whether WindowServer probes the Dell before its EDID/modes are ready (placeholder id 0x003f003d, timings fail
0xe00002c7, preflight 0xe00002e6, then "Mode number 90 always unavailable").  H6 showed the INTERNAL framebuffer answers
identically with and without the Dell; H7 traces the EXTERNAL framebuffer (XeGfxExtDisplay.cpp), marker "hotplug-h7",
shared sysctl budget with the internal trace (internal lines now also say hotplug-h7).  Each line carries
"up <ms since boot> edid <bytes> online <0|1>":
 - "FIRST IOGraphics call" : the first IOGraphics call of any kind on an external fb (once per boot)
 - "EDID valid now"       : when the core's EDID was first copied in (compare the two uptime stamps)
 - getDisplayModes (count, first/last id, plain + scaled), getInformationForDisplayMode (id, IOReturn, flags, w x h: every
   failure, plus the first success)
 - getDDCBlock / hasDDCConnect / getAppleSense returns
 - getAttributeForConnection: selector, IOReturn, value (not hdcs/hdcp/sHDC/crsr/mirr)
 - validateDetailedTiming verdict for every timing, setDisplayMode id -> IOReturn (and current id)
 - setDetailedTimings counts: existing "X3: setDetailedTimings" line
Off switches (root): debug.xegfxdisplay_trace_attr=0 silences all; debug.xegfxdisplay_trace_budget=1000 re-arms.
New import vs H6: _clock_get_uptime (com.apple.kpi.mach, already a dependency).

Steps: sudo bash install.sh install; reboot with the Dell unplugged; sudo sysctl debug.xegfxdisplay_trace_budget=1500;
plug the Dell, wait 15 s;
log show --last 2m --predicate 'process=="kernel" AND eventMessage CONTAINS "hotplug-h7"' --style compact > ~/h7.log
Read: is "EDID valid now" earlier than the first getDDCBlock / getDisplayModes?  Do hasDDCConnect/getDDCBlock/hddc succeed?
Does the id set getDisplayModes returns contain the 0x8000xxxx ids WindowServer then fails on?
Rollback: sudo bash rollback.sh.  Accepts installed ae8238c8, fc95fe7f, 1567da1b, be51df8a, 045d1a06, 462a5eab, a2df8e78.
