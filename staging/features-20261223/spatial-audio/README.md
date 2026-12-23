# AirPods Spatial Audio and head tracking (staged 2026-12-23, NOT installed)

## Root cause
On macOS 26.7.3 (25G342) x86_64, bluetoothd reports the spatial audio and head tracking
capabilities for this Mac only if a product check passes or if the macOS feature flag
`BluetoothFeatures/ForceSpatialAudioMacOSSupport` is on. The flag is off here (flagcheck = 0).
Both places are in one function of /usr/sbin/bluetoothd (0x412ef8 and 0x412fb4) and call
`_os_feature_enabled_impl`.

## Change
One key in /Library/Preferences/FeatureFlags/Domain/BluetoothFeatures.plist:

    ForceSpatialAudioMacOSSupport = { Enabled = true }

No kext, boot-arg, NVRAM, SIP or EFI change. Nothing on OCBOOT is touched, so the partition
UUID lookup and ocvalidate do not apply. This key is the whole patch.

## Proven / not proven
- Proven here: both bluetoothd sites read this flag; the flag is 0 now; install, rollback, an existing
  plist, a later edit, a symlink and a damaged plist were tested in a temporary fake root (SA_ROOT).
- Reported by others: works on 26.7.3 with an i9-12900K, Intel AX201 and AirPods Pro 3 (one system).
- Not proven: that it works on this machine or with these AirPods; effect on sleep/wake, calls and AirDrop.

## Install (one change per boot)
    bash /Users/bangmaple/hackintosh/usb/features-20261223/spatial-audio/install.sh status
    sudo bash /Users/bangmaple/hackintosh/usb/features-20261223/spatial-audio/install.sh install
    # reboot

## Verify
1. `bash /Users/bangmaple/hackintosh/usb/features-20261223/spatial-audio/install.sh status` and `/Users/bangmaple/hackintosh/usb/features-20261223/spatial-audio/flagcheck`: the flag must be 1.
2. Connect AirPods (Pro, Max, 3rd generation or later), play a Dolby Atmos track in Music, open the
   AirPods entry in Control Center: Off / Fixed / Head Tracked should be offered.
3. Check normal playback, a call with the AirPods microphone, AirDrop both ways, and one sleep/wake.

## Rollback
    sudo bash /Users/bangmaple/hackintosh/usb/features-20261223/spatial-audio/install.sh rollback
    # reboot
Restores the previous state. If the plist was edited after install, only this key is removed.
Backup: /Library/Preferences/FeatureFlags/.spatial-audio-20261223

## Hashes (sha256)
- install.sh  28083b71b550ed377f510cf8d3b4d5bc2dcd70d56a5408783824ffd5d0fb89c9
- flagcheck   fb5ec775f58c165223c92e2197371ae56e134fb66f8861674c955a06c9de983e
- flagcheck.c f0ae4973b4b7ad81210b3386563b8c4e543a3c1922426cf64fad88b6e68e1d17 (in /Users/bangmaple/hackintosh/src/features-20261223/spatial-audio)

Rebuild: `clang -Os -arch x86_64 -mmacosx-version-min=26.0 -o flagcheck flagcheck.c` (byte-identical in two builds).

## Credits
- Flag override: https://github.com/LeonardoNXT/spatial-audio-intel (MIT, 1265ba1f), which credits Richy-Z and Kyle-Ye.
- Lead: https://github.com/Ersiter/Eric-BlueToolFixup (GPL-2.0, 38c9029), which patches bluetoothd instead. No code copied.
