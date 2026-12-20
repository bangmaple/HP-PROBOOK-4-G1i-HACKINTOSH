# H8: trace-only build (hotplug-h8), XeGfxDisplay 0.7.10, no behaviour change (H7 + per-mode dump)

Purpose: CoreDisplay marks internal mode 90 "always unavailable" when (IODisplayModeInformation.flags mapped by
description_for_mode_number) lacks Valid/Safe.  H8 logs what OUR kext answers for every mode id of the INTERNAL fb, so the
boot list and the list at the plug can be diffed.  If they match, the flag is changed in userland (IOGraphicsLib/display override).
Each getDisplayModes call on the internal fb (boot, each connect change) logs, 8 modes per line:
  "hotplug-h8: dump#N [a..b] <id>:<flags hex>:<w>x<h> ..."   ("!" after w x h = getInformationForDisplayMode failed)
Everything H7 traced is still logged (marker now hotplug-h8).
Off switches (root): debug.xegfxdisplay_trace_attr=0 silences all; debug.xegfxdisplay_trace_budget=1500 re-arms the H7/H6 lines;
debug.xegfxdisplay_trace_dump (default 600 lines, 0 = off) re-arm by writing 600.
New import vs H7: _snprintf (libkern).  sha256 of the binary is in SHA256SUMS.

Steps: sudo bash install.sh install; reboot with the Dell unplugged and the internal in HiDPI; sudo sysctl debug.xegfxdisplay_trace_budget=1500
debug.xegfxdisplay_trace_dump=600; plug the Dell, wait 15 s;
log show --last 3m --predicate 'process=="kernel" AND eventMessage CONTAINS "hotplug-h8"' --style compact > ~/h8.log
(use `rtk bypass log show` if piped through rtk).  Compare dump#1.. (boot) with the dump at the plug: ids, flags (bit0 Valid, bit1 Safe, 0x80 NeverShow), sizes.
Rollback: sudo bash rollback.sh.  Accepts installed 55557794, ae8238c8, fc95fe7f, 1567da1b, be51df8a, 045d1a06, 462a5eab, a2df8e78.
