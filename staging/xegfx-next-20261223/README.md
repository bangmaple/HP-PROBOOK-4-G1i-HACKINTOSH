# XeGfx 0.0.63: Linux i915 fixes + the Balancer/DCC switch

Staged 2026-12-23. **Never installed or loaded.** Goes on top of the running 0.0.61.
**This kit replaces `features2-20261223/xegfx-slpc-fw` (0.0.62).** Install only this one; it contains that patch, reviewed and corrected.

Expect better stability in rare cases, not more speed. The only change that might affect speed is the switch, and it is off by default.

| | sha256 |
|---|---|
| Replaces 0.0.61 | `901718fd57c9d3db3f481884a16a4afb52223b8b382b62b97af268c2c41ec2b5` |
| New 0.0.63 | `f078af9ea58f720d55d657745740fe2f5d77c27635c519e673e1fb1d7ce7d890` |

## What changed

| Patch | Linux commit | Problem in 0.0.61 |
|---|---|---|
| 1 | 4fe2bd195435 | A program that submits an invalid batch buffer makes the cleanup walk uninitialised memory: possible panic |
| 1 | 31643dc89818 | Timeline fences: an old error could be applied to the next fence |
| 2 | fafc6928a062 | Pages leaked when an allocation fails part-way (low memory) |
| 3 | d2da6696e0c4 | "Is this buffer busy" could loop forever while the buffer is being destroyed |
| 4 | 4cd3c5bdf167 | Use after free when one thread submits while another closes the same buffer |
| 5 | 936b73feab5c | Waitboost counter goes below zero |
| 6 | a36b5f39809d | An unexpected GuC "context deregistered" message was still processed |
| 7, 8 | 4f7fad42aa1a | Balancer and DCC always forced off; now switchable |

All of these come from reading the source. None of these failures has been tied to a crash or hang seen on this machine.

- **Patch 5** does apply to this machine: the minimum clock equals the boost clock (both 2250 MHz), so every boosted request subtracts without adding. That has no effect while the minimum stays at 2250. If you lower it, boosting stays broken in 0.0.61.
- **Two patches differ from Linux on purpose.** Patch 4 uses `call_rcu` with its own callback, because `kfree_rcu` in this port would free the memory with the wrong allocator. Patch 5 skips the "restore minimum" request when minimum and boost clock are equal; otherwise the fix would add a firmware request after boosted work.

## Corrections to 0.0.62 (patch 8)

The 0.0.62 patch was sound: right parameters, right "unset" request, choice repeated at every GuC start. Changed:

- The GuC ready check now runs after waking the device. Runtime suspend turns the GuC channel off, so a write at that moment would have failed.
- The choice is stored before it is sent. Before, a GuC restart in between used the old choice, and a failed state query after a successful change left the switch showing the wrong value. If a write returns an error, the new choice is still stored and is used at the next GuC start.
- Refused on GPUs older than graphics 12.70, as in Linux.
- `debug.xegfx_slpc_state` also shows the waitboost counter (`waiters`).

Kept from 0.0.62: default off, and render GT only. Linux also changes the video GT.

## Not ported

- **Execbuffer relocation fixes** (03c19e449ac6, 14b482c98dfe, 3a609ff2f126, ebe162db6558, 236c9d89ca54): we lack them, but the driver rejects relocations on this GPU, so that code never runs.
- **5346b1cec6af**: only for GPUs without firmware clock control (SLPC). **5ba54393dcd7**: only avoids a debug assertion that is not compiled in.
- **Already present**: ff868667a4f9, e49477f7f785, 9e304a186308.

## Tested / not tested

- Tested: the unmodified source rebuilds to the running 0.0.61 hash; two 0.0.63 builds are identical; 425 files compiled, 0 failed; the 466 undefined symbols are the same as in 0.0.61; link, KPI and symbol-shadow checks against the kernel collection pass; `kmutil` reports dependencies OK.
- Not tested: loading, sleep/wake, any of the fixes at run time, and whether the GuC accepts the switch while running. XeGfx has no unit tests.
- Main risk: patches 3 and 4 change when memory is freed, on a path used all the time. A mistake there would show as a panic or as memory growing steadily.

## Install (then reboot; no other kext in the same boot)

    cd ~/hackintosh/usb/xegfx-next-20261223 && shasum -a 256 -c SHA256SUMS
    sudo bash install.sh install

It stops unless the installed XeGfx is 0.0.61 (901718fd). Only the Aux KC is rebuilt; the BootKC is not touched.

## Check after the reboot

    sysctl debug.xegfx_build debug.xegfx_fast debug.xegfx_slpc_fw debug.xegfx_slpc_state debug.xegfx_gt

Expected: build starts with `0.0.63`, `xegfx_fast: 7`, `xegfx_slpc_fw: 0`, `waiters` 0 or a small positive number, never negative.
Then use the machine normally for a day, including one sleep/wake, before trying the switch.

## Try the switch

    sudo bash tools/ab-test.sh      # about 3.5 minutes, while you run a game or video yourself

- Each step prints the GuC state and the mean GPU clock. If `balancer` and `dcc` never change between 0 and 1, the switch has no visible effect at run time; the firmware may only turn them on when power limited.
- Watch the frame rate too: a higher GPU clock with a lower frame rate means the CPU lost the power.
- On: `sudo sysctl debug.xegfx_slpc_fw=1`. Off: `=0`. Kept across sleep, back to 0 after a reboot.

## Rollback (then reboot)

    cd ~/hackintosh/usb/xegfx-next-20261223 && sudo bash install.sh rollback

This restores XeGfx 0.0.61 and the Aux KC saved in `/var/db/hp-xegfx-next-20261223`. If the desktop does not come up, start in safe mode and run the same command. The switch only covers patches 7 and 8; the other fixes can only be undone by rolling back.

## Rebuild

Source: `~/hackintosh/src/xegfx-next-20261223` (`scripts/apply.sh` applies the patches to the 0.0.61 tree, `scripts/build63.sh` builds twice and checks, `scripts/mkkit.sh` makes this kit). Licence: as XeGfx and i915 (MIT).
