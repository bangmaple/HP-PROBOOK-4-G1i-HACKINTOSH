# XeGfx 0.0.64: RCU waits no longer run with interrupts off

Staged 2026-12-23. **Never installed or loaded.** This is 0.0.63 plus one change.
**Use this kit instead of `xegfx-next-20261223` (0.0.63).** It contains everything in 0.0.63, including the `debug.xegfx_slpc_fw` switch (default 0). It installs over the running 0.0.61 or over 0.0.63.

| | sha256 |
|---|---|
| Replaces 0.0.61 | `901718fd57c9d3db3f481884a16a4afb52223b8b382b62b97af268c2c41ec2b5` |
| or 0.0.63 | `f078af9ea58f720d55d657745740fe2f5d77c27635c519e673e1fb1d7ce7d890` |
| New 0.0.64 | `5048680309d0ede2f696a11b8fde30d2697bd18532882f64d12a00728f7f318b` |

## What was wrong

Before the driver frees some objects, it waits until no CPU can still be reading them (an RCU grace period). `linux_synchronize_rcu` did that wait while holding the thread lock. In our shim that is one global spin lock, taken with interrupts masked. So for the whole wait that CPU took no interrupts, and any other thread that needed the lock spun with interrupts masked too.

FreeBSD does this to move the waiting thread to the reader's CPU. Our shim cannot move threads, so the lock gave us nothing.

0.0.63 makes this matter more: it frees every VMA through the same mechanism (its patch 4). That is the reason to skip 0.0.63.

## What changed

- `gpu/xkpi/src/lkpi/linux_rcu.c` replaces the FreeBSD file. It waits without the lock, with interrupts left as the caller had them.
- The callback that needed the lock, and the fields only it used, are gone. Two compile-time checks had typos; fixed, no effect on this build.
- `call_rcu`, `rcu_barrier`, the free task and the SRCU wrappers are unchanged.

## Review result

- **Proven:** the disassembly of 0.0.61 shows the thread lock taken before the wait and released after it. In 0.0.64 the lock is gone. Exactly one `linux_rcu` object is linked.
- **From reading the code:** readers run with preemption off, so a reader cannot be preempted, moved or put to sleep, and its CPU cannot go idle into S0ix while it reads. The wait therefore ends. Every caller I found is allowed to sleep, and none holds a spin lock or is itself a reader.
- **Not proven:** that this has caused a panic or stutter on this machine. The "9708 us down to 3-8 us" figure is from the blackrion project, not measured here.

## Tested / not tested

- Tested: two clean builds are identical; 425 files compiled, 0 failed; undefined symbols same as 0.0.61; link, KPI and symbol-shadow checks pass; `kmutil` reports dependencies OK.
- Tested: the wait algorithm in a user-space program, 4 of 4 (`test/run.sh` in the source folder). It does not cover interrupts or the kernel.
- Tested: `install.sh` in a sandbox with stub `kmutil`, 18 of 18, covering install, rollback and refusals. It has not run on the real system.
- Not tested: loading, sleep/wake, GPU reset, and everything listed as untested in the 0.0.63 README.

## Install (then reboot; no other kext in the same boot)

    cd ~/hackintosh/usb/xegfx-next2-20261223 && shasum -a 256 -c SHA256SUMS
    sudo bash install.sh install

It stops unless the installed XeGfx is 0.0.61 or 0.0.63 and the live Aux KC holds that same version. Only the Aux KC is rebuilt; the BootKC is not touched.

## Check after the reboot

    sysctl debug.xegfx_build debug.xegfx_fast debug.xegfx_slpc_fw debug.xegfx_slpc_state debug.xegfx_gt

Expected: build starts with `0.0.64`, `xegfx_fast: 7`, `xegfx_slpc_fw: 0`, `waiters` never negative.
Use exact names only. Never run `sysctl -a` or `sysctl debug`: they read `debug.arlhwp`, which has panicked this machine.
Then use the machine normally for a day, including one sleep/wake. Watch for panics, GPU hangs and memory that keeps growing.
After that you can try the Balancer/DCC switch: `sudo bash tools/ab-test.sh` (about 3.5 minutes, makes no load itself).

## Rollback (then reboot)

    cd ~/hackintosh/usb/xegfx-next2-20261223 && sudo bash install.sh rollback

This restores the version you had before (0.0.61 or 0.0.63) and its Aux KC from `/var/db/hp-xegfx-next2-20261223`. If the desktop does not come up, start in safe mode and run the same command. There is no runtime switch for the RCU change.

## Source and licence

Source: `~/hackintosh/src/xegfx-next2-20261223` (`scripts/build64.sh` builds twice and checks). `src-patch/1` is the patch as received, `src-patch/2` the full difference from 0.0.63. `linux_rcu.c` is FreeBSD code (BSD-2-Clause); the idea to drop the lock came from blackrion matebook14-tahoe 0a6a829.
