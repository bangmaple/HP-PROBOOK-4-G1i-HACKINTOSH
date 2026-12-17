# hotplug-tc-20261215: USB-C (DP Alt-mode) monitors and runtime hot-plug

## Step 1: diagnosis (done from the live 22:32 boot + source; nothing to install)

### Why the USB-C monitor shows "no signal" and macOS does not list it

**The core drops the Type-C ports on purpose (proven, current boot log).**
- The core logs:
  - `kms: X1 VBT child handle 0x0004 kept (port B, hdmi native)`
  - `kms: VBT child handle 0x0040 / 0x0020 / 0x0010 / 0x0002 left to the firmware (not internal)`
- i915 then builds only `eDP-1` and `HDMI-A-1`. There is no DP connector for TC1..TC4, so nothing ever probes, trains or drives a USB-C display.
- The code is `intel_bios.c` (X1 filter). With NVRAM `xegfx-disp-ext=1`, only the non-Type-C HDMI child is kept. Type-C DP children are kept only at `xegfx-disp-ext=2`, a mode marked experimental when X1 was written.

**There is no hot-plug at all (proven from the source).**
- K1 skips `intel_hpd_init`, so no HPD interrupt is ever enabled for any port: no HDMI HPD, no TC/PICA HPD.
- The X1/X3 setup runs once, on the probe thread right after the boot commit (`xg_kms_ext_setup`): "No hotplug: the external display must be connected at boot".
- It also stops after the first connector that commits (`done = 1`), and it only uses pipe B. So even at `ext=2` with both monitors connected, HDMI (DDI B, enumerated before TC1..4) takes pipe B and the USB-C monitor is skipped.

**On the macOS side:**
- The TCSS xHCI (`TXHC@D`, 8086:7ec0) is driven by AppleUSBXHCIPCI.
- No Thunderbolt/USB4 DMA driver is loaded.
- DP Alt-mode entry is negotiated by the PD controller (through the EC) and the IOM firmware. The OS display driver must then take TC PHY ownership and train the DP link.
- Whether Alt-mode is entered at all cannot be read without i915's TC code running (FIA/TCSS state). It becomes visible in the logs once the TC connector exists (step 1 test below).

### Step 1 test (no new code; uses the existing X1/X3 Type-C support at ext level 2)

**Do this with the USB-C monitor connected and the HDMI cable UNPLUGGED**, so the Type-C connector is the one X3 tries:

```
sudo nvram xegfx-disp-ext=%02%00%00%00     # HDMI + Type-C DP children kept (X3 extend gate stays as it is)
# reboot (OCXE), USB-C monitor connected before power-on, HDMI unplugged
log show --last boot --predicate 'senderImagePath CONTAINS "XeGfx" AND (eventMessage CONTAINS "X1" OR eventMessage CONTAINS "X2" OR eventMessage CONTAINS "X3" OR eventMessage CONTAINS[c] "tc" OR eventMessage CONTAINS "DP-")'
```

**Expect:** `X1 VBT child handle 0x00x0 kept (port TCn, dp type-c)`, then `X1 connector DP-n … live … edid … pick …`, then `X3 extend ON pipe B DP-n …`.

**How to read the result**
- **A picture:** Alt-mode and link training work, and steps 3 and 4 are mostly plumbing.
- **`edid 0`, or the commit fails:** the TC PHY ownership or Alt-mode state is the problem. The next diagnostic build would log the TC state: TCSS DDI status / DFLEXDPSP live state, TC port mode, DPCD of the branch device.

**Risk:** keeping the TC children lets i915 read and sanitize the TC port mode at boot. USB-C data devices could be affected. The X2 health check still protects the internal panel.

**Undo:** `sudo nvram xegfx-disp-ext=%01%00%00%00`, then reboot. That returns to today's HDMI-only extended desktop.

## Plan for steps 2-4 (not started; estimates)

**Step 2: HDMI hot-plug (unplug/replug the DELL).** About 1-2 days plus hardware rounds.
- **Core:** a slow poll (about 1 s) of the external connector's live state (`drm_helper_probe_detect`). This avoids enabling HPD IRQs, which K1 never set up.
- **Core, on disconnect:** turn pipe B off with the X2 off path.
- **Core, on reconnect:** re-read the EDID and redo the X3 commit (same mode list or a new one).
- **Core:** a connection state and a generation number exported through the X3 KAPI.
- **XeGfxDisplay:** XeGfxExtFramebuffer reports `kConnectionCheckEnable` / online state from that. It calls `connectChangeInterrupt` when the state flips, so WindowServer removes or re-adds the display, and it rebuilds its mode list from the new EDID.
- **Accel:** head 5 and its pipe stay registered across the unplug; the framebuffer only goes offline. So the accel needs at most a guard that skips copies while offline.

**Step 3: Type-C output as the external display** (one external at a time, HDMI or USB-C). This depends on the step 1 result. Mostly the X3 setup choosing the connected connector, plus the same poll as step 2 for TC (including TC ownership release on unplug).

**Step 4: three displays.** About 3-5 days.
- **Core:** a second external pipe (pipe C), a second extended-display nub/KAPI instance, and a third KAPI scanout slot (GGTT pool 3 → 4).
- **XeGfxDisplay:** two XeGfxExtFramebuffer instances (dependent index 2).
- **AGDC:** slot 2 (`fbmap n=3`).
- **Accel:** head 6, with its own copy worker and PLANE_SURF_1_C rewrite (0x7219c).
- **Bandwidth/DBUF:** three pipes on display 14 is supported by i915's DBUF tables.

**Base for all core changes:** `~/hackintosh/usb/shutdown-fast-x3-20261215/build-core.sh` tree, with fastclose patch 20 applied last.
