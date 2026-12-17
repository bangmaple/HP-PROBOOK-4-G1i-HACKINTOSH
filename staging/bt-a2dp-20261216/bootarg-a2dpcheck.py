#!/usr/bin/env python3
"""bootarg-a2dpcheck.py add|remove|show [OC|OCXE|both] [--apply]

Adds/removes the token -btlfxa2dpcheck in NVRAM Add 7C436110-...:boot-args.
Dry run by default (prints the result); --apply writes, after a backup to
~/hackintosh/backups/config-<P>-btlfxa2dpcheck-<ts>.plist, checks that boot-args
stays in NVRAM Delete, keeps length < 1015 bytes, and runs ocvalidate.
The token is inserted right after -btleadv (early, never at the tail: 1023-byte limit).
"""
import os, plistlib, shutil, subprocess, sys, time

TOKEN = "-btlfxa2dpcheck"
GUID = "7C436110-AB2A-4BBB-A880-FE41995C9F82"
OCV = os.path.expanduser("~/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate")
args = [a for a in sys.argv[1:] if not a.startswith("--")]
apply = "--apply" in sys.argv
cmd = args[0] if args else "show"
which = args[1] if len(args) > 1 else "OCXE"
profiles = ["OC", "OCXE"] if which == "both" else [which]

for p in profiles:
    path = f"/Volumes/OCBOOT/EFI/{p}/config.plist"
    with open(path, "rb") as f:
        c = plistlib.load(f)
    ba = c["NVRAM"]["Add"][GUID]["boot-args"]
    toks = ba.split()
    if cmd == "add" and TOKEN not in toks:
        i = toks.index("-btleadv") + 1 if "-btleadv" in toks else len(toks)
        toks.insert(i, TOKEN)
    elif cmd == "remove":
        toks = [t for t in toks if t != TOKEN]
    new = " ".join(toks)
    n = len(new.encode())
    print(f"{p}: {len(ba.encode())} -> {n} bytes, has token: {TOKEN in toks}")
    if n >= 1015:
        sys.exit(f"{p}: boot-args would be {n} bytes (>= 1015); refusing")
    if "boot-args" not in c["NVRAM"]["Delete"].get(GUID, []):
        sys.exit(f"{p}: boot-args missing from NVRAM Delete; fix that first")
    if cmd == "show" or new == ba or not apply:
        if cmd != "show" and new != ba:
            print("  (dry run; add --apply to write)")
        continue
    bk = os.path.expanduser(f"~/hackintosh/backups/config-{p}-btlfxa2dpcheck-{time.strftime('%Y%m%d-%H%M%S')}.plist")
    shutil.copy2(path, bk)
    c["NVRAM"]["Add"][GUID]["boot-args"] = new
    with open(path, "wb") as f:
        plistlib.dump(c, f)
    print(f"  written; backup {bk}")
    print("  " + subprocess.run([OCV, path], capture_output=True, text=True).stdout.strip().splitlines()[-1])
