# 33 conflicting translator commits (NOT ported)

Status computed on top of the baseline (ba66cedf == xe-2.6.2 translator) plus the 35 takes, in chronological order, with `git apply --check`.
Hashes are nvgfx-3.0-nmintelfb. Difficulty: easy = < 1 h, medium = a day with test fixtures, hard = depends on a chain or on plugin/driver support.
Plugin and driver dependence matters: our XeMTLDriver is a binary-patched lineage, so any fix that needs plugin changes is only half usable.

## Browser / WebGL (likely to matter on this laptop)
Chain, port in this order: 25d2a09e -> 3975747c -> 6e310cf9 -> 52ee79bb -> 06bf0f4a (+ 4a06e587, 4bdacbc5, 83edd800)
- 25d2a09e (#426) array<sampler,N> entry parameter was refused, lost the WebGL2 context of three.js scenes with two shadow-casting lights. Now one Vulkan sampler array + access chains. medium (9 files, +400/-108; 1 file fails on current tree).
- 3975747c one sampler variable per array element, because the plugin declares each sampler index as its own count-1 binding (element 1 read past the binding). medium; the plugin side of the binding layout must match ours (unknown for XeMTL), so needs a live check.
- 6e310cf9 same for texture-array elements (shadow depth maps compared against map 0). medium, same plugin-layout caveat.
- 52ee79bb bound shader-declared array lengths (more than 16 samplers refused instead of declared; index past end clamps). medium.
- 06bf0f4a (#449) ANGLE passes each element's texture env by reference to a helper; sampler-array elements through that env. hard (+438 lines, 3 files, builds on the chain).
- 4a06e587 sample with each candidate when the sampler is chosen by a select. medium (rewrites 92 lines of earlier code).
- 4bdacbc5 texture and sampler reads behind a switch (WebGL terminals drew no text). medium (516 lines, 1 file); WebGL text rendering, worth doing first.
- 83edd800 phi of loads of one local pointer field (placeholder copy replaced later). medium; also needs 69409cd1's twin already present (4252c922 is in base).

## Pointer/phi/threadgroup correctness
- 69409cd1 immutable-pointer-field forwarding, 3.0 twin of 4252c922 which is already in base; the conflict is the later evolution of the same functions. easy to skip, nothing to port unless the 3.0 differences are wanted.
- 09cc8f8a (#406) entry buffer passed to a device-address helper gets its address; imageblock tiles strided by threads_per_threadgroup (#405 part). medium (339 lines, 3 files fail).
- 18f7c790 (#419) forward handles through write-only objects; retry call-crossing failures inlined. medium, small (+78) but touches the retry driver.
- c0b56125 limit the constant-offset BDA phi arm to phis that also join a bare device pointer (otherwise 302 modules change output). easy (27 lines), but only meaningful with a549d130 (taken) in place: it narrows a taken commit. Recommend porting it with the takes after review. 
- 15f75791 byte-addressed threadgroup params keep byte offsets (MetalFX unified_pass_tile). easy-medium (47 lines).
- 98dc5d93 removes a hunk the port batch carried plus test; only cleanup of 78cd9911. skip with 78cd9911.
- 1698287e test for a scalar index into a threadgroup vector array; belongs to taken 0a7c3e8b. easy (8 lines); conflict is a fixture path difference.
- 1d383425 (#405) MPS Lanczos imageblock slice writes (imageblock coordinate bound, half cells). medium-hard: also needs the plugin to accept setImageblockWidth:height: on compute encoders.

## Performance
- 6838f9de Fx hash instead of SipHash (40-50 % of translation time). 158 files, +1847/-1716, purely mechanical. Easy to redo with a script (`std::collections::{HashMap,HashSet}` -> `crate::fxhash`) on our tree rather than applying the patch; the only real gain for us (translation latency / stutter in games). Best candidate for a follow-up. Needs src/fxhash.rs and a rerun of the full test suite.
- 597c5914 parse once per translation, cached plan-block text, skip impossible type runs. medium (417 lines, 3 files fail); same goal.

## Blender / GL / NVIDIA-specific or large
- e8bd666b atomic image formats, CopyLogical, inline on lost stores (Blender shadow pages crashed). medium (8 files fail). Useful beyond Blender: atomic image formats.
- 64fbf653, cb061c7d Blender Eevee batches: stale constant cache id (NaN-to-zero selected undefined constant, a genuine correctness bug), retry with helpers inlined; cb061c7d adds stencil export emulation by per-bit discard, which is NVIDIA-specific (ANV has stencil export), and simd_broadcast_first lane fix. hard: split the batches by hunk; the stale-constant-id fix is the piece to extract.
- 00c2036d, 805864b2 GL constant buffers / uniform pointers; need the GL plugin layer (NVMTL_GL), plugin-coupled. hard, skip.
- 7885c561 plugin claims Apple1..n family; plugin-only except one hasher line. skip.
- d69e911e typed dummy heap slots (capability bit 8 and a cache tag): needs plugin cooperation. hard.
- 858945d8, ba9b57ec kernel stage_in from pipeline layout; plugin passes stride/offset/format. hard (plugin).
- 78cd9911 ray tracing acceleration-structure batch, 1522 lines, 20 files. hard; no ray tracing on this stack.
- 4e941840, 66ef15b5 vertex amplification (plugin + driver). skip.
- 5e5e5ae1, f339e052, 587c7e5e tile shading oracle / function constants / MSAA. skip (feature; needs the skipped tile commits).
