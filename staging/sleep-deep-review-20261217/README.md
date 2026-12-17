# sleep-deep-review-20261217: second look at "the remaining S0ix blockers are below macOS"

Nothing here is installed. OCXE only, one change per boot, one 30-min battery lid test per change
(`zsh ~/hackintosh/usb/sleep-pc10-20261217/sleep-test.sh before|after <step>`).
Machine state reviewed: XeGfx core7 fd237f57, S0ixStandby 36c30a9c (a69c53c7 + 09), SSDT-DEEPIDLE + SSDT-TCSSD3,
RTL hp2 + `-rtlsleepl12`, best drain ~6.5 %/h, PC6/PC10 0, S0i2.x 0 ms.

## Verdict

The earlier conclusion does not hold. Two things are wrong with it:

1. **The evidence it rests on is a C0 snapshot.** The "required-and-unmet at the halt" lists come from
   `Key status at halt` / `SoC|IOE raw at halt`. S0ixArl.cpp samples them from the **live** LPM status registers in
   `IOPlatformQuiesceAction`, i.e. on a running CPU, before the halt (S0ixArl.cpp header, `arlCapture(..., latched=false)`).
   At that instant `CPU_C10_REQ` must read 0, and the PLL-off bits (fabric, TMU, BCLK, D2D, ...) are bits the PMC only
   sets *during* the S0i2 entry flow, which starts after CPU C10. So "CPU_C10 NO + TMU_PLL_OFF NO" is what any
   system looks like in C0. It does not prove an IOE or TMU fault. Only the IP gate/D3/LTR bits mean something there.
2. **A macOS-side cause of "no package C10" was missed: XeGfx disables GT RC6 at every sleep (proven, source + binary).**

What is still true (hard evidence): package PC6 and PC10 are 0. LLC flushed is 97 %, PC2 is 11.5 %. S0i2.x is 0 ms.
The PMC's C10-triggered latch has **never fired under macOS**: `Blockers latched (last C10 entry)` is byte-identical in
all five reports 12-17 04:15..11:03. It holds pre-OS values (`TBT_PLL_OFF`, `SATA_PG`, `GBE_PG` unmet, which are met
at runtime). So the compute die never requests package C10. Fix that first. The IOE bits can only be judged after it.

## Ranked findings

### 1. XeGfx turns off GT RC6 + power gating for every macOS sleep (PROVEN cause candidate; fix staged, patch 55)

* drm-kmod `drivers/gpu/drm/i915/gt/intel_gt_pm.c:384` (`~/src/xe-src/drm-kmod`, the tree XeGfx compiles):
  ```c
  #ifdef __linux__
  	if (pm_suspend_target() == PM_SUSPEND_TO_IDLE)
  		return;
  #endif
  	with_intel_runtime_pm(gt->uncore->rpm, wakeref) {
  		intel_rps_disable(&gt->rps);
  		intel_rc6_disable(&gt->rc6);
  		intel_llc_disable(&gt->llc);
  	}
  	gt_sanitize(gt, false);
  ```
  On Linux, s2idle returns early: "S0 (s2idle) is effectively runtime-suspend ... keep powermanagement enabled".
  On XNU the `#ifdef` removes that return. `intel_rc6_disable` -> `__intel_rc6_disable` writes `GEN9_PG_ENABLE = 0`,
  `GEN6_RC_CONTROL = 0`, `GEN6_RC_STATE = 0` and takes RC6 back from GuC.
* The installed binary does exactly this. `otool -tV -p _intel_gt_suspend_late` on fd237f57: after `_intel_uc_suspend`,
  it calls `_intel_rps_disable`, `_intel_rc6_disable` and `_intel_llc_disable` with no s2idle branch.
  `xg_i915_pm.c` runs this `suspend_late` at every Deep Idle sleep, for both GTs (render GT0 on the GT tile, media GT1 on
  the SoC tile).
* Effect: render and media GT stay in RC0, not power-gated, for the whole sleep. PCI D3hot does not power-gate the GT.
  A GT outside RC6 keeps the package out of C6 and deeper, which fits PC6 = PC10 = 0 with all cores in CC6/CC7 98 %.
* Why the earlier review missed it: it cleared the GT on `PKG_GT_C0_ANY 0.1 %`. That counter is "GT executing", not
  "GT outside RC6". An idle GT with RC6 disabled is clock-gated, so it reads ~0 % there and still blocks the package.
* Unproven: (a) that RC6 is actually on while awake. GuC SLPC is active (`debug.xegfx_gt: slpc 1`), but no RC6 readout
  exists yet. Patch 55 logs it. (b) That it is the only holder.

**Patch 55** (`patches/55-xegfx-core-s2idle-rc6.patch`, on installed core7 fd237f57):
* New overlay `gpu/xkpi/src/i915/intel_gt_pm.c`: drm-kmod's file, includes made `gt/`-relative, listed in
  `exclude.txt` like the other overlays. In the `#else` of that `#ifdef`, `if (xg_gt_s2idle) return;`.
* `xg_i915_pm.c` sets `xg_gt_s2idle` only around its own system `suspend_late`, and only with boot-arg
  **`xegfxs2idlerc6=1`**. Driver unload and shutdown (`__intel_gt_disable`) are unchanged. Without the flag, behaviour
  is identical to core7.
* Always on, read-only: per GT, RC6 supported/enabled and RC6 residency just before `suspend_late`, then the delta right
  after `resume_early`, in the kernel log:
  `XEGFX: pm: rc6 suspend gt0 supported 1 enabled 1 residency N ms keep K` /
  `XEGFX: pm: rc6 resume gt0 enabled E +X ms in Y ms of sleep`.
  The counter is 32-bit, so read the delta only for sleeps under ~60 min.
* Resume: the same path Linux takes after every s2idle (`intel_gt_resume`: `gt_sanitize`, `intel_rc6_sanitize`, re-enable).
* Build: `bash build-core8.sh`. The gate copies x6b-core and applies 44, 45, 46, 49-53 and 54. It rebuilt
  **fd237f57** (= installed). Patch 55 then built twice:
  **5a2e48a931a91036d8015c38cdb929349e3fca251e6bd653907cca49cd074d80** both times. `nm -u` is identical to fd237f57,
  `_intel_gt_suspend_late` sits at the same address, and the only change in it is the `xg_gt_s2idle` test.
  Tree: `~/hackintosh/src/sleep-deep-review/tree`.

### 2. LPS0 _DSM: already called correctly; the HP firmware does nothing for TCSS/TMU there (checked, not a lever)

* S0ixStandby probes the masks: Intel `0x7f` (fn 0-6), Microsoft `0x181` (fn 0, 7, 8), AMD 0. It runs Intel 3, Intel 5
  and MS 7 at the sleep action, then MS 8, Intel 6 and Intel 4 at the wake action. `Last DSM entry/exit: True`.
  Revision 0 is fine: HP's `_DSM` ignores Arg1. The one ordering difference from Linux (Linux runs MS 7 before Intel 5)
  does not matter here: MS 7 is a no-op on this machine (below).
* Firmware bodies (`acpi-dump/dsl/dsdt.dsl:57282`):
  * Intel 3/4 (display off/on): `\_SB.PC00.IMNG` (IOM DPHD clear, IGFG) and `MSNT(1/0)` -> `EC0.ECNT`, which sets
    EC `SLPT = 6 / 0` and `ECUP`. Skipped entirely if `\MSND` (MS-SSDT NVS bit) is set.
  * Intel 5: `GUAM(1)` (resiliency: power limits, audio PUAM) and `MSNT(3)`. ECNT has no case 3, so the EC gets no
    write. **`DPOF = 1` happens only if `TDM0`/`TDM1` `_STA == 0xF` and `SCME == 0`.** `TDM0/1._STA` = NVS `DME0/DME1`.
    The TBT DMA functions are not in IOACPIPlane or PCI here (only `TXHC@d0000`), so DPOF stays 0. That matches
    `TCSQ ... DPOF 0`. `GPRV(3,0)` sets PS_ON (CEC, if PSON).
  * Intel 6: reverse. MS 7/8: `NRTS` only if `PFLV == 2` (desktop flavour), so a no-op on this laptop.
* So no LPS0 function powers down TBT/USB4/TMU on this HP. Nothing to add.

### 3. TCSS/TBT ACPI: nothing left to call (checked)

* TcssSsdt (ssdt18): `TBON/TBOF`, `PowerResource TBT0/TBT1` exist only `If (ITRT)` and act on TDM0/TDM1/TRP0-3,
  which are absent (`DME0/1`, `TRE0-3` off; TBT disabled by BIOS). `TBT_PLL_OFF` is met, consistent with that.
* TXHC `_PR0/_PR3 = D3C` -> `TCOF` sets IOM `TD3C`. That already runs (S0ixStandby 07/08, `TCSQ 0x3f`, TACK 1).
* No firmware method is left for an SSDT or S0ixStandby to call for the TMU. Per the verdict above, `TMU_PLL_OFF NO`
  at the quiesce snapshot is not evidence of a TMU fault anyway.

### 4. CPU side (read-only, from existing readouts)

* MSR 0xE2 = `0x74008008`: limit PC10, CFG lock, bits 26 (C1 auto-demotion), 28 (C1 undemotion), **29 (package
  C-state demotion) and 30 (package undemotion) set**. S0ixStandby's text "pkg demotion off/undemote on" decodes bits
  27/28: a label bug, cosmetic only. Package demotion is the BIOS default under Windows too. It acts on short predicted
  idles and is not what holds a 30-min halt.
* MWAIT 0x60 on every CPU in the halt (earlier kernel disassembly) still stands.
* The rest is consistent with finding 1: cores deep, LLC flushed, package never past PC2.

### 5. Lower-ranked leads (not built)

* **ACPI PM timer.** coreboot MTL (commit 82226f6e) sets `ACPI_TIM_DIS` (IOE PMC `0x18FC` bit 1, `0xfe4018fc`), because
  "disabling ACPI PM timer is necessary for XTAL OSC shutdown". The HP FADT exposes the PM timer at I/O 0x1808, so it
  is likely running. XTAL is required only for S0i2.2. Check it once S0i2.0 > 0: S0ixStandby could read `0xfe4018fc` in
  the IOE page it already maps.
* PEP constraints (Intel fn 1): `DEVY` paths are filled at runtime by `UPDV` from NVS, so they can't be read statically.
  Not compared.

## Keyboard light at "Sleep" (user request): patch 10 + SSDT-KBDLT

Firmware facts:
* The only firmware path tied to sleep: Intel `_DSM` fn 3 -> `MSNT(1)` -> `EC0.ECNT(1)`: EC `SLPT = 6`, `ECUP = 0`.
  This is the EC's "display off / modern standby" state. On Windows it arrives when the screen goes off.
  S0ixStandby sent it only at `IOPlatformSleepAction`, after every driver had slept.
* No HP WMI command touches the keyboard light (`HVWP` cases: no keyboard/backlit command). No ACPI method writes it.
  EC RAM 0x28 is declared as `EC0.KBBL` (8 bit), but no ACPI method references it. The name suggests "keyboard
  backlight", but this is **unproven**.
* `MSNT` does nothing when `\MSND` is set. Its value is unknown; the probe below reads it. If MSND = 1, the EC never got
  the display-off state on macOS at all.

Staged (one per boot):
* `ssdt/SSDT-KBDLT.aml` (a593c699): Darwin-only `PEPD.KBLQ` (read MSND, ECRG, KBBL, SLPT, ECUP) and `PEPD.KBLS(n)`
  (write KBBL, return old). Both run under ECMX and are refused when the EC region is down. Returns 0xFFFFFFFF unless
  `_OSI("Darwin")`. Loads offline with the DSDT + MS-SSDT (acpiexec).
* S0ixStandby **patch 10** (`patches/10-s0ixstandby-kbd-dispoff.patch`, new `S0ixKbd.cpp`) on 36c30a9c ->
  **ba1319f9dc6a2fe16a5769c1434032426cd3cd00c594143e82b9d563287ec04f**. Built from a fresh copy + 09 + 10 twice, plus
  the working tree: same sha. 36c30a9c is reproduced from the base first. New import:
  `registerPrioritySleepWakeInterest` only. All opt-in:
  * `-s0ixkbdprobe`: read-only. ioreg `Keyboard light` and `Keyboard light last sleep` (KBLQ at setup, after
    display-off, at wake, now).
  * `-s0ixdispoffearly`: the display-off _DSMs run at `kIOMessageSystemWillSleep` (when Sleep is clicked, before drivers
    sleep, as Windows does) instead of at the sleep action. Display-on stays where it was: wake action, after the exit
    _DSM, same order. A sleep that never reaches the wake action (cancelled, not Deep Idle) gets display-on at
    `WillNotSleep`/`HasPoweredOn`.
  * `s0ixkbbl=N`: `KBBL = N` at the same moment, the saved value written back right after display-on. Use it **only if**
    the probe shows KBBL follows the Fn backlight key.
* Internal panel backlight at the Sleep click: owned by XeGfx (`XeGfxIntelKMSFramebuffer driver is slow (SetState to 1)
  (1162 ms)` in every sleep's acks). Handed off to XeGfx, not changed here.

## Install steps (you; one change per boot; OCXE; run from this folder)

| Step | Command | Check after a 30-min battery lid sleep (`sleep-test.sh after <step>` within 10 min) |
|---|---|---|
| R1 | `sudo bash install-rc6.sh core` (core8, flag off) | Same sleep as now. `bash install-rc6.sh status` shows `rc6 suspend gt0/gt1 supported .. enabled ..` and `rc6 resume ... +X ms`. Expect +~0 ms today. `enabled 0` at suspend = RC6 is off even awake (report it) |
| R2 | `bash install-rc6.sh rc6 on` (`xegfxs2idlerc6=1`, 876 -> 893 bytes) | `rc6 resume gt0 +X ms` close to the sleep time. **PC6/PC10 > 0, `Blockers latched` changes** (C10 latch fired), S0i2.x > 0 possible. After wake: screen, video playback, a Metal app, `XeGfxPM ... wedged 0x0` |
| K1 | `bash install-s0ix10.sh s0ix`, then `bash install-s0ix10.sh ssdt` (both inert without flags) | Sleep as before. `status`: S0ixStandby ba1319f9, SSDT enabled |
| K2 | `bash install-s0ix10.sh add -s0ixkbdprobe` | Awake: `ioreg -r -c S0ixStandby -d1 \| grep "Keyboard light"`. Note MSND, then press the Fn backlight key a few times and re-read. Does KBBL change? After a sleep, `Keyboard light last sleep` should show SLPT 6 after display off |
| K3 | `bash install-s0ix10.sh add -s0ixdispoffearly` | Click Apple menu -> Sleep: does the keyboard light go off at once? |
| K4 | only if K3 doesn't and K2 showed KBBL tracking the light: `bash install-s0ix10.sh add s0ixkbbl=0` | Light off at the Sleep click, back to the previous level after wake |

R and K are independent; do R first (it is the drain lever). Boot-args with everything set: ~925 bytes (< 1000).

## Kill switches / rollback

* `bash install-rc6.sh rc6 off` (flag only); `sudo bash install-rc6.sh core-back` puts core7 fd237f57 back (from
  `/var/db/hp-s2idle-rc6/` or `../tc-cold-20261217/core7`). Only the Aux KC is rebuilt.
* `bash install-s0ix10.sh del <arg>`; `bash install-s0ix10.sh rollback` removes all three args and the SSDT entry/file
  and puts S0ixStandby 36c30a9c back. Tested on a scratch copy of the OCXE config: the config came back
  byte-identical, ocvalidate clean at every step, bad args refused, `add` refused before `s0ix`, `rc6 on` refused
  before core8.
* If a wake ever hangs on the GPU with R2: boot the OC profile (no xegfx flags), `bash install-rc6.sh rc6 off`.

## Proven vs speculative

* Proven: XeGfx disables RC6/PG/RPS at every sleep (source + installed binary). Halt status is a pre-halt C0 snapshot.
  The C10 latch never fired. LPS0 _DSM bodies do nothing for TCSS/TMU; DPOF is gated on absent TBT DMA. TBT is
  disabled. MSR 0xE2 label bug. KBBL is unreferenced by ACPI.
* Speculative: that RC6-off is the (only) package-C10 holder (R1/R2 decide). That the EC turns the keyboard light off
  on SLPT 6 (K3 decides). That KBBL is the keyboard light (K2 decides).

## Files

`patches/55-xegfx-core-s2idle-rc6.patch`, `build-core8.sh`, `core8/XeGfx.kext` (5a2e48a9), `install-rc6.sh`,
`undef-core8.txt`; `patches/10-s0ixstandby-kbd-dispoff.patch`, `s0ix-10/S0ixStandby.kext` (ba1319f9),
`ssdt/SSDT-KBDLT.{dsl,aml}`, `install-s0ix10.sh`; `SHA256SUMS`. Source copies: `~/hackintosh/src/sleep-deep-review/`
(`tree` = XeGfx core8, `s0ix-base` = 36c30a9c, `s0ix-p10`, `t10` = fresh + 09 + 10).

## Update 12-17: core9 replaces core8 (merge with sleep-blank)

The sleep-blank kit had staged its own "core8" (5394b283, backlight dark) on the same core7. Both are now in **core9 `3f5d9820f5b597a87c0157d21e7be9638eb668ed7030e5e8eee9575554274fb1`** = core7 fd237f57 + patch 55 (this kit's RC6, unchanged) + patch 56 (sleep-blank's backlight dark).

* **Build:** `~/hackintosh/usb/sleep-blank-20261217/build-core9.sh`. Gate 2 rebuilds this kit's core8 5a2e48a9 exactly, before 56 is added. core9 built twice with identical results, and its imports resolve.
* **Installer:** `install-rc6.sh core` now installs `core9/` (a copy of that build). It never installs core8 5a2e48a9 or 5394b283, and replaces either one if it finds it installed.
* **Unchanged:** `xegfxs2idlerc6=1` works as before. Patch 56 does nothing unless XeGfxDisplay 0.7.5 sends its new backlight-off request; the 0.7.4 display installed now never does.
* `core8/` is kept for the record only; no installer uses it.

## Update 12-17 ~12:3x: patch 10 boot panic, KBBL result, patch 10b (replaces 10)

**KBBL result (patch 10 probe, two sleeps).** After the display-off `_DSM`, KBBL reads `0x1e`, `ECUP 0`, `SLPT` reads
back 0. With the light on, it reads `0x5e`. Bit 6 is the keyboard light. So the firmware's own display-off
(`ECNT(1)`) already switches the light off. It just arrived late: at the sleep action, after all drivers. `MSND` is 0, so
MSNT runs. The KBBL write (`s0ixkbbl=N`) is not needed and is **removed** in 10b. The fix is only to send display-off
at the Sleep click.

**Panic.** The first OCXE boot with `-s0ixdispoffearly` (ba1319f9) hung at the Apple logo and panicked at uptime 33.0 s
(`Kernel-2026-12-17-120436.panic`):
* `mp_rv_action() entry: 15 of 16 responses` on cpu 1, then `mp_kdp_enter ... expected 16 acks but received 1`;
* 15 CPUs did not answer the IPI or the NMI.

The good 11:54 probe boot differed only in that `setupKbd()` (scan timer, ~31 s, the same pass that logs
`31.157 TCSS ... armed`) also called `registerPrioritySleepWakeInterest` from the work-loop timer action. No sleep had
happened, and the callback had nothing to undo (it only acts after a display-off), so it evaluated no ACPI. The exact
mechanism is **unproven**: the timing correlates with the registration at ~31 s, but nothing in the callback explains
CPUs that ignore NMIs. This machine has had NMI-ack panics before (12-16 spindump, nmi-panic-20261217).

**Patch 10b** (`patches/10b-s0ixstandby-dispoff-early-threadcall.patch`, on 36c30a9c, replaces 10) ->
**fa4c95ac05e505c0e07f5ffb853c98b138584db56d0fd070f49cb875443e3dec**. Fresh copy + 09 + 10b built twice, plus the
working tree: all the same sha. New imports vs 36c30a9c: `registerPrioritySleepWakeInterest`, `OSCompareAndSwap`,
`thread_call_cancel_wait/enter/free`.
* The interest is registered from a **thread call 90 s after setup**, never from a work-loop action.
* The callback does **no ACPI and takes no lock**:
  * `SystemWillSleep`: state 0 -> 1 and queue the thread call.
  * `WillNotSleep`/`HasPoweredOn`: queue an undo only if an early display-off really ran (state 3) and no wake action
    reset it.
  * Every other message is ignored.
* The display-off `_DSM`s and the KBLQ probe run in the thread call. The sleep action first runs
  `thread_call_cancel_wait`, so the `_DSM`s never run twice or in parallel. If the call was dropped, `dsmEntry` does
  the display-off as before. Display-on is unchanged (wake action, after the exit `_DSM`).
* Without `-s0ixdispoffearly`, no interest and no thread call exist. With only `-s0ixkbdprobe`, behaviour is the same
  as the good probe boot.
* SSDT-KBDLT is unchanged (KBLS is now unused).

Steps:
1. `bash install-s0ix10.sh s0ix` (accepts ba1319f9 or 36c30a9c -> fa4c95ac). Boot with `-s0ixkbdprobe` only, then
   check `Keyboard light`.
2. Next boot: `bash install-s0ix10.sh add -s0ixdispoffearly`. Stay logged in > 2 min (the registration happens at
   ~2 min uptime), then Apple menu -> Sleep: the keyboard light should go off at once. `Keyboard light last sleep`:
   `early display-off 1`.
3. If that boot panics around 90-120 s uptime, the registration itself is the trigger. Then: boot OC (HP),
   `bash install-s0ix10.sh del -s0ixdispoffearly`, and drop the early-hook idea.

Installer tested on a scratch copy of the live OCXE state (ba1319f9 + SSDT + probe): s0ix -> add -> `s0ixkbbl` refused ->
rollback, ocvalidate clean. Patch 10 binary kept in `prev-10/` (do not install).

## Update 12-17 ~12:4x: patch 10c (replaces 10b)

**10b result.** Boot 12:16, no panic after more than 90 s, so registering the interest from the thread call is safe.
The keyboard light did **not** go off at the Sleep click. macOS "Sleep" first runs ON->ON into DarkWake: graphics
capability is removed and the screen goes dark. `kIOMessageSystemWillSleep` comes only with the later real ON->SLEEP.
S0ixStandby received just `kIOMessageSystemCapabilityChange`.

**10c** (`patches/10c-s0ixstandby-dispoff-graphics-cap.patch`, on 36c30a9c) ->
**f64f612485ff4d8d00d6281fef30983dfdb57ccfb7165cafab1427c3505b505e**. Fresh copy + 09 + 10c built twice, plus the
working tree: all the same sha. Imports identical to 10b.
* `kIOMessageSystemCapabilityChange` with Graphics in `from` and not in `to` (Will or DidChange) queues the same early
  display-off as WillSleep. Maintenance dark wakes have no Graphics on either side and do nothing.
* Graphics added back with no real sleep in between (dark -> full wake) queues display-on. If the display-off is still
  running, `kbdUndo` makes the thread call undo it right after.
* A real sleep after the dark phase: WillSleep finds state 3 and does nothing. At the sleep action, `dsmEntry` skips
  display-off (`kbdDispOff`), so it is never sent twice. The wake action does exit, then display-on, then state 0, as
  before. So a later full-wake Graphics-added does nothing.
* `HasPoweredOn` no longer undoes anything (it could arrive at the dark transition). `WillNotSleep` still does.
* The callback still does no ACPI and takes no lock; the interest is registered 90 s after setup.

Install: `bash install-s0ix10.sh s0ix` (accepts fa4c95ac / ba1319f9 / 36c30a9c). Keep `-s0ixkbdprobe -s0ixdispoffearly`,
reboot, wait > 2 min, then Apple menu -> Sleep. Expect the keyboard light off together with the screen.
`Keyboard light last sleep` shows `early display-off 1`, plus `undone without wake 1` if you wake before the real sleep.
10b binary in `prev-10b/`.
