# Intel NPU on macOS: feasibility study and IntelNPUPoL 0.1.1 (2026-12-15)

Machine: HP ProBook 4 G1i, Core Ultra 7 255H (Arrow Lake-H), macOS 26.7.3 (25G342), OpenCore.
Status: **0.1.1 built, reproducible, not yet tested on hardware.** You install it.

## 0. Changelog

### 0.1.1 (fixes the 0.1.0 panic)
- **0.1.0 panicked** with `npupol=1` (boots 18:22 and 18:23):
  - Panic string: `Trying to change a collection in the registry @OSCollection.cpp:70`.
  - Backtrace: `IntelNPUPoL::logf` → `OSArray::setObject`, called from `hwInit` → `bootSequence` → `bootWork` (thread_call).
  - Reports: `/Library/Logs/DiagnosticReports/Kernel-2026-12-15-182216.panic` and `-182353.panic`.
- **Root cause (proven):**
  - `logf()` appended to the `OSArray` that it had already published with `setProperty("NPU-Log", fLog)`. The first append after `start()` panicked.
  - The return address (hwInit+0x1ea) is the call to the "fuses: …" log line.
- **Fix:**
  - `fLog` is now private and never published. Each log line publishes a fresh `OSArray::withArray()` snapshot.
  - I checked every other `setProperty` call. They all pass freshly created numbers, strings or booleans. Nothing calls `getProperty` or mutates a registry-owned object.
- **How far 0.1.0 got before the panic:**
  1. Mapped BAR0 and BAR4.
  2. Enabled PCI memory space and cleared DEVSTA.
  3. Read the buttress fuse, status and D0i3 registers.
  4. Panicked. There were **no buttress or IP writes, no power-up, no workpoint request, no bus mastering, no DMA and no firmware boot**, so the NPU was never powered up or booted.
  - The fuse reads did not return all-ones, because the all-ones check returns before that log line. So BAR4 is live in macOS, but the values were never published.
  - The unified log kept no NPUPoL lines from those boots.
- The 0.1.0 kext is kept only for reference, in `old-0.1.0-PANICS/`. **Do not install it.**

## 1. Verdict

- **Proof of life (boot the NPU firmware, handshake, heartbeat): feasible.** A kext that does this is staged here, untested.
- **"Like Linux" (run real models on the NPU from macOS): technically possible, poor value.** It needs a full kernel driver, a port of Intel's user-mode driver, the NPU compiler and OpenVINO, and none of those exist for macOS. Estimate: 3–6 months for one experienced person.
- **What you would gain:** a ~11–13 TOPS INT8 accelerator that **only OpenVINO-based programs you build yourself** could use. No macOS app (Core ML, Apple Intelligence, Photos, FaceTime/Studio effects) can use a third-party accelerator. On this chip the NPU is slower than the Arc 140T iGPU and often no faster than the CPU for LLMs. Its only real advantage is lower power (~7 W).

## 2. Findings on this machine (read-only checks)

| Item | Value |
|---|---|
| PCI | `VPU0@B`, 00:0B.0, **8086:7D1D** rev 05, subsys 103C:8DEA, class 0x120000 |
| Generation | 7D1D is the **Meteor Lake NPU (ivpu `IVPU_HW_IP_37XX`, MTL buttress)**. It is not 40xx/50xx. Linux treats ARL-H exactly like MTL (`PCI_DEVICE_ID_MTL 0x7d1d`). ARL-S is 0xAD1D, also 37xx. |
| BAR0 (RegV) | 0x40_1000_0000, 128 MiB |
| BAR4 (RegB, buttress) | 0x40_1929_2000, 4 KiB |
| macOS state | IOPCIDevice registered, no driver attached, IOPowerManagement CurrentPowerState 2, MSI capable, ATS capability present |
| ACPI | `\_SB.PC00.VPU0`, `_ADR 0x000B0000`, no _DSM/_PSx methods (dsdt.dsl line 11633) |
| IOMMU | `DisableIoMapper=true` (no VT-d mapper), so bus address = physical address. RAM is 32 GB, below the NPU's 38-bit DMA limit. |
| Firmware | `intel/vpu/vpu_37xx_v1.bin`, linux-firmware e2d522c0, 2,436,260 bytes, sha256 `5e9e0460…55d8aa`, version `20261028*MTL_CLIENT_SILICON-NVR+NN-deployment*743046b…`, boot API 3.39, JSM API 3.43, entry 0x84803000, runtime 64 MiB at 0x84800000 |

## 3. Research summary (sources, as of 2026-12)

- **Linux ivpu** (torvalds/linux 741be8d2, `drivers/accel/ivpu`, GPL-2.0), boot flow for 37xx:
  1. `ivpu_pci_init` maps BAR0/BAR4 and sets a 38-bit DMA mask.
  2. `ivpu_hw_init` reads the buttress fuses.
  3. `ivpu_hw_power_up`: workpoint request to PUNIT, D0i3 exit, host-SS reset clear, power island, AXI and NOC handshakes.
  4. `ivpu_mmu_init`: an SMMUv3-like IOMMU inside the NPU, with a stream table (SID 0/3), a 256-entry CD table, cmd/event queues and 4-level 4K page tables.
  5. Global context SSID 0 and reserved context SSID 1.
  6. `ivpu_fw_init`: the firmware runtime BO (64 MiB) at fixed NPU VA 0x84802000, boot params at 0x84800000, log buffers and the SHAVE NN region at 0x180000000.
  7. `ivpu_ipc_init`: 16K tx and 16K rx in the global range at 0x90000000.
  8. `ivpu_boot`: boot params, image copy, `snoop_disable`, `tbu_mmu_enable`, `soc_cpu_boot_37xx` (LEON reset vector, `LOADING_ADDRESS_LO = entry>>9 | DONE`).
  9. `ivpu_wait_for_ready` waits for an IPC message on channel 0x3FF with data 0x424F4F54 ("BOOT").
  10. JSM messages (`vpu_jsm_api.h`, MIT) then flow through the IPC FIFO. Jobs go through doorbells and command queues, in OS or HW scheduling mode. Runtime PM uses D0i3 and warm boot.
  - https://github.com/torvalds/linux/tree/master/drivers/accel/ivpu
- **User-mode driver**: intel/linux-npu-driver v1.39.1 (2026-11-19), MIT. It provides the Level Zero UMD `libze_intel_npu.so` and the driver compiler `libnpu_driver_compiler.so`. It talks to the kernel only through `/dev/accel/accel0`:
  - DRM VERSION/GET_CAP/GEM_CLOSE/PRIME.
  - The ivpu ioctls GET/SET_PARAM, BO_CREATE(_FROM_USERPTR), BO_INFO, BO_WAIT, SUBMIT, CMDQ_CREATE/SUBMIT/DESTROY and METRIC_STREAMER_*.
  - Plus mmap and sysfs readlink.
  - Linux only; Windows uses Intel's separate closed driver. MTL is still a verified platform.
  - https://github.com/intel/linux-npu-driver, https://github.com/intel/linux-npu-driver/releases/tag/v1.39.1, https://github.com/intel/linux-npu-driver/blob/main/umd/vpu_driver/source/os_interface/vpu_driver_api.cpp
- **NPU compiler**: openvinotoolkit/npu_compiler, **open source, Apache-2.0**, MLIR based. Builds on Linux (GCC ≥11.4 or Clang ≥17) and Windows (MSVC). **macOS is not supported.** NPU3720 is still a target. OpenVINO ≥2026.1 falls back to the driver's compiler on 3720.
  - https://github.com/openvinotoolkit/npu_compiler, https://github.com/openvinotoolkit/npu_compiler/blob/develop/guides/how_to_build.md, https://docs.openvino.ai/2026/openvino-workflow/running-inference/inference-devices-and-modes/npu-device.html
- **OpenVINO**:
  - `ENABLE_INTEL_NPU` is only on for x86_64 WIN32/LINUX/ANDROID.
  - NPU is only supported on Ubuntu and Windows 11.
  - **macOS x86_64 builds were deprecated in 2024.6 and removed in 2026.0**. macOS is CPU-only and arm64 only.
  - https://raw.githubusercontent.com/openvinotoolkit/openvino/master/cmake/features.cmake, https://docs.openvino.ai/2026/about-openvino/release-notes-openvino/system-requirements.html, https://newreleases.io/project/github/openvinotoolkit/openvino/release/2026.0.0
- **Programs that could use the NPU**:
  - llama.cpp OpenVINO backend: Linux/Windows, validated on LNL/PTL, not MTL. https://raw.githubusercontent.com/ggml-org/llama.cpp/HEAD/docs/backend/OPENVINO.md
  - ONNX Runtime OpenVINO EP with `device_type=NPU`: Linux/Windows. https://onnxruntime.ai/docs/execution-providers/OpenVINO-ExecutionProvider.html
  - Windows ML: through OpenVINO.
  - **Core ML cannot use it.** Core ML has no third-party accelerator interface (design fact, not separately sourced).
- **Firmware licence** `LICENSES/LICENSE.intel-vpu`:
  - Binary redistribution is allowed **unmodified** with the notice. No reverse engineering.
  - **The patent licence only covers use with OSI-licensed operating systems, so macOS is outside it.** Personal use is your call. Do not redistribute this kext publicly with the firmware inside without reading that clause.
  - https://kernel.googlesource.com/pub/scm/linux/kernel/git/firmware/linux-firmware.git/+/refs/heads/main/LICENSES/LICENSE.intel-vpu
- **Other ports**: none found for FreeBSD, macOS or hackintosh. Windows has only Intel's closed driver. This search was not exhaustive.
- **Performance**:
  - MTL NPU: ~9.5 INT8 TOPS theoretical. 1.35 TFLOPS was measured in FP16 matmul. The iGPU was 62–261 % faster in SD1.5, while the NPU drew ~7 W versus ~20 W. https://chipsandcheese.com/p/intel-meteor-lakes-npu
  - ARL-H: Intel quotes NPU 13 TOPS versus Arc 140T 77 TOPS. https://www.notebookcheck.net/Intel-Arrow-Lake-H-CPU-Analysis-Core-Ultra-200H-Makes-Lunar-Lake-Almost-Redundant.959328.0.html
  - Small LLM (anecdotal, 155U): ~9 tok/s on the NPU versus ~22 tok/s with CPU llama.cpp. https://dev.to/mr1azl/i-tried-running-llms-on-intels-npu-heres-what-actually-happened-5h17

## 4. Plan for full support, with effort per piece

| Piece | What | Effort |
|---|---|---|
| A. PoL kext | power up, MMU, fw boot, IPC heartbeat (**this package**) | done (untested). 1–3 test boots to debug |
| B. Full KMD | MSI IRQ + IPC thread, user contexts (SSID 2+), BO alloc/mmap, userptr, OS-sched job submission (doorbell + cmdq, JSM register_db), job-done IPC, TDR/recovery, D0i3/runtime PM + warm boot, sleep/wake, IOUserClient replacing ~15 ioctls | 4–8 weeks |
| C. UMD port | linux-npu-driver (MIT, C++): replace the DRM fd, ioctl, mmap and sysfs layer with IOKit calls, port the Level Zero loader to macOS (unverified) | 2–4 weeks |
| D. Compiler | build npu_compiler (LLVM/MLIR + OpenVINO tree) on macOS x86_64 (unsupported), **or** compile models to blobs on Linux and import the precompiled blobs | 1–3 weeks, or ~0 with the Linux-blob shortcut |
| E. OpenVINO | source build for macOS x86_64 (dropped in 2026.0) with ENABLE_INTEL_NPU forced, NPU plugin against the ported Level Zero | 2–4 weeks |
| F. Apps | ONNX Runtime OpenVINO EP / OpenVINO GenAI / llama.cpp OpenVINO backend rebuilt for macOS | 1–2 weeks |

The total is about 3–6 months. The result serves only OpenVINO programs that you compile yourself. The Arc 140T under XeGfx would be the faster target for the same work, but OpenVINO's GPU plugin is not available on macOS either.

## 5. The staged kext: IntelNPUPoL 0.1.1

### What it does (only when boot-arg `npupol` is set)
1. Without `npupol=1|2`, `probe()` returns NULL: no claim and no register access. `-npupoloff` also forces this.
2. When armed, it waits `npupoldelay` seconds (default 20, max 600) after boot, then runs on a thread_call.
3. It runs the Linux 37xx boot path step by step:
   - PCI: report PMCSR (abort unless D0), map BAR0/BAR4, clear DEVSTA like Linux, enable memory space.
   - Buttress: fuses, workpoint, D0i3 exit, host SS, power island, AXI and NOC handshakes.
   - Bus mastering enabled, then the NPU MMU (stream table, CD table, queues, CR0 sequence), the reserved context and the global page tables.
   - Firmware buffers at the addresses in the firmware header, boot params (OS scheduling mode), image copy.
   - LEON boot, then polled wait for the "BOOT" IPC message (1 s).
4. It sends `VPU_JSM_MSG_QUERY_ENGINE_HB` twice, 1 s apart.
5. Results are published as ioreg properties (`NPU-*`).
6. **Mode 1** (`npupol=1`) then powers the NPU down: IP reset, workpoint 0, D0i3, bus master off, buffers freed.
   **Mode 2** (`npupol=2`) keeps the firmware running with a heartbeat every 10 s. It tears down on system sleep, shutdown and unload, and does not restart after wake.
7. Interrupts are never enabled (no MSI, ICB masks untouched); everything is polled. No IOUserClient yet.

### Coherency
CPU writes go through `clflush` + `mfence`, and CPU reads of NPU-written IPC data are preceded by `clflush`. Page-table and firmware buffers use Linux's default non-snooped path.
`npupolsnoop=1` switches to Linux's `force_snoop` semantics instead: LLC_COHERENT PTEs and a snooped page-table walker.

### Firmware
The unmodified `vpu_37xx_v1.bin` is embedded with `.incbin` in `__TEXT,__const`. The build checks its sha256, and a byte-for-byte match inside the binary was verified at offset 0x6000. `LICENSE.intel-vpu` is in `Contents/Resources`.

### Files
- `IntelNPUPoL.kext`: build output.
- `npu-status.sh`: read-only status from ioreg.
- `src/IntelNPUPoL/`:
  - Full source with `build.sh` and `src/linux/UPSTREAM`, which records the Linux and linux-firmware commits.
  - The register headers are copied verbatim from ivpu; `#include <linux/bits.h>` was replaced by `compat.h`.

### Build (reproducible)
```
MAC_KERNEL_SDK=~/hackintosh/src/S0ixStandby/MacKernelSDK bash src/IntelNPUPoL/build.sh <outdir>
```
- MacKernelSDK commit 3f750085caa17ec3a7880f11c11bf4f48cd6a164, Apple clang 21.0.0, `-ffile-prefix-map`, `-no_uuid`.
- Two builds into different directories gave identical hashes:
  - `Contents/MacOS/IntelNPUPoL` (0.1.1): `00d21eab9da413fb5926c3ccafeff1f6419886014ec0d59e6f64ff04553d4298`
  - `Contents/Info.plist` (0.1.1): `8787e838921e4bdcba63a88a836574e092dde2712061f37d5ce5814f8377e7ba`
  - 0.1.0 had executable `5b8c3d70…` (panics, do not use).
- Undefined symbols are standard IOKit, libkern and mach KPIs plus `PE_parse_boot_argn` and thread_call. `kextlibs` cannot resolve KPIs on Tahoe here, so the OSBundleLibraries list mirrors S0ixStandby's working set.
- The kext is not signed; it is meant for OpenCore injection.

## 6. Proven vs speculative

**Proven (read-only, offline):**
- The device ID and generation (37xx), BAR sizes, ACPI node and IOMMU state.
- The firmware header passes all `ivpu_fw_parse` checks.
- Struct sizes: `vpu_boot_params` = 4096, `vpu_jsm_msg` = 128, tx buffer = 192 with JSM at +64.
- The build is reproducible and the embedded firmware is byte-identical.

**Speculative (untested on hardware):**
- That the macOS-side PCI state (D0, after OC/BIOS) matches what ivpu expects.
- That the PUNIT honours the workpoint request without Intel's Windows/Linux platform glue.
- That the polled IPC FIFO works without the ICB IRQ enable.
- That non-snooped DMA with `clflush` is sufficient (fallback: `npupolsnoop=1`).
- That the firmware accepts OS scheduling mode with this API version. Linux would pick HW mode here, but its own `sched_mode=0` parameter documents OS mode as supported on 37xx.
- That idle and package C-states are unaffected after mode-1 power-down.

## 7. Risks
- It is a new kernel extension doing DMA. A wrong page-table or MMU setup could make the NPU write to the wrong physical memory. Mitigations:
  - All NPU DMA goes through the NPU's own MMU, which only maps our buffers.
  - Bus mastering is enabled only after power-up and disabled on every teardown.
  - If power-down is not confirmed, buffers are deliberately leaked rather than freed.
- Polls (up to 1.5 s each) run on a thread_call, not during early boot (20 s delay), and never with preemption disabled.
- It does not touch XeGfx, GPU or display (separate PCI function 00:0B.0). The only shared resource is the PUNIT workpoint mailbox for the NPU.
- Mode 2 may raise idle power or affect S0ix/sleep. Use mode 1 first.

## 8. Install (you do this; one change per boot)
1. Back up config.plist to `~/hackintosh/backups/`.
2. Copy the kext:
   ```
   cp -R ~/hackintosh/usb/npu-20261215/IntelNPUPoL.kext /Volumes/OCBOOT/EFI/OC/Kexts/
   ```
   Do the same for EFI/OCXE if you keep the profiles identical.
3. Add a Kernel→Add entry:
   - BundlePath `IntelNPUPoL.kext`
   - ExecutablePath `Contents/MacOS/IntelNPUPoL`
   - PlistPath `Contents/Info.plist`
   - Arch `x86_64`, MinKernel `22.0.0`, Enabled `true`
4. Run ocvalidate.
5. **Boot 1:** no boot-arg. Check that the kext is loaded but inert: `kmutil showloaded --list-only | grep -i npupol` shows it, and `npu-status.sh` says the instance is not present.
6. **Boot 2:** add `npupol=1` to boot-args. About 25 s after login, run `zsh ~/hackintosh/usb/npu-20261215/npu-status.sh`.
   - Success looks like: `NPU-BootHandshake = Yes`, `NPU-HeartbeatAdvancing = Yes`, `NPU-State = "tested-and-powered-down"`, `NPU-PowerDownOk = Yes`, plus `NPU-FirmwareVersion`, `NPU-BootReadyMicroseconds` and `NPU-Heartbeat`.
   - Logs: `/usr/bin/log show --last 10m --predicate 'sender == "IntelNPUPoL"'` (or grep `NPUPoL:` in the kernel log).
7. Optional: on failure, try `npupol=1 npupolsnoop=1`. If that succeeds, try `npupol=2` to keep the NPU running.

## 9. Rollback
- Fastest: remove `npupol=…` from boot-args, or add `-npupoloff`. The kext stays loaded but inert.
- Full: set the Kernel→Add entry `Enabled=false` or delete it, and remove the kext from EFI/OC/Kexts.
- If boot breaks, use F9 and the OCSAFE entry. The kext acts 20 s after start, so a hang would come after login, not during boot.
