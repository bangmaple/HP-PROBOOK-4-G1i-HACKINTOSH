"""Internal mic: ArlDmic.kext (Fromnowon ThinkBook-14-G7-IAH kexts/ArlDmic v1.0.0, built locally) on EFI/OCXE.
Own IOMatchCategory on HDEF 8086:7728, zero register writes at boot, DSP powered only while recording,
powered off in setPowerState(0) before S0ix. Boot-arg -arldmicoff disables it. Userspace: usb/arc-xegfx/install-mic.sh.
Usage: python3 -I apply_mic.py <ESP root> [variant] [--off]
"""
import os, plistlib, shutil, sys
ROOT = sys.argv[1]
VAR = next((a for a in sys.argv[2:] if not a.startswith('--')), 'OCXE')
OFF = '--off' in sys.argv
SRC = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'usb', 'arc-xegfx', 'arldmic', 'build', 'ArlDmic.kext')
d = f'{ROOT}/EFI/{VAR}'
if not OFF:
    shutil.rmtree(f'{d}/Kexts/ArlDmic.kext', ignore_errors=True)
    shutil.copytree(SRC, f'{d}/Kexts/ArlDmic.kext')
cfgp = f'{d}/config.plist'
c = plistlib.load(open(cfgp, 'rb'))
add = c['Kernel']['Add']
e = next((k for k in add if k['BundlePath'] == 'ArlDmic.kext'), None)
if e is None:
    e = {'Arch': 'x86_64', 'BundlePath': 'ArlDmic.kext', 'Comment': 'Internal PDM mic (ArlDmic 1.0.0)', 'Enabled': True,
         'ExecutablePath': 'Contents/MacOS/ArlDmic', 'MaxKernel': '', 'MinKernel': '', 'PlistPath': 'Contents/Info.plist'}
    add.insert(next(i for i, k in enumerate(add) if k['BundlePath'] == 'VoodooHDA_BL.kext') + 1, e)
e['Enabled'] = not OFF
plistlib.dump(c, open(cfgp, 'wb'), sort_keys=False)
print(f'{VAR}: ArlDmic {"OFF" if OFF else "ON"}')
