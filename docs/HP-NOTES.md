# HP ProBook 4 G1i 14 — OpenCore EFI notes

Base: change-48/HONOR-MagicBook-Art-14-2025-Hackintosh (same Core Ultra 7 255H / Arc 140T / ARL-H PCH).
Rebuilt for this HP from its own ACPI dump (`acpi-dump/`).
- Rebuild EFI: `wsl python3 -I scripts/build_efi.py /mnt/c/Users/Administrator/hackintosh`
- Validate: `wsl tools/oc/x/Utilities/ocvalidate/ocvalidate.linux EFI/OC/config.plist`
- Check for newer kext releases: `bash scripts/check_latest.sh`

Private: `EFI/OC/config.plist` holds the generated serial/MLB/UUID and the LAN MAC (ROM).
`acpi-dump/msdm.dat` holds the Windows product key. Do not share either.

## Target OS
- **macOS Tahoe 26.x only.** macOS 27 has no Intel build. Apple shipped it for Apple silicon only on 2026-09-14.
- The only x86 attempts at 27 are pre-alpha desktop projects (macOS27-HacktinMac, NullMoth Liberator). They don't cover Arc 140T or laptops.
- Tahoe 26.7.x is security-only from now on. OpenCore 1.0.8 and Lilu 1.7.x boot every 26.x point release.

## What changed vs the Honor EFI
- Removed Honor's full `DSDT.aml` and the Honor-only SSDTs (TPIN/TPDS/TPRD/GPI0/RMNE), plus the GPI0/PNLF renames.
- `APIC.aml`: HP's MADT is x2APIC-only (type 9), which macOS can't parse. It's rebuilt as Local APIC (type 0) by `scripts/mkmadt.py`, and the original is dropped via ACPI->Delete.
- `SSDT-PC02-OFF`: hides the secondary host bridge PC02 from macOS if it ever gets created.
- `SSDT-XOSI`: answers Windows strings up to "Windows 2017", HP's own maximum. Needed so the I2C touchpad and touchscreen expose their I2C `_CRS`.
- Kexts:
  - Added ECEnabler 1.0.6, for HP's 16-bit EC battery fields.
  - Added RealtekRTL8111 3.0.0 and enabled NVMeFix 1.1.3.
  - Updated IntelBluetoothFirmware/IntelBTPatcher to 2.5.4 (lshbluesky fork: Bluetooth idle suspend, about 3 W less idle power).
  - Removed NullEthernet, AppleALC (Tahoe removed AppleHDA, so AppleALC does nothing) and SMCSuperIO (laptops have no SuperIO chip).
  - Realtek LAN marked `built-in` in DeviceProperties, which iMessage and the App Store need for en0.
- UTBMap rewritten from a real port dump (see USB below).
- `AppleXcpmCfgLock=true`, because the CFG Lock state is unknown. Check it with the `ControlMsrE2` tool in the picker.
- Boot-args: `itlwm_cc=VN`, and `-vi2c-force-polling` for the first boot.
- Removed the XeGfx-related boot-args (`xegfxaccelboot=1 nmxintel gfxrst=4`). Add them back only after installing the graphics stack.

## Kext status (checked 2026-12-13)
Every shipped kext is the newest published version or newer (Honor dev builds: Lilu 1.7.3, VirtualSMC 1.3.9, WEG 1.7.2, RestrictEvents 1.1.7, VoodooPS2 2.3.8, BlueToolFixup 2.7.3).
- Wi-Fi: AirportItlwm "AirportBZ" Tahoe build from the Honor repo. It's the only build that drives AX211 CNVi 0x7740. laobamac, kgp, Ersiter and ForbiddenItlwm don't list 0x7740 with AX211 firmware, so don't swap.
- Touchpad/touchscreen: Honor's VoodooI2C 2.9.1 with Arrow Lake I2C + INTC105E GPIO is still the only build. Upstream has no Meteor Lake or Arrow Lake GPIO support.
- Audio: VoodooHDA_BL 3.7.0 (layout 97), the same as change-48/ALC256-ARROWLAKE-HDA. Alternatives are laobamac/SimpleHDA and NMXAudio. Never load NMXAudio together with VoodooHDA.

## BIOS (F10)
- Secure Boot: off. It's already off.
- VT-d: off if available. `DisableIoMapper` also covers it.
- X2APIC: off, if offered. APIC.aml covers it otherwise.
- Audio: choose HDA over SST/DSP if offered. The internal DMIC mic will not work in macOS.

## First boot troubleshooting (verbose `-v` is on)
- Stuck right after picker / `EB|#LOG:EXITBS:START`: in Booter Quirks try `DevirtualiseMmio=true`, then `SetupVirtualMap=false`, then `ProtectUefiServices=true`.
  - OpenCore 1.0.9 (dev) fixes booter patches on W^X firmware, and fixes `ProvideCurrentCpuInfo` on E-core laptop CPUs. Try it if CPU-info or booter errors appear.
- `Still waiting for root device`:
  - From a USB installer: temporarily disable UTBMap.kext and enable `XhciPortLimit`.
  - Internal SSD: add `nvme-no-apst`. Then suspect PC02/ACPI.
- Early reboot/panic around XCPM: likely the CFG Lock. Keep AppleXcpmCfgLock on, or unlock with ControlMsrE2.
- No touchpad: polling mode is on. The PS/2 keyboard (HPQ8002) works through VoodooPS2.
- No audio: check `voodoo-layout-id=97` / HDA mode in BIOS. Try laobamac/SimpleHDA instead of VoodooHDA_BL.

## USB
Map built from a Windows root-hub IOCTL dump (`scripts/dump_usb_ports.ps1`, output in `acpi-dump/usb-ports.txt`). Re-run after a BIOS update.

| Port | USB2 | USB3 |
| --- | --- | --- |
| USB-C #1 | XHCI port 1 | TXHC port 2 |
| USB-C #2 | XHCI port 3 | TXHC port 4 |
| USB-A #1 | XHCI port 6 | TXHC port 5 |
| USB-A #2 | XHCI port 9 | XHCI port 13 |

Internal: XHCI port 4 (fingerprint), port 5 (5MP + IR camera), port 10 (Bluetooth). 11 ports total.

## After install
- Graphics: boots on the UEFI GOP framebuffer (1920x1200, no acceleration, no brightness).
  - Arc 140T acceleration is experimental: the repo's `releases/v1.0.0/scripts/install-v1.0.0.sh` (XeGfx), or WTLIntelGfx (latest xeintelfb-0.10 pre-release, where 7D51 is listed as "runs").
  - Never rebuild the BootKC.
- Webcam: the HP 5MP camera is standard UVC (`usbvideo`, class 0E) and should work natively. The IR camera may show as a second camera, without Face ID/Hello.
- Touchscreen: ELAN2513 I2C HID through VoodooI2CHID.
- Not supported in macOS: the ELAN fingerprint reader, the NPU/GNA (Windows Studio Effects), and the DMIC microphones.
- AirDrop / Continuity Wi-Fi features: **not available** on AX211 CNVi 0x7740.
  - Intel AirDrop drivers (ForbiddenItlwm, minhnhan-tran) don't support this chip.
  - Real option: HP also ships this model with an M.2 MediaTek RZ616 card, so the slot likely has PCIe. A BCM94360NG plus OCLP root patches (or SimpleBCM) could work, but check the HP service guide and BIOS whitelist first.
  - Bluetooth Handoff and Universal Clipboard may work partly with Intel Bluetooth plus BlueToolFixup.

## Sleep / hibernate
- Firmware exposes only S0 Low Power Idle (Modern Standby). `_S3` is gated behind `SS3=0`, and FADT sets LOW_POWER_S0_IDLE. A forced S3 SSDT won't work, and hibernatemode 25 isn't a working route on these machines.
- Default (safe): run `sudo pmset -a sleep 0 standby 0 hibernatemode 0 autopoweroff 0 powernap 0 tcpkeepalive 0`. Use display sleep only.
- **Experimental S0ix sleep** (already shipped, disabled): S0ixStandby 0.10.2 + `SSDT-DEEPIDLE`.
  - Works on ThinkBook 14 G7+ (285H): 0.59 %/h, 2.5 s wake.
  - Checked: the HP DSDT has no `\_SB.LPS0`/`\_GPE.LXEN`, and PEPD is visible (`S0ID=1`), so no PEPFWD is needed.
  - Enable only after the install is stable, using a USB-stick EFI first. Turn on `S0ixStandby.kext` and `SSDT-DEEPIDLE.aml` in config.plist.
  - Then check `ioreg -l | grep IOPMDeepIdleSupported` = Yes.
  - The project notes HP firmware quirks; see its docs/LIMITATIONS.md.

## Validation (run after any change)
- `wsl tools/oc/x/Utilities/ocvalidate/ocvalidate.linux EFI/OC/config.plist`: OpenCore 1.0.8 schema check.
- `wsl python3 -I scripts/check_kexts.py EFI/OC`: checks kext dependency order, required versions, x86_64 slices, and that Min/MaxKernel admits Darwin 25.
- `bash scripts/check_acpi.sh`: loads the HP firmware ACPI plus the EFI SSDTs in acpiexec as Darwin, and prints `_STA` values. It also flags any name conflicts.
  - Expected: EC/USBX/ALS0/MCHC/BUS0/C000 = 0x0F, PNLF = 0x0B, STAS = 1 (RTC on, AWAC off), XOSI("Windows 2017") = true.
  - The `XHCI.RHUB.HSxx AE_NOT_FOUND` lines from HP's own SSDTs are an acpiexec artifact (NVS PU2C reads 0).
- Brightness/Fn keys: the HP EC sends hotkeys as HP WMI events (`WMIV.GVWE` from `_Q01/_Q02/_Q10-_Q13`), not as ACPI `Notify 0x86/0x87`. Brightness can't change on the GOP framebuffer anyway.
  - Once a GPU driver works, log the keys (VoodooPS2 `ioio` or `log stream`). If needed, add `_Q10/_Q11` → `Notify(PS2K, 0x0405/0x0406)`.

## Install procedure (offline 26.7.3 from InstallAssistant.pkg)
`~/Downloads/InstallAssistant.pkg` = com.apple.pkg.InstallAssistant.macOSTahoe 25.6.342, i.e. 26.7.3 build 25G342. It's the same build the Honor repo runs. Check with `scripts/pkg_version.py`.

1. Plug in a USB stick of 32 GB or more. In an Administrator PowerShell:
   - `powershell -ExecutionPolicy Bypass -File scripts\make_usb.ps1` lists the USB disks.
   - `... -File scripts\make_usb.ps1 -Disk N` wipes the disk (you retype its name to confirm). It then writes `OPENCORE` (FAT32: EFI + com.apple.recovery.boot) and `TAHOE` (exFAT: pkg).
2. Shrink C: in Disk Management for macOS: 120 GB or more, left unallocated. Turn off hibernate and Fast Startup first with `powercfg /h off`. Back up Windows before this step.
3. HP BIOS (F10): Secure Boot off; VT-d off if offered.
4. Boot the USB with F9, pick the OpenCore USB entry, then "macOS Base System" in the picker. Verbose `-v` is on.
5. In Recovery, Disk Utility: View > Show All Devices. Select only the free space and add an APFS volume "Macintosh HD". Do not touch the Windows partitions.
6. Recovery > Utilities > Terminal (offline install of 26.7.3):
   ```
   installer -pkg "/Volumes/TAHOE/InstallAssistant.pkg" -target "/Volumes/Macintosh HD"
   "/Volumes/Macintosh HD/Applications/Install macOS Tahoe.app/Contents/Resources/startosinstall" --volume "/Volumes/Macintosh HD" --agreetolicense --nointeraction
   ```
   Alternative (online): "Reinstall macOS" in Recovery over Ethernet. It installs the latest 26.7.x, not 25G342.
7. During the reboots, keep picking "macOS Installer" and then "Macintosh HD" in the OpenCore picker.
8. After setup: copy the USB EFI into the internal ESP next to `EFI\Microsoft`, keeping the Windows files. Add a BIOS boot entry for `\EFI\OC\OpenCore.efi`.
   - Then apply the sleep pmset settings above, and in Windows set `RealTimeIsUniversal=1`.

## Current disk state (2026-12-13)
- Hibernate is off (`powercfg /h off`), which also disables Fast Startup. Undo with `powercfg /h on`.
- New partition 4 `OCBOOT` (D:, FAT32 1.08 GB) after C:, holding `EFI\` and `com.apple.recovery.boot\` (Tahoe Recovery). C: was shrunk by 1.1 GB, and nothing else was touched.
- UEFI boot entry "OpenCore (HP macOS)" points to `D:\EFI\BOOT\BOOTx64.efi`. It's the last in the order; Windows Boot Manager stays default. The GUID is in `scripts/opencore_bootentry.txt`.
- C: couldn't shrink more: the last unmovable file is `\$Extend\$Deleted\...`, a deleted file still held open, which clears on reboot.
  - After a reboot, run `scripts\make_internal.ps1` (dry run), then `-Apply`. It skips OCBOOT and creates TAHOE (exFAT 18.5 GB + pkg) and MACOS (exFAT 100 GB placeholder).
- **Undo OCBOOT:** `bcdedit /delete {GUID}`. Then in Disk Management, delete D: and extend C:.

## Boot fix 2026-12-14: patched DSDT (ACPI "Namespace lookup failure" flood)
- Symptom: verbose boot fills with `AE_NOT_FOUND` for PCHS/PCHA/STAS/U4SE/CPID..., then `Method parse/execution failed`.
- Cause: macOS AppleACPIPlatform uses ACPICA 20160930, which defers module-level `If` bodies. HP's DSDT creates XHCI/HDAS/I2C/CNVW... inside `If ((PCHS != 0x04))`. A later load-time `Scope (_SB.PC00.HDAS)` fails, and ACPICA 2016 then discards the whole DSDT.
- Fix: `EFI/OC/ACPI/DSDT.aml` = firmware DSDT with 34 constant-true module-level If blocks rewritten to same-length Scope blocks: `PCHS!=4`, `PCHA==0`, `PU2C>=1..10`, `PU3C>=1..2`. The AWAC Else scope is retargeted. Package lengths are unchanged.
- Verified with acpiexec 20160930 built from source (`scripts/build_acpica2016.sh`): firmware DSDT gives the HDAS error, patched gives 0 errors.
- **After a BIOS update:** re-dump with `tools\acpidump.exe -b -n DSDT` into `acpi-dump\`, then run `bash scripts/make_dsdt.sh` and rebuild the EFI.
- OpenCanopy GUI: `PickerMode=External`, `Acidanthera\GoldenGate` theme, `PollAppleHotKeys` (Cmd+V verbose, Cmd+R recovery), Timeout 5. Verbose `-v` stays on until install works.
- C: shrink: the USN journal was deleted (`fsutil usn deletejournal`; Windows recreates it) and `defrag C: /X` was run to free space for TAHOE/MACOS.

## Boot fix 2026-12-14 #2: stall after "Successfully spawned CVMServer"
- Symptom: the kernel and early userland are fine (AirportItlwm IOC logs, VoodooInput actuator), and WindowServer (pid 78) starts. Then nothing happens after `cvmsServ ... Successfully spawned CVMServer`.
- Cause: it is **not** an Arc kext. No Arc/XeGfx kext is loaded at all. The cause is that nothing publishes an IOFramebuffer for the Arc 140T (no Apple driver for Xe-LPG), so WindowServer waits forever for a display.
- Fix: added `UEFIGraphicsFB.kext` 1.0.0 (acidanthera). It publishes the UEFI GOP framebuffer as a display, as MotoBook 60 Pro (Arc 130T) does. WhateverGreen is disabled and `-wegoff` removed.
  - Expect: 1920x1200 desktop, no acceleration or Metal, no brightness control. Installer/Recovery UI will be slow but usable.
- If it still stalls: boot with `-x` (safe mode) to rule out other kexts. Also try `amfi_get_out_of_my_way=0x1` removed, since some Tahoe builds dislike it in Recovery.

## Capturing the macOS boot log to OCBOOT (2026-12-14)
OpenCore logs (`opencore-*.txt`) stop at ExitBootServices. For the kernel and userspace boot log, use `capture.sh` on OCBOOT.
1. In the picker, select "macOS Base System" and hold **Win+S** (Cmd+S) to get the single-user shell `sh-3.2#`.
2. Run `mount -t msdos /dev/disk0s3 /opt`. OCBOOT is GPT entry 3; disk0s4 is ANHDV. `/opt` is an empty directory on the read-only BaseSystem.
3. Run `sh /opt/capture.sh`. It starts a nohup loop that rewrites `macos-boot-log/` every 15 s for 15 min (dmesg, `log show --last boot`, WindowServer/kernel filtered, ioreg/kextstat/ps at ~2 min) and syncs each pass.
4. Run `exit`; boot continues. When it hangs, wait 2 minutes and power off. Then read `D:\macos-boot-log\` in Windows.
- Tested on Linux with /opt replaced by a temp dir (`scripts/test_capture.sh`). Not yet tested on real Recovery. Single-user mode in Recovery could be disabled by Apple; in that case use the photo method.
- `bootlog.sh` is for when the Recovery GUI works: run `sh /Volumes/OCBOOT/bootlog.sh` in Terminal.

## Disk layout and install from the 20 GB image volume (2026-12-14)
| GPT | Win | Label | FS | Use |
| --- | --- | --- | --- | --- |
| disk0s3 | G: | image | exFAT 20 GB | `InstallAssistant.pkg` (26.7.3 / 25G342) |
| disk0s4 | F: | 123 | exFAT 120 GB | erase to APFS "Macintosh HD" in Disk Utility |
| disk0s5 | D: | OCBOOT | FAT32 1.08 GB | OpenCore EFI + Tahoe Recovery |

- The pkg is copied, not unpacked, on purpose. The payload (`Install macOS Tahoe.app`) needs symlinks, xattrs and Unix permissions, which exFAT can't store. The 17.1 GiB `SharedSupport.dmg` plus the app also wouldn't both fit in 20 GB. Apple's `installer` unpacks it correctly onto the APFS target.
- Recovery steps:
  1. Disk Utility, View > Show All Devices: erase only the "123" volume to APFS, named `Macintosh HD`.
  2. Terminal:
     ```
     installer -pkg /Volumes/image/InstallAssistant.pkg -target "/Volumes/Macintosh HD"
     "/Volumes/Macintosh HD/Applications/Install macOS Tahoe.app/Contents/Resources/startosinstall" --volume "/Volumes/Macintosh HD" --agreetolicense --nointeraction
     ```
  3. During reboots, pick "macOS Installer" and then "Macintosh HD" in the picker.
- Fix 2026-12-14 #3: OpenCore applies ACPI->Patch before ACPI->Add replaces the DSDT, so the `_OSI→XOSI` and CNVW renames never reached the patched DSDT. They are now baked into `DSDT.aml` (patch_dsdt.py).
  - Verified with ACPICA 2016 + Darwin: `\_SB.PC00._INI` sets OSYS=0x07DF, and `TPD0._CRS` returns I2cSerialBus(I2C0) + GpioInt(GPI0).
- `capture.sh` now mounts `disk0s5`.

## Post-install log analysis + fixes (2026-12-14)
How the logs were read: an APFS tool mounted the macOS Data volume as F:. Logs were copied to `maclogs\`, and the unified log was parsed with mandiant/macos-UnifiedLogs (built in WSL) via `scripts/parse_unifiedlog.sh` and `scripts/analyze_log.py`. Kernel/process greps use `scripts/grep_kernel.py` (`PROC=bluetoothd` to filter).

Findings and fixes:
- **RTC Power Loss (005) POST error.** The macOS clock started at 2023-01-01 (`RTC: getGMTTimeOfDay 1672531236`), so HP's BIOS reset the CMOS. Fix: in DSDT, RTC `_CRS` `IO(0x70)` length goes from 8 to 2 (tonymacx86 HP fix, baked into patch_dsdt.py), plus `Kernel>Quirks>DisableRtcChecksum=true`.
  - If 005 persists: add RTCMemoryFixup and narrow the blocked range with `rtcfx_exclude=` (try `58-59,DF-E0`; avoid `00-FF`).
  - Windows: `RealTimeIsUniversal=1` set, so the clock isn't 7 h off after macOS.
- **Bluetooth crash loop.** bluetoothd restarts every ~17 s with `bm3_usb ... Can't obtain vendorID and productID -- try again` for 8087:0033, and EXC_GUARD ips files pile up. That also caused the coreaudiod/audioaccessoryd XPC error flood.
  - Fix: reverted IntelBluetoothFirmware/IntelBTPatcher to Honor's 2.5.3, the known-good build on the same chip and the same 25G342. The lshbluesky 2.5.4 idle-suspend change is the suspect.
- Harmless, left as-is:
  - `Invalid type (Method) target Scope operator [RP01]/[RP06]`: HP RTD3 SSDT does a Scope inside module-level If for empty root ports. Only RP05 (LAN) and RP09 (NVMe) are populated.
  - `EC0._REG -> ITLB AE_BAD_PARAMETER`: a 16-bit BFC read at EC init, before ECEnabler hooks. The battery works (AppleSmartBattery polling).
  - `Could not install PciConfig handler for Root Bridge PC00`, `\_GPE` warnings, `Unsupported PCH`, `setGPURole nil IOGPU` (no GPU accel), the multitouch descriptor size warning.
- Working per log: NVMe (IONVMeController started, CRITICAL_WARNING=0), AirportItlwm, VoodooI2C touchpad (PrecisionTouchpad) + touchscreen, VoodooHDA, battery, USB maps, camera (UVCAssistant owns the HP 5MP).

## UI lag / "hang" in Setup Assistant (2026-12-14)
- Cause: no GPU acceleration. The WindowServer cpu_resource.diag shows `CompositorSW::CompositeLayersToDestination → CA::OGL::render` (software compositing) at 60 % CPU for 150 s right after boot. Tahoe's Liquid Glass blur/transparency makes it worse.
- Setup did not actually hang: Setup Assistant log shows `Making pane visible: AutoUpdate`, then `Did click alternate`, then `Next Pane` (19:40:27–30). Panes just take seconds to draw, and `Loading wallpaper snapshot timed out` / `Preflight timeout` are slowness symptoms.
- Mitigation: `sh /Volumes/OCBOOT/tune-gop.sh`. It turns on reduce transparency/motion, turns off animations, disables automatic macOS updates (kexts and DSDT are matched to 25G342), and turns sleep off.
- Real fix: XeGfx acceleration (Honor `releases/v1.0.0`), experimental.

## Arc 140T Metal acceleration (XeGfx) package (2026-12-14)
Source is the Honor v1.1.0 release asset `Arc140T-Graphics-Stack-v1.0.0.tar.gz` (SHA-256 2396bd8f… matches the release SHA256SUMS). Inner `SHA256SUMS.txt` is all OK. Same GPU 7D51 rev 03, same 25G342 build.
- `G:\arc-xegfx\` holds `install-hp.sh` and `v1.0.0\` (6 kexts XeGfx 0.0.44 / XeGfxDisplay 0.5 / XeGfxIntelFB / XeGfxAccel / XeGfxAGDC / XeNative 0.17, the userland XeMTLDriver+ANV, and spvcache).
- What install-hp.sh does:
  1. Preflight: build 25G342, 7D51 present, SIP 0x0A43, checksums.
  2. Backup to `/var/db/hp-xegfx-backup-<ts>`.
  3. Copies the kexts to /Library/Extensions, then rebuilds **only** the Aux KC with `kmutil create -n aux ... -z` (BootKC is never touched).
  4. Runs Honor's userland installer (`--with-spvcache --clear-icon-cache`).
  - `--rollback <dir>` undoes all of it.
- The stride daemon is installed but skips on HP (stride 120, not 195/3120x2080). It only logs to `/var/db/xegfx/stride.log`.
- OCBOOT now has 3 OpenCore copies. Each uses its own folder as root (verified in OpenCore.c: storage root = dir of OpenCore.efi).
  - `\EFI\OC` "OpenCore (HP macOS)": GOP/UEFIGraphicsFB, the default entry.
  - `\EFI\OCXE` "OpenCore XeGfx (HP)": UEFIGraphicsFB off, `xegfxaccelboot=1 nmxintel` (Honor flags).
  - `\EFI\OCSAFE` "OpenCore SAFE (HP)": GOP + `-x`. Safe mode skips the Aux KC, so this is the rescue path if XeGfx breaks boot.
  - Regenerate them after `build_efi.py` with `scripts/make_variants.py`.
- Procedure:
  1. Boot the GOP entry. Run `sudo bash /Volumes/image/arc-xegfx/install-hp.sh`.
  2. Reboot to "OpenCore XeGfx (HP)" via F9 or the OC picker.
  3. If it fails, boot SAFE and run `--rollback`.
- Known limits (Honor/WTLIntelGfx): no sleep, no external display, no VideoToolbox. Some Metal apps fail.

## XeGfx installed (2026-12-14 03:45)
- install-hp.sh ran OK on 25G342. The Aux KC went from 917 KB to 8.78 MB and contains all 6 kexts (XeGfx 0.0.44, XeGfxDisplay 0.5, XeGfxIntelFB 0.5, XeGfxAccel, XeGfxAGDC, XeNative 0.17). Userland is in /Library/GPUBundles, and the org.xenative.stride LaunchDaemon is installed.
- Backups: `/var/db/hp-xegfx-backup-20261214-034514` (Aux KC, kexts) and `/var/db/arc140t-backup-20261214-034517` (userland).
- Script fixes made on macOS:
  - The GPU check used `grep -q` under pipefail (SIGPIPE gave a false "not found").
  - `nvram` prints 0x43 as `C`.
  - Backups use `ditto --noextattr` because `/Library/GPUBundles` has the SIP xattr `com.apple.rootless`.

## XeGfx boot failure analysis + fix (2026-12-14 04:00, on macOS)
Logs: `/usr/bin/log show` (zsh's `log` builtin shadows it), boots identified by bootUUID plus launchd `boot-args`.
- Boot 3682FFD5 (OpenCore XeGfx entry):
  - `XeGfxIntelFramebuffer` was published, but the XeGfx core never loaded (no `debug.xegfx_stage`).
  - WindowServer's `newUserClient` on it returned `0xe00002be` (kIOReturnNoResources), then `CoreDisplay::Assert` in `CGXMappedDisplayStart`, then a WindowServer SIGABRT (`WindowServer-2026-12-14-034906.ips`).
- Boot E2ABE91F (normal GOP entry, XeGfx now in the Aux KC): XeGfxIntelFramebuffer and UEFIGraphicsFB were both on the panel. The log ends about 10 s after boot; it hung before WindowServer.
- Root cause: XeGfxDisplay publishes `IOResources XeGfxArm` (the match trigger for the XeGfx core) only when NVRAM 7C436110 has `xegfx-disp-phase=0x02 trial=0x01` (+`expose=0x01`, `fail=0x00`). Honor writes these in PORTING-PLAN step 10; install-hp.sh did not.
- Fix (`scripts/make_variants.py`): each OC entry Deletes and then Adds the gate keys, and clears `xegfx-disp-starts`/`xeintelfb-starts`.
  - OCXE: gates open, UEFIGraphicsFB off.
  - OC and OCSAFE: Honor's safe gate (phase/trial/expose 0, fail 1) + `-xeintelfboff`. XeGfx stays dormant, and the GOP path behaves like it did before the install.

## XeGfx black screen: hardcoded Honor panel timing (2026-12-14 04:10)
- Boot 6ABAB257 (OCXE, gates open): the full chain came up. XEGFX_DISPLAY claimed (score 20100), published XeGfxArm, the core loaded, NMXAccel started, enableController READY, and WindowServer connected.
  - But the mode was 3120x2080@120, pclk 900.864 MHz, pitch 12544, which is Honor's OLED. The HP panel (EDID CMN 0x148d, 1920x1200@60) stayed black.
- Source: XeGfx 0.0.44 at 0x24db6a..0x24dbf9. When the core cannot measure the firmware raster (gTimingMeasured=0), it fills gTimingWords / `measured-panel-timing` from hardcoded immediates labelled "firmware-raster-3120x2080". There is also a copy in __const at file offset 0x32b890.
- Fix: `scripts/patch_xegfx_timing.py` patches the immediates (same lengths) and the __const copy to the HP EDID DTD#1 (read from the Windows registry hive): 1920x1200, pclk 154.26 MHz, htot 2080, hsync 1968-2000+, vtot 1236, vsync 1210-1216−, 60003 mHz. Original bytes are verified first.
  - Output: `usb/arc-xegfx/hp-timing/XeGfx.kext`.
  - Install: `sudo bash usb/arc-xegfx/apply-hp-timing.sh` (saves the original to /var/db/hp-xegfx-orig, ad-hoc re-signs, rebuilds the Aux KC only). `--rollback` restores it.

## Arc 140T acceleration WORKING (2026-12-14)
After the timing patch, booting "OpenCore XeGfx (HP)" gives: Intel Arc 140T Graphics, Metal 3, 1920x1200 internal, `debug.xegfx_stage=7`, `iop_xe_flips` advancing (zero-copy flip path; `iop_ok=0` is expected there).
- Rescue path: "OpenCore (HP macOS)" (GOP, XeGfx gated off) or SAFE. Undo the patch with `sudo bash usb/arc-xegfx/apply-hp-timing.sh --rollback`; undo the whole stack with `install-hp.sh --rollback /var/db/hp-xegfx-backup-20261214-034514`.
- Still missing: brightness control (core reports no panel backlight, 0xe00002d8), sleep, external display, VideoToolbox. Bluetooth crash loop is unrelated and still open.

## Liquid Glass slow/glitchy under XeGfx (2026-12-14)
- Measured with acceleration on:
  - `debug.xegfx_rq`: WindowServer GPU jobs average 34.9 ms (15 % >50 ms, 7 % >100 ms) vs Honor's 12.8 ms at 2.8x the pixels. Other clients average 250 ms.
  - The xemtl log shows shader compiles of 25–134 ms (filter_blur/distance/primitive_image) and a compositor wait spike of up to 1796 ms.
  - The GPU is already pinned at 2250 MHz.
- Causes, compared with Honor's final setup:
  - `/private/tmp/xemtl-ws-nowait` is missing. This is Honor's A-79 "iron rule"; /tmp is wiped every boot, so it must be re-created.
  - `xemtl-sync-app-surf` is missing.
  - `spvcache` is 0755, so nothing new is ever cached and Liquid Glass shaders recompile every boot. Honor's final setting is 1777 (2,566 shaders, 0 misses).
  - The dynboost of 2000 MHz is not set.
- Fix: `sudo bash usb/arc-xegfx/install-tune.sh` installs the LaunchDaemon `org.hp.xegfx-tune` (`/usr/local/bin/xegfx-hp-tune.sh`), which applies all of these on every boot. Log: `/var/db/xegfx/hp-tune.log`. Remove with `--remove`.
- Result after reboot with org.hp.xegfx-tune: WindowServer GPU jobs average 1.4 ms (was 34.9 ms); 5 of 6310 over 50 ms, 0 over 100 ms. Other clients average 0.9 ms (was 250 ms). spvcache grew from 1219 to 1918 shaders, so caching works.
  - `/var/db/xegfx` is root-only: read the log with `sudo cat /var/db/xegfx/hp-tune.log`.
- Smoother pass: the tune daemon now stays resident with a power-aware GPU clock floor (Honor gpufloor rationale).
  - AC: gt_min 1800, boost_us 1500, boost_hold_ms 300.
  - Battery: 800 / 3000 / 150 (stock).
  - Vblank is real (i915 interrupt), and the pipe runs 1920x1200 @ 60.003 Hz. The panel's max is 60 Hz (its EDID has only 60 and 40 Hz modes).
- To apply: `sudo bash usb/arc-xegfx/install-tune.sh` (re-installs and restarts the daemon).
- Battery GPU-floor race: XeGfxAccel's boost saves gt_min, raises it to boost_mhz, then restores the saved value. A profile write mid-boost was overwritten (battery floor stuck at 1800). The loop now re-asserts the target floor every 15 s.
- CPU battery profile: `pmset -b lowpowermode 1` / `-c lowpowermode 0` (set by install-tune.sh). XCPM then applies CPUFriendDataProvider's LPM cap `machdep.xcpm.lpm_plimit_max_100mhz_ratio=28` (2.8 GHz) on battery; AC keeps 5.1 GHz HWP turbo. Check with `sysctl machdep.xcpm.lpm_enabled`: 1 on battery.

## Brightness (2026-12-14)
- XeGfx 0.0.44 has no backlight on this panel: "B1: core has no panel backlight (0xe00002d8 = kIOReturnNotReady)".
- Firmware leaves PWM controller 1 running (read through XeNative selector 18, a BAR0 read): `BLC_PWM_CTL1 0xC8250=0x80000000`, `FREQ1 0xC8254=0x4B00`, `DUTY1 0xC8258=0x4B00`. The panel's DPCD has no AUX backlight (`edp_cap 01/00/00`), so it's PWM only.
- Fix:
  - `scripts/patch_xenative_backlight.py` repoints XeNative `doReg` (selector 6) table entry 4 from PS_CTRL_A 0x68180 (panel fitter, unused at native resolution) to BLC_PWM_DUTY1 0xC8258. doRegSet, which the stride daemon uses, has its own table and is untouched.
  - `xebright` (CLI: `xebright 40`, `+10`, `-10`, `--save`, `--restore`; minimum 3 %).
  - The `xebrightkeys` LaunchAgent (NX brightness keys + F14/F15, step 6 %, restores the level at login; needs Accessibility).
  - Install: `sudo bash usb/arc-xegfx/install-brightness.sh`; undo with `--remove`.
- External display: the core leaves every non-eDP VBT child "to the firmware (not internal)", so the HDMI and USB-C DP children aren't driven. Not fixable without core source.

## Sleep decision (2026-12-14, research)
- The only working Arrow Lake S0ix + Xe acceleration setup is Fromnowon ThinkBook 14 G7+ (285H). It relies on a private XeGfx PM layer (`xg_i915_pm.c`, a sleep gate) that is not in public WTLIntelGfx 0.0.44–0.0.48 or in Honor's stack.
- Honor states that `XeGfxFramebuffer::setPowerState` is a no-op. The E16, MotoBook, samwu07 MTL and ThinkBook 16+ projects all have sleep off or untested. S0ixStandby 0.10.2 is the latest and lists no Arrow Lake platforms; polling-mode VoodooI2C cannot wake the machine.
- Decision: no system sleep. `install-tune.sh` sets `pmset -a sleep 0 hibernatemode 0 standby 0 autopoweroff 0 powernap 0 tcpkeepalive 0 proximitywake 0`, `disablesleep 1` (lid close doesn't sleep), and display sleep 5 min on battery / 10 min on AC. It also removes /var/vm/sleepimage.
- S0ixStandby + SSDT-DEEPIDLE stay disabled. Revisit only if a public XeGfx with suspend/resume appears.
- Research (2026-12-14): `B1 0xe00002d8` means the core's KMS level is below K2. `gXgKmsModesReady` is only set at `xegfx-disp-kms >= 3` after an i915 boot commit. NVRAM `xegfx-disp-kms` is unset here, and `debug.xegfx_disp` shows `level=2` with no B1 line.
  - The native slider path (XeGfxDisplay B1, as Fromnowon's ThinkBook does) would need K2 = a real i915 modeset at boot. It's unknown whether Honor's 0.0.44 supports that; untested and risky.
  - samwu07's MTL setup uses the same PWM DUTY 0xC8258 direct-write approach as `xebright`.
  - External display: no laptop repo drives a second display (XeMac drives external DP only as the sole display, and excludes Type-C).
  - VideoToolbox: only Fromnowon's tree (patches 0030–0033: media GT, HuC/GSC firmware, ANV video, VT decoder). It needs a source-rebuilt XeGfx, so it can't be applied to Honor's binary.

## Hardware video decode check (2026-12-14)
- `tools/vtcheck/vtcheck` (VTIsHardwareDecodeSupported) reports H.264 / HEVC / VP9 / AV1 / ProRes / MPEG-2 hardware decode: all **no**. Everything decodes in software.
- Honor's ANV (`libvulkan_intel.dylib`) has VK_KHR_video_decode_{h264,h265,av1,vp9}. But the XeGfx 0.0.44 core does not bring up the standalone media GT (no vcs/vecs engines) and embeds no HuC/GSC firmware (no mtl_huc_gsc.bin / mtl_gsc_1.bin, no `xegfx-media-gt` switch). There is also no VideoToolbox decoder plugin.
- The only working implementation is Fromnowon ThinkBook patches 0030–0033: kernel media GT + firmware, ANV video, the yusufklncc VT decoder, and XeMTL registration. It needs a source-rebuilt XeGfx; there are no prebuilt binaries. It can't be enabled on Honor's binary.
- Use IINA, mpv or VLC (software decode).

## Fan sensor, 802.11ax, microphone (2026-12-14)
- Fan: SMCSuperIO re-added with the generic EC driver. DeviceProperties `PciRoot(0x0)/Pci(0x1f,0x0)`: ec-device=generic, fan-count=1, fan0-addr=0x2E (EC0.FRDC), fan0-size=1, fan0-dividend=0x3C000. This matches HP's `\_TZ.GFRM`: RPM = (0x3C000 + FRDC/2) / FRDC.
  - Script: `scripts/apply_fan_wifi.py`. Re-run it after build_efi.py / make_variants.py.
- Wi-Fi: `itlwm_he=1` enables 802.11ax in the AirportBZ build (off by default; this build accepts only itlwm_he / itlwm_cc / -novht / -noht40).
  - The AX211-GF path in AirportBZ main (change-48 PR #1) has never been throughput-tested by anyone. Missing laobamac PRs #32 (160 MHz fallback) and #34 (RX copy).
  - Router tips: WPA2, channel 36–48, 80 MHz, then try 160 MHz.
- Temperatures beyond CPU: there is no VirtualSMC plugin for ACPI _TMP. The only option is YogaSMC (DYSMC, HP WMI sensor GUID absent here → manual EC field map, unverified). No GPU temperature source.
  - Battery TB0T needs a `CBSS` method (SSDT-BATS); the battery temperature field location in the HP EC is unknown.
- Internal mic: Arrow Lake DMIC is on the ACE DSP (IPC4). Every community SOF/SST DMIC kext (VoodooHDA-SOF, DMICadapt, TGLDmic, OhMyDSP…) stops at Raptor Lake. Not fixable; use the headset jack, a USB mic or a Bluetooth headset.

## XeGfx built from source + 3840x2400 HiDPI (2026-12-14)
- Source: NvGfx `5a19a73f` (XeGfx 0.0.44) on branch `hp-xe` in src/NvGfx. Applied ArrowWhatever kernel patches 0001-0004, 0008-0015, 0017-0018, 0020-0025, 0028-0030, 0035-0036 (all clean). Fromnowon 0004/0007/0012/0013/0022 applied clean; 0021 (IOSurface implicit GPU fence, for the webcam black screen) applied with one hunk merged by hand. 0019 dropped (needs 0018).
- Compiled-in panel DTD changed to the HP CMN 0x148d 1920x1200@60 (`gPanelEdidDtd` in xg_kext.cpp), so the binary timing patch is no longer needed.
- Deps: FreeBSD `e809c7d81` (2026-10-24, full `sys/`; latest FreeBSD breaks kobj), drm-kmod `c16de0f`, open-gpu-kernel-modules `610.57.04` (~/src/deps, for XeGfxAccel), `SDKROOT=.../MacOSX15.4.sdk`. Result: 424/424 sources, link, kpi and shadow checks OK; exports identical to Honor's core.
- Staged in usb/arc-xegfx/hp-src (Honor Info.plists, because the upstream Display/IntelFB plists match only 7D67). Install: `sudo bash usb/arc-xegfx/install-hp-src.sh`. Restore Honor: `--restore` (backup in /var/db/hp-xegfx-honor).
- HiDPI: override /Library/Displays/.../DisplayVendorID-dae/DisplayProductID-148d offers 3840x2400 (looks like 1920x1200), 3360x2100, 3200x2000, 2880x1800, 2560x1600. The scaled desktops need the eDP takeover (K2/K3 plane scaler): NVRAM `xegfx-disp-kms=3` (`hidpi-4k.sh on|off|status`). Only OCXE keeps that key; OC/OCSAFE delete it, so booting the default entry undoes it.
- First boot of the source build (05:32) went black: the core embedded no GuC because link.sh looks for `$XEGFX_FW/mtl_guc_70.bin` and linux-firmware keeps it in `i915/`. GuC fetch failed with -2, the GPU was "declared wedged", the accel never published, and XeGfxDisplay denied open(). The eDP takeover itself worked (1920x1200@60 commit OK, K3 fixed modes, scaler caps up to 3840x2400).
  Fix: build with `XEGFX_FW=~/src/xe-src/fw`, a flat dir holding Honor's exact `mtl_guc_70.bin` and LICENSE.i915. Check that the binary is about 4.50 MB and has `Contents/Resources/mtl_guc_70.bin`.
- The K2 placeholder framebuffer was hardcoded to 2560x1600 (ArrowWhatever's panel). It is now sized from the eDP preferred mode (commit 21653c9).

## Sleep (S0ix Deep Idle) and AirDrop — 2026-12-14, "OpenCore XeGfx (HP)" entry only

GPU side: XeGfx built from source with its own suspend/resume (src/NvGfx hp-xe c289d5e): XeGfxResident joins the
iGPU's IOPM tree; on sleep it runs i915's s2idle dev_pm_ops (prepare/suspend/suspend_late -> D3hot), gates every
user-client/DRM entry, saves and restores the hand-written GGTT PTEs (flip slots, KAPI scanout). ioreg property
`XeGfxPM` shows the last result. Boot-arg `xegfxpm=0` disables it.
Platform: scripts/apply_sleep.py (OCXE): S0ixStandby 0.10.2 (built from src/S0ixStandby), SSDT-DEEPIDLE,
Cpuid1Data Ice Lake E5060700 (was Comet Lake 55060A00), boot-args -s0ixd3 -s0ixnogpureset -s0ixwifipm -s0ixdbg
xegfx.irqoff_check=0 (Fromnowon ThinkBook 285H set). `--lidwake` adds SSDT-LIDWAKE (\_SB.LID has no _PRW; EC GPE 0x6E).
macOS: usb/arc-xegfx/sleep-mode.sh on|off|status; the tune daemon re-enables sleep only on XeGfx boots with the flag.
AirDrop: scripts/apply_airdrop.py (OCXE): ForbiddenItlwm 0.7.0-beta.4 Tahoe (AX211 + 25G342 verified) replaces
AirportItlwm, BTLEAdvFixup 0.9.13 replaces IntelBTPatcher, boot-arg -btleadv. Check:
`ioreg -l -w0 | grep -E '"ItlwmAWDL(InterfaceBuild|BuildCheck)"'` -> forbidden-0.7.0-beta.4 / verified.
make_variants.py re-applies both after recopying OCXE. Rollback: boot "OpenCore" (GOP) or OCSAFE; `--off` on either
script; full EFI copy in backups/EFI-20261214-061259.

### Follow-up 2026-12-14: lid/key wake, trackpad interrupts, internal mic, HiDPI confirmed
- Lid wake ON (SSDT-LIDWAKE) and key wake ON (DeepIdleInputWake 1.1.1, after VoodooPS2/VoodooI2C) in OCXE.
- Trackpad: scripts/apply_trackpad.py. VoodooI2C core built from master 1b660b6 (Honor's core is master-era: same
  exports) + Arrow Lake LPSS D3 context save/restore ported from ThinkBook patches/voodoo-i2c/lpss-pm (master merged
  the Lake controller, so the patch was re-applied by hand, gated to 8086:7778-777B); VoodooGPIO 733dc80 +
  ThinkBook gpio-intc105e (GPI_IS offset, 3-bit PAD_OWN). Honor's VoodooI2C core finds 0 missing GPIO symbols.
  -vi2c-force-polling removed in OCXE. Build: tools/hp/build-voodooi2c-core.sh, gpio-intc105e/build.sh (work dir
  src/vi2c/gpio-work), tools/hp/stage-voodooi2c.sh. ioreg `ArrowLakeLPSSContextRestored` = Yes after a wake.
- Internal mic: ArlDmic v1.0.0 (ThinkBook kexts/ArlDmic) built locally, kext in OCXE (scripts/apply_mic.py),
  userspace + SOF firmware: usb/arc-xegfx/install-mic.sh. Written for AppleHDA; with VoodooHDA the SD00/SD10
  layout should match (ISS=10) but the speaker bridge is untested here. -arldmicoff disables the kext.
- HiDPI confirmed live: looks 1920x1200, pixels 3840x2400 (tools/hidpi/cur).
- Each of apply_{sleep,airdrop,trackpad,mic}.py takes --off; make_variants.py re-applies all of them to OCXE.

### Webcam black (2026-12-14)
- Sensor/UVC fine: tools/cam/camprobe grabs 1080p 2vuy frames with real content (meanY ~97).
- Cause 1 (main): sandboxed apps (Photo Booth, FaceTime) can't open /dev/dri -> XeMTL "zero physical devices ...
  refusing to be the Metal device". The XGDR virtual-fd path (Fromnowon 0012/0013 kernel + 0014 libdrm) was off
  (no /Library/GPUBundles/xemtl/enable-sandbox-xgdr) and, once on, anv VM_CREATE failed with EINVAL: libdrm's
  emulated dma-buf fd table kept a stale entry whose pipe fd number + inode hash XNU reused for the new virtual DRM
  fd, so drmXeGfxIoctl routed it to efd_ioctl. Fixed in libdrm (usb/arc-xegfx/camfix/libdrm-hp-efd-vfd-collision.patch):
  each table forgets the other's entry for a number it hands out; virtual DRM fds bypass the efd lookup.
  Reproduced/verified with sandbox-exec denying /dev/dri + tools/cam/ioctltrace.dylib.
- Cause 2: XeMTL nvmtl_pixfmt had no GBGR422/BGRG422 -> 2vuy texture nil. tools/cam/patch_xemtl_422.py adds them.
- Install: sudo bash usb/arc-xegfx/install-camfix.sh [--no-422|--restore]; check with tools/cam/yuvtex.

### OCXE boot hang (2026-12-14 ~06:44) - bisect
- First OCXE boot after the EFI batch (06:13-06:16), the Aux KC rebuild (06:17) and camfix (06:43) froze on the verbose
  console right after the IOVersatile load failures (XeGfxDisplay had claimed GFX0). No unified log was persisted for that
  boot and there was no panic report -> hard freeze, not a userland hang. Last good OCXE boot: 05:54 (06B2340B).
- Step 1 (06:55): OCXE EFI reverted to the 05:54 state (apply_sleep/airdrop/mic/trackpad --off; files left on disk, disabled).
  Boots -> culprit in the EFI batch; re-enable one at a time (trackpad, airdrop, mic, sleep w/ CML CPUID, then ICL CPUID).
  Hangs -> Aux KC XeGfx PM build or camfix: sudo bash usb/arc-xegfx/install-camfix.sh --restore first.
- 07:0x: user asked not to revert without a found cause -> full batch re-enabled (identical to the pre-freeze config,
  backups/config-OCXE-prehang-20261214-065112.plist); make_variants.py back to all-on. Bisect not done.
- Second freeze photo (IMG_3401): the last line is VoodooGPIOMeteorLakeP registering hardware pin 0x4E / GPIO IRQ 0x80
  (padcfg0 0x80900102: level, RXINV, GPIROUTIOXAPIC) for the ELAN2513 touchpad right after its HID reset, then nothing
  -> interrupt storm from the new interrupt-mode VoodooI2C/GPIO. Trackpad back to Honor's polling build
  (apply_trackpad --off); sleep, AirDrop, mic kept on. Interrupt mode needs a level-IRQ mask/ack fix before retrying.
- Third freeze (IMG_3402, between 07:04 and 14:11) with the polling trackpad: same spot as the first (after the IOVersatile
  failures / NVRM-agdc lines), again no unified log, no powerd start, no panic -> trackpad was not the (only) cause.
  Common to all three: ICL Cpuid1Data, S0ixStandby+DeepIdleInputWake+LIDWAKE, ForbiddenItlwm+BTLEAdvFixup, ArlDmic.
  Step: Cpuid1Data back to Comet Lake (apply_sleep --cml), everything else left on. Next suspect if it still freezes:
  ForbiddenItlwm -> AirportItlwm (apply_airdrop --off).
- Fourth freeze (IMG_3405) with the Comet Lake CPUID: same spot -> CPUID not the cause.
  Key finding: on the OC boot WindowServer has NO XeGfx accel client (only generic IOAccelerationUserClient/IOFramebuffer),
  so it never loads XeMTL/libdrm there; only OCXE boots do. camfix (06:43: rebuilt libdrm, XeMTL 422 patch,
  enable-sandbox-xgdr) was therefore only ever tested in OC boots, and all 4 freezes came after it, each at the
  WindowServer GPU hand-off (right after XeGfxArm). Suspects inside camfix: the 422 mapping (G8B8G8R8_422 /
  B8G8R8G8_422 are Vulkan YCbCr formats that need a sampler Ycbcr conversion -> invalid use by WindowServer can hang
  the GPU) and the sandbox XGDR path now used by sandboxed login-time daemons (wallpaper etc.).
  Step: sudo bash usb/arc-xegfx/install-camfix.sh --restore (Honor originals in /var/db/hp-xegfx-honor), EFI unchanged.
- Fifth freeze (IMG_3406) with camfix restored (Honor libdrm/XeMTL, no sandbox flag): camfix ruled out. Last kernel line:
  "XeGfx: boot-armed by XeGfxBootArm resource; stages 1..7 start in 2000 ms" -> freeze during XeGfx bring-up, which
  only OCXE boots run (OC never arms it). Installed XeGfx = c289d5e (06:17); last good OCXE boot (05:54) = 21653c9, so
  c289d5e (xg_pm: IOPM attach under the GPU IOPCIDevice once i915 is up = stage 4, plus the gates) is the only XeGfx
  delta; the EFI batch is the other untested delta. Test: boot-arg xegfxpm=0 (kill switch in xg_pm_init) added to OCXE.
- 2026-12-14 14:35 OCXE boot with xegfxpm=0 reached the desktop -> the five freezes were the c289d5e GPU PM layer.
  Same boot: ForbiddenItlwm loaded but never attached: the AX211 is really 8086:7740 (spoof 7E40 is registry-only;
  IOPCIMatch compares config space), and ForbiddenItlwm has no BZ-family code at all (as line 35 already said).
  -> no Wi-Fi, no awdl0. Reverted to AirportItlwm (AirportBZ) + IntelBTPatcher (apply_airdrop --off).
  AirDrop on 7740 needs either AirportBZ's BZ transport ported into ForbiddenItlwm or ForbiddenItlwm's AWDL ported into
  AirportBZ; hal_iwx differs by ~18k lines. kevineduardo/ax210-airdrop-awdl-hackintosh has no 7740 support either.
- xg_pm v2 (src/NvGfx gpu/xegfx/shim/src/xnu/xg_pm.cpp, uncommitted; v1 copy in the session scratchpad): lock-free gate
  while open; attach >= 60 s after XeGfxResident start, state 1 flagged kIOPMInitialDeviceState (joining never calls
  setPowerState); setPowerState(0) suspends only between kIOMessageSystemWillSleep and power-on (priority sleep/wake
  notifier); GPU nub found from registry vendor-id/class-code. Built 14:44 (link/kpi/shadow checks ok), staged in
  hp-src. Install: sudo bash usb/arc-xegfx/install-xegfxpm2.sh (installs + removes xegfxpm=0; --off puts it back).
- Mic (2026-12-14 14:4x): "Internal Microphone (DMIC)" delivers ~-5 dBFS broadband noise in a quiet room and no
  trace of a 1 kHz tone played at full volume (tools/mic/miclevel, micdump) -> not audio. arldmicd builds the ThinkBook
  DMIC blob (3.84 MHz PDM, CIC 20 x FIR 4); HP NHLT DMIC blob (acpi-dump/nhlt.dat, 1544 B) = 2.4 MHz PDM (mic_control
  0x0e03), CIC 25 (0x0b001800), FIR A x2/119 taps, FIR B x6/489 taps, OUTCONTROL 0x00288044 x2. arldmicd patched to
  load /Library/Application Support/ArlDmic/dmic-blob.bin (what Linux SOF IPC4 sends: the NHLT blob verbatim), else
  the built-in one; stored gain was +48 dB (slider max), default +30. Install: sudo bash
  usb/arc-xegfx/arldmic/hp/install-hp-dmic.sh [--restore]. macOS 26 has no "ACPI Tables" in IORegistry.
- Mic FIXED with the NHLT blob (14:51): DSP boots, "DMIC blob: 1544 bytes ... (NHLT)"; a 1 kHz tone from the speaker
  shows up 304x above its neighbour bins (was 0.6-0.8x); quiet-room level -23 dBFS at +30 dB.

## AirDrop: ForbiddenItlwm + AirportBZ BZ port (2026-12-14, untested on hardware)
- Worktree src/ForbiddenItlwm-bz, branch hp-bz (from ForbiddenItlwm d11dfc9, 0.7.0-beta.4).
- AirportBZ hal diff vs itlwm 83c423e applied with full context (197/228 hunks), the rest hand-merged by
  tools/bz_port_merge.py (reproducible; diagnostics-only hunks left out). Per-function 3-way check:
  no hunk lands in a wrong function (git apply had put the v14 flags2 hunk into scan v12; fixed).
- Also: Info.plist IOPCIMatch +0x77408086; BZ -92 ucode + PNVM in itlwm/firmware; private MacKernelSDK
  copy with AirportBZ's IOPCIDevice MSI-X patch (configureInterrupts, vtable slot 3); ItlDma 4 GiB rule;
  ic_scan_abort field. MLD TX queue/priority changes are guarded to infrastructure (STA) mode so AWDL
  keeps ForbiddenItlwm's own paths.
- Firmware -92 advertises MLD_API_SUPPORT. ForbiddenItlwm's AWDL second MAC uses MAC_CONTEXT_CMD,
  which MLD firmware does not have: Wi-Fi is expected to work, AWDL/AirDrop likely needs an MLD port.
- Build: python3 tools/build.py --target tahoe. Staged: usb/airdrop-bz/ (install-forbidden-bz.sh, --off).
- AWDL MLD step 1 (tools/bz_awdl_mld.py): listener MAC + link + BCAST_MGMT snif sta on MLD; coex/peer paths still legacy.

## Slow CPU/GPU (2026-12-14 15:10, OCXE boot, AC 60 W, battery 100%)
- Measured (imul latency chain; add-imm chains are folded on these cores, don't use them):
  1 thread 3.2 GHz, all 16 threads 0.9 GHz each. GPU: SLPC req 2250 min 2000 but act 100 MHz (< RPn 800).
- macOS sees no limit (pmset therm: speed limit 100). S0ixStandby writes only LAPIC MSRs (not the cause).
- CPU+GPU capped together => package power cap (PL1) or PROCHOT, or XCPM HWP unit mismatch on Arrow Lake.
- Installed ThinkBookHWPFix (ThinkBook repo, built from usb/cpu-hwp/src with extra read-only telemetry:
  0x1FC POWER_CTL, 0x19C, 0x1B1, 0x64F limit reasons, 0x198) into OCXE. Read: sysctl debug.arlhwp
  (the telemetry node; PL1/PL2 from 0x610). Off: usb/cpu-hwp/install-hwpfix.sh --off.

## Panic 15:42 (Kernel-2026-12-14-154206.panic): thread_invoke preemption_level 1
- irq_work worker -> rcu_read_lock (sched_pin = critical section) -> irq_i915_sw_fence_work -> timer_shutdown_sync
  -> _callout_stop_safe(CS_DRAIN) -> pause_sbt -> xg_block: sleeping with preemption off, when the fence timer
  was running on another CPU. Pre-existing XeGfx race, not xg_pm.
- Fix (shim/src/fbsd/xg_task.c): drain spins (bounded 100 ms) when td_critnest != 0, like Linux del_timer_sync
  and like xg_lock's contended-mtx rule. Built with xg_pm v2, staged usb/arc-xegfx/hp-src (install-xegfxpm2.sh).
- 15:50 boot: BZ build failed at hal:dma-rx-ring (ENOMEM): BZ needs a 64 MiB DMA pool (8192 RX buffers);
  ported AirportBZ's pool size (ItlDma blockCount = 64 on 0x7740/0x272B).
- AWDL MLD step 2 (tools/bz_awdl_mld2.py): ADD_STA/REMOVE_STA in AWDL code -> STA_CONFIG / RX_BAID_ALLOCATION /
  STA_DISABLE_TX / STA_REMOVE (17 + 9 sites). Step 3 (bz_awdl_mld3.py): MAC_CONTEXT/BINDING -> MAC_CONFIG + per-MAC
  LINK_CONFIG (link id = MAC id; MAC 0 untouched) (5 + 6 sites). No legacy context/station command left in awdl*.
  Session protection already uses MAC id = link id. Installed in OCXE with -btleadv (AWDL on). Untested.
- 15:56 boot: BZ got past DMA, firmware ALIVE, then failed hal:nvm-wait-init-complete (35). Cause: PNVM name
  "iwlwifi-bz-b0-gf-a0-.pnvm" (read error 22) from the old reverse_strchr in itl80211/linux/kernel.h, which returns
  one past the last match. AirportBZ had fixed it; ported (build 360c5b45031e2078, in OCXE). No sleep tried that boot.

## 16:10 boot results / sleep wake fix (2026-12-14)
- Wi-Fi (ForbiddenItlwm BZ, build 360c5b45): ItlwmStartResult = started, PNVM iwlwifi-bz-b0-gf-a0.pnvm; en1 + awdl0 up.
  Join and AirDrop not yet checked.
- First real S0ix sleep (16:08:32): xg_pm v2 suspended the GPU (300 ms, D3hot) and resumed it (563 ms, no wedge).
  But the platform woke 110 ms after sleeping, "Wake reason: LID" with the lid shut: SSDT-LIDWAKE had put the EC
  GPE 0x6E on \_SB.LID, so any EC event (battery/charger, on AC at 100 %) is a lid open. Then WindowServer hung in an
  IOGraphicsFamily user-client call (lck_mtx_sleep, from CoreDisplay) -> black screen, watchdog, forced reboot.
- Earlier failed sleeps: dark wakes cancelled by HID tickles (touchpad, SONiX "EM908X" USB HID 0c45:1138) and a
  caffeinate -i run by the Claude session; BetterDisplay posts "Simulated user activity"; rdActive (remote desktop).
- Fix 1, usb/hp-ecwake: SSDT-HPECWAKE (proxy ECWK "HPEC0001", _PRW 0x6E) replaces SSDT-LIDWAKE, and HPECWake.kext
  (after ThinkBookECWake): drains EC queries before sleep, clears GPE 0x6E; after an EC wake asks for a full wake only
  if \_SB.LID._LID = 1 or _Q30 (power button) was queued, else stays DarkWake. HP EC: lid _Q0A, power _Q30,
  GPE0 status port 0x186D bit 6. Installed in OCXE (install-hpecwake.sh, --off reverts). iasl from MaciASL 1.6.5.
- Display hang: not fixed yet; wake-watch.sh records iogdiagnose / XeGfxPM / HPECWake after each wake into logs/.
- 16:25 boot: HPECWake loaded (ECWK present, LidFound). Wi-Fi: scans OK (44 results, 2.4+5 GHz), awdl0 up, but
  auto-join fails (kIOReturnError, 6.9 s) although auth succeeded (RxAuth status 0, MldAssocStep 16, 8 keys).
  Firmware asserted 8 times: NMI_INTERRUPT_LMAC_FATAL (0x20000070), last host cmd MCC_UPDATE (0xc8, sent "ZZ" at
  every restart). AWDL coex listener (2nd MAC through bz_awdl_mld3 translation) re-added 16x after restarts: suspect.
  Next boot adds -itlawdlnocoexprobe -itllog -itlfwcrashrec (OCXE boot-args) to isolate and capture logs.

## 16:31 sleep test (HPECWake) + black-screen root cause
- Lid close -> real sleep 16:31:55; lid open -> "Wake from Deep Idle due to ECWK/Lid Open" 16:32:20.
  HPECWake: Cycles 1, Promotions 1, LastReason LidOpen, no spurious wake. GPU suspend 307 ms / resume 506 ms rc 0.
  => spurious-wake fix VERIFIED.
- Screen black after wake: iogdiagnose PS(paging)=0, SS(server state)=0 (healthy: 1/1), WSAA 0x04.
  IOGraphics-600 source: system sleep clears pagingState + WillSleep to clients; only
  IOFramebuffer::setPowerState -> checkPowerWork -> handleEvent(DidWake/DidPowerOn) restores it.
  XeGfxFramebuffer::setPowerState overrode it as a no-op => WindowServer slept on fServerConnect forever.
  NVRMFB (same NvGfx tree) already fixed the identical bug with familyDidWake(). Ported to XeGfxDisplay
  (sleepTap counts WillSleep, setPowerState(on) after family sleep runs DidWake true/false xN, DidPowerOn,
  pagingState=true, commandWakeup(&fServerConnect)). Property XeGfxFbSystemWakes counts it.
  Install: sudo bash usb/arc-xegfx/install-fbwake.sh  (--off restores; source backups in backups/*.prewake)
- Wi-Fi 16:33 boot (with -itlawdlnocoexprobe -itllog -itlfwcrashrec): joins OK, 802.11ac ch153/80, no fw errors.
  Previous boot also joined once after wake (16:32:31), so coex listener not proven guilty; the 8 LMAC_FATAL may
  be transient. Next: re-enable coex probe later to retest.
- 16:44 boot stuck at verbose console: fbwake XeGfxDisplay was built with src/NvGfx/kexts/XeGfxDisplay/Info.plist,
  whose XeGfxFBClaim IOPCIMatch is only 0x7d678086 (HP build had "0x7d518086 0x7d678086 0x7d418086 0x7dd18086").
  Claim never matched -> no XeGfxArm -> XeGfx core never started -> XeGfxIntelFB kept GFX0 and refused WindowServer
  (newUserClient 0xe00002be). Fixed: source Info.plist replaced with the HP one; fbwake kext re-signed; installer
  refuses a build without 0x7d518086. "page shift 14 / cs_blob 85" messages are present in good boots too (noise).
- 16:55 lid test with fbwake v1: wake OK (ECWK/Lid Open, GPU resume 29 ms) but still black/frozen. WindowServer
  already timed out (30 s) at 16:55:06 when the display went idle (wrangler 4->1), BEFORE system sleep - same at
  16:31 with the original driver. familyDidWake never ran. Root: XeGfxFramebuffer::setPowerState replaced
  IOFramebuffer's power path entirely (display dim/off too), so IOGraphics never ran checkPowerWork.
  fbwake v2: setPowerState -> IOFramebuffer::setPowerState; setAttribute(kIOPowerStateAttribute) handled like
  IONDRVFramebuffer::ndrvSetPowerState (WillPowerOff/DidPowerOff, WillPowerOn/DidPowerOn, DidWake(true) from 0).
  Props XeGfxFbNativePM / XeGfxFbPowerState / XeGfxFbPowerChanges. Boot-arg -xedispnopm = old record-only path.
- 17:15 boot (fbwake v2): XeGfxFramebuffer IOPowerManagement CurrentPowerState=0, setPowerState NEVER called.
  IOFramebuffer::start only PMinit()+joinPMtree; IONDRVFramebuffer::initForPM registers 3 states
  (registerPowerDriver, temporaryPowerClampOn, changePowerStateTo(doze)). XeGfx never registered => no FB PM at all
  (explains v1/v2 dead code + WindowServer hang at display sleep). fbwake v3 adds initForPM() at end of the M3d
  enableController. Props XeGfxFbPMRegistered/XeGfxFbPowerState/XeGfxFbPowerChanges. -xedispnopm disables.
- 17:34 Apple-menu sleep with fbwake v3: CLEAN (no WindowServer timeout, FB 2->1->0->2, GPU resume 23 ms, WS same pid).
- 17:39 lid close did not sleep: PMRD "desktopMode 1" since 17:29:46. IOGraphics desktopMode = no backlight display
  (gIOFBBacklightDisplayCount<=0): panel matched AppleDisplay, not AppleBacklightDisplay, because B1 "core has no
  panel backlight (0xe00002d8)" = KMS level 2 (NVRAM xegfx-disp-kms was deleted by the 16:45 OC boot).
  Fix: OCXE config NVRAM Add xegfx-disp-kms=<03000000> (+Delete) so every OCXE boot sets it. Backup config-OCXE-prekms-*.
- 18:00-18:02 VERIFIED by user: sleep 18:00:55 -> maintenance DarkWake 18:01:37 (FB 0->1, back to sleep 18:02:23, no
  promotion) -> lid open 18:02:25 "Wake due to ECWK/Lid Open", FB 0->2, desktop works. No WindowServer timeout,
  WindowServer same pid since boot, FB state PS 1 SS 1, XeGfxPM count 2 rc 0. HPECWake Cycles 2 Promotions 1.
  Working stack: HPECWake+SSDT-HPECWAKE, xg_pm v2, XeGfxDisplay fbwake v3 (registerPowerDriver + native
  kIOPowerStateAttribute), OCXE NVRAM xegfx-disp-kms=3. Remaining: AirDrop (coex listener off via -itlawdlnocoexprobe).
- 18:10 AirDrop: no devices found. awdl0 up but packet counts 0, 'Did not get AW start event' x400 => AWDL never on air while STA connected with coex listener off. Removed -itlawdlnocoexprobe from OCXE (kept -itllog -itlfwcrashrec).
- 18:05 boot (coex listener ON): LMAC_FATAL x7. Log ring: assoc ch153/80, then listener PHY (kAwdlCoexPhyId) set to
  149/20 ("own-channel", -itlawdlcoexmulti default), SCD_QUEUE_CONFIG qid 10, first frame on ring 10 -> TX status
  0x83 -> ADVANCED_SYSASSERT 0x4441 / NMI_INTERRUPT_LMAC_FATAL. => listener's own overlapping 5 GHz PHY crashes BZ fw.
  Next: -itlawdlnocoexmulti (listener shares the station PHY, "fallback-same").
- 18:10 boot (-itlawdlnocoexmulti, listener shares station PHY): still crash loop, 8x ADVANCED_SYSASSERT 0x1023 /
  UMAC LMAC_FATAL, each ~7 ms after ASSOC->RUN, right after the 2nd STA_CMD (0x309) (listener station add). Wi-Fi never
  connects. => AWDL coex listener is unusable on BZ fw (both own-channel and same-channel). Reverted to
  -itlawdlnocoexprobe. Next test: AirDrop with Wi-Fi on but not joined to a network (standalone AWDL).
- 18:2x source trace: both coex crashes sit in the legacy->MLD translation (iwx_awdl_sta_send/iwx_awdl_binding_send, link id = MAC id) for the listener's station/queue. Real fix = rewrite listener setup to iwlmvm MLD sequence (MAC_CONFIG, LINK_CONFIG add+activate, STA_CONFIG, SCD_QUEUE_CONFIG). Pending user test: AirDrop with Wi-Fi on but not joined.
- 18:4x PERMANENT: firmware entry "OpenCore (HP macOS)" -> EFI/BOOT/BOOTx64.efi -> EFI/OC. EFI/OC was the old GOP
  profile (no HPECWake/SSDT-HPECWAKE/ForbiddenItlwm, deletes xegfx-disp-kms). EFI/OC is now a copy of EFI/OCXE
  (sleep fixes, kms=3, -itlawdlnocoexprobe). Old GOP profile kept as EFI/OCGOP (F9 > Boot from EFI file >
  EFI/OCGOP/OpenCore.efi) + backups/EFI-OC-gop-*.tgz. EFI/OCXE and EFI/OCSAFE unchanged. When editing config later,
  edit EFI/OC (default) and keep EFI/OCXE in sync.
- 18:4x EFI/OC: ForbiddenItlwm mldfix (sha256 54ba1264…: sta_mask per station, queue remove before STA_REMOVE, 3-step link PHY move) + listener ON same-channel (-itlawdlnocoexmulti). EFI/OCXE = old kext, listener off (fallback).
- 18:5x crash review: 13 shutdown_stall reports = benign slow shutdowns (nothing stuck). WindowServer crashes 14:29/16:09/16:44 = pre-fbwake hangs/stuck boot (fixed). Kernel panic 15:42 (XeGfx irq_i915_sw_fence_work -> timer_shutdown_sync -> pause_sbt with preemption off): fix is in source + staged hp-src build, but the INSTALLED core (15:45:42) predates it (disasm: no spin path). Staged core-only installer: usb/arc-xegfx/install-xegfx-panicfix.sh (keeps XeGfxDisplay fbwake; --off restores).
- 19:0x panic-fix core installed (sha 08eb8004d5b8), Aux KC rebuilt; old core saved /var/db/hp-xegfx-panicfix.
- TB4 research: G1i USB-C = 2x USB 20Gbps + DP1.4 (QuickSpecs DA17422), not TB4. ACPI TcssSsdt gates TDM0/TDM1/TRP0-3 on BIOS NVS DME0/DME1/TRE0-3 = 0 -> USB4 NHI/root ports absent; macOS AppleThunderboltHALType4 only matches Ice Lake anyway. Keep USB map (TXHC SS01/SS03 type 9). USB-C DP alt mode blocked by XeGfx (Type-C outputs unprogrammed). Fingerprint: RidgeKey 1.1.2 (libfprint elanmoc lists 04f3:0ca3, untested). iPhone Mirroring: needs T2 SEP; only Mirra (jailbroken bridge iPhone + working AWDL + amfi=0x80).
- Fingerprint: RidgeKey 1.1.2 tarball (sha256 2846b566…, matches release) in scratchpad fp-test; `ridgekeyd --probe` (no root) finds "Elan MOC Sensors driver=elanmoc enroll-stages=9". Next: enroll/verify test, then optional install.
- Webcam: kernel 0012/0013/0021 loaded; camfix userland NOT installed (libdrm = Honor 40b2f019, no enable-sandbox-xgdr) -> sandboxed apps "zero physical devices". Fix: sudo bash usb/arc-xegfx/install-camfix.sh --no-422, reboot.
- 6 GHz: series in src/ForbiddenItlwm-6g (build/6g-patches 0001-0006), opt-in -itlwm6g; builds Tahoe; scan/channel list only, join not expected yet (no HE-6G cap elem, no 6G HE-op parsing, needs -itlwmwpa3).
- iMessage/FaceTime: no Apple Account signed in yet (never attempted). en0 built-in Realtek, ROM=en0 MAC, serial/MLB/UUID valid format, identical across OC/OCXE/OCGOP/OCSAFE, APNs connects. Open: sudo nvram ROM/MLB presence. Don't change identity.
- Sensors/battery: staged usb/hp-battery/SSDT-HPBATS.aml (CBIS/CBSS: real battery temp EC CBT, mfg date BDAT), compiled clean, NOT enabled. BIOS F10 Battery Health Manager 'Maximize my battery health' = 80% cap (EC). HP WMI SBTC modes for charge inhibit exist (needs custom kext). EC temp zones via CRZN/TEMP multiplex.
- iServices NVRAM: ROM/MLB are under Apple GUID 4D1EDE05-38C7-4A6A-9CC6-4BCCA8B38C14 (not 4D1FDA02 = OC vendor GUID); both present and match config. All local iMessage prerequisites OK.
- 18:50 Fingerprint VERIFIED on macOS: libfprint elanmoc enroll 9/9 + verify MATCH (RidgeKey 1.1.2 test tools). First confirmed 04f3:0ca3 report. Install = user's choice (sudo ./install.sh etc).
- Windows inventory (365 devices): touchpad = SYNA3135 on I2C0 (TPD0); ELAN2513 on I2C1 = touchscreen (its GpioInt likely the interrupt-mode freeze). Codec = ALC236 (not ALC256). No ALS/ISH/SD/WWAN/NFC/TB. IR cam = 04F2:B7E9 MI_02 (unused). hp-xe lacks Fromnowon 0028/0030-0037: 0035 (fragmentation freezes), 0036 (Tile4 checkerboard corruption in Electron/Chromium - likely our screen distortion), 0037 (wired mem), 0030-0033 (HW video decode).
- 18:5x RidgeKey 1.1.2 INSTALLED (/usr/local/ridgekey, launchd io.github.labrouss.ridgekey + agent, admin plugin). left-index enrolled 9/9, sudo PAM enabled (sudo_local). Undo: sudo ridgekey-sudo disable / ridgekey-admin disable / ~/hackintosh/usb/ridgekey-1.1.2/uninstall.sh
- External display: HP X1 HDMI mirror (pipe B, opt-in NVRAM xegfx-disp-ext=1, kms=3) in src/NvGfx-extdisp branch hp-xe-extdisp (d931aab live fixes + 633b166). Core-only build staged out-extdisp/XeGfx.kext (sha256 7686b4c1…), installer tools/hp/install-xegfx-extdisp.sh. Untested. Must be merged with hp-xe-stab (0028/0035-0037) before installing either, both replace XeGfx core.
- Stability agent: Fromnowon 0036 (Tile4 ID guard) + 0037 (mem tiers) are userland XeMTLDriver patches ALREADY in installed Honor v1.0.0 bundle. 0028/0035 need batched shmem allocator absent from hp-xe base -> skipped (freeze bug can't occur without 0028). Branch hp-xe-stab = 3 carry commits only. Distortion A/B: touch /private/tmp/xemtl-no-tile4 (userland linear, no reboot).
- 19:10 PANIC: mp_rendezvous timeout in com.thinkbook.HWPFix sysctlStatusHandler, triggered by 'sysctl' (agent read debug.arlhwp). Never poll debug.arlhwp. Boot after panic used EFI\OCXE (boot-path) -> old ForbiddenItlwm, listener off.
- 19:15 Webcam still black after camfix --no-422: XGDR sandbox path works (Photo Booth gets frames), but yuvtex '2vuy-as-bgrg422: makeTexture nil' and CIContext 'destination is nil' -> needs the 422 XeMTL patch. patch_xemtl_422.py dry-run on installed XeMTL OK (240->0x132a00, 241->0x132a11). Fix: sudo bash usb/arc-xegfx/install-camfix.sh (no flag).
- 19:2x OCXE now also has mldfix ForbiddenItlwm (54ba1264) + -itlawdlnocoexmulti (listener on). Old kext in backups/ForbiddenItlwm.kext.OC-20261214-183125, config backups/config-OCXE-premldfix-*. Fallback with listener off = none now except OCGOP/OCSAFE.
- Power switch: staged usb/power-switch (event-driven tune via IOPS notification helper, no GPU boost flapping on AC, race-free floor write, profiles balanced/performance/saver; balanced = no 2.8 GHz LPM cap on battery). Install: sudo bash usb/power-switch/install-power-switch.sh balanced; --off rollback. arlhwp sysctl (read/write) = all-CPU rendezvous -> panic risk, never use.
- 19:18 power-switch INSTALLED (balanced). Verified: hp-powerwatch running, GT act=req=min 1800, boost off on AC, lowpowermode 0 / lessbright 0 on battery.
- User rule: NEVER enable Low Power Mode on battery (saver profile changed to lpm 0).
- 19:25 COMBINED core built: NvGfx-combined branch hp-xe-combined (hp-xe-video 4857923 + hp-xe-extdisp 633b166, merge 2c4397f). Staged usb/arc-xegfx/video/core/XeGfx.kext (video-only kept in video/core-videoonly). Markers: xg_pm v2, panic fix, M1 media gate, X1 mirror; GuC/HuC/GSC fw; Info.plist identical. Gates: NVRAM xegfx-media-gt (1 once/3 on), xegfx-disp-ext (1 HDMI, 2 +TypeC). Install: sudo bash usb/arc-xegfx/install-video.sh core.
- 19:4x CPU freq (usb/cpu-freq, staged, not installed): measured AC: 1T P-core 5.09 GHz max / 4.79 steady, E 4.39, LP-E 2.49; 16T PL1-limited ~28 W (P 4.05, E 3.65 GHz) but single cores pinned at 2.3 GHz (P) / 1.7 GHz (E module) = XCPM per-core max <51 kept by CTR a2 ctra2_hwp=auto, scaled by HWPFix. Idle 17-19 W: PKG C2-C10 residency 0, IA_C0_ANY 100 %, P cores 3-4.5 GHz at 25-60 % C0 (CPU0 61 %), E cores ~1 % used. Tools: cpufreq (IMUL/CPUID burst, no kernel) and cpufreq --ior (pmtelemetry IOReport ACNT/MCNT, non-root, verified equal). machdep.xcpm.* all plain sysctl_handle_int/quad (checked against kernel oid handlers). HWPFix 1.1.2-hp: no runtime rendezvous, node debug.hphwp (root-only), EPP enforced after a2 writes, max_floor option; daemon sets EPP per source (balanced: AC -1, batt 0x80). Install: sudo bash usb/cpu-freq/install-cpu-freq.sh ; --off.
- 20:1x AC/batt flicker: each switch -> macOS re-sends brightness 100% (B1 backlight rewrite) + ~1 s of late composites (start before tune script acts). Combined core 632af80 skips unchanged backlight writes; restaged video/core. A/B pending: hp-power-profile performance.
- 20:2x Flicker A/B: performance profile = no flicker -> GT floor/boost change causes it. Balanced now keeps GPU as AC (1800/boost off), only CPU EPP 0x80 on battery. Install: sudo bash usb/cpu-freq/install-cpu-freq.sh --scripts
- 20:3x System-wide decode (V2): VT 'IntelAccelerator' nub (NVRAM xegfx-vt-oop=1) + FigRegistry hook in VTDecoderXPCService (flag /Library/GPUBundles/xemtl/enable-vt-oop). Safari: HEVC/VP9 expected, AV1 no. Single core for all = combined 632af80 (sha 8d5cb711), staged in video/core and video-system/core.
- 20:2x EFI/OC = awdl5 kext (25a9dd09) + -itlawdlfix4 -itlawdlfix5 (default boot). EFI/OCXE = mldfix (54ba1264) only. mldfix kext copy in EFI/OCXE; config backup backups/config-OC-preawdl5-20261214-202052.plist
- 20:2x Boot (OCXE, mldfix): listener added/queue ok but TX refused reason 7 (not AWDL channel|NO-IR|DFS): station on ch116 DFS; same-channel mode can't run AWDL on DFS. Need router 5GHz on non-DFS (36-48/149-161) or own-channel mode. OCXE now also awdl5+fix4/5 (mldfix kext backup backups/ForbiddenItlwm.kext.mldfix-20261214-202614). WindowServer abort 20:23:39 QuartzCore push_surface assert after boot (watch).
- 20:3x Verify: CPU 1.1.2-hp hooked, EPP 0x80 on battery live; GPU 1800 floor on batt (flicker fix); 422 OK. Webcam still black: CI 'texture usage must include ShaderWrite' - XeMTL maps MTLTextureUsageUnknown(0)->ShaderRead(1) (CVMetalTextureCache textures usage=1). Agent patching XeMTL. AWDL refused: station ch116 DFS. WS abort 20:23:39 once.
- Webcam usage fix staged: XeMTL -[XeMTLTexture usage] fallback 1->7 (0x32a2d), tested CI renders OK via harness. Install: sudo bash usb/arc-xegfx/install-camfix-usage.sh (--restore). Re-run after any install-camfix.sh.
- 20:4x awdl6 (fixdfs, cbf9b04b) in EFI/OC + EFI/OCXE with -itlawdlfixdfs. awdl5 kext backup: usb/forbiddenitlwm-awdl5. Rollback: drop -itlawdlfixdfs.
- 20:41 boot (OCXE) black screen = media GT1 first try: GT1 GuC load failed status 0x80007134 (UKernel 0x71 = INIT_DATA_INVALID, Auth 0x02), GT1 wedged -> whole GPU declared wedged -> no accel. One-shot gate worked (now 2), 20:43 boot OK. Not the profile. Need: GT1 GuC init-data fix + GT1 failure must not wedge GT0.
- 20:5x Wi-Fi join failures from boot with awdl6 + fix4/fix5/fixdfs (all networks). Reverted flags in OC+OCXE (awdl6 kext w/o flags == mldfix behaviour). Bisect pending.
- 21:2x GT1 safety core staged (NvGfx-combined 67b32cb flush+diag, b2b71ec non-fatal GT1 drop, 4ba525a GT1 RC6/PG restore): a failed media GT is removed (gts 1, GT0 unwedged, no vcs/vecs, no VT nub), XeGfxGt media-gt-error / media-guc-load-status, "XeGfx M1 diag:" lines on GuC load failure. Staged in video/core + video-system/core (binary sha256 8d7fc44f...); previous in */core-prev/XeGfx.kext.prev-632af80. Install: sudo bash usb/arc-xegfx/install-video-system.sh core.
- awdl7 (fixdfs2: parked listener + SESSION_PROTECTION windows, MAC0 guards) staged usb/forbiddenitlwm-awdl7 abad3445. Root cause of 20:44 breakage: always-active own-channel listener (fixdfs) starved station (DNS failures ~15 s after each DHCP bind, AP disassoc reason 6). fix4 cleared.

## GPU stuck at 100 MHz (2026-12-14 21:57 boot, core 8d7fc44f, gate 2 = GT1 off, AC 60 W)
- debug.xegfx_gt: act 100 req 2250 min 1800 under a Metal compute load; the test never finished. Kernel
  "Fence expiration time out" from 21:59 on (none in any earlier boot today).
- Boot log: "GT0: GUC: excessive init time 584ms [freq = 100MHz, perf_limit_reasons = 0x01000100]"
  (bit 8 = POWER_LIMIT_4 active, bit 24 = PL4 logged). First boot today with this line. The GT was
  clamped before XeGfx did anything with SLPC.
- CPU is fine (P-cores 3.1-3.4 GHz on one thread). The new core's commits since 8d5cb711 only touch the
  GT1 path (gated off this boot) and the backlight, so the core is unlikely to be the cause.
- Next: gate off, full shutdown + unplug the charger for 10 s (cold EC/PL4 reset), boot, then run the
  Metal test (tools/hp/gpubench) while sampling debug.xegfx_gt.
- 22:3x: AirDrop stage 1 applied to OC + OCXE (awdl7 abad3445, -itlawdlfix4 -itlawdlfix5, no DFS listener),
  ocvalidate clean, backups config-*-awdlstage1-*. Rides along with the cold-boot GPU test. Undo: awdl-stage.sh 0.
- 22:44 cold boot (OCXE, gate 2, AirDrop stage 1): GPU fixed. act 1100-1750 MHz under load, gpubench ~1000 GFLOPS
  in 5 s, no fence timeouts. The 100 MHz PL4 clamp was leftover firmware state that a cold boot clears.
- Wi-Fi with fix4+fix5: en1 has an IP, ping and DNS over en1 OK, no driver errors. The router is now on ch153
  (non-DFS); AWDL listener on 153, TX 1340/1340 OK, RX 0 (no peer tested yet).
- WindowServer push_surface assert again at 22:44:54 (login); a known, separate issue.
- 23:07: GPU clamped at 100 MHz again without a reboot (gpubench never finished), on AC 60 W at 100% (not
  charging). CPU 0x64F limit reasons = 0x11000100 (bit 8 active); at 22:46, when the GPU was fast, it read
  0x11000000 (bit 8 clear). No AC change, no thermal warning, package ~62 C. The limit comes and goes at runtime.
  Suspect the HP EC/charger power limit (PL4). Test: unplug AC and re-run gpubench.
- AirDrop: same network, phone actively sharing, 0 peer frames. Cause: in shared mode the listener's PHY is the
  station's (153 primary, 80 MHz); iPhones send AWDL on 149's primary 20 MHz, which a 153-primary radio does not
  decode. Fix A: router on channel 149 exactly. Fix B (built, not installed): awdl8 e7cd4a2a
  (usb/forbiddenitlwm-awdl8) adds -itlawdlfixdfsapple: a station channel other than 6/44/149 engages the fixdfs2
  own-channel listener on 149. Needs -itlawdlfixdfs2 -itlawdlfixdfsapple.
- CPU: Lilu 1.7.3, CPUFriend 1.3.0 + DataProvider loaded (cf-frequency-data published, CPUFloor 1000), XCPM mode 1,
  plugin-type 1, HWPFix 1.1.2-hp hooked; P-cores 3.1-3.3 GHz single-thread.
- 23:15: GPU recovered by itself, still on AC (no unplug): act 1650-2250, gpubench ~1850 GFLOPS. 0x64F = 0x11021000
  (bit 8 clear). The bit-8 limit toggles at runtime on its own: when it's set the GPU sits at 100 MHz, when it's
  clear the GPU runs at full speed. Consistent with the EC/charger power limit; nothing in macOS changed.
- 23:2x: user asked for a dynamic channel. awdl-stage.sh 3 installed awdl8 (e7cd4a2a) in OC + OCXE with
  -itlawdlfix4 -itlawdlfix5 -itlawdlfixdfs2 -itlawdlfixdfsapple; ocvalidate clean; backups config-*-awdlstage3-*.
  Undo: awdl-stage.sh 1 (back to awdl7 + fix4/fix5). After reboot check ITLAWDLFixDfs2 state, PeerChannels frames,
  and that Wi-Fi stays up (DNS, no disassoc) for 15 min.
- 23:24 boot with awdl8: channel check worked (ITLAWDLFixDfs "standby; station ch153 reason 0x20") but fixdfs2 was
  "off for this boot: -itlschedsp is on" - the follower comes from the default scheduler set (itlAwdlSchedMask).
  awdl9 (b259f635): explicit -itlawdlfixdfs2 + -itlawdlfixdfsapple turns the default follower off (it never runs in
  shared mode anyway, line ~10256). Installed in OC + OCXE via awdl-stage.sh 3; ocvalidate clean. Undo: awdl-stage.sh 1.
- 23:3x: HWPFix 1.1.3-hp (4b58780b) installed in OC + OCXE (1.1.2 backup: usb/cpu-freq/hwpfix-1.1.2-installed-backup).
  Adds PSys(65C)/VR_CUR(601)/PKG_INFO(614)/TEMP_TGT(1A2) readout + decoded LIMIT_NOW to debug.hphwp.status, and
  opt-in debug.hphwp.psys_pl (-1 untouched default, 0 clear PSys enables, N watts; refused if locked). Nothing is
  written unless set. Purpose: find what drives 0x64F bit 8 (other/EDP) that clamps GPU to 100 MHz on the 60 W charger.
- 23:31 boot (awdl9 + HWPFix 1.1.3): PSys 65C = 139/140 W unlocked, PL4/Icc raw 960 - not the GPU limiter; LIMIT_NOW only
  pl1. Catch the 100 MHz clamp again and read LIMIT_NOW. fixdfs2 engaged (link 1 activated on PHY1) but the
  SESSION_PROTECTION add (0x305) asserted the firmware (UMAC 0x2000340d, lmac 0x71, at 39.8 s); following commands
  timed out (35) -> "off for this boot: link deactivation failed"; crash recovery restored Wi-Fi.
  Next: -itlfixdfs2nosp (link activation windows only, no session cmd) added to stage 3, applied OC + OCXE.
- 23:4x CPU low clocks = package power budget, not HWP/CPUFriend. Measured (no sudo, cpufreq): 1T best P-core 4.8-5.1 GHz,
  but a thread landing on other P-cores runs 0.4 or 2.3 GHz; 16T: ~28 W for ~6 s then ~16.8 W sustained, P ~2.3-2.7 /
  E ~1.7-2.5 GHz, 0x64F = PL1 only, PKG_THERM bit10 (power limited), 68-72 C. MSR 0x610 says 33/60 W, so the binding limit
  is lower elsewhere: suspect the firmware's MMIO RAPL copy (00:04.0 BAR0 0x40_1924_0000 + 0x59A0). Idle pkg ~9 W
  (cores ~3 W) eats half of it. Staged usb/cpu-freq/mmio-pl-fix: HWPFix 1.1.4-hp (8b1d1080) = 1.1.3 + MMIO RAPL readout
  in debug.hphwp.status + opt-in debug.hphwp.mmio_pl1/mmio_pl2. Install: sudo bash usb/cpu-freq/mmio-pl-fix/install-mmio-pl.sh
  (--off restores 1.1.3); after reboot: sudo bash .../apply-mmio-pl.sh [25 45]. Runtime-only, reboot reverts.
- 23:4x: HWPFix 1.1.4-hp (8b1d1080, MMIO RAPL 0x59A0 readout + opt-in mmio_pl1/mmio_pl2) installed OC + OCXE by main session; 1.1.3 backup usb/cpu-freq/hwpfix-1.1.3-installed-backup.
- 00:0x 12-15: staged XeGfx core-dmc (80b938d5 = 8d7fc44f + mtl_dmc.bin) in usb/arc-xegfx/video/core-dmc; reproducible build (same cmd w/o XEGFX_FW_EXTRA gives 8d7fc44f). Not installed: GT1 retry boot first.
- 00:1x 12-15: GNA (0:8:0 8086:774c) + NPU (0:11:0 8086:7d1d) present, no driver (no macOS NPU/GNA driver exists; Linux pmc/arl.c puts both in D3hot because they cap package C at PC2). HWPFix 1.1.5 (8ff2e874) installed OC + OCXE instead of 1.1.4 (backup usb/cpu-freq/hwpfix-1.1.4-installed-backup): adds debug.hphwp.d3_unused (sudo sysctl =1 -> D3hot, =0 back), EXTRA line (E2, cTDP, D-states), MMIO write fix. Runtime only; persist after test.
- 00:12 12-15 boot (awdl9 + -itlfixdfs2nosp, HWPFix 1.1.5, GT1 armed, battery):
  * AirDrop: fixdfs2 RUNNING, listener on ch149/20 while station on ch153: 327 windows, 28 s air in 88 s, no fw
    crash, Wi-Fi OK. First time the listener actually sits on 149. iPhone test pending.
  * GT1: GuC load now OK (0x71 fixed by the flush in 8d7fc44f) but GT1 CT gets no G2H response (0x4000 HuC clear
    auth, 0x550a usage stats: -60) -> GT1 dropped cleanly, GT0 fine. Next: GT1 CT/G2H interrupt path.
  * GNA/NPU/DTT(0:4:0) already D3 at boot - not the PC2 blocker. E2 limit PC10 (locked). MMIO RAPL via 0:4:0 BAR
    unreadable (device in D3 -> state -3); next: read MCHBAR+0x59A0 instead.
- 00:3x: HWPFix 1.1.6 (bbdf46a0) installed OC+OCXE: MCHBAR (0:0:0 cfg 0x48)+0x59A0 fallback when 0:4:0 is D3. Backup hwpfix-1.1.5-installed-backup.
- 00:1x-00:20 12-15: FIRST AWDL RX: ITLAWDLPeerChannels 'nearby now: 149 2 ... frames 93', PeerSyncFrames 24, DataRx 11 (was 0 every earlier boot); fixdfs2 835 windows, 72 s air in 221 s, no fw crash. sharingd: browser started, no resolved peer logged yet.
- 00:5x 12-15: awdl10 (a04e1c06, peer-timed fixdfs2 windows + golden-ratio search; agent root cause: windows free-running on own clock, 4-slot steps miss iPhone's 149 slots 2/10 -> unicast UcastFailed 125 / OK 0) installed OC+OCXE via awdl-stage.sh 3, same boot-args. Rollback: awdl9 b259f635.
