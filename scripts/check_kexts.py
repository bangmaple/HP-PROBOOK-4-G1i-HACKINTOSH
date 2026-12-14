"""Static check of EFI/OC/config.plist Kernel->Add against the kext bundles:
- every enabled kext's non-Apple OSBundleLibraries dependency is provided by a kext
  listed EARLIER and enabled (OpenCore injects in list order)
- dependency version >= required version (OSBundleCompatibleVersion rule)
- executable is a Mach-O containing x86_64
- MinKernel/MaxKernel admit Darwin 25 (macOS 26)
Usage: python3 -I check_kexts.py <EFI/OC>
"""
import os, plistlib, struct, sys

OC = sys.argv[1]
cfg = plistlib.load(open(f'{OC}/config.plist', 'rb'))
DARWIN = (25, 6, 0)


def ver(s):
    out = []
    for p in (s or '0').replace('-', '.').split('.')[:3]:
        num = ''.join(ch for ch in p if ch.isdigit())
        out.append(int(num or 0))
    return tuple(out + [0] * (3 - len(out)))


def has_x86_64(path):
    b = open(path, 'rb').read(4096)
    magic = struct.unpack('<I', b[:4])[0]
    if magic == 0xFEEDFACF:
        return struct.unpack('<I', b[4:8])[0] == 0x01000007
    if struct.unpack('>I', b[:4])[0] in (0xCAFEBABE, 0xCAFEBABF):
        n = struct.unpack('>I', b[4:8])[0]
        return any(struct.unpack('>I', b[8 + i * 20:12 + i * 20])[0] == 0x01000007 for i in range(n))
    return False


provided, problems, ok = {}, [], 0
for e in cfg['Kernel']['Add']:
    bp = e['BundlePath']
    info = plistlib.load(open(f'{OC}/Kexts/{bp}/{e["PlistPath"]}', 'rb'))
    bid = info.get('CFBundleIdentifier')
    if not e['Enabled']:
        continue
    for lib, need in info.get('OSBundleLibraries', {}).items():
        if lib.startswith('com.apple.'):
            continue
        if lib not in provided:
            problems.append(f'{bp}: needs {lib} {need}, not provided by an earlier enabled kext')
        elif ver(provided[lib]) < ver(need):
            problems.append(f'{bp}: needs {lib} >= {need}, have {provided[lib]}')
    if e['ExecutablePath']:
        exe = f'{OC}/Kexts/{bp}/{e["ExecutablePath"]}'
        if not has_x86_64(exe):
            problems.append(f'{bp}: executable has no x86_64 slice')
    lo, hi = e.get('MinKernel') or '0', e.get('MaxKernel') or '99'
    if not (ver(lo) <= DARWIN <= ver(hi) or (hi and ver(hi)[0] == 25 and DARWIN[0] == 25)):
        problems.append(f'{bp}: Min/MaxKernel {lo}-{hi} excludes Darwin 25')
    provided[bid] = info.get('CFBundleVersion', info.get('CFBundleShortVersionString', '0'))
    ok += 1

print(f'{ok} enabled kexts checked')
print('\n'.join(problems) if problems else 'no dependency/order/arch/kernel-range problems')
sys.exit(1 if problems else 0)
