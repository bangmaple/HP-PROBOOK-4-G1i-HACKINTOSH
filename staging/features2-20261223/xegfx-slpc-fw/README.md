# XeGfx 0.0.62: live switch for the GuC power strategies (Balancer and DCC)

Not installed. Default is off, so after the reboot the driver behaves like 0.0.61 until you set the switch.

## Why

The GPU asks for 2250 MHz but often runs lower because it reaches the package's peak-current limit (logged in `debug.hphwp.edp`, seen again 2026-12-23). Asking for a higher clock cannot help.
Our i915 port turns off two GuC strategies, Balancer and DCC. Linux stopped doing that for this GPU generation (graphics 12.70 and newer) in commit 4f7fad42aa1a (Linux 6.15): the firmware only uses them when the system is power limited, and Intel's author expected "a bit more of GT frequency". That commit has no benchmark.

## What changed on top of 0.0.61

- `debug.xegfx_slpc_fw`: 0 = both forced off (default, as today), 1 = the GuC decides, as Linux does. Takes effect at once and is kept across sleep, not across a reboot. Render GT only; the video GT is unchanged.
- `debug.xegfx_slpc_state`: asks the GuC what is active.
- No clock, voltage, current or thermal limit is changed.

## Proven / not proven

- Proven: the unmodified source rebuilds to the hash of the running 0.0.61 (901718fd); two clean 0.0.62 builds are identical; undefined symbols are the same as 0.0.61; dependencies resolve.
- Not proven: it has never been loaded, and no gain has been measured on this machine. If act MHz and frame rate do not improve, leave it at 0.

## Install (then reboot)

    cd ~/hackintosh/usb/features2-20261223/xegfx-slpc-fw && shasum -a 256 -c SHA256SUMS
    sudo bash install.sh install

The script stops if the installed XeGfx is not 0.0.61 (901718fd). If another XeGfx kit is installed first, merge `src-patch/slpc-fw.diff` into it instead.

## Check

    sysctl debug.xegfx_build debug.xegfx_slpc_fw debug.xegfx_slpc_state
    sudo bash tools/ab-test.sh       # about 3.5 minutes, while you run a game or video yourself

Each step prints the mean GPU clock. Watch the frame rate too: a higher GPU clock with a lower frame rate means the CPU lost the power instead.
Turn on until the next reboot: `sudo sysctl debug.xegfx_slpc_fw=1`. Turn off: `=0`.

## Rollback (then reboot)

    sudo bash install.sh rollback    # XeGfx 0.0.61 and the Aux KC saved in /var/db/hp-features2-20261223

Source: `~/hackintosh/src/features2-20261223` (patch: `scripts/apply.py`, build: `fullbuild.sh`). Licence: as XeGfx and i915 (MIT).
