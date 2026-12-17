# fan-max-20261216: fan to max above 75 C, plus manual / curve fan control (HP ProBook 4 G1i, Tahoe 26.7.3)

**Status: 1.1.3 staged, NOT installed.** On 1.1.2 (installed, boot 20:32) the direct host write is ignored; see
section 0b. 1.1.3 = 1.1.2 + an opt-in experiment through HP's real WMI/SMI path. Its defaults are identical to 1.1.2.
Earlier: **1.1.2** 1.1.1 ran one boot on hardware (OCXE, `smchpfan=1` monitor, 12-16 18:43). It made
no EC writes, and the start gate refused control. That boot found three problems, all fixed in 1.1.2 (section 0).
Whether the EC follows a host target is still untested: mode 3 is the experiment.

## 0b. 1.1.2 hardware result and 1.1.3 (12-16 20:3x)
Result: `hpfan test` gave `fault: 100% write not verified (read back 0x43, want 0x36): control off`, writes 2, max
0x36 = 4556 rpm (GFSD estimate), CTCT rc 0xe00002c2 on both calls. FTGC stayed EC-driven (0x43/0x45) and FRDC stayed at
3562-3724 rpm. The fail-safe worked: control turned off and the EC was handed back.

- **The direct STMM 0x30 write does not reach the fan.** The read-back right after the write was the EC's own value.
  Either the EC treats RAM 0x2F as a status mirror and ignores host writes, or it needs a mode switch that the ASL
  does not contain.
- **Nothing in the ASL switches the EC to host fan control.** All users of every EC fan/thermal field were checked
  (`grep -w` over all tables):
  - FTGC is written only by STMM 0x23/0x30/0xAA. FRDC is only read.
  - THES/TFSE/TDST/TRER and F1SS..F3SS are read only by the diagnostics `GTMD` (0x48/0x5E).
  - MFAC/CFAN are written only by `KFCL/KSFS`, which have no callers.
  - FCDE, TMPO, HYST and TENA are never referenced.
  - The only other fan writer is Intel DTT's `\_SB.IETM.IMOK`, which runs `PNVO`/`PNVN` (ssdt20 4839/5015). It
    writes the fan-table index `AFAN` (EC 0x2D) from the "FANS" bits of the DTT OEM variable. On Windows this comes
    from HP's power slider/thermal profile. The meaning of its values is not in the AML. IMOK also changes the power
    slider, HGDM, the DTT ODVP and the NPLH/APLH power limits. Not used.
- **What remains invisible is SMM.** `WMPV` raises the HP software SMI first (`HSWS(0x80F3)`: KSSV=0x80F3, APM port
  SSCP=0xFF). SMM may handle command 0x28 itself, or put the EC into a test/host mode, before the ASL `STMM` runs.
  Our direct call skipped that step. Linux hp-wmi also issues every query through `WMPV`.
- **1.1.3 experiment (opt-in):**
  - `smchpfanprobe=1` (read-only, run once on the first tick) issues four WMI queries and prints their results in
    `debug.hpfan.status` under `probe:`:
    - `WMPV READ 0x28/08` (FTGC through SMM)
    - Linux hp-wmi `HPWMI_GM` 0x20008 type 0x10 (fan count) and 0x26 (max-fan get)
    - `READ 0x4C` (thermal profile)

    The ASL answers 3/4 ("unsupported") for the last three. An rc of 0 would prove that SMM implements them.
  - `smchpfanwmi=1` sends the same STMM 0x30 write through `WMPV` (SMI first) instead of directly. It also turns the
    probe on.
  - Everything else is unchanged: read-back verification, re-assert at most twice, then fault and hand back. EC auto
    is restored on sleep, shutdown and stop.
  - Offline (`tests/results-wmpv.txt`, acpiexec, no SMM, so the ASL fallback runs): the WMPV write gives FTGC 0x2C,
    then 0xFF, and the WMPV read returns 'PASS'. GM 0x10/0x26 come back 'FAIL' rc 3 and 0x4C 'FAIL' rc 4, cleanly
    with no AML error, on both table sets.
  - Risk: the SMI is the same one every HP WMI call raises, which Linux hp-wmi does on every HP laptop. What SMM does
    with a type-0x28 write is unknown, and the read-back is the only check. While SMM reports PVWS=4 (busy), WMPV
    keeps retrying every 25 ms, up to 0x8000 times (about 14 min worst case). That blocks only the fan workloop, but
    a sleep notification would wait for it.
- **CTCT rc 0xe00002c2 = kIOReturnBadArgument from both forms** (`"\_TZ.CTCT"` on WMIV and `"^CTCT"` on CPUZ).
  GFSD (GTMS 0x03) reads AMFR fine (81-82 % at about 3700 rpm, so AMFR is about 4550). So AMFR is readable, and the
  failure is in the call form. AppleACPIPlatform's `evaluateObject` evidently rejects path strings (backslash or
  caret); plain 4-character names such as GTMS, STMM and WMPV work, and so do OSNumber arguments elsewhere (e.g. _BCM).
  This no longer matters: 1.1.2+ writes raw counts and takes max RPM from the GFSD estimate.
- **Web:** no source shows manual fan control on ProBook/EliteBook G10/G11 under Linux. hp-wmi-sensors is read-only.
  hp-wmi fan control (pwm1 max/auto) exists only for Omen/Victus boards with the GM 0x20008 commands. HP does not
  support Linux fan tools. Sources: [kernel hp-wmi-sensors](https://docs.kernel.org/hwmon/hp-wmi-sensors.html),
  [LKML 2024 hp-wmi fan thread](https://lkml.iu.edu/hypermail/linux/kernel/2412.1/06996.html),
  [hp_acpi_fan (read-only)](https://github.com/cristianchelu/hp_acpi_fan),
  [HP forum, ProBook Linux fan control](https://h30434.www3.hp.com/t5/Business-Notebooks/Fan-Control-on-Linux/m-p/9711513),
  [Linux hp-wmi.c](https://github.com/torvalds/linux/blob/master/drivers/platform/x86/hp/hp-wmi.c).
- **Test 1.1.3** (one change per boot):
  1. `zsh install.sh kext`, then `zsh install.sh flag smchpfanprobe=1`, reboot, then `sysctl -n debug.hpfan.status`
     and read the `probe:` part. If `GM26 maxget ok`, SMM has the Omen-style max-fan command.
  2. `zsh install.sh flag smchpfanwmi=1`, reboot, then `hpfan test`. If the fault repeats with `write path WMPV (SMI)`,
     host fan control is **impossible on this EC/BIOS**. Then stay on `smchpfan=1` (monitor) or `bootarg 0`, and use
     section 7.
  3. `zsh install.sh flag -` removes the extra flag. Only one extra flag is kept at a time.

## 0. 1.1.2 changes after the first hardware boot (1.1.1 status 18:44)
`FTGC 0x43 ... FRDC 0x46 = 3511 rpm ... max 0x00 = 0 rpm, boot FTGC 0x51 ... fault: CTCT(100) eval failed`, then at 18:45
`FTGC 0x41 / FRDC 0x41`.
1. **FTGC is the EC's live target, not 0xFF at idle.** The EC writes it itself, and it tracks FRDC (0x51, 0x43, 0x41).
   - Fix: the start gate now accepts 0xFF *or* any valid count (0x10..0xF4).
   - Hand-back is still STMM writing FTGC = 0xFF. That is HP's own reset value (the STMM 0xAA path), and the EC
     overwrites it with its own target within a cycle. A restore now counts as OK if STMM succeeds and the read-back
     is 0xFF or any valid count.
   - If the EC also overwrites *our* target, the hold logic re-asserts twice, then faults
     (`EC keeps overriding FTGC`) and hands back. That answer is what mode 3 gives.
2. **`\_TZ.CTCT(100)` failed on macOS** (it worked in acpiexec), so max RPM was 0. The cause cannot be seen without a
   kernel trace; the 1.0.x IOLog lines are not in the unified log. Candidates: AppleACPIPlatform refusing the
   absolute / `^` path, or the `AMFR` read (SystemMemory 0x61E52000 field declared with `Lock`, the global lock).
   1.1.2 fixes it as follows:
   - writes use **STMM sub-command 0x30 (raw count)**, so neither CTCT nor AMFR is needed at write time. Proven in
     acpiexec, also with AMFR=0. The read-back must equal the count we wrote.
   - max RPM comes from, in order: the boot-arg `smchpfanmaxrpm=N` (2000..12000), CTCT(100), then an estimate of AMFR
     from GTMS 0x03 (GFSD = rpm*100/AMFR) and FRDC.
   - the CTCT return codes and the max-RPM source appear in `debug.hpfan.status` (e.g. `max 0x2c = 5585 rpm
     (CTCT(100); CTCT rc 0x0/0x0)`). If all three sources fail, control stays off with
     `no max rpm: CTCT rc .../..., GFSD n%`.
   - (`GFSD 0%` in 1.1.1 meant "never read": it was gated on a valid max.)
3. **The 105 C reading is not a decode error.** temp = TjMax (MSR 0x1A2 bits 23:16 = 0x69 = 105) - readout
   (MSR 0x1B1 bits 22:16). This is the same formula as Linux coretemp and SMCProcessor. The TCC offset (0x1A2
   bits 29:24 = 1) moves the throttle point, not the temperature. 0x1B1 is package scope, so the CPU it is read on
   does not matter. "max 105" was a real moment with readout 0 under the post-boot load. HWPFix's 0x880a0a82
   (95 C) was sampled at another moment. 1.1.2 prints the raw 0x1B1 and TjMax in the status so both can be compared
   directly.

Deliverable: **SMCHPSensors 1.1.3** (`smc/SMCHPSensors.kext`, binary sha256
`0731befc12b701668ab368736a79c31ee5a8323fa8c9fa4a45844c1f503397ce`, two identical builds; also identical when
built from this stage's `src/`; 1.1.2 = `7bda7d99`, 1.1.1 = `8691ef31`). It is the installed 1.0.1 (`dfc0d401`, rebuilt bit-identical from source first)
+ the kext-audit **1.0.2** change (`src/SMCHPSensors-1.0.2-cherry-picked.diff`; base+diff rebuilt = audit's
`7a8dd170` exactly): the 1 s sensor timer only runs while PSYS/VCAC/VG0C are read (stops 30 s after the last read,
restarts on read via thread_call; `-smchpalways` = old always-on timer) + the opt-in fan module (`src/SMCHPFan.inc`).
Without the boot-arg `smchpfan` it behaves like 1.0.2 and only adds an inert `debug.hpfan` node. The fan module's
2 s timer is separate: it runs only while fan mode >= 1 (or a restore is pending), mode 0 idles until a sysctl write,
and it is stopped across sleep. (1.1.0 `58c8b91f` was never shipped.)

## 1. How this HP controls its fan: evidence from the AML (`evidence/aml-excerpts.txt`)

| What | Where (acpi-dump/dsl) | Meaning |
|---|---|---|
| EC RAM fan registers | dsdt.dsl 48046-48077 (`ECRM` field, offset 0x22..) | 0x2D `AFAN`, 0x2E `FRDC`, 0x2F `FTGC`, 0x36/0x37 `FR2C`/`FT2C`, 0x38/0x39 `FR3C`/`FT3C` |
| tach math | `\_TZ.GFRM`/`GTRM` 64702-64800 | rpm = (0x3C000 + c/2) / c, so FRDC = measured fan-1 tach count and FTGC = target count |
| percent to count | `\_TZ.CTCT` 64808 | count = 0x3C000 / (pct*AMFR/100), clamped to <= 0xF4. `AMFR` = BIOS max RPM (GNVS `HPEC` region 2578) |
| **set target** | `\_SB.WMIV.STMM` 6207 | `{0x23,1,pct}` sets FTGC = CTCT(pct), and `pct 0xFF` sets FTGC = 0xFF. `{0x30,n,c1..}` writes raw counts. `{0xAA}` "reset" sets FTGC/FT2C/FT3C = 0xFF (and zone temperature overrides to 0) |
| read back | `\_SB.WMIV.GTMS` 6354 | `{0x08}` byte 2 = FTGC, `{0x07}` byte 2 = FRDC, `{0x03}` = GFSD (% of AMFR) |
| WMI plumbing | `_WDG` 8271, `WMPV` 8412, `HVWP` 7309 | GUID 5FB7F034-2C63-45E9-BE91-3D44E2C707E4 (= Linux `HPWMI_BIOS_GUID`). Command 1/2 (read/write), type **0x28**, goes to GTMS/STMM. WMPV first triggers SMI `HSWS(0x80F3)`, and the ASL handlers run when SMM returns PVWS=3 |
| hand-back value 0xFF | STMM 0xAA path, TSTV defaults 0xFF, CTCT clamp <= 0xF4, WQBI 65764 | 0xFF is never a computed target (valid 0x10..0xF4), and HP's own reset writes it. On hardware the EC rewrites FTGC with its live target (section 0), so 0xFF is not an idle state |
| other fan bits | `KFCL/KSFS/KGFS` (CFAN 0xD6, MFAC 0xD5) 48564 | defined but **never called** anywhere, so their semantics are unknown. Not used |
| DTT fan profile | ssdt20 4918 `PNVO` writes `AFAN` | Intel DTT (Windows) picks an EC fan table index. Not running on macOS. Not used |
| ACPI active cooling | DSDT thermal zones: `_CRT`/`_PSV` only; `_AC0/_AC1` only on the DTT participant (ssdt20 2141) | there is no ACPI fan device / `_ACx`+`_AL0` that macOS would drive. Not usable |

**Not exposed by this BIOS's ASL:** the Linux hp-wmi fan/thermal commands (thermal profile 0x4C, `HPWMI_GM`
0x20008 with 0x26/0x27 max-fan, 0x10/0x11 fan count/speed, 0x2E fan set). HVWP handles read types 04 07 09 0A 1B
28 30 3E 42 45 5A 5F and write types 06 09 0A 1B 28 29 36-38 3E 3F 45 5A. EC00 handles 0F 2B 40 48 / 2B 48 4F 62.
There is also 0x20006, 0x20011, 0x2000B and 0x20017 (ED40). Caveat: SMM sees every WMPV call first, so SMM *could*
handle more commands. That cannot be seen from AML. Our path does not go through SMM.
Source: Linux `drivers/platform/x86/hp/hp-wmi.c` (enum values and bios_args `SECU` signature,
https://github.com/torvalds/linux/blob/master/drivers/platform/x86/hp/hp-wmi.c).

**Fan RPM in SMC already works:** SMCSuperIO "Generic EC" (DeviceProperties `fan0-addr 0x2E`, dividend 0x3C000)
publishes F0Ac/FNum (ioreg `Sensors = {FAN=3780}`). 1.1.3 does not duplicate those keys, because VirtualSMC lets the
plugin that loads last override them. With `smchpfanac=1` it publishes its own ACPI-serialized F0Ac/FNum.

So the hardware supports a **variable** target speed, from 100 % (count CTCT(100)) down to about 1000 rpm (count 0xF4).
It is not just on/off.

## 2. Implementation (SMCHPSensors 1.1.2, `src/SMCHPFan.inc`)
- **Path:** the kext evaluates `\_SB.WMIV.STMM` / `GTMS` directly via `IOACPIPlatformDevice::evaluateObject`. This is
  pure AML: the `EC0.ECMX` mutex plus 8-bit EC RAM writes. There is no SMI and no raw port I/O. The only register ever
  written is **FTGC**, through STMM sub-command **0x30** with one count. Since 1.1.2 the count is computed in the kext
  with CTCT's own arithmetic on the max RPM. Zone temperature overrides (CRZN/TEMP), AFAN, trip points and `0xAA` are
  never used. Every write is checked by reading it back with GTMS 0x08.
- **Temperature:** MSR 0x1B1 IA32_PACKAGE_THERM_STATUS (bit 31 valid, 22:16 readout) with TjMax from MSR 0x1A2
  (default 110 = DTT `TJMX`), read on whichever CPU the timer runs on. Read-only. The same source SMCProcessor uses.
- **Loop:** its own workloop, an IOTimerEventSource every 2 s with 25 % leeway (coalesced). EC reads happen every
  tick only near the threshold or while a target is held, otherwise every 10 s. Nothing runs in the sysctl or SMC
  handlers: they only set requests.
- **Modes** (`debug.hpfan.mode`, boot default `smchpfan=N`):

| N | mode | behaviour |
|---|---|---|
| 0 | off | EC auto. Writing 0 at runtime always writes FTGC = 0xFF, which also clears a leftover from a crashed boot |
| 1 | monitor | read-only (temperature, FTGC, FRDC) |
| 2 | **auto** | EC auto, and **100 % when pkg >= 75 C** (`smchpfanup` samples, default 1 = within about 2 s). Back to EC auto when <= 70 C for `smchpfandown` (3) samples and at least `smchpfanmin` (10) s at max |
| 3 | test | 100 % for 60 s, then back to the previous mode (runtime only) |
| 4 | max | 100 % until changed |
| 5 | manual | `debug.hpfan.target`: 0..100 = %, or >= 500 = rpm |
| 6 | curve | `debug.hpfan.curve`, default `50:30,60:45,68:70,75:100` (linear between points, at most 8 points) |

  In 5/6 the speed is never below a **temperature floor**: `smchpfanminpct` (30 %) at <= `smchpfanfloor` (60 C),
  rising linearly to 100 % at the on-threshold. The **over-temperature override** (>= 75 C means 100 % until <= 70 C)
  always applies. Steps are 5 %. Decreases wait for 3 samples. With no temperature reading, 5/6 run at 100 %.
- **Thresholds** via boot-args: `smchpfanmaxrpm=N` (only if the status shows no max-RPM source), `smchpfanon=75 smchpfanoff=70` (on 55..95, off <= on-2), `smchpfanup=1`,
  `smchpfandown=3`, `smchpfanmin=10`, `smchpfanfloor=60`, `smchpfanminpct=30` (>= 20), `smchpfantarget=60`.
- **SMC keys** (fan 0, fpe2): `F0Mn` `F0Mx` (= CTCT(100) rpm) `F0Tg` `F0Md` `FS! `, all writable. A fan app writing
  F0Md=1 plus F0Tg switches to manual mode 5 with that rpm (floor and override still apply). F0Md=0 returns to the boot
  mode. F0Mn above the default minimum counts as a manual target. SMC writes are ignored in modes 0/1. Whether a given
  app (Macs Fan Control / TG Pro) writes F0Md/F0Tg or F0Mn/FS! on a MacBookPro16,2 identity has not been verified.
- **Safety gates:** control starts only if WMIV is found, a max RPM is known (boot-arg / CTCT(100) / GFSD estimate)
  giving a max count of 0x10..0x60 (2560..15360 rpm), and FTGC reads 0xFF or a valid count at start. The first unverified
  write turns control off for the boot and restores 0xFF. If the EC changes FTGC 3 times, control turns off and 0xFF is
  restored. Restore retries up to 30 times.
- **Restore to EC auto:** mode 0/1, `kIOMessageSystemWillSleep` (polling stops, and resumes 10 s after
  `HasPoweredOn`), `WillPowerOff`/`WillRestart` (priority sleep/wake interest), and `stop()`. A **panic** cannot restore
  anything. Then the fan keeps its last target (at most max: louder, never hotter) until the EC resets or `hpfan ec`
  runs on the next boot. Whether the EC clears FTGC on warm reboot is **not known**. The start log line shows
  `boot FTGC`.
- **Kill switches:** `-smchpfanoff` (fan module not started), `-smchpfannosmc` (no SMC fan keys), `-smchpoff`
  (whole kext), or remove `smchpfan`.
- **Unchanged protections:** the EC's own critical shutdown and CPU TCC/PROCHOT at TjMax do not depend on the fan
  target. The kext never touches thermal trip registers.

## 3. Proven vs speculative
- PROVEN (AML): STMM 0x23 writes only FTGC = CTCT(pct) (0xFF passes through). GTMS 0x07/0x08 read FRDC/FTGC. 0x4C,
  0x20008 and `_ACx` fan control are absent from ASL.
- PROVEN (offline, `tests/results.txt`): on the live OCXE table set (acpi-split "new", ACPICA 20160930 + Darwin +
  AppleACPIEC 8-bit model) and on the pristine firmware set (ACPICA 20260930), FTGC goes
  0xFF, then CTCT(100), CTCT(50), CTCT(30), then 0xFF. CRZN/TEMP/FT2C/FT3C are untouched. AMFR=0 gives count 0 (the
  kext gate refuses this). ECRG=0 means no write and GTMS returns zeros (the kext refuses). The curve parser host test
  passes.
- PROVEN (hardware, 1.1.1 boot): the EC writes FTGC as its live target. GTMS 0x07/0x08 work from macOS. CTCT
  evaluation from the kext fails.
- PROVEN (offline, 1.1.2): STMM `{0x30,1,count}` writes FTGC = count and `{0x30,1,0xFF}` writes 0xFF. FT2C is untouched.
  This works with any AMFR, including 0.
- PROVEN (build): the unmodified 1.0.1 rebuilds to the installed `dfc0d401`; 1.0.1 + audit diff rebuilds to `7a8dd170`.
  1.1.2 builds reproducibly (`7bda7d99`, same hash from the staged `src/`). New imports are standard KPIs only
  (IOACPIFamily, sleep/wake interest, sysctl_handle_int, thread_call, VirtualSMC encode/decode).
- SPECULATIVE until tested: (a) that the EC keeps a host FTGC instead of overwriting it with its own target. This is
  the key open question, and mode 3 answers it: hold for 60 s with the RPM rising means it works, while `EC keeps
  overriding FTGC` means host control is impossible on this EC. (b) The source of the max RPM and its value (the status
  shows it). (c) Why CTCT fails (rc codes in the status). (d) The EC's behaviour across reboot. (e) The fan apps' SMC
  write protocol.

## 4. Install (user; OCXE only; one change per boot)
```
cd ~/hackintosh/usb/fan-max-20261216
zsh install.sh status                 # read-only
zsh install.sh kext                   # boot A: 1.1.3 binary (backup kept here); without smchpfan behaves as 1.0.2
zsh install.sh bootarg 1              # same boot A is fine (monitor = no EC writes), or the next boot
zsh install.sh cli                    # optional: /usr/local/bin/hpfan (sudo)
```
After the test (section 5) passes: `zsh install.sh bootarg 2` (auto: max above 75 C) or 4/5/6 as the boot default.
Each step backs up (kext to `installed-backup-OCXE-*`, config to `~/hackintosh/backups/config-OCXE-fanmax-*`), checks
boot-args stay under 1000 bytes and runs ocvalidate. SMCHPSensors is already in Kernel/Add, so no config entry is
added. Copy to OC with `PROFILE=OC zsh install.sh kext` only after OCXE is proven.

## 5. Test procedure (after boot A with smchpfan=1)
```
sysctl -n debug.hpfan.status          # control ok? boot FTGC 0xff? max 0x.. = N rpm? FRDC rpm close to SMCSuperIO FAN?
/usr/bin/log show --last boot --predicate 'eventMessage CONTAINS "SMCHPSensors fan"'
ioreg -rc SMCHPSensors -d1 | grep FanControl
sudo sysctl debug.hpfan.mode=3        # 60 s full speed: FTGC = max count, FRDC/SuperIO rpm must rise within ~5 s
hpfan watch                           # or: while sleep 2; do sysctl -n debug.hpfan.status | cut -c1-200; done
sudo sysctl debug.hpfan.mode=2        # auto; then in another terminal:
OUT=/tmp/fanload zsh ~/hackintosh/usb/cpu-freq/pl-tools/run_load.sh     # 75 s, 16 threads
```
Pass: once pkg >= 75 C the status shows `target 100%` / `last: 100% (over temperature)` within about 2 s, SuperIO
FAN rises to about max rpm, and about 10 s after the load ends (<= 70 C) it returns to `EC auto`. Also try
`hpfan set 40`, `hpfan curve`, `hpfan max`, `hpfan ec`. Do a sleep/wake cycle while in `max`: the status must show
`EC auto (sleep)` in the log and resume after wake. Save `hpfan status` and the log under `hw-test-<date>/` here.
Fail signs: `control off` with a fault, FTGC read back != target, rpm unchanged at 100 %. That means the EC ignores
the host target. Then fall back to section 7.

## 6. Rollback
- Instant: `sudo sysctl debug.hpfan.mode=0` (or `hpfan ec`): FTGC = 0xFF, EC auto.
- One boot: add `-smchpfanoff` in the OpenCore picker. Permanent: `zsh install.sh bootarg 0`.
- Back to the previous kext (1.0.1 or 1.0.2, whichever install.sh backed up): `zsh rollback.sh` (restores the backed-up kext, or the gpu-sensors 1.0.1 copy, and removes smchpfan).

## 7. If the EC ignores FTGC: next best
BIOS (F10): Advanced > Built-in Device Options > "Fan Always On while on AC Power". This only keeps the fan from
stopping; it does not force max. HP business BIOS thermal/"performance" settings act through DTT (`AFAN` fan table, ssdt20
`PNVO`), which is not available on macOS. Lowering heat instead: the existing HWPFix PL1/PL2 boot-args or the
xegfx-hp-tune EPP.

## Files
`smc/SMCHPSensors.kext` (1.1.3) · `src/` (SMCHPSensors.cpp, SMCHPFan.inc, Info.plist, patch vs 1.0.1, cherry-picked 1.0.2 diff) · `build.sh`
(`SRC=<this>/src OUTDIR=<dir> bash build.sh`; pins: VirtualSMC SDK ebea726 fork headers, Lilu 1.7.3 headers,
MacKernelSDK 3f75008, Apple clang 2100.1.1.101) · `tests/` (run_fan_acpi.py + results.txt, run_wmpv.py + results-wmpv.txt, curve test) · `evidence/`
(AML excerpts) · `install.sh` `rollback.sh` `hpfan` · `SHA256SUMS`.
