# XeGfx 0.0.61 xegfx-fast-20261223

XeGfx 0.0.59 plus three changes that cut CPU time in the GPU submit path. Only XeGfx.kext changes.
**It has been built and checked, but it has never run on the machine. No gain has been measured yet.**

| File | sha256 |
|---|---|
| kext/XeGfx.kext/Contents/MacOS/XeGfx | 901718fd57c9d3db3f481884a16a4afb52223b8b382b62b97af268c2c41ec2b5 |
| kext/XeGfx.kext/Contents/Info.plist | db4bfd768de67440ac47094f9c7e4bfa19e9bdf9de44d7cd58e5c65d04f2ff71 |
| replaces: XeGfx 0.0.59 binary | 8d8983280d8275b4b72c1575cee0db6015b308325b3d2bf4f14f312c1381d9e3 |

Two builds in separate folders gave the same 0.0.61 hash. The unmodified source rebuilt to the installed 0.0.59 hash first.

## What was wrong, and what changed

Each change has its own patch and its own bit in `debug.xegfx_fast` (default 7 = all on).

### Bit 1: start waking the GPU earlier (patch1)
- Cause, proven: after about 10 ms idle the GPU is asleep, and the submit call waits for it to wake with interrupts off.
  Submit took 11 us with the GPU awake and 622-660 us after 10-20 ms idle (tools/eblat).
- Evidence for the fix: starting the wake 600 us earlier from user space cut submit from 653/1078 us to 73/307 us, and
  completion from 1041/1251 us to 514/513 us (two runs, tools/fwlat).
- Change: the wake request is sent at the start of the execbuffer call, and the wait happens with interrupts on.
- Not proven: that the hardware acknowledges the separate request bit used here (FORCEWAKE_USER). If it doesn't answer
  within 3 ms, that submit carries on as 0.0.59 did. After 8 misses in a row the kext logs "early GT wake: no ack" and
  switches this part off until reboot.
- Trade-off: the GPU is awake slightly longer per submit. Estimate: up to 6 % more awake time in light use.

### Bit 2: page lookup without the global lock (patch2)
- Cause, from the source: every page-to-address lookup took one global lock and walked a tree, several times per 4 KB page.
  The cost of this step alone was not measured.
- Change: a direct table is read first. The old tree stays as the reference and the fallback.

### Bit 4: no zero-then-flush for reused pages (patch3)
- Cause, from the source: reused pages were cleared through the CPU cache and then flushed out of it again.
  In a user-space test that costs 290-313 ns per page, against 59-62 ns when written straight to memory.
- Change: reused pages are written straight to memory, and only pages that need it are flushed.
- Risk to watch: if a needed flush were missed, you would see garbage blocks in new windows or images.

## Changed since the first version of this kit

The first version (0.0.60, never installed) switched the early wake off after a single missing answer. Linux documents
that a single answer can get lost, so 0.0.61 waits for 8 misses in a row. Nothing else in the code changed.

## Checked against Linux master 36a892d0dc65 (2026-12-22)

- i915 still wakes the GT for the submit doorbell ("WA to wake GT while triggering H2G", i915/intel_uncore.c). No early
  wake like bit 1 was found in i915 or xe, so that part is our own design.
- Using another free request bit is a documented workaround for lost answers (commit 7130630323c5). That commit uses a
  different bit from ours.
- Linux also writes aligned data straight to memory without a later flush (arch/x86/lib/usercopy_64.c), as bit 4 does.
- Not in this kit: Linux leaves two GPU power strategies, Balancer and DCC, to the firmware on this GPU generation since
  commit 4f7fad42aa1a. Our driver still turns them off. That is a separate change to test later.

## Install

    cd /Users/bangmaple/hackintosh/usb/xegfx-fast-20261223
    sudo bash install-fast.sh install

Then reboot. The script stops without changing anything unless XeGfx 0.0.59, XeGfxDisplay 0.7.13, XeGfxAccel 0.1.31 and
VoodooHDA 3.7.5d6 are installed. Don't install another kext in the same boot.

## Check after the reboot

    shasum -a 256 /Library/Extensions/XeGfx.kext/Contents/MacOS/XeGfx     # 901718fd...
    sysctl -n debug.xegfx_build                                          # starts with 0.0.61 gpu-audit-20261223
    sysctl -n debug.xegfx_fast_stats                                     # "early" rises; "no ack" stays at or near 0

1. Use the desktop, Chrome and a video for a while. Look for garbage blocks, stale tiles or freezes.
2. Measure: `sudo bash tools/ab-test.sh fast`. It switches the changes off and on and prints submit times and counters.
   Compare the `gt_wake`, `req_add` and `v:pin` lines between `debug.xegfx_fast=0` and `7`. The GPU load is near zero.
3. Sleep and wake once, then check that PC10 is still at 99 %.

Optional: `sudo bash tools/ab-test.sh floor` tries GPU minimum clocks of 2250, 1800, 1200 and 800 MHz and prints the clock
next to the current-limit register. The screen may flicker when the minimum changes. The old value is restored at the end.

## Turn off or roll back

Turn a change off without a reboot (lasts until the next boot): `sudo sysctl debug.xegfx_fast=0`, or 3 to disable only bit 4.

    sudo bash install-fast.sh rollback

Then reboot. This restores XeGfx 0.0.59 and the whole Aux KC saved before the install, so roll back any kext you
installed after this one first. If the desktop doesn't come up, boot in safe mode and run the rollback from Terminal.

## Rebuild

`scripts/apply.sh`, then `fullbuild.sh <tree>` in /Users/bangmaple/hackintosh/src/gpu-audit-20261223.
Patches against 0.0.59: src-patch/patch0.diff (version, switch, counters), then patch1, patch2 and patch3.
