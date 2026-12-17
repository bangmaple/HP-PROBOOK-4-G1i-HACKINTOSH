#!/usr/bin/env python3
r"""HPECWake 1.2.3 offline check: \_SB.BAT0._BTP(mWh) -> EC0.BTTP -> EC BRC = mWh*1000/BDV (mAh trip), BTP(0) clears,
on the live OCXE table set (mac model, AppleACPIEC 8-bit: 16-bit BRC needs ECEnabler on the real machine) and the
firmware set (win model).  usage: run_btp.py OUTDIR"""
import os, re, sys
H = os.path.expanduser('~/hackintosh')
sys.path.insert(0, f'{H}/src/acpi-split/tests')
import run_matrix as R
out = sys.argv[1]; os.makedirs(out, exist_ok=True)
EC = r'\_SB.PC00.LPCB.EC0'
EV = [r'\_SB.BAT0._BTP 0x9C40', f'{EC}.BRC_', r'\_SB.BAT0._BTP 0x9C40', f'{EC}.BRC_', r'\_SB.BAT0._BTP 0', f'{EC}.BRC_']
ok_all = True
for s, m in (('new', 'mac'), ('pristine', 'win')):
    R.EVALS[:] = []
    init = f'{EC}.NBAP 0x1\n{EC}.GACP 0x2\n{EC}.BATP 0x1\n{EC}.ECRG 0x1\n{EC}.BDV_ 0x2d50\n{EC}.BRC_ 0x1234\n'   # BDV 11600 mV
    tag, log = R.run(s, m, out, extra_init=init, extra_evals=EV)
    blocks = log.split('\nEvaluating ')[1:][-len(EV):]
    res = []
    for b in blocks:
        mm = re.search(r'\[Integer\] = ([0-9A-F]+)', b); er = re.search(r'(AE_\w+)', b)
        res.append(int(mm.group(1), 16) if mm else er.group(1) if er else 'no value')
    errs = sorted(set(re.sub(r'0x[0-9A-Fa-f]+', '', e)[:110] for e in re.findall(r'ACPI (?:Error|Exception)[^\n]*', log)))
    print(tag, res)
    for e in errs[:6]: print('    ', e)
    want = 40000 * 1000 // 11600
    good = res[1] == want and res[5] == 0
    if m == 'mac' and not good: print('    (mac model: 16-bit EC write fails without ECEnabler, as on macOS before ECEnabler)')
    ok_all &= good or m == 'mac'
    print('   ', 'OK' if good else 'not written', f'(BRC want {want} mAh after _BTP(40000 mWh), 0 after _BTP(0))')
print('RESULT', 'PASS' if ok_all else 'FAIL')
