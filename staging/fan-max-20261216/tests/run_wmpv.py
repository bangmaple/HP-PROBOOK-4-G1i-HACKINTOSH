#!/usr/bin/env python3
r"""1.1.3 offline check of the WMPV (WMI) path the kext uses with smchpfanwmi=1 / smchpfanprobe=1, on the live OCXE
set (mac model) and the firmware set (win model).  acpiexec has no SMM: HSWS(0x80F3) is a no-op, PVWS stays 3, so the
ASL handlers run (what happens when SMM declines).  usage: run_wmpv.py OUTDIR"""
import os, re, sys
H = os.path.expanduser('~/hackintosh')
sys.path.insert(0, f'{H}/src/acpi-split/tests')
import run_matrix as R
out = sys.argv[1]; os.makedirs(out, exist_ok=True)
EC = r'\_SB.PC00.LPCB.EC0'
def req(cmd, typ, data):
    b = (0x55434553).to_bytes(4, 'little') + cmd.to_bytes(4, 'little') + typ.to_bytes(4, 'little') + len(data).to_bytes(4, 'little') + bytes(data)
    return '(' + ' '.join(f'{x:02x}' for x in b) + ')'
EV = [f'\\_SB.WMIV.WMPV 0 1 {req(2, 0x28, [0x30, 1, 0x2c])}', f'{EC}.FTGC',
      f'\\_SB.WMIV.WMPV 0 3 {req(1, 0x28, [0x08])}',
      f'\\_SB.WMIV.WMPV 0 1 {req(2, 0x28, [0x30, 1, 0xff])}', f'{EC}.FTGC',
      f'\\_SB.WMIV.WMPV 0 2 {req(0x20008, 0x10, [0, 0, 0, 0])}', f'\\_SB.WMIV.WMPV 0 2 {req(0x20008, 0x26, [0, 0, 0, 0])}',
      f'\\_SB.WMIV.WMPV 0 2 {req(1, 0x4C, [0, 0, 0, 0])}', f'{EC}.FT2C', f'{EC}.CRZN']
ok_all = True
for s, m in (('new', 'mac'), ('pristine', 'win')):
    R.EVALS[:] = []
    init = f'AMFR 0x15e0\n{EC}.ECRG 0x1\n{EC}.FTGC 0x43\n{EC}.FT2C 0xff\n{EC}.FRDC 0x43\n'
    tag, log = R.run(s, m, out, extra_init=init, extra_evals=EV)
    blocks = log.split('\nEvaluating ')[1:]
    res = []
    for blk in blocks[-len(EV):]:
        mm = re.search(r'\[Integer\] = ([0-9A-F]+)', blk)
        bb = re.search(r'\[Buffer\] Length \w+ =\s*\n?\s*0000: ((?:[0-9A-F]{2} ){1,16})', blk)
        er = re.search(r'(AE_\w+)', blk)
        res.append(mm.group(1) if mm else bb.group(1).strip() if bb else er.group(1) if er else '?')
    errs = sorted(set(re.sub(r'0x[0-9A-Fa-f]+', '', e)[:120] for e in re.findall(r'ACPI (?:Error|Exception)[^\n]*', log)))
    print(tag)
    for e, r in zip(EV, res):
        print(f'   {e[:60]:60s} -> {r}')
    for e in errs[:8]:
        print('    ', e)
    ftgc = [r for e, r in zip(EV, res) if e.endswith('FTGC')]
    good = [int(x, 16) for x in ftgc] == [0x2C, 0xFF] and res[0].startswith('50 41 53 53 00 00 00 00') and res[2].startswith('50 41 53 53 00 00 00 00')
    ok_all &= good
    print('   ', 'OK' if good else 'FAIL', '(FTGC via WMPV 0x2C then 0xFF; PASS signature, FRTC 0)')
print('RESULT', 'PASS' if ok_all else 'FAIL')
