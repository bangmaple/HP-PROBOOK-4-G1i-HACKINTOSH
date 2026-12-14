"""Trackpad GPIO interrupt mode + I2C LPSS D3 on one OpenCore variant (default EFI/OCXE), idempotent.
  VoodooI2C.kext <- usb/arc-xegfx/vi2c/VoodooI2C.kext (tools/hp/stage-voodooi2c.sh), drop -vi2c-force-polling.
  The interrupt-driven trackpad stops the constant polling timer and lets I2C0 power-gate (S0ix blockers),
  and lets DeepIdleInputWake wake on a click. --off restores the OC entry's (Honor) VoodooI2C + polling.
Usage: python3 -I apply_trackpad.py <ESP root> [variant] [--off]
"""
import os, plistlib, shutil, sys

ROOT = sys.argv[1]
VAR = next((a for a in sys.argv[2:] if not a.startswith('--')), 'OCXE')
OFF = '--off' in sys.argv
HERE = os.path.dirname(os.path.abspath(__file__))
NEW = os.path.join(HERE, '..', 'usb', 'arc-xegfx', 'vi2c', 'VoodooI2C.kext')
OLD = f'{ROOT}/EFI/OC/Kexts/VoodooI2C.kext'
NV = '7C436110-AB2A-4BBB-A880-FE41995C9F82'

d = f'{ROOT}/EFI/{VAR}'
shutil.rmtree(f'{d}/Kexts/VoodooI2C.kext', ignore_errors=True)
shutil.copytree(OLD if OFF else NEW, f'{d}/Kexts/VoodooI2C.kext')
cfgp = f'{d}/config.plist'
c = plistlib.load(open(cfgp, 'rb'))
nv = c['NVRAM']['Add'][NV]
ba = [a for a in nv['boot-args'].split() if a != '-vi2c-force-polling']
if OFF:
    ba.append('-vi2c-force-polling')
nv['boot-args'] = ' '.join(ba)
plistlib.dump(c, open(cfgp, 'wb'), sort_keys=False)
print(f'{VAR}: trackpad {"polling (Honor VoodooI2C)" if OFF else "GPIO interrupt + LPSS D3 (master+ThinkBook patches)"}')
