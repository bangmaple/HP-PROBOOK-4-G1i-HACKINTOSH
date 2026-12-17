# s0ix-plan-20261216: getting real S0ix on the HP ProBook 4 G1i (Arrow Lake-H 255H)

Nothing here is installed. The full reasoning and the step order are in `~/hackintosh/reports/S0ix plan.md`.

## What is staged

| Item | File | sha256 | Status |
|---|---|---|---|
| S0ixStandby 0.10.5 + patch 01 (ARL C-state meter, = sleep-audit B) + patch 02 (ARL two-PMC blocker report, ARL LTR map) | `s0ix-arl-pmc/S0ixStandby.kext` | `dfb5f163b069dffb38e4d875b06e94e4dbc15238603f038e6995e035ca224e89` | built twice, identical; patch 02 applied to a fresh copy of the patch-01 tree rebuilds it exactly; the patch-01 tree rebuilds the installed meter B a882c650 exactly. **Not run on hardware.** |
| patch 02 | `s0ix-arl-pmc/02-s0ixstandby-arl-pmc-blocker-report.patch` | see SHA256SUMS | applies with `patch -p2` in a copy of `src/sleep-audit-s0ix/arl` |
| name-table generator | `s0ix-arl-pmc/gen_arl_tables.py` | | `python3 -I gen_arl_tables.py <linux>/drivers/platform/x86/intel/pmc/mtl.c > S0ixArlTables.h` |
| readout | `s0ix-report.sh [label]` | | read-only, no sudo; saves to `results/` |
| installer | `install-s0ix-plan.sh` | | `status`, `pmc`/`pmc-back` [OCXE/OC], `arg-add`/`arg-del <flag>` [OCXE/OC]; backs up, length-checks boot-args (< 1000), runs ocvalidate. Tested on a scratch EFI copy: add + del gives a byte-identical config; pmc then pmc-back restores a882c650 |
| source | `~/hackintosh/src/s0ix-plan/tree` (`make`) | | Xcode clang + MacKernelSDK, same as sleep-audit |

## Patch 02 in short (S0ixArl.cpp, S0ixArlTables.h, Info.plist cpu-c5, S0ixPci.cpp LTR map)

Arrow Lake-H has two PMCs (Linux `intel_pmc_core` arl.c: `arl_h_pmc_dev` = `mtl_socm_reg_map` + `mtl_ioep_reg_map`):

* SoC-M PMC at PWRM 0xfe000000. That is LPIT's counter 0xfe00193c minus 0x193C, cross-checked with the PMC SSRAM device 00:14.2 (8086:777f) BAR0 + 0x14. It owns XHCI, CNVi, LPSS (I2C), ACE/HDA, ISH, CSE, GNA, the PCIe/LTR inputs, and the CPU_C10 handshake.
* IOE-P PMC (devid 0x7ecf), found through SSRAM + 0x68. It owns TCSS (USB-C), the display VNN request, and the TBT/TMU PLLs.

For both PMCs, the patch reads LPM live and latched status (14 dwords at 0x175C and 0x1700), LPM_EN/LPM_PRI, the substate residency counters (0x17A0 + 4·mode, 30.5 µs) and PPFEAR (0x1D90). It also reads PM_CFG, to show whether firmware has locked the reads.

The requirement masks (which status bits each enabled S0i2.x/S0i3.x substate needs) come from PMT telemetry. They are found through the SSRAM DVSEC and GUIDs 0x2625030 (SoC) and 0x5077612 (IOE), using exactly the same index math as Linux `pmc_core_pmt_get_lpm_req`. If that lookup fails, the report lists every named status bit that is 0 and says so.

All accesses are 32-bit MMIO reads; nothing is written. Setup runs once, 30 s after start, on the work loop. `-s0ixnoarl` turns it off.

ioreg properties (class S0ixStandby):

* `ARL PMC`: the setup line (bases, devids, enabled modes, latch mode, `reads open/LOCKED`, `requirements ok/…`).
* `ARL key status now`, `ARL blockers now (awake)`, `ARL IOE IPs powered now`, `ARL SoC/IOE live raw`: refreshed every 10 s while awake. Many IPs are legitimately on while awake.
* `ARL last sleep` (dict):
  * `Blockers at halt (live status at the quiesce action)`: per PMC, one line per enabled substate with the required bits not met.
  * `Key status at halt`: about 30 named items, e.g. `SoC CPU_C10 NO, LPSS_PG NO, TCSS_PG ok, DISP_VNN ok …`.
  * `Substate residency this sleep` (ms per substate).
  * Raw dwords.
  * `Blockers latched` (latched at the last C10 entry, so stale if C10 never happened).
* Also, through the stock S0ixStandby machinery and the new `cpu-c5` entry: `Live SLP_S0 blockers`, `Last SLP_S0 blockers at halt` (SoC PPFEAR names), plus all meter-B properties (`ARL C-state probe`, `PKG_CST_CONFIG_CONTROL`, `Last C-state percent`).
* With `-s0ixpcidump` or `s0ixltrignore=N`, the LTR report and LTR ignore now work on model 0xC5 (MTL SoC-M LTR map, bit = index in Linux `mtl_socm_ltr_show_map`):

| LTR_IGNORE bits | IPs |
|---|---|
| 0–4 | SPA, SPB, SATA, GBE, XHCI |
| 5–9 | SPF, ME, SATA1, SPC, HDA |
| 10–14 | CNV, LPSS, SPD, SPE, SATA2 |
| 15–19 | ESPI, SCC, ISH, UFSX2, EMMC |
| 20–25 | WIGIG, THC0, THC1, SPG, ESE, IOE_PMC |

**Proven vs speculative.**

* Proven: the register offsets and names are copied from Linux mtl.c/arl.c/core.h (master, fetched 12-16). 00:14.2 is 8086:777f on this machine (= `PMC_DEVID_ARL_SOCM`). LPIT's counter is PWRM + 0x193C.
* Not verified on hardware: the SSRAM/IOE/telemetry discovery; whether firmware locks the reads (PM_CFG bit 22, shown in `ARL PMC`); and the bit polarity of the VNN_REQ maps. The report follows Linux's rule that 1 = met; if `VNN` items read NO while everything else is ok, suspect the polarity first.
* Risk: one new boot-time path (30 s after start) maps 00:14.2 BAR0, a hidden IOE SSRAM page and one IOE PMC page, then reads them. That is what Linux does on every ARL-H boot. Reads at the quiesce action are on pages already mapped. If the machine hangs or panics about 30 s after boot, boot the other profile and run `pmc-back`.

## Install / verify / rollback (one change per boot)

```
bash ~/hackintosh/usb/s0ix-plan-20261216/install-s0ix-plan.sh status
bash ~/hackintosh/usb/s0ix-plan-20261216/install-s0ix-plan.sh pmc OCXE      # needs meter B a882c650 installed; reboot (OCXE)
zsh  ~/hackintosh/usb/s0ix-plan-20261216/s0ix-report.sh pmc-awake          # 1 min after login
#    expect: HP patches = 01 + 02; ARL C-state probe ok; ARL PMC "... reads open, requirements ok ..."
bash ~/hackintosh/usb/s0ix-plan-20261216/install-s0ix-plan.sh pmc OC        # only after OCXE boots fine
# rollback: install-s0ix-plan.sh pmc-back OCXE   (or boot OC, which still has meter B, then pmc-back OCXE)
```
The test protocol (30-min battery lid sleep) and what to do with each result are in the plan.
