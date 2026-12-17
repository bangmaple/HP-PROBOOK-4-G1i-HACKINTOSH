#!/usr/bin/env python3
"""acpi-errfix-20261215: add/remove the ACPI->Add entries for E1/E2 in a config.plist COPY.

  python3 -I apply_config.py CONFIG --add E1 [--add E2]      (idempotent)
  python3 -I apply_config.py CONFIG --remove E1 [--remove E2]
Only ACPI->Add is touched; prints a one-line summary per change (no PlatformInfo output).
"""
import argparse, plistlib, sys

ENTRIES = {
    'E1': ('SSDT-ECREG.aml', 'acpi-errfix-20261215 E1: EC0._REG/ECRI 8-bit ITLB + PRIT deferred (needs E1 DSDT.aml)'),
    'E2': ('SSDT-GPEMLC.aml', 'acpi-errfix-20261215 E2: _LC7/_LA7 GP1E module code outside \\_GPE (needs E2 DSDT.aml)'),
}

ap = argparse.ArgumentParser()
ap.add_argument('config')
ap.add_argument('--add', action='append', default=[], choices=ENTRIES)
ap.add_argument('--remove', action='append', default=[], choices=ENTRIES)
a = ap.parse_args()
with open(a.config, 'rb') as f:
    cfg = plistlib.load(f)
add = cfg['ACPI']['Add']
for k in a.remove:
    path = ENTRIES[k][0]
    n = len(add)
    add[:] = [e for e in add if e.get('Path') != path]
    print(f'{k}: removed {n - len(add)} ACPI->Add entr{"y" if n - len(add) == 1 else "ies"} for {path}')
for k in a.add:
    path, comment = ENTRIES[k]
    ex = [e for e in add if e.get('Path') == path]
    if ex:
        for e in ex:
            e['Enabled'] = True
        print(f'{k}: {path} already listed, enabled')
        continue
    add.append({'Comment': comment, 'Enabled': True, 'Path': path})
    print(f'{k}: added ACPI->Add {path} (index {len(add) - 1})')
with open(a.config, 'wb') as f:
    plistlib.dump(cfg, f, sort_keys=False)
