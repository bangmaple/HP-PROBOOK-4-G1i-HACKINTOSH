#!/usr/bin/env python3
r"""acpi-errfix-20261215: same-length byte edits to the project DSDT.aml (HP 8DEA).

OpenCore applies ACPI->Patch before ACPI->Add, so OC patches never reach the
DSDT.aml that replaces the firmware DSDT; these edits are applied to the file.
No package length or table length changes; the checksum is recomputed.

  E1  ECRI (called only from EC0._REG): `ITLB ()` -> `XTLB ()` and `PRIT ()` ->
      `XPRI ()` (only these call sites). Needs SSDT-ECREG.aml (EC0.XTLB/XPRI).
  E2  Scope (_GPE) { If (CondRefOf (GP1E)) { If (GP1E != Zero) { Method (_LC7|_LA7 ...) } } }
      -> both Ifs become Scope (\_GPE) { Noop; Noop; ... } (same PkgLength; the
      patch_dsdt.py If->Scope pattern), methods renamed
      XLC7 / XLA7. Needs SSDT-GPEMLC.aml (re-creates _LC7/_LA7 under GP1E).
  E3  Scope (_SB.PC00) { If (CRFP == One) { If (CWFC == One) { Device (CNVW) ... } } }
      -> both Ifs become Scope (^PC00) { Noop; ... } (same PkgLength, same
      If->Scope pattern), so \_SB.PC00.CNVW is declared at table load instead of
      by module-level code. Removes "Could not install PciConfig handler for Root
      Bridge PC00": ACPICA 2016 runs module-level code by temporarily attaching a
      method object to the parent node (PC00->Type = Method); CNVW's region
      CWAR (SystemMemory, BASE ()) evaluates BASE -> PC2M -> GPCB -> MC.PXBR, the
      first PCI_Config access, whose setup then tries to install the default
      PCI_Config handler on PC00 and AcpiEvInstallSpaceHandler refuses a node of
      type Method with AE_BAD_PARAMETER. Only the PC00 copy is edited (PC02 is
      a separate, disabled root bridge). No SSDT needed. CNVW becomes
      unconditional (CRFP = CWFC = 1 on this machine: CNVW exists live).

Usage: python3 -I dsdt_errfix.py IN.aml OUT.aml --fix E1 [--fix E2] [--fix E3]
"""
import argparse, hashlib, sys

KNOWN_IN = {
    'e5eca497cf0ecf30f89eacb6ae4dcc5707943a71ba9717416150deede11aba48': 'EFI/OC DSDT.aml 2026-12-15 (patch_dsdt.py output)',
    'b25ad6ca0bed3b9461a99ff44b8f184e2c7233083814909b0eb807ff1eeeaea9': 'same + E1',
    '13888276e9659238c63c06ec96635514d39729f57715e3820785e86246687bf2': 'same + E2',
    'ed9ea0e84e76bd059f5b5cc6a8256b94e2b60bcf7e1d8da1796ede4054af2a2e': 'same + E1 + E2',
    'a83b70e4c1f23156e2bd5082b96caac8799e6760ed2453a0149196b3683ad63a': 'same + E1 + E2 + E3',
}
# E3 output hashes are accepted as input too (re-run is a no-op), filled at runtime check below.



def pkglen(b, i):
    n = b[i] >> 6
    v = b[i] & (0x0F if n else 0x3F)
    for k in range(1, n + 1):
        v |= b[i + k] << (8 * k - 4)
    return n + 1, v


def enc_pkglen(v, nbytes):
    assert 1 <= nbytes <= 4
    if nbytes == 1:
        assert v <= 0x3F
        return bytes([v])
    assert v < (1 << (4 + 8 * (nbytes - 1)))
    out = [((nbytes - 1) << 6) | (v & 0x0F)]
    for k in range(1, nbytes):
        out.append((v >> (8 * k - 4)) & 0xFF)
    return bytes(out)


def if_to_scope(b, i, pred, name=b'\\_GPE'):
    """If (pred) {...} at i -> Scope (name) { Noop... ...}, same length, same PkgLength
    bytes (the pattern scripts/patch_dsdt.py already ships at 34 sites: leftover
    predicate bytes become Noop (A3), which ACPICA 2016 does not run as module code)."""
    assert b[i] == 0xA0, hex(i)
    n, v = pkglen(b, i + 1)
    assert bytes(b[i + 1 + n:i + 1 + n + len(pred)]) == pred, hex(i)
    assert len(pred) >= len(name)
    old = bytes(b[i:i + 1 + n + len(pred)])
    new = bytes([0x10]) + old[1:1 + n] + name + b'\xA3' * (len(pred) - len(name))
    assert len(new) == len(old)
    b[i:i + len(old)] = new
    return old, new


def find1(b, pat):
    i = b.find(pat)
    assert i >= 0 and b.find(pat, i + 1) < 0, f'pattern not unique/absent: {pat!r}'
    return i


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('src'); ap.add_argument('dst')
    ap.add_argument('--fix', action='append', choices=['E1', 'E2', 'E3'], required=True)
    ap.add_argument('--any-input', action='store_true', help='skip the input sha256 pin')
    a = ap.parse_args()
    raw = open(a.src, 'rb').read()
    h = hashlib.sha256(raw).hexdigest()
    if h not in KNOWN_IN and not a.any_input:
        sys.exit(f'input sha256 {h} is not a known DSDT.aml (use --any-input to try anyway; patterns are still checked)')
    b = bytearray(raw)
    assert b[:4] == b'DSDT' and int.from_bytes(b[4:8], 'little') == len(b)
    log = []
    have_e1 = b'\x70GBAP\x60XTLBSBTN\x60\x0a\x81XPRI' in b
    have_e2 = b'XLC7' in b and b'XLA7' in b
    E3_DONE = b'\x10\x48\x38^PC00\xa3\x10\x4f\x37^PC00\xa3\x5b\x82\x45\x37CNVW'
    have_e3 = E3_DONE in b
    if 'E3' in a.fix and have_e3:
        log.append('E3 already applied, skipped')
    if 'E1' in a.fix and have_e1:
        log.append('E1 already applied, skipped')
    if 'E2' in a.fix and have_e2:
        log.append('E2 already applied, skipped')
    if 'E1' in a.fix and not have_e1:
        i = find1(b, b'\x70GBAP\x60ITLBSBTN\x60\x0a\x81PRIT')
        j = i + 6
        b[j:j + 4] = b'XTLB'
        k = i + 6 + 4 + 4 + 3
        b[k:k + 4] = b'XPRI'
        log.append(f'E1 {j:#x}: ITLB -> XTLB, {k:#x}: PRIT -> XPRI (ECRI calls)')
    if 'E2' in a.fix and not have_e2:
        G = b'GP1E'
        for m in (b'_LC7', b'_LA7'):
            # outer If (CondRefOf (GP1E)) ... inner If (GP1E != Zero) ... Method (_Lxx
            k = find1(b, m + b'\x00ADBG' if m == b'_LA7' else m + b'\x08ADBG')
            # walk back: 14 <pkglen1> name ; inner If pred 7 bytes ; outer If pred 7 bytes
            assert b[k - 2] == 0x14, hex(k)
            inner_pred = b'\x92\x93' + G + b'\x00'
            ii = k - 2 - len(inner_pred) - 2          # A0 <1-byte pkglen> pred
            assert b[ii] == 0xA0 and bytes(b[ii + 2:ii + 2 + 7]) == inner_pred, hex(ii)
            outer_pred = b'\x5b\x12' + G + b'\x00'
            oi = None
            for back in (2, 3):                        # A0 <1|2-byte pkglen> pred
                c = ii - len(outer_pred) - back
                if b[c] == 0xA0 and pkglen(b, c + 1)[0] == back - 1 and bytes(b[c + back:c + back + 7]) == outer_pred:
                    oi = c
            assert oi is not None, f'outer If not found for {m}'
            # sanity: outer package ends where inner ends (nothing else inside)
            on, ov = pkglen(b, oi + 1); inn, iv = pkglen(b, ii + 1)
            assert oi + 1 + ov == ii + 1 + iv, 'unexpected If nesting'
            o1 = if_to_scope(b, oi, outer_pred)
            o2 = if_to_scope(b, ii, inner_pred)
            b[k:k + 4] = b'X' + m[1:]
            log.append(f'E2 {m.decode()}: If@{oi:#x} {o1[0].hex()} -> {o1[1].hex()}; If@{ii:#x} {o2[0].hex()} -> {o2[1].hex()}; Method name @{k:#x} -> {("X" + m[1:].decode())}')
    if 'E3' in a.fix and not have_e3:
        # Scope (_SB.PC00) { If (CRFP == One) { If (CWFC == One) { Device (CNVW) (PC00 copy)
        pat = b'\xa0\x48\x38\x93CRFP\x01\xa0\x4f\x37\x93CWFC\x01\x5b\x82\x45\x37CNVW'
        oi = find1(b, pat)
        ii = oi + 3 + 6
        # the enclosing Scope must be (_SB.PC00): 10 <pkglen> 2E _SB_ PC00 right before
        sc = b.rfind(b'\x2e_SB_PC00', 0, oi)
        assert sc > 0 and oi - sc == 9 and b[sc - 3] == 0x10, 'enclosing Scope (_SB.PC00) not found'
        sn, sv = pkglen(b, sc - 2)
        on, ov = pkglen(b, oi + 1); inn, iv = pkglen(b, ii + 1)
        assert (on, inn) == (2, 2)
        assert sc - 2 + sv == oi + 1 + ov, 'Scope (_SB.PC00) holds more than the If'
        assert oi + 1 + ov == ii + 1 + iv, 'unexpected If nesting (Else?)'
        o1 = if_to_scope(b, oi, b'\x93CRFP\x01', name=b'^PC00')
        o2 = if_to_scope(b, ii, b'\x93CWFC\x01', name=b'^PC00')
        log.append(f'E3 CNVW(PC00): If@{oi:#x} {o1[0].hex()} -> {o1[1].hex()}; If@{ii:#x} {o2[0].hex()} -> {o2[1].hex()}')
    b[9] = 0
    b[9] = (-sum(b)) & 0xFF
    assert sum(b) & 0xFF == 0 and len(b) == len(raw)
    open(a.dst, 'wb').write(b)
    print('\n'.join(log))
    print(f'in  {h}\nout {hashlib.sha256(b).hexdigest()}  ({len(b)} bytes, checksum {b[9]:#04x})')


if __name__ == '__main__':
    main()
