# ForbiddenItlwm 0.7.16 (wifi-next, 2026-12-23)

Not installed and not tested on hardware. Based on the installed 0.7.15 source with all of our changes kept.
Source: `/Users/bangmaple/hackintosh/src/wifi-next-20261223/ForbiddenItlwm`.

Without a new `itlaudit` value, only item 5 below changes behaviour.

## What changed

| # | itlaudit bit | Problem in 0.7.15 | Change | From |
|---|---|---|---|---|
| 1 | 0x40000 | After some firmware command failures the driver asks for a reset, but `iwx_init_task` only stops the card. Wi-Fi then stays off until it is toggled. | Restart the card, at most 3 times in 60 s. Never after overheating or RF-kill, never while Wi-Fi is off or asleep. | Eric b623eef2 |
| 2 | 0x80000 | Frames from other access points overwrite the signal strength and duplicate state of the connected one. Roaming uses that signal. | Only frames from the connected access point count. | Eric ec4f566e |
| 3 | 0x100000 | A missed-beacon report for the AirDrop link is blamed on the Wi-Fi link. | Check the link number. | Eric bd64a64e |
| 4 | 0x200000 | Each new frame restarts the wait for a lost frame. | Keep the first deadline. | Eric 2892332a |
| 5 | always on | Three key/security calls can reach the command gate while the driver is stopping. | Return "not ready". | ForbiddenItlwm PR 190 |

Eric = github.com/Ersiter/Eric-AirportItlwm, GPL-2.0.

## Proven

- The unmodified source rebuilds to the installed 0.7.15 binary, byte for byte.
- 0.7.16 builds to the same hash twice, and imports the same kernel symbols as 0.7.15.
- Host tests: 201 steps, 7 fail. The same 7 fail before the change. The new `tests/wifi_next.py` passes.
- `install.sh` was tested on a scratch copy: install, repeat, rollback, and refusal of an unknown kext.

## Not proven

- Nothing here has run on the machine. The faults in 1 to 4 were found by reading the code, not seen in a log.
- The one firmware crash in the 2026-12-23 boot took another path and already recovers in 0.7.15.
- 2, 3 and 4 may affect AirDrop. Test AirDrop both ways after each one.

## Install

    cd /Users/bangmaple/hackintosh/usb/wifi-next-20261223
    shasum -a 256 -c SHA256SUMS
    ./install.sh status
    ./install.sh wifi

Then reboot. No sudo. `config.plist` is not edited.

First boot: leave `itlaudit=0x3ea8f` as it is, and check Wi-Fi, AirDrop both ways and one sleep/wake.
Then change the value in the OCXE `config.plist`, one step per boot:

| Test | Value | Total boot-args length |
|---|---|---|
| 1 only | `itlaudit=0x7ea8f` | 1010 |
| 1 and 2 | `itlaudit=0xfea8f` | 1010 |
| 1, 2 and 3 | `itlaudit=0x1fea8f` | 1011 |
| all four | `itlaudit=0x3fea8f` | 1011 |

The limit is 1023. `itlnekovar=12` stays.

## Check after the reboot

    kextstat | grep -i ForbiddenItlwm      # 0.7.16
    log show --last 1h --predicate 'process == "kernel"' | grep 'hardware-error stop'

The second command prints something only if fix 1 was needed.

## Roll back

    ./install.sh rollback

Then reboot. Set `itlaudit=0x3ea8f` again; 0.7.15 ignores the new bits, so the order does not matter.
