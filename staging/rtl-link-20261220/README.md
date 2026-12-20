# rtl-link-20261220: Ethernet "plugged but not detected" (RTL8168H, hp3 a4188850)

## Verdict
No code bug in hp3 was proven. This is most likely physical or switch-side (cable, port, switch), possibly a lost
link-change interrupt. hp4 adds a link-poll watchdog and ioreg diagnostics so the next boot proves which it is.

## Evidence (proven)
- Installed OCXE kext = hp3 a4188850; its boot/enable path is identical to upstream 3.0.4. hp3 touches the chip only in
  the sleep/wake actions (hpSleepL12, gated by -rtlsleepl12). No sleep has happened since this boot, so that code has not run.
- setupRTL8111 clears Config2.7 and Config5.0 on every enable, so no CLKREQ/L1.2 bit from the sleep arm persists.
  The LTR regs reset with the chip on PERST (and a cold boot did not help), so "stuck from a previous boot" does not fit.
- ioreg RTL8111: chip identified (Chipset 29 = 8168H), PCIe link up (port link status DLL active), IOLinkStatus=1 (no
  link), IOActiveMedium empty, 0 packets. MMIO and PCIe are fine; the PHY reports no link.
- Boot-args are unchanged since the 06:08 backup (-rtlsleepl12 -s0ixl12 ...). Lilu 5ef86d5b, S0ix 0.10.61 and btcoex3
  (rolled back) were not involved: configd logs "media inactive" for en0 on every boot since 02:27 today, before those changes.
- Ethernet last proven up with a cable on 12-17 (1000baseT full-duplex, hp1/official build). hp3 was installed 12-18 and
  was never tested with a cable (the 12-18 sleep test ran unplugged).
- Link detection on the 8168H is interrupt-only upstream (checkLinkStatus runs only on the LinkChg interrupt; the poll timer
  is not started for this chip). A missed LinkChg would leave "inactive" while a cable is fine. Not proven.
- Driver IOLog lines never reach the unified log here, so the missing "link up" line says nothing.

## Not proven
Whether the PHY really sees no carrier. No PHY register dump existed and no sudo was used. hp4 publishes it.

## Fix (hp4 = hp3 + link-poll watchdog)
- 8168H timer now starts in enable(); while the link is down it polls PHYstatus once per second and calls
  checkLinkStatus() if LinkStatus is set (and logs "link-up found by poll"). Skipped when not in power state On.
  checkLinkStatus re-arms the poll when the link goes down.
- ioreg property `HP link poll` while down: polls, hits, PHYstatus, BMSR (read twice, latched), ANLPAR, GBSR, IntrStatus.
- Property `HP sleep L1.2` now ends in "hp4".
- Patch: rtl8111-link-poll-hp4.patch (against the hp3 tree). Source: ~/hackintosh/src/sleep-pc10/rtl8111-hp4.
- Built twice (build/hp4a, build/hp4b): byte-identical. New strings found in the binary ("HP link poll",
  "link-up found by poll", "mcfg %u; hp4"); the old "hp2" label is gone.

## sha256 (Contents/MacOS/RealtekRTL8111)
hp4 e23d7ccb93c07e599e1dc9a690f3e15fee78fc8f215cd74f9ed53443d256a53a
hp3 a4188850bc89b98f885366c23035d30b62df6e1ae2bfa77404eae0a2afd8f953 (installed, OCXE)
Whole-bundle hashes: SHA256SUMS.

## User tests, in order (no install needed for 1-4)
1. Look at the switch/router port LED and the NIC LED. No light = cable, port or switch.
2. Replug firmly; try another cable and another switch port (or a laptop known to work on this cable).
3. `sudo ifconfig en0 down; sudo ifconfig en0 up`, wait 5 s, `ifconfig en0 | grep status`.
4. Full power-off for 30 s, then boot with the cable plugged.
5. If still inactive: `bash install.sh ocxe` (OCXE only, backs up hp3, runs ocvalidate), reboot into OCXE with the cable in, then
   `ioreg -rn RTL8111 | grep -E 'HP link poll|IOLinkStatus'`.
   - hits > 0 or IOLinkStatus=3: the watchdog fixed it (lost interrupt).
   - hits 0 and BMSR bit 2 (0x0004) clear, ANLPAR 0: the PHY sees no partner, so it is physical.
   - BMSR bit 2 set but PHYstatus bit 1 clear: tell me, that would be a PHY/MAC fault.
6. Rollback: `bash rollback.sh` (restores the backup in ~/hackintosh/backups/rtl-link-20261220).
