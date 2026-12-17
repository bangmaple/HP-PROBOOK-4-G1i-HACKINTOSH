# backlight-boot-20261217: saved brightness at the login window, no 100 % flashes

Nothing is installed. This folder holds a build, its patch, and scripts.

## What the user sees

1. After boot, the login window is at maximum brightness. The saved brightness comes back only a few seconds after login.
2. The login screen flickers 2 or 3 times right after boot.

## Evidence (boot 2026-12-17 02:32:26; core efc001e2, XeGfxDisplay 0.7.3 b58682cf, `xegfxfastboot=1`)

| # | Fact | Source | Status |
|---|---|---|---|
| 1 | At takeover the panel is at the firmware's level: `B1 backlight present 1 enabled 1 level 19200 (min 452 max 19200) = 100%` (34.243). XeGfxDisplay publishes `brightness`=100 and `linear-brightness`=100 on AppleBacklightDisplay (43.077). Nothing in our stack stores or restores a brightness. | kernel log; `XeGfxDisplay.cpp` publishBacklight / setDisplay | proven |
| 2 | loginwindow's corebrightnessd (UID 0, `CBUser-0`) reads the panel's current value and keeps it. Its first change starts from 0.98958 (100 % minus one step). It does not apply any saved value. | corebrightnessd log 02:32:44 to 50 | proven |
| 3 | After login, the user's CoreBrightness applies the user's own saved level about 1 s after authentication: B1 goes 19 %, 13 %, 6 %, 5 % within 50 ms at 56.75 (auth 55.76). xebrightkeys starts later (33:10) and writes the PWM again from `/var/db/xegfx/brightness`. | log | proven |
| 4 | A Mac keeps the panel level in NVRAM. AppleBacklight's `AppleBacklightParameterHandler` uses `/options` `backlight-level`, so the panel comes up at the last level before loginwindow. Our panel has no such handler (AppleBacklight's `AppleIntelPanelA` matches only Apple's Intel framebuffer). | strings in SystemKernelExtensions.kc next to `AppleBacklightParameterHandler`; ioreg (only AppleMCCSParameterHandler and our `backlight`) | proven (the strings). How Apple's code uses the key is inferred. |
| 5 | CoreBrightness drives only `linear-brightness`. After many changes this boot, ioreg shows `brightness` value=100 (the takeover value) and `linear-brightness` value=1. `IODisplay::setForKey` would have updated `brightness` if anything had set it. | ioreg; IOGraphics `IODisplay.cpp` setForKey | proven |
| 6 | `AppleBacklightDisplay::updatePowerParam()` (no `dsyp` parameter, so fMaxBrightness=255 and power uses brightness) sends `brightness` 0 (off), 1 (dim) or min(255, dictionary value) (on). The dictionary value is the stale 100, so every display-on, sleep entry and AC switch sets the panel to 100 % until CoreBrightness re-sends. Over 30 h the log has 15 `B1 backlight 100%`: for example 21:18:01.837 at 100 %, 21:18:01.921 at 26 %, 21:18:02.874 at 100 %, 21:18:02.917 at 26 %. Most come as "5 % then 100 %" just before a sleep. This is the "AC/batt re-sends 100 %" from HP-NOTES 12-14 20:1x. | `IOBacklightDisplay.cpp` 316-334, 826-850; log | proven |
| 7 | xebrightkeys taps the brightness keys and returns NULL, so macOS never sees them. It writes the PWM directly through XeNative. macOS's value and the panel then disagree (fact 5: macOS 1, panel 5 %). The native path works: key steps of 1/16 at the login window and in the session before the agent started (50.2 to 58.9) all went through CoreBrightness, AppleBacklightDisplay and B1. | `tools/xeregs/xebrightkeys.m`; log | proven |

**Root cause (bug 1):** nothing keeps the brightness across a restart at the panel level. The firmware leaves 100 %, XeGfxDisplay publishes 100 %, and loginwindow's CoreBrightness keeps what it finds. Only the user session restores a level, and that comes after login. Fact 6 also makes the panel flash 100 % at display power changes.

### Bug 2: login-screen flicker, one hypothesis at a time

| Hypothesis | Test | Result |
|---|---|---|
| H1: backlight toggling (100, 0, level) at the login window | B1 writes between takeover (34.4) and the first key press (50.2) | **Refuted for this boot.** There were no backlight writes. i915 does not modeset after 34.24 either (one K2 commit only). The 100 % flashes in fact 6 happen at sleep, wake and AC switches, not at the login window. |
| H2: panel power cycle at takeover | `kms: committed ... ok: modeset initial_fastset -1` at 34.243 | **Proven, before the login window.** The full modeset turns the eDP panel and its backlight off and on (boot-logo README, fact 1). `xegfxfastboot=1` (installed) only copies the logo. **`xegfxfastboot=3` removes it** (fastset). |
| H3: black first frame | `M3d: first present accepted` at 43.076 with fastboot bit 2 off | **Proven by source** (boot-logo README, fact 4): the scanout is zero until IOGraphics draws. **`xegfxfastboot=7` removes it.** |
| H4: WindowServer gamma fade | `iop colour` post-LUT top value: 48.214 1.0, 48.309 0.85, 48.982 0.48, 49.008 **0**, black until 50.29, then a smooth fade-in over 2 s (50.375 to 52.3, about 30 updates/s) | **Proven that it happens.** It is loginwindow's own boot transition (`-[LoginTransition _performLoginTransition] calling CGSInitializeGamma` at 48.178), which real Macs do too. Ours is coarse: the fade-out arrives as 3 steps in 800 ms instead of about 45, because WindowServer's display thread was busy then (`XeMTLDriver: host-pointer import refused ... 33177600 bytes ... COPIED` at 48.451). The link between that copy and the stall is **not proven**. |

So the "2 or 3 flickers" most likely include H2 and H3 (both during the logo, about 9 s and 4 s before the login window) and the coarse H4 fade to black. The user may read them all as backlight flicker. This kit does not touch H2, H3 or H4. H2 and H3 are already staged: continue the boot-logo kit (`install-boot-logo.sh fastboot 3`, then `7`). H4 needs a WindowServer-thread trace during the transition (XeMTLDriver import copy). That is a separate task.

## Fix: XeGfxDisplay 0.7.4, B2 (patch 48). Gate: NVRAM `xegfx-disp-blsave=1`. Absent or 0 = 0.7.3 exactly.

* **Save:** a `linear-brightness` from macOS (CoreBrightness: keys, slider, login restore) becomes the user level. 2 s after the last change, it goes to NVRAM `xegfx-disp-bllevel` (percent, 4 bytes LE, minimum 5), and only when it changed. That is one NVRAM write per adjustment, and none on AC switches or display power changes. Log: `B2: saved brightness N% to NVRAM xegfx-disp-bllevel (was M%)`.
* **Restore:** in `publishBacklight()`, at takeover (34.4 s, during the logo, before AppleBacklightDisplay exists), the panel goes to the saved level through the core's B1 entry. B1 then publishes that value, so loginwindow's CoreBrightness takes it as current. Log: `B2: restored saved brightness N% (firmware left 100%, ...)`.
* **Power path:** with the gate on, a `brightness` above 1 (AppleBacklightDisplay's "on at current brightness") uses the user level instead of the stale 100. 0 (off) and 1 (dim) are unchanged. This removes the 100 % flash at sleep, wake and AC switches.
* **Retire xebrightkeys** (`agent-off`): brightness keys and F14/F15 go to macOS natively, so CoreBrightness, the OSD, Control Center and the saved level stay in sync. The binaries stay in /usr/local/bin. Do not use `xebright N` anymore: it bypasses macOS.

Not done, by design: no root LaunchDaemon (the kext route covers it with no polling), and no change to the core. The firmware, OpenCore picker and boot.efi still run at 100 % until takeover (about 8 s into boot). Moving the restore earlier would need a UEFI driver or the core's K2 commit.

## Build (reproducible, gate first)

| Item | sha256 | Base |
|---|---|---|
| `display-backlight/XeGfxDisplay.kext` 0.7.4 | `1069dd384bf08efa9cef58f09484e1f68e66d284dff63580e6278b8417ee5361` | display-info + 08 28 30 38 39 + 47 rebuilds **b58682cf** (installed), then + 48. Built twice, identical, no warnings. Undefined symbols are identical to the installed kext (no new imports). |

`bash build-display-backlight.sh` (or `--gate`). Tree: `~/hackintosh/src/backlight-boot/display` (`pre/` = before 48; `edit-a`/`edit-b` = patch source). Hashes are in `SHA256SUMS`.

## Install (you): one change per step

1. `sudo bash install-backlight.sh agent-off`. No reboot. Press the brightness keys: the macOS OSD should appear and the level should change. `bash install-backlight.sh status` should show `linear-brightness` following the keys. If the keys do nothing, run `sudo bash install-backlight.sh agent-on` and report back.
2. `sudo bash install-backlight.sh kexts`. This installs XeGfxDisplay 0.7.4 and rebuilds only the Aux KC. It is inert. Reboot. `status`: display `1069dd38`, no `B2:` lines, everything as before.
3. `sudo bash install-backlight.sh on`. This sets the gate and seeds the level from macOS's current `linear-brightness` (now 1, so it seeds 5). Reboot. Expected: the panel dims to your level during the Apple logo, and the login window comes up at that level. `status` must show `B2: restored saved brightness N%`.
4. Change the brightness. After 2 s, `status` shows `B2: saved brightness N%`, and `nvram xegfx-disp-bllevel` changes. Reboot: the login window is at the new level.
5. Separately, for the flicker: continue the boot-logo kit with `install-boot-logo.sh fastboot 3`, reboot, then `fastboot 7`.

## Verify

* Login window at the saved level, with no brightness jump after login (CoreBrightness's login restore now applies the same value).
* Close the lid / let the display sleep, then wake, and plug or unplug AC: no flash to 100 %. Run `log show --last 10m --predicate 'process == "kernel" AND eventMessage CONTAINS "B1 backlight 100%"'`: it must be empty unless you set 100 %.
* Sleep, external displays and the boot logo behave as before.

## Rollback

* Kill switch: `sudo bash install-backlight.sh off` (gate 0), then reboot.
* Binary: `sudo bash install-backlight.sh kexts-back` puts b58682cf back from `/var/db/hp-backlight-boot/` or the boot-logo staged copy. Reboot.
* Agent: `sudo bash install-backlight.sh agent-on`.

## Risks and what is not proven

* **Not run on hardware.** The restore calls the same core B1 entry that later key presses use, from XeGfxDisplay's start path (B1 already reads through it there). The core returns NOT_READY until its modes are ready. In that case the log shows `rc 0x...` and the panel stays at the firmware level.
* **NVRAM writes from the kernel:** this is the same `/options` setProperty path the kext already uses (S3 watchdog, start counter). Writes are debounced and skip unchanged values.
* **Power-path mapping:** this assumes nothing except CoreBrightness sets `brightness` above 1 on purpose. A third-party tool that writes only `brightness` would be overridden by the last `linear-brightness` while the gate is on.
* **Slider at 0 or 1:** the panel stays at 5 % (B1's floor, unchanged), and 5 is what gets saved.
* **H4 (coarse gamma fade):** cause not proven. Not fixed here.
