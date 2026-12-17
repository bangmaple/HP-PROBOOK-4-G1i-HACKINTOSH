#!/usr/bin/env python3
"""Copy an OpenCore config.plist with PlatformInfo identifiers blanked (strings '', data b'', ints 0).
Keeps the non-identifying keys ocvalidate needs (SystemProductName, SystemMemoryStatus). Usage: IN OUT"""
KEEP = ("SystemProductName", "SystemMemoryStatus")
import plistlib, sys
def blank(v):
    if isinstance(v, dict): return {k: (x if k in KEEP else blank(x)) for k, x in v.items()}
    if isinstance(v, list): return [blank(x) for x in v]
    if isinstance(v, bool): return v
    if isinstance(v, str): return ""
    if isinstance(v, bytes): return b""
    if isinstance(v, int): return 0
    return v
c = plistlib.load(open(sys.argv[1], "rb"))
for k in ("Generic", "DataHub", "Memory", "PlatformNVRAM", "SMBIOS"):
    if k in c["PlatformInfo"]: c["PlatformInfo"][k] = blank(c["PlatformInfo"][k])
plistlib.dump(c, open(sys.argv[2], "wb"), sort_keys=False)
