"""Enable S0ix (Deep Idle) sleep on one OpenCore variant (default EFI/OCXE), idempotent.
  - S0ixStandby.kext (built from src/S0ixStandby, 0.10.2) + SSDT-DEEPIDLE.aml (\\_SB.LPS0 / \\_GPE.LXEN for Darwin)
  - Cpuid1Data -> Ice Lake 0x706E5 (the Comet Lake spoof caps the package at PC2; same as the ThinkBook 285H)
  - boot-args: -s0ixd3 -s0ixnogpureset -s0ixwifipm -s0ixdbg xegfx.irqoff_check=0 (Fromnowon's working set)
The GPU side is XeGfx's own suspend/resume (src/NvGfx commit c289d5e, xg_pm.cpp + xg_i915_pm.c).
Phase 2 (--lidwake): SSDT-LIDWAKE (\\_SB.LID has no _PRW on this HP; EC GPE 0x6E) so opening the lid wakes.
  Side effect: any EC event (AC, battery) may dark-wake the machine. Off unless --lidwake is passed.
Phase 2 (--keywake): DeepIdleInputWake 1.1.1 (Lilu plugin) so a PS/2 key wakes (a polling trackpad can't).
--cml keeps the original Comet Lake Cpuid1Data (the Ice Lake spoof is suspected of the 2026-12-14 early boot hang).
Usage: python3 -I apply_sleep.py <ESP root> [variant] [--off] [--lidwake] [--keywake] [--cml]
"""
import os, plistlib, shutil, sys

ROOT = sys.argv[1]
VAR = next((a for a in sys.argv[2:] if not a.startswith('--')), 'OCXE')
OFF = '--off' in sys.argv
LID = '--lidwake' in sys.argv and not OFF
KEY = '--keywake' in sys.argv and not OFF
KEEP_CML = '--cml' in sys.argv
KEY_SRC = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'src', 'S0ixStandby', 'DeepIdleInputWake', 'build', 'Release', 'DeepIdleInputWake.kext')
HERE = os.path.dirname(os.path.abspath(__file__))
KEXT_SRC = os.path.join(HERE, '..', 'src', 'S0ixStandby', 'build', 'Release', 'S0ixStandby.kext')
SSDT_SRC = os.path.join(HERE, '..', 'src', 'S0ixStandby', 'acpi', 'SSDT-DEEPIDLE.aml')
LID_SRC = os.path.join(HERE, '..', 'src', 'S0ixStandby', 'acpi', 'SSDT-LIDWAKE.aml')
NV = '7C436110-AB2A-4BBB-A880-FE41995C9F82'
ARGS = ['-s0ixd3', '-s0ixnogpureset', '-s0ixwifipm', '-s0ixdbg', 'xegfx.irqoff_check=0']
ICL = bytes.fromhex('e5060700000000000000000000000000')
CML = bytes.fromhex('55060a00000000000000000000000000')

d = f'{ROOT}/EFI/{VAR}'
cfgp = f'{d}/config.plist'
c = plistlib.load(open(cfgp, 'rb'))

if not OFF:
    shutil.rmtree(f'{d}/Kexts/S0ixStandby.kext', ignore_errors=True)
    shutil.copytree(KEXT_SRC, f'{d}/Kexts/S0ixStandby.kext')
    shutil.copyfile(SSDT_SRC, f'{d}/ACPI/SSDT-DEEPIDLE.aml')
    shutil.copyfile(LID_SRC, f'{d}/ACPI/SSDT-LIDWAKE.aml')
    shutil.rmtree(f'{d}/Kexts/DeepIdleInputWake.kext', ignore_errors=True)
    shutil.copytree(KEY_SRC, f'{d}/Kexts/DeepIdleInputWake.kext')

kx = [k for k in c['Kernel']['Add'] if k['BundlePath'] == 'S0ixStandby.kext']
if not kx:
    kx = [{'Arch': 'x86_64', 'BundlePath': 'S0ixStandby.kext', 'Comment': 'S0ix Deep Idle (labrouss 0.10.2)',
           'Enabled': True, 'ExecutablePath': 'Contents/MacOS/S0ixStandby', 'MaxKernel': '', 'MinKernel': '',
           'PlistPath': 'Contents/Info.plist'}]
    lilu = next(i for i, k in enumerate(c['Kernel']['Add']) if k['BundlePath'] == 'Lilu.kext')
    c['Kernel']['Add'].insert(lilu + 1, kx[0])
kx[0]['Enabled'] = not OFF

ac = [a for a in c['ACPI']['Add'] if a['Path'] == 'SSDT-DEEPIDLE.aml']
if not ac:
    ac = [{'Comment': 'S0ixStandby Deep Idle: LPS0/LXEN for Darwin', 'Enabled': True, 'Path': 'SSDT-DEEPIDLE.aml'}]
    c['ACPI']['Add'].append(ac[0])
ac[0]['Enabled'] = not OFF

lw = [a for a in c['ACPI']['Add'] if a['Path'] == 'SSDT-LIDWAKE.aml']
if not lw:
    lw = [{'Comment': 'S0ixStandby lid wake: _PRW 0x6E on \\_SB.LID (phase 2)', 'Enabled': False, 'Path': 'SSDT-LIDWAKE.aml'}]
    c['ACPI']['Add'].append(lw[0])
lw[0]['Enabled'] = LID

kw = [k for k in c['Kernel']['Add'] if k['BundlePath'] == 'DeepIdleInputWake.kext']
if not kw:
    kw = [{'Arch': 'x86_64', 'BundlePath': 'DeepIdleInputWake.kext', 'Comment': 'Deep Idle key wake (phase 2)',
           'Enabled': False, 'ExecutablePath': 'Contents/MacOS/DeepIdleInputWake', 'MaxKernel': '', 'MinKernel': '',
           'PlistPath': 'Contents/Info.plist'}]
    last = max(i for i, k in enumerate(c['Kernel']['Add']) if k['BundlePath'].startswith(('VoodooPS2', 'VoodooI2C')))
    c['Kernel']['Add'].insert(last + 1, kw[0])
kw[0]['Enabled'] = KEY

c['Kernel']['Emulate']['Cpuid1Data'] = CML if (OFF or KEEP_CML) else ICL

nv = c['NVRAM']['Add'][NV]
ba = [a for a in nv['boot-args'].split() if a not in ARGS]
nv['boot-args'] = ' '.join(ba + ([] if OFF else ARGS))

plistlib.dump(c, open(cfgp, 'wb'), sort_keys=False)
print(f'{VAR}: sleep {"OFF" if OFF else "ON"}; lidwake {LID}; keywake {KEY}; Cpuid1Data {c["Kernel"]["Emulate"]["Cpuid1Data"].hex()[:8]}; '
      f'boot-args ...{nv["boot-args"][-95:]}')
