#!/usr/bin/env python3
"""Edit an OpenCore config.plist for the HPUnfair DRM trial (one step per run).

usage: python3 -I hpunfair-config.py <config.plist> <step> [--dry-run]
  add-kext     add Kernel->Add HPUnfair.kext (right after RestrictEvents.kext), enabled, no boot-arg (inert)
  mask N       set boot-arg hpunfair=N (N in 1..3; 0 removes the token). 4/5/6/7 are refused on this machine.
  remove       remove the hpunfair boot-arg token and the HPUnfair Kernel->Add entry
  status       print what the config currently has (no write)

Makes no backup itself: back up first (README step 0). Never touches PlatformInfo.
"""
import plistlib
import sys

NV = "7C436110-AB2A-4BBB-A880-FE41995C9F82"
ENTRY = {
    "Arch": "x86_64",
    "BundlePath": "HPUnfair.kext",
    "Comment": "HPUnfair 1.0.0: WhateverGreen unfairgva port, boot-arg hpunfair=N (drm-20261215)",
    "Enabled": True,
    "ExecutablePath": "Contents/MacOS/HPUnfair",
    "MaxKernel": "25.99.99",
    "MinKernel": "20.0.0",
    "PlistPath": "Contents/Info.plist",
}


def tokens(p):
    return p["NVRAM"]["Add"][NV]["boot-args"].split()


def set_tokens(p, toks):
    p["NVRAM"]["Add"][NV]["boot-args"] = " ".join(toks)
    dele = p["NVRAM"]["Delete"].setdefault(NV, [])
    if "boot-args" not in dele:
        dele.append("boot-args")


def kext_index(p):
    for i, k in enumerate(p["Kernel"]["Add"]):
        if k.get("BundlePath") == "HPUnfair.kext":
            return i
    return -1


def main():
    if len(sys.argv) < 3:
        print(__doc__)
        return 2
    path, step = sys.argv[1], sys.argv[2]
    dry = "--dry-run" in sys.argv
    with open(path, "rb") as fh:
        p = plistlib.load(fh)
    add = p["Kernel"]["Add"]
    toks = tokens(p)

    if step == "status":
        i = kext_index(p)
        print("HPUnfair entry:", "absent" if i < 0 else f"index {i} Enabled={add[i]['Enabled']}")
        print("hpunfair token:", [t for t in toks if t.startswith("hpunfair=")] or "absent")
        print("unfairgva token (WhateverGreen):", [t for t in toks if t.startswith("unfairgva=")] or "absent")
        weg = [k for k in add if k.get("BundlePath") == "WhateverGreen.kext"]
        print("WhateverGreen.kext Enabled:", weg[0]["Enabled"] if weg else "absent")
        return 0

    if step == "add-kext":
        if kext_index(p) >= 0:
            print("HPUnfair entry already present, nothing to do")
            return 0
        lilu = [i for i, k in enumerate(add) if k.get("BundlePath") == "Lilu.kext"]
        if not lilu:
            print("Lilu.kext not in Kernel->Add, refusing")
            return 1
        anchor = [i for i, k in enumerate(add) if k.get("BundlePath") == "RestrictEvents.kext"]
        pos = (anchor[0] if anchor else lilu[0]) + 1
        if pos <= lilu[0]:
            pos = lilu[0] + 1
        add.insert(pos, dict(ENTRY))
        print(f"inserted HPUnfair.kext at Kernel->Add index {pos} (after {add[pos - 1]['BundlePath']})")
    elif step == "mask":
        n = int(sys.argv[3])
        if n & 4:
            print("refused: bit 4 (hwgva-id board-id swap) also rewrites AppleVPA's board-id lookup and forces "
                  "AppleGVA to an AMD decoder this machine does not have")
            return 1
        if kext_index(p) < 0:
            print("run add-kext first")
            return 1
        toks = [t for t in toks if not t.startswith("hpunfair=")]
        if n:
            toks.append(f"hpunfair={n}")
        set_tokens(p, toks)
        print("boot-args now ends with:", " ".join(toks[-3:]))
    elif step == "remove":
        toks = [t for t in toks if not t.startswith("hpunfair=")]
        set_tokens(p, toks)
        i = kext_index(p)
        if i >= 0:
            del add[i]
        print("removed hpunfair token and HPUnfair entry")
    else:
        print(__doc__)
        return 2

    if len(p["NVRAM"]["Add"][NV]["boot-args"]) > 1000:
        print("warning: boot-args longer than 1000 bytes")
    if dry:
        print("dry run, not written")
        return 0
    with open(path, "wb") as fh:
        plistlib.dump(p, fh, sort_keys=False)
    print("written", path)
    return 0


if __name__ == "__main__":
    sys.exit(main())
