# Inventory: everything this hackintosh keeps inside macOS (2026-12-15, macOS 26.7.3 / 25G342)

Gathered read-only: `kmutil showloaded`, `kmutil inspect -A` on the Aux KC, `/Library/{Extensions,GPUBundles,LaunchDaemons,LaunchAgents}`, `~/Library/LaunchAgents`, `/usr/local`, `/var/db/xegfx`, the NVRAM variable *names* (identity values were not read), and every installer under `usb/` and `tools/`.

Status key:
- **OC**: already comes from OpenCore, so it survives any reinstall.
- **OC-able**: can move to OpenCore. It is staged in `efi-stage/` as a trial.
- **macOS**: has to live on the Data volume. `post-install.sh` restores it.
- **manual**: cannot be automated.

## 1. Kexts

| Component | Where it loads from now | What installed it | Status | Evidence / how |
|---|---|---|---|---|
| Lilu, VirtualSMC + plugins, CPUFriend(+DataProvider), ThinkBookHWPFix 1.1.7, CpuTscSync, CpuTopologyRebuild, AMFIPass, RestrictEvents, ECEnabler, NVMeFix, USBToolBox+UTBMap, VoodooI2C/HID/GPIO, VoodooPS2, VoodooHDA_BL, ArlDmic, BrightnessKeys, BlueToolFixup, BTLEAdvFixup, IntelBluetoothFirmware, ForbiddenItlwm, S0ixStandby, DeepIdleInputWake, HPECWake, RealtekRTL8111, AppleMCEReporterDisabler (UEFIGraphicsFB, AirportItlwm, IntelBTPatcher and WhateverGreen are present but disabled) | Boot KC, injected by OC (`kextstat` addresses 0xffffff80...) | `EFI/OC/Kexts`, `config.plist` Kernel->Add | **OC** | Nothing to do. |
| `XeGfx.kext` (core; installed binary sha256 19ce511a… at snapshot time, 743c6aac… installed 03:16, untested) | Aux KC (0xffffff7f...) | `install-video-system.sh core` and earlier installers | **OC-able (trial)** | Its `OSBundleLibraries` list only kpi.*, IOPCIFamily and AppleACPIPlatform, which are all in the Boot KC. GuC, HuC and GSC firmware are linked into the binary (`xg_fw_embedded`; the three `.bin` blobs were found byte-for-byte inside the executable), and `xg_fw_load` checks that table before calling `OSKextRequestResource`. That call cannot work for an OC-injected kext, because no bundle exists on disk. samwu07's MTL ThinkBook injects the XeGfx core through OC on Sequoia for exactly this reason (`opencore/build_clean07.py:8-11`). Staged: `efi-stage/Kexts/XeGfx.kext` plus the `install-efi.sh xe-core` entry. |
| `XeNative.kext` 0.17 (HP backlight table, ad-hoc re-signed) | Aux KC | `install-brightness.sh` | **OC-able (trial)** | Depends only on kpi.* and IOPCIFamily, and has no resources. Staged next to the core. |
| `XeGfxDisplay.kext` 0.5 (fbwake v3) | Aux KC | `install-fbwake.sh` | **macOS** (Aux KC) | Links `com.apple.iokit.IOGraphicsFamily`. |
| `XeGfxIntelFB.kext` 0.5 | Aux KC | `install-hp-src.sh` | **macOS** (Aux KC) | Links IOGraphicsFamily and IONDRVSupport. |
| `XeGfxAGDC.kext` 0.1 | Aux KC | same | **macOS** (Aux KC) | Links `com.apple.AppleGraphicsDeviceControl`. |
| `XeGfxAccel.kext` (NMXAccel) 0.1 | Aux KC | same | **macOS** (Aux KC) | Links IOAcceleratorFamily2, IOGraphicsFamily and IOSurface. `MetalPluginName = ../../../Library/GPUBundles/XeMTLDriver`. |
| HighPointIOP/RR, AppleMobileDevice | Aux KC | ship with macOS | n/a | Apple's own. They log the same "restricted lookup table" error, which shows that message is harmless (see README). |

Why those four can't move to OpenCore (proven on this machine):
- `kmutil inspect -B BootKernelExtensions.kc` lists only IOSurface out of the families they need.
- `kmutil inspect -S SystemKernelExtensions.kc` lists IOGraphicsFamily 600, IOAcceleratorFamily2 487.4.4, IONDRVSupport 600 and AppleGraphicsDeviceControl 8.1.12.
- OC injects only into the file boot.efi loads (the Boot KC). OcAppleKernelLib resolves dependencies only inside that cache.
- `Kernel->Force` needs the executable on the system volume. `/System/Library/Extensions/IOGraphicsFamily.kext`, `IONDRVSupport.kext` and `IOAcceleratorFamily2.kext` contain only Info.plist and `_CodeSignature`; there is no `Contents/MacOS`.
- `Kernel->Block` acts only on the prelinked/Boot KC, so it can't hide the System KC copies to make room for injected ones.
- Re-creating those families in the Boot KC would mean rebuilding Boot/System KCs with a KDK (the OCLP approach), which is forbidden here.

## 2. Userland (Data volume)

| Item | What installed it | Status | Notes |
|---|---|---|---|
| `/Library/GPUBundles/XeMTLDriver.bundle` (XeMTLDriver with 422 + usage patches, air-runtime/libLLVM.dylib) | Honor `install-v1.0.0.sh`, `install-camfix.sh`, `install-camfix-usage.sh` | **macOS** | Metal loads it through the accelerator's `MetalPluginName`. OC can't place files on APFS. `/Library/GPUBundles` comes from the system template with the SIP label `KernelExtensionManagement`, so writing it needs csr bit 0x2 (0x0A43 has it; OC sets csr). |
| `/Library/GPUBundles/xemtl/{air-opt, libvulkan_intel, libxemtl_translate, libdrm.2 (camfix), libavcodec.63, libavutil.61, libintelxeav1dec (in-process build)}`, `enable-sandbox-xgdr`, `../xemtl-allow.txt` | Honor installer, camfix, `install-video.sh userland` | **macOS** | |
| `/Library/GPUBundles/xemtl/spvcache` (1777), `aircache` (1777) | tune daemon (chmod), runtime | **macOS** (cache) | spvcache is optionally restored from `spvcache.tar.gz` (48 MB). aircache rebuilds itself. |
| `/Library/Application Support/ArlDmic/{arldmicd (NHLT build), dmic-blob.bin, sof-arl.ri}` | `install-mic.sh`, `arldmic/hp/install-hp-dmic.sh` | **macOS** | The kext is already in OC. The daemon loads the SOF firmware and the NHLT blob from userland. Moving them into the kext would need an ArlDmic source change. |
| `/Library/Audio/Plug-Ins/HAL/ArlDmic.driver` | `arldmic/userspace/install.sh` | **macOS** | CoreAudio HAL plug-in. |
| `/Library/Displays/.../DisplayVendorID-dae/DisplayProductID-148d` + `com.apple.windowserver DisplayResolutionEnabled` | `hidpi-enable.sh` | **macOS** | HiDPI modes. |
| `/usr/local/bin/{xegfx-hp-tune.sh, hp-powerwatch, hp-power-profile, hp-cpufreq, xebright, xebrightkeys, xenative-ctl, xenative-stride.sh, xegfx-gpufloor.sh}` | install-tune, power-switch, cpu-freq, install-brightness, Honor installer | **macOS** | |
| `/var/db/xegfx/{power-profile=balanced, sleep-enabled, brightness (666)}` | power-switch, sleep-mode.sh on, install-brightness | **macOS** | Logs and backups in there are not restored. |

## 3. launchd jobs

| Job | Runs | Status | Can it be avoided? |
|---|---|---|---|
| `org.hp.xegfx-tune` (LaunchDaemon) | `/usr/local/bin/xegfx-hp-tune.sh`: creates `/private/tmp/xemtl-ws-nowait` and `xemtl-sync-app-surf` (tmp is wiped every boot), `chmod 1777 spvcache`, sleep policy per boot entry, and the AC/battery loop (GT floor/boost sysctls, HWPFix EPP) | **macOS** | Not today. The /tmp flags need XeMTL to default them on (userland patch). The GT floor/boost could become kext defaults or boot-args (see §5). The EPP switch on AC/battery needs a power-source listener: either this daemon or new HWPFix code. |
| `org.xenative.stride` | `xenative-stride.sh`: Honor stride fix. It skips on HP (stride 120) and only logs. | **macOS** (could drop) | Restored to match the current state. Safe to remove. |
| `com.thinkbook.arldmicd` | DMIC daemon (KeepAlive) | **macOS** | |
| `org.hp.xebrightkeys` (LaunchAgent, all users) | brightness keys → XeNative PWM | **macOS** + **manual** Accessibility approval | TCC approval can't be scripted without MDM. |
| `io.github.labrouss.ridgekey` + `.agent`, PAM `sudo_local`, SecurityAgent plug-in | RidgeKey 1.1.2 (fingerprint) | **manual** (own installer) | Re-run `usb/ridgekey-1.1.2/install.sh` and re-enrol the finger: the print record is biometric data and is deliberately NOT in the payload. |
| `com.carriez.RustDesk_*`, Google updater, Sideloadly, ParrotAudioPlugin | third-party apps | out of scope | Reinstall the apps themselves. |
| **new:** `org.hp.oc-portable.selfheal` | `post-install.sh --selfheal` at boot | added by post-install | If the Aux KC lacks one of the XeGfx kexts present in /Library/Extensions (after an OS update or reinstall), rebuilds it once per (build, kext set) and writes `/var/db/hp-oc-portable/REBOOT-NEEDED`. It never reboots. |
| **new (package route only):** `org.hp.oc-portable.firstboot` | `post-install.sh --firstboot` | from HP-OC-Portable.pkg | One-shot: runs the install at the first boot, then restarts once. |

## 4. NVRAM

| Variable (GUID 7C436110) | Set by now | Status |
|---|---|---|
| `boot-args`, `csr-active-config` (0x0A43), `SystemAudioVolume`, BT keys, `run-efi-updater`, `revcpu*`/`rtc-blacklist` (OC GUID) | config.plist Add + Delete | **OC** |
| `xegfx-disp-phase/trial/expose/fail` (gate), `xegfx-disp-kms=3` | config.plist Add + Delete in OC and OCXE (make_variants / prekms fix); `hidpi-4k.sh` writes kms from macOS too | **OC**: the macOS-side writes are redundant |
| `xegfx-disp-starts`, `xeintelfb-starts` | kernel counters | **OC**: listed in Delete |
| `xegfx-media-gt` (now 2 = off) | `install-video.sh gate`, `install-gt1-retry-*.sh arm`. The kernel rewrites 1→2 (one-shot). | **left in macOS on purpose.** Unset means off, which is the safe default after an NVRAM reset or reinstall. A config Add+Delete would wipe a macOS-side arm before the kernel reads it and break the GT1 test workflow. Make it a config key only once GT1 works: `xegfx-media-gt=<03000000>` + Delete. |
| `xegfx-vt-oop` (unset), `xegfx-disp-ext` (unset) | install-video-system.sh gate / extdisp tool | same: unset is off. Opt-in goes into config Add+Delete once proven. |
| `ROM`/`MLB` (Apple GUID) | OC PlatformInfo | **OC**: never copied into this kit |

Every NVRAM setting this stack needs is already in config.plist. Nothing in `post-install.sh` writes NVRAM.

## 5. sysctl / pmset / preferences

| Setting | Set by | Can it move? |
|---|---|---|
| `debug.xegfx_gt_min` 1800, `debug.xegfxaccel_iop_xe_boost_{us 0, hold_ms 300, mhz 1800}` | tune daemon (balanced: same on AC and battery, so effectively static) | **Not without a kext change.** No boot-arg exists: `src/NvGfx-combined` parses no gt_min/boost argument, and the default is `gIopXeBoostUs = 3000` in `kexts/NVRM/accel/nvrm-accel.cpp:2033`. Suggestion for the XeGfx maintainer: `xegfxgtmin=` / `xegfxboost=` boot-args, so these move into OC boot-args and the daemon only handles AC/battery. |
| `debug.hphwp.epp_override` (AC 32, battery 128) | tune daemon | The AC default is already the boot-arg `arlhwp_epp=32`, and `hphwp_pl1/pl2=1024` are already boot-args. The battery switch needs a power-source event (daemon, or new HWPFix code). |
| pmset: `sleep 0 hibernatemode 0 standby 0 autopoweroff 0 powernap 0 tcpkeepalive 0 proximitywake 0 womp 0 ttyskeepawake 0 lidwake 1`, displaysleep 5/10, lowpowermode 0/0, disablesleep (per boot, by the daemon) | install-tune.sh, sleep-mode.sh, power-switch | **macOS**: pmset lives in /Library/Preferences. post-install.sh re-applies it (LPM stays off on battery, user rule). |
| `com.apple.SoftwareUpdate AutomaticDownload/AutomaticallyInstallMacOSUpdates = false`, `com.apple.commerce AutoUpdate = false` | tune-gop.sh | **macOS**: restored. `BlacklistAppleUpdate=true` in OC also blocks firmware updates. |
| per-user: reduceTransparency/motion, animation tweaks | tune-gop.sh (GOP-era mitigation) | not restored (per-user, cosmetic) |
