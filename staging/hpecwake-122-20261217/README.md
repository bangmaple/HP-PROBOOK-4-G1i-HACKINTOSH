# HPECWake 1.2.2: why ECWK dark wakes last 45 s, plus diagnostics to find the blocker (staged, NOT installed)

`HPECWake.kext` 1.2.2 (binary sha256 `13fd7551827fb107dd0147ede5910f6387e778aa5035e06a709d1cf118b9c5a3`, two
identical builds). It is 1.2.1 `8724c44b` (rebuilt bit-identical from `~/hackintosh/src/kext-audit/HPECWake` first)
plus the diff in `src/HPECWake-1.2.1-to-1.2.2.diff`. Source: `~/hackintosh/src/hpecwake-122/`.
Build: `MAC_KERNEL_SDK=~/hackintosh/downloads/battery-info-kextdeps-20261215/MacKernelSDK OUT_DIR=<dir> bash src/build.sh`
(MacKernelSDK 3f75008, Apple clang 2100.1.1.101).

## Root cause (proven from this machine's logs, `evidence/darkwake-0119.txt`)
HPECWake 1.2.1 does its job: 1.9 s after the EC wake it requests sleep (`receivePowerNotification(kIOPMSleepNow)`).
The kernel log shows what happens next:
```
01:19:18.954 powerd  Created InternalPreventSleep "PM configd - Wait for Device enumeration"
01:19:18.954 kernel  PMRD: assertionsUser 0x40->0x41          (bit 0 = CPU assertion)
01:19:18.955 kernel  PMRD: System sleep prevented by kPMCPUAssertion
01:19:19.850 kernel  PMRD: sleep reason Software Sleep         <- HPECWake's request
01:19:19.850 kernel  PMRD: System sleep prevented by kPMCPUAssertion
01:19:19.850 kernel  PMRD: cancel dark->sleep                  <- refused
01:20:03.962 kernel  PMRD: assertionsUser 0x41->0x40           (powerd releases after exactly 45.0 s)
01:20:03.962 kernel  PMRD: sleep reason Maintenance Sleep      <- powerd's own sleep
```
- Every ECWK dark wake in the last 3 h has the same "Wait for Device enumeration" assertion, and every one is released
  at **exactly 45 s**, on AC and on battery. That points to a timeout, not a natural finish. The same holds during AC
  charging, where the EC raises a battery event at each 1 % step about every 50 s, so the machine is awake about 85 %
  of the time.
- "PM configd" is powerd's old name. powerd's strings contain `IOBusyInterest` and
  `/Library/Logs/IOKit/iokitwaitquiet-spindump.txt`. It waits for the IOKit registry to become quiet (root busy
  count 0) after a dark wake, with a 45 s timeout. While the CPU assertion is held, **no kernel sleep request can
  win**: `kIOPMSleepNow`, `sleepSystem` and the rest are all refused by `checkSystemCanSleep`.
- So the wake length is set by *some IOService that stays busy for more than 45 s after every dark wake*, not by
  HPECWake. Its resleep is redundant until that service is found. The full lid-open wake at 01:20:22 created no such
  assertion.
- Not used, and why:
  - Clearing powerd's assertion from the kernel would override legitimate user assertions.
  - Masking GPE 0x6E as a wake source would also kill lid-open wake: the lid comes through EC `_Q0A` on the same GPE,
    see HPECWake.hpp.
  - The ASL has no AML path that tells the EC to stop sending battery events.

## What 1.2.2 adds (diagnostics only; the decision logic is unchanged)
- After every armed wake it takes **IOKit busy snapshots at +2, +8, +20 and +40 s**, as long as the wake stays dark.
  Each snapshot holds the root busy count and the *leaf* busy services (busy, with no busy child) as
  `Name(Class)=count`. That leaf is what the registry and powerd are waiting for.
- Where the snapshots go: ioreg `LastDarkWakeBusy`, `sysctl debug.hpecwake.status` ("darkwake busy #0..3"), and
  IOLog. On this system IOLog lines do not reliably reach the unified log, so use the first two.
- `sysctl debug.hpecwake.busy` (read only) gives a live scan at any time.
- Cost: one registry walk (about 1100 entries) per snapshot, on HPECWake's own workloop. No hardware access. Stack
  buffers moved to the heap (build uses `-Wframe-larger-than=1024 -Werror`).
- Kill switch: `-hpecnobusy`. All 1.2.1 switches are unchanged (`-hpecnoresleep`, `-hpecnoqreplay`,
  `-hpecnosleepgate`).
- New imports: `IOService::getServiceRoot`, `gIOServicePlane`, `IOMalloc`/`IOFree`, `OSArray`/`OSString`.

## Next step (this is how the wake gets shorter)
1. `zsh install.sh install` (backs up 1.2.1, OCXE only, then ocvalidate), then reboot.
2. On battery, close the lid for about 15 min (2-3 ECWK wakes), open it, and within the hour run `zsh dw-report.sh`.
3. The busy leaf at +20/+40 s names the driver. Fix that driver: for example a kext that calls `registerService`
   or `adjustBusy` on wake and never finishes, or a nub that keeps re-matching (every wake logs a failed load of
   `com.apple.driver.IOVersatile` / `IOVersatileHWA`). The 45 s then drops to the time the registry really needs.
   Then HPECWake's resleep (or powerd itself) sleeps within seconds.
4. If the root busy count is 0 at +8 s while the assertion is still held, the wait is not IOKit busy. That
   possibility will be documented with the report.

Rollback: `zsh rollback.sh` (restores the backed-up 1.2.1), or add the boot-arg `-hpecnobusy` for one boot.
Status: speculative until step 2 has run. The root cause above is proven; the culprit service is not yet known.
