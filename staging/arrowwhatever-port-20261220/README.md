# ArrowWhatever port review 2026-12-20

Result: NO new code to take. Nothing built, nothing to install; no kexts staged on purpose.

Method: rebuilt AW final kernel tree (base NvGfx 5a19a73f + patches 0001-0036) as aw-ref, diffed added lines against our core18b/X14 trees
(~/hackintosh/src/arrowwhatever-port-20261220/{aw-ref,finalcheck.txt}). Every AW line is present or traces to our own deliberate divergence
(K2 sized from eDP, X-series flip, X14 page-off after wait). Plugin (0005-0007,0026,0031,0037) and ANV (0033) lineage already in installed
XeMTLDriver 4079b75a / ANV; libdrm (0032) fix in our libdrm source and installed 8cf9deae.
Contrary to the task text, 45ca2cc (0035) and 31955407 (0036) are already in our trees; e580c39 (0037) is in the installed plugin.
Not taken: IOPCIMatch 0x7d678086 (HP is not 7D67); tools patches 0016/0019/0027/0034 (scripts; live-load harnesses, forbidden here).
Gate: rebuild-equals-installed evidence from usb/upstream-xegfx-20261220/evidence/gate.txt (core 03f3e350, accel 9675c8b5, display a2df8e78); not re-run.
Open GPU issues: no AW commit beyond what we have addresses Chrome rounded-clip or hotplug boot logo; late-frame/freq-floor (0035/0036) already present.
Untested: anything runtime. No install.sh/rollback.sh (nothing to install).
