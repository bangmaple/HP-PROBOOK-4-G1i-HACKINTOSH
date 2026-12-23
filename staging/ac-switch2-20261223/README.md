# ac-switch2-20261223: sampler for the charger plug/unplug slowdown

Read-only, no sudo, installs nothing. Not a fix.

## Run
1. Let the Mac cool down (no builds running) and keep a video playing.
2. `./capture.sh` and follow the two beeps: unplug at 10 s, plug back in at 23 s. It takes 40 s.
3. The result is in `capture-ac-*/result.txt`.

`./capture.sh none` records 15 s without a charger change (control). The script stops if the CPU package is 85 C or hotter.

## What it adds to ac-switch-20261223
- Samples every 25 ms (limits every 50 ms) instead of 50/150 ms.
- Package and platform watts. The first sampler never recorded them: it searched for `POWER:`, the kext prints `POWER(over ...`.
- PSys limit (0x65C), PROCHOT# from 0x1B1, HWP requests of every CPU, GPU idle flag, package temperature.
- `analyze.py` reports the time from the last PROCHOT# sample to the GPU leaving its floor, and each limit change relative to it.
  It also reads captures made by the first sampler.

## Tested
Built and run with no charger change. `analyze.py` was checked on capture-20261223-050020.
The control run in this folder was made at 98-105 C while other jobs were compiling, so it is not a clean baseline.
No charger change has been recorded with this version yet.

Build: `clang -O2 -Wall -Wextra -mmacosx-version-min=26.0 -o acsample2 acsample2.c && codesign -s - -f acsample2`
