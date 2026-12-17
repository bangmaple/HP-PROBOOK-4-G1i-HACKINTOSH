# HPECWake 1.2.1 — kext audit 2026-12-16

Installed: 1.2.0 b2267f41 (OCXE Kernel>Add). Staged: **1.2.1 8724c44b** (`HPECWake.kext`).
Source that builds the installed binary: `~/hackintosh/src/ecwake-periodic/hpecwake` (build.sh, MacKernelSDK 3f75008 =
~/hackintosh/downloads/battery-info-kextdeps-20261215/MacKernelSDK, Apple clang 21.0.0). Gate: unmodified copy rebuilt to
b2267f41. 1.2.1 built twice: 8724c44bb3801441... both times; imported symbols unchanged. Diff: `HPECWake-1.2.1.diff`.
Build: `MAC_KERNEL_SDK=<sdk> OUT_DIR=<dir> bash src/build.sh`. Upstream model (Fromnowon ThinkBookECWake) has no newer fix we lack.

## Audit result
* No periodic work in steady state: boot replay timer (6 s, ≤15 retries 2 s apart) then idle; the wake timer only runs
  for ~0.1–11 s after an EC dark wake. Not an S0ix blocker. Live (17:58): replays=1, Cycles 0 (no sleep this boot).
* EC command 0x80→0x84 fix: already in 1.2.0 (`kEcCmdQuery = 0x84`, QR_EC). Nothing to do.
* Bug A (code-proven, not yet seen in a log): the raw-port drains (pre-sleep 300 ms window + wake drain) dequeue EC queries
  so ACPI never runs their `_Qxx`. An AC plug/unplug just before or during sleep loses `_Q06` (AC Notify + UDTS/TM06
  SW-SMI = the GPU-clamp/RAPL path HPECWake 1.1 exists for); battery steps lose `_Q09`. macOS's AC state then lags until
  the battery driver's next poll, and the SMI chain never runs.
* Bug B (race, speculative impact): the sleep action drives the EC ports while the wake timer (on its own work loop)
  may still be inside an ACPI `_LID`/`_BST` evaluation that talks to the same EC → interleaved EC transactions.
  `cancelTimeout` does not wait for a running action.
* Minor, not changed: `stop()` unregisters sysctls without waiting for running handlers; fields shared between PM thread
  and work loop without a lock (benign stores). The kext never unloads.

## Fix (1.2.1)
A. After the wake (first wake-timer run, ACPI back), every distinct drained 0x06 / 0x09 is run once as `EC0._Q06` / `_Q09`.
   Kill switch `-hpecnoqreplay`. ioreg `LastQueryReplay`, `QueryReplays`; status `qreplay on N last ...`.
B. The sleep action cancels the wake timer and waits (bounded 250 ms, IOSleep 5 ms steps) until a running timer action
   finished before touching the EC ports; on timeout it continues as 1.2.0 and counts `sleepgate miss`.
   Kill switch `-hpecnosleepgate`.

## Risk
A: `_Q06` re-runs what an AC replug runs (UDTS/TM06 SW-SMI, DDPL RAPL write) — it is the event that really happened;
   HWPFix re-applies its PL1/PL2 within 30 s anyway. `_Q09` only does Notify(BAT0). Medium-low.
B: low (bounded wait in a thread-context sleep action that already sleeps up to 300 ms).

## Install (user, OCXE only, no sudo)  /  verify  /  rollback
`zsh ~/hackintosh/usb/kext-audit-20261216/HPECWake/install.sh`, reboot OCXE.
Verify: `sysctl -n debug.hpecwake.status` → `v1.2.1 ... | qreplay on 0 last (none) | sleepgate on miss 0`; after a lid
sleep with AC plugged/unplugged while asleep: `ioreg -l -w0 -r -c HPECWake | grep -E 'LastQueryReplay|LastWakeQueries|LastPreSleepQueries'`
and `pmset -g ps` shows the right power source at once.
Rollback: `zsh .../HPECWake/rollback.sh` (restores b2267f41) or boot-args `-hpecnoqreplay -hpecnosleepgate`.

## Forks considered (2026-12-16)
| Source | Activity / trust | Relevance | Port? |
|---|---|---|---|
| Fromnowon/ThinkBook-14-G7-IAH-Hackintosh (ThinkBookECWake, model for HPECWake) | HEAD 2d95c35 (12-10) = our local copy ~/hackintosh/src/ThinkBook-14-G7-IAH-Hackintosh | same drain-without-replay design (has bug A too) | nothing newer |
| cristianchelu/hp_acpi_fan | Linux driver | HP EC fan via ACPI, not wake | no |
| RehabMan/HP-ProBook-4x30s-Fan-Reset | old (Clover era), EC register map for 4x30s | not this EC | no |
| web search (EC wake filter / dark wake battery _Q kexts 2025-2026) | nothing macOS-side for MTL/ARL found; Linux disables EC wake in s2idle on some ThinkPads (same idea as resleep) | idea only | no |
