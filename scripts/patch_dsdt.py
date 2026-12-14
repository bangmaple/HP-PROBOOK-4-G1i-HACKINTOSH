r"""Make the HP ProBook 4 G1i DSDT loadable by macOS (AppleACPIPlatform = ACPICA 20160930).

Problem: HP/Intel code defines XHCI, HDAS, I2Cx, CNVW, ... inside module-level
`If ((PCHS != 0x04)) {...}` blocks. ACPICA 2016 defers module-level If bodies, so a load-time
`Scope (_SB.PC00.HDAS)` later in the table fails with AE_NOT_FOUND and the WHOLE DSDT is
discarded (every name -> AE_NOT_FOUND, no devices, no boot).

Fix: rewrite selected module-level If blocks whose predicate is constant-true on this machine
into Scope blocks of the *same byte length* (no package lengths change):
    A0 <pkglen> <predicate>            If (pred) { body }
 -> 10 <pkglen> <NameString> A3...     Scope (<current scope>) { Noop...; body }
NameString is `\` (5C 00) at table level, or `^SEG` (parent-prefix + own name) inside a
Device/Scope named SEG. Remaining predicate bytes become Noop (A3), harmless.

Usage: python3 -I patch_dsdt.py dsdt.aml mlc.tsv out/DSDT.aml
"""
import struct, sys

# Hardware facts (Windows): PCHS != 4 (GPI0 = INTC105E), PCHA = 0 (no PC02),
# XHCI 777D: PU2C = 10 HS ports (+USR1/2 at 11/12), PU3C = 2 SS ports (13/14).
TRUE_PREDICATES = {
    '(PCHS != 0x04))',
    '(PCHA == Zero))',
    'CondRefOf (PU2C))',
    'CondRefOf (PU3C))',
    *[f'({n} <= PU2C))' for n in ('One', '0x02', '0x03', '0x04', '0x05', '0x06', '0x07', '0x08', '0x09', '0x0A')],
    *[f'({n} <= PU3C))' for n in ('One', '0x02')],
}


def name_len(b, i):
    j = i
    while b[j] in (0x5C, 0x5E):
        j += 1
    if b[j] == 0x00:
        return j + 1 - i
    if b[j] == 0x2E:
        return j + 9 - i
    if b[j] == 0x2F:
        return j + 2 + 4 * b[j + 1] - i
    return j + 4 - i


def term_len(b, i):
    """Length of a predicate TermArg (subset of AML used in these predicates)."""
    op = b[i]
    if op in (0x00, 0x01, 0xFF):
        return 1
    if op == 0x0A:
        return 2
    if op == 0x0B:
        return 3
    if op == 0x0C:
        return 5
    if op == 0x92:                      # LNot
        return 1 + term_len(b, i + 1)
    if op in (0x90, 0x91, 0x93, 0x94, 0x95):   # LAnd LOr LEqual LGreater LLess
        a = term_len(b, i + 1)
        return 1 + a + term_len(b, i + 1 + a)
    if op == 0x5B and b[i + 1] == 0x12:  # CondRefOf(SuperName, Target)
        n = name_len(b, i + 2)
        return 2 + n + name_len(b, i + 2 + n)
    if op in (0x5C, 0x5E, 0x2E, 0x2F, 0x5F) or 0x41 <= op <= 0x5A:
        return name_len(b, i)
    raise ValueError(f'unsupported predicate opcode {op:#x} at {i:#x}')


def main(src, tsv, dst):
    aml = bytearray(open(src, 'rb').read())
    assert aml[:4] == b'DSDT'
    done, skipped = [], []
    for row in open(tsv, encoding='latin-1'):
        off, depth, parent, kind, pred, line = row.rstrip('\n').split('\t')
        off = int(off, 16)
        import os, re as _re
        if kind != 'If' or pred not in TRUE_PREDICATES or (os.environ.get('EXCLUDE') and _re.search(os.environ['EXCLUDE'], pred + ' ' + parent + ' ' + hex(off))):
            continue
        if parent in ('', 'PC02') or not parent.replace('\\', 'R').isalnum() and parent != '\\':
            skipped.append((hex(off), pred, parent, 'parent')); continue
        assert aml[off] == 0xA0
        n = (aml[off + 1] >> 6) + 1
        pkglen = aml[off + 1] & (0x3F if n == 1 else 0x0F)
        for k in range(1, n):
            pkglen |= aml[off + 1 + k] << (4 + 8 * (k - 1))
        p = off + 1 + n
        plen = term_len(aml, p)
        end = off + 1 + pkglen
        if end < len(aml) and aml[end] == 0xA1:
            skipped.append((hex(off), pred, parent, 'has Else')); continue
        ns = b'\x5c\x00' if parent == '\\' else b'\x5e' + parent.ljust(4, '_').encode()
        if len(ns) > plen:
            skipped.append((hex(off), pred, parent, 'predicate too short')); continue
        aml[off] = 0x10
        aml[p:p + plen] = ns + b'\xa3' * (plen - len(ns))
        done.append((hex(off), pred, parent, line))
    # Else branch of `If (CondRefOf (\_SB.PC02))` inside Scope(_SB) holds a RELATIVE
    # `Scope (_SB.PC00)` -> \_SB._SB.PC00 under deferred execution (AE_NOT_FOUND). It only
    # creates Device(AWAC), which is disabled on macOS (STAS=1). Retarget to PC00.LPCB (same 9 bytes).
    pat = bytes.fromhex("a1433c10403c2e") + b"_SB_PC00"
    if aml.count(pat) == 1:
        k = aml.find(pat) + 7
        aml[k:k + 8] = b"PC00LPCB"
        done.append((hex(k), "AWAC Else scope _SB.PC00 -> PC00.LPCB", "_SB", "-"))
    # OpenCore applies ACPI->Patch to firmware tables BEFORE ACPI->Add replaces the DSDT
    # (see opencore log: "Patching DSDT ..." precedes "Replaced DSDT"), so bake renames in here.
    n_osi = aml.count(b'_OSI')
    aml[:] = aml.replace(b'_OSI', b'XOSI')
    cnvw = bytes.fromhex('14085f535441 00a4 01 14065f4f4e5f'.replace(' ', ''))
    n_cnvw = aml.count(cnvw)
    aml[:] = aml.replace(cnvw, bytes.fromhex('14085f535441 00a4 ff 14065f4f4e5f'.replace(' ', '')))
    done.append(('-', f'baked renames: _OSI->XOSI x{n_osi}, CNVW _STA->Ones x{n_cnvw}', '-', '-'))
    # HP "Real-Time Clock Power Loss (005)" POST error: AppleRTC writes CMOS bytes HP checksums.
    # Shrink RTC _CRS IO(0x70) length 8 -> 2 so macOS only touches the index/data pair (tonymacx86 fix).
    rtc_old, rtc_new = bytes.fromhex('4701700070000108'), bytes.fromhex('4701700070000102')
    n_rtc = aml.count(rtc_old)
    aml[:] = aml.replace(rtc_old, rtc_new)
    done.append(('-', f'RTC IO(0x70) len 8->2 x{n_rtc}', '-', '-'))
    aml[9] = 0
    aml[9] = (-sum(aml)) & 0xFF
    open(dst, 'wb').write(aml)
    for d in done:
        print('flattened', *d)
    for s in skipped:
        print('skipped  ', *s)
    print(f'{len(done)} blocks flattened -> {dst} ({len(aml)} bytes, checksum ok={sum(aml) & 0xFF == 0})')


if __name__ == '__main__':
    main(*sys.argv[1:4])
