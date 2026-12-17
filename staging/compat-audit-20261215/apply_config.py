#!/usr/bin/env python3
"""compat-audit-20261215: apply / revert one staged config change on a COPY of an OpenCore config.plist.

usage: python3 -I apply_config.py IN.plist OUT.plist CHANGE [--off]

CHANGE:
  battery   ACPI->Add SSDT-HPBATS.aml (battery temperature + manufacture date for SMCBatteryManager)
  extdisp1  NVRAM 7C436110 xegfx-disp-ext = 1 (HDMI mirror, installed XeGfx core X1 code) + listed in Delete
  extdisp2  same with value 2 (HDMI + USB-C DP, experimental)
  ecfan-ab  remove the SMCSuperIO generic-EC fan properties from PciRoot(0x0)/Pci(0x1f,0x0) (EC OBF A/B test)
            --off puts back the exact values below.

It never touches PlatformInfo and prints nothing from it. IN and OUT may be the same file only if you
pass a path outside /Volumes/OCBOOT (the user applies to the real EFI themselves; see README.md).
"""
import plistlib, sys, os

G = "7C436110-AB2A-4BBB-A880-FE41995C9F82"
LPC = "PciRoot(0x0)/Pci(0x1f,0x0)"
def die(m):
    print("ERROR:", m); sys.exit(1)

def main():
    a = [x for x in sys.argv[1:] if not x.startswith("--")]
    off = "--off" in sys.argv
    if len(a) != 3:
        print(__doc__); sys.exit(2)
    src, dst, ch = a
    if os.path.realpath(dst).startswith("/Volumes/OCBOOT") and "--i-am-the-user" not in sys.argv:
        die("refusing to write into /Volumes/OCBOOT (add --i-am-the-user if you, the user, mean it)")
    c = plistlib.load(open(src, "rb"))
    if ch == "battery":
        add = c["ACPI"]["Add"]
        ent = [e for e in add if e.get("Path") == "SSDT-HPBATS.aml"]
        if off:
            for e in ent: e["Enabled"] = False
            print("SSDT-HPBATS.aml disabled" if ent else "SSDT-HPBATS.aml not present (nothing to do)")
        else:
            if ent:
                ent[0]["Enabled"] = True
            else:
                add.append({"Comment": "compat-audit-20261215: SSDT-HPBATS v2 battery temp + mfg date (CBIS/CBSS)",
                            "Enabled": True, "Path": "SSDT-HPBATS.aml"})
            print("SSDT-HPBATS.aml enabled")
    elif ch in ("extdisp1", "extdisp2"):
        nv = c["NVRAM"]; addg = nv["Add"].setdefault(G, {}); delg = nv["Delete"].setdefault(G, [])
        if off:
            addg.pop("xegfx-disp-ext", None)
            if "xegfx-disp-ext" not in delg: delg.append("xegfx-disp-ext")   # keep in Delete: clears it on boot
            print("xegfx-disp-ext removed from Add (kept in Delete -> cleared at next boot)")
        else:
            v = 1 if ch == "extdisp1" else 2
            addg["xegfx-disp-ext"] = v.to_bytes(4, "little")
            if "xegfx-disp-ext" not in delg: delg.append("xegfx-disp-ext")
            print(f"xegfx-disp-ext = {v} (Add + Delete)")
    elif ch == "ecfan-ab":
        dp = c["DeviceProperties"]["Add"]
        keys = ["ec-device", "fan-count", "fan0-addr", "fan0-dividend", "fan0-size"]
        saved = os.path.join(os.path.dirname(os.path.abspath(__file__)), "ec-obf-ab", "fan-props-saved.plist")
        if off:
            if not os.path.exists(saved): die("no saved fan props at " + saved)
            dp.setdefault(LPC, {}).update(plistlib.load(open(saved, "rb")))
            print("fan props restored on", LPC)
        else:
            cur = dp.get(LPC, {})
            have = {k: cur[k] for k in keys if k in cur}
            if not have: die("no fan props found on " + LPC + " (already removed?)")
            os.makedirs(os.path.dirname(saved), exist_ok=True)
            if not os.path.exists(saved):
                plistlib.dump(have, open(saved, "wb"))
            for k in have: del cur[k]
            if not cur: del dp[LPC]
            print("removed", sorted(have), "from", LPC, "(saved to", saved + ")")
    else:
        die("unknown change " + ch)
    plistlib.dump(c, open(dst, "wb"))

if __name__ == "__main__":
    main()
