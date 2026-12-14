"""Convert an x2APIC-only MADT (type 9 / 0x0A entries) into a legacy
Local APIC MADT (type 0 / 4) that macOS understands.
Usage: python3 mkmadt.py apic.dat APIC.aml
"""
import struct, sys


def convert(raw):
    hdr = bytearray(raw[:44])  # 36-byte SDT header + LAPIC addr + flags
    out = bytearray()
    off, stats = 44, {'lapic': 0, 'enabled': 0, 'nmi': 0, 'copied': 0}
    while off < len(raw):
        t, ln = raw[off], raw[off + 1]
        body = raw[off:off + ln]
        if t == 9:  # Processor Local x2APIC
            _, apic_id, flags, uid = struct.unpack_from('<HIII', body, 2)
            if uid > 0xFE:
                raise ValueError(f'x2APIC UID {uid:#x} does not fit 8-bit ProcId')
            aid = apic_id if apic_id <= 0xFE else 0xFF
            if flags & 1 and aid == 0xFF:
                raise ValueError(f'enabled CPU uid {uid} has APIC ID {apic_id:#x} > 0xFE')
            out += struct.pack('<BBBBI', 0, 8, uid, aid, flags)
            stats['lapic'] += 1
            stats['enabled'] += flags & 1
        elif t == 0x0A:  # Local x2APIC NMI
            flags, uid, lint = struct.unpack_from('<HIB', body, 2)
            out += struct.pack('<BBBHB', 4, 6, 0xFF if uid == 0xFFFFFFFF else uid & 0xFF, flags, lint)
            stats['nmi'] += 1
        else:
            out += body
            stats['copied'] += 1
        off += ln
    tbl = hdr + out
    struct.pack_into('<I', tbl, 4, len(tbl))
    tbl[9] = 0
    tbl[9] = (-sum(tbl)) & 0xFF
    return bytes(tbl), stats


def check(tbl):
    assert tbl[:4] == b'APIC' and struct.unpack_from('<I', tbl, 4)[0] == len(tbl)
    assert sum(tbl) & 0xFF == 0, 'bad checksum'
    off, types = 44, set()
    while off < len(tbl):
        types.add(tbl[off]); off += tbl[off + 1]
    assert off == len(tbl) and not types & {9, 0x0A}, types
    return types


if __name__ == '__main__':
    src = open(sys.argv[1], 'rb').read()
    tbl, st = convert(src)
    types = check(tbl)
    open(sys.argv[2], 'wb').write(tbl)
    print(f'in={len(src)}B out={len(tbl)}B subtable types={sorted(types)} {st}')
