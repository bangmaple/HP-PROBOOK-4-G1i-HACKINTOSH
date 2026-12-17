# GPU clock on battery vs AC (2026-12-15) - staged, nothing installed

Goal: Arc 140T reaches the same clocks on battery as on AC without drawing more peak current than the battery can safely give.

## Measured (read-only, HWPFix 1.1.7, HPECWake 1.1.0, tune daemon profile "balanced", GT floor 1800 on both sources)
| | AC (earlier logs, 60 W USB-C) | Battery (today 18:3x-18:4x, 92-100 %, 12.3-12.6 V) |
|---|---|---|
| PL4: MSR 0x601 = MCHBAR 0x59B0 | 0x3C0 / 0x3F8 = **120 / 127 W** | 0x280 = **80 W** (lock=0) |
| PSys 0x65C | 139 / 140 W | 139 / 140 W (unchanged) |
| PL1/PL2 (MSR + MMIO) | 1024 W (HWPFix) | 1024 W (HWPFix) |
| GT under gpubench | act 1650-2250, ~1850 GFLOPS | act 950-1950 (mostly 1150-1500), **995-1290 GFLOPS** |
| SLPC request | 2250 | 2250 (req > act: SLPC is not the limiter) |
| 0x64F IA limit reasons | bit 8 mostly clear | bit 8 "other/EDP" set in ~half the samples; logged bit 24 always set |
| gpubench + 16-thread CPU load | - | GT unchanged (~1450 MHz, 995 GFLOPS) |

Raw captures: `measurements-20261215/`. Note: the EC reports battery current in coarse steps (2048/4096 mA), so the
battery watt values are rough. The AC row comes from HP-NOTES (12-14 23:15, 12-15 boots). Re-measure it on AC with
`./measure-gpu-dc.sh 20 0.5 --bench 10`.

## Root cause
**Proven**
- On unplug the HP firmware lowers **PL4 from 120/127 W to 80 W**, in both MSR 0x601 and its MCHBAR copy 0x59B0.
  PSys, PL1 and PL2 do not change on DC.
- The path: EC `_Q06` -> `UDTS(1,0)` -> `\_SB.PC00.TM06` -> `EC0.PT04(0x2D)`. On DC, `EC18()` returns 0 (ADP=0),
  so `PT04` issues **SW-SMI `GSWS(0xB3)`** ("battery"). On AC it issues 0xB1 or 0xB7. The DSDT and SSDTs contain no
  ACPI writer of 0x601/0x59B0, so the BIOS SMM handler for 0xB3 writes the 80 W. The DPTF tables (SSDT20 PPCC) are
  static and are not used on macOS.
- SLPC/GuC is not the cause: it requests 2250 MHz while the hardware delivers less. RP0 and max are 2250 on both
  sources. No SLPC "power profile" change would help.
- On battery, the IA limit reason is 0x64F bit 8 (EDP: PL4/PSys/IccMax). PSys (139 W) cannot be binding at ~25-50 W
  of battery draw. The only EDP input that changes between AC and DC is PL4.

**Speculative (the staged build proves or disproves it)**
- That the 80 W PL4 is what holds the GT at about 1150-1500 MHz. PL4 is enforced against predicted peak current,
  not measured power, which would explain throttling at a low real draw. The GT ceiling did not move with a
  16-thread CPU load, which fits a static Icc budget but does not prove it.
  1.1.8 reads `GT0_PERF_LIMIT_REASONS` directly (bit 8 = POWER_LIMIT_4 in i915). The runtime test below then
  raises PL4 and measures whether the GT clock follows.
- That the GT needs the full AC PL4. The battery budget below allows about 100 W on a full pack, which is between
  80 and 120 W. The test shows how much of the AC clock comes back at that value.

## Rejected alternatives
- **HPECWake re-replay of the AC tables after unplug.** On DC, `PT04` reads `EC18()` = 0 and sends 0xB3 again, so a
  replay rewrites 80 W. Faking 0xB1 would mean telling the BIOS that an adapter is present while on battery. Its
  side effects (charger and EC state) are unknown, so this was not built.
- **PSys change**: PSys is not binding and is unchanged on DC.
- **SLPC power-saving profile / RP1**: SLPC already requests the maximum.
- **Writing the AC value (120/127 W) on DC**: this exceeds the current that HP budgets for the battery (see below).

## The staged fix: ThinkBookHWPFix 1.1.8-hp
1.1.8 is 1.1.7 (92bb507c, the installed build, which rebuilds byte-identical) plus two additions:
1. **`debug.hphwp.edp`** (read-only, no sudo). It shows:
   - MSRs 0x601/0x603/0x606/0x615/0x638/0x63A/0x640/0x642/0x64F/0x65C/0x6B0/0x6B1/0x1B0/0x1B1/0x19C (`gp` = MSR not present);
   - package, IA, GT and PSys watts from the RAPL energy counters since the previous read;
   - **GT0_PERF_LIMIT_REASONS** (GPU BAR0 + 0x1381A8) and the media GT copy (+0x4B8030), read through an uncached
     read-only map;
   - an MCHBAR 0x5900-0x59FF dump, for diffing AC against DC;
   - the DC_PL4 state.

   Every read is done on the calling CPU, with no cross-call and no rendezvous.
2. **Opt-in battery PL4**: boot-arg `hphwp_dc_pl4=<40..120>` or runtime `sudo sysctl debug.hphwp.dc_pl4=<W>`.
   **Default off**: with no boot-arg and no sysctl write, 1.1.8 writes nothing that 1.1.7 does not.
   When it is on, a thread_call runs every 5 s:
   - It acts only while AppleSmartBattery says `ExternalConnected=No`, SoC >= 20 % (`hphwp_dc_minsoc`), battery
     temperature <= 45 C and voltage >= 10.5 V.
   - It only raises PL4: it writes only when the firmware's value is lower than the allowed value. It writes
     MSR 0x601 bits 12:0, plus MCHBAR 0x59B0 if that copy did not follow, and verifies both.
   - It never writes when bit 31 (lock) is set. The ceiling is 120 W, the lowest value HP's own firmware uses on AC,
     so the VR is sized for it.
   - Allowed value = min(target, 120, battery budget). It follows the battery voltage every 5 s.
   - If a guard trips, the budget falls to or below the firmware value, or the feature is turned off (`=-1`), it
     writes back the firmware value it saved.
   - On AC it never touches PL4: the firmware SMI owns it. After a replug or a wake, the firmware rewrites PL4 and
     the kext notices.
   - Status: `DC_PL4:` line in both `debug.hphwp.status` and `debug.hphwp.edp`.

## Battery safety analysis
- Pack: 3-cell Li-ion, design 4839 mAh. At about 11.55 V nominal that is about 56 Wh (HP RX03-class). 12.6 V full;
  under load near empty about 9.9 V (3.3 V/cell). The design voltage is inferred: `_BIX` takes BDV from the EC.
- HP's own DC PL4 of 80 W, with an 85 % VR efficiency and about 12 W for the rest of the platform, gives a peak
  battery current of **(80/0.85 + 12) / 9.9 V = about 10.7 A** near empty. HP's firmware already allows this much
  current from this pack.
- 1.1.8 keeps the peak current at or below that same **10.7 A** at the battery's present voltage:
  PL4(V) = (10.7 A x V - 12 W) x 0.85.

  | battery V | 12.6 | 12.3 | 11.55 | 11.0 | 10.5 | < 10.5 |
  |---|---|---|---|---|---|---|
  | allowed PL4 | 103 W | 101 W | 94 W | 89 W | 85 W | 80 W (firmware value restored) |

  It never draws more current than HP's design already draws near empty. It only uses the voltage headroom of a
  fuller pack, which also has lower internal resistance. With `hphwp_dc_imax=<mA>` (6000-10700) the budget can
  only be **lowered**.
- The AC value (127 W) on DC would mean about 13 A at a full pack and about 16 A near empty. That is above HP's
  budget and could trip the pack's over-current protection (sudden power-off), so it is not allowed.
- PL4 is a peak limit. Sustained draw stays set by PL1/PL2/thermals, as now. Battery runtime under GPU load drops
  roughly in proportion to the extra GT clock. Idle draw does not change.
- Residual risk: the 85 %/12 W model and the 9.9 V reference are estimates, not HP data. A pack trip would show as
  an instant power-off under load. If that ever happens, remove the boot-arg. The SoC and voltage guards exist to
  keep it away from a near-empty pack.

## Files and sha256
| file | sha256 |
|---|---|
| ThinkBookHWPFix.kext/Contents/MacOS/ThinkBookHWPFix (1.1.8, UUID 016556B5-4EDE-31DB-A976-B5AEAA8F74EB) | 83e340699de77a384983ab1cbf3d5b1906ef75a6eaf68e968c9705e705a84cf6 |
| ThinkBookHWPFix.kext/Contents/Info.plist (= src/Info.plist) | 90d90736f22ebbdaa9ab78c30ca37bb5e520a703277d11a8afaa4e7dbb37d174 |
| src/ThinkBookHWPFix.cpp | ad866b82b31fb4d2a23f61c565d8ccc87baea7bd413c172089f86c5c7ec19ce1 |
| src/build.sh | 44141c36ceee866b804c5c06482a9d91b7dac6b99c332962becdf1d136b1bf90 |
| measure-gpu-dc.sh (read-only sampler) | 7696708f0b262b8dd1d736cdc3a102a64715ae2723e8f7a544e60cc3e9da2274 |
| dc-pl4-test.sh (runtime A/B, sudo) | 66c2f75feb9b4463181b74a01ce10c46f9ea387c152a85360d5f8832197c3633 |

`src/hwpfix-1.1.7-to-1.1.8.diff` is the full source diff. Working copy: `~/hackintosh/src/gpu-dc/hwpfix-1.1.8`.
Build is reproducible: built twice, identical sha. The same script with 1.1.7 source gives 92bb507c (installed).
```
cd ~/hackintosh/usb/gpu-dc-20261215/src && OUT_DIR=/tmp/h118 MAC_KERNEL_SDK=~/hackintosh/src/S0ixStandby/MacKernelSDK \
  LILU_DIR=~/hackintosh/src/S0ixStandby/Lilu/Lilu bash build.sh     # Lilu 05001c3
```

## Install and test (one change per boot)
**Step 1: install 1.1.8 without any new boot-arg.** It behaves exactly like 1.1.7 and adds only telemetry.
```
B=~/hackintosh/usb/cpu-freq/hwpfix-1.1.7-installed-backup-$(date +%Y%m%d-%H%M%S); mkdir -p $B
cp -R /Volumes/OCBOOT/EFI/OC/Kexts/ThinkBookHWPFix.kext $B/
for P in OC OCXE; do rm -rf /Volumes/OCBOOT/EFI/$P/Kexts/ThinkBookHWPFix.kext; \
  cp -R ~/hackintosh/usb/gpu-dc-20261215/ThinkBookHWPFix.kext /Volumes/OCBOOT/EFI/$P/Kexts/; \
  shasum -a 256 /Volumes/OCBOOT/EFI/$P/Kexts/ThinkBookHWPFix.kext/Contents/MacOS/ThinkBookHWPFix | cut -c1-8; \
  ~/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate /Volumes/OCBOOT/EFI/$P/config.plist | tail -1; done   # expect 83e34069 x2
```
Reboot. Then verify:
- `sysctl debug.hphwp.version` should give 118.
- `sysctl debug.hphwp.status | grep DC_PL4` should show `target=-1 ... writes=0`.
- Record the AC and DC telemetry:
  - `sysctl debug.hphwp.edp; sleep 1; sysctl debug.hphwp.edp`
  - on AC: `./measure-gpu-dc.sh 20 0.5 --bench 10`
  - unplug, then the same two commands again.

  Check the `GT0_PERF_LIMIT_REASONS` bits and the MCHBAR diff.

**Step 2: runtime proof on battery** (no reboot, nothing persists): `sudo zsh ~/hackintosh/usb/gpu-dc-20261215/dc-pl4-test.sh`.
It runs baseline, then `dc_pl4=120` (capped by the budget to about 100 W), then restores and verifies.
- GT act/GFLOPS rises toward the AC numbers and GT0 bit 8 clears: **PL4 is proven to be the cause**. Go to step 3.
- No change: PL4 is disproven. Send the `edp` output: the MCHBAR diff and the GT reasons show the real limiter.

**Step 3 (only if step 2 helped): persist.** Append `hphwp_dc_pl4=120` to boot-args in OC and OCXE. Back up the
config first and keep `boot-args` in NVRAM Delete.
```
for P in OC OCXE; do C=/Volumes/OCBOOT/EFI/$P/config.plist; cp $C ~/hackintosh/backups/config-$P-predcpl4-$(date +%Y%m%d-%H%M%S).plist; \
python3 -I -c 'import plistlib,sys;p=sys.argv[1];d=plistlib.load(open(p,"rb"));n=d["NVRAM"]["Add"]["7C436110-AB2A-4BBB-A880-FE41995C9F82"];a=n["boot-args"].split();\
a=[x for x in a if not x.startswith("hphwp_dc_pl4=")]+["hphwp_dc_pl4=120"];n["boot-args"]=" ".join(a);plistlib.dump(d,open(p,"wb"))' $C; \
~/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate $C | tail -1; done
```
Then verify on battery after the reboot: `sysctl debug.hphwp.status | grep DC_PL4` should show `applied=1`,
`allowed=` about 100 W and `writes>=1`. The `./measure-gpu-dc.sh` GT act should be close to AC.

## Rollback
- Runtime: `sudo sysctl debug.hphwp.dc_pl4=-1` restores the firmware's 80 W at once. Replugging AC also resets it.
- Persistent: remove `hphwp_dc_pl4=...` from boot-args (restore the `backups/config-*-predcpl4-*` file).
- Kext: copy the backed-up 1.1.7 (`hwpfix-1.1.7-installed-backup-*`, sha 92bb507c) back into OC and OCXE.
- Emergency: boot-arg `-arlhwpoff` disables the whole kext.
