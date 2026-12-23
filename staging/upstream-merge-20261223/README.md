# upstream-merge-20261223

Three OCXE kexts rebuilt from our own source with new upstream commits merged in. No boot-arg or config.plist change.

| Kext | Installed before | Merged | Upstream taken |
|---|---|---|---|
| S0ixStandby | 0.10.61 `290282517618` | 0.10.62 `d762e56a0a89` | labrouss `f474ca02` (0.10.22) |
| ForbiddenItlwm | 0.7.14 `cdfb468ee123` | 0.7.15 `8f6465984b11` | retropineaple `next-release` `32f39920` |
| VoodooGPIO (inside VoodooI2C) | 1.1.1 `4adf87a39771` | 1.1.2 `4b7bdcc676fa` | VoodooI2C/VoodooGPIO `fa247b01` |

Source: `~/hackintosh/src/upmerge-20261223` (merges are not committed).

## What changed
- S0ixStandby: PCI functions behind a PCIe link are no longer read at sleep, because a read can keep the link awake
  (`s0ixpcidumpmask=15` restores it). New read-only "PME status at wake". Our Arl/Tcss/Kbd code is kept.
- ForbiddenItlwm: upstream AirDrop timeline rate change. `-itlwmamsdutx` exists but is off. Our TLC counters and AirDrop work are kept.
- VoodooGPIO: masks a pin before clearing its status, muxes the pin to GPIO, sets the interrupt type at registration
  instead of on every enable. Honor 0001+0002 and the HP storm guard are kept.

## Left out
- BTLEAdvFixup `68ea08c4`: 8 conflicts, and it only affects `-btleadvswirk`, which is not in our boot-args.

## Checked
- kmutil dependencies OK for all three. Info.plist differs only in version.
- Wi-Fi host tests: 7 of 200 steps fail; the same 7 fail on the unmerged source.
- VoodooGPIO: the installed VoodooI2C core calls `setInterruptTypeForPin` (vtable slot 0x850) before `registerInterrupt`.
- install.sh install, re-run and rollback tested on a scratch copy; rollback is byte-identical.
- NOT tested: booting, sleep/wake, AirDrop, touchpad.

## Use
    bash install.sh status
    bash install.sh s0ix|wifi|gpio|all
    bash install.sh rollback s0ix|wifi|gpio|all
Backups: `~/hackintosh/backups/upstream-merge-20261223`. If OCXE does not boot, start the OC profile and roll back.

## After reboot
1. Touchpad: move, click, scroll, then again after a sleep.
2. Wi-Fi reconnects after wake; AirDrop both ways.
3. Sleep 30+ minutes on battery; PC10 should stay near 99%.
