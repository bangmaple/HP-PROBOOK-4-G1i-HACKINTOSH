# extdisp-enable: turn on the external-display (HDMI) mirror already inside the installed XeGfx core

Status: **staged, not installed, untested on hardware.** Built/checked 2026-12-15 by the compat audit.

## What / why
- External displays do not work today: the HDMI and USB-C DP outputs are never programmed.
- The installed XeGfx core (`/Library/Extensions/XeGfx.kext`, sha256 743c6aac, branch hp-gt1fix2) already
  contains the **X1 mirror** (commit 633b166, merged into hp-xe-combined at 2c4397f, an ancestor of 743c6aac).
  Proven by `strings`: "X1 external display mirror armed by NVRAM xegfx-disp-ext=%u", "kms: X1 mirror ON pipe %c".
- X1 is gated by NVRAM `7C436110-AB2A-4BBB-A880-FE41995C9F82:xegfx-disp-ext` (absent today) and works only at
  `xegfx-disp-kms=3` (already set by OC/OCXE every boot).
  - `1` = keep the HDMI VBT child (DDI B), mirror the desktop onto pipe B, EDID preferred mode <= 60 Hz.
  - `2` = also keep the Type-C DP children (USB-C DP alt mode), **experimental**.
- Limits (from the commit): **mirror only** (no extended desktop), the display must be connected **at boot**
  (no hot-plug), HDMI audio forced off, software cursor while mirrored. No new kext needed.

## Proven vs speculative
- Proven: code present in the installed binary; NVRAM key not in OC's Delete list today, so either method below works;
  config edits validated with ocvalidate 1.0.8 on temp copies of EFI/OC and EFI/OCXE (on and off).
- Speculative: that pipe B lights the HDMI panel on this board (never booted with ext=1). If pipe B refuses, the
  code turns the plane off and drops the mirror (internal panel keeps working) — designed fail-safe, not tested.

## Install (user) - pick ONE method, HDMI monitor plugged in before power-on
A. One-boot test (NVRAM, easiest to undo):
```
sudo nvram 7C436110-AB2A-4BBB-A880-FE41995C9F82:xegfx-disp-ext=%01%00%00%00
# reboot (default OpenCore entry), then:
zsh ~/hackintosh/usb/compat-audit-20261215/extdisp-enable/verify.sh
```
B. Permanent (OpenCore NVRAM Add + Delete, both profiles), after backing up config to ~/hackintosh/backups/:
```
cd ~/hackintosh/usb/compat-audit-20261215
for P in OC OCXE; do cp /Volumes/OCBOOT/EFI/$P/config.plist ~/hackintosh/backups/config-$P-preextdisp-$(date +%Y%m%d-%H%M%S).plist
  python3 -I apply_config.py /Volumes/OCBOOT/EFI/$P/config.plist /Volumes/OCBOOT/EFI/$P/config.plist extdisp1 --i-am-the-user
  ~/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate /Volumes/OCBOOT/EFI/$P/config.plist | tail -1; done
```
(use `extdisp2` instead of `extdisp1` to also try USB-C DP, after HDMI works.)

## Verify
`verify.sh`: XeGfxExtLevel = 1, "X1 ... armed" and "X1 mirror ON pipe B" in the log, second display listed, desktop
mirrored, internal panel still fine, `debug.xegfx_stage` = 7.

## Rollback
- A: `sudo nvram -d 7C436110-AB2A-4BBB-A880-FE41995C9F82:xegfx-disp-ext`, reboot.
- B: `python3 -I apply_config.py <cfg> <cfg> extdisp1 --off --i-am-the-user` on both profiles (removes the Add, keeps the
  key in Delete so the next boot clears it) or restore the backup plist.
- If the desktop does not come up: unplug HDMI and reboot (X1 only acts when a display is detected at boot), or
  F9 -> OCGOP / OCSAFE.


## !! DO NOT USE extdisp-enable ON CORE 743c6aac (12-15)
The installed core truncates intel_crtc_for_pipe() to 32 bits (implicit declaration) -> setting xegfx-disp-ext would very likely panic at boot. Use the hdmi-audio core 125f745d (usb/hdmi-audio-20261215) which fixes it.
