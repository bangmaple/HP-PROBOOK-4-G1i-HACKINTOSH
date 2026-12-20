# wti2c-port-20261220: WTLI2CArrowLake review (nothing taken)

Result: **nothing to port. No kext built, nothing to install, no install.sh/rollback.sh.**

## What the repo is
watchthelight-labs/WTLI2CArrowLake (renamed from LegionI2CArrowLake; main + tags 1.1.0, 1.2.0; 9 commits, 2026-10-15..31).
Not a fork and not code: one codeless kext (Info.plist only, ISC). It is a VoodooI2C 2.9.1 personality for the
Arrow Lake-HX / 800-series PCH I2C functions 8086:7F4C-7F4F and 7F7A-7F7B (Legion 5 15IAX10), class
VoodooI2CPCILakeController, Ice Lake timing (133 MHz, SDA hold 42, SDA fall 171, SCL fall 208). Needs -vi2c-force-polling.
Maps to our VoodooI2C core personality table (Info.plist of VoodooI2C.kext) only.
Cloned to ~/hackintosh/downloads/wti2c-20261220/repo (untrusted, nothing run).

## Why nothing is taken
- Our machine: Arrow Lake-H (Core Ultra 7 255H), I2C functions are 8086:7778 (touchpad TPD0) and 7779 (touchscreen TPL0)
  per live ioreg. 7F4x/7F7x do not exist here.
- Our installed VoodooI2C 2.9.1 (sha256 9dc47153b2de..., identical in EFI/OC and EFI/OCXE; Honor build, official 5c0c99c
  + ArrowLake 7778 personality + IC_CON patch) already carries `VoodooI2CPCIArrowLakeController` with the same four
  timing values, IOPCIMatch 0x77788086&0xFFFCFFFF.
- The repo's class (VoodooI2CPCILakeController) no longer exists on VoodooI2C master; our class is VoodooI2CPCIController.
- Its interrupt story (polling) is behind us: VoodooGPIOMeteorLakeP is live, touchpad and touchscreen use GPIO IRQ.
- "Invalid digitizer transducer" (seen again 15:29 today) is logged by Apple's IOHIDFamily drivers
  (AppleMultitouchTrackpadHIDEventDriver, IOHIDEventDriver, AppleHIDKeyboardEventDriver), not a VoodooI2C sender; the repo
  has no HID code. The ff0c vendor page hits were not reproducible in a narrow log window; the repo does not address them.
  Both remain open and would need a separate investigation (e.g. HID report descriptor dump of the SYNA3135 and
  keyboard, not this repo).

Per-item reasoning: verdicts.tsv.

## Proven vs untested
Proven: repo content (git history, all 9 commits read, plist diffed against our installed personality), installed shas,
live ioreg classes/IDs. Not run: no build (no take), no kmutil check. No log reproduction of ff0c beyond the narrow window.

## Install / rollback
None. Nothing staged beyond verdicts.tsv, README.md, SHA256SUMS.
