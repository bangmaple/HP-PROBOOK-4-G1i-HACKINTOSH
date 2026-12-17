#!/usr/bin/env python3
r"""acpi-split-20261216: turn the project's patched DSDT.aml (a83b70e4, full DSDT replacement)
into OpenCore ACPI -> Patch entries on the *firmware* DSDT + small SSDTs.

Inputs (read-only):
  FW_DSDT   pristine firmware DSDT (acpi-dump/dsdt.dat, HPQOEM 8DEA, 359504 bytes, ab3958df)
  PROVEN    the DSDT.aml installed in EFI/OC + EFI/OCXE today (a83b70e4) - every structural
            edit below is copied byte-for-byte from it (already proven on hardware), except
            AWAC (corrected) and the parts that move into Darwin-gated SSDTs.
Outputs (OUT dir):
  patches.json           every patch, hex, with site/rationale/group
  acpi-patch-DSDT.plist  the new DSDT patch entries (plist array)
  DSDT-ocpatched.aml     firmware DSDT after emulated OpenCore patching (for tests only)
  make_split.log         uniqueness / overlap / application report

usage: python3 -I make_split.py FW_DSDT PROVEN OUT
"""
import hashlib, json, os, plistlib, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import ocpatch

SIG, OEM = b'DSDT', b'8DEA    '
FW_SHA = 'ab3958df6b061f617e34851cce3848b6603758c03103487d1eb15886d237867f'
PROVEN_SHA = 'a83b70e4c1f23156e2bd5082b96caac8799e6760ed2453a0149196b3683ad63a'
FW_LEN = 359504

# Structural ACPICA-2016 fixes copied from PROVEN: (offset of If opcode, window length, label).
# The XHCI.RHUB USB sites exist twice, byte-identical over ~1.5 KB: PC00 (live) and PC02 (inside
# the root-level `If (PCHA != Zero)` at 0x1dcb2, never executed here because PCHA = 0). No unique
# window exists, so those patches use Count = 2 and must match exactly the twin pair (as PROVEN
# did). The PC02 half is dead code on every OS; patching it changes nothing anywhere.
TWIN = 0x1ece3 - 0x18cf4
STRUCT = [
    (0x01696f, 9,  'If (PCHA == Zero) in Scope(_SB.PC00) -> Scope(^PC00)  [IICB/I2C helpers]'),
    (0x017eb0, 10, 'If (PCHS != 4) in Scope(_SB.PC00) -> Scope(^PC00)'),
    (0x01841d, 12, 'root If (PCHS != 4) -> Scope(\\)  [PC00 devices: XHCI, HDAS, ...]'),
    (0x018cf4, 19, 'XHCI.RHUB If (CondRefOf (PU2C)) + If (1 <= PU2C) -> Scope(^RHUB) x2 [HS01]'),
    (0x018d14, 10, 'XHCI.RHUB If (2 <= PU2C) -> Scope(^RHUB) [HS02]'),
    (0x018d2c, 11, 'XHCI.RHUB If (3 <= PU2C) -> Scope(^RHUB) [HS03]'),
    (0x018dce, 10, 'XHCI.RHUB If (4 <= PU2C) -> Scope(^RHUB) [HS04]'),
    (0x018de6, 11, 'XHCI.RHUB If (5 <= PU2C) -> Scope(^RHUB) [HS05]'),
    (0x018e88, 10, 'XHCI.RHUB If (6 <= PU2C) -> Scope(^RHUB) [HS06]'),
    (0x018ea0, 10, 'XHCI.RHUB If (7 <= PU2C) -> Scope(^RHUB) [HS07]'),
    (0x018eb8, 10, 'XHCI.RHUB If (8 <= PU2C) -> Scope(^RHUB) [HS08]'),
    (0x018ed0, 10, 'XHCI.RHUB If (9 <= PU2C) -> Scope(^RHUB) [HS09]'),
    (0x018ee8, 10, 'XHCI.RHUB If (10 <= PU2C) -> Scope(^RHUB) [HS10]'),
    (0x018f89, 19, 'XHCI.RHUB If (CondRefOf (PU3C)) + If (1 <= PU3C) -> Scope(^RHUB) x2 [SS01]'),
    (0x018fb0, 10, 'XHCI.RHUB If (2 <= PU3C) -> Scope(^RHUB) [SS02]'),
    (0x01a2d3, 12, 'root If (PCHS != 4) -> Scope(\\)  [PC00 devices, incl. CNVW scope]'),
    (0x049b00, 9,  'root If (PCHA == Zero) -> Scope(\\)  [HDAS.RTKC ...]'),
    (0x0576ce, 9,  'root If (PCHA == Zero) -> Scope(\\)  [RP12 ...]'),
]
DROPPED_PC02 = []


def sha(b):
    return hashlib.sha256(bytes(b)).hexdigest()


def count(b, pat):
    n, i = 0, b.find(pat)
    while i >= 0:
        n += 1
        i = b.find(pat, i + 1)
    return n


def hits(b, pat):
    out, i = [], b.find(pat)
    while i >= 0:
        out.append(i)
        i = b.find(pat, i + 1)
    return out


def uniq_window(fw, off, n, min_ctx=4, max_ctx=64, twin=None):
    """Grow right context after [off, off+n) until the Find hits only `off` (or exactly
    off and off+twin when twin is given)."""
    want = [off] if twin is None else [off, off + twin]
    for ctx in range(min_ctx, max_ctx + 1):
        if hits(fw, bytes(fw[off:off + n + ctx])) == want:
            return n + ctx
    raise SystemExit(f'cannot make window at {off:#x} unique')


def main(fw_path, proven_path, out):
    fw = bytearray(open(fw_path, 'rb').read())
    pv = bytearray(open(proven_path, 'rb').read())
    assert sha(fw) == FW_SHA and len(fw) == FW_LEN, 'unexpected firmware DSDT'
    assert sha(pv) == PROVEN_SHA, 'unexpected proven DSDT.aml'
    assert fw[16:24] == OEM
    os.makedirs(out, exist_ok=True)
    P, log = [], []

    def add(group, off, find, repl, comment, why, count_=1, length_pin=False):
        assert len(find) == len(repl)
        P.append(dict(group=group, site=f'{off:#07x}', Comment=comment, why=why, expect=count_ or 26,
                      Find=bytes(find), Replace=bytes(repl), Count=count_, Skip=0,
                      TableSignature=SIG, OemTableId=OEM,
                      TableLength=FW_LEN if length_pin else 0))

    # A. structural If -> Scope (proven bytes)
    for off, n, label in STRUCT:
        assert fw[off] == 0xA0 and pv[off] == 0x10, hex(off)
        usb = 0x18cf4 <= off <= 0x18fb0
        w = uniq_window(fw, off, n, twin=TWIN if usb else None)
        f, r = fw[off:off + w], pv[off:off + n] + fw[off + n:off + w]
        assert pv[off + n:off + w] == fw[off + n:off + w]
        if usb:
            assert pv[off + TWIN:off + TWIN + n] == pv[off:off + n]
        add('A-load', off, f, r, f'acpi-split A: {label}' + (' [Count 2: PC00 + dead PC02 twin]' if usb else ''),
            'ACPICA 2016 (macOS) defers module-level If bodies; a later load-time Scope() into an object '
            'created there fails and macOS drops the whole DSDT. Predicate is constant-true on this '
            'machine, so Scope() is identical on every OS.', count_=2 if usb else 1)

    # A. AWAC: root `If (PCHS == 4) {..} Else { Scope (_SB.PC00) { Device (AWAC) } }`.
    # ACPICA 2016 merges adjacent module-level blocks by AML adjacency (AcpiPsLinkModuleCode), so
    # this root Else runs inside the preceding Scope(_SB) group and `_SB.PC00` resolves to
    # \_SB._SB.PC00 (AE_NOT_FOUND). PROVEN retargeted it to `PC00.LPCB`, which is wrong on
    # Windows (inline execution at root -> \PC00.LPCB, AWAC lost). Corrected: Else -> Scope with
    # the absolute path \_SB.PC00 (10 bytes) + 2 Noop, same length/PkgLength. PCHS != 4 here, so
    # the Else always ran: identical on every OS, AWAC at \_SB.PC00.AWAC as in firmware.
    off = 0x164e2
    old = bytes.fromhex('a1433c10403c2e') + b'_SB_PC00'
    assert bytes(fw[off:off + 15]) == old
    new = bytes.fromhex('10433c') + b'\\.' + b'_SB_PC00' + b'\xa3\xa3'
    new = new.replace(b'\\.', b'\x5c\x2e')
    assert len(new) == 15
    w = uniq_window(fw, off, 15, min_ctx=4)
    add('A-load', off, fw[off:off + w], new + fw[off + 15:off + w],
        'acpi-split A: root Else { Scope (_SB.PC00) { AWAC } } -> Scope (\\_SB.PC00) (PCHS != 4)',
        'ACPICA 2016 runs this Else in the preceding Scope(_SB) group (AE_NOT_FOUND for '
        '\\_SB._SB.PC00). Absolute path, AWAC stays at \\_SB.PC00.AWAC on every OS (PROVEN moved it '
        'to PC00.LPCB, which breaks AWAC for Windows booted through OpenCore).')

    # E3 (cosmetic, proven): CNVW If (CRFP == 1) { If (CWFC == 1) { Device (CNVW) -> Scope(^PC00) x2
    off = 0x1b282
    f = fw[off:off + 26]
    assert bytes(f) == b'\xa0\x48\x38\x93CRFP\x01\xa0\x4f\x37\x93CWFC\x01\x5b\x82\x45\x37CNVW'
    w = uniq_window(fw, off, 18, min_ctx=8)
    add('E3-cnvw', off, fw[off:off + w], pv[off:off + 18] + fw[off + 18:off + w],
        'acpi-split E3: CNVW If (CRFP == 1) / If (CWFC == 1) -> Scope(^PC00) x2 (PciConfig PC00 msg)',
        'Cosmetic: removes "Could not install PciConfig handler for Root Bridge PC00" on macOS. '
        'CRFP = CWFC = 1 here (CNVi present), so identical on every OS while CNVi is enabled in BIOS.')

    # E2 (cosmetic, proven): \_GPE GP1E module code -> Scope(\_GPE) + _LC7/_LA7 -> XLC7/XLA7
    for off, n, m in ((0x448e8, 24, b'LC7'), (0x44914, 25, b'LA7')):
        assert pv[off + n - 4:off + n] == b'X' + m, hex(off)
        w = uniq_window(fw, off, n, min_ctx=0)
        add('E2-gpe', off, fw[off:off + w], pv[off:off + n] + fw[off + n:off + w],
            f'acpi-split E2: \\_GPE If (CondRefOf (GP1E)) / If (GP1E != 0) -> Scope(\\_GPE), _{m.decode()} -> X{m.decode()} (needs SSDT-GPEMLC v2)',
            'Cosmetic: removes the 2 "\\_GPE: Missing/Expected return value" warnings (ACPICA 2016 '
            'checks module code under \\_GPE as a predefined method). SSDT-GPEMLC v2 recreates '
            f'_{m.decode()} with the same GP1E condition on every OS (only if X{m.decode()} exists).')

    # E1 (proven): ECRI calls ITLB/PRIT -> XTLB/XPRI (SSDT-ECREG). Pinned to TableLength because
    # SSDT-ECREG hardcodes the EC offset of BFC (0x8D) for this BIOS.
    pat = b'\x70GBAP\x60ITLBSBTN\x60\x0a\x81PRIT'
    assert count(fw, pat) == 1
    off = fw.find(pat)
    add('E1-ecreg', off, pat, pat.replace(b'ITLB', b'XTLB').replace(b'PRIT', b'XPRI'),
        'acpi-split E1: EC0.ECRI calls ITLB/PRIT -> XTLB/XPRI (needs SSDT-ECREG; pinned to BIOS DSDT length)',
        'EC0._REG -> ECRI -> ITLB reads 16-bit BFC before ECEnabler is live (4 ACPI errors). '
        'SSDT-ECREG: XTLB = 8-bit ITLB on Darwin, ITLB () otherwise; XPRI = nothing on Darwin '
        '(HPECWake replays PRIT), PRIT () otherwise.', length_pin=True)

    # RTC (was a byte edit in PROVEN, applied to every OS): rename Name (_CRS) -> XCRS only in RTC,
    # SSDT-RTCFIX returns IO(0x70) length 2 on Darwin and XCRS elsewhere.
    pat = b'\x08_CRS\x11\x10\x0a\x0d\x47\x01\x70\x00\x70\x00\x01\x08\x22\x00\x01\x79\x00'
    assert count(fw, pat) == 1
    off = fw.find(pat)
    add('RTC', off, pat, b'\x08XCRS' + pat[5:],
        'acpi-split RTC: \\_SB.PC00.LPCB.RTC Name (_CRS) -> XCRS (needs SSDT-RTCFIX)',
        'HP POST error 005 (RTC power loss): macOS must only see IO 0x70-0x71. Firmware value '
        '(8 ports) stays for every other OS.')

    # CNVW WRST._STA (legacy Honor patch "Enable CNVi: CNVW _STA -> Ones", global in PROVEN and in
    # config): rename only the PC00 copy, SSDT-CNVWSTA returns Ones on Darwin, XSTA () elsewhere.
    off, twin = 0x1b3c2, 0x3229c - 0x1b3c2
    old = bytes.fromhex('14085f53544100a40114065f4f4e5f')
    assert bytes(fw[off:off + 15]) == old and hits(fw, old) == [off, off + twin]
    # The PC00 and PC02 CNVW bodies are byte-identical here: Count 2 on exactly the twin pair
    # (PC02 copy is inside the dead `If (PCHA != Zero)` block). SSDT-CNVWSTA overrides PC00 only.
    r = bytearray(old)
    r[2] = ord('X')
    add('CNVW-STA', off, old, r,
        'acpi-split CNVW: CNVW.WRST _STA -> XSTA [Count 2: PC00 + dead PC02 twin] (needs SSDT-CNVWSTA)',
        'Legacy Honor patch (PowerResource WRST._STA One -> Ones, applied to every OS until now). '
        'Kept for macOS fidelity, now Darwin-gated in SSDT-CNVWSTA.', count_=2)

    # _OSI -> XOSI, DSDT only (was: every table, Count 0). All 26 sites are inside methods.
    assert count(fw, b'_OSI') == 26
    add('XOSI', 0, b'_OSI', b'XOSI', 'acpi-split XOSI: _OSI -> XOSI in DSDT only (needs SSDT-XOSI)',
        'HP DSDT selects I2C touchpad/touchscreen _CRS by Windows version; SSDT-XOSI answers '
        '"Windows 2001..2017" on Darwin and returns _OSI (Arg0) on every other OS.', count_=0)

    # ---- checks: windows unique, no overlaps, sequential application gives expected counts
    spans = []
    for p in P:
        h = hits(fw, p['Find'])
        assert len(h) == p['expect'], (p['Comment'], len(h))
        if p['group'] != 'XOSI':
            spans += [(i, i + len(p['Find']), p['Comment']) for i in h]
    spans.sort()
    osi = [i for i in range(len(fw)) if fw[i:i + 4] == b'_OSI']
    for (a0, a1, c1), (b0, b1, c2) in zip(spans, spans[1:]):
        assert a1 <= b0, f'overlap: {c1} / {c2}'
    for a0, a1, c in spans:
        assert not any(a0 - 3 <= o < a1 for o in osi), f'_OSI inside window of {c}'
    tables = {'DSDT': bytearray(fw)}
    for p in P:
        res = ocpatch.apply_patch(tables, p, log)
        assert res.get('DSDT') == p['expect'], (p['Comment'], res)
    out_dsdt = tables['DSDT']
    open(os.path.join(out, 'DSDT-ocpatched.aml'), 'wb').write(out_dsdt)

    # expected relation to PROVEN: identical except AWAC, RTC, WRST, dropped PC02 sites, checksum
    diff = [i for i in range(len(fw)) if out_dsdt[i] != pv[i]]
    log.append(f'bytes differing from PROVEN a83b70e4: {len(diff)}')
    groups = {}
    for i in diff:
        k = ('checksum' if i == 9 else 'AWAC' if 0x164e2 <= i < 0x164f1 else
             'RTC' if 0x40baa <= i < 0x40bc0 else 'WRST(PC00)' if 0x1b3c2 <= i < 0x1b3d1 else
             'WRST(PC02 twin)' if 0x3229c <= i < 0x322ab else 'UNEXPECTED')
        groups.setdefault(k, []).append(i)
    for k, v in groups.items():
        log.append(f'   {k}: {len(v)} bytes at {", ".join(hex(x) for x in v[:6])}{" ..." if len(v) > 6 else ""}')
    assert 'UNEXPECTED' not in groups

    js = [{k: (v.hex() if isinstance(v, bytes) else v) for k, v in p.items()} for p in P]
    json.dump(js, open(os.path.join(out, 'patches.json'), 'w'), indent=1)
    plistlib.dump([ocpatch.plist_entry(p) for p in P], open(os.path.join(out, 'acpi-patch-DSDT.plist'), 'wb'))
    log.append(f'{len(P)} DSDT patch entries; ocpatched DSDT sha256 {sha(out_dsdt)} checksum ok={sum(out_dsdt) & 0xFF == 0}')
    open(os.path.join(out, 'make_split.log'), 'w').write('\n'.join(log) + '\n')
    print('\n'.join(log[-12:]))
    for p in P:
        print(f"{p['group']:9s} {p['site']} find {len(p['Find']):2d}B count {p['Count']:2d} pin {p['TableLength']}  {p['Comment'][:80]}")


if __name__ == '__main__':
    main(*sys.argv[1:4])
