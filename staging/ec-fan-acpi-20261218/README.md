# ec-fan-acpi-20261218: fan RPM without racing AppleACPIEC

**Installed 2026-12-18 in OC + OCXE.** SMCSuperIO 1.3.9d1 `fb556103` + SSDT-HPFANRD `9f45cabd` + DeviceProperty
`PciRoot(0x0)/Pci(0x1f,0x0)` `fan0-acpi = "XFRM"`.

## Root cause (proven from source)
- 49 `AppleACPIEC: EC OBF=1 poll timed out` in 24 h (12-17/18).
- SMCSuperIO Generic EC (`ECDevice.cpp` readBytePMIO/sendECCommand) talks to EC ports 0x62/0x66 with raw inb/outb,
  without AppleACPIEC's lock, and `sendECCommand` first drains the output buffer: it can eat the byte AppleACPIEC is
  waiting for. Result: AppleACPIEC times out, the ACPI EC transaction (battery, _Qxx, hotkeys, AC) fails.

## Fix
- SMCSuperIO: `fanN-acpi` (4-char method on the PNP0C09 ACPI device) makes the tachometer read evaluate that method;
  no port I/O at all for that fan. Patch: `smcsuperio-fan-acpi.patch` (VirtualSMC ebea726). Build: `build-smcsio.sh`.
- SSDT-HPFANRD: `EC0.XFRM` -> firmware `\_TZ.GFRM` (Acquire ECMX, read FRDC @0x2E, RPM=(0x3C000+FRDC/2)/FRDC) — the
  same formula as the old fan0-dividend. Darwin-gated. iasl 20160930, 0 errors.

## Verify (after reboot)
- Fan RPM still shown (`ioreg -rc SMCSuperIO`, any SMC fan reader).
- `log show --last 8h --predicate 'eventMessage CONTAINS "OBF=1 poll timed out"' | grep -c OBF` -> 0 (was ~2/h).

## Rollback
Copy `installed-backup-<P>/SMCSuperIO.kext` back, or restore `~/hackintosh/backups/config-<P>-prefanacpi-*.plist`.
