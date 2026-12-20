# ForbiddenItlwm 0.7.10 (ucast-demand + trace), staged only

Sha256 of the binary: ee8542ea00e14580de256189186769893d07bf8cf239ff6f2a0b24826e836b22; marker `forbidden-0.7.10-ucastdemand`.
Install: `zsh install.sh status`, then `zsh install.sh kext`, reboot. Rollback: `zsh rollback.sh <backup dir>`. No boot-args change.

## Why
Failed first AirDrop (12-21 03:13): the GO was up 75 s, sharingd listened on awdl0 :8770 and got no inbound connection, and
the hybrid hold timer (60 s) counted only frames to awdl0 and peer registrations, so the GO went down 75 s after the
up-switch even though a peer was in the middle of connecting. Unicast data addressed to us never counted.

## Changes (ItlIwx.cpp, 0001-ucast-demand-trace.patch)
1. Unicast AWDL data addressed to this Mac (same condition as awdlUcast32LastUS) now calls itlAwdlNoteDemand(2): refreshes
   itlHybridDemandUS (hybrid hold timer and the PSM quiet window both read it). New counter in ITLHybrid: "ucast N".
2. ITLWakeTrace lines (written from the tick, not the RX path): `hybrid up demand: peer P frames F ucast U`,
   `ucast rx first +T ms after up n N`, `ucast rx 10s n N`, `go chan C +T ms` (listener/AW channel change, at most 8 per
   GO window), `hybrid down idle: ucast rx N since up`.

## Not done: APPLE80211_IOC_AWDL_UPDATE_SERVICE_COUNT (395)
IO80211Family (26.7.3 Boot KC) has no handler for it: `IO80211AWDLPeerManager::updateAWDLServiceCnts(unsigned)` builds
{request 0x802869c8, cmd 395, data -> {u32 0, u32 count}, flags 0} and the internal set path looks cmd 395 up in the family's own set
table (0xffffff80024840f0, entry 394*8 is NULL), so it returns 102 (EOPNOTSUPP, logged "handler=0") without ever calling the driver.
A driver cannot implement it. The Mac logs the same failure with the stock driver, and IO80211 continues (BonjourServiceAdded
-> Infra Priority schedule). Service state is therefore not visible to us except through the traffic it causes.
