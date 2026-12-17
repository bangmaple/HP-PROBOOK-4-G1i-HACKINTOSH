#!/usr/bin/env python3
"""E1 functional check: LB1/LB2 after EC0._REG with a seeded BFC value.
mac/new: EC0._REG -> ECRI -> XTLB (8-bit XBF0/XBF1 path, SSDT-ECREG)    win/pristine: ITLB (16-bit BFC)"""
import os, re, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import run_matrix as R
out = sys.argv[1]
ev = [r'\_SB.PC00.LPCB.EC0.LB1', r'\_SB.PC00.LPCB.EC0.LB2', r'\_SB.PC00.LPCB.EC0.NLB1', r'\_SB.PC00.LPCB.EC0.NLB2', r'\_SB.PC00.LPCB.EC0.ECRG']
for bfc in (0x0FA0, 0x1234, 0x2B5C):
    res = {}
    for s, m in (('new', 'mac'), ('cur', 'mac'), ('pristine', 'win'), ('new', 'win')):
        if m == 'mac':
            init = f'\\_SB.PC00.LPCB.EC0.XBF0 {bfc & 0xFF:#04x}\n\\_SB.PC00.LPCB.EC0.XBF1 {bfc >> 8:#04x}\n'
        else:
            init = f'\\_SB.PC00.LPCB.EC0.BFC_ {bfc:#06x}\n'
        R.EVALS[:] = []
        # acpiexec 2016 runs EC0._REG before applying -fi overrides, so call the _REG-time
        # method (XTLB on mac/new, ITLB elsewhere) again once the seeded BFC is in place.
        again = [r'\_SB.PC00.LPCB.EC0.XTLB'] if (s, m) == ('new', 'mac') else [r'\_SB.PC00.LPCB.EC0.ITLB']
        tag, log = R.run(s, m, out, extra_init=init, extra_evals=again + ev)
        vals = re.findall(r'Evaluation of (\S+) returned object.*\n\s*\[Integer\] = ([0-9A-F]+)', log)
        errs = len(re.findall(r'ACPI (Error|Exception)', log))
        res[f'{s}.{m}'] = {k.split('.')[-1]: int(v, 16) for k, v in vals}
        res[f'{s}.{m}']['errs'] = errs
    print(f'BFC={bfc:#06x}', ' | '.join(f'{k}: LB1={v.get("LB1")} LB2={v.get("LB2")} ECRG={v.get("ECRG")} err={v["errs"]}' for k, v in res.items()))
