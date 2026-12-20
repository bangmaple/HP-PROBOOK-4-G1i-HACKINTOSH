# WTLLegion{BtFix,CbmrFix,ITEKbdFix} review (2026-12-20)

Result: nothing to take. Nothing built, nothing to install. No kext, driver, SSDT or config produced, so no rebuild, byte-search, kmutil or ocvalidate run. No install.sh / rollback.sh by design.

Sources (cloned 2026-12-20 into ~/hackintosh/downloads/wtllegionfixes-20261220/, nothing executed from them; all branches read):
- WTLLegionBtFix: main 47de9a7 (14 commits, 2026-10-17..11-21) + branch ble-le-ready-wait 7dcb060.
- WTLLegionCbmrFix: main 802b3c7 (6 commits).
- WTLLegionITEKbdFix: main 039661e (6 commits).
Org siblings already reviewed earlier: WTLWireless, WTLLegionCpuPower, WTLLegionOpenCore (nothing).

Per-commit/feature verdicts: verdicts.tsv.

## WTLLegionBtFix
What: Lilu plugin (GPL-2.0) forked from BlueToolFixup's _cs_validate_page route (BrcmPatchRAM, Dhinak G). Patches /usr/sbin/bluetoothd in memory for the MediaTek MT7925 on Tahoe 25G241/25G332/25G342.
- Patch 1, LE own address forced public. Cause is MT7925 returning 0x12 to LE Create Connection with a random own address before one is set; bluetoothd aborts (STATUS 718 loop). SKIP: Intel 8087:0033 shows no such failure (no 0x200D error or STATUS 718 this boot; 'Using public address because device ... isn't a cloud pair device' path connects fine). Forcing public would also bypass random/RPA use that BTLEAdvFixup's IRK handling supports. The site exists once in our 25G342 bluetoothd (slice 0x6cfb02), so the byte window is generic; it is the symptom that is MediaTek only.
- Patch 2, A2DP Read Clock gate ('Failed to read BT clock'). ALREADY HAVE: same test r14d,r14d / je 0x25 gate as Dortania BlueToolFixup eea2846 with -btlfxa2dpcheck (installed, boot-arg live in this boot's kern.bootargs, user confirmed AirPods stereo 12-16). Window found once at slice 0x458119 of the installed bluetoothd. No retained 'Failed to read BT clock' log line.
- Branch ble-le-ready-wait: opt-in -legionbtfixlewait, jumps over the LE_READY_WAIT_FOR_PHY / _LENGTH gates (BLE HID stalls). Unbooted upstream. Skip: Intel sends the events, no stall seen. Both windows match once (0x209f61, 0x209f7b) if ever needed; note for future BLE HID stall after connect.
- tools/bt-hci-logging.sh: sudo defaults write HCITraces as an MT7925 link-drop workaround. Skip.
Risk of taking anything: n/a (nothing taken). A second bluetoothd patcher beside BlueToolFixup and BTLEAdvFixup (3 cs_validate_page routes) would add surface for no gain.

## WTLLegionCbmrFix
What: freestanding ~100-line OpenCore UEFI driver (BSD-3). Finds the loaded image containing 'cbmr_driver' (Microsoft Cloud Bare Metal Recovery, loaded by Lenovo BIOS at 0x180000000, 41 pages), UnloadImage()s it and reserves the range, to stop panics 'vm_page_validate_no_references: page 0x18001f000 is referenced'.
Verdict SKIP. Legion BIOS specific; none of our 17 retained kernel panics is of that type (mp_rv/NMI, thread_invoke preemption, idr_remove, OSCollection, kext page faults), and OC/OCXE have empty UEFI>ReservedMemory. We cannot tell whether HP firmware loads cbmr without OpenShell memmap (needs reboot, not allowed). If a panic ever names a page in 0x180000000-0x180028fff, the upstream-documented lighter fallback is a config.plist ReservedMemory entry (Address 0x180000000, Size 0xA4000, Type Reserved), no new driver.

## WTLLegionITEKbdFix
What: codeless kext (ISC). Claims interface 1 (HID LampArray) of ITE 8258 048D:C195 with a plain IOService at probe score 100000, so Apple's HID driver stops failing reads and resetting the USB device. Modelled on Ammarrrrrrr/legion-pro5-hackintosh LegionRGBUSBFix.
Verdict SKIP. HP ProBook 4 G1i keyboard is PS/2 (HPQ8002, VoodooPS2); ioreg -p IOUSB shows no ITE device. Mic-mute (SSDT-HPFNKEYS e001->F20), wake-from-key (DeepIdleInputWake) are untouched. No HP-NOTES keyboard/backlight issue maps to it.

## Evidence and test status
- Proven (static/read-only): sha of installed bluetoothd 579bb5f5..., unique window matches (tools/wtllegionfix-scan/scan_btd.py, python -I, read only); kern.bootargs contains -btlfxa2dpcheck; ioreg USB list; panic report grep; config.plist ReservedMemory read (OC, OCXE).
- Untested: whether HP firmware loads cbmr_driver.efi; whether LE own-address would ever fail on Intel under different devices.
- Not done by design: rebuild/kmutil/ocvalidate (no artifact), sudo, reboot, Bluetooth toggling, sysctl debug.*.
- Left in tools: ~/hackintosh/tools/wtllegionfix-scan/scan_btd.py (my scan helper, no other repos touched).

Install / rollback: none, nothing staged.
