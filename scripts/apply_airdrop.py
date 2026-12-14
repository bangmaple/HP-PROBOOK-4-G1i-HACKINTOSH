"""AirDrop/AWDL on one OpenCore variant (default EFI/OCXE), idempotent.
  ForbiddenItlwm 0.7.0-beta.4 (Tahoe; AX211 + 25G342 on its verified list) replaces AirportItlwm,
  BTLEAdvFixup 0.9.13 after BlueToolFixup (BLE advertising for AirDrop discovery) replaces IntelBTPatcher
  (both hook the same function: Lilu panics if both load), boot-arg -btleadv.
Usage: python3 -I apply_airdrop.py <ESP root> [variant] [--off]
"""
import os, plistlib, shutil, sys

ROOT = sys.argv[1]
VAR = next((a for a in sys.argv[2:] if not a.startswith('--')), 'OCXE')
OFF = '--off' in sys.argv
DL = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'downloads', 'forbidden-0.7.0b4')
SRC = {'ForbiddenItlwm.kext': f'{DL}/ForbiddenItlwm-0.7.0-beta.4-Tahoe/ForbiddenItlwm.kext',
       'BTLEAdvFixup.kext': f'{DL}/BTLEAdvFixup-0.9.13-Tahoe/BTLEAdvFixup.kext'}
NV = '7C436110-AB2A-4BBB-A880-FE41995C9F82'
ARGS = ['-btleadv']

d = f'{ROOT}/EFI/{VAR}'
cfgp = f'{d}/config.plist'
c = plistlib.load(open(cfgp, 'rb'))
add = c['Kernel']['Add']

def entry(name):
    return next((k for k in add if k['BundlePath'] == name), None)

def ensure(name, after, comment):
    e = entry(name)
    if e is None:
        e = {'Arch': 'x86_64', 'BundlePath': name, 'Comment': comment, 'Enabled': True,
             'ExecutablePath': f'Contents/MacOS/{name[:-5]}', 'MaxKernel': '25.99.99', 'MinKernel': '25.0.0',
             'PlistPath': 'Contents/Info.plist'}
        add.insert(add.index(entry(after)) + 1, e)
    return e

if not OFF:
    for name, src in SRC.items():
        shutil.rmtree(f'{d}/Kexts/{name}', ignore_errors=True)
        shutil.copytree(src, f'{d}/Kexts/{name}')

ensure('BTLEAdvFixup.kext', 'BlueToolFixup.kext', 'BLE advertising for AirDrop (ForbiddenItlwm 0.7.0-beta.4)')['Enabled'] = not OFF
ensure('ForbiddenItlwm.kext', 'AirportItlwm.kext', 'AX211 Wi-Fi + AWDL/AirDrop (ForbiddenItlwm 0.7.0-beta.4)')['Enabled'] = not OFF
entry('AirportItlwm.kext')['Enabled'] = OFF
entry('IntelBTPatcher.kext')['Enabled'] = OFF

nv = c['NVRAM']['Add'][NV]
ba = [a for a in nv['boot-args'].split() if a not in ARGS]
nv['boot-args'] = ' '.join(ba + ([] if OFF else ARGS))

plistlib.dump(c, open(cfgp, 'wb'), sort_keys=False)
print(f'{VAR}: AirDrop {"OFF" if OFF else "ON"}: ' +
      ', '.join(f'{k["BundlePath"]}={k["Enabled"]}' for k in add
                if k['BundlePath'] in ('AirportItlwm.kext', 'ForbiddenItlwm.kext', 'IntelBTPatcher.kext', 'BTLEAdvFixup.kext')))
