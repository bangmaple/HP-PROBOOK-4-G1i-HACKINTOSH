# gpu-shader v3 (2026-12-20): bloom clears, MSAA depth clears, XeMTL per-app ICD and IOSurface-root sweep

Status: staged only. Nothing installed. No /Library, /System or OCBOOT writes, no sudo, no reboot.
Base system: XeGfx core17 e280bd2b (pool on), XeMTLDriver 4acde32e, installed perf ANV v2 cfe72216.

Two separately installable parts:
- **ANV lib v3** `lib/libvulkan_intel_perf.dylib` **e0de2130**. This is v2 plus one change (HiZ clear value).
  - Same opt-in path as before: `XEMTL_ICD_LIB`, or the XeMTL `icd` patch below.
  - Installer: `install-gpu-shader-v3.sh`. It backs up cfe72216 to `/var/db/hp-gpu-shader3`.
- **XeMTL patches** in `xemtl/` (base 4acde32e). Four variants: `icd`, `fmtlist`, `roots`, `all`.
  - Deterministic binary patches: `xemtl/tools/patch_xemtl_v3.py`, asm caves in `*.s`.
  - Installer: `xemtl/install-xemtl-v3.sh`. It backs up 4acde32e to `/var/db/hp-gpu-shader3/`.
  - Install one change per boot.

## What was found

| # | Target | Root cause | Proof | Fix | Result |
|---|---|---|---|---|---|
| a | Non-zero colour clears are slow (bloom 1.7-2.5 ms/frame, 2 clears) | XeMTL creates private textures MUTABLE_FORMAT with no `VkImageFormatListCreateInfo`. So ANV must assume every compatible view format. On Gfx12.x the fast-clear colour is stored per view format, so ANV allows only 0/0/0/0 fast clears (upstream rule, spec-correct). XeMTL already builds the right list (`{fmt, sRGB pair}`, `{RGBA16F}`), but only inside WindowServer (static `ws_fl`, strcmp(getprogname(),"WindowServer")). | `ANV_DIAG_IMAGE`: Chrome RGBA16F/RGBA8 targets `nvf 1 inc 1 fl -1`. With the patch: `fl 2: 44 50` / `fl 1: 97` for textures without PixelFormatView, `fl -1` with it. | XeMTL `fmtlist` (see below). An ANV-only fix would break the spec, so none was made. | Real Chrome 159 + patched XeMTL (dyld redirect, below): bloom "slow color clear" **1.7-2.5 ms → 0**. Replaced by fast "ccs color clear" plus a 0.95 ms MCS ambiguate. |
| b | MSAA depth clears are slow (bloom 2 x 4K 4x D24S8 per frame, 1.3-2.3 ms) | Not the "HiZ CCS WT + MSAA" hardware workaround, as v2 thought (`aux_used 8` = HIZ_CCS, not WT). It is `anv_image_hiz_clear_value()`: 0.0 for 2-plane images (D24S8/D32S8), a heuristic from Windows game benchmarks. Every XeMTL client clears to 1.0 (Metal default, GL/ANGLE default; all logged Chrome clears are 1.0). So each clear failed "depth clear value mismatch". | `ANV_DIAG_CLEAR`: `depth 3840x1762 s4 fmt 129 ... aux_used 8 val 1`. `ANV_TEST_HIZ1`: "slow depth/stencil clear" becomes "hiz + stencil clear". | ANV: 1.0 for all images (`patches/anv-v3-hiz-clear-1.patch`). Legal: the value is a free per-image constant that ANV uses everywhere through the same function. | 1.31-2.28 → **1.25-1.30 ms**. What remains (~0.63 ms per clear) is the stencil plane: STC_CCS has no fast clear on Gfx12.5 (ANV asserts !clear_supported). No legal cheaper path was found. |
| c | ANGLE's MSAA resolve draw into the linear IOSurface (~2.9-3.5 ms) | Not the linear-write path. Forcing the v2 Tile4 shadow on this pass (`ANV_TEST_LS_MIN=0`): resolve 2.87 → 2.62 ms, but it adds 2 copies = 2.9 ms. The draw reads 4x MSAA (108 MB/frame) and is bandwidth-bound (~47 GB/s effective). | INTEL_MEASURE `x-ls0` vs `x-base` | Not fixed. The only lever left is for XeMTL to resolve with blorp (MCS-aware) instead of ANGLE's shader. That would be a large XeMTL change. | - |
| d | MotionMark Images | On core17 it is stable (Chrome 159, user flags: 468-567, ±1-5 %). Kernel: the pool serves only 13 % of fresh pages in Images: 42.7k pages dropped because the 128 MB cap was full. Total get_pages is only ~300 ms per 40 s run, so this is not the limit. **New XeMTL defect:** `nvmtl_roots_add` keeps one NSMapTable entry per IOSurface. Once there are more than 4096 entries, it sweeps the whole map on EVERY texture-from-IOSurface creation. | `sample` of the GPU process: 376 of ~1970 busy main-thread samples in `nvmtl_roots_add`'s sweep loop. `surfroots` (new tool): 47 µs per texture at 4000 live surfaces, **487 µs at 4500, 1210 µs at 10000** (stock). | XeMTL `roots`: sweep only when count > max(4096, 2 x count left by the last sweep). Same pruning, amortized O(1). | Patched: 56 µs at 10000 surfaces, same RSS under 30000-surface churn (pruning still works). In Chrome Images: roots_add samples 376 → 5, GPU main thread idle 1499 → 1719 of 3472 samples. **The Images score did not change** (468 vs 488, run-to-run noise ±10 %). The renderer main thread (~110 % CPU, inside Chrome code) is what limits it. |

Also added (coordinator task): **XeMTL `icd`**, a per-app Vulkan ICD. If `XEMTL_ICD_LIB` is unset and the process's main
bundle id starts with a line of `/Library/GPUBundles/xemtl/icd-perf-apps` (installed with `com.google.Chrome`), the
process gets `/Library/GPUBundles/xemtl/libvulkan_intel_perf.dylib`. The Chrome GPU helper is `com.google.Chrome.helper`.
Every other process gets the stock ICD. The env variable still wins. XeMTL's own `access()` check still falls back to stock if the file is missing.

## Before / after (Chrome 159.0.8154.112, user flags `--enable-zero-copy --enable-gpu-rasterization --ignore-gpu-blocklist`, 1920x1024 @2x, local mirrors)

Configs (in matrix order):
- `v2` = installed cfe72216.
- `v3` = e0de2130.
- `v3fl` = diag build emulating v3 + fmtlist in ANV (`ANV_TEST_HIZ1/FMTLIST`; measurement only).
- `s2` = v2 + the *unpatched* XeMTL loaded through the redirect (control).
- `r2` = v2 + XeMTL roots.
- `a3` = v3 + XeMTL all.

GT clock varied 1050-2150 MHz (power-limited, `act` < `req`). Use the per-op GPU times, not fps, for a/b.

Bloom GPU ms/frame (INTEL_MEASURE; all GPU events / frames):

| config | GPU ms/frame | slow colour clear | depth clear | runs |
|---|---|---|---|---|
| v2 | 17.23 / 13.83 | 1.87 / 1.72 | slow 1.69 / 1.31 | mx |
| v3 | 16.67 / 13.64 | 1.95 / 1.76 | hiz 1.28 / 1.26 | mx |
| v3fl (emulated) | 12.81 / 11.91 | 0.83 / 0.78 (MSAA only) | hiz 1.26 / 1.25 | mx |
| s2 (control) | 20.77 / 21.07 | 2.02 / 2.46 | slow 1.91 / 2.28 | mz |
| a3 (real XeMTL all + v3) | 17.26 (GT 1050 MHz) | **0** | hiz 1.30 | mz |

- Bloom fps: v2 53.5/60.1, v3 53.1/59.6, v3fl 60.2/60.1 (vsync cap), a3 50.8 (GT 1050)/56.0.
- MotionMark (ramp, score). Suits is bimodal (~1150-1250 or ~1800) in *every* config. Nothing here moves outside the noise:

| | v2 | v3 | v3fl | s2 | r2 | a3 |
|---|---|---|---|---|---|---|
| Design | 472 / 461 / 475 | 510 / 503 / 463 | 497 / 278 / 469 | 503 / 472 | 488 / 434 | 419 / 508 |
| Suits | 1183 / 1856 / 1794 | 1555 / 1818 / 1162 | 1808 / 1248 / 1152 | 1243 / 1806 | 1251 / 1212 | 990 / 1209 |
| Images | 521 / 524 | 547 / 555 | 518 / 524 | 505 / 522 | 480 / 316* | 471 / 507 |

- Aquarium (30000 fish): v2 34.1/35.2, v3 36.2/36.1, v3fl 35.8/35.0, s2 35.1/37.4, r2 36.8/34.9, a3 36.9/37.2.
- Raw files: `measurements/matrix{1,2,3}.txt`, `m[xyz]-*`, `*.sum` (per-op), `x-*` (diag A/B), `img-*` (samples,
  counters), `tools/mmscores.sh PREFIX`.

Proven vs expected:
- PROVEN on hardware in real Chrome 159:
  - fmtlist removes the slow colour clears;
  - hiz-1.0 turns the depth clears into HiZ fast clears (stencil part left);
  - roots removes the sweep from the GPU main thread;
  - icd routes Chrome (no env) to the perf ICD: XeMTL log `vk: driver opened directly: .../libvulkan_intel_perf.dylib`
    in the GPU helper and the browser, with `XEMTL_ICD_LIB` unset, using a test-conf build.
- PROVEN in a harness: icd routing (listed/unlisted/no-bundle/blank/comment/CRLF/longer-prefix/env-wins), pixels.
- NOT proven: a MotionMark score gain. None of the four changes moved MotionMark outside the noise.
- NOT measured: fps gain at fixed GT clock. Bloom GPU time falls ~3-5 ms/frame with fmtlist + hiz, which matters
  when GPU-bound (below 60 fps, e.g. at GT ≤ 1500 MHz).

## How the real-Chrome XeMTL tests were done without installing
`tools/xemtlredir.dylib` (TEST ONLY) is injected with `DYLD_INSERT_LIBRARIES`. This works because AMFI is off here.
- It interposes `dlopen`, so Metal's load of `/Library/GPUBundles/XeMTLDriver.bundle/Contents/MacOS/XeMTLDriver` gets `XEMTL_REDIRECT=<staged copy>`.
- It also interposes `objc_copyClassNamesForImage`, `class_getImageName` and `dladdr`, so NSBundle/Metal still see the stock path. Without those, Metal never calls `initWithAcceleratorPort:` and Chrome falls back to software.
- `xemtl/out/XeMTLDriver.all-testconf` (not staged) reads the allowlist from `/private/tmp/claude-501/icd-apps`.

Chrome 159 networking: Playwright's own launch and CDP `page.goto` broke Chrome 159's network service (`net::ERR_INVALID_HANDLE`). Pages were not reachable either (example.com was). So:
- `tools/c159.sh` starts Chrome directly with the URL;
- `tools/cdpmm.mjs` attaches over raw CDP;
- benchmarks are served from local mirrors on 127.0.0.1:8765: `~/hackintosh/downloads/webbench-mirror-20261219`.
  - three.js bloom: crawled with `tools/crawl.py`;
  - MotionMark: GitHub WebKit/MotionMark main ("version development", not exactly 1.3.1);
  - Aquarium: WebGLSamples master.

## XeMTL patch details (`xemtl/tools/patch_xemtl_v3.py`, base 4acde32e, anchors checked)
- **icd**: the 5 `getenv("XEMTL_ICD_LIB")` calls in `nvmtl_vk_initialize` (0xc663c 0xc66c3 0xc682e 0xc6878 0xc6bc0) → cave A 0x132ea0.
  - `icd_cave.s`: getenv; else CFBundleGetIdentifier(CFBundleGetMainBundle()), then fopen/fgets the allowlist.
  - Matching: trailing whitespace/CR stripped, `#` and empty lines skipped, strncmp prefix match.
  - It calls only existing stubs and uses no writable globals. Strings at 0x132cb0.
  - The allowlist is read once per process at Vulkan init. The Chrome GPU sandbox allows reads under /Library/GPUBundles.
- **fmtlist**:
  - cave C 0x132d60 at `newTextureWithDescriptor:`+0x725: same shaderWrite stack argument; if `desc.usage` lacks PixelFormatView (0x10), 'FMTL' goes in its unused high dword (typed only does `cmpl $0,0x10(%rbp)`).
  - cave B 0x132d40 at `nvmtl_vk_image_create_typed`+0x4f1: the list is used if `ws_fl` (WindowServer: unchanged) or the marker is present.
  - Heaps, IOSurfaces, MSAA and internal images never carry the marker.
- **roots**:
  - cave D 0x132da0 at 0xb3df: sweep if count > max(4096, T).
  - cave E 0x132dc0 at 0xb6b5: T = 2 x count after the sweep.
  - T is at 0x2c1f00 (zero-fill __DATA slack past `__common`, unreferenced). It is only accessed under `g_po_mu`.
- Reproducible: the patcher on 4acde32e + `codesign -f -s -` gives the same hashes every time (icd/fmtlist were rebuilt and matched):
  - icd 3ea7a9e9;
  - fmtlist 8f252fbb;
  - roots a4770c96;
  - all 4079b75a.

## Tests (no sudo, nothing installed)
- `bash install-gpu-shader-v3.sh pretest` → TEST PASSED (`measurements/pretest-anv-v3.txt`).
  - Checks: bigreuse 3 sizes, drawbench 4 modes (+2 with shadow off), planebench, rtest, linclr with shadow on/off, and the new `fltest`.
  - fltest pixels: BGRA8/RGBA8/RGBA16F non-zero clears read back and sampled, with/without PixelFormatView, through sRGB views.
  - fltest depth: D32S8/D24S8, 1x and 4x, cleared to 1.0/0.0/0.6, two-pass depth test plus resolve. Sampled depth after a clear-only pass for D32S8/D32/D24S8 at 1.0/0.0/0.25.
- `bash xemtl/install-xemtl-v3.sh pretest` → PRETEST PASSED for all 4 variants (`measurements/pretest-xemtl-v3.txt`).
  - Covers fltest, surfroots < 150 µs, and ICD routing. Before install only "stock for everyone" can be checked; positive routing was checked with the test-conf build.
- Screenshots with real Chrome 159 + XeMTL all + v3 render correctly: `measurements/{bloom,design,aquarium}-v3-all.png`.
- Reproducible ANV: `tools/make-tree.sh` (v2 tree + hiz patch) + `../tools/build.sh`. Two fresh trees (rA, rB) and a clean dev build all give **e0de21303ae03d7f57aace52606c781e5777331c12090b29f8a1b2ce2344b36f**. The v2 gate rebuilt cfe72216 first.

## Install (user; one change per boot/relaunch)
```
V=~/hackintosh/usb/gpu-shader-20261219/v3
bash $V/install-gpu-shader-v3.sh pretest && sudo bash $V/install-gpu-shader-v3.sh install   # ANV v3, Chrome relaunch only
bash $V/xemtl/install-xemtl-v3.sh pretest
sudo bash $V/xemtl/install-xemtl-v3.sh install icd      # 1st: Chrome uses the perf ICD without --env (Cmd-Q, start normally)
sudo bash $V/xemtl/install-xemtl-v3.sh install all      # later: + fmtlist + roots (new processes now, WindowServer after reboot)
bash $V/xemtl/install-xemtl-v3.sh status                # Chrome GPU process should map libvulkan_intel_perf.dylib
```
Verify:
- bloom stays correct, with no stale or odd-coloured clears in Chrome UI or WebGL;
- `status` shows the perf lib in the Chrome GPU process;
- Finder/WindowServer keep the stock ICD.

## Rollback
- ANV: `sudo bash install-gpu-shader-v3.sh restore` (cfe72216 back).
- XeMTL: `sudo bash xemtl/install-xemtl-v3.sh restore` (4acde32e back, icd-perf-apps removed). Then relaunch Chrome, and reboot if WindowServer loaded the patched driver.
- If WindowServer fails after a reboot: boot OCSAFE, run the restore line, reboot.
- Per-app ICD only: delete or edit `/Library/GPUBundles/xemtl/icd-perf-apps` (no reinstall).

## Risks
- fmtlist trusts Metal's rule that, without PixelFormatView, views differ only in sRGB-ness. An app that breaks it (Metal validation would reject it) could see wrong clear colours. XeMTL-internal views of such textures were not audited one by one. WindowServer has run with the same lists for all its typed textures since v16.
- roots keeps up to 2x the live IOSurface entries (empty weak tables) between sweeps. Measured RSS is unchanged.
- icd: every process whose bundle id starts with an allowlist line gets the perf ICD, including Chrome's browser process (it opens Metal too). `com.google.Chrome` also matches e.g. `com.google.ChromeRemoteDesktop*` if installed.

## Not done
- (c) needs a blorp-based resolve in XeMTL.
- MSAA colour images (XeMTL `image_create_ms_full`) still get no list. The emulation showed a +1 ms slower resolve after MCS any-colour clears, so the net gain was unclear (~0.4 ms).
- Pool cap: the 128 MB cap drops 42.7k pages per Images run. The kernel time is small, so it was left alone.
- core17 counter seen in passing: "thread shadows: lookups over 8 probes 35M". The new hash still gets long probes. Look into it in the kernel work.

## Files
- `lib/` (e0de2130 + libdrm copy).
- `install-gpu-shader-v3.sh`.
- `patches/anv-v3-hiz-clear-1.patch`, `patches/diag-v3-measure-only.patch` (ANV_DIAG_*, ANV_TEST_HIZ1/FMTLIST/LS_MIN; never staged).
- `xemtl/{bin,tools,install-xemtl-v3.sh,icd-perf-apps}`.
- `tools/` (c159.sh, cdpmm.mjs, bloomgpu.sh, matrix.sh, mmscores.sh, crawl.py, xemtlredir.{c,dylib}, make-tree.sh).
- Sources:
  - `~/hackintosh/src/gpu-shader-v3/{dev,rA,rB,diag}`;
  - XeMTL work in `~/hackintosh/src/gpu-shader-v3/xemtl`;
  - tests in `~/hackintosh/src/gpu-shader-v3/test`.
