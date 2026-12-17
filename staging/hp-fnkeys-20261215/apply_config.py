#!/usr/bin/env python3 -I
"""Add or remove SSDT-HPFNKEYS*.aml entries in an OpenCore config.plist (ACPI -> Add only). Idempotent.

    python3 -I apply_config.py add <SSDT-HPFNKEYS.aml|SSDT-HPFNKEYS-PROBE.aml> <in.plist> <out.plist>
    python3 -I apply_config.py remove-all <in.plist> <out.plist>

"add" first removes every SSDT-HPFNKEYS* entry, so the production and probe tables are never both enabled.
"""
import plistlib
import sys

COMMENTS = {
    "SSDT-HPFNKEYS.aml": "hp-fnkeys v2: VoodooPS2 RMCF, HP mic mute e001/e002 -> F20 (hpfnkeysd); macOS only",
    "SSDT-HPFNKEYS-PROBE.aml": "hp-fnkeys v2 PROBE (one boot): e001/e002/e008/e00b/e00c/e078 -> F20/F19/F18/F17/F16/F13",
}


def main():
    a = sys.argv[1:]
    if len(a) == 4 and a[0] == "add" and a[1] in COMMENTS:
        mode, path, src, dst = a
    elif len(a) == 3 and a[0] == "remove-all":
        (mode, src, dst), path = a, None
    else:
        sys.exit(__doc__)
    with open(src, "rb") as f:
        cfg = plistlib.load(f)
    add = cfg["ACPI"]["Add"]
    before = len(add)
    add[:] = [e for e in add if not str(e.get("Path", "")).startswith("SSDT-HPFNKEYS")]
    if path:
        add.append({"Comment": COMMENTS[path], "Enabled": True, "Path": path})
    with open(dst, "wb") as f:
        plistlib.dump(cfg, f, sort_keys=False)
    print(f"{mode} {path or ''}: ACPI Add entries {before} -> {len(add)} ({dst})")


if __name__ == "__main__":
    main()
