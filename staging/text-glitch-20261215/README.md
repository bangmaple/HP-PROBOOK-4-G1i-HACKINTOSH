# text-glitch-20261215: stale / half-drawn text in WindowServer (XeMTLDriver d7b6dcaa)

**Status:** root cause found and reproduced; binary fix staged and tested in a harness process. Nothing is installed.

## Symptom

- Text looks half-drawn or garbled, most visibly while scrolling in System Information (System Report).
- It stays that way until the row is redrawn, for example by selecting it.
- Screenshots show it, so the problem is in the composited image.

## Root cause (proven)

**1. WindowServer only sends `didModifyData`, and XeMTL drops it**

- Core Animation in WindowServer draws small layer images (text cells, icons) from the client's memory without a copy:
  - `CA::OGL::MetalContext::copy_image_to_texture` checks `supportsBufferlessClientStorageTexture`. XeMTLDevice inherits YES.
  - It then calls `-[MTLIOAccelDevice newTiledTextureWithBytesNoCopy:…]`.
  - That calls `[[XeMTLBuffer alloc] initStandinWithDevice:bytesNoCopy:…]` and then `-newTiledTextureWithDescriptor:…`.
  - CA marks the resulting image as zero-copy (`MetalImage+0x7c |= 2`).
- When the app redraws those bytes in place, `CA::OGL::MetalContext::update_image` sends only `-[MTLTexture didModifyData]`. SkyLight's `MetalTiledBacking::RenderToDestination` does the same.
  - Found with a selector-reference scan plus lldb disassembly of QuartzCore and SkyLight.
  - Apple's `-[MTLIOAccelTexture didModifyData]` marks the resource as CPU-modified.
- XeMTLTexture has no such method. The forwarder logs `SPI-STUB -[XeMTLTexture didModifyData] … NOT IMPLEMENTED` and drops it.
- This boot, `/private/tmp/xemtl.log` already shows call **#1000** from WindowServer: at least 1000 image updates were thrown away.

**2. The driver's GPU copy of those bytes is never refreshed**

- **Images up to 1 MiB:** `initStandin` takes the "stand-in pool" path at 0x2aaf2. It copies the bytes once into a buffer of its own and keeps **no pointer** to the caller's bytes (`_hostPtr` stays 0), so nothing can ever refresh it.
- **Larger images:** WindowServer maps client memory read-only, so `newBufferWithBytesNoCopy` cannot import it. It makes a copy and sets `_hostPtr`, and `_nvmtl_range_is_readonly` sets `+0x138`.
  - Honor's "read-only no-copy skip" then leaves that buffer out of every submission's re-copy.
  - Only `-[MTLBuffer didModifyRange:]` clears `+0x138`, and CA does not call it on these buffers.

**Result:** the GPU keeps sampling the first snapshot of each image. Table rows that AppKit reuses while scrolling show stale or partly updated glyphs.

**Reproduced in this process** (`tools/castore.swift`, the same API calls as CA, with a read-only mapping standing in for WindowServer's view of the client's memory):

| case | after the client redraws and `didModifyData` is sent |
|---|---|
| d7b6dcaa, 128x32 (pool path) | STALE: 4096/4096 pixels |
| d7b6dcaa, 640x480 (copied read-only path) | STALE: 307200/307200 pixels |
| d7b6dcaa + `XEMTL_NO_STANDIN_POOL=1` | STALE (no hook) |
| this patch's exact bytes, written into the loaded driver: 128x32 and 640x480 read-only, 128x32 writable | GPU sees the NEW pixels |

With the patch, the forwarder's other paths still work: an unknown selector is still logged as SPI-STUB, and `didModifyData` sent to a buffer or to a plain texture is ignored.

**Why tests A and B could not help:**
- Test A (`pageoff-off`) changes IOSurface page-off.
- Test B (`asyncup-off`) changes the `replaceRegion` upload path.
- Neither touches client-storage stand-ins.
- Also note: logging out does not restart WindowServer on this machine. It was pid 204 from boot (20:28) through the 20:47 log-out/in. Flags that are read once per process need a reboot.

## The fix

The fix is in `tools/patch_xemtl_didmodify.py`. It changes 4 + 6 + 182 bytes and nothing else moves.

- **A. Skip the stand-in pool:** at 0x2aaf2, `lea rax,[r13-1]` becomes `jmp 0x2ab4e`. This is what `XEMTL_NO_STANDIN_POOL=1` does.
  - Every client-storage stand-in then goes through `newBufferWithBytesNoCopy`.
  - Writable memory is imported with no copy (always current).
  - Read-only memory is copied, remembers `_hostPtr`, and keeps the read-only flag, so it is never synced back out.
- **B. Implement `-[XeMTLTexture didModifyData]`:**
  - The `_nvfwd_forward` entry (0x84050) jumps to a stub in the zero padding at the end of `__TEXT` (0x132a80). The 422 patch uses 0x132a00-0x132a21.
  - For `didModifyData` on an XeMTLTexture, the stub calls `_nvmtl_buffer_sync_in(texture->_backBuf)` (or its parent's), which does `memcpy(stand-in, caller's bytes)`, then returns.
  - Every other selector replays the 6 overwritten bytes and continues into the original forwarder.

**Files**

| | sha256 |
|---|---|
| base (installed now) | `d7b6dcaa20380407212f72d3520aabc50a13b53eb26198853d4b01f43dc41b5b` |
| patched, before signing (reproducible: `python3 -I tools/patch_xemtl_didmodify.py <base> out`) | `8b34d3c880912af2288d78a9a52f39d6bed3eaafc304f691fc813b4937a070de` |
| `bundle/XeMTLDriver.bundle/Contents/MacOS/XeMTLDriver` | `11f3e8b31ed057e37b25b20835a406013239bb79d2b98407e2dc7ce670b4c051` |

- The staged file is ad-hoc signed (`codesign -f -s -` on a flat file named `XeMTLDriver`). The result is reproducible and matches the original: same Identifier, `hashes=422+2`, Sealed Resources none.
- The installed bundle is also ad-hoc signed. Only the executable changes; `air-runtime/` and the rest of the bundle are untouched.

## Install (one change, then reboot)

Install when you are at the machine, not over RustDesk. If WindowServer fails, remote access goes with it.

```
sudo bash ~/hackintosh/usb/text-glitch-20261215/install-didmodify.sh
```

Then **reboot into OCXE**.

**What the installer does**
- Checks that the installed driver is d7b6dcaa.
- Backs it up to `/var/db/hp-xegfx-honor/XeMTLDriver.pre-didmodify`.
- Installs the staged binary and verifies its signature.
- If the base is different, it patches that binary in place instead. The patcher refuses anything it does not recognize.

## Verify

- Run `bash ~/hackintosh/usb/text-glitch-20261215/install-didmodify.sh --status`. Expect "installed: PATCHED" and **0** `SPI-STUB -[XeMTLTexture didModifyData]` lines in this boot's xemtl.log. Before the fix there were 1000+.
- Scroll System Information > System Report (Hardware, Software, long tables) and the Power pane for a few minutes. Text should no longer be half-drawn.
- Watch WindowServer CPU in Activity Monitor. Today it is about 10-18 % at idle-ish use, and it should stay in that range (see costs below).

## Rollback

```
sudo bash ~/hackintosh/usb/text-glitch-20261215/install-didmodify.sh --restore
```

Then reboot.

**If WindowServer crash-loops** (black screen, or login looping back):
1. Boot the **"OpenCore"** (GOP) or **"OCSAFE"** entry. XeGfx stays dormant there, so XeMTLDriver is not used.
2. Run the `--restore` line in Terminal.
3. Reboot into OCXE.

If Remote Login (SSH) is on, the same `--restore` line works over SSH.

## Risks and costs

**Risks**
- **WindowServer crash:** the stub runs inside WindowServer. It was tested only in a harness process (same driver, same CA API path), not in WindowServer itself.
  - A fault there means a crash loop until rollback.
  - Its logic is small: a class check, two ivar loads, and a call into the driver's own `_nvmtl_buffer_sync_in`.
- **Never create `/private/tmp/xemtl-no-rohost`**, with this driver or the original.
  - It makes read-only stand-ins part of the sync-OUT list, and WindowServer then writes into client memory it can only read: SIGBUS.
  - With the pool skipped there are many more such stand-ins.
- **Tearing in one frame:** the `didModifyData` copy is synchronous. A frame already on the GPU may show one mixed frame, the same contract as Apple's drivers for client storage.
- **Writable but unimportable client memory** gets sync-in and sync-out at every submission. This was already true for images over 1 MiB, and now applies to small ones too. It is not expected in WindowServer, where client memory is read-only.

**Costs**
- Each in-place image update costs one memcpy of that image.
- Small images now take `newBufferWithBytesNoCopy`, which adds a `mach_vm_region` call and either a copy or a zero-copy userptr import, instead of the pool's plain memcpy.
- This is expected to be minor; WindowServer CPU above is the check.

## Side note from testing

- During the probes, one harness process (`castore`, pid 14237) imported a **file-backed** writable mapping and is now stuck in exit (state `E`).
- It is harmless and clears at the next reboot.
- Importing file-backed memory as a userptr seems to hang XeGfx teardown. Anonymous memory exits cleanly. No real app was seen doing this, but it is worth knowing for the kernel side.

## Every flag file / knob the driver reads (d7b6dcaa)

**How each kind is read**
- "periodic" = re-read about every 1 s (live, no restart).
- "once" = read once per process. WindowServer only re-reads it after a reboot.
- `/private/tmp` is wiped at boot. `org.hp.xegfx-tune` re-creates `xemtl-ws-nowait` and `xemtl-sync-app-surf`.
- Any `XEMTL_*` knob can also be set for all processes in `/Library/GPUBundles/xemtl/nvrm610.conf` (`KEY=VALUE` lines, `#` comments, read at driver load). The environment wins over the file.

| path | read | effect (inferred from code) |
|---|---|---|
| `/private/tmp/xemtl-ws-nowait` (`XEMTL_WS_NO_WAIT=1`) | periodic | WindowServer commit waits until scheduled, not completed (set by the tune daemon) |
| `/private/tmp/xemtl-sync-app-surf` (`XEMTL_SYNC_APP_SURFACE=1`) | periodic | apps (not WindowServer) wait at commit for command buffers that write IOSurfaces (I-119 bands; set by the tune daemon) |
| `/private/tmp/xemtl-no-flush-app-surf` (`XEMTL_FLUSH_APP_SURFACE=0`) | periodic | turns off the app-side flush of IOSurface writes |
| `/Library/GPUBundles/.xemtl-no-pageoff`, `/private/tmp/xemtl-no-pageoff` (`XEMTL_NO_PAGEOFF`) | periodic | WindowServer page-off (private GPU copies of IOSurfaces) off (test A) |
| `/Library/GPUBundles/.xemtl-pageoff-lazy`, `/private/tmp/xemtl-pageoff-lazy` | periodic | page-off copies made lazily instead of eagerly |
| `/private/tmp/xemtl-pageoff-fastclear` | once | page-off: new surfaces cleared instead of uploaded |
| `/private/tmp/xemtl-no-async-tex-upload` (`XEMTL_ASYNC_TEX_UPLOAD=0/1`) | once | async `replaceRegion` uploads (on by default in WindowServer only; test B) |
| `/private/tmp/xemtl-no-rohost` | periodic | turns off "read-only no-copy skip". **Do not use: WindowServer crashes (see above)** |
| `/private/tmp/xemtl-no-standin-pool` (`XEMTL_NO_STANDIN_POOL`) | once | skips the ≤1 MiB client-storage stand-in pool (= change A) |
| `/private/tmp/xemtl-no-host` | periodic | surface-in: no GPU copy straight from the IOSurface pages (staged CPU copy) |
| `/Library/GPUBundles/.xemtl-no-surfimport`, `/private/tmp/xemtl-no-surfimport` | periodic | no import of IOSurfaces by kernel memory ticket (selector 11) |
| `/private/tmp/xemtl-no-tile4` (`XEMTL_NO_TILE4`) | periodic | scanout surfaces stay linear (no Tile4 re-layout) |
| `/private/tmp/xemtl-no-ccs`, `/private/tmp/xemtl-noccs`, `/private/tmp/xemtl-ccs`, `/Library/GPUBundles/.xemtl-ccs` | periodic / once / once / once | render compression (CCS) off / off at init / opt-in |
| `/private/tmp/xemtl-no-uma` | periodic | device reports discrete (non-unified) memory |
| `/Library/GPUBundles/.xemtl-no-arena` | once | no arena for image memory binds |
| `/Library/GPUBundles/.xemtl-no-xres`, `/private/tmp/xemtl-no-xres-buf` | once | explicit residency for surface imports / buffers off |
| `/private/tmp/xemtl-no-dyn-ssbo` | once | dynamic SSBO slots off |
| `/private/tmp/xemtl-no-fastfullclear`, `/private/tmp/xemtl-no-fbcache` | once | render-pass fast full clear / framebuffer cache off |
| `/private/tmp/xemtl-no-fastset`, `/private/tmp/xemtl-no-setcopy` | once | descriptor-set snapshot fast path / dirty-set copy reuse off |
| `/private/tmp/xemtl-no-fmtlist` | once | no format list (mutable-format) images |
| `/private/tmp/xemtl-legacy-fetch` (`XEMTL_LEGACY_FETCH_MASK`) | once | framebuffer-fetch function-constant elision, legacy mode |
| `/private/tmp/xemtl-verbose` (`XEMTL_VERBOSE`) | once | log everything (by default only FAIL/REFUS/fault/missing/skipped/"ws late"/fc-cache lines reach the log) |
| `/private/tmp/xemtl-first-loss-enable`, `/private/tmp/xemtl-keep-drm-trace` | once | first-loss JSONL trace (`XEMTL_FIRST_LOSS_DIR`), keep DRM trace |
| `/private/tmp/xemtl-prof`, `xemtl-pstat`, `xemtl-pstat-on` | once | profiling / per-stage stats |
| `/private/tmp/xemtl-census.log`, `/private/tmp/xemtl-texcensus.txt` | output | composite census (every ~2 s), texture census dump |
| `/tmp/nvmtl-{trace-request,trace-big,trace-huge,trace-long,drawtime-request,passtime-request,texcensus-request,dump-request}` | periodic | one-shot trace and dump requests |
| `/tmp/nvmtl-noseed` | periodic | surface-out does not bump the IOSurface seed (experiment) |
| `/Library/GPUBundles/xemtl-allow.txt` (or `/Library/Extensions/…`) | once | process allow-list (`*` = all, `!name` = deny), today `WindowServer`, `*` |
| `/Library/GPUBundles/xemtl/enable-*` | — | video / sandbox opt-ins (not this driver's rendering) |

- Framebuffer fetch is off in WindowServer by default (`XEMTL_FBFETCH_WS=1` opts in).
- Logs: WindowServer writes `/private/tmp/xemtl.log`. Apps write `$TMPDIR/xemtl.log`, or `XEMTL_LOG_PATH`.

`xemtl-flag.sh` (tests A and B) stays here for reference; both tests are done and ruled out.
