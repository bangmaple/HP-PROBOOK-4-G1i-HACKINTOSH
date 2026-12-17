# ArlDmic 1.0.1 (kext-audit) — ACE DSP power readout before sleep, opt-in DSP power-down

Installed: OCXE ArlDmic 1.0.0 **7bc24c0f**. New: **8ea06f34** (built twice, same sha). Source:
`~/hackintosh/src/kext-audit/ArlDmic` (copy of ThinkBook-14-G7-IAH-Hackintosh 2d95c35 `kexts/ArlDmic`). Repro gate:
`build-kext.sh` (kext step of upstream build.sh, SDK = CLT MacOSX.sdk 26.5) rebuilds 7bc24c0f exactly. Only new import: `_snprintf`.

## Review (ranked)
1. Kext: no timers, no interrupts, no work while idle. `start()` only attaches. Capture/DSP run only while a CoreAudio
   client uses the mic (arldmicd XPC start/stop). `setPowerState(0)` (system sleep, child of root domain) stops capture and
   powers the DSP down **only if ArlDmic booted it**. It does not check whether the DSP is on for any other reason,
   and it never reports the DSP state. Meanwhile the S0ix blocker list at halt shows **DSP0/DSP1** (and ACE).
2. Userspace `arldmicd` (not changed here, needs sudo): while the mic is open it pumps on a **2 ms dispatch timer (500 Hz)**.
   When the kext stops capture for sleep, `pumpOnce` returns early (`!st.active`) but the timer keeps firing at 500 Hz until
   the client closes. The stall detector does not trigger because it is skipped when inactive. That only matters if an
   app keeps the mic open across sleep. Live check now: arldmicd 0 % CPU, no "capture pipeline RUNNING" in the log (idle).
   Suggested daemon fix: IORegisterForSystemPower -> cancel gPump at WillSleep, restart the pipeline at HasPoweredOn.
3. `cmdBootDsp` calls `pci->setPowerState(kIOPCIDeviceOnState)` directly (bypasses PM), but only on a user request.
4. Locking OK (single IOLock, IOSleep only under a mutex, not a spinlock). `stop()` stops capture and unmaps BARs before PMstop.

## Change (1.0.1)
- Before each sleep, read PCI PM state + BAR4 HFDSSCS/HFPWRCTL/HFPWRSTS (only if the function is in D0 and memory-enabled,
  never maps a D3 device). Publish to ioreg **`ArlDmicDsp`** and IOLog, e.g.
  `sleep#1: pm=0 hfdsscs=0x... dsp=ON action=none`. Read-only by default.
- **`arldmicdspoff=1`** (opt-in): if the DSP subsystem is ON (CPA) and no capture runs, run the existing power-down
  sequence (primary core off, clear WPDSPHPXPG, clear HFDSSCS.SPA; GPROCEN is never touched).
- `-arldmicnodiag` = 1.0.0 behaviour. `-arldmicoff` still disables the kext.

## Expected effect / risk
The default build only reads, so its job is to prove or rule out the DSP0/DSP1 blocker. If `ArlDmicDsp` shows `dsp=ON` at sleep,
boot once with `arldmicdspoff=1` and re-run the S0ix blocker report. Risk: read-only: none. Power-down: the same code path
arldmicd already uses after every recording, so it is low. The mic is restarted by arldmicd on the next use.
Note: the sleep order against VoodooHDA's D3 is not fixed. If HDA is already in D3, the line says `pm=3 (not read)`, which is also an answer.

## Verify
After a lid sleep and wake: `ioreg -r -c ArlDmic | grep ArlDmicDsp`. Mic still works after wake (record in QuickTime).

## Install / rollback
`bash install.sh` (OCXE only), `bash rollback.sh` -> 7bc24c0f. Boot-args only for the opt-in test.

## Forks considered (2026-12-16)
| Project | Last push | Relevance |
|---|---|---|
| Fromnowon ThinkBook-14-G7-IAH-Hackintosh `kexts/ArlDmic` | local 2d95c35 (2026-12-10) | our base (ARL ACE 1.5, IPC4) |
| pokipoi/LatSOF-Audio | 2026-10-02 | in-kernel cAVS (CML) SOF DMIC; older DSP generation, not ACE |
| new-green/VoodooHDA-SOF | 2026-12-03 | ADL SOF DMIC inside VoodooHDA. Catalog/NHLT parser is nice, but ADL cAVS 2.5 is not ACE 1.5 |
| DexterSLamb CmlSOFAudio / KblAVSAudio, shubhambanekar/LatSOFAudio, OctoDevStudios/MateBookAudio | 2026 | CML/KBL/ES8336 specific |
None handle ACE 1.5 (MTL/ARL) DSP power across sleep, so there was nothing to port.
