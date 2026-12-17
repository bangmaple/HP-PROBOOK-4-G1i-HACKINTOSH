#!/usr/bin/env python3
"""Apply (or revert) the hibernation change to an OpenCore config.plist COPY.

  make-config.py IN OUT            enable: HibernationFixup kext + Misc>Boot>HibernateMode=NVRAM + boot-arg hbfx-ahbm=65
  make-config.py IN OUT --off      revert all of the above (kext entry removed, HibernateMode None, hbfx-* tokens dropped)

Fallback switches (only if a test asks for them, one per boot):
  --discard-map    Booter>Quirks>DiscardHibernateMap=true (restore hangs/black screen right after the progress bar)
  --no-pci-patch   add -hbfx-disable-patch-pci             (S0ixStandby HIBERNATION-FALLBACK suggestion for a hung restore)
  --reset-hwsig    ACPI>Quirks>ResetHwSig=true             (firmware changes the FACS hardware signature between boots)
  --debug-log      add -hbfxdbg (only prints with the kexts-debug/ build of HibernationFixup)

Never touches PlatformInfo. Idempotent. Writes OUT only; IN is read.
"""
import plistlib
import sys

APPLE = "7C436110-AB2A-4BBB-A880-FE41995C9F82"
KEXT = {
    "Arch": "x86_64",
    "BundlePath": "HibernationFixup.kext",
    "Comment": "HibernationFixup 1.5.4: IOHibernateRTCVariables -> NVRAM (single-bank RTC)",
    "Enabled": True,
    "ExecutablePath": "Contents/MacOS/HibernationFixup",
    "MaxKernel": "",
    "MinKernel": "",
    "PlistPath": "Contents/Info.plist",
}
HBFX_TOKENS = ("hbfx-ahbm=", "-hbfx-disable-patch-pci", "-hbfxdbg", "-hbfx-dump-nvram", "hbfx-patch-pci=")


def set_args(cfg, add, drop_prefixes):
    nv = cfg["NVRAM"]["Add"][APPLE]
    toks = [t for t in nv.get("boot-args", "").split() if not t.startswith(drop_prefixes)]
    for t in add:
        if t not in toks:
            toks.append(t)
    nv["boot-args"] = " ".join(toks)
    dele = cfg["NVRAM"]["Delete"].setdefault(APPLE, [])
    if "boot-args" not in dele:
        dele.append("boot-args")


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    flags = {a for a in sys.argv[1:] if a.startswith("--")}
    if len(args) != 2:
        sys.exit(__doc__)
    src, dst = args
    with open(src, "rb") as f:
        cfg = plistlib.load(f)

    kadd = cfg["Kernel"]["Add"]
    kadd[:] = [k for k in kadd if k.get("BundlePath") != KEXT["BundlePath"]]

    if "--off" in flags:
        cfg["Misc"]["Boot"]["HibernateMode"] = "None"
        cfg["Booter"]["Quirks"]["DiscardHibernateMap"] = False
        cfg["ACPI"]["Quirks"]["ResetHwSig"] = False
        set_args(cfg, [], HBFX_TOKENS)
    else:
        names = [k.get("BundlePath") for k in kadd]
        if "Lilu.kext" not in names:
            sys.exit("Lilu.kext not in Kernel>Add")
        # Lilu plugin: after Lilu and after the other plain Lilu plugins (RestrictEvents), before VirtualSMC.
        anchor = "RestrictEvents.kext" if "RestrictEvents.kext" in names else "Lilu.kext"
        kadd.insert(names.index(anchor) + 1, dict(KEXT))
        cfg["Misc"]["Boot"]["HibernateMode"] = "NVRAM"
        # Keep the picker visible on a hibernation wake (OC docs: only skip it once wake is reliable).
        cfg["Misc"]["Boot"]["HibernateSkipsPicker"] = False
        add = ["hbfx-ahbm=65"]
        if "--no-pci-patch" in flags:
            add.append("-hbfx-disable-patch-pci")
        if "--debug-log" in flags:
            add.append("-hbfxdbg")
        set_args(cfg, add, HBFX_TOKENS)
        cfg["Booter"]["Quirks"]["DiscardHibernateMap"] = "--discard-map" in flags
        cfg["ACPI"]["Quirks"]["ResetHwSig"] = "--reset-hwsig" in flags
        # AppleRtcRam stays false on purpose: without it boot.efi has no RTC RAM protocol and cannot write CMOS.
        cfg["UEFI"]["ProtocolOverrides"]["AppleRtcRam"] = False

    with open(dst, "wb") as f:
        plistlib.dump(cfg, f, sort_keys=False)

    k = [i for i, x in enumerate(cfg["Kernel"]["Add"]) if x.get("BundlePath") == KEXT["BundlePath"]]
    ba = cfg["NVRAM"]["Add"][APPLE]["boot-args"]
    print(f"{dst}: HibernateMode={cfg['Misc']['Boot']['HibernateMode']} kext_index={k} "
          f"DiscardHibernateMap={cfg['Booter']['Quirks']['DiscardHibernateMap']} "
          f"ResetHwSig={cfg['ACPI']['Quirks']['ResetHwSig']} hbfx_args={[t for t in ba.split() if 'hbfx' in t]}")


if __name__ == "__main__":
    main()
