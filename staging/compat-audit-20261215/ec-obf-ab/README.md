# ec-obf-ab: find the source of "AppleACPIEC: EC OBF=1 poll timed out"

Status: **diagnostic A/B, staged, not installed.**

## Evidence (2026-12-15)
- 19 `EC OBF=1 poll timed out` lines from AppleACPIEC between 12-14 17:29 and 12-15 02:58 (`../evidence/ec-obf-only.txt`),
  ~1 per 1-2 h of uptime, at random times (not at boot, not tied to sleep).
- An EC timeout means an ACPI EC transaction failed: whatever AML was reading/writing (battery, thermal, an `_Qxx`
  query, HPECWake's replay) got garbage or AE_TIME. Worst cases: a lost hotkey/AC/lid event or a bad battery read.
- Only one non-ACPI agent talks to the EC ports here: **SMCSuperIO 1.3.9 "Generic EC"** (DeviceProperties on
  `PciRoot(0x0)/Pci(0x1f,0x0)`: ec-device=generic, fan0-addr=0x2E, added 12-14 for fan RPM, `Sensors = {FAN=...}`).
  The first logged timeout (12-14 17:29) is after that change, but hours of uptime passed with the props before it,
  so the time correlation is weak.
- Hypothesis (**speculative**, consistent but unproven): SMCSuperIO polls the fan byte with its own raw port-I/O EC
  read (0x66/0x62) outside AppleACPIEC's lock, so the two sometimes interleave; AppleACPIEC then sees a stale OBF.

## Test (user, one boot)
Remove only the five fan properties (fan RPM disappears for that boot; nothing else changes), use the machine normally
for >= 8 h, then run `zsh verify.sh`.
```
cd ~/hackintosh/usb/compat-audit-20261215
for P in OC OCXE; do cp /Volumes/OCBOOT/EFI/$P/config.plist ~/hackintosh/backups/config-$P-preecab-$(date +%Y%m%d-%H%M%S).plist
  python3 -I apply_config.py /Volumes/OCBOOT/EFI/$P/config.plist /Volumes/OCBOOT/EFI/$P/config.plist ecfan-ab --i-am-the-user
  ~/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate /Volumes/OCBOOT/EFI/$P/config.plist | tail -1; done
```
The exact removed values are in `fan-props-saved.plist` (ec-device generic, fan-count 1, fan0-addr 0x2E,
fan0-dividend 0x3C000, fan0-size 1). ocvalidate clean on temp copies; on/off round trip restores DeviceProperties exactly.

## Reading the result
- 0 timeouts in >= 8 h (vs ~4-8 expected): SMCSuperIO is the cause. Keep it off, or get fan RPM another way
  (follow-up, not built: read `\_TZ.GFRM`/EC0.FRDC through ACPI from a small VirtualSMC plugin or from HPECWake,
  which goes through AppleACPIEC's lock).
- Timeouts continue: SMCSuperIO is innocent; restore it (below). Next suspect is the EC firmware itself at 60 W/AC
  events; correlate timestamps with `pmset -g log` AC/battery lines.

## Rollback
`python3 -I apply_config.py <cfg> <cfg> ecfan-ab --off --i-am-the-user` on both profiles (puts the saved props back),
or restore the backup plist.
