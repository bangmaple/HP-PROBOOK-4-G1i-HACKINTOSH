# DeepIdleInputWake 1.1.1 — kext audit 2026-12-16 (no change staged)

Installed fdbd84ed = upstream labrouss/S0ixStandby `DeepIdleInputWake/` at da6a218, built with the repo's MacKernelSDK
3f75008 + Lilu 05001c3: `SOURCE_DATE_EPOCH=$(date -j -f '%Y-%m-%d %H:%M:%S' '2026-12-14 12:00:00' +%s) make SDK=... LILU=...`
reproduces fdbd84ed twice (the plugin embeds `REL-111-<date>`; copy in ~/hackintosh/src/kext-audit/DeepIdleInputWake/src).
Upstream HEAD de01e73 (2026-12-16): no commits touch DeepIdleInputWake since our base → nothing to port.

Review: no timers, no polling, no thread_calls, no workloop. Work happens only in AppleACPIPlatformExpert::sleepPlatform /
picSleepWake routes (8042 port I/O with bounded IODelay loops ≤20 ms, VoodooGPIO enable/disableInterrupt, IOAPIC line
reopen) and one IOPlatformWakeAction (two compares unless a key/click woke it). Device lookups are done once (kbdChecked/
tpChecked). Diagnostics are OSNumber stores (no allocation on the interrupts-off path). No S0ix cost found; no bug worth a
change. Live (17:58): Routed=1, Sleeps 0 (no sleep this boot).

Interaction with `-vi2c-force-polling` (VoodooI2C, upstream, out of scope): both TPD0 (SYNA3135) and TPL0 (ELAN2513) are
`Interrupt Mode = Polling` now, so DIIW will report TpState 5 (polling) and only the keyboard can wake. Much more important:
the polling itself is the biggest fixed-rate CPU wake source we know of — measured 12-15 (usb/touchpad-idle-20261215):
kernel_task ~1730 idle wakeups/s, never-touched touchscreen polled at 200 Hz forever, touchpad 20/s idle, on cpu0. If
VoodooI2CHID keeps polling during Deep Idle (its timer is not tied to the GPIO wake path), that alone can hold the package
in PC0/PC2. Recommended separate step (already staged, not ours): usb/touchpad-idle-20261215 step 1 (touchpad IRQ, keep
touchscreen polled) then step 2 (touchscreen IRQ), then retest lid sleep.

## Forks considered (2026-12-16; GitHub forks API + git fetch, nothing built or run)
| Source | Status vs our base (labrouss da6a218) | Port? |
|---|---|---|
| labrouss/S0ixStandby HEAD de01e73 (12-16) | 5 commits ahead, none touch DeepIdleInputWake (SATA/PME only; S0ixStandby agent's scope) | no |
| agostino64/S0ixStandby (bundle id author, pushed 12-02) | 3 commits ahead of upstream: the ORIGINAL 527-line DIIW contribution; upstream already has the newer 926-line version (adds the user-wake/full-wake, trackpad IOAPIC check) | no (older) |
| macintelk, keenerdavid18, blackmailswitch, Inward-dev, khangthk, coolchenK, ... (13 forks, 0-1 stars) | 0 commits ahead of upstream | no |
| web search "DeepIdleInputWake fork" | no other projects found; USBWakeFixup (osy) is an unrelated pre-S0ix USB wake fix | no |
