# H6: trace-only build (hotplug-h6), XeGfxDisplay 0.7.8, no behaviour change

Purpose: find why WindowServer, after the Dell connect change, logs "MPSelectMode: Mode number 90 always unavailable for
display 0x6b8582e0" and sets the internal panel offline (ws-cd.log 18:52:13.996).  H5b logged the inputs of the internal
framebuffer's calls; H6 also logs what it RETURNS, with marker "hotplug-h6" (kernel log, internal fb only, shared budget):
 - getAttributeForConnection: selector, index, IOReturn, value (not hdcs/hdcp/sHDC/crsr/mirr)
 - setDisplayMode: id, IOReturn, current id after
 - getDisplayModes: count, first id, native id, first/last detailed-timing id
 - getInformationForDisplayMode: every UNSUPPORTED answer (id, index, ready, nDT)
 - validateDetailedTiming: every scaled-desktop verdict (OK or reason), not only the first 48 rejects
Off switches (root): debug.xegfxdisplay_trace_attr=0 silences all; debug.xegfxdisplay_trace_budget=300 re-arms.

Source finding: the internal's scaledOk()/timingMatchesAccepted() depend only on fields fixed at start (fScalerOk, fScanoutCapBytes,
fAcceptedDt), so they cannot change when pipe B comes up.  What can change is the mode-id set: IOGraphicsLib re-seeds ids
(0x5000 -> 0x6000 -> 0x7000) on each re-probe and the internal answers only ids it holds (s3Index, XeGfxDisplay.cpp ~1044).
H6 shows whether getInformationForDisplayMode is asked ids it does not know (UNSUPPORTED lines).

Steps: sudo bash install.sh install; reboot (Dell unplugged); sudo sysctl debug.xegfxdisplay_trace_budget=1000; plug the Dell,
wait 15 s; log show --last 2m --predicate 'process=="kernel" AND eventMessage CONTAINS "hotplug-h6"' --style compact > ~/h6.log
Rollback: sudo bash rollback.sh.  Accepts installed fc95fe7f, 1567da1b, be51df8a, 045d1a06, 462a5eab, a2df8e78.
