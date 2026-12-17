"""Offline emulation of OpenCore 1.0.8 ACPI -> Patch semantics (OcAcpiLib AcpiApplyPatch):
  * a patch applies to every table whose TableSignature / OemTableId / TableLength match
    (an all-zero / empty filter field matches any table);
  * inside one table: skip the first `Skip` matches, then replace up to `Count` matches
    (Count 0 = all), searching left to right without overlapping a replaced window;
  * a Find that is not present replaces nothing (OpenCore logs "replaced 0" and continues);
  * Base/Limit/Mask are not used by this project (see README: OpenCore's ACPI parser
    cannot walk this HP DSDT, so Base lookups would make patches silently skip);
  * the checksum of a patched table is refreshed.
Patches are applied in list order to the firmware tables only (OpenCore order:
Delete -> Patch -> Add, OpenCoreAcpi.c OcLoadAcpiSupport), never to ACPI->Add tables.
"""
import struct


def table_ids(b):
    return b[0:4], b[16:24], struct.unpack('<I', b[4:8])[0]


def fix_checksum(b):
    b[9] = 0
    b[9] = (-sum(b)) & 0xFF


def apply_patch(tables, p, log=None):
    """tables: dict name -> bytearray (modified in place). p: dict with bytes Find/Replace,
    TableSignature (4 bytes or b''), OemTableId (8 bytes or b''), TableLength, Count, Skip.
    Returns {table name: replaced count}."""
    find, repl = p['Find'], p['Replace']
    assert len(find) == len(repl) and len(find) > 0
    res = {}
    for name, b in tables.items():
        sig, oem, ln = table_ids(b)
        if p.get('TableSignature') and p['TableSignature'] != sig:
            continue
        if p.get('OemTableId') and p['OemTableId'] != oem:
            continue
        if p.get('TableLength') and p['TableLength'] != ln:
            continue
        skip, count, done, i = p.get('Skip', 0), p.get('Count', 0), 0, 0
        while True:
            i = b.find(find, i)
            if i < 0:
                break
            if skip:
                skip -= 1
                i += 1
                continue
            b[i:i + len(repl)] = repl
            done += 1
            i += len(repl)
            if count and done >= count:
                break
        if done:
            fix_checksum(b)
        res[name] = done
        if log is not None:
            log.append(f"{p['Comment'][:70]:70s} {name}: replaced {done} of {count}")
    return res


def plist_entry(p):
    return {
        'Base': '', 'BaseSkip': 0,
        'Comment': p['Comment'],
        'Count': p.get('Count', 0),
        'Enabled': True,
        'Find': bytes(p['Find']),
        'Limit': 0,
        'Mask': b'',
        'OemTableId': bytes(p.get('OemTableId', b'')),
        'Replace': bytes(p['Replace']),
        'ReplaceMask': b'',
        'Skip': p.get('Skip', 0),
        'TableLength': p.get('TableLength', 0),
        'TableSignature': bytes(p.get('TableSignature', b'')),
    }
