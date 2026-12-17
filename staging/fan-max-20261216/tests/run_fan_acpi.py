#!/usr/bin/env python3
r"""fan-max offline check (1.1.2: + raw STMM 0x30 path): drive the HP WMI thermal-test path (\_SB.WMIV.STMM / GTMS, command type 0x28)
exactly as SMCHPSensors 1.1.0 does, in acpiexec, on the live OCXE table set (acpi-split "new", mac model =
ACPICA 20160930 + Darwin + AppleACPIEC 8-bit) and on the pristine firmware set (win model).
Uses ~/hackintosh/src/acpi-split/tests/run_matrix.py read-only.  usage: run_fan_acpi.py OUTDIR"""
import os, re, sys
H = os.path.expanduser('~/hackintosh')
sys.path.insert(0, f'{H}/src/acpi-split/tests')
import run_matrix as R
out = sys.argv[1]; os.makedirs(out, exist_ok=True)
EC = r'\_SB.PC00.LPCB.EC0'
def evals(pct):
    return [r'\_TZ.CTCT 0x64', f'{EC}.FTGC', r'\_SB.WMIV.GTMS (08)',
            f'\\_SB.WMIV.STMM (23 01 {pct:02x})', f'{EC}.FTGC', r'\_SB.WMIV.GTMS (08)', r'\_SB.WMIV.GTMS (03)',
            f'{EC}.CRZN', f'{EC}.TEMP', f'{EC}.FT2C', f'{EC}.FT3C',
            r'\_TZ.CTCT 0x32', r'\_SB.WMIV.STMM (23 01 32)', f'{EC}.FTGC', r'\_TZ.CTCT 0x1E', r'\_SB.WMIV.STMM (23 01 1e)', f'{EC}.FTGC',
            r'\_SB.WMIV.STMM (23 01 ff)', f'{EC}.FTGC', r'\_SB.WMIV.GTMS (08)', r'\_SB.WMIV.GTMS (07)', r'\_TZ.GFRM', r'\_TZ.GTRM',
            r'\_SB.WMIV.STMM (30 01 2c)', f'{EC}.FTGC', f'{EC}.FT2C', r'\_SB.WMIV.STMM (30 01 ff)', f'{EC}.FTGC', f'{EC}.FT2C']
fails = 0
for amfr, ecrg in ((5600, 1), (4800, 1), (0, 1), (5600, 0)):
    for s, m in (('new', 'mac'), ('pristine', 'win')):
        if not ecrg and m == 'win':
            continue   # ACPICA 2026 runs EC0._REG (ECRG=1) after the -fi overrides: ECRG=0 cannot be modelled there
        R.EVALS[:] = []
        init = (f'AMFR {amfr:#x}\n{EC}.ECRG {ecrg:#x}\n{EC}.FTGC 0xff\n{EC}.FT2C 0xff\n{EC}.FT3C 0xff\n'
                f'{EC}.FRDC 0x41\n{EC}.CRZN 0x00\n{EC}.TEMP 0x00\n')
        tag, log = R.run(s, m, out, extra_init=init, extra_evals=evals(100))
        os.replace(f'{out}/{tag}.log', f'{out}/{tag}-amfr{amfr}-ecrg{ecrg}.log')
        ints = re.findall(r'Evaluation of (\S+) returned object.*\n\s*\[Integer\] = ([0-9A-F]+)', log)
        bufs = re.findall(r'Evaluation of (\\_SB.WMIV.GTMS) returned object.*\n(?:.*\n){0,6}?\s*0000: ((?:[0-9A-F]{2} ){8})', log)
        errs = re.findall(r'ACPI (?:Error|Exception)[^\n]*', log)
        v = [(k.split('.')[-1], int(x, 16)) for k, x in ints]
        ftgc = [x for k, x in v if k == 'FTGC']
        ctcts = [x for k, x in v if k == 'CTCT']
        ctct = ctcts[0] if ctcts else None
        exp = None
        if amfr and ecrg:
            rpm = amfr; exp = min((0x3C000 + (rpm >> 1)) // rpm, 0xF4)
        ok = (ctct == (exp if exp is not None else (0 if amfr == 0 else ctct)))
        if ecrg:
            # FTGC: initial 0xFF, 100 % -> CTCT(100), 50 % -> CTCT(50), 30 % -> CTCT(30), 0xFF -> 0xFF
            ok = ok and len(ftgc) == 7 and ftgc[5] == 0x2C and ftgc[6] == 0xFF and ftgc[0] == 0xFF and ftgc[1] == (exp if amfr else 0) and ftgc[4] == 0xFF
            ok = ok and len(ctcts) == 3 and ftgc[2] == ctcts[1] and ftgc[3] == ctcts[2]
            if amfr:
                for q, got in ((50, ctcts[1]), (30, ctcts[2])):
                    r = q * amfr // 100; e = min((0x3C000 + (r >> 1)) // r, 0xF4); ok = ok and got == e
        else:
            ok = ok and all(x == 0xFF for x in ftgc)   # ECRG 0: STMM writes nothing
        fails += not ok
        print(f'{tag:13s} AMFR={amfr:5d} ECRG={ecrg} CTCT(100)={ctct} FTGC seq={ftgc} expect max={exp} '
              f'GTMS bufs={[b.strip() for _, b in bufs][:4]} ints={v} errors={len(errs)} {"OK" if ok else "FAIL"}')
        for e in sorted(set(re.sub(r"0x[0-9A-Fa-f]+", "", e) for e in errs))[:6]:
            print('     ', e[:160])
print('RESULT', 'PASS' if not fails else f'{fails} FAIL')
