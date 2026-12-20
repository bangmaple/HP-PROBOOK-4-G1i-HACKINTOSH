# btcoex3b (ForbiddenItlwm 0.7.1, marker forbidden-0.7.1-btcoex3b)

btcoex3 + one fix. Not installed by anything here; the user runs install.sh.

## Failing stage
Attach/firmware start, before any scan, association or DHCP. Boots 15:04:01 and 15:06:19 (btcoex3 installed 06:17) vs 15:08:33 (btcoex2, works):
- configd saw only the Ethernet attach; airportd looped `Apple80211GetIfListCopy ... exit -3903, ifCount[0]` (about 1200 lines); no en1.
- kernel (IO80211Family) `AirportItlwm::init` at 15:04:02.236, then `[IOPCIDevice::handleClose()] client AirportItlwm` at 15:04:04.823 and no `childPublished() child AirportItlwm`. 15:06 boot: init 15:06:20.184, handleClose 15:06:21.390.
- Working boot 15:08: en1 attached 15:08:35, child AirportItlwm published within 0.5 s.
- Driver XYLog lines are not in the unified log (no -itllog), so the exact stage is deduced from source plus the btcoex2 IORegistry: `ItlwmPnvmFragmented=1`, 2 chunks (1656 + 12060 bytes), `ItlwmPnvmNotifyStatus=327681`.
- That the 15:04 boot ran btcoex3 is inferred from install and rollback times; no log line shows the marker.

## Root cause
itlwm/hal_iwx/ItlIwx.cpp (iwx_read_pnvm, was line 4020): the merge of upstream's PNVM rewrite (18d9199, Meteor Lake) set
`fragmented = sc->sc_mtl && isset(capa, FRAGMENTED_PNVM_IMG)`. sc_mtl is only device 7E40. This machine is 7740 (BZ, bz-b0-gf-a0-92.ucode) and its firmware advertises FRAGMENTED_PNVM_IMG, so it reads `pnvm_base_addr` as a table of DMA addresses. btcoex2 had `sc_device_family >= IWX_DEVICE_FAMILY_BZ && capa`. With the merge, BZ got one contiguous PNVM blob at pnvm_base_addr, the firmware followed the bytes as addresses, PNVM_COMPLETE never came cleanly (2000 ms wait in iwx_load_pnvm, error propagates from iwx_load_firmware), attach failed and released the PCI device.

## Fix
`fragmented = (sc->sc_mtl || sc->sc_device_family >= IWX_DEVICE_FAMILY_BZ) && capa`. Upstream's table builder (iwx_pnvm_build_dma_table, 4096-aligned payloads) is used for BZ now. Commit b09ba4f (local). build.py marker bumped to btcoex3b.

## Binary
- ForbiddenItlwm sha256 de5c1b1cdb5490adac1ac492b8e0865945de4082b6d438be0cf67e296ab473fd. Two clean builds are byte-identical (bundle hash too).
- Proof the fix is compiled in: iwx_read_pnvm gains `cmpl $0x3, <sc_device_family>(%rbx)`; absent in btcoex3 (ce18d855). Marker string present once.
- kmutil print-diagnostics -p: dependencies OK; only "Invalid ownership (501:0)" and "Bad code signature", the same ownership errors btcoex3 shows for a user-owned copy (installed kexts are not checked this way here).

## Install (user, one change per boot)
`zsh install.sh status`, then `zsh install.sh kext` (refuses unless both profiles hold 12b7b3b2 or ce18d855), reboot. Rollback: `zsh rollback.sh <backup>` or `zsh rollback.sh btcoex2` (needs ../btcoex2 staged).

## Unproven
- Not booted. The log shows attach failure but not the PNVM stage itself; PNVM is the only BZ-relevant behaviour difference found in the merge (the only removed `sc_device_family` condition in the diff against btcoex2).
- New parser selects the PNVM section by the device's SKU (file holds 4 SKUs); btcoex2 used a different selection. SKU is not recorded anywhere in the btcoex2 IORegistry, so a SKU mismatch (NOT_FOUND) is possible; it would produce a PNVM-wait timeout again.
- If it still fails: boot with `-itllog` once and capture `log show --last 3m --predicate 'process=="kernel" && eventMessage CONTAINS "PNVM"'` plus `ioreg -l -w0 | grep -i ItlwmPnvm`.
