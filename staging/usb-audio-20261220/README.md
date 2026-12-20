# usb-audio-20261220: VoodooHDA 3.7.5d1 "LE link" so AppleUSBAudio can load

## Root cause (proven from the kernel log)
Installed VoodooHDA_BL (OC + OCXE, sha 14f72edd...) compiles Apple's IOAudioFamily 740.1 sources into itself
(upstream reason: IOAudioFamily is not in the BootKC, so an OC-injected kext cannot depend on it).
Apple's real com.apple.iokit.IOAudioFamily 740.1 and com.apple.driver.AppleUSBAudio 860.2 live only in SystemKernelExtensions.kc.
When a USB audio device is plugged in, the kernel logs:
- `OSMetaClass: Kext com.apple.iokit.IOAudioFamily class IOAudioControl is a duplicate;kext org.voodoo.driver.VoodooHDA already has a class by that name.`
- `Kext com.apple.iokit.IOAudioFamily failed to load (0xdc008017)`
- `Dependency com.apple.iokit.IOAudioFamily of kext com.apple.driver.AppleUSBAudio failed to load.` / `AppleUSBAudio failed to load (0xdc008015)` / `Couldn't alloc class "AppleUSBAudioComposite"`
Bundle ids differ; the clash is duplicate OSMetaClass names. kextstat lists IOAudioFamily id 150 as a zombie.

## Fix
Rebuild VoodooHDA (same x3n sources, byte-identical gate build) WITHOUT the embedded family, linking Apple's IOAudioFamily
(OSBundleLibraries += com.apple.iokit.IOAudioFamily 740.1). Deliver it via the Aux KC (same mechanism already used here for XeGfx),
because an Aux KC kext may depend on SystemKC kexts; then disable the BL entry in OC/OCXE.
Rejected: renaming embedded classes (breaks CoreAudio matching on IOAudioEngine inheritance), same-id family in BootKC
(xnu refuses duplicate id with prelinked copy; speculative), OC Kernel/Force (IOAudioFamily.kext has no binary on disk).

## Evidence for the build
- kext/VoodooHDA.kext, CFBundleVersion 3.7.5d1, binary sha256 40d9dfa6d33923f03086403b24c9a33a82d4387e1c37fac305471ccb0361031e (build.sh twice -> identical).
- Marker `usb-audio-le-20261220` present once (strings).
- 593 undefined symbols: 395 com.apple.kernel (KPI), 7 IOPCIFamily, 191 IOAudioFamily (all present in Apple's family exports), 0 unresolved.
- `kmutil print-diagnostics -p`: Dependencies OK; only ownership/ad-hoc signature errors, expected for a user-owned copy.

## NOT proven
- Step 1 was never run (needs root). `kmutil create -n aux` as user fails ("only 1 codeless kexts"), so the Aux KC link and VoodooHDA starting from Aux KC are untested.
- USB audio itself is untested (no device plugged, by rule). Internal audio after the move is untested; VoodooHDA now starts after BootKC (vhda-lateprobe=2 is set).

## Steps (one change per boot)
1. `sudo zsh install-aux.sh` : backs up Aux KC, installs /Library/Extensions/VoodooHDA.kext, rebuilds Aux KC. BL stays active. Reboot, confirm boot and internal audio still work (XeGfx must still load).
2. `zsh install.sh` (no sudo): backs up, disables VoodooHDA_BL in OC and OCXE, ocvalidate. Reboot, check internal speaker/mic, then plug a USB headset and look for AppleUSBAudio in ioreg and no "duplicate" log lines.
OCGOP/OCSAFE untouched (rescue; safe mode skips Aux KC).

## Rollback
`zsh rollback.sh oc` re-enables BL entries (no sudo). `sudo zsh rollback.sh aux` restores the Aux KC backup and removes the LE kext (refuses while OC entries are disabled).
Risk: a bad Aux KC also affects XeGfx; install-aux.sh aborts before copying if XeGfx or 3.7.5d1 is missing from the new collection.
