# System Settings icons rebuilt on every open (2026-12-16)

## Symptom
System Settings sidebar icons start out blank and fill in slowly instead of appearing straight from the cache. `iconservicesagent` logs many `[com.apple.SkyLight] Invalid display 0x00000000` lines.

## Root cause (proven from this boot's logs)
The icon cache is **thrown away on every login** by Apple's `appplaceholdersyncd`. Our graphics driver is not the cause.

Timeline for the 04:22 boot (similar logs for every boot in the 3-day window: 21 purges):

| time | event |
|---|---|
| 04:22:39.255 | `iconservicesd`: `StoreService.removeAllData complete: removed 341 files` (start-up wipe of /Library/Caches/com.apple.iconservices.store) |
| 04:23:07–04:23:31 | `iconservicesagent` re-renders everything: about 490 `ADDING_NEW_STORE_ENTRY`/index updates; Finder logs about 13,000 `Store Unit ... not found` |
| 04:23:32.903 | `appplaceholdersyncd[763]`: `paired devices relationshipIDS: []` → **`No paired devices, purging icon services cache`** → `Clear entire cache started.` |
| 04:23:32.910 | `iconservicesagent`: `CLEAR CACHE` (request from peer pid 763) |
| 04:23:32.915 | `iconservicesd`: `removeAllData complete: removed 22 files` (triggered by the `com.apple.iconservicesd.clearCache.immediately` launch event) |
| 04:23:33.321 | `iconservicesd` fault `Error setting permissions on file` (a write racing the wipe; the same fault appears about 50–60 s after every boot, 66 in 3 days) |
| 04:23:32 | per-user `.../C/com.apple.iconservices/store.index` + `tint-color-registry.map` recreated (birth time 04:23:32) |

- `appplaceholdersyncd` syncs iPhone app placeholders (iPhone Mirroring). It runs at load on every login, finds no paired iPhone and wipes the whole IconServices cache. No paired iPhone is the permanent state on this machine, because iPhone Mirroring needs Apple silicon or T2.
- After that wipe the store has no `store-info.plist`. `stat /Library/Caches/com.apple.iconservices.store/store-info.plist` returns "No such file", although the `iconservicesd` strings show it keeps `version`/`language` there. So at the next boot `iconservicesd` wipes the store again on start-up (the 341 files). **Likely**, inferred from the binary's strings and the missing file; not stepped through.
- Net effect: every boot (and this machine is rebooted very often) begins with an empty icon cache. Apps that are already running, or were restored at login, keep icons they got before the 60 s purge. The next open has to render them again in `iconservicesagent` through the Metal stack. The first render also pays a one-time renderbox pipeline compile: `building pipeline path_exterior took 0.64 s`.

## Within one boot the cache works (tested)
The test program `icon` asks for 4 app icons at 4 sizes. It was run twice in separate processes, 2 s apart:
- run 1: 16 `ADDING_NEW_STORE_ENTRY`, 16 `ADDED_INDEX_ITEM`, 89 `Invalid display`
- run 2: **0** misses, 0 adds, 0 `Invalid display`. It was served from the store.

So the cache key (scale, gamut, appearance) is stable and the store works. Nothing in our display properties makes the cache miss.

## "Invalid display 0x00000000" is harmless noise
- It is logged only while an icon is actually being rendered, never on a cache hit.
- `iconservicesagent` has no WindowServer connection. Its log shows `Server root port lookup error - bootstrap: not privileged`, `On-demand launch of the Window Server is allowed for root user only` and `Failed to look up the port for "com.apple.windowserver.active"`. SkyLight display queries made from inside it therefore fail with display 0.
- From a normal user process, CGMainDisplayID = 0x6b8582e0 (panel) and CG calls with id 0 work without logging anything (probe tested CGDisplayCopyColorSpace, Mode, Bounds, ScreenSize, IsBuiltin).
- WindowServer itself also logs `Invalid display 0x6b8582e0` (355 times this boot, mostly at login). It is not related to the icon cache and is worth a separate look by the display agent.
- Requests use displayGamut 0 and 1 (sRGB and P3) and scaleFactor 1 and 2, which is normal for several displays. Both gamuts were cached.

## Metal / XeMTL
`iconservicesagent` renders through XeMTLDriver (`NVMTL: vk: host imports ...`). Its Metal shader cache is fine: `.../C/com.apple.iconservicesagent/com.apple.iconservicesagent/com.apple.metal/32023/libraries.data` holds 331 KB and is updated. The earlier `loginwindow ... shader cache (Permission denied)` message belongs to loginwindow, not this path. No driver change is needed.

## Fix (recommendation; one change, then one reboot)
Stop the login-time purge by disabling the user agent. iPhone Mirroring cannot work on this hardware, so nothing is lost:

```
launchctl disable gui/$(id -u)/com.apple.appplaceholdersyncd
```
(per-user override, usually no sudo needed; if it refuses: `sudo launchctl disable gui/501/com.apple.appplaceholdersyncd`). Reboot.

Optional one-time clean start (only if icons look wrong or stale afterwards):
```
sudo rm -rf /Library/Caches/com.apple.iconservices.store
rm -rf "$(getconf DARWIN_USER_CACHE_DIR)com.apple.iconservices"
```
then reboot.

Do **not** use the Honor installer's `--clear-icon-cache` again. `install-v1.0.0.sh` (and `usb/arc-xegfx/install-hp.sh`, which runs it) removes the store and the per-user caches.

## Verification (after the reboot)
```
log show --last 10m --predicate 'process == "appplaceholdersyncd" AND eventMessage CONTAINS "purging"'      # expect nothing
log show --info --last 10m --predicate 'process == "iconservicesd" AND eventMessage CONTAINS "removeAllData"' # expect nothing (on the 2nd reboot at the latest)
stat -f '%SB' "$(getconf DARWIN_USER_CACHE_DIR)com.apple.iconservices/store.index"                           # birth time should stay at an earlier boot
```
Then open System Settings: icons should appear at once. The first boot after the change may still start empty, because the store-info.plist is written again only then. From the second boot on the cache should last.

## Rollback
```
launchctl enable gui/$(id -u)/com.apple.appplaceholdersyncd
```
then reboot.

## Proven vs speculative
- Proven: the per-login purge by appplaceholdersyncd (log lines above, 21 times in 3 days), cache reuse within a boot (A/B test), and that "Invalid display 0" comes only from renders in an agent with no WindowServer connection.
- Likely: the start-up `removeAllData` is caused by the store-info.plist missing after the purge, so disabling the purge should also stop the boot wipe. If the boot wipe continues after two reboots, report the `removeAllData` log lines.
