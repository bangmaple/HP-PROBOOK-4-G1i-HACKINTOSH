# Ethernet dead after sleep: S0ixStandby 0.10.63

One kext changes: S0ixStandby 0.10.62 (`d762e56a`) -> 0.10.63 (`3eee794a`). The Realtek driver (hp3), boot-args and config.plist stay as they are.
**Not yet tested on a real sleep.** It was built and checked offline only.

## Symptom
First wake of a boot: `waited for device PXSX(2:0:0) for 2001 ms (result: fail)`, `pci restore invalid deviceid 0xffffffff`
(2026-12-22 02:45:21, 2026-12-23 03:59:29). IOPCIFamily then marks the NIC dead until reboot: later wakes skip the check and the
config restore, so they log no ID error but still wait 2000 ms in RTL8111.

## Cause
`-s0ixl12` turns on PCI-PM L1.2 on port 00:1c.0 and NIC 02:00.0 after IOPCIFamily saved their registers (awake value: 0).
0.10.62 turned it off again in IOPlatformWakeAction. That is too late. Order in the kernel log of 2026-12-22 03:18:

1. IOPlatformActiveAction (6350.370)
2. IOPCIFamily restores the bridges: `RP05 setPCIPowerState(0->2,2)` (6350.376)
3. IOPlatformWakeAction, where 0.10.62 undid L1.2

Step 2 writes the saved L1SS Control 2 (T_POWER_ON = 0), then Control 1 (L1.2 off), to the port only, while the link is in L1.2 and
the NIC still has L1.2 enabled. The required order is downstream end first, timing fields only with the enables off
(PCIe r6.0 5.5.4; Linux `pci_restore_aspm_l1ss_state()`).

Proven:
- The order above (log), and the Control 2 then Control 1 writes (disassembly of the running IOPCIFamily and Apple's source).
- The fault needs the link to really enter L1.2 (2026-12-17 tests, `usb/sleep-pc10-20261217/results`):

| Test | chip armed (`-rtlsleepl12`) | L1.2 on (`-s0ixl12`) | PXSX stall | en0 delay |
|---|---|---|---|---|
| 04:18 | no | yes | none | 463 ms |
| 10:36 | yes | no | none | 486 ms |
| 09:28 | yes | yes | 2000 ms | 3659 ms |
| 11:02 | yes | yes | 2000 ms | 3401 ms |

- hp3's LTR block is not the cause: hp2 has none and stalls too.

Strongly suspected, not proven: that this wrong order is what stops the chip answering. Supporting it: the NVMe link also uses L1.2 and
wakes fine; firmware sets L1.2 there, so the bridge restore writes back the values already in the registers.
Against it: the chip's "ASPM safe" word (MAC OCP 0xC0B2) reads 0 here, and Linux r8169 then disables L1 for this NIC. The board
may be unable to leave L1.2 at all. The new property tells the two apart.

## Fix
L1.2 is undone at the end of IOPlatformActiveAction, before step 2: after the `-s0ixecfilter` loop, so ignored EC events still go back
to sleep with L1.2 on. The wake action still does it for a sleep that ended before the halt. No retry, no delay, no guard.
PC10: everything up to and including the halt is unchanged, so 99% should stay; confirm it in the test.

## Install, test, rollback
    bash ~/hackintosh/usb/eth-wake-20261223/install.sh status
    bash ~/hackintosh/usb/eth-wake-20261223/install.sh install     # then reboot
    bash ~/hackintosh/usb/eth-wake-20261223/install.sh rollback    # then reboot

Test with the cable in and en0 active. The first sleep after the reboot counts. Sleep 10 min or more, wake, wait 90 s, then:

    ioreg -rxc S0ixStandby -d1 | grep -E '"PCI-PM L1.2 last|"Sleep count'
    ifconfig en0 | grep status
    /usr/bin/log show --last 5m --predicate 'process == "kernel" AND (eventMessage CONTAINS "invalid deviceid" OR eventMessage CONTAINS "waited for device")'
    pmset -g log | grep -E "en0|PXSX" | tail -5

Check PC10 the usual way (S0ixStandby residency properties).

| `PCI-PM L1.2 last wake` | Meaning |
|---|---|
| `active action, port ctl1 0x412b9601, ID 0x816810ec -> 0x816810ec`, wake action ID the same | the chip answered; fixed if en0 comes up |
| first ID `0xffffffff` | the chip did not leave L1.2 although nothing had been changed yet: board/chip limit, this fix is not enough |
| first ID good, second `0xffffffff` | our undo sequence loses the link |
| both good, wake action ID `0xffffffff` | something between the two actions loses it |

## Risks
- Config space is now accessed with interrupts off. The path takes a spinlock at most (checked in the running kernel), but a dead
  link can delay the wake by the completion timeout of each access.
- A fault there would show as a hang or panic at wake: hold power, boot another profile (OC, OCGOP and OCSAFE keep their own
  S0ixStandby), roll back.

## Build
Source: `~/hackintosh/src/eth-wake-20261223/S0ixStandby` (copy of upmerge-20261223), `make`. The unpatched copy rebuilds to exactly
`d762e56a`, the patched one twice to `3eee794a`. Same imports as 0.10.62; `kmutil print-diagnostics -p`: dependencies OK (ownership and
signature messages are normal for a staged kext).
