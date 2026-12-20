#!/usr/bin/env python3
r"""fan-curve offline check: SSDT-HPFANTBL \_SB.WMIV.XFTB in acpiexec, appended to the acpi-split table sets
(new:mac = live OCXE model, ACPICA 20160930 + Darwin + AppleACPIEC 8-bit; pristine:win = firmware + ACPICA 2026, no Darwin).
Read-only on all inputs (uses ~/hackintosh/src/acpi-split/tests/run_matrix.py).  usage: run_fantbl.py OUTDIR"""
import os, re, sys
H = os.path.expanduser('~/hackintosh'); HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, f'{H}/src/acpi-split/tests')
import run_matrix as R
AML = os.path.join(HERE, '..', 'acpi', 'SSDT-HPFANTBL.aml')
_build = R.build
def build(setname, d):
    files = _build(setname, d)
    fn = f'{d}/zz-SSDT-HPFANTBL.aml'; open(fn, 'wb').write(open(AML, 'rb').read()); files.append(fn)
    return files
R.build = build
out = sys.argv[1]; os.makedirs(out, exist_ok=True)
EC = r'\_SB.PC00.LPCB.EC0'
EV = [f'{EC}.AFAN', r'\_SB.WMIV.XFTB 0xff', r'\_SB.WMIV.XFTB 1', f'{EC}.AFAN', r'\_SB.WMIV.XFTB 0xff',
      r'\_SB.WMIV.XFTB 7', f'{EC}.AFAN', r'\_SB.WMIV.XFTB 0', f'{EC}.AFAN', f'{EC}.FTGC', f'{EC}.FRDC', f'{EC}.CRZN']
fails = 0
for s, m, ecrg, darwin in (('new', 'mac', 1, True), ('new', 'mac', 0, True), ('pristine', 'win', 1, False)):
    R.EVALS[:] = []
    init = f'{EC}.ECRG {ecrg:#x}\n{EC}.AFAN 0x00\n{EC}.FTGC 0x41\n{EC}.FRDC 0x41\n{EC}.CRZN 0x00\n'
    tag, log = R.run(s, m, out, extra_init=init, extra_evals=EV)
    os.replace(f'{out}/{tag}.log', f'{out}/{tag}-ecrg{ecrg}.log')
    v = [(k.split('.')[-1], int(x, 16)) for k, x in re.findall(r'Evaluation of (\S+) returned object.*\n\s*\[Integer\] = ([0-9A-F]+)', log)]
    x = [n for k, n in v if k == 'XFTB']; a = [n for k, n in v if k == 'AFAN']
    errs = [e for e in re.findall(r'ACPI (?:Error|Exception)[^\n]*', log) if 'XFTB' in e or 'AFAN' in e or 'HPFANTBL' in e]
    loaded = 'HPFANTBL' in log
    if darwin and ecrg:   exp_x, exp_a = [0, 1, 1, 1, 0], [0, 1, 1, 0]      # 7 is refused (read only)
    else:                 exp_x, exp_a = [0x100] * 5, [0, 0, 0, 0]           # no Darwin or ECRG 0: no access
    ok = loaded and x == exp_x and a == exp_a and not errs and {k for k, _ in v} >= {'FTGC', 'FRDC', 'CRZN'}
    # nothing else touched (CRZN only on mac: ACPICA 2026 runs firmware EC init that selects zone 1 itself)
    ok = ok and [n for k, n in v if k in ('FTGC', 'FRDC')] == [0x41, 0x41] and (m == 'win' or [n for k, n in v if k == 'CRZN'] == [0])
    fails += not ok
    print(f'{tag:13s} ECRG={ecrg} loaded={loaded} XFTB={[hex(n) for n in x]} AFAN={a} other={[(k, hex(n)) for k, n in v if k in ("FTGC","FRDC","CRZN")]} errors={len(errs)} {"OK" if ok else "FAIL"}')
    for e in errs[:5]: print('    ', e[:160])
print('RESULT', 'PASS' if not fails else f'{fails} FAIL')
