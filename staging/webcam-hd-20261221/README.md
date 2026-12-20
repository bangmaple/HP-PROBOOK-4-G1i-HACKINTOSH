# HP 5MP HD virtual camera

A macOS virtual camera named "HP 5MP HD" for the HP ProBook webcam. Every app (FaceTime, Zoom, Chrome/Meet, Teams) can pick it.
It outputs 1920x1080 @ 30 fps (2560x1440 @ 30 is also offered) made from the camera's native 2560x1920 feed:

1. center crop to 16:9 (2560x1440 region),
2. Lanczos downscale (Core Image `CILanczosScaleTransform`),
3. mild luma sharpening (`CISharpenLuminance`, 0.30, radius 1.2),
4. optional light noise reduction (`CINoiseReduction`, off by default).

Status: **built and ad-hoc signed, NOT installed, extension NOT activated** (staged only).

## Architecture and why

```
HP camera --AVFoundation 2560x1920 420v--> HP5MPHD.app (menu bar, LSUIElement)
   crop/Lanczos/sharpen with Core Image into IOSurface BGRA buffers
   --CMIO sink stream--> camera extension (relay only) --source stream--> FaceTime / Zoom / Chrome ...
```

* **CoreMediaIO Camera Extension** (`Contents/Library/SystemExtensions/com.hp5mphd.vcam.camera.systemextension`) published as device "HP 5MP HD",
  with a source stream (what apps read) and a sink stream (where the host app writes frames). This is the pattern of Apple's
  "Creating a camera extension with Core Media I/O" sample / WWDC22 session 10022 (and the open-source `ldenoue/cameraextension`).
* **The host app opens the physical camera, not the extension.** Reasons: (a) camera TCC permission is per client; Apple's own
  `UVCAssistant.systemextension` needs the private `com.apple.private.tcc.manager.check-by-audit-token` entitlement, which a third party cannot have,
  so a third-party extension opening a USB camera is unreliable; (b) on this machine sandboxed processes cannot reach `/dev/dri`, so the custom
  XeMTL Metal driver (and Core Image on the GPU) is only dependable in the unsandboxed host app (see HP-NOTES webcam entries). The extension
  therefore does no GPU work at all (it links no Metal/CoreImage), it only relays IOSurface-backed frames.
* **Camera only runs while someone watches.** The extension publishes `run=<0|1>;fmt=<n>` on a custom source-stream property. The host app
  (started by a user LaunchAgent) polls it once a second plus a property listener; it starts AVFoundation when a client starts the virtual camera
  and stops 2.5 s after the last client leaves. Idle cost: one 1 s timer with 250 ms leeway; camera LED and USB stream are off.
* **Resilience.** Sleep: capture stops on `willSleep`, link is dropped, reconnect 2.5 s after wake. USB re-enumeration / disconnect / session
  runtime error / no frame for 3 s: capture restarts with back-off (1,2,4,8,10 s). Extension crash or upgrade: the status read fails, the host reconnects.
  While no host frames arrive, the extension sends a dark "waiting for the HP camera feed" placeholder instead of freezing.
* No MetalFX, no custom shaders. If the GPU path fails 5 frames in a row the app falls back to the Core Image software renderer
  (menu: Renderer). CPU rendering needs about 85 ms/frame here, so it cannot sustain 30 fps; it is a last-resort fallback.

## Power

Measured (offline tool, one 2560x1920 BGRA frame, 1080p output, steady state of 8 renders, GPU = XeMTL, on AC):

| path | ms/frame | note |
|---|---|---|
| crop + scale only | 2.2 | |
| bilinear + sharpen | 11.1 | |
| Lanczos + sharpen (default) | 22.7 | fits the 33 ms budget, GPU roughly 2/3 busy while streaming |
| CPU software renderer | 85 | too slow for 30 fps |

Notes: on battery the GPU clock floor is lower (HP-NOTES: battery gt_min 800), so expect more than the AC numbers. Menu items
**"Lanczos scaler"** (off = bilinear, about half the GPU time) and **"Use bilinear scaler on battery"** (off by default) trade a little scaling
quality for power. Nothing in this package changes system power settings, kexts, or OpenCore. CPU/GPU cost while streaming
was **not** measured live (no load tests on the live machine); it is estimated from the offline timings above.

## Contents

* `HP5MPHD.app` ad-hoc signed host app with the embedded extension (built by `build.sh`).
* `hpcam-offline` offline tool: runs the production pipeline on one frame and writes PNGs (`./hpcam-offline outdir [--input native.png] [--gpu] [--bench]`).
* `samples/` before/after PNGs from a real 2560x1920 capture (a dark scene; `compare-detail-...png` is baseline left, processed right, 2x zoom).
* `install.sh`, `uninstall.sh`, `LaunchAgent.plist.in`, `SHA256SUMS`, `src/`.
* Rebuild: `./build.sh` (Command Line Tools only, no Xcode). `SANDBOX=0 ./build.sh` builds the extension without App Sandbox (fallback, see below).
  Bump `VERSION=1.0.1 BUILD=2 ./build.sh` when replacing an installed copy.

## Install (you run this)

```
cd ~/hackintosh/usb/webcam-hd-20261221
./install.sh
```

It asks for sudo only to copy the app to `/Applications` (macOS only lets apps in `/Applications` activate system extensions). Then:

1. The script runs `HP5MPHD --activate` as you. macOS shows an approval request: **System Settings > General > Login Items & Extensions >
   Camera Extensions** (or Privacy & Security): switch on "HP 5MP HD". The script waits up to 10 minutes.
2. It installs `~/Library/LaunchAgents/com.hp5mphd.vcam.plist` so the menu-bar app starts at login. Click OK on the one-time Camera access prompt for HP5MPHD.
3. Open FaceTime/Photo Booth/a browser camera test and choose "HP 5MP HD".

`DEV_MODE=1 ./install.sh` additionally runs `sudo systemextensionsctl developer on` (loads extensions that are not notarized / not from a team and
relaxes the /Applications requirement). It should not be needed because your SIP config already disables Kext Signing and the app lives in /Applications;
use it only if activation is refused. Undo with `sudo systemextensionsctl developer off`.

## Uninstall

```
./uninstall.sh
```
Stops the app, removes the LaunchAgent, deactivates the extension (fallback `sudo systemextensionsctl uninstall - com.hp5mphd.vcam.camera`),
deletes `/Applications/HP5MPHD.app`, resets its camera permission. A reboot may be needed for macOS to forget the extension completely.

## Verify after install

* `/Applications/HP5MPHD.app/Contents/MacOS/HP5MPHD --status` shows `enabled=true`; `systemextensionsctl list | grep hp5mphd` shows `[activated enabled]`.
* Menu-bar camera icon: status line says "idle (camera off)" until an app opens "HP 5MP HD", then "streaming 1920x1080 (gpu)".
* Camera LED is off whenever no app uses "HP 5MP HD".
* Logs: `log stream --predicate 'process == "HP5MPHD" OR process == "com.hp5mphd.vcam.camera"'`.
* Resolutions: 1920x1080 is the default format; apps that let you choose can switch to 2560x1440.

## What was verified (build time, nothing activated)

Proven: build succeeds; `codesign --verify --deep --strict`; entitlements and Info.plists lint; the extension links only system libraries
(no Metal/CoreImage); the host app launches with the restricted `system-extension.install` entitlement under your AMFI settings and talks to sysextd
(`--status` replies "extension not installed"); the HP camera opens at 2560x1920 420v @ 30 and delivers frames; the processing pipeline
(CPU and GPU renderers) runs on that real frame and produced `samples/*.png`; timings above.
Static evidence only: sysextd treats a missing Kext-Signing protection (`csr_check(CSR_ALLOW_UNTRUSTED_KEXTS)`) as "SIP is off, requirement always", so the
ad-hoc signature should be accepted; the "app must be in /Applications" rule is enforced by sysextd strings.

## Not verified (needs your install)

Extension activation and approval flow; the extension loading with the App Sandbox and an ad-hoc `group.com.hp5mphd.vcam` app group; the CMIO
sink/source frame path end to end; the status property round trip; real client apps (FaceTime, Zoom, Chrome, Teams); sleep/wake and USB re-enumeration handling;
live CPU/GPU/battery cost while streaming.

## Risks and troubleshooting

* An ad-hoc app group has no provisioning profile. If the sandboxed extension fails to start (check `log show --last 5m --predicate 'process == "sysextd"'`
  and `Console` for "sandbox"/"container" errors), rebuild with `SANDBOX=0 ./build.sh` and reinstall (bump the version first).
* Any local process can push frames into the sink stream (same as Apple's sample). The extension only accepts frames matching the active size.
* GPU rendering depends on the custom XeMTL driver; on repeated Core Image failures the app falls back to CPU, which is too slow for 30 fps. Switch
  Renderer/scaler from the menu if the picture stutters.
* Camera permission is per app: the first time, macOS asks for HP5MPHD (host) and separately for each client app (Zoom, Chrome, ...) to use "HP 5MP HD".
* Quitting the menu-bar app leaves the camera device visible but showing the "waiting" placeholder; it is not restarted until next login (LaunchAgent `KeepAlive` only on crashes).
* The other HP camera app paths (Photo Booth directly on the physical camera) are untouched.
* This package never touches OpenCore, kexts, sysctls, pmset or the debug.arlhwp keys.

## Battery notes beyond this camera

The request to research battery optimisation for drivers/kexts was handled as research only. The web search backend was blocked by CAPTCHA, the Apple
energy guide page returned no text, and the only substantive source retrieved was Dortania's OpenCore power-management page (CPUFriend LFM/EPP tuning, no
SMBIOS-independent change needed). The project already has the matching items: XCPM + CPUFriendDataProvider LPM cap (2.8 GHz on battery), battery GPU floor 800 MHz, xegfx tune daemon re-asserting the
floor, no system sleep. No system, kext or OpenCore change was made or staged here; those need their own one-change-per-boot task.
