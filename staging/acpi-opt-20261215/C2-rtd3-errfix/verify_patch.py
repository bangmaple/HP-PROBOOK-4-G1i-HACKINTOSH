#!/usr/bin/env python3
# C2 check: applies the two Find/Replace pairs to a COPY of the firmware
# PLT_RTD3 SSDT (acpi-dump/ssdt10.dat) the way OpenCore does (exact match,
# Count 1, OemTableId + TableLength filter), fixes the checksum and writes
# ssdt10-patched.aml next to this script. The source file is only read.
#
# usage: python3 -I verify_patch.py [path/to/ssdt10.dat]
import os
import sys

SRC = sys.argv[1] if len(sys.argv) > 1 else os.path.expanduser(
    '~/hackintosh/acpi-dump/ssdt10.dat')
HERE = os.path.dirname(os.path.abspath(__file__))

OEM_TABLE_ID = b'PLT_RTD3'
TABLE_LENGTH = 0x275C9

# If ((RD3S == One)) { Scope (\_SB.PC00.RPxx) ...   ->   If ((RD3S == Ones)) ...
# RD3S is a 1-bit NVS field, so "== Ones" is always false: the block that
# ACPICA 2016 fails on ("Invalid type (Method) for target of Scope operator")
# is skipped instead of aborting. Only RP01 and RP06 have RD3S = 1 on this
# BIOS; both ports are function-disabled (not enumerated on PCI).
PATCHES = {
    'RP01': ('9352443353011042fa5c2f035f53425f5043303052503031',
             '9352443353ff1042fa5c2f035f53425f5043303052503031'),
    'RP06': ('9352443353011042fa5c2f035f53425f5043303052503036',
             '9352443353ff1042fa5c2f035f53425f5043303052503036'),
}


def main():
    data = bytearray(open(SRC, 'rb').read())
    assert data[0:4] == b'SSDT', 'not an SSDT'
    assert bytes(data[16:24]) == OEM_TABLE_ID, data[16:24]
    assert len(data) == TABLE_LENGTH, hex(len(data))
    for name, (find, repl) in PATCHES.items():
        f, r = bytes.fromhex(find), bytes.fromhex(repl)
        assert len(f) == len(r), name
        n = data.count(f)
        print(f'{name}: find occurs {n} time(s)')
        assert n == 1, name
        i = data.find(f)
        data[i:i + len(f)] = r
        print(f'{name}: patched at 0x{i:x}')
    data[9] = 0
    data[9] = (-sum(data)) & 0xFF
    assert sum(data) & 0xFF == 0
    out = os.path.join(HERE, 'ssdt10-patched.aml')
    open(out, 'wb').write(data)
    print('wrote', out)


if __name__ == '__main__':
    main()
