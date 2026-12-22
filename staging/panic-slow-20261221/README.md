# panic-slow-20261221: "panic", WindowServer abort at boot, slowness (2026-12-21 23:44 to 2026-12-22 00:10)

Nothing here is installed. One change per boot.

## 1. Boot A (23:44:55): black screen, WindowServer abort, then a forced reset. Not a kernel panic.

Evidence (proven, `evidence/bootA-safeboot-ws.txt`):
- 23:44:55.112 kernel: `SAFE BOOT DETECTED - only valid OSBundleRequired kexts will be loaded.` Then 274 kexts `not loadable during safe boot`, including com.thinkbook.ArlDmic. That kext is only in the OC and OCXE Kernel>Add lists, not in OCSAFE. So this was the OC or OCXE profile booted with `-x`. NVRAM boot-args have no `-x` and PollAppleHotKeys=true, so the trigger was the Shift safe-boot hotkey (most likely held by accident at the picker).
- Safe boot skips the Aux KC, so XeGfx and XeGfxDisplay never load. The only framebuffer is IONDRVFramebuffer on GFX0, and it fails `newUserClient failed: 0 0xe00002be` (kIOReturnNoResources) at 23:45:10, :20, :31 and :41. CoreDisplay then has no online display: `Setting main display 0x00000000 offline`. That leads to CoreDisplay::Assert in CGXMappedDisplayStart and SIGABRT (WindowServer-2026-12-21-234518.ips). launchd restarted WindowServer about every 10 s and each restart failed the same way.
- The log stops at 23:45:41.808 with no shutdown record. Boot B started at 23:46:38, and the SMC "Previous shutdown cause" is 5. That fits a hard power-off at the black screen. There is no panic string, no .panic file, and PanicReporter is empty.
- The same 0xe00002be / CGXMappedDisplayStart failure is in HP-NOTES.md:225 (12-14) and :484.

The NVRAM panic keys are stale. AAPL,PanicInfo000K..N hold chunks 20 to 23 only (0 to J are missing). Decoded (`evidence/nvram-panicinfo-KN-decoded-tail.txt`), they are just the tail of a loaded-kext list. K, L and M were already there on 12-15 (usb/hibernation-20261215). All four were present while boot A was running (softwareupdated nvram reads at 23:45:02). They were not written by boot A. The last real panics are the 12-20 page faults saved by OpenCore at /Volumes/OCBOOT/panic-2026-12-20-*.txt. Leave the keys alone; no NVRAM change is proposed.

Root cause (proven): on OC and OCXE, a safe boot has no usable framebuffer. UEFIGraphicsFB.kext is in both configs but disabled, because in a normal boot it matches AppleACPIPlatformExpert and fights XeGfx (the 12-14 hang).

Fix staged in `safeboot-fb/`:
- `SafeBootGOPGate.kext` (src/SafeBootGOPGate.cpp, OSBundleRequired=Root). It is an IOResources service whose probe() returns NULL unless the boot-args contain `-x`. In a safe boot it publishes the resource `HPSafeBootGOP`.
- `UEFIGraphicsFB.kext`: the same binary as OCSAFE (sha256 6df3bd19…ef4e). Its personality also has `IOResourceMatch=HPSafeBootGOP`, so it can only start in a safe boot. A normal boot behaves exactly as today.
- `install-safeboot-fb.sh [OC|OCXE|both]`. It backs up to ~/hackintosh/backups/safeboot-fb-<ts>, copies both kexts, puts the gate entry right before UEFIGraphicsFB and enables it, then runs ocvalidate. A dry run on copies of the live OC and OCXE configs reported "No issues found". Rollback: `install-safeboot-fb.sh --rollback`.
- Reproducible: SafeBootGOPGate binary sha256 beac76657daffc8acf611a02d85cb0fdd8adf6f79a9f7df6667c97b384b81cab (rebuilt twice, identical). Build with `bash src/build.sh` (MacKernelSDK 429305c). `kmutil print-diagnostics` reports dependencies OK.
- Install steps for you: `bash install-safeboot-fb.sh OC`, then reboot normally and check the boot is unchanged (`kextstat | grep -i -e gate -e UEFIGraphics` should be empty). On a later boot, hold Shift on the OC entry: you should get a desktop at GOP resolution, and `log show --last boot | grep HPSafeBootGOP` should find the resource. After that works, run it for OCXE.
- Not proven yet: whether UEFIGraphicsFB brings WindowServer up on this GOP. It does on the OCSAFE profile, which uses the same kext and resolution.

Even without the fix, the boot was recoverable: releasing Shift at the picker, or choosing OCSAFE, avoids it.

## 2. bluetoothd ExcUserFault x3 (23:45:20, :26, :42)

All three are in boot A (process launched 23:44:58). They are non-fatal `os_fault_with_payload` simulated crashes (EXC_GUARD GUARD_TYPE_USER, namespace 18, reason 2), raised from a bluetoothd dispatch queue. There are none in boot B. Judgement: a side effect of safe boot (Aux KC Bluetooth support missing). No fix needed.

## 3. Slowness at about 10 min uptime

| Process | Finding | Proven? | Action |
|---|---|---|---|
| coreaudiod 13-18% | 680 HAL overloads in 5 min. They start at 23:55:00.505, exactly when RustDesk GUI (pid 10342) started IO on the Bluetooth (AirPods) device through BluetoothHALPlugIn. 397 of 448 analytics reports name `com.carriez.rustdesk` with io_buffer_size 64 frames. There were no overloads in the 23:30-23:35 window of the previous boot. | Proven: RustDesk's 64-frame BT audio session. Not VoodooHDA: its log lines are probe dumps with no errors. | Turn off audio in RustDesk (or quit the GUI when no remote session is active). Not a hackintosh bug. |
| node 75% | pid 1724 is the billion-context proxy (`~/tools/node-v26…/billion-context … --port 18787`, 1:16 CPU in 18 min, 680 MB RSS). Its CPU bursts come from agent sessions (compress/index work). The earlier `node_*.diag` files (8.6 GB of disk writes over 6536 s, also 03:09 and 19:30) are a node at `~/*/node`. That is probably the same proxy rewriting its 230 MB SQLite index plus WAL (~/.local/share/billion-context/sessions/index.db). | pid 1724 identity proven. The disk-write culprit is suspected (pid 1357 is gone; growth was 0 KB over 20 s while idle). | Not ours (dev tooling). If it matters, report it upstream with the diag. |
| mds_stores 50-97% | Post-boot Spotlight indexing (diags at 18:15/19:27/19:46 too). | Normal | none |
| WindowServer stalls | The xesnap 20261221f powait stopgap blocks WindowServer's commit until GPU completion for command buffers that render into page-off surfaces. This boot: 357 waits, 7.30 s total, average 20 ms, maximum 247 ms, 0 timeouts. Sampled over 40 s while idle, only 1 new wait (3 ms). The waits cluster during screen capture (RustDesk, screenshots). One 20 ms wait is more than one 60 Hz frame. | Measured. Felt hitches during capture are suspected, not shown. | This is the declared stopgap from screencap-garble-20261221, and its kill switch `touch /private/tmp/xemtl-powait-off` brings back the black-band capture bug. The root fix belongs in the plugin page-off path (make the device-cache current without a lock under the surface mutex). That work stays in screencap-garble-20261221. |
| wired memory | 10.0 GB wired out of 32 GB at 30 min. 50 processes hold 174 NMXAccel user clients. XeGfx wires all GPU shmem pages. The installed XeMTLDriver already has 0037 mem tiers (strings `XEMTL_MEM_TIER`, `compact (16M arena…)`). In the 21:39 Jetsam event, wired was 2.66 M pages (10.1 GB), the largest process was WindowServer at about 2.7 GB, and only knowledgeconstructiond was killed (per-process-limit, harmless). | Measured. That it causes slowness is suspected. | No fix staged. Making shmem GPU pages pageable or purgeable is a larger XeGfx change and is noted as an open item. |

The `log` process at 87% in `top` was this investigation's own `log show`.

## 4. Kernel and kext log sweep (boot B)

- `xegfx: ioctl … -> errno` (183 lines, all between 23:46:54 and 23:48:11, then none). These are startup feature probes from Metal clients (WindowServer 207, loginwindow 212, WallpaperAerialsExtension 709, Finder, iconservicesagent, …):
  - 'N' 0x42 = XG_DRM_IOCTL_BO_EXPORT_FENCE (libdrm-xegfx.patch:89) → errno 1/2 (no fence on the BO)
  - 'd' 0x46 = i915 GETPARAM → errno 19 (param not supported)
  - 'd' 0x73 = i915 GEM_USERPTR → errno 22
  - 'd' 0x75 = i915 GEM_CONTEXT_SETPARAM → errno 22

  They are bounded, the callers handle them, and they are harmless.
- `WDOG:Object XeGfxIntelKMSFramebuffer unexpected in blocked array` (2 lines at 23:48:08.873). They come in the same millisecond as PMRD `FINISH (ON_STATE->ON_STATE)` after a 17.9 s boot-time cpu assertion. This is the root-domain watchdog bookkeeping noting the framebuffer still listed as blocking an ON→ON change. It is informational and caused no stall. Suspected cause: the framebuffer acknowledges its power state late during boot. It is not related to panics.
- Everything else is network flow statistics, AMFI constraint noise, IONFamily BTCOEX_PROFILE FAIL (itlwm, known), and AppleSmartBatteryManager kSMCKeyNotFound (known). Nothing is panic-relevant.
- Newly installed items: VoodooHDA 3.7.5d6 has no errors and is not involved in the coreaudiod load. ForbiddenItlwm 0.7.12 shows nothing new. xesnap f: see powait above. None of them is implicated in boot A, which was a safe boot that loaded none of them.

## Proven vs suspected
- Proven: boot A was a Shift safe boot on OC or OCXE with no framebuffer, leading to the WindowServer abort loop and then a hard reset. No kernel panic. The NVRAM PanicInfo keys predate boot A. The coreaudiod load comes from RustDesk's BT audio IO. Node pid 1724 is the billion-context proxy. The ioctl errno lines are probes.
- Suspected: Shift was held by accident; the node disk-write diags are the bili proxy; powait waits cause hitches during capture; 10 GB of wired memory adds memory pressure.
