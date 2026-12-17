# GPU stuck at 100 MHz after boot on the 60 W charger (2026-12-15)

This is staged only. Nothing here is installed.

## What was found

### Proven (from the kernel log and the ACPI dump)
1. **The firmware's EC boot init stops partway on every boot.**
   `EC0._REG` -> `ECRI` -> `ITLB` fails on every macOS boot, at about 0.4 s:
   `ACPI: cannot translate ACPI object 14 / Returned by Handler for [EmbeddedControl]` ->
   `Method parse/execution failed [\_SB.PC00.LPCB.EC0.ITLB] ... [ECRI] ... [_REG], AE_BAD_PARAMETER`.
   It shows up in every boot from 12-14 16:09 to 12-15 01:57 (`log show --last 30h`).
   - `ITLB` reads `BFC`, a 16-bit EC field. ECEnabler (a Lilu route on `AppleACPIEC::ecSpaceHandler`)
     is not active yet when `_REG` runs, so the multi-byte read fails. Later reads work: battery `_BST`
     and `_Q06` on replug run without errors.
   - Because of this, the rest of `ECRI` never runs at boot: `SBTN(GBAP(),0x81)` and `PRIT`.
     `PRIT` would set EC14 (adapter W), ODV6, PWRS and ODV2, then call **`UDTS(1,0)`**.
     `UDTS(1,0)` is the call `_Q06` makes on an AC replug:
     - `DDPL`: the MMIO RAPL PL1/PL2 at MCHBAR+0x59A0/4. HWPFix overrides these anyway.
     - **`\_SB.PC00.TM06` -> `EC0.PT04(0x2D)` -> `GSWS(0xB1/0xB7)`**: a software SMI (port 0xB2) that
       tells the BIOS the adapter class (AC, EC14 >= 45 W, with or without battery).
       0xB6 means a small adapter and 0xB3 means battery.
   - No other ACPI path does this work at boot. `_WAK` -> `HWAK` -> `ITLB`/`UDTS` works at runtime,
     because ECEnabler is up by then.
2. **What `_Q06` does on AC change:** `PWUP(5,3)`, `EC14 = EC12()` (ACPR), `Notify(AC,0x80)`,
   `G472` (NVIDIA dGPU only, so nothing here), `ODV6` + `IETM.ODVP` (no DTT driver, so nothing),
   `UDTS(1,0)` (above). It contains:
   - no PL4/PL3/PSys write: there is no ACPI writer of MMIO 0x59B0 or MSR 0x601 anywhere in the DSDT or SSDTs;
   - no GFX0 notify;
   - no EC throttle field write.

   The software SMI is the only thing in this path that reaches the firmware or the hardware.
   `CPL4` in GFX0 is a display-path value, not PL4.
3. **XeGfx, SLPC and the tuning service are not the cause.**
   - `act 100` is below RPn (800 MHz). SLPC cannot request a clock below RPn, so only a hardware
     limit can hold it there, and GuC reported `perf_limit_reasons 0x01000100` (PL4).
   - The service writes the same `gt_min 1800` at boot and at the replug, and the replug clears the clamp.
   - The boot lines `boot gt=... act 800 req 800 min 800` show the GT unclamped about 10 s after boot.
     The clamp arrives later, or comes from firmware state (the 12-14 21:57 boot was already clamped at GuC load).
4. **PL4 is not set low.**
   - MSR 0x601 and MMIO 0x59B0 = 0x3f8 (127 W) now; earlier readings were 0x3c0 (120 W).
   - PSys 139/140 W.
   - Re-writing PL4 (the HWPFix 1.1.8 idea) would only write the same value back, so it was not built.
   - The 0x3c0 <-> 0x3f8 changes come from SMM or the EC, not from ACPI.

### Not proven yet
- That the missing `UDTS` chain, and in particular the 0xB1/0xB7 software SMI, is what releases the
  bit-8 EDP/PL4 limit. The other possibility is that the EC's own re-detection of the adapter on a
  physical replug does it.
- That the runtime on/off toggling (12-14 23:07 and 23:15) has the same cause. EC event `_Q2D`
  (adapter W change) updates EC14 but does not call `UDTS`.

The one-line tests below tell these possibilities apart.

## The fix: HPECWake 1.1.0 (plus an optional tuning-service watchdog)
This is a kext change, not an SSDT:
- An SSDT cannot run code "later". Its module-level code runs before the EC exists.
- Fixing `_REG` in AML would mean rewriting `ITLB`, `EC12` (ACPR, 16-bit), `EC13` (BDV/BDC, 16-bit)
  and more, plus a rebuild of the patched `DSDT.aml`.
- Running the skipped part after boot, once ECEnabler is up, is smaller. It is exactly what the
  firmware meant to run, and it is the same AML a replug runs.

**HPECWake 1.1.0** is the current 1.0.0 source (it rebuilds byte-identical to the installed binary,
sha 62d113bb...) plus:
- **Boot replay.** 6 s after start, it runs on `EC0` `ITLB`, then `SBTN(GBAP(),0x81)`, then `PRIT`.
  This is the skipped tail of `ECRI`, and it includes `UDTS(1,0)`. If `ITLB` still fails, it retries
  every 2 s, up to 15 times.
  - Boot-arg `hpecwake_replay=<s>` sets the delay. `hpecwake_replay=0` turns the replay off (for an A/B test).
- `debug.hpecwake.replay` (root, write):
  - `1` = the ECRI tail;
  - `2` = `\_SB.PC00.TM06` only (the software SMI, no RAPL write);
  - `3` = `EC0._Q06` (exactly what an AC replug runs in ACPI).

  Reading it returns the number of replays.
- `debug.hpecwake.status` (anyone can read): the last replay, the return codes, and MSR 0x64F before
  and after. The same text is in ioreg as `LastReplay`.
- Wake filtering is unchanged.

Side effect: `DDPL` (modes 1 and 3) writes the HP MMIO PL1/PL2 17/25 W, the same as every replug does.
HWPFix 1.1.7 puts back 1024/1024 within 30 s (its first pass is at about 20 s, after the boot replay).

**Optional: `xegfx-hp-tune.sh`.** This is the installed script plus `clamp_check`:
- Every 5 s it checks for GT `act <= 100` while `min >= 800`.
- After 2 such samples it runs `replay 2`. If the GT is still clamped 5 s later it runs `replay 3`.
  Then it waits 120 s before trying again.
- It logs `gpu clamp: ...` and `gpu clamp gone after replay step N` to `/var/db/xegfx/hp-tune.log`.
- It does nothing if `debug.hpecwake.replay` does not exist.
- It never touches `debug.arlhwp`.

**Do not combine with `usb/cpu-freq/acpi-pl-20261215/SSDT-HPPL`.** It sets `IETM.DOSS=1`, which turns
`PT04` (the software SMI) into a no-op.

## Files and sha256
| file | sha256 |
|---|---|
| HPECWake.kext/Contents/MacOS/HPECWake (1.1.0, UUID B13AFBEC-2820-3799-9035-F4BC46BE791A) | 834c3124ba3a84c0805c22cc1779548570d8458ad6d0bf71d98ad9985de54d08 |
| HPECWake.kext/Contents/Info.plist | 6020d883ee435a987dcf0200e7dc70a8bb3948e29594229c812039ad08d4b251 |
| xegfx-hp-tune.sh | 5ab6a58e8c872767e4f09de5870610bbee448bb53becc597a4547136550c31a4 |
| src/HPECWake.cpp | 3dbe11b99b773fb5fa3bd435ac9d03c537445b4a23830dc84e43612a79ae97d8 |
| src/HPECWake.hpp | 3ca50a9ba6d423e0b9433497c57f460a574c076f0907731afcef4ae93cb2847a |

Build:
```
cd src && MAC_KERNEL_SDK=~/hackintosh/src/S0ixStandby/MacKernelSDK OUT_DIR=.. bash build.sh
```

## Install (user, sudo)
No config.plist change is needed: same BundlePath and ExecutablePath, and HPECWake is already enabled in OC and OCXE.
```
TS=$(date +%Y%m%d-%H%M%S); G=~/hackintosh/usb/gpu-clamp-20261215
for c in OC OCXE; do sudo cp -R /Volumes/OCBOOT/EFI/$c/Kexts/HPECWake.kext ~/hackintosh/usb/hp-ecwake/HPECWake-1.0.0-$c-$TS.kext; \
  sudo rm -rf /Volumes/OCBOOT/EFI/$c/Kexts/HPECWake.kext && sudo cp -R $G/HPECWake.kext /Volumes/OCBOOT/EFI/$c/Kexts/; done
shasum -a 256 /Volumes/OCBOOT/EFI/OC*/Kexts/HPECWake.kext/Contents/MacOS/HPECWake   # expect 834c3124... twice
# optional watchdog:
sudo cp /usr/local/bin/xegfx-hp-tune.sh /usr/local/bin/xegfx-hp-tune.sh.bak-preclamp && sudo cp $G/xegfx-hp-tune.sh /usr/local/bin/ && sudo launchctl kickstart -k system/org.hp.xegfx-tune
```
Then reboot on the 60 W charger.

## Test
1. After boot (no sudo needed):
   ```
   sysctl debug.hpecwake.status
   ```
   Expect `#1 mode 1 ECRI tail ... r 0x0 0x0(bap 1) 0x0 0x0`. The `_REG` ITLB error at about 0.4 s
   stays; it is harmless now.
   - Run `sysctl debug.xegfx_gt` several times over 5 minutes, and under `tools/hp/gpubench`.
     `act` should stay well above 100.
2. **Proof test, any time the GT shows `act 100` (before you unplug):**
   ```
   sudo sysctl debug.hpecwake.replay=2; sleep 3; sysctl debug.xegfx_gt debug.hpecwake.status
   ```
   If it is still clamped:
   ```
   sudo sysctl debug.hpecwake.replay=3; sleep 3; sysctl debug.xegfx_gt debug.hpecwake.status
   ```
   What the result means:
   - **Mode 2 clears it:** the HP software SMI 0xB1/0xB7 is the cause (proven).
   - **Only mode 3 clears it:** something else in `_Q06` (PWUP, EC14, Notify AC).
   - **Neither clears it:** it is the EC's physical re-detection of the adapter, and the ACPI cause is disproven.
     In that case try a cold boot with `hpecwake_replay=0` vs the default to check whether the boot
     replay changes anything.
3. With the watchdog installed: `grep "gpu clamp" /var/db/xegfx/hp-tune.log`.

## Rollback
```
for c in OC OCXE; do sudo rm -rf /Volumes/OCBOOT/EFI/$c/Kexts/HPECWake.kext && sudo cp -R ~/hackintosh/usb/hp-ecwake/HPECWake.kext /Volumes/OCBOOT/EFI/$c/Kexts/; done   # 1.0.0, sha 62d113bb...
sudo cp ~/hackintosh/usb/cpu-freq/xegfx-hp-tune.sh /usr/local/bin/xegfx-hp-tune.sh && sudo launchctl kickstart -k system/org.hp.xegfx-tune
```
To turn off only the boot replay and keep 1.1.0, add the boot-arg `hpecwake_replay=0`.
