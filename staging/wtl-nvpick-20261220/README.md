# wtl-nvpick-20261220 - NVIDIA-branch picks for our Arc 140T stack

Staged only. Nothing installed, nothing pushed, no /Library or OCBOOT writes.
Port tree: ~/hackintosh/src/wtl-nvpick-20261220/repo, branch `nvpick` (fork/hp-probook-4-g1i 26b09608 + 40 local commits, author bangmaple, no attribution lines).

## Which of our components share code with the NVIDIA branches

| Component | Shares code? | Evidence |
|---|---|---|
| XeMTLDriver.bundle (sha 4079b75a) | Does NOT contain the translator. Plugin is a different lineage (XeMTL*/XEMTL_* names) | links only Foundation/Metal/IOSurface/IOKit; strings point to /Library/GPUBundles/xemtl/libxemtl_translate.dylib |
| libxemtl_translate.dylib (14.3M, sha 02103d12...) | YES: the Rust translator (crate nvmtl_translate + metal2vulkan) | 147 source paths in panic strings, all exist in fork's translator/ tree; has "retry with immutable local pointer fields" so contains 4252c922 or its twin |
| XeMTLDriver itself | Cannot be rebuilt from xe-2.6.2 | no branch has XeMTLDevice / XEMTL_AIRCACHE sources (git grep over all branches: 0); it is byte-patched |
| ANV perf lib (libvulkan_intel_perf) | No (Mesa ANV vs NVK) | |
| gpu/ (XeGfx kernel) | No: upstream NVIDIA branches have no gpu/ dir | |
| nvk/, gl/, kexts/NVRM*, tools/nvgfx-*, build/nvgfx | NVIDIA-only, skip | |

So the only portable code is `translator/`, shipped as a separate dylib. Swapping that dylib does not need an XeMTLDriver rebuild.

## Verdict counts (full per-commit tables: verdicts-262.tsv, verdicts-30.tsv)

| Range | take | skip (non-NV) | skip NVIDIA/docs | conflict | total |
|---|---|---|---|---|---|
| 47f818b1..nvgfx-2.6.2 | 5 | 34 (plugin etc.) | 88 | 0 | 127 |
| later branches (2.8.1, 2.9, 3.0, 3.0-nmintelfb; nmintelfb is a superset by patch-id for translator; not patch-equal to our fork) | 35 | 319 | 561 | 33 | 948 |

Translator-touching commits in the later set: 94 = 35 take + 33 conflict + 7 already present + 19 skip (features, debug knobs, comments, plugin-coupled).
Plugin-touching commits are all skip: our XeMTLDriver is a binary-patched different lineage, there is nothing to apply them to.

## Takes

Base (the 2.6.2 five, translator/ part only, apply cleanly to the fork tree; result identical to nvgfx-2.6.2 translator tree): ae01dfd4 local struct byte tail (#330), 7f9b7c8b WoW starts (#304; the plugin half is dropped), eaa605aa clone rounds never converge (#334), 4252c922 + 1631de48 immutable pointer field forwarding.
Note: the installed dylib already holds at least 4252c922 (string proof). The rest of the five are unprovable by strings; they matter if the dylib is rebuilt from the fork tree (which lacks all five).

35 later fixes (all apply cleanly in order on top of the base; hashes are nvgfx-3.0-nmintelfb), grouped by failure they prevent:
- Translation fails / unsupported AIR: 311b5f14 gather_compare_depth (shadow PCF), 1d7517e8 empty inline asm, 074dd9b2 AIR 2.9 atomic extra operand, ccf176da instruction metadata in AIR parsing, 95120825 native_* math, 1378db11 simdgroup_matrix_8x8_init_filled, 9fdda143 + 908a4563 rate-map coordinate calls (gated on caps), 66135fcc barrier scope from callee, 839327fa program-scope sampler tables, a1416d95 + a7c3a30b inline constexpr samplers (bounded).
- Wrong or failed lowering of pointers/phis/aggregates: a9bd0358, 0fd30d1d, eb016560 (+ 5edbac51 kill switch), a549d130, e8f82636 (#401), b39221a1, a0a64efd (#418), 3d3d126b, 14c19f39, 0171e28d, a7d5fa6e, 0a7c3e8b, b2b597bd, 7b52b2de + 8d95d429 (Apple GL cube-as-array / gld helpers; browsers on GL/ANGLE).
- Tests and fixtures that travel with them: a2debc81, c4a207b9, b6e49f94, a7fdbcf3, 4d343e30, 08c34da8, 61d87d1f.
Reason to take: each lets a shader translate (or translate correctly) that the current translator rejects or miscompiles, with no plugin dependency. Whether any of these is a failure we actually hit on this laptop is NOT proven; no live shader replay was run.

Conflicts (33) are mostly real fixes (#406, #419, #426 sampler arrays, #449, MPS #405, 69409cd1 etc.) that depend on commits not taken or on files restructured later; they need manual porting, listed in verdicts-30.tsv.

## Baseline (proven)

The installed libxemtl_translate.dylib (sha 02103d12...) was built from translator tree ba66cedf = origin/xe-2.6.2 = nvgfx-2.6.2 = ~/hackintosh/src/WTLIntelGfx main (137618a), NOT the older fork tree 26b09608. Proof: a rebuild of that tree (out/base.dylib, rustc 1.98.1, --locked --offline) gave the same 19 exports, same install name, same NVMTL_* knob set, and translated 7443/7443 real AIR modules to byte-identical SPIR-V (rc, length and sha all equal to the installed dylib). So the 5 base picks (ae01dfd4, 7f9b7c8b, eaa605aa, 4252c922, 1631de48) are already in the installed dylib; the real delta is the 35 later fixes. patches/0001-0005 are kept for rebuilding from the fork tree.

## Build and tests

- cargo fetch --locked on CARGO_HOME=$W/cargo-home: ok, wrapper Cargo.lock unchanged (no cargo update needed). translator/Cargo.lock is stale upstream; cargo regenerated it (ab/translator-Cargo.lock.diff).
- Release build (taskpolicy -b nice -n 20): ok. libxemtl_translate.dylib = strip -S, install_name_tool -id @rpath/libnvmtl_translate.dylib, ad-hoc codesign. Exports identical to installed (19). Size 15137328 (installed 15036160). New knob NVMTL_NO_PTR_PHI_LOAD (5edbac51) present.
- Literal search: weak, most pick literals are test-only or inlined; behaviour A/B below is the real proof.
- cargo test translator: 2404 passed / 32 failed (logs/test-translator3.log). Failures: ~25 need validation/fixtures/public (not in tree; fixtures are excluded from the crate) and exist in baseline too; 5 need a real spirv-val (our stand-in has no SPIR-V 1.6 env); 3 sampler-array tests belong to conflict commits (8e94cd3f x2, f414e4de) whose fix is not taken (kept: later picks depend on them). No failure is a regression traced to a take.
- cargo test wrapper: 32 passed, 2 failed (read author-machine $HOME/nvmtl-tests paths), 2 ignored.
- spirv-val: not installed, no cmake; tools/spirv-val-standin was built from the spirv-tools crate (vulkan1.2 env).

## A/B on real AIR (no GPU load): 7443 modules from /Library/GPUBundles/xemtl/aircache, one forked child per module, caps=3

| | installed | rebuilt baseline | new (40 picks) |
|---|---|---|---|
| vertex ok | 831 | 831 | 831 |
| fragment ok / fail / crash | 1192 / 23 / 2 | same | same |
| kernel ok / fail / crash | 5304 / 73 / 18 | same | 5303 / 73 / 19 |
| identical to installed | - | 7443/7443 | 1941 |

Differences new vs installed (5386):
- 5382 ok->ok: new output exactly 8 bytes shorter, one OpCapability dropped: ShaderNonUniform (5301) was declared twice (explicit + implied by SampledImageArrayNonUniformIndexing). Cause: ddf51fc9 (picked 61d87d1f, finalize.rs). Harmless cleanup.
- 3 ok->ok same length: ids shifted by one (2 modules) or 2 words differ (1 module); not attributed to one commit (candidates: e704d8b0 phi load-only pointers, a9bd0358). spirv-val passes on both.
- 1 ok->crash: module 4bccf133...ll (781 KB output). NOT a regression: re-run in isolation, installed, rebuilt-base and new all die with SIGSEGV (stack depth) in this harness; the first full run gave signal 14 (30 s alarm under load) for new and ok for installed, so it is borderline/flaky, same module for all three. Same 18 kernels crash in all builds. Treat as pre-existing.
- spirv-val (stand-in): 403 differing/sampled pairs, installed and new all valid.
- Fail causes are identical in all three (60 unsupported visible-function references, 9 normalized integer fetch, ...): the picks fix none of the 98 failing cached modules, and none of the cached modules exercise the fixed bugs (every other module translates the same). So no evidence yet that any real shader on this laptop is fixed.

## Proven vs untested

Proven: baseline identity; build; exports/install name; 7443-module A/B with no new failures and spirv-val-valid output on 403 sampled; patches apply with git am on 26b09608 (and on ba3a9d0, same tree).
Untested: any live rendering (WoW, browsers, games), XeMTL consuming the new dylib (the driver keys spvcache by translator sha, so the cache is retranslated lazily), whether the dropped-capability output changes any driver behaviour (it is spec-valid).
Conflicts: 33 commits not ported, per-commit notes in conflicts.md.

## Install / rollback (user runs, sudo; NOT executed)

./install-translator.sh [--clear-cache]  refuses unless installed sha starts 02103d128613, backs up the original to /var/db/xemtl-translator-backup, installs libxemtl_translate.dylib (sha in SHA256SUMS).
./rollback-translator.sh restores the backup. Recommend: install, run one browser/game shader workload, roll back if any new shader failure.

## Files
libxemtl_translate.dylib, conflicts.md, install-translator.sh, rollback-translator.sh, patches/ (40), ab/ (harness.c, per-module results, diff.tsv), logs/, tools/, verdicts-*.tsv, SHA256SUMS.
