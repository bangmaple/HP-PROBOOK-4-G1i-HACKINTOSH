# core19c (staged, nothing installed)

XeGfx 0.0.55 (fe9c28b2d3fd...) + XeGfxAccel 0.1.30 (60a44b046b1b...), one boot. XeGfxDisplay 0.7.13 unchanged.
Install: `sudo bash install-core19c.sh install` (from core19 6e6b31a6 or core19b 383a1df0 + accel 0.1.29), reboot. Rollback: `sudo bash install-core19c.sh rollback`.
Rebuild: `bash build-core19c.sh` (patches 70 core, 71 accel). Status: `bash install-core19c.sh status`.

- `sysctl debug.xegfx_dc` (read-only): DC_STATE_EN, allowed/target mask, DMC version and the DC3->DC5 / DC3CO counters (display 14 has no DC6 counter), power wells. Prints "not read, device is in Dn" when the GPU is in D3.
- `sysctl debug.xegfx_psr_info` (read-only): enable_psr, sink caps, software state (enabled/active/paused), live EDP_PSR_STATUS state, perf count, flush-hook counters.
- PSR1 test (default stays off): `sudo nvram xegfx-disp-psr=1` and reboot, or `sudo sysctl debug.xegfx_psr=1` then a mode change. PSR is refused with the joined 240 Hz mode. Watch `debug.xegfx_psr_info` (state should reach SRDENT/IDLE on a still desktop) and `debug.nvaccel_psr_flush` (CPU-copy frames reported). Undo: `sudo nvram -d xegfx-disp-psr`, `sysctl debug.xegfx_psr=0`. PSR2 is not supported (selective fetch not programmed).
- GSC: `GT1: GSC proxy handler failed to init` is now an info line; cause is no MEI/CSME on macOS (same as Linux without CONFIG_INTEL_MEI_GSC_PROXY); harmless for HuC/media, PXP/GSC-HDCP stay unavailable.
