# WTLIntelGfx port review 20261220 (marker wtlintel-port-20261220)

Result: NOTHING INSTALLABLE. No install.sh/rollback.sh written on purpose (nothing to install; staging a script
that replaces a verified binary with an untestable one would be wrong).

Reviewed: WTLIntelGfx 78db6fc..137618a (80 commits, verdicts.tsv) plus branches xe-next, xe-zerocopy-flip,
intel-brightness (xe-barrier-snapshot and cursor-guard-fw-base are already in main).
Kernel/accel/display/IntelFB: all SKIP (our core18b 0.0.51 / Accel X14 / Display 0.7.5 are a later lineage;
gt_min/gt_act sysctls already exist; zerocopy flip = ArrowWhatever work owned by the other agent; DPCD brightness
is IntelFB-only and our backlight works).

## The one relevant item: plugin barrier snapshot (patches/)
3d35d48 (barrier before a draw that samples its own render target), 6290196 (self-sampled target reads a copy taken
before the pass), 02ca433 (refresh that copy at a texture barrier; "n-384 WindowServer on Intel GPU").
Targets WindowServer reading its own render target (Intel render cache not coherent with the sampler): the
cursor-square / stale-tile class. Plausible fix candidate for the Chrome rounded-clip/stale-tile glitch, UNPROVEN
(our clipcmp showed driver output is correct, which fits a sampler-side stale read).

Why not taken:
- Installed XeMTL 4079b75a is binary-patched from the Honor v1.0.0 plugin tree (no source anywhere here) plus
  byte patches. Strings check: it has none of self-sampled target, self-read snapshot, NVMTL_XE_CB_BARRIER, xe-live,
  xe-pass; it has xemtl-no-fastset/xemtl-no-rohost/XEMTL_ASYNC/xemtl-no-tile4 which neither our nvgfx-e60f462 source
  nor WTL main contain. Three different lineages; a source build drops our binary-only patches (didModifyData,
  422/planar host, async hostin, ICD perf, v3 shader patches).
- Source-level port IS feasible: WTL plugin/ builds here (build/wtl-base, sha 42034b3d11b6; our e60f462 plugin also
  builds, 0ec3eaff22fc; both 333 warnings, built with taskpolicy -b nice -n 20). The three patches are ~35 lines in
  NVMTLObjects.m/nvmtl_vk.c/nvmtl_vk.h and apply to WTL main, not to e60f462 as-is (53 intervening nvgfx plugin
  commits, e.g. fb-fetch, buffer-view stand-ins, i-119 full cb barrier 2b9e3b2).
- A binary patch needs a new struct field, a new function and encoder hooks in release code and the test is a live
  WindowServer load, which is forbidden here. Risk of black screen at login is not offline-checkable.

Next step if wanted (needs the owner to allow a live test): build XeMTL from the WTL (or Honor) tree with the 3
patches as a separate bundle, and A/B it with the xe-live bit 256 kill switch (bit 8192 = old texture-barrier path).

artifacts/NVMTLDriver-wtl-main-137618a.EXPERIMENTAL-NOT-INSTALLABLE: WTL main plugin as built here, for inspection only
(sha in SHA256SUMS). Not proven on this machine, lacks our patches.
Scratch trees: ~/hackintosh/src/wtlintelgfx-port-20261220/. Nothing installed, no sudo, no GPU load run.
