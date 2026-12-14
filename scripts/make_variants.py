"""Create OpenCore variants next to EFI/OC (OpenCore uses the folder holding OpenCore.efi as root):
  EFI/OCXE   - Arc 140T XeGfx acceleration mode: UEFIGraphicsFB off, xegfxaccelboot=1 nmxintel
  EFI/OCSAFE - rescue: GOP mode + safe boot (-x) => macOS skips the Auxiliary KC (XeGfx kexts)
  EFI/OC     - patched in place: XeGfx kexts kept dormant (safe gate + -xeintelfboff)
XeGfx gates (Honor PORTING-PLAN step 10) live in NVRAM 7C436110:xegfx-disp-{phase,trial,expose,fail};
XeGfxDisplay only publishes IOResources/XeGfxArm (which loads the XeGfx core) when phase=2 trial=1.
Each entry Deletes then Adds them, so the gate state follows the chosen boot entry.
Usage (WSL): python3 -I make_variants.py <hackintosh_root>
"""
import os, plistlib, shutil, sys

ROOT = sys.argv[1]
SRC = f'{ROOT}/EFI/OC'
NV = '7C436110-AB2A-4BBB-A880-FE41995C9F82'
GATE_KEYS = ['xegfx-disp-phase', 'xegfx-disp-trial', 'xegfx-disp-expose', 'xegfx-disp-fail']
COUNTERS = ['xegfx-disp-starts', 'xeintelfb-starts']
# 3840x2400 HiDPI (eDP takeover, set from macOS by install-hp-src.sh / hidpi-4k.sh): only OCXE keeps these;
# booting OC or OCSAFE deletes them, which is the rollback.
KMS_KEYS = ['xegfx-disp-kms', 'xegfx-disp-bootmode']
GATE_OPEN = dict(zip(GATE_KEYS, [b'\x02', b'\x01', b'\x01', b'\x00']))
GATE_SAFE = dict(zip(GATE_KEYS, [b'\x00', b'\x00', b'\x00', b'\x01']))   # Honor fix-esp-gate.ps1


def gate(c, values, intelfb_off, clear_kms=True):
    nv = c['NVRAM']
    nv['Add'][NV].update(values)
    dl = nv['Delete'].setdefault(NV, [])
    for k in [x for x in KMS_KEYS if x in dl and not clear_kms]:
        dl.remove(k)
    for k in GATE_KEYS + COUNTERS + (KMS_KEYS if clear_kms else []):
        if k not in dl:
            dl.append(k)
    ba = nv['Add'][NV]['boot-args'].replace(' -xeintelfboff', '')
    nv['Add'][NV]['boot-args'] = ba + (' -xeintelfboff' if intelfb_off else '')


def variant(name, edit):
    dst = f'{ROOT}/EFI/{name}'
    if name != 'OC':
        shutil.rmtree(dst, ignore_errors=True)
        shutil.copytree(SRC, dst)
    c = plistlib.load(open(f'{dst}/config.plist', 'rb'))
    edit(c)
    plistlib.dump(c, open(f'{dst}/config.plist', 'wb'), sort_keys=False)
    ba = c['NVRAM']['Add'][NV]['boot-args']
    fb = [k['Enabled'] for k in c['Kernel']['Add'] if k['BundlePath'] == 'UEFIGraphicsFB.kext']
    print(f'{name}: UEFIGraphicsFB enabled={fb}  boot-args=...{ba[-70:]}')


def xe(c):
    for k in c['Kernel']['Add']:
        if k['BundlePath'] == 'UEFIGraphicsFB.kext':
            k['Enabled'] = False   # XeGfxIntelFB/XeGfxDisplay own the panel; two framebuffers fight
    nv = c['NVRAM']['Add'][NV]
    nv['boot-args'] += ' xegfxaccelboot=1 nmxintel'   # exact Honor v1.1.0 flags (amfi=0x80 already set)
    c['Misc']['Boot']['Timeout'] = 5
    gate(c, GATE_OPEN, intelfb_off=False, clear_kms=False)


def safe(c):
    c['NVRAM']['Add'][NV]['boot-args'] += ' -x'
    gate(c, GATE_SAFE, intelfb_off=True)


def gop(c):
    gate(c, GATE_SAFE, intelfb_off=True)


variant('OCXE', xe)      # copies from EFI/OC first, so run before patching OC
variant('OCSAFE', safe)
variant('OC', gop)

# OCXE extras that live outside EFI/OC (re-applied because OCXE was just recopied from OC):
#   S0ix Deep Idle sleep (S0ixStandby + SSDT-DEEPIDLE + Ice Lake CPUID) and AirDrop (ForbiddenItlwm + BTLEAdvFixup)
import subprocess
HERE = os.path.dirname(os.path.abspath(__file__))
for extra, flags in (('apply_sleep.py', ['--lidwake', '--keywake', '--cml']), ('apply_airdrop.py', ['--off']), ('apply_trackpad.py', ['--off']), ('apply_mic.py', [])):
    subprocess.run([sys.executable, '-I', f'{HERE}/{extra}', ROOT, 'OCXE'] + flags, check=True)
