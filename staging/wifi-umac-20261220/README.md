# wifi-umac-20261220: runtime conf A/B for the 0x2010300b assert (diagnostic, NOT a proven fix)

Base: btcoex3d-trace 45ac2e3f (var 12 kept). Marker `forbidden-0.7.1-umac-ab`, binary sha256
`161df7dd335810c7026ba0d276414f2cdb98cebbf92a7b30ac2bc445ef873a6f`. Not installed. No new boot-arg.

## What it changes (0001-umac-conf-ab-sysctl.patch, ItlIwx.cpp only; marker.patch = tools/build.py marker)
- `sysctl debug.itl_schedsp_conf` (CTLFLAG_RW, root): conf_id of the AirDrop follower SESSION_PROTECTION ADD. Default 3
  (P2P_GO_NEGOTIATION = unchanged behaviour). Accepts 2 (P2P_DEVICE_DISCOV) or 3; anything else EINVAL. Read at each ADD
  (awdlSchedSpSend); the REMOVE reuses the conf the ADD used. Node hangs off sysctl__debug_children (kernel export,
  the same way debug.hphwp does); registered when the scheduler is set up, unregistered in free().
  The handler only reads/writes one word: no mp_rendezvous, no cross-call. Never touch debug.arlhwp.*.
- `ITLAWDLSchedSp` gets a suffix: `; conf-ab want N: c2 adds A starts S crashes C; c3 adds A starts S crashes C`.
  adds = ADDs sent per conf, starts = firmware "session started" notifications, crashes = fw fault restarts that
  happened while an ADD was unanswered (heuristic; cross-check ITLFwCrashRecords umac id 0x2010300b, cmd ..0305).

## Is conf 2 valid on this firmware for the P2P_DEVICE link? (evidence, not proof)
- Linux iwlwifi mvm/time-event.c:1122-1150 (`iwl_mvm_start_p2p_roc_session_protection`): NORMAL ROC on a P2P_DEVICE vif sends
  SESSION_PROTECTION ADD conf P2P_DEVICE_DISCOV (2); MGMT_TX ROC sends P2P_GO_NEGOTIATION (3). Id = mac id (cmd ver<2) or
  the vif's active fw link id (ver>=2, :722-735). So both confs are accepted by firmware for a P2P_DEVICE vif; conf 2 is
  the common one. Our link 2 = P2P_DEVICE handle on the GO's PHY, ver 2, link active: same shape.
- Caveats: (1) Linux uses this path only when ROC_CMD < v4 (`!iwl_mvm_has_p2p_over_aux`); this fw has ROC v4, so Linux never
  sends it here, and neither conf is Linux-validated on this fw. (2) Earlier (HP-NOTES.md:604) a SESSION_PROTECTION ADD asserted UMAC 0x2000340d
  (a DIFFERENT id, on the GO link 1 with the fixdfs2 conf) so conf 2 can also assert; it is not known to be safer. (3) The
  host's own session handling is conf-agnostic (start/end notifications keyed by mac), so no host-side change is needed.
- Hypothesis being tested: 3 asserts ~2% of ADDs (4 of 201 this boot, all conf 3, link 2, UMAC data1=3). If conf 2 shows crashes
  ~0 over a comparable number of ADDs the conf is the trigger; if it asserts too, the ADD-to-P2P_DEVICE-link path itself is.
  Statistical power is low: ~50 ADDs per fw generation, crash ~1 in 50, so you need a few hundred ADDs per arm.

## A/B procedure (no reboot between arms)
1. `zsh install.sh status`, `zsh install.sh kext`, reboot (one change per boot).
2. Check: `sysctl debug.itl_schedsp_conf` -> 3; `ioreg -l -w0 | grep ITLAWDLSchedSp` shows the conf-ab suffix.
3. Arm A (conf 3): use AirDrop as usual for a while; note `c3 adds/crashes`.
4. `sudo sysctl debug.itl_schedsp_conf=2` (arm B); same use; note `c2 adds/starts/crashes`. Switch back with `=3`.
5. Compare crash/adds per conf. Also check `ITLFwCrashRecords` (id 0x2010300b?) and whether `c2 starts` track `c2 adds`
   (a conf that the fw ignores shows adds with no starts). Counters reset on reboot.
6. Roll back if conf 2 breaks AirDrop discovery or asserts with a new umac id.

## combined/ = hybrid (0d1ec24c, ~/hackintosh/usb/wifi-hybrid-20261220) + this patch
Marker `forbidden-0.7.1-hybrid-umac`, sha256 `ca93fdc085970aa0c420d3a8caddad7bec775cd74d884b907051371e93007a4d`. The patch applied
cleanly (`patch -p1`) onto the hybrid tree ~/hackintosh/src/wifi-hybrid-umac-20261220. combined/install.sh accepts OC+OCXE holding 45ac2e3f or 0d1ec24c.

## Build / verify
`python3 tools/build.py --target tahoe` in ~/hackintosh/src/wifi-umac-20261220 (and wifi-hybrid-umac-20261220). Marker and `conf-ab` strings
present, `nm`: defined D _sysctl__debug_itl_schedsp_conf, undefined _sysctl__debug_children/_sysctl_register_oid/_unregister_oid/
_sysctl_handle_int (all in the kernel). `kmutil print-diagnostics -p` : "Dependencies: OK" (only the usual ownership/signature
complaints for an unsigned staged kext). Not tested live: no install, no load.

## Install / rollback
`zsh install.sh status|kext` (refuses unless OC and OCXE both hold 45ac2e3f; backs up to ~/hackintosh/backups/wifi-umac-ab-<ts>;
ocvalidate each config). Rollback: `zsh rollback.sh <backup dir printed by install>`. Same for combined/.
