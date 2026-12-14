# ThinkBookHWPFix 1.1.7-hp (staged, not installed)

Based on 1.1.6-hp (bbdf46a0, the build installed in OC + OCXE). Adds package power limits you can raise.

## What is new
- `debug.hphwp.msr_pl1` / `msr_pl2`: MSR 0x610 PL1/PL2 in W, 5..1024. `-1` = stop enforcing (the MSR keeps its
  last value until reboot).
- `debug.hphwp.mmio_pl1` / `mmio_pl2` (from 1.1.4/1.1.6): range now 5..1024. `-1` = stop enforcing. The MMIO copy
  sits at 0x59A0, reached through the DTT device 00:04.0 BAR0 or, when that device is in D3 as on this HP, MCHBAR.
- Boot-args `hphwp_pl1=<W>` and `hphwp_pl2=<W>` set the MSR and the MMIO limit at boot. Any limit that is set, by
  boot-arg or by sysctl, is checked every 30 s by a thread_call (thread context, never inside the XCPM hook). The
  first check runs 20 s after the kext starts. It retries until IOPCI/MCHBAR is reachable, and puts the value back
  if firmware rewrote it (after wake, for example). The `MSR_PL` status line shows `reapply`, `mmio_reapply` and
  `ticks`.
- Safety: one rdmsr/wrmsr_carefully on the calling CPU (0x610 is package scope), no cross-CPU calls. A write is
  refused (EPERM, and never retried) when the register's lock bit 63 is set. tau and clamp are kept, and a
  disabled MMIO field gets the MSR's time window (28 s here). **MSR 0x601 (PL4 / VR current limit, 0x3F8 = 127 W)
  is never written**, because it protects the voltage regulator. PSys (0x65C) is unchanged (`psys_pl`, opt-in).
- If you set no boot-arg and write no sysctl, the kext touches nothing, as before.

## Use
Install it like 1.1.6 (the main session does this; the kext replaces ThinkBookHWPFix.kext in OC/OCXE). Then:
- Test at runtime (a reboot reverts it): `sudo zsh apply-pl.sh 45 64` (default EPP 32 on all cores), or
  `sudo zsh apply-pl.sh 1024 1024`. Undo: `sudo zsh apply-pl.sh --off`.
- Make it persistent: add `hphwp_pl1=45 hphwp_pl2=64` (or `1024`) to boot-args. Undo: remove them, or boot with
  `-arlhwpoff` to disable the whole kext.
- Even core loading: `sudo sysctl debug.hphwp.epp_override=32` (or boot-arg `arlhwp_epp=32`). Undo: `=-1`.
  Measured under the power limit, HWP hands the budget to the lowest-EPP cores: EPP 0x00 cores ran 4.1-4.3 GHz,
  0x30 cores 1.7-1.8 GHz, and an E module containing 0xC8 cores 0.4-1.6 GHz.

## What 1024 W means on this laptop (60 W USB-C charger, HP rating 65 W)
1024 W turns the software power limit off, which is what ThrottleStop "unlimited" does on Windows. The CPU is then
held back only by:
- temperature (Tjmax 105 C, offset 1, so thermal throttling starts around 104 C; PROCHOT),
- PL4/IccMax (0x601 = 127 W),
- the max-turbo ratio table (0x64F bit 12; all-core ~4.0-4.15 GHz P, ~3.6-3.9 GHz E were measured at ~32 W),
- the HP EC (adapter overcurrent -> PROCHOT or 0x64F bit 8 "other/EDP").

What to expect:
- Windows reference (ThrottleStop, every limit at 1024 W): the package peaks at **40-45 W** under load. The real
  ceiling is thermal/EC/IccMax, not RAPL. The macOS target is the same 40-45 W sustained (17-25 W now). So
  `hphwp_pl1=45 hphwp_pl2=64` should give the same result as 1024 with a safety margin; 1024 is only "the same as
  Windows" if the EC really holds it near 45 W.
- The rest of the system draws roughly 10-15 W (panel, SSD, Wi-Fi, uncore). Above about 45 W of package power, a
  60 W charger cannot cover the load and the battery drains while plugged in. The EC may then throttle hard
  (PROCHOT, clocks drop to 0.4-0.8 GHz for seconds), or with a weak charger the laptop may even shut down.
- Expect full fan speed and package temperatures of 95-105 C under sustained heavy load. The CPU protects itself,
  but the chassis gets hot.
- Clocks by package power (measured here with an integer load, not AVX): ~25 W gives an average of ~2.6 GHz (uneven
  by EPP); ~32 W gives P ~4.0-4.15 GHz and E ~3.6-3.75 GHz (at the turbo ratio limit). Heavy AVX/Cinebench-style
  loads need much more power for the same clocks (estimate: 45-65 W for ~3.5-4 GHz all-core; not measured on
  macOS). 5.1 GHz is a 1-2 core turbo bin and never an all-core clock.

Fallback: if it throttles hard, shuts off, or drains the battery on AC, use `hphwp_pl1=45 hphwp_pl2=64`. If that is
still too much, try 35/55. Firmware values: MSR 33/60. Record the MMIO values with
`sysctl -n debug.hphwp.status | grep MMIO_RAPL` on the first boot with 1.1.6/1.1.7, before you change anything.
