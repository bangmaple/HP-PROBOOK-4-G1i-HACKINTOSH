# Slowdown for 2-3 s when the charger is plugged in or unplugged (2026-12-23)

This kit only measures. It installs nothing, needs no sudo and writes no sysctl. There is no kext or fix in it,
because the data does not yet show a cause that macOS software controls.

## Run
Start on the charger, with a video playing:

    zsh /Users/bangmaple/hackintosh/usb/ac-switch-20261223/capture.sh

It takes about 55 s. Unplug at the first beep (10 s) and plug back in at the second (25 s). The table is printed and
saved as `result.txt` in a new `capture-<time>` folder. The sampler uses about 4% of one core.

## Known so far
- The GPU is slow, not only the desktop: on 2026-12-20 it ran at 100 MHz (a few samples at 250) for about 2.3 s after an unplug and was
  back at 2050 MHz after about 3 s, while 2250 MHz was requested. Frames took 0.28-0.93 s around the changes on 2026-12-23.
- The slowdown can start before macOS sees the change: a 283 ms frame that ended at 04:13:29.809 began about 0.13 s
  before the kernel's "ac 0" line.
- PROCHOT# was asserted at 0-50 ms and about 500-550 ms in both replugs recorded on 2026-12-23.
- Not the cause: HPECWake (no replay at an AC change), the HP helper (on 2026-12-17 it changed no limit for 11 s after an
  unplug and the limit still lasted 2.85 s), a display mode change (none logged).
- Separate defect, effect not shown: after a replug the CPU limits stay at the battery profile's 45/65 W for about 2.2 s,
  because the helper waits 2 s before it applies the AC profile and HWPFix keeps enforcing the old values.

## What a result means
| Result | Next step |
|---|---|
| A only (GPU clamp) | Firmware/EC reaction to the adapter change. Compare with the same test in Windows, a stronger charger and a newer HP BIOS. |
| B (CPU clock), without C | Same source as A, now also shown for the CPU. |
| C (PL1/PL2) after the replug | Fix the helper: apply raised limits at once on AC, keep the 2 s wait for lowering them. |
| C after the unplug | HWPFix's re-apply burst is losing against the firmware; log each write there first. |
| D (stall) | A long SMI or interrupts-off section; compare its time with `log.txt`. |
| E (busy) | The process list under the table names it. |

The PL4/EDP column is often above 50% in normal use, so it proves nothing by itself.

Files: `acsample.c` (source), `acsample`, `analyze.py`, `capture.sh`. Rebuild:
`clang -O2 -mmacosx-version-min=26.0 -o acsample acsample.c && codesign -s - -f acsample`

Remove: delete this folder.
