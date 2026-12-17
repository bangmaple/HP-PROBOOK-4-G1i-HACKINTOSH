# HP ProBook 4 G1i 14: macOS feature parity audit (2026-12-15)

Machine: Core Ultra 7 255H, Arc 140T (XeGfx core 743c6aac), AX211 (ForbiddenItlwm 0.7.0 awdl14), macOS 26.7.3 (25G342),
OpenCore 1.0.8, SMBIOS MacBookPro16,2. Audited boot: 2026-12-15 03:50:47 (default entry EFI/OC). Read-only checks
only (no sudo, no NVRAM/OCBOOT/pmset writes, no debug.arlhwp). Raw outputs (MACs, serials, UUIDs redacted) are in `evidence/`.

Priority: **P1** = big everyday gap, fixable/being fixed; **P2** = noticeable; **P3** = minor/cosmetic; **-** = nothing to do.
Fix column: *staged* = ready in a `usb/` folder (path given); *user* = needs a user action, not a build; *other agent* =
owned by another workstream; *impossible* = no known route on this hardware/OS.

## Feature table

| Feature | Status | Evidence | Root cause | Fix | Prio |
|---|---|---|---|---|---|
| **Graphics / display** |||||
| Metal / acceleration | works | SPDisplays: Arc 140T, Metal 3; XeGfx stage 7; GT0+GT1 up, wedged 0 | - | - | - |
| Internal panel, HiDPI | works | 3840x2400 HiDPI ("looks like" 1920x1200) @60 Hz (panel max 60 Hz) | - | - | - |
| Brightness slider / keys | works (keys need a user test) | `AppleBacklightDisplay` matched (kms=3), IODisplayParameters brightness 0-100; xebrightkeys agent running | HP sends hotkeys as WMI events, not Notify 0x86/87; handled by xebrightkeys (NX keys + F14/F15) | - | P3 |
| Auto-brightness / ambient light | n.a. | No ALS in the hardware (Windows inventory); SMCLightSensor ALS0 is a placeholder | no sensor | impossible | - |
| External HDMI | broken (fix in the installed core, turned off) | NVRAM `xegfx-disp-ext` absent; installed core contains the X1 strings ("X1 external display mirror armed…") | VBT non-eDP children left unprogrammed; X1 mirror is off by default | **staged** `extdisp-enable/` (mirror only, display connected at boot) | **P1** |
| USB-C DP alt mode | broken | same; Type-C children dropped | Type-C PHY/TC mode not driven | staged as experimental level 2 in `extdisp-enable/` (try after HDMI works) | P2 |
| Extended desktop (not mirror) | broken | X1 design is a hardware mirror of pipe A | needs a second framebuffer in XeGfxDisplay | none (XeGfx dev) | P2 |
| Graphics glitches | partial | WindowServer `push_surface` assert seen 12-14 20:23 and 22:44 (once per boot at login); no WS crash reports since 12-14 16:09 | QuartzCore assert, cause unknown | other agent (XeGfx stability) | P2 |
| **Video** |||||
| HW decode H.264/HEVC | partial | vtcheck2: HW-required decode 8/8 = YES; **"decode (any)" picks software**; VT nub absent this boot | in-process decode works; system-wide (Safari/QuickTime) path needs the V2 VT nub | other agent: `install-video-system.sh userland` + `gate on` were applied 04:07 (vt-oop=1, flag present); takes effect next boot | P1 |
| HW encode | broken | H.264/HEVC HW encode session FAIL -12908 | no VT encoder on the media GT | other agent (video) | P2 |
| JPEG HW decode | broken | session FAIL -12906 (software works) | not implemented | other agent | P3 |
| DRM: Safari FairPlay (Apple TV+, Netflix in Safari) | broken (expected, not tested) | no Apple GPU driver / no HDCP or FairPlay path on Xe | FairPlay 2/4 needs Apple's GPU media stack | impossible for now; use Chrome/Firefox (Widevine L3, software) | P2 |
| **Audio** |||||
| Speakers | works | VoodooHDA "Speaker (Analog)", ALC236, layout 97 | - | - | - |
| Headphone jack / headset mic | partial (untested) | one output "Speaker (Analog)" (VoodooHDA HP-merge pin patch), input "Microphone (White Left)" present | VoodooHDA switches inside one device; jack sense never tested | user test: plug headphones, check output moves | P3 |
| Internal mic (DMIC) | works | "Internal Microphone (DMIC)", Intel ACE 1.5 SOF (ArlDmic + HP NHLT blob; tone test 304x, notes 12-14 14:51) | - | - | - |
| HDMI / DP audio | broken | X1 forces audio off; no HDMI codec | no display-audio path in XeGfx | none (XeGfx dev) | P3 |
| Bluetooth audio | works | AirPods Pro connected (A2DP/HFP/AACP) and set as default in/out | - | - | - |
| **Camera** |||||
| HP 5MP webcam | **works** (user confirmed 12-15) | SPCamera "HP 5MP Camera" (UVC 04f2:b7e9). Installed camfix pieces: `/Library/GPUBundles/xemtl/libdrm.2.dylib` sha 536e644b (= `usb/arc-xegfx/camfix/libdrm.2.dylib`, efd/vfd fix), `enable-sandbox-xgdr` flag (12-14 19:15), `XeMTLDriver` sha d7b6dcaa (= `camfix/XeMTLDriver.usage`: 422 formats + usage 1->7 fix) | - | - | - |
| IR camera / Face ID | n.a. | IR cam 04F2:B7E9 MI_02 not used | no macOS feature uses it | impossible | - |
| **Input** |||||
| Keyboard, Fn/media keys | works (Fn row partly untested) | VoodooPS2 2.3.8 keyboard; BrightnessKeys 1.0.4; xebrightkeys | HP-specific WMI keys (mic mute, airplane mode, etc.) not mapped | user test; map later if any are missing | P3 |
| Touchpad gestures | works (polling) | SYNA3135 TPD0: VoodooI2C "Interrupt Mode" = Polling (`-vi2c-force-polling`), AppleMultitouchTrackpad via VoodooInput | interrupt mode froze boot (12-14, level-IRQ storm) | not staged (needs a GPIO level-IRQ mask/ack fix; risky) | P3 |
| Force Click / haptics | n.a. | no force sensor or actuator | hardware | impossible | - |
| Touchscreen | works | ELAN2513 TPL0 -> VoodooI2CTouchscreenHIDEventDriver (polling) | - | - | - |
| Fingerprint | partial (works for sudo/admin only) | RidgeKey 1.1.2 installed, 04f3:0ca3 enroll 9/9 + verify OK | no Secure Enclave, so no Touch ID, Apple Pay or unlock | impossible beyond RidgeKey | - |
| **USB / ports / power** |||||
| USB map / speeds | works (map); speeds not measured | USBToolBox + UTBMap: XHCI 8086:777d (BT, camera, fingerprint) + TXHC 8086:7ec0 (USB-C SS); nothing plugged in during audit | macOS tops out at 10 Gb/s (no USB4/TB NHI on this model) | - | - |
| USB-C charging / PD | works | AC 60 W (HP family 0xba), charging/charged states shown | - | - | - |
| Ethernet RTL8111H | works | en0 1000baseT full duplex, built-in (iServices) | ASPM forced off by the driver (power) | ASPM change staged as C5 in `usb/acpi-opt-20261215` | P3 |
| SD card / TPM / Thunderbolt | n.a. | no hardware (SD, TB); TPM unused by macOS | - | - | - |
| **Battery / sensors** |||||
| Battery %, health, cycles | works | 4521/4839 mAh (93 %), 41 cycles, Normal, PF 0 | - | - | - |
| Time remaining | works | AvgTimeToEmpty / InstantTimeToEmpty populated; TimeToFull SMC `B0TF` = ffff | CBSS has no TimeToFull | - | P3 |
| Battery temperature | broken | AppleSmartBattery Temperature = 2931 (fixed 20.0 C); no TB0T/TB1T/TB2T keys | no CBSS supplement | **staged** `battery-sensors/` (SSDT-HPBATS v2) | P3 |
| CPU temps / power | works | SMC TC0P/TCxC, PCPC/PCAM keys (SMCProcessor) | - | - | - |
| Fan RPM | works | SMC F0Ac, SMCSuperIO "Generic EC" FAN | the reader is the main suspect for the EC timeouts (below) | A/B staged `ec-obf-ab/` | - |
| GPU / other temps | broken | no GPU temp key | no ACPI _TMP / XeGfx sensor plugin | none | P3 |
| **Power management** |||||
| CPU performance | works | HWPFix 1.1.7, MMIO RAPL PL1/PL2 1024 W, LIMIT_NOW max_turbo, EPP 32 AC | (fixed 12-15) | - | - |
| GPU 100 MHz clamp | works (watch) | HPECWake 1.1.0 replay at boot; GT at 1800 MHz floor | EC0._REG 16-bit read before ECEnabler | - | - |
| Sleep / wake (lid) | works | Deep Idle, ECWK lid wake, XeGfxPM rc 0; lid sleep verified by user 12-14 18:02 and 12-15 01:32 (HP-NOTES) | - | - | - |
| Idle power (awake) | broken | package PC2 only, PC3+ 0 % (acpi-opt baseline); CPU signature 0xA0655 (Comet Lake spoof) | Comet Lake Cpuid1Data caps XCPM idle states; NVMe/LAN ASPM off; no display DMC | **staged** `usb/acpi-opt-20261215` X1 (Ice Lake spoof), C3 (LPSS D3), C4 (NVMe ASPM); DMC core staged (video agent) | **P1** |
| Hibernation (S4) / standby / autopoweroff | n.a. | hibernatemode 0, standby 0 (by design, install-tune.sh) | S0ix-only firmware; S4 resume with XeGfx never tried | not recommended | - |
| Power Nap / maintenance wakes | partial | powernap 0; DarkWake maintenance works (12-14 18:01) | turned off on purpose | - | - |
| Low Power Mode | off on purpose | user rule: never auto-enable on battery | - | - | - |
| **Storage / security / boot** |||||
| NVMe SN5000S, TRIM | works | TRIM Yes, PCIe 4.0 x4, SMART Verified, NVMeFix loaded; ASPM not set | - | C4 staged (power) | - |
| FileVault | off (user choice) | `fdesetup`: Off. OC: FirmwareVolume, ProvideConsoleGop, RequestBootVarRouting, OpenCanopy set; **AppleSmcIo=false** | - | user: needs `UEFI>ProtocolOverrides>AppleSmcIo=true` first; not advised while Aux KC repair via Recovery/post-install.sh is still common | P3 |
| Time Machine | not configured | `tmutil`: no destinations | - | user | - |
| Boot time | works | kernel start -> WindowServer 4 s, loginwindow 4.1 s, desktop ~20 s (accel READY, HP-NOTES 12-15 02:58 boot); OC picker 5 s timeout; verbose on | - | optional: drop `-v`, shorter Timeout | - |
| Shutdown | partial | a `shutdown_stall` report on almost every shutdown (20 since 12-14) | slow service shutdown (judged benign 12-14 18:5x) | not investigated | P3 |
| Kernel panics | fixed | 3 panics: 12-14 15:42 (XeGfx fence drain), 12-14 19:10 (debug.arlhwp read, mp_rendezvous), 12-15 01:24 (idr_preload pinned). Fixes for all 3 are in the installed builds (core 743c6aac has the xg_task drain fix and 875631c's idr overlay; HWPFix ≥ 1.1.2 has no rendezvous) | - | - | - |
| ACPI errors | cosmetic | per boot (each line logged twice): `EC0._REG -> ECRI -> ITLB` Method parse/execution failed x3 + EC handler AE_BAD_PARAMETER; `Could not install PciConfig handler for Root Bridge PC00` AE_BAD_PARAMETER; `\_GPE` warnings x2. RP01/RP06 errors gone (C2 installed) | see "ACPI error sources" | none needed (functionally covered by HPECWake) | P3 |
| EC "OBF=1 poll timed out" | broken (intermittent) | 19 timeouts 12-14 17:29 to 12-15 02:58 (~1 per 1-2 h of uptime) | suspect: SMCSuperIO raw EC port access racing AppleACPIEC (unproven) | **staged A/B** `ec-obf-ab/` | P2 |
| **Wireless / Continuity** |||||
| Wi-Fi (STA) | works | en1 active, ForbiddenItlwm BZ port (awdl14) | - | other agents | - |
| Wi-Fi 6 GHz | broken (being worked on) | scan/channel list only (ForbiddenItlwm-6g series) | no HE-6G caps / 6G HE-op | other agent | P2 |
| AirDrop / AWDL | broken (being worked on) | awdl13 ROC 59-77 % listener share; awdl14 aux queue jams, unicast 0 OK | firmware MLD/ROC data path | other agent | P1 |
| Bluetooth (pairing, LE, audio) | works | Intel 8087:0033 FW 2.5.3, LEA/GATT supported, AirPods connected | - | - | - |
| Handoff / Universal Clipboard / Universal Control | broken | 0 iCloud accounts signed in; also needs AWDL for the clipboard/data parts | no Apple Account + AWDL | user (sign in) + AirDrop work | P2 |
| Sidecar / AirPlay to Mac | broken | needs AWDL/peer-to-peer Wi-Fi + Apple Account | AWDL | other agent + user | P2 |
| Unlock with Apple Watch | broken | needs AWDL ranging + Apple Account | AWDL; also distance ranging hardware | likely impossible | P3 |
| iPhone Mirroring | impossible | needs T2/Apple silicon SEP | hardware | impossible | - |
| **Apple services** |||||
| iMessage / FaceTime | not signed in | 0 accounts; APNs connects; en0 built-in; ROM/MLB present (notes 12-14) | never signed in | user (identity not touched) | P2 |
| Find My Mac / activation lock | not signed in | needs iCloud | - | user | P3 |
| App Store | not signed in | needs Apple Account | - | user | P3 |
| Siri / dictation | off | `Assistant Enabled` = 0 | not turned on | user (System Settings) | - |

## ACPI error sources (what remains per boot)
Boot 2026-12-15 03:50, `log show --last boot` sender AppleACPIPlatform (`evidence/acpi-kernel.txt`). Each message is
printed twice, so "6 errors + 4 AE_BAD_PARAMETER exceptions" is really 3 errors + 2 exceptions:
1. `ACPI Exception: AE_BAD_PARAMETER, Returned by Handler for [EmbeddedControl]` -> `[ITLB] … No Arguments` ->
   `Method parse/execution failed [\_SB.PC00.LPCB.EC0.ITLB]`, then `[…EC0.ECRI]`, then `[…EC0._REG]` (3 errors + 1 exception).
   Source: `EC0._REG(3,1)` -> `ECRI` -> `ITLB` does `BFC * NLB1` on `BFC` (16-bit EC field at 0x8C). At _REG time
   ECEnabler has not yet hooked AppleACPIEC, so the 16-bit access is refused ("cannot translate ACPI object 14").
   Effect: `SBTN`, `PRIT` (AC SMI -> GPU clamp) and `G40E` are skipped at boot. HPECWake 1.1.0 already replays the
   ECRI tail at +6 s. Fixing it in AML would mean rewriting ITLB/EC12/EC13 (all 16-bit) in the patched DSDT
   (gpu-clamp README, rejected). Cosmetic now.
2. `ACPI Exception: AE_BAD_PARAMETER, Could not install PciConfig handler for Root Bridge PC00 (evrgnini-340)`.
   Apple's ACPICA build; seen on every hackintosh and on real Macs' logs. Harmless.
3. `ACPI Warning: \_GPE: Missing expected return value` / `Expected return object of type Integer` (warnings, not errors).
   Something evaluates the name `_GPE` and ACPICA's upward name search reaches the `\_GPE` scope (it is not a method).
   Most likely the driver of the fake `EC` device (SSDT-EC, ACID0001, which has no `_GPE` unlike EC0's `_GPE 0x6E`).
   Speculative; harmless; logged before SSDT-DEEPIDLE/HPECWAKE existed. Not worth an SSDT (giving `EC` a `_GPE`
   could create a second GPE 0x6E owner).
- The 4 RP01/RP06 errors are gone since acpi-opt C2 was installed (12-15).

## Prioritized gap list
1. **P1 AirDrop/AWDL**: other agents (awdl14 test; aux queue jam). Continuity, Sidecar and Universal Clipboard depend on it.
2. **P1 External display (HDMI)**: the code is already in the installed core, turned off. -> `extdisp-enable/` (one NVRAM key).
3. **P1 Idle power (package stuck at PC2)**: X1 Ice Lake spoof, C3, C4 already staged in `usb/acpi-opt-20261215`; DMC core staged by the video agent.
4. **P1 System-wide HW decode (Safari/QuickTime)**: V2 VT nub gate set 04:07 by the video agent; verify after the next boot (`install-video-system.sh status`, "VT nub: present").
5. **P2 EC OBF timeouts**: diagnostic A/B -> `ec-obf-ab/`.
6. **P2 Apple services (iMessage/FaceTime/App Store/Find My/Handoff)**: user signs in; prerequisites look fine (en0 built-in, APNs connects, ROM/MLB present).
7. **P2 USB-C DP alt mode**: level 2 of the same gate (experimental), after HDMI.
8. **P2 HW encode, extended desktop, FairPlay**: XeGfx development / impossible for now.
9. **P3 Battery temperature (TB0T)**: -> `battery-sensors/`.
10. **P3** headphone-jack test, touchpad interrupt mode, HDMI audio, shutdown stalls, GPU temperature, ACPI cosmetics.

## What was staged by this audit (nothing installed)
| Folder | Change | Kind | Proven / speculative |
|---|---|---|---|
| `extdisp-enable/` | NVRAM `xegfx-disp-ext` = 1 (or 2): turn on the X1 HDMI mirror that is already in the installed core | NVRAM (one-boot `nvram`) or OC NVRAM Add+Delete | code present in the installed binary (strings + git lineage); ocvalidate clean on temp copies; real HDMI output never booted |
| `battery-sensors/` | SSDT-HPBATS v2: CBIS/CBSS battery temperature + manufacture date, guarded, Darwin-gated | ACPI Add | iasl 0/0, reproducible; acpiexec 20160930 0 errors, values and gating checked; TB0T publication not seen on hardware |
| `ec-obf-ab/` | remove the 5 SMCSuperIO fan props for one boot to test the EC-timeout hypothesis | DeviceProperties | diagnostic; exact revert verified |
| `apply_config.py` | applies/reverts any of the above on a config copy (refuses OCBOOT unless `--i-am-the-user`) | tool | tested on temp copies of OC and OCXE, ocvalidate 1.0.8 "No issues found" for every on/off |

Recommended order: see `INSTALL-ORDER.md`.


## !! DO NOT USE extdisp-enable ON CORE 743c6aac (12-15)
The installed core truncates intel_crtc_for_pipe() to 32 bits (implicit declaration) -> setting xegfx-disp-ext would very likely panic at boot. Use the hdmi-audio core 125f745d (usb/hdmi-audio-20261215) which fixes it.
