# H5b: diagnostic build (hotplug-h5b), no behaviour change. Version 0.7.7.
Replaces H5, whose 300-line trace was spent at boot by HDCP polling ('hdcs' 230x).  Changes:
- no logging of 'hdcs', 'hdcp', 'sHDC', 'crsr', 'mirr' (polling);
- root `sysctl debug.xegfxdisplay_trace_budget=300` re-arms the trace (budget counts down per logged line);
- also logs, with the marker, internal-fb calls: getDisplayModeCount (plus number of getInformationForDisplayMode calls since the last one),
  getDisplayModes, enableController, setDisplayMode, getCurrentDisplayMode, setPowerState, getAppleSense, getDDCBlock.
Not hooked: getOnlineState/connectChangeInterrupt (this class does not override them; the external fb posts the connect change,
XeGfxExtDisplay.cpp:1113), so IOGraphics' own re-probe shows only through the calls above.
Off switch: `sudo sysctl debug.xegfxdisplay_trace_attr=0`.  Install: `sudo bash install.sh install` (status by default; accepts
1567da1b, be51df8a, 045d1a06, 462a5eab, a2df8e78), reboot.  Rollback: `sudo bash rollback.sh`, reboot.
User steps: after boot with the external UNPLUGGED, `sudo sysctl debug.xegfxdisplay_trace_budget=300`, plug the Dell, wait ~15 s,
then `log show --last 2m --predicate 'process=="kernel" AND eventMessage CONTAINS "hotplug-h5b"' --style compact > ~/h5b.log`.
