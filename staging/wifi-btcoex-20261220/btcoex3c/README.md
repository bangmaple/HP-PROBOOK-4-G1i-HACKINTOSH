# btcoex3c (ForbiddenItlwm 0.7.1): diagnostics build, NOT a fix

Marker `forbidden-0.7.1-btcoex3c`. Source: repo wifi-btcoex3-20261220, commit 5cd0a00 on b09ba4f (btcoex3b). Var 12 kept.

## Fault (boot 15:29:36, drop 134.8 s)
- Crash record: lmac 0x71, umac 0x2010300b data 3/0x1b92/0xfdd, umac cmd 0x00720305 = group 3 (MAC_CONF) op 5 = SESSION_PROTECTION_CMD.
- Last 16 host cmds before it: all 0x305, 24 B, ~1.05 s apart = AirDrop follower sessions (awdlSchedSpSend, conf 3 P2P_GO_NEGOTIATION, link 2 = P2P_DEVICE handle on the GO's PHY).
- Seen only with var 12 (GO). Times 134.8 s, 145 s, 3015 s, 4269 s: random, not a count.
- ItlwmLastCmdId 401/err 35 are stale: the BEACON_TEMPLATE (0x191) timeout was at 34.7 s (GO start).
- Recovery: fw restart, two 10 s joins time out (0x3ec0001), rejoin succeeds at 159.9 s as legacy OFDM 20 MHz (TLC mode 0).

## Checked and ruled out
- fw 92 advertises SESSION_PROTECTION v2 (link id in first field). Our senders already pass the link id: AWDL link id == mac id, station uses link 0. Hypothesis "wrong id type" NOT confirmed.
- BEACON_TEMPLATE v13 layout matches Linux.
- btcoex2-vs-3 recovery code (ni_chw reset in iwx_stop) identical; foreign-TA refusals 0.

## Not proven
Why the firmware asserts (fw UMAC ids undocumented). Leading guess: session ADD to the P2P_DEVICE link sharing a PHY with the beaconing GO link (Linux MLD uses ROC for P2P devices, never session protection). Why recovery is 25 s and 20 MHz is open.

## This build
Only adds ioreg diagnostics (no behaviour change, no boot-args):
- `ITLSessProtLast`: per session ADD: seq, fw generation, link, conf, duration, cmd version, link PHY tracker, stale-link flag, handle state, cmd timeouts, restarts.
- `ITLJoinDump`: at MLD run (each join): gen, uptime, channel, node flags HT/VHT/HE, width, transmitter==BSSID, RSSI, faults, timeouts.
After the next drop read both (`ioreg -l -w0 | grep -E 'ITLSessProtLast|ITLJoinDump'`) together with ITLFwCrashRecords.

## Files / sha256
ForbiddenItlwm binary 347ad9f10f49a145a81f4e9c7b3ab696c44be0d7cd518afad430a3135605ec55. Two clean builds were byte-identical (diff -r). See SHA256SUMS, patches/, btcoex3c-vs-btcoex3b.patch.

## Risk
Low: 25 lines of property publishing in the session-send and join paths.

## Install (user, OCBOOT rw, no sudo)
`zsh install.sh status`, then `zsh install.sh kext` (refuses unless both profiles hold de5c1b1c, 12b7b3b2 or ce18d855; backs up; ocvalidate). Reboot.

## Rollback
`zsh rollback.sh <installed-backup-dir printed by install>` or `zsh rollback.sh btcoex2`.
