#!/usr/bin/env python3
r"""acpi-split-20261216: apply the ACPI delta to an OpenCore config.plist (EFI/OC or EFI/OCXE).

Only the ACPI section changes:
  ACPI/Add    - remove the DSDT.aml entry (no full DSDT replacement any more)
              - SSDT-GPEMLC: comment -> v2 (the .aml file is replaced by install.sh)
              - SSDT-ECREG : comment updated (now needs the acpi-split E1 patch)
              - add SSDT-RTCFIX.aml and SSDT-CNVWSTA.aml right after SSDT-GPEMLC
  ACPI/Patch  - remove the two GLOBAL legacy patches (any table, Count 0):
                  _OSI -> XOSI            (5f4f5349 -> 584f5349)
                  CNVW _STA One -> Ones   (14085f53544100a40114065f4f4e5f -> ...ff...)
              - insert the 26 acpi-split DSDT patches (TableSignature DSDT, OemTableId 8DEA)
                at the top; the acpi-opt C2 PLT_RTD3 patches and anything else stay as they are
  ACPI/Delete, ACPI/Quirks - unchanged
usage:
  apply_acpi_split.py apply IN.plist OUT.plist PATCHES.plist   (refuses unless IN is in the pre state)
  apply_acpi_split.py state IN.plist                           (prints pre | post | unknown + reasons)
  apply_acpi_split.py acpi IN.plist OUT.plist                  (writes only the ACPI dict, for review)
"""
import plistlib, sys

G_OSI = (bytes.fromhex('5f4f5349'), bytes.fromhex('584f5349'))
G_CNVW = (bytes.fromhex('14085f53544100a40114065f4f4e5f'), bytes.fromhex('14085f53544100a4ff14065f4f4e5f'))
NEW_ADD = [
    {'Comment': 'acpi-split-20261216: RTC _CRS IO(0x70) length 2 on Darwin only (needs acpi-split RTC patch)',
     'Enabled': True, 'Path': 'SSDT-RTCFIX.aml'},
    {'Comment': 'acpi-split-20261216: CNVW.WRST._STA Ones on Darwin only (needs acpi-split CNVW patch)',
     'Enabled': True, 'Path': 'SSDT-CNVWSTA.aml'},
]
GPEMLC_COMMENT = 'acpi-split-20261216 SSDT-GPEMLC v2: _LC7/_LA7 under GP1E, only if renamed (needs acpi-split E2 patches)'
ECREG_COMMENT = 'acpi-errfix E1 SSDT-ECREG: EC0._REG/ECRI 8-bit ITLB + PRIT deferred, Darwin only (needs acpi-split E1 patch)'


def is_global(e, pair):
    return (e.get('Find') == pair[0] and e.get('Replace') == pair[1]
            and not e.get('TableSignature', b'').strip(b'\0') and not e.get('OemTableId', b'').strip(b'\0'))


def state(cfg):
    a = cfg['ACPI']
    paths = [e.get('Path') for e in a['Add']]
    split = [e for e in a['Patch'] if str(e.get('Comment', '')).startswith('acpi-split')]
    glob = [e for e in a['Patch'] if is_global(e, G_OSI) or is_global(e, G_CNVW)]
    why = []
    if 'DSDT.aml' in paths and not split and len(glob) == 2 and 'SSDT-RTCFIX.aml' not in paths:
        for need in ('SSDT-XOSI.aml', 'SSDT-ECREG.aml', 'SSDT-GPEMLC.aml'):
            e = next((x for x in a['Add'] if x.get('Path') == need), None)
            if not e or not e.get('Enabled'):
                why.append(f'{need} missing or disabled')
        if not next(x for x in a['Add'] if x.get('Path') == 'DSDT.aml').get('Enabled'):
            why.append('DSDT.aml entry present but disabled')
        return ('pre' if not why else 'unknown'), why
    if 'DSDT.aml' not in paths and len(split) == 26 and not glob and 'SSDT-RTCFIX.aml' in paths and 'SSDT-CNVWSTA.aml' in paths:
        return 'post', why
    why.append(f'DSDT.aml entry={"DSDT.aml" in paths} acpi-split patches={len(split)} global legacy patches={len(glob)}')
    return 'unknown', why


def apply(cfg, new_patches):
    st, why = state(cfg)
    if st != 'pre':
        raise SystemExit(f'refusing: config is not in the expected pre state ({st}): {why}')
    a = cfg['ACPI']
    a['Add'] = [e for e in a['Add'] if e.get('Path') != 'DSDT.aml']
    for e in a['Add']:
        if e.get('Path') == 'SSDT-GPEMLC.aml':
            e['Comment'] = GPEMLC_COMMENT
        if e.get('Path') == 'SSDT-ECREG.aml':
            e['Comment'] = ECREG_COMMENT
    i = next(k for k, e in enumerate(a['Add']) if e.get('Path') == 'SSDT-GPEMLC.aml')
    a['Add'][i + 1:i + 1] = [dict(x) for x in NEW_ADD]
    rest = [e for e in a['Patch'] if not (is_global(e, G_OSI) or is_global(e, G_CNVW))]
    assert len(rest) == len(a['Patch']) - 2
    a['Patch'] = [dict(p) for p in new_patches] + rest
    assert state(cfg)[0] == 'post', state(cfg)
    return cfg


if __name__ == '__main__':
    cmd = sys.argv[1]
    cfg = plistlib.load(open(sys.argv[2], 'rb'))
    if cmd == 'state':
        st, why = state(cfg)
        print(st, *why, sep='\n  ')
    elif cmd == 'apply':
        pats = plistlib.load(open(sys.argv[4], 'rb'))
        assert len(pats) == 26
        apply(cfg, pats)
        with open(sys.argv[3], 'wb') as f:
            plistlib.dump(cfg, f)
        print('applied: ACPI/Add', len(cfg['ACPI']['Add']), 'entries, ACPI/Patch', len(cfg['ACPI']['Patch']), 'entries')
    elif cmd == 'acpi':
        with open(sys.argv[3], 'wb') as f:
            plistlib.dump(cfg['ACPI'], f)
    else:
        raise SystemExit(__doc__)
