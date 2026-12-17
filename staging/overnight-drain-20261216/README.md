# overnight-drain-20261216: low-battery shutdown guard (staged, NOT installed)

Full analysis: `~/hackintosh/reports/Overnight sleep drain.md`.

## Root cause (short)

* Deep Idle never reached S0ix. SLP_S0 was 0 %, and the package was very likely capped at PC2 by the Comet Lake CPUID spoof. The machine used about 6 W asleep, which is about 12.5 %/h.
* The 151 ECWK dark wakes were the EC's battery-status SCI, one per 1 % drop. They were a symptom of the drain, not its cause.
* There is no hibernation safety net, so the machine drained to 0 % and then lost power.

## What this kit does

A LaunchDaemon runs every 60 s and at every wake, including dark wakes. On battery it runs `shutdown -h now` in two cases:
* the lid is closed and charge is ≤ 8 %;
* charge is ≤ 2 %, whatever the lid state.

## Proven vs. speculative

* The parsing and the policy were tested offline with mocked pmset/ioreg output.
* It has not yet been tested whether launchd fires the job inside a 5–20 s dark wake. If it misses one dark wake, it runs at the next one, which comes every ~85 s below 11 %.

## Install, verify, roll back

Install (no reboot):

    sudo zsh ~/hackintosh/usb/overnight-drain-20261216/lowbatt-guard/install.sh

Verify:

    sudo launchctl print system/local.hackintosh.lowbatt-guard | grep -E 'state|run interval'
    cat /var/log/lowbatt-guard.log

Pause it: `sudo touch /etc/lowbatt-guard.off`.
Change the thresholds: `/etc/lowbatt-guard.conf`, for example `LID_PCT=10`.

Roll back:

    sudo zsh ~/hackintosh/usb/overnight-drain-20261216/lowbatt-guard/rollback.sh

## Next steps (other kits, one per boot)

1. sleep-audit B (S0ixStandby ARL C-state meter), to measure the package state.
2. acpi-opt X1 (Ice Lake Cpuid1Data), to remove the PC2 cap.
3. Later, hibernation-20261215.

Until then, don't leave the machine sleeping overnight on battery. Unplug the external displays before closing the lid.
