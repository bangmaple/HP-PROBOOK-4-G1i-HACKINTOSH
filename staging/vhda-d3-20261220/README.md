VoodooHDA 3.7.5d3: late probe no longer speculatively probes codec address 2 at the first 2 s tick (before XeGfx wakes the
display codec), which produced `TIMEOUT cad=2 ... first verb=0x200f0000` on every boot. Real STATESTS-bit probing and the
HDMI engine defer logic are unchanged. Build: bash build.sh <outdir>. Install: sudo bash install-d3.sh install (reboot).
