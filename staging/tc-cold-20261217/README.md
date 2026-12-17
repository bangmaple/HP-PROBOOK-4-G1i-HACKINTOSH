# tc-cold-20261217: Type-C (TCSS) port state at S0ix sleep

Nothing is installed. This folder holds builds only.

## Why

Sleep analysis shows that the IOE TMU PLL never turns off in S0ix, even though TCSS D3cold is acknowledged.

The hypothesis comes from i915. On display version 14 (MTL/ARL), each Type-C port has `XELPDP_PORT_BUF_CTL1` with these bits:

| Bit | Name |
|---|---|
| 5 | `TCSS_POWER_REQUEST` |
| 4 | `TCSS_POWER_STATE` |
| 6 | `TC_PHY_OWNERSHIP` |

i915 sets the request in `xelpdp_tc_phy_connect()` and clears it in `tc_phy_disconnect()`. A port left with the request set would keep the IOE powered. That can happen when a port stays in DP-alt or legacy mode, or when a disconnect never ran, for example a `disconnect_phy_work` that was still pending.

This is unproven. This build exists to prove or disprove it on the first sleep.

## Patch 54: `xg_i915_pm.c` only

The base is the installed core6 (7b0a6965, all boot-logo/fastboot fixes included).

* **Log, read-only, on by default.** `xegfxtclog=0` turns it off. The core takes a snapshot twice per sleep:
  * just before `suspend_late`, after i915's own suspend, which runs `intel_tc_port_suspend` for every encoder; the device is still in D0 here;
  * right after `resume_early`.

  For TC1 to TC4, the snapshot records the raw `PORT_BUF_CTL1` with its req/st/own bits, i915's mode (`L` legacy, `D` DP-alt, `T` TBT-alt, `-` disconnected), `+ref` if i915 holds a link reference or the port lock, and the `POWER_DOMAIN_TC_COLD_OFF` use count.

  It goes to the kernel log only, as `XEGFX: pm: tc suspend cold_off N TC1 - 0x........ (req R st S own O) ... | released 0x. total N`. The 256-byte `XeGfxPM` property is left unchanged.
* **Opt-in fix: `xegfxtcrel=1`.** Before `suspend_late`, the core clears `TCSS_POWER_REQUEST` on every TC port that has the request set, provided the port is not held (no link reference, not locked) and is not in legacy or DP-alt mode. This is what `tc_phy_disconnect` would leave behind. Right after `resume_early`, before i915's resume touches the ports, it sets the bit again on exactly those ports. If `suspend_late` fails, the bit is restored at once.
* About the tc_cold wakeref: it is private to `intel_tc.c` (`struct intel_tc_port`). i915 releases it with the link and lock references, which are what `intel_tc_port_ref_held()` reports, so `+ref` covers it. Nothing in `intel_tc.c` is changed.

## Build (reproducible)

`bash build-core7.sh` (or `--gate`):

* Copies the x6b-core tree and applies patches 44, 45, 46 and 49 to 53 from `../boot-logo-20261217/patches`. The gate must rebuild **7b0a6965**; it does.
* Then applies 54 and builds twice.

| Item | sha256 | Notes |
|---|---|---|
| `core7/XeGfx.kext` | `fd237f578c3edf01ceccc639417d4c61b60b9c013eb80a8474b465c2506ee841` | Built twice, identical. Imports identical to 7b0a6965; `kmutil libraries --undef-symbols` resolves everything. |

Tree: `~/hackintosh/src/tc-cold/tree`; pre-edit copy in `~/hackintosh/src/tc-cold/pre`. Hashes are in `SHA256SUMS`.

## Install: you, one change per boot, OCXE

1. `sudo bash install-tc-cold.sh core`, then reboot to OCXE. Do one lid sleep of 10 minutes or more on battery.
2. Run `bash install-tc-cold.sh status` and look at the `tc suspend` line:
   * every port `req 0 st 0`: the hypothesis is wrong, and the TMU PLL is held by something else (IOM/TBT firmware, or the USB4/xHCI side);
   * a port with `req 1` and no `+ref`: run `bash install-tc-cold.sh tcrel on`, reboot, repeat the sleep test and check whether the TMU PLL / PC10 blocker clears;
   * `req 1` with `+ref` or mode `D`/`L`: i915 really uses the port. Release must not touch it; report the line.
3. The `tcrel` boot-arg edit goes from 893 to 906 bytes; ocvalidate is clean. Tested on a scratch copy of the config: on/off gives a byte-identical file.

## Rollback

* `bash install-tc-cold.sh tcrel off`.
* `sudo bash install-tc-cold.sh core-back` puts core6 7b0a6965 back from `/var/db/hp-tc-cold/` or `../boot-logo-20261217/core-fastboot6`.
* `xegfxtclog=0` silences the log.

## Risks and what is not proven

* That a TCSS power request causes the TMU PLL to stay on is a hypothesis.
* Clearing the request without i915's full disconnect sequence leaves `TC_PHY_OWNERSHIP` as it was. Waiting for `TCSS_POWER_STATE` to drop is not done either. On resume, the request is set again before i915 runs. Hotplug while asleep is not handled specially: i915's resume sanitize re-reads the ports.
* Register reads happen in D0 only, before `suspend_late` and after `resume_early`. That matches i915's own access points.
* The installer refuses if the installed core is not core6 or core7, for example if another agent's change landed. In that case rebase patch 54 onto it; it touches only `xg_i915_pm.c`.
