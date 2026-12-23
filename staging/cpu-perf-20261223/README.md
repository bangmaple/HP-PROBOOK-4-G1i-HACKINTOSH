# CPU performance kit, 2026-12-23: ThinkBookHWPFix 1.2.4 + A/B test

Status: built and checked offline. NOT installed, NOT boot-tested. No speed gain is claimed; the A/B test decides.

## Root cause this addresses (proven)
The EPP chosen in the HP app does not reach the CPU. XNU sets IA32_HWP_REQUEST (0x774) bit 42 (Package_Control) by design
(`xcpm_set_pstate`, pcps_mode 2). A core then follows the package request 0x772 = 0x3000ff04, EPP 0x30 = 48, which comes from
CPUFriendDataProvider. HWPFix 1.2.3 writes the app's EPP (0) into the per-core byte only.
Evidence: raw 0x774 on 15 of 16 cores = 0x000004000033ff04 (`ioreg -rc CpuTopologyRebuild`, A2HwpDump), kernel disassembly, and
`req_fix=0 pkg_fix=0` in debug.hphwp.status. The pebias battery floor and arlhwp_epp are ignored in the same way.

## What 1.2.4 changes (src/hwpfix-1.2.4.patch)
1. New root sysctl debug.hphwp.epp_valid, default 0 = same behaviour as 1.2.3. 1 = also set bit 60 (EPP_Valid) when an EPP
   override is set, so the core uses it; min, max and desired still come from the package. Applied by each core's own hook.
   Not kept across a reboot.
2. Read-only diagnostics: debug.hphwp.edp also prints turbo-ratio (1AD, 1AE, 650, 651), ring (620), 1A0, 1FC, 772 and 774;
   the per-core status lines print the valid bits as `v=`.
No power, thermal, PROCHOT or battery limit is touched.

## Reproducible
1.2.3 rebuilt from source = d0c0f32b... (identical to the installed file). 1.2.4 built twice = 4d9054ec..., SOURCE_DATE_EPOCH =
2026-12-23 12:00 local. Imports (`nm -u`) are unchanged.

## Install, one change for this boot
    bash install.sh        # OCXE only, backs up first, stops if the installed file is not 1.2.3
    reboot
    sysctl debug.hphwp.version        # 124
If another kit is also waiting for its first boot, boot and check that one first.

## Test (about 6 minutes per run, stops a load at 103 C, restores its knobs)
    sudo ./tools/cpu-ab.sh            # once on AC, once on battery
    sudo ./tools/cpu-ab.sh --fan      # optional, AC only: HP's Performance fan table against the current one
Phases run A B B A A B. A = today's effective EPP 48. B = the EPP set in the HP app for that power source.
Suggested: test once with EPP 0 and once with EPP 16 set in the app (Intel's Linux value for "performance" on Meteor Lake).
Lower burst ms and higher Mops_s are better. A difference smaller than the spread between A phases is noise. If a run says
stop=TEMP, compare it only with runs of similar `secs`.

If B wins:   sudo sysctl debug.hphwp.epp_valid=1     (until reboot; ask for a persistent setting after the result)
If not:      leave it at 0. On battery, B with EPP 0 is expected to use more power and run hotter.

## Rollback
    sudo sysctl debug.hphwp.epp_valid=0     # at once
    bash rollback.sh && reboot              # back to 1.2.3
